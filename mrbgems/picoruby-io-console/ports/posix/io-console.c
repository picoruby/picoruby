#include <stdbool.h>
#include <termios.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <errno.h>
#include <sys/ioctl.h>

static struct termios save_settings;
static int save_flags;

bool
io_raw_q(void)
{
  struct termios settings;
  tcgetattr(fileno(stdin), &settings);
  if ((settings.c_iflag & (BRKINT | ISTRIP | IXON)) == 0 &&
      (settings.c_lflag & (ICANON | IEXTEN | ECHO | ECHOE | ECHOK | ECHONL)) == 0) {
    return true;
  }
  else {
    return false;
  }
}

void
io_raw_bang(bool nonblock)
{
  struct termios settings;
  tcgetattr(fileno(stdin), &save_settings);
  settings = save_settings;
  /* No translation of the input, as cfmakeraw(): CR stays CR, so a
   * reader tells Enter (CR) from Ctrl-J (LF), and binary data comes
   * through as it was sent. OPOST stays, since output relies on it to
   * turn "\n" into "\r\n", and so does ISIG (Ctrl-C). */
  settings.c_iflag &= ~(IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | IXON);
  settings.c_lflag &= ~(ICANON | IEXTEN | ECHO | ECHOE | ECHOK | ECHONL);
  settings.c_cc[VMIN]  = 1;
  settings.c_cc[VTIME] = 0;
  tcsetattr(fileno(stdin), TCSANOW, &settings);
  save_flags = fcntl(fileno(stdin), F_GETFL, 0);
  if (nonblock) {
    fcntl(fileno(stdin), F_SETFL, save_flags | O_NONBLOCK);
  }
  else {
    fcntl(fileno(stdin), F_SETFL, save_flags);
  }
}

void
io_cooked_bang(void)
{
  struct termios settings;
  tcgetattr(fileno(stdin), &save_settings);
  settings = save_settings;
  settings.c_iflag |= (BRKINT | ISTRIP | IXON | ICRNL);
  settings.c_lflag |= (ICANON | IEXTEN | ECHO | ECHOE | ECHOK | ECHONL);
  settings.c_cc[VMIN] = 1;
  settings.c_cc[VTIME] = 0;
  tcsetattr(fileno(stdin), TCSANOW, &settings);
  save_flags = fcntl(fileno(stdin), F_GETFL, 0);
  fcntl(fileno(stdin), F_SETFL, save_flags & ~O_NONBLOCK);
}

void
io_echo_eq(bool flag)
{
  struct termios settings;
  tcgetattr(fileno(stdin), &settings);
  if (flag) {
    settings.c_lflag |= ECHO;
  }
  else {
    settings.c_lflag &= ~ECHO;
  }
  tcsetattr(fileno(stdin), TCSANOW, &settings);
}

bool
io_echo_q(void)
{
  struct termios settings;
  tcgetattr(fileno(stdin), &settings);
  if (settings.c_lflag & ECHO) {
    return true;
  }
  else {
    return false;
  }
}

void
io__restore_termios(void)
{
  fcntl(fileno(stdin), F_SETFL, save_flags);
  tcsetattr(fileno(stdin), TCSANOW, &save_settings);
}

int
io_winsize_get(int fd, int *rows, int *cols)
{
  struct winsize ws;
  if (ioctl(fd, TIOCGWINSZ, &ws) < 0) return errno;
  *rows = ws.ws_row;
  *cols = ws.ws_col;
  return 0;
}

int
io_winsize_set(int fd, int rows, int cols)
{
  struct winsize ws;
  /* keep the pixel size the terminal reports */
  if (ioctl(fd, TIOCGWINSZ, &ws) < 0) return errno;
  ws.ws_row = (unsigned short)rows;
  ws.ws_col = (unsigned short)cols;
  if (ioctl(fd, TIOCSWINSZ, &ws) < 0) return errno;
  return 0;
}
