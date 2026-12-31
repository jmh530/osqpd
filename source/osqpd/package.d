/**
Solve convex quadratic programs with OSQP 1.0.0.

Use `import osqpd;` to get the matrix and solver APIs. Describe the quadratic
cost and linear constraints with $(LINK2 matrix.html#Problem, Problem).
Call $(LINK2 solver.html#solve, solve) once or keep a
$(LINK2 solver.html#Solver, Solver) to change the data and solve again.
Check $(LINK2 solver.html#SolveStatus, SolveStatus) before using the solution.

For example, the minimum of x squared minus four times x occurs at x = 2.
---
import osqpd;
import std.math : abs;

void main()
{
    auto problem = Problem.unconstrained(CscView.diagonal([2]), [-4]);
    Settings settings;
    settings.verbose = false;
    auto result = solve(problem, settings);
    assert(result.status == SolveStatus.solved);
    assert(abs(result.x[0] - 2) < 0.001);
}
---

Use $(LINK2 solver.html#trySolve, trySolve) to handle API failures without
exceptions. A successful call can still report infeasibility. For reusable
output buffers, choose $(LINK2 solver.html#solveInto, solveInto) or
$(LINK2 solver.html#trySolveInto, trySolveInto). The latter also works in
`nothrow @nogc` code. OSQP still allocates native memory. For the native
C API, import `osqpd.raw` separately.

See_Also:
    $(LINK2 matrix.html, Problem data and validation),
    $(LINK2 solver.html, Solving and interpreting results),
    $(LINK2 raw.html, Native C interface).
*/
module osqpd;

public import osqpd.matrix;
public import osqpd.solver;
