#include "nimble_owner.h"
#include "ble_common.h"

#include <string.h>

#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "freertos/semphr.h"
#include "esp_timer.h"
#include "esp_log.h"
#include "nvs_flash.h"

static const char *TAG = "prb_ble_evq";

#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "host/ble_hs.h"
#include "host/util/util.h"

#include "../../include/ble.h"

#define EVQ_DEPTH 16
#define EVQ_PKT_MAX PICORUBY_NIMBLE_EVT_MAX
#define WRQ_DEPTH 16
#define WRQ_PKT_MAX BLE_ATT_ATTR_MAX_LEN
#define HEARTBEAT_PERIOD_US (1000 * 1000)
#define SYNC_TIMEOUT_TICKS pdMS_TO_TICKS(2000)

typedef struct {
  uint16_t len;
  uint8_t data[EVQ_PKT_MAX];
} evq_entry_t;

static evq_entry_t evq[EVQ_DEPTH];
static int evq_head = 0;
static int evq_count = 0;
static uint32_t evq_dropped = 0;
static portMUX_TYPE evq_mux = portMUX_INITIALIZER_UNLOCKED;

typedef struct {
  uint16_t conn;
  uint16_t ruby_handle;
  uint16_t len;
  uint8_t data[WRQ_PKT_MAX];
} wrq_entry_t;

static wrq_entry_t wrq[WRQ_DEPTH];
static int wrq_head = 0;
static int wrq_count = 0;
static uint32_t wrq_dropped = 0;
static portMUX_TYPE wrq_mux = portMUX_INITIALIZER_UNLOCKED;

static bool started = false;
static uint8_t own_addr_type = BLE_OWN_ADDR_PUBLIC;
static SemaphoreHandle_t sync_sem = NULL;
static esp_timer_handle_t heartbeat_timer = NULL;
static bool heartbeat_pending = false;
static portMUX_TYPE heartbeat_mux = portMUX_INITIALIZER_UNLOCKED;

static void
heartbeat_mark_pending(void)
{
  taskENTER_CRITICAL(&heartbeat_mux);
  heartbeat_pending = true;
  taskEXIT_CRITICAL(&heartbeat_mux);
}

static bool
heartbeat_take_pending(void)
{
  taskENTER_CRITICAL(&heartbeat_mux);
  bool pending = heartbeat_pending;
  heartbeat_pending = false;
  taskEXIT_CRITICAL(&heartbeat_mux);
  return pending;
}

void
picoruby_nimble_enqueue_event(const uint8_t *pkt, uint16_t len)
{
  if (len > EVQ_PKT_MAX) {
    ESP_LOGE(TAG, "event of %u bytes exceeds %d, dropped", (unsigned)len, EVQ_PKT_MAX);
    return;
  }
  taskENTER_CRITICAL(&evq_mux);
  if (evq_count >= EVQ_DEPTH) {
    evq_dropped++;
    uint32_t dropped = evq_dropped;
    taskEXIT_CRITICAL(&evq_mux);
    ESP_LOGW(TAG, "event queue full (depth=%d), dropping newest; total dropped=%lu",
             EVQ_DEPTH, (unsigned long)dropped);
    return;
  }
  int slot = (evq_head + evq_count) % EVQ_DEPTH;
  evq_count++;
  evq[slot].len = len;
  memcpy(evq[slot].data, pkt, len);
  taskEXIT_CRITICAL(&evq_mux);
}

void
picoruby_nimble_reset_events(void)
{
  taskENTER_CRITICAL(&evq_mux);
  evq_head = 0;
  evq_count = 0;
  taskEXIT_CRITICAL(&evq_mux);
  heartbeat_take_pending();
}

int
picoruby_nimble_enqueue_write(uint16_t conn, uint16_t ruby_handle, const uint8_t *data, uint16_t len)
{
  if (ruby_handle == 0 || len == 0 || len > WRQ_PKT_MAX) return -1;
  taskENTER_CRITICAL(&wrq_mux);
  if (wrq_count >= WRQ_DEPTH) {
    wrq_dropped++;
    uint32_t dropped = wrq_dropped;
    taskEXIT_CRITICAL(&wrq_mux);
    ESP_LOGW(TAG, "write queue full (depth=%d), dropping; total dropped=%lu",
             WRQ_DEPTH, (unsigned long)dropped);
    return -1;
  }
  int slot = (wrq_head + wrq_count) % WRQ_DEPTH;
  wrq_count++;
  wrq[slot].conn = conn;
  wrq[slot].ruby_handle = ruby_handle;
  wrq[slot].len = len;
  memcpy(wrq[slot].data, data, len);
  taskEXIT_CRITICAL(&wrq_mux);
  return 0;
}

void
picoruby_nimble_reset_writes(void)
{
  taskENTER_CRITICAL(&wrq_mux);
  wrq_head = 0;
  wrq_count = 0;
  taskEXIT_CRITICAL(&wrq_mux);
}

static void
flush_writes(void)
{
  static uint8_t buf[WRQ_PKT_MAX];
  for (;;) {
    uint16_t conn;
    uint16_t handle;
    uint16_t len;
    taskENTER_CRITICAL(&wrq_mux);
    if (wrq_count == 0) {
      taskEXIT_CRITICAL(&wrq_mux);
      return;
    }
    conn = wrq[wrq_head].conn;
    handle = wrq[wrq_head].ruby_handle;
    len = wrq[wrq_head].len;
    memcpy(buf, wrq[wrq_head].data, len);
    taskEXIT_CRITICAL(&wrq_mux);
    if (picoruby_ble_peripheral_deliver_write(conn, handle, buf, len) != 0) return;
    taskENTER_CRITICAL(&wrq_mux);
    wrq_head = (wrq_head + 1) % WRQ_DEPTH;
    wrq_count--;
    taskEXIT_CRITICAL(&wrq_mux);
  }
}

static void
drain_events(void)
{
  static uint8_t buf[EVQ_PKT_MAX];
  for (;;) {
    uint16_t len;
    taskENTER_CRITICAL(&evq_mux);
    if (evq_count == 0) {
      taskEXIT_CRITICAL(&evq_mux);
      return;
    }
    len = evq[evq_head].len;
    memcpy(buf, evq[evq_head].data, len);
    evq_head = (evq_head + 1) % EVQ_DEPTH;
    evq_count--;
    taskEXIT_CRITICAL(&evq_mux);
    BLE_push_event(buf, len);
  }
}

static void
heartbeat_timer_cb(void *arg)
{
  (void)arg;
  heartbeat_mark_pending();
}

void
picoruby_nimble_pump(void)
{
  flush_writes();
  picoruby_ble_refresh_read_mirrors();
  drain_events();
  if (heartbeat_take_pending()) BLE_heartbeat();
}

void
picoruby_nimble_heartbeat_enable(bool enable)
{
  if (heartbeat_timer == NULL) return;
  esp_timer_stop(heartbeat_timer);
  if (enable) esp_timer_start_periodic(heartbeat_timer, HEARTBEAT_PERIOD_US);
}

static void
on_sync(void)
{
  ble_hs_util_ensure_addr(0);
  if (ble_hs_id_infer_auto(0, &own_addr_type) != 0) {
    own_addr_type = 0;
  }
  if (sync_sem) xSemaphoreGive(sync_sem);
}

static void
on_reset(int reason)
{
  (void)reason;
}

static void
host_task(void *param)
{
  (void)param;
  nimble_port_run();
  nimble_port_freertos_deinit();
}

static void
ensure_timers(void)
{
  if (heartbeat_timer == NULL) {
    const esp_timer_create_args_t hargs = {
      .callback = heartbeat_timer_cb,
      .name = "prb_ble_hb",
    };
    esp_timer_create(&hargs, &heartbeat_timer);
  }
}

int
picoruby_nimble_start(picoruby_nimble_setup_fn setup)
{
  if (started) return 0;

  esp_err_t err = nvs_flash_init();
  if (err == ESP_ERR_NVS_NO_FREE_PAGES || err == ESP_ERR_NVS_NEW_VERSION_FOUND) {
    nvs_flash_erase();
    err = nvs_flash_init();
  }
  if (err != ESP_OK) {
    ESP_LOGE(TAG, "nvs_flash_init failed: %d", err);
    return -1;
  }

  esp_err_t port_err = nimble_port_init();
  if (port_err != ESP_OK) {
    ESP_LOGE(TAG, "nimble_port_init failed: %d", port_err);
    return -1;
  }

  ble_hs_cfg.sync_cb = on_sync;
  ble_hs_cfg.reset_cb = on_reset;
  ble_hs_cfg.gatts_register_cb = picoruby_ble_gatts_register_cb;
  ble_hs_cfg.sm_io_cap = BLE_HS_IO_NO_INPUT_OUTPUT;
  ble_hs_cfg.sm_bonding = 0;
  ble_hs_cfg.sm_mitm = 0;
  ble_hs_cfg.sm_sc = 0;

  if (setup && setup() != 0) {
    ESP_LOGE(TAG, "GATT service registration failed");
    nimble_port_deinit();
    return -1;
  }

  ensure_timers();
  picoruby_nimble_attach_vm();
  picoruby_nimble_reset_events();
  picoruby_nimble_reset_writes();

  if (sync_sem == NULL) sync_sem = xSemaphoreCreateBinary();
  nimble_port_freertos_init(host_task);

  if (xSemaphoreTake(sync_sem, SYNC_TIMEOUT_TICKS) != pdTRUE) {
    ESP_LOGE(TAG, "NimBLE host did not sync");
    nimble_port_stop();
    nimble_port_deinit();
    return -1;
  }

  started = true;
  return 0;
}

int
picoruby_nimble_stop(void)
{
  if (!started) return 0;
  picoruby_nimble_heartbeat_enable(false);
  ble_gap_adv_stop();
  ble_gap_disc_cancel();
  nimble_port_stop();
  nimble_port_deinit();
  started = false;
  return 0;
}

bool
picoruby_nimble_started(void)
{
  return started;
}

uint8_t
picoruby_nimble_own_addr_type(void)
{
  return own_addr_type;
}
