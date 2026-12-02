#ifndef PICORB_RANDOM_H_
#define PICORB_RANDOM_H_

#include <stdbool.h>
#include <stddef.h>

/*
 * Fills `len` bytes at `buf` from the source of random bytes of the
 * platform. Returns 0, or -1 when the source cannot give them.
 * Each port (ports/<platform>/random.c) gives this function. It does not
 * depend on a VM, because the R2P2 build compiles every port for both VMs.
 */
int picorb_random_bytes(void *buf, size_t len);

/*
 * The nRF52 port asks this hook first. A radio stack that owns the RNG
 * peripheral (OpenThread keeps it free-running behind a pool) overrides it
 * and answers from its pool, so the two do not fight over START/STOP.
 * The weak default in ports/nrf52/random.c returns false: nobody owns the
 * peripheral, and the port reads it directly.
 */
bool picorb_random_platform_bytes(void *buf, size_t len);

#endif /* PICORB_RANDOM_H_ */
