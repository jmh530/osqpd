/* Linked only into the Linux matrix workload check. */
#include <osqp.h>
#include <stdio.h>
#include <stdlib.h>

extern __typeof__(osqp_update_data_mat) __real_osqp_update_data_mat;

/* Record an omitted matrix as '-' and a full diagonal by its common value. */
static char diagonal(const OSQPFloat *values, const OSQPInt *indices, OSQPInt count) {
    if (!indices && !values && count == 0) return '-';
    if (indices || !values || count != 64) {
        fprintf(stderr, "Expected a full 64-entry diagonal or an omitted matrix\n");
        exit(1);
    }
    for (OSQPInt i = 0; i < count; ++i) {
        if (values[i] != values[0] || (values[i] != 1 && values[i] != 8)) {
            fprintf(stderr, "Expected a diagonal of all ones or all eights\n");
            exit(1);
        }
    }
    return values[0] == 1 ? '1' : '8';
}

OSQPInt __wrap_osqp_update_data_mat(OSQPSolver *solver,
                                    const OSQPFloat *p, const OSQPInt *pi, OSQPInt np,
                                    const OSQPFloat *a, const OSQPInt *ai, OSQPInt na) {
    fprintf(stderr, "%c%c\n", diagonal(p, pi, np), diagonal(a, ai, na));
    return __real_osqp_update_data_mat(solver, p, pi, np, a, ai, na);
}
