/*
 * Sockets as IO objects (PICORB_SOCKET_IO: the POSIX port built with
 * mruby-io).
 *
 * BasicSocket sits under IO and a socket is an mruby-io stream made from
 * its descriptor (IO#initialize(fd, "r+") or for_fd), so read, gets, write,
 * select, fileno and close are mruby-io's. What is left to the gem are the
 * socket calls: class methods on plain Integers and Strings that hand a
 * descriptor over or look one up (connect, listen, accept, the two names,
 * the data-ready probe), through the POSIX port (ports/posix) as the other
 * bindings use it, with the socket struct on the stack around the descriptor. The
 * Ruby side (mrblib, and mrblib_io for this build only) builds the classes
 * on these.
 */
#include <string.h>
#include <errno.h>
#include <stddef.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <netdb.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <fcntl.h>
#include <poll.h>
#include <stdlib.h>
#include "picoruby.h"
#include "mruby.h"
#include "mruby/array.h"
#include "mruby/class.h"
#include "mruby/data.h"
#include "mruby/error.h"
#include "mruby/presym.h"
#include "mruby/string.h"
#include "mruby/variable.h"
#include "mruby/io.h"   /* struct mrb_io, E_EOF_ERROR */
#include "mruby/internal.h"   /* mrb_task_across_c_boundary */
#include "task.h"
/* Spelled out: picoruby-mruby/include/hal.h shadows this one on the
   include path. */
#include "../../../picoruby-machine/include/hal.h"

#define E_SOCKET_ERROR (mrb_class_get_id(mrb, MRB_SYM(SocketError)))
#define E_IO_ERROR_    (mrb_class_get_id(mrb, MRB_SYM(IOError)))

/* mruby-io defines it in io.c and its header leaves it undeclared */
extern struct mrb_data_type mrb_io_type;

static void
check_port(mrb_state *mrb, mrb_int port)
{
  if (port < 0 || 65535 < port) {
    mrb_raisef(mrb, E_ARGUMENT_ERROR, "invalid port number: %i", port);
  }
}

/* The address to bind a socket to before it connects; host NULL is any
 * address of this host */
static void
local_sockaddr(mrb_state *mrb, struct sockaddr_in *addr, const char *host, mrb_int port)
{
  memset(addr, 0, sizeof(*addr));
  addr->sin_family = AF_INET;
  addr->sin_port = htons((uint16_t)port);
  addr->sin_addr.s_addr = htonl(INADDR_ANY);
  if (!host || inet_pton(AF_INET, host, &addr->sin_addr) == 1) return;

  struct addrinfo hints, *res = NULL;
  memset(&hints, 0, sizeof(hints));
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_STREAM;
  int err = getaddrinfo(host, NULL, &hints, &res);
  if (err != 0 || !res) {
    mrb_raisef(mrb, E_SOCKET_ERROR, "getaddrinfo(\"%s\"): %s", host, gai_strerror(err));
  }
  addr->sin_addr = ((struct sockaddr_in *)res->ai_addr)->sin_addr;
  freeaddrinfo(res);
}

/* TCPSocket.__connect(host, port, local_host, local_port) -> fd, connected;
 * SocketError otherwise. With both of the local ones nil the system picks
 * this end's address. */
static mrb_value
socket_io_s_connect(mrb_state *mrb, mrb_value klass)
{
  const char *host, *local_host;
  mrb_int port, local_port = 0;
  mrb_value local_port_arg;
  struct sockaddr_in local;
  picorb_socket_t sock;

  mrb_get_args(mrb, "ziz!o", &host, &port, &local_host, &local_port_arg);
  check_port(mrb, port);
  bool bind_local = local_host || !mrb_nil_p(local_port_arg);
  if (bind_local) {
    if (!mrb_nil_p(local_port_arg)) local_port = mrb_as_int(mrb, local_port_arg);
    check_port(mrb, local_port);
    /* all that can raise comes before there is a descriptor to close */
    local_sockaddr(mrb, &local, local_host, local_port);
  }
  if (!TCPSocket_create(mrb, &sock)) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "failed to create socket");
  }
  if (bind_local) {
    int on = 1;
    /* as CRuby: a port left in TIME_WAIT can be used again */
    setsockopt(sock.fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on));
    if (bind(sock.fd, (struct sockaddr *)&local, sizeof(local)) < 0) {
      int e = errno;
      close(sock.fd);
      errno = e;
      mrb_sys_fail(mrb, "bind(2)");
    }
  }
  if (!TCPSocket_connect(mrb, &sock, host, (int)port)) {
    /* the port closes the descriptor of a connection that failed, and not
       when it refuses the arguments (port 0) */
    if (0 <= sock.fd) close(sock.fd);
    mrb_raisef(mrb, E_SOCKET_ERROR, "%s", sock.errmsg[0] ? sock.errmsg : "failed to connect");
  }
  return mrb_int_value(mrb, sock.fd);
}

/* TCPServer.__listen(host, port, backlog) -> fd, listening; host nil or ""
 * is every interface */
static mrb_value
socket_io_s_listen(mrb_state *mrb, mrb_value klass)
{
  mrb_value host_arg;
  mrb_int port, backlog;
  const char *host = NULL;

  mrb_get_args(mrb, "oii", &host_arg, &port, &backlog);
  if (mrb_string_p(host_arg)) {
    host = RSTRING_CSTR(mrb, host_arg);
  }
  else if (!mrb_nil_p(host_arg)) {
    mrb_raise(mrb, E_TYPE_ERROR, "host must be a String or nil");
  }
  check_port(mrb, port);
  if (backlog <= 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "backlog must be positive");
  }
  /* the port closes the descriptor when bind or listen fails */
  picorb_tcp_server_t *server = TCPServer_create(mrb, host, (int)port, (int)backlog);
  if (!server) {
    mrb_raisef(mrb, E_RUNTIME_ERROR,
               "failed to create TCP server on %s:%i (the host may not resolve, or the port be in use or in TIME_WAIT state)",
               host ? host : "*", port);
  }
  int fd = server->listen_fd;
  picorb_free(mrb, server);
  return mrb_int_value(mrb, fd);
}

/* TCPServer.__accept(fd) -> [fd, host, port] of a pending connection, nil
 * when there is none */
static mrb_value
socket_io_s_accept(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd;
  picorb_tcp_server_t server;
  picorb_socket_t *client;

  mrb_get_args(mrb, "i", &fd);
  memset(&server, 0, sizeof(server));
  server.listen_fd = (int)fd;
  server.listening = true;
  client = TCPServer_accept_nonblock(mrb, &server);
  if (!client) {
    return mrb_nil_value();
  }
  mrb_value result = mrb_ary_new_capa(mrb, 3);
  mrb_ary_push(mrb, result, mrb_int_value(mrb, client->fd));
  mrb_ary_push(mrb, result, mrb_str_new_cstr(mrb, client->remote_host));
  mrb_ary_push(mrb, result, mrb_int_value(mrb, client->remote_port));
  picorb_free(mrb, client);
  return result;
}

/* [host, port] of one end of a socket */
static mrb_value
addr_pair(mrb_state *mrb, int fd,
          int (*name)(int, struct sockaddr *, socklen_t *), const char *what)
{
  struct sockaddr_in addr;
  socklen_t len = sizeof(addr);
  char host[INET_ADDRSTRLEN];

  memset(&addr, 0, sizeof(addr));
  if (name(fd, (struct sockaddr *)&addr, &len) < 0) {
    mrb_sys_fail(mrb, what);
  }
  if (!inet_ntop(AF_INET, &addr.sin_addr, host, sizeof(host))) {
    mrb_sys_fail(mrb, "inet_ntop");
  }
  mrb_value pair = mrb_ary_new_capa(mrb, 2);
  mrb_ary_push(mrb, pair, mrb_str_new_cstr(mrb, host));
  mrb_ary_push(mrb, pair, mrb_int_value(mrb, ntohs(addr.sin_port)));
  return pair;
}

/* BasicSocket.__peername(fd) -> [host, port] of the peer */
static mrb_value
socket_io_s_peername(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd;
  mrb_get_args(mrb, "i", &fd);
  return addr_pair(mrb, (int)fd, getpeername, "getpeername");
}

/* BasicSocket.__sockname(fd) -> [host, port] of this end */
static mrb_value
socket_io_s_sockname(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd;
  mrb_get_args(mrb, "i", &fd);
  return addr_pair(mrb, (int)fd, getsockname, "getsockname");
}

/* BasicSocket.__shutdown(fd, how) -> 0; the Errno of shutdown(2) otherwise */
static mrb_value
socket_io_s_shutdown(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd, how;
  mrb_get_args(mrb, "ii", &fd, &how);
  if (shutdown((int)fd, (int)how) < 0) {
    mrb_sys_fail(mrb, "shutdown");
  }
  return mrb_int_value(mrb, 0);
}

/* n as a C int; RangeError when it does not fit */
static int
to_c_int(mrb_state *mrb, mrb_int n)
{
  int i = (int)n;
  if ((mrb_int)i != n) {
    mrb_raisef(mrb, E_RANGE_ERROR, "integer %i too big to convert to 'int'", n);
  }
  return i;
}

/* BasicSocket.__setsockopt(fd, level, optname, optval) -> 0; optval is an
 * Integer, true, false, or a String of the bytes of the value */
static mrb_value
socket_io_s_setsockopt(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd, level, optname;
  mrb_value optval;
  const void *value;
  socklen_t len;
  int n;

  mrb_get_args(mrb, "iiio", &fd, &level, &optname, &optval);
  if (mrb_string_p(optval)) {
    value = RSTRING_PTR(optval);
    len = (socklen_t)RSTRING_LEN(optval);
  }
  else {
    if (mrb_true_p(optval)) n = 1;
    else if (mrb_false_p(optval)) n = 0;
    else if (mrb_integer_p(optval)) n = to_c_int(mrb, mrb_integer(optval));
    else mrb_raise(mrb, E_TYPE_ERROR, "optval must be an Integer, true, false or a String");
    value = &n;
    len = sizeof(n);
  }
  if (setsockopt((int)fd, to_c_int(mrb, level), to_c_int(mrb, optname), value, len) < 0) {
    mrb_sys_fail(mrb, "setsockopt(2)");
  }
  return mrb_int_value(mrb, 0);
}

/* BasicSocket.__getsockopt(fd, level, optname) -> the bytes of the value */
static mrb_value
socket_io_s_getsockopt(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd, level, optname;
  char buf[256];
  socklen_t len = sizeof(buf);

  mrb_get_args(mrb, "iii", &fd, &level, &optname);
#ifdef SO_GET_FILTER
  /* Linux takes len as a count of 8-byte instructions here, not of bytes,
   * so a long filter would not fit buf */
  if (level == SOL_SOCKET && optname == SO_GET_FILTER) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "SO_GET_FILTER is not supported");
  }
#endif
  if (getsockopt((int)fd, to_c_int(mrb, level), to_c_int(mrb, optname), buf, &len) < 0) {
    mrb_sys_fail(mrb, "getsockopt(2)");
  }
  return mrb_str_new(mrb, buf, len);
}

/* BasicSocket.__address_family(fd) -> AF_INET, AF_UNIX, ... */
static mrb_value
socket_io_s_address_family(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd;
  struct sockaddr_storage addr;
  socklen_t len = sizeof(addr);

  mrb_get_args(mrb, "i", &fd);
  memset(&addr, 0, sizeof(addr));
  if (getsockname((int)fd, (struct sockaddr *)&addr, &len) < 0) {
    mrb_sys_fail(mrb, "getsockname(2)");
  }
  return mrb_int_value(mrb, addr.ss_family);
}

/* BasicSocket.__int_bytes(n) -> the bytes of a C int */
static mrb_value
socket_io_s_int_bytes(mrb_state *mrb, mrb_value klass)
{
  mrb_int i;
  mrb_get_args(mrb, "i", &i);
  int n = to_c_int(mrb, i);
  return mrb_str_new(mrb, (const char *)&n, sizeof(n));
}

/* BasicSocket.__bytes_int(bytes) -> the C int they are */
static mrb_value
socket_io_s_bytes_int(mrb_state *mrb, mrb_value klass)
{
  const char *p;
  mrb_int len;
  int n;
  mrb_get_args(mrb, "s", &p, &len);
  if (len != (mrb_int)sizeof(n)) {
    mrb_raisef(mrb, E_TYPE_ERROR, "size differ.  expected as sizeof(int)=%i but %i", (mrb_int)sizeof(n), len);
  }
  memcpy(&n, p, sizeof(n));
  return mrb_int_value(mrb, n);
}

/* The levels and options of setsockopt that this platform has, and the
 * flags of getaddrinfo */
static void
sockopt_constants_init(mrb_state *mrb)
{
  struct RClass *constants =
    mrb_module_get_under_id(mrb, mrb_class_get_id(mrb, MRB_SYM(Socket)), MRB_SYM(Constants));
  /* #name: these are macros (see mrb_init_socket_constants) */
#define SOCKOPT_CONST(name) \
  mrb_define_const(mrb, constants, #name, mrb_int_value(mrb, name))
  SOCKOPT_CONST(SOL_SOCKET);
  SOCKOPT_CONST(SO_REUSEADDR);
#ifdef SO_REUSEPORT
  SOCKOPT_CONST(SO_REUSEPORT);
#endif
  SOCKOPT_CONST(SO_KEEPALIVE);
  SOCKOPT_CONST(SO_BROADCAST);
  SOCKOPT_CONST(SO_LINGER);
  SOCKOPT_CONST(SO_RCVBUF);
  SOCKOPT_CONST(SO_SNDBUF);
  SOCKOPT_CONST(SO_RCVTIMEO);
  SOCKOPT_CONST(SO_SNDTIMEO);
  SOCKOPT_CONST(SO_TYPE);
  SOCKOPT_CONST(SO_ERROR);
  SOCKOPT_CONST(TCP_NODELAY);
#ifdef TCP_KEEPIDLE
  SOCKOPT_CONST(TCP_KEEPIDLE);
#endif
#ifdef TCP_KEEPINTVL
  SOCKOPT_CONST(TCP_KEEPINTVL);
#endif
#ifdef TCP_KEEPCNT
  SOCKOPT_CONST(TCP_KEEPCNT);
#endif
#ifdef IP_TOS
  SOCKOPT_CONST(IP_TOS);
#endif
#ifdef IP_TTL
  SOCKOPT_CONST(IP_TTL);
#endif
#ifdef IP_MULTICAST_IF
  SOCKOPT_CONST(IP_MULTICAST_IF);
#endif
#ifdef IP_MULTICAST_TTL
  SOCKOPT_CONST(IP_MULTICAST_TTL);
#endif
#ifdef IP_MULTICAST_LOOP
  SOCKOPT_CONST(IP_MULTICAST_LOOP);
#endif
#ifdef IP_ADD_MEMBERSHIP
  SOCKOPT_CONST(IP_ADD_MEMBERSHIP);
#endif
#ifdef IP_DROP_MEMBERSHIP
  SOCKOPT_CONST(IP_DROP_MEMBERSHIP);
#endif
  /* the flags of getaddrinfo */
  SOCKOPT_CONST(AI_PASSIVE);
  SOCKOPT_CONST(AI_CANONNAME);
  SOCKOPT_CONST(AI_NUMERICHOST);
  SOCKOPT_CONST(AI_NUMERICSERV);
#undef SOCKOPT_CONST
}

/* Socket.gethostname -> the host's name, as gethostname(2) has it */
static mrb_value
socket_io_s_gethostname(mrb_state *mrb, mrb_value klass)
{
  char name[256];
  if (gethostname(name, sizeof(name)) < 0) {
    mrb_sys_fail(mrb, "gethostname");
  }
  name[sizeof(name) - 1] = '\0';
  return mrb_str_new_cstr(mrb, name);
}

typedef struct {
  struct addrinfo *res;
  bool reverse;
} addrinfo_list;

static mrb_value
addrinfo_entries(mrb_state *mrb, void *p)
{
  const addrinfo_list *found = (const addrinfo_list *)p;
  mrb_value list = mrb_ary_new(mrb);
  int ai = mrb_gc_arena_save(mrb);
  for (struct addrinfo *r = found->res; r; r = r->ai_next) {
    char address[NI_MAXHOST], name[NI_MAXHOST];
    const char *host = address;
    in_port_t port;
    if (r->ai_family == AF_INET) {
      port = ((struct sockaddr_in *)r->ai_addr)->sin_port;
    } else if (r->ai_family == AF_INET6) {
      port = ((struct sockaddr_in6 *)r->ai_addr)->sin6_port;
    } else {
      continue;
    }
    if (getnameinfo(r->ai_addr, r->ai_addrlen, address, sizeof(address), NULL, 0, NI_NUMERICHOST) != 0) continue;
    if (r->ai_canonname) {
      host = r->ai_canonname;
    } else if (found->reverse &&
               getnameinfo(r->ai_addr, r->ai_addrlen, name, sizeof(name), NULL, 0, 0) == 0) {
      host = name;
    }
    mrb_value entry[] = {
      mrb_str_new_cstr(mrb, r->ai_family == AF_INET ? "AF_INET" : "AF_INET6"),
      mrb_int_value(mrb, ntohs(port)),
      mrb_str_new_cstr(mrb, host),
      mrb_str_new_cstr(mrb, address),
      mrb_int_value(mrb, r->ai_family),
      mrb_int_value(mrb, r->ai_socktype),
      mrb_int_value(mrb, r->ai_protocol),
    };
    mrb_ary_push(mrb, list, mrb_ary_new_from_values(mrb, 7, entry));
    mrb_gc_arena_restore(mrb, ai);
  }
  return list;
}

/* Socket.__getaddrinfo(host, service, family, socktype, protocol, flags,
 * reverse) -> an Array for each address found: the family's name, port,
 * host, address, family, socktype and protocol. The host is the canonical
 * name when the flags ask for it, the name of the address with reverse,
 * and else the address. */
static mrb_value
socket_io_s_getaddrinfo(mrb_state *mrb, mrb_value klass)
{
  const char *host, *service;
  mrb_int family, socktype, protocol, flags;
  mrb_bool reverse, error = FALSE;
  struct addrinfo hints;
  addrinfo_list found = { NULL, false };

  mrb_get_args(mrb, "z!z!iiiib", &host, &service, &family, &socktype, &protocol, &flags, &reverse);
  memset(&hints, 0, sizeof(hints));
  hints.ai_family = to_c_int(mrb, family);
  hints.ai_socktype = to_c_int(mrb, socktype);
  hints.ai_protocol = to_c_int(mrb, protocol);
  hints.ai_flags = to_c_int(mrb, flags);
  int err = getaddrinfo(host, service, &hints, &found.res);
  if (err != 0) {
    mrb_raisef(mrb, E_SOCKET_ERROR, "getaddrinfo(\"%s\"): %s", host ? host : "", gai_strerror(err));
  }
  found.reverse = reverse;
  /* the list is freed when an allocation raises, too */
  mrb_value list = mrb_protect_error(mrb, addrinfo_entries, &found, &error);
  freeaddrinfo(found.res);
  if (error) mrb_exc_raise(mrb, list);
  return list;
}

/* BasicSocket.__ready?(fd): bytes are waiting to be read */
static mrb_value
socket_io_s_ready_p(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd;
  picorb_socket_t sock;

  mrb_get_args(mrb, "i", &fd);
  memset(&sock, 0, sizeof(sock));
  sock.fd = (int)fd;
  sock.socktype = SOCK_STREAM;
  return mrb_bool_value(Socket_ready(mrb, &sock));
}

/* A UDP socket struct around a descriptor, for the port's functions */
static void
udp_sock(picorb_socket_t *sock, mrb_int fd, bool connected)
{
  memset(sock, 0, sizeof(*sock));
  sock->fd = (int)fd;
  sock->family = AF_INET;
  sock->socktype = SOCK_DGRAM;
  sock->protocol = IPPROTO_UDP;
  sock->connected = connected;
}

/* UDPSocket.__socket -> fd of a new, non-blocking UDP socket */
static mrb_value
socket_io_s_udp_socket(mrb_state *mrb, mrb_value klass)
{
  picorb_socket_t sock;
  if (!UDPSocket_create(mrb, &sock)) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "failed to create UDP socket");
  }
  return mrb_int_value(mrb, sock.fd);
}

/* UDPSocket.__bind(fd, host, port); host nil, "" or "0.0.0.0" is every interface */
static mrb_value
socket_io_s_udp_bind(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd, port;
  mrb_value host_arg;
  picorb_socket_t sock;

  mrb_get_args(mrb, "ioi", &fd, &host_arg, &port);
  check_port(mrb, port);
  const char *host = mrb_nil_p(host_arg) ? NULL : RSTRING_CSTR(mrb, mrb_ensure_string_type(mrb, host_arg));
  udp_sock(&sock, fd, false);
  if (!UDPSocket_bind(mrb, &sock, host, (int)port)) {
    mrb_raisef(mrb, E_SOCKET_ERROR, "%s", sock.errmsg[0] ? sock.errmsg : "failed to bind");
  }
  return mrb_nil_value();
}

/* UDPSocket.__connect(fd, host, port): the default destination */
static mrb_value
socket_io_s_udp_connect(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd, port;
  const char *host;
  picorb_socket_t sock;

  mrb_get_args(mrb, "izi", &fd, &host, &port);
  check_port(mrb, port);
  udp_sock(&sock, fd, false);
  if (!UDPSocket_connect(mrb, &sock, host, (int)port)) {
    mrb_raisef(mrb, E_SOCKET_ERROR, "%s", sock.errmsg[0] ? sock.errmsg : "failed to connect");
  }
  return mrb_nil_value();
}

/* UDPSocket.__send(fd, data, flags, host, port) -> bytes sent; host nil
 * sends to the connected destination */
static mrb_value
socket_io_s_udp_send(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd, flags, port;
  mrb_value data, host_arg;
  picorb_socket_t sock;
  ssize_t sent;

  mrb_get_args(mrb, "iSioi", &fd, &data, &flags, &host_arg, &port);
  (void)flags;
  if (mrb_nil_p(host_arg)) {
    udp_sock(&sock, fd, true);
    sent = UDPSocket_send(mrb, &sock, RSTRING_PTR(data), RSTRING_LEN(data));
  }
  else {
    check_port(mrb, port);
    udp_sock(&sock, fd, false);
    sent = UDPSocket_sendto(mrb, &sock, RSTRING_PTR(data), RSTRING_LEN(data),
                            RSTRING_CSTR(mrb, mrb_ensure_string_type(mrb, host_arg)), (int)port);
  }
  if (sent < 0) {
    mrb_raisef(mrb, E_SOCKET_ERROR, "%s", sock.errmsg[0] ? sock.errmsg : "send failed");
  }
  return mrb_int_value(mrb, sent);
}

/* UDPSocket.__recvfrom(fd, maxlen, flags) -> [data, ["AF_INET", port, host, host]],
 * nil when no datagram is waiting */
static mrb_value
socket_io_s_udp_recvfrom(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd, maxlen, flags;
  picorb_socket_t sock;
  char host[INET_ADDRSTRLEN];
  int port = 0;

  mrb_get_args(mrb, "iii", &fd, &maxlen, &flags);
  (void)flags;
  if (maxlen <= 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "maxlen must be positive");
  }
  udp_sock(&sock, fd, false);
  mrb_value data = mrb_str_new(mrb, NULL, maxlen);
  ssize_t received = UDPSocket_recvfrom(mrb, &sock, RSTRING_PTR(data), (size_t)maxlen,
                                        host, sizeof(host), &port);
  if (received < 0) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "recvfrom failed");
  }
  if (received == 0) {
    return mrb_nil_value();
  }
  mrb_str_resize(mrb, data, received);
  mrb_value host_str = mrb_str_new_cstr(mrb, host);
  mrb_value addr = mrb_ary_new_capa(mrb, 4);
  mrb_ary_push(mrb, addr, mrb_str_new_lit(mrb, "AF_INET"));
  mrb_ary_push(mrb, addr, mrb_int_value(mrb, port));
  mrb_ary_push(mrb, addr, host_str);
  mrb_ary_push(mrb, addr, host_str);
  mrb_value result = mrb_ary_new_capa(mrb, 2);
  mrb_ary_push(mrb, result, data);
  mrb_ary_push(mrb, result, addr);
  return result;
}

/*
 * What mruby-io lacks of CRuby's IO, defined on IO here while it does:
 * each only when IO has no method of the name, so an mruby-io that gains
 * it keeps its own.
 */

static struct mrb_io *
io_open_fptr(mrb_state *mrb, mrb_value io)
{
  struct mrb_io *fptr = (struct mrb_io*)mrb_data_get_ptr(mrb, io, &mrb_io_type);
  if (fptr == NULL) {
    mrb_raise(mrb, E_IO_ERROR_, "uninitialized stream");
  }
  if (fptr->fd < 0) {
    mrb_raise(mrb, E_IO_ERROR_, "closed stream");
  }
  return fptr;
}

/* The bytes the stream read ahead (gets, read) come before the descriptor's */
static mrb_int
io_take_buffered(struct mrb_io *fptr, char *dst, mrb_int maxlen)
{
  struct mrb_io_buf *buf = fptr->buf;
  if (buf == NULL || buf->len <= 0) {
    return 0;
  }
  mrb_int n = buf->len < maxlen ? buf->len : maxlen;
  memcpy(dst, buf->mem + buf->start, (size_t)n);
  buf->start += (short)n;
  buf->len -= (short)n;
  return n;
}

/* The String the bytes go in: outbuf when given, else a new one */
static mrb_value
io_read_buf(mrb_state *mrb, mrb_value outbuf, mrb_int maxlen)
{
  if (maxlen < 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "negative length given");
  }
  if (mrb_nil_p(outbuf)) {
    return mrb_str_new(mrb, NULL, maxlen);
  }
  return mrb_str_resize(mrb, outbuf, maxlen);
}

/* io.readpartial(maxlen, outbuf = nil): what is there, up to maxlen,
 * waiting for the first byte; EOFError at the end of the stream */
static mrb_value
io_readpartial(mrb_state *mrb, mrb_value io)
{
  mrb_int maxlen;
  mrb_value outbuf = mrb_nil_value();

  mrb_get_args(mrb, "i|S!", &maxlen, &outbuf);
  mrb_value str = io_read_buf(mrb, outbuf, maxlen);
  if (maxlen == 0) {
    return str;
  }
  struct mrb_io *fptr = io_open_fptr(mrb, io);
  char *p = RSTRING_PTR(str);
  mrb_int n = io_take_buffered(fptr, p, maxlen);
  if (n == 0) {
    ssize_t r;
    do {   /* retried when a signal, such as the VM's tick, interrupts the wait */
      r = read(fptr->fd, p, (size_t)maxlen);
    } while (r < 0 && errno == EINTR);
    if (r < 0) {
      mrb_sys_fail(mrb, "readpartial");
    }
    if (r == 0) {
      fptr->eof = 1;
      mrb_raise(mrb, E_EOF_ERROR, "end of file reached");
    }
    n = (mrb_int)r;
  }
  return mrb_str_resize(mrb, str, n);
}

/* A read that does not wait: MSG_DONTWAIT on a socket, O_NONBLOCK around
 * the call on any other descriptor. -1 with EAGAIN when nothing is there. */
static ssize_t
read_without_waiting(int fd, char *buf, size_t len)
{
  ssize_t r = recv(fd, buf, len, MSG_DONTWAIT);
  if (r < 0 && errno == ENOTSOCK) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
      return -1;
    }
    r = read(fd, buf, len);
    int saved_errno = errno;
    fcntl(fd, F_SETFL, flags);
    errno = saved_errno;
  }
  return r;
}

/* A write that does not wait. A socket takes MSG_DONTWAIT, which touches
 * only this call; another descriptor, and every socket on macOS, gets
 * O_NONBLOCK around the call. macOS does not honor MSG_DONTWAIT in send(2)
 * on a stream socket, which waits for room in the send buffer all the
 * same. -1 with EAGAIN when there is no room. */
static ssize_t
write_without_waiting(int fd, const char *buf, size_t len)
{
#ifndef __APPLE__
  ssize_t sent = send(fd, buf, len, MSG_DONTWAIT);
  if (0 <= sent || errno != ENOTSOCK) {
    return sent;
  }
#endif
  int flags = fcntl(fd, F_GETFL, 0);
  if (flags < 0) {
    return -1;
  }
  if (!(flags & O_NONBLOCK) && fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
    return -1;
  }
  ssize_t r = write(fd, buf, len);
  int saved_errno = errno;
  if (!(flags & O_NONBLOCK)) {
    fcntl(fd, F_SETFL, flags);
  }
  errno = saved_errno;
  return r;
}

/* the exception: keyword, true unless given false */
static mrb_bool
exception_kwarg(mrb_value v)
{
  return mrb_undef_p(v) ? TRUE : mrb_test(v);
}

static struct RClass *
io_wait_error(mrb_state *mrb, mrb_sym name)
{
  return mrb_class_get_under_id(mrb, mrb_class_get_id(mrb, MRB_SYM(IO)), name);
}

/* io.read_nonblock(maxlen, outbuf = nil, exception: true): what is there,
 * up to maxlen, without waiting. Nothing: IO::EAGAINWaitReadable, or
 * :wait_readable with exception: false. End of stream: EOFError, or nil. */
static mrb_value
io_read_nonblock(mrb_state *mrb, mrb_value io)
{
  mrb_int maxlen;
  mrb_value outbuf = mrb_nil_value();
  const mrb_sym kw_names[] = { MRB_SYM(exception) };
  mrb_value kw_values[1];
  mrb_kwargs kwargs = { 1, 0, kw_names, kw_values, NULL };

  mrb_get_args(mrb, "i|S!:", &maxlen, &outbuf, &kwargs);
  mrb_bool exception = exception_kwarg(kw_values[0]);
  mrb_value str = io_read_buf(mrb, outbuf, maxlen);
  if (maxlen == 0) {
    return str;
  }
  struct mrb_io *fptr = io_open_fptr(mrb, io);
  char *p = RSTRING_PTR(str);
  mrb_int n = io_take_buffered(fptr, p, maxlen);
  if (n == 0) {
    ssize_t r = read_without_waiting(fptr->fd, p, (size_t)maxlen);
    if (r < 0) {
      if (errno == EAGAIN || errno == EWOULDBLOCK) {
        mrb_str_resize(mrb, str, 0);
        if (!exception) {
          return mrb_symbol_value(MRB_SYM(wait_readable));
        }
        mrb_raise(mrb, io_wait_error(mrb, MRB_SYM(EAGAINWaitReadable)), "Resource temporarily unavailable - read would block");
      }
      mrb_sys_fail(mrb, "read_nonblock");
    }
    if (r == 0) {
      fptr->eof = 1;
      mrb_str_resize(mrb, str, 0);
      if (!exception) {
        return mrb_nil_value();
      }
      mrb_raise(mrb, E_EOF_ERROR, "end of file reached");
    }
    n = (mrb_int)r;
  }
  return mrb_str_resize(mrb, str, n);
}

/* io.write_nonblock(str, exception: true) -> bytes written, without
 * waiting; IO::EAGAINWaitWritable or :wait_writable when none could be */
static mrb_value
io_write_nonblock(mrb_state *mrb, mrb_value io)
{
  mrb_value str;
  const mrb_sym kw_names[] = { MRB_SYM(exception) };
  mrb_value kw_values[1];
  mrb_kwargs kwargs = { 1, 0, kw_names, kw_values, NULL };

  mrb_get_args(mrb, "S:", &str, &kwargs);
  mrb_bool exception = exception_kwarg(kw_values[0]);
  struct mrb_io *fptr = io_open_fptr(mrb, io);
  int fd = fptr->fd2 >= 0 ? fptr->fd2 : fptr->fd;
  ssize_t r = write_without_waiting(fd, RSTRING_PTR(str), (size_t)RSTRING_LEN(str));
  if (r < 0) {
    if (errno == EAGAIN || errno == EWOULDBLOCK) {
      if (!exception) {
        return mrb_symbol_value(MRB_SYM(wait_writable));
      }
      mrb_raise(mrb, io_wait_error(mrb, MRB_SYM(EAGAINWaitWritable)), "Resource temporarily unavailable - write would block");
    }
    mrb_sys_fail(mrb, "write_nonblock");
  }
  return mrb_int_value(mrb, (mrb_int)r);
}

/* io.nonblock? -> whether the descriptor has O_NONBLOCK (CRuby's
 * io/nonblock) */
static mrb_value
io_nonblock_p(mrb_state *mrb, mrb_value io)
{
  struct mrb_io *fptr = io_open_fptr(mrb, io);
  int flags = fcntl(fptr->fd, F_GETFL, 0);
  if (flags < 0) {
    mrb_sys_fail(mrb, "nonblock?");
  }
  return mrb_bool_value((flags & O_NONBLOCK) != 0);
}

static void
io_set_nonblock(mrb_state *mrb, int fd, mrb_bool nonblock)
{
  int flags = fcntl(fd, F_GETFL, 0);
  if (flags < 0) {
    mrb_sys_fail(mrb, "nonblock=");
  }
  int to = nonblock ? (flags | O_NONBLOCK) : (flags & ~O_NONBLOCK);
  if (to != flags && fcntl(fd, F_SETFL, to) < 0) {
    mrb_sys_fail(mrb, "nonblock=");
  }
}

/* io.nonblock = bool: sets or clears O_NONBLOCK, on the write descriptor
 * of a duplex stream too. The reads and writes of mrblib_io and the
 * *_nonblock methods do not depend on it; a read in mruby-io's C on an
 * empty buffer then raises Errno::EAGAIN instead of waiting. */
static mrb_value
io_set_nonblock_m(mrb_state *mrb, mrb_value io)
{
  mrb_bool nonblock;
  mrb_get_args(mrb, "b", &nonblock);
  struct mrb_io *fptr = io_open_fptr(mrb, io);
  io_set_nonblock(mrb, fptr->fd, nonblock);
  if (fptr->fd2 >= 0) {
    io_set_nonblock(mrb, fptr->fd2, nonblock);
  }
  return mrb_bool_value(nonblock);
}

/* io.to_io -> io */
static mrb_value
io_to_io(mrb_state *mrb, mrb_value io)
{
  return io;
}

/*
 * The read buffer of a socket's stream, for the reads of mrblib_io that wait
 * on the socket's task. mruby-io's read, gets and friends wait in read(2)
 * when the buffer runs out, which holds every task, and cannot be made to
 * give up halfway: gets moves the bytes it has to its result before it
 * reads again. So mrblib_io fills the buffer without waiting until the C
 * method can finish from what is there, and waits on the task in between.
 */

/* sock.__rbuf_size -> the bytes the buffer holds */
static mrb_value
socket_rbuf_size(mrb_state *mrb, mrb_value io)
{
  struct mrb_io *fptr = io_open_fptr(mrb, io);
  return mrb_int_value(mrb, fptr->buf ? fptr->buf->len : 0);
}

/* sock.__rbuf_index(sep) -> where sep starts in the buffer, -1 if it is
 * not there */
static mrb_value
socket_rbuf_index(mrb_state *mrb, mrb_value io)
{
  mrb_value sep;
  mrb_get_args(mrb, "S", &sep);
  struct mrb_io *fptr = io_open_fptr(mrb, io);
  struct mrb_io_buf *buf = fptr->buf;
  mrb_int seplen = RSTRING_LEN(sep);
  if (buf == NULL || seplen == 0 || buf->len < seplen) {
    return mrb_int_value(mrb, -1);
  }
  const char *p = buf->mem + buf->start;
  const char *s = RSTRING_PTR(sep);
  mrb_int last = buf->len - seplen;
  for (mrb_int i = 0; i <= last; i++) {
    if (p[i] == s[0] && memcmp(p + i, s, (size_t)seplen) == 0) {
      return mrb_int_value(mrb, i);
    }
  }
  return mrb_int_value(mrb, -1);
}

/* sock.__rbuf_fill -> read into the buffer after what it holds, without
 * waiting: the bytes read (above 0), 0 at the end of the stream, nil when
 * nothing has come yet, false when the buffer has no room (or there is
 * none) */
static mrb_value
socket_rbuf_fill(mrb_state *mrb, mrb_value io)
{
  struct mrb_io *fptr = io_open_fptr(mrb, io);
  struct mrb_io_buf *buf = fptr->buf;
  if (buf == NULL || MRB_IO_BUF_SIZE <= buf->len) {
    return mrb_false_value();
  }
  if (0 < buf->start) {
    memmove(buf->mem, buf->mem + buf->start, (size_t)buf->len);
    buf->start = 0;
  }
  ssize_t r;
  do {   /* retried when a signal, such as the VM's tick, interrupts the call */
    r = read_without_waiting(fptr->fd, buf->mem + buf->len, (size_t)(MRB_IO_BUF_SIZE - buf->len));
  } while (r < 0 && errno == EINTR);
  if (r < 0) {
    if (errno == EAGAIN || errno == EWOULDBLOCK) {
      return mrb_nil_value();
    }
    mrb_sys_fail(mrb, "read");
  }
  buf->len += (short)r;
  /* as mruby-io has it: the end is what the buffer can hand out */
  fptr->eof = (buf->len == 0);
  return mrb_int_value(mrb, (mrb_int)r);
}

/*
 * Waits on a descriptor that hold only the waiting task, for
 * IO#wait_readable and IO#wait_writable (mrblib_io/io_wait.rb). The task puts
 * its descriptor and a Task::Queue in a table and pops the queue. A
 * scheduler service polls the descriptors of the table without waiting
 * each time the scheduler loops (at each task switch, and at each idle
 * tick while every task waits), and pushes to the queue of each one that
 * is ready. So a wait ends at most one tick after the descriptor is
 * ready, and one poll(2) serves every waiting task.
 *
 * The table is a flat Array of (fd, events, queue) triples. It is rooted,
 * so a queue stays alive while it is in the table.
 */

#define SOCKET_WAIT_STRIDE 3

static mrb_value waiters_;          /* nil while no VM has the gem */
static struct pollfd *pollfds_;     /* poll(2)'s array, grown as needed */
static nfds_t pollfds_capa_;

static void
socket_wait_remove_at(mrb_state *mrb, mrb_int i)
{
  mrb_int len = RARRAY_LEN(waiters_);
  mrb_int j = i * SOCKET_WAIT_STRIDE;
  while (j + SOCKET_WAIT_STRIDE < len) {
    mrb_ary_set(mrb, waiters_, j, RARRAY_PTR(waiters_)[j + SOCKET_WAIT_STRIDE]);
    j++;
  }
  mrb_ary_resize(mrb, waiters_, len - SOCKET_WAIT_STRIDE);
}

/* The scheduler service. It does not wait: poll(2) with no timeout. */
static void
socket_wait_poll(mrb_state *mrb, void *ud)
{
  (void)ud;
  if (!mrb_array_p(waiters_)) return;
  nfds_t n = (nfds_t)(RARRAY_LEN(waiters_) / SOCKET_WAIT_STRIDE);
  if (n == 0) return;
  if (pollfds_capa_ < n) {
    /* the libc allocator: no mruby exception can come out of a scheduler
       service; with no memory, the next loop tries again */
    struct pollfd *p = (struct pollfd *)realloc(pollfds_, sizeof(struct pollfd) * n);
    if (p == NULL) return;
    pollfds_ = p;
    pollfds_capa_ = n;
  }
  nfds_t i = 0;
  while (i < n) {
    const mrb_value *w = RARRAY_PTR(waiters_) + i * SOCKET_WAIT_STRIDE;
    pollfds_[i].fd = (int)mrb_integer(w[0]);
    pollfds_[i].events = (short)mrb_integer(w[1]);
    pollfds_[i].revents = 0;
    i++;
  }
  int r;
  do {   /* retried when a signal, such as the VM's tick, interrupts the call */
    r = poll(pollfds_, n, 0);
  } while (r < 0 && errno == EINTR);
  if (r <= 0) return;

  int ai = mrb_gc_arena_save(mrb);
  /* from the end: a removal moves only the entries after it, which this
     loop has seen already. Any revents counts, POLLERR, POLLHUP and
     POLLNVAL too: the task then reads or writes and gets the error. */
  i = n;
  while (0 < i) {
    i--;
    if (pollfds_[i].revents == 0) continue;
    mrb_value queue = RARRAY_PTR(waiters_)[i * SOCKET_WAIT_STRIDE + 2];
    mrb_task_queue_push(mrb, queue, mrb_true_value());
    socket_wait_remove_at(mrb, (mrb_int)i);
  }
  mrb_gc_arena_restore(mrb, ai);
}

/* BasicSocket.__wait_add(fd, writable, queue) -> queue: queue gets true
 * once fd is readable (writable: false) or writable (true) */
static mrb_value
socket_wait_s_add(mrb_state *mrb, mrb_value self)
{
  mrb_int fd;
  mrb_bool writable;
  mrb_value queue;
  mrb_get_args(mrb, "ibo", &fd, &writable, &queue);
  if (fd < 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "negative file descriptor");
  }
  mrb_ary_push(mrb, waiters_, mrb_int_value(mrb, fd));
  mrb_ary_push(mrb, waiters_, mrb_int_value(mrb, writable ? POLLOUT : POLLIN));
  mrb_ary_push(mrb, waiters_, queue);
  return queue;
}

/* BasicSocket.__wait_delete(queue) -> nil: takes the entries of queue out
 * of the table, for a wait that timed out or that an exception ended. The
 * service has taken them out already when it pushed. */
static mrb_value
socket_wait_s_delete(mrb_state *mrb, mrb_value self)
{
  mrb_value queue;
  mrb_get_args(mrb, "o", &queue);
  mrb_int i = RARRAY_LEN(waiters_) / SOCKET_WAIT_STRIDE;
  while (0 < i) {
    i--;
    if (mrb_obj_eq(mrb, RARRAY_PTR(waiters_)[i * SOCKET_WAIT_STRIDE + 2], queue)) {
      socket_wait_remove_at(mrb, i);
    }
  }
  return mrb_nil_value();
}

/* BasicSocket.__wait_parkable? -> whether the caller can pop a Task::Queue:
 * a task with no C function and no synchronous execution between it and
 * the scheduler. The root context cannot. */
static mrb_value
socket_wait_s_parkable_p(mrb_state *mrb, mrb_value self)
{
  if (mrb_task_running(mrb) == NULL || mrb->c == mrb->root_c) {
    return mrb_false_value();
  }
  return mrb_bool_value(mrb->task.scheduler_lock == 0 && !mrb_task_across_c_boundary(mrb));
}

static void
io_fallbacks_init(mrb_state *mrb)
{
  struct RClass *io_class = mrb_class_get_id(mrb, MRB_SYM(IO));

  if (!mrb_const_defined_at(mrb, mrb_obj_value(io_class), MRB_SYM(WaitReadable))) {
    /* IO::WaitReadable and IO::WaitWritable, and the EAGAIN errors that
     * are them, as CRuby names them */
    struct RClass *errno_module = mrb_module_get_id(mrb, MRB_SYM(Errno));
    struct RClass *eagain = mrb_class_get_under_id(mrb, errno_module, MRB_SYM(EAGAIN));
    struct RClass *wait_readable = mrb_define_module_under_id(mrb, io_class, MRB_SYM(WaitReadable));
    struct RClass *wait_writable = mrb_define_module_under_id(mrb, io_class, MRB_SYM(WaitWritable));
    struct RClass *c = mrb_define_class_under_id(mrb, io_class, MRB_SYM(EAGAINWaitReadable), eagain);
    mrb_include_module(mrb, c, wait_readable);
    c = mrb_define_class_under_id(mrb, io_class, MRB_SYM(EAGAINWaitWritable), eagain);
    mrb_include_module(mrb, c, wait_writable);
  }
  if (!mrb_obj_respond_to(mrb, io_class, MRB_SYM(readpartial))) {
    mrb_define_method_id(mrb, io_class, MRB_SYM(readpartial), io_readpartial, MRB_ARGS_ARG(1, 1));
  }
  if (!mrb_obj_respond_to(mrb, io_class, MRB_SYM(read_nonblock))) {
    mrb_define_method_id(mrb, io_class, MRB_SYM(read_nonblock), io_read_nonblock, MRB_ARGS_ARG(1, 1) | MRB_ARGS_KEY(1, 0));
  }
  if (!mrb_obj_respond_to(mrb, io_class, MRB_SYM(write_nonblock))) {
    mrb_define_method_id(mrb, io_class, MRB_SYM(write_nonblock), io_write_nonblock, MRB_ARGS_REQ(1) | MRB_ARGS_KEY(1, 0));
  }
  if (!mrb_obj_respond_to(mrb, io_class, MRB_SYM_Q(nonblock))) {
    mrb_define_method_id(mrb, io_class, MRB_SYM_Q(nonblock), io_nonblock_p, MRB_ARGS_NONE());
    mrb_define_method_id(mrb, io_class, MRB_SYM_E(nonblock), io_set_nonblock_m, MRB_ARGS_REQ(1));
  }
  if (!mrb_obj_respond_to(mrb, io_class, MRB_SYM(to_io))) {
    mrb_define_method_id(mrb, io_class, MRB_SYM(to_io), io_to_io, MRB_ARGS_NONE());
  }
}

/*
 * UNIX domain sockets, the same shape as the TCP helpers above with a
 * path in place of host and port: a descriptor is handed over or looked
 * up, and UNIXSocket and UNIXServer (mrblib_io/) are IO objects over it.
 */

/* Fills addr for path; ArgumentError, with CRuby's words, for a path too
 * long for sun_path */
static socklen_t
unix_sockaddr(mrb_state *mrb, struct sockaddr_un *addr, mrb_value path)
{
  const char *p = RSTRING_CSTR(mrb, path);   /* refuses an embedded NUL */
  mrb_int len = RSTRING_LEN(path);

  memset(addr, 0, sizeof(*addr));
  if ((size_t)len >= sizeof(addr->sun_path)) {
    mrb_raisef(mrb, E_ARGUMENT_ERROR, "too long unix socket path (%ibytes given but %ibytes max)",
               len, (mrb_int)(sizeof(addr->sun_path) - 1));
  }
  addr->sun_family = AF_UNIX;
  memcpy(addr->sun_path, p, (size_t)len);
  return (socklen_t)sizeof(*addr);
}

/* mrb_sys_fail with "<call> for <path>", the errno of the failed call kept */
static void
unix_sys_fail(mrb_state *mrb, const char *call, mrb_value path)
{
  int e = errno;
  mrb_value mesg = mrb_format(mrb, "%s for %v", call, path);
  errno = e;
  mrb_sys_fail(mrb, RSTRING_CSTR(mrb, mesg));
}

/* UNIXSocket.__connect(path) -> fd, connected to the listener at path;
 * Errno::ENOENT and the others of connect(2) otherwise */
static mrb_value
socket_io_s_unix_connect(mrb_state *mrb, mrb_value klass)
{
  mrb_value path;
  struct sockaddr_un addr;
  int fd, rc;

  mrb_get_args(mrb, "S", &path);
  socklen_t len = unix_sockaddr(mrb, &addr, path);
  fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) {
    mrb_sys_fail(mrb, "socket(2)");
  }
  rc = connect(fd, (struct sockaddr *)&addr, len);
  /* A signal without SA_RESTART can interrupt a connect that waits for
   * room in the listener's backlog (Linux). The socket then stays
   * unconnected, so connect again. EISCONN means that an earlier call
   * completed the connection. BSD and macOS do not block here: they
   * refuse at once when the backlog is full. */
  while (rc < 0 && errno == EINTR) {
    rc = connect(fd, (struct sockaddr *)&addr, len);
    if (rc < 0 && errno == EISCONN) {
      rc = 0;
    }
  }
  if (rc < 0) {
    int e = errno;
    close(fd);
    errno = e;
    unix_sys_fail(mrb, "connect(2)", path);
  }
  return mrb_int_value(mrb, fd);
}

/* UNIXServer.__listen(path, backlog) -> fd, listening at path;
 * Errno::EADDRINUSE and the others of bind(2) otherwise */
static mrb_value
socket_io_s_unix_listen(mrb_state *mrb, mrb_value klass)
{
  mrb_value path;
  mrb_int backlog;
  struct sockaddr_un addr;
  int fd;

  mrb_get_args(mrb, "Si", &path, &backlog);
  if (backlog <= 0) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "backlog must be positive");
  }
  socklen_t len = unix_sockaddr(mrb, &addr, path);
  fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) {
    mrb_sys_fail(mrb, "socket(2)");
  }
  if (bind(fd, (struct sockaddr *)&addr, len) < 0) {
    int e = errno;
    close(fd);
    errno = e;
    unix_sys_fail(mrb, "bind(2)", path);
  }
  if (listen(fd, (int)backlog) < 0) {
    int e = errno;
    close(fd);
    errno = e;
    mrb_sys_fail(mrb, "listen(2)");
  }
  return mrb_int_value(mrb, fd);
}

/* UNIXServer.__accept(fd) -> fd of a pending connection, nil when there is
 * none; the listening descriptor is non-blocking for the call only, and
 * the accepted one blocks, as TCPServer_accept_nonblock arranges */
static mrb_value
socket_io_s_unix_accept(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd;
  int flags, client, e, cflags;

  mrb_get_args(mrb, "i", &fd);
  flags = fcntl((int)fd, F_GETFL, 0);
  if (flags < 0) {
    mrb_sys_fail(mrb, "fcntl(2)");
  }
  fcntl((int)fd, F_SETFL, flags | O_NONBLOCK);
  client = accept((int)fd, NULL, NULL);
  e = errno;
  fcntl((int)fd, F_SETFL, flags);
  if (client < 0) {
    /* Nothing to accept: no pending connection, an interrupted call, or
     * one whose client closed before it was accepted (ECONNABORTED, or
     * EPROTO on some systems), which is no error of the listener's */
    if (e == EAGAIN || e == EWOULDBLOCK || e == EINTR || e == ECONNABORTED
#ifdef EPROTO
        || e == EPROTO
#endif
        ) {
      return mrb_nil_value();
    }
    errno = e;
    mrb_sys_fail(mrb, "accept(2)");
  }
  cflags = fcntl(client, F_GETFL, 0);
  if (0 <= cflags && (cflags & O_NONBLOCK)) {
    fcntl(client, F_SETFL, cflags & ~O_NONBLOCK);
  }
  return mrb_int_value(mrb, client);
}

/* UNIXSocket.__socketpair(type) -> [fd, fd], two connected sockets */
static mrb_value
socket_io_s_unix_socketpair(mrb_state *mrb, mrb_value klass)
{
  mrb_int type;
  int fds[2];

  mrb_get_args(mrb, "i", &type);
  if (socketpair(AF_UNIX, (int)type, 0, fds) < 0) {
    mrb_sys_fail(mrb, "socketpair(2)");
  }
  mrb_value pair = mrb_ary_new_capa(mrb, 2);
  mrb_ary_push(mrb, pair, mrb_int_value(mrb, fds[0]));
  mrb_ary_push(mrb, pair, mrb_int_value(mrb, fds[1]));
  return pair;
}

/* The path of one end of a UNIX socket, "" for an end with none (a
 * connected client, or either end of a pair) */
static mrb_value
unix_path_of(mrb_state *mrb, int fd,
             int (*name)(int, struct sockaddr *, socklen_t *), const char *what)
{
  struct sockaddr_un addr;
  socklen_t len = sizeof(addr);

  memset(&addr, 0, sizeof(addr));
  if (name(fd, (struct sockaddr *)&addr, &len) < 0) {
    mrb_sys_fail(mrb, what);
  }
  if (len <= (socklen_t)offsetof(struct sockaddr_un, sun_path) || addr.sun_path[0] == '\0') {
    return mrb_str_new_lit(mrb, "");
  }
  /* A peer bound from C or CRuby can fill sun_path to the last byte, and
   * then the kernel adds no NUL: read no further than the address goes
   * (and no further than the buffer, should the kernel report more) */
  size_t room = (size_t)len - offsetof(struct sockaddr_un, sun_path);
  if (sizeof(addr.sun_path) < room) {
    room = sizeof(addr.sun_path);
  }
  return mrb_str_new(mrb, addr.sun_path, (mrb_int)strnlen(addr.sun_path, room));
}

/* BasicSocket.__unix_sockname(fd) -> this end's path */
static mrb_value
socket_io_s_unix_sockname(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd;
  mrb_get_args(mrb, "i", &fd);
  return unix_path_of(mrb, (int)fd, getsockname, "getsockname");
}

/* BasicSocket.__unix_peername(fd) -> the peer's path */
static mrb_value
socket_io_s_unix_peername(mrb_state *mrb, mrb_value klass)
{
  mrb_int fd;
  mrb_get_args(mrb, "i", &fd);
  return unix_path_of(mrb, (int)fd, getpeername, "getpeername");
}

void
socket_io_init(mrb_state *mrb, struct RClass *basic_socket_class)
{
  struct RClass *tcp_socket_class, *tcp_server_class, *udp_socket_class;

  io_fallbacks_init(mrb);
  sockopt_constants_init(mrb);

  mrb_define_class_method_id(mrb, mrb_class_get_id(mrb, MRB_SYM(Socket)), MRB_SYM(gethostname), socket_io_s_gethostname, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, mrb_class_get_id(mrb, MRB_SYM(Socket)), MRB_SYM(__getaddrinfo), socket_io_s_getaddrinfo, MRB_ARGS_REQ(7));

  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__peername), socket_io_s_peername, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__sockname), socket_io_s_sockname, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM_Q(__ready), socket_io_s_ready_p, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__shutdown), socket_io_s_shutdown, MRB_ARGS_REQ(2));
  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__setsockopt), socket_io_s_setsockopt, MRB_ARGS_REQ(4));
  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__getsockopt), socket_io_s_getsockopt, MRB_ARGS_REQ(3));
  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__int_bytes), socket_io_s_int_bytes, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__address_family), socket_io_s_address_family, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__bytes_int), socket_io_s_bytes_int, MRB_ARGS_REQ(1));
  mrb_define_private_method_id(mrb, basic_socket_class, MRB_SYM(__rbuf_size), socket_rbuf_size, MRB_ARGS_NONE());
  mrb_define_private_method_id(mrb, basic_socket_class, MRB_SYM(__rbuf_index), socket_rbuf_index, MRB_ARGS_REQ(1));
  mrb_define_private_method_id(mrb, basic_socket_class, MRB_SYM(__rbuf_fill), socket_rbuf_fill, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__wait_add), socket_wait_s_add, MRB_ARGS_REQ(3));
  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__wait_delete), socket_wait_s_delete, MRB_ARGS_REQ(1));
  mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM_Q(__wait_parkable), socket_wait_s_parkable_p, MRB_ARGS_NONE());
  waiters_ = mrb_ary_new(mrb);
  mrb_gc_register(mrb, waiters_);
  picorb_scheduler_service_add(mrb, socket_wait_poll, NULL);

  /* no instance type of their own: IO's (MRB_TT_CDATA) is inherited */
  tcp_socket_class = mrb_define_class_id(mrb, MRB_SYM(TCPSocket), basic_socket_class);
  mrb_define_class_method_id(mrb, tcp_socket_class, MRB_SYM(__connect), socket_io_s_connect, MRB_ARGS_REQ(4));

  tcp_server_class = mrb_define_class_id(mrb, MRB_SYM(TCPServer), basic_socket_class);
  mrb_define_class_method_id(mrb, tcp_server_class, MRB_SYM(__listen), socket_io_s_listen, MRB_ARGS_REQ(3));
  mrb_define_class_method_id(mrb, tcp_server_class, MRB_SYM(__accept), socket_io_s_accept, MRB_ARGS_REQ(1));

  udp_socket_class = mrb_define_class_id(mrb, MRB_SYM(UDPSocket), basic_socket_class);
  mrb_define_class_method_id(mrb, udp_socket_class, MRB_SYM(__socket), socket_io_s_udp_socket, MRB_ARGS_NONE());
  mrb_define_class_method_id(mrb, udp_socket_class, MRB_SYM(__bind), socket_io_s_udp_bind, MRB_ARGS_REQ(3));
  mrb_define_class_method_id(mrb, udp_socket_class, MRB_SYM(__connect), socket_io_s_udp_connect, MRB_ARGS_REQ(3));
  mrb_define_class_method_id(mrb, udp_socket_class, MRB_SYM(__send), socket_io_s_udp_send, MRB_ARGS_REQ(5));
  mrb_define_class_method_id(mrb, udp_socket_class, MRB_SYM(__recvfrom), socket_io_s_udp_recvfrom, MRB_ARGS_REQ(3));

struct RClass *unix_socket_class = mrb_define_class_id(mrb, MRB_SYM(UNIXSocket), basic_socket_class);
mrb_define_class_method_id(mrb, unix_socket_class, MRB_SYM(__connect), socket_io_s_unix_connect, MRB_ARGS_REQ(1));
mrb_define_class_method_id(mrb, unix_socket_class, MRB_SYM(__socketpair), socket_io_s_unix_socketpair, MRB_ARGS_REQ(1));
struct RClass *unix_server_class = mrb_define_class_id(mrb, MRB_SYM(UNIXServer), unix_socket_class);
mrb_define_class_method_id(mrb, unix_server_class, MRB_SYM(__listen), socket_io_s_unix_listen, MRB_ARGS_REQ(2));
mrb_define_class_method_id(mrb, unix_server_class, MRB_SYM(__accept), socket_io_s_unix_accept, MRB_ARGS_REQ(1));
mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__unix_sockname), socket_io_s_unix_sockname, MRB_ARGS_REQ(1));
mrb_define_class_method_id(mrb, basic_socket_class, MRB_SYM(__unix_peername), socket_io_s_unix_peername, MRB_ARGS_REQ(1));
}

void
socket_io_final(mrb_state *mrb)
{
  picorb_scheduler_service_remove(mrb, socket_wait_poll, NULL);
  if (mrb_array_p(waiters_)) {
    mrb_gc_unregister(mrb, waiters_);
  }
  waiters_ = mrb_nil_value();
  free(pollfds_);
  pollfds_ = NULL;
  pollfds_capa_ = 0;
}
