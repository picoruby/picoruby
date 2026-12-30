#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <termios.h>
#include <unistd.h>
#include <limits.h>

#include "picoruby.h"
#include "mruby_compiler.h"
#include "version.h"

#if !defined(PICORB_PLATFORM_POSIX)
#define PICORB_PLATFORM_POSIX 1
#endif
#include "../../../picoruby-machine/include/machine.h"

#include "app.c"

#ifndef HEAP_SIZE
#define HEAP_SIZE (1024 * 2000)
#endif

/* mruby on the libc allocator (no estalloc) has no use for it */
#if defined(PICORB_VM_MRUBYC) || defined(PICORB_ALLOC_ESTALLOC)
static uint8_t heap_pool[HEAP_SIZE] __attribute__((aligned(16)));;
#endif

// from machine.h
volatile sig_atomic_t sigint_status = MACHINE_SIG_NONE;
int exit_status = 0;

static struct termios orig_termios;
static int saved_argc;
static char **saved_argv;
static char *resolved_exe_path;
static char saved_cwd[PATH_MAX];

static void
show_version(void)
{
  printf("r2p2 %s\n", picorb_version_with_build_info());
}

static void
usage(const char *name)
{
  static const char *const usage_msg[] = {
  "switches:",
  "-v, --version    print version number",
  "-h, --help       print this help message",
  NULL
  };
  const char *const *p = usage_msg;

  printf("Usage: %s [switches]\n", name);
  while (*p)
    printf("  %s\n", *p++);
}

static void
signal_handler(int signum)
{
  switch (signum) {
    case SIGINT:
      if (sigint_status == MACHINE_SIGINT_EXIT) {
        exit(exit_status);
      }
      sigint_status = MACHINE_SIGINT_RECEIVED;
      break;
    case SIGTSTP:
      sigint_status = MACHINE_SIGTSTP_RECEIVED;
      break;
    default:
      // Ignore other signals
      break;
  }
}

static void
cleanup_and_maybe_reboot(void)
{
  tcsetattr(0, TCSANOW, &orig_termios);
  if (exit_status == MACHINE_EXIT_REBOOT) {
    if (saved_cwd[0] != '\0') {
      if (chdir(saved_cwd) != 0) perror("reboot: chdir failed");
    }
    const char *exe = resolved_exe_path ? resolved_exe_path : saved_argv[0];
    execv(exe, saved_argv);
    /* execv failed, retry with PATH search */
    execvp(saved_argv[0], saved_argv);
    perror("reboot: execv failed");
  }
}

static void
init_posix(void)
{
  // Get the original terminal attributes
  tcgetattr(0, &orig_termios);
  // A command of the host (Kernel#system) runs with them
  Machine_set_host_termios(&orig_termios);

  // Restore terminal on any exit path, and reboot if requested
  atexit(cleanup_and_maybe_reboot);

  // Copy the original attributes to modify them
  struct termios newt = orig_termios;

  // Set the terminal to raw mode
  newt.c_lflag &= ~(ICANON | ECHO | ISIG);
  tcsetattr(0, TCSANOW, &newt);

  // Set up signal handlers
  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = signal_handler;
  sigemptyset(&sa.sa_mask);
  // Set the flags to 0 to use default behavior
  sa.sa_flags = 0;

  // Register signal handlers for SIGINT and SIGTSTP
  sigaction(SIGINT, &sa, NULL);
  sigaction(SIGTSTP, &sa, NULL);
}


#if defined(PICORB_VM_MRUBYC)

int
main(int argc, char **argv)
{
  saved_argc = argc;
  saved_argv = argv;
  resolved_exe_path = realpath(argv[0], NULL);
  if (getcwd(saved_cwd, sizeof(saved_cwd)) == NULL) saved_cwd[0] = '\0';
  int i;

  for (i = 1; i < argc; i++) {
    if (argv[i][0] == '-') {
      if (strcmp(argv[i], "-v") == 0 || strcmp(argv[i], "--version") == 0) {
        show_version();
        return EXIT_SUCCESS;
      }
      else if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
        usage(argv[0]);
        return EXIT_SUCCESS;
      }
      else {
        fprintf(stderr, "%s: unknown option '%s'\n", argv[0], argv[i]);
        usage(argv[0]);
        return EXIT_FAILURE;
      }
    }
  }

  init_posix();

  PICORB_ESTALLOC_MRUBYC_INIT(heap_pool, HEAP_SIZE);
  mrbc_init(heap_pool, HEAP_SIZE);
  mrbc_tcb *tcb = mrbc_create_task(app, 0);
  mrbc_vm *vm = &tcb->vm;
  picoruby_init_require(vm);
  mrbc_run();
  return 0;
}

#elif defined(PICORB_VM_MRUBY)

extern MRC_THREAD_LOCAL mrb_state *global_mrb; /* defined in mruby-compiler (ccontext.c) */

int
main(int argc, char **argv)
{
  saved_argc = argc;
  saved_argv = argv;
  resolved_exe_path = realpath(argv[0], NULL);
  if (getcwd(saved_cwd, sizeof(saved_cwd)) == NULL) saved_cwd[0] = '\0';
  int i;

  for (i = 1; i < argc; i++) {
    if (argv[i][0] == '-') {
      if (strcmp(argv[i], "-v") == 0 || strcmp(argv[i], "--version") == 0) {
        show_version();
        return EXIT_SUCCESS;
      }
      else if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
        usage(argv[0]);
        return EXIT_SUCCESS;
      }
      else {
        fprintf(stderr, "%s: unknown option '%s'\n", argv[0], argv[i]);
        usage(argv[0]);
        return EXIT_FAILURE;
      }
    }
  }

  init_posix();

  int ret = 0;
#if defined(PICORB_ALLOC_ESTALLOC)
  mrb_state *mrb = mrb_open_with_custom_alloc(heap_pool, HEAP_SIZE);
#else
  mrb_state *mrb = mrb_open();
#endif
  if (MRB_OPEN_FAILURE(mrb)) {
    /* NULL: the heap or the state allocation failed. mrb->exc: a gem
       init raised and every gem after it is uninitialized, so the
       first symptom would be a require that answers false. */
    fprintf(stderr, "mrb_open failed\n");
    mrb_print_error(mrb); /* handles NULL */
    mrb_close(mrb);       /* handles NULL */
    return 1;
  }
  global_mrb = mrb;
  mrc_irep *irep = mrb_read_irep(mrb, app);
  mrc_ccontext *cc = mrc_ccontext_new(mrb);
  mrb_value name = mrb_str_new_cstr(mrb, "R2P2");
  mrb_value task = mrc_create_task(cc, irep, name, mrb_nil_value(), mrb_obj_value(mrb->top_self));
  if (mrb_nil_p(task)) {
    fprintf(stderr, "mrbc_create_task failed\n");
    ret = 1;
  }
  else {
    mrb_task_run(mrb);
  }
  mrb_close(mrb);
  mrc_ccontext_free(cc);
  return ret;
}

#endif
