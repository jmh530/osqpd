# osqpd

A D library for convex quadratic programs using [OSQP 1.0.0](https://github.com/osqp/osqp/tree/v1.0.0).
The core uses D slices, Phobos and a separately installed native library.
DMD and LDC read the installed `osqp.h` directly through ImportC.

```text
minimize    0.5 x' P x + q' x
subject to  lower <= A x <= upper
```

## Solve a problem

This is the [OSQP setup example](https://osqp.org/docs/examples/setup-and-solve.html).
Only the upper triangle of the symmetric matrix P is stored.

```d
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
    auto result = solve(problem, settings);
    if (result.status == SolveStatus.solved)
        writeln(result.x, "  ", result.objective); // [0.3, 0.7]  1.88
}
```

For a sequence of related problems, replace the call to `solve` with a
[reusable solver](example/source/app.d).

```d
auto solver = Solver(problem, settings);
auto first = solver.solve();
solver.updateCost([0, 1]);
auto second = solver.solve(); // x = [0.5, 0.5], objective = 1.5
solver.updateBounds([1, .6, .6], problem.upper);
auto last = solver.solve();
assert(last.status == SolveStatus.primalInfeasible);
writeln(last.primalCertificate);
```

For a diagonal objective without constraints, the same settings work with
two convenience constructors.

```d
auto diagonal = CscView.diagonal([2, 4]);
auto freeProblem = Problem.unconstrained(diagonal, [-4, 4]);
double[2] x;
auto info = solveInto(freeProblem, x[], null, settings);
if (info.status == SolveStatus.solved)
    writeln(x); // [2, -1]
```

## Install the native dependency

Use a standard non-embedded build with the built-in CPU backend, double precision,
unpacked settings and the shared library. Both 32- and 64-bit **indices** work
on x86-64. Use `Index` for CSC arrays. It aliases the installed `OSQPInt`.

**Keep the headers, import library and loaded shared library from one build.**
The directory in `OSQP_INCLUDE_DIR` must contain both `osqp.h` and the generated
`osqp_configure.h`. A source-only header directory is insufficient. A version
match alone cannot detect a different index width, packing or precision.
A mismatch can corrupt memory. When changing installations, rebuild the
library and applications with `dub --force` and recheck the runtime search path.

The commands below run outside the wrapper checkout and require Git, CMake
and a native toolchain. CMake fetches QDLDL. Set `OSQP_USE_LONG=OFF` for
32-bit indices and use a fresh build directory and prefix for each variant.

### Linux

```sh
prefix="$HOME/.local/osqp-1.0.0"
git clone --depth 1 --branch v1.0.0 https://github.com/osqp/osqp.git
cmake -S osqp -B osqp-build -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_BUILD_TYPE=Release -DOSQP_USE_LONG=ON \
    -DOSQP_BUILD_STATIC_LIB=OFF -DOSQP_BUILD_DEMO_EXE=OFF
cmake --build osqp-build --target install --parallel
export OSQP_INCLUDE_DIR="$prefix/include/osqp"
export LIBRARY_PATH="$prefix/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
export LD_LIBRARY_PATH="$prefix/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
```

### Windows

Use an x64 Visual Studio developer PowerShell. Check that `cmake --help`
lists the Visual Studio 17 2022 generator. If it is missing, use
`Get-Command cmake -All` to check for a conflicting installation such as
Rtools. Visual Studio's C++ CMake tools include a compatible executable.

```powershell
$prefix = "$HOME\osqp-1.0.0"
git clone --depth 1 --branch v1.0.0 https://github.com/osqp/osqp.git
cmake -S osqp -B osqp-build -G "Visual Studio 17 2022" -A x64 "-DCMAKE_INSTALL_PREFIX=$prefix" -DOSQP_USE_LONG=ON -DOSQP_BUILD_STATIC_LIB=OFF -DOSQP_BUILD_DEMO_EXE=OFF
cmake --build osqp-build --config Release --target INSTALL
$env:OSQP_INCLUDE_DIR = "$prefix\include\osqp"
$env:OSQP_LIB_DIR = "$prefix\lib"
$env:PATH = "$prefix\bin;$env:PATH"
```

DUB links `osqp.lib` on Windows and `-losqp` on POSIX. Ensure the loader
finds the matching `osqp.dll` or `libosqp.so` when running your application.
For DMD 2.114.0 use MSVC 14.44. See the [Windows debug build notes](docs/native.md#windows-debug-builds).

## Run and test

From the osqpd checkout, in the same environment as the native installation,
run either the individual DUB commands or the complete checks.

```sh
dub test --compiler=ldc2 --skip-registry=all
dub run --root=tests/numerical --compiler=ldc2 --skip-registry=all
dub run --root=example --compiler=ldc2 --skip-registry=all
dub run --root=example/buffers --compiler=ldc2 --skip-registry=all
dub run --root=tests/consumer --compiler=ldc2 --skip-registry=all
```

```sh
python3 tests/run.py dmd
python3 tests/run.py ldc2
```

On Windows use `python` in an x64 developer shell. The Python 3 runner
compares the C and D probes and checks lifetime annotations with DIP1000.
It runs the unit, numerical and ownership tests, executes both examples
and builds a fresh consumer outside the repository. Two negative tests
intentionally trigger OSQP diagnostics about a nonconvex setup and a
non-quasidefinite update. Check the test process exit status.

For another local DUB package, add a path dependency to its `dub.json`.

```json
{
    "dependencies": {
        "osqpd": {"path": "../osqpd"}
    }
}
```

## Data and lifetime rules

- `CscView(rows, cols, offsets, indices, values)` borrows its arrays.
  Offsets start at zero, have length `cols + 1`, and end at the common
  length of indices and values. Within each column, zero-based row numbers
  must strictly increase. Empty columns have equal adjacent offsets.
- `CscView.fromColumns(rows, offsets, indices, values)` infers the column
  count from the offsets without allocating. `CscView.diagonal(values)`
  borrows its values, including explicit zeros, and allocates one GC array
  for both offsets and row indices.
- `Problem(P, q, A, lower, upper)` requires a positive number of variables
  and a positive semidefinite P. The wrapper checks structure and finite
  coefficients. The caller is responsible for convexity.
- Use `-infinity` and `infinity` from osqpd for missing bounds. IEEE
  infinities and NaNs are rejected. `Problem.unconstrained(P, q)` borrows P
  and q and allocates one GC array of zero offsets. To supply the offsets
  yourself, use a zero-row A with empty bounds.
- Setup copies the problem into OSQP. The wrapper retains no input slices.
  Update and warm-start inputs may also be reused immediately after the call.
- A local `Solver` owns one workspace and releases it on scope exit.
  Transfer ownership with `std.algorithm.mutation.move`. Calling `close()`
  repeatedly is safe. A default-constructed or closed solver accepts
  `trySetup(problem, settings)`. Serialize access to each solver. With native
  interrupt handling enabled, serialize solves across **all** instances in
  the process because OSQP changes the process-wide Ctrl+C handler.
- `Settings` starts with OSQP defaults. Common overrides are `verbose`,
  `polishing`, `warmStarting`, `scaling`, `maxIterations`, `epsAbs`,
  `epsRel` and `timeLimit` in seconds. Check `Settings.supportsTimeLimit`
  before setting a limit. On builds without native profiling, setup rejects
  any value other than the default.
- `updateCost(q)` and `updateBounds(lower, upper)` replace full vectors.
  To change just the lower bounds, pass the current upper bounds again.
  `updateMatrices(pValues, aValues)` replaces both value arrays in their
  original CSC order. Pattern changes require new setup. Validation failures
  leave the solver usable. A native update or solve error closes it because
  the factorization may already have changed. This includes interruption,
  which OSQP 1.0.0 reports as a failed API call. Set up again to resume.
- Warm starting is enabled by default. Use `warmStart(x)`, `warmStart(null, y)`
  or `warmStart(x, y)` to supply iterates. `coldStart()` zeros the iterates
  and preserves the warm-start setting.

## Outcomes and allocation

`solve` returns a `SolveResult` whose arrays remain valid after updates,
later solves and destruction. Copying this D struct shares those arrays.
Inspect `status`, `iterations`, `objective`, `primalResidual`, `dualResidual`
and `polishing` directly or via `result.info`.

| Outcome | Owned result | Caller buffers |
| --- | --- | --- |
| Solved or solved inaccurate | `x` and `y` | Both written |
| Iteration or time limit | Last iterate in `x` and `y` | Both written |
| Primal infeasible, including inaccurate | `primalCertificate` | Only `y` written |
| Dual infeasible, including inaccurate | `dualCertificate` | Only `x` written |
| Nonconvex termination | No vectors, NaN objective | Neither written |

A last iterate need not be feasible or optimal. `nonConvex` can also indicate
diverging residuals in a badly scaled problem. Its objective is `double.nan`
in both output modes. Infeasibility and limits are normal outcomes. OSQP
includes setup time in the first solve's time budget and update time in
later solves. It can report zero iterations with a first iterate
when the time limit expires immediately.

Invalid arguments, closed handles and failed native calls
raise `OsqpException`. Its `nativeCode` is zero for wrapper checks.

The `try` forms return an `ApiStatus` with `ok`, `message`, `nativeCode` and
a throwing `check()` method. `trySolve(problem, result, settings)` and
`solver.trySolve(result)` allocate owned vectors through the D GC.
For [caller-provided buffers](example/buffers/source/app.d), pass disjoint
slices of exactly n and m doubles to `solver.trySolveInto(x, y, info)`.
Use `solver.variableCount` and `solver.constraintCount` for these lengths.
Both counts are zero while the solver is closed.
This path, setup, updates, starts and cleanup can all run in
`@safe nothrow @nogc` D code. OSQP still uses its native allocator.
The throwing counterpart `solver.solveInto(x, y)` returns `SolveInfo`.
For a single solve, `solveInto(problem, x, y, settings)` and
`trySolveInto(problem, x, y, info, settings)` create and release a native
workspace within the call. Reuse a solver to amortize setup.

The [native interface notes](docs/native.md) cover ImportC, ABI checks,
allocation and the limitations of the supported backend. Use
`import osqpd.raw;` for the [OSQP C API](https://osqp.org/docs/interfaces/C.html).
The [benchmarks](benchmarks/README.md) compare timing and allocation with C.
The [0.1.0 release plan](docs/0.1.0.md) includes native sanitizer checks.

## License

The original D wrapper is [MIT licensed](LICENSE). OSQP is a separate
[Apache-2.0 dependency](https://github.com/osqp/osqp/blob/v1.0.0/LICENSE).
No native headers, sources or binaries are bundled.
