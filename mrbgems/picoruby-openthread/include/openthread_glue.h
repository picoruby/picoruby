/*
 * The VM-facing half of picoruby-openthread. Names no OpenThread type:
 * src/ is built without OpenThread's include paths.
 */
#ifndef PICORUBY_OPENTHREAD_H_
#define PICORUBY_OPENTHREAD_H_

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

/* Mirrors otDeviceRole; ports/nrf52 static_asserts the pairing. */
typedef enum {
  OT_ROLE_DISABLED = 0,
  OT_ROLE_DETACHED = 1,
  OT_ROLE_CHILD    = 2,
  OT_ROLE_ROUTER   = 3,
  OT_ROLE_LEADER   = 4,
} OT_role_t;

/* An IPv6 address in presentation form, plus room for the NUL. */
#define OT_ADDR_STRLEN 46

/* Largest Active Dataset TLV blob otDatasetSetActiveTlvs accepts. */
#define OT_DATASET_TLVS_MAX 254

/* recvfrom found nothing; try again later. */
#define OT_RECV_WOULD_BLOCK (-1)
/* The socket is closed. */
#define OT_RECV_CLOSED      (-2)

/* ---- lifecycle ---- */
bool OT_init(void);
bool OT_started(void);
bool OT_set_dataset_tlvs(const uint8_t *tlvs, size_t len);
bool OT_set_dataset(const uint8_t key[16], int pan_id, int channel);
bool OT_ip6_enable(bool on);
bool OT_thread_enable(bool on);
int  OT_role(void);
bool OT_eid(char *buf, size_t len);
int  OT_address_count(void);
bool OT_address_at(int index, char *buf, size_t len);

/* OT_init registers OT_process as a scheduler service. The product's
   idle hook also calls these while no task is runnable. */
void OT_process(void);
bool OT_work_pending(void);

/* Defined by src/, called by the port, in VM context, on a role change. */
void OT_push_role_change(int role);

/* ---- UDP ---- */
typedef struct OT_udp OT_udp_t;

OT_udp_t *OT_udp_open(void);
bool OT_udp_bind(OT_udp_t *sock, int port);
int  OT_udp_sendto(OT_udp_t *sock, const void *data, size_t len,
                   const char *host, int port);
/* Returns the bytes copied, OT_RECV_WOULD_BLOCK or OT_RECV_CLOSED.
   *original_len is the length on the wire, larger when truncated. */
int  OT_udp_recvfrom(OT_udp_t *sock, void *buf, size_t maxlen,
                     char *host, size_t hostlen, int *port,
                     int *original_len);
/* Datagrams discarded because the receive slots were all full. */
uint32_t OT_udp_dropped(OT_udp_t *sock);
/* Length of the next datagram as it arrived, or OT_RECV_WOULD_BLOCK /
   OT_RECV_CLOSED, without consuming it. */
int OT_udp_peek_len(OT_udp_t *sock);
void OT_udp_close(OT_udp_t *sock);

#endif /* PICORUBY_OPENTHREAD_H_ */
