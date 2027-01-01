# Native interface and verification

## Supported build

The initial target is [OSQP v1.0.0](https://github.com/osqp/osqp/tree/v1.0.0)
with the built-in CPU algebra, QDLDL, double precision, ordinary C alignment
and a non-embedded workspace. The high-level setup checks `osqp_version()`
before calling functions that write configuration-dependent structures.
It rejects single precision and packed settings at compile time.
The raw module simply re-exports the installed header.

`import osqpd;` exposes the D API. Only `import osqpd.raw;` exposes the
C names. The library has no third-party D dependencies. No binding generator,
C adapter or copied OSQP declarations are required.

## Build the API reference

For the guides and a searchable reference, [build the documentation site](../site/README.md).
To generate only the API pages, use DMD or LDC directly.

After [installing OSQP](installation.md), run one
of the following commands from the osqpd checkout. Substitute `ldc2` for
`dmd` to use LDC. The commands generate HTML without linking an application.

### Linux

```sh
dmd -w -o- -D -Dd=.dub/docs -Isource -I"$OSQP_INCLUDE_DIR" \
    -J"$OSQP_INCLUDE_DIR" source/osqpd/*.d
```

### Windows PowerShell

```powershell
$sources = (Get-ChildItem source/osqpd/*.d).FullName
dmd -w -o- -D "-Dd=.dub/docs" -Isource "-I$env:OSQP_INCLUDE_DIR" `
    "-J$env:OSQP_INCLUDE_DIR" $sources
```

### Read the generated pages

Open `.dub/docs/package.html` and follow the links to the matrix, solver
and raw modules. The reference describes the installed build, including
the native index width. Regenerate it when you switch configurations.

## ABI checks

Run [tests/run.py](../tests/run.py) with a matched header and library installation.
The independent [C program](../tests/abi/probe.c) and
[D application](../tests/abi/source/app.d) report primitive and structure
sizes and alignments, selected offsets, constants, profiling support,
the linked version and the solution of the same quadratic program.
The test compares their complete output.
The D program also checks the expected numerical solution within tolerance.

Observed byte sizes on x86-64 Windows and Linux with native alignment were as follows.

| OSQP_USE_LONG | OSQPInt | OSQPFloat | OSQPCscMatrix | OSQPSettings | OSQPInfo | OSQPSolution | OSQPSolver |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| OFF | 4 | 8 | 48 | 192 | 152 | 32 | 32 |
| ON | 8 | 8 | 64 | 248 | 168 | 32 | 32 |

These observations are test results. All wrapper types and constants come
from ImportC. The C probes also depend on the installed headers, so they
cannot safely diagnose an arbitrary mismatched library. Keep the generated
configuration header with the library that built it. Verify the library
search path before running either executable.

Problem validation also checks the index arithmetic for the KKT matrix,
QDLDL's three work vectors, the derivative right-hand side and the bundled
AMD ordering workspace. OSQP 1.0.0's AMD uses C `LONG_MAX` as its long-index
limit. On Windows x64 this can constrain ordering even with 64-bit OSQP
indices. These checks cannot predict factorization fill or available memory.

## ImportC and linking

Local checks used DMD 2.114.0, LDC 1.43.0 and the two index configurations
on Windows x64 and Ubuntu 22.04 under WSL. The standard OSQP header imported
directly with both compilers. Other compiler releases, 32-bit processes,
macOS, GPU backends and custom memory or printing hooks remain unverified.

Neither compiler exposes the empty `OSQP_ENABLE_PROFILING` macro through
ImportC. `Settings.supportsTimeLimit` and `SolveInfo.supportsTiming` share
a compile-time check for the standard CMake-generated
`#define OSQP_ENABLE_PROFILING` line. The C probe checks
the macro independently. DUB supplies the header directory for both imports.
For direct compiler invocations pass both `-I` and `-J` with the same
OSQP header directory. Rebuild after any configuration change.

The compiler sees imported functions as potentially throwing and GC-allocating.
For example, this intentionally fails on both tested compilers.

```d
import osqpd.raw;
void defaults() nothrow @nogc
{
    OSQPSettings s;
    osqp_set_default_settings(&s);
}
```

The private `native` template uses the imported function pointer type,
linkage and attributes and adds `nothrow` and `@nogc`. Its uses are restricted
to the reviewed C operations in [solver.d](../source/osqpd/solver.d).
Raw calls remain system-level. The wrapper relies on standard native
allocators and no callbacks into D. D's `@nogc` says nothing about C
heap activity. Setup allocates native storage, and operations such as
polishing may allocate more. Unexpected native allocation failures depend
on OSQP returning control to the caller.

### Windows debug builds

Use the Visual Studio 2022 17.14 C++ tools (MSVC 14.44) for DMD 2.114.0.
The Windows event log traced the MSVC 14.35.32215 linker crash to
`mspdbcore.dll` during PDB generation. This also occurred when
linking the following standalone file with `dmd -g minimal.d`, without an
OSQP header or library. The exact trigger remains unresolved.

```d
module minimal;
alias Index = long;
void main() {}
enum SolveStatus : Index
{
    unsolved, solved, solvedInaccurate,
    primalInfeasible, primalInfeasibleInaccurate,
    dualInfeasible, dualInfeasibleInaccurate,
    maxIterations, timeLimit, nonConvex, interrupted
}
```

After updating and restarting Windows, DMD selected `link.exe`
14.44.35230 automatically. That linker produced a PDB from the same
object that failed with 14.35. Both DMD and LDC passed with normal
debug builds. The test runner and CI use DUB's default debug and
unittest settings. If several toolsets are installed, check the linker
path in the output of `dmd -g -v minimal.d`.

## Ownership and repeated solves

The implementation follows the pinned [setup and update functions](https://github.com/osqp/osqp/blob/v1.0.0/src/osqp_api.c),
[built-in matrix copy](https://github.com/osqp/osqp/blob/v1.0.0/algebra/builtin/matrix.c)
and [solution storage](https://github.com/osqp/osqp/blob/v1.0.0/src/auxil.c).

- Stack CSC descriptors reference the validated slices only during setup.
  The C descriptor takes mutable pointers. OSQP copies both matrices,
  all problem vectors and settings before scaling or solving. No borrowed
  buffer is passed to a native deallocator.
- Setup can publish a non-null handle before a failed factorization.
  The owner cleans up that partial state and resets itself. Destruction
  and explicit close use the same cleanup path.
- Ordinary solves copy the applicable vectors from native solution storage
  into D-owned arrays. The buffer API copies those vectors directly into
  supplied storage. No borrowed solution view escapes the solver.
- The [settings getter](reuse.md#change-settings-between-solves) reads the
  current native settings, including changes made by `osqp_warm_start`.
  Updates start with a copy of that native structure to preserve options
  outside the D interface. OSQP 1.0.0 validates settings before writing
  them and silently ignores changes to scaling. The wrapper rejects such
  changes before calling `osqp_update_settings`. A rejected settings update
  leaves the workspace usable.
- Data updates copy new inputs. A native refactorization can fail after
  a matrix or bounds update has already taken effect. The owner closes
  on native update failure. Wrapper rejection occurs before mutation.
- For `updateP` and `updateA`, the wrapper passes a null value pointer for
  the matrix to keep. OSQP 1.0.0 treats a zero count with a non-null pointer
  as a full replacement. If the selected matrix has no stored entries,
  an empty slice succeeds without a native call. Otherwise QDLDL refactors
  the system even when only one matrix changes. Use `updateMatrices` for
  simultaneous changes to avoid a second refactorization.
- For indexed updates, OSQP's [CSC update loop](https://github.com/osqp/osqp/blob/v1.0.0/algebra/_common/csc_math.c)
  uses each position directly as an array index. The wrapper checks that
  positions are in range and strictly increasing before entering C. This
  rules out duplicates in one pass without allocating scratch space. OSQP
  borrows the slices during the call. For a [combined indexed update](reuse.md#update-selected-entries-together),
  the wrapper validates both pairs before calling `osqp_update_data_mat`
  once. An empty pair becomes two null pointers and a zero count, even
  for empty slices of existing arrays. If neither matrix has changes,
  the wrapper skips the call. With scaling enabled, OSQP rescales
  the problem and updates the full linear system after an indexed change.
- Call `solver.updateBounds(newLower, currentUpper)` to change only the
  lower bounds. Passing both sides lets D check their ordering without
  holding two extra vectors. Native validation and a failed refactorization
  can both return 1 in this backend, so the return code alone cannot tell
  the wrapper whether the old workspace is safe to reuse.
- Version 1.0.0 checks for an iteration limit only from the unsolved state.
  A previous solve followed by a cold start can otherwise leave a stale
  solved status. If the last status is still set, the wrapper issues a
  vector update with all inputs null. This resets information without
  changing problem data, iterates or the factorization. Polishing status
  is exposed only when polishing was enabled and OSQP reported `solved`.
  This avoids carrying a previous result forward after disabling polishing.
- OSQP 1.0.0 [checks the clock](https://github.com/osqp/osqp/blob/v1.0.0/src/osqp_api.c#L740-L765)
  after advancing the iterates. If the previous step checked termination,
  OSQP [skips the final diagnostic update](https://github.com/osqp/osqp/blob/v1.0.0/src/osqp_api.c#L906-L970)
  and reuses the previous residuals and product `P x`. The reported count
  is then a positive multiple of the native check interval. For a timeout
  at that boundary the wrapper [withholds the affected diagnostics](results.md#compare-the-objectives-and-inspect-rho).
  The final relaxed test can replace the timeout with an inaccurate status.
  If that happens before the iteration budget is exhausted, the same
  safeguard applies. A regular iteration limit keeps its diagnostics.
- A nonzero solve return code closes the owner. Adaptive rho updates can
  fail midway through refactorization. OSQP 1.0.0 returns the same code
  for an interrupt, which can exit before refreshing solution storage.
  The wrapper reports an API error in both cases and exposes no stale vectors.
  `SolveStatus.interrupted` mirrors the native enum. An interrupt in this
  version reaches the error path before the wrapper reads the status.
  Native interruption support installs process-wide handlers, so serialize
  solves across all instances with that feature enabled.

## Design precedents and licensing

The local review used [nloptd](https://github.com/jmh530/nloptd) for
direct imports, DUB linkage and external consumer coverage,
[dfft](https://github.com/jmh530/dfft) for the throwing and caller-buffer
interfaces, and [dstan](https://github.com/jmh530/dstan) for deterministic
native ownership. [cmdstand](https://github.com/jmh530/cmdstand) and
[dposterior](https://github.com/jmh530/dposterior) demonstrate how future
Mir adapters can live outside the core package.

The [MIT license](../LICENSE) covers the wrapper. OSQP and its separately
built [QDLDL dependency](https://github.com/osqp/qdldl/blob/v0.1.8/LICENSE)
use Apache 2.0. OSQP also contains [AMD under BSD-3-Clause](https://github.com/osqp/osqp/blob/v1.0.0/algebra/_common/lin_sys/qdldl/amd/LICENSE).
Review those notices separately when distributing native binaries.
