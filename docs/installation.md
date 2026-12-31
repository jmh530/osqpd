# Installing osqpd

Use a D compiler with ImportC support and a working C preprocessor.
We tested DMD 2.114.0 and LDC 1.43.0 on Linux x86-64 and Windows x64.
Install DUB to use the registry package or run the repository tests.
You can also [compile the wrapper directly](#build-without-dub).

**OSQP 1.0.0 is a separate native dependency.** Use the non-embedded shared
library with the built-in CPU backend, double precision and unpacked settings.
Keep the headers and libraries from the same build. A version match alone
cannot detect differences in index width, packing or precision. A mismatch
can corrupt memory. The build commands below use 64-bit indices. For
32-bit indices, set `OSQP_USE_LONG=OFF` and choose a separate build
directory and installation prefix.

| Platform | First installation | Already installed or opening a new shell |
| --- | --- | --- |
| Linux x86-64 | [Build OSQP on Linux](#build-osqp-on-linux) | [Set Linux paths](#set-linux-paths) |
| Windows x64 | [Build OSQP on Windows](#build-osqp-on-windows) | [Set Windows paths](#set-windows-paths) |

After setting the paths, stay in the same shell and choose
[DUB](#use-dub), [direct compilation](#build-without-dub) or
[a development checkout](#work-from-a-local-checkout).
[Troubleshooting](#troubleshooting) covers common setup errors.

## Build OSQP on Linux

Install Git, [CMake 3.18 or later](https://github.com/osqp/osqp/blob/v1.0.0/CMakeLists.txt#L1-L2),
a build tool such as Make, and both C and C++ compilers. CMake checks
for both compilers when configuring OSQP. On Debian and Ubuntu, the
`build-essential` package provides Make, GCC and G++.

Run the commands in a fresh directory outside the osqpd checkout.
CMake downloads QDLDL.

```sh
prefix="$HOME/.local/osqp-1.0.0"
git clone --depth 1 --branch v1.0.0 https://github.com/osqp/osqp.git
cmake -S osqp -B osqp-build -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DOSQP_USE_LONG=ON \
    -DOSQP_BUILD_STATIC_LIB=OFF -DOSQP_BUILD_DEMO_EXE=OFF
cmake --build osqp-build --target install --parallel 2
```

### Set Linux paths

Run this block after installation and in each new shell. Adjust `prefix`
for an existing installation. If it uses `lib64`, change both library
paths accordingly. In WSL, use Linux builds of OSQP and the D compiler.

```sh
prefix="$HOME/.local/osqp-1.0.0"
export OSQP_INCLUDE_DIR="$prefix/include/osqp"
export LIBRARY_PATH="$prefix/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
export LD_LIBRARY_PATH="$prefix/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
```

Next, [use DUB](#use-dub) or [compile directly](#build-without-dub).

## Build OSQP on Windows

Use an x64 Visual Studio 2022 Developer PowerShell with Git and the C++
build tools. The [Visual Studio 17 2022 generator](https://cmake.org/cmake/help/latest/generator/Visual%20Studio%2017%202022.html)
requires CMake 3.21 or later. For DMD 2.114.0 use MSVC 14.44.

Run the commands in a fresh directory outside the osqpd checkout.
CMake downloads QDLDL.

```powershell
$prefix = "$HOME\osqp-1.0.0"
git clone --depth 1 --branch v1.0.0 https://github.com/osqp/osqp.git
cmake -S osqp -B osqp-build -G "Visual Studio 17 2022" -A x64 `
    "-DCMAKE_INSTALL_PREFIX=$prefix" -DCMAKE_INSTALL_LIBDIR=lib `
    -DOSQP_USE_LONG=ON -DOSQP_BUILD_STATIC_LIB=OFF -DOSQP_BUILD_DEMO_EXE=OFF
cmake --build osqp-build --config Release --parallel 2
cmake --install osqp-build --config Release
```

### Set Windows paths

Run this block after installation and in each new Developer PowerShell session.
If you already have OSQP, set `$prefix` to your installation directory.

```powershell
$prefix = "$HOME\osqp-1.0.0"
$env:OSQP_INCLUDE_DIR = "$prefix\include\osqp"
$env:OSQP_LIB_DIR = "$prefix\lib"
$env:PATH = "$prefix\bin;$env:PATH"
```

Next, [use DUB](#use-dub) or [compile directly](#build-without-dub).

## Use DUB

To start a new application, run these commands in a directory of your choice.

```sh
dub init osqpd-demo -n
cd osqpd-demo
dub add osqpd
```

Replace `source/app.d` with the [first example](../README.md#a-first-solve) and run
`dub run`. You should see `[0.3, 0.7]  1.88`.

For an existing DUB project, run just this command from the project directory.

```sh
dub add osqpd
```

### Upgrade from 0.1.x

To use the [0.2.x releases](https://code.dlang.org/packages/osqpd), update
the `osqpd` entry in your project's `dub.json`. Keep your other dependencies
and your existing OSQP 1.0.0 installation.

```json
{
    "dependencies": {
        "osqpd": "~>0.2.0"
    }
}
```

Run `dub upgrade osqpd` to refresh the selection, then `dub run`. Existing
solve calls still work. See the [changelog](../CHANGELOG.md) for the new
ways to update a solver.

## Build without DUB

Save the [first example](../README.md#a-first-solve) as `app.d` in an empty directory.
Run these commands from that directory to put the 0.2.0 release in the
`osqpd` subdirectory. For the development version on `master`, run only
the clone command.

```sh
git clone https://github.com/jmh530/osqpd.git
git -C osqpd checkout --detach v0.2.0
```

Compile `app.d` and the wrapper sources together. Use `dmd` as shown or
replace it with `ldc2`. Both compilers need `-I` to find `osqp.h` through
ImportC and `-J` to read `osqp_configure.h` from the same installation.

### Linux shell

```sh
dmd -Iosqpd/source -I"$OSQP_INCLUDE_DIR" -J"$OSQP_INCLUDE_DIR" \
    app.d osqpd/source/osqpd/*.d -L-losqp -of=demo
./demo
```

### Windows PowerShell

```powershell
$sources = (Get-ChildItem osqpd/source/osqpd/*.d).FullName
dmd -Iosqpd/source "-I$env:OSQP_INCLUDE_DIR" "-J$env:OSQP_INCLUDE_DIR" `
    app.d $sources "$env:OSQP_LIB_DIR\osqp.lib" "-of=demo.exe"
.\demo.exe
```

The example prints `[0.3, 0.7]  1.88`.

## Work from a local checkout

To try the latest development version with DUB, start in a fresh directory
and run the [reusable solver example](../example/source/app.d). Substitute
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

## Run and test

From the osqpd checkout, in the same environment as the native installation,
run either the individual DUB commands or the complete checks.

```sh
dub test --compiler=ldc2 --skip-registry=all
dub run --root=tests/numerical --compiler=ldc2 --skip-registry=all
dub run --root=example --compiler=ldc2 --skip-registry=all
dub run --root=example/buffers --compiler=ldc2 --skip-registry=all
dub run --root=example/settings --compiler=ldc2 --skip-registry=all
dub run --root=tests/consumer --compiler=ldc2 --skip-registry=all
```

```sh
python3 tests/run.py dmd
python3 tests/run.py ldc2
```

On Windows use `python` in an x64 developer shell. The Python 3 runner
compares the C and D probes and checks lifetime annotations with DIP1000.
It runs the unit, numerical and ownership tests, executes all three examples
and builds a fresh consumer outside the repository. Some negative tests
intentionally trigger OSQP diagnostics about a nonconvex setup and a
non-quasidefinite update. Check the test process exit status.

## Troubleshooting

- **CMake cannot find the Visual Studio generator.** Check that `cmake --help`
  lists Visual Studio 17 2022. Run `Get-Command cmake -All` to check for a
  conflicting installation such as Rtools. Visual Studio's C++ CMake tools
  include a compatible executable.
- **DUB prints a literal `$OSQP_INCLUDE_DIR`, or the compiler cannot find a
  header.** Set the paths in the shell running the build. Check that
  `OSQP_INCLUDE_DIR` contains both `osqp.h` and the generated
  `osqp_configure.h`. A source checkout alone lacks the generated header.
- **The linker cannot find OSQP.** DUB supplies the linker arguments.
  Check `LIBRARY_PATH` for `libosqp.so` on Linux or `OSQP_LIB_DIR` for
  `osqp.lib` on Windows. For a [direct build](#build-without-dub), pass
  `-L-losqp` on Linux or the path to `osqp.lib` on Windows.
- **The executable builds but fails to load OSQP.** Check `LD_LIBRARY_PATH`
  for `libosqp.so` on Linux or `PATH` for `osqp.dll` on Windows. Put the
  matching installation first.
- **You switched installations or index widths.** Set the paths again and
  rebuild the wrapper and your application with `dub build --force` or
  rerun the [direct compiler command](#build-without-dub). Use `Index`
  for CSC offsets and row numbers.
- **The Windows linker crashes in a DMD debug build.** Check the selected
  [MSVC toolset](native.md#windows-debug-builds).
