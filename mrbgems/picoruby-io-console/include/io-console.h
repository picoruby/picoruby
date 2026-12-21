#ifndef IO_CONSOLE_DEFINED_H_
#define IO_CONSOLE_DEFINED_H_

#ifdef __cplusplus
extern "C" {
#endif

bool io_raw_q(void);
void io_raw_bang(bool nonblock);
void io_cooked_bang(void);
void io_echo_eq(bool flag);
bool io_echo_q(void);
void io__restore_termios(void);

#if defined(PICORB_PLATFORM_POSIX)
/* The size of the terminal on fd, in rows and columns. 0 on success, an
 * errno value (ENOTTY for a file or a pipe) on failure. */
int io_winsize_get(int fd, int *rows, int *cols);
int io_winsize_set(int fd, int rows, int cols);
#endif

#ifdef __cplusplus
}
#endif

#endif /* IO_CONSOLE_DEFINED_H_ */
