/*
 * nRF52 port: the on-chip RNG, which derives entropy from thermal
 * noise rather than a PRNG seed.
 *
 * Bias correction (DERCEN) is left on. It costs time -- the datasheet
 * puts a corrected byte at roughly 120 us against 30 us raw -- but the
 * raw stream is documented as biased, and a caller asking for random
 * bytes is not expecting to whiten them itself.
 */

#include <stdbool.h>
#include <stdint.h>

#include "nrf.h"
#include "nrf_rng.h"

#include "../../include/picorb_random.h"

/* Iterations, not microseconds: the loop body is a register read and the
   compiler is free to schedule it, so this errs long -- the safe
   direction for a backstop that must never fire on healthy hardware. A
   corrected byte is about 120 us and this is four orders of magnitude
   past that. */
#define RNG_SPIN_BUDGET 10000000u

/*
 * Hand the request to whoever owns the peripheral, if anyone does.
 *
 * Masking the vector below keeps VALRDY ours, but it does not make
 * START/STOP ours. OpenThread's driver keeps NRF_RNG free-running to fill
 * a pool, and its otPlatEntropyGet restarts the generator only on the
 * branch where the pool was non-empty (ot-nrf528xx src/src/entropy.c), so
 * a STOP from here between its emptiness check and its restart leaves the
 * generator stopped with an empty pool -- and that loop never ends. The
 * race is against thread-context code, not the ISR, so no masking reaches
 * it. Rather than arbitrate, defer: the weak default says nobody owns it,
 * and the OpenThread port overrides it once its stack is up.
 */
__attribute__((weak)) bool
picorb_random_platform_bytes(void *buf, size_t len)
{
  (void)buf;
  (void)len;
  return false;
}

int
picorb_random_bytes(void *buf, size_t len)
{
  uint8_t *p = (uint8_t *)buf;
  bool irq_was_enabled;
  bool owned;
  int result = 0;
  size_t i = 0;

  if (buf == NULL) {
    return -1;
  }
  if (len == 0) {
    return 0;
  }
  if (picorb_random_platform_bytes(buf, len)) {
    return 0;
  }

  /* INTENSET rather than the NVIC: it is the peripheral-level enable an
     owner sets, and it stays set even while its vector is masked. */
  owned = nrf_rng_int_get(NRF_RNG_INT_VALRDY_MASK);

  /*
   * EVENTS_VALRDY is a single latch, not a counter, so an
   * interrupt-driven consumer of the same peripheral can read the value
   * and clear the event between our START and our poll -- OpenThread's
   * otPlatEntropyGet is one, and it owns RNG_IRQHandler when linked.
   * This loop would then spin out its budget on healthy hardware.
   * Masking the vector for the duration keeps the event ours. Nothing
   * here masks interrupts globally, so the scheduler tick is unaffected.
   */
  irq_was_enabled = (NVIC_GetEnableIRQ(RNG_IRQn) != 0);
  if (irq_was_enabled) {
    NVIC_DisableIRQ(RNG_IRQn);
  }

  nrf_rng_error_correction_enable();
  nrf_rng_event_clear(NRF_RNG_EVENT_VALRDY);
  /* Started once for the whole buffer: the generator keeps running and
     raises VALRDY per byte, so a START per byte would pay the start-up
     latency len times over. */
  nrf_rng_task_trigger(NRF_RNG_TASK_START);

  while (i < len) {
    uint32_t budget = RNG_SPIN_BUDGET;

    while (!nrf_rng_event_get(NRF_RNG_EVENT_VALRDY)) {
      if (budget-- == 0) {
        /*
         * Report it rather than filling the rest with zeros. A caller
         * seeding a DRBG cannot tell fabricated entropy from real after
         * the fact, so this is the only place the difference can be
         * stated.
         */
        result = -1;
        goto done;
      }
    }
    p[i] = nrf_rng_random_value_get();
    nrf_rng_event_clear(NRF_RNG_EVENT_VALRDY);
    i++;
  }

done:
  /* Stopped rather than left running: an idle RNG keeps its oscillator
     and drops the core out of the deepest sleep the board can reach.
     Left running when it has an owner, whose pool depends on it. */
  if (!owned) {
    nrf_rng_task_trigger(NRF_RNG_TASK_STOP);
  }
  if (irq_was_enabled) {
    NVIC_EnableIRQ(RNG_IRQn);
  }
  return result;
}
