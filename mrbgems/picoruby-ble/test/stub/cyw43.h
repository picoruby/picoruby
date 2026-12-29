#ifndef BLE_TEST_CYW43_H_
#define BLE_TEST_CYW43_H_
#include <stdbool.h>
typedef struct { bool up; } cyw43_t;
extern cyw43_t cyw43_state;
static inline bool cyw43_is_initialized(cyw43_t *self) { return self->up; }
#endif
