# osqpd

[![Tests on master](https://github.com/jmh530/osqpd/actions/workflows/test.yml/badge.svg?branch=master&event=push)](https://github.com/jmh530/osqpd/actions/workflows/test.yml?query=branch%3Amaster)
[![DUB version](https://img.shields.io/dub/v/osqpd.svg)](https://code.dlang.org/packages/osqpd)

Solve convex quadratic programs in D with [OSQP 1.0.0](https://github.com/osqp/osqp/tree/v1.0.0).
Pass ordinary D slices to solve a problem once, or keep a solver open when
the coefficients or bounds change. The wrapper uses Phobos and a separately
installed OSQP shared library. It has no third-party D dependencies.

```text
minimize    0.5 x' P x + q' x
subject to  lower <= A x <= upper
```

[Get started](#get-started) · [Solve a problem](#solve-a-problem) ·
[Reuse a solver](#reuse-a-solver) · [Results and errors](#choose-how-to-receive-results-and-errors) ·
[Install OSQP](#install-the-native-dependency) · [API reference](docs/native.md#build-the-api-reference) ·
[Changelog](CHANGELOG.md)

## Get started

Install a D compiler. The tested versions are DMD 2.114.0 and LDC 1.43.0
on Windows x64 and Linux x86-64.
[Build OSQP 1.0.0 and set the environment variables](#install-the-native-dependency).
Keep the same shell open so the compiler and loader find that installation.

Use [DUB](#use-dub) to manage the dependency or
[build without DUB](#build-without-dub) to compile the wrapper with your application.

### Use DUB

To start a new application, run these commands in a directory of your choice.

```sh
dub init osqpd-demo -n
cd osqpd-demo
dub add osqpd
```

Replace `source/app.d` with the [first example](#solve-a-problem) and run
`dub run`. You should see `[0.3, 0.7]  1.88`.

For an existing DUB project, run just this command from the project directory.

```sh
dub add osqpd
```

To select the [0.1.x series](https://code.dlang.org/packages/osqpd) by hand,
merge this entry into your project's `dub.json`.

```json
{
    "dependencies": {
        "osqpd": "~>0.1.0"
    }
}
```

### Build without DUB

Save the [first example](#solve-a-problem) as `app.d` in an empty directory.
Run the following commands from that directory to put the 0.1.0 release
in the `osqpd` subdirectory.

```sh
git clone https://github.com/jmh530/osqpd.git
git -C osqpd checkout --detach v0.1.0
```

Compile `app.d` and the wrapper sources together. Use `dmd` as shown or
replace it with `ldc2`. Both compilers need `-I` to find `osqp.h` through
ImportC and `-J` to read `osqp_configure.h` from the same installation.

#### Linux shell

```sh
dmd -Iosqpd/source -I"$OSQP_INCLUDE_DIR" -J"$OSQP_INCLUDE_DIR" \
    app.d osqpd/source/osqpd/*.d -L-losqp -of=demo
./demo
```

#### Windows PowerShell

```powershell
$sources = (Get-ChildItem osqpd/source/osqpd/*.d).FullName
dmd -Iosqpd/source "-I$env:OSQP_INCLUDE_DIR" "-J$env:OSQP_INCLUDE_DIR" `
    app.d $sources "$env:OSQP_LIB_DIR\osqp.lib" "-of=demo.exe"
.\demo.exe
```

The example prints `[0.3, 0.7]  1.88`.

### Work from a local checkout

To try the latest development version with DUB, start in a fresh directory
and run the [reusable solver example](example/source/app.d). Substitute
`dmd` for `ldc2` to use DMD. See [Run and test](#run-and-test) for the full suite.

```sh
git clone https://github.com/jmh530/osqpd.git
cd osqpd
dub run --root=example --compiler=ldc2 --skip-registry=all
```

To try the development version in an application next to the checkout,
add this path dependency to the application's `dub.json`. Adjust the path
relative to that file if your directories differ.

```json
{
    "dependencies": {
        "osqpd": {"path": "../osqpd"}
    }
}
```

## Solve a problem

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

### Read the sparse matrices

`CscView.fromColumns(rows, offsets, indices, values)` describes a matrix
in **compressed sparse column** (CSC) format. Read each column from top to
bottom and store only the entries you need. Here is how P is stored.

| Column | Range in the arrays | Row indices | Values |
| --- | --- | --- | --- |
| 0 | `0 .. 1` | `[0]` | `[4]` |
| 1 | `1 .. 3` | `[0, 1]` | `[1, 2]` |

Offsets start at zero. In `[0, 1, 3]`, the first two offsets mark the start
of each column and the third marks the end of storage.
The last offset must equal the length of both other arrays. Equal adjacent
offsets represent an empty column. Row indices start at zero and must increase
strictly within a column. Use `Index` for offset and row arrays you declare
yourself. It follows the installed `OSQPInt` width.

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

For a diagonal objective with no constraints, the following code can go
inside `main` after the settings above. The diagonal view borrows its values
and allocates one GC array for indices and offsets. The unconstrained
problem allocates one array of zero offsets for A.

```d
auto diagonal = CscView.diagonal([2, 4]);
auto freeProblem = Problem.unconstrained(diagonal, [-4, 4]);
double[2] x;
auto info = solveInto(freeProblem, x[], null, settings);
if (info.status == SolveStatus.solved)
    writeln(x); // [2, -1]
```

## Reuse a solver

For related problems, keep one workspace and update its data. In the
first example, replace the lines from `auto result = solve(...)` to the
end of the function body with the following code.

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
- `updateMatrices(pValues, aValues)` replaces both value arrays in their
  original CSC order. Include explicit zeros at setup for positions that
  may become nonzero later. To change the sparsity pattern, dimensions or
  settings, close the solver and set it up again.
- Warm starting is on by default. Calling `warmStart(x)`, `warmStart(null, y)`
  or `warmStart(x, y)` supplies iterates and enables warm starting even if
  you disabled it at setup. An omitted iterate keeps its
  current value. `coldStart()` zeros the iterates for the next solve
  and preserves the warm-start setting.

A local `Solver` releases its workspace on scope exit. You can also call
`close()` repeatedly. Transfer ownership with `std.algorithm.mutation.move`.
A default-constructed, moved-from or closed solver accepts `trySetup`.

Serialize calls on each solver. With native interrupt handling enabled,
serialize solves across **all** instances in the process because OSQP
changes the process-wide Ctrl+C handler.

## Choose how to receive results and errors

| Output | Throws `OsqpException` on API failure | Returns `ApiStatus` |
| --- | --- | --- |
| Owned snapshot | `solver.solve()` | `solver.trySolve(result)` |
| Caller buffers | `solver.solveInto(x, y)` | `solver.trySolveInto(x, y, info)` |

The same four functions work without an open solver. Pass `problem` first
and optional `settings` last. Each call creates and releases a native
workspace. To handle errors explicitly in the first example, replace the
solve and output lines with this code.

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

## Install the native dependency

Use a standard non-embedded build with the built-in CPU backend, double precision,
unpacked settings and the shared library. Both 32- and 64-bit **indices** work
on x86-64. Use `Index` for CSC offsets and row numbers.

**Keep the headers, import library and loaded shared library from one build.**
The directory in `OSQP_INCLUDE_DIR` must contain both `osqp.h` and the generated
`osqp_configure.h`. A source-only header directory is insufficient. A version
match alone cannot detect a different index width, packing or precision.
A mismatch can corrupt memory. When changing installations, recheck the
runtime search path and rebuild the wrapper and your application. Use
`dub build --force` or rerun the [direct compiler command](#build-without-dub).
If DUB reports an invalid path containing the literal `$OSQP_INCLUDE_DIR`,
set that variable in the shell running DUB.

The commands below run outside the wrapper checkout and require Git, CMake
and a native toolchain. CMake fetches QDLDL. Set `OSQP_USE_LONG=OFF` for
32-bit indices and use a fresh build directory and prefix for each variant.

### Linux

```sh
prefix="$HOME/.local/osqp-1.0.0"
git clone --depth 1 --branch v1.0.0 https://github.com/osqp/osqp.git
cmake -S osqp -B osqp-build -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DOSQP_USE_LONG=ON \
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
cmake -S osqp -B osqp-build -G "Visual Studio 17 2022" -A x64 `
    "-DCMAKE_INSTALL_PREFIX=$prefix" -DCMAKE_INSTALL_LIBDIR=lib `
    -DOSQP_USE_LONG=ON -DOSQP_BUILD_STATIC_LIB=OFF -DOSQP_BUILD_DEMO_EXE=OFF
cmake --build osqp-build --config Release --parallel
cmake --install osqp-build --config Release
$env:OSQP_INCLUDE_DIR = "$prefix\include\osqp"
$env:OSQP_LIB_DIR = "$prefix\lib"
$env:PATH = "$prefix\bin;$env:PATH"
```

DUB links OSQP automatically. The direct commands pass `osqp.lib` on Windows
and `-L-losqp` on Linux. In both cases the loader must find the matching
`osqp.dll` or `libosqp.so` when running your application.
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

## Reference and verification

- [Build the Ddoc API reference](docs/native.md#build-the-api-reference) for settings, method signatures and examples.
- [Native interface notes](docs/native.md) explain ImportC, ABI checks and ownership.
  Use `import osqpd.raw;` to access the [OSQP C API](https://osqp.org/docs/interfaces/C.html).
- The [0.1.0 release checklist](docs/0.1.0.md) includes native sanitizer checks.

## License

The original D wrapper is [MIT licensed](LICENSE). OSQP is a separate
[Apache-2.0 dependency](https://github.com/osqp/osqp/blob/v1.0.0/LICENSE).
The package includes no OSQP headers, sources or binaries.
