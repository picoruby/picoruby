/* regex_engine.h -- the regex engine's seam.
 *
 * The host compiles a pattern with regex_compile_words and runs the
 * program with regex_exec. The compiler and the backtracker need
 * regex_malloc, regex_realloc and regex_free, which the host supplies;
 * the Pike VM needs nothing. This header depends on the C library
 * only. */
#ifndef REGEX_ENGINE_H
#define REGEX_ENGINE_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#define REGEX_ICASE  1u   /* ASCII-only case folding ("i") */
#define REGEX_DOTALL 2u   /* `.` also matches a newline ("m") */
#define REGEX_EXTENDED 4u /* whitespace and # comments in the pattern
                             are not part of it ("x"); compile only */
#define REGEX_BYTES 8u    /* the pattern is read by byte: a byte past 0x7F
                             is one unit and \xHH is the byte HH; \u is an
                             error ("n"); compile only */
#define REGEX_HAS_HIGH 16u /* set in the program's flags by the compiler,
                              never passed: the pattern spelled a byte,
                              character or escape past 0x7F */
#define REGEX_HAS_KEEP 32u /* likewise: the pattern has a \K, so a match may
                              start behind the place where it was found */

/* The flags prog was compiled with, REGEX_HAS_HIGH included */
int regex_prog_flags(const uint32_t *prog);

/* The capture groups a pattern may have, group 0 included. A build with
 * the memory for more may raise it, to 64 at most; a host sizes the
 * capture arrays it hands regex_exec by it. */
#ifndef REGEX_MAX_GROUPS
#define REGEX_MAX_GROUPS 16
#endif

/* "imx" -> bits; -1 on a letter that is not a flag */
int regex_flag_bits(const char *flags, size_t len);

/* Compile a pattern to program words (regex_malloc'd; the caller frees
 * with regex_free). NULL on a bad pattern, with *err naming the reason
 * and *err_at the byte offset in the pattern where it was found. An
 * allocation failure is the error "out of memory" at offset 0. The
 * words are position independent: a copy in flash runs as well. */
uint32_t *regex_compile_words(const uint8_t *src, size_t len, int flags,
                                 size_t *nwords, const char **err,
                                 size_t *err_at);

/* The name of capture group group in prog, as the bytes and their
 * count in *len, or NULL when the group has no name. Groups are
 * numbered as regex_exec reports them: with a named group in the
 * pattern, the named groups are 1..n and plain (...) do not capture. */
const uint8_t *regex_group_name(const uint32_t *prog, int group, size_t *len);

/* The words of scratch one regex_exec over prog needs. A loop
 * over many matches of the same program allocates it once. */
size_t regex_scratch_words(const uint32_t *prog);

/* Leftmost-first search of s[0..len) from byte offset start. On a
 * match, out[] holds prog's 2 * groups capture positions as byte
 * offsets, [b0, e0, b1, e1, ...], -1 for a group that did not take
 * part; out needs prog[1] slots. first_only stops at the first thread
 * that reaches MATCH, which is enough for a yes/no answer; the
 * positions are then not the leftmost-first ones. scratch is
 * regex_scratch_words(prog) words; its content on entry does not
 * matter, and its first word then holds what regex_exec_error reports.
 * The Pike VM allocates nothing. It recurses only to test a
 * lookaround, one level per nesting depth, at most 4 deep. A pattern with a
 * backreference or \X runs on a backtracker instead: that one takes its
 * stack from regex_realloc (freed before it returns) and nests a C
 * call per lookaround level. bytes steps s one byte at a time, whatever
 * prog was compiled with; otherwise s is read as UTF-8. */
bool regex_exec(const uint32_t *prog, const uint8_t *s, size_t len,
                   size_t start, int32_t *out, bool first_only, bool bytes,
                   uint32_t *scratch);

/* regex_exec, which with anchored tries a match at start only, as a
 * pattern that begins with \A or \G does. */
bool regex_exec_at(const uint32_t *prog, const uint8_t *s, size_t len,
                   size_t start, int32_t *out, bool first_only, bool bytes,
                   bool anchored, uint32_t *scratch);

/* Why the last regex_exec of prog on scratch found no match, when it
 * could not give the right answer: a recursive subexpression call that
 * the input nests deeper than the program unrolls it, or a
 * backtracking search that passed its step or stack limit or ran out
 * of memory. NULL when the search simply did not match. */
const char *regex_exec_error(const uint32_t *prog, const uint32_t *scratch);

/* The end of the extended grapheme cluster (UAX #29) that starts at
 * byte offset pos of s, pos < len. bytes says how the subject is read,
 * as for regex_exec. The engine has no Unicode tables of its own: \X
 * calls the function that regex_set_grapheme_end set. */
typedef size_t (*regex_grapheme_end_fn)(const uint8_t *s, size_t len,
                                        size_t pos, bool bytes);

/* Sets the function that \X uses. Until it is set, \X does not
 * compile ("unsupported escape"). A pattern with \X runs on the
 * backtracker, as one with a backreference does. Set it before any
 * pattern compiles, at startup. Each byte of a cluster that \X reads
 * counts as a step against the step limit of the backtracker. */
void regex_set_grapheme_end(regex_grapheme_end_fn fn);

/* The codepoints of the character property that the n bytes at name
 * spell: calls add with ctx and each range, from low to high and apart
 * from each other. False, without a call, for a name it does not know. */
typedef void (*regex_range_fn)(void *ctx, uint32_t lo, uint32_t hi);
typedef bool (*regex_property_fn)(const char *name, size_t n,
                                  regex_range_fn add, void *ctx);

/* Sets the function that \p{...} asks for a name, and [[:name:]] for its
 * part beyond ASCII. Until it is set, and for a name it does not know,
 * the names of the POSIX classes compile, as ASCII.
 * Set it before any pattern compiles, at startup. */
void regex_set_property(regex_property_fn fn);

/* Whether the codepoint c, beyond ASCII, is of a word for \b and \B. */
typedef bool (*regex_word_char_fn)(uint32_t c);

/* Sets the function that \b and \B ask. Until it is set, only [0-9A-Za-z_]
 * is of a word, as it always is for \w and for a subject read by byte. */
void regex_set_word_char(regex_word_char_fn fn);

#endif /* REGEX_ENGINE_H */
