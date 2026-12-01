#ifndef BLE_PERIPHERAL_DEFINED_H_
#define BLE_PERIPHERAL_DEFINED_H_

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/* adv_data_len is size_t so that the length of a long Ruby string is not
 * cut to its low 8 bits. The port refuses data over 31 bytes. */
void BLE_peripheral_advertise(uint8_t *adv_data, size_t adv_data_len, bool connectable);
void BLE_peripheral_stop_advertise(void);
void BLE_peripheral_notify(uint16_t att_handle);
void BLE_peripheral_request_can_send_now_event(void);

#ifdef __cplusplus
}
#endif

#endif /* BLE_PERIPHERAL_DEFINED_H_ */

