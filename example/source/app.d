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
    Settings settings;
    settings.verbose = false;
    settings.epsAbs = settings.epsRel = 1e-8;

    auto solver = Solver(problem, settings);
    auto first = solver.solve();
    enforce(first.status == SolveStatus.solved, "Expected an optimum");
    writeln(first.status, " x = ", first.x, ", objective = ", first.objective);

    solver.updateCost([0, 1]);
    auto second = solver.solve();
    enforce(second.status == SolveStatus.solved, "Expected an updated optimum");
    writeln(second.status, " x = ", second.x, ", objective = ", second.objective);

    solver.updateBounds([1, .6, .6], problem.upper);
    auto last = solver.solve();
    enforce(last.status == SolveStatus.primalInfeasible, "Expected conflicting bounds");
    writeln(last.status, " certificate = ", last.primalCertificate);

    // Restore the original vectors and give both variables the same quadratic cost.
    solver.updateVectors(problem.q, problem.lower, problem.upper);
    solver.updateP([2, 0, 2]);
    auto symmetric = solver.solve();
    enforce(symmetric.status == SolveStatus.solved, "Expected equal shares");
    writeln("After changing P, x = ", symmetric.x); // [0.5, 0.5]

    // Change the equality to 2*x[0] + 2*x[1] = 1 and keep the new P.
    solver.updateA([2, 1, 2, 1]);
    auto rescaled = solver.solve();
    enforce(rescaled.status == SolveStatus.solved, "Expected a rescaled optimum");
    writeln("After changing A, x = ", rescaled.x); // [0.25, 0.25]

    // Restore the original equality and double the first diagonal entry of P.
    // The equality coefficients occupy positions 0 and 2 in A's value array.
    solver.updateMatrices([4], [0], [1, 1], [0, 2]);
    auto weighted = solver.solve();
    enforce(weighted.status == SolveStatus.solved, "Expected a weighted optimum");
    enforce(abs(weighted.x[0] - 1.0 / 3) < 1e-6 && abs(weighted.x[1] - 2.0 / 3) < 1e-6,
        "Unexpected shares after updating P and A");
    writeln("After updating P and A together, x = ", weighted.x); // [1/3, 2/3]
}
