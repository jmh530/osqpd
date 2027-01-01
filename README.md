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

The documentation website follows the `master` branch.

## Build and run

These examples work with [osqpd 0.2.0](https://code.dlang.org/packages/osqpd).
[Upgrading from 0.1.x?](docs/installation.md#upgrade-from-01x)

Install **OSQP 1.0.0** and its matching headers on
[Windows](docs/installation.md#build-osqp-on-windows) or
[Linux](docs/installation.md#build-osqp-on-linux). If you already have
OSQP, [set the paths for your shell](docs/installation.md).

- **Try the example** in a [new DUB application](docs/installation.md#use-dub).
  Run `dub init osqpd-demo -n`, `cd osqpd-demo` and `dub add osqpd`.
  Replace the generated `source/app.d` with the program below and run `dub run`.
- **Use osqpd in an existing project** by running `dub add osqpd` in the
  project directory. Add `import osqpd;` to the module that uses the solver.

You can also [compile directly with DMD or LDC](docs/installation.md#build-without-dub)
or [run the examples from a checkout](docs/installation.md#work-from-a-local-checkout).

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

The minimum is `1.88` at `[0.3, 0.7]`. See [Defining a problem](docs/problem.md)
to work through the cost, bounds and sparse matrix entries.

## Reuse a solver

What happens if we remove the first variable's linear cost and cap its
share at 0.4? Keep the workspace and change the cost and bounds together
with `updateVectors`. Replace the lines from `auto result = solve(...)`
to the end of `main`'s body with this code.

```d
auto solver = Solver(problem, settings);
auto first = solver.solve();
solver.updateVectors([0, 1], problem.lower, [1, .4, .7]);
auto second = solver.solve();
if (first.status == SolveStatus.solved && second.status == SolveStatus.solved)
{
    writeln(first.x, "  ", first.objective);   // [0.3, 0.7]  1.88
    writeln(second.x, "  ", second.objective); // [0.4, 0.6]  1.52
}
else
    writeln(first.status, "  ", second.status);
```

The new cap holds the first share at 0.4. The first result still contains
the original solution. In the [runnable example](example/source/app.d),
the second solve changes only the linear cost, so the shares are
`[0.5, 0.5]` and the objective is `1.5`. The [reuse guide](docs/reuse.md)
follows that example through conflicting bounds, recovery and matrix updates.

## Guides and examples

| Task | Start here |
| --- | --- |
| Set up a project or fix a linker error | [Installation and troubleshooting](docs/installation.md) |
| Encode constraints or solve an unconstrained problem | [Defining a problem](docs/problem.md) |
| Update a matrix or choose a starting point | [Reusing a solver](docs/reuse.md) |
| Adjust tolerances or limits between solves | [Runtime settings](docs/reuse.md#change-settings-between-solves) (development version) |
| Check convergence, diagnose infeasibility or handle exceptions | [Results and errors](docs/results.md) |
| Inspect the duality gap, rho updates or native timings | [Solve diagnostics](docs/results.md#compare-the-objectives-and-inspect-rho) (development version) |
| Supply output buffers or avoid D GC allocation | [Storage and allocation](docs/storage.md) · [Stack-buffer example](example/buffers/source/app.d) |
| Compare the D and C interfaces | [Benchmarks](benchmarks/README.md) |
| Use OSQP directly with `import osqpd.raw;` | [Native interface](docs/native.md) · [OSQP C API](https://osqp.org/docs/interfaces/C.html) |

[Contributing and testing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md)

## License

The original D wrapper is [MIT licensed](LICENSE). OSQP is a separate
[Apache-2.0 dependency](https://github.com/osqp/osqp/blob/v1.0.0/LICENSE).
The package includes no OSQP headers, sources or binaries.
