# Reusing a solver

Keep a `Solver` when successive problems have the same dimensions and
stored matrix positions. OSQP copies the data during setup. Each update
changes the native workspace and leaves your original `Problem` alone.

## Change the cost and bounds

Start with the [first solve](../README.md#a-first-solve). Replace everything
from `auto result = solve(problem, settings);` to the end of `main`'s body
with this code.

```d
auto solver = Solver(problem, settings);
auto first = solver.solve();
if (first.status == SolveStatus.solved)
    writeln(first.x, "  ", first.objective); // [0.3, 0.7]  1.88

solver.updateCost([0, 1]);
auto second = solver.solve();
if (second.status == SolveStatus.solved)
    writeln(second.x, "  ", second.objective); // [0.5, 0.5]  1.5

solver.updateBounds([1, .6, .6], problem.upper);
auto conflict = solver.solve();
if (conflict.hasPrimalCertificate)
    writeln(conflict.status); // primalInfeasible
```

Removing the first variable's linear cost makes an equal split optimal.
The new lower bounds then require at least 1.2 units in total. Each bound
is individually valid, but the equality still allows only one unit.
OSQP reports [primal infeasibility](results.md#read-the-solve-status).
The solver stays open, but OSQP [resets the iterates to zero](#choose-a-starting-point).

| What changed? | Call | What to supply |
| --- | --- | --- |
| Linear cost | `updateCost(q)` | All n coefficients |
| Bounds | `updateBounds(lower, upper)` | Both sides of every row, even if only one side changed |
| Cost and bounds | `updateVectors(q, lower, upper)` | All three vectors in one call |
| Quadratic cost | `updateP(pValues)` | Stored upper triangle in the original order |
| Constraints | `updateA(aValues)` | Stored values of A in the original order |
| Both matrices | `updateMatrices(pValues, aValues)` | Both value arrays for a single refactorization |
| Selected entries of both matrices | [`updateMatrices(pValues, pPositions, aValues, aPositions)`](#update-selected-entries-together) | Values and positions for each matrix (development version) |

Keep track of the current bounds if you change one side at a time.
`problem.upper` above still contains the original upper bounds. If you
have since changed them, pass the new values to preserve that change.

## Restore feasibility and change the matrices

Continue in the same function. Restore the original vectors in one call,
then change P to a diagonal matrix with identical costs for both variables.
The zero keeps the off-diagonal position available.

```d
solver.updateVectors(problem.q, problem.lower, problem.upper);
solver.updateP([2, 0, 2]);
auto equal = solver.solve();
if (equal.status == SolveStatus.solved)
    writeln(equal.x); // [0.5, 0.5]

solver.updateA([2, 1, 2, 1]);
auto scaled = solver.solve();
if (scaled.status == SolveStatus.solved)
    writeln(scaled.x); // [0.25, 0.25]
```

The new equality is `2a + 2b = 1`. The available total falls to 0.5,
and the two variables still split it equally.

## Change selected entries

Continue by restoring the original equality and doubling the quadratic
cost of the first variable. Pass new values first and their positions
second. Find the positions in the original
[CSC value arrays](problem.md#store-the-matrices-by-column).

```d
solver.updateA([1, 1], [0, 2]);
solver.updateP([4], [0]);
auto weighted = solver.solve();
if (weighted.status == SolveStatus.solved)
    writeln(weighted.x); // approximately [0.333333, 0.666667]
```

The equality coefficients both belong to row 0 of A. They sit in different
columns at positions 0 and 2. Supply strictly increasing, zero-based
`Index` positions and one finite value per position. Other entries keep
their current values. Passing two empty slices skips the update.
If a matrix has no stored entries, passing a single empty slice to
`updateP` or `updateA` also succeeds without calling OSQP.

Indexed changes save you from assembling the entire array. OSQP still
refactors the linear system. Keep P positive semidefinite after every
update. A successful update does not establish convexity.

Combined vector updates and separate or indexed updates to one matrix
require osqpd 0.2.0 or later. With 0.1.x, update the cost and bounds
separately and pass both full value arrays to `updateMatrices`.

## Update selected entries together

**Development version.** When both matrices change, you can save one
refactorization. Replace the `updateA` and `updateP` calls in the previous
example with a single call. Keep the two separate calls with osqpd 0.2.0.

```d
solver.updateMatrices(
    [4], [0],         // P: double the first diagonal entry
    [1, 1], [0, 2]);  // A: restore the original equality
```

The solution is still approximately `[0.333333, 0.666667]`. Each matrix
has its own list of positions. The lists can have different lengths.
Pass two empty slices for either matrix to keep all its values. If both
pairs are empty, an open solver skips the native call.

Both `updateMatrices` and `tryUpdateMatrices` validate all four slices
before changing either matrix. If OSQP fails during refactorization,
the solver closes. See [Recover from a failed call](results.md#recover-from-a-failed-call).

Run the [complete example](../example/source/app.d) with `dub run --root=example`
from a [development checkout](installation.md#work-from-a-local-checkout).

## Choose a starting point

OSQP normally starts from the previous iterates. After primal or dual
infeasibility, OSQP 1.0.0 [resets both iterates to zero](https://github.com/osqp/osqp/blob/v1.0.0/src/auxil.c#L635-L643)
and keeps the warm-start setting. In the recovery example above, the
first solve after restoring feasibility starts from zero. To supply a
different starting point, call `warmStart` after the updates.

Set `settings.warmStarting` to false before setup to start each solve
from zero until you explicitly enable warm starting.

- `warmStart(x)` supplies a primal guess. `warmStart(null, y)` supplies
  a dual guess. An omitted iterate keeps its value.
- `warmStart(x, y)` supplies both. Use one finite value per variable in x
  and one per constraint in y. Any explicit warm start enables warm starting.
- `coldStart()` zeros the iterates and preserves the warm-start setting.

## Change settings between solves

**Development version.** The runtime settings API is available in a
[local checkout](installation.md#work-from-a-local-checkout). With osqpd
0.2.0, set up a new solver to change settings.

If a solve reaches its iteration limit, you can give the next solve a
larger budget and start from the last iterate. To try this, go back to
the [first solve](../README.md#a-first-solve). Replace the lines inside
`main` starting at `Settings settings;` with the code below. The first
solve uses the default tolerances of 0.001 and stops after one iteration.
The second tightens both tolerances to 1e-8 and requests polishing.

```d
Settings settings;
settings.verbose = false;
settings.maxIterations = 1;
auto solver = Solver(problem, settings);
auto first = solver.solve();
writeln(first.status); // maxIterations

Settings next = solver.settings;
next.maxIterations = 500;
next.epsAbs = next.epsRel = 1e-8;
next.polishing = true;
solver.updateSettings(next);
auto result = solver.solve();
if (result.status == SolveStatus.solved)
    writeln(result.x, "  ", result.objective);
else
    writeln(result.status);
```

Run the [complete example](../example/settings/source/app.d) with
`dub run --root=example/settings` from the checkout. The second solve
returns `[0.3, 0.7]` with objective `1.88`. The new limit of 500 iterations
applies to each subsequent solve until you change it.

`solver.settings` returns a read-only snapshot of the current options.
It reflects changes such as `warmStart` enabling warm starting. Declare
`next` as `Settings` to get an editable copy. Using `auto` keeps the
snapshot read-only.

`updateSettings` replaces all [exposed options](results.md#choose-settings).
Starting with a fresh `Settings` would restore defaults for fields you leave out.
Keep `scaling` unchanged. The solver rejects the entire update if it differs.

For `nothrow @nogc` code, use `solver.tryGetSettings(next)` and
`solver.tryUpdateSettings(next)`. Check each returned `ApiStatus`.
If an update fails, the current settings and workspace stay intact.
Reading a closed solver returns an error and resets `next` to `Settings.init`.

## Manage the workspace

A local solver releases its workspace on scope exit. You can also call
`close()` repeatedly. To transfer ownership, use `std.algorithm.mutation.move`.
The source becomes closed. A default-constructed, closed or moved-from
solver accepts `trySetup(problem, settings)`. Set up again to change the
dimensions, stored positions or scaling. On the development branch you
can [change the other settings](#change-settings-between-solves) on an open solver.

For nonthrowing updates, use the corresponding `try` method, such as
`tryUpdateVectors` or `tryUpdateP`. Check the returned `ApiStatus` before
solving. If validation fails, the old data remain usable. A native data
update or solve failure [closes the workspace](results.md#recover-from-a-failed-call).

Serialize calls on each solver. If OSQP's interrupt handling is enabled,
serialize solves across **all** instances in the process. OSQP changes
the process-wide Ctrl+C handler.
