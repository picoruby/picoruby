#include <mruby.h>
#include <mruby/presym.h>
#include <mruby/class.h>
#include <mruby/data.h>
#include <mruby/string.h>
#include <mruby/variable.h>
#include <mruby/numeric.h>
#include <mruby/proc.h>
#include "picoruby/nocopy.h"

#include <string.h>
#include <ctype.h>
#include <limits.h>

#ifdef __EMSCRIPTEN__
#include <emscripten.h>

EM_JS(double, emscripten_date_now, (), {
  return Date.now();
});
#endif

typedef struct
{
  struct tm   tm;
  /* int64_t, not mrb_int: with MRB_INT32 a microsecond count overflows
     mrb_int in about 35 minutes */
  int64_t     unixtime_us;
  long int    timezone;     /* seconds west of UTC, as the POSIX global */
  uint8_t     utc;          /* a UTC time: to_s says UTC, zone is "UTC" */
  uint8_t     fixed;        /* a fixed offset given to Time.new */
  uint16_t    ns;           /* the nanoseconds past unixtime_us: 0 to 999 */
} PICORB_TIME;

typedef struct
{
  mrb_value (*time_now)(mrb_state *mrb, mrb_value self);
} prb_time_methods;

static void
mrb_time_free(mrb_state *mrb, void *ptr)
{
  mrb_free(mrb, ptr);
}

static const struct mrb_data_type mrb_time_type = {
  "Time", mrb_time_free
};

static const struct mrb_data_type mrb_time_methods_type = {
  "TimeMethods", mrb_time_free
};

/* The data of a Time. Time.allocate gives a Time that has none: TypeError,
 * as in CRuby */
static PICORB_TIME *
time_data(mrb_state *mrb, mrb_value time)
{
  PICORB_TIME *data = (PICORB_TIME *)DATA_PTR(time);
  if (data == NULL) mrb_raise(mrb, E_TYPE_ERROR, "uninitialized Time");
  return data;
}

/* whether an object answers a method, by respond_to_missing? too, which
 * mrb_respond_to() does not ask */
static bool
answers_p(mrb_state *mrb, mrb_value v, mrb_sym method)
{
  if (mrb_respond_to(mrb, v, method)) return true;
  return mrb_respond_to(mrb, v, MRB_SYM_Q(respond_to_missing)) &&
         mrb_test(mrb_funcall_id(mrb, v, MRB_SYM_Q(respond_to_missing), 2, mrb_symbol_value(method), mrb_true_value()));
}

static bool
number_p(mrb_value v)
{
  return mrb_integer_p(v) || mrb_bigint_p(v) || mrb_float_p(v) || mrb_type(v) == MRB_TT_RATIONAL;
}

/* The method that makes an Integer of an object that is no number of the
 * core, or 0. CRuby's Numeric has a to_int, which is to_i; mruby leaves it
 * out. What forwards to a Float has none either, but answers integer?. */
static mrb_sym
to_int_method(mrb_state *mrb, mrb_value v)
{
  if (mrb_nil_p(v) || mrb_string_p(v)) return 0;
  if (answers_p(mrb, v, MRB_SYM(to_int))) return MRB_SYM(to_int);
  if (mrb_obj_is_kind_of(mrb, v, mrb_class_get_id(mrb, MRB_SYM(Numeric))) ||
      (answers_p(mrb, v, MRB_SYM_Q(integer)) && answers_p(mrb, v, MRB_SYM(to_i)))) {
    return MRB_SYM(to_i);
  }
  return 0;
}

/* A field of a time: a String of digits, or a number without its fraction */
static mrb_int
mrb_Integer(mrb_state *mrb, mrb_value value)
{
  if (mrb_integer_p(value)) return mrb_integer(value);
  if (mrb_string_p(value)) {
    mrb_int len = RSTRING_LEN(value);
    const char *data = RSTRING_PTR(value);
    mrb_int i = 0, n = 0;
    if (0 < len && (data[0] == '-' || data[0] == '+')) i = 1;
    if (len == i || data[0] == '_' || data[len - 1] == '_') goto error;
    for (; i < len; i++) {
      if (data[i] == '_') continue;
      if (data[i] < '0' || '9' < data[i]) goto error;
      int digit = data[i] - '0';
      /* the largest Integer stands for what is past it: no field takes it */
      n = (MRB_INT_MAX - digit) / 10 < n ? MRB_INT_MAX : n * 10 + digit;
    }
    return data[0] == '-' ? -n : n;
  }
  if (!number_p(value)) {
    mrb_sym to_int = to_int_method(mrb, value);
    mrb_value n = to_int ? mrb_funcall_id(mrb, value, to_int, 0) : mrb_nil_value();
    if (!mrb_integer_p(n) && !mrb_bigint_p(n)) {
      if (mrb_nil_p(value)) mrb_raise(mrb, E_TYPE_ERROR, "no implicit conversion of nil into Integer");
      mrb_raisef(mrb, E_TYPE_ERROR, "no implicit conversion of %T into Integer", value);
    }
    value = n;
  }
  return mrb_as_int(mrb, value);
error:
  mrb_raise(mrb, E_ARGUMENT_ERROR, "invalid value for Integer()");
  return 0;
}

#define Integer(n) mrb_Integer(mrb, n)

/* a + b, or a RangeError past the 64 bits a Time has for its microseconds */
static int64_t
add_usec(mrb_state *mrb, int64_t a, int64_t b)
{
  if (0 < b ? INT64_MAX - b < a : a < INT64_MIN - b) {
    mrb_raise(mrb, E_RANGE_ERROR, "time out of range");
  }
  return a + b;
}

/* *us and *ns plus another pair of them, and carry (0 or 1) nanoseconds */
static void
add_span(mrb_state *mrb, int64_t *us, int *ns, int64_t us2, int ns2, int carry)
{
  *ns += ns2 + carry;
  if (1000 <= *ns) {
    *ns -= 1000;
    /* before the sum, which may fit only with it */
    if (*us < INT64_MAX) (*us)++;
    else us2 = add_usec(mrb, us2, 1);
  }
  *us = add_usec(mrb, *us, us2);
}

/* num / den as *ip + (*part + *rest) / unit, floored, in Integers alone: a
 * double is not exact for a large denominator. *rest is a fraction of 1 in 64
 * bits; returns whether there is more. */
static bool
split_ratio(int64_t num, int64_t den, uint32_t unit, int64_t *ip, uint32_t *part, uint64_t *rest)
{
  int64_t rem = num % den;
  *ip = num / den;
  if (rem < 0) { rem += den; (*ip)--; }
  /* rem * unit / den a bit of unit at a time: r < den < 2**63, so neither
     2 * r nor r + rem overflows */
  uint64_t d = (uint64_t)den, r = 0;
  uint32_t q = 0;
  for (int bit = 29; 0 <= bit; bit--) {
    r <<= 1;
    q <<= 1;
    if (d <= r) { r -= d; q++; }
    if (unit >> bit & 1) {
      r += (uint64_t)rem;
      if (d <= r) { r -= d; q++; }
    }
  }
  *part = q;
  *rest = 0;
  for (int bit = 63; 0 <= bit && r; bit--) {
    r <<= 1;
    if (d <= r) { r -= d; *rest |= (uint64_t)1 << bit; }
  }
  return r != 0;
}

/* v as an Integer, a Float or a Rational: itself, or what to_int and, for its
 * fraction, to_r make of it. Anything else is a TypeError, as in CRuby. */
static mrb_value
exact_number(mrb_state *mrb, mrb_value v)
{
  if (number_p(v)) return v;
  mrb_sym to_int = to_int_method(mrb, v);
  if (to_int) {
    /* CRuby's Numeric has no to_r */
    struct RClass *owner = mrb_class(mrb, v);
    mrb_method_t to_r = mrb_method_search_vm(mrb, &owner, MRB_SYM(to_r));
    bool has_to_r = MRB_METHOD_UNDEF_P(to_r) ? answers_p(mrb, v, MRB_SYM(to_r))
                                             : owner != mrb_class_get_id(mrb, MRB_SYM(Numeric));
    if (!has_to_r && to_int == MRB_SYM(to_i) && answers_p(mrb, v, MRB_SYM(to_f)) &&
        !mrb_obj_is_kind_of(mrb, v, mrb_class_get_id(mrb, MRB_SYM(Numeric))) &&
        !mrb_test(mrb_funcall_id(mrb, v, MRB_SYM_Q(integer), 0))) {
      /* it forwards to a Float, and the build has no Rational */
      mrb_value f = mrb_funcall_id(mrb, v, MRB_SYM(to_f), 0);
      if (mrb_float_p(f)) return f;
    }
    mrb_value n = mrb_funcall_id(mrb, v, has_to_r ? MRB_SYM(to_r) : to_int, 0);
    if (mrb_integer_p(n) || mrb_bigint_p(n) || (has_to_r && mrb_type(n) == MRB_TT_RATIONAL)) return n;
  }
  if (mrb_nil_p(v)) mrb_raise(mrb, E_TYPE_ERROR, "can't convert nil into an exact number");
  mrb_raisef(mrb, E_TYPE_ERROR, "can't convert %T into an exact number", v);
  return v;
}

/* `sign` (1 or -1) times a number of units of so many nanoseconds, floored
 * to the nanosecond, as *us microseconds and *ns nanoseconds. *rest is what
 * the floor dropped, a fraction of a nanosecond in 64 bits (0 for a Rational
 * of Bignums). */
static void
number_to_span(mrb_state *mrb, mrb_value v, int sign, uint32_t unit, int64_t *us, int *ns, uint64_t *rest)
{
  mrb_value n = exact_number(mrb, v);
  int64_t ip;
  uint32_t part = 0;
  *rest = 0;
  if (mrb_float_p(n)) {
    double d = sign * (double)mrb_float(n);
    /* 2**63; NaN fails both */
    if (!(-9223372036854775808.0 < d && d < 9223372036854775808.0)) goto range;
    picorb_split_float(d, unit, &ip, &part, rest);
    if (!picorb_split_to_us(ip, part, unit, us, ns)) goto range;
    return;
  }
  if (mrb_type(n) == MRB_TT_RATIONAL) {
    /* as Time.strptime("...", "%Q") passes too */
    mrb_value num = mrb_funcall_id(mrb, n, MRB_SYM(numerator), 0);
    mrb_value den = mrb_funcall_id(mrb, n, MRB_SYM(denominator), 0);
    if (mrb_bigint_p(num) || mrb_bigint_p(den)) {
      /* only the result has to fit in 64 bits; Integer#/ and % floor */
      mrb_value scale = mrb_int_value(mrb, (mrb_int)unit);
      num = mrb_funcall_id(mrb, num, MRB_OPSYM(mul), 1, scale);
      num = mrb_funcall_id(mrb, num, MRB_OPSYM(mul), 1, mrb_fixnum_value(sign));
      num = mrb_funcall_id(mrb, num, MRB_OPSYM(div), 1, den);
      part = (uint32_t)mrb_as_int64(mrb, mrb_funcall_id(mrb, num, MRB_OPSYM(mod), 1, scale));
      ip = mrb_as_int64(mrb, mrb_funcall_id(mrb, num, MRB_OPSYM(div), 1, scale));
    } else {
      bool more = split_ratio(mrb_integer(num), mrb_integer(den), unit, &ip, &part, rest);
      if (sign < 0) picorb_split_negate(unit, more, &ip, &part, rest);
    }
  } else {
    /* mrb_as_int64() accepts a Bignum, which a timestamp past the fixnum
       range becomes under MRB_INT32 */
    ip = mrb_as_int64(mrb, n);
    if (sign < 0) picorb_split_negate(unit, false, &ip, &part, rest);
  }
  if (picorb_split_to_us(ip, part, unit, us, ns)) return;

range:
  mrb_raise(mrb, E_RANGE_ERROR, "time out of range");
}

static time_t unixtime_offset = 0;

static int mrb_time_compare(mrb_state *mrb, mrb_value self, mrb_value other);

/*
 * Singleton methods
 */

static mrb_value
mrb_s_unixtime_offset(mrb_state *mrb, mrb_value klass)
{
  return mrb_int64_value(mrb, (int64_t)unixtime_offset);
}

/* the fields of data from its unixtime, in UTC, its fixed offset or
 * the local zone */
static void
time_refresh(PICORB_TIME *data)
{
  time_t unixtime = (time_t)(data->unixtime_us / USEC);
  if (data->unixtime_us < 0 && data->unixtime_us % USEC != 0) unixtime--;
  picorb_time_fields(unixtime, data->utc, data->fixed, -data->timezone,
                     &data->tm, &data->timezone);
}

/* a Time like proto (NULL: a local time) at unixtime_us and ns nanoseconds */
static mrb_value
new_from_unixtime_us_like(mrb_state *mrb, mrb_value klass, int64_t unixtime_us, int ns, const PICORB_TIME *proto)
{
  struct RClass *cls;
  if (mrb_class_p(klass)) {
    cls = mrb_class_ptr(klass);
  } else {
    cls = mrb_obj_class(mrb, klass);
  }

  PICORB_TIME *data = (PICORB_TIME *)mrb_malloc(mrb, sizeof(PICORB_TIME));
  mrb_value self = mrb_obj_value(Data_Wrap_Struct(mrb, cls, &mrb_time_type, data));

  data->unixtime_us = add_usec(mrb, unixtime_us, (int64_t)unixtime_offset * USEC);
  data->ns = (uint16_t)ns;
  data->utc = proto ? proto->utc : 0;
  data->fixed = proto ? proto->fixed : 0;
  data->timezone = proto ? proto->timezone : 0;
  time_refresh(data);
  return self;
}

static mrb_value
new_from_unixtime_us(mrb_state *mrb, mrb_value klass, int64_t unixtime_us, int ns)
{
  return new_from_unixtime_us_like(mrb, klass, unixtime_us, ns, NULL);
}

/* the seconds of so many microseconds, floored, and back */
static int64_t
us_to_sec(int64_t us)
{
  return us / USEC - (us % USEC < 0);
}

static int64_t
sec_to_us(mrb_state *mrb, int64_t sec)
{
  if (sec < INT64_MIN / USEC || INT64_MAX / USEC < sec) mrb_raise(mrb, E_RANGE_ERROR, "time out of range");
  return sec * USEC;
}

/* A Time from fields: local (zone NULL), UTC, or at a fixed offset
 * given as a zone argument, plus usec and ns, the fraction of the second.
 * dst picks the first of two local times with the same fields.
 * The tm is recomputed from the unixtime so wday and yday are right. */
static mrb_value
new_from_tm(mrb_state *mrb, mrb_value klass, struct tm *tm, bool utc, bool fixed, long offset_east, bool dst, int64_t usec, int ns)
{
  time_t unixtime;
  if (utc || fixed) {
    unixtime = (time_t)(picorb_timegm(tm) - (utc ? 0 : offset_east));
  } else {
    unixtime = picorb_local_unixtime(tm, dst);
  }
  /* the first second a Time can be in has not its start */
  int first = (int64_t)unixtime < INT64_MIN / USEC;
  int64_t us = add_usec(mrb, sec_to_us(mrb, (int64_t)unixtime + first), usec - first * USEC);

  PICORB_TIME *data = (PICORB_TIME *)mrb_malloc(mrb, sizeof(PICORB_TIME));
  mrb_value self = mrb_obj_value(Data_Wrap_Struct(mrb, mrb_class_ptr(klass), &mrb_time_type, data));
  data->unixtime_us = us;
  data->ns = (uint16_t)ns;
  data->utc = utc;
  data->fixed = fixed;
  data->timezone = fixed ? -offset_east : 0;
  time_refresh(data);
  return self;
}

/* an offset from UTC in seconds: less than a day, as in CRuby */
static long
offset_arg(mrb_state *mrb, int64_t offset_east)
{
  if (offset_east <= -86400 || 86400 <= offset_east) mrb_raise(mrb, E_ARGUMENT_ERROR, "utc_offset out of range");
  return (long)offset_east;
}

/* an offset that is no Integer: any other number of whole seconds */
static long
offset_from_number(mrb_state *mrb, mrb_value v)
{
  const int64_t out_of_range = INT64_MAX;
  mrb_value n = exact_number(mrb, v);
  if (mrb_float_p(n)) {
    double d = (double)mrb_float(n);
    if (!(-86400.0 < d && d < 86400.0)) return offset_arg(mrb, out_of_range); /* NaN too */
    if (d == (double)(long)d) return (long)d;
  }
  else if (mrb_type(n) == MRB_TT_RATIONAL) {
    /* it is in lowest terms */
    mrb_value den = mrb_funcall_id(mrb, n, MRB_SYM(denominator), 0);
    if (mrb_integer_p(den) && mrb_integer(den) == 1) {
      return offset_from_number(mrb, mrb_funcall_id(mrb, n, MRB_SYM(numerator), 0));
    }
  }
  else {
    return offset_arg(mrb, mrb_integer_p(n) ? mrb_integer(n) : out_of_range);
  }
  mrb_raise(mrb, E_ARGUMENT_ERROR, "a fraction of a second in utc_offset is not supported");
  return 0;
}

/* the zone argument of Time.new: nil, a String or an offset in seconds */
static void
zone_arg(mrb_state *mrb, mrb_value zone, bool *utc, bool *fixed, long *offset_east)
{
  *utc = false;
  *fixed = false;
  *offset_east = 0;
  if (mrb_nil_p(zone)) return;
  if (mrb_integer_p(zone)) {
    *fixed = true;
    *offset_east = offset_arg(mrb, mrb_integer(zone));
    return;
  }
  if (mrb_symbol_p(zone)) zone = mrb_sym_str(mrb, mrb_symbol(zone));
  if (mrb_string_p(zone)) {
    bool is_utc;
    if (picorb_parse_offset(RSTRING_PTR(zone), (size_t)RSTRING_LEN(zone), offset_east, &is_utc)) {
      if (is_utc) *utc = true; else *fixed = true;
      return;
    }
  }
  else {
    *fixed = true;
    *offset_east = offset_from_number(mrb, zone);
    return;
  }
  mrb_raisef(mrb, E_ARGUMENT_ERROR, "\"+HH:MM\", \"-HH:MM\", \"UTC\" or \"A\"..\"I\",\"K\"..\"Z\" expected for utc_offset: %v", zone);
}

/* A zone object, as ActiveSupport::TimeZone and TZInfo::Timezone are, has
 * utc_to_local and local_to_utc. A Time in one keeps it as an instance
 * variable that Ruby does not see, and has its offset at that time as a fixed
 * offset. nil: the time has none. */
#define ZONE_OBJECT(time) mrb_iv_get(mrb, time, MRB_SYM(zone))

/* whether a zone argument is a zone object, which has the method, and not a
 * name or an offset */
static bool
zone_object_p(mrb_state *mrb, mrb_value zone, mrb_sym method)
{
  if (mrb_nil_p(zone) || mrb_string_p(zone) || mrb_symbol_p(zone) || number_p(zone)) return false;
  return answers_p(mrb, zone, method);
}

/* What a zone object's method makes of so many seconds, which it gets as a
 * UTC time: a Time, of which utc_to_local means the wall clock, or a number
 * of seconds */
static int64_t
ask_zone(mrb_state *mrb, mrb_value zone, mrb_sym method, int64_t sec)
{
  const PICORB_TIME utc = { .utc = 1 };
  /* the first second a Time can be in has not its start, so ask with the next */
  int first = sec < INT64_MIN / USEC;
  int64_t us = sec_to_us(mrb, sec + first);
  mrb_value arg = new_from_unixtime_us_like(mrb, mrb_obj_value(mrb_class_get_id(mrb, MRB_SYM(Time))),
                                            us - (int64_t)unixtime_offset * USEC, 0, &utc);
  mrb_value answer = mrb_funcall_id(mrb, zone, method, 1, arg);
  const PICORB_TIME *time = (const PICORB_TIME *)mrb_data_check_get_ptr(mrb, answer, &mrb_time_type);
  if (time) {
    sec = us_to_sec(time->unixtime_us);
    if (method == MRB_SYM(utc_to_local) && !time->utc) sec -= time->timezone;
    return sec - first;
  }
  if (mrb_integer_p(answer) || mrb_bigint_p(answer)) {
    /* it may be past the last time by the offset */
    sec = mrb_as_int64(mrb, answer);
    /* far enough from any time for offset_arg(), and its difference fits */
    if (sec < INT64_MIN / 2) sec = INT64_MIN / 2;
    if (INT64_MAX / 2 < sec) sec = INT64_MAX / 2;
    return sec - first;
  }
  int ns;
  uint64_t rest;
  number_to_span(mrb, answer, 1, NSEC_PER_SEC, &us, &ns, &rest);
  return us_to_sec(us) - first;
}

static void
time_set_offset(PICORB_TIME *data, bool utc, bool fixed, long offset_east)
{
  data->utc = utc;
  data->fixed = fixed;
  data->timezone = fixed ? -offset_east : 0;
  time_refresh(data);
}

static void
time_drop_zone_object(mrb_state *mrb, mrb_value time)
{
  if (!mrb_nil_p(ZONE_OBJECT(time))) mrb_iv_remove(mrb, time, MRB_SYM(zone));
}

/* the same instant in a zone object, which has utc_to_local */
static void
time_enter_zone(mrb_state *mrb, mrb_value time, mrb_value zone)
{
  int64_t sec = us_to_sec(time_data(mrb, time)->unixtime_us);
  long offset_east = offset_arg(mrb, ask_zone(mrb, zone, MRB_SYM(utc_to_local), sec) - sec);
  mrb_iv_set(mrb, time, MRB_SYM(zone), zone);
  time_set_offset(time_data(mrb, time), false, true, offset_east);
}

/* A UTC time becomes the one with the same fields in a zone object, which
 * has local_to_utc */
static void
time_from_wall_clock(mrb_state *mrb, mrb_value time, mrb_value zone)
{
  PICORB_TIME *data = time_data(mrb, time);
  int64_t wall = us_to_sec(data->unixtime_us);
  long offset_east = offset_arg(mrb, wall - ask_zone(mrb, zone, MRB_SYM(local_to_utc), wall));
  data->unixtime_us = add_usec(mrb, data->unixtime_us, -(int64_t)offset_east * USEC);
  mrb_iv_set(mrb, time, MRB_SYM(zone), zone);
  time_set_offset(data, false, true, offset_east);
}

/* the zone of a Time, after the fact: Time.new(in: zone), localtime */
static void
time_set_zone(mrb_state *mrb, mrb_value time, mrb_value zone)
{
  if (zone_object_p(mrb, zone, MRB_SYM(utc_to_local))) {
    time_enter_zone(mrb, time, zone);
    return;
  }
  bool utc, fixed;
  long offset_east;
  zone_arg(mrb, zone, &utc, &fixed, &offset_east);
  time_drop_zone_object(mrb, time);
  time_set_offset(time_data(mrb, time), utc, fixed, offset_east);
}

/* a number of seconds or microseconds, by unit, among the fields: a String is
 * read with Integer(), and nil is 0 */
static void
fraction_arg(mrb_state *mrb, mrb_value v, uint32_t unit, int64_t *us, int *ns)
{
  *us = 0;
  *ns = 0;
  if (mrb_nil_p(v)) return;
  if (mrb_string_p(v)) v = mrb_int_value(mrb, Integer(v));
  uint64_t rest;
  number_to_span(mrb, v, 1, unit, us, ns, &rest);
}

/* Time.local, Time.utc and Time.new share the fields; Time.new takes
 * a 7th zone argument, Time.local and Time.utc a 7th microseconds one */

/* A month argument: a number, or its name of three letters as CRuby
 * takes ("Nov", "nov"); anything else goes through Integer() */
static mrb_int
month_arg(mrb_state *mrb, mrb_value v)
{
  if (mrb_string_p(v) && RSTRING_LEN(v) == 3) {
    static const char names[] = "janfebmaraprmayjunjulaugsepoctnovdec";
    const char *s = RSTRING_PTR(v);
    for (int i = 0; i < 12; i++) {
      const char *n = names + i * 3;
      if (tolower((unsigned char)s[0]) == n[0] && tolower((unsigned char)s[1]) == n[1] && tolower((unsigned char)s[2]) == n[2]) {
        return i + 1;
      }
    }
  }
  return Integer(v);
}

static mrb_value
time_from_fields(mrb_state *mrb, mrb_value klass, mrb_value *argv, mrb_int argc, bool utc, bool with_zone)
{
  /* the 10-argument form of Time.local and Time.utc is the order of
   * Time#to_a: sec, min, hour, mday, mon, year, wday, yday, isdst, zone */
  mrb_value reordered[6];
  bool dst = false;
  if (!with_zone && argc == 10) {
    dst = mrb_test(argv[8]);
    for (int i = 0; i < 6; i++) reordered[i] = argv[5 - i];
    argv = reordered;
    argc = 6;
  }
  mrb_int nfields = argc == 7 ? 6 : argc;
  if (argc < 1 || 7 < argc) {
    mrb_raisef(mrb, E_ARGUMENT_ERROR, "wrong number of arguments (given %d, expected 1..7)", argc);
    return mrb_nil_value();
  }
  bool fixed = false;
  long offset_east = 0;
  mrb_value zone_object = mrb_nil_value();
  bool has_usec = argc == 7 && !with_zone && !mrb_nil_p(argv[6]);
  int64_t usec_extra = 0;
  int ns_extra = 0;
  if (argc == 7) {
    if (with_zone && zone_object_p(mrb, argv[6], MRB_SYM(local_to_utc))) {
      zone_object = argv[6];
      utc = true;
    }
    else if (with_zone) zone_arg(mrb, argv[6], &utc, &fixed, &offset_east);
    else {
      fraction_arg(mrb, argv[6], NSEC_PER_USEC, &usec_extra, &ns_extra);
      if (usec_extra < 0 || USEC <= usec_extra) mrb_raise(mrb, E_ARGUMENT_ERROR, "subsecx out of range");
    }
  }
  argc = nfields;

  struct tm tm = {0};
  int64_t year = Integer(argv[0]);
  if (year < (int64_t)INT_MIN + 1900 || (int64_t)INT_MAX + 1900 < year) mrb_raise(mrb, E_RANGE_ERROR, "time out of range");
  tm.tm_year = (int)(year - 1900);

  if (1 < argc && !mrb_nil_p(argv[1])) {
    mrb_int mon = month_arg(mrb, argv[1]);
    if (mon < 1 || 12 < mon) mrb_raise(mrb, E_ARGUMENT_ERROR, "mon out of range");
    tm.tm_mon = (int)mon - 1;
  } else {
    tm.tm_mon = 0;
  }

  if (2 < argc && !mrb_nil_p(argv[2])) {
    mrb_int mday = Integer(argv[2]);
    if (mday < 1 || 31 < mday) mrb_raise(mrb, E_ARGUMENT_ERROR, "mday out of range");
    tm.tm_mday = (int)mday;
  } else {
    tm.tm_mday = 1;
  }

  if (3 < argc && !mrb_nil_p(argv[3])) {
    mrb_int hour = Integer(argv[3]);
    if (hour < 0 || 23 < hour) mrb_raise(mrb, E_ARGUMENT_ERROR, "hour out of range");
    tm.tm_hour = (int)hour;
  } else {
    tm.tm_hour = 0;
  }

  if (4 < argc && !mrb_nil_p(argv[4])) {
    mrb_int min = Integer(argv[4]);
    if (min < 0 || 59 < min) mrb_raise(mrb, E_ARGUMENT_ERROR, "min out of range");
    tm.tm_min = (int)min;
  } else {
    tm.tm_min = 0;
  }

  int64_t usec = 0;
  int ns = 0;
  if (5 < argc) {
    if (mrb_float_p(argv[5])) {
      double sec = mrb_float(argv[5]);
      if (sec != sec) mrb_raise(mrb, E_FLOATDOMAIN_ERROR, "NaN");
      if (sec < 0 || 60 < sec) mrb_raise(mrb, E_ARGUMENT_ERROR, "sec out of range");
    }
    fraction_arg(mrb, argv[5], NSEC_PER_SEC, &usec, &ns);
    if (usec < 0 || 60 * USEC < usec || (usec == 60 * USEC && ns)) {
      mrb_raise(mrb, E_ARGUMENT_ERROR, "sec out of range");
    }
    tm.tm_sec = (int)(usec / USEC);
    usec %= USEC;
    if (has_usec) {
      /* they are the whole fraction, as in CRuby */
      usec = usec_extra;
      ns = ns_extra;
    }
  } else {
    tm.tm_sec = 0;
  }
  mrb_value time = new_from_tm(mrb, klass, &tm, utc, fixed, offset_east, dst, usec, ns);
  if (!mrb_nil_p(zone_object)) time_from_wall_clock(mrb, time, zone_object);

  return time;
}

/* Time.new("2026-11-05 12:00:00[.frac][ zone]"), Time.new("2026"): the
 * string's own zone wins over in: */
static mrb_value
time_from_string(mrb_state *mrb, mrb_value klass, mrb_value str, mrb_value in_zone, mrb_value precision)
{
  /* how many digits of the second's fraction count; nil or less than 0: all */
  mrb_int digits = mrb_nil_p(precision) ? -1 : mrb_as_int(mrb, precision);
  struct tm tm;
  int nsec;
  bool has_zone, utc;
  long offset_east;
  const char *err = picorb_parse_time_string(RSTRING_PTR(str), (size_t)RSTRING_LEN(str),
                                             &tm, &nsec, &has_zone, &utc, &offset_east);
  if (err) {
    if (strcmp(err, "can't parse") == 0) mrb_raisef(mrb, E_ARGUMENT_ERROR, "can't parse: %v", str);
    mrb_raise(mrb, E_ARGUMENT_ERROR, err);
  }
  if (digits == 0 && memchr(RSTRING_PTR(str), '.', (size_t)RSTRING_LEN(str))) {
    mrb_raisef(mrb, E_ARGUMENT_ERROR, "subsecond expected after dot: %v", str);
  }
  nsec = picorb_cut_nsec(nsec, digits);
  bool fixed = has_zone && !utc;
  bool in_object = !has_zone && zone_object_p(mrb, in_zone, MRB_SYM(local_to_utc));
  if (in_object) utc = true;
  else if (!has_zone && !mrb_nil_p(in_zone)) zone_arg(mrb, in_zone, &utc, &fixed, &offset_east);
  mrb_value time = new_from_tm(mrb, klass, &tm, utc, fixed, offset_east, false, nsec / 1000, nsec % 1000);
  if (in_object) time_from_wall_clock(mrb, time, in_zone);
  return time;
}

static mrb_value
mrb_s_local(mrb_state *mrb, mrb_value klass)
{
  mrb_value *argv;
  mrb_int argc;
  mrb_get_args(mrb, "*", &argv, &argc);
  return time_from_fields(mrb, klass, argv, argc, false, false);
}

/* Time.utc(year, mon = 1, mday = 1, hour = 0, min = 0, sec = 0), Time.gm */
static mrb_value
mrb_s_utc(mrb_state *mrb, mrb_value klass)
{
  mrb_value *argv;
  mrb_int argc;
  mrb_get_args(mrb, "*", &argv, &argc);
  return time_from_fields(mrb, klass, argv, argc, true, false);
}

/* Time.at(time), Time.at(seconds), Time.at(seconds, usec), Time.at(seconds, sub, unit)
 * with unit :millisecond, :usec/:microsecond or :nsec/:nanosecond;
 * all of them with in: zone */
static mrb_value
mrb_s_at(mrb_state *mrb, mrb_value klass)
{
  mrb_value arg, sub = mrb_nil_value(), unit = mrb_nil_value();
  const mrb_sym kw_names[1] = { MRB_SYM(in) };
  mrb_value kw_values[1];
  const mrb_kwargs kwargs = { 1, 0, kw_names, kw_values, NULL };
  mrb_int argc = mrb_get_args(mrb, "o|oo:", &arg, &sub, &unit, &kwargs);
  mrb_value in_zone = mrb_undef_p(kw_values[0]) ? mrb_nil_value() : kw_values[0];
  const PICORB_TIME *from = (const PICORB_TIME *)mrb_data_check_get_ptr(mrb, arg, &mrb_time_type);
  if (from) {
    if (1 < argc) mrb_raise(mrb, E_TYPE_ERROR, "can't convert Time into an exact number");
    mrb_value time = new_from_unixtime_us_like(mrb, klass, from->unixtime_us - (int64_t)unixtime_offset * USEC, from->ns, from);
    if (!mrb_nil_p(in_zone)) time_set_zone(mrb, time, in_zone);
    else if (!mrb_nil_p(ZONE_OBJECT(arg))) mrb_iv_set(mrb, time, MRB_SYM(zone), ZONE_OBJECT(arg));
    return time;
  }
  int64_t us;
  int ns;
  uint64_t rest;
  number_to_span(mrb, arg, 1, NSEC_PER_SEC, &us, &ns, &rest);
  if (!mrb_nil_p(sub)) {
    uint32_t scale = NSEC_PER_USEC;
    if (!mrb_nil_p(unit)) {
      mrb_sym u = mrb_symbol_p(unit) ? mrb_symbol(unit) : mrb_intern_str(mrb, mrb_ensure_string_type(mrb, unit));
      if (u == MRB_SYM(millisecond)) scale = NSEC_PER_MSEC;
      else if (u == MRB_SYM(usec) || u == MRB_SYM(microsecond)) scale = NSEC_PER_USEC;
      else if (u == MRB_SYM(nsec) || u == MRB_SYM(nanosecond)) scale = 1;
      else mrb_raisef(mrb, E_ARGUMENT_ERROR, "unexpected unit: %v", unit);
    }
    int64_t sub_us;
    int sub_ns;
    uint64_t sub_rest;
    number_to_span(mrb, sub, 1, scale, &sub_us, &sub_ns, &sub_rest);
    add_span(mrb, &us, &ns, sub_us, sub_ns, UINT64_MAX - rest < sub_rest);
  }
  mrb_value time = new_from_unixtime_us(mrb, klass, us - (int64_t)unixtime_offset * USEC, ns);
  if (!mrb_nil_p(in_zone)) time_set_zone(mrb, time, in_zone);
  return time;
}

static mrb_value
time_now(mrb_state *mrb, mrb_value klass)
{
#ifdef __EMSCRIPTEN__
  double ms = emscripten_date_now();
  int64_t unixtime_us = (int64_t)(ms * 1000.0);
  return new_from_unixtime_us(mrb, klass, unixtime_us, 0);
#elif defined(NO_CLOCK_GETTIME)
  struct timeval tv;
  gettimeofday(&tv, 0);
  return new_from_unixtime_us(mrb, klass, (int64_t)tv.tv_sec * USEC + tv.tv_usec, 0);
#else
  struct timespec ts;
  clock_gettime(CLOCK_REALTIME, &ts);
  return new_from_unixtime_us(mrb, klass, (int64_t)ts.tv_sec * USEC + ts.tv_nsec / 1000, (int)(ts.tv_nsec % 1000));
#endif
}

/* Time.now(in: nil) */
static mrb_value
mrb_s_now(mrb_state *mrb, mrb_value klass)
{
  const mrb_sym kw_names[1] = { MRB_SYM(in) };
  mrb_value kw_values[1];
  const mrb_kwargs kwargs = { 1, 0, kw_names, kw_values, NULL };
  mrb_get_args(mrb, ":", &kwargs);
  mrb_value now = time_now(mrb, klass);
  if (!mrb_undef_p(kw_values[0]) && !mrb_nil_p(kw_values[0])) time_set_zone(mrb, now, kw_values[0]);
  return now;
}

/* Time.new, Time.new(year, ..., sec, zone = nil, in: nil),
 * Time.new(string, in: nil) */
static mrb_value
mrb_s_new(mrb_state *mrb, mrb_value klass)
{
  mrb_value *argv;
  mrb_int argc;
  const mrb_sym kw_names[2] = { MRB_SYM(in), MRB_SYM(precision) };
  mrb_value kw_values[2];
  const mrb_kwargs kwargs = { 2, 0, kw_names, kw_values, NULL };
  mrb_get_args(mrb, "*:", &argv, &argc, &kwargs);
  mrb_value in_zone = mrb_undef_p(kw_values[0]) ? mrb_nil_value() : kw_values[0];

  if (argc == 0) {
    mrb_value now = time_now(mrb, klass);
    if (!mrb_nil_p(in_zone)) time_set_zone(mrb, now, in_zone);
    return now;
  }
  /* a lone String is a time to parse; Strings among other arguments are
     fields, each read with Integer() */
  if (argc == 1 && mrb_string_p(argv[0])) {
    return time_from_string(mrb, klass, argv[0], in_zone, mrb_undef_p(kw_values[1]) ? mrb_nil_value() : kw_values[1]);
  }
  if (7 < argc) {
    mrb_raisef(mrb, E_ARGUMENT_ERROR, "wrong number of arguments (given %d, expected 0..7)", argc);
    return mrb_nil_value();
  }
  if (mrb_nil_p(in_zone)) {
    return time_from_fields(mrb, klass, argv, argc, false, true);
  }
  if (argc == 7) {
    mrb_raise(mrb, E_ARGUMENT_ERROR, "timezone argument given as positional and keyword arguments");
  }
  mrb_value with_in[7];
  for (mrb_int i = 0; i < argc; i++) with_in[i] = argv[i];
  for (mrb_int i = argc; i < 6; i++) with_in[i] = i == 1 || i == 2 ? mrb_fixnum_value(1) : mrb_fixnum_value(0);
  with_in[6] = in_zone;
  return time_from_fields(mrb, klass, with_in, 7, false, true);
}

/*
 * Instance methods
 */

static mrb_value
mrb_to_i(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  int64_t sec = data->unixtime_us / USEC;
  /* floored: C's / truncates toward zero before 1970 */
  if (data->unixtime_us % USEC < 0) sec--;
  return mrb_int64_value(mrb, sec);
}

static mrb_value
mrb_to_f(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_float_value(mrb, (mrb_float)picorb_us_to_f(data->unixtime_us, data->ns));
}

#define INSPECT_LENGTH 80

static mrb_value
mrb_to_s(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  struct tm *tm = &data->tm;
  char str[INSPECT_LENGTH];
  long int a = labs(data->timezone) / 60;
  int year = tm->tm_year + 1900;

  if (year < 0) {
    sprintf(str, "%05d", year);
  } else if (year < 10000) {
    sprintf(str, "%04d", year);
  } else {
    sprintf(str, "%d", year);
  }

  sprintf(str + strlen(str), "-%02d-%02d %02d:%02d:%02d",
    tm->tm_mon + 1,
    tm->tm_mday,
    tm->tm_hour,
    tm->tm_min,
    tm->tm_sec
  );
  if (data->utc) {
    strcat(str, " UTC");
  } else {
    sprintf(str + strlen(str), " %c%02d%02d",
      (0 < data->timezone ? '-' : '+'),
      (int)(a / 60),
      (int)(a % 60)
    );
  }

  return mrb_str_new_cstr(mrb, str);
}

static mrb_value
mrb_time_inspect(mrb_state *mrb, mrb_value self)
{
  if (mrb_class_p(self)) {
    return mrb_str_new_cstr(mrb, "Time");
  }

  PICORB_TIME *data = time_data(mrb, self);
  struct tm *tm = &data->tm;
  char str[INSPECT_LENGTH];
  long int a = labs(data->timezone) / 60;
  int year = tm->tm_year + 1900;

  if (year < 0) {
    sprintf(str, "%05d", year);
  } else if (year < 10000) {
    sprintf(str, "%04d", year);
  } else {
    sprintf(str, "%d", year);
  }

  sprintf(str + strlen(str), "-%02d-%02d %02d:%02d:%02d",
    tm->tm_mon + 1,
    tm->tm_mday,
    tm->tm_hour,
    tm->tm_min,
    tm->tm_sec
  );
  picorb_cat_fraction(str, picorb_nsec(data->unixtime_us, data->ns));
  if (data->utc) {
    strcat(str, " UTC");
  } else {
    sprintf(str + strlen(str), " %c%02d%02d",
      (0 < data->timezone ? '-' : '+'),
      (int)(a / 60),
      (int)(a % 60)
    );
  }

  return mrb_str_new_cstr(mrb, str);
}

static mrb_value
mrb_year(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_int_value(mrb, data->tm.tm_year + 1900);
}

static mrb_value
mrb_mon(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_int_value(mrb, data->tm.tm_mon + 1);
}

static mrb_value
mrb_mday(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_int_value(mrb, data->tm.tm_mday);
}

static mrb_value
mrb_hour(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_int_value(mrb, data->tm.tm_hour);
}

static mrb_value
mrb_min(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_int_value(mrb, data->tm.tm_min);
}

static mrb_value
mrb_sec(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_int_value(mrb, data->tm.tm_sec);
}

static mrb_value
mrb_usec(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  int64_t usec = data->unixtime_us % USEC;
  if (usec < 0) usec += USEC; /* floored, as to_i */
  return mrb_int_value(mrb, (mrb_int)usec);
}

static mrb_value
mrb_nsec(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_int_value(mrb, picorb_nsec(data->unixtime_us, data->ns));
}

static mrb_value
mrb_wday(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_int_value(mrb, data->tm.tm_wday);
}

static mrb_value
mrb_yday(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_int_value(mrb, data->tm.tm_yday + 1);
}

static mrb_value
mrb_isdst(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  mrb_value zone = ZONE_OBJECT(self);
  if (!mrb_nil_p(zone)) {
    return mrb_bool_value(answers_p(mrb, zone, MRB_SYM_Q(dst)) &&
                          mrb_test(mrb_funcall_id(mrb, zone, MRB_SYM_Q(dst), 1, self)));
  }
  return mrb_bool_value(data->tm.tm_isdst > 0);
}

/* Time#utc, #gmtime: the same instant as a UTC time, in place */
static mrb_value
mrb_time_utc(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  time_drop_zone_object(mrb, self);
  time_set_offset(data, true, false, 0);
  return self;
}

/* Time#getutc, #getgm: a UTC copy */
static mrb_value
mrb_time_getutc(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  PICORB_TIME proto = *data;
  proto.utc = 1;
  proto.fixed = 0;
  proto.timezone = 0;
  return new_from_unixtime_us_like(mrb, self, data->unixtime_us - (int64_t)unixtime_offset * USEC, data->ns, &proto);
}

/* Time#initialize_copy(other), for dup and clone: the copy comes without
 * data (no initialize runs for it), so it takes a PICORB_TIME of its own */
static mrb_value
mrb_time_init_copy(mrb_state *mrb, mrb_value copy)
{
  mrb_value src;
  mrb_get_args(mrb, "o", &src);
  if (mrb_obj_equal(mrb, copy, src)) return copy;
  if (!mrb_obj_is_instance_of(mrb, src, mrb_obj_class(mrb, copy))) {
    mrb_raise(mrb, E_TYPE_ERROR, "initialize_copy should take same class object");
  }
  PICORB_TIME *from = (PICORB_TIME *)mrb_data_get_ptr(mrb, src, &mrb_time_type);
  if (from == NULL) {
    mrb_raise(mrb, E_TYPE_ERROR, "uninitialized Time");
  }
  PICORB_TIME *to = (PICORB_TIME *)DATA_PTR(copy);
  if (to == NULL) {
    to = (PICORB_TIME *)mrb_malloc(mrb, sizeof(PICORB_TIME));
    mrb_data_init(copy, to, &mrb_time_type);
  }
  *to = *from;
  return copy;
}

/* Time#localtime(zone = nil): the local zone, or the given one, in place */
static mrb_value
mrb_time_localtime(mrb_state *mrb, mrb_value self)
{
  mrb_value zone = mrb_nil_value();
  mrb_get_args(mrb, "|o", &zone);
  time_data(mrb, self);
  time_set_zone(mrb, self, zone);
  return self;
}

/* Time#getlocal(zone = nil): a copy in the local zone or the given one */
static mrb_value
mrb_time_getlocal(mrb_state *mrb, mrb_value self)
{
  mrb_value zone = mrb_nil_value();
  mrb_get_args(mrb, "|o", &zone);
  PICORB_TIME *data = time_data(mrb, self);
  mrb_value time = new_from_unixtime_us(mrb, self, data->unixtime_us - (int64_t)unixtime_offset * USEC, data->ns);
  if (!mrb_nil_p(zone)) time_set_zone(mrb, time, zone);
  return time;
}

static mrb_value
mrb_time_utc_p(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_bool_value(data->utc);
}

/* Time#utc_offset, #gmt_offset, #gmtoff: seconds east of UTC */
static mrb_value
mrb_time_utc_offset(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  return mrb_int_value(mrb, data->utc ? 0 : (mrb_int)-data->timezone);
}

/* Time#zone: "UTC", the zone object, the local zone's abbreviation, or nil for
 * a fixed offset and on a platform that does not know the abbreviation */
static mrb_value
mrb_time_zone(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  if (data->utc) return mrb_str_new_lit(mrb, "UTC");
  if (data->fixed) return ZONE_OBJECT(self);
  const char *zone = picorb_local_zone(&data->tm);
  return zone ? mrb_str_new_cstr(mrb, zone) : mrb_nil_value();
}

static mrb_value
mrb_time_eql(mrb_state *mrb, mrb_value self)
{
  mrb_value other;
  mrb_get_args(mrb, "o", &other);
  return mrb_bool_value(mrb_time_compare(mrb, self, other) == 0);
}

static mrb_value
mrb_time_hash(mrb_state *mrb, mrb_value self)
{
  PICORB_TIME *data = time_data(mrb, self);
  int64_t us = data->unixtime_us;
  return mrb_int_value(mrb, (mrb_int)(us ^ (us >> 32) ^ ((int64_t)data->ns << 20)));
}

#define NOT_COMPARABLE (-2)

/* -1, 0 or 1 for another Time, NOT_COMPARABLE for anything else */
static int
mrb_time_compare(mrb_state *mrb, mrb_value self, mrb_value other)
{
  const PICORB_TIME *data = (const PICORB_TIME *)mrb_data_check_get_ptr(mrb, other, &mrb_time_type);
  if (!data) return NOT_COMPARABLE;
  int64_t other_unixtime_us = data->unixtime_us;
  const PICORB_TIME *self_data = time_data(mrb, self);
  int64_t self_unixtime_us = self_data->unixtime_us;
  if (self_unixtime_us < other_unixtime_us) return -1;
  if (other_unixtime_us < self_unixtime_us) return 1;
  return (data->ns < self_data->ns) - (self_data->ns < data->ns);
}

/* The sign of what a <=> returned */
static int
answer_sign(mrb_state *mrb, mrb_value answer)
{
  if (mrb_integer_p(answer)) {
    mrb_int n = mrb_integer(answer);
    return (0 < n) - (n < 0);
  }
  mrb_value zero = mrb_int_value(mrb, 0);
  if (mrb_test(mrb_funcall_id(mrb, answer, MRB_OPSYM(gt), 1, zero))) return 1;
  if (mrb_test(mrb_funcall_id(mrb, answer, MRB_OPSYM(lt), 1, zero))) return -1;
  return 0;
}

/* An object that is no Time is asked for its own <=>, as in CRuby. nil when
 * it has no answer, or when it asks this Time back. */
static mrb_value
mrb_compare(mrb_state *mrb, mrb_value self)
{
  mrb_value other;
  mrb_get_args(mrb, "o", &other);
  int order = mrb_time_compare(mrb, self, other);
  if (order != NOT_COMPARABLE) return mrb_int_value(mrb, order);
  if (MRB_RECURSIVE_BINARY_P(mrb, MRB_OPSYM(cmp), self, other)) return mrb_nil_value();
  mrb_value answer = mrb_funcall_id(mrb, other, MRB_OPSYM(cmp), 1, self);
  if (mrb_nil_p(answer)) return answer;
  return mrb_int_value(mrb, -answer_sign(mrb, answer));
}

/* As mrb_time_compare, and through <=> for what is no Time */
static int
time_order(mrb_state *mrb, mrb_value self, mrb_value other)
{
  int order = mrb_time_compare(mrb, self, other);
  if (order != NOT_COMPARABLE) return order;
  mrb_value answer = mrb_funcall_id(mrb, self, MRB_OPSYM(cmp), 1, other);
  return mrb_nil_p(answer) ? NOT_COMPARABLE : answer_sign(mrb, answer);
}

static int
time_order_or_raise(mrb_state *mrb, mrb_value self)
{
  mrb_value other;
  mrb_get_args(mrb, "o", &other);
  int order = time_order(mrb, self, other);
  if (order == NOT_COMPARABLE) {
    mrb_raisef(mrb, E_ARGUMENT_ERROR, "comparison of Time with %Y failed", other);
  }
  return order;
}

static mrb_value
mrb_eq(mrb_state *mrb, mrb_value self)
{
  mrb_value other;
  mrb_get_args(mrb, "o", &other);
  return mrb_bool_value(time_order(mrb, self, other) == 0);
}

static mrb_value
mrb_lt(mrb_state *mrb, mrb_value self)
{
  return mrb_bool_value(time_order_or_raise(mrb, self) < 0);
}

static mrb_value
mrb_lte(mrb_state *mrb, mrb_value self)
{
  return mrb_bool_value(time_order_or_raise(mrb, self) <= 0);
}

static mrb_value
mrb_gt(mrb_state *mrb, mrb_value self)
{
  return mrb_bool_value(0 < time_order_or_raise(mrb, self));
}

static mrb_value
mrb_gte(mrb_state *mrb, mrb_value self)
{
  return mrb_bool_value(0 <= time_order_or_raise(mrb, self));
}

/* self plus `sign` times a number of units of so many nanoseconds */
static mrb_value
time_plus_unit(mrb_state *mrb, mrb_value self, mrb_value number, int sign, uint32_t unit)
{
  int64_t us;
  int ns;
  uint64_t rest;
  number_to_span(mrb, number, sign, unit, &us, &ns, &rest);
  PICORB_TIME *data = time_data(mrb, self); /* after to_r and to_int */
  add_span(mrb, &us, &ns, add_usec(mrb, data->unixtime_us, -(int64_t)unixtime_offset * USEC), data->ns, 0);
  mrb_value time = new_from_unixtime_us_like(mrb, self, us, ns, data);
  mrb_value zone = ZONE_OBJECT(self);
  if (!mrb_nil_p(zone)) {
    if (answers_p(mrb, zone, MRB_SYM(utc_to_local))) time_enter_zone(mrb, time, zone);
    else time_set_offset(time_data(mrb, time), false, false, 0);
  }
  return time;
}

static mrb_value
time_plus(mrb_state *mrb, mrb_value self, mrb_value seconds, int sign)
{
  return time_plus_unit(mrb, self, seconds, sign, NSEC_PER_SEC);
}

static mrb_value
mrb_sub(mrb_state *mrb, mrb_value self)
{
  mrb_value other;
  mrb_get_args(mrb, "o", &other);

  PICORB_TIME *self_data = time_data(mrb, self);
  int64_t us = self_data->unixtime_us;

  if (mrb_data_check_get_ptr(mrb, other, &mrb_time_type)) {
    const PICORB_TIME *other_data = time_data(mrb, other);
    int64_t other_us = other_data->unixtime_us;
    int ns = self_data->ns - other_data->ns;
    /* <=: one is left for the borrow */
    if (other_us < 0 ? INT64_MAX + other_us < us : us <= INT64_MIN + other_us) {
      return mrb_float_value(mrb, ((mrb_float)us - (mrb_float)other_us) / (mrb_float)USEC);
    }
    us -= other_us;
    if (ns < 0) { ns += 1000; us--; }
    return mrb_float_value(mrb, (mrb_float)picorb_us_to_f(us, ns));
  }
  return time_plus(mrb, self, other, -1);
}

static mrb_value
mrb_add(mrb_state *mrb, mrb_value self)
{
  mrb_value other;
  mrb_get_args(mrb, "o", &other);
  time_data(mrb, self);
  if (mrb_data_check_get_ptr(mrb, other, &mrb_time_type)) {
    mrb_raise(mrb, E_TYPE_ERROR, "time + time?");
  }
  return time_plus(mrb, self, other, 1);
}

/* Time#__add_nsec(n): for the methods in Ruby, which may have no Rational */
static mrb_value
mrb_time_add_nsec(mrb_state *mrb, mrb_value self)
{
  mrb_int n;
  mrb_get_args(mrb, "i", &n);
  return time_plus_unit(mrb, self, mrb_int_value(mrb, n), 1, 1);
}

static mrb_value
mrb_time_methods(mrb_state *mrb, mrb_value self)
{
  struct RClass *class_Time = mrb_class_get_id(mrb, MRB_SYM(Time));
  struct RClass *class_TimeMethods = mrb_class_get_under_id(mrb, class_Time, MRB_SYM(TimeMethods));

  prb_time_methods *m = (prb_time_methods *)mrb_malloc(mrb, sizeof(prb_time_methods));
  m->time_now = time_now;

  mrb_value methods = mrb_obj_value(Data_Wrap_Struct(mrb, class_TimeMethods, &mrb_time_methods_type, m));
  return methods;
}

void
mrb_picoruby_time_gem_init(mrb_state *mrb)
{
  struct RClass *class_Time = mrb_define_class_id(mrb, MRB_SYM(Time), mrb->object_class);
  MRB_SET_INSTANCE_TT(class_Time, MRB_TT_CDATA);
  struct RClass *class_TimeMethods = mrb_define_class_under_id(mrb, class_Time, MRB_SYM(TimeMethods), mrb->object_class);
  MRB_SET_INSTANCE_TT(class_TimeMethods, MRB_TT_CDATA);
  /* an internal table of C functions */
  picorb_define_nocopy(mrb, class_TimeMethods);

  mrb_define_class_method_id(mrb, class_Time, MRB_SYM(unixtime_offset), mrb_s_unixtime_offset, MRB_ARGS_NONE());
  /* 1..6 fields, or the 10-argument form in the order of Time#to_a */
  mrb_define_class_method_id(mrb, class_Time, MRB_SYM(mktime), mrb_s_local, MRB_ARGS_ARG(1, 9));
  mrb_define_class_method_id(mrb, class_Time, MRB_SYM(local), mrb_s_local, MRB_ARGS_ARG(1, 9));
  mrb_define_class_method_id(mrb, class_Time, MRB_SYM(utc), mrb_s_utc, MRB_ARGS_ARG(1, 9));
  mrb_define_class_method_id(mrb, class_Time, MRB_SYM(gm), mrb_s_utc, MRB_ARGS_ARG(1, 9));
  mrb_define_class_method_id(mrb, class_Time, MRB_SYM(at), mrb_s_at, MRB_ARGS_ARG(1, 2)|MRB_ARGS_KEY(1, 0));
  mrb_define_class_method_id(mrb, class_Time, MRB_SYM(now), mrb_s_now, MRB_ARGS_KEY(1, 0));
  mrb_define_class_method_id(mrb, class_Time, MRB_SYM(new), mrb_s_new, MRB_ARGS_ANY());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(to_i), mrb_to_i, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(to_f), mrb_to_f, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(to_s), mrb_to_s, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(inspect), mrb_time_inspect, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(year), mrb_year, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(mon), mrb_mon, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(mday), mrb_mday, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(hour), mrb_hour, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(min), mrb_min, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(sec), mrb_sec, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(usec), mrb_usec, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(nsec), mrb_nsec, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(__add_nsec), mrb_time_add_nsec, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Time, MRB_SYM(wday), mrb_wday, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(yday), mrb_yday, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(isdst), mrb_isdst, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM_Q(dst), mrb_isdst, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(utc), mrb_time_utc, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(gmtime), mrb_time_utc, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(getutc), mrb_time_getutc, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(getgm), mrb_time_getutc, MRB_ARGS_NONE());
  mrb_define_private_method_id(mrb, class_Time, MRB_SYM(initialize_copy), mrb_time_init_copy, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Time, MRB_SYM(localtime), mrb_time_localtime, MRB_ARGS_OPT(1));
  mrb_define_method_id(mrb, class_Time, MRB_SYM(getlocal), mrb_time_getlocal, MRB_ARGS_OPT(1));
  mrb_define_method_id(mrb, class_Time, MRB_SYM_Q(utc), mrb_time_utc_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM_Q(gmt), mrb_time_utc_p, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(utc_offset), mrb_time_utc_offset, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(gmt_offset), mrb_time_utc_offset, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(gmtoff), mrb_time_utc_offset, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM(zone), mrb_time_zone, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_SYM_Q(eql), mrb_time_eql, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Time, MRB_SYM(hash), mrb_time_hash, MRB_ARGS_NONE());
  mrb_define_method_id(mrb, class_Time, MRB_OPSYM(cmp), mrb_compare, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Time, MRB_OPSYM(eq), mrb_eq, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Time, MRB_OPSYM(lt), mrb_lt, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Time, MRB_OPSYM(le), mrb_lte, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Time, MRB_OPSYM(gt), mrb_gt, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Time, MRB_OPSYM(ge), mrb_gte, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Time, MRB_OPSYM(sub), mrb_sub, MRB_ARGS_REQ(1));
  mrb_define_method_id(mrb, class_Time, MRB_OPSYM(add), mrb_add, MRB_ARGS_REQ(1));

  mrb_define_class_method_id(mrb, class_Time, MRB_SYM(time_methods), mrb_time_methods, MRB_ARGS_NONE());
}

void
mrb_picoruby_time_gem_final(mrb_state *mrb)
{
}
