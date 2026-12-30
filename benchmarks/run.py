"""Compare release builds of native C and osqpd. See README.md for prerequisites."""
import argparse
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
WINDOWS = os.name == "nt"


def instrument(tmp):
    """Build the pinned CPU library with GNU ld allocation counters."""
    source = Path(os.environ["OSQP_SOURCE_DIR"]).resolve()
    qdldl = Path(os.environ["QDLDL_SOURCE_DIR"]).resolve()
    prefix = tmp / "install"
    # Keep paths in CMake's linker flags relative to the build directory.
    build = tmp / "build"
    build.mkdir()
    run("cc", "-O2", "-fPIC", "-c", HERE / "counts.c", "-o", build / "counts.o")
    wraps = "".join(" -Wl,--wrap=" + name for name in ("malloc", "calloc", "realloc", "free"))
    run("cmake", "-S", source, "-B", build, "-DCMAKE_BUILD_TYPE=Release",
        "-DCMAKE_INSTALL_PREFIX=" + str(prefix), "-DCMAKE_INSTALL_LIBDIR=lib",
        "-DFETCHCONTENT_SOURCE_DIR_QDLDL=" + str(qdldl),
        "-DOSQP_BUILD_STATIC_LIB=OFF", "-DOSQP_BUILD_DEMO_EXE=OFF",
        "-DOSQP_USE_LONG=ON", "-DCMAKE_SHARED_LINKER_FLAGS=counts.o" + wraps)
    run("cmake", "--build", build, "--target", "install", "--parallel", "2")
    os.environ["OSQP_INCLUDE_DIR"] = str(prefix / "include/osqp")
    os.environ["LIBRARY_PATH"] = os.environ["LD_LIBRARY_PATH"] = str(prefix / "lib")


def run(*args):
    subprocess.run(args, check=True, stdout=sys.stderr)


def build(tmp, dc, count):
    include = os.environ["OSQP_INCLUDE_DIR"]
    native = tmp / ("native.exe" if WINDOWS else "native")
    driver = tmp / ("driver.exe" if WINDOWS else "driver")
    if WINDOWS:
        lib = str(Path(os.environ["OSQP_LIB_DIR"]) / "osqp.lib")
        run("cl", "/nologo", "/O2", "/std:c11", "/I" + include, HERE / "native.c",
            lib, "/Fe:" + str(native), "/Fo:" + str(tmp / "native.obj"))
    else:
        lib = "-L-losqp"
        run("cc", "-O3", "-std=gnu11", "-I" + include,
            *(["-DCOUNT_NATIVE"] if count else []), HERE / "native.c",
            "-losqp", "-lm", "-o", native)
    flags = ["-O", "-inline"] if dc == "dmd" else ["-O3"]
    if count:
        flags.append(("-version=" if dc == "dmd" else "-d-version=") + "CountNative")
    run(dc, *flags, "-release", "-I" + include, "-J" + include, "-I" + str(HERE),
        "-I" + str(ROOT / "source"), HERE / "solver.d",
        *sorted((ROOT / "source/osqpd").glob("*.d")), lib, "-of=" + str(driver))
    return native, driver


def measure(args, native, driver):
    print("workload,implementation,ns_per_op,gc_bytes_per_op,native_calls_per_op,native_bytes_per_op")
    for stage in ("setup", "update", "solve", "batch"):
        modes = ["C", "into"] if stage in ("solve", "batch") else ["C", "D"]
        if "into" in modes:
            modes.append("owned")
        workloads = [stage]
        if stage in ("update", "batch"):
            workloads.append(stage + "-combined")
        samples = {(workload, mode): [] for workload in workloads for mode in modes}
        for trial in range(args.trials):
            # Alternate the order of both the implementations and the update paths.
            for workload, mode in samples if trial % 2 == 0 else reversed(samples):
                cmd = [native if mode == "C" else driver, workload, str(args.reps)]
                if mode != "C":
                    cmd.append(mode)
                result = subprocess.check_output(cmd, text=True)
                elapsed, gc, calls, size = map(int, result.split())
                if elapsed <= 0 or (gc > 0) != (mode == "owned"):
                    raise ValueError((cmd, result))
                if args.count and stage == "setup" and (not calls or not size):
                    raise ValueError("Native allocation instrumentation is inactive")
                samples[workload, mode].append((elapsed, gc, calls, size))
        for (workload, mode), rows in samples.items():
            ns, gc, calls, size = (statistics.median(col) / args.reps for col in zip(*rows))
            elapsed = "" if args.count else f"{ns:.1f}"
            memory = f"{calls:g},{size:g}" if args.count else ","
            print(f"{workload},{mode},{elapsed},{gc:g},{memory}", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", choices=["ldc2", "dmd"])
    parser.add_argument("--trials", type=int, default=7)
    parser.add_argument("--reps", type=int, default=2000)
    parser.add_argument("--count", action="store_true", help="instrument native allocations on Linux")
    args = parser.parse_args()
    if args.trials < 1 or not 0 < args.reps < 2**31 or args.reps % 2:
        parser.error("Use positive trials and a positive even 32-bit repetition count")
    with tempfile.TemporaryDirectory(prefix="osqpd-bench-") as folder:
        tmp = Path(folder)
        if args.count:
            if not sys.platform.startswith("linux"):
                parser.error("--count requires Linux with glibc and GNU ld")
            instrument(tmp)
        measure(args, *build(tmp, args.compiler, args.count))
