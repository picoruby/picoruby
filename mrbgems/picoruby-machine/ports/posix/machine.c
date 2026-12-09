#include <stdbool.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <time.h>
#include <errno.h>
#include <unistd.h>
#include <pthread.h>
#include <poll.h>
#include <fcntl.h>
#include <termios.h>

#ifdef __APPLE__
#include <uuid/uuid.h>
#endif

#include "../../include/machine.h"
#include "../../include/hal.h"
#include "../../../picoruby-io-console/include/io-console.h"

/*-------------------------------------
 *
 * stdin reader thread + ring buffer
 *
 * On bare-metal targets, the UART/CDC RX interrupt asynchronously
 * intercepts Ctrl-C (0x03) in cooked mode and raises a pseudo-SIGINT
 * (see picorb_hal_stdin_push in ports/rp2040/machine.c). POSIX has no
 * such interrupt: stdin is a blocking fd. We emulate the RX interrupt
 * with a dedicated reader thread that performs the only read() on fd 0,
 * intercepts Ctrl-C/Ctrl-Z, and feeds the rest into a ring buffer that
 * picorb_hal_getchar() drains without blocking. This keeps the signal
 * machinery (Machine.check_signal, sandbox.rb, pipeline.rb) identical to
 * the microcontroller path.
 *
 * Note: terminal canonical mode, echo and line editing are handled by
 * the OS terminal driver, so unlike the rp2040 port we do not reimplement
 * them here.
 *
 *------------------------------------*/

#ifndef PICORB_STDIN_BUFFER_SIZE
#define PICORB_STDIN_BUFFER_SIZE 1024
#endif

/* A byte, or STDIN_EOF_MARK: a Ctrl-D on a terminal in canonical mode,
 * which read() reports as 0 bytes. It ends what the reader of stdin is
 * reading at that point, after the bytes before it, and the input goes on.
 * The end of a pipe or a file, or a hangup, ends the reader thread. */
#define STDIN_EOF_MARK 0x100
static uint16_t stdin_buf[PICORB_STDIN_BUFFER_SIZE];
static int stdin_head = 0;
static int stdin_tail = 0;
static pthread_mutex_t stdin_mutex = PTHREAD_MUTEX_INITIALIZER;
static volatile bool stdin_eof = false;

static bool
ringbuffer_push(uint16_t ch)
{
  bool pushed = false;
  pthread_mutex_lock(&stdin_mutex);
  int next = (stdin_head + 1) % PICORB_STDIN_BUFFER_SIZE;
  if (next != stdin_tail) {
    stdin_buf[stdin_head] = ch;
    stdin_head = next;
    pushed = true;
  }
  pthread_mutex_unlock(&stdin_mutex);
  return pushed;
}

static bool
ringbuffer_pop(uint16_t *ch)
{
  bool popped = false;
  pthread_mutex_lock(&stdin_mutex);
  if (stdin_head != stdin_tail) {
    *ch = stdin_buf[stdin_tail];
    stdin_tail = (stdin_tail + 1) % PICORB_STDIN_BUFFER_SIZE;
    popped = true;
  }
  pthread_mutex_unlock(&stdin_mutex);
  return popped;
}

static bool
ringbuffer_empty(void)
{
  pthread_mutex_lock(&stdin_mutex);
  bool empty = (stdin_head == stdin_tail);
  pthread_mutex_unlock(&stdin_mutex);
  return empty;
}

bool
picorb_hal_stdin_push(uint8_t ch)
{
  /* Only intercept signal chars in cooked mode (mirror rp2040). In raw
   * mode, pass all bytes through for binary data and the shell's own
   * line editor. */
  if (!io_raw_q()) {
    if (ch == 3) {
      sigint_status = MACHINE_SIGINT_RECEIVED;
      return true;  /* signal consumed, not an overflow */
    }
    if (ch == 26) {
      sigint_status = MACHINE_SIGTSTP_RECEIVED;
      return true;
    }
  }
  return ringbuffer_push(ch);
}

/* The reader stops while a command of the host has the terminal (see
 * Machine_host_terminal): it would read what the user types to that
 * command. reader_pause() sets reader_paused and writes to the wake pipe;
 * the reader parks before its next read() and says so with
 * reader_parked. */
static pthread_mutex_t reader_mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t reader_cond = PTHREAD_COND_INITIALIZER;
static bool reader_running = false;
static bool reader_paused = false;
static bool reader_parked = false;
static int reader_wake[2] = {-1, -1};

/* Park while paused; true when the reader parked */
static bool
reader_park_if_paused(void)
{
  bool parked = false;
  pthread_mutex_lock(&reader_mutex);
  if (reader_paused) {
    reader_parked = true;
    pthread_cond_broadcast(&reader_cond);
    while (reader_paused) {
      pthread_cond_wait(&reader_cond, &reader_mutex);
    }
    reader_parked = false;
    parked = true;
  }
  pthread_mutex_unlock(&reader_mutex);
  return parked;
}

static void *
stdin_reader(void *arg)
{
  (void)arg;
  /* Keep the scheduler tick (SIGALRM) and terminal signals on the main
   * VM thread; this thread must only block in read(). */
  sigset_t mask;
  sigemptyset(&mask);
  sigaddset(&mask, SIGALRM);
  sigaddset(&mask, SIGINT);
  sigaddset(&mask, SIGTSTP);
  pthread_sigmask(SIG_BLOCK, &mask, NULL);

  while (true) {
    /* poll() waits for readability regardless of O_NONBLOCK, which the
     * line editor toggles on fd 0 (io_raw_bang). A plain blocking read()
     * would instead busy-spin on EAGAIN whenever the editor is active.
     * The wake pipe ends the wait when reader_pause() asks. */
    struct pollfd pfd[2];
    pfd[0].fd = STDIN_FILENO;
    pfd[0].events = POLLIN;
    pfd[0].revents = 0;
    pfd[1].fd = reader_wake[0];
    pfd[1].events = POLLIN;
    pfd[1].revents = 0;
    int pr = poll(pfd, 2, -1);
    if (pr < 0) {
      if (errno == EINTR) continue;
      stdin_eof = true;
      break;
    }
    if (pfd[1].revents & POLLIN) {
      char b;
      if (read(reader_wake[0], &b, 1) < 0) { /* nothing to do */ }
    }
    if (reader_park_if_paused()) continue;
    if (pfd[0].revents == 0) continue;

    uint8_t ch;
    ssize_t n = read(STDIN_FILENO, &ch, 1);
    if (n == 1) {
      /* Retry while the ring buffer is full so no input byte is lost. */
      while (!picorb_hal_stdin_push(ch)) {
        struct timespec ts = {0, 1000000}; // 1ms
        nanosleep(&ts, NULL);
      }
    } else if (n == 0) {
      if (isatty(STDIN_FILENO) && !(pfd[0].revents & POLLHUP)) {
        /* Ctrl-D: the end of this input, not of stdin */
        while (!ringbuffer_push(STDIN_EOF_MARK)) {
          struct timespec ts = {0, 1000000}; // 1ms
          nanosleep(&ts, NULL);
        }
        continue;
      }
      stdin_eof = true; // real EOF (closed pipe or file, hangup)
      break;
    } else {
      if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) continue;
      stdin_eof = true;
      break;
    }
  }
  pthread_mutex_lock(&reader_mutex);
  reader_running = false;
  pthread_cond_broadcast(&reader_cond);
  pthread_mutex_unlock(&reader_mutex);
  return NULL;
}

static pthread_once_t reader_once = PTHREAD_ONCE_INIT;

static void
start_reader(void)
{
  if (pipe(reader_wake) != 0) return;
  /* a command of the host must not inherit the pipe */
  fcntl(reader_wake[0], F_SETFD, FD_CLOEXEC);
  fcntl(reader_wake[1], F_SETFD, FD_CLOEXEC);
  pthread_t tid;
  reader_running = true;
  if (pthread_create(&tid, NULL, stdin_reader, NULL) == 0) {
    pthread_detach(tid);
  }
  else {
    reader_running = false;
  }
}

/* Stop the reader before its next read(), and wait until it has */
static void
reader_pause(void)
{
  pthread_mutex_lock(&reader_mutex);
  if (reader_running) {
    reader_paused = true;
    char b = 0;
    if (write(reader_wake[1], &b, 1) < 0) { /* the reader wakes anyway */ }
    while (reader_running && !reader_parked) {
      pthread_cond_wait(&reader_cond, &reader_mutex);
    }
  }
  pthread_mutex_unlock(&reader_mutex);
}

static void
reader_resume(void)
{
  pthread_mutex_lock(&reader_mutex);
  reader_paused = false;
  pthread_cond_broadcast(&reader_cond);
  pthread_mutex_unlock(&reader_mutex);
}

/*-------------------------------------
 *
 * The terminal for a command of the host
 *
 *------------------------------------*/

static struct termios host_termios;
static bool host_termios_given = false;
static struct termios own_termios;
static int own_flags;
static bool own_termios_saved = false;
/* How many commands hold the terminal: tasks run while a command does,
 * so another task can start one too. The first takes the terminal from
 * this process and the last gives it back. */
static int terminal_holders = 0;
static struct sigaction own_sigint;
static struct sigaction own_sigquit;

/* The terminal sends Ctrl-C and Ctrl-\ to this process too. Like
 * system(3), this process takes no action on them while the command
 * runs. The handler is not SIG_IGN, which the command would inherit;
 * exec resets a handler to the default. */
static void
on_host_terminal_signal(int signum)
{
  (void)signum;
}

void
Machine_set_host_termios(const struct termios *settings)
{
  host_termios = *settings;
  host_termios_given = true;
}

void
Machine_host_terminal(bool to_host)
{
  if (to_host) {
    if (0 < terminal_holders++) return;
    reader_pause();
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_host_terminal_signal;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGINT, &sa, &own_sigint);
    sigaction(SIGQUIT, &sa, &own_sigquit);
    own_flags = fcntl(STDIN_FILENO, F_GETFL, 0);
    fcntl(STDIN_FILENO, F_SETFL, own_flags & ~O_NONBLOCK);
    own_termios_saved = (tcgetattr(STDIN_FILENO, &own_termios) == 0);
    if (own_termios_saved) {
      struct termios t = host_termios_given ? host_termios : own_termios;
      /* A stopped command would never end the wait for it */
      t.c_cc[VSUSP] = _POSIX_VDISABLE;
      tcsetattr(STDIN_FILENO, TCSANOW, &t);
    }
  }
  else {
    if (terminal_holders <= 0) return;
    if (0 < --terminal_holders) return;
    if (own_termios_saved) {
      /* What the command left unread, such as a Ctrl-Z typed to it, is
       * not input to this process */
      tcflush(STDIN_FILENO, TCIFLUSH);
      tcsetattr(STDIN_FILENO, TCSANOW, &own_termios);
    }
    fcntl(STDIN_FILENO, F_SETFL, own_flags);
    sigaction(SIGINT, &own_sigint, NULL);
    sigaction(SIGQUIT, &own_sigquit, NULL);
    reader_resume();
  }
}

bool
Machine_host_terminal_p(void)
{
  return 0 < terminal_holders;
}

static inline void
ensure_reader(void)
{
  pthread_once(&reader_once, start_reader);
}

int
picorb_hal_getchar(void)
{
  ensure_reader();
  if (sigint_status == MACHINE_SIGINT_RECEIVED) {
    sigint_status = MACHINE_SIG_NONE;
    return 3; // Ctrl-C
  }
  if (sigint_status == MACHINE_SIGTSTP_RECEIVED) {
    sigint_status = MACHINE_SIG_NONE;
    return 26; // Ctrl-Z
  }
  uint16_t ch;
  if (ringbuffer_pop(&ch)) {
    if (ch == STDIN_EOF_MARK) return HAL_GETCHAR_EOF;
    return (int)ch;
  }
  if (stdin_eof) {
    return HAL_GETCHAR_EOF;
  }
  return HAL_GETCHAR_NODATA;
}

int
picorb_hal_read_available(void)
{
  ensure_reader();
  if (!ringbuffer_empty()) {
    return 1;
  }
  if (sigint_status == MACHINE_SIGINT_RECEIVED ||
      sigint_status == MACHINE_SIGTSTP_RECEIVED) {
    return 1;
  }
  return stdin_eof ? 1 : 0;
}

void
Machine_tud_task(void)
{
}

bool
Machine_tud_mounted_q(void)
{
  return true;
}

void
Machine_delay_ms(uint32_t ms)
{
}

void
Machine_busy_wait_ms(uint32_t ms)
{
  struct timespec ts;
  ts.tv_sec = ms / 1000;
  ts.tv_nsec = (ms % 1000) * 1000000;
  nanosleep(&ts, NULL);
}

void
Machine_busy_wait_us(uint32_t us)
{
  struct timespec ts;
  ts.tv_sec = us / 1000000;
  ts.tv_nsec = (us % 1000000) * 1000;
  nanosleep(&ts, NULL);
}

machine_sleep_result_t
Machine_sleep_timer(bool deep, uint32_t ms)
{
  /* The deep flag is accepted and ignored: the host has no dormant
   * mode, and letting both matrix rows run keeps the tests simple. */
  (void)deep;
  if (ms < 1) return MACHINE_SLEEP_EINVAL;
  struct timespec req, rem;
  req.tv_sec = ms / 1000;
  req.tv_nsec = (long)(ms % 1000) * 1000000;
  /* Both host VMs drive their scheduler tick with periodic SIGALRM,
   * so a single nanosleep returns early with EINTR. Sleep the
   * remainder until done. */
  while (nanosleep(&req, &rem) != 0) {
    if (errno != EINTR) return MACHINE_SLEEP_ESTATE;
    req = rem;
  }
  return MACHINE_SLEEP_OK;
}

machine_sleep_result_t
Machine_sleep_gpio(bool deep, int pin, bool edge, bool high)
{
  (void)deep; (void)pin; (void)edge; (void)high;
  return MACHINE_SLEEP_EUNSUPPORTED;
}

bool
Machine_get_unique_id(char *id_str)
{
#ifdef __APPLE__
  uuid_t uuid;
  struct timespec timeout = {0, 0};
  if (gethostuuid(uuid, &timeout) == 0) {
    /* Convert 16-byte UUID to 32-character hex string */
    for (int i = 0; i < 16; i++) {
      sprintf(&id_str[i * 2], "%02x", uuid[i]);
    }
    id_str[32] = '\0';
    return true;
  }
  perror("Failed to get host UUID");
  return false;
#else
  FILE *fp = fopen("/etc/machine-id", "r");
  if (fp) {
    if (fgets(id_str, 33, fp) == NULL) {
      perror("Failed to read /etc/machine-id");
      fclose(fp);
      return false;
    }
    fclose(fp);
    return true;
  }
  perror("Failed to open /etc/machine-id");
  return false;
#endif
}

uint32_t
Machine_stack_usage(void)
{
  return 0;
}

void
Machine_exit(int status)
{
  exit(status);
}

void
Machine_reboot(void)
{
  exit_status = MACHINE_EXIT_REBOOT;
  exit(MACHINE_EXIT_REBOOT);
}

uint64_t
Machine_uptime_us(void)
{
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (uint64_t)ts.tv_sec * 1000000ULL + ts.tv_nsec / 1000;
}
