"""Check a separately installed OSQP build. Run from an MSVC prompt on Windows."""
import argparse
import difflib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
WINDOWS = os.name == "nt"


def run(*args, cwd=ROOT, capture=False, **options):
    print("+", *args, flush=True)
    return subprocess.run(args, cwd=cwd, check=True, text=True,
                          stdout=subprocess.PIPE if capture else None, **options).stdout


def check(dc, tmp):
    include = os.environ["OSQP_INCLUDE_DIR"]
    probe = ROOT / "tests/abi/probe.c"
    if WINDOWS:
        native = tmp / "probe.exe"
        lib = Path(os.environ["OSQP_LIB_DIR"]) / "osqp.lib"
        run("cl", "/nologo", "/std:c11", "/I" + include, probe, lib,
            "/Fe:" + str(native), cwd=tmp)
    else:
        native = tmp / "probe"
        run("cc", "-std=c11", "-I" + include, probe, "-losqp", "-o", native)
    expected = run(native, capture=True)

    flags = ["--compiler=" + dc, "--skip-registry=all", "--force"]
    run("dub", "build", "--root=tests/abi", *flags)
    binary = "osqpd-abi.exe" if WINDOWS else "osqpd-abi"
    actual = run(ROOT / "tests/abi" / binary, capture=True)
    if actual != expected:
        raise SystemExit("\n".join(difflib.unified_diff(
            expected.splitlines(), actual.splitlines(), "C", "D", lineterm="")))
    print(actual, end="")

    run("dub", "test", *flags)
    # Include the external caller so Phobos move into a live solver is
    # checked under DIP1000 as well as ordinary DUB settings.
    run(dc, "-preview=dip1000", "-w", "-unittest", "-o-", "-Isource",
        "-I" + include, "-J" + include, *sorted((ROOT / "source/osqpd").glob("*.d")),
        "tests/consumer/source/app.d")
    for app in ("tests/numerical", "example", "example/buffers", "example/settings"):
        run("dub", "run", "--root=" + app, *flags)

    # Build outside the package tree with only a path dependency.
    consumer = ROOT / "tests/consumer"
    shutil.copytree(consumer / "source", tmp / "source")
    manifest = json.loads((consumer / "dub.json").read_text())
    manifest["dependencies"]["osqpd"]["path"] = str(ROOT)
    (tmp / "dub.json").write_text(json.dumps(manifest))
    run("dub", "run", *flags, cwd=tmp)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", choices=["dmd", "ldc2"])
    with tempfile.TemporaryDirectory(prefix="osqpd-") as directory:
        check(parser.parse_args().compiler, Path(directory))
