/* The parameter suite's variadic entries, read in C: a plugin passes one
   double or one pointer to a double after the fixed arguments, and C's
   stdarg reads it on every target this engine builds for, where the
   compiler refuses to for the host's own language on one of them. */
#include <stdarg.h>
#include <stddef.h>

typedef int OfxStatus;
typedef double OfxTime;
typedef OfxStatus (*GetValue)(void *param, double *into);
typedef OfxStatus (*GetValueAtTime)(void *param, OfxTime when, double *into);
typedef OfxStatus (*SetValue)(void *param, double value);
typedef OfxStatus (*SetValueAtTime)(void *param, OfxTime when, double value);

/* Bound by the host when it comes up, so this file leans on no symbol of the
   host's: a graph that links it without ever starting a host still links. */
static GetValue get_value = NULL;
static GetValueAtTime get_value_at_time = NULL;
static SetValue set_value = NULL;
static SetValueAtTime set_value_at_time = NULL;

void goss_fx_varargs_bind(GetValue a, GetValueAtTime b, SetValue c, SetValueAtTime d) {
  get_value = a;
  get_value_at_time = b;
  set_value = c;
  set_value_at_time = d;
}

OfxStatus goss_fx_param_get_value(void *param, ...) {
  va_list ap;
  va_start(ap, param);
  double *into = va_arg(ap, double *);
  va_end(ap);
  return get_value ? get_value(param, into) : 1; /* kOfxStatFailed */
}

OfxStatus goss_fx_param_get_value_at_time(void *param, OfxTime when, ...) {
  va_list ap;
  va_start(ap, when);
  double *into = va_arg(ap, double *);
  va_end(ap);
  return get_value_at_time ? get_value_at_time(param, when, into) : 1;
}

OfxStatus goss_fx_param_set_value(void *param, ...) {
  va_list ap;
  va_start(ap, param);
  double value = va_arg(ap, double);
  va_end(ap);
  return set_value ? set_value(param, value) : 1;
}

OfxStatus goss_fx_param_set_value_at_time(void *param, OfxTime when, ...) {
  va_list ap;
  va_start(ap, when);
  double value = va_arg(ap, double);
  va_end(ap);
  return set_value_at_time ? set_value_at_time(param, when, value) : 1;
}

/* A slope or an area under an animated parameter is not something this host
   answers yet, and it says so rather than returning a wrong number. */
OfxStatus goss_fx_param_derivative(void *param, OfxTime when, ...) {
  (void)param;
  (void)when;
  return 4; /* kOfxStatErrMissingHostFeature */
}

OfxStatus goss_fx_param_integral(void *param, OfxTime from, OfxTime to, ...) {
  (void)param;
  (void)from;
  (void)to;
  return 4;
}

/* The message suite's variadic entries: the text is laid out here from the
   plugin's format and arguments, with no library behind it, then handed to
   the host as one line. %s %c %d %i %u %x %f %g %% and a width are read;
   anything else is written as it came, so a message is never lost to a
   specifier this formatter does not know. */
typedef OfxStatus (*MessageSink)(void *handle, const char *type, const char *id, const char *text, int persistent);
static MessageSink message_sink = NULL;

void goss_fx_message_bind(MessageSink sink) { message_sink = sink; }

static size_t put_text(char *out, size_t at, size_t cap, const char *text) {
  while (text && *text && at + 1 < cap) out[at++] = *text++;
  return at;
}

static size_t put_unsigned(char *out, size_t at, size_t cap, unsigned long long value, unsigned base) {
  char digits[32];
  int n = 0;
  do {
    unsigned d = (unsigned)(value % base);
    digits[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10);
    value /= base;
  } while (value && n < 31);
  while (n > 0 && at + 1 < cap) out[at++] = digits[--n];
  return at;
}

static size_t put_double(char *out, size_t at, size_t cap, double value, int places) {
  if (value < 0) {
    if (at + 1 < cap) out[at++] = '-';
    value = -value;
  }
  unsigned long long whole = (unsigned long long)value;
  at = put_unsigned(out, at, cap, whole, 10);
  if (places > 0 && at + 1 < cap) out[at++] = '.';
  double rest = value - (double)whole;
  for (int i = 0; i < places && at + 1 < cap; i++) {
    rest *= 10;
    unsigned d = (unsigned)rest;
    out[at++] = (char)('0' + (d > 9 ? 9 : d));
    rest -= d;
  }
  return at;
}

static void format_message(char *out, size_t cap, const char *format, va_list ap) {
  size_t at = 0;
  const char *f = format ? format : "";
  while (*f && at + 1 < cap) {
    if (*f != '%') { out[at++] = *f++; continue; }
    f++;
    /* Flags, width and precision are read and the precision kept for a real. */
    int places = 6;
    while (*f == '-' || *f == '+' || *f == ' ' || *f == '#' || *f == '0') f++;
    while (*f >= '0' && *f <= '9') f++;
    if (*f == '.') { f++; places = 0; while (*f >= '0' && *f <= '9') places = places * 10 + (*f++ - '0'); }
    int longs = 0;
    while (*f == 'l' || *f == 'h' || *f == 'z') { if (*f == 'l') longs++; f++; }
    switch (*f) {
      case 's': at = put_text(out, at, cap, va_arg(ap, const char *)); break;
      case 'c': out[at++] = (char)va_arg(ap, int); break;
      case 'd': case 'i': {
        long long v = longs > 1 ? va_arg(ap, long long) : longs == 1 ? va_arg(ap, long) : va_arg(ap, int);
        if (v < 0) { if (at + 1 < cap) out[at++] = '-'; v = -v; }
        at = put_unsigned(out, at, cap, (unsigned long long)v, 10);
        break;
      }
      case 'u': at = put_unsigned(out, at, cap, longs > 1 ? va_arg(ap, unsigned long long) : longs == 1 ? va_arg(ap, unsigned long) : va_arg(ap, unsigned), 10); break;
      case 'x': case 'X': at = put_unsigned(out, at, cap, longs > 1 ? va_arg(ap, unsigned long long) : longs == 1 ? va_arg(ap, unsigned long) : va_arg(ap, unsigned), 16); break;
      case 'f': case 'F': case 'g': case 'G': case 'e': case 'E': at = put_double(out, at, cap, va_arg(ap, double), places > 9 ? 9 : places); break;
      case '%': out[at++] = '%'; break;
      case 0: f--; break;
      default: out[at++] = '%'; if (at + 1 < cap) out[at++] = *f; break;
    }
    if (*f) f++;
  }
  out[at] = 0;
}

OfxStatus goss_fx_message(void *handle, const char *type, const char *id, const char *format, ...) {
  char text[1024];
  va_list ap;
  va_start(ap, format);
  format_message(text, sizeof text, format, ap);
  va_end(ap);
  return message_sink ? message_sink(handle, type, id, text, 0) : 1;
}

OfxStatus goss_fx_set_persistent_message(void *handle, const char *type, const char *id, const char *format, ...) {
  char text[1024];
  va_list ap;
  va_start(ap, format);
  format_message(text, sizeof text, format, ap);
  va_end(ap);
  return message_sink ? message_sink(handle, type, id, text, 1) : 1;
}
