# Changelog

## Unreleased

- Use `Solver.updateVectors(q, lower, upper)` or `Solver.tryUpdateVectors`
  to change the linear cost and both bounds in one OSQP call. The solver
  validates all three vectors before applying any changes.
- Use `Solver.updateP` or `Solver.updateA` to replace the stored values of
  one matrix while keeping the other. The `tryUpdateP` and `tryUpdateA`
  variants return an `ApiStatus` without throwing or allocating D GC memory.
- Pass a second slice of zero-based positions to `updateP`, `updateA` or
  their `try` variants to change selected entries in the CSC value array.
  Positions must be strictly increasing. All other entries keep their values.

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
