/*
 * rbconfig.c -- RbConfig for picoruby-rbconfig, on mruby's C API.
 *
 * RbConfig.ruby is the real path of the running executable, asked of the
 * operating system once at boot. RbConfig::CONFIG is the table CRuby
 * libraries read when they load, filled at the same time: the executable's
 * directory and name, the directories CRuby would install its library in,
 * relative to that, the platform in the cpu-os spelling of mruby's
 * platform.h (decided at compile time; host_os and target_os take the
 * version of the kernel on macOS), and the version parts. Every value is a
 * String, as in CRuby's table.
 */
#include <string.h>
#include <stdlib.h>

#include <mruby.h>
#include <mruby/presym.h>
#include <mruby/hash.h>
#include <mruby/string.h>
#include <mruby/variable.h>
#include <mruby/platform.h>
#include <mruby/version.h>

#if defined(_WIN32)
# include <windows.h>
#elif defined(__APPLE__)
# include <mach-o/dyld.h>
# include <sys/utsname.h>
#elif defined(__linux__)
# include <unistd.h>
#endif

#define RBCONFIG_PATH_MAX 4096

#if defined(_WIN32)
# define RBCONFIG_EXEEXT ".exe"
#else
# define RBCONFIG_EXEEXT ""
#endif

#if defined(__APPLE__)
# define RBCONFIG_DLEXT "bundle"
#else
# define RBCONFIG_DLEXT "so"
#endif

#if defined(__GNUC__)
# define RBCONFIG_GCC "yes"
#else
# define RBCONFIG_GCC "no"
#endif

/* The real path of the running executable, or FALSE where no operating
   system can tell it (bare metal, an RTOS). */
static mrb_bool
executable_path(char *buf, size_t size)
{
#if defined(_WIN32)
  DWORD len = GetModuleFileNameA(NULL, buf, (DWORD)size);
  return len > 0 && len < size;
#elif defined(__APPLE__)
  char path[RBCONFIG_PATH_MAX];
  uint32_t len = (uint32_t)sizeof(path);
  if (_NSGetExecutablePath(path, &len) != 0) return FALSE;
  return realpath(path, buf) != NULL;
#elif defined(__linux__)
  ssize_t len = readlink("/proc/self/exe", buf, size - 1);
  if (len < 0) return FALSE;
  buf[len] = '\0';
  return TRUE;
#else
  (void)buf; (void)size;
  return FALSE;
#endif
}

static mrb_bool
separator_p(char c)
{
#if defined(_WIN32)
  return c == '/' || c == '\\';
#else
  return c == '/';
#endif
}

/* The index of the last separator in s, or -1 */
static long
last_separator(const char *s, size_t len)
{
  long i = (long)len - 1;
  while (0 <= i) {
    if (separator_p(s[i])) return i;
    i--;
  }
  return -1;
}

/* File.dirname: "/a/b" -> "/a", "/a" -> "/", "a" -> "." */
static mrb_value
dirname(mrb_state *mrb, const char *s, size_t len)
{
  long sep = last_separator(s, len);
  if (sep < 0) return mrb_str_new_lit(mrb, ".");
  if (sep == 0) return mrb_str_new(mrb, s, 1);
  return mrb_str_new(mrb, s, (size_t)sep);
}

static mrb_value
joined(mrb_state *mrb, mrb_value dir, const char *name)
{
  mrb_value s = mrb_str_dup(mrb, dir);
  mrb_str_cat_lit(mrb, s, "/");
  return mrb_str_cat_cstr(mrb, s, name);
}

static void
config_set(mrb_state *mrb, mrb_value config, const char *key, mrb_value value)
{
  mrb_hash_set(mrb, config, mrb_str_new_cstr(mrb, key), value);
}

static void
config_set_cstr(mrb_state *mrb, mrb_value config, const char *key, const char *value)
{
  config_set(mrb, config, key, mrb_str_new_cstr(mrb, value));
}

/* The OS half of the platform. On macOS CRuby adds the major version of the
   kernel ("darwin24"), and libraries read it from there: the listen gem
   takes a "darwin" without one for a system that has no FSEvents. */
static mrb_value
platform_os(mrb_state *mrb)
{
  mrb_value os = mrb_str_new_cstr(mrb, MRUBY_PLATFORM_OS);
#if defined(__APPLE__)
  struct utsname u;
  if (uname(&u) == 0) {
    mrb_str_cat(mrb, os, u.release, strspn(u.release, "0123456789"));
  }
#endif
  return os;
}

/* MAJOR, MINOR and TEENY of MRUBY_RUBY_VERSION ("4.1" -> "4", "1", "0") */
static void
config_set_version_parts(mrb_state *mrb, mrb_value config)
{
  const char *version = MRUBY_RUBY_VERSION;
  const char *keys[3] = { "MAJOR", "MINOR", "TEENY" };
  const char *p = version;
  int i = 0;
  while (i < 3) {
    const char *dot = strchr(p, '.');
    if (*p == '\0') {
      config_set_cstr(mrb, config, keys[i], "0");
    }
    else if (dot == NULL) {
      config_set_cstr(mrb, config, keys[i], p);
      p += strlen(p);
    }
    else {
      config_set(mrb, config, keys[i], mrb_str_new(mrb, p, (size_t)(dot - p)));
      p = dot + 1;
    }
    i++;
  }
}

static mrb_value
mrb_rbconfig_s_ruby(mrb_state *mrb, mrb_value self)
{
  return mrb_iv_get(mrb, self, MRB_IVSYM(ruby));
}

void
mrb_picoruby_rbconfig_gem_init(mrb_state *mrb)
{
  char path[RBCONFIG_PATH_MAX];
  int ai = mrb_gc_arena_save(mrb);
  struct RClass *mod = mrb_define_module_id(mrb, MRB_SYM(RbConfig));
  mrb_value config = mrb_hash_new_capa(mrb, 24);
  mrb_value ruby = mrb_nil_value();
  mrb_value bindir, install_name, prefix, libdir, rubylibdir;

  if (executable_path(path, sizeof(path))) {
    size_t len = strlen(path);
    long sep = last_separator(path, len);
    const char *base = sep < 0 ? path : path + sep + 1;
    size_t base_len = strlen(base);
    size_t ext_len = strlen(RBCONFIG_EXEEXT);
    ruby = mrb_str_new(mrb, path, len);
    bindir = sep < 0 ? mrb_str_new_lit(mrb, "") : mrb_str_new(mrb, path, (size_t)sep);
    if (0 < ext_len && ext_len < base_len && strcmp(base + base_len - ext_len, RBCONFIG_EXEEXT) == 0) {
      base_len -= ext_len;
    }
    install_name = mrb_str_new(mrb, base, base_len);
  }
  else {
    bindir = mrb_str_new_lit(mrb, "");
    install_name = mrb_str_new_lit(mrb, "picoruby");
  }
  prefix = dirname(mrb, RSTRING_PTR(bindir), RSTRING_LEN(bindir));
  libdir = joined(mrb, prefix, "lib");
  rubylibdir = joined(mrb, libdir, "picoruby");

  config_set(mrb, config, "ruby_install_name", install_name);
  config_set(mrb, config, "RUBY_INSTALL_NAME", install_name);
  config_set(mrb, config, "bindir", bindir);
  config_set(mrb, config, "prefix", prefix);
  config_set(mrb, config, "exec_prefix", prefix);
  config_set(mrb, config, "libdir", libdir);
  config_set(mrb, config, "rubylibdir", rubylibdir);
  config_set(mrb, config, "sitelibdir", joined(mrb, rubylibdir, "site_ruby"));
  config_set(mrb, config, "datadir", joined(mrb, prefix, "share"));

  config_set(mrb, config, "host_os", platform_os(mrb));
  config_set(mrb, config, "target_os", platform_os(mrb));
  config_set_cstr(mrb, config, "host_cpu", MRUBY_PLATFORM_CPU);
  config_set_cstr(mrb, config, "target_cpu", MRUBY_PLATFORM_CPU);
  config_set_cstr(mrb, config, "host", MRUBY_PLATFORM);
  config_set_cstr(mrb, config, "target", MRUBY_PLATFORM);
  config_set_cstr(mrb, config, "arch", MRUBY_PLATFORM);
  config_set_cstr(mrb, config, "platform", MRUBY_PLATFORM);

  config_set_cstr(mrb, config, "ruby_version", MRUBY_RUBY_VERSION);
  config_set_cstr(mrb, config, "RUBY_PROGRAM_VERSION", MRUBY_RUBY_VERSION);
  config_set_version_parts(mrb, config);

  config_set_cstr(mrb, config, "EXEEXT", RBCONFIG_EXEEXT);
  config_set_cstr(mrb, config, "DLEXT", RBCONFIG_DLEXT);
  config_set_cstr(mrb, config, "GCC", RBCONFIG_GCC);

  mrb_define_const_id(mrb, mod, MRB_SYM(CONFIG), config);
  mrb_iv_set(mrb, mrb_obj_value(mod), MRB_IVSYM(ruby), ruby);
  mrb_define_module_function_id(mrb, mod, MRB_SYM(ruby), mrb_rbconfig_s_ruby, MRB_ARGS_NONE());
  mrb_gc_arena_restore(mrb, ai);
}

void
mrb_picoruby_rbconfig_gem_final(mrb_state *mrb)
{
}
