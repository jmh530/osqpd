module app;

import osqpd;
import std.stdio : writeln;

void main()
{
    auto problem = Problem(
        CscView(2, 2, [0, 1, 3], [0, 0, 1], [4, 1, 2]),
        [1, 1],
        CscView(3, 2, [0, 2, 4], [0, 1, 0, 2], [1, 1, 1, 1]),
        [1, 0, 0], [1, .7, .7]);
    Settings settings;
    settings.verbose = false;
    settings.epsAbs = settings.epsRel = 1e-8;

    auto solver = Solver(problem, settings);
    auto first = solver.solve();
    writeln(first.status, " x = ", first.x, ", objective = ", first.objective);

    solver.updateCost([0, 1]);
    auto second = solver.solve();
    writeln(second.status, " x = ", second.x, ", objective = ", second.objective);

    solver.updateBounds([1, .6, .6], problem.upper);
    auto last = solver.solve();
    writeln(last.status, " certificate = ", last.primalCertificate);
}
