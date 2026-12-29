#include <stdint.h>
#include <stdbool.h>
#include <string.h>

#include "../../include/ble.h"
#include "../../include/ble_peripheral.h"

#include "host/ble_hs.h"
#include "host/ble_gap.h"
#include "host/ble_gatt.h"
#include "host/ble_hs_mbuf.h"
#include "freertos/FreeRTOS.h"
#include "esp_log.h"

#include "ble_common.h"
#include "nimble_owner.h"

static uint16_t con_handle = 0xffff;

int
picoruby_ble_peripheral_deliver_write(uint16_t conn, uint16_t att_handle, const uint8_t *data, uint16_t len)
{
  if (0 == BLE_write_data(att_handle, data, len)) {
    con_handle = conn;
    return 0;
  }
  return -1;
}

/* The link `conn` is gone (0xffff: whichever it was). On the shared host
 * the handle may come back as another client's connection. */
void
picoruby_ble_peripheral_conn_gone(uint16_t conn)
{
  if (conn == 0xffff || conn == con_handle) con_handle = 0xffff;
}

#define ADV_INTERVAL_0625MS 800

static uint8_t adv_data_buf[31];
static uint8_t adv_data_len = 0;
static bool adv_connectable = false;
static bool adv_wanted = false;
static portMUX_TYPE adv_mux = portMUX_INITIALIZER_UNLOCKED;

/* Advertising is claimed from the shared host (nimble_owner.h); the BLE
 * class has priority, so a BLE-MIDI device's advertising pauses for it. */
static int
adv_start_locked(void)
{
  if (!picoruby_nimble_claim(NULL, PICORUBY_NIMBLE_PROC_ADV)) return BLE_HS_EBUSY;
  if (ble_gap_adv_active()) ble_gap_adv_stop();   /* ours, restarted with new data */
  uint8_t data[sizeof(adv_data_buf)];
  taskENTER_CRITICAL(&adv_mux);
  uint8_t len = adv_data_len;
  bool connectable = adv_connectable;
  memcpy(data, adv_data_buf, len);
  taskEXIT_CRITICAL(&adv_mux);
  struct ble_gap_adv_params params;
  memset(&params, 0, sizeof(params));
  params.conn_mode = connectable ? BLE_GAP_CONN_MODE_UND : BLE_GAP_CONN_MODE_NON;
  params.disc_mode = BLE_GAP_DISC_MODE_GEN;
  params.itvl_min = ADV_INTERVAL_0625MS;
  params.itvl_max = ADV_INTERVAL_0625MS;
  int rc = ble_gap_adv_set_data(data, len);
  /* The controller keeps the scan response of whoever advertised before
   * on the shared host (a BLE-MIDI device puts its name there), and
   * scanners show that name over ours. The BLE class has no scan
   * response: send an empty one. */
  if (rc == 0) rc = ble_gap_adv_rsp_set_data(NULL, 0);
  if (rc == 0) {
    rc = ble_gap_adv_start(picoruby_nimble_own_addr_type(), NULL, BLE_HS_FOREVER,
                           &params, picoruby_ble_gap_event, picoruby_ble_gap_arg());
  }
  if (rc != 0) {
    ESP_LOGE("prb_ble_evq", "advertising did not start: %d", rc);
    picoruby_nimble_unclaim(NULL, PICORUBY_NIMBLE_PROC_ADV);
  }
  return rc;
}

static int
adv_start(void)
{
  picoruby_nimble_proc_lock();
  int rc = adv_start_locked();
  picoruby_nimble_proc_unlock();
  return rc;
}

void
BLE_peripheral_advertise(uint8_t *adv_data, size_t adv_data_len_in, bool connectable)
{
  if (adv_data_len_in > sizeof(adv_data_buf)) {
    ESP_LOGE("prb_ble_evq", "advertising data of %lu bytes exceeds %u, not advertised",
             (unsigned long)adv_data_len_in, (unsigned)sizeof(adv_data_buf));
    return;
  }
  taskENTER_CRITICAL(&adv_mux);
  memcpy(adv_data_buf, adv_data, adv_data_len_in);
  adv_data_len = (uint8_t)adv_data_len_in;
  adv_connectable = connectable;
  adv_wanted = true;
  taskEXIT_CRITICAL(&adv_mux);
  adv_start();
}

void
BLE_peripheral_stop_advertise(void)
{
  taskENTER_CRITICAL(&adv_mux);
  adv_wanted = false;
  taskEXIT_CRITICAL(&adv_mux);
  picoruby_nimble_proc_lock();
  if (picoruby_nimble_holds(NULL, PICORUBY_NIMBLE_PROC_ADV)) {
    ble_gap_adv_stop();
    picoruby_nimble_unclaim(NULL, PICORUBY_NIMBLE_PROC_ADV);
  }
  picoruby_nimble_proc_unlock();
}

/* NimBLE ended the advertising (a central connected, or it completed) */
void
picoruby_ble_peripheral_adv_ended(void)
{
  picoruby_nimble_unclaim(NULL, PICORUBY_NIMBLE_PROC_ADV);
}

void
picoruby_ble_peripheral_rearm_adv(void)
{
  taskENTER_CRITICAL(&adv_mux);
  bool wanted = adv_wanted;
  taskEXIT_CRITICAL(&adv_mux);
  if (wanted) adv_start();
}

void
BLE_peripheral_notify(uint16_t att_handle)
{
  BLE_read_value_t read_value = { .att_handle = att_handle, .data = NULL, .size = 0 };
  if (BLE_read_data(&read_value) < 0) return;
  if (read_value.size == 0) return;
  uint16_t nimble_handle = picoruby_ble_handle_r2n(att_handle);
  if (nimble_handle == 0 || con_handle == 0xffff) return;
  struct os_mbuf *om = ble_hs_mbuf_from_flat(read_value.data, read_value.size);
  if (om == NULL) return;
  ble_gatts_notify_custom(con_handle, nimble_handle, om);
}

void
BLE_peripheral_request_can_send_now_event(void)
{
  if (!picoruby_ble_role_peripheral()) return;
  if (con_handle == 0xffff || ble_gap_conn_find(con_handle, NULL) != 0) return;
  uint8_t p[2] = { EVT_ATT_CAN_SEND_NOW, 0 };
  picoruby_nimble_enqueue_event(p, sizeof(p));
}
