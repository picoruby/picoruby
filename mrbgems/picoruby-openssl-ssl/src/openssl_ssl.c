/*
 * OpenSSL::SSL over the OpenSSL library of the host. The C side never
 * waits: a call that would block answers :wait_readable or :wait_writable,
 * and mrblib waits on the socket, which holds only the task that waits.
 */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <string.h>

#include <openssl/err.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>
#include <openssl/x509v3.h>

#include <mruby.h>
#include <mruby/array.h>
#include <mruby/class.h>
#include <mruby/data.h>
#include <mruby/error.h>
#include <mruby/internal.h>
#include <mruby/numeric.h>
#include <mruby/string.h>
#include <mruby/variable.h>

#if OPENSSL_VERSION_NUMBER < 0x30000000L
/* its name before OpenSSL 3.0 */
# define SSL_get1_peer_certificate(ssl) SSL_get_peer_certificate(ssl)
#endif

static void
ctx_free(mrb_state *mrb, void *p)
{
  (void)mrb;
  SSL_CTX_free((SSL_CTX *)p);
}

static const struct mrb_data_type ctx_type = { "OpenSSL::SSL::SSLContext", ctx_free };

/* SSL_free leaves the descriptor open: it is the IO's */
static void
ssl_free(mrb_state *mrb, void *p)
{
  (void)mrb;
  SSL_free((SSL *)p);
}

static const struct mrb_data_type ssl_type = { "OpenSSL::SSL::SSLSocket", ssl_free };

static struct RClass *
ssl_module(mrb_state *mrb)
{
  return mrb_module_get_under(mrb, mrb_module_get(mrb, "OpenSSL"), "SSL");
}

/* Raise SSLError with the reason of the last error of the library, and
 * what the verification found when it is that which failed */
static mrb_noreturn void
raise_ssl_error(mrb_state *mrb, SSL *ssl, const char *what)
{
  unsigned long e = ERR_peek_last_error();
  const char *reason = e ? ERR_reason_error_string(e) : NULL;
  long verify = ssl ? SSL_get_verify_result(ssl) : X509_V_OK;
  mrb_value msg = mrb_str_new_cstr(mrb, what);

  if (ssl) {
    mrb_str_cat_lit(mrb, msg, " state=");
    mrb_str_cat_cstr(mrb, msg, SSL_state_string_long(ssl));
  }
  mrb_str_cat_lit(mrb, msg, ": ");
  mrb_str_cat_cstr(mrb, msg, reason ? reason : "unknown error");
  if (e && ERR_GET_LIB(e) == ERR_LIB_SSL &&
      ERR_GET_REASON(e) == SSL_R_CERTIFICATE_VERIFY_FAILED && verify != X509_V_OK) {
    mrb_str_cat_lit(mrb, msg, " (");
    mrb_str_cat_cstr(mrb, msg, X509_verify_cert_error_string(verify));
    mrb_str_cat_lit(mrb, msg, ")");
  }
  ERR_clear_error();
  mrb_exc_raise(mrb, mrb_exc_new_str(mrb, mrb_class_get_under(mrb, ssl_module(mrb), "SSLError"), msg));
}

/* ---- SSLContext ---- */

static SSL_CTX *
get_ctx(mrb_state *mrb, mrb_value self)
{
  return (SSL_CTX *)mrb_data_get_ptr(mrb, self, &ctx_type);
}

/* for a change, which the first use of the context ends */
static SSL_CTX *
get_open_ctx(mrb_state *mrb, mrb_value self)
{
  mrb_check_frozen(mrb, mrb_obj_ptr(self));
  return get_ctx(mrb, self);
}

static mrb_value
ctx_init(mrb_state *mrb, mrb_value self)
{
  if (DATA_PTR(self)) mrb_raise(mrb, E_TYPE_ERROR, "already initialized SSLContext");
  ERR_clear_error();
  SSL_CTX *ctx = SSL_CTX_new(TLS_method());
  if (!ctx) raise_ssl_error(mrb, NULL, "SSL_CTX_new");
  /* a write may take a part, and may be tried again from another String */
  SSL_CTX_set_mode(ctx, SSL_MODE_ENABLE_PARTIAL_WRITE | SSL_MODE_ACCEPT_MOVING_WRITE_BUFFER);
  mrb_data_init(self, ctx, &ctx_type);
  return self;
}

static mrb_value
ctx_verify_mode(mrb_state *mrb, mrb_value self)
{
  return mrb_int_value(mrb, SSL_CTX_get_verify_mode(get_ctx(mrb, self)));
}

static mrb_value
ctx_set_verify_mode(mrb_state *mrb, mrb_value self)
{
  mrb_int mode;
  mrb_get_args(mrb, "i", &mode);
  SSL_CTX_set_verify(get_open_ctx(mrb, self), (int)mode, NULL);
  return mrb_int_value(mrb, mode);
}

static mrb_value
ctx_set_verify_depth(mrb_state *mrb, mrb_value self)
{
  mrb_int depth;
  mrb_get_args(mrb, "i", &depth);
  SSL_CTX_set_verify_depth(get_open_ctx(mrb, self), (int)depth);
  return mrb_int_value(mrb, depth);
}

static mrb_value
ctx_options(mrb_state *mrb, mrb_value self)
{
  return mrb_int_value(mrb, (mrb_int)SSL_CTX_get_options(get_ctx(mrb, self)));
}

static mrb_value
ctx_set_options(mrb_state *mrb, mrb_value self)
{
  mrb_int options;
  mrb_get_args(mrb, "i", &options);
  SSL_CTX *ctx = get_open_ctx(mrb, self);
  SSL_CTX_clear_options(ctx, SSL_CTX_get_options(ctx));
  SSL_CTX_set_options(ctx, options);
  return mrb_int_value(mrb, options);
}

static mrb_value
ctx_session_cache_mode(mrb_state *mrb, mrb_value self)
{
  return mrb_int_value(mrb, (mrb_int)SSL_CTX_get_session_cache_mode(get_ctx(mrb, self)));
}

static mrb_value
ctx_set_session_cache_mode(mrb_state *mrb, mrb_value self)
{
  mrb_int mode;
  mrb_get_args(mrb, "i", &mode);
  SSL_CTX_set_session_cache_mode(get_open_ctx(mrb, self), mode);
  return mrb_int_value(mrb, mode);
}

/* the version as OpenSSL numbers it, 0 for no limit */
static mrb_value
ctx_set_min_version(mrb_state *mrb, mrb_value self)
{
  mrb_int v;
  mrb_get_args(mrb, "i", &v);
  SSL_CTX *ctx = get_open_ctx(mrb, self);
  ERR_clear_error();
  if (SSL_CTX_set_min_proto_version(ctx, (int)v) != 1) raise_ssl_error(mrb, NULL, "SSL_CTX_set_min_proto_version");
  return mrb_nil_value();
}

static mrb_value
ctx_set_max_version(mrb_state *mrb, mrb_value self)
{
  mrb_int v;
  mrb_get_args(mrb, "i", &v);
  SSL_CTX *ctx = get_open_ctx(mrb, self);
  ERR_clear_error();
  if (SSL_CTX_set_max_proto_version(ctx, (int)v) != 1) raise_ssl_error(mrb, NULL, "SSL_CTX_set_max_proto_version");
  return mrb_nil_value();
}

static mrb_value
ctx_set_ciphers(mrb_state *mrb, mrb_value self)
{
  const char *list;
  mrb_get_args(mrb, "z", &list);
  SSL_CTX *ctx = get_open_ctx(mrb, self);
  ERR_clear_error();
  if (SSL_CTX_set_cipher_list(ctx, list) != 1) raise_ssl_error(mrb, NULL, "SSL_CTX_set_cipher_list");
  return mrb_nil_value();
}

static mrb_value
ctx_set_ciphersuites(mrb_state *mrb, mrb_value self)
{
  const char *list;
  mrb_get_args(mrb, "z", &list);
  SSL_CTX *ctx = get_open_ctx(mrb, self);
  ERR_clear_error();
  if (SSL_CTX_set_ciphersuites(ctx, list) != 1) raise_ssl_error(mrb, NULL, "SSL_CTX_set_ciphersuites");
  return mrb_nil_value();
}

/* the names, each after its length in a byte */
static mrb_value
ctx_set_alpn(mrb_state *mrb, mrb_value self)
{
  const char *s;
  mrb_int len;
  mrb_get_args(mrb, "s", &s, &len);
  SSL_CTX *ctx = get_open_ctx(mrb, self);
  /* 0 for success, unlike the others */
  if (SSL_CTX_set_alpn_protos(ctx, (const unsigned char *)s, (unsigned int)len) != 0) {
    raise_ssl_error(mrb, NULL, "SSL_CTX_set_alpn_protos");
  }
  return mrb_nil_value();
}

static mrb_value
ctx_load_ca(mrb_state *mrb, mrb_value self)
{
  const char *file, *path;
  mrb_get_args(mrb, "z!z!", &file, &path);
  SSL_CTX *ctx = get_open_ctx(mrb, self);
  ERR_clear_error();
  if (SSL_CTX_load_verify_locations(ctx, file, path) != 1) raise_ssl_error(mrb, NULL, "SSL_CTX_load_verify_locations");
  return mrb_nil_value();
}

/* the authorities that the OpenSSL of the host trusts */
static mrb_value
ctx_load_default_ca(mrb_state *mrb, mrb_value self)
{
  SSL_CTX *ctx = get_open_ctx(mrb, self);
  ERR_clear_error();
  if (SSL_CTX_set_default_verify_paths(ctx) != 1) raise_ssl_error(mrb, NULL, "SSL_CTX_set_default_verify_paths");
  return mrb_nil_value();
}

/* ---- SSLSocket ---- */

static SSL *
get_ssl(mrb_state *mrb, mrb_value self)
{
  return (SSL *)mrb_data_get_ptr(mrb, self, &ssl_type);
}

static mrb_value
ssl_init(mrb_state *mrb, mrb_value self)
{
  mrb_int fd;
  mrb_value context;
  mrb_get_args(mrb, "io", &fd, &context);
  SSL_CTX *ctx = (SSL_CTX *)mrb_data_get_ptr(mrb, context, &ctx_type);

  if (DATA_PTR(self)) mrb_raise(mrb, E_TYPE_ERROR, "already initialized SSLSocket");
  ERR_clear_error();
  SSL *ssl = SSL_new(ctx);              /* keeps ctx for itself */
  if (!ssl) raise_ssl_error(mrb, NULL, "SSL_new");
  mrb_data_init(self, ssl, &ssl_type);
  if (SSL_set_fd(ssl, (int)fd) != 1) raise_ssl_error(mrb, NULL, "SSL_set_fd");
  SSL_set_connect_state(ssl);
  return self;
}

static mrb_bool
ip_address_p(const char *name)
{
  ASN1_OCTET_STRING *ip = a2i_IPADDRESS(name);
  if (!ip) return FALSE;
  ASN1_OCTET_STRING_free(ip);
  return TRUE;
}

/* __hostname(name, verify): the name to ask the server for, and the one
 * its certificate has to be of when verify. An address is not asked for:
 * SNI has only names. */
static mrb_value
ssl_set_hostname(mrb_state *mrb, mrb_value self)
{
  const char *name;
  mrb_bool verify;
  mrb_get_args(mrb, "z!b", &name, &verify);
  SSL *ssl = get_ssl(mrb, self);
  mrb_bool ip = name && ip_address_p(name);
  const char *sni = ip ? NULL : name;
  X509_VERIFY_PARAM *param = SSL_get0_param(ssl);

  ERR_clear_error();
  /* nothing of a name that was set before stays */
  int ok = SSL_set_tlsext_host_name(ssl, sni) == 1 &&
           X509_VERIFY_PARAM_set1_host(param, NULL, 0) == 1 &&
           X509_VERIFY_PARAM_set1_ip(param, NULL, 0) == 1;
  if (ok && verify) {
    X509_VERIFY_PARAM_set_hostflags(param, X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS);
    ok = (ip ? X509_VERIFY_PARAM_set1_ip_asc(param, name)
             : X509_VERIFY_PARAM_set1_host(param, name, 0)) == 1;
  }
  if (!ok) raise_ssl_error(mrb, NULL, "hostname=");
  return mrb_nil_value();
}

typedef enum { OP_HANDSHAKE, OP_READ, OP_WRITE, OP_SHUTDOWN } ssl_op;

typedef struct {
  int ret;                              /* what the library answered */
  int err;                              /* SSL_get_error of it */
  int sys;                              /* errno */
} ssl_result;

/* One call of the library, without waiting for the peer and without a
 * SIGPIPE when it is gone: that would end the process. */
static ssl_result
ssl_call(SSL *ssl, ssl_op op, void *buf, int len)
{
  ssl_result r = { -1, SSL_ERROR_SYSCALL, 0 };
  int fd = SSL_get_fd(ssl);
  int fl = fcntl(fd, F_GETFL);
  if (fl == -1 || (!(fl & O_NONBLOCK) && fcntl(fd, F_SETFL, fl | O_NONBLOCK) == -1)) {
    r.sys = errno;
    return r;
  }

  sigset_t pipe_set, old, pending;
  sigemptyset(&pending);
  sigpending(&pending);
  int was_pending = sigismember(&pending, SIGPIPE);
  sigemptyset(&pipe_set);
  sigaddset(&pipe_set, SIGPIPE);
  pthread_sigmask(SIG_BLOCK, &pipe_set, &old);

  ERR_clear_error();
  errno = 0;
  switch (op) {
  case OP_HANDSHAKE: r.ret = SSL_do_handshake(ssl); break;
  case OP_READ:      r.ret = SSL_read(ssl, buf, len); break;
  case OP_WRITE:     r.ret = SSL_write(ssl, buf, len); break;
  case OP_SHUTDOWN:  r.ret = SSL_shutdown(ssl); break;
  }
  r.sys = errno;
  r.err = SSL_get_error(ssl, r.ret);

  if (!was_pending) {
    sigpending(&pending);
    if (sigismember(&pending, SIGPIPE)) {
      int sig;
      sigwait(&pipe_set, &sig);
    }
  }
  pthread_sigmask(SIG_SETMASK, &old, NULL);
  if (!(fl & O_NONBLOCK)) fcntl(fd, F_SETFL, fl);
  return r;
}

/* :wait_readable or :wait_writable, nil at the end of the stream, or an
 * exception */
static mrb_value
ssl_failure(mrb_state *mrb, SSL *ssl, ssl_result r, const char *what)
{
  switch (r.err) {
  case SSL_ERROR_WANT_READ:
    return mrb_symbol_value(mrb_intern_lit(mrb, "wait_readable"));
  case SSL_ERROR_WANT_WRITE:
    return mrb_symbol_value(mrb_intern_lit(mrb, "wait_writable"));
  case SSL_ERROR_ZERO_RETURN:
    return mrb_nil_value();
  case SSL_ERROR_SYSCALL:
    if (r.sys != 0) {
      ERR_clear_error();
      errno = r.sys;
      mrb_sys_fail(mrb, what);
    }
    break;
  }
  raise_ssl_error(mrb, ssl, what);
}

static mrb_value
ssl_handshake(mrb_state *mrb, mrb_value self)
{
  SSL *ssl = get_ssl(mrb, self);
  ssl_result r = ssl_call(ssl, OP_HANDSHAKE, NULL, 0);
  if (r.ret == 1) return mrb_true_value();
  mrb_value v = ssl_failure(mrb, ssl, r, "SSL_connect");
  if (mrb_nil_p(v)) raise_ssl_error(mrb, ssl, "SSL_connect");
  return v;
}

static void
check_started(mrb_state *mrb, SSL *ssl)
{
  if (!SSL_is_init_finished(ssl)) {
    mrb_raise(mrb, mrb_class_get_under(mrb, ssl_module(mrb), "SSLError"), "SSL session is not started yet");
  }
}

static mrb_value
ssl_read(mrb_state *mrb, mrb_value self)
{
  mrb_int len;
  mrb_get_args(mrb, "i", &len);
  if (len < 0) mrb_raise(mrb, E_ARGUMENT_ERROR, "negative string size (or size too big)");
  if (len > INT_MAX) len = INT_MAX;
  SSL *ssl = get_ssl(mrb, self);
  check_started(mrb, ssl);
  mrb_value str = mrb_str_new(mrb, NULL, len);
  ssl_result r = ssl_call(ssl, OP_READ, RSTRING_PTR(str), (int)len);
  if (r.ret <= 0) return ssl_failure(mrb, ssl, r, "SSL_read");
  str = mrb_str_resize(mrb, str, r.ret);
  RSTR_ENCODING_SET(mrb_str_ptr(str), MRB_STR_ENCODING_BINARY);
  return str;
}

/* __write(str, from): the bytes of str that were taken, after from */
static mrb_value
ssl_write(mrb_state *mrb, mrb_value self)
{
  mrb_value str;
  mrb_int from;
  mrb_get_args(mrb, "Si", &str, &from);
  SSL *ssl = get_ssl(mrb, self);
  check_started(mrb, ssl);
  mrb_int len = RSTRING_LEN(str) - from;
  if (from < 0 || len <= 0) return mrb_fixnum_value(0);
  if (len > INT_MAX) len = INT_MAX;
  ssl_result r = ssl_call(ssl, OP_WRITE, RSTRING_PTR(str) + from, (int)len);
  if (r.ret > 0) return mrb_int_value(mrb, r.ret);
  mrb_value v = ssl_failure(mrb, ssl, r, "SSL_write");
  if (mrb_nil_p(v)) raise_ssl_error(mrb, ssl, "SSL_write");
  return v;
}

/* Tell the peer that this is the end. Its answer is not waited for. */
static mrb_value
ssl_stop(mrb_state *mrb, mrb_value self)
{
  SSL *ssl = get_ssl(mrb, self);
  if (SSL_is_init_finished(ssl) && !(SSL_get_shutdown(ssl) & SSL_SENT_SHUTDOWN)) {
    ssl_call(ssl, OP_SHUTDOWN, NULL, 0);
    ERR_clear_error();
  }
  return mrb_nil_value();
}

static mrb_value
ssl_pending(mrb_state *mrb, mrb_value self)
{
  return mrb_int_value(mrb, SSL_pending(get_ssl(mrb, self)));
}

static mrb_value
ssl_version(mrb_state *mrb, mrb_value self)
{
  return mrb_str_new_cstr(mrb, SSL_get_version(get_ssl(mrb, self)));
}

static mrb_value
ssl_state(mrb_state *mrb, mrb_value self)
{
  return mrb_str_new_cstr(mrb, SSL_state_string(get_ssl(mrb, self)));
}

/* [name, version, bits of the key, bits of the algorithm] */
static mrb_value
ssl_cipher(mrb_state *mrb, mrb_value self)
{
  const SSL_CIPHER *c = SSL_get_current_cipher(get_ssl(mrb, self));
  if (!c) return mrb_nil_value();
  int alg_bits = 0;
  int bits = SSL_CIPHER_get_bits(c, &alg_bits);
  mrb_value a = mrb_ary_new_capa(mrb, 4);
  mrb_ary_push(mrb, a, mrb_str_new_cstr(mrb, SSL_CIPHER_get_name(c)));
  mrb_ary_push(mrb, a, mrb_str_new_cstr(mrb, SSL_CIPHER_get_version(c)));
  mrb_ary_push(mrb, a, mrb_int_value(mrb, bits));
  mrb_ary_push(mrb, a, mrb_int_value(mrb, alg_bits));
  return a;
}

static mrb_value
ssl_verify_result(mrb_state *mrb, mrb_value self)
{
  return mrb_int_value(mrb, (mrb_int)SSL_get_verify_result(get_ssl(mrb, self)));
}

static mrb_value
ssl_session_reused(mrb_state *mrb, mrb_value self)
{
  return mrb_bool_value(SSL_session_reused(get_ssl(mrb, self)));
}

static mrb_value
ssl_alpn_protocol(mrb_state *mrb, mrb_value self)
{
  const unsigned char *p;
  unsigned int len;
  SSL_get0_alpn_selected(get_ssl(mrb, self), &p, &len);
  return len == 0 ? mrb_nil_value() : mrb_str_new(mrb, (const char *)p, len);
}

/* Whether the certificate of the peer is of name; nil when it sent none */
static mrb_value
ssl_peer_is(mrb_state *mrb, mrb_value self)
{
  const char *name;
  mrb_get_args(mrb, "z", &name);
  X509 *cert = SSL_get1_peer_certificate(get_ssl(mrb, self));
  if (!cert) return mrb_nil_value();
  int ok = ip_address_p(name)
    ? X509_check_ip_asc(cert, name, 0)
    : X509_check_host(cert, name, 0, X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS, NULL);
  X509_free(cert);
  ERR_clear_error();
  return mrb_bool_value(ok == 1);
}

void
mrb_picoruby_openssl_ssl_gem_init(mrb_state *mrb)
{
  struct RClass *openssl = mrb_define_module(mrb, "OpenSSL");
  struct RClass *mod = mrb_define_module_under(mrb, openssl, "SSL");

#define CONST(name, v) mrb_define_const(mrb, mod, name, mrb_int_value(mrb, (mrb_int)(v)))
  CONST("VERIFY_NONE", SSL_VERIFY_NONE);
  CONST("VERIFY_PEER", SSL_VERIFY_PEER);
  CONST("VERIFY_FAIL_IF_NO_PEER_CERT", SSL_VERIFY_FAIL_IF_NO_PEER_CERT);
  CONST("VERIFY_CLIENT_ONCE", SSL_VERIFY_CLIENT_ONCE);
  CONST("SSL2_VERSION", 0x0002);
  CONST("SSL3_VERSION", SSL3_VERSION);
  CONST("TLS1_VERSION", TLS1_VERSION);
  CONST("TLS1_1_VERSION", TLS1_1_VERSION);
  CONST("TLS1_2_VERSION", TLS1_2_VERSION);
  CONST("TLS1_3_VERSION", TLS1_3_VERSION);
  CONST("OP_ALL", SSL_OP_ALL);
  CONST("OP_DONT_INSERT_EMPTY_FRAGMENTS", SSL_OP_DONT_INSERT_EMPTY_FRAGMENTS);
  CONST("OP_NO_COMPRESSION", SSL_OP_NO_COMPRESSION);
  CONST("OP_NO_TICKET", SSL_OP_NO_TICKET);
  CONST("OP_NO_RENEGOTIATION", SSL_OP_NO_RENEGOTIATION);
  CONST("OP_CIPHER_SERVER_PREFERENCE", SSL_OP_CIPHER_SERVER_PREFERENCE);
  CONST("OP_LEGACY_SERVER_CONNECT", SSL_OP_LEGACY_SERVER_CONNECT);
#ifdef SSL_OP_IGNORE_UNEXPECTED_EOF
  CONST("OP_IGNORE_UNEXPECTED_EOF", SSL_OP_IGNORE_UNEXPECTED_EOF);
#endif
  CONST("OP_NO_SSLv2", 0);
  CONST("OP_NO_SSLv3", SSL_OP_NO_SSLv3);
  CONST("OP_NO_TLSv1", SSL_OP_NO_TLSv1);
  CONST("OP_NO_TLSv1_1", SSL_OP_NO_TLSv1_1);
  CONST("OP_NO_TLSv1_2", SSL_OP_NO_TLSv1_2);
  CONST("OP_NO_TLSv1_3", SSL_OP_NO_TLSv1_3);
#undef CONST

  struct RClass *c = mrb_define_class_under(mrb, mod, "SSLContext", mrb->object_class);
  MRB_SET_INSTANCE_TT(c, MRB_TT_DATA);
  mrb_undef_method(mrb, c, "initialize_copy");
  mrb_define_const(mrb, c, "SESSION_CACHE_OFF", mrb_int_value(mrb, SSL_SESS_CACHE_OFF));
  mrb_define_const(mrb, c, "SESSION_CACHE_CLIENT", mrb_int_value(mrb, SSL_SESS_CACHE_CLIENT));
  mrb_define_const(mrb, c, "SESSION_CACHE_SERVER", mrb_int_value(mrb, SSL_SESS_CACHE_SERVER));
  mrb_define_const(mrb, c, "SESSION_CACHE_BOTH", mrb_int_value(mrb, SSL_SESS_CACHE_BOTH));
  mrb_define_const(mrb, c, "SESSION_CACHE_NO_INTERNAL_STORE", mrb_int_value(mrb, SSL_SESS_CACHE_NO_INTERNAL_STORE));
  mrb_define_private_method(mrb, c, "__init", ctx_init, MRB_ARGS_NONE());
  mrb_define_method(mrb, c, "verify_mode", ctx_verify_mode, MRB_ARGS_NONE());
  mrb_define_method(mrb, c, "verify_mode=", ctx_set_verify_mode, MRB_ARGS_REQ(1));
  mrb_define_method(mrb, c, "options", ctx_options, MRB_ARGS_NONE());
  mrb_define_method(mrb, c, "options=", ctx_set_options, MRB_ARGS_REQ(1));
  mrb_define_method(mrb, c, "session_cache_mode", ctx_session_cache_mode, MRB_ARGS_NONE());
  mrb_define_method(mrb, c, "session_cache_mode=", ctx_set_session_cache_mode, MRB_ARGS_REQ(1));
  mrb_define_private_method(mrb, c, "__verify_depth", ctx_set_verify_depth, MRB_ARGS_REQ(1));
  mrb_define_private_method(mrb, c, "__min_version", ctx_set_min_version, MRB_ARGS_REQ(1));
  mrb_define_private_method(mrb, c, "__max_version", ctx_set_max_version, MRB_ARGS_REQ(1));
  mrb_define_private_method(mrb, c, "__ciphers", ctx_set_ciphers, MRB_ARGS_REQ(1));
  mrb_define_private_method(mrb, c, "__ciphersuites", ctx_set_ciphersuites, MRB_ARGS_REQ(1));
  mrb_define_private_method(mrb, c, "__alpn", ctx_set_alpn, MRB_ARGS_REQ(1));
  mrb_define_private_method(mrb, c, "__load_ca", ctx_load_ca, MRB_ARGS_REQ(2));
  mrb_define_private_method(mrb, c, "__load_default_ca", ctx_load_default_ca, MRB_ARGS_NONE());

  c = mrb_define_class_under(mrb, mod, "SSLSocket", mrb->object_class);
  MRB_SET_INSTANCE_TT(c, MRB_TT_DATA);
  mrb_undef_method(mrb, c, "initialize_copy");
  mrb_define_private_method(mrb, c, "__init", ssl_init, MRB_ARGS_REQ(2));
  mrb_define_private_method(mrb, c, "__hostname", ssl_set_hostname, MRB_ARGS_REQ(2));
  mrb_define_private_method(mrb, c, "__handshake", ssl_handshake, MRB_ARGS_NONE());
  mrb_define_private_method(mrb, c, "__read", ssl_read, MRB_ARGS_REQ(1));
  mrb_define_private_method(mrb, c, "__write", ssl_write, MRB_ARGS_REQ(2));
  mrb_define_private_method(mrb, c, "__stop", ssl_stop, MRB_ARGS_NONE());
  mrb_define_private_method(mrb, c, "__peer_is", ssl_peer_is, MRB_ARGS_REQ(1));
  mrb_define_method(mrb, c, "pending", ssl_pending, MRB_ARGS_NONE());
  mrb_define_method(mrb, c, "ssl_version", ssl_version, MRB_ARGS_NONE());
  mrb_define_method(mrb, c, "state", ssl_state, MRB_ARGS_NONE());
  mrb_define_method(mrb, c, "cipher", ssl_cipher, MRB_ARGS_NONE());
  mrb_define_method(mrb, c, "verify_result", ssl_verify_result, MRB_ARGS_NONE());
  mrb_define_method(mrb, c, "session_reused?", ssl_session_reused, MRB_ARGS_NONE());
  mrb_define_method(mrb, c, "alpn_protocol", ssl_alpn_protocol, MRB_ARGS_NONE());
}

void
mrb_picoruby_openssl_ssl_gem_final(mrb_state *mrb)
{
  (void)mrb;
}
