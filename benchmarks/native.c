/* Independent C baseline. Keep the workload in sync with solver.d. */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <osqp.h>
#include "counts.h"

#ifdef _WIN32
#include <windows.h>
static double now(void) {
    LARGE_INTEGER count, frequency;
    QueryPerformanceFrequency(&frequency);
    QueryPerformanceCounter(&count);
    return (double) count.QuadPart / frequency.QuadPart;
}
#else
#include <time.h>
static double now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec * 1e-9;
}
#endif

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "Failed: %s\n", #expr); exit(1); } } while (0)
enum { n = 64 };
static OSQPCscMatrix I;
static OSQPInt offsets[n + 1];
static OSQPFloat ones[n], cost[2][n], lower[n], upper[2][n];
static OSQPSettings settings;

static OSQPSolver *setup(void) {
    OSQPSolver *solver = NULL;
    CHECK(!osqp_setup(&solver, &I, cost[0], &I, lower, upper[0], n, n, &settings));
    return solver;
}

static void solve(OSQPSolver *solver, int which) {
    CHECK(!osqp_solve(solver));
    CHECK(solver->info->status_val == OSQP_SOLVED);
    for (int i = 0; i < n; ++i) {
        CHECK(fabs(solver->solution->x[i] - (which ? .75 : .25)) < 1e-5);
        CHECK(fabs(solver->solution->y[i] - (which ? 1.25 : 0)) < 1e-5);
    }
}

int main(int argc, char **argv) {
    CHECK(argc == 3 && !strcmp(osqp_version(), "1.0.0") && sizeof(OSQPFloat) == 8);
    int create = !strcmp(argv[1], "setup");
    int combined = !strcmp(argv[1], "update-combined") || !strcmp(argv[1], "batch-combined");
    int update = combined || !strcmp(argv[1], "update") || !strcmp(argv[1], "batch");
    int run = !strcmp(argv[1], "solve") || !strcmp(argv[1], "batch") || !strcmp(argv[1], "batch-combined");
    int reps = atoi(argv[2]);
    CHECK((create || update || run) && reps > 0 && !(reps % 2));
    for (int i = 0; i < n; ++i) {
        offsets[i] = i;
        ones[i] = upper[0][i] = 1;
        upper[1][i] = .75;
        cost[0][i] = -.25;
        cost[1][i] = -2;
    }
    offsets[n] = n;
    OSQPCscMatrix_set_data(&I, n, n, n, ones, offsets, offsets);
    osqp_set_default_settings(&settings);
    settings.verbose = 0;
    settings.eps_abs = settings.eps_rel = 1e-6;
    NativeCounts start = {0}, end = {0};
#ifdef COUNT_NATIVE
    NativeCounts initial = osqpd_counts();
#endif
    OSQPSolver *solver = create ? NULL : setup();
    double elapsed = 0;
    for (int pass = 0; pass < 2; ++pass) {
        int count = pass ? reps : 50;
        /* Undo the warm-up so the final check depends on the timed updates. */
        if (pass && update && !run)
            CHECK(!osqp_update_data_vec(solver, cost[0], lower, upper[0]));
#ifdef COUNT_NATIVE
        start = osqpd_counts();
#endif
        double before = now();
        for (int i = 0; i < count; ++i) {
            if (create) {
                CHECK(!osqp_cleanup(setup()));
                continue;
            }
            int which = update && (i % 2);
            if (combined) {
                CHECK(!osqp_update_data_vec(solver, cost[which], lower, upper[which]));
            } else if (update) {
                CHECK(!osqp_update_data_vec(solver, cost[which], NULL, NULL));
                CHECK(!osqp_update_data_vec(solver, NULL, lower, upper[which]));
            }
            if (run) solve(solver, which);
        }
        elapsed = now() - before;
#ifdef COUNT_NATIVE
        end = osqpd_counts();
#endif
    }
    if (!run) {
        if (create) solver = setup();
        solve(solver, update);
    }
    CHECK(!osqp_cleanup(solver));
#ifdef COUNT_NATIVE
    CHECK(initial.live == osqpd_counts().live);
#endif
    printf("%.0f 0 %llu %llu\n", elapsed * 1e9, end.calls - start.calls, end.bytes - start.bytes);
    return 0;
}
