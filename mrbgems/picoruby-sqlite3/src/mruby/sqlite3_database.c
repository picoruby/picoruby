#include <mruby/array.h>
#include <mruby/class.h>
#include <mruby/data.h>
#include <mruby/error.h>
#include <mruby/hash.h>
#include <mruby/presym.h>
#include <mruby/string.h>
#include <string.h>
#include "picoruby/nocopy.h"

static void
mrb_sqlite3_database_free(mrb_state *mrb, void *ptr)
{
  DbState *state = (DbState *)ptr;
  if (state == NULL) return;
  if (state->db) {
    /* A database that was never closed is torn down without the VM */
    prb_vfs_suspend_calls(true);
    sqlite3_close_v2(state->db);
    prb_vfs_suspend_calls(false);
    state->db = NULL;
  }
  mrb_free(mrb, state);
}

const struct mrb_data_type mrb_sqlite3_database_type = {
  "SQLite3::Database", mrb_sqlite3_database_free,
};

static DbState *
db_state(mrb_state *mrb, mrb_value self)
{
  return (DbState *)mrb_data_get_ptr(mrb, self, &mrb_sqlite3_database_type);
}

static DbState *
open_db_state(mrb_state *mrb, mrb_value self)
{
  DbState *state = db_state(mrb, self);
  if (state->closed || state->db == NULL) {
    mrb_raise(mrb, mrb_sqlite3_exception_class(mrb), "cannot use a closed database");
  }
  return state;
}

/*
 * SQLite3::Database._open(driver, path)
 *
 * `driver` is the picoruby-vfs driver that owns `path` (a Littlefs instance,
 * for example). `path` is relative to that driver's mountpoint; the driver
 * prepends its own prefix, so every path SQLite derives from it (journals,
 * temporary files) stays valid.
 */
/* Opens `path` with the VFS named `vfs_name` (NULL: the default VFS) */
static mrb_value
open_db(mrb_state *mrb, mrb_value klass, const char *path, const char *vfs_name)
{
  prb_sqlite3_setup();

  DbState *state = (DbState *)mrb_malloc(mrb, sizeof(DbState));
  state->db = NULL;
  state->closed = false;
  mrb_value self = mrb_obj_value(
    Data_Wrap_Struct(mrb, mrb_class_ptr(klass), &mrb_sqlite3_database_type, state));

  sqlite3 *db = NULL;
  int rc = sqlite3_open_v2(
    path,
    &db,
    SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE,
    vfs_name
  );
  /* Assign before checking rc: sqlite3_open_v2() may hand back a handle that
     still has to be closed even when it failed */
  state->db = db;
  if (rc != SQLITE_OK) {
    prb_sqlite3_raise(mrb, db, rc);
  }
  return self;
}

static mrb_value
mrb_s__open(mrb_state *mrb, mrb_value klass)
{
  mrb_value driver;
  const char *path;
  mrb_get_args(mrb, "oz", &driver, &path);

  prb_vfs_set_driver(mrb, driver);
  return open_db(mrb, klass, path, VFS_NAME);
}

#if defined(SQLITE_OS_UNIX) && SQLITE_OS_UNIX
/*
 * SQLite3::Database._open_file(path)
 *
 * Opens a file of the host with SQLite's unix VFS, the default VFS of the
 * POSIX build. A relative `path` is relative to the current directory of
 * the process.
 */
static mrb_value
mrb_s__open_file(mrb_state *mrb, mrb_value klass)
{
  const char *path;
  mrb_get_args(mrb, "z", &path);

  /* The SQLite heap (prb_mem_*) reaches the PicoRuby heap through mrb */
  prb_vfs_set_mrb(mrb);
  return open_db(mrb, klass, path, NULL);
}
#endif

#if defined(PICORB_SQLITE3_TEST)
#include <unistd.h>

/*
 * SQLite3::Database._unlink_file(path), for the tests only. The test build
 * has picoruby-vfs, which takes over File, so Ruby cannot delete a file
 * of the host that _open_file made.
 */
static mrb_value
mrb_s__unlink_file(mrb_state *mrb, mrb_value klass)
{
  const char *path;
  mrb_get_args(mrb, "z", &path);
  return mrb_bool_value(unlink(path) == 0);
}
#endif

static mrb_value
mrb_Database_close(mrb_state *mrb, mrb_value self)
{
  DbState *state = db_state(mrb, self);
  if (state->closed) return mrb_nil_value();

  int rc = sqlite3_close_v2(state->db);
  /* close anyway */
  state->db = NULL;
  state->closed = true;
  if (rc != SQLITE_OK) {
    mrb_raisef(mrb, mrb_sqlite3_exception_class(mrb),
               "sqlite3_close_v2() failed (%d)", rc);
  }
  return mrb_nil_value();
}

static mrb_value
mrb_Database_closed_p(mrb_state *mrb, mrb_value self)
{
  return mrb_bool_value(db_state(mrb, self)->closed);
}

static mrb_value
mrb_Database_last_insert_row_id(mrb_state *mrb, mrb_value self)
{
  sqlite3_int64 id = sqlite3_last_insert_rowid(open_db_state(mrb, self)->db);
  /* rowid is 64-bit; these builds define MRB_INT64, so mrb_int_value keeps it */
  return mrb_int_value(mrb, (mrb_int)id);
}

static mrb_value
mrb_Database_changes(mrb_state *mrb, mrb_value self)
{
  return mrb_int_value(mrb, sqlite3_changes(open_db_state(mrb, self)->db));
}

static mrb_value
mrb_Database_total_changes(mrb_state *mrb, mrb_value self)
{
  return mrb_int_value(mrb, sqlite3_total_changes(open_db_state(mrb, self)->db));
}

static mrb_value
mrb_Database_transaction_active_p(mrb_state *mrb, mrb_value self)
{
  /* Outside a transaction SQLite is in autocommit mode */
  return mrb_bool_value(sqlite3_get_autocommit(open_db_state(mrb, self)->db) == 0);
}

static mrb_value
mrb_Database_readonly_p(mrb_state *mrb, mrb_value self)
{
  /* sqlite3_db_readonly returns 1 (read-only), 0 (read-write) or -1 (no such
     database name); treat the -1 case as false */
  return mrb_bool_value(sqlite3_db_readonly(open_db_state(mrb, self)->db, "main") == 1);
}

static mrb_value
mrb_Database_filename(mrb_state *mrb, mrb_value self)
{
  const char *name = sqlite3_db_filename(open_db_state(mrb, self)->db, "main");
  /* A temporary or in-memory database reports an empty name */
  return (name && name[0]) ? mrb_str_new_cstr(mrb, name) : mrb_nil_value();
}

/* The error of a sqlite3_exec() that did not return SQLITE_OK */
static void
raise_exec_error(mrb_state *mrb, int rc, char *errmsg)
{
  /* sqlite3_exec owns errmsg; copy it into an exception before freeing */
  mrb_value message = errmsg ? mrb_str_new_cstr(mrb, errmsg)
                             : mrb_str_new_lit(mrb, "SQLite3 error");
  if (errmsg) sqlite3_free(errmsg);
  mrb_raise(mrb, mrb_sqlite3_exception_class_for(mrb, rc), RSTRING_PTR(message));
}

/*
 * execute_batch(sql) -> nil
 *
 * Runs a script of one or more semicolon separated statements, discarding any
 * rows they produce. Handy for schema setup and migrations. Parameter binding
 * is not supported here (use #execute for that).
 */
static mrb_value
mrb_Database_execute_batch(mrb_state *mrb, mrb_value self)
{
  const char *sql;
  mrb_get_args(mrb, "z", &sql);
  sqlite3 *db = open_db_state(mrb, self)->db;

  char *errmsg = NULL;
  int rc = sqlite3_exec(db, sql, NULL, NULL, &errmsg);
  if (rc != SQLITE_OK) raise_exec_error(mrb, rc, errmsg);
  return mrb_nil_value();
}

/*
 * SQLite3::Database#_exec_batch(sql, rows, as_hash)
 *
 * sqlite3_exec() with a callback that appends each row to `rows`, every
 * value a String (nil for NULL) as the callback receives it; a Hash keyed
 * by the column names when as_hash. `rows` is an argument, so it is on
 * the VM stack and the GC keeps it while the callback allocates.
 *
 * Making a row allocates, so it can raise (NoMemoryError). The callback
 * must not let that jump out of sqlite3_exec(), which would leave the
 * statement of the script unfinalized: the row is made under
 * mrb_protect_error(), an exception is kept and the callback returns
 * non-zero, on which sqlite3_exec() stops and finalizes the statement.
 * The exception is raised again once sqlite3_exec() has returned.
 */
typedef struct {
  mrb_state *mrb;
  mrb_value rows;
  mrb_bool as_hash;
  /* the row being made */
  int argc;
  char **argv;
  char **colnames;
  /* the exception that stopped the callback, else nil */
  mrb_value exc;
} exec_batch_rows;

static mrb_value
exec_batch_make_row(mrb_state *mrb, void *arg)
{
  exec_batch_rows *acc = (exec_batch_rows *)arg;
  int argc = acc->argc;
  mrb_value row = acc->as_hash ? mrb_hash_new_capa(mrb, argc) : mrb_ary_new_capa(mrb, argc);
  for (int i = 0; i < argc; i++) {
    mrb_value value = acc->argv[i] ? mrb_str_new_cstr(mrb, acc->argv[i]) : mrb_nil_value();
    if (acc->as_hash) {
      mrb_hash_set(mrb, row, mrb_str_new_cstr(mrb, acc->colnames[i]), value);
    }
    else {
      mrb_ary_push(mrb, row, value);
    }
  }
  mrb_ary_push(mrb, acc->rows, row);
  return mrb_nil_value();
}

static int
exec_batch_row(void *arg, int argc, char **argv, char **colnames)
{
  exec_batch_rows *acc = (exec_batch_rows *)arg;
  mrb_state *mrb = acc->mrb;
  acc->argc = argc;
  acc->argv = argv;
  acc->colnames = colnames;
  int ai = mrb_gc_arena_save(mrb);
  mrb_bool error = FALSE;
  mrb_value result = mrb_protect_error(mrb, exec_batch_make_row, acc, &error);
  if (error) {
    /* the exception stays in the arena until it is raised */
    acc->exc = result;
    return 1;
  }
  mrb_gc_arena_restore(mrb, ai);
  return 0;
}

static mrb_value
mrb_Database__exec_batch(mrb_state *mrb, mrb_value self)
{
  const char *sql;
  exec_batch_rows acc;
  acc.mrb = mrb;
  acc.exc = mrb_nil_value();
  mrb_get_args(mrb, "zAb", &sql, &acc.rows, &acc.as_hash);
  sqlite3 *db = open_db_state(mrb, self)->db;

  char *errmsg = NULL;
  int rc = sqlite3_exec(db, sql, exec_batch_row, &acc, &errmsg);
  if (!mrb_nil_p(acc.exc)) {
    /* SQLITE_ABORT from the callback: its "query aborted" message is not the error */
    if (errmsg) sqlite3_free(errmsg);
    mrb_exc_raise(mrb, acc.exc);
  }
  if (rc != SQLITE_OK) raise_exec_error(mrb, rc, errmsg);
  return acc.rows;
}

/*
 * A private in-memory database (":memory:" in CRuby's sqlite3 gem). On
 * picoruby.wasm this is also the working database behind the named form:
 * SQLite's VFS callbacks are synchronous, but the wasm runtime can only reach
 * browser storage asynchronously (task suspend + Promise), so persistence is
 * done in Ruby by snapshotting the bytes with #serialize / #deserialize at
 * await points.
 */
static mrb_value
mrb_s__open_memory(mrb_state *mrb, mrb_value klass)
{
  /* The SQLite heap (prb_mem_*) is backed by the PicoRuby heap and reaches it
     through this mrb pointer. No VFS driver is mounted for a memory database. */
  prb_vfs_set_mrb(mrb);
  prb_sqlite3_setup();

  DbState *state = (DbState *)mrb_malloc(mrb, sizeof(DbState));
  state->db = NULL;
  state->closed = false;
  mrb_value self = mrb_obj_value(
    Data_Wrap_Struct(mrb, mrb_class_ptr(klass), &mrb_sqlite3_database_type, state));

  sqlite3 *db = NULL;
  int rc = sqlite3_open_v2(":memory:", &db,
                           SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE, NULL);
  state->db = db;
  if (rc != SQLITE_OK) {
    prb_sqlite3_raise(mrb, db, rc);
  }
  return self;
}

#if defined(PICORB_PLATFORM_WASM)
/* serialize -> String : the whole "main" database as a byte string */
static mrb_value
mrb_Database_serialize(mrb_state *mrb, mrb_value self)
{
  DbState *state = open_db_state(mrb, self);
  sqlite3_int64 sz = 0;
  unsigned char *buf = sqlite3_serialize(state->db, "main", &sz, 0);
  if (buf == NULL) {
    mrb_raise(mrb, mrb_sqlite3_exception_class(mrb), "serialize failed");
  }
  mrb_value str = mrb_str_new(mrb, (const char *)buf, (mrb_int)sz);
  sqlite3_free(buf);
  return str;
}

/* deserialize(String) : replace the "main" database contents with these bytes */
static mrb_value
mrb_Database_deserialize(mrb_state *mrb, mrb_value self)
{
  mrb_value data;
  mrb_get_args(mrb, "S", &data);
  DbState *state = open_db_state(mrb, self);

  mrb_int sz = RSTRING_LEN(data);
  /* SQLite takes ownership (FREEONCLOSE), so give it a sqlite3_malloc'd copy */
  unsigned char *buf = (unsigned char *)sqlite3_malloc64((sqlite3_uint64)sz);
  if (buf == NULL && sz > 0) {
    mrb_raise(mrb, mrb_sqlite3_exception_class(mrb), "out of memory for deserialize");
  }
  if (sz > 0) {
    memcpy(buf, RSTRING_PTR(data), (size_t)sz);
  }
  int rc = sqlite3_deserialize(state->db, "main", buf, sz, sz,
                               SQLITE_DESERIALIZE_RESIZEABLE|SQLITE_DESERIALIZE_FREEONCLOSE);
  if (rc != SQLITE_OK) {
    sqlite3_free(buf);
    prb_sqlite3_raise(mrb, state->db, rc);
  }
  return self;
}
#endif /* PICORB_PLATFORM_WASM */

void
mrb_init_class_SQLite3_Database(mrb_state *mrb, struct RClass *class_SQLite3)
{
  struct RClass *class_SQLite3_Database = mrb_define_class_under_id(
    mrb, class_SQLite3, MRB_SYM(Database), mrb->object_class);
  MRB_SET_INSTANCE_TT(class_SQLite3_Database, MRB_TT_CDATA);
  /* a copy would share the connection */
  picorb_define_nocopy(mrb, class_SQLite3_Database);

  mrb_define_class_method_id(mrb, class_SQLite3_Database, MRB_SYM(_open), mrb_s__open, MRB_ARGS_REQ(2));
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM(close), mrb_Database_close, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM_Q(closed), mrb_Database_closed_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM(last_insert_row_id), mrb_Database_last_insert_row_id, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM(changes), mrb_Database_changes, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM(total_changes), mrb_Database_total_changes, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM_Q(transaction_active), mrb_Database_transaction_active_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM(execute_batch), mrb_Database_execute_batch, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM(_exec_batch), mrb_Database__exec_batch, MRB_ARGS_REQ(3));
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM_Q(readonly), mrb_Database_readonly_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM(filename), mrb_Database_filename, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, class_SQLite3_Database, MRB_SYM(_open_memory), mrb_s__open_memory, MRB_ARGS_NONE());
#if defined(SQLITE_OS_UNIX) && SQLITE_OS_UNIX
  mrb_define_class_method_id(mrb, class_SQLite3_Database, MRB_SYM(_open_file), mrb_s__open_file, MRB_ARGS_REQ(1));
#endif
#if defined(PICORB_SQLITE3_TEST)
  mrb_define_class_method_id(mrb, class_SQLite3_Database, MRB_SYM(_unlink_file), mrb_s__unlink_file, MRB_ARGS_REQ(1));
#endif
#if defined(PICORB_PLATFORM_WASM)
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM(serialize), mrb_Database_serialize, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_SQLite3_Database, MRB_SYM(deserialize), mrb_Database_deserialize, MRB_ARGS_REQ(1));
#endif
}
