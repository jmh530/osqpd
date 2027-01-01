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
enum { n = 64, stride = 8 };
static OSQPCscMatrix I;
static OSQPInt offsets[n + 1], positions[n / stride];
static OSQPFloat weights[n / stride];
static OSQPFloat ones[n], eights[n], mixed[n], cost[2][n], lower[n], upper[2][n];
static OSQPSettings settings;

static OSQPSolver *setup(void) {
    OSQPSolver *solver = NULL;
    CHECK(!osqp_setup(&solver, &I, cost[0], &I, lower, upper[0], n, n, &settings));
    return solver;
}

static void solve(OSQPSolver *solver, double expected_x, double expected_y, int subset) {
    CHECK(!osqp_solve(solver));
    CHECK(solver->info->status_val == OSQP_SOLVED);
    for (int i = 0; i < n; ++i) {
        int unchanged = subset && i % stride;
        CHECK(fabs(solver->solution->x[i] - (unchanged ? .25 : expected_x)) < 1e-5);
        CHECK(fabs(solver->solution->y[i] - (unchanged ? 0 : expected_y)) < 1e-5);
    }
}

int main(int argc, char **argv) {
    CHECK(argc == 3 && !strcmp(osqp_version(), "1.0.0") && sizeof(OSQPFloat) == 8);
    int create = !strcmp(argv[1], "setup");
    int tune = !strcmp(argv[1], "settings");
    int combined = !strcmp(argv[1], "update-combined") || !strcmp(argv[1], "batch-combined");
    int update = combined || !strcmp(argv[1], "update") || !strcmp(argv[1], "batch");
    int run = !strcmp(argv[1], "solve") || !strcmp(argv[1], "batch") || !strcmp(argv[1], "batch-combined");
    const size_t prefix = strlen("matrix-p");
    int change_p = !strncmp(argv[1], "matrix-p", prefix);
    int change_a = !strncmp(argv[1], "matrix-a", prefix);
    int separate = !strcmp(argv[1], "matrix-both-separate");
    int both = separate || !strcmp(argv[1], "matrix-both-combined");
    int matrix = change_p || change_a || both;
    const char *suffix = change_p || change_a ? argv[1] + prefix : "";
    int paired = !strcmp(suffix, "-paired");
    int indexed = !strcmp(suffix, "-indexed");
    int expanded = !strcmp(suffix, "-expanded");
    CHECK(!*suffix || paired || indexed || expanded);
    int reps = atoi(argv[2]);
    CHECK((create || tune || update || run || matrix) && reps > 0 && !(reps % 2));
    for (int i = 0; i < n; ++i) {
        offsets[i] = i;
        ones[i] = upper[0][i] = 1;
        eights[i] = 8;
        mixed[i] = i % stride ? 1 : 8;
        if (!(i % stride)) {
            positions[i / stride] = i;
            weights[i / stride] = 1.5;
        }
        upper[1][i] = .75;
        cost[0][i] = -.25;
        cost[1][i] = -2;
    }
    offsets[n] = n;
    OSQPCscMatrix_set_data(&I, n, n, n, ones, offsets, offsets);
    osqp_set_default_settings(&settings);
    settings.verbose = 0;
    settings.eps_abs = settings.eps_rel = 1e-6;
    OSQPSettings limited = settings;
    limited.max_iter = 1;
    NativeCounts start = {0}, end = {0};
#ifdef COUNT_NATIVE
    NativeCounts initial = osqpd_counts();
#endif
    OSQPSolver *solver = create ? NULL : setup();
    double elapsed = 0;
    for (int pass = 0; pass < 2; ++pass) {
        int count = pass ? reps : 50;
        /* Undo the warm-up so the final check depends on the timed updates. */
        if (pass && tune) CHECK(!osqp_update_settings(solver, &settings));
        if (pass && update && !run)
            CHECK(!osqp_update_data_vec(solver, cost[0], lower, upper[0]));
        if (pass && matrix)
            CHECK(!osqp_update_data_mat(solver, ones, NULL, n, ones, NULL, n));
#ifdef COUNT_NATIVE
        start = osqpd_counts();
#endif
        double before = now();
        for (int i = 0; i < count; ++i) {
            if (create) {
                CHECK(!osqp_cleanup(setup()));
                continue;
            }
            if (tune) {
                CHECK(!osqp_update_settings(solver, i % 2 ? &limited : &settings));
                continue;
            }
            if (both) {
                const OSQPFloat *p = i % 2 ? weights : ones;
                const OSQPFloat *a = i % 2 ? eights : ones;
                const OSQPInt length = n / stride;
                if (separate) {
                    CHECK(!osqp_update_data_mat(solver, p, positions, length, NULL, NULL, 0));
                    CHECK(!osqp_update_data_mat(solver, NULL, NULL, 0, a, positions, length));
                } else {
                    CHECK(!osqp_update_data_mat(solver, p, positions, length, a, positions, length));
                }
                continue;
            }
            if (change_p || change_a) {
                const OSQPFloat *values = i % 2 ? (expanded ? mixed : eights) : ones;
                const OSQPInt *indices = indexed ? positions : NULL;
                OSQPInt length = indexed ? n / stride : n;
                const OSQPFloat *p = change_p ? values : (paired ? ones : NULL);
                const OSQPFloat *a = change_a ? values : (paired ? ones : NULL);
                CHECK(!osqp_update_data_mat(solver, p, p ? indices : NULL, p ? length : 0,
                                            a, a ? indices : NULL, a ? length : 0));
                continue;
            }
            int which = update && (i % 2);
            if (combined) {
                CHECK(!osqp_update_data_vec(solver, cost[which], lower, upper[which]));
            } else if (update) {
                CHECK(!osqp_update_data_vec(solver, cost[which], NULL, NULL));
                CHECK(!osqp_update_data_vec(solver, NULL, lower, upper[which]));
            }
            if (run) solve(solver, which ? .75 : .25, which ? 1.25 : 0, 0);
        }
        elapsed = now() - before;
#ifdef COUNT_NATIVE
        end = osqpd_counts();
#endif
    }
    if (!run) {
        if (create) solver = setup();
        if (tune) {
            CHECK(!osqp_solve(solver));
            CHECK(solver->info->status_val == OSQP_MAX_ITER_REACHED);
            CHECK(!osqp_update_settings(solver, &settings));
        }
        if (both) solve(solver, 1.0 / 8, (.25 - 1.5 / 8) / 8, 1);
        else if (change_p) solve(solver, .25 / 8, 0, indexed || expanded);
        else if (change_a) solve(solver, 1.0 / 8, (.25 - 1.0 / 8) / 8, indexed || expanded);
        else solve(solver, update ? .75 : .25, update ? 1.25 : 0, 0);
    }
    CHECK(!osqp_cleanup(solver));
#ifdef COUNT_NATIVE
    CHECK(initial.live == osqpd_counts().live);
#endif
    printf("%.0f 0 %llu %llu\n", elapsed * 1e9, end.calls - start.calls, end.bytes - start.bytes);
    return 0;
}
