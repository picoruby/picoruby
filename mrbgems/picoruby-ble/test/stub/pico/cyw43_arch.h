#ifndef BLE_TEST_CYW43_ARCH_H_
#define BLE_TEST_CYW43_ARCH_H_
#include <stdint.h>
#include <stdbool.h>
typedef struct { int unused; } async_context_t;
typedef struct async_when_pending_worker {
  void (*do_work)(async_context_t *context, struct async_when_pending_worker *worker);
  bool work_pending;
} async_when_pending_worker_t;
async_context_t *cyw43_arch_async_context(void);
bool async_context_add_when_pending_worker(async_context_t *context, async_when_pending_worker_t *worker);
void async_context_set_work_pending(async_context_t *context, async_when_pending_worker_t *worker);
#endif
