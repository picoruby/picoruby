#ifndef BLE_COMMON_DEFINED_H_
#define BLE_COMMON_DEFINED_H_

#include <stdint.h>
#include <stdbool.h>

#include "host/ble_gap.h"
#include "host/ble_gatt.h"

#ifdef __cplusplus
extern "C" {
#endif

int picoruby_ble_peripheral_deliver_write(uint16_t conn, uint16_t att_handle, const uint8_t *data, uint16_t len);
bool picoruby_ble_role_peripheral(void);

#define EVT_ATT_CAN_SEND_NOW 0xB7

int picoruby_ble_gap_event(struct ble_gap_event *event, void *arg);
/* The `arg` for ble_gap_adv_start / ble_gap_disc / ble_gap_connect: the
 * generation of this BLE.new, which tells its events from a previous one's.
 * Read it under the procedure lock. */
void *picoruby_ble_gap_arg(void);
void picoruby_ble_gatts_register_cb(struct ble_gatt_register_ctxt *ctxt, void *arg);
uint16_t picoruby_ble_handle_r2n(uint16_t ruby_handle);
void picoruby_ble_peripheral_rearm_adv(void);

/* The BLE class's side of the shared host (nimble_owner.c) */
void picoruby_ble_on_sync(void);
void picoruby_ble_on_reset(int reason);
/* Stop the BLE class's advertising / scan / connection setup, drop its link */
void picoruby_ble_teardown(void);
/* Advertising / scan ended on their own (connected, completed) */
void picoruby_ble_peripheral_adv_ended(void);
/* The link `conn` is gone (0xffff: any): stop notifying it */
void picoruby_ble_peripheral_conn_gone(uint16_t conn);
bool picoruby_ble_central_connecting(void);
void picoruby_ble_central_proc_ended(void);
bool picoruby_ble_central_rescan(void);
void picoruby_ble_central_teardown(void);

#ifdef __cplusplus
}
#endif

#endif /* BLE_COMMON_DEFINED_H_ */
