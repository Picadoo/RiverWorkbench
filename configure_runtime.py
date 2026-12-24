"""Copy only the HDF5 dependencies from a trusted, locally supplied runtime."""
from __future__ import annotations

import argparse
import ctypes
import os
from pathlib import Path
import shutil
import subprocess
import sys

DESTINATION = Path(__file__).resolve().parent / "dist_reconstructed" / "HEC-RAS" / "7.0.2"
FILES = ("x64/hdf5.dll", "x64/zlib.dll", "x64/szip.dll", "bin64/hdf5.dll")


def check(path: Path, expected: tuple[int, int]) -> None:
    with os.add_dll_directory(str(path.parent)):
        lib = ctypes.CDLL(str(path))
        version = [ctypes.c_uint() for _ in range(3)]
        if lib.H5get_libversion(*(ctypes.byref(i) for i in version)) < 0:
            raise SystemExit(f"Cannot read HDF5 version from {path}")
        major, minor, release = [i.value for i in version]
        if (major, minor) != expected:
            raise SystemExit(f"{path} is HDF5 {major}.{minor}, expected {expected[0]}.{expected[1]}.x")
        print(f"{path.parent.name} HDF5 {major}.{minor}.{release}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Trusted directory with x64 and bin64 subdirectories")
    parser.add_argument("--check-only", action="store_true")
    args = parser.parse_args()
    source = args.source.resolve()
    if os.name != "nt" or ctypes.sizeof(ctypes.c_void_p) != 8:
        parser.error("Use 64-bit Python on Windows.")
    for name in FILES:
        if not (source / name).is_file():
            parser.error(f"Missing {source / name}")
    # Inspect different HDF5 ABIs in separate processes.
    for subdir, minor in (("x64", 8), ("bin64", 10)):
        subprocess.run([
            sys.executable, "-B", "-c",
            "import sys; from configure_runtime import check, Path; check(Path(sys.argv[1]), (1, int(sys.argv[2])))",
            str(source / subdir / "hdf5.dll"), str(minor)
        ], cwd=Path(__file__).resolve().parent, check=True)
    if args.check_only:
        return
    for name in FILES:
        target = DESTINATION / name
        if target.exists() and target.read_bytes() != (source / name).read_bytes():
            parser.error(f"An existing library differs. Refusing to overwrite {target}")
    for name in FILES:
        target = DESTINATION / name
        if not target.exists():
            target.parent.mkdir(exist_ok=True, parents=True)
            with (source / name).open("rb") as src, target.open("xb") as dst:
                shutil.copyfileobj(src, dst)
        print("Ready", name)


if __name__ == "__main__":
    main()
