#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#include "../../include/ble.h"
#include "../../include/ble_peripheral.h"
#include "../../include/ble_central.h"

#include "host/ble_hs.h"
#include "host/ble_gap.h"
#include "host/ble_gatt.h"
#include "host/ble_uuid.h"
#include "os/os_mbuf.h"

#include "ble_common.h"
#include "nimble_owner.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "esp_log.h"

static const char *BLE_TAG = "prb_ble_evq";

#define EVT_BTSTACK_STATE 0x60
#define EVT_DISCONNECTION_COMPLETE 0x05
#define EVT_LE_META 0x3E
#define EVT_ATT_MTU_EXCHANGE_COMPLETE 0xB5
#define EVT_GAP_ADVERTISING_REPORT 0xDA
#define EVT_GATT_QUERY_COMPLETE 0xA0
#define EVT_GATT_SERVICE_QUERY_RESULT 0xA1
#define EVT_GATT_CHARACTERISTIC_QUERY_RESULT 0xA2
#define EVT_GATT_ALL_DESCRIPTORS_QUERY_RESULT 0xA4
#define EVT_GATT_CHARACTERISTIC_VALUE_QUERY_RESULT 0xA5

#define HCI_STATE_OFF 0
#define HCI_STATE_INITIALIZING 1
#define HCI_STATE_WORKING 2
#define HCI_STATE_HALTING 3
#define HCI_STATE_SLEEPING 4
#define HCI_STATE_FALLING_ASLEEP 5
#define HCI_POWER_ON 1
#define HCI_POWER_SLEEP 2

#define BLOB_FLAG_READ 0x0002
#define BLOB_FLAG_WRITE_NO_RSP 0x0004
#define BLOB_FLAG_WRITE 0x0008
#define BLOB_FLAG_DYNAMIC 0x0100
#define BLOB_FLAG_LONG_UUID 0x0200
#define BLOB_FLAG_READ_ENCRYPTED 0x0400
#define BLOB_FLAG_READ_AUTHENTICATED 0x0800
#define BLOB_FLAG_WRITE_ENCRYPTED 0x0001
#define BLOB_FLAG_WRITE_AUTHENTICATED 0x0010

#define GATT_PRIMARY_SERVICE_UUID 0x2800
#define GATT_SECONDARY_SERVICE_UUID 0x2801
#define GATT_CHARACTERISTIC_UUID 0x2803
#define GATT_CCCD_UUID 0x2902

#define VALUE_EVENT_DATA_MAX (PICORUBY_NIMBLE_EVT_MAX - GATT_EVENT_PAYLOAD_OFFSET - 4)

#define RDM_SLOTS 16
#define RDM_MAX BLE_ATT_ATTR_MAX_LEN

static enum BLE_role_t role = BLE_ROLE_NONE;
static uint8_t power_state = HCI_STATE_OFF;
/* The BLE class's connection, for the shared host's restarts (on_reset) */
static uint16_t link_handle = 0xffff;
/* The generation of this BLE.new's GAP procedures: the teardown moves it on,
 * and it goes as the `arg` of ble_gap_adv_start / ble_gap_disc /
 * ble_gap_connect. NimBLE hands each event that arg, and a connection keeps
 * the one of the procedure that made it, so an event of a previous BLE.new
 * (any role) shows by its arg. Never 0. Changed and read under the
 * procedure lock, like role and link_handle. */
static uintptr_t gap_gen = 1;

void *
picoruby_ble_gap_arg(void)
{
  return (void *)gap_gen;
}

static void
power_state_reset(void)
{
  power_state = HCI_STATE_OFF;
}

bool
picoruby_ble_role_peripheral(void)
{
  return role == BLE_ROLE_PERIPHERAL;
}

static uint16_t
value_event_len(uint16_t vlen)
{
  if (vlen <= VALUE_EVENT_DATA_MAX) return vlen;
  ESP_LOGE(BLE_TAG, "value of %u bytes truncated to %u", (unsigned)vlen, (unsigned)VALUE_EVENT_DATA_MAX);
  return VALUE_EVENT_DATA_MAX;
}

static uint8_t  rdm_buf[RDM_SLOTS][RDM_MAX];
static uint16_t rdm_len[RDM_SLOTS];
static bool     rdm_oversize[RDM_SLOTS];
static int      rdm_used = 0;
static portMUX_TYPE rdm_mux = portMUX_INITIALIZER_UNLOCKED;

static uint16_t
mirror_load(int slot, uint8_t *out)
{
  taskENTER_CRITICAL(&rdm_mux);
  uint16_t n = rdm_len[slot];
  if (n > 0) memcpy(out, rdm_buf[slot], n);
  taskEXIT_CRITICAL(&rdm_mux);
  return n;
}

static void
mirror_store(int slot, const uint8_t *data, uint16_t n)
{
  taskENTER_CRITICAL(&rdm_mux);
  memcpy(rdm_buf[slot], data, n);
  rdm_len[slot] = n;
  taskEXIT_CRITICAL(&rdm_mux);
}

static void
mirror_set_oversize(int slot, bool oversize, uint16_t ruby_handle, uint16_t len)
{
  if (oversize && !rdm_oversize[slot]) {
    ESP_LOGE(BLE_TAG, "read value of %u bytes for handle %u exceeds the ATT maximum of %u; peers read its first %u bytes",
             (unsigned)len, (unsigned)ruby_handle, (unsigned)RDM_MAX, (unsigned)RDM_MAX);
  }
  rdm_oversize[slot] = oversize;
}

static void
uuid_to_le128(const ble_uuid_any_t *u, uint8_t out[16])
{
  static const uint8_t base_le[16] = {
    0xFB, 0x34, 0x9B, 0x5F, 0x80, 0x00, 0x00, 0x80,
    0x00, 0x10, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00
  };
  switch (u->u.type) {
    case BLE_UUID_TYPE_16:
      memcpy(out, base_le, 16);
      put_le16(out + 12, u->u16.value);
      break;
    case BLE_UUID_TYPE_32:
      memcpy(out, base_le, 16);
      put_le16(out + 12, u->u32.value & 0xffff);
      put_le16(out + 14, u->u32.value >> 16);
      break;
    case BLE_UUID_TYPE_128:
      memcpy(out, u->u128.value, 16);
      break;
    default:
      memset(out, 0, 16);
      break;
  }
}

#define MAX_ATTRS 48
#define MAX_SVCS 8
#define MAX_CHR_SLOTS (24 + MAX_SVCS)
#define MAX_DSC_SLOTS (16 + 24)
#define MAX_UUIDS (MAX_SVCS + 24 + 16)

typedef struct {
  uint16_t ruby_handle;
  uint16_t nimble_handle;
  const uint8_t *static_value;
  uint16_t static_len;
  uint16_t cccd_ruby_handle;
  int16_t mirror_slot;
} attr_map_t;

static attr_map_t attr_map[MAX_ATTRS];
static int attr_map_count = 0;

static struct ble_gatt_svc_def svc_defs[MAX_SVCS + 1];
static struct ble_gatt_chr_def chr_slots[MAX_CHR_SLOTS];
static struct ble_gatt_dsc_def dsc_slots[MAX_DSC_SLOTS];
static ble_uuid_any_t uuid_pool[MAX_UUIDS];
static int svc_count, chr_slot_count, dsc_slot_count, uuid_count;
static bool have_services = false;

static uint8_t *owned_profile_data = NULL;

uint16_t
picoruby_ble_handle_r2n(uint16_t ruby_handle)
{
  for (int i = 0; i < attr_map_count; i++) {
    if (attr_map[i].ruby_handle == ruby_handle) return attr_map[i].nimble_handle;
  }
  return 0;
}

static attr_map_t *
find_map_by_nimble(uint16_t nimble_handle)
{
  for (int i = 0; i < attr_map_count; i++) {
    if (attr_map[i].nimble_handle == nimble_handle) return &attr_map[i];
  }
  return NULL;
}

static size_t
att_db_byte_length(const uint8_t *db)
{
  if (!db) return 0;
  size_t pos = 1;
  while (pos < 16384) {
    uint16_t entry_size = get_le16(db + pos);
    if (entry_size == 0) break;
    pos += entry_size;
  }
  return pos + 2;
}

static int
gatt_access_cb(uint16_t conn, uint16_t attr_handle, struct ble_gatt_access_ctxt *ctxt, void *arg)
{
  (void)attr_handle;
  attr_map_t *e = (attr_map_t *)arg;
  if (e == NULL) return BLE_ATT_ERR_UNLIKELY;

  switch (ctxt->op) {
    case BLE_GATT_ACCESS_OP_READ_CHR:
    case BLE_GATT_ACCESS_OP_READ_DSC: {
      static uint8_t rd_tmp[RDM_MAX];
      const uint8_t *data = e->static_value;
      uint16_t len = e->static_len;
      if (e->mirror_slot >= 0) {
        uint16_t n = mirror_load(e->mirror_slot, rd_tmp);
        if (n > 0) {
          data = rd_tmp;
          len = n;
        }
      }
      if (data == NULL || len == 0) return 0;
      return os_mbuf_append(ctxt->om, data, len) == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
    }
    case BLE_GATT_ACCESS_OP_WRITE_CHR:
    case BLE_GATT_ACCESS_OP_WRITE_DSC: {
      static uint8_t buf[BLE_ATT_ATTR_MAX_LEN];
      uint16_t out_len = 0;
      if (OS_MBUF_PKTLEN(ctxt->om) > sizeof(buf)) return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
      if (ble_hs_mbuf_to_flat(ctxt->om, buf, sizeof(buf), &out_len) != 0) {
        return BLE_ATT_ERR_UNLIKELY;
      }
      if (out_len == 0) return 0;
      if (picoruby_nimble_enqueue_write(conn, e->ruby_handle, buf, out_len) != 0) {
        return BLE_ATT_ERR_INSUFFICIENT_RES;
      }
      return 0;
    }
    default:
      return BLE_ATT_ERR_UNLIKELY;
  }
}

void
BLE_read_value_pushed(uint16_t att_handle)
{
  for (int i = 0; i < attr_map_count; i++) {
    attr_map_t *e = &attr_map[i];
    if (e->ruby_handle != att_handle || e->mirror_slot < 0) continue;
    BLE_read_value_t rv = { .att_handle = att_handle, .data = NULL, .size = 0 };
    if (BLE_read_data(&rv) != 0 || rv.data == NULL) return;
    uint16_t n = rv.size;
    mirror_set_oversize(e->mirror_slot, n > RDM_MAX, att_handle, n);
    if (n > RDM_MAX) n = RDM_MAX;
    mirror_store(e->mirror_slot, rv.data, n);
    return;
  }
}

void
picoruby_ble_gatts_register_cb(struct ble_gatt_register_ctxt *ctxt, void *arg)
{
  (void)arg;
  /* Other clients of the shared host register services of their own: only
   * descriptors from dsc_slots carry an attr_map_t as their arg. */
  if (ctxt->op == BLE_GATT_REGISTER_OP_DSC && ctxt->dsc.dsc_def->arg
      && ctxt->dsc.dsc_def >= dsc_slots && ctxt->dsc.dsc_def < dsc_slots + MAX_DSC_SLOTS) {
    ((attr_map_t *)ctxt->dsc.dsc_def->arg)->nimble_handle = ctxt->dsc.handle;
  }
}

static ble_gatt_chr_flags
props_to_chr_flags(uint8_t props)
{
  ble_gatt_chr_flags f = 0;
  if (props & 0x01) f |= BLE_GATT_CHR_F_BROADCAST;
  if (props & 0x02) f |= BLE_GATT_CHR_F_READ;
  if (props & 0x04) f |= BLE_GATT_CHR_F_WRITE_NO_RSP;
  if (props & 0x08) f |= BLE_GATT_CHR_F_WRITE;
  if (props & 0x10) f |= BLE_GATT_CHR_F_NOTIFY;
  if (props & 0x20) f |= BLE_GATT_CHR_F_INDICATE;
  if (props & 0x40) f |= BLE_GATT_CHR_F_AUTH_SIGN_WRITE;
  return f;
}

static const ble_uuid_t *
alloc_uuid(const uint8_t *buf, uint16_t len)
{
  if (uuid_count >= MAX_UUIDS) return NULL;
  ble_uuid_any_t *u = &uuid_pool[uuid_count];
  if (ble_uuid_init_from_buf(u, buf, len) != 0) return NULL;
  uuid_count++;
  return &u->u;
}

static attr_map_t *
alloc_map(uint16_t ruby_handle)
{
  if (attr_map_count >= MAX_ATTRS) return NULL;
  attr_map_t *e = &attr_map[attr_map_count++];
  memset(e, 0, sizeof(*e));
  e->ruby_handle = ruby_handle;
  e->mirror_slot = -1;
  return e;
}

static struct ble_gatt_svc_def *
alloc_svc(void)
{
  if (svc_count >= MAX_SVCS) return NULL;
  return &svc_defs[svc_count++];
}

static struct ble_gatt_chr_def *
alloc_chr(void)
{
  if (chr_slot_count >= MAX_CHR_SLOTS) return NULL;
  return &chr_slots[chr_slot_count++];
}

static struct ble_gatt_dsc_def *
alloc_dsc(void)
{
  if (dsc_slot_count >= MAX_DSC_SLOTS) return NULL;
  return &dsc_slots[dsc_slot_count++];
}

static void
mirror_assign(attr_map_t *e, uint16_t flags)
{
  const uint16_t need = BLOB_FLAG_DYNAMIC | BLOB_FLAG_READ;
  if (e == NULL || (flags & need) != need) return;
  if (rdm_used >= RDM_SLOTS) {
    ESP_LOGE(BLE_TAG,
             "read mirror slots exhausted (RDM_SLOTS=%d); ruby_handle=%u serves its static value only",
             RDM_SLOTS, (unsigned)e->ruby_handle);
    return;
  }
  e->mirror_slot = (int16_t)rdm_used++;
  rdm_len[e->mirror_slot] = 0;
  rdm_oversize[e->mirror_slot] = false;
}

static int
parse_att_db(const uint8_t *db, size_t db_len)
{
  attr_map_count = 0;
  rdm_used = 0;
  svc_count = chr_slot_count = dsc_slot_count = uuid_count = 0;
  memset(svc_defs, 0, sizeof(svc_defs));
  memset(chr_slots, 0, sizeof(chr_slots));
  memset(dsc_slots, 0, sizeof(dsc_slots));

  struct ble_gatt_svc_def *cur_svc = NULL;
  struct ble_gatt_chr_def *cur_chr = NULL;
  attr_map_t *cur_chr_map = NULL;
  uint16_t expected_value_handle = 0;
  const uint8_t *cur_chr_uuid = NULL;
  uint16_t cur_chr_uuid_len = 0;

  size_t pos = 1;
  while (pos + 2 <= db_len) {
    uint16_t entry_size = get_le16(db + pos);
    if (entry_size == 0) break;
    uint16_t flags = get_le16(db + pos + 2);
    uint16_t handle = get_le16(db + pos + 4);
    uint16_t uuid_len = (flags & BLOB_FLAG_LONG_UUID) ? 16 : 2;
    if (entry_size < 6 + uuid_len || pos + entry_size > db_len) {
      return -1;
    }
    const uint8_t *uuid = db + pos + 6;
    const uint8_t *value = uuid + uuid_len;
    uint16_t value_len = entry_size - 6 - uuid_len;
    uint16_t u16 = (uuid_len == 2) ? get_le16(uuid) : 0;
    pos += entry_size;

    if (u16 == GATT_PRIMARY_SERVICE_UUID || u16 == GATT_SECONDARY_SERVICE_UUID) {
      if (cur_chr && cur_chr->descriptors && alloc_dsc() == NULL) return -1;
      cur_chr = NULL;
      cur_chr_map = NULL;
      if (cur_svc && alloc_chr() == NULL) return -1;
      cur_svc = alloc_svc();
      if (cur_svc == NULL) return -1;
      cur_svc->type = (u16 == GATT_PRIMARY_SERVICE_UUID)
                        ? BLE_GATT_SVC_TYPE_PRIMARY : BLE_GATT_SVC_TYPE_SECONDARY;
      cur_svc->uuid = alloc_uuid(value, value_len);
      cur_svc->characteristics = &chr_slots[chr_slot_count];
      if (cur_svc->uuid == NULL) return -1;
    } else if (u16 == GATT_CHARACTERISTIC_UUID && cur_svc) {
      if (cur_chr && cur_chr->descriptors && alloc_dsc() == NULL) return -1;
      if (value_len < 3) return -1;
      uint8_t props = value[0];
      expected_value_handle = get_le16(value + 1);
      cur_chr_uuid = value + 3;
      cur_chr_uuid_len = value_len - 3;
      cur_chr = alloc_chr();
      if (cur_chr == NULL) return -1;
      cur_chr->uuid = alloc_uuid(value + 3, value_len - 3);
      cur_chr->access_cb = gatt_access_cb;
      cur_chr->flags = props_to_chr_flags(props);
      cur_chr_map = alloc_map(expected_value_handle);
      if (cur_chr->uuid == NULL || cur_chr_map == NULL) return -1;
      cur_chr->arg = cur_chr_map;
      cur_chr->val_handle = &cur_chr_map->nimble_handle;
    } else if (cur_chr_map && handle == expected_value_handle && expected_value_handle != 0
               && uuid_len == cur_chr_uuid_len && memcmp(uuid, cur_chr_uuid, uuid_len) == 0) {
      cur_chr_map->static_value = value;
      cur_chr_map->static_len = value_len;
      mirror_assign(cur_chr_map, flags);
      if (flags & BLOB_FLAG_READ_ENCRYPTED) cur_chr->flags |= BLE_GATT_CHR_F_READ_ENC;
      if (flags & BLOB_FLAG_READ_AUTHENTICATED) cur_chr->flags |= BLE_GATT_CHR_F_READ_AUTHEN;
      if (cur_chr->flags & (BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_NO_RSP)) {
        if (flags & BLOB_FLAG_WRITE_ENCRYPTED) cur_chr->flags |= BLE_GATT_CHR_F_WRITE_ENC;
        if (flags & BLOB_FLAG_WRITE_AUTHENTICATED) cur_chr->flags |= BLE_GATT_CHR_F_WRITE_AUTHEN;
      }
      expected_value_handle = 0;
    } else if (u16 == GATT_CCCD_UUID && cur_chr_map) {
      cur_chr_map->cccd_ruby_handle = handle;
      if (flags & BLOB_FLAG_WRITE_ENCRYPTED) cur_chr->flags |= BLE_GATT_CHR_F_NOTIFY_INDICATE_ENC;
      if (flags & BLOB_FLAG_WRITE_AUTHENTICATED) cur_chr->flags |= BLE_GATT_CHR_F_NOTIFY_INDICATE_AUTHEN;
    } else if (cur_chr) {
      struct ble_gatt_dsc_def *dsc = alloc_dsc();
      attr_map_t *m = alloc_map(handle);
      if (dsc == NULL || m == NULL) return -1;
      m->static_value = value;
      m->static_len = value_len;
      mirror_assign(m, flags);
      if (cur_chr->descriptors == NULL) cur_chr->descriptors = dsc;
      dsc->uuid = alloc_uuid(uuid, uuid_len);
      dsc->att_flags = ((flags & BLOB_FLAG_READ) ? BLE_ATT_F_READ : 0)
                     | ((flags & (BLOB_FLAG_WRITE | BLOB_FLAG_WRITE_NO_RSP)) ? BLE_ATT_F_WRITE : 0)
                     | ((flags & BLOB_FLAG_READ_ENCRYPTED) ? BLE_ATT_F_READ_ENC : 0)
                     | ((flags & BLOB_FLAG_READ_AUTHENTICATED) ? BLE_ATT_F_READ_AUTHEN : 0)
                     | ((flags & BLOB_FLAG_WRITE_ENCRYPTED) ? BLE_ATT_F_WRITE_ENC : 0)
                     | ((flags & BLOB_FLAG_WRITE_AUTHENTICATED) ? BLE_ATT_F_WRITE_AUTHEN : 0);
      dsc->access_cb = gatt_access_cb;
      dsc->arg = m;
      if (dsc->uuid == NULL) return -1;
    }
  }

  if (cur_chr && cur_chr->descriptors && alloc_dsc() == NULL) return -1;
  if (cur_svc && alloc_chr() == NULL) return -1;
  have_services = (svc_count > 0);
  return 0;
}

/* GAP (0x1800) / GATT (0x1801) services of the profile are left out when
 * another client of the shared host registers NimBLE's own (BLE-MIDI device):
 * a database must not have them twice. The device name is then that
 * client's. */
static struct ble_gatt_svc_def svc_defs_shared[MAX_SVCS + 1];

static bool
is_gap_or_gatt(const struct ble_gatt_svc_def *d)
{
  if (d->uuid == NULL || d->uuid->type != BLE_UUID_TYPE_16) return false;
  uint16_t u = BLE_UUID16(d->uuid)->value;
  return u == 0x1800 || u == 0x1801;
}

static int
register_services(void)
{
  if (!have_services) return 0;
  const struct ble_gatt_svc_def *defs = svc_defs;
  if (picoruby_nimble_gap_provided()) {
    int n = 0;
    for (int i = 0; i < svc_count; i++) {
      if (!is_gap_or_gatt(&svc_defs[i])) svc_defs_shared[n++] = svc_defs[i];
    }
    memset(&svc_defs_shared[n], 0, sizeof(svc_defs_shared[0]));
    if (n == 0) return 0;
    defs = svc_defs_shared;
  }
  int rc = ble_gatts_count_cfg(defs);
  if (rc == 0) rc = ble_gatts_add_svcs(defs);
  return rc;
}

static void
synth_state(uint8_t state)
{
  uint8_t p[3] = { EVT_BTSTACK_STATE, 1, state };
  picoruby_nimble_enqueue_event(p, sizeof(p));
}

static void
power_quiet(void)
{
  switch (role) {
    case BLE_ROLE_PERIPHERAL:
    case BLE_ROLE_BROADCASTER:
      BLE_peripheral_stop_advertise();
      break;
    case BLE_ROLE_CENTRAL:
    case BLE_ROLE_OBSERVER:
      BLE_central_stop_scan();
      break;
    default:
      break;
  }
}

static void
gatt_event_header(uint8_t *p, uint8_t type, uint8_t len, uint16_t conn)
{
  p[0] = type;
  p[1] = len;
  put_le16(p + 2, conn);
  memset(p + 4, 0, GATT_EVENT_PAYLOAD_OFFSET - 4);
}

static void
enqueue_gatt_event(const uint8_t *p, uint16_t len)
{
  if (role != BLE_ROLE_CENTRAL) return;
  picoruby_nimble_enqueue_event(p, len);
}

static void
synth_query_complete(uint16_t conn, uint8_t status)
{
  uint8_t p[GATT_EVENT_PAYLOAD_OFFSET + 1];
  gatt_event_header(p, EVT_GATT_QUERY_COMPLETE, sizeof(p) - 2, conn);
  p[GATT_EVENT_PAYLOAD_OFFSET] = status;
  enqueue_gatt_event(p, sizeof(p));
}

static uint8_t
status_to_u8(uint16_t status)
{
  if (status == 0 || status == BLE_HS_EDONE) return 0;
  return (status & 0xff) ? (uint8_t)status : 0xff;
}

static void
synth_le_connection_complete(uint16_t handle, uint8_t status)
{
  struct ble_gap_conn_desc desc;
  uint8_t p[21];
  memset(p, 0, sizeof(p));
  p[0] = EVT_LE_META;
  p[1] = 19;
  p[2] = 0x01;
  p[3] = status;
  put_le16(p + 4, handle);
  if (status == 0 && ble_gap_conn_find(handle, &desc) == 0) {
    p[6] = (desc.role == BLE_GAP_ROLE_MASTER) ? 0 : 1;
    p[7] = desc.peer_id_addr.type;
    memcpy(p + 8, desc.peer_id_addr.val, 6);
    put_le16(p + 14, desc.conn_itvl);
    put_le16(p + 16, desc.conn_latency);
    put_le16(p + 18, desc.supervision_timeout);
  }
  picoruby_nimble_enqueue_event(p, sizeof(p));
}

static void
synth_disconnection_complete(uint16_t handle, uint8_t reason)
{
  uint8_t p[6] = { EVT_DISCONNECTION_COMPLETE, 4, 0, 0, 0, reason };
  put_le16(p + 3, handle);
  picoruby_nimble_enqueue_event(p, sizeof(p));
}

static void
synth_mtu_exchange_complete(uint16_t conn, uint16_t mtu)
{
  uint8_t p[6] = { EVT_ATT_MTU_EXCHANGE_COMPLETE, 4, 0, 0, 0, 0 };
  put_le16(p + 2, conn);
  put_le16(p + 4, mtu);
  picoruby_nimble_enqueue_event(p, sizeof(p));
}

static void
synth_advertising_report(const struct ble_gap_disc_desc *d)
{
  if (d->length_data > 31) {
    ESP_LOGW(BLE_TAG, "advertising report of %u bytes dropped", (unsigned)d->length_data);
    return;
  }
  uint8_t p[14 + 31];
  uint8_t dlen = d->length_data;
  p[0] = EVT_GAP_ADVERTISING_REPORT;
  p[2] = d->event_type;
  p[3] = d->addr.type;
  memcpy(p + 4, d->addr.val, 6);
  p[10] = (uint8_t)d->rssi;
  p[11] = dlen;
  if (dlen) memcpy(p + 12, d->data, dlen);
  uint16_t total_len = 12 + dlen;
  if (total_len < 14) {
    memset(p + total_len, 0, 14 - total_len);
    total_len = 14;
  }
  p[1] = (uint8_t)(total_len - 2);
  picoruby_nimble_enqueue_event(p, total_len);
}

static int
gap_event_locked(struct ble_gap_event *event, void *arg)
{
  if ((uintptr_t)arg != gap_gen) {
    /* A previous BLE.new's: its teardown let go of its procedures and link
     * already. A connection that its cancelled setup made anyway is not
     * anyone's. */
    if (event->type == BLE_GAP_EVENT_CONNECT && event->connect.status == 0) {
      ble_gap_terminate(event->connect.conn_handle, BLE_ERR_REM_USER_CONN_TERM);
    }
    return 0;
  }
  switch (event->type) {
    case BLE_GAP_EVENT_CONNECT: {
      /* A central's CONNECT belongs to this BLE.new only while its connection
       * setup is going on: the teardown of a previous one cancels the setup
       * and clears the flag, and the event of that comes later. Read it
       * before proc_ended() clears it. */
      bool mine = role != BLE_ROLE_CENTRAL || picoruby_ble_central_connecting();
      /* the procedure that made it (advertising / connection setup) ended */
      if (role == BLE_ROLE_CENTRAL) picoruby_ble_central_proc_ended();
      else picoruby_ble_peripheral_adv_ended();
      if (!mine) {
        if (event->connect.status == 0) {
          ble_gap_terminate(event->connect.conn_handle, BLE_ERR_REM_USER_CONN_TERM);
        }
      } else if (event->connect.status == 0) {
        link_handle = event->connect.conn_handle;
        if (role == BLE_ROLE_CENTRAL) {
          ble_gattc_exchange_mtu(event->connect.conn_handle, NULL, NULL);
          synth_le_connection_complete(event->connect.conn_handle, 0);
        }
      } else if (role == BLE_ROLE_CENTRAL) {
        uint8_t status = (uint8_t)event->connect.status;
        synth_le_connection_complete(0, status ? status : 0xff);
      } else if (role == BLE_ROLE_PERIPHERAL || role == BLE_ROLE_BROADCASTER) {
        picoruby_ble_peripheral_rearm_adv();
      }
      break;
    }
    case BLE_GAP_EVENT_DISCONNECT: {
      /* Only this BLE.new's link: the teardown of a previous one terminates
       * that link and forgets its handle, and the event of that comes later */
      bool mine = link_handle != 0xffff && event->disconnect.conn.conn_handle == link_handle;
      if (mine) link_handle = 0xffff;
      picoruby_ble_peripheral_conn_gone(event->disconnect.conn.conn_handle);
      if (!mine) break;
      if (role == BLE_ROLE_PERIPHERAL || role == BLE_ROLE_CENTRAL) {
        synth_disconnection_complete(event->disconnect.conn.conn_handle,
                                     (uint8_t)event->disconnect.reason);
      }
      if (role == BLE_ROLE_PERIPHERAL) {
        synth_disconnection_complete(event->disconnect.conn.conn_handle,
                                     (uint8_t)event->disconnect.reason);
        picoruby_ble_peripheral_rearm_adv();
      }
      break;
    }
    case BLE_GAP_EVENT_ADV_COMPLETE:
      picoruby_ble_peripheral_adv_ended();
      if (role == BLE_ROLE_PERIPHERAL || role == BLE_ROLE_BROADCASTER) {
        picoruby_ble_peripheral_rearm_adv();
      }
      break;
    case BLE_GAP_EVENT_MTU:
      if (role == BLE_ROLE_PERIPHERAL && event->mtu.conn_handle == link_handle) {
        synth_mtu_exchange_complete(event->mtu.conn_handle, event->mtu.value);
      }
      break;
    case BLE_GAP_EVENT_SUBSCRIBE: {
      if (role != BLE_ROLE_PERIPHERAL) break;
      attr_map_t *e = find_map_by_nimble(event->subscribe.attr_handle);
      if (e && e->cccd_ruby_handle) {
        uint8_t v[2] = { 0x00, 0x00 };
        if (event->subscribe.cur_notify) v[0] = 0x01;
        else if (event->subscribe.cur_indicate) v[0] = 0x02;
        picoruby_nimble_enqueue_write(event->subscribe.conn_handle, e->cccd_ruby_handle, v, 2);
      }
      break;
    }
    case BLE_GAP_EVENT_DISC:
      if (role == BLE_ROLE_CENTRAL || role == BLE_ROLE_OBSERVER) {
        synth_advertising_report(&event->disc);
      }
      break;
    case BLE_GAP_EVENT_DISC_COMPLETE:
      picoruby_ble_central_proc_ended();
      break;
    case BLE_GAP_EVENT_REPEAT_PAIRING: {
      /* The peer forgot its bond: drop ours and pair again */
      struct ble_gap_conn_desc desc;
      if (ble_gap_conn_find(event->repeat_pairing.conn_handle, &desc) == 0) {
        ble_store_util_delete_peer(&desc.peer_id_addr);
      }
      return BLE_GAP_REPEAT_PAIRING_RETRY;
    }
    default:
      break;
  }
  return 0;
}

/* The BLE class's link state (gap_gen, role, link_handle, the central's
 * connecting) also changes on the VM's task (teardown, BLE_init). Each event
 * is judged under the procedure lock, against one BLE.new only: a teardown
 * comes either before the event (which is then a stale one) or after it.
 * Recursive and fine on the host task (nimble_owner.h). */
int
picoruby_ble_gap_event(struct ble_gap_event *event, void *arg)
{
  picoruby_nimble_proc_lock();
  int rc = gap_event_locked(event, arg);
  picoruby_nimble_proc_unlock();
  return rc;
}

/* --- the BLE class's side of the shared host (nimble_owner.h) --- */

void
picoruby_ble_on_sync(void)
{
  picoruby_ble_peripheral_rearm_adv();
  picoruby_ble_central_rescan();
}

/* Another client restarted the host (or the controller reset): the link is
 * gone; tell the script like a disconnection */
void
picoruby_ble_on_reset(int reason)
{
  (void)reason;
  picoruby_nimble_proc_lock();
  uint16_t h = link_handle;
  link_handle = 0xffff;
  picoruby_ble_peripheral_conn_gone(0xffff);
  if (h != 0xffff && (role == BLE_ROLE_PERIPHERAL || role == BLE_ROLE_CENTRAL)) {
    synth_disconnection_complete(h, 0x16);   /* terminated by the local host */
  }
  picoruby_nimble_proc_unlock();
}

void
picoruby_ble_teardown(void)
{
  /* (under the procedure lock: a GAP event is judged before or after it) */
  picoruby_nimble_proc_lock();
  if (picoruby_nimble_started()) {
    BLE_peripheral_stop_advertise();
    picoruby_ble_central_teardown();
    if (link_handle != 0xffff) ble_gap_terminate(link_handle, BLE_ERR_REM_USER_CONN_TERM);
  }
  link_handle = 0xffff;
  picoruby_ble_peripheral_conn_gone(0xffff);
  role = BLE_ROLE_NONE;
  /* the events of what was just stopped or terminated come later: stale */
  gap_gen++;
  if (gap_gen == 0) gap_gen = 1;
  picoruby_nimble_proc_unlock();
}

/* The BLE class ends (its VM closes): let go of the shared host */
void
BLE_final(void)
{
  picoruby_nimble_stop();
}

int
BLE_init(const uint8_t *profile_data, int ble_role)
{
  /* The host is shared with other clients (e.g. BLE-MIDI). picoruby_nimble_
   * start() below drops what the previous BLE.new left (under the owner's
   * lock) and restarts the host when GATT services come or go. The role is
   * set once that is done. */
  power_state_reset();
  have_services = false;
  attr_map_count = 0;
  rdm_used = 0;

  if (owned_profile_data) {
    free(owned_profile_data);
    owned_profile_data = NULL;
  }
  if (profile_data) {
    size_t len = att_db_byte_length(profile_data);
    owned_profile_data = (uint8_t *)malloc(len);
    if (owned_profile_data == NULL) {
      ESP_LOGE(BLE_TAG, "profile copy allocation failed: %u bytes", (unsigned)len);
      picoruby_nimble_stop();   /* its tables are gone: let go like the end of a script */
      return -1;
    }
    memcpy(owned_profile_data, profile_data, len);
    if (parse_att_db(owned_profile_data, len) < 0) {
      ESP_LOGE(BLE_TAG, "profile could not be converted to NimBLE service definitions");
      picoruby_nimble_stop();
      return -1;
    }
  }

  int rc = picoruby_nimble_start(have_services ? register_services : NULL);
  picoruby_nimble_proc_lock();
  role = rc == 0 ? (enum BLE_role_t)ble_role : BLE_ROLE_NONE;
  picoruby_nimble_proc_unlock();
  return rc;
}

void
BLE_hci_power_control(uint8_t power_mode)
{
  if (!picoruby_nimble_started()) return;
  if (power_mode == HCI_POWER_ON) {
    picoruby_nimble_reset_events();
    picoruby_nimble_heartbeat_enable(true);
    if (power_state == HCI_STATE_WORKING) {
      synth_state(HCI_STATE_WORKING);
      return;
    }
    synth_state(HCI_STATE_INITIALIZING);
    power_state = HCI_STATE_WORKING;
    synth_state(HCI_STATE_WORKING);
    return;
  }
  picoruby_nimble_heartbeat_enable(false);
  if (power_state == HCI_STATE_OFF) {
    synth_state(HCI_STATE_OFF);
    return;
  }
  if (power_mode == HCI_POWER_SLEEP) {
    if (power_state == HCI_STATE_SLEEPING) {
      synth_state(HCI_STATE_SLEEPING);
      return;
    }
    synth_state(HCI_STATE_FALLING_ASLEEP);
    power_quiet();
    power_state = HCI_STATE_SLEEPING;
    synth_state(HCI_STATE_SLEEPING);
    return;
  }
  synth_state(HCI_STATE_HALTING);
  power_quiet();
  power_state = HCI_STATE_OFF;
  synth_state(HCI_STATE_OFF);
}

void
BLE_gap_local_bd_addr(uint8_t *local_addr)
{
  uint8_t le[6] = { 0 };
  if (picoruby_nimble_started()) {
    if (ble_hs_id_copy_addr(BLE_ADDR_PUBLIC, le, NULL) != 0) {
      memset(le, 0, sizeof(le));
    }
  }
  for (int i = 0; i < 6; i++) local_addr[i] = le[5 - i];
}

static uint16_t chr_disc_end_handle;
static bool chr_disc_have_prev;
static struct ble_gatt_chr chr_disc_prev;

static int
disc_svc_cb(uint16_t conn, const struct ble_gatt_error *error,
            const struct ble_gatt_svc *service, void *arg)
{
  (void)arg;
  if (error->status == 0 && service) {
    uint8_t p[GATT_EVENT_PAYLOAD_OFFSET + 20];
    gatt_event_header(p, EVT_GATT_SERVICE_QUERY_RESULT, sizeof(p) - 2, conn);
    put_le16(p + GATT_EVENT_PAYLOAD_OFFSET, service->start_handle);
    put_le16(p + GATT_EVENT_PAYLOAD_OFFSET + 2, service->end_handle);
    uuid_to_le128(&service->uuid, p + GATT_EVENT_PAYLOAD_OFFSET + 4);
    enqueue_gatt_event(p, sizeof(p));
  } else {
    synth_query_complete(conn, status_to_u8(error->status));
  }
  return 0;
}

static void
emit_characteristic(uint16_t conn, const struct ble_gatt_chr *c, uint16_t end_handle)
{
  uint8_t p[GATT_EVENT_PAYLOAD_OFFSET + 24];
  gatt_event_header(p, EVT_GATT_CHARACTERISTIC_QUERY_RESULT, sizeof(p) - 2, conn);
  put_le16(p + GATT_EVENT_PAYLOAD_OFFSET, c->def_handle);
  put_le16(p + GATT_EVENT_PAYLOAD_OFFSET + 2, c->val_handle);
  put_le16(p + GATT_EVENT_PAYLOAD_OFFSET + 4, end_handle);
  put_le16(p + GATT_EVENT_PAYLOAD_OFFSET + 6, c->properties);
  uuid_to_le128(&c->uuid, p + GATT_EVENT_PAYLOAD_OFFSET + 8);
  enqueue_gatt_event(p, sizeof(p));
}

static int
disc_chr_cb(uint16_t conn, const struct ble_gatt_error *error,
            const struct ble_gatt_chr *chr, void *arg)
{
  (void)arg;
  if (error->status == 0 && chr) {
    if (chr_disc_have_prev) {
      emit_characteristic(conn, &chr_disc_prev, chr->def_handle - 1);
    }
    chr_disc_prev = *chr;
    chr_disc_have_prev = true;
  } else {
    if (chr_disc_have_prev) {
      emit_characteristic(conn, &chr_disc_prev, chr_disc_end_handle);
      chr_disc_have_prev = false;
    }
    synth_query_complete(conn, status_to_u8(error->status));
  }
  return 0;
}

static int
disc_dsc_cb(uint16_t conn, const struct ble_gatt_error *error,
            uint16_t chr_val_handle, const struct ble_gatt_dsc *dsc, void *arg)
{
  (void)chr_val_handle;
  (void)arg;
  if (error->status == 0 && dsc) {
    uint8_t p[GATT_EVENT_PAYLOAD_OFFSET + 18];
    gatt_event_header(p, EVT_GATT_ALL_DESCRIPTORS_QUERY_RESULT, sizeof(p) - 2, conn);
    put_le16(p + GATT_EVENT_PAYLOAD_OFFSET, dsc->handle);
    uuid_to_le128(&dsc->uuid, p + GATT_EVENT_PAYLOAD_OFFSET + 2);
    enqueue_gatt_event(p, sizeof(p));
  } else {
    synth_query_complete(conn, status_to_u8(error->status));
  }
  return 0;
}

static int
read_attr_cb(uint16_t conn, const struct ble_gatt_error *error,
             struct ble_gatt_attr *attr, void *arg)
{
  (void)arg;
  if (error->status == 0 && attr && attr->om) {
    uint16_t vlen = value_event_len(OS_MBUF_PKTLEN(attr->om));
    uint8_t p[GATT_EVENT_PAYLOAD_OFFSET + 4 + VALUE_EVENT_DATA_MAX];
    gatt_event_header(p, EVT_GATT_CHARACTERISTIC_VALUE_QUERY_RESULT,
                      GATT_EVENT_PAYLOAD_OFFSET + 2 + vlen, conn);
    put_le16(p + GATT_EVENT_PAYLOAD_OFFSET, attr->handle);
    put_le16(p + GATT_EVENT_PAYLOAD_OFFSET + 2, vlen);
    os_mbuf_copydata(attr->om, 0, vlen, p + GATT_EVENT_PAYLOAD_OFFSET + 4);
    enqueue_gatt_event(p, GATT_EVENT_PAYLOAD_OFFSET + 4 + vlen);
  }
  synth_query_complete(conn, status_to_u8(error->status));
  return 0;
}

static int
write_attr_cb(uint16_t conn, const struct ble_gatt_error *error,
              struct ble_gatt_attr *attr, void *arg)
{
  (void)attr;
  (void)arg;
  synth_query_complete(conn, status_to_u8(error->status));
  return 0;
}

static uint8_t
rc_to_u8(int rc)
{
  if (rc == 0) return 0;
  return (rc & 0xff) ? (uint8_t)rc : 0xff;
}

uint8_t
BLE_discover_primary_services(uint16_t conn_handle)
{
  return rc_to_u8(ble_gattc_disc_all_svcs(conn_handle, disc_svc_cb, NULL));
}

uint8_t
BLE_discover_characteristics_for_service(uint16_t conn_handle, uint16_t start_handle, uint16_t end_handle)
{
  chr_disc_end_handle = end_handle;
  chr_disc_have_prev = false;
  return rc_to_u8(ble_gattc_disc_all_chrs(conn_handle, start_handle, end_handle, disc_chr_cb, NULL));
}

uint8_t
BLE_read_value_of_characteristic_using_value_handle(uint16_t conn_handle, uint16_t value_handle)
{
  return rc_to_u8(ble_gattc_read(conn_handle, value_handle, read_attr_cb, NULL));
}

uint8_t
BLE_discover_characteristic_descriptors(uint16_t conn_handle, uint16_t value_handle, uint16_t end_handle)
{
  return rc_to_u8(ble_gattc_disc_all_dscs(conn_handle, value_handle, end_handle, disc_dsc_cb, NULL));
}

uint8_t
BLE_write_value_of_characteristic_without_response(uint16_t conn_handle, uint16_t value_handle, const uint8_t *data, uint16_t size)
{
  return rc_to_u8(ble_gattc_write_no_rsp_flat(conn_handle, value_handle, data, size));
}

uint8_t
BLE_write_characteristic_descriptor_using_descriptor_handle(uint16_t conn_handle, uint16_t descriptor_handle, const uint8_t *data, uint16_t size)
{
  return rc_to_u8(ble_gattc_write_flat(conn_handle, descriptor_handle, data, size, write_attr_cb, NULL));
}
