/* Linked only into the Linux matrix workload check. */
#include <osqp.h>
#include <stdio.h>
#include <stdlib.h>

extern __typeof__(osqp_update_data_mat) __real_osqp_update_data_mat;

static _Noreturn void fail(const char *reason) {
    fprintf(stderr, "Unexpected matrix update: %s\n", reason);
    exit(1);
}

/* Encode each expected array, including the positions for indexed updates. */
static const char *diagonal(const OSQPFloat *values, const OSQPInt *indices, OSQPInt count) {
    if (!indices && !values && count == 0) return "-";
    if (!values || count != (indices ? 8 : 64)) fail("missing values or wrong count");
    int ones = 1, eights = 1, mixed = 1, weights = 1;
    for (OSQPInt i = 0; i < count; ++i) {
        if (indices && indices[i] != 8 * i) fail("wrong position");
        ones &= values[i] == 1;
        eights &= values[i] == 8;
        weights &= values[i] == 1.5;
        mixed &= values[i] == (i % 8 ? 1 : 8);
    }
    if (ones) return indices ? "indexed1" : "1";
    if (eights) return indices ? "indexed8" : "8";
    if (indices && weights) return "indexed1.5";
    if (!indices && mixed) return "mixed";
    fail("wrong diagonal values");
}

OSQPInt __wrap_osqp_update_data_mat(OSQPSolver *solver,
                                    const OSQPFloat *p, const OSQPInt *pi, OSQPInt np,
                                    const OSQPFloat *a, const OSQPInt *ai, OSQPInt na) {
    if (!np && !na) fail("empty update reached OSQP");
    fprintf(stderr, "%s,%s\n", diagonal(p, pi, np), diagonal(a, ai, na));
    return __real_osqp_update_data_mat(solver, p, pi, np, a, ai, na);
}
