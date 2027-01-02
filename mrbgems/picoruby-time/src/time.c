#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <stdbool.h>
#include "../include/picogem_time.h"
#include "env.h"

/* ---- what both VM bindings share ----
 * A Time holds the microseconds since the epoch, floored, the nanoseconds
 * past them (0 to 999), the broken-down fields
 * in its own offset, that offset as seconds west of UTC (the sign of the
 * POSIX `timezone` global) and whether it is a UTC time. */

/* seconds since the epoch for the fields of tm taken as UTC: timegm()
 * is not in every libc. Days from civil after Howard Hinnant. */
static int64_t
picorb_timegm(const struct tm *tm)
{
  int64_t y = tm->tm_year + 1900;
  int64_t m = tm->tm_mon + 1;
  int64_t d = tm->tm_mday;
  if (m <= 2) y--;
  int64_t era = (y >= 0 ? y : y - 399) / 400;
  int64_t yoe = y - era * 400;
  int64_t doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  int64_t doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  int64_t days = era * 146097 + doe - 719468;
  return days * 86400 + tm->tm_hour * 3600 + tm->tm_min * 60 + tm->tm_sec;
}

/* Fill tm and *timezone for the unixtime: UTC, a fixed offset in
 * seconds east of UTC, or the local zone (offset_east is ignored then). */
static void
picorb_time_fields(time_t unixtime, bool utc, bool fixed, long offset_east,
                   struct tm *tm, long *timezone_west)
{
  /* they stay as they are for a time the C library has no fields for */
  memset(tm, 0, sizeof(*tm));
  if (utc || fixed) {
    time_t shifted = unixtime + (utc ? 0 : offset_east);
    gmtime_r(&shifted, tm);
    *timezone_west = utc ? 0 : -offset_east;
    return;
  }
#if defined(PICORB_PLATFORM_POSIX)
  localtime_r(&unixtime, tm);
#if !defined(_WIN32)
  /* tm_gmtoff is the offset in effect then, daylight saving time
     included; `timezone` is that of standard time */
  *timezone_west = -tm->tm_gmtoff;
#else
  *timezone_west = timezone;
#endif
#else
  *timezone_west = ENV_get_timezone_offset();
  time_t local_unixtime = unixtime - *timezone_west;
  gmtime_r(&local_unixtime, tm);
#endif
}

/* The unixtime of the fields of tm in the local zone. Where the clocks go
 * back, a time comes twice, and the C libraries differ in which one mktime()
 * gives: this is the later one, or the first with dst. */
static time_t
picorb_local_unixtime(struct tm *tm, bool dst)
{
#if defined(PICORB_PLATFORM_POSIX) && !defined(_WIN32)
  const int64_t as_utc = picorb_timegm(tm);
#endif
  tm->tm_isdst = -1;
  time_t unixtime = mktime(tm);
#if !defined(PICORB_PLATFORM_POSIX)
  (void)dst;
  return unixtime + ENV_get_timezone_offset();
#elif defined(_WIN32)
  (void)dst;
  return unixtime;
#else
  struct tm day;
  if ((int64_t)unixtime < as_utc - 2 * 86400 || as_utc + 2 * 86400 < (int64_t)unixtime) {
    /* No offset is that large: mktime() has failed, or took another year.
     * That of macOS refuses the years before 1900, and that of Emscripten
     * takes 0 to 99 for 1900 to 1999. localtime_r() knows them. The offset
     * is from its fields, as tm_gmtoff of Emscripten has whole minutes; the
     * second look is for a change of the offset in between. */
    unixtime = (time_t)as_utc;
    for (int i = 0; i < 2; i++) {
      if (!localtime_r(&unixtime, &day)) return (time_t)as_utc;
      unixtime = (time_t)(as_utc - (picorb_timegm(&day) - unixtime));
    }
  }
  time_t before = unixtime - 86400, after = unixtime + 86400;
  if (!localtime_r(&before, &day)) return unixtime;
  long offset_before = day.tm_gmtoff;
  if (!localtime_r(&after, &day)) return unixtime;
  long offset_after = day.tm_gmtoff;
  /* the clocks go back when the offset gets smaller */
  if (offset_before <= offset_after) return unixtime;
  if (!localtime_r(&unixtime, &day)) return unixtime;
  time_t first = unixtime + day.tm_gmtoff - offset_before;
  time_t second = unixtime + day.tm_gmtoff - offset_after;
  if (!localtime_r(&first, &day) || day.tm_gmtoff != offset_before) return unixtime;
  if (!localtime_r(&second, &day) || day.tm_gmtoff != offset_after) return unixtime;
  return dst ? first : second;
#endif
}

/* The offset in seconds east of UTC that a zone argument of Time.new
 * stands for: "+09", "+09:00", "-0500", "+09:00:30", "UTC", "Z", or a
 * military zone "A".."Y" but "J". Returns false on anything else. *utc tells
 * whether it named UTC itself, as an offset of "-00:00" does too. */
static bool
picorb_parse_offset(const char *s, size_t len, long *offset_east, bool *utc)
{
  *utc = false;
  *offset_east = 0;
  if (len == 1) {
    char c = s[0];
    if (c == 'Z') *utc = true;
    else if ('A' <= c && c <= 'I') *offset_east = (c - 'A' + 1) * 3600L;
    else if ('K' <= c && c <= 'M') *offset_east = (c - 'K' + 10) * 3600L;
    else if ('N' <= c && c <= 'Y') *offset_east = -(c - 'N' + 1) * 3600L;
    else return false;
    return true;
  }
  if (len == 3 && (s[0] | 0x20) == 'u' && (s[1] | 0x20) == 't' && (s[2] | 0x20) == 'c') {
    *utc = true;
    return true;
  }
  if (len < 3 || (s[0] != '+' && s[0] != '-')) return false;
  /* hours, minutes and seconds, with a colon between all of them or none */
  const bool colon = 3 < len && s[3] == ':';
  long total = 0;
  size_t i = 1;
  for (int unit = 3600; 0 < unit; unit /= 60) {
    if (i == len) break;
    if (colon && unit < 3600 && s[i++] != ':') return false;
    if (len < i + 2 || s[i] < '0' || '9' < s[i] || s[i + 1] < '0' || '9' < s[i + 1]) return false;
    int n = (s[i] - '0') * 10 + (s[i + 1] - '0');
    if ((unit == 3600 ? 23 : 59) < n) return false;
    total += (long)n * unit;
    i += 2;
  }
  if (i != len) return false;
  *offset_east = s[0] == '-' ? -total : total;
  *utc = s[0] == '-' && total == 0;
  return true;
}

/* Time.new's String form: "YYYY-MM-DD HH:MM:SS", a 'T' in place of the
 * space, a fraction after the seconds, a zone after a space or right
 * after the seconds ("Z", "+09:00", "-0500", "UTC"), or a year alone.
 * The fields land in tm (which gets no wday or yday) and *nsec; *has_zone
 * says whether the string named a zone, and then *utc and *offset_east
 * are what picorb_parse_offset gives. Returns NULL, or the message of
 * the ArgumentError to raise, "can't parse" for a string of another
 * shape. The checks and messages are CRuby's. */
static bool
picorb_two_digits(const char *s, size_t len, size_t *i, int *out)
{
  if (*i + 2 > len || s[*i] < '0' || '9' < s[*i] || s[*i + 1] < '0' || '9' < s[*i + 1]) return false;
  *out = (s[*i] - '0') * 10 + (s[*i + 1] - '0');
  *i += 2;
  return true;
}

static const char *
picorb_parse_time_string(const char *s, size_t len, struct tm *tm, int *nsec,
                         bool *has_zone, bool *utc, long *offset_east)
{
  size_t i = 0;
  int n;

  memset(tm, 0, sizeof(*tm));
  tm->tm_mday = 1;
  *nsec = 0;
  *has_zone = false;
  *utc = false;
  *offset_east = 0;

  long year = 0;
  bool neg = false;
  if (i < len && (s[i] == '-' || s[i] == '+')) {  /* a signed year, as CRuby takes */
    neg = s[i] == '-';
    i++;
  }
  size_t start = i;
  while (i < len && '0' <= s[i] && s[i] <= '9') {
    year = year * 10 + (s[i] - '0');
    i++;
  }
  if (i == start) return "can't parse";
  if (neg) year = -year;
  tm->tm_year = (int)(year - 1900);
  if (i == len) return NULL;                    /* a year alone */
  if (s[i] != '-') return "can't parse";
  i++;
  if (!picorb_two_digits(s, len, &i, &n)) return "two digits mon is expected after '-'";
  if (n < 1 || 12 < n) return "mon out of range";
  tm->tm_mon = n - 1;
  if (i == len || s[i] != '-') return "can't parse";
  i++;
  if (!picorb_two_digits(s, len, &i, &n)) return "two digits mday is expected after '-'";
  if (n < 1 || 31 < n) return "mday out of range";
  tm->tm_mday = n;
  if (i == len) return "no time information";
  if (s[i] != ' ' && s[i] != 'T') return "can't parse";
  i++;
  if (!picorb_two_digits(s, len, &i, &n)) return "two digits hour is expected";
  if (23 < n) return "hour out of range";
  tm->tm_hour = n;
  if (i == len || s[i] != ':') return "missing min part";
  i++;
  if (!picorb_two_digits(s, len, &i, &n)) return "two digits min is expected after ':'";
  if (59 < n) return "min out of range";
  tm->tm_min = n;
  if (i == len || s[i] != ':') return "missing sec part";
  i++;
  if (!picorb_two_digits(s, len, &i, &n)) return "two digits sec is expected after ':'";
  if (60 < n) return "sec out of range";
  tm->tm_sec = n;
  if (i < len && s[i] == '.') {
    i++;
    start = i;
    long frac = 0;
    int digits = 0;
    while (i < len && '0' <= s[i] && s[i] <= '9') {
      if (digits < 9) {
        frac = frac * 10 + (s[i] - '0');
        digits++;
      }
      i++;
    }
    if (i == start) return "can't parse";
    while (digits < 9) {
      frac *= 10;
      digits++;
    }
    *nsec = (int)frac;
  }
  if (i == len) return NULL;
  if (s[i] == ' ') i++;
  if (i == len) return "can't parse";
  if (!picorb_parse_offset(s + i, len - i, offset_east, utc)) {
    return "\"+HH:MM\", \"-HH:MM\", \"UTC\" or \"A\"..\"I\",\"K\"..\"Z\" expected for utc_offset";
  }
  *has_zone = true;
  return NULL;
}

/* The zone abbreviation of a local time, or NULL when the platform does
 * not know it */
static const char *
picorb_local_zone(const struct tm *tm)
{
#if defined(PICORB_PLATFORM_POSIX) && !defined(_WIN32)
  return tm->tm_zone;
#else
  (void)tm;
  return NULL;
#endif
}

/* The units a number of an argument counts, in nanoseconds */
#define NSEC_PER_SEC  1000000000
#define NSEC_PER_MSEC 1000000
#define NSEC_PER_USEC 1000

/* From ip + (part + rest) / unit to its negative, floored. rest is a fraction
 * of 1 in 64 bits, and more is past them. */
static void
picorb_split_negate(uint32_t unit, bool more, int64_t *ip, uint32_t *part, uint64_t *rest)
{
  if (*rest || more) {
    *ip = ~*ip; /* -ip - 1 */
    *part = unit - 1 - *part;
    *rest = more ? ~*rest : 0 - *rest;
  } else if (*part) {
    *ip = ~*ip;
    *part = unit - *part;
  } else {
    *ip = (int64_t)(0 - (uint64_t)*ip);
  }
}

/* x as ip + (part + rest) / unit, floored; x is between -2**63 and 2**63. The
 * digits come from the bits of x: a product of doubles would round them. */
static void
picorb_split_float(double x, uint32_t unit, int64_t *ip, uint32_t *part, uint64_t *rest)
{
  bool negative = x < 0;
  if (negative) x = -x;
  *ip = (int64_t)x;
  *part = 0;
  *rest = 0;
  bool more = false;
  double frac = x - (double)*ip;
  if (0 < frac) {
    uint64_t bits;
    memcpy(&bits, &frac, sizeof(bits));
    int exponent = (int)(bits >> 52);
    uint64_t m = bits & (((uint64_t)1 << 52) - 1);
    if (exponent) m |= (uint64_t)1 << 52; else exponent = 1;
    /* frac * unit is (high * 2**64 + low) / 2**shift, and 53 <= shift */
    int shift = 1075 - exponent;
    uint64_t low = (m & 0xFFFFFFFF) * unit;
    uint64_t high = (m >> 32) * unit + (low >> 32);
    low = high << 32 | (low & 0xFFFFFFFF);
    high >>= 32;
    if (shift < 64) {
      *part = (uint32_t)(high << (64 - shift) | low >> shift);
      *rest = low << (64 - shift);
    } else if (shift == 64) {
      *part = (uint32_t)high;
      *rest = low;
    } else if (shift < 128) {
      *part = (uint32_t)(high >> (shift - 64));
      *rest = high << (128 - shift) | low >> (shift - 64);
      more = low << (128 - shift) != 0;
    } else {
      if (shift < 192) *rest = high >> (shift - 128);
      more = true;
    }
  }
  if (negative) picorb_split_negate(unit, more, ip, part, rest);
}

/* ip + part / unit, counted in units of so many nanoseconds, as us
 * microseconds and ns nanoseconds. False when it takes more than 64 bits. */
static bool
picorb_split_to_us(int64_t ip, uint32_t part, uint32_t unit, int64_t *us, int *ns)
{
  if (unit < NSEC_PER_USEC) { /* nanoseconds */
    *us = ip / 1000;
    *ns = (int)(ip % 1000);
    if (*ns < 0) { *ns += 1000; (*us)--; }
    return true;
  }
  int64_t scale = unit / 1000;
  int64_t rest = part / 1000;
  *ns = (int)(part % 1000);
  if (ip < 0) { ip++; rest -= scale; } /* ip * scale fits when the sum does */
  if (ip < INT64_MIN / scale || INT64_MAX / scale < ip) return false;
  ip *= scale;
  if (0 < rest ? INT64_MAX - rest < ip : ip < INT64_MIN - rest) return false;
  *us = ip + rest;
  return true;
}

/* the nanoseconds of the second */
static int
picorb_nsec(int64_t us, int ns)
{
  int usec = (int)(us % USEC);
  if (usec < 0) usec += USEC; /* floored, as to_i */
  return usec * 1000 + ns;
}

/* seconds, rounded as in CRuby: the count of nanoseconds as a double, divided.
 * The count has 64 bits for 292 years around 1970. */
static double
picorb_us_to_f(int64_t us, int ns)
{
  if (INT64_MIN / 1000 <= us && us < INT64_MAX / 1000) {
    return (double)(us * 1000 + ns) / NSEC_PER_SEC;
  }
  /* or up to 73 bits: the first 64, the last of them set for any after it */
  uint64_t u = us < 0 ? 0 - (uint64_t)us : (uint64_t)us;
  uint64_t low = (u & 0xFFFFFFFF) * 1000 + (us < 0 ? -(int64_t)ns : ns);
  uint64_t high = (u >> 32) * 1000;
  if ((int64_t)low < 0) { low += (uint64_t)1 << 32; high--; }
  high += low >> 32;
  low &= 0xFFFFFFFF;
  double d = (double)(high << 23 | low >> 9 | ((low & 511) != 0)) * 512 / NSEC_PER_SEC;
  return us < 0 ? -d : d;
}

/* ".123" on the end of str, without trailing zeros, as CRuby's inspect; nothing
 * for a whole second */
static void
picorb_cat_fraction(char *str, int nsec)
{
  if (nsec == 0) return;
  char fs[16];
  int n = sprintf(fs, ".%09d", nsec);
  while (fs[n - 1] == '0') n--;
  fs[n] = '\0';
  strcat(str, fs);
}

/* nsec cut to its first digits of nine, for precision:; a negative count, or
 * one past nine, keeps them all */
static int
picorb_cut_nsec(int nsec, int64_t digits)
{
  int unit = 1;
  if (digits < 0) return nsec;
  for (; digits < 9; digits++) unit *= 10;
  return nsec - nsec % unit;
}

#if defined(PICORB_VM_MRUBY)

#include "mruby/time.c"

#elif defined(PICORB_VM_MRUBYC)

#include "mrubyc/time.c"

#endif
