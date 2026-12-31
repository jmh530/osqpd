# Preview the documentation

The documentation site combines the guides with a searchable API reference.
The published site follows `master` and uses OSQP 1.0.0 with double precision,
64-bit indices and profiling enabled. A local preview reflects the OSQP
headers you select. For example, `Index` is `int` with 32-bit indices and
`long` with 64-bit indices.

## Build a local preview

Install DMD and DUB and set `OSQP_INCLUDE_DIR` as described in the
[installation guide](../docs/installation.md). Run the command for your
shell from the osqpd repository root. DUB downloads
[ddoc-site](https://code.dlang.org/packages/ddoc-site) on first use.
The generator needs a C preprocessor and the configured OSQP headers.
It does not link against the native library.

### Linux

```sh
dmd=$(command -v dmd)
dub run ddoc-site@0.3.0 --compiler="$dmd" -- build --output build/site \
    --compiler "$dmd" --import "$OSQP_INCLUDE_DIR" --string-import "$OSQP_INCLUDE_DIR"
```

### Windows PowerShell

```powershell
$dmd = (Get-Command dmd).Source
dub run ddoc-site@0.3.0 --compiler="$dmd" -- build --output build/site `
    --compiler "$dmd" --import "$env:OSQP_INCLUDE_DIR" --string-import "$env:OSQP_INCLUDE_DIR"
```

The first `--compiler` selects DMD to build the generator. The second selects
DMD to generate the API pages. DMD needs both import paths because it
imports `osqp.h` through ImportC and reads `osqp_configure.h` as text to
detect profiling support.

Open `build/site/index.html` in a browser. Press **/** to search for a guide
or symbol such as `Solver.updateCost`. To generate just the API pages with
DMD or LDC, follow [Build the API reference](../docs/native.md#build-the-api-reference).

## Update the site

Edit [ddoc-site.json](../ddoc-site.json) to add pages or change their order.
The home page starts with [a custom introduction](intro.html), then continues
from [Build and run](../README.md#build-and-run) in the README. Keep
the [first solve](../README.md#a-first-solve) heading in sync with the
button in the introduction and links from the guides.

The introduction also maps old overview bookmarks to their new sections.
If a destination moves, update its link in `.qp-bookmarks` and keep the
original `id`. Browsers follow the link automatically with JavaScript
enabled. Otherwise the matching bookmark appears as a link above the title.

Rerun the build after editing the guides, Ddoc comments or OSQP configuration.
Choose a fresh output directory each time, for example `build/site-2`.
The generator checks local links and leaves existing directories untouched.

The [documentation workflow](../.github/workflows/docs.yml) builds the
site for each pull request. A push to `master` in `jmh530/osqpd` also
publishes the site to GitHub Pages.
