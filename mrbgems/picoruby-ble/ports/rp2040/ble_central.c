#include <stdint.h>
#include <stdbool.h>
#include <string.h>

#include "../../include/ble.h"
#include "../../include/ble_central.h"

#include "btstack.h"
#include "pico/cyw43_arch.h"
#include "pico/btstack_cyw43.h"
#include "pico/stdlib.h"

#include "ble_common.h"

/* Scanning and connection setup are claimed from the shared host
 * (btstack_owner.h); the BLE class has priority over BLE-MIDI's scans. */
static uint8_t scan_type_ = 0;
static uint16_t scan_interval_ = 0x60;
static uint16_t scan_window_ = 0x30;
static uint8_t scanning_filter_policy_ = 0;
static bool scan_wanted = false;
/* A connection setup of ours is under way: its connection complete event
 * has not come yet */
static bool connect_pending = false;

/**
 * @brief Set parameters for LE Scan
 * @param scan_type 0 = passive, 1 = active
 * @param scan_interval range 0x0004..0x4000, unit 0.625 ms
 * @param scan_window range 0x0004..0x4000, unit 0.625 ms
 * @param scanning_filter_policy 0 = all devices, 1 = all from whitelist
 */
void
BLE_central_set_scan_params(uint8_t scan_type, uint16_t scan_interval, uint16_t scan_window, uint8_t scanning_filter_policy) {
  scan_type_ = scan_type;
  scan_interval_ = scan_interval;
  scan_window_ = scan_window;
  scanning_filter_policy_ = scanning_filter_policy;
}

static void
scan_start(void)
{
  if (!scan_wanted || !picoruby_ble_powered() || !picoruby_btstack_ready()) return;
  if (picoruby_btstack_connecting(&picoruby_ble_client)) return;   /* after the setup */
  if (!picoruby_btstack_claim(&picoruby_ble_client, PICORUBY_BTSTACK_PROC_CENTRAL)) return;
  picoruby_btstack_scan(&picoruby_ble_client, false);   /* ours, with new parameters */
  gap_set_scan_params(scan_type_, scan_interval_, scan_window_, scanning_filter_policy_);
  picoruby_btstack_scan(&picoruby_ble_client, true);
}

void
BLE_central_start_scan(void){
  scan_wanted = true;
  scan_start();
}

void
BLE_central_stop_scan(void){
  scan_wanted = false;
  picoruby_btstack_scan(&picoruby_ble_client, false);
  if (!picoruby_btstack_connecting(&picoruby_ble_client)) {
    picoruby_btstack_unclaim(&picoruby_ble_client, PICORUBY_BTSTACK_PROC_CENTRAL);
  }
}

/* The connection setup ended (connected or not) */
void
picoruby_ble_central_proc_ended(void)
{
  connect_pending = false;
  if (scan_wanted) {
    scan_start();                 /* the setup turned the scan off */
  } else {
    picoruby_btstack_unclaim(&picoruby_ble_client, PICORUBY_BTSTACK_PROC_CENTRAL);
  }
}

/* After the HCI came up, or the procedure was free again */
void
picoruby_ble_central_rescan(void)
{
  scan_start();
}

/* The owner stopped our scan / connection setup for a client of higher
 * priority */
void
picoruby_ble_central_yield(void)
{
}

/* The HCI went down (picoruby_ble_client's on_reset): a connection setup
 * under way is gone without its event. true when there was one. */
bool
picoruby_ble_central_connect_lost(void)
{
  bool was = connect_pending;
  connect_pending = false;
  return was;
}

void
picoruby_ble_central_teardown(void)
{
  scan_wanted = false;
  connect_pending = false;
  picoruby_btstack_unclaim(&picoruby_ble_client, PICORUBY_BTSTACK_PROC_CENTRAL);
}

uint8_t
BLE_central_gap_connect(const uint8_t *addr, uint8_t addr_type)
{
  if (!picoruby_btstack_claim(&picoruby_ble_client, PICORUBY_BTSTACK_PROC_CENTRAL)) {
    return ERROR_CODE_COMMAND_DISALLOWED;
  }
  uint16_t conn_scan_interval = 60000 / 625;
  uint16_t conn_scan_window = 30000 / 625;
  uint16_t conn_interval_min = 10000 / 1250;
  uint16_t conn_interval_max = 30000 / 1250;
  uint16_t conn_latency = 4;
  uint16_t supervision_timeout = 7200 / 10; // default = 720
  uint16_t min_ce_length = 10000 / 625;
  uint16_t max_ce_length = 30000 / 625;

  gap_set_connection_parameters(conn_scan_interval, conn_scan_window, conn_interval_min, conn_interval_max, conn_latency, supervision_timeout, min_ce_length, max_ce_length);

  bd_addr_t peer;
  memcpy(peer, addr, 6);
  uint8_t rc = picoruby_btstack_connect(&picoruby_ble_client, peer, (bd_addr_type_t)addr_type);
  if (rc == ERROR_CODE_SUCCESS) {
    connect_pending = true;
  } else if (scan_wanted) {
    /* picoruby_btstack_connect turned a scan of ours off before BTstack
     * refused the connection: no setup will end to bring it back */
    scan_start();
  } else {
    picoruby_btstack_unclaim(&picoruby_ble_client, PICORUBY_BTSTACK_PROC_CENTRAL);
  }
  return rc;
}
