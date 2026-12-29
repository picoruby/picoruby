/*
 * etc.c -- Etc for picoruby-etc, on mruby's C API.
 *
 * The operating system's answers to what CRuby's etc asks it: the
 * processor count, the login name, uname, and the passwd and group
 * databases. A lookup answers an Etc::Passwd or Etc::Group, the Struct
 * classes mrblib/etc.rb defines, fetched by name at call time because
 * mrblib loads after this file's init. An unknown account raises
 * ArgumentError with CRuby's message.
 */
#if defined(__linux__) && !defined(_GNU_SOURCE)
# define _GNU_SOURCE
#endif

#include <errno.h>
#include <stdlib.h>
#include <string.h>

#include <mruby.h>
#include <mruby/presym.h>
#include <mruby/array.h>
#include <mruby/class.h>
#include <mruby/error.h>
#include <mruby/hash.h>
#include <mruby/string.h>

#if defined(_WIN32)
# include <windows.h>
#else
# include <unistd.h>
# include <sys/utsname.h>
# include <pwd.h>
# include <grp.h>
# define ETC_HAVE_PWD 1
#endif
#if defined(__linux__)
# include <sched.h>
#endif

static mrb_value
str_or_empty(mrb_state *mrb, const char *s)
{
  return mrb_str_new_cstr(mrb, s ? s : "");
}

/* Etc.nprocessors -> Integer: the processors this process may run on */
static mrb_value
mrb_etc_s_nprocessors(mrb_state *mrb, mrb_value self)
{
#if defined(_WIN32)
  SYSTEM_INFO info;
  GetSystemInfo(&info);
  return mrb_int_value(mrb, (mrb_int)info.dwNumberOfProcessors);
#else
  long n;
# if defined(__linux__) && defined(CPU_COUNT)
  cpu_set_t set;
  if (sched_getaffinity(0, sizeof(set), &set) == 0) {
    int affine = CPU_COUNT(&set);
    if (0 < affine) return mrb_int_value(mrb, (mrb_int)affine);
  }
# endif
  n = sysconf(_SC_NPROCESSORS_ONLN);
  if (n < 1) mrb_sys_fail(mrb, "sysconf(_SC_NPROCESSORS_ONLN)");
  return mrb_int_value(mrb, (mrb_int)n);
#endif
}

/* Etc.getlogin -> String or nil: getlogin(3), then $USER, as CRuby */
static mrb_value
mrb_etc_s_getlogin(mrb_state *mrb, mrb_value self)
{
  const char *login = NULL;
#if defined(_WIN32)
  char buf[257];
  DWORD len = sizeof(buf);
  if (GetUserNameA(buf, &len)) return mrb_str_new_cstr(mrb, buf);
#else
  login = getlogin();
#endif
  if (login == NULL) login = getenv("USER");
  if (login == NULL) return mrb_nil_value();
  return mrb_str_new_cstr(mrb, login);
}

#if defined(ETC_HAVE_PWD)

/* Etc.uname -> Hash: sysname, nodename, release, version, machine */
static mrb_value
mrb_etc_s_uname(mrb_state *mrb, mrb_value self)
{
  struct utsname u;
  mrb_value hash;

  if (uname(&u) == -1) mrb_sys_fail(mrb, "uname");
  hash = mrb_hash_new_capa(mrb, 5);
  mrb_hash_set(mrb, hash, mrb_symbol_value(MRB_SYM(sysname)), mrb_str_new_cstr(mrb, u.sysname));
  mrb_hash_set(mrb, hash, mrb_symbol_value(MRB_SYM(nodename)), mrb_str_new_cstr(mrb, u.nodename));
  mrb_hash_set(mrb, hash, mrb_symbol_value(MRB_SYM(release)), mrb_str_new_cstr(mrb, u.release));
  mrb_hash_set(mrb, hash, mrb_symbol_value(MRB_SYM(version)), mrb_str_new_cstr(mrb, u.version));
  mrb_hash_set(mrb, hash, mrb_symbol_value(MRB_SYM(machine)), mrb_str_new_cstr(mrb, u.machine));
  return hash;
}

static struct RClass *
etc_class(mrb_state *mrb, mrb_sym name)
{
  struct RClass *etc = mrb_module_get_id(mrb, MRB_SYM(Etc));
  return mrb_class_get_under_id(mrb, etc, name);
}

static mrb_value
passwd_new(mrb_state *mrb, const struct passwd *pw)
{
  mrb_value argv[7];

  argv[0] = str_or_empty(mrb, pw->pw_name);
  argv[1] = str_or_empty(mrb, pw->pw_passwd);
  argv[2] = mrb_int_value(mrb, (mrb_int)pw->pw_uid);
  argv[3] = mrb_int_value(mrb, (mrb_int)pw->pw_gid);
  argv[4] = str_or_empty(mrb, pw->pw_gecos);
  argv[5] = str_or_empty(mrb, pw->pw_dir);
  argv[6] = str_or_empty(mrb, pw->pw_shell);
  return mrb_obj_new(mrb, etc_class(mrb, MRB_SYM(Passwd)), 7, argv);
}

static mrb_value
group_new(mrb_state *mrb, const struct group *gr)
{
  mrb_value argv[4];
  mrb_value mem = mrb_ary_new(mrb);
  char **p = gr->gr_mem;

  while (p && *p) {
    int ai = mrb_gc_arena_save(mrb);
    mrb_ary_push(mrb, mem, mrb_str_new_cstr(mrb, *p));
    mrb_gc_arena_restore(mrb, ai);
    p++;
  }
  argv[0] = str_or_empty(mrb, gr->gr_name);
  argv[1] = str_or_empty(mrb, gr->gr_passwd);
  argv[2] = mrb_int_value(mrb, (mrb_int)gr->gr_gid);
  argv[3] = mem;
  return mrb_obj_new(mrb, etc_class(mrb, MRB_SYM(Group)), 4, argv);
}

/* Etc.getpwuid(uid = Process.uid) -> Etc::Passwd */
static mrb_value
mrb_etc_s_getpwuid(mrb_state *mrb, mrb_value self)
{
  mrb_int uid;
  struct passwd *pw;

  if (mrb_get_args(mrb, "|i", &uid) == 0) uid = (mrb_int)getuid();
  pw = getpwuid((uid_t)uid);
  if (pw == NULL) mrb_raisef(mrb, E_ARGUMENT_ERROR, "can't find user for %i", uid);
  return passwd_new(mrb, pw);
}

/* Etc.getpwnam(name) -> Etc::Passwd */
static mrb_value
mrb_etc_s_getpwnam(mrb_state *mrb, mrb_value self)
{
  const char *name;
  struct passwd *pw;

  mrb_get_args(mrb, "z", &name);
  pw = getpwnam(name);
  if (pw == NULL) mrb_raisef(mrb, E_ARGUMENT_ERROR, "can't find user for %s", name);
  return passwd_new(mrb, pw);
}

/* Etc.getgrgid(gid = Process.gid) -> Etc::Group */
static mrb_value
mrb_etc_s_getgrgid(mrb_state *mrb, mrb_value self)
{
  mrb_int gid;
  struct group *gr;

  if (mrb_get_args(mrb, "|i", &gid) == 0) gid = (mrb_int)getgid();
  gr = getgrgid((gid_t)gid);
  if (gr == NULL) mrb_raisef(mrb, E_ARGUMENT_ERROR, "can't find group for %i", gid);
  return group_new(mrb, gr);
}

/* Etc.getgrnam(name) -> Etc::Group */
static mrb_value
mrb_etc_s_getgrnam(mrb_state *mrb, mrb_value self)
{
  const char *name;
  struct group *gr;

  mrb_get_args(mrb, "z", &name);
  gr = getgrnam(name);
  if (gr == NULL) mrb_raisef(mrb, E_ARGUMENT_ERROR, "can't find group for %s", name);
  return group_new(mrb, gr);
}

#endif /* ETC_HAVE_PWD */

void
mrb_picoruby_etc_gem_init(mrb_state *mrb)
{
  struct RClass *etc = mrb_define_module_id(mrb, MRB_SYM(Etc));

  mrb_define_module_function_id(mrb, etc, MRB_SYM(nprocessors), mrb_etc_s_nprocessors, MRB_ARGS_NONE());
  mrb_define_module_function_id(mrb, etc, MRB_SYM(getlogin), mrb_etc_s_getlogin, MRB_ARGS_NONE());
#if defined(ETC_HAVE_PWD)
  mrb_define_module_function_id(mrb, etc, MRB_SYM(uname), mrb_etc_s_uname, MRB_ARGS_NONE());
  mrb_define_module_function_id(mrb, etc, MRB_SYM(getpwuid), mrb_etc_s_getpwuid, MRB_ARGS_OPT(1));
  mrb_define_module_function_id(mrb, etc, MRB_SYM(getpwnam), mrb_etc_s_getpwnam, MRB_ARGS_REQ(1));
  mrb_define_module_function_id(mrb, etc, MRB_SYM(getgrgid), mrb_etc_s_getgrgid, MRB_ARGS_OPT(1));
  mrb_define_module_function_id(mrb, etc, MRB_SYM(getgrnam), mrb_etc_s_getgrnam, MRB_ARGS_REQ(1));
#endif
}

void
mrb_picoruby_etc_gem_final(mrb_state *mrb)
{
}
