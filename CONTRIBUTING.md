# Contributing to osqpd

Start with the [installation guide](docs/installation.md) and a local
checkout. Use OSQP 1.0.0 and matching headers for every test. Set the
paths again and rebuild when switching between 32-bit and 64-bit indices.

## Test a change

Run `dub test` from the repository root for a quick check. Add a regression
test for a bug fix. For changes to the public interface, try the
[downstream application](tests/consumer/source/app.d) from a clean build
with `dub run --root=tests/consumer --force --skip-registry=all`.

The [full test runner](docs/installation.md#run-and-test) compares the
C and D probes, checks lifetime annotations, runs numerical and ownership
tests and builds a consumer outside the repository. See the
[test workflow](.github/workflows/test.yml) for the compiler, index width
and profiling combinations.

- For changes at the C boundary, check the [ABI probes](docs/native.md#abi-checks)
  and [ownership rules](docs/native.md#ownership-and-repeated-solves).
- For work on repeated solves, compare answers with a fresh solver.
  See [Benchmarks](benchmarks/README.md) for timing and allocation checks.

## Update the documentation

Describe changes to public calls in their Ddoc comments and in the relevant
[guide](README.md#guides-and-examples). Run the examples you change.
[Build the site locally](site/README.md) to check navigation, search and
links. You can also [generate only the API reference](docs/native.md#build-the-api-reference).

## Release checks

The [0.2.0 checklist](docs/0.2.0.md) records the compatibility, packaging
and publication steps for that release. The [changelog](CHANGELOG.md)
summarizes changes for users.
