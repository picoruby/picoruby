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

hci_con_handle_t con_handle = HCI_CON_HANDLE_INVALID;

/*
 * gap_advertisements_set_data() keeps the pointer and reads the data
 * later from hci_run(). The caller passes the buffer of a Ruby string,
 * which the VM can free after this function returns. Thus, keep a copy
 * here for BTstack.
 */
static uint8_t adv_data_buf[31];
static uint8_t adv_data_len;
static bool adv_connectable;
/* Advertising asked for (BLE_peripheral_advertise), until stopped. It runs
 * while the BLE class has the HCI up and holds the advertising (claimed from
 * the shared host, where the BLE class has priority: a BLE-MIDI device's
 * advertising pauses for it). */
static bool adv_wanted;
/* The controller keeps the scan response of whoever advertised before on
 * the shared host (a BLE-MIDI device puts its name there), and scanners
 * show that name over ours. The BLE class has no scan response: send an
 * empty one. */
static uint8_t empty_scan_response[1];

static void
adv_start(void)
{
  if (!adv_wanted || !picoruby_ble_powered() || !picoruby_btstack_ready()) return;
  if (con_handle != HCI_CON_HANDLE_INVALID) return;   /* one link (as before) */
  if (!picoruby_btstack_claim(&picoruby_ble_client, PICORUBY_BTSTACK_PROC_ADV)) return;
  picoruby_btstack_advertise(&picoruby_ble_client, false);   /* ours, restarted with new data */
  uint16_t adv_int_min = 800;
  uint16_t adv_int_max = 800;
  uint8_t adv_type = adv_connectable ? 0 : 2;
  uint8_t channel_map = 0x07; // Use all three broadcast channels.
  uint8_t filter_policy = 0x00; // None.
  bd_addr_t null_addr;
  memset(null_addr, 0, 6);
  gap_advertisements_set_params(adv_int_min, adv_int_max, adv_type, 0, null_addr, channel_map, filter_policy);
  gap_advertisements_set_data(adv_data_len, adv_data_buf);
  gap_scan_response_set_data(0, empty_scan_response);
  picoruby_btstack_advertise(&picoruby_ble_client, true);
}

void
BLE_peripheral_advertise(uint8_t *adv_data, size_t adv_data_len_in, bool connectable)
{
  if (sizeof(adv_data_buf) < adv_data_len_in) {
    printf("BLE: advertising data of %lu bytes exceeds %u, not advertised\n",
           (unsigned long)adv_data_len_in, (unsigned)sizeof(adv_data_buf));
    return;
  }
  memcpy(adv_data_buf, adv_data, adv_data_len_in);
  adv_data_len = (uint8_t)adv_data_len_in;
  adv_connectable = connectable;
  adv_wanted = true;
  adv_start();
}

void
BLE_peripheral_stop_advertise(void)
{
  adv_wanted = false;
  picoruby_btstack_unclaim(&picoruby_ble_client, PICORUBY_BTSTACK_PROC_ADV);
}

/* After the HCI came up, a link went, or the advertising was free again */
void
picoruby_ble_peripheral_rearm_adv(void)
{
  adv_start();
}

/* The owner stopped our advertising for a client of higher priority: it
 * comes back with proc_free */
void
picoruby_ble_peripheral_yield(void)
{
}

/* Stop advertising and forget it (a new BLE.new, the HCI off) */
void
picoruby_ble_peripheral_teardown(void)
{
  BLE_peripheral_stop_advertise();
}

void
BLE_peripheral_notify(uint16_t att_handle)
{
  BLE_read_value_t read_value = { .att_handle = att_handle, .data = NULL, .size = 0 };
  if (BLE_read_data(&read_value) < 0) return;
  if (read_value.size == 0) return;
  uint16_t handle = picoruby_btstack_att_handle(&picoruby_ble_client, att_handle);
  if (handle == 0 || con_handle == HCI_CON_HANDLE_INVALID) return;
  att_server_notify(con_handle, handle, read_value.data, read_value.size);
}

void
BLE_peripheral_request_can_send_now_event(void)
{
  if (con_handle == HCI_CON_HANDLE_INVALID) return;
  picoruby_btstack_request_can_send_now(&picoruby_ble_client, con_handle);
}
