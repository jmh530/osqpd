# osqpd

[![Tests on master](https://github.com/jmh530/osqpd/actions/workflows/test.yml/badge.svg?branch=master&event=push)](https://github.com/jmh530/osqpd/actions/workflows/test.yml?query=branch%3Amaster)
[![DUB version](https://img.shields.io/dub/v/osqpd.svg)](https://code.dlang.org/packages/osqpd)

**[Documentation website](https://jmh530.github.io/osqpd/)** ·
[Installation guide](docs/installation.md) ·
[API reference](https://jmh530.github.io/osqpd/osqpd.html)

Solve convex quadratic programs in D with [OSQP 1.0.0](https://github.com/osqp/osqp/tree/v1.0.0).
Pass ordinary D slices to solve a problem once, or keep a solver open when
the coefficients or bounds change. The wrapper uses Phobos and a separately
installed OSQP shared library. It has no third-party D dependencies.

```text
minimize    0.5 x' P x + q' x
subject to  lower <= A x <= upper
```

[Build and run](#build-and-run) · [Reuse a solver](#reuse-a-solver) ·
[Results and errors](#results-and-errors) · [Problem data](#problem-data) ·
[Changelog](CHANGELOG.md)

## A first solve

In the [OSQP example](https://osqp.org/docs/examples/setup-and-solve.html),
the two variables must sum to one and each must lie between 0 and 0.7.
The quadratic cost uses the symmetric matrix `P = [[4, 1], [1, 2]]`.

```d
import osqpd;
import std.stdio : writeln;

void main()
{
    // Store only the upper triangle of P.
    auto P = CscView.fromColumns(2, [0, 1, 3], [0, 0, 1], [4, 1, 2]);
    // The three rows of A compute x[0] + x[1], x[0] and x[1].
    auto A = CscView.fromColumns(3, [0, 2, 4], [0, 1, 0, 2], [1, 1, 1, 1]);
    auto problem = Problem(P, [1, 1], A, [1, 0, 0], [1, .7, .7]);

    Settings settings;
    settings.verbose = false;
    settings.epsAbs = settings.epsRel = 1e-8;
    auto result = solve(problem, settings);
    if (result.status == SolveStatus.solved)
        writeln(result.x, "  ", result.objective); // [0.3, 0.7]  1.88
    else
        writeln(result.status);
}
```

The minimum is `1.88` at `[0.3, 0.7]`. See [Problem data](#problem-data)
for a walkthrough of the sparse matrices and bounds.

## Build and run

Use a D compiler with ImportC support and a working C preprocessor.
We tested DMD 2.114.0 and LDC 1.43.0 on Windows x64 and Linux x86-64.

### Install the native dependency

Install the **OSQP 1.0.0 shared library and matching headers** separately.
Follow the [Windows](docs/installation.md#build-osqp-on-windows) or
[Linux](docs/installation.md#build-osqp-on-linux) instructions. If OSQP is
already installed, set the [Windows paths](docs/installation.md#set-windows-paths)
or [Linux paths](docs/installation.md#set-linux-paths) in your current shell.

### Use DUB

From your application directory, add [osqpd](https://code.dlang.org/packages/osqpd).

```sh
dub add osqpd
```

For a [new project](docs/installation.md#use-dub), save the
[first example](#a-first-solve) as `source/app.d` and run `dub run`.
To select the 0.2.x series, use `"osqpd": "~>0.2.0"` under `dependencies`
in `dub.json`. If 0.2.0 is not yet on DUB, use a
[local checkout](docs/installation.md#work-from-a-local-checkout) to try the new solver methods.

### Build without DUB

Save the [first example](#a-first-solve) as `app.d` and follow the
[direct DMD and LDC instructions](docs/installation.md#build-without-dub)
to compile it with the wrapper sources.

### Run the repository example

From an [osqpd checkout](docs/installation.md#work-from-a-local-checkout),
run `dub run --root=example --compiler=ldc2 --skip-registry=all`. Substitute
`dmd` for `ldc2` to use DMD. The [example](example/source/app.d) solves the
problem above, changes the cost and makes the bounds infeasible. It then
restores feasibility, replaces each matrix in turn and changes selected entries.

## Reuse a solver

For related problems, keep one workspace and update its data. In the
[first example](#a-first-solve), replace the rest of the function body
starting at `auto result = solve(...)` with the following code.

```d
auto solver = Solver(problem, settings);
auto first = solver.solve();
solver.updateCost([0, 1]);
auto second = solver.solve(); // x = [0.5, 0.5], objective = 1.5

// Both variables must now be at least 0.6, but their sum must equal 1.
solver.updateBounds([1, .6, .6], problem.upper);
auto last = solver.solve();
if (last.hasPrimalCertificate)
    writeln(last.primalCertificate);
```

Setup copies the problem and settings into OSQP. You can reuse the input
arrays after setup. Updates affect the workspace and leave the original
`Problem` unchanged. The solver copies each update during the call.

- `updateCost(q)` replaces all n linear costs.
- `updateBounds(lower, upper)` replaces both bounds for each row. To change
  just one side, pass the current values of the other side again.
- `updateVectors(q, lower, upper)` replaces the cost and bounds in one OSQP
  call. If any vector fails validation, all three keep their previous values.
- `updateP(pValues)` replaces the upper triangle of P and keeps the current A.
  `updateA(aValues)` replaces A and keeps the current P.
  If the selected matrix has no stored entries, pass an empty slice.
  The call succeeds without entering OSQP or refactoring the system.
- To change selected entries, pass their positions as a second argument.
  For example, `solver.updateP([6, 3], [0, 2])` sets the first and third
  stored values of P to 6 and 3. Positions are zero-based offsets into
  `CscView.values`. Supply an `Index[]` in strictly increasing order and
  one finite value per position. Two empty slices leave the solver unchanged.
- Use `updateMatrices(pValues, aValues)` when both matrices change.
  Updating both matrices together takes one refactorization.
- Warm starting is on by default. Calling `warmStart(x)`, `warmStart(null, y)`
  or `warmStart(x, y)` supplies iterates and enables warm starting even if
  you disabled it at setup. An omitted iterate keeps its
  current value. `coldStart()` zeros the iterates for the next solve
  and preserves the warm-start setting.

`updateVectors`, `updateP` and `updateA` require osqpd 0.2.0 or later.
Their `tryUpdateVectors`, `tryUpdateP` and `tryUpdateA` variants return an
`ApiStatus` without throwing or allocating D GC memory. With 0.1.x, call
`updateCost` and `updateBounds` separately and pass both arrays to `updateMatrices`.

For full replacements, supply one finite value per stored entry in the
original CSC order. Include explicit zeros at setup for positions that
may become nonzero later. You must keep P positive semidefinite. A successful
update does not establish convexity. To change the sparsity pattern,
dimensions or settings, close the solver and set it up again.

A local `Solver` releases its workspace on scope exit. You can also call
`close()` repeatedly. Transfer ownership with `std.algorithm.mutation.move`.
A default-constructed, moved-from or closed solver accepts `trySetup`.

Serialize calls on each solver. With native interrupt handling enabled,
serialize solves across **all** instances in the process because OSQP
changes the process-wide Ctrl+C handler.

## Results and errors

| Output | Throws `OsqpException` on API failure | Returns `ApiStatus` |
| --- | --- | --- |
| Owned snapshot | `solver.solve()` | `solver.trySolve(result)` |
| Caller buffers | `solver.solveInto(x, y)` | `solver.trySolveInto(x, y, info)` |

The same four functions work without an open solver. Pass `problem` first
and optional `settings` last. Each call creates and releases a native
workspace. To handle errors explicitly in the [first example](#a-first-solve),
replace the solve and output lines with this code.

```d
double[2] primal;
double[3] dual;
SolveInfo diagnostics;
auto call = trySolveInto(problem, primal[], dual[], diagnostics, settings);
if (!call.ok)
    writeln(call.message);
else if (diagnostics.status == SolveStatus.solved)
    writeln(primal);
else
    writeln(diagnostics.status);
```

An **API error** means the call failed. The `try` forms return `ok == false`
with a `message` and a `nativeCode` of zero for wrapper checks. Call
`check()` on an `ApiStatus` to throw on failure. Validation errors preserve
an open workspace. A failed native data update or solve closes it because
the factorization may have changed. OSQP 1.0.0 reports interruption as a
failed call. Set up again to resume.

A **solve status** tells you what OSQP found after a successful call.
Check it before reading the output. An inaccurate status means OSQP met
a relaxed tolerance.

| Outcome | Owned result | Caller buffers |
| --- | --- | --- |
| Solved or solved inaccurate | `x` and `y` | Both written |
| Iteration or time limit | Last iterate in `x` and `y` | Both written |
| Primal infeasible, including inaccurate | `primalCertificate` | Only `y` written |
| Dual infeasible, including inaccurate | `dualCertificate` | Only `x` written |
| Nonconvex termination | No vectors, NaN objective | Neither written |

Use `hasIterate`, `hasPrimalCertificate` and `hasDualCertificate` on the result
or diagnostics to identify the available vectors. A primal certificate
shows why the constraints conflict. A dual certificate gives a direction
along which the objective decreases.

The last iterate at a limit may violate constraints. `nonConvex` can also
indicate diverging residuals in a badly scaled problem. Its objective is
`double.nan` in both output modes.

### Storage and diagnostics

- An owned `SolveResult` remains valid after updates, later solves and
  cleanup. Copying the struct shares its GC-owned arrays.
- Supply nonoverlapping buffers of exactly `solver.variableCount` doubles
  for x and `solver.constraintCount` for y. Use null for y when m is zero.
  On API failure both buffers retain their old contents.
- `solveInto` returns `SolveInfo`. The same diagnostics are available through
  `result.info` or directly as `result.status`, `result.objective`,
  `result.iterations`, `result.primalResidual`, `result.dualResidual` and
  `result.polishing`.
- The [stack-buffer example](example/buffers/source/app.d) shows setup,
  updates, solves and cleanup in `@safe nothrow @nogc` code. OSQP still
  allocates native memory. See the [benchmarks](benchmarks/README.md)
  for measured costs.

### Settings

Start with `Settings settings;` to use OSQP defaults. Set `verbose` to false
to suppress progress reports, or `polishing` to true to request refinement.
Use `epsAbs` and `epsRel` for accuracy and `maxIterations` for a work limit.

Check `Settings.supportsTimeLimit` before setting `timeLimit` in seconds.
Builds without profiling reject a custom time limit. OSQP includes setup
time in the first solve's budget and update time in later solves. If time
runs out on the first step, OSQP can return an iterate with zero reported
iterations.

## Problem data

### Read the sparse matrices

`CscView.fromColumns(rows, offsets, indices, values)` describes a matrix
in **compressed sparse column** (CSC) format. Read each column from top to
bottom and store only the entries you need. In the [first example](#a-first-solve),
P has three stored entries.

| Column | Range in the arrays | Row indices | Values |
| --- | --- | --- | --- |
| 0 | `0 .. 1` | `[0]` | `[4]` |
| 1 | `1 .. 3` | `[0, 1]` | `[1, 2]` |

Offsets start at zero. In `[0, 1, 3]`, the first two offsets mark the start
of each column and the third marks the end of storage.
The last offset must equal the length of both other arrays. Equal adjacent
offsets represent an empty column. Row indices start at zero and must increase
strictly within a column. Use `Index` for offset and row arrays you declare
yourself. The published API reference shows `Index` as `long` because it
uses 64-bit OSQP indices. With 32-bit indices the same alias resolves to `int`.

`CscView(rows, cols, offsets, indices, values)` lets you specify the column
count explicitly. Both forms borrow the arrays without copying them.
Call `problem.validate().check()` for an early check, or let setup validate
the problem automatically.

### Describe the cost and bounds

For **n** variables and **m** constraint rows, pass
`Problem(P, q, A, lower, upper)`.

| Input | Shape | Requirements |
| --- | --- | --- |
| `P` | n × n | Store the upper triangle. You must ensure P is positive semidefinite. |
| `q` | n | One linear cost per variable, with n greater than zero. |
| `A` | m × n | Store the full constraint matrix in CSC format. |
| `lower`, `upper` | m each | Each lower bound must be at most the corresponding upper bound. |

Use equal bounds for an equality. For a missing lower or upper bound, use
`-infinity` or `infinity` from osqpd. These are finite OSQP sentinels.
The wrapper rejects IEEE infinities and NaNs in all problem data.

For a diagonal objective with no constraints, insert this code after defining
`settings` in the [first example](#a-first-solve). The diagonal view borrows
its values and allocates one GC array for indices and offsets. The
unconstrained problem allocates one array of zero offsets for A.

```d
auto diagonal = CscView.diagonal([2, 4]);
auto freeProblem = Problem.unconstrained(diagonal, [-4, 4]);
double[2] x;
auto info = solveInto(freeProblem, x[], null, settings);
if (info.status == SolveStatus.solved)
    writeln(x); // [2, -1]
```

## Guides and API reference

- [Installation and troubleshooting](docs/installation.md) covers native setup, DUB and direct builds.
- [Run the tests](docs/installation.md#run-and-test) to compare C and D results and check a downstream application.
- [Preview the documentation site](site/README.md) or [generate just the API reference](docs/native.md#build-the-api-reference) with your installed headers.
- [Native interface notes](docs/native.md) explain ImportC, ABI checks and ownership.
  Use `import osqpd.raw;` to access the [OSQP C API](https://osqp.org/docs/interfaces/C.html).
- The [0.2.0 release checklist](docs/0.2.0.md) covers compatibility, packaging and native sanitizer checks.

## License

The original D wrapper is [MIT licensed](LICENSE). OSQP is a separate
[Apache-2.0 dependency](https://github.com/osqp/osqp/blob/v1.0.0/LICENSE).
The package includes no OSQP headers, sources or binaries.
