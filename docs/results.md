# Results and errors

Check two things after a solve. Did the API call succeed? If it did, why
did OSQP stop? A successful call can report conflicting constraints, a
limit or an optimum.

## Check the call

`solve` and `solveInto` throw `OsqpException` if the call fails. Use
`trySolve` or `trySolveInto` to handle the same failures with an
`ApiStatus`. Here is how to check both outcomes in the
[first example](../README.md#a-first-solve). Replace the solve and output
lines inside `main`.

```d
SolveResult result;
auto call = trySolve(problem, result, settings);
if (!call.ok)
    writeln(call.message, " (native code ", call.nativeCode, ")");
else if (result.status == SolveStatus.solved)
    writeln(result.x, "  ", result.objective);
else if (result.hasPrimalCertificate)
    writeln("Conflicting constraints, certificate ", result.primalCertificate);
else
    writeln(result.status);
```

`ApiStatus.init` means success. On failure, `message` describes the problem
and `nativeCode` is zero for a wrapper check or the return code from OSQP.
Use `call.check()` to throw an `OsqpException` on failure.

## Read the solve status

Use `result.status` for an owned result or `info.status` for
[caller-provided buffers](storage.md#reuse-output-buffers). Each row
shows which vectors belong to the current solve.

| `SolveStatus` | Owned result | Caller buffers |
| --- | --- | --- |
| `solved` or `solvedInaccurate` | Primal `x` and dual `y` | Both written |
| `maxIterations` or `timeLimit` | Last iterate in `x` and `y` | Both written |
| `primalInfeasible` or `primalInfeasibleInaccurate` | `primalCertificate` | Only `y` written |
| `dualInfeasible` or `dualInfeasibleInaccurate` | `dualCertificate` | Only `x` written |
| `nonConvex` | No vectors | Neither written |

- `hasIterate` includes solutions **and** limits. At a limit the last
  iterate may violate the constraints. Check for `solved` when you require
  convergence at the requested tolerances.
- An `Inaccurate` suffix means the corresponding test passed with tolerances
  relaxed by a factor of ten. Decide whether that accuracy is acceptable.
- `hasPrimalCertificate` indicates evidence of conflicting constraints.
  The certificate has one value per constraint row. See the
  [conflicting bounds example](reuse.md#change-the-cost-and-bounds).
- `hasDualCertificate` indicates a direction of descent, with one
  value per variable. If the primal problem is feasible, its objective
  is unbounded below.
- For `nonConvex`, check that P is positive semidefinite and examine the
  scaling of the data. Diverging residuals can also trigger this status.

## Inspect diagnostics

`solveInto` returns a `SolveInfo`. An owned result exposes the same fields
through `result.info` and directly, for example `result.iterations`.

| Field | Meaning |
| --- | --- |
| `objective` | Cost at the iterate. OSQP uses `infinity` for primal infeasibility and `-infinity` for dual infeasibility. For `nonConvex` the wrapper returns `double.nan`. |
| `iterations` | Iterations reported by OSQP. A time limit can stop the first step with a count of zero. |
| `primalResidual` | Infinity norm of `A x - z`, where z is OSQP's auxiliary vector for the bounded rows. |
| `dualResidual` | Infinity norm of the stationarity residual `P x + q + A' y`. |
| `polishing` | Outcome of the optional refinement step. A failed refinement can still leave a solved problem. |

### Compare the objectives and inspect rho

**Development version.** The additional diagnostics below and the timing
fields are available in a [checkout](installation.md#work-from-a-local-checkout).
The fields in the table above also work with osqpd 0.2.0.

In the [first example](../README.md#a-first-solve), both objectives
approach 1.88 as the solver converges. Add these lines after the solve
to see how closely they agree.

```d
if (result.hasIterate)
{
    writeln("Primal and dual objectives = ", result.objective, " and ", result.dualObjective);
    writeln("Signed gap = ", result.dualityGap);
}
writeln("Rho updates = ", result.rhoUpdates, ", estimated rho = ", result.rhoEstimate);
```

`dualityGap` is the primal objective minus the dual objective. OSQP
reports a signed value, so it can be negative. At a limit, the last
iterate may violate the constraints. Check `status` before treating the
result as optimal. Without an iterate, `dualObjective` and `dualityGap`
are both `double.nan`.

Rho is the penalty parameter that OSQP adjusts to balance the primal
and dual residuals. `rhoUpdates` counts adjustments during this solve.
`rhoEstimate` is OSQP's estimate from the residuals before polishing.
It can differ from the value OSQP used.

**Time limits.** If OSQP 1.0.0 runs out of time just after a termination
check, some diagnostics can describe an earlier step. In this case the
development version of osqpd returns `double.nan` for both residuals and
`rhoEstimate`. If you get an iterate, both objectives and the gap are also
`double.nan`. An infeasibility result keeps its objective sentinel.

The vectors, status, counts and timings remain available. OSQP can report
an inaccurate outcome after its final check, so `hasIterate` alone cannot
tell you whether the gap is available. Use `isFinite` from `std.math`
before comparing the gap with a tolerance. See
[native timeout handling](native.md#ownership-and-repeated-solves).

### Read native timings

OSQP reports seconds when built with profiling. A skipped phase or a
duration below the clock's resolution can read as zero. Without profiling
all five timing fields are `double.nan`. Check support at compile time.

```d
static if (SolveInfo.supportsTiming)
    writeln("Native run time = ", result.runTime, " s");
```

| Field | What OSQP measures |
| --- | --- |
| `setupTime` | Initial workspace setup. This value stays the same on later solves. |
| `updateTime` | Data updates since setup or the previous solve. An internal update to [clear the previous status](native.md#ownership-and-repeated-solves) can contribute even if you left the problem unchanged. |
| `solveTime` | The solve phase, excluding setup, updates and polishing. |
| `polishTime` | Time recorded for optional refinement. Zero if skipped. |
| `runTime` | `solveTime + polishTime` plus `setupTime` on the first solve or `updateTime` on subsequent solves. |

These timings exclude D input validation and copying the result into D
arrays. The [runtime settings example](../example/settings/source/app.d)
shows the gap after one iteration and the timing for a second solve.

## Choose settings

Start with `Settings settings;` for OSQP defaults. An open solver has
its own copy. On the development branch, you can
[change settings between solves](reuse.md#change-settings-between-solves).
The 0.2.0 release takes settings only at setup.

- Set `verbose` to false to suppress progress reports. Native errors can
  still print diagnostics.
- `epsAbs` and `epsRel` default to 0.001. Both must be finite and
  nonnegative, and at least one must be positive. The first example sets
  both to 1e-8 to make the printed answer easy to check.
- Set `polishing` to true to request refinement. `scaling` defaults to
  ten passes. Zero disables scaling. Choose scaling at setup.
- `maxIterations` limits work per solve. The default is 4000.
- Check `Settings.supportsTimeLimit` before setting `timeLimit` in seconds.
  A custom limit requires an OSQP build with profiling. The first budget
  includes setup time. Later budgets include update time.
- `warmStarting` controls [reuse of previous iterates](reuse.md#choose-a-starting-point).

## Recover from a failed call

A validation error leaves an open solver usable. For example, if one
lower bound exceeds its upper bound, `tryUpdateVectors` rejects all three
vectors. Correct the input and retry.

A native data update or solve failure closes the solver because OSQP may
have changed the factorization. OSQP 1.0.0 also reports an interrupt as a
failed call, even though the native status enum includes `interrupted`.
Set up again with the data you want to use. The original `Problem` does
not record subsequent updates.

After a failed `trySolve`, the output is `SolveResult.init`. A failed
`trySolveInto` resets the diagnostics to `SolveInfo.init` and leaves both
buffers untouched. The initial status is `unsolved`.
