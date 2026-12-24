"""Environment & deployment health probe (`ras-cli doctor`) for reconstructed HEC-RAS 7.0.2."""

from __future__ import annotations

import importlib.util
import os
import platform
import re
import shutil
import struct
import sys
from pathlib import Path
from typing import Any, Mapping

from . import SCHEMA_VERSION, __version__
from .config import (
    DIST_BIN64_DIR,
    DIST_KINETICS_DIR,
    DIST_RAS_ROOT,
    DIST_RASPROCESS_EXE,
    DIST_X64_DIR,
    REPO_ROOT,
    STAGER_SCRIPT,
)
from .dss_cmd import probe_dss_core
from .envelope import sanitize_json
from .hdf5_io import get_hdf5_version
from .siam_cmd import probe_siam_cli, resolve_siam_cli_exe

CORE_ENGINES: tuple[tuple[str, str, str], ...] = (
    ("RasSteady.exe", "steady", "1D Steady Flow Solver"),
    ("RasGeomPreprocess.exe", "geom", "1D/2D Geometry & HTAB Preprocessor"),
    ("RasUnsteady.exe", "unsteady", "1D/2D/Pipe Unsteady Hydraulics Solver"),
    ("RasUnsteadySediment.exe", "unsteadysed", "1D/2D Unsteady Sediment Transport Solver"),
    ("RasQuasiSediment.exe", "quasised", "1D Quasi-Unsteady Sediment Solver"),
    ("RasWaterQuality.exe", "wq", "1D/2D/SA Water Quality Transport & Kinetics Solver"),
    ("RasQuasiRVSM.exe", "rvsm", "Riverine Vegetation & Shoreline Mechanics Host"),
)

REQUIRED_X64_RUNTIME_DLLS: tuple[str, ...] = (
    "hdf5.dll",
    "libifcoremd.dll",
    "libiomp5md.dll",
    "libmmd.dll",
    "svml_dispmd.dll",
    "zlib.dll",
    "szip.dll",
)

PE_MACHINE_MAP: dict[int, str] = {
    0x8664: "x64",
    0x014C: "x86",
    0xAA64: "arm64",
}

_EXTERNAL_CDN_RE = re.compile(r"""(?:src|href)\s*=\s*["']https?://""", re.I)


def _is_under_install(path: Path) -> bool:
    try:
        resolved = path.resolve()
        install_base = (REPO_ROOT / "install").resolve()
        return resolved == install_base or install_base in resolved.parents
    except OSError:
        return False


def inspect_pe_binary(
    path: Path,
    *,
    expected_arch: str | None = None,
    expect_dll: bool | None = None,
) -> dict[str, Any]:
    """Read PE/COFF headers from a Windows .exe/.dll without executing or loading it."""
    info: dict[str, Any] = {
        "path": str(path),
        "present": False,
        "size_bytes": 0,
        "pe_valid": False,
        "arch": None,
        "pe_format": None,
        "is_dll": None,
        "under_install": _is_under_install(path),
        "arch_match": None,
        "kind_match": None,
        "ready": False,
        "error": None,
    }
    if not path.is_file():
        info["error"] = "File not found"
        return info

    try:
        size = path.stat().st_size
    except OSError as exc:
        info["error"] = f"stat failed: {exc}"
        return info

    info["present"] = True
    info["size_bytes"] = size
    if size < 64:
        info["error"] = f"File too small for PE header ({size} bytes)"
        return info

    try:
        with path.open("rb") as fh:
            dos_hdr = fh.read(64)
            if len(dos_hdr) < 64 or dos_hdr[:2] != b"MZ":
                info["error"] = "Missing MZ DOS signature"
                return info
            pe_offset = struct.unpack_from("<I", dos_hdr, 0x3C)[0]
            if pe_offset <= 0 or pe_offset + 26 > size:
                info["error"] = f"Invalid PE header offset ({pe_offset})"
                return info
            fh.seek(pe_offset)
            pe_hdr = fh.read(26)
            if len(pe_hdr) < 26 or pe_hdr[:4] != b"PE\x00\x00":
                info["error"] = "Missing PE\\0\\0 signature"
                return info
            machine, _n_sec, _ts, _sym, _nsym, opt_sz, chars = struct.unpack_from("<HHIIIHH", pe_hdr, 4)
            opt_magic = struct.unpack_from("<H", pe_hdr, 24)[0] if opt_sz >= 2 else 0
    except OSError as exc:
        info["error"] = f"Read error: {exc}"
        return info

    arch = PE_MACHINE_MAP.get(machine, f"0x{machine:04x}")
    pe_format = "PE32+" if opt_magic == 0x20B else ("PE32" if opt_magic == 0x10B else f"0x{opt_magic:04x}")
    is_dll = bool(chars & 0x2000)
    arch_match = (arch == expected_arch) if expected_arch is not None else True
    kind_match = (is_dll == expect_dll) if expect_dll is not None else True
    pe_valid = (arch in ("x64", "x86", "arm64")) and (pe_format in ("PE32", "PE32+"))
    ready = pe_valid and arch_match and kind_match and (not info["under_install"])

    err: str | None = None
    if info["under_install"]:
        err = "Binary resolves under forbidden vendor install/ directory"
    elif not pe_valid:
        err = f"Unsupported PE machine/format ({arch}/{pe_format})"
    elif not arch_match:
        err = f"Architecture mismatch: expected {expected_arch}, got {arch}"
    elif not kind_match:
        exp_lbl = "DLL" if expect_dll else "EXE"
        got_lbl = "DLL" if is_dll else "EXE"
        err = f"PE kind mismatch: expected {exp_lbl}, got {got_lbl}"

    info.update(
        {
            "pe_valid": pe_valid,
            "arch": arch,
            "pe_format": pe_format,
            "is_dll": is_dll,
            "arch_match": arch_match,
            "kind_match": kind_match,
            "ready": ready,
            "error": err,
        }
    )
    return info


def _first_existing(candidates: list[Path]) -> Path:
    for p in candidates:
        if p.is_file():
            return p
    return candidates[0]


def _check_cpu_and_threads(env: Mapping[str, str]) -> tuple[dict[str, Any], dict[str, Any]]:
    cpu_count = os.cpu_count() or 1
    raw_ras_threads = env.get("RAS_THREADS")
    raw_omp_threads = env.get("OMP_NUM_THREADS")
    recommended_workers = max(1, min(cpu_count, 8))

    ras_threads_parsed: int | None = None
    ras_threads_valid = True
    warnings: list[str] = []

    if raw_ras_threads is not None and raw_ras_threads.strip() != "":
        try:
            ras_threads_parsed = int(raw_ras_threads.strip())
            if ras_threads_parsed <= 0:
                ras_threads_valid = False
                warnings.append(f"RAS_THREADS must be positive (got {raw_ras_threads!r}).")
            elif ras_threads_parsed > cpu_count * 4:
                warnings.append(
                    f"RAS_THREADS={ras_threads_parsed} greatly exceeds logical CPU count ({cpu_count}); may cause oversubscription."
                )
        except ValueError:
            ras_threads_valid = False
            warnings.append(f"RAS_THREADS is not a valid integer: {raw_ras_threads!r}.")

    omp_parsed: int | None = None
    if raw_omp_threads is not None and raw_omp_threads.strip() != "":
        try:
            omp_parsed = int(raw_omp_threads.strip())
            if omp_parsed <= 0:
                warnings.append(f"OMP_NUM_THREADS must be positive (got {raw_omp_threads!r}).")
        except ValueError:
            warnings.append(f"OMP_NUM_THREADS is not a valid integer: {raw_omp_threads!r}.")

    effective_ras_threads = ras_threads_parsed if (ras_threads_parsed and ras_threads_parsed > 0) else min(cpu_count, 4)
    block = {
        "cpu_count": cpu_count,
        "ras_threads_env": raw_ras_threads,
        "ras_threads_parsed": ras_threads_parsed,
        "ras_threads_valid": ras_threads_valid,
        "effective_ras_threads": effective_ras_threads,
        "omp_num_threads_env": raw_omp_threads,
        "omp_num_threads_parsed": omp_parsed,
        "recommended_batch_workers": recommended_workers,
        "warnings": warnings,
    }
    check_status = "warn" if (not ras_threads_valid or warnings) else "ok"
    msg = (
        f"{cpu_count} logical CPUs; RAS_THREADS={raw_ras_threads or 'unset'} "
        f"(effective={effective_ras_threads}, recommended_workers={recommended_workers})"
    )
    if warnings:
        msg += " — " + "; ".join(warnings)
    check = {
        "name": "cpu_and_threads",
        "category": "runtime",
        "status": check_status,
        "required": False,
        "message": msg,
        "details": block,
    }
    return block, check


def _check_viewer_templates(viewer_dir: Path) -> tuple[dict[str, Any], dict[str, Any]]:
    templates_info: list[dict[str, Any]] = []
    missing: list[str] = []
    cdn_hits: list[str] = []

    for fname in ("template.html", "dss_template.html"):
        p = viewer_dir / fname
        if not p.is_file():
            missing.append(fname)
            templates_info.append(
                {
                    "name": fname,
                    "path": str(p),
                    "present": False,
                    "size_bytes": 0,
                    "external_cdn_refs": 0,
                }
            )
            continue
        text = p.read_text(encoding="utf-8", errors="replace")
        hits = len(_EXTERNAL_CDN_RE.findall(text))
        if hits > 0:
            cdn_hits.append(f"{fname}({hits})")
        templates_info.append(
            {
                "name": fname,
                "path": str(p),
                "present": True,
                "size_bytes": p.stat().st_size,
                "external_cdn_refs": hits,
            }
        )

    node_bin = shutil.which("node")
    if not node_bin:
        for cand in (Path(r"C:\Program Files\nodejs\node.exe"),):
            if cand.is_file():
                node_bin = str(cand)
                break

    block = {
        "viewer_dir": str(viewer_dir),
        "templates": templates_info,
        "all_present": len(missing) == 0,
        "zero_external_cdn": len(cdn_hits) == 0,
        "node_available": node_bin is not None,
        "node_path": node_bin,
    }
    if missing:
        status = "error"
        msg = f"Missing viewer templates: {', '.join(missing)}"
    elif cdn_hits:
        status = "warn"
        msg = f"Viewer templates contain external CDN references: {', '.join(cdn_hits)}"
    else:
        status = "ok"
        msg = f"All {len(templates_info)} viewer templates present and offline (0 external CDN URLs)"
    check = {
        "name": "viewer_templates",
        "category": "dependencies",
        "status": status,
        "required": True,
        "message": msg,
        "details": block,
    }
    return block, check


def run_doctor(
    *,
    strict: bool = False,
    dist_root: Path | str | None = None,
    siam_exe: Path | str | None = None,
    viewer_dir: Path | str | None = None,
    env: Mapping[str, str] | None = None,
) -> dict[str, Any]:
    """Run full environment & deployment health diagnostics for HEC-RAS 7.0.2 & ras-cli."""
    eff_env = os.environ if env is None else env
    eff_dist_root = Path(dist_root).resolve() if dist_root is not None else DIST_RAS_ROOT
    eff_x64_dir = eff_dist_root / "x64" if dist_root is not None else DIST_X64_DIR
    eff_bin64_dir = eff_dist_root / "bin64" if dist_root is not None else DIST_BIN64_DIR
    eff_bin32_dir = eff_dist_root / "bin32"
    eff_kinetics_dir = eff_x64_dir / "Kinetics Libraries" if dist_root is not None else DIST_KINETICS_DIR
    eff_rasprocess = eff_dist_root / "RasProcess.exe" if dist_root is not None else DIST_RASPROCESS_EXE
    eff_viewer_dir = Path(viewer_dir).resolve() if viewer_dir is not None else (Path(__file__).resolve().parent / "viewer")

    checks: list[dict[str, Any]] = []

    # 1. Core 7 x64 Ras*.exe engines + x64 runtime DLLs
    runtime_dlls: list[dict[str, Any]] = []
    missing_runtime_dlls: list[str] = []
    for dll_name in REQUIRED_X64_RUNTIME_DLLS:
        dll_p = eff_x64_dir / dll_name
        pe = inspect_pe_binary(dll_p, expected_arch="x64", expect_dll=True)
        pe["name"] = dll_name
        runtime_dlls.append(pe)
        if not pe["ready"]:
            missing_runtime_dlls.append(dll_name)

    rvsm_dlls_present = [
        name for name in ("RVSMQuasi.dll", "RVSMUnsteady.dll")
        if (eff_x64_dir / name).is_file()
    ]
    kinetics_dll_count = len(list(eff_kinetics_dir.glob("*.dll"))) if eff_kinetics_dir.is_dir() else 0

    engine_items: list[dict[str, Any]] = []
    engines_present = 0
    engines_ready = 0
    for exe_name, mode, role in CORE_ENGINES:
        exe_p = eff_x64_dir / exe_name
        pe = inspect_pe_binary(exe_p, expected_arch="x64", expect_dll=False)
        extra_missing: list[str] = []
        if mode == "rvsm" and len(rvsm_dlls_present) < 2:
            extra_missing.append("RVSM*.dll")
        if mode == "wq" and kinetics_dll_count == 0:
            extra_missing.append("Kinetics Libraries/*.dll")
        runtime_ready = pe["ready"] and (len(missing_runtime_dlls) == 0) and (len(extra_missing) == 0)
        if pe["present"]:
            engines_present += 1
        if runtime_ready:
            engines_ready += 1
        item = {
            "name": exe_name,
            "mode": mode,
            "role": role,
            **pe,
            "runtime_ready": runtime_ready,
            "missing_dependencies": list(missing_runtime_dlls) + extra_missing,
        }
        engine_items.append(item)

    if engines_present == 0:
        eng_status = "error"
        eng_msg = f"0/{len(CORE_ENGINES)} core Ras*.exe engines found under {eff_x64_dir}"
    elif engines_ready == len(CORE_ENGINES):
        eng_status = "ok"
        eng_msg = f"All {engines_ready}/{len(CORE_ENGINES)} core x64 Ras*.exe engines PE-valid and runtime-ready"
    else:
        missing_names = [e["name"] for e in engine_items if not e["runtime_ready"]]
        eng_status = "degraded" if engines_ready > 0 else "error"
        eng_msg = f"{engines_ready}/{len(CORE_ENGINES)} core engines ready; issues: {', '.join(missing_names)}"

    engines_block = {
        "x64_dir": str(eff_x64_dir),
        "total_expected": len(CORE_ENGINES),
        "present_count": engines_present,
        "ready_count": engines_ready,
        "runtime_dlls_missing": missing_runtime_dlls,
        "rvsm_dlls_present": rvsm_dlls_present,
        "kinetics_dll_count": kinetics_dll_count,
        "items": engine_items,
    }
    checks.append(
        {
            "name": "core_engines",
            "category": "engines",
            "status": "warn" if eng_status == "degraded" else eng_status,
            "required": True,
            "message": eng_msg,
            "details": {
                "present_count": engines_present,
                "ready_count": engines_ready,
                "total_expected": len(CORE_ENGINES),
                "runtime_dlls_missing": missing_runtime_dlls,
            },
        }
    )

    # 2. SIAM_cli.exe
    resolved_siam: Path | None
    if siam_exe is not None:
        p_siam = Path(siam_exe)
        resolved_siam = p_siam.resolve() if p_siam.is_file() else p_siam
    elif dist_root is not None:
        cand_siam = _first_existing(
            [
                eff_x64_dir / "SIAM_cli.exe",
                eff_dist_root / "SIAM_cli.exe",
                REPO_ROOT / "reconstructed" / "tools" / "siam" / "bin" / "SIAM_cli.exe",
            ]
        )
        resolved_siam = cand_siam
    else:
        resolved_siam = resolve_siam_cli_exe()

    if resolved_siam is not None and resolved_siam.is_file():
        siam_pe = inspect_pe_binary(resolved_siam, expected_arch="x64", expect_dll=False)
        siam_probe = probe_siam_cli(resolved_siam)
    else:
        siam_pe = inspect_pe_binary(resolved_siam or (eff_x64_dir / "SIAM_cli.exe"), expected_arch="x64", expect_dll=False)
        siam_probe = {"available": False, "exe_path": None, "version": None}

    siam_ready = bool(siam_pe["ready"] and siam_probe.get("available"))
    siam_block = {
        **siam_pe,
        "runtime_available": bool(siam_probe.get("available")),
        "version": siam_probe.get("version"),
        "probe_error": siam_probe.get("error"),
        "runtime_ready": siam_ready,
    }
    checks.append(
        {
            "name": "siam_cli",
            "category": "engines",
            "status": "ok" if siam_ready else "warn",
            "required": False,
            "message": (
                f"SIAM_cli.exe x64 ready ({siam_probe.get('version') or 'version ok'})"
                if siam_ready
                else f"SIAM_cli.exe not ready: {siam_pe.get('error') or siam_probe.get('error') or 'unavailable'}"
            ),
            "details": {
                "path": siam_block["path"],
                "arch": siam_block["arch"],
                "version": siam_block["version"],
                "runtime_ready": siam_ready,
            },
        }
    )

    # 3. DSS Native Libraries: hec_dss_core.dll (x64/x86) & Hec.Dss.Native.dll (x64/x86)
    dss_core_x64_path = _first_existing(
        [
            eff_bin64_dir / "hec_dss_core.dll",
            eff_x64_dir / "hec_dss_core.dll",
            eff_dist_root / "hec_dss_core.dll",
            *([] if dist_root is not None else [REPO_ROOT / "reconstructed" / "native_dlls" / "hec_dss" / "bin" / "hec_dss_core.dll"]),
        ]
    )
    dss_core_x86_path = _first_existing(
        [
            eff_bin32_dir / "hec_dss_core.dll",
            *([] if dist_root is not None else [REPO_ROOT / "reconstructed" / "native_dlls" / "hec_dss" / "bin32" / "hec_dss_core.dll"]),
        ]
    )
    dss_native_x64_path = eff_bin64_dir / "Hec.Dss.Native.dll"
    dss_native_x86_path = eff_bin32_dir / "Hec.Dss.Native.dll"

    dss_core_x64_pe = inspect_pe_binary(dss_core_x64_path, expected_arch="x64", expect_dll=True)
    if dist_root is None:
        dss_core_x64_probe = probe_dss_core(dss_core_x64_path) if dss_core_x64_pe["ready"] else {"available": False, "version": None}
    else:
        dss_core_x64_probe = {"available": bool(dss_core_x64_pe["ready"]), "version": None}
    dss_core_x64 = {
        **dss_core_x64_pe,
        "runtime_available": bool(dss_core_x64_probe.get("available")),
        "version": dss_core_x64_probe.get("version"),
        "runtime_ready": bool(dss_core_x64_pe["ready"] and dss_core_x64_probe.get("available")),
    }
    dss_core_x86 = inspect_pe_binary(dss_core_x86_path, expected_arch="x86", expect_dll=True)
    dss_native_x64 = inspect_pe_binary(dss_native_x64_path, expected_arch="x64", expect_dll=True)
    dss_native_x86 = inspect_pe_binary(dss_native_x86_path, expected_arch="x86", expect_dll=True)

    dss_block = {
        "hec_dss_core_x64": dss_core_x64,
        "hec_dss_core_x86": dss_core_x86,
        "hec_dss_native_x64": dss_native_x64,
        "hec_dss_native_x86": dss_native_x86,
    }
    dss_ready_items = {
        "hec_dss_core.dll(x64)": dss_core_x64["runtime_ready"],
        "hec_dss_core.dll(x86)": dss_core_x86["ready"],
        "Hec.Dss.Native.dll(x64)": dss_native_x64["ready"],
        "Hec.Dss.Native.dll(x86)": dss_native_x86["ready"],
    }
    dss_missing = [k for k, ok in dss_ready_items.items() if not ok]
    checks.append(
        {
            "name": "dss_native_libraries",
            "category": "dss",
            "status": "ok" if not dss_missing else "warn",
            "required": False,
            "message": (
                f"All 4 DSS libraries PE-valid and ready (hec_dss_core x64 {dss_core_x64.get('version') or 'loaded'})"
                if not dss_missing
                else f"DSS libraries incomplete/unready: {', '.join(dss_missing)}"
            ),
            "details": dss_ready_items,
        }
    )

    # 4. CPU core count & RAS_THREADS setting
    cpu_block, cpu_check = _check_cpu_and_threads(eff_env)
    checks.append(cpu_check)

    # 5. Python / NumPy / HDF5 / Viewer dependencies
    py_arch = platform.architecture()[0]
    py_ver = platform.python_version()
    py_ok = (sys.version_info >= (3, 10)) and (py_arch == "64bit")

    numpy_spec = importlib.util.find_spec("numpy")
    numpy_ver: str | None = None
    if numpy_spec is not None:
        try:
            import numpy as np  # noqa: PLC0415

            numpy_ver = str(getattr(np, "__version__", "unknown"))
        except Exception:
            numpy_ver = None
    numpy_ok = numpy_ver is not None

    hdf5_dll_path = _first_existing([eff_bin64_dir / "hdf5.dll", eff_x64_dir / "hdf5.dll"])
    hdf5_pe = inspect_pe_binary(hdf5_dll_path, expected_arch="x64", expect_dll=True)
    if dist_root is None:
        try:
            hdf5_rt = get_hdf5_version()
        except Exception as exc:
            hdf5_rt = {"dll_path": str(hdf5_dll_path), "version": None, "available": False, "error": str(exc)}
    else:
        hdf5_rt = {
            "dll_path": str(hdf5_dll_path),
            "version": None,
            "available": bool(hdf5_pe["ready"]),
        }
    hdf5_ready = bool(hdf5_pe["ready"] and hdf5_rt.get("available"))

    python_block = {
        "executable": sys.executable,
        "version": py_ver,
        "architecture": py_arch,
        "ok": py_ok,
        "numpy_available": numpy_ok,
        "numpy_version": numpy_ver,
    }
    hdf5_block = {
        **hdf5_pe,
        "version": hdf5_rt.get("version"),
        "runtime_available": bool(hdf5_rt.get("available")),
        "runtime_ready": hdf5_ready,
    }
    checks.append(
        {
            "name": "python_runtime",
            "category": "dependencies",
            "status": "ok" if (py_ok and numpy_ok) else "error",
            "required": True,
            "message": (
                f"Python {py_ver} ({py_arch}), numpy {numpy_ver}"
                if (py_ok and numpy_ok)
                else f"Python/numpy issue: Python {py_ver} ({py_arch}), numpy={numpy_ver}"
            ),
            "details": python_block,
        }
    )
    checks.append(
        {
            "name": "hdf5_runtime",
            "category": "dependencies",
            "status": "ok" if hdf5_ready else "error",
            "required": True,
            "message": (
                f"hdf5.dll x64 ready (HDF5 {hdf5_rt.get('version') or 'PE ok'})"
                if hdf5_ready
                else f"hdf5.dll x64 not ready: {hdf5_pe.get('error') or hdf5_rt.get('error') or 'unavailable'}"
            ),
            "details": {
                "path": str(hdf5_dll_path),
                "version": hdf5_rt.get("version"),
                "pe_valid": hdf5_pe["pe_valid"],
                "runtime_ready": hdf5_ready,
            },
        }
    )

    viewer_block, viewer_check = _check_viewer_templates(eff_viewer_dir)
    checks.append(viewer_check)

    # 6. Staging toolchain (RasProcess.exe + ras_plan_stager.py)
    rasprocess_pe = inspect_pe_binary(eff_rasprocess, expected_arch=None, expect_dll=False)
    stager_present = STAGER_SCRIPT.is_file()
    staging_ok = bool(rasprocess_pe["ready"] and stager_present)
    staging_block = {
        "rasprocess": rasprocess_pe,
        "stager_script": str(STAGER_SCRIPT),
        "stager_present": stager_present,
        "ready": staging_ok,
    }
    checks.append(
        {
            "name": "plan_staging",
            "category": "staging",
            "status": "ok" if staging_ok else "warn",
            "required": False,
            "message": (
                "RasProcess.exe and ras_plan_stager.py available"
                if staging_ok
                else f"Plan staging incomplete (RasProcess={rasprocess_pe['present']}, stager={stager_present})"
            ),
            "details": {
                "rasprocess_present": rasprocess_pe["present"],
                "stager_present": stager_present,
            },
        }
    )

    # Aggregate overall status: ok | degraded | error
    err_count = sum(1 for c in checks if c["status"] == "error")
    warn_count = sum(1 for c in checks if c["status"] == "warn")
    ok_count = sum(1 for c in checks if c["status"] == "ok")

    if err_count > 0:
        overall_status = "error"
    elif warn_count > 0:
        overall_status = "degraded"
    else:
        overall_status = "ok"

    report: dict[str, Any] = {
        "cli_version": __version__,
        "schema_version": SCHEMA_VERSION,
        "status": overall_status,
        "strict": bool(strict),
        "strict_passed": overall_status == "ok",
        "dist_root": str(eff_dist_root),
        "summary": {
            "total_checks": len(checks),
            "ok": ok_count,
            "warn": warn_count,
            "error": err_count,
        },
        "engines": engines_block,
        "siam": siam_block,
        "dss": dss_block,
        "cpu_threading": cpu_block,
        "dependencies": {
            "python": python_block,
            "hdf5": hdf5_block,
            "viewer": viewer_block,
        },
        "staging": staging_block,
        "checks": checks,
    }
    return sanitize_json(report)


def format_doctor_human(report: dict[str, Any]) -> str:
    """Format a clean human-readable deployment health report for `ras-cli doctor`."""
    status = str(report.get("status", "error")).upper()
    summ = report.get("summary") or {}
    lines = [
        f"HEC-RAS 7.0.2 / ras-cli Doctor  (v{report.get('cli_version')}) — Status: {status}",
        f"  dist_root: {report.get('dist_root')}",
        f"  checks:    {summ.get('ok', 0)} ok, {summ.get('warn', 0)} warn, {summ.get('error', 0)} error (total {summ.get('total_checks', 0)})",
        "",
        "Checks:",
    ]
    for chk in report.get("checks") or []:
        tag = {"ok": "OK  ", "warn": "WARN", "error": "ERR "}.get(chk.get("status", "error"), "ERR ")
        lines.append(f"  [{tag}] {chk.get('name'):22s} {chk.get('message')}")

    lines.append("")
    lines.append("Core x64 Engines:")
    for eng in (report.get("engines") or {}).get("items") or []:
        tag = "OK  " if eng.get("runtime_ready") else ("WARN" if eng.get("present") else "MISS")
        arch = eng.get("arch") or "-"
        kb = round((eng.get("size_bytes") or 0) / 1024.0, 1)
        lines.append(f"  [{tag}] {eng.get('name'):24s} {arch:4s} {kb:8.1f} KB  ({eng.get('role')})")

    dss = report.get("dss") or {}
    lines.append("")
    lines.append("Native HEC-DSS Libraries:")
    for key, label in (
        ("hec_dss_core_x64", "hec_dss_core.dll (x64)"),
        ("hec_dss_core_x86", "hec_dss_core.dll (x86)"),
        ("hec_dss_native_x64", "Hec.Dss.Native.dll (x64)"),
        ("hec_dss_native_x86", "Hec.Dss.Native.dll (x86)"),
    ):
        item = dss.get(key) or {}
        ready = item.get("runtime_ready") if "runtime_ready" in item else item.get("ready")
        tag = "OK  " if ready else "MISS"
        arch = item.get("arch") or "-"
        ver = f" {item['version']}" if item.get("version") else ""
        lines.append(f"  [{tag}] {label:26s} {arch:4s}{ver}")

    return "\n".join(lines)
