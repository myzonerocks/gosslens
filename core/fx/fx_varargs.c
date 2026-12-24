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
