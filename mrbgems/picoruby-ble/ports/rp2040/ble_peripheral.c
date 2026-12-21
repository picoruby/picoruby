#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

#include "../../include/ble.h"
#include "../../include/ble_peripheral.h"

#include "btstack.h"
#include "pico/cyw43_arch.h"
#include "pico/btstack_cyw43.h"
#include "pico/stdlib.h"

#include "ble_common.h"

hci_con_handle_t con_handle;

void
BLE_peripheral_stop_advertise(void)
{
  gap_advertisements_enable(0);
}

/*
 * gap_advertisements_set_data() keeps the pointer and reads the data
 * later from hci_run(). The caller passes the buffer of a Ruby string,
 * which the VM can free after this function returns. Thus, keep a copy
 * here for BTstack.
 */
static uint8_t adv_data_buf[31];

void
BLE_peripheral_advertise(uint8_t *adv_data, size_t adv_data_len, bool connectable)
{
  if (sizeof(adv_data_buf) < adv_data_len) {
    printf("BLE: advertising data of %lu bytes exceeds %u, not advertised\n",
           (unsigned long)adv_data_len, (unsigned)sizeof(adv_data_buf));
    return;
  }
  memcpy(adv_data_buf, adv_data, adv_data_len);
  // setup advertisements
  uint16_t adv_int_min = 800;
  uint16_t adv_int_max = 800;
  uint8_t adv_type = connectable ? 0 : 2;
  uint8_t channel_map = 0x07; // Use all three broadcast channels.
  uint8_t filter_policy = 0x00; // None.
  bd_addr_t null_addr;
  memset(null_addr, 0, 6);
  gap_advertisements_set_params(adv_int_min, adv_int_max, adv_type, 0, null_addr, channel_map, filter_policy);
  gap_advertisements_set_data((uint8_t)adv_data_len, adv_data_buf);
  gap_advertisements_enable(1);
}

void
BLE_peripheral_notify(uint16_t att_handle)
{
  BLE_read_value_t read_value = { .att_handle = att_handle, .data = NULL, .size = 0 };
  if (BLE_read_data(&read_value) < 0) return;
  if (read_value.size == 0) return;
  att_server_notify(con_handle, att_handle, read_value.data, read_value.size);
}

void
BLE_peripheral_request_can_send_now_event(void)
{
  att_server_request_can_send_now_event(con_handle);
}

