module app;

import osqpd;
import std.exception : enforce;
import std.math : abs;
import std.stdio : writeln;

void main()
{
    auto problem = Problem(
        CscView.fromColumns(2, [0, 1, 3], [0, 0, 1], [4, 1, 2]),
        [1, 1],
        CscView.fromColumns(3, [0, 2, 4], [0, 1, 0, 2], [1, 1, 1, 1]),
        [1, 0, 0], [1, .7, .7]);

    // Deliberately stop early, then raise the iteration limit on the same solver.
    Settings settings;
    settings.verbose = false;
    settings.maxIterations = 1;
    auto solver = Solver(problem, settings);
    auto first = solver.solve();
    enforce(first.status == SolveStatus.maxIterations, "Expected the iteration limit");
    writeln("First solve ended with ", first.status);

    Settings next = solver.settings;
    next.maxIterations = 500;
    next.epsAbs = next.epsRel = 1e-8;
    next.polishing = true;
    solver.updateSettings(next);

    auto result = solver.solve();
    enforce(result.status == SolveStatus.solved, "Expected an optimum");
    enforce(abs(result.objective - 1.88) < 1e-6, "Unexpected objective");
    writeln(result.status, " x = ", result.x, ", objective = ", result.objective);
    writeln("Polishing result = ", result.polishing);
}
