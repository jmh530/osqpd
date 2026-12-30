/// Optimized D benchmark with explicit checks that survive -release.
module bench;

import core.memory : GC;
import core.time : MonoTime;
import osqpd;
import std.conv : to;
import std.math : abs;
import std.stdio : writeln;
version (CountNative) import counts : osqpd_counts;

private enum n = 64;

private void check(scope const(double)[] x, scope const(double)[] y,
    SolveStatus status, bool which)
{
    if (status != SolveStatus.solved || x.length != n || y.length != n)
        throw new Exception("Unexpected solve outcome");
    foreach (i; 0 .. n)
    {
        if (!(abs(x[i] - (which ? .75 : .25)) < 1e-5 &&
            abs(y[i] - (which ? 1.25 : 0)) < 1e-5))
            throw new Exception("Unexpected primal or dual value");
    }
}

private void measure(bool owned)(string stage, int reps)
{
    const create = stage == "setup";
    const combined = stage == "update-combined" || stage == "batch-combined";
    const update = combined || stage == "update" || stage == "batch";
    const run = stage == "solve" || stage == "batch" || stage == "batch-combined";
    if (!(create || update || run) || reps <= 0 || reps % 2)
        throw new Exception("Expected a known workload and a positive even count");

    Index[n + 1] offsets;
    foreach (i, ref v; offsets) v = cast(Index) i;
    double[n] ones = 1, lower = 0, x, y;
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
    ulong gcBytes, calls, bytes;
    long elapsed;
    version (CountNative) const initial = osqpd_counts();
    Solver solver;
    if (!create) solver.trySetup(problem, settings).check();
    foreach (pass; 0 .. 2)
    {
        const count = pass ? reps : 50;
        // Undo the warm-up so the final check depends on the timed updates.
        if (pass && update && !run)
            solver.tryUpdateVectors(cost[0][], lower[], upper[0][]).check();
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
                    check(result.x, result.y, result.status, which);
                }
                else
                {
                    SolveInfo info;
                    solver.trySolveInto(x[], y[], info).check();
                    check(x[], y[], info.status, which);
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
        auto info = solver.solveInto(x[], y[]);
        check(x[], y[], info.status, update);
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
