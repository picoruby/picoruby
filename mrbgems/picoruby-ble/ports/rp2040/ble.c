#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

#include "../../include/ble.h"
#include "../../include/ble_peripheral.h"

#include "btstack.h"
#include "pico/cyw43_arch.h"
#include "pico/btstack_cyw43.h"
#include "pico/stdlib.h"

#include "ble_common.h"

/*
 * The BLE class is one client of the shared BTstack host (btstack_owner.h),
 * with priority over the others (it is the running script's), like the
 * ESP32 port's client of nimble_owner:
 *
 * - BLE_init sets the role and the profile (the client's ATT database; the
 *   owner joins it with the others' when the BLE class holds the host).
 * - BLE_hci_power_control does not switch the HCI: ON holds the host (the
 *   owner powers the HCI while anybody holds it), OFF lets go of it. The
 *   BTSTACK_EVENT_STATE events the script waits for are made here.
 * - Advertising, scanning and connecting are claimed from the owner, and
 *   events come only for the BLE class's own link and procedures.
 */

static enum BLE_role_t role = BLE_ROLE_NONE;
static const uint8_t *profile;            /* the binding's copy, until the next BLE_init */
static btstack_timer_source_t heartbeat;
static bool heartbeat_active = false;
/* The script's view of the HCI (BTSTACK_EVENT_STATE) */
static uint8_t power_state = HCI_STATE_OFF;
static bool power_on;                     /* between power ON and OFF */

static void client_ready(void);
static void client_reset(int reason);
static void client_event(uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size);
static void client_yield(int proc);
static void client_proc_free(int proc);

picoruby_btstack_client_t picoruby_ble_client = {
  .name = "BLE",
  .priority = 1,                  /* the running script's */
  .on_ready = client_ready,
  .on_reset = client_reset,
  .on_event = client_event,
  .yield = client_yield,
  .proc_free = client_proc_free,
};

bool
picoruby_ble_powered(void)
{
  return power_on && picoruby_ble_client.held;
}

static uint16_t
att_read_callback(hci_con_handle_t connection_handle, uint16_t att_handle, uint16_t offset, uint8_t *buffer, uint16_t buffer_size)
{
  UNUSED(connection_handle);
  BLE_read_value_t read_value = { .att_handle = att_handle, .data = NULL, .size = 0 };
  if (BLE_read_data(&read_value) < 0) return 0;
  return att_read_callback_handle_blob(
           (const uint8_t *)read_value.data,
           read_value.size,
           offset,
           buffer,
           buffer_size
         );
}

static int
att_write_callback(hci_con_handle_t connection_handle, uint16_t att_handle, uint16_t transaction_mode, uint16_t offset, uint8_t *buffer, uint16_t buffer_size)
{
  UNUSED(transaction_mode);
  UNUSED(offset);

  /* The BLE class talks to one central at a time (con_handle). On a shared
   * host another central may write to our service, through another
   * client's advertising (all advertisers share the address): refuse it
   * while we have a link, so that notifications stay with the central we
   * have */
  if (con_handle != HCI_CON_HANDLE_INVALID && connection_handle != con_handle) {
    return ATT_ERROR_INSUFFICIENT_RESOURCES;
  }
  if (0 == BLE_write_data(att_handle, (const uint8_t *)buffer, buffer_size)) {
    /* The central may have connected through another client's advertising:
     * take the link, so that its events (disconnection, can send now) come
     * here too. The join fails only when the link has 3 members already
     * (four clients with a GATT service on one link); the write above has
     * reached the script by then. */
    if (!picoruby_btstack_link_join(&picoruby_ble_client, connection_handle)) {
      return ATT_ERROR_INSUFFICIENT_RESOURCES;
    }
    if (con_handle == HCI_CON_HANDLE_INVALID) {
      /* one central at a time: stop our advertising (it may be on again
       * after a previous link went), and start it again when this link
       * goes (adv_wanted stays) */
      picoruby_btstack_unclaim(&picoruby_ble_client, PICORUBY_BTSTACK_PROC_ADV);
    }
    con_handle = connection_handle;
  }
  return 0;
}

static void
synth_state(uint8_t state)
{
  uint8_t p[3] = { BTSTACK_EVENT_STATE, 1, state };
  BLE_push_event(p, sizeof(p));
}

/* An LE connection complete that failed, for a connection setup the
 * script is waiting for (the format BTstack emits: subevent, status,
 * handle, role, peer address type, peer address, interval, latency,
 * timeout, clock accuracy) */
static void
synth_le_connection_failed(uint8_t status)
{
  uint8_t p[21] = { HCI_EVENT_LE_META, 19, HCI_SUBEVENT_LE_CONNECTION_COMPLETE, status,
                    (uint8_t)HCI_CON_HANDLE_INVALID, (uint8_t)(HCI_CON_HANDLE_INVALID >> 8) };
  BLE_push_event(p, sizeof(p));
}

static void
synth_disconnection_complete(hci_con_handle_t handle, uint8_t reason)
{
  uint8_t p[6] = { HCI_EVENT_DISCONNECTION_COMPLETE, 4, 0,
                   (uint8_t)handle, (uint8_t)(handle >> 8), reason };
  BLE_push_event(p, sizeof(p));
}

/* An advertising report for the script. ble_advertising_report.rb needs
 * 14 bytes at least: one with 0 or 1 byte of data is padded with zeros (as
 * the ESP32 port does), its length byte saying the padded size. */
#define ADV_REPORT_MIN 14

static void
push_advertising_report(uint8_t *packet, uint16_t size)
{
  if (size >= ADV_REPORT_MIN) {
    BLE_push_event(packet, size);
    return;
  }
  uint8_t p[ADV_REPORT_MIN] = { 0 };
  memcpy(p, packet, size);
  p[1] = ADV_REPORT_MIN - 2;
  BLE_push_event(p, sizeof(p));
}

/* The events of the BLE class's link and procedures (the owner hands it
 * only those) */
static void
client_event(uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size)
{
  UNUSED(channel);
  if (packet_type != HCI_EVENT_PACKET) return;
  uint8_t type = hci_event_packet_get_type(packet);

  /* the link: made by our advertising or connection setup */
  if (type == HCI_EVENT_META_GAP
      && hci_event_gap_meta_get_subevent_code(packet) == GAP_SUBEVENT_LE_CONNECTION_COMPLETE) {
    bool central = gap_subevent_le_connection_complete_get_role(packet) == HCI_ROLE_MASTER;
    if (gap_subevent_le_connection_complete_get_status(packet) == ERROR_CODE_SUCCESS) {
      con_handle = gap_subevent_le_connection_complete_get_connection_handle(packet);
    }
    if (central) picoruby_ble_central_proc_ended();
    return;
  }
  if (type == HCI_EVENT_DISCONNECTION_COMPLETE) {
    /* only this BLE.new's link: a previous one's teardown forgot its handle */
    if (hci_event_disconnection_complete_get_connection_handle(packet) != con_handle) return;
    con_handle = HCI_CON_HANDLE_INVALID;
    if (role == BLE_ROLE_PERIPHERAL || role == BLE_ROLE_CENTRAL) BLE_push_event(packet, size);
    if (role == BLE_ROLE_PERIPHERAL || role == BLE_ROLE_BROADCASTER) {
      picoruby_ble_peripheral_rearm_adv();
    }
    return;
  }

  switch (role) {
    case BLE_ROLE_PERIPHERAL:
      switch (type) {
        case ATT_EVENT_MTU_EXCHANGE_COMPLETE:
        case ATT_EVENT_CAN_SEND_NOW:
          BLE_push_event(packet, size);
          break;
        default:
          break;
      }
      break;
    case BLE_ROLE_CENTRAL:
      switch (type) {
        case HCI_EVENT_LE_META:
          BLE_push_event(packet, size);
          break;
        case GAP_EVENT_ADVERTISING_REPORT:
          push_advertising_report(packet, size);
          break;
        default:
          break;
      }
      break;
    case BLE_ROLE_OBSERVER:
      if (type == GAP_EVENT_ADVERTISING_REPORT) push_advertising_report(packet, size);
      break;
    default:
      break;
  }
}

/* GATT client queries (the central's): their results come here */
static void
gatt_handler(uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size)
{
  UNUSED(channel);
  if (packet_type != HCI_EVENT_PACKET || role != BLE_ROLE_CENTRAL) return;
  switch (hci_event_packet_get_type(packet)) {
    case GATT_EVENT_QUERY_COMPLETE:
    case GATT_EVENT_SERVICE_QUERY_RESULT:
    case GATT_EVENT_CHARACTERISTIC_QUERY_RESULT:
    case GATT_EVENT_INCLUDED_SERVICE_QUERY_RESULT:
    case GATT_EVENT_ALL_CHARACTERISTIC_DESCRIPTORS_QUERY_RESULT:
    case GATT_EVENT_CHARACTERISTIC_VALUE_QUERY_RESULT:
    case GATT_EVENT_LONG_CHARACTERISTIC_VALUE_QUERY_RESULT:
    case GATT_EVENT_NOTIFICATION:
    case GATT_EVENT_INDICATION:
    case GATT_EVENT_CHARACTERISTIC_DESCRIPTOR_QUERY_RESULT:
    case GATT_EVENT_LONG_CHARACTERISTIC_DESCRIPTOR_QUERY_RESULT:
      BLE_push_event(packet, size);
      break;
    default:
      break;
  }
}

/* --- the BLE class's side of the shared host ---------------------- */

static void
client_ready(void)
{
  if (power_on && power_state != HCI_STATE_WORKING) {
    power_state = HCI_STATE_WORKING;
    synth_state(HCI_STATE_WORKING);
  }
  picoruby_ble_peripheral_rearm_adv();
  picoruby_ble_central_rescan();
}

/* The HCI went down under the BLE class (another client restarted it for
 * a new ATT database): the link is gone; tell the script like a
 * disconnection. Advertising and scanning come back with client_ready. */
static void
client_reset(int reason)
{
  UNUSED(reason);
  hci_con_handle_t h = con_handle;
  con_handle = HCI_CON_HANDLE_INVALID;
  if (h != HCI_CON_HANDLE_INVALID && (role == BLE_ROLE_PERIPHERAL || role == BLE_ROLE_CENTRAL)) {
    synth_disconnection_complete(h, ERROR_CODE_CONNECTION_TERMINATED_BY_LOCAL_HOST);
  }
  /* a connection setup under way is gone with the HCI: the script waits
   * for its result, so tell it the setup failed */
  if (role == BLE_ROLE_CENTRAL && picoruby_ble_central_connect_lost()) {
    synth_le_connection_failed(ERROR_CODE_CONNECTION_TERMINATED_BY_LOCAL_HOST);
  }
}

static void
client_yield(int proc)
{
  if (proc == PICORUBY_BTSTACK_PROC_ADV) picoruby_ble_peripheral_yield();
  else picoruby_ble_central_yield();
}

static void
client_proc_free(int proc)
{
  if (proc == PICORUBY_BTSTACK_PROC_ADV) picoruby_ble_peripheral_rearm_adv();
  else picoruby_ble_central_rescan();
}

/* Stop the BLE class's advertising / scan / connection setup, drop its link */
static void
teardown(void)
{
  picoruby_ble_peripheral_teardown();
  picoruby_ble_central_teardown();
  if (con_handle != HCI_CON_HANDLE_INVALID) gap_disconnect(con_handle);
  /* its disconnection comes later and is not this BLE.new's */
  con_handle = HCI_CON_HANDLE_INVALID;
}

#define HEARTBEAT_PERIOD_MS 1000

static void
heartbeat_handler(struct btstack_timer_source *ts)
{
  BLE_heartbeat();
  // Restart timer
  if (heartbeat_active) {
    btstack_run_loop_set_timer(ts, HEARTBEAT_PERIOD_MS);
    btstack_run_loop_add_timer(ts);
  }
}

static void
heartbeat_enable(bool enable)
{
  /* (only a timer that is in: without the CYW43 up there is no run loop to
   * take it from, and the BLE class ends or fails to start then too) */
  if (heartbeat_active) btstack_run_loop_remove_timer(&heartbeat);
  heartbeat_active = enable;
  if (enable) {
    btstack_run_loop_set_timer(&heartbeat, HEARTBEAT_PERIOD_MS);
    btstack_run_loop_add_timer(&heartbeat);
  }
}

/* Let go of the host (power off, the end of the BLE class) */
static void
let_go(void)
{
  heartbeat_enable(false);
  if (!picoruby_ble_client.held) return;
  teardown();
  picoruby_btstack_release(&picoruby_ble_client);
}

/* The BLE class ends (its VM closes): let go of the shared host */
void
BLE_final(void)
{
  power_on = false;
  power_state = HCI_STATE_OFF;
  let_go();
  picoruby_btstack_set_att_db(&picoruby_ble_client, NULL, NULL, NULL);
  profile = NULL;
  role = BLE_ROLE_NONE;
}

int
BLE_init(const uint8_t *profile_data, int ble_role)
{
  /* The host is shared with other clients (e.g. BLE-MIDI): drop what the
   * previous BLE.new left, but keep holding the host if it does (a BLE.new
   * during a start) */
  teardown();
  role = (enum BLE_role_t)ble_role;
  profile = (role == BLE_ROLE_PERIPHERAL) ? profile_data : NULL;
  /* the owner joins it with the others' databases while the BLE class holds
   * the host, and reads it again whenever they change: the binding keeps it
   * until the next BLE_init or the end */
  picoruby_btstack_set_att_db(&picoruby_ble_client, profile, att_read_callback, att_write_callback);
  heartbeat.process = &heartbeat_handler;
  return 0;
}

void
BLE_hci_power_control(uint8_t power_mode)
{
  if (power_mode == HCI_POWER_ON) {
    power_on = true;
    bool was_working = power_state == HCI_STATE_WORKING;
    if (!was_working) {
      power_state = HCI_STATE_INITIALIZING;
      synth_state(HCI_STATE_INITIALIZING);
    }
    if (!picoruby_ble_client.held) {
      /* calls client_ready at once when the HCI is up already, else the
       * owner does when it is */
      if (picoruby_btstack_acquire(&picoruby_ble_client) != 0) {
        power_on = false;
        power_state = HCI_STATE_OFF;
        synth_state(HCI_STATE_OFF);
        return;
      }
    } else if (was_working) {
      synth_state(HCI_STATE_WORKING);   /* (as BTstack answers a second ON) */
    } else if (picoruby_btstack_ready()) {
      client_ready();
    }
    heartbeat_enable(true);
    return;
  }
  /* OFF / SLEEP: let go; the owner keeps the HCI up for the others */
  power_on = false;
  if (power_state == HCI_STATE_OFF) {
    let_go();
    synth_state(HCI_STATE_OFF);
    return;
  }
  bool sleep = power_mode == HCI_POWER_SLEEP;
  synth_state(sleep ? HCI_STATE_FALLING_ASLEEP : HCI_STATE_HALTING);
  let_go();
  power_state = sleep ? HCI_STATE_SLEEPING : HCI_STATE_OFF;
  synth_state(power_state);
}

void
BLE_gap_local_bd_addr(uint8_t *local_addr)
{
  gap_local_bd_addr(local_addr);
}

void
BLE_read_value_pushed(uint16_t att_handle)
{
  UNUSED(att_handle);
}

/* The GATT client operations go only to links the BLE class is a member
 * of: on a shared host another client's link is not the script's */
static bool
own_link(uint16_t conn_handle)
{
  return picoruby_ble_client.held && picoruby_btstack_link_member(&picoruby_ble_client, conn_handle);
}

uint8_t
BLE_discover_primary_services(uint16_t conn_handle)
{
  if (!own_link(conn_handle)) return ERROR_CODE_UNKNOWN_CONNECTION_IDENTIFIER;
  return gatt_client_discover_primary_services(&gatt_handler, conn_handle);
}

uint8_t
BLE_discover_characteristics_for_service(uint16_t conn_handle, uint16_t start_handle, uint16_t end_handle)
{
  gatt_client_service_t service = {
    .start_group_handle = start_handle,
    .end_group_handle = end_handle,
    .uuid16 = 0,
    .uuid128 = { 0 }
  };
  if (!own_link(conn_handle)) return ERROR_CODE_UNKNOWN_CONNECTION_IDENTIFIER;
  return gatt_client_discover_characteristics_for_service(&gatt_handler, conn_handle, &service);
}

uint8_t
BLE_read_value_of_characteristic_using_value_handle(uint16_t conn_handle, uint16_t value_handle)
{
  if (!own_link(conn_handle)) return ERROR_CODE_UNKNOWN_CONNECTION_IDENTIFIER;
  return gatt_client_read_value_of_characteristic_using_value_handle(&gatt_handler, conn_handle, value_handle);
}

uint8_t
BLE_discover_characteristic_descriptors(uint16_t conn_handle, uint16_t value_handle, uint16_t end_handle)
{
  gatt_client_characteristic_t characteristic = {
    .start_handle = 0,
    .value_handle = value_handle,
    .end_handle = end_handle,
    .properties = 0,
    .uuid16 = 0,
    .uuid128 = { 0 }
  };
  if (!own_link(conn_handle)) return ERROR_CODE_UNKNOWN_CONNECTION_IDENTIFIER;
  return gatt_client_discover_characteristic_descriptors(&gatt_handler, conn_handle, &characteristic);
}

uint8_t
BLE_write_value_of_characteristic_without_response(uint16_t conn_handle, uint16_t value_handle, const uint8_t *data, uint16_t size)
{
  if (!own_link(conn_handle)) return ERROR_CODE_UNKNOWN_CONNECTION_IDENTIFIER;
  return gatt_client_write_value_of_characteristic_without_response(conn_handle, value_handle, size, (uint8_t *)data);
}

uint8_t
BLE_write_characteristic_descriptor_using_descriptor_handle(uint16_t conn_handle, uint16_t descriptor_handle, const uint8_t *data, uint16_t size)
{
  if (!own_link(conn_handle)) return ERROR_CODE_UNKNOWN_CONNECTION_IDENTIFIER;
  return gatt_client_write_characteristic_descriptor_using_descriptor_handle(&gatt_handler, conn_handle, descriptor_handle, size, (uint8_t *)data);
}
