/*
 * nRF52 port: UARTE0 and UARTE1, the peripheral UARTs, not the console.
 * The receiver is a one-byte DMA re-armed by the ENDRX_STARTRX shortcut,
 * so every character raises an interrupt; the README gives the limits.
 */

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <string.h>

#include "nrf.h"
#include "nrf_gpio.h"
#include "nrf_uarte.h"

#include "../../include/uart.h"

#define PICORB_UART_NRF52_UARTE0 0
#define PICORB_UART_NRF52_UARTE1 1
#define UART_INSTANCE_COUNT      2

#define UART_TX_CHUNK_MAX 64u

static NRF_UARTE_Type *const instances[UART_INSTANCE_COUNT] = {
  NRF_UARTE0, NRF_UARTE1
};

static const IRQn_Type irq_numbers[UART_INSTANCE_COUNT] = {
  UARTE0_UART0_IRQn, UARTE1_IRQn
};

/* One landing byte per unit; EasyDMA writes it. */
static volatile uint8_t rx_byte[UART_INSTANCE_COUNT];

/* EasyDMA cannot read flash, and the glue passes RSTRING_PTR() through. */
static uint8_t tx_chunk[UART_INSTANCE_COUNT][UART_TX_CHUNK_MAX];

static bool opened[UART_INSTANCE_COUNT];
static uint32_t txd_of[UART_INSTANCE_COUNT];
static uint32_t rxd_of[UART_INSTANCE_COUNT];
static bool producer_started[UART_INSTANCE_COUNT];
static uint32_t current_baudrate[UART_INSTANCE_COUNT];

static void
drain_rx(int unit_num)
{
  NRF_UARTE_Type *uarte = instances[unit_num];
  RingBuffer *rx = UART_unit_rx(unit_num);
  bool stored = false;

  while (nrf_uarte_event_check(uarte, NRF_UARTE_EVENT_ENDRX)) {
    /* Read before clearing, or a byte landing in between is read twice. */
    uint8_t ch = rx_byte[unit_num];
    bool complete = (nrf_uarte_rx_amount_get(uarte) == 1);
    nrf_uarte_event_clear(uarte, NRF_UARTE_EVENT_ENDRX);

    /* Fewer than one byte means STOPRX cut it short: stale. */
    if (complete && rx && UART_pushBuffer(rx, ch)) {
      stored = true;
    }
  }
  if (stored) {
    UART_signal_rx(unit_num);
  }
}

void
UARTE0_UART0_IRQHandler(void)
{
  drain_rx(PICORB_UART_NRF52_UARTE0);
}

/* Defined by a product that keeps UARTE1 for itself, such as its console. */
#if !defined(PICORB_UART_NRF52_NO_UARTE1)
void
UARTE1_IRQHandler(void)
{
  drain_rx(PICORB_UART_NRF52_UARTE1);
}
#endif

int
UART_unit_name_to_unit_num(const char *name)
{
  if (strcmp(name, "NRF52_UART0") == 0 || strcmp(name, "NRF52_UARTE0") == 0) {
    return PICORB_UART_NRF52_UARTE0;
  }
#if !defined(PICORB_UART_NRF52_NO_UARTE1)
  if (strcmp(name, "NRF52_UART1") == 0 || strcmp(name, "NRF52_UARTE1") == 0) {
    return PICORB_UART_NRF52_UARTE1;
  }
#endif
  return UART_ERROR_INVALID_UNIT;
}

/* Only the tabulated rates exist; pick the nearest. */
static nrf_uarte_baudrate_t
baudrate_from_hz(uint32_t baudrate, uint32_t *actual)
{
  static const struct { uint32_t hz; nrf_uarte_baudrate_t reg; } table[] = {
    {   1200, NRF_UARTE_BAUDRATE_1200   },
    {   2400, NRF_UARTE_BAUDRATE_2400   },
    {   4800, NRF_UARTE_BAUDRATE_4800   },
    {   9600, NRF_UARTE_BAUDRATE_9600   },
    {  14400, NRF_UARTE_BAUDRATE_14400  },
    {  19200, NRF_UARTE_BAUDRATE_19200  },
    {  28800, NRF_UARTE_BAUDRATE_28800  },
    {  31250, NRF_UARTE_BAUDRATE_31250  },
    {  38400, NRF_UARTE_BAUDRATE_38400  },
    {  56000, NRF_UARTE_BAUDRATE_56000  },
    {  57600, NRF_UARTE_BAUDRATE_57600  },
    {  76800, NRF_UARTE_BAUDRATE_76800  },
    { 115200, NRF_UARTE_BAUDRATE_115200 },
    { 230400, NRF_UARTE_BAUDRATE_230400 },
    { 250000, NRF_UARTE_BAUDRATE_250000 },
    { 460800, NRF_UARTE_BAUDRATE_460800 },
    { 921600, NRF_UARTE_BAUDRATE_921600 },
    {1000000, NRF_UARTE_BAUDRATE_1000000},
  };
  size_t best = 0;
  uint32_t best_error = UINT32_MAX;

  for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
    uint32_t error = (table[i].hz > baudrate) ? (table[i].hz - baudrate)
                                              : (baudrate - table[i].hz);
    if (error < best_error) {
      best_error = error;
      best = i;
    }
  }
  *actual = table[best].hz;
  return table[best].reg;
}

uint32_t
UART_set_baudrate(int unit_num, uint32_t baudrate)
{
  if (unit_num < 0 || UART_INSTANCE_COUNT <= unit_num) {
    return 0;
  }
  uint32_t actual;
  nrf_uarte_baudrate_set(instances[unit_num], baudrate_from_hz(baudrate, &actual));
  current_baudrate[unit_num] = actual;
  return actual;
}

void
UART_open(int unit_num, uint32_t txd_pin, uint32_t rxd_pin)
{
  if (unit_num < 0 || UART_INSTANCE_COUNT <= unit_num) {
    return;
  }
  if (txd_pin >= NUMBER_OF_PINS && rxd_pin >= NUMBER_OF_PINS) {
    return;
  }

  NRF_UARTE_Type *uarte = instances[unit_num];

  /* Disable the shortcut before STOPRX, or the receiver restarts. */
  if (opened[unit_num]) {
    if (producer_started[unit_num]) {
      NVIC_DisableIRQ(irq_numbers[unit_num]);
      nrf_uarte_shorts_disable(uarte, NRF_UARTE_SHORT_ENDRX_STARTRX);
      nrf_uarte_event_clear(uarte, NRF_UARTE_EVENT_RXTO);
      nrf_uarte_task_trigger(uarte, NRF_UARTE_TASK_STOPRX);
      for (uint32_t guard = 1000000u; guard > 0; guard--) {
        if (nrf_uarte_event_check(uarte, NRF_UARTE_EVENT_RXTO)) {
          break;
        }
      }
      nrf_uarte_event_clear(uarte, NRF_UARTE_EVENT_RXTO);
      /* Drop the stale byte the stopped transfer leaves. */
      nrf_uarte_event_clear(uarte, NRF_UARTE_EVENT_ENDRX);
    }
    nrf_uarte_disable(uarte);
    /* Release the replaced pins, so an old TXD is not left driven high. */
    if (txd_of[unit_num] < NUMBER_OF_PINS &&
        txd_of[unit_num] != txd_pin && txd_of[unit_num] != rxd_pin) {
      nrf_gpio_cfg_default(txd_of[unit_num]);
    }
    if (rxd_of[unit_num] < NUMBER_OF_PINS &&
        rxd_of[unit_num] != txd_pin && rxd_of[unit_num] != rxd_pin) {
      nrf_gpio_cfg_default(rxd_of[unit_num]);
    }
  }

  /* Set TXD high before driving it, so it does not look like a start bit. */
  if (txd_pin < NUMBER_OF_PINS) {
    nrf_gpio_pin_set(txd_pin);
    nrf_gpio_cfg_output(txd_pin);
  }
  if (rxd_pin < NUMBER_OF_PINS) {
    nrf_gpio_cfg_input(rxd_pin, NRF_GPIO_PIN_NOPULL);
  }
  nrf_uarte_txrx_pins_set(uarte,
    (txd_pin < NUMBER_OF_PINS) ? txd_pin : NRF_UARTE_PSEL_DISCONNECTED,
    (rxd_pin < NUMBER_OF_PINS) ? rxd_pin : NRF_UARTE_PSEL_DISCONNECTED);

  /* Baud rate and format before ENABLE; nrf_uarte_configure overwrites
     CONFIG, so it runs only on the first open. */
  if (current_baudrate[unit_num] == 0) {
    UART_set_baudrate(unit_num, DEFAULT_BAUDRATE);
  } else {
    UART_set_baudrate(unit_num, current_baudrate[unit_num]);
  }
  if (!opened[unit_num]) {
    nrf_uarte_configure(uarte, NRF_UARTE_PARITY_EXCLUDED, NRF_UARTE_HWFC_DISABLED);
  }
  nrf_uarte_enable(uarte);

  opened[unit_num] = true;
  txd_of[unit_num] = txd_pin;
  rxd_of[unit_num] = rxd_pin;

  if (rxd_pin < NUMBER_OF_PINS) {
    /* The shortcut is set before the first STARTRX. */
    nrf_uarte_rx_buffer_set(uarte, (uint8_t *)&rx_byte[unit_num], 1);
    nrf_uarte_shorts_enable(uarte, NRF_UARTE_SHORT_ENDRX_STARTRX);
    nrf_uarte_event_clear(uarte, NRF_UARTE_EVENT_ENDRX);
    nrf_uarte_int_enable(uarte, NRF_UARTE_INT_ENDRX_MASK);
    /* As app_timer and USBD, so a character does not preempt USB. */
    NVIC_SetPriority(irq_numbers[unit_num], 6);
    NVIC_ClearPendingIRQ(irq_numbers[unit_num]);
    NVIC_EnableIRQ(irq_numbers[unit_num]);
    nrf_uarte_task_trigger(uarte, NRF_UARTE_TASK_STARTRX);
    producer_started[unit_num] = true;
  } else {
    producer_started[unit_num] = false;
  }
}

void
UART_set_flow_control(int unit_num, bool cts, bool rts)
{
  /* Not supported: the API carries no CTS/RTS pins. */
  (void)unit_num; (void)cts; (void)rts;
}

void
UART_set_format(int unit_num, uint32_t data_bits, uint32_t stop_bits, uint8_t parity)
{
  if (unit_num < 0 || UART_INSTANCE_COUNT <= unit_num) {
    return;
  }
  /* 8 data bits only, and no odd parity: leave the format unchanged. */
  if (data_bits != 8 || (stop_bits != 1 && stop_bits != 2) ||
      (parity != PARITY_NONE && parity != PARITY_EVEN)) {
    return;
  }

  NRF_UARTE_Type *uarte = instances[unit_num];
  uint32_t config = uarte->CONFIG;

  config &= ~(uint32_t)(UARTE_CONFIG_PARITY_Msk | UARTE_CONFIG_STOP_Msk);
  if (parity == PARITY_EVEN) {
    config |= (uint32_t)NRF_UARTE_PARITY_INCLUDED;
  }
  /* nrf_uarte_configure does not reach the stop bits. */
  config |= ((stop_bits == 2) ? UARTE_CONFIG_STOP_Two : UARTE_CONFIG_STOP_One)
            << UARTE_CONFIG_STOP_Pos;
  uarte->CONFIG = config;
}

void
UART_set_function(uint32_t pin)
{
  /* No pin mux: UART_open routes the pins through PSEL. */
  (void)pin;
}

bool
UART_is_writable(int unit_num)
{
  /* Writes block, so a unit open with a TXD is always writable. */
  return (0 <= unit_num && unit_num < UART_INSTANCE_COUNT && opened[unit_num] &&
          txd_of[unit_num] < NUMBER_OF_PINS);
}

void
UART_write_blocking(int unit_num, const uint8_t *src, size_t len)
{
  if (unit_num < 0 || UART_INSTANCE_COUNT <= unit_num || !opened[unit_num] ||
      NUMBER_OF_PINS <= txd_of[unit_num]) {
    return;
  }

  NRF_UARTE_Type *uarte = instances[unit_num];
  size_t sent = 0;

  while (sent < len) {
    size_t chunk = len - sent;
    if (UART_TX_CHUNK_MAX < chunk) {
      chunk = UART_TX_CHUNK_MAX;
    }
    memcpy(tx_chunk[unit_num], &src[sent], chunk);

    nrf_uarte_event_clear(uarte, NRF_UARTE_EVENT_ENDTX);
    nrf_uarte_tx_buffer_set(uarte, tx_chunk[unit_num], (uint8_t)chunk);
    nrf_uarte_task_trigger(uarte, NRF_UARTE_TASK_STARTTX);

    /* Bounded, so a transfer that never ends cannot wedge the VM. */
    uint32_t budget = 40000000u;
    while (!nrf_uarte_event_check(uarte, NRF_UARTE_EVENT_ENDTX)) {
      if (budget-- == 0) {
        /* Let the DMA stop before the buffer is reused. */
        nrf_uarte_event_clear(uarte, NRF_UARTE_EVENT_TXSTOPPED);
        nrf_uarte_task_trigger(uarte, NRF_UARTE_TASK_STOPTX);
        for (uint32_t g = 1000000u; g > 0; g--) {
          if (nrf_uarte_event_check(uarte, NRF_UARTE_EVENT_TXSTOPPED)) {
            break;
          }
        }
        nrf_uarte_event_clear(uarte, NRF_UARTE_EVENT_TXSTOPPED);
        return;
      }
    }
    nrf_uarte_event_clear(uarte, NRF_UARTE_EVENT_ENDTX);
    /* Stop TX between chunks, as Nordic's driver does. */
    nrf_uarte_event_clear(uarte, NRF_UARTE_EVENT_TXSTOPPED);
    nrf_uarte_task_trigger(uarte, NRF_UARTE_TASK_STOPTX);
    for (uint32_t guard = 1000000u; guard > 0; guard--) {
      if (nrf_uarte_event_check(uarte, NRF_UARTE_EVENT_TXSTOPPED)) {
        break;
      }
    }
    nrf_uarte_event_clear(uarte, NRF_UARTE_EVENT_TXSTOPPED);
    sent += chunk;
  }
}

bool
UART_is_readable(int unit_num)
{
  /* Received bytes are already in the ring. */
  (void)unit_num;
  return false;
}

size_t
UART_read_nonblocking(int unit_num, uint8_t *dst, size_t len)
{
  /* Reads come from the ring. */
  (void)unit_num; (void)dst; (void)len;
  return 0;
}

void
UART_break(int unit_num, uint32_t interval)
{
  /* Not supported: UARTE has no task to hold TXD low. */
  (void)unit_num; (void)interval;
}

void
UART_flush(int unit_num)
{
  /* Writes already block. */
  (void)unit_num;
}

void
UART_clear_rx_buffer(int unit_num)
{
  if (unit_num < 0 || UART_INSTANCE_COUNT <= unit_num) {
    return;
  }
  /* The shared layer clears the ring; drop a byte not yet taken. */
  nrf_uarte_event_clear(instances[unit_num], NRF_UARTE_EVENT_ENDRX);
}

void
UART_clear_tx_buffer(int unit_num)
{
  /* Nothing to clear: there is no queue behind a blocking write. */
  (void)unit_num;
}
