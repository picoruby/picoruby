/*
 * Shared BTstack host. See btstack_owner.h.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "btstack.h"
#include "pico/cyw43_arch.h"
#include "cyw43.h"

#include "btstack_owner.h"

#define MAX_LINKS 4
#define LINK_MEMBERS 3

/* Links where we are the peripheral: BTstack does not advertise while it
 * has this many. 1, BTstack's own default; a build with two advertising
 * clients (the BLE class and a BLE-MIDI device, say) that are to be
 * connected at the same time defines 2. At most MAX_NR_HCI_CONNECTIONS
 * (btstack_config.h), which also counts the links made as a central. */
#ifndef PICORUBY_BTSTACK_MAX_PERIPHERAL_LINKS
#define PICORUBY_BTSTACK_MAX_PERIPHERAL_LINKS 1
#endif
#if PICORUBY_BTSTACK_MAX_PERIPHERAL_LINKS > MAX_NR_HCI_CONNECTIONS
#error "PICORUBY_BTSTACK_MAX_PERIPHERAL_LINKS exceeds MAX_NR_HCI_CONNECTIONS"
#endif

typedef struct {
  hci_con_handle_t conn;          /* HCI_CON_HANDLE_INVALID: free */
  /* The clients the link's events go to: [0] made it (its advertiser or
   * connector), the others joined it (picoruby_btstack_link_join). NULL:
   * none / gone. */
  picoruby_btstack_client_t *members[LINK_MEMBERS];
  uint8_t can_send;               /* members that asked for ATT_EVENT_CAN_SEND_NOW, bit per member */
  uint8_t written;                /* members the peer wrote to (their ATT database), bit per member */
  bool can_send_registered;       /* can_send_reg is in BTstack (also when those that asked are gone) */
  btstack_context_callback_registration_t can_send_reg;
  bd_addr_t peer;
  uint8_t peer_type;
  uint16_t interval;              /* 1.25 ms */
  bool peripheral;                /* we are the peripheral (the peer, a central, uses our GATT server) */
} link_t;

static picoruby_btstack_client_t *clients;
static bool stack_inited;
static bool powered;              /* hci_power_control(ON) asked for */
static bool ready;                /* HCI_STATE_WORKING */
static bool restart_pending;      /* power on again once the HCI is off (a new database, an
                                   * acquire while it goes down) */

static picoruby_btstack_client_t *proc_holder[PICORUBY_BTSTACK_PROC_COUNT];
static picoruby_btstack_client_t *adv_client;      /* advertising is on for it */
static picoruby_btstack_client_t *scan_client;     /* scanning for it */
static picoruby_btstack_client_t *connect_client;  /* its gap_connect is going on */
/* The raw HCI LE connection complete that follows the GAP one goes to the
 * same client (a failed one has no link to look up) */
static picoruby_btstack_client_t *last_connect_event_client;

static link_t links[MAX_LINKS];

static btstack_packet_callback_registration_t hci_reg;
static btstack_packet_callback_registration_t sm_reg;

static async_when_pending_worker_t worker;
static bool worker_added;

/* The joined ATT database */
static uint8_t *joined_db;
static const uint8_t empty_db[] = { 0x01, 0x00, 0x00 };   /* version, end */

/* ------------------------------------------------------------------ */

bool
picoruby_btstack_cyw43_up(void)
{
  return cyw43_is_initialized(&cyw43_state);
}

bool
picoruby_btstack_ready(void)
{
  return ready;
}

static bool
held_by_other(const picoruby_btstack_client_t *self)
{
  for (picoruby_btstack_client_t *c = clients; c; c = c->next) {
    if (c != self && c->held) return true;
  }
  return false;
}

bool
picoruby_btstack_shared(const picoruby_btstack_client_t *self)
{
  return held_by_other(self);
}

/* --- links --------------------------------------------------------- */

static link_t *
link_find(hci_con_handle_t conn)
{
  if (conn == HCI_CON_HANDLE_INVALID) return NULL;
  for (int i = 0; i < MAX_LINKS; i++) {
    if (links[i].conn == conn) return &links[i];
  }
  return NULL;
}

static void
link_free(link_t *l)
{
  l->conn = HCI_CON_HANDLE_INVALID;
  for (int i = 0; i < LINK_MEMBERS; i++) l->members[i] = NULL;
  l->can_send = 0;
  l->can_send_registered = false;
  l->written = 0;
  memset(l->peer, 0, sizeof(l->peer));
  l->peer_type = 0;
  l->interval = 0;
  l->peripheral = false;
}

static int
link_member(const link_t *l, const picoruby_btstack_client_t *c)
{
  if (c == NULL) return -1;
  for (int i = 0; i < LINK_MEMBERS; i++) {
    if (l->members[i] == c) return i;
  }
  return -1;
}

static bool
link_has_members(const link_t *l)
{
  for (int i = 0; i < LINK_MEMBERS; i++) {
    if (l->members[i] != NULL) return true;
  }
  return false;
}

static link_t *
link_add(hci_con_handle_t conn, picoruby_btstack_client_t *owner)
{
  link_t *l = link_find(conn);
  if (l == NULL) {
    for (int i = 0; i < MAX_LINKS; i++) {
      if (links[i].conn == HCI_CON_HANDLE_INVALID) {
        l = &links[i];
        break;
      }
    }
  }
  if (l == NULL) return NULL;
  link_free(l);
  l->conn = conn;
  l->members[0] = owner;
  return l;
}

static void
links_clear(void)
{
  for (int i = 0; i < MAX_LINKS; i++) link_free(&links[i]);
}

picoruby_btstack_client_t *
picoruby_btstack_link_owner(hci_con_handle_t conn)
{
  link_t *l = link_find(conn);
  return l ? l->members[0] : NULL;
}

bool
picoruby_btstack_link_member(const picoruby_btstack_client_t *client, hci_con_handle_t conn)
{
  link_t *l = link_find(conn);
  return l != NULL && link_member(l, client) >= 0;
}

/* The link is no more the client's: tell it like a disconnection */
static void
link_hand_over(link_t *l, picoruby_btstack_client_t *from)
{
  if (from == NULL || !from->held || from->on_event == NULL) return;
  uint8_t event[6] = { HCI_EVENT_DISCONNECTION_COMPLETE, 4, ERROR_CODE_SUCCESS,
                       (uint8_t)l->conn, (uint8_t)(l->conn >> 8),
                       ERROR_CODE_CONNECTION_TERMINATED_BY_LOCAL_HOST };
  from->on_event(HCI_EVENT_PACKET, 0, event, sizeof(event));
}

bool
picoruby_btstack_link_join(picoruby_btstack_client_t *client, hci_con_handle_t conn)
{
  link_t *l = link_find(conn);
  if (l == NULL || client == NULL || !client->held) return false;
  if (link_member(l, client) >= 0) return true;
  picoruby_btstack_client_t *maker = l->members[0];
  if (maker != NULL && !(l->written & 1)) {
    /* The peer connected through the maker's advertising but has not used
     * its database: it came for ours. The link becomes ours alone, and the
     * maker, told it is gone, may advertise again (it may take one link at
     * a time: the BLE class does). */
    l->members[0] = client;
    l->can_send &= (uint8_t)~1u;
    link_hand_over(l, maker);
    return true;
  }
  for (int i = 1; i < LINK_MEMBERS; i++) {
    if (l->members[i] == NULL) {
      l->members[i] = client;
      return true;
    }
  }
  return false;
}

bool
picoruby_btstack_link_peer(hci_con_handle_t conn, bd_addr_t addr, uint8_t *addr_type, uint16_t *interval)
{
  link_t *l = link_find(conn);
  if (l == NULL) return false;
  if (addr) memcpy(addr, l->peer, sizeof(bd_addr_t));
  if (addr_type) *addr_type = l->peer_type;
  if (interval) *interval = l->interval;
  return true;
}

/* Links whose peer may have read our ATT database: those where we are the
 * peripheral. A peer we connected to as a central is a GATT server (an
 * instrument) and does not care what our database holds. */
static bool
peripheral_links_up(void)
{
  for (int i = 0; i < MAX_LINKS; i++) {
    if (links[i].conn != HCI_CON_HANDLE_INVALID && links[i].peripheral) return true;
  }
  return false;
}

static void
can_send_now(void *context)
{
  link_t *l = (link_t *)context;
  /* (by client: a callback may let one go and another take its place) */
  picoruby_btstack_client_t *asked[LINK_MEMBERS];
  for (int i = 0; i < LINK_MEMBERS; i++) {
    asked[i] = (l->can_send & (1u << i)) ? l->members[i] : NULL;
  }
  l->can_send = 0;
  l->can_send_registered = false;
  uint8_t event[] = { ATT_EVENT_CAN_SEND_NOW, 0 };
  for (int i = 0; i < LINK_MEMBERS; i++) {
    picoruby_btstack_client_t *c = asked[i];
    if (c == NULL || l->members[i] != c || !c->held || c->on_event == NULL) continue;
    c->on_event(HCI_EVENT_PACKET, 0, event, sizeof(event));
  }
}

uint8_t
picoruby_btstack_request_can_send_now(picoruby_btstack_client_t *client, hci_con_handle_t conn)
{
  link_t *l = link_find(conn);
  int m = l ? link_member(l, client) : -1;
  if (m < 0) return ERROR_CODE_UNKNOWN_CONNECTION_IDENTIFIER;
  l->can_send |= (uint8_t)(1u << m);
  if (l->can_send_registered) return ERROR_CODE_SUCCESS;
  l->can_send_reg.callback = can_send_now;
  l->can_send_reg.context = l;
  l->can_send_registered = true;  /* before: BTstack may call can_send_now at once */
  uint8_t rc = att_server_request_to_send_notification(&l->can_send_reg, conn);
  if (rc != ERROR_CODE_SUCCESS) {
    l->can_send_registered = false;
    l->can_send = 0;
  }
  return rc;
}

/* --- the joined ATT database --------------------------------------- */

#define ENTRY_HEADER 6            /* size, flags, handle */

static uint16_t
rd16(const uint8_t *p)
{
  return (uint16_t)(p[0] | (p[1] << 8));
}

static void
wr16(uint8_t *p, uint16_t v)
{
  p[0] = (uint8_t)v;
  p[1] = (uint8_t)(v >> 8);
}

/* An entry's UUID when it is a 16-bit one, 0 otherwise */
static uint16_t
entry_uuid16(const uint8_t *e)
{
  if (rd16(e + 2) & ATT_PROPERTY_UUID128) return 0;
  return rd16(e + ENTRY_HEADER);
}

static const uint8_t *
entry_value(const uint8_t *e, uint16_t *len)
{
  uint16_t size = rd16(e);
  uint16_t head = (rd16(e + 2) & ATT_PROPERTY_UUID128) ? ENTRY_HEADER + 16 : ENTRY_HEADER + 2;
  *len = size > head ? (uint16_t)(size - head) : 0;
  return e + head;
}

static size_t
db_size(const uint8_t *db)
{
  if (db == NULL) return 0;
  size_t pos = 1;                 /* version */
  for (;;) {
    uint16_t size = rd16(db + pos);
    if (size == 0) break;
    pos += size;
  }
  return pos + 2;
}

static bool
is_service(uint16_t uuid16)
{
  return uuid16 == GATT_PRIMARY_SERVICE_UUID || uuid16 == GATT_SECONDARY_SERVICE_UUID;
}

/* Clients in the joined order: the others as they came, the one of lowest
 * priority first... in practice the BLE class (priority 1) last, so that
 * another client's GAP / GATT services win, as on ESP32 */
static int
join_order(picoruby_btstack_client_t **out, int max)
{
  int n = 0;
  int lowest = 0x7fffffff, highest = -0x7fffffff;
  for (picoruby_btstack_client_t *c = clients; c; c = c->next) {
    if (c->priority < lowest) lowest = c->priority;
    if (c->priority > highest) highest = c->priority;
  }
  for (int p = lowest; p <= highest && n < max; p++) {
    for (picoruby_btstack_client_t *c = clients; c && n < max; c = c->next) {
      if (c->priority == p && c->held && c->att_db) out[n++] = c;
    }
  }
  return n;
}

static void
clear_att_ranges(void)
{
  for (picoruby_btstack_client_t *c = clients; c; c = c->next) {
    c->att_base = 0;
    c->att_first = 0;
    c->att_last = 0;
  }
}

/* Join the clients' databases into *joined (malloc; NULL when no client has
 * one). false when there is no memory for it: then nothing has changed,
 * the clients' handle ranges included, and the database in use stays. */
static bool
join_databases(uint8_t **joined)
{
  picoruby_btstack_client_t *order[8];
  int n = join_order(order, 8);
  size_t total = 3;
  for (int i = 0; i < n; i++) total += db_size(order[i]->att_db);
  if (n == 0) {
    clear_att_ranges();
    *joined = NULL;
    return true;
  }

  uint8_t *out = (uint8_t *)malloc(total);
  if (out == NULL) {
    printf("BLE: no memory for the ATT database (%u bytes); the previous one stays\n", (unsigned)total);
    return false;
  }
  clear_att_ranges();
  size_t pos = 0;
  out[pos++] = 0x01;              /* ATT_DB_VERSION */
  uint16_t base = 0;
  bool have_gap = false, have_gatt = false;

  for (int i = 0; i < n; i++) {
    picoruby_btstack_client_t *c = order[i];
    const uint8_t *db = c->att_db;
    if (db[0] != 0x01) {
      printf("BLE: %s: ATT database version %u, not joined\n", c->name ? c->name : "?", db[0]);
      continue;
    }
    c->att_base = base;
    uint16_t last = 0;
    bool skipping = false;
    size_t p = 1;
    for (;;) {
      const uint8_t *e = db + p;
      uint16_t size = rd16(e);
      if (size == 0) break;
      p += size;
      uint16_t handle = rd16(e + 4);
      if (handle > last) last = handle;
      uint16_t uuid = entry_uuid16(e);
      if (is_service(uuid)) {
        uint16_t vlen;
        const uint8_t *v = entry_value(e, &vlen);
        uint16_t svc = vlen == 2 ? rd16(v) : 0;
        skipping = false;
        if (svc == ORG_BLUETOOTH_SERVICE_GENERIC_ACCESS) {
          skipping = have_gap;
          have_gap = true;
        } else if (svc == ORG_BLUETOOTH_SERVICE_GENERIC_ATTRIBUTE) {
          skipping = have_gatt;
          have_gatt = true;
        }
      }
      if (skipping) continue;

      uint8_t *o = out + pos;
      memcpy(o, e, size);
      pos += size;
      wr16(o + 4, (uint16_t)(handle + base));
      if (c->att_first == 0) c->att_first = (uint16_t)(handle + base);
      /* handles inside values: a characteristic declaration's value handle,
       * an include's service range */
      uint16_t vlen;
      uint8_t *v = (uint8_t *)entry_value(o, &vlen);
      if (uuid == GATT_CHARACTERISTICS_UUID && vlen >= 3) {
        wr16(v + 1, (uint16_t)(rd16(v + 1) + base));
      } else if (uuid == GATT_INCLUDE_SERVICE_UUID && vlen >= 4) {
        wr16(v, (uint16_t)(rd16(v) + base));
        wr16(v + 2, (uint16_t)(rd16(v + 2) + base));
      }
    }
    c->att_last = (uint16_t)(last + base);
    if (c->att_first == 0) c->att_first = c->att_last + 1;   /* all skipped */
    base = (uint16_t)(last + base);
  }
  out[pos++] = 0;
  out[pos++] = 0;
  *joined = out;
  return true;
}

static picoruby_btstack_client_t *
att_client_for(uint16_t handle)
{
  for (picoruby_btstack_client_t *c = clients; c; c = c->next) {
    if (c->held && c->att_db && handle > c->att_base && handle <= c->att_last) return c;
  }
  return NULL;
}

uint16_t
picoruby_btstack_att_handle(const picoruby_btstack_client_t *client, uint16_t handle)
{
  if (client == NULL || client->att_db == NULL || client->att_last == 0) return 0;
  if (handle == 0) return 0;
  uint32_t joined = (uint32_t)handle + client->att_base;
  if (joined > client->att_last) return 0;    /* another client's, or nobody's */
  return (uint16_t)joined;
}

static uint16_t
att_read(hci_con_handle_t conn, uint16_t handle, uint16_t offset, uint8_t *buffer, uint16_t buffer_size)
{
  picoruby_btstack_client_t *c = att_client_for(handle);
  if (c == NULL || c->att_read == NULL) return 0;
  return c->att_read(conn, (uint16_t)(handle - c->att_base), offset, buffer, buffer_size);
}

static int
att_write(hci_con_handle_t conn, uint16_t handle, uint16_t mode, uint16_t offset, uint8_t *buffer, uint16_t buffer_size)
{
  /* Handle 0 is BTstack's transaction control for a prepared write, not an
   * attribute: ATT_TRANSACTION_MODE_VALIDATE (its result is the Execute
   * Write's), EXECUTE and CANCEL. No client acts on it (each takes the
   * prepared parts as they come), as before the host was shared. */
  if (handle == 0) return 0;
  picoruby_btstack_client_t *c = att_client_for(handle);
  /* BTstack calls this for dynamic attributes only: no client means nobody
   * would receive the data (a client let go, or its database changed and
   * the new one is not in yet) */
  if (c == NULL) return ATT_ERROR_WRITE_NOT_PERMITTED;
  if (c->att_write == NULL) return 0;
  int rc = c->att_write(conn, (uint16_t)(handle - c->att_base), mode, offset, buffer, buffer_size);
  /* (after the callback: it may have joined the link there) */
  link_t *l = link_find(conn);
  int m = l ? link_member(l, c) : -1;
  if (m >= 0) l->written |= (uint8_t)(1u << m);
  return rc;
}

/* A database change could not be put in (no memory): tried again on the
 * next change and when the HCI comes up */
static bool db_pending;

static void
install_database(void)
{
  uint8_t *db;
  if (!join_databases(&db)) {
    /* the previous database and its handle ranges stay: a client that let
     * go is no longer called (att_client_for takes holders only) */
    db_pending = true;
    return;
  }
  db_pending = false;
  att_set_db(db ? db : empty_db);
  free(joined_db);                /* the ATT server reads it only when asked */
  joined_db = db;
}

static void went_down(int reason);

/* Power the HCI off. The clients' links and procedures are gone from here
 * on: HCI_STATE_OFF comes later, after the disconnections and a wait of 50
 * ms. While it is on its way down already, leave it alone:
 * hci_power_control() would stop the timer that ends that wait, and
 * HCI_STATE_OFF would never come. */
static void
power_off(int reason)
{
  went_down(reason);
  if (hci_get_state() != HCI_STATE_HALTING) hci_power_control(HCI_POWER_OFF);
}

/* The databases changed: put the new one in, at once when no central is
 * connected to us (nobody has read it yet), else across an HCI restart (all
 * links drop: BTstack has no way to restart only those). Links we made as a
 * central are not a reason to restart. */
static void
database_changed(void)
{
  if (!stack_inited) return;
  if (restart_pending) return;    /* it goes in when the HCI is off */
  if (!powered || !ready || !peripheral_links_up()) {
    install_database();
    return;
  }
  restart_pending = true;
  power_off(PICORUBY_BTSTACK_REASON_RESTART);
}

void
picoruby_btstack_set_att_db(picoruby_btstack_client_t *client, const uint8_t *db,
                            att_read_callback_t read_cb, att_write_callback_t write_cb)
{
  if (client == NULL) return;
  bool changed = client->att_db != db;
  if (changed) {
    /* Until the new joined database is in, the client's handles in the one
     * in use are not its handles any more: no client answers for them
     * (reads return nothing, writes an error, picoruby_btstack_att_handle
     * 0). The others keep theirs. A successful join sets the range again;
     * after a failed one (no memory) it stays empty until the next. */
    client->att_base = 0;
    client->att_first = 0;
    client->att_last = 0;
  }
  client->att_db = db;
  client->att_read = read_cb;
  client->att_write = write_cb;
  if (changed && client->held) database_changed();
}

/* --- procedures ---------------------------------------------------- */

static void
stop_proc_of(picoruby_btstack_client_t *c, int proc)
{
  if (proc == PICORUBY_BTSTACK_PROC_ADV) {
    if (adv_client == c) {
      gap_advertisements_enable(0);
      adv_client = NULL;
    }
  } else {
    if (scan_client == c) {
      gap_stop_scan();
      scan_client = NULL;
    }
    if (connect_client == c) {
      gap_connect_cancel();
      connect_client = NULL;
    }
  }
}

bool
picoruby_btstack_claim(picoruby_btstack_client_t *client, int proc)
{
  if (client == NULL || proc < 0 || proc >= PICORUBY_BTSTACK_PROC_COUNT) return false;
  picoruby_btstack_client_t *h = proc_holder[proc];
  if (h != NULL && h != client) {
    if (client->priority <= h->priority) {
      client->waiting |= (uint8_t)(1u << proc);
      return false;
    }
    printf("BLE: %s takes %s from %s\n", client->name ? client->name : "?",
           proc == PICORUBY_BTSTACK_PROC_ADV ? "advertising" : "scanning",
           h->name ? h->name : "?");
    stop_proc_of(h, proc);
    h->waiting |= (uint8_t)(1u << proc);
    proc_holder[proc] = client;
    if (h->yield) h->yield(proc);
  }
  proc_holder[proc] = client;
  client->waiting &= (uint8_t)~(1u << proc);
  return true;
}

void
picoruby_btstack_unclaim(picoruby_btstack_client_t *client, int proc)
{
  if (client == NULL || proc < 0 || proc >= PICORUBY_BTSTACK_PROC_COUNT) return;
  if (proc_holder[proc] != client) return;
  stop_proc_of(client, proc);
  proc_holder[proc] = NULL;
  for (picoruby_btstack_client_t *c = clients; c; c = c->next) {
    if (proc_holder[proc] != NULL) break;    /* a woken one claimed it */
    if (c != client && c->held && (c->waiting & (1u << proc))) {
      c->waiting &= (uint8_t)~(1u << proc);
      if (c->proc_free) c->proc_free(proc);
    }
  }
}

bool
picoruby_btstack_holds(const picoruby_btstack_client_t *client, int proc)
{
  if (proc < 0 || proc >= PICORUBY_BTSTACK_PROC_COUNT) return false;
  return client != NULL && proc_holder[proc] == client;
}

bool
picoruby_btstack_advertise(picoruby_btstack_client_t *client, bool on)
{
  if (!on) {
    if (adv_client == client) {
      gap_advertisements_enable(0);
      adv_client = NULL;
    }
    return true;
  }
  if (!client->held || !picoruby_btstack_holds(client, PICORUBY_BTSTACK_PROC_ADV)) return false;
  adv_client = client;
  gap_advertisements_enable(1);
  return true;
}

bool
picoruby_btstack_advertising(const picoruby_btstack_client_t *client)
{
  return client != NULL && adv_client == client;
}

bool
picoruby_btstack_scan(picoruby_btstack_client_t *client, bool on)
{
  if (!on) {
    if (scan_client == client) {
      gap_stop_scan();
      scan_client = NULL;
    }
    return true;
  }
  if (!client->held || !picoruby_btstack_holds(client, PICORUBY_BTSTACK_PROC_CENTRAL)) return false;
  scan_client = client;
  gap_start_scan();
  return true;
}

bool
picoruby_btstack_scanning(const picoruby_btstack_client_t *client)
{
  return client != NULL && scan_client == client;
}

uint8_t
picoruby_btstack_connect(picoruby_btstack_client_t *client, bd_addr_t addr, bd_addr_type_t addr_type)
{
  if (!client->held || !picoruby_btstack_holds(client, PICORUBY_BTSTACK_PROC_CENTRAL)) {
    return ERROR_CODE_COMMAND_DISALLOWED;
  }
  if (scan_client == client) {    /* connect with the scan off */
    gap_stop_scan();
    scan_client = NULL;
  }
  uint8_t rc = gap_connect(addr, addr_type);
  if (rc == ERROR_CODE_SUCCESS) connect_client = client;
  return rc;
}

void
picoruby_btstack_connect_cancel(picoruby_btstack_client_t *client)
{
  if (connect_client != client) return;
  gap_connect_cancel();
  connect_client = NULL;
}

bool
picoruby_btstack_connecting(const picoruby_btstack_client_t *client)
{
  return client != NULL && connect_client == client;
}

static void
clear_procs(void)
{
  for (int i = 0; i < PICORUBY_BTSTACK_PROC_COUNT; i++) proc_holder[i] = NULL;
  for (picoruby_btstack_client_t *c = clients; c; c = c->next) c->waiting = 0;
  adv_client = NULL;
  scan_client = NULL;
  connect_client = NULL;
  last_connect_event_client = NULL;
}

/* --- events -------------------------------------------------------- */

static void
deliver(picoruby_btstack_client_t *c, uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size)
{
  if (c && c->held && c->on_event) c->on_event(packet_type, channel, packet, size);
}

static void
deliver_all(uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size)
{
  for (picoruby_btstack_client_t *c = clients; c; c = c->next) {
    deliver(c, packet_type, channel, packet, size);
  }
}

static void
deliver_to_link(hci_con_handle_t conn, uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size)
{
  link_t *l = link_find(conn);
  if (l == NULL) return;
  for (int i = 0; i < LINK_MEMBERS; i++) {
    deliver(l->members[i], packet_type, channel, packet, size);
  }
}

static void
went_down(int reason)
{
  bool was = ready;
  ready = false;
  links_clear();
  clear_procs();
  if (!was) return;
  for (picoruby_btstack_client_t *c = clients; c; c = c->next) {
    if (c->held && c->on_reset) c->on_reset(reason);
  }
}

static void
state_event(uint8_t state)
{
  if (state == HCI_STATE_WORKING) {
    if (ready) return;
    if (db_pending) install_database();   /* no link is up yet */
    ready = true;
    for (picoruby_btstack_client_t *c = clients; c; c = c->next) {
      if (c->held && c->on_ready) c->on_ready();
    }
    return;
  }
  if (state != HCI_STATE_OFF) return;
  went_down(PICORUBY_BTSTACK_REASON_STOPPED);   /* (nothing left to do after power_off) */
  if (restart_pending) {
    restart_pending = false;
    install_database();
    if (powered) hci_power_control(HCI_POWER_ON);
  }
}

/* GAP_SUBEVENT_LE_CONNECTION_COMPLETE: whose link it is */
static void
connection_complete(uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size)
{
  uint8_t status = gap_subevent_le_connection_complete_get_status(packet);
  hci_con_handle_t conn = gap_subevent_le_connection_complete_get_connection_handle(packet);
  bool central = gap_subevent_le_connection_complete_get_role(packet) == HCI_ROLE_MASTER;
  picoruby_btstack_client_t *c;
  if (central) {
    c = connect_client;
    connect_client = NULL;
  } else {
    c = adv_client;
    if (status == ERROR_CODE_SUCCESS && adv_client) {
      /* the controller stopped advertising; BTstack would start it again
       * for another link. One link per advertising, as with NimBLE. */
      gap_advertisements_enable(0);
      adv_client = NULL;
    }
  }
  if (c && !c->held) c = NULL;
  last_connect_event_client = c;
  if (status == ERROR_CODE_SUCCESS) {
    link_t *l = c ? link_add(conn, c) : NULL;
    if (l == NULL) {
      /* made for nobody (its client let go meanwhile), or no room */
      gap_disconnect(conn);
      return;
    }
    gap_subevent_le_connection_complete_get_peer_address(packet, l->peer);
    l->peer_type = gap_subevent_le_connection_complete_get_peer_address_type(packet);
    l->interval = gap_subevent_le_connection_complete_get_conn_interval(packet);
    l->peripheral = !central;
  }
  deliver(c, packet_type, channel, packet, size);
  if (!central && status == ERROR_CODE_SUCCESS && c) {
    /* the advertising that made the link ended */
    picoruby_btstack_unclaim(c, PICORUBY_BTSTACK_PROC_ADV);
  }
}

static void
le_meta_event(uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size)
{
  switch (hci_event_le_meta_get_subevent_code(packet)) {
    case HCI_SUBEVENT_LE_CONNECTION_COMPLETE:
    case HCI_SUBEVENT_LE_ENHANCED_CONNECTION_COMPLETE_V1:
    case HCI_SUBEVENT_LE_ENHANCED_CONNECTION_COMPLETE_V2: {
      /* after the GAP event of the same connection */
      picoruby_btstack_client_t *c = last_connect_event_client;
      last_connect_event_client = NULL;
      deliver(c, packet_type, channel, packet, size);
      break;
    }
    case HCI_SUBEVENT_LE_ADVERTISING_REPORT:
    case HCI_SUBEVENT_LE_EXTENDED_ADVERTISING_REPORT:
      deliver(scan_client, packet_type, channel, packet, size);
      break;
    case HCI_SUBEVENT_LE_CONNECTION_UPDATE_COMPLETE: {
      hci_con_handle_t conn = hci_subevent_le_connection_update_complete_get_connection_handle(packet);
      link_t *l = link_find(conn);
      if (l && hci_subevent_le_connection_update_complete_get_status(packet) == ERROR_CODE_SUCCESS) {
        l->interval = hci_subevent_le_connection_update_complete_get_conn_interval(packet);
      }
      deliver_to_link(conn, packet_type, channel, packet, size);
      break;
    }
    default:
      deliver_all(packet_type, channel, packet, size);
      break;
  }
}

static void
owner_event(uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size)
{
  if (packet_type != HCI_EVENT_PACKET) {
    deliver_all(packet_type, channel, packet, size);
    return;
  }
  uint8_t type = hci_event_packet_get_type(packet);
  switch (type) {
    case BTSTACK_EVENT_STATE:
      state_event(btstack_event_state_get_state(packet));
      return;

    case HCI_EVENT_META_GAP:
      if (hci_event_gap_meta_get_subevent_code(packet) == GAP_SUBEVENT_LE_CONNECTION_COMPLETE) {
        connection_complete(packet_type, channel, packet, size);
      } else {
        deliver_all(packet_type, channel, packet, size);
      }
      return;

    case HCI_EVENT_LE_META:
      le_meta_event(packet_type, channel, packet, size);
      return;

    case GAP_EVENT_ADVERTISING_REPORT:
    case GAP_EVENT_EXTENDED_ADVERTISING_REPORT:
      deliver(scan_client, packet_type, channel, packet, size);
      return;

    case HCI_EVENT_DISCONNECTION_COMPLETE: {
      hci_con_handle_t conn = hci_event_disconnection_complete_get_connection_handle(packet);
      deliver_to_link(conn, packet_type, channel, packet, size);
      link_t *l = link_find(conn);
      if (l) link_free(l);
      return;
    }

    case HCI_EVENT_ENCRYPTION_CHANGE:
    case HCI_EVENT_ENCRYPTION_CHANGE_V2:
    case HCI_EVENT_ENCRYPTION_KEY_REFRESH_COMPLETE:
      /* status, handle */
      deliver_to_link(little_endian_read_16(packet, 3), packet_type, channel, packet, size);
      return;

    case SM_EVENT_JUST_WORKS_REQUEST:
      /* No input, no output: confirm Just Works pairing, for every client */
      sm_just_works_confirm(sm_event_just_works_request_get_handle(packet));
      deliver_to_link(sm_event_just_works_request_get_handle(packet), packet_type, channel, packet, size);
      return;

    case ATT_EVENT_CONNECTED:
      /* address type, address, handle */
      deliver_to_link(little_endian_read_16(packet, 9), packet_type, channel, packet, size);
      return;
    case ATT_EVENT_DISCONNECTED:
      deliver_to_link(little_endian_read_16(packet, 2), packet_type, channel, packet, size);
      return;
    case ATT_EVENT_MTU_EXCHANGE_COMPLETE:
      deliver_to_link(att_event_mtu_exchange_complete_get_handle(packet), packet_type, channel, packet, size);
      return;
    case ATT_EVENT_CAN_SEND_NOW:
      /* att_server_request_can_send_now_event: use
       * picoruby_btstack_request_can_send_now instead */
      return;

    default:
      if (type >= SM_EVENT_SECURITY_REQUEST && type <= SM_EVENT_REENCRYPTION_COMPLETE) {
        /* every SM event starts with the handle */
        deliver_to_link(little_endian_read_16(packet, 2), packet_type, channel, packet, size);
        return;
      }
      deliver_all(packet_type, channel, packet, size);
      return;
  }
}

/* --- set up, power ------------------------------------------------- */

static void
do_work(async_context_t *ctx, async_when_pending_worker_t *w)
{
  (void)ctx; (void)w;
  for (picoruby_btstack_client_t *c = clients; c; c = c->next) {
    if (c->work) {
      c->work = false;
      if (c->held && c->on_work) c->on_work();
    }
  }
}

void
picoruby_btstack_request(picoruby_btstack_client_t *client)
{
  if (client == NULL || !client->held || !worker_added) return;
  client->work = true;
  async_context_set_work_pending(cyw43_arch_async_context(), &worker);
}

static void
stack_init(void)
{
  if (stack_inited) return;
  for (int i = 0; i < MAX_LINKS; i++) link_free(&links[i]);
  l2cap_init();
  sm_init();
  /* Just Works, bonded, Secure Connections when the peer has them (if true,
   * LEGACY pairing would fail) */
  sm_set_io_capabilities(IO_CAPABILITY_NO_INPUT_NO_OUTPUT);
  sm_set_authentication_requirements(SM_AUTHREQ_SECURE_CONNECTION | SM_AUTHREQ_BONDING);
  sm_set_secure_connections_only_mode(false);
  gap_set_max_number_peripheral_connections(PICORUBY_BTSTACK_MAX_PERIPHERAL_LINKS);
  att_server_init(empty_db, att_read, att_write);
  att_server_register_packet_handler(owner_event);
  gatt_client_init();

  hci_reg.callback = owner_event;
  hci_add_event_handler(&hci_reg);
  sm_reg.callback = owner_event;
  sm_add_event_handler(&sm_reg);
  stack_inited = true;
}

int
picoruby_btstack_acquire(picoruby_btstack_client_t *client)
{
  if (client == NULL) return -1;
  if (client->held) return 0;
  if (!picoruby_btstack_cyw43_up()) {
    printf("BLE: CYW43 is not up (call CYW43.init first)\n");
    return -1;
  }
  if (!worker_added) {
    worker.do_work = do_work;
    async_context_add_when_pending_worker(cyw43_arch_async_context(), &worker);
    worker_added = true;
  }
  stack_init();

  bool known = false;
  picoruby_btstack_client_t **tail = &clients;
  for (; *tail; tail = &(*tail)->next) {
    if (*tail == client) known = true;
  }
  if (!known) {
    client->next = NULL;
    *tail = client;
  }
  client->held = true;
  client->work = false;
  client->waiting = 0;
  if (client->att_db) database_changed();
  if (!powered) {
    powered = true;
    if (hci_get_state() == HCI_STATE_HALTING) {
      /* The last holder let go just now. BTstack would take the power on,
       * but without HCI_STATE_OFF, and it would forget the links still up
       * without giving them back to their pool (no connection could be
       * made after that): wait for the off. */
      restart_pending = true;
    } else {
      hci_power_control(HCI_POWER_ON);
    }
  } else if (ready && !restart_pending && client->on_ready) {
    client->on_ready();
  }
  return 0;
}

void
picoruby_btstack_release(picoruby_btstack_client_t *client)
{
  if (client == NULL || !client->held) return;
  for (int i = 0; i < PICORUBY_BTSTACK_PROC_COUNT; i++) picoruby_btstack_unclaim(client, i);
  /* (also the parts of a procedure it had without a claim) */
  stop_proc_of(client, PICORUBY_BTSTACK_PROC_ADV);
  stop_proc_of(client, PICORUBY_BTSTACK_PROC_CENTRAL);
  if (last_connect_event_client == client) last_connect_event_client = NULL;
  for (int i = 0; i < MAX_LINKS; i++) {
    int m = link_member(&links[i], client);
    if (m >= 0) {
      links[i].members[m] = NULL;   /* its events are dropped from now on */
      links[i].can_send &= (uint8_t)~(1u << m);
      links[i].written &= (uint8_t)~(1u << m);
      /* nobody else uses it: let it go (its client should have already) */
      if (!link_has_members(&links[i])) gap_disconnect(links[i].conn);
    }
  }
  client->held = false;
  client->work = false;
  client->waiting = 0;
  bool had_db = client->att_db != NULL;
  if (!held_by_other(client)) {
    if (had_db) install_database();
    if (powered) {
      powered = false;
      restart_pending = false;
      power_off(PICORUBY_BTSTACK_REASON_STOPPED);
    }
  } else if (had_db) {
    database_changed();
  }
}
