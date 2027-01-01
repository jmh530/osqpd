# Changelog

## Unreleased

Inspect the dual objective, signed duality gap, adaptive rho statistics
and native timings through `SolveInfo` or `SolveResult`. Check
`SolveInfo.supportsTiming` for profiling support. Rebuild applications
that use these structs because both have grown. See
[Solve diagnostics](docs/results.md#compare-the-objectives-and-inspect-rho).

When OSQP 1.0.0 times out just after a termination check, osqpd now
returns `double.nan` for unreliable objectives, the gap, residuals and
rho estimate. The returned vectors and native status are unchanged.

Change selected entries of P and A in one refactorization with
`solver.updateMatrices(pValues, pPositions, aValues, aPositions)` or
its nonthrowing `tryUpdateMatrices` counterpart. The existing two-array
overload still replaces all stored values. See
[Update selected entries together](docs/reuse.md#update-selected-entries-together).

If you store either method as a delegate, replace `auto` with an explicit
type so D can select the two-array overload. Direct calls need no changes.

```d
alias Values = const(double)[];
alias FullUpdate = void delegate(scope Values, scope Values) @safe;
alias TryFullUpdate = ApiStatus delegate(scope Values, scope Values) @safe nothrow @nogc;

FullUpdate update = &solver.updateMatrices;
TryFullUpdate tryUpdate = &solver.tryUpdateMatrices;
```

Get an editable copy with `Settings next = solver.settings;` and apply
changes with `solver.updateSettings(next)`. You can change tolerances,
iteration and time limits, logging, polishing and warm starting while keeping
the same workspace. Scaling still requires a new setup. The nonthrowing methods
`tryGetSettings` and `tryUpdateSettings` use no D GC memory. See
[Change settings between solves](docs/reuse.md#change-settings-between-solves).

## 0.2.0 (2026-12-31)

This release adds three ways to update a problem without rebuilding the
solver. Existing calls still work. The native dependency remains OSQP 1.0.0.

### Reuse a solver

- Use `Solver.updateVectors(q, lower, upper)` or `Solver.tryUpdateVectors`
  to change the linear cost and both bounds in one OSQP call. The solver
  validates all three vectors before applying any changes.
- Use `Solver.updateP` or `Solver.updateA` to replace the stored values of
  one matrix while keeping the other. The `tryUpdateP` and `tryUpdateA`
  variants return an `ApiStatus` without throwing or allocating D GC memory.
- Pass a second slice of zero-based positions to `updateP`, `updateA` or
  their `try` variants to change selected entries in the CSC value array.
  Positions must be strictly increasing. All other entries keep their values.

The [reusable solver example](example/source/app.d) shows all three updates.
The [benchmarks](benchmarks/README.md) compare them with the corresponding
C calls and measure allocation separately from timing.

### Installation and documentation

- To upgrade from 0.1.x, change the osqpd dependency in `dub.json` to
  `"~>0.2.0"` and run `dub upgrade osqpd`.
  A compatible OSQP installation needs no changes.
- The [installation guide](docs/installation.md) now covers DUB projects
  and direct builds with DMD and LDC. The [documentation site](https://jmh530.github.io/osqpd/)
  includes searchable API documentation and follows `master`.

## 0.1.0 (2026-12-28)

The first release of osqpd provides a D interface to OSQP 1.0.0 for convex
quadratic programs. It uses ordinary D slices and has no third-party D
dependencies.

### Solving problems

- Describe sparse matrices with `CscView` and combine them with the linear
  cost and bounds in a `Problem`. Helpers cover diagonal matrices and
  unconstrained problems.
- Call `solve` once or reuse a move-only `Solver`. Update costs, bounds and
  matrix values without changing the sparsity pattern. Supply a warm start
  or reset the iterates with `coldStart`.
- Keep an owned `SolveResult` across solves or pass your own buffers to
  `solveInto`. The `trySolveInto` path works in `@safe nothrow @nogc` code.
  OSQP still uses its native allocator.
- Inspect the objective, residuals, iteration count, polishing status and
  any infeasibility certificate. The `try` methods report API errors through
  `ApiStatus`. Throwing methods use `OsqpException`.

### Installation and compatibility

Install a matching OSQP 1.0.0 shared library and headers separately.
The wrapper imports `osqp.h` directly through ImportC. Use the built-in
CPU backend, double precision and unpacked settings. Both 32-bit and
64-bit indices have been tested on x86-64 Windows and Linux with
DMD 2.114.0 and LDC 1.43.0.

See the [installation guide](docs/installation.md),
[reusable solver example](example/source/app.d) and
[caller-buffer example](example/buffers/source/app.d).
