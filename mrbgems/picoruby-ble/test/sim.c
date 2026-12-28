/*
 * What the port needs around it on the host: the time and BTstack's run
 * loop, the CYW43 driver's async_context, and an HCI controller with a peer
 * that connects and writes when a test says so. BTstack itself is real.
 */

#include <stdlib.h>
#include <string.h>

#include "btstack.h"
#include "btstack_run_loop_base.h"
#include "btstack_tlv.h"
#include "btstack_tlv_none.h"
#include "ble/le_device_db_tlv.h"
#include "hal_time_ms.h"
#include "pico/cyw43_arch.h"
#include "cyw43.h"

/* The controller's state */
typedef struct {
  bool scanning;
  bool advertising;
  bool hold_acl;       /* do not say that ACL packets are sent: BTstack's buffers run out */
} sim_t;
static sim_t sim;
cyw43_t cyw43_state;

static uint32_t now;

/* --- the async_context --------------------------------------------- */

static async_context_t context;
static async_when_pending_worker_t *worker;

async_context_t *
cyw43_arch_async_context(void)
{
  return &context;
}

bool
async_context_add_when_pending_worker(async_context_t *c, async_when_pending_worker_t *w)
{
  (void)c;
  worker = w;
  return true;
}

void
async_context_set_work_pending(async_context_t *c, async_when_pending_worker_t *w)
{
  (void)c;
  w->work_pending = true;
}

/* --- the run loop --------------------------------------------------- */

static void run_loop_init(void) { btstack_run_loop_base_init(); }
static void run_loop_execute(void) { }
static uint32_t run_loop_time(void) { return now; }

static void
run_loop_set_timer(btstack_timer_source_t *ts, uint32_t ms)
{
  ts->timeout = now + ms + 1;
}

uint32_t
hal_time_ms(void)
{
  return now;
}

static const btstack_run_loop_t run_loop = {
  .init = run_loop_init,
  .set_timer = run_loop_set_timer,
  .add_timer = btstack_run_loop_base_add_timer,
  .remove_timer = btstack_run_loop_base_remove_timer,
  .execute = run_loop_execute,
  .dump_timer = btstack_run_loop_base_dump_timer,
  .get_time_ms = run_loop_time,
};

/* --- the controller ------------------------------------------------- */

#define QUEUE_SIZE 256

typedef struct {
  uint32_t at;
  uint8_t type;
  uint8_t len;
  uint8_t data[80];
} packet_t;

static packet_t queue[QUEUE_SIZE];      /* to the host, in the order they come */
static unsigned queue_head, queue_tail;
static void (*to_host)(uint8_t type, uint8_t *packet, uint16_t size);
static bool is_open;
static uint16_t last_conn = 0x3f;
static uint16_t held_conn, held_count;

static void
send_to_host(uint8_t type, uint32_t delay, const uint8_t *data, size_t len)
{
  packet_t *p = &queue[queue_tail++ % QUEUE_SIZE];
  if (QUEUE_SIZE < queue_tail - queue_head || sizeof(p->data) < len) abort();
  p->at = now + delay;
  p->type = type;
  p->len = (uint8_t)len;
  memcpy(p->data, data, len);
}

static void
command_complete(uint16_t opcode, const uint8_t *result, size_t len)
{
  uint8_t e[80] = { HCI_EVENT_COMMAND_COMPLETE, (uint8_t)(3 + len), 1,
                    (uint8_t)opcode, (uint8_t)(opcode >> 8) };
  memcpy(e + 5, result, len);
  send_to_host(HCI_EVENT_PACKET, 1, e, 5 + len);
}

static void
command_status(uint16_t opcode)
{
  uint8_t e[] = { HCI_EVENT_COMMAND_STATUS, 4, 0, 1, (uint8_t)opcode, (uint8_t)(opcode >> 8) };
  send_to_host(HCI_EVENT_PACKET, 1, e, sizeof(e));
}

static void
packets_completed(uint16_t conn, uint16_t count)
{
  uint8_t e[] = { HCI_EVENT_NUMBER_OF_COMPLETED_PACKETS, 5, 1, (uint8_t)conn, (uint8_t)(conn >> 8),
                  (uint8_t)count, (uint8_t)(count >> 8) };
  send_to_host(HCI_EVENT_PACKET, 1, e, sizeof(e));
}

static void
random_bytes(uint8_t *p, int n)
{
  while (0 < n--) *p++ = (uint8_t)rand();
}

/* Everything is gone, what was on its way included */
static void
controller_reset(void)
{
  sim.scanning = false;
  sim.advertising = false;
  queue_head = queue_tail;
  held_count = 0;
}

static void
command(const uint8_t *p)
{
  uint16_t opcode = little_endian_read_16(p, 0);
  uint8_t r[72] = { 0 };          /* status 0, the rest zeros unless set here */
  size_t len = 1;
  switch (opcode) {
    case 0x0c03:                  /* Reset */
      controller_reset();
      break;
    case 0x0c35:                  /* Host Number Of Completed Packets: no answer */
      return;
    case 0x0406: {                /* Disconnect */
      uint8_t e[] = { HCI_EVENT_DISCONNECTION_COMPLETE, 4, 0, p[3], p[4],
                      ERROR_CODE_CONNECTION_TERMINATED_BY_LOCAL_HOST };
      command_status(opcode);
      send_to_host(HCI_EVENT_PACKET, 30, e, sizeof(e));
      return;
    }
    case 0x1001: len = 9; break;                            /* Read Local Version */
    case 0x1002: len = 65; break;                           /* Read Local Supported Commands */
    case 0x1003: len = 9; r[5] = 0x60; break;               /* Read Local Supported Features: LE only */
    case 0x1005: len = 8; r[1] = 251; r[4] = 3; break;      /* Read Buffer Size */
    case 0x1009: len = 7; r[1] = 0x11; r[6] = 0x22; break;  /* Read BD_ADDR */
    case 0x2002: len = 4; r[1] = 251; r[3] = 3; break;      /* LE Read Buffer Size */
    case 0x200f: len = 2; r[1] = 8; break;                  /* LE Read White List Size */
    case 0x2017: len = 17; random_bytes(r + 1, 16); break;  /* LE Encrypt */
    case 0x2018: len = 9; random_bytes(r + 1, 8); break;    /* LE Rand */
    case 0x200a: sim.advertising = p[3]; break;             /* LE Set Advertising Enable */
    case 0x200c: sim.scanning = p[3]; break;                /* LE Set Scan Enable */
    default: break;
  }
  command_complete(opcode, r, len);
}

static int
transport_open(void)
{
  is_open = true;
  controller_reset();
  return 0;
}

static int
transport_close(void)
{
  is_open = false;
  controller_reset();
  return 0;
}

static void
transport_register(void (*handler)(uint8_t, uint8_t *, uint16_t))
{
  to_host = handler;
}

static int
transport_send(uint8_t type, uint8_t *packet, int size)
{
  (void)size;
  if (type == HCI_COMMAND_DATA_PACKET) {
    command(packet);
  } else if (type == HCI_ACL_DATA_PACKET) {
    uint16_t conn = little_endian_read_16(packet, 0) & 0x0fff;
    if (sim.hold_acl) {
      held_conn = conn;
      held_count++;
    } else {
      packets_completed(conn, 1);
    }
  }
  return 0;
}

static const hci_transport_t transport = {
  .name = "sim",
  .open = transport_open,
  .close = transport_close,
  .register_packet_handler = transport_register,
  .send_packet = transport_send,  /* (no can_send_packet_now: a synchronous transport) */
};

/* --- for the tests --------------------------------------------------- */

/* The CYW43 comes up (CYW43.init): BTstack and its run loop with it */
static void
sim_cyw43_up(void)
{
  btstack_memory_init();
  btstack_run_loop_init(&run_loop);
  hci_init(&transport, NULL);
  const btstack_tlv_t *tlv = btstack_tlv_none_init_instance();
  btstack_tlv_set_instance(tlv, NULL);
  le_device_db_tlv_configure(tlv, NULL);
  cyw43_state.up = true;
}

/* Let the time go on, with everything that happens in it */
static void
sim_run(int ms)
{
  while (0 < ms--) {
    now++;
    btstack_run_loop_base_process_timers(now);
    if (is_open && sim.scanning && now % 50 == 0) {
      uint8_t e[] = { HCI_EVENT_LE_META, 15, HCI_SUBEVENT_LE_ADVERTISING_REPORT, 1, 0, 0,
                      9, 8, 7, 6, 5, 4, 3, 2, 1, 6, 0xc0 };
      send_to_host(HCI_EVENT_PACKET, 0, e, sizeof(e));
    }
    while (queue_head != queue_tail && (int32_t)(now - queue[queue_head % QUEUE_SIZE].at) >= 0) {
      packet_t p = queue[queue_head++ % QUEUE_SIZE];
      /* BTstack writes in front of what it receives (HCI_INCOMING_PRE_BUFFER_SIZE) */
      uint8_t buf[32 + sizeof(p.data)];
      memcpy(buf + 32, p.data, sizeof(p.data));
      if (is_open) to_host(p.type, buf + 32, p.len);
    }
    if (worker && worker->work_pending) {
      worker->work_pending = false;
      worker->do_work(&context, worker);
    }
  }
}

/* A central connects to the advertiser; a handle never used before */
static uint16_t
sim_connect(void)
{
  uint16_t conn = ++last_conn;
  uint8_t e[21] = { HCI_EVENT_LE_META, 19, HCI_SUBEVENT_LE_CONNECTION_COMPLETE, 0,
                    (uint8_t)conn, (uint8_t)(conn >> 8), HCI_ROLE_SLAVE, 0,
                    (uint8_t)conn, 2, 3, 4, 5, 0xc6, 24, 0, 0, 0, 200, 0, 0 };
  sim.advertising = false;
  send_to_host(HCI_EVENT_PACKET, 1, e, sizeof(e));
  sim_run(5);
  return conn;
}

/* It sends an ATT Write Request */
static void
sim_att_write(uint16_t conn, uint16_t handle, uint8_t value)
{
  uint8_t p[] = { (uint8_t)conn, (uint8_t)((conn >> 8) | 0x20), 8, 0,   /* ACL: first packet */
                  4, 0, 4, 0,                                           /* L2CAP: ATT */
                  0x12, (uint8_t)handle, (uint8_t)(handle >> 8), value };
  send_to_host(HCI_ACL_DATA_PACKET, 1, p, sizeof(p));
  sim_run(5);
}

/* The ACL packets held back are sent */
static void
sim_release_acl(void)
{
  sim.hold_acl = false;
  if (0 < held_count) packets_completed(held_conn, held_count);
  held_count = 0;
  sim_run(5);
}
