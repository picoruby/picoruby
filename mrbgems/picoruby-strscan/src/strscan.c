/* picoruby-strscan: the byte search of a String pattern.
 *
 * StringScanner#scan_until and the rest of the _until family find a
 * String pattern byte by byte, as CRuby does: a Regexp would step by
 * UTF-8 character and pass over a match that starts inside a broken
 * one, as binary data has. */
#include <stddef.h>
#include <string.h>

/* The byte offset from pos at which pat[0, plen) is in s[0, slen), or -1 */
static long
strscan_bindex(const char *s, size_t slen, const char *pat, size_t plen, size_t pos)
{
  if (pos > slen || plen > slen - pos) return -1;
  if (plen == 0) return (long)pos;
  const char *p = s + pos;
  const char *last = s + slen - plen;
  while (p <= last) {
    p = (const char *)memchr(p, (unsigned char)pat[0], (size_t)(last - p) + 1);
    if (p == NULL) return -1;
    if (memcmp(p, pat, plen) == 0) return (long)(p - s);
    p++;
  }
  return -1;
}

#if defined(PICORB_VM_MRUBY)

#include "mruby/strscan.c"

#elif defined(PICORB_VM_MRUBYC)

#include "mrubyc/strscan.c"

#endif
