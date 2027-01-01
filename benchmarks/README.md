# Comparing osqpd with native C

The benchmark measures the high-level wrapper and an independent
[C driver](native.c) against the same OSQP shared library. It is a local
experiment. Timings depend on the CPU, load, compiler and native build.

## Reproduce

Use the [native installation environment](../docs/installation.md)
with OSQP 1.0.0. From the checkout run the following commands. On Windows
use `python` in an x64 Visual Studio developer shell.

```sh
python3 benchmarks/run.py ldc2
python3 benchmarks/run.py dmd
```

For the allocation pass on Linux with glibc, GNU ld and CMake, point the
following variables at extracted source directories. No network is needed.
The runner builds a private shared library in a temporary directory.

```sh
export OSQP_SOURCE_DIR=/path/to/osqp-1.0.0
export QDLDL_SOURCE_DIR=/path/to/qdldl-0.1.8
python3 benchmarks/run.py ldc2 --count --trials 1
python3 benchmarks/run.py dmd --count --trials 1
```

## Method

Both drivers start with a 64-variable box problem with identity P and A.
They use OSQP defaults with logging off and absolute and relative tolerances
of 1e-6. Vector updates alternate between two settings for every variable. The
first uses a linear cost of -0.25 and an upper bound of 1. The second uses
a cost of -2 and an upper bound of 0.75. Lower bounds stay at zero. Both
drivers check the solve status and, for converged solves, all 64 primal
and dual values with tolerance 1e-5.
These checks stay active in optimized builds.

- **setup** includes setup and cleanup. Both drivers reuse the input
  arrays. C reuses initialized CSC descriptors and settings. D also checks
  inputs, initializes descriptors and applies settings on each setup.
- **settings** alternates the iteration budget between 4,000 and 1 on one
  workspace. Both drivers prepare the two configurations before timing.
  C calls `osqp_update_settings`. D calls `tryUpdateSettings`, including
  validation and conversion to native settings. Outside the timed loop,
  both drivers check that the next solve hits the one-iteration limit,
  restore the original budget and verify the optimum. With `--count`, each
  timed sample must report zero native allocation calls and bytes for both
  drivers.
- **update** calls `tryUpdateCost` and then `tryUpdateBounds` on one workspace.
  **update-combined** passes the same data to `tryUpdateVectors` in one call.
  The C driver calls `osqp_update_data_vec` twice or once, respectively.
  After warm-up, both drivers restore the first setting before timing starts.
  The last update must leave the second setting in effect. A solve outside
  the timer checks for a primal value of 0.75 and a dual value of 1.25 per
  variable. Skipping the cost or bounds updates changes that solution.
- **solve** repeatedly solves unchanged data with warm starting. C uses
  OSQP's native arrays directly. D includes the [status reset](../docs/native.md#ownership-and-repeated-solves)
  and copies into either caller storage (`into`) or a fresh snapshot (`owned`).
- **batch** and **batch-combined** perform the corresponding updates and
  a solve on each iteration. These workloads and **solve** include the
  result checks in the timed loop.
- **matrix-p** and **matrix-a** alternate the selected matrix between I
  and 8I. The other matrix stays at I. The D driver calls `tryUpdateP` or
  `tryUpdateA`. The **-paired** variants make the same change with
  `tryUpdateMatrices`, passing the unchanged values as well. C uses
  `osqp_update_data_mat` with one or both value arrays. Each call includes
  the native refactorization.
- **matrix-p-indexed** and **matrix-a-indexed** change eight of the 64
  diagonal entries. Positions 0, 8, 16, …, 56 alternate between 1 and 8.
  The **-expanded** variants make the same changes by supplying all 64
  values of the selected matrix. Both drivers prepare the arrays before
  timing starts. The indexed path includes position validation in D.
- **matrix-both-separate** and **matrix-both-combined** change those
  eight diagonal positions in both matrices. Each operation alternates
  between the identity matrices and values of 1.5 in P and 8 in A at
  the selected positions. The separate path updates P and then A. The
  combined path sends both sets of changes in one call to
  `osqp_update_data_mat`. One timed operation covers both matrices in
  either case.

The matrix workloads keep the cost at -0.25 and bounds at [0, 1]. Both
drivers restore the identity matrices after warm-up and check the final
solution outside the timer. With P = 8I each variable has optimum 1/32
and zero dual value. With A = 8I the upper bound is active at 1/8 and
the dual value is 1/64. When both matrices change, the active bound
still gives 1/8 but the dual value falls to 1/128. This checks that the
update to P took effect as well. For indexed and expanded updates, these
results apply to the eight changed entries. The other 56 must retain a primal
value of 1/4 and a zero dual value. The final solution alone cannot tell
which update method the driver used.

On Linux with GNU ld, verify the sequence of calls separately.

```sh
python3 benchmarks/run.py ldc2 --check-matrices --reps 100
python3 benchmarks/run.py dmd --check-matrices --reps 100
```

This check links [a tracing function](trace_matrices.c) into temporary
copies of both drivers. It checks every call to `osqp_update_data_mat`
during warm-up, the identity reset and the update loop. It verifies all
ten workloads, including the counts, positions and values for each
matrix. Omitted matrices must have null pointers and a zero count.
Before warm-up, the D driver tries indexed updates to P and A with
both null slices and zero-length slices of existing arrays. Each must
succeed without calling `osqp_update_data_mat` when both matrices are
unchanged. The combined workload also skips each matrix in turn to
check that an empty slice with a non-null pointer is passed to C as null.
The check reports no timings. Normal timing and allocation runs use
drivers built without tracing.

Each sample runs in a fresh process with 50 warm-up iterations. The default
is the median of seven trials of 2,000 operations, reversing the order of
the implementations and update paths on alternate trials. Change `--trials`
or use an even `--reps` count. D uses release mode and optimization. C uses `-O3` or MSVC
`/O2`. The runner writes CSV to standard output.

The D driver reads `GC.allocatedInCurrentThread` around the loop.
`--count` separately links [counters](counts.c) into a release build of
OSQP with 64-bit indices. GNU ld redirects direct malloc, calloc, realloc
and free references from linked OSQP objects, including the built-in
algebra. This counts allocation calls and requested bytes. It excludes
allocations internal to other shared libraries, allocator metadata and
D runtime allocations. Each instrumented process checks that live blocks
return to their initial count after cleanup. Counters are single-threaded.
Blank fields denote measurements omitted in that pass.

## Local baseline

Ubuntu 22.04 under WSL, Intel i7-7700K, x86-64, GCC 11.3, OSQP 1.0.0
built-in backend, doubles, 64-bit indices, default release build.
Times are median microseconds per operation with `--trials 21` and 2,000
operations per trial. Each D compiler run included a fresh C baseline.

### Setup, vector updates and solves

| Operation | C alongside LDC | LDC 1.43.0 | C alongside DMD | DMD 2.114.0 |
| --- | ---: | ---: | ---: | ---: |
| Setup and cleanup | 25.132 | 25.186 | 25.132 | 25.872 |
| Separate updates | 0.360 | 0.448 | 0.359 | 0.548 |
| Combined update | 0.307 | 0.406 | 0.306 | 0.499 |
| Solve into buffers | 19.771 | 19.662 | 19.634 | 19.744 |
| Solve with owned result | 19.771 | 20.225 | 19.634 | 20.670 |
| Separate updates and solve into buffers | 55.255 | 55.270 | 55.331 | 55.370 |
| Combined update and solve into buffers | 55.432 | 54.999 | 55.418 | 55.386 |
| Separate updates and solve with owned result | 55.255 | 55.666 | 55.331 | 55.914 |
| Combined update and solve with owned result | 55.432 | 56.254 | 55.418 | 55.767 |

In this run, combining the updates reduced median update time by about 9%
with each D compiler. An earlier seven-trial run gave the opposite result
with LDC. Including the solve, the 21-trial medians differed by about 1%
or less in either direction. The C entries for both output modes reuse
the same measurement because C reads native results in place.

### Runtime settings

In a separate 21-trial run, the median time per settings update was
13.7 ns with LDC and 32.6 ns with DMD. C took 10.1 ns alongside each
compiler. These timings cover only the update. The subsequent solves
run outside the timer. The allocation pass measured zero D GC bytes
and zero native allocation calls per update on this fixture.

### Matrix updates

These measurements come from a separate run on the same machine. Each
pair of rows makes the same change to one diagonal matrix.

| Operation | C alongside LDC | LDC 1.43.0 | C alongside DMD | DMD 2.114.0 |
| --- | ---: | ---: | ---: | ---: |
| Change P, pass only P | 13.595 | 13.883 | 13.339 | 13.470 |
| Change P, pass both | 13.452 | 13.227 | 13.142 | 13.298 |
| Change A, pass only A | 13.754 | 14.905 | 13.531 | 14.444 |
| Change A, pass both | 14.556 | 14.415 | 13.432 | 13.504 |

The single-matrix methods let the caller discard the other value array.
They still require a native refactorization. In this run the D medians
were 1–7% higher when passing only one matrix. Timings vary with system
load and sparsity, so benchmark your own problem before assuming a speedup.

### Indexed matrix updates

This run compares changing eight entries by position with passing all 64
values of the same matrix. Both paths produce the same sequence of
matrices with OSQP's default scaling enabled.

| Operation | C alongside LDC | LDC 1.43.0 | C alongside DMD | DMD 2.114.0 |
| --- | ---: | ---: | ---: | ---: |
| Eight entries of P, indexed | 13.113 | 13.067 | 13.037 | 13.063 |
| Eight entries of P, full array | 13.036 | 13.123 | 13.012 | 13.195 |
| Eight entries of A, indexed | 13.218 | 13.302 | 13.235 | 13.363 |
| Eight entries of A, full array | 13.271 | 13.341 | 13.334 | 13.386 |

The D medians differed by about 1% or less. OSQP still rescales the
problem and refactors the system. Indexed updates let callers supply
only the changed values and their positions. These timings exclude any
work the caller would do to assemble a full array.

### Updating selected entries of both matrices

This run changes eight entries in each matrix per operation. The separate
calls require two refactorizations. The combined call requires one.

| Operation | C alongside LDC | LDC 1.43.0 | C alongside DMD | DMD 2.114.0 |
| --- | ---: | ---: | ---: | ---: |
| Two indexed calls | 28.673 | 30.591 | 32.155 | 32.213 |
| One combined indexed call | 13.665 | 15.458 | 14.516 | 14.753 |

Combining the updates reduced median update time by 49% with LDC and
54% with DMD on this problem. The solve runs outside the timer, so these
percentages describe the update alone.

### Allocations

On this fixture setup issued 132 native allocation calls requesting
66,840 bytes per workspace in both C and D. Updates and repeated solves
issued zero measured native allocations. D setup, updates and buffer
paths allocated zero D GC bytes. Each owned result used 1,632 D GC bytes
for two 64-element vectors, including runtime allocation overhead.
Other sparsity patterns, changing constraint types or enabling polishing
can change these results.
