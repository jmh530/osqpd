module app;

import osqpd;
import osqpd.raw : OSQPInt, OSQP_SOLVED;
import std.algorithm.mutation : move;
import std.exception : assertThrown;
import std.math : abs, isNaN;

static assert(is(Index == OSQPInt));
static assert(SolveStatus.solved == cast(Index) OSQP_SOLVED);
static assert(is(typeof(SolveInfo.rhoUpdates) == Index));
static assert(SolveInfo.supportsTiming == Settings.supportsTimeLimit);

// Explicit delegate types select the original two-slice overloads.
private alias Values = const(double)[];
private alias FullUpdate = void delegate(scope Values, scope Values) @safe;
private alias TryFullUpdate = ApiStatus delegate(scope Values, scope Values) @safe nothrow @nogc;

// The workspace must survive the return of every borrowed array.
private Solver makeSolver() @safe
{
    Index[3] pp = [0, 1, 3], pi = [0, 0, 1], ap = [0, 2, 4];
    Index[4] ai = [0, 1, 0, 2];
    double[3] px = [4, 1, 2], l = [1, 0, 0], u = [1, .7, .7];
    double[4] ax = 1;
    double[2] q = 1;
    auto problem = Problem(CscView.fromColumns(2, pp[], pi[], px[]), q[],
        CscView.fromColumns(3, ap[], ai[], ax[]), l[], u[]);
    Settings settings;
    settings.verbose = false;
    settings.epsAbs = settings.epsRel = 1e-8;
    return Solver(problem, settings);
}

private void batch(ref Solver solver) @safe nothrow @nogc
{
    assert(solver.variableCount == 2 && solver.constraintCount == 3);
    double[2] q = [0, 1], x;
    double[3] y;
    SolveInfo info;
    Settings next;
    auto status = solver.tryGetSettings(next);
    assert(status.ok && !next.verbose);
    next.maxIterations = 1000;
    status = solver.tryUpdateSettings(next);
    assert(status.ok);
    status = solver.tryUpdateCost(q[]);
    assert(status.ok);
    q[] = 9;
    status = solver.trySolveInto(x[], y[], info);
    assert(status.ok && info.status == SolveStatus.solved);
    assert(abs(info.objective - 1.5) < 1e-6);
    assert(abs(info.dualObjective - 1.5) < 1e-6 && abs(info.dualityGap) < 1e-6);
    assert(info.rhoUpdates >= 0 && info.rhoEstimate > 0);
    static if (SolveInfo.supportsTiming)
        assert(info.runTime >= info.solveTime && info.updateTime >= 0);
    else
        assert(isNaN(info.runTime) && isNaN(info.solveTime) && isNaN(info.updateTime));
    assert(abs(x[0] - .5) < 1e-6 && abs(x[1] - .5) < 1e-6);

    double[3] lower = [1, 0, 0], upper = [1, .8, .8];
    q[] = 1;
    status = solver.tryUpdateVectors(q[], lower[], upper[]);
    assert(status.ok);
    status = solver.trySolveInto(x[], y[], info);
    assert(status.ok && info.status == SolveStatus.solved);
    assert(abs(x[0] - .25) < 1e-6 && abs(x[1] - .75) < 1e-6);

    double[3] p = [2, 0, 2];
    status = solver.tryUpdateP(p[]);
    assert(status.ok);
    p[] = 0;
    status = solver.trySolveInto(x[], y[], info);
    assert(status.ok && info.status == SolveStatus.solved);
    assert(abs(x[0] - .5) < 1e-6 && abs(x[1] - .5) < 1e-6);

    double[4] a = [2, 1, 2, 1];
    status = solver.tryUpdateA(a[]);
    assert(status.ok);
    a[] = 0;
    status = solver.trySolveInto(x[], y[], info);
    assert(status.ok && info.status == SolveStatus.solved);
    assert(abs(x[0] - .25) < 1e-6 && abs(x[1] - .25) < 1e-6);

    // Change the diagonal of P and restore the original equality in A.
    // Both update methods borrow the stack arrays only during the call.
    Index[2] positions = [0, 2];
    double[2] values = [4, 2];
    status = solver.tryUpdateP(values[], positions[]);
    assert(status.ok);
    values[] = 1;
    status = solver.tryUpdateA(values[], positions[]);
    assert(status.ok);
    values[] = 0;
    positions[] = -1;
    status = solver.trySolveInto(x[], y[], info);
    assert(status.ok && info.status == SolveStatus.solved);
    assert(abs(x[0] - 1.0 / 3) < 1e-6 && abs(x[1] - 2.0 / 3) < 1e-6);

    // Change both matrices in one call, then overwrite all borrowed inputs.
    double[1] diagonal = [2];
    Index[1] first = [0];
    values[] = 2;
    positions[0] = 0;
    positions[1] = 2;
    status = solver.tryUpdateMatrices(diagonal[], first[], values[], positions[]);
    assert(status.ok);
    diagonal[] = 0;
    values[] = 0;
    first[] = -1;
    positions[] = -1;
    status = solver.trySolveInto(x[], y[], info);
    assert(status.ok && info.status == SolveStatus.solved);
    assert(abs(x[0] - .25) < 1e-6 && abs(x[1] - .25) < 1e-6);

    // Restore both matrices while keeping the updated caps of 0.8.
    p[0] = 4;
    p[1] = 1;
    p[2] = 2;
    a[] = 1;
    TryFullUpdate tryUpdate = &solver.tryUpdateMatrices;
    status = tryUpdate(p[], a[]);
    assert(status.ok);
    status = solver.trySolveInto(x[], y[], info);
    assert(status.ok && info.status == SolveStatus.solved);
    assert(abs(x[0] - .25) < 1e-6 && abs(x[1] - .75) < 1e-6);
}

private void oneShot() @safe nothrow @nogc
{
    Index[2] offsets = [0, 1], empty = [0, 0];
    Index[1] row = [0];
    double[1] p = [2], q = [-4], x;
    auto problem = Problem(CscView.fromColumns(1, offsets[], row[], p[]), q[],
        CscView.fromColumns(0, empty[], null, null), null, null);
    Settings settings;
    settings.verbose = false;
    SolveInfo info;
    auto status = trySolveInto(problem, x[], null, info, settings);
    assert(status.ok && info.status == SolveStatus.solved && abs(x[0] - 2) < .001);
    problem.P.values = null;
    status = trySolveInto(problem, x[], null, info, settings);
    assert(!status.ok && info.status == SolveStatus.unsolved);
}

void main() @safe
{
    oneShot();
    Settings settings;
    settings.verbose = false;
    settings.epsAbs = settings.epsRel = 1e-8;
    auto free = solve(Problem.unconstrained(CscView.diagonal([2, 4]), [-4, 4]), settings);
    assert(free.status == SolveStatus.solved && !free.y.length);
    assert(abs(free.x[0] - 2) < 1e-6 && abs(free.x[1] + 1) < 1e-6);
    double[2] x;
    auto p = Problem.unconstrained(CscView.diagonal([2, 4]), [-4, 4]);
    auto info = solveInto(p, x[], null, settings);
    assert(info.status == SolveStatus.solved && x[] == free.x);
    assertThrown!OsqpException(solveInto(p, x[0 .. 1], null, settings));

    SolveResult first, last;
    {
        auto a = makeSolver();
        static assert(!__traits(compiles, { auto copy = a; }));
        auto b = makeSolver();
        // A field assignment on a temporary copy would silently lose the change.
        static assert(!__traits(compiles, { a.settings.maxIterations = 3; }));
        Settings next = a.settings;
        next.epsRel = 1e-9;
        a.updateSettings(next);
        move(a, b);
        assert(!a.isOpen && b.isOpen);
        assert(b.settings == next);
        assert(!a.tryUpdateSettings(next).ok);
        assertThrown!OsqpException(a.settings);
        assert(a.variableCount == 0 && a.constraintCount == 0);
        first = b.solve();
        batch(b);
        FullUpdate update = &b.updateMatrices;
        update([2, 0, 2], [1, 1, 1, 1]);
        assert(abs(b.solve().objective - 1.5) < 1e-6);
        assertThrown!OsqpException(b.updateCost([1]));
        b.warmStart(first.x, first.y);
        b.updateBounds([1, .6, .6], [1, .7, .7]);
        last = b.solve();
        b.close();
        b.close();
        assert(b.variableCount == 0 && b.constraintCount == 0);
        assertThrown!OsqpException(b.solve());
    }
    assert(first.status == SolveStatus.solved && abs(first.objective - 1.88) < 1e-6);
    assert(abs(first.dualObjective - 1.88) < 1e-6 && abs(first.dualityGap) < 1e-6);
    static if (SolveInfo.supportsTiming)
        assert(first.runTime >= first.setupTime && first.polishTime == 0);
    assert(abs(first.x[0] - .3) < 1e-6 && abs(first.x[1] - .7) < 1e-6);
    assert(last.status == SolveStatus.primalInfeasible);
    assert(isNaN(last.dualObjective) && isNaN(last.dualityGap));
    assert(last.primalCertificate.length == 3 && abs(last.primalCertificate[0]) > .9);
}
