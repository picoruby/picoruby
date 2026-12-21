#include "../../include/socket.h"
#include "mruby/presym.h"
#include "mruby/class.h"
#include "mruby/data.h"
#include "mruby/variable.h"
#ifdef PICO_CYW43_ARCH_POLL
#include "picoruby/nocopy.h"
#include "task.h"
#endif

/* Socket type constants (matching socket.h) */
#if defined(PICORB_PLATFORM_POSIX)
#include <sys/socket.h>
#include <netinet/in.h>
#else
#define SOCK_STREAM 1
#define SOCK_DGRAM  2
#endif

/* Socket::Constants: the platform's values on POSIX, lwIP's elsewhere
 * (lwIP's sockets.h is compiled out when LWIP_SOCKET is 0) */
#ifndef AF_UNSPEC
#define AF_UNSPEC   0
#endif
#ifndef AF_INET
#define AF_INET     2
#endif
#ifndef AF_INET6
#define AF_INET6    10
#endif
#ifndef PF_UNSPEC
#define PF_UNSPEC   AF_UNSPEC
#endif
#ifndef PF_INET
#define PF_INET     AF_INET
#endif
#ifndef PF_INET6
#define PF_INET6    AF_INET6
#endif
#ifndef SOCK_RAW
#define SOCK_RAW    3
#endif
#ifndef IPPROTO_IP
#define IPPROTO_IP  0
#endif
#ifndef IPPROTO_TCP
#define IPPROTO_TCP 6
#endif
#ifndef IPPROTO_UDP
#define IPPROTO_UDP 17
#endif
#ifndef SHUT_RD
#define SHUT_RD     0
#endif
#ifndef SHUT_WR
#define SHUT_WR     1
#endif
#ifndef SHUT_RDWR
#define SHUT_RDWR   2
#endif

const struct mrb_data_type mrb_socket_type = {
  "Socket", mrb_socket_free,
};

#ifdef PICO_CYW43_ARCH_POLL
void
picorb_task_queue_notify(mrb_state *mrb, void *queue_ptr, bool *pending)
{
  if (!queue_ptr || !pending || *pending) return;
  mrb_value queue = *(mrb_value *)queue_ptr;
  if (mrb_task_queue_push(mrb, queue, mrb_true_value()) == MRB_TASK_QUEUE_PUSH_OK) {
    *pending = true;
  }
}

bool
picorb_task_queue_attach(mrb_state *mrb, void *self_ptr, void **queue_ptr)
{
  mrb_value *self = (mrb_value *)self_ptr;
  struct RClass *task_class = mrb_class_get_id(mrb, MRB_SYM(Task));
  struct RClass *queue_class = mrb_class_get_under_id(mrb, task_class, MRB_SYM(Queue));
  mrb_value queue = mrb_obj_new(mrb, queue_class, 0, NULL);

  mrb_iv_set(mrb, *self, MRB_IVSYM(event_queue), queue);
  *queue_ptr = mrb_malloc(mrb, sizeof(mrb_value));
  if (!*queue_ptr) return false;
  *(mrb_value *)*queue_ptr = queue;
  return true;
}

bool
picorb_socket_attach_event_queue(mrb_state *mrb, void *self_ptr,
                                 picorb_socket_t *sock)
{
  if (!picorb_task_queue_attach(mrb, self_ptr, &sock->event_queue)) return false;
  sock->vm = mrb;
  return true;
}

void
picorb_socket_notify_readable(picorb_socket_t *sock)
{
  if (!sock) return;
  picorb_task_queue_notify((mrb_state *)sock->vm, sock->event_queue,
                           &sock->event_pending);
}
#endif

#ifdef PICO_CYW43_ARCH_POLL
typedef struct {
  mrb_state *mrb;
  mrb_value queue;
  void *request;
} mrb_dns_resolver;

static void
mrb_dns_resolver_notify(void *arg)
{
  mrb_dns_resolver *resolver = (mrb_dns_resolver *)arg;
  if (!resolver) return;
  mrb_task_queue_push(resolver->mrb, resolver->queue, mrb_true_value());
}

static void
mrb_dns_resolver_free(mrb_state *mrb, void *ptr)
{
  mrb_dns_resolver *resolver = (mrb_dns_resolver *)ptr;
  if (!resolver) return;
  if (resolver->request) Net_dns_abandon(resolver->request);
  mrb_free(mrb, resolver);
}

static const struct mrb_data_type mrb_dns_resolver_type = {
  "Socket::DNSResolver", mrb_dns_resolver_free,
};

static mrb_value
mrb_dns_resolver_initialize(mrb_state *mrb, mrb_value self)
{
  const char *name;
  mrb_get_args(mrb, "z", &name);

  struct RClass *task_class = mrb_class_get_id(mrb, MRB_SYM(Task));
  struct RClass *queue_class = mrb_class_get_under_id(mrb, task_class, MRB_SYM(Queue));
  mrb_value queue = mrb_obj_new(mrb, queue_class, 0, NULL);

  mrb_dns_resolver *resolver = (mrb_dns_resolver *)mrb_malloc(mrb, sizeof(*resolver));
  resolver->mrb = mrb;
  resolver->queue = queue;
  resolver->request = Net_dns_start(name, mrb_dns_resolver_notify, resolver);
  if (!resolver->request) {
    mrb_free(mrb, resolver);
    mrb_raise(mrb, E_RUNTIME_ERROR, Net_get_last_error());
  }

  mrb_data_init(self, resolver, &mrb_dns_resolver_type);
  mrb_iv_set(mrb, self, MRB_IVSYM(event_queue), queue);
  return self;
}

static mrb_value
mrb_dns_resolver_status(mrb_state *mrb, mrb_value self)
{
  mrb_dns_resolver *resolver = (mrb_dns_resolver *)
    mrb_data_get_ptr(mrb, self, &mrb_dns_resolver_type);
  return mrb_int_value(mrb, Net_dns_status(resolver->request));
}

static mrb_value
mrb_dns_resolver_address(mrb_state *mrb, mrb_value self)
{
  mrb_dns_resolver *resolver = (mrb_dns_resolver *)
    mrb_data_get_ptr(mrb, self, &mrb_dns_resolver_type);
  char address[40];

  if (Net_dns_get_address(resolver->request, address, sizeof(address)) != 0) {
    return mrb_nil_value();
  }
  return mrb_str_new_cstr(mrb, address);
}

static mrb_value
mrb_dns_resolver_release(mrb_state *mrb, mrb_value self)
{
  mrb_dns_resolver *resolver = (mrb_dns_resolver *)
    mrb_data_get_ptr(mrb, self, &mrb_dns_resolver_type);
  if (resolver->request) {
    Net_dns_release(resolver->request);
    resolver->request = NULL;
  }
  return mrb_nil_value();
}

static mrb_value
mrb_dns_resolver_abandon(mrb_state *mrb, mrb_value self)
{
  mrb_dns_resolver *resolver = (mrb_dns_resolver *)
    mrb_data_get_ptr(mrb, self, &mrb_dns_resolver_type);
  if (resolver->request) {
    Net_dns_abandon(resolver->request);
    resolver->request = NULL;
  }
  return mrb_nil_value();
}

static void
mrb_init_dns_resolver(mrb_state *mrb)
{
  struct RClass *resolver = mrb_define_class_id(
    mrb, MRB_SYM(SocketDNSResolver), mrb->object_class);
  MRB_SET_INSTANCE_TT(resolver, MRB_TT_DATA);
  /* a copy would share the DNS request */
  picorb_define_nocopy(mrb, resolver);
  mrb_define_method_id(mrb, resolver, MRB_SYM(initialize),
                       mrb_dns_resolver_initialize, MRB_ARGS_REQ(1));
  mrb_define_private_method_id(mrb, resolver, MRB_SYM(__status),
                               mrb_dns_resolver_status, MRB_ARGS_NONE());
  mrb_define_private_method_id(mrb, resolver, MRB_SYM(__address),
                               mrb_dns_resolver_address, MRB_ARGS_NONE());
  mrb_define_private_method_id(mrb, resolver, MRB_SYM(__release),
                               mrb_dns_resolver_release, MRB_ARGS_NONE());
  mrb_define_private_method_id(mrb, resolver, MRB_SYM(__abandon),
                               mrb_dns_resolver_abandon, MRB_ARGS_NONE());
}
#endif

/* Data type for sockets (shared by TCP and UDP) */
void
mrb_socket_free(mrb_state *mrb, void *ptr)
{
  if (ptr) {
    picorb_socket_t *sock = (picorb_socket_t *)ptr;
    /* This runs inside the GC sweep. The close below would notify the
     * Task::Queue held in @event_queue, but that object may already have
     * been swept and the VM must not be re-entered here, so detach the
     * queue first (the close then skips the notification). */
#ifdef PICO_CYW43_ARCH_POLL
    if (sock->event_queue) {
      mrb_free(mrb, sock->event_queue);
      sock->event_queue = NULL;
    }
#endif
    if (!sock->closed) {
      /* Close socket based on socket type */
      if (sock->socktype == SOCK_DGRAM) {
        UDPSocket_close(mrb, sock);
      } else {
        TCPSocket_close(mrb, sock);
      }
    }
    mrb_free(mrb, sock);
  }
}

/* Socket < BasicSocket, with the constants in Socket::Constants and
 * reachable as Socket::AF_INET etc. through inclusion, as in CRuby */
static void
mrb_init_socket_constants(mrb_state *mrb, struct RClass *basic_socket_class)
{
  struct RClass *socket_class = mrb_define_class_id(mrb, MRB_SYM(Socket), basic_socket_class);
  struct RClass *constants = mrb_define_module_under_id(mrb, socket_class, MRB_SYM(Constants));
  /* #name, not MRB_SYM(name): these are macros, and MRB_SYM(AF_UNSPEC)
   * would expand to MRB_SYM(0) */
#define SOCKET_CONST(name) \
  mrb_define_const(mrb, constants, #name, mrb_int_value(mrb, name))
  SOCKET_CONST(AF_UNSPEC);
  SOCKET_CONST(AF_INET);
  SOCKET_CONST(AF_INET6);
  SOCKET_CONST(PF_UNSPEC);
  SOCKET_CONST(PF_INET);
  SOCKET_CONST(PF_INET6);
  SOCKET_CONST(SOCK_STREAM);
  SOCKET_CONST(SOCK_DGRAM);
  SOCKET_CONST(SOCK_RAW);
  SOCKET_CONST(IPPROTO_IP);
  SOCKET_CONST(IPPROTO_TCP);
  SOCKET_CONST(IPPROTO_UDP);
#ifdef AF_UNIX
  /* the UNIX family, where the platform has it (POSIX); UNIXSocket lives
   * in the IO build */
# ifndef PF_UNIX
#  define PF_UNIX AF_UNIX
# endif
  SOCKET_CONST(AF_UNIX);
  SOCKET_CONST(PF_UNIX);
#endif
  SOCKET_CONST(SHUT_RD);
  SOCKET_CONST(SHUT_WR);
  SOCKET_CONST(SHUT_RDWR);
#undef SOCKET_CONST
  mrb_include_module(mrb, socket_class, constants);
}

/* Initialize gem */
void
mrb_picoruby_socket_gem_init(mrb_state *mrb)
{
  struct RClass *basic_socket_class;

#ifdef PICORB_SOCKET_IO
  /* With mruby-io in the build a socket is an IO: BasicSocket under IO,
   * the stream made from the socket's descriptor (socket_io.c) */
  basic_socket_class = mrb_define_class_id(mrb, MRB_SYM(BasicSocket), mrb_class_get_id(mrb, MRB_SYM(IO)));
#else
  basic_socket_class = mrb_define_class_id(mrb, MRB_SYM(BasicSocket), mrb->object_class);
#endif
  mrb_init_socket_constants(mrb, basic_socket_class);

#ifdef PICO_CYW43_ARCH_POLL
  mrb_init_dns_resolver(mrb);
#endif

  /* Initialize each socket type */
#ifdef PICORB_SOCKET_IO
  socket_io_init(mrb, basic_socket_class);
#else
  tcp_socket_init(mrb, basic_socket_class);
  udp_socket_init(mrb, basic_socket_class);
  tcp_server_init(mrb, basic_socket_class);
#endif
  ssl_socket_init(mrb, basic_socket_class);
}

void
mrb_picoruby_socket_gem_final(mrb_state *mrb)
{
#ifdef PICORB_SOCKET_IO
  socket_io_final(mrb);
#else
  (void)mrb;
#endif
}
