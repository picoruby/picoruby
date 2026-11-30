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
void picoruby_ble_gatts_register_cb(struct ble_gatt_register_ctxt *ctxt, void *arg);
uint16_t picoruby_ble_handle_r2n(uint16_t ruby_handle);
void picoruby_ble_refresh_read_mirrors(void);
void picoruby_ble_peripheral_rearm_adv(void);

#ifdef __cplusplus
}
#endif

#endif /* BLE_COMMON_DEFINED_H_ */
