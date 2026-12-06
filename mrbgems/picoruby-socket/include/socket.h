#ifndef PICORUBY_SOCKET_H
#define PICORUBY_SOCKET_H

#include <stdint.h>
#include <stdbool.h>
#include <sys/types.h>

/* Platform detection */
#if defined(__linux__) || defined(__APPLE__) || defined(__unix__)
  #define PICORB_PLATFORM_POSIX 1
#endif

#define SOCKET_ERROR_MSG_LEN 128

/* Connection states returned by the socket polling API. */
#define SOCKET_STATE_NONE        0
#define SOCKET_STATE_CONNECTING  1
#define SOCKET_STATE_CONNECTED   2
#define SOCKET_STATE_CLOSING     3
#define SOCKET_STATE_CLOSED      4
#define SOCKET_STATE_ERROR       99

/* Socket structure for POSIX */
#ifdef PICORB_PLATFORM_POSIX
typedef struct {
  int fd;                    /* File descriptor (-1 = invalid) */
  int family;                /* AF_INET, AF_INET6 */
  int socktype;              /* SOCK_STREAM, SOCK_DGRAM */
  int protocol;              /* IPPROTO_TCP, IPPROTO_UDP */
  bool connected;
  bool closed;
  char remote_host[256];
  int remote_port;
  char errmsg[SOCKET_ERROR_MSG_LEN]; /* Last error message from C layer */
} picorb_socket_t;
#endif

/* Socket structure for LwIP (rp2040 and other microcontrollers) */
#ifndef PICORB_PLATFORM_POSIX

/* Forward declarations for LwIP types */
struct altcp_pcb;
struct ip_addr;

typedef struct {
  struct altcp_pcb *pcb;     /* LwIP control block */
  char *recv_buf;            /* Receive buffer */
  size_t recv_len;           /* Current data in buffer */
  size_t recv_capacity;      /* Buffer capacity */
  int state;                 /* Connection state */
  char remote_host[256];     /* Remote hostname */
  int remote_port;           /* Remote port */
  int socktype;              /* SOCK_STREAM or SOCK_DGRAM */
  bool connected;            /* For POSIX compatibility */
  bool closed;               /* For POSIX compatibility */
  /* For UDP recvfrom - store last sender info */
  char last_sender_host[256];
  int last_sender_port;
  char errmsg[SOCKET_ERROR_MSG_LEN]; /* Last error message from C layer */
  void *vm;                   /* Owning VM for callback notification */
  void *event_queue;          /* VM-specific Task::Queue value (RP2040 only) */
  bool event_pending;         /* A readable notification is already queued */
  /* Received LwIP pbuf chain that did not fit into recv_buf yet (RP2040
   * only). The bytes before pending_offset are already in recv_buf. */
  void *pending_pbuf;
  size_t pending_offset;
} picorb_socket_t;

/* Receive-side helpers shared by the RP2040 TCP client and server ports
 * (implemented in ports/rp2040/tcp_socket.c). */
struct pbuf;
/* Take ownership of pbuf: copy what fits into recv_buf, keep the rest in
 * sock->pending_pbuf. Call from the LwIP recv callback. */
void TCPSocket_store_pbuf(picorb_socket_t *sock, struct pbuf *pbuf);
/* Move pending bytes into recv_buf after the application drained it.
 * Call from task context. */
void TCPSocket_drain_pending(picorb_socket_t *sock);

/* LwIP helper functions - implemented in ports/rp2040/ */
#ifndef PICORB_NO_LWIP_HELPERS
extern void lwip_begin(void);
extern void lwip_end(void);
extern void Net_busy_wait_ms(int ms);
/* Note: ip parameter type depends on LwIP configuration (ip_addr_t in implementation) */
extern int Net_get_ip(const char *name, void *ip);
#if !defined(PICORB_PLATFORM_ESP32)
extern const char* Net_get_last_error(void);
extern void Net_set_last_error(const char *format, ...);
typedef void (*picorb_dns_notify_func)(void *arg);
void* Net_dns_start(const char *name, picorb_dns_notify_func notify, void *arg);
int Net_dns_status(void *request);
int Net_dns_get_address(void *request, char *buf, size_t buflen);
void Net_dns_release(void *request);
void Net_dns_abandon(void *request);
#endif
#endif

#endif

/* Portable VM state type for socket API */
#if defined(PICORB_VM_MRUBY) && !defined(picorb_state)
#include "mruby.h"
#define picorb_state mrb_state
#elif defined(PICORB_VM_MRUBYC) && !defined(picorb_state)
#include "mrubyc.h"
#define picorb_state mrbc_vm
#endif

#ifdef PICO_CYW43_ARCH_POLL
void picorb_task_queue_notify(picorb_state *vm, void *queue, bool *pending);
bool picorb_task_queue_attach(picorb_state *vm, void *self, void **queue);
bool picorb_socket_attach_event_queue(picorb_state *vm, void *self, picorb_socket_t *sock);
void picorb_socket_notify_readable(picorb_socket_t *sock);
#endif

/* Special return value from read functions: no data available in non-blocking mode */
#define PICORB_RECV_WOULD_BLOCK (-2)
/* Special return value from blocking read functions: timed out waiting for data */
#define PICORB_RECV_TIMEOUT     (-3)

/* Stack buffer threshold: use stack allocation for small reads to avoid heap overhead */
#define PICORB_SOCKET_STACK_BUF_SIZE 101

/* TCP Socket API */
bool TCPSocket_create(picorb_state *vm, picorb_socket_t *sock);
bool TCPSocket_connect(picorb_state *vm, picorb_socket_t *sock, const char *host, int port);
int TCPSocket_connection_state(picorb_state *vm, picorb_socket_t *sock);
ssize_t TCPSocket_send(picorb_state *vm, picorb_socket_t *sock, const void *data, size_t len);
ssize_t TCPSocket_recv(picorb_state *vm, picorb_socket_t *sock, void *buf, size_t len, bool nonblock);
bool TCPSocket_close(picorb_state *vm, picorb_socket_t *sock);

/* Get socket info */
const char* TCPSocket_remote_host(picorb_state *vm, picorb_socket_t *sock);
int TCPSocket_remote_port(picorb_state *vm, picorb_socket_t *sock);
bool TCPSocket_closed(picorb_state *vm, picorb_socket_t *sock);
bool Socket_ready(picorb_state *vm, picorb_socket_t *sock);

/* UDP Socket API */
bool UDPSocket_create(picorb_state *vm, picorb_socket_t *sock);
bool UDPSocket_bind(picorb_state *vm, picorb_socket_t *sock, const char *host, int port);
bool UDPSocket_connect(picorb_state *vm, picorb_socket_t *sock, const char *host, int port);
ssize_t UDPSocket_send(picorb_state *vm, picorb_socket_t *sock, const void *data, size_t len);
ssize_t UDPSocket_sendto(picorb_state *vm, picorb_socket_t *sock, const void *data, size_t len,
                          const char *host, int port);
ssize_t UDPSocket_recvfrom(picorb_state *vm, picorb_socket_t *sock, void *buf, size_t len,
                            char *host, size_t host_len, int *port);
bool UDPSocket_close(picorb_state *vm, picorb_socket_t *sock);
bool UDPSocket_closed(picorb_state *vm, picorb_socket_t *sock);

/* TCP Server API */
#ifdef PICORB_PLATFORM_POSIX
typedef struct picorb_tcp_server {
  int listen_fd;
  int port;
  int backlog;
  bool listening;
} picorb_tcp_server_t;
#else
typedef struct picorb_tcp_server picorb_tcp_server_t;
#endif

/* host: the address to listen on, NULL or "" for every interface */
picorb_tcp_server_t* TCPServer_create(picorb_state *vm, const char *host, int port, int backlog);
picorb_socket_t* TCPServer_accept_nonblock(picorb_state *vm, picorb_tcp_server_t *server);
bool TCPServer_close(picorb_state *vm, picorb_tcp_server_t *server);
int TCPServer_port(picorb_state *vm, picorb_tcp_server_t *server);
#ifdef PICO_CYW43_ARCH_POLL
void TCPServer_set_event_queue(picorb_tcp_server_t *server, picorb_state *vm, void *queue);
void* TCPServer_event_queue(picorb_tcp_server_t *server);
picorb_state* TCPServer_vm(picorb_tcp_server_t *server);
bool TCPServer_event_pending(picorb_tcp_server_t *server);
void TCPServer_set_event_pending(picorb_tcp_server_t *server, bool pending);
void TCPServer_notify_accepted(picorb_tcp_server_t *server);
#endif
bool TCPServer_listening(picorb_state *vm, picorb_tcp_server_t *server);

/* SSL Context API */
#define SSL_VERIFY_NONE 0
#define SSL_VERIFY_PEER 1

#ifdef PICORB_PLATFORM_POSIX
/* Forward declaration for OpenSSL types */
typedef struct ssl_ctx_st SSL_CTX;

typedef struct picorb_ssl_context {
  SSL_CTX *ctx;
  char *ca_file;
  char *cert_file;
  char *key_file;
  int verify_mode;
} picorb_ssl_context_t;
#else
typedef struct picorb_ssl_context picorb_ssl_context_t;
#endif

picorb_ssl_context_t* SSLContext_create(picorb_state *vm);
bool SSLContext_set_ca_file(picorb_state *vm, picorb_ssl_context_t *ctx, const char *ca_file);
bool SSLContext_set_ca(picorb_state *vm, picorb_ssl_context_t *ctx, const void *addr, size_t size);
bool SSLContext_set_cert_file(picorb_state *vm, picorb_ssl_context_t *ctx, const char *cert_file);
bool SSLContext_set_cert(picorb_state *vm, picorb_ssl_context_t *ctx, const void *addr, size_t size);
bool SSLContext_set_key_file(picorb_state *vm, picorb_ssl_context_t *ctx, const char *key_file);
bool SSLContext_set_key(picorb_state *vm, picorb_ssl_context_t *ctx, const void *addr, size_t size);
bool SSLContext_set_verify_mode(picorb_state *vm, picorb_ssl_context_t *ctx, int mode);
int SSLContext_get_verify_mode(picorb_state *vm, picorb_ssl_context_t *ctx);
void SSLContext_free(picorb_state *vm, picorb_ssl_context_t *ctx);

/* SSL Socket API */
#ifdef PICORB_PLATFORM_POSIX
/* Forward declaration for OpenSSL types */
typedef struct ssl_st SSL;

typedef struct picorb_ssl_socket {
  picorb_socket_t *base_socket;
  picorb_ssl_context_t *ssl_ctx;
  SSL *ssl;
  char *hostname;
  int port;
  bool connected;
} picorb_ssl_socket_t;
#else
typedef struct picorb_ssl_socket picorb_ssl_socket_t;
#endif

picorb_ssl_socket_t* SSLSocket_create(picorb_state *vm, picorb_ssl_context_t *ssl_ctx);
bool SSLSocket_set_hostname(picorb_state *vm, picorb_ssl_socket_t *ssl_sock, const char *hostname);
bool SSLSocket_set_connect_hostname(picorb_state *vm, picorb_ssl_socket_t *ssl_sock, const char *hostname);
bool SSLSocket_set_port(picorb_state *vm, picorb_ssl_socket_t *ssl_sock, int port);
bool SSLSocket_connect(picorb_state *vm, picorb_ssl_socket_t *ssl_sock);
int SSLSocket_connection_state(picorb_state *vm, picorb_ssl_socket_t *ssl_sock);
bool SSLSocket_finish_connect(picorb_state *vm, picorb_ssl_socket_t *ssl_sock);
picorb_socket_t* SSLSocket_event_socket(picorb_ssl_socket_t *ssl_sock);
ssize_t SSLSocket_send(picorb_state *vm, picorb_ssl_socket_t *ssl_sock, const void *data, size_t len);
ssize_t SSLSocket_recv(picorb_state *vm, picorb_ssl_socket_t *ssl_sock, void *buf, size_t len, bool nonblock);
bool SSLSocket_close(picorb_state *vm, picorb_ssl_socket_t *ssl_sock);
bool SSLSocket_closed(picorb_state *vm, picorb_ssl_socket_t *ssl_sock);
bool SSLSocket_ready(picorb_state *vm, picorb_ssl_socket_t *ssl_sock);
const char* SSLSocket_remote_host(picorb_state *vm, picorb_ssl_socket_t *ssl_sock);
int SSLSocket_remote_port(picorb_state *vm, picorb_ssl_socket_t *ssl_sock);

/* Address resolution */
bool resolve_address(const char *host, char *ip, size_t ip_len);

#if defined(PICORB_VM_MRUBYC)
  #include "mrubyc.h"
  typedef struct {
    picorb_socket_t *ptr;
    picorb_state *vm;
  } socket_wrapper_t;
  void tcp_socket_init(mrbc_vm *vm, mrbc_class *class_BasicSocket);
  void udp_socket_init(mrbc_vm *vm, mrbc_class *class_BasicSocket);
  void ssl_socket_init(mrbc_vm *vm, mrbc_class *class_BasicSocket);
  void tcp_server_init(mrbc_vm *vm, mrbc_class *class_BasicSocket);
  void mrbc_socket_free(mrbc_value *self);
  mrbc_value picorb_task_queue_new(mrbc_vm *vm);
#elif defined(PICORB_VM_MRUBY)
  #include "mruby.h"
  void mrb_socket_free(mrb_state *mrb, void *ptr);
  void tcp_socket_init(mrb_state *mrb, struct RClass *class_BasicSocket);
  void udp_socket_init(mrb_state *mrb, struct RClass *class_BasicSocket);
  void ssl_socket_init(mrb_state *mrb, struct RClass *class_BasicSocket);
  void tcp_server_init(mrb_state *mrb, struct RClass *class_BasicSocket);
  /* PICORB_SOCKET_IO: the TCP classes over mruby-io (src/mruby/socket_io.c) */
  void socket_io_init(mrb_state *mrb, struct RClass *class_BasicSocket);
  void socket_io_final(mrb_state *mrb);

  /* Forward declaration for mruby data type */
  struct mrb_data_type;
  extern const struct mrb_data_type mrb_socket_type;
#endif

#endif /* PICORUBY_SOCKET_H */
