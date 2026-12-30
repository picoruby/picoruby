/*
 * Tests of ports/rp2040 (btstack_owner.c and the BLE class's side of it).
 * Each test runs in its own process: BTstack and the port keep their state
 * in static variables, and a crash is one failed test.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#include "btstack.h"

#include "ble.h"
#include "ble_central.h"
#include "ble_peripheral.h"
#include "ble_common.h"
#include "cyw43.h"

#include "sim.c"

#define CHECK(cond) do { \
    if (!(cond)) { \
      printf("    %s:%d: %s\n", __FILE__, __LINE__, #cond); \
      failures++; \
    } \
  } while (0)

static int failures;

/* --- the script and its binding ------------------------------------- */

/* What the script does when it hears HCI_STATE_WORKING */
static enum { SCRIPT_NONE, SCRIPT_SCAN, SCRIPT_ADVERTISE } script;

/* What it got since script_start() */
static int working, reports, can_send;
static bool working_pending;

void
BLE_push_event(uint8_t *data, uint16_t size)
{
  (void)size;
  switch (data[0]) {
    case BTSTACK_EVENT_STATE:
      if (data[2] == HCI_STATE_WORKING) {
        working++;
        working_pending = true;   /* the script runs later, not in BTstack's callback */
      }
      break;
    case GAP_EVENT_ADVERTISING_REPORT: reports++; break;
    case ATT_EVENT_CAN_SEND_NOW: can_send++; break;
    default: break;
  }
}

void BLE_heartbeat(void) { }
int BLE_write_data(uint16_t h, const uint8_t *d, uint16_t s) { (void)h; (void)d; (void)s; return 0; }
int BLE_read_data(BLE_read_value_t *v) { (void)v; return -1; }

static void
script_run(int ms)
{
  uint8_t adv_data[] = { 2, 1, 6 };
  while (0 < ms--) {
    sim_run(1);
    if (!working_pending) continue;
    working_pending = false;
    if (script == SCRIPT_SCAN) BLE_central_start_scan();
    if (script == SCRIPT_ADVERTISE) BLE_peripheral_advertise(adv_data, sizeof(adv_data), true);
  }
}

/* BLE#start for `ms`, without the power off at its end */
static void
script_start(int ms)
{
  working = reports = can_send = 0;
  working_pending = false;
  BLE_hci_power_control(HCI_POWER_ON);
  script_run(ms);
}

static void
script_stop(void)
{
  BLE_hci_power_control(HCI_POWER_OFF);
}

/* --- ATT databases ---------------------------------------------------- */

/* A service with one characteristic: handles 1 (service), 2 (declaration),
 * 3 (value: read, write; dynamic. No 0x10 there: in a value's flags it is a
 * write permission, not "notify") */
#define DB_VALUE 3
#define DB(svc) { \
    1, \
    10, 0, 0x02, 0x00, 1, 0, 0x00, 0x28, (svc) & 0xff, (svc) >> 8, \
    13, 0, 0x02, 0x00, 2, 0, 0x03, 0x28, 0x1a, 3, 0, 0x01, 0x2a, \
    8, 0, 0x0a, 0x01, 3, 0, 0x01, 0x2a, \
    0, 0 }

static const uint8_t db_ble[] = DB(0x1111);
static const uint8_t db_a[] = DB(0x2222);
static const uint8_t db_b[] = DB(0x3333);

/* --- two other clients (as BLE-MIDI's) -------------------------------- */

typedef struct {
  picoruby_btstack_client_t client;
  int ready, reset, can_send, writes, disconnected;
  uint16_t written;               /* the last handle, its own */
} other_t;

static other_t a, b;

static uint16_t
other_read(hci_con_handle_t conn, uint16_t handle, uint16_t offset, uint8_t *buf, uint16_t size)
{
  (void)conn; (void)handle; (void)offset; (void)buf; (void)size;
  return 0;
}

static void
other_event(other_t *o, uint8_t *packet)
{
  if (packet[0] == ATT_EVENT_CAN_SEND_NOW) o->can_send++;
  if (packet[0] == HCI_EVENT_DISCONNECTION_COMPLETE) o->disconnected++;
}

#define OTHER(o) \
  static void o##_ready(void) { o.ready++; } \
  static void o##_reset(int reason) { (void)reason; o.reset++; } \
  static void o##_event(uint8_t type, uint16_t ch, uint8_t *p, uint16_t size) { \
    (void)type; (void)ch; (void)size; \
    other_event(&o, p); \
  } \
  static int o##_write(hci_con_handle_t conn, uint16_t handle, uint16_t mode, uint16_t offset, \
                       uint8_t *buf, uint16_t size) { \
    (void)mode; (void)offset; (void)buf; (void)size; \
    o.writes++; \
    o.written = handle; \
    picoruby_btstack_link_join(&o.client, conn); \
    return 0; \
  }
OTHER(a)
OTHER(b)

static void
others_init(void)
{
  a.client = (picoruby_btstack_client_t){ .name = "A", .on_ready = a_ready, .on_reset = a_reset, .on_event = a_event };
  b.client = (picoruby_btstack_client_t){ .name = "B", .on_ready = b_ready, .on_reset = b_reset, .on_event = b_event };
  picoruby_btstack_set_att_db(&a.client, db_a, other_read, a_write);
  picoruby_btstack_set_att_db(&b.client, db_b, other_read, b_write);
}

static uint16_t
other_link(other_t *o)
{
  CHECK(picoruby_btstack_claim(&o->client, PICORUBY_BTSTACK_PROC_ADV));
  CHECK(picoruby_btstack_advertise(&o->client, true));
  sim_run(10);
  CHECK(sim.advertising);
  uint16_t conn = sim_connect();
  CHECK(picoruby_btstack_link_owner(conn) == &o->client);
  return conn;
}

/* --- power: a start soon after a stop ---------------------------------- */

static const int gaps[] = { 0, 1, 20, 49, 50, 51, 60, 200 };
#define GAPS (int)(sizeof(gaps) / sizeof(gaps[0]))

static void
test_scan_again(void)
{
  sim_cyw43_up();
  script = SCRIPT_SCAN;
  BLE_init(NULL, BLE_ROLE_CENTRAL);
  BLE_central_set_scan_params(0, 0x60, 0x30, 0);
  for (int i = 0; i < GAPS; i++) {
    script_start(500);
    CHECK(working == 1);
    CHECK(0 < reports);
    script_stop();
    sim_run(gaps[i]);
  }
}

/* A stop with the link up: BTstack must get its connection back */
static void
test_connect_again(void)
{
  sim_cyw43_up();
  script = SCRIPT_ADVERTISE;
  BLE_init(db_ble, BLE_ROLE_PERIPHERAL);
  for (int i = 0; i < GAPS; i++) {
    script_start(500);
    CHECK(sim.advertising);
    uint16_t conn = sim_connect();
    CHECK(con_handle == conn);
    CHECK(hci_connection_for_handle(conn) != NULL);
    script_stop();
    sim_run(gaps[i]);
  }
}

/* Off, on, off while the HCI goes down: it must still go down */
static void
test_stop_while_halting(void)
{
  sim_cyw43_up();
  script = SCRIPT_SCAN;
  BLE_init(NULL, BLE_ROLE_CENTRAL);
  BLE_central_set_scan_params(0, 0x60, 0x30, 0);
  script_start(500);
  script_stop();
  sim_run(20);                    /* in BTstack's wait of 50 ms */
  script_start(5);
  script_stop();
  sim_run(500);
  CHECK(hci_get_state() == HCI_STATE_OFF);
  script_start(500);
  CHECK(working == 1);
  CHECK(0 < reports);
}

/* A new database while a central is connected restarts the HCI */
static void
test_database_change_with_link(void)
{
  sim_cyw43_up();
  others_init();
  picoruby_btstack_acquire(&a.client);
  sim_run(500);
  CHECK(a.ready == 1);
  uint16_t conn = other_link(&a);

  script = SCRIPT_NONE;
  BLE_init(db_ble, BLE_ROLE_PERIPHERAL);
  script_start(500);
  CHECK(a.reset == 1);
  CHECK(a.ready == 2);
  CHECK(working == 1);
  CHECK(!picoruby_btstack_link_member(&a.client, conn));

  /* both databases are served to the next central */
  conn = other_link(&a);
  CHECK(picoruby_btstack_att_handle(&picoruby_ble_client, DB_VALUE) == 3 + DB_VALUE);
  sim_att_write(conn, DB_VALUE, 1);
  CHECK(a.writes == 1);
  CHECK(a.written == DB_VALUE);
}

/* --- the heartbeat timer without BTstack ---------------------------------- */

static void
test_no_cyw43(void)
{
  BLE_final();                    /* a VM that never used BLE closes */
  BLE_init(NULL, BLE_ROLE_CENTRAL);
  script = SCRIPT_NONE;
  script_start(0);                /* fails: the CYW43 is not up */
  CHECK(!picoruby_ble_client.held);
  script_stop();
  BLE_final();
}

/* --- clients side by side -------------------------------------------------- */

static void
test_att_handle_range(void)
{
  sim_cyw43_up();
  others_init();
  CHECK(picoruby_btstack_att_handle(&a.client, 1) == 0);   /* not joined yet */
  picoruby_btstack_acquire(&a.client);
  picoruby_btstack_acquire(&b.client);
  sim_run(500);
  CHECK(picoruby_btstack_att_handle(&a.client, 1) == 1);
  CHECK(picoruby_btstack_att_handle(&a.client, 3) == 3);
  CHECK(picoruby_btstack_att_handle(&a.client, 4) == 0);   /* B's */
  CHECK(picoruby_btstack_att_handle(&b.client, 0) == 0);   /* not A's last one */
  CHECK(picoruby_btstack_att_handle(&b.client, 1) == 4);
  CHECK(picoruby_btstack_att_handle(&b.client, 3) == 6);
  CHECK(picoruby_btstack_att_handle(&b.client, 4) == 0);   /* nobody's */
  CHECK(picoruby_btstack_att_handle(&b.client, 0xffff) == 0);  /* no wrap to A's */
}

/* Use up BTstack's ACL buffers, so that a request for "can send now" waits */
static void
block_sending(uint16_t conn)
{
  uint8_t v = 0;
  sim.hold_acl = true;
  int sent = 0;
  while (sent < 10 && att_server_notify(conn, DB_VALUE, &v, 1) == ERROR_CODE_SUCCESS) sent++;
  CHECK(0 < sent && sent < 10);
}

/* Two clients share a link. One asks for "can send now" and lets go of the
 * host before it comes: the other, asking then, still gets it. */
static void
test_can_send_after_release(void)
{
  sim_cyw43_up();
  others_init();
  /* B makes the link. A joins it, and has no database: its end changes
   * nothing for the central, so the HCI does not restart */
  picoruby_btstack_set_att_db(&a.client, NULL, NULL, NULL);
  picoruby_btstack_acquire(&a.client);
  picoruby_btstack_acquire(&b.client);
  sim_run(500);
  uint16_t conn = other_link(&b);
  sim_att_write(conn, DB_VALUE, 1);
  CHECK(b.writes == 1);
  CHECK(picoruby_btstack_link_join(&a.client, conn));
  CHECK(picoruby_btstack_link_member(&b.client, conn));

  block_sending(conn);
  CHECK(picoruby_btstack_request_can_send_now(&a.client, conn) == ERROR_CODE_SUCCESS);
  CHECK(a.can_send == 0);
  picoruby_btstack_release(&a.client);
  CHECK(picoruby_btstack_request_can_send_now(&b.client, conn) == ERROR_CODE_SUCCESS);
  sim_release_acl();
  CHECK(a.can_send == 0);
  CHECK(b.can_send == 1);
}

/* The same when the link is handed over to B */
static void
test_can_send_after_hand_over(void)
{
  sim_cyw43_up();
  others_init();
  picoruby_btstack_acquire(&a.client);
  picoruby_btstack_acquire(&b.client);
  sim_run(500);
  uint16_t conn = other_link(&a);
  block_sending(conn);
  CHECK(picoruby_btstack_request_can_send_now(&a.client, conn) == ERROR_CODE_SUCCESS);
  CHECK(a.can_send == 0);
  CHECK(picoruby_btstack_link_join(&b.client, conn));   /* A's database was not written to */
  CHECK(a.disconnected == 1);
  CHECK(picoruby_btstack_request_can_send_now(&b.client, conn) == ERROR_CODE_SUCCESS);
  sim_release_acl();
  CHECK(a.can_send == 0);
  CHECK(b.can_send == 1);
  /* and again, now with nothing in the way */
  CHECK(picoruby_btstack_request_can_send_now(&b.client, conn) == ERROR_CODE_SUCCESS);
  sim_run(5);
  CHECK(b.can_send == 2);
}

/* A's callback lets B go and C takes B's place: C did not ask */
static picoruby_btstack_client_t c_client;
static uint16_t swap_conn;
static int c_can_send;

static void
c_event(uint8_t type, uint16_t channel, uint8_t *packet, uint16_t size)
{
  (void)type; (void)channel; (void)size;
  if (packet[0] == ATT_EVENT_CAN_SEND_NOW) c_can_send++;
}

static void
swap_event(uint8_t type, uint16_t channel, uint8_t *packet, uint16_t size)
{
  (void)type; (void)channel; (void)size;
  if (packet[0] != ATT_EVENT_CAN_SEND_NOW) return;
  a.can_send++;
  picoruby_btstack_release(&b.client);
  CHECK(picoruby_btstack_link_join(&c_client, swap_conn));
}

static void
test_can_send_slot_reused(void)
{
  sim_cyw43_up();
  others_init();
  picoruby_btstack_set_att_db(&b.client, NULL, NULL, NULL);
  c_client.on_event = c_event;
  picoruby_btstack_acquire(&a.client);
  picoruby_btstack_acquire(&b.client);
  picoruby_btstack_acquire(&c_client);
  sim_run(500);
  swap_conn = other_link(&a);
  sim_att_write(swap_conn, DB_VALUE, 1);
  CHECK(a.writes == 1);
  CHECK(picoruby_btstack_link_join(&b.client, swap_conn));
  a.client.on_event = swap_event;
  block_sending(swap_conn);
  CHECK(picoruby_btstack_request_can_send_now(&a.client, swap_conn) == ERROR_CODE_SUCCESS);
  CHECK(picoruby_btstack_request_can_send_now(&b.client, swap_conn) == ERROR_CODE_SUCCESS);
  sim_release_acl();
  CHECK(a.can_send == 1);
  CHECK(b.can_send == 0);
  CHECK(c_can_send == 0);
}

/* ----------------------------------------------------------------------- */

static const struct { const char *name; void (*run)(void); } tests[] = {
  { "scan again after a stop", test_scan_again },
  { "advertise and connect again after a stop with a link", test_connect_again },
  { "stop while the HCI goes down", test_stop_while_halting },
  { "database change with a link", test_database_change_with_link },
  { "no CYW43", test_no_cyw43 },
  { "att_handle range", test_att_handle_range },
  { "can send now after a release", test_can_send_after_release },
  { "can send now after a hand-over", test_can_send_after_hand_over },
  { "can send now with the place taken by another", test_can_send_slot_reused },
};

int
main(void)
{
  int failed = 0;
  setbuf(stdout, NULL);
  for (size_t i = 0; i < sizeof(tests) / sizeof(tests[0]); i++) {
    pid_t pid = fork();
    if (pid < 0) return 2;
    if (pid == 0) {
      alarm(30);
      tests[i].run();
      _exit(failures ? 1 : 0);
    }
    int status;
    waitpid(pid, &status, 0);
    bool ok = WIFEXITED(status) && WEXITSTATUS(status) == 0;
    printf("  %s %s\n", ok ? "ok  " : "FAIL", tests[i].name);
    if (!ok) failed++;
  }
  return failed ? 1 : 0;
}
