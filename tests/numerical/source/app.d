/// Reproducible optimality checks independent of the wrapper's result storage.
module app;

import osqpd;
import std.conv : text;
import std.exception : enforce;
import std.math : abs;
import std.random : Random, uniform;
import std.stdio : writeln;

private Settings accurate() @safe
{
    Settings settings;
    settings.verbose = false;
    settings.epsAbs = settings.epsRel = 1e-9;
    return settings;
}

private struct Fixture
{
    Problem problem;
    double[] primal, dual;
    double objective;
}

// Choose optimal x and y first. P is strictly diagonally dominant and
// positive definite. A is unit lower bidiagonal, so the dual is unique.
// Build bounds satisfying complementarity and set q = -P*x - A'*y.
private Fixture generate(size_t n, ref Random random) @safe
{
    auto x = new double[n], y = new double[n];
    auto q = new double[n], lower = new double[n], upper = new double[n];
    auto diagonal = new double[n], off = new double[n], sub = new double[n];
    foreach (i; 0 .. n)
    {
        x[i] = uniform(-2.0, 2.0, random);
        diagonal[i] = uniform(1.5, 3.0, random);
        off[i] = uniform(-.4, .4, random);
        sub[i] = uniform(-.3, .3, random);
        const value = x[i] + (i ? sub[i] * x[i - 1] : 0);
        const magnitude = uniform(.5, 2.0, random);
        switch (i % 4)
        {
            case 0: // active upper bound
                lower[i] = -infinity;
                upper[i] = value;
                y[i] = magnitude;
                break;
            case 1: // active lower bound
                lower[i] = value;
                upper[i] = infinity;
                y[i] = -magnitude;
                break;
            case 2: // equality
                lower[i] = upper[i] = value;
                y[i] = magnitude;
                break;
            default: // strictly feasible
                lower[i] = value - 1;
                upper[i] = value + 1;
                y[i] = 0;
        }
    }

    auto pp = new Index[n + 1], ap = new Index[n + 1];
    auto pi = new Index[2 * n - 1], ai = new Index[2 * n - 1];
    auto px = new double[pi.length], ax = new double[ai.length];
    size_t p, a;
    double objective = 0;
    foreach (i; 0 .. n)
    {
        double gradient = diagonal[i] * x[i];
        if (i) gradient += off[i] * x[i - 1];
        if (i + 1 < n) gradient += off[i + 1] * x[i + 1];
        q[i] = -gradient - y[i] - (i + 1 < n ? sub[i + 1] * y[i + 1] : 0);
        objective += x[i] * (0.5 * gradient + q[i]);

        if (i)
        {
            pi[p] = cast(Index) (i - 1);
            px[p++] = off[i];
        }
        pi[p] = cast(Index) i;
        px[p++] = diagonal[i];
        pp[i + 1] = cast(Index) p;

        ai[a] = cast(Index) i;
        ax[a++] = 1;
        if (i + 1 < n)
        {
            ai[a] = cast(Index) (i + 1);
            ax[a++] = sub[i + 1];
        }
        ap[i + 1] = cast(Index) a;
    }
    return Fixture(Problem(CscView.fromColumns(n, pp, pi, px), q,
        CscView.fromColumns(n, ap, ai, ax), lower, upper), x, y, objective);
}

private void verify(scope const Fixture expected, SolveInfo info,
    scope const(double)[] x, scope const(double)[] y) @safe
{
    const n = expected.primal.length;
    enforce(info.status == SolveStatus.solved && x.length == n && y.length == n,
        "Expected a full primal and dual solution");
    enforce(info.primalResidual < 1e-6 && info.dualResidual < 1e-6,
        "Unexpected residual");
    enforce(abs(info.objective - expected.objective) < 1e-6 * n, "Objective mismatch");
    enforce(abs(info.dualObjective - expected.objective) < 1e-6 * n, "Dual objective mismatch");
    enforce(abs(info.dualityGap) < 1e-6 * n, "Unexpected duality gap");
    foreach (i; 0 .. n)
        if (!(abs(x[i] - expected.primal[i]) < 1e-6 &&
              abs(y[i] - expected.dual[i]) < 1e-6))
            throw new Exception(text("Mismatch at ", i, " of ", n,
                " expected ", expected.primal[i], ", ", expected.dual[i],
                " received ", x[i], ", ", y[i]));
}

private void checkFamily(size_t n, ref Random random, bool scale) @safe
{
    auto initial = generate(n, random);
    auto settings = accurate();
    if (!scale) settings.scaling = 0;
    auto solver = Solver(initial.problem, settings);
    auto first = solver.solve();
    verify(initial, first.info, first.x, first.y);

    auto x = new double[n], y = new double[n];
    foreach (iteration; 0 .. 2)
    {
        auto next = generate(n, random);
        auto p = next.problem;
        solver.updateMatrices(p.P.values, p.A.values);
        if (iteration)
        {
            solver.updateVectors(p.q, p.lower, p.upper);
            solver.coldStart();
        }
        else
        {
            solver.updateCost(p.q);
            solver.updateBounds(p.lower, p.upper);
        }
        auto info = solver.solveInto(x, y);
        verify(next, info, x, y);
    }
    solver.close();
    verify(initial, first.info, first.x, first.y);
}

private struct Entries
{
    double[] values;
    Index[] positions;
}

// Keep an independent full array for the fresh setup.
private Entries selectEntries(ref CscView matrix, scope const(double)[] replacement,
    ref Random random) @safe
{
    auto current = matrix.values.dup;
    Entries selected;
    foreach (j, ref value; current)
    {
        if (uniform(0, 3, random)) continue;
        selected.positions ~= cast(Index) j;
        value = replacement[j];
        selected.values ~= value;
    }
    matrix.values = current;
    return selected;
}

// Compare each update with a fresh setup using the latest values of both
// matrices. In particular, an A update must retain the most recent P.
private void checkMatrixUpdates(bool scale) @safe
{
    auto random = Random(541);
    auto p = generate(17, random).problem;
    auto settings = accurate();
    if (!scale) settings.scaling = 0;
    auto solver = Solver(p, settings);
    foreach (i; 0 .. 50)
    {
        auto next = generate(17, random).problem;
        if (i % 5 == 4)
        {
            auto px = selectEntries(p.P, next.P.values, random);
            auto ax = selectEntries(p.A, next.A.values, random);
            solver.updateMatrices(px.values, px.positions, ax.values, ax.positions);
        }
        else if (i % 5 == 3)
        {
            auto ax = selectEntries(p.A, next.A.values, random);
            solver.updateA(ax.values, ax.positions);
        }
        else if (i % 5 == 2)
        {
            auto px = selectEntries(p.P, next.P.values, random);
            solver.updateP(px.values, px.positions);
        }
        else if (i % 5 == 1)
        {
            p.A = next.A;
            solver.updateA(p.A.values);
        }
        else
        {
            p.P = next.P;
            solver.updateP(p.P.values);
        }
        auto fresh = solve(p, settings);
        enforce(fresh.status == SolveStatus.solved, "Fresh matrix setup failed");
        auto result = solver.solve();
        verify(Fixture(p, fresh.x, fresh.y, fresh.objective), result.info, result.x, result.y);
    }
}

private void checkConditioning() @safe
{
    // Spectrum spans eight orders of magnitude. The minimizer is (1,-2,3).
    auto problem = Problem.unconstrained(CscView.diagonal([1e-4, 1, 1e4]),
        [-1e-4, 2, -3e4]);
    auto settings = accurate();
    settings.epsAbs = settings.epsRel = 1e-11;
    auto result = solve(problem, settings);
    enforce(result.status == SolveStatus.solved && abs(result.x[0] - 1) < 1e-5 &&
        abs(result.x[1] + 2) < 1e-5 && abs(result.x[2] - 3) < 1e-5,
        "Ill-conditioned diagonal problem");
}

private void checkCertificates() @safe
{
    // x >= 1 and x <= 0. A'v must vanish and the bound pairing must be negative.
    auto p = Problem(CscView.diagonal([1]), [0],
        CscView(2, 1, [0, 2], [0, 1], [1, 1]), [1, -infinity], [infinity, 0]);
    auto infeasible = solve(p, accurate());
    auto v = infeasible.primalCertificate;
    enforce(infeasible.hasPrimalCertificate && v.length == 2 &&
        v[0] < -.99 && v[1] > .99 && abs(v[0] + v[1]) < 1e-3,
        "Invalid primal infeasibility certificate");

    // q'd < 0, Pd = 0, and d must respect the lower-only constraint on x[1].
    auto unbounded = Problem(CscView.diagonal([1, 0]), [0, -1],
        CscView(1, 2, [0, 0, 1], [0], [1]), [0], [infinity]);
    double[2] d;
    double[1] untouched = [42];
    auto info = solveInto(unbounded, d[], untouched[], accurate());
    enforce(info.hasDualCertificate && abs(d[0]) < 1e-5 && d[1] > .99 &&
        untouched[0] == 42, "Invalid dual infeasibility certificate");
}

// Repeatedly replace a live owner, including both implicit destruction and
// explicit cleanup. Keep the checks active in optimized builds.
private bool stressOwnership() @safe nothrow @nogc
{
    import std.algorithm.mutation : move;
    Index[3] offsets = [0, 1, 2];
    Index[2] rows = [0, 1];
    double[2] diag = [2, 4], ones = 1, lower = 0, q = [-1, -8], x, y;
    auto p = Problem(CscView.fromColumns(2, offsets[], rows[], diag[]), q[],
        CscView.fromColumns(2, offsets[], rows[], ones[]), lower[], ones[]);
    Settings settings;
    settings.verbose = false;
    settings.epsAbs = settings.epsRel = 1e-8;
    Solver active;
    foreach (i; 0 .. 2_000)
    {
        Solver next;
        if (!next.trySetup(p, settings).ok) return false;
        move(next, active);
        if (next.isOpen || !active.isOpen) return false;
        foreach (step; 0 .. 8)
        {
            const changed = step % 2 != 0;
            q[0] = changed ? -3 : -1;
            q[1] = changed ? -2 : -8;
            if (!active.tryUpdateCost(q[]).ok) return false;
            SolveInfo info;
            if (!active.trySolveInto(x[], y[], info).ok ||
                info.status != SolveStatus.solved) return false;
            if (!(abs(x[0] - (changed ? 1 : .5)) < 1e-6 &&
                  abs(x[1] - (changed ? .5 : 1)) < 1e-6 &&
                  abs(y[0] - (changed ? 1 : 0)) < 1e-6 &&
                  abs(y[1] - (changed ? 0 : 4)) < 1e-6)) return false;
        }
        if (i % 3 == 0)
        {
            active.close();
            active.close();
        }
    }
    return true; // last owner is still live here
}

void main() @safe
{
    auto random = Random(530);
    foreach (i; 0 .. 32)
        checkFamily(1 + 2 * i, random, i % 2 == 0);
    checkFamily(4096, random, true);
    checkMatrixUpdates(false);
    checkMatrixUpdates(true);
    writeln("40 full, 40 single indexed and 20 combined indexed updates matched fresh setups");
    checkConditioning();
    checkCertificates();
    writeln("99 known optima, conditioning and certificate checks passed");
    enforce(stressOwnership(), "Failed to move, reuse or close a workspace");
    writeln("2,000 workspace lifetimes and 16,000 buffer solves passed");
}
