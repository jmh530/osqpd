module app;

import osqpd;
import std.stdio : writeln;

// Minimize x² + q x, first over [0, 1] and then over [0, 1.25] with a new cost.
private ApiStatus batch(out double[2] answers) @safe nothrow @nogc
{
    Index[2] offsets = [0, 1];
    Index[1] row = [0];
    double[1] p = [2], a = [1], q = [-1], lower = [0], upper = [1];
    auto problem = Problem(CscView(1, 1, offsets[], row[], p[]), q[],
        CscView(1, 1, offsets[], row[], a[]), lower[], upper[]);

    Settings settings;
    settings.verbose = false;
    settings.epsAbs = settings.epsRel = 1e-8;
    Solver solver;
    auto status = solver.trySetup(problem, settings);
    if (!status.ok) return status;
    double[1] x, y;
    foreach (i, ref answer; answers)
    {
        if (i)
        {
            q[0] = -3;
            upper[0] = 1.25;
            status = solver.tryUpdateVectors(q[], lower[], upper[]);
            if (!status.ok) return status;
        }
        SolveInfo info;
        status = solver.trySolveInto(x[], y[], info);
        if (!status.ok) return status;
        if (info.status != SolveStatus.solved)
            return ApiStatus("This batch requires a solved result");
        answer = x[0];
    }
    return ApiStatus.init;
}

void main()
{
    double[2] answers;
    batch(answers).check();
    writeln("Minimizers = ", answers);
}
