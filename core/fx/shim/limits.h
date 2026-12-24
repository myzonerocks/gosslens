/* The two limits the published OpenFX headers reach for, from the compiler's
   own constants, so translating them needs no C library on any target: a
   system limits.h chains on into whatever sysroot the host has, and on an
   Android slice that was the host's own. */
#ifndef GOSS_FX_SHIM_LIMITS_H
#define GOSS_FX_SHIM_LIMITS_H
#define INT_MAX __INT_MAX__
#define INT_MIN (-__INT_MAX__ - 1)
#endif
