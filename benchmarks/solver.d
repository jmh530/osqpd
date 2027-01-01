/// Optimized D benchmark with explicit checks that survive -release.
module bench;

import core.memory : GC;
import core.time : MonoTime;
import osqpd;
import std.algorithm.searching : startsWith;
import std.conv : to;
import std.math : abs;
import std.stdio : writeln;
version (CountNative) import counts : osqpd_counts;

private enum n = 64;
private enum stride = 8;

private void check(scope const(double)[] x, scope const(double)[] y,
    SolveStatus status, double expectedX, double expectedY, bool subset = false)
{
    if (status != SolveStatus.solved || x.length != n || y.length != n)
        throw new Exception("Unexpected solve outcome");
    foreach (i; 0 .. n)
    {
        const unchanged = subset && i % stride != 0;
        if (!(abs(x[i] - (unchanged ? .25 : expectedX)) < 1e-5 &&
              abs(y[i] - (unchanged ? 0 : expectedY)) < 1e-5))
            throw new Exception("Unexpected primal or dual value");
    }
}

private void measure(bool owned)(string stage, int reps)
{
    const create = stage == "setup";
    const tune = stage == "settings";
    const combined = stage == "update-combined" || stage == "batch-combined";
    const update = combined || stage == "update" || stage == "batch";
    const run = stage == "solve" || stage == "batch" || stage == "batch-combined";
    const changeP = stage.startsWith("matrix-p");
    const changeA = stage.startsWith("matrix-a");
    const separate = stage == "matrix-both-separate";
    const both = separate || stage == "matrix-both-combined";
    const matrix = changeP || changeA || both;
    const suffix = changeP || changeA ? stage["matrix-p".length .. $] : "";
    const paired = suffix == "-paired";
    const indexed = suffix == "-indexed";
    const expanded = suffix == "-expanded";
    if (!(create || tune || update || run || matrix) || reps <= 0 || reps % 2 ||
        !(!suffix.length || paired || indexed || expanded))
        throw new Exception("Expected a known workload and a positive even count");

    Index[n + 1] offsets;
    foreach (i, ref v; offsets) v = cast(Index) i;
    double[n] ones = 1, eights = 8, lower = 0, x, y;
    Index[n / stride] positions;
    double[n / stride] weights = 1.5;
    double[n] mixed = 1;
    foreach (i, ref position; positions)
    {
        position = cast(Index) (i * stride);
        mixed[position] = 8;
    }
    double[n][2] cost, upper;
    cost[0][] = -.25;
    cost[1][] = -2;
    upper[0][] = 1;
    upper[1][] = .75;
    auto identity = CscView(n, n, offsets[], offsets[0 .. n], ones[]);
    auto problem = Problem(identity, cost[0][], identity, lower[], upper[0][]);
    Settings settings;
    settings.verbose = false;
    settings.epsAbs = settings.epsRel = 1e-6;
    auto limited = settings;
    limited.maxIterations = 1;
    ulong gcBytes, calls, bytes;
    long elapsed;
    version (CountNative) const initial = osqpd_counts();
    Solver solver;
    if (!create) solver.trySetup(problem, settings).check();
    // Check empty slices and skipped matrices outside the measurements.
    if (indexed && changeP)
    {
        solver.tryUpdateP(null, null).check();
        solver.updateP(ones[0 .. 0], positions[0 .. 0]);
    }
    else if (indexed && changeA)
    {
        solver.tryUpdateA(null, null).check();
        solver.updateA(ones[0 .. 0], positions[0 .. 0]);
    }
    else if (both && !separate)
    {
        auto empty = ones[0 .. 0];
        auto none = positions[0 .. 0];
        auto subset = ones[0 .. positions.length];
        solver.tryUpdateMatrices(null, null, null, null).check();
        solver.updateMatrices(empty, none, empty, none);
        solver.updateMatrices(subset, positions[], empty, none);
        solver.updateMatrices(empty, none, subset, positions[]);
    }
    foreach (pass; 0 .. 2)
    {
        const count = pass ? reps : 50;
        // Undo the warm-up so the final check depends on the timed updates.
        if (pass && tune) solver.tryUpdateSettings(settings).check();
        if (pass && update && !run)
            solver.tryUpdateVectors(cost[0][], lower[], upper[0][]).check();
        if (pass && matrix)
            solver.tryUpdateMatrices(ones[], ones[]).check();
        version (CountNative) const start = osqpd_counts();
        const allocated = GC.allocatedInCurrentThread();
        const before = MonoTime.currTime();
        foreach (i; 0 .. count)
        {
            if (create)
            {
                solver.trySetup(problem, settings).check();
                solver.close();
                continue;
            }
            if (tune)
            {
                solver.tryUpdateSettings(i % 2 ? limited : settings).check();
                continue;
            }
            if (both)
            {
                auto p = i % 2 ? weights[] : ones[0 .. positions.length];
                auto a = (i % 2 ? eights[] : ones[])[0 .. positions.length];
                if (separate)
                {
                    solver.tryUpdateP(p, positions[]).check();
                    solver.tryUpdateA(a, positions[]).check();
                }
                else
                    solver.tryUpdateMatrices(p, positions[], a, positions[]).check();
                continue;
            }
            if (changeP || changeA)
            {
                auto values = i % 2 ? (expanded ? mixed[] : eights[]) : ones[];
                if (indexed)
                {
                    auto subset = values[0 .. positions.length];
                    if (changeP) solver.tryUpdateP(subset, positions[]).check();
                    else solver.tryUpdateA(subset, positions[]).check();
                }
                else if (paired)
                    solver.tryUpdateMatrices(changeP ? values : ones[], changeA ? values : ones[]).check();
                else if (changeP)
                    solver.tryUpdateP(values).check();
                else
                    solver.tryUpdateA(values).check();
                continue;
            }
            const which = update && (i % 2);
            if (combined)
                solver.tryUpdateVectors(cost[which][], lower[], upper[which][]).check();
            else if (update)
            {
                solver.tryUpdateCost(cost[which][]).check();
                solver.tryUpdateBounds(lower[], upper[which][]).check();
            }
            if (run)
            {
                static if (owned)
                {
                    auto result = solver.solve();
                    check(result.x, result.y, result.status, which ? .75 : .25, which ? 1.25 : 0);
                }
                else
                {
                    SolveInfo info;
                    solver.trySolveInto(x[], y[], info).check();
                    check(x[], y[], info.status, which ? .75 : .25, which ? 1.25 : 0);
                }
            }
        }
        elapsed = (MonoTime.currTime() - before).total!"nsecs";
        gcBytes = GC.allocatedInCurrentThread() - allocated;
        version (CountNative)
        {
            const end = osqpd_counts();
            calls = end.calls - start.calls;
            bytes = end.bytes - start.bytes;
        }
    }
    if (!run)
    {
        if (create) solver.trySetup(problem, settings).check();
        if (tune)
        {
            if (solver.solveInto(x[], y[]).status != SolveStatus.maxIterations)
                throw new Exception("Expected the updated iteration limit");
            solver.updateSettings(settings);
        }
        auto info = solver.solveInto(x[], y[]);
        if (both) check(x[], y[], info.status, 1.0 / 8, (.25 - 1.5 / 8) / 8, true);
        else if (changeP) check(x[], y[], info.status, .25 / 8, 0, indexed || expanded);
        else if (changeA) check(x[], y[], info.status, 1.0 / 8, (.25 - 1.0 / 8) / 8, indexed || expanded);
        else check(x[], y[], info.status, update ? .75 : .25, update ? 1.25 : 0);
    }
    solver.close();
    version (CountNative)
        if (osqpd_counts().live != initial.live)
            throw new Exception("Native allocation count did not return to baseline");
    writeln(elapsed, " ", gcBytes, " ", calls, " ", bytes);
}

void main(string[] args)
{
    const reps = to!int(args[2]);
    if (args[3] == "owned") measure!true(args[1], reps);
    else measure!false(args[1], reps);
}
