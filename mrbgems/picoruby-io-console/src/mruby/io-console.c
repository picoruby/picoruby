#include <mruby.h>
#include <mruby/string.h>
#include <mruby/presym.h>
#include <mruby/class.h>
#include <mruby/array.h>
#include <mruby/error.h>

#include <string.h>
#include <errno.h>

// for POSIX
static mrb_noreturn void
raise_interrupt(mrb_state *mrb)
{
  struct RClass *class_Interrupt = mrb_class_get_id(mrb, MRB_SYM(Interrupt));
  mrb_raise(mrb, class_Interrupt, "SIGINT");
}

// for POSIX
static mrb_noreturn void
raise_sigtstp(mrb_state *mrb)
{
  struct RClass *class_SignalException = mrb_class_get_id(mrb, MRB_SYM(SignalException));
  mrb_raise(mrb, class_SignalException, "SIGTSTP");
}

static mrb_value
mrb_io_read_nonblock(mrb_state *mrb, mrb_value self)
{
  /*
    * read_nonblock(maxlen, outbuf = nil, exeption: true) -> String | Symbol | nil
    * only supports `exception: false` mode
    */
  mrb_int maxlen;
  mrb_value outbuf;
  mrb_get_args(mrb, "i|S", &maxlen, &outbuf);
  char buf[maxlen + 1];
  mrb_int len;
  bool was_raw = io_raw_q();
  io_raw_bang(true);
  int c;
  for (len = 0; len < maxlen; len++) {
    c = picorb_hal_getchar();
    if (!was_raw && c == 3) {
      raise_interrupt(mrb); // mrb_noreturn
    } else if (!was_raw && c == 26) {
      raise_sigtstp(mrb); // mrb_noreturn
    } else if (c < 0) {
      break;
    } else {
      buf[len] = c;
    }
  }
  buf[len] = '\0';
  io__restore_termios();
  if (1 < mrb_get_argc(mrb)) {
    outbuf = mrb_str_resize(mrb, outbuf, maxlen);
    memcpy(RSTRING_PTR(outbuf), buf, len);
    return outbuf;
  } else if (len < 1) {
    return mrb_nil_value();
  } else {
    outbuf = mrb_str_new(mrb, buf, len);
    return outbuf;
  }
}

static mrb_value
mrb_io_raw_b(mrb_state *mrb, mrb_value self)
{
  io_raw_bang(false);
  return self;
}

static mrb_value
mrb_io_cooked_b(mrb_state *mrb, mrb_value self)
{
  io_cooked_bang();
  return self;
}

static mrb_value
mrb_io__restore_termios(mrb_state *mrb, mrb_value self)
{
  io__restore_termios();
  return self;
}

static mrb_value
mrb_io_echo_e(mrb_state *mrb, mrb_value self)
{
  mrb_bool arg;
  mrb_get_args(mrb, "b", &arg);
  io_echo_eq(arg);
  return arg ? mrb_true_value() : mrb_false_value();
}

static mrb_value
mrb_io_echo_q(mrb_state *mrb, mrb_value self)
{
  if (io_echo_q()) {
    return mrb_true_value();
  }
  else {
    return mrb_false_value();
  }
}

#if defined(PICORB_PLATFORM_POSIX)
/* the descriptor of the stream (mruby-io) */
static int
io_fd(mrb_state *mrb, mrb_value self)
{
  return (int)mrb_as_int(mrb, mrb_funcall_id(mrb, self, MRB_SYM(fileno), 0));
}

/* winsize -> [rows, columns]; SystemCallError (ENOTTY) off a terminal */
static mrb_value
mrb_io_winsize(mrb_state *mrb, mrb_value self)
{
  int rows, cols;
  int e = io_winsize_get(io_fd(mrb, self), &rows, &cols);
  if (e != 0) {
    errno = e;
    mrb_sys_fail(mrb, "winsize");
  }
  return mrb_assoc_new(mrb, mrb_fixnum_value(rows), mrb_fixnum_value(cols));
}

/* winsize = [rows, columns] (the pixel sizes CRuby also takes are
 * ignored) */
static mrb_value
mrb_io_winsize_e(mrb_state *mrb, mrb_value self)
{
  mrb_value size;
  mrb_get_args(mrb, "A", &size);
  if (RARRAY_LEN(size) < 2) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "wrong number of arguments (need 2 or 4)");
  }
  mrb_int rows = mrb_as_int(mrb, RARRAY_PTR(size)[0]);
  mrb_int cols = mrb_as_int(mrb, RARRAY_PTR(size)[1]);
  int e = io_winsize_set(io_fd(mrb, self), (int)rows, (int)cols);
  if (e != 0) {
    errno = e;
    mrb_sys_fail(mrb, "winsize=");
  }
  return size;
}
#endif

#if !defined(PICORB_PLATFORM_POSIX)
static mrb_value
mrb_io_s_open(mrb_state *mrb, mrb_value klass)
{
  return mrb_obj_new(mrb, mrb_class_ptr(klass), 0, NULL);
}
#endif

void
mrb_picoruby_io_console_gem_init(mrb_state* mrb)
{
  struct RClass *class_IO = mrb_define_class_id(mrb, MRB_SYM(IO), mrb->object_class);

#if !defined(PICORB_PLATFORM_POSIX)
  mrb_define_class_method_id(mrb, class_IO, MRB_SYM(open), mrb_io_s_open, MRB_ARGS_ARG(1, 1));
#endif
  /* The console's non-blocking read: raw mode for the call, Ctrl-C and
   * Ctrl-Z as signals. Where IO is the minimal class of the embedded builds
   * every IO is the console and IO#read_nonblock is this. On POSIX IO is a
   * stream class (mruby-io) whose read_nonblock reads the stream, so only
   * STDIN takes this one, through IO::ConsoleRead (mrblib), which
   * picoruby-machine extends STDIN with. */
  mrb_define_private_method_id(mrb, class_IO, MRB_SYM(__console_read_nonblock), mrb_io_read_nonblock, MRB_ARGS_ARG(1, 1));
#if !defined(PICORB_PLATFORM_POSIX)
  mrb_define_method_id(mrb, class_IO, MRB_SYM(read_nonblock), mrb_io_read_nonblock, MRB_ARGS_ARG(1, 1));
#endif
  mrb_define_method_id(mrb, class_IO, MRB_SYM_B(raw), mrb_io_raw_b, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_IO, MRB_SYM_B(cooked), mrb_io_cooked_b, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_IO, MRB_SYM_E(echo), mrb_io_echo_e, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_IO, MRB_SYM_Q(echo), mrb_io_echo_q, MRB_ARGS_NONE());
  mrb_define_private_method_id(mrb, class_IO, MRB_SYM(_restore_termios), mrb_io__restore_termios, MRB_ARGS_NONE());
#if defined(PICORB_PLATFORM_POSIX)
  /* a microcontroller has no ioctl; IO#winsize is POSIX only */
  mrb_define_method_id(mrb, class_IO, MRB_SYM(winsize), mrb_io_winsize, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_IO, MRB_SYM_E(winsize), mrb_io_winsize_e, MRB_ARGS_REQ(1));
#endif
}

void
mrb_picoruby_io_console_gem_final(mrb_state* mrb)
{
}
