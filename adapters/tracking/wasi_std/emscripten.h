// A kernel config names this header on the plain simd web target and asks the
// page for its core count through a js body this module has no way to carry;
// the count only picks between two kernel shapes, and the conservative shape
// is the one a module with no threads of its own wants.
#pragma once
#define EM_JS(ret, name, args, ...) static ret name args { return 1; }
