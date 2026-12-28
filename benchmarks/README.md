# Comparing osqpd with native C

The benchmark measures the high-level wrapper and an independent
[C driver](native.c) against the same OSQP shared library. It is a local
experiment. Timings depend on the CPU, load, compiler and native build.

## Reproduce

Use the [native installation environment](../README.md#install-the-native-dependency)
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

Both drivers solve a 64-variable box problem with identity P and A.
They use OSQP defaults with logging off and absolute and relative tolerances
of 1e-6. An update alternates all linear costs between -2 and -0.25 and
all upper bounds between 0.75 and 1. Lower bounds stay at zero. Every solve
checks the status and all 64 primal and dual values with tolerance 1e-5.
These checks stay active in optimized builds and are included in timing.

- **setup** includes setup and cleanup. Both drivers reuse the input
  arrays. C reuses initialized CSC descriptors and settings. D also checks
  inputs, initializes descriptors and applies settings on each setup.
- **update** includes a cost update and a paired bounds update on one
  workspace. A final solve checks the result outside the timer.
- **solve** repeatedly solves unchanged data with warm starting. C uses
  OSQP's native arrays directly. D includes the [status reset](../docs/native.md#ownership-and-repeated-solves)
  and copies into either caller storage (`into`) or a fresh snapshot (`owned`).
- **batch** performs the two updates and a solve on each iteration.

Each sample runs in a fresh process with 50 warm-up iterations. The default
is the median of seven trials of 2,000 operations, reversing the order of
the implementations on alternate trials. Change `--trials` or use an even
`--reps` count. D uses release mode and optimization. C uses `-O3` or MSVC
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
Times are microseconds per operation. Each D compiler run included a fresh
C baseline. Small differences between timings can reflect run-to-run noise.

| Operation | C alongside LDC | LDC 1.43.0 | C alongside DMD | DMD 2.114.0 |
| --- | ---: | ---: | ---: | ---: |
| Setup and cleanup | 25.534 | 25.605 | 25.476 | 26.393 |
| Cost and bounds updates | 0.375 | 0.563 | 0.359 | 0.549 |
| Solve into buffers | 20.195 | 19.805 | 19.733 | 19.824 |
| Solve with owned result | 20.195 | 20.367 | 19.733 | 20.530 |
| Batch into buffers | 55.549 | 55.231 | 56.133 | 55.440 |
| Batch with owned result | 55.549 | 55.737 | 56.133 | 56.095 |

For both compilers the paired updates cost about 0.19 microseconds more
than C, including validation of the cost and bounds. The difference was
small relative to the complete update and solve. The C entries for both
output modes reuse the same measurement because C reads native results
in place.

On this fixture setup issued 132 native allocation calls requesting
66,840 bytes per workspace in both C and D. Updates and repeated solves
issued zero measured native allocations. D setup, updates and buffer
paths allocated zero D GC bytes. Each owned result used 1,632 D GC bytes
for two 64-element vectors, including runtime allocation overhead.
Other sparsity patterns, changing constraint types or enabling polishing
can change these results.
