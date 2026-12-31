# Storage and allocation

Use `solve` if you want to keep each solution. Use `solveInto` if you
consume the answer before the next solve and can reuse the same memory.
Either way, keeping a `Solver` open lets you reuse OSQP's native workspace.

| Output | Throw on failure | Return `ApiStatus` |
| --- | --- | --- |
| Owned snapshot | `solver.solve()` | `solver.trySolve(result)` |
| Caller buffers | `solver.solveInto(x, y)` | `solver.trySolveInto(x, y, info)` |

All four functions also work for a single problem. Pass `problem` first
and optional `settings` last. For example, `solveInto(problem, x, y)`
creates and releases a workspace for that call.

## Input lifetimes

`CscView` and `Problem` borrow slices. Keep the arrays alive and unchanged
while the solver reads them. Copying either struct shares its storage.
After setup you can reuse the arrays because OSQP has copied the problem.
Changing the arrays still changes what a future setup with the same
`Problem` will read. Use [update methods](reuse.md) to change an open
solver. Updates and warm starts copy their inputs during the call.

Constructing a view from existing arrays with `CscView.fromColumns`
requires no allocation. Two convenience functions allocate D GC storage.

- `CscView.diagonal` borrows the diagonal values and creates one index
  array shared by the offsets and row numbers.
- `Problem.unconstrained` creates one array of zero offsets for A.

## Keep a snapshot

`solve` and `trySolve` copy the applicable vectors into D GC memory.
A `SolveResult` stays valid after the next solve, updates and cleanup.
Copying that struct shares its arrays. Use `result.x.dup` if you need
an independent mutable copy of the primal vector.

## Reuse output buffers

For the [first example](../README.md#a-first-solve), replace the solve
and output lines inside `main` with the following code. The same two
arrays hold the answers for both costs.

```d
auto solver = Solver(problem, settings);
double[2] x;
double[3] y;
double[2][2] costs = [[1, 1], [0, 1]];
foreach (ref q; costs)
{
    auto call = solver.tryUpdateCost(q[]);
    if (!call.ok)
    {
        writeln(call.message);
        break;
    }
    SolveInfo info;
    call = solver.trySolveInto(x[], y[], info);
    if (!call.ok)
    {
        writeln(call.message);
        break;
    }
    if (info.status == SolveStatus.solved)
        writeln(x, "  ", info.objective);
    else
        writeln(info.status);
}
```

The first answer is `[0.3, 0.7]` and the second is `[0.5, 0.5]`.
Read or copy each answer before the next call. For a general problem,
supply exactly `solver.variableCount` doubles for x and
`solver.constraintCount` for y. The buffers must be disjoint. Pass
`null` for y when there are no constraints.

**Check which buffers were written.** For example, primal infeasibility
puts a certificate in y and leaves the previous contents of x intact.
On API failure neither buffer changes. See the
[output table](results.md#read-the-solve-status) for all outcomes.

## Avoid D GC allocation

The [stack-buffer example](../example/buffers/source/app.d) uses
`trySetup`, `tryUpdateVectors` and `trySolveInto` in an
`@safe nothrow @nogc` function. It uses fixed-size arrays for the
matrix structure, inputs and outputs. From a
[configured checkout](installation.md#work-from-a-local-checkout), run
`dub run --root=example/buffers`. The minimizers are 0.5 and 1.25.

`trySolve` is nonthrowing but still allocates its snapshot. `solveInto`
avoids D GC allocation on success but may allocate an exception on error.
Use `trySolveInto` when both guarantees matter.

OSQP allocates native storage at setup and may allocate more during
operations such as polishing. D's `@nogc` applies only to the D garbage
collector. The [benchmarks](../benchmarks/README.md#allocations) measure
D and native allocations separately.
