/* Compile separately with the installed C headers and library. */
#include <osqp.h>
#include <math.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>

#define LAYOUT(T) printf(#T " %zu %zu\n", sizeof(T), _Alignof(T))
#define FIELD(T, f) printf(#T "." #f " %zu\n", offsetof(T, f))

int main(void) {
    LAYOUT(OSQPInt);
    LAYOUT(OSQPFloat);
#ifdef OSQP_ENABLE_PROFILING
    puts("profiling 1");
#else
    puts("profiling 0");
#endif
    LAYOUT(OSQPCscMatrix);
    LAYOUT(OSQPSettings);
    LAYOUT(OSQPInfo);
    LAYOUT(OSQPSolution);
    LAYOUT(OSQPSolver);
    FIELD(OSQPCscMatrix, p);
    FIELD(OSQPCscMatrix, x);
    FIELD(OSQPCscMatrix, owned);
    FIELD(OSQPSettings, allocate_solution);
    FIELD(OSQPSettings, rho);
    FIELD(OSQPSettings, eps_abs);
    FIELD(OSQPSettings, polish_refine_iter);
    FIELD(OSQPInfo, status_val);
    FIELD(OSQPInfo, obj_val);
    FIELD(OSQPInfo, dual_obj_val);
    FIELD(OSQPInfo, duality_gap);
    FIELD(OSQPInfo, iter);
    FIELD(OSQPInfo, rho_updates);
    FIELD(OSQPInfo, rho_estimate);
    FIELD(OSQPInfo, setup_time);
    FIELD(OSQPInfo, solve_time);
    FIELD(OSQPInfo, update_time);
    FIELD(OSQPInfo, polish_time);
    FIELD(OSQPInfo, run_time);
    FIELD(OSQPInfo, rel_kkt_error);
    FIELD(OSQPSolution, prim_inf_cert);
    FIELD(OSQPSolver, settings);
    FIELD(OSQPSolver, info);
    printf("constants %d %d %d %d %.0e\n", OSQP_SOLVED, OSQP_PRIMAL_INFEASIBLE,
           OSQP_POLISH_FAILED, OSQP_NONCVX_ERROR, OSQP_INFTY);
    printf("version %s\n", osqp_version());
    if (strcmp(osqp_version(), "1.0.0")) return 1;

    OSQPInt pp[] = {0, 1, 3}, pi[] = {0, 0, 1};
    OSQPInt ap[] = {0, 2, 4}, ai[] = {0, 1, 0, 2};
    OSQPFloat px[] = {4, 1, 2}, ax[] = {1, 1, 1, 1};
    OSQPFloat q[] = {1, 1}, l[] = {1, 0, 0}, u[] = {1, .7, .7};
    OSQPCscMatrix P, A;
    OSQPSolver *s = NULL;
    OSQPSettings settings;
    OSQPCscMatrix_set_data(&P, 2, 2, 3, px, pi, pp);
    OSQPCscMatrix_set_data(&A, 3, 2, 4, ax, ai, ap);
    osqp_set_default_settings(&settings);
    settings.verbose = 0;
    settings.eps_abs = settings.eps_rel = 1e-9;
    int failed = osqp_setup(&s, &P, q, &A, l, u, 3, 2, &settings) ||
                 osqp_solve(s) || s->info->status_val != OSQP_SOLVED;
    if (!failed) {
        const OSQPInfo *info = s->info;
        printf("solution %.8f %.8f %.8f %.8f\n", s->solution->x[0],
               s->solution->x[1], info->obj_val, info->dual_obj_val);
        failed = !(fabs(info->duality_gap) < 1e-7 && info->rho_updates >= 0 &&
                   info->rho_estimate > 0);
#ifdef OSQP_ENABLE_PROFILING
        /* Compare the accounting within one run. Durations vary across processes. */
        failed |= !(info->setup_time >= 0 && info->solve_time >= 0 &&
                    info->update_time == 0 && info->polish_time == 0 &&
                    info->run_time == info->setup_time + info->solve_time);
#endif
    }
    return osqp_cleanup(s) || failed;
}
