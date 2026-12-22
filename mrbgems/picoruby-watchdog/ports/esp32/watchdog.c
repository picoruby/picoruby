#include "esp_task_wdt.h"

#include "../../include/watchdog.h"

static bool subscribed = false;

int
Watchdog_enable(uint32_t delay_ms, bool pause_on_debug)
{
  esp_task_wdt_config_t twdt_config = {
    .timeout_ms = delay_ms,
    .trigger_panic = pause_on_debug,
  };
  esp_task_wdt_init(&twdt_config);
  if (!subscribed && esp_task_wdt_add(NULL) == ESP_OK) {
    subscribed = true;
  }
  return WATCHDOG_ERROR_NONE;
}

int
Watchdog_disable(void)
{
  if (subscribed) {
    esp_task_wdt_delete(NULL);
    subscribed = false;
  }
  esp_task_wdt_deinit();
  return WATCHDOG_ERROR_NONE;
}

void
Watchdog_reboot(uint32_t delay_ms)
{
  vTaskDelay(pdMS_TO_TICKS(delay_ms));
  esp_restart();
}

void
Watchdog_start_tick(uint32_t cycles)
{
  /* Not implemented */
}

void
Watchdog_update(void)
{
  esp_task_wdt_reset();
}

bool
Watchdog_caused_reboot(void)
{
  return esp_reset_reason() == ESP_RST_TASK_WDT;
}

bool
Watchdog_enable_caused_reboot(void)
{
  /* Not implemented */
  return false;
}

uint32_t
Watchdog_get_count(void)
{
  /* Not implemented */
  return 0;
}
