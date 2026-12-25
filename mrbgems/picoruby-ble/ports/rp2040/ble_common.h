#ifndef BLE_COMMON_DEFINED_H_
#define BLE_COMMON_DEFINED_H_

#include <stdint.h>
#include <stdbool.h>

#include "btstack.h"
#include "btstack_owner.h"

#ifdef __cplusplus
extern "C" {
#endif

/* The BLE class's link (HCI_CON_HANDLE_INVALID: none). On the shared host
 * the handle may come back as another client's connection, so it is
 * forgotten when the link goes. */
extern hci_con_handle_t con_handle;

/* The BLE class's client of the shared host (btstack_owner.h) */
extern picoruby_btstack_client_t picoruby_ble_client;

/* The HCI is up for the BLE class (between its power on and off) */
bool picoruby_ble_powered(void);

/* ble_peripheral.c */
void picoruby_ble_peripheral_rearm_adv(void);
void picoruby_ble_peripheral_teardown(void);
void picoruby_ble_peripheral_yield(void);

/* ble_central.c */
void picoruby_ble_central_rescan(void);
void picoruby_ble_central_teardown(void);
void picoruby_ble_central_yield(void);
/* The connection setup ended (connected or not) */
void picoruby_ble_central_proc_ended(void);
/* The HCI went down: true when a connection setup was under way (and is
 * forgotten now) */
bool picoruby_ble_central_connect_lost(void);

#ifdef __cplusplus
}
#endif

#endif /* BLE_COMMON_DEFINED_H_ */
