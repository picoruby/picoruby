#ifndef PICORUBY_BTSTACK_OWNER_H_
#define PICORUBY_BTSTACK_OWNER_H_

/*
 * Shared BTstack host (RP2040 / RP2350 with a CYW43439: Pico W / Pico 2 W)
 *
 * BTstack has one of everything: L2CAP, the security manager, the ATT
 * server and its database, the GATT client, one advertising set, one scan,
 * one HCI power switch. The owner sets them up once and lets several
 * clients use them side by side -- the BLE class (picoruby-ble) and C
 * transports such as BLE-MIDI -- like nimble_owner on ESP32:
 *
 * - Power: the HCI is on while at least one client holds the host
 *   (picoruby_btstack_acquire / release). on_ready / on_reset tell the
 *   clients when it comes up and goes down.
 * - ATT database: each client gives its own (BTstack format, as
 *   compile_gatt.py or BLE::GattDatabase make it), with its own handles
 *   from 1. The owner joins them into the one database of the ATT server,
 *   moving each client's handles up past the previous ones, and calls the
 *   client's read / write callback with its own handles again. A Generic
 *   Access (0x1800) or Generic Attribute (0x1801) service is kept only once:
 *   the BLE class comes last, so another client's one wins (as on ESP32).
 *   A change of the database while a central is connected to us restarts
 *   the HCI (all links drop; on_reset, then on_ready): it may have read the
 *   old one. Links we made as a central do not count.
 * - Procedures the controller runs one at a time -- advertising and the
 *   central's scan / connection setup -- are claimed
 *   (picoruby_btstack_claim / unclaim). A claim of higher priority takes
 *   the procedure (the holder's yield stops it); a refused claimant hears
 *   proc_free when it is free again. Start and stop them with
 *   picoruby_btstack_advertise / scan / connect, so that the owner knows
 *   whose they are.
 * - Events: the owner gets the HCI, SM and ATT server events and hands each
 *   to the clients concerned: a link's to its members, advertising reports
 *   to the scanner, the rest to every client holding the host. A link's
 *   first member is the client that made it (the advertiser or the one
 *   connecting); a connection made for nobody (its advertiser or connector
 *   let go meanwhile) is disconnected.
 * - Links and the GATT server: all advertisers share one address and the
 *   peer sees the one joined database, so a central that connects through
 *   one client's advertising may use another client's service (macOS
 *   reconnects a BLE-MIDI device by its address, whoever advertises then).
 *   A client whose ATT write callback hears a link it is not a member of
 *   takes it with picoruby_btstack_link_join(): from then on the link's
 *   events come to it too. When the peer has written nothing to the maker's
 *   database yet, it came for the joiner's: the link is handed over (the
 *   maker hears a disconnection and may advertise again), else shared.
 *
 * Threading: R2P2 runs the CYW43 in poll mode. BTstack, its callbacks and
 * its timers run only where the async_context is polled (picoruby-machine's
 * scheduler hook and idle), in thread context, as does the VM: the owner
 * and its clients take no locks. Nothing here may be called from an
 * interrupt handler, except picoruby_btstack_request().
 *
 * The CYW43 must be up first (CYW43.init in Ruby; picoruby-cyw43 keeps its
 * own flag of that, so the owner does not bring it up).
 */

#include <stdint.h>
#include <stdbool.h>

#include "btstack.h"

#ifdef __cplusplus
extern "C" {
#endif

#define PICORUBY_BTSTACK_PROC_ADV     0   /* advertising */
#define PICORUBY_BTSTACK_PROC_CENTRAL 1   /* scanning or initiating a connection */
#define PICORUBY_BTSTACK_PROC_COUNT   2

/* on_reset: the owner powered the HCI off (the last client let go) or
 * restarts it for a new ATT database */
#define PICORUBY_BTSTACK_REASON_STOPPED (-1)
#define PICORUBY_BTSTACK_REASON_RESTART (-2)

typedef struct picoruby_btstack_client {
  const char *name;
  /* Claims of a higher priority take a procedure from a lower one */
  int priority;
  /* The client's ATT database (NULL: none) and its callbacks, with the
   * client's own handles. Set with picoruby_btstack_set_att_db() once the
   * client holds the host. */
  const uint8_t *att_db;
  att_read_callback_t att_read;
  att_write_callback_t att_write;
  /* The HCI is working (also called by acquire when it already is) */
  void (*on_ready)(void);
  /* The HCI went down: every link and procedure of the client is gone */
  void (*on_reset)(int reason);
  /* The client's HCI / SM / ATT events (see the top) */
  btstack_packet_handler_t on_event;
  /* Runs on the next poll after picoruby_btstack_request() */
  void (*on_work)(void);
  /* A procedure was taken away: it is stopped already (the owner stopped
   * the advertising / scan / connection setup); forget it. proc_free
   * follows when it is free again. */
  void (*yield)(int proc);
  /* A procedure the client was refused or lost is free again: claim it
   * again if still wanted */
  void (*proc_free)(int proc);

  /* owner's */
  bool held;
  volatile bool work;
  uint8_t waiting;            /* procedures refused / lost, bit per proc */
  uint16_t att_base;          /* its handles in the joined database: + att_base */
  uint16_t att_first, att_last;
  struct picoruby_btstack_client *next;
} picoruby_btstack_client_t;

/* Hold the host for `client`, powering the HCI on when it is off. Returns
 * 0, or -1 when the CYW43 is not up (CYW43.init). */
int picoruby_btstack_acquire(picoruby_btstack_client_t *client);
/* Let go: the owner stops the client's advertising / scan / connection
 * setup and forgets its links (their events are dropped; disconnect them
 * first). The last holder powers the HCI off. */
void picoruby_btstack_release(picoruby_btstack_client_t *client);
/* Whether a client other than `self` holds the host */
bool picoruby_btstack_shared(const picoruby_btstack_client_t *self);
/* The HCI is working */
bool picoruby_btstack_ready(void);
/* The CYW43 is up */
bool picoruby_btstack_cyw43_up(void);

/* Set (or drop, db NULL) the client's ATT database. The owner joins the
 * databases again; while a central is connected to us, every link drops (see
 * the top). */
void picoruby_btstack_set_att_db(picoruby_btstack_client_t *client, const uint8_t *db,
                                 att_read_callback_t read_cb, att_write_callback_t write_cb);
/* A handle of the client's database in the joined one (0 when it has none,
 * or when the handle is above its last one) */
uint16_t picoruby_btstack_att_handle(const picoruby_btstack_client_t *client, uint16_t handle);

/* Claim / let go of a procedure. claim: true when the caller may start it
 * now. */
bool picoruby_btstack_claim(picoruby_btstack_client_t *client, int proc);
void picoruby_btstack_unclaim(picoruby_btstack_client_t *client, int proc);
bool picoruby_btstack_holds(const picoruby_btstack_client_t *client, int proc);

/* Advertising: set the parameters and data with gap_advertisements_* /
 * gap_scan_response_set_data first (BTstack keeps the pointers), then turn
 * it on. On needs the claim. The controller stops advertising when a
 * central connects: the owner then turns it off and lets go of the claim
 * (the link is the advertiser's). Off keeps the claim. */
bool picoruby_btstack_advertise(picoruby_btstack_client_t *client, bool on);
bool picoruby_btstack_advertising(const picoruby_btstack_client_t *client);
/* Scanning: set the parameters with gap_set_scan_params first. On needs the
 * claim. Off keeps the claim. */
bool picoruby_btstack_scan(picoruby_btstack_client_t *client, bool on);
bool picoruby_btstack_scanning(const picoruby_btstack_client_t *client);
/* Initiate a connection (gap_connect; set gap_set_connection_parameters
 * first). Needs the claim. The connection complete event (success or not)
 * goes to the client, which keeps the claim until it lets go. Returns a
 * BTstack status. */
uint8_t picoruby_btstack_connect(picoruby_btstack_client_t *client, bd_addr_t addr,
                                 bd_addr_type_t addr_type);
void picoruby_btstack_connect_cancel(picoruby_btstack_client_t *client);
bool picoruby_btstack_connecting(const picoruby_btstack_client_t *client);

/* The client that made the link (NULL: none, or it let go) */
picoruby_btstack_client_t *picoruby_btstack_link_owner(hci_con_handle_t conn);
/* Whether the link's events come to the client */
bool picoruby_btstack_link_member(const picoruby_btstack_client_t *client, hci_con_handle_t conn);
/* Have the link's events come to the client too, or hand the link over to
 * it (see the top). false: no such link, or no room (a link has 3 members
 * at most). */
bool picoruby_btstack_link_join(picoruby_btstack_client_t *client, hci_con_handle_t conn);
/* The peer of the link (bd_addr_t most significant first) and its
 * connection interval (1.25 ms); false: no such link */
bool picoruby_btstack_link_peer(hci_con_handle_t conn, bd_addr_t addr, uint8_t *addr_type,
                                uint16_t *interval);
/* Ask for an ATT_EVENT_CAN_SEND_NOW ({0xB7, 0}) on a link the client is a
 * member of, delivered to the client's on_event
 * (att_server_request_can_send_now_event has one registration for
 * everybody). Returns a BTstack status. */
uint8_t picoruby_btstack_request_can_send_now(picoruby_btstack_client_t *client,
                                              hci_con_handle_t conn);

/* Have client->on_work run on the next poll. Safe from an interrupt handler
 * and from the VM. Does nothing while the client does not hold the host. */
void picoruby_btstack_request(picoruby_btstack_client_t *client);

#ifdef __cplusplus
}
#endif

#endif /* PICORUBY_BTSTACK_OWNER_H_ */
