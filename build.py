"""Build the two native Windows x64 engines and optional hydraulic tests."""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent
ENGINES = ROOT / "reconstructed" / "engines"
COMMON = ENGINES / "common_unsteady"
GEOMETRY = ENGINES / "RasGeomPreprocess" / "src"
RUNTIME = ROOT / "dist_reconstructed" / "HEC-RAS" / "7.0.2" / "x64"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test", action="store_true", help="run synthetic hydraulic unit tests")
    parser.add_argument("--bounds", action="store_true", help="enable Fortran bounds checking")
    parser.add_argument("--mingw-bin", type=Path, help="folder containing gfortran.exe and gcc.exe")
    args = parser.parse_args()
    if os.name != "nt":
        parser.error("This build uses Win32 and requires native Windows.")
    if args.mingw_bin:
        os.environ["PATH"] = str(args.mingw_bin.resolve()) + os.pathsep + os.environ["PATH"]
    fc, cc = shutil.which("gfortran"), shutil.which("gcc")
    if not fc or not cc:
        parser.error("Set --mingw-bin or add MinGW-w64 GCC and gfortran to PATH.")
    for compiler in (fc, cc):
        machine = subprocess.check_output([compiler, "-dumpmachine"], text=True).strip()
        if not machine.startswith("x86_64-") or "mingw" not in machine:
            parser.error(f"Expected 64-bit MinGW, found {machine}")
    base = ROOT / ".build"
    base.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=base) as tmp:
        work = Path(tmp)
        fflags = ["-O2", "-finit-local-zero", "-ffree-line-length-none"]
        if args.bounds:
            fflags += ["-g", "-fcheck=bounds"]

        def compile_source(source: Path) -> Path:
            obj = work / (source.name + ".o")
            compiler = [cc, "-O2"] if source.suffix == ".c" else [fc, *fflags]
            subprocess.run([*compiler, "-c", source, "-o", obj], cwd=work, check=True)
            return obj

        def link(name: str, objects: list[Path], wrap: bool = True) -> Path:
            exe = work / (name + ".exe")
            flags = ["-static", "-Wl,--stack,33554432"]
            if wrap:
                flags.append("-Wl,--wrap=__imp_setlocale")
            subprocess.run([fc, *objects, *flags, "-o", exe], cwd=work, check=True)
            return exe

        geometry = [compile_source(GEOMETRY / filename) for filename in (
            "h5_geom_io.c", "tiff_dem.c", "geom_preprocess_htab_subgrid_engine.f90",
            "geom_2d_pipe_struct.f90", "geom_preprocess_main.f90",
        )]
        geo = link("RasGeomPreprocess", geometry, wrap=False)
        shared = [compile_source(COMMON / filename) for filename in (
            "unsteady_hdf5.c", "dss_adapter.c", "win32_par_pool.c", "fortran_numeric_locale.c",
            "unsteady_hdf5_mod.f90", "bfile_parser.f90", "unet1d_solver.F90",
            "pipes_lava_driver.f90", "fv2d_subgrid_solver.F90",
        )]
        driver = ENGINES / "RasUnsteady" / "src" / "ras_unsteady_main.f90"
        flow = link("RasUnsteady", [*shared, compile_source(driver)])
        if args.test:
            box_test = GEOMETRY.parent / "tests" / "test_box_culvert.f90"
            box_exe = link("test_box_culvert", [*geometry[:-1], compile_source(box_test)], wrap=False)
            subprocess.run([box_exe], cwd=work, check=True)
            unit = COMMON / "tests" / "test_common_unsteady_unit.f90"
            exe = link("test_hydraulics", [*shared, compile_source(unit)])
            subprocess.run([exe], cwd=work, check=True)
        RUNTIME.mkdir(parents=True, exist_ok=True)
        for path in (geo, flow):
            os.replace(path, RUNTIME / path.name)
            print("Built", (RUNTIME / path.name).relative_to(ROOT))


if __name__ == "__main__":
    main()
