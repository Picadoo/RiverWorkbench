"""Path resolution and strictly isolated engine environment configuration."""

from __future__ import annotations

import os
from pathlib import Path


def resolve_repo_root() -> Path:
    """Locate the repository root containing `dist_reconstructed/HEC-RAS/7.0.2`."""
    env_root = os.environ.get("RAS_CLI_REPO_ROOT")
    if env_root:
        p = Path(env_root).resolve()
        if (p / "dist_reconstructed" / "HEC-RAS" / "7.0.2").is_dir():
            return p

    here = Path(__file__).resolve()
    for parent in [here.parent, *here.parents]:
        if (parent / "dist_reconstructed" / "HEC-RAS" / "7.0.2").is_dir():
            return parent
    return here.parents[3]


REPO_ROOT = resolve_repo_root()
DIST_RAS_ROOT = REPO_ROOT / "dist_reconstructed" / "HEC-RAS" / "7.0.2"
DIST_X64_DIR = DIST_RAS_ROOT / "x64"
DIST_BIN64_DIR = DIST_RAS_ROOT / "bin64"
DIST_KINETICS_DIR = DIST_X64_DIR / "Kinetics Libraries"
DIST_RASPROCESS_EXE = DIST_RAS_ROOT / "RasProcess.exe"
EXAMPLES_ROOT = REPO_ROOT / "examples" / "7.0.2 Examples"
STAGER_SCRIPT = REPO_ROOT / "bench" / "dropin_suite" / "ras_plan_stager.py"


def get_hdf5_dll_path() -> Path:
    """Return reconstructed `hdf5.dll` path (strictly under `dist_reconstructed`, never `install/`)."""
    cand_bin64 = DIST_BIN64_DIR / "hdf5.dll"
    if cand_bin64.is_file():
        return cand_bin64
    cand_x64 = DIST_X64_DIR / "hdf5.dll"
    if cand_x64.is_file():
        return cand_x64
    raise FileNotFoundError(f"Reconstructed hdf5.dll not found under {DIST_RAS_ROOT}")


def isolated_engine_env(extra: dict[str, str] | None = None) -> dict[str, str]:
    """Build subprocess environment with strict `PATH` isolation excluding `install/`."""
    windir = os.environ.get("WINDIR", r"C:\Windows")
    system32 = f"{windir}\\System32"
    isolated_path = f"{DIST_X64_DIR};{DIST_BIN64_DIR};{system32}"

    env = {}
    for key in (
        "SYSTEMROOT",
        "WINDIR",
        "COMSPEC",
        "TEMP",
        "TMP",
        "USERPROFILE",
        "HOMEDRIVE",
        "HOMEPATH",
        "NUMBER_OF_PROCESSORS",
        "PROCESSOR_ARCHITECTURE",
        "APPDATA",
        "LOCALAPPDATA",
    ):
        val = os.environ.get(key)
        if val is not None:
            env[key] = val

    env["PATH"] = isolated_path
    env["OMP_NUM_THREADS"] = os.environ.get("OMP_NUM_THREADS", "2")
    if (DIST_RAS_ROOT / "gdal-data").is_dir():
        env["GDAL_DATA"] = str(DIST_RAS_ROOT / "gdal-data")
    if (DIST_RAS_ROOT / "proj").is_dir():
        env["PROJ_LIB"] = str(DIST_RAS_ROOT / "proj")
    if extra:
        env.update(extra)
    return env


def is_under_examples(path: Path) -> bool:
    """Return True when `path` lies inside read-only `examples/` directory."""
    try:
        resolved = path.resolve()
        ex_base = (REPO_ROOT / "examples").resolve()
        return resolved == ex_base or ex_base in resolved.parents
    except OSError:
        return False
