#ifdef picorb_NO_STDIO
# error picoruby-bin-picoruby conflicts 'picorb_NO_STDIO' in your build configuration
#endif

#include "picoruby.h"

#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <sys/stat.h>
#ifndef S_ISREG
#define S_ISREG(m) (((m) & S_IFMT) == S_IFREG)
#endif
#if !defined(_WIN32) && !defined(_WIN64)
#include <termios.h>
#include <unistd.h>

static struct termios orig_termios;

static void
restore_termios(void)
{
  tcsetattr(0, TCSANOW, &orig_termios);
}
#endif

#if defined(PICORB_VM_MRUBY)
#include <task.h>
#include <mruby/array.h>
#include <mruby/string.h>
#include <mruby/variable.h>

#define EXECUTABLE_NAME "picoruby"
struct RProc* read_irep(mrb_state *vm, const uint8_t *bin, size_t bufsize, uint8_t flags);

mrb_value mrb_load_irep_file(mrb_state *vm, FILE* fp);

#elif defined(PICORB_VM_MRUBYC)

#define EXECUTABLE_NAME "femtoruby"
#ifndef MAX_REGS_SIZE
#define MAX_REGS_SIZE 255
#endif

#endif /* PICORB_VM_MRUBYC */

#ifndef HEAP_SIZE
#define HEAP_SIZE (1024 * 6400)
#endif
static uint8_t vm_heap_static[HEAP_SIZE] __attribute__((aligned(8)));

/* The VM heap: HEAP_SIZE bytes built in, or the number of kilobytes in
 * PICORUBY_HEAP_SIZE when that is set, for a script that needs more
 * than a microcontroller would have. A build on the libc allocator
 * (mruby without estalloc) does not use this heap, so it ignores the
 * variable. */
static uint8_t *
vm_heap_alloc(size_t *size)
{
  *size = HEAP_SIZE;
#if defined(PICORB_VM_MRUBY) && !defined(PICORB_ALLOC_ESTALLOC)
  return vm_heap_static;
#else
  const char *env = getenv("PICORUBY_HEAP_SIZE");
  if (!env || !*env) return vm_heap_static;
#if defined(PICORB_VM_MRUBYC)
  /* mrbc_init() takes the size as an unsigned int */
  const unsigned long long max_kb = UINT_MAX / 1024;
#else
  const unsigned long long max_kb = SIZE_MAX / 1024;
#endif
  char *end;
  errno = 0;
  long kb = strtol(env, &end, 10);
  if (errno != 0 || end == env || *end != '\0' || kb <= 0 ||
      max_kb < (unsigned long long)kb) {
    fprintf(stderr, "PICORUBY_HEAP_SIZE=%s ignored: expected kilobytes (1..%llu)\n",
            env, max_kb);
    return vm_heap_static;
  }
  uint8_t *heap = (uint8_t *)malloc((size_t)kb * 1024);
  if (!heap) {
    fprintf(stderr, "PICORUBY_HEAP_SIZE=%s ignored: cannot allocate %ld KB\n", env, kb);
    return vm_heap_static;
  }
  *size = (size_t)kb * 1024;
  return heap;
#endif
}

#if defined(_WIN32) || defined(_WIN64)
# include <io.h> /* for setmode */
# include <fcntl.h>
#endif

#ifdef _WIN32
#include <stdlib.h>
#include <malloc.h>
#include <windows.h>

char*
picorb_utf8_from_locale(const char *str, int len)
{
  wchar_t* wcsp;
  char* mbsp;
  int mbssize, wcssize;

  if (len == 0)
    return strdup("");
  if (len == -1)
    len = (int)strlen(str);
  wcssize = MultiByteToWideChar(GetACP(), 0, str, len,  NULL, 0);
  wcsp = (wchar_t*) picorb_alloc(vm, (wcssize + 1) * sizeof(wchar_t));
  if (!wcsp)
    return NULL;
  wcssize = MultiByteToWideChar(GetACP(), 0, str, len, wcsp, wcssize + 1);
  wcsp[wcssize] = 0;

  mbssize = WideCharToMultiByte(CP_UTF8, 0, (LPCWSTR) wcsp, -1, NULL, 0, NULL, NULL);
  mbsp = (char*) picorb_alloc(vm, (mbssize + 1));
  if (!mbsp) {
    free(wcsp);
    return NULL;
  }
  mbssize = WideCharToMultiByte(CP_UTF8, 0, (LPCWSTR) wcsp, -1, mbsp, mbssize, NULL, NULL);
  mbsp[mbssize] = 0;
  free(wcsp);
  return mbsp;
}
#define picorb_utf8_free(vm,p) picorb_free(vm,p)
#else
#define picorb_utf8_from_locale(p, l) ((char*)(p))
#define picorb_utf8_free(vm,p)
#endif

struct _args {
  char *cmdline;
  const char *fname;
  picorb_bool mrbfile      : 1;
  picorb_bool check_syntax : 1;
  picorb_bool verbose      : 1;
  picorb_bool version      : 1;
  picorb_bool debug        : 1;
  int argc;
  char **argv;
  int libc;
  char **libv;
  int incc;       /* -I directories, for the front of $LOAD_PATH */
  char **incv;
};

struct options {
  int argc;
  char **argv;
  char *program;
  char *opt;
  char short_opt[2];
};

static void
picorb_show_version(void)
{
#if defined(PICORB_VM_MRUBY)
  printf("picoruby %s\n", picorb_version_with_build_info());
#elif defined(PICORB_VM_MRUBYC)
  printf("femtoruby %s\n", picorb_version_with_build_info());
#endif
}

static void
picorb_show_copyright(void)
{
  picorb_show_version();
  fprintf(stdout, EXECUTABLE_NAME " is a lightweight implementation of the Ruby language.\n");
  fprintf(stdout, EXECUTABLE_NAME " is based on " VM_NAME ".\n");
  fprintf(stdout, EXECUTABLE_NAME " is released under the MIT License.\n");
}

static void
usage(const char *name)
{
  static const char *const usage_msg[] = {
  "switches:",
  "-b           load and execute RiteBinary (vm) file",
  "-c           check syntax only",
  "-d           set debugging flags (set $DEBUG to true)",
  "-e 'command' one line of script",
  "-I directory prepend it to $LOAD_PATH (RUBYLIB's directories follow)",
  "-r library   require the library before executing your script",
  "-v           print version number, then run in verbose mode",
  "--verbose    run in verbose mode",
  "--version    print the version",
  "--copyright  print the copyright",
  NULL
  };
  const char *const *p = usage_msg;

  printf("Usage: %s [switches] [programfile] [arguments]\n", name);
  printf("  programfile can be comma-linked multiple files like `a.rb,b.rb,c.rb`\n");
  while (*p)
    printf("  %s\n", *p++);
}

/*
 * In order to be recognized as a `.vm` file, the following three points must be satisfied:
 * - File starts with "RITE"
 */
static picorb_bool
picorb_mrb_p(const char *path)
{
  FILE *fp;
  char buf[4];
  picorb_bool ret = FALSE;

  if ((fp = fopen(path, "rb")) == NULL) {
    return FALSE;
  }
  if (fread(buf, 1, sizeof(buf), fp) == sizeof(buf)) {
    if (memcmp(buf, "RITE", 4) == 0) {
      ret = TRUE;
    }
  }
  fclose(fp);
  return ret;
}

static void
options_init(struct options *opts, int argc, char **argv)
{
  opts->argc = argc;
  opts->argv = argv;
  opts->program = *argv;
  *opts->short_opt = 0;
}

static const char *
options_opt(struct options *opts)
{
  /* concatenated short options (e.g. `-cv`) */
  if (*opts->short_opt && *++opts->opt) {
   short_opt:
    opts->short_opt[0] = *opts->opt;
    opts->short_opt[1] = 0;
    return opts->short_opt;
  }

  while (++opts->argv, --opts->argc) {
    opts->opt = *opts->argv;

    /*  not start with `-`  || `-` */
    if (opts->opt[0] != '-' || !opts->opt[1]) return NULL;

    if (opts->opt[1] == '-') {
      /* `--` */
      if (!opts->opt[2]) {
        opts->argv++, opts->argc--;
        return NULL;
      }
      /* long option */
      opts->opt += 2;
      *opts->short_opt = 0;
      return opts->opt;
    }
    else {
      /* short option */
      opts->opt++;
      goto short_opt;
    }
  }
  return NULL;
}

static const char *
options_arg(struct options *opts)
{
  if (*opts->short_opt && opts->opt[1]) {
    /* concatenated short option and option argument (e.g. `-rLIBRARY`) */
    *opts->short_opt = 0;
    return opts->opt + 1;
  }
  --opts->argc, ++opts->argv;
  return opts->argc ? *opts->argv : NULL;
}

static char *
dup_arg_item(void *vm, const char *item)
{
  size_t buflen = strlen(item) + 1;
  char *buf = (char*)picorb_alloc(vm, buflen);
  memcpy(buf, item, buflen);
  return buf;
}

/* Put dir at the front of $LOAD_PATH, which picoruby-require defines; a
 * build without it has no load path to add to, and the option is kept. */
static void
load_path_unshift(void *vm, const char *dir)
{
#if defined(PICORB_VM_MRUBY)
  mrb_state *mrb = (mrb_state*)vm;
  mrb_value lp = mrb_gv_get(mrb, mrb_intern_lit(mrb, "$LOAD_PATH"));
  if (!mrb_array_p(lp)) return;
  mrb_ary_unshift(mrb, lp, mrb_str_new_cstr(mrb, dir));
#elif defined(PICORB_VM_MRUBYC)
  mrbc_value *lp = mrbc_get_global(mrbc_str_to_symid("$LOAD_PATH"));
  if (lp == NULL || lp->tt != MRBC_TT_ARRAY) return;
  mrbc_value str = mrbc_string_new_cstr((mrbc_vm*)vm, dir);
  mrbc_array_unshift(lp, &str);
#endif
}

#ifndef PATH_MAX
#define PATH_MAX 4096
#endif

#if defined(_WIN32) || defined(_WIN64)
#define LOAD_PATH_SEP ';'
#else
#define LOAD_PATH_SEP ':'
#endif

/* An -I directory as ruby(1) puts it on the load path: one that starts with
 * "./" as it is, any other made absolute against the current directory (a
 * leading "~" is HOME), with "." and ".." resolved and repeated slashes
 * folded, so that a Dir.chdir in the script does not lose it. Answers a
 * buffer for the caller to free, or NULL to take the directory as it is
 * (Windows, "~user", no current directory). */
static char *
expand_include_dir(void *vm, const char *dir)
{
#if defined(_WIN32) || defined(_WIN64)
  (void)vm; (void)dir;
  return NULL;
#else
  const char *base = NULL;
  const char *rest = dir;
  char cwd[PATH_MAX];

  if (dir[0] == '.' && dir[1] == '/') return NULL;
  if (dir[0] == '~') {
    if (dir[1] != '\0' && dir[1] != '/') return NULL;
    base = getenv("HOME");
    if (base == NULL || base[0] != '/') return NULL;
    rest = dir + 1;
  }
  else if (dir[0] != '/') {
    if (getcwd(cwd, sizeof(cwd)) == NULL) return NULL;
    base = cwd;
  }

  size_t base_len = base ? strlen(base) : 0;
  size_t rest_len = strlen(rest);
  char *joined = (char*)picorb_alloc(vm, base_len + rest_len + 2);
  if (base) memcpy(joined, base, base_len);
  joined[base_len] = '/';
  memcpy(joined + base_len + 1, rest, rest_len + 1);

  /* Resolve in place: out never passes in. */
  char *out = joined;
  const char *in = joined;
  while (*in) {
    while (*in == '/') in++;
    const char *seg = in;
    while (*in && *in != '/') in++;
    size_t seg_len = (size_t)(in - seg);
    if (seg_len == 0 || (seg_len == 1 && seg[0] == '.')) continue;
    if (seg_len == 2 && seg[0] == '.' && seg[1] == '.') {
      while (joined < out && out[-1] != '/') out--;
      if (joined < out) out--;
      continue;
    }
    *out++ = '/';
    memmove(out, seg, seg_len);
    out += seg_len;
  }
  if (out == joined) *out++ = '/';
  *out = '\0';
  return joined;
#endif
}

/* Put each directory of a LOAD_PATH_SEP-separated list at the front of
 * $LOAD_PATH, from the last one, so that the list keeps its order; empty
 * entries are skipped, as ruby(1) skips them. */
static void
load_path_unshift_list(void *vm, const char *list, int expand)
{
  size_t len = strlen(list);
  char *buf = (char*)picorb_alloc(vm, len + 1);
  memcpy(buf, list, len + 1);
  char *end = buf + len;
  while (buf < end) {
    char *start = end;
    while (buf < start && start[-1] != LOAD_PATH_SEP) start--;
    *end = '\0';
    if (*start) {
      char *expanded = expand ? expand_include_dir(vm, start) : NULL;
      load_path_unshift(vm, expanded ? expanded : start);
      if (expanded) picorb_free(vm, expanded);
    }
    end = buf < start ? start - 1 : buf;
  }
  picorb_free(vm, buf);
}

/* As ruby(1) has it: -I directories come first, expanded, then RUBYLIB's as
 * they are written, then what the build put there. */
static void
load_path_setup(void *vm, struct _args *args)
{
  const char *rubylib = getenv("RUBYLIB");
  if (rubylib && *rubylib) load_path_unshift_list(vm, rubylib, 0);
  for (int i = args->incc - 1; 0 <= i; i--) {
    load_path_unshift_list(vm, args->incv[i], 1);
  }
}

static int
parse_args(void *vm, int argc, char **argv, struct _args *args)
{
  static const struct _args args_zero = { 0 };
  struct options opts[1];
  const char *opt, *item;

  *args = args_zero;
  options_init(opts, argc, argv);
  while ((opt = options_opt(opts))) {
    if (strcmp(opt, "b") == 0) {
      args->mrbfile = TRUE;
    }
    else if (strcmp(opt, "c") == 0) {
      args->check_syntax = TRUE;
    }
    else if (strcmp(opt, "d") == 0) {
      args->debug = TRUE;
    }
    else if (strcmp(opt, "e") == 0) {
      if ((item = options_arg(opts))) {
        if (!args->cmdline) {
          args->cmdline = dup_arg_item(vm, item);
        }
        else {
          size_t cmdlinelen;
          size_t itemlen;

          cmdlinelen = strlen(args->cmdline);
          itemlen = strlen(item);
          args->cmdline = (char*)picorb_realloc(vm, args->cmdline, cmdlinelen + itemlen + 2);
          args->cmdline[cmdlinelen] = '\n';
          memcpy(args->cmdline + cmdlinelen + 1, item, itemlen + 1);
        }
      }
      else {
        fprintf(stderr, "%s: No code specified for -e\n", opts->program);
        return EXIT_FAILURE;
      }
    }
    else if (strcmp(opt, "h") == 0) {
      usage(opts->program);
      exit(EXIT_SUCCESS);
    }
    else if (strcmp(opt, "I") == 0) {
      if ((item = options_arg(opts))) {
        if (args->incc == 0) {
          args->incv = (char**)picorb_alloc(vm, sizeof(char*));
        }
        else {
          args->incv = (char**)picorb_realloc(vm, args->incv, sizeof(char*) * (args->incc + 1));
        }
        args->incv[args->incc++] = dup_arg_item(vm, item);
      }
      else {
        fprintf(stderr, "%s: No directory specified for -I\n", opts->program);
        return EXIT_FAILURE;
      }
    }
    else if (strcmp(opt, "r") == 0) {
      if ((item = options_arg(opts))) {
        if (args->libc == 0) {
          args->libv = (char**)picorb_alloc(vm, sizeof(char*));
        }
        else {
          args->libv = (char**)picorb_realloc(vm, args->libv, sizeof(char*) * (args->libc + 1));
        }
        args->libv[args->libc++] = dup_arg_item(vm, item);
      }
      else {
        fprintf(stderr, "%s: No library specified for -r\n", opts->program);
        return EXIT_FAILURE;
      }
    }
    else if (strcmp(opt, "v") == 0) {
      if (!args->verbose) {
        picorb_show_version();
        args->version = TRUE;
      }
      args->verbose = TRUE;
    }
    else if (strcmp(opt, "version") == 0) {
      picorb_show_version();
      exit(EXIT_SUCCESS);
    }
    else if (strcmp(opt, "verbose") == 0) {
      args->verbose = TRUE;
    }
    else if (strcmp(opt, "copyright") == 0) {
      picorb_show_copyright();
      exit(EXIT_SUCCESS);
    }
    else {
      fprintf(stderr, "%s: invalid option %s%s (-h will show valid options)\n",
              opts->program, opt[1] ? "--" : "-", opt);
      return EXIT_FAILURE;
    }
  }

  argc = opts->argc; argv = opts->argv;
  if (args->cmdline == NULL) {
    if (*argv == NULL) {
      if (args->version) exit(EXIT_SUCCESS);
      args->cmdline = (char *)"-";
      args->fname = "-";
    }
    else {
      args->fname = *argv;
      args->cmdline = argv[0];
      argc--; argv++;
    }
  }
  args->argv = (char **)picorb_alloc(vm, sizeof(char*) * (argc + 1));
  memcpy(args->argv, argv, (argc+1) * sizeof(char*));
  args->argc = argc;

  return EXIT_SUCCESS;
}

static void
cleanup(mrb_state *vm, struct _args *args)
{
  if (!args->fname)
    picorb_free(vm, args->cmdline);
  picorb_free(vm, args->argv);
  if (args->incc) {
    while (args->incc--) {
      picorb_free(vm, args->incv[args->incc]);
    }
    picorb_free(vm, args->incv);
  }
  if (args->libc) {
    while (args->libc--) {
      picorb_free(vm, args->libv[args->libc]);
    }
    picorb_free(vm, args->libv);
  }
#if defined(PICORB_VM_MRUBY)
  mrb_close(vm);
#elif defined(PICORB_VM_MRUBYC)
  (void)vm;
#endif
}

static void
picorb_print_error(mrb_state *vm)
{
#if defined(PICORB_VM_MRUBY)
  mrb_print_error(vm);
#elif defined(PICORB_VM_MRUBYC)
  //TODO
#endif
}

static void
picorb_print_diagnostics(mrc_ccontext *cc, const char *cmdline, picorb_bool verbose)
{
  if (cc->diagnostic_list) {
    mrc_diagnostic_list *d = cc->diagnostic_list;
    while (d) {
      if (verbose || d->code == MRC_PARSER_ERROR || d->code == MRC_GENERATOR_ERROR) {
        const char *filename = d->filename ? d->filename : (cc->filename_table ? cc->filename_table[0].filename : cmdline);
        fprintf(stderr, "%s:%d:%d: %s\n", filename, d->line, d->column, d->message);
      }
      d = d->next;
    }
  }
}

#if defined(PICORB_VM_MRUBY)
/* The program has ended raising `vm->exc`: report it unless it is a
   SystemExit, and answer the exit status. `vm->exc` is left set, so that
   the Kernel#at_exit blocks, which run as the state is closed, see it as
   `$!`. */
static int
program_end(mrb_state *vm)
{
  if (MRB_EXC_EXIT_P(vm->exc)) {
    return MRB_EXC_EXIT_STATUS(vm, vm->exc);
  }
  picorb_print_error(vm);
  return EXIT_FAILURE;
}

static int /* macro needs `mrb` */
mrb_lib_run(mrc_ccontext *cc, mrc_irep *irep)
{
  mrc_resolve_intern(cc, irep);
  mrb_state *mrb = cc->mrb;
  struct RClass *target = mrb->object_class;
  struct RProc *proc = mrb_proc_new(mrb, (mrb_irep *)irep);
  proc->c = NULL;
  if (mrb->c->cibase && mrb->c->cibase->proc == proc->upper) {
    proc->upper = NULL;
  }
  MRB_PROC_SET_TARGET_CLASS(proc, target);
  if (mrb->c->ci) {
    mrb_vm_ci_target_class_set(mrb->c->ci, target);
  }
  mrb_value v = mrb_top_run(mrb, proc, mrb_top_self(mrb), 1);
  if (mrb->exc) {
    if (MRB_EXC_EXIT_P(mrb->exc)) {
      /* closing the state runs the at_exit blocks */
      int status = MRB_EXC_EXIT_STATUS(mrb, mrb->exc);
      mrb_close(mrb);
      exit(status);
    }
    if (!mrb_undef_p(v)) {
      picorb_print_error(mrb);
    }
    return EXIT_FAILURE;
  }
  return EXIT_SUCCESS;
}

#elif defined(PICORB_VM_MRUBYC)

static picorb_bool
picorb_undef_p(picorb_value *v)
{
  if (!v) return TRUE;
  return v->tt == MRBC_TT_EMPTY;
}

static int
mrbc_lib_run(mrbc_vm *vm, uint8_t *vm_code)
{
  if (mrbc_load_mrb(vm, vm_code) != 0) {
    fprintf(stderr, "mrbc_load_mrb failed\n");
    return EXIT_FAILURE;
  }
  mrbc_vm_begin(vm);
  mrbc_vm_run(vm);
  int status = mrbc_israised(vm) ? EXIT_FAILURE : EXIT_SUCCESS;
  mrbc_vm_end(vm);   /* prints the exception, if any */
  return status;
}
#endif

/* Whether path names a regular file: -r loads such a path as it is */
static picorb_bool
regular_file_p(const char *path)
{
  struct stat st;
  return stat(path, &st) == 0 && S_ISREG(st.st_mode);
}

/* `require "name"` as source, the name escaped for a double-quoted
 * literal; the caller frees it */
static char *
require_source(void *vm, const char *name)
{
  static const char head[] = "require \"";
  size_t len = strlen(name);
  char *src = (char*)picorb_alloc(vm, sizeof(head) + len * 2 + 2);
  char *q = src;
  memcpy(q, head, sizeof(head) - 1);
  q += sizeof(head) - 1;
  for (size_t i = 0; i < len; i++) {
    char c = name[i];
    if (c == '"' || c == '\\' || c == '#') *q++ = '\\';
    *q++ = c;
  }
  *q++ = '"';
  *q = '\0';
  return src;
}

#if defined(PICORB_VM_MRUBYC)
/* The file require would load for name, searched as picoruby-require's
 * require searches: name itself when absolute, the working directory for
 * ./ and ../, else each $LOAD_PATH directory, with .mrb then .rb unless
 * name has one. A buffer for the caller to free, or NULL. On mruby/c a
 * file run before the scheduler starts cannot require from the load path
 * itself, so -r finds the file here and loads it as a file. */
static char *
load_path_find(mrbc_vm *vm, const char *name)
{
  static const char *const both[] = { ".mrb", ".rb", NULL };
  static const char *const none[] = { "", NULL };
  size_t len = strlen(name);
  const char *const *exts = both;
  if ((4 <= len && strcmp(name + len - 3, ".rb") == 0) ||
      (5 <= len && strcmp(name + len - 4, ".mrb") == 0)) {
    exts = none;
  }
  mrbc_value *lp = NULL;
  int dirc = 1;
  if (name[0] != '/' && strncmp(name, "./", 2) != 0 && strncmp(name, "../", 3) != 0) {
    lp = mrbc_get_global(mrbc_str_to_symid("$LOAD_PATH"));
    if (lp == NULL || lp->tt != MRBC_TT_ARRAY) return NULL;
    dirc = (int)mrbc_array_size(lp);
  }
  for (int d = 0; d < dirc; d++) {
    const char *dir = "";
    if (lp) {
      mrbc_value *v = &lp->array->data[d];
      if (v->tt != MRBC_TT_STRING) continue;
      dir = (const char *)v->string->data;
    }
    for (int e = 0; exts[e]; e++) {
      size_t size = strlen(dir) + 1 + len + strlen(exts[e]) + 1;
      char *path = (char *)picorb_alloc(vm, size);
      if (dir[0]) {
        snprintf(path, size, "%s/%s%s", dir, name, exts[e]);
      }
      else {
        snprintf(path, size, "%s%s", name, exts[e]);
      }
      if (regular_file_p(path)) return path;
      picorb_free(vm, path);
    }
  }
  return NULL;
}

/* Record a file -r loaded in $LOADED_FEATURES under the absolute path
 * require on mruby/c records (File.expand_path's: links kept), so that a
 * later require of it does not load it again */
static void
loaded_features_push(mrbc_vm *vm, const char *path)
{
  mrbc_value *lf = mrbc_get_global(mrbc_str_to_symid("$LOADED_FEATURES"));
  if (lf == NULL || lf->tt != MRBC_TT_ARRAY) return;
  char *expanded = NULL;
#if !defined(_WIN32) && !defined(_WIN64)
  if (path[0] == '/') {
    expanded = expand_include_dir(vm, path);
  }
  else {
    char cwd[PATH_MAX];
    if (getcwd(cwd, sizeof(cwd))) {
      size_t size = strlen(cwd) + 1 + strlen(path) + 1;
      char *joined = (char *)picorb_alloc(vm, size);
      snprintf(joined, size, "%s/%s", cwd, path);
      expanded = expand_include_dir(vm, joined);
      picorb_free(vm, joined);
    }
  }
#endif
  mrbc_value str = mrbc_string_new_cstr(vm, expanded ? expanded : path);
  mrbc_array_push(lf, &str);
  if (expanded) picorb_free(vm, expanded);
}
#endif

static mrc_irep *
picorb_load_rb_file_cxt(mrc_ccontext *cc, const char *fname, uint8_t **source, picorb_bool verbose)
{
  char *filenames[2];
  filenames[0] = (char *)fname;
  filenames[1] = NULL;
  mrc_irep *irep = mrc_load_file_cxt(cc, (const char **)filenames, source);
  if (irep == NULL) {
    picorb_print_diagnostics(cc, fname, verbose);
  }
  return irep;
}

#if defined(PICORB_VM_MRUBY)
extern MRC_THREAD_LOCAL mrb_state *global_mrb; /* defined in mruby-compiler (ccontext.c) */
#else
mrb_state *global_mrb = NULL;
#endif

int
main(int argc, char **argv)
{
  mrb_state *vm = NULL;
#if !defined(_WIN32) && !defined(_WIN64)
  if (isatty(0)) {
    tcgetattr(0, &orig_termios);
    atexit(restore_termios);
  }
#endif
  size_t vm_heap_size;
  uint8_t *vm_heap = vm_heap_alloc(&vm_heap_size);
  picorb_vm_init(vm_heap, vm_heap_size);

  int n = -1;
  struct _args args;
  picorb_value ARGV;
  mrc_irep *irep = NULL;

  n = parse_args(vm, argc, argv, &args);
  if (n == EXIT_FAILURE || (args.cmdline == NULL)) {
    cleanup(vm, &args);
    return n;
  }

  int ai = picorb_gc_arena_save(vm);

  ARGV = picorb_array_new(vm, args.argc);
  for (int i = 0; i < args.argc; i++) {
    char* utf8 = picorb_utf8_from_locale(args.argv[i], -1);
    if (utf8) {
      picorb_value str = picorb_string_new(vm, utf8, strlen(utf8));
      picorb_array_push(vm, ARGV, str);
      picorb_utf8_free(vm, utf8);
    }
  }
  picorb_define_const(vm, "ARGV", ARGV);
  picorb_value debug = picorb_bool_value(args.debug);
  picorb_define_global_const(vm, "$DEBUG", debug);

  load_path_setup(vm, &args);

  /* Set $0 */
  const char *cmdline;
  if (args.fname) {
    cmdline = args.cmdline ? args.cmdline : "-";
  }
  else {
    cmdline = "-e";
  }
  picorb_value cmd = picorb_string_new(vm, cmdline, strlen(cmdline));
  picorb_gv_set(vm, "$0", cmd);

  uint8_t *source = NULL;

  /* Load libraries */
#if defined(PICORB_VM_MRUBY)
#elif defined(PICORB_VM_MRUBYC)
  uint8_t *lib_mrb_list[args.libc];
  int lib_mrb_list_size = 0;
#endif

  mrc_ccontext *cc = mrc_ccontext_new(vm);
  if (args.verbose)
    cc->dump_result = TRUE;
  if (args.check_syntax)
    cc->no_exec = TRUE;

#if defined(PICORB_VM_MRUBYC)
  /* Kernel#puts, #gets etc. for PicoRuby. Required, not only loaded: the C
   * methods that #gets calls come with it, and `require "machine"` in a
   * script does not load the Ruby part again. */
  picoruby_require(vm, "machine");
#endif

  for (int i = 0; i < args.libc; i++) {
    const char *lib = args.libv[i];
    irep = NULL;
    uint8_t *vm_code = NULL;
    /* As ruby(1) has it, -r name is `require "name"`, so that -I, RUBYLIB
     * and the built-in libraries answer it; an argument that names a file
     * here is loaded from that file, as before */
#if defined(PICORB_VM_MRUBY)
    picorb_bool by_require = !regular_file_p(lib);
    /* Whether lib came by require's search: an error in it stops the
     * program. On mruby/c, a file found on $LOAD_PATH is loaded as a file
     * (by_require is FALSE there), and it counts too. */
    picorb_bool required = by_require;
#elif defined(PICORB_VM_MRUBYC)
    if (picoruby_require(vm, lib)) {
      /* built-in library */
      continue;
    }
    picorb_bool by_require = FALSE;
    picorb_bool required = FALSE;
    char *found = NULL;
    if (!regular_file_p(lib)) {
      found = load_path_find(vm, lib);
      if (found == NULL) {
        fprintf(stderr, "%s: cannot load such file -- %s (LoadError)\n", *argv, lib);
        mrc_ccontext_free(cc);
        cleanup(vm, &args);
        exit(EXIT_FAILURE);
      }
      lib = found;
      required = TRUE;
    }
#endif

    if (by_require) {
      char *src = require_source(vm, lib);
      const uint8_t *p = (const uint8_t *)src;
      mrc_ccontext_filename(cc, "-r");
      irep = mrc_load_string_cxt(cc, &p, strlen(src));
      /* the irep's names point into the source until it has run: freed
       * with a file's source below */
      source = (uint8_t *)src;
      if (irep == NULL) {
        picorb_print_diagnostics(cc, "-r", args.verbose);
        mrc_ccontext_free(cc);
        cleanup(vm, &args);
        exit(EXIT_FAILURE);
      }
    }
    else if (access(lib, R_OK) != 0) {
      fprintf(stderr, "%s: Cannot open library file: %s\n", *argv, lib);
      mrc_ccontext_free(cc);
      cleanup(vm, &args);
      exit(EXIT_FAILURE);
    }
    else {
      mrc_ccontext_filename(cc, lib);
    }

    if (by_require) {
      /* compiled above */
    }
    else if (picorb_mrb_p(lib)) {
      FILE *fp = fopen(lib, "rb");
      if (fp == NULL) {
        fprintf(stderr, "%s: Cannot open file: %s\n", *argv, lib);
        mrc_ccontext_free(cc);
        cleanup(vm, &args);
        exit(EXIT_FAILURE);
      }
      fseek(fp, 0, SEEK_END);
      size_t size = ftell(fp);
      fseek(fp, 0, SEEK_SET);
      vm_code = (uint8_t *)picorb_alloc(vm, size);
      if (fread(vm_code, 1, size, fp) != size) {
        fprintf(stderr, "cannot read file: %s\n", lib);
        exit(EXIT_FAILURE);
      }
      fclose(fp);
    }
    else {
      irep = picorb_load_rb_file_cxt(cc, lib, &source, args.verbose);
    }

    if (irep) {
      size_t vm_code_size = 0;
      int result;
      result = mrc_dump_irep(cc, irep, 0, &vm_code, &vm_code_size);
      if (result != MRC_DUMP_OK) {
        fprintf(stderr, "irep dump error: %d\n", result);
        exit(EXIT_FAILURE);
      }
    }

    if (vm_code) {
#if defined(PICORB_VM_MRUBY)
      n = mrb_lib_run(cc, irep);
      mrb_vm_ci_env_clear(vm, vm->c->cibase);
      // TODO GC irep
#elif defined(PICORB_VM_MRUBYC)
      lib_mrb_list[lib_mrb_list_size++] = vm_code;
      n = mrbc_lib_run(vm, vm_code);
      if (irep) mrc_irep_free(cc, irep);
#endif
      mrc_ccontext_cleanup_local_variables(cc);
      /* a library that cannot be required stops the program, as in ruby(1);
       * the error is printed already */
      if (required && n != EXIT_SUCCESS) {
        mrc_ccontext_free(cc);
        cleanup(vm, &args);
        exit(EXIT_FAILURE);
      }
    }
#if defined(PICORB_VM_MRUBYC)
    if (found) {
      loaded_features_push(vm, found);
      picorb_free(vm, found);
    }
#endif
    if (source) {
      // TODO refactor
      picorb_free(vm, source);
      source = NULL;
    }
  }

  /*
   * [tasks]
   * args.fname possibly looks like `a.rb,b.rb,c.rb` (comma separated file names)
   */
  int taskc = 1;
  if (args.fname) {
    for (int i = 0; args.fname[i]; i++) {
      if (args.fname[i] == ',') {
        taskc++;
      }
    }
  }
  else {
    /* -e option */
  }

  int tcb_list_size = 0;
#if defined(PICORB_VM_MRUBY)
  mrb_value tcb_list[taskc];
#elif defined(PICORB_VM_MRUBYC)
  uint8_t *task_mrb_list[taskc];
  int tasks_mrb_list_size = 0;
  mrbc_tcb *tcb_list[taskc];
#endif

  char *fnames[taskc];
  char *token = strtok((char *)cmdline, ",");
  int index = 0;
  while (token != NULL) {
    fnames[index] = picorb_alloc(vm, strlen(token) + 1);
    if (fnames[index] == NULL) {
      fprintf(stderr, "Failed to allocate memory");
      exit(EXIT_FAILURE);
    }
    strcpy(fnames[index], token);
    { /* If fnames[index] starts with "~/", replace it with absolute path
       * This happens when 1 < taskc
       *   User inputs : `ruby ~/a.rb,~/b.rb`
       *   Program gets: `ruby /home/USER/a.rb,~/b.rb`
       */
      if (fnames[index][0] == '~' && fnames[index][1] == '/') {
        char *home = getenv("HOME");
        if (home == NULL) {
          fprintf(stderr, "Failed to get HOME environment variable. You cannot use '~/' to specify a file path\n");
          exit(EXIT_FAILURE);
        }
        if (home) {
          char *tmp = picorb_alloc(vm, strlen(home) + strlen(fnames[index]) + 1);
          if (tmp) {
            strcpy(tmp, home);
            strcat(tmp, fnames[index] + 1);
            picorb_free(vm, fnames[index]);
            fnames[index] = tmp;
          }
        }
      }
    }
    token = strtok(NULL, ",");
    index++;
  }

  uint8_t *vm_code;
  size_t vm_code_size;
  for (int i = 0; i < taskc; i++) {
    /* set program file name */
    if (args.verbose) cc->dump_result = TRUE;
    if (args.check_syntax) cc->no_exec = TRUE;
    mrc_ccontext_filename(cc, fnames[i]);

    vm_code = NULL;
    vm_code_size = 0;
    irep = NULL;

    /* Load program */
    if (args.mrbfile || picorb_mrb_p(fnames[i])) {
      FILE *fp = fopen(fnames[i], "rb");
      if (fp == NULL) {
        fprintf(stderr, "cannot open file: %s\n", fnames[i]);
        exit(EXIT_FAILURE);
      }
      fseek(fp, 0, SEEK_END);
      vm_code_size = ftell(fp);
      fseek(fp, 0, SEEK_SET);
      vm_code = (uint8_t *)picorb_alloc(vm, vm_code_size);
      if (fread(vm_code, 1, vm_code_size, fp) != vm_code_size) {
        fprintf(stderr, "cannot read file: %s\n", fnames[i]);
        exit(EXIT_FAILURE);
      }
      fclose(fp);
    }
    else if (args.fname) {
      // TODO refactor
      source = picorb_alloc(vm, sizeof(uint8_t) * 2);
      source[0] = 0x0;
      source[1] = 0x0;
      irep = picorb_load_rb_file_cxt(cc, fnames[i], &source, args.verbose);
      if (irep == NULL) {
        exit(EXIT_FAILURE);
      }
    }
    else {
      char* utf8 = picorb_utf8_from_locale(args.cmdline, -1);
      if (!utf8) abort();
      irep = mrc_load_string_cxt(cc, (const uint8_t **)&utf8, strlen(utf8));
      if (irep == NULL) {
        picorb_print_diagnostics(cc, "-e", args.verbose);
        exit(EXIT_FAILURE);
      }
      picorb_utf8_free(vm, utf8);
    }

    mrc_assert((vm_code && !irep) || (!vm_code && irep));

#if defined(PICORB_VM_MRUBY)
    if (!irep) {
      irep = mrb_read_irep(vm, vm_code);
    }
    mrb_value name = mrb_str_new_cstr(vm, "main");
    mrb_value task = mrc_create_task(cc, irep, name, mrb_nil_value(), mrb_obj_value(vm->top_self));
    if (mrb_nil_p(task)) {
      fprintf(stderr, "mrc_create_task failed\n");
      exit(EXIT_FAILURE);
    }
    tcb_list[tcb_list_size++] = task;
    /* The task's proc holds the irep now; mrc_irep_free() would free it
       while procs made from it still run, as at_exit blocks do. */
    mrb_irep_decref(vm, (mrb_irep *)irep);
#elif defined(PICORB_VM_MRUBYC)
    if (!vm_code) {
      int result;
      result = mrc_dump_irep(cc, irep, 0, &vm_code, &vm_code_size);
      if (result != MRC_DUMP_OK) {
        fprintf(stderr, "irep dump error: %d\n", result);
        exit(EXIT_FAILURE);
      }
    }
    task_mrb_list[tasks_mrb_list_size++] = vm_code;
    if (irep) mrc_irep_free(cc, irep);
    if (source) mrc_free(cc, source);

    mrbc_tcb *tcb = mrbc_create_task(vm_code, NULL);
    if (!tcb) {
      fprintf(stderr, "mrbc_create_task failed\n");
      exit(EXIT_FAILURE);
    }
    tcb_list[tcb_list_size++] = tcb;
#endif

#if defined(PICORB_VM_MRUBY)
#elif defined(PICORB_VM_MRUBYC)
#endif

    if (args.check_syntax) {
      printf("Syntax OK: %s\n", fnames[i]);
    }
  }

  /* run tasks */
  if (!args.check_syntax) {
#if defined(PICORB_VM_MRUBY)
    mrb_task_run(vm);
    mrb_vm_ci_env_clear(vm, vm->c->cibase);
    n = EXIT_SUCCESS;
    if (vm->exc) {
      n = program_end(vm);
    }
    for (int i = 0; i < tcb_list_size && !(vm->exc && MRB_EXC_EXIT_P(vm->exc)); i++) {
      mrb_value result = mrb_task_value(vm, tcb_list[i]);
      if (mrb_exception_p(result)) {
        vm->exc = mrb_obj_ptr(result);
        n = program_end(vm);
      }
    }
    if (source) mrc_free(cc, source);
#elif defined(PICORB_VM_MRUBYC)
    if (mrbc_run() != 0) {
      if (!picorb_undef_p(NULL)) {
        picorb_print_error(vm);
      }
      n = EXIT_FAILURE;
    }
#endif
    else if (args.check_syntax) {
      puts("Syntax OK");
    }
  }

  picorb_gc_arena_restore(vm, ai);
  mrc_ccontext_free(cc);

  for (int i = 0; i < taskc; i++)
    picorb_free(vm, fnames[i]);
#if defined(PICORB_VM_MRUBY)
  for (int i = 0; i < tcb_list_size; i++)
    mrb_gc_unregister(vm, tcb_list[i]);
#elif defined(PICORB_VM_MRUBYC)
  for (int i = 0; i < lib_mrb_list_size; i++)
    picorb_free(vm, lib_mrb_list[i]);
  for (int i = 0; i < tasks_mrb_list_size; i++)
    picorb_free(vm, task_mrb_list[i]);
  for (int i = 0; i < tcb_list_size; i++)
    mrbc_vm_close(&tcb_list[i]->vm);
#endif
  cleanup(vm, &args);

  return n;
}
