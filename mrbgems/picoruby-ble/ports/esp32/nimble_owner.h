#ifndef PICORUBY_NIMBLE_OWNER_H_
#define PICORUBY_NIMBLE_OWNER_H_

#include <stdint.h>
#include <stdbool.h>

#include "host/ble_att.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef int (*picoruby_nimble_setup_fn)(void);

#define GATT_EVENT_PAYLOAD_OFFSET 8
#define PICORUBY_NIMBLE_EVT_MAX (GATT_EVENT_PAYLOAD_OFFSET + 4 + BLE_ATT_MTU_MAX)

int picoruby_nimble_start(picoruby_nimble_setup_fn setup);
int picoruby_nimble_stop(void);
bool picoruby_nimble_started(void);
uint8_t picoruby_nimble_own_addr_type(void);
void picoruby_nimble_enqueue_event(const uint8_t *pkt, uint16_t len);
void picoruby_nimble_reset_events(void);
int picoruby_nimble_enqueue_write(uint16_t conn, uint16_t ruby_handle, const uint8_t *data, uint16_t len);
void picoruby_nimble_reset_writes(void);
void picoruby_nimble_heartbeat_enable(bool enable);
void picoruby_nimble_pump(void);
void picoruby_nimble_attach_vm(void);

#ifdef __cplusplus
}
#endif

#endif /* PICORUBY_NIMBLE_OWNER_H_ */
