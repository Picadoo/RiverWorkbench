"""Native zero-vendor HEC-RAS SIAM (Sediment Impact Analysis Methods) CLI integration.

Wraps the standalone reconstructed x64 native `SIAM_cli.exe` binary (Fortran 2008 / C11,
zero forbidden runtime DLLs) and provides self-contained HEC-RAS `.prj`/`.gNN`/`.sNN`/`.SiamInput`
network import into SIAM JSON format.
"""

from __future__ import annotations

import json
import math
import os
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

from .config import DIST_RAS_ROOT, DIST_X64_DIR, REPO_ROOT, isolated_engine_env
from .envelope import (
    EXIT_ENGINE,
    EXIT_ERROR,
    EXIT_NOT_FOUND,
    EXIT_VALIDATION,
    RasCliError,
)
from .parsers import (
    GEOM_EXT_RE,
    SED_EXT_RE,
    find_project_file,
    is_hecras_prj,
    normalize_ext,
    parse_plan,
    parse_prj,
)

DEFAULT_D_MM: list[float] = [
    0.003, 0.006, 0.011, 0.023, 0.045,
    0.088, 0.177, 0.354, 0.707, 1.41,
    2.83,  5.66,  11.3,  22.6,  45.3,
    90.5,  181.0, 362.0, 724.0, 1450.0,
]


def _is_under_install(path: Path) -> bool:
    """Return True if `path` resolves inside the read-only vendor `install/` tree."""
    try:
        resolved = path.resolve()
        install_base = (REPO_ROOT / "install").resolve()
        return resolved == install_base or install_base in resolved.parents
    except OSError:
        return False


def _candidate_siam_exe_paths(exe_path: Path | str | None = None) -> list[Path]:
    if exe_path is not None:
        return [Path(exe_path)]

    env_exe = os.environ.get("SIAM_CLI_EXE")
    if env_exe is not None and env_exe.strip() != "":
        return [Path(env_exe.strip())]

    # Search strictly inside portable bundle x64/ or reconstructed/tools/siam/bin/ (never install/)
    pkg_root = Path(__file__).resolve().parents[1]
    candidates = [
        DIST_X64_DIR / "SIAM_cli.exe",
        DIST_RAS_ROOT / "SIAM_cli.exe",
        pkg_root / "x64" / "SIAM_cli.exe",
        REPO_ROOT / "x64" / "SIAM_cli.exe",
        REPO_ROOT / "reconstructed" / "tools" / "siam" / "bin" / "SIAM_cli.exe",
    ]
    deduped: list[Path] = []
    seen: set[str] = set()
    for p in candidates:
        key = str(p).lower()
        if key not in seen:
            seen.add(key)
            deduped.append(p)
    return deduped


def resolve_siam_cli_exe(exe_path: Path | str | None = None) -> Path | None:
    """Locate `SIAM_cli.exe` in bundle-local `x64/` or `reconstructed/tools/siam/bin/` (never `install/`)."""
    for cand in _candidate_siam_exe_paths(exe_path):
        if cand.is_file() and not _is_under_install(cand):
            return cand.resolve()
    return None


def _require_siam_cli_exe(exe_path: Path | str | None = None) -> Path:
    resolved = resolve_siam_cli_exe(exe_path)
    if resolved is None:
        searched = [str(p) for p in _candidate_siam_exe_paths(exe_path)]
        raise RasCliError(
            "SIAM_UNAVAILABLE",
            "Native SIAM CLI executable (SIAM_cli.exe) was not found. "
            "Build target `siam` or place `SIAM_cli.exe` under `x64/`.",
            exit_code=EXIT_NOT_FOUND,
            details={"searched_paths": searched},
        )
    return resolved


def probe_siam_cli(exe_path: Path | str | None = None) -> dict[str, Any]:
    """Non-throwing capability probe for `capabilities --json`."""
    resolved = resolve_siam_cli_exe(exe_path)
    if resolved is None:
        return {
            "available": False,
            "exe_path": None,
            "version": None,
        }
    try:
        proc = subprocess.run(
            [str(resolved), "--version"],
            capture_output=True,
            text=True,
            timeout=10,
            env=isolated_engine_env(),
        )
        if proc.returncode != 0:
            return {
                "available": False,
                "exe_path": str(resolved),
                "version": None,
                "error": (proc.stderr or proc.stdout or f"rc={proc.returncode}").strip(),
            }
        lines = [ln.strip() for ln in proc.stdout.splitlines() if ln.strip()]
        version = lines[0] if lines else None
        return {
            "available": True,
            "exe_path": str(resolved),
            "version": version,
        }
    except Exception as exc:
        return {
            "available": False,
            "exe_path": str(resolved),
            "version": None,
            "error": str(exc),
        }


def _invoke_siam_cli(
    exe: Path,
    args: list[str],
    *,
    timeout: int = 120,
) -> subprocess.CompletedProcess[str]:
    if timeout <= 0:
        raise RasCliError(
            "INVALID_ARGUMENT",
            f"--timeout must be > 0 (got {timeout})",
            exit_code=EXIT_VALIDATION,
            details={"timeout": timeout},
        )
    try:
        proc = subprocess.run(
            [str(exe), *args],
            capture_output=True,
            text=True,
            timeout=timeout,
            env=isolated_engine_env(),
        )
    except subprocess.TimeoutExpired as exc:
        raise RasCliError(
            "SIAM_TIMEOUT",
            f"SIAM_cli.exe timed out after {timeout}s",
            exit_code=EXIT_ENGINE,
            details={"exe_path": str(exe), "args": args, "timeout": timeout},
        ) from exc
    except OSError as exc:
        raise RasCliError(
            "SIAM_EXECUTION_FAILED",
            f"Failed to execute SIAM_cli.exe at {exe}: {exc}",
            exit_code=EXIT_ENGINE,
            details={"exe_path": str(exe), "args": args},
        ) from exc

    if proc.returncode != 0:
        err_text = (proc.stderr or proc.stdout or "").strip()
        low = err_text.lower()
        if "cycle" in low:
            code = "SIAM_NETWORK_CYCLE"
            exit_code = EXIT_VALIDATION
        elif any(
            tok in low
            for tok in (
                "json parse failed",
                "unknown ds_reach",
                "non-empty array",
                "not a json object",
                "cannot read input file",
            )
        ):
            code = "SIAM_INVALID_INPUT"
            exit_code = EXIT_VALIDATION
        else:
            code = "SIAM_EXECUTION_FAILED"
            exit_code = EXIT_ENGINE
        raise RasCliError(
            code,
            err_text or f"SIAM_cli.exe exited with code {proc.returncode}",
            exit_code=exit_code,
            details={
                "exe_path": str(exe),
                "returncode": proc.returncode,
                "stderr": proc.stderr.strip(),
                "stdout": proc.stdout.strip(),
            },
        )
    return proc


def _parse_siam_json_text(raw_text: str, *, source_desc: str) -> dict[str, Any]:
    try:
        obj = json.loads(raw_text)
    except json.JSONDecodeError as exc:
        raise RasCliError(
            "SIAM_INVALID_OUTPUT",
            f"SIAM_cli.exe produced invalid JSON ({source_desc}): {exc}",
            exit_code=EXIT_ENGINE,
            details={"source": source_desc},
        ) from exc
    if not isinstance(obj, dict):
        raise RasCliError(
            "SIAM_INVALID_OUTPUT",
            f"Expected JSON object from SIAM_cli.exe ({source_desc}).",
            exit_code=EXIT_ENGINE,
            details={"source": source_desc},
        )
    return obj


def _build_wash_bed_split(raw: dict[str, Any]) -> dict[str, Any]:
    ns = raw.get("network_summary") or {}
    wash_out = float(ns.get("total_wash_out_tpy", 0.0))
    bed_out = float(ns.get("total_bed_out_tpy", 0.0))
    deliv_out = float(ns.get("total_delivery_out_tpy", wash_out + bed_out))
    local_sup = float(ns.get("total_local_supply_tpy", 0.0))

    wash_frac = (wash_out / deliv_out) if deliv_out > 0.0 else 0.0
    bed_frac = (bed_out / deliv_out) if deliv_out > 0.0 else 0.0

    per_reach: list[dict[str, Any]] = []
    for r in raw.get("reaches") or []:
        tot_s = float(r.get("total_supply_tpy", 0.0))
        w_s = float(r.get("wash_export_tpy", 0.0))
        b_s = float(r.get("bed_mat_supply_tpy", 0.0))
        per_reach.append(
            {
                "name": r.get("name"),
                "d_wash_mm": r.get("d_wash_mm"),
                "total_supply_tpy": tot_s,
                "wash_export_tpy": w_s,
                "bed_mat_supply_tpy": b_s,
                "wash_fraction": (w_s / tot_s) if tot_s > 0.0 else 0.0,
                "bed_material_fraction": (b_s / tot_s) if tot_s > 0.0 else 0.0,
            }
        )

    return {
        "total_local_supply_tpy": local_sup,
        "total_wash_out_tpy": wash_out,
        "total_bed_out_tpy": bed_out,
        "total_delivery_out_tpy": deliv_out,
        "wash_fraction_of_delivery": wash_frac,
        "bed_fraction_of_delivery": bed_frac,
        "per_reach": per_reach,
    }


def _build_agg_deg_summary(raw: dict[str, Any]) -> dict[str, Any]:
    reaches = raw.get("reaches") or []
    ns = raw.get("network_summary") or {}

    aggrading: list[str] = []
    degrading: list[str] = []
    equilibrium: list[str] = []

    max_agg: dict[str, Any] | None = None
    max_deg: dict[str, Any] | None = None

    for r in reaches:
        name = str(r.get("name", ""))
        status = str(r.get("status", "equilibrium")).lower()
        bal = float(r.get("local_balance_tpy", 0.0))
        if status == "aggrading":
            aggrading.append(name)
        elif status == "degrading":
            degrading.append(name)
        else:
            equilibrium.append(name)

        if bal > 0.0 and (max_agg is None or bal > max_agg["local_balance_tpy"]):
            max_agg = {"name": name, "local_balance_tpy": bal}
        if bal < 0.0 and (max_deg is None or bal < max_deg["local_balance_tpy"]):
            max_deg = {"name": name, "local_balance_tpy": bal}

    return {
        "aggrading_count": len(aggrading),
        "degrading_count": len(degrading),
        "equilibrium_count": len(equilibrium),
        "aggrading_reaches": aggrading,
        "degrading_reaches": degrading,
        "equilibrium_reaches": equilibrium,
        "net_local_balance_tpy": float(ns.get("total_local_balance_tpy", 0.0)),
        "max_aggrading_reach": max_agg,
        "max_degrading_reach": max_deg,
    }


def siam_run(
    network_json: Path | str,
    *,
    out_json: Path | str | None = None,
    out_csv: Path | str | None = None,
    timeout: int = 120,
    exe_path: Path | str | None = None,
) -> dict[str, Any]:
    """Run `SIAM_cli.exe run <network.json>` and return parsed reach budgets & summaries."""
    net_path = Path(network_json)
    if not net_path.is_file():
        raise RasCliError(
            "SIAM_INPUT_NOT_FOUND",
            f"SIAM network JSON not found: {network_json}",
            exit_code=EXIT_NOT_FOUND,
            details={"file": str(network_json)},
        )

    exe = _require_siam_cli_exe(exe_path)
    net_resolved = net_path.resolve()

    out_json_path: Path | None = Path(out_json).resolve() if out_json is not None else None
    out_csv_path: Path | None = Path(out_csv).resolve() if out_csv is not None else None
    if out_json_path is not None:
        out_json_path.parent.mkdir(parents=True, exist_ok=True)
    if out_csv_path is not None:
        out_csv_path.parent.mkdir(parents=True, exist_ok=True)

    if out_json_path is not None:
        cmd_args = ["run", str(net_resolved), "--out-json", str(out_json_path)]
        if out_csv_path is not None:
            cmd_args.extend(["--out-csv", str(out_csv_path)])
        _invoke_siam_cli(exe, cmd_args, timeout=timeout)
        raw = _parse_siam_json_text(
            out_json_path.read_text(encoding="utf-8"),
            source_desc=str(out_json_path),
        )
    elif out_csv_path is not None:
        # SIAM_cli suppresses stdout JSON when --out-csv is passed without --out-json;
        # capture JSON via a scratch file in the same single invocation.
        with tempfile.TemporaryDirectory(prefix="rascli_siam_run_") as td:
            tmp_json = Path(td) / "siam_run.json"
            cmd_args = ["run", str(net_resolved), "--out-json", str(tmp_json), "--out-csv", str(out_csv_path)]
            _invoke_siam_cli(exe, cmd_args, timeout=timeout)
            raw = _parse_siam_json_text(
                tmp_json.read_text(encoding="utf-8"),
                source_desc=str(tmp_json),
            )
    else:
        proc = _invoke_siam_cli(exe, ["run", str(net_resolved)], timeout=timeout)
        raw = _parse_siam_json_text(proc.stdout, source_desc="stdout")

    return {
        "input_file": str(net_resolved),
        "exe_path": str(exe),
        "out_json": str(out_json_path) if out_json_path is not None else None,
        "out_csv": str(out_csv_path) if out_csv_path is not None else None,
        "tool": raw.get("tool", "SIAM_cli"),
        "version": raw.get("version"),
        "scenario_name": raw.get("scenario_name"),
        "units": raw.get("units", "US_short_tons_per_year"),
        "n_reaches": raw.get("n_reaches", len(raw.get("reaches") or [])),
        "n_grain_classes": raw.get("n_grain_classes", len(raw.get("grain_classes_mm") or [])),
        "grain_classes_mm": raw.get("grain_classes_mm", []),
        "network_summary": raw.get("network_summary", {}),
        "washload_bed_material_split": _build_wash_bed_split(raw),
        "aggradation_degradation_summary": _build_agg_deg_summary(raw),
        "reaches": raw.get("reaches", []),
    }


def siam_compare(
    baseline_json: Path | str,
    proposed_json: Path | str,
    *,
    out_json: Path | str | None = None,
    out_csv: Path | str | None = None,
    timeout: int = 120,
    exe_path: Path | str | None = None,
) -> dict[str, Any]:
    """Run `SIAM_cli.exe compare <baseline.json> <proposed.json>` and return per-reach deltas."""
    base_path = Path(baseline_json)
    prop_path = Path(proposed_json)
    if not base_path.is_file():
        raise RasCliError(
            "SIAM_INPUT_NOT_FOUND",
            f"SIAM baseline network JSON not found: {baseline_json}",
            exit_code=EXIT_NOT_FOUND,
            details={"file": str(baseline_json), "role": "baseline"},
        )
    if not prop_path.is_file():
        raise RasCliError(
            "SIAM_INPUT_NOT_FOUND",
            f"SIAM proposed network JSON not found: {proposed_json}",
            exit_code=EXIT_NOT_FOUND,
            details={"file": str(proposed_json), "role": "proposed"},
        )

    exe = _require_siam_cli_exe(exe_path)
    base_resolved = base_path.resolve()
    prop_resolved = prop_path.resolve()

    out_json_path: Path | None = Path(out_json).resolve() if out_json is not None else None
    out_csv_path: Path | None = Path(out_csv).resolve() if out_csv is not None else None
    if out_json_path is not None:
        out_json_path.parent.mkdir(parents=True, exist_ok=True)
    if out_csv_path is not None:
        out_csv_path.parent.mkdir(parents=True, exist_ok=True)

    if out_json_path is not None:
        cmd_args = ["compare", str(base_resolved), str(prop_resolved), "--out-json", str(out_json_path)]
        if out_csv_path is not None:
            cmd_args.extend(["--out-csv", str(out_csv_path)])
        _invoke_siam_cli(exe, cmd_args, timeout=timeout)
        raw = _parse_siam_json_text(
            out_json_path.read_text(encoding="utf-8"),
            source_desc=str(out_json_path),
        )
    elif out_csv_path is not None:
        with tempfile.TemporaryDirectory(prefix="rascli_siam_cmp_") as td:
            tmp_json = Path(td) / "siam_compare.json"
            cmd_args = [
                "compare",
                str(base_resolved),
                str(prop_resolved),
                "--out-json",
                str(tmp_json),
                "--out-csv",
                str(out_csv_path),
            ]
            _invoke_siam_cli(exe, cmd_args, timeout=timeout)
            raw = _parse_siam_json_text(
                tmp_json.read_text(encoding="utf-8"),
                source_desc=str(tmp_json),
            )
    else:
        proc = _invoke_siam_cli(exe, ["compare", str(base_resolved), str(prop_resolved)], timeout=timeout)
        raw = _parse_siam_json_text(proc.stdout, source_desc="stdout")

    reaches = raw.get("reaches", [])
    transitions = [
        {
            "name": r.get("name"),
            "baseline_status": r.get("baseline_status"),
            "proposed_status": r.get("proposed_status"),
            "changed": r.get("baseline_status") != r.get("proposed_status"),
        }
        for r in reaches
    ]
    status_changed_count = sum(1 for t in transitions if t["changed"])

    return {
        "baseline_file": str(base_resolved),
        "proposed_file": str(prop_resolved),
        "exe_path": str(exe),
        "out_json": str(out_json_path) if out_json_path is not None else None,
        "out_csv": str(out_csv_path) if out_csv_path is not None else None,
        "tool": raw.get("tool", "SIAM_cli"),
        "mode": raw.get("mode", "compare"),
        "baseline_scenario": raw.get("baseline_scenario"),
        "proposed_scenario": raw.get("proposed_scenario"),
        "units": raw.get("units", "US_short_tons_per_year"),
        "n_reaches": len(reaches),
        "status_changed_count": status_changed_count,
        "status_transitions": transitions,
        "network_delta": raw.get("network_delta", {}),
        "reaches": reaches,
    }


# ---------------------------------------------------------------------------
# Self-contained HEC-RAS -> SIAM JSON importer (matching siam_from_ras.py)
# ---------------------------------------------------------------------------


def _normalize_formula(name: str) -> str:
    s = name.strip().lower()
    if "yang" in s:
        return "yang"
    if "acker" in s:
        return "ackers_white"
    if "engelund" in s:
        return "engelund_hansen"
    if "laursen" in s or "copeland" in s:
        return "laursen_copeland"
    if "wong" in s:
        return "wong_parker"
    if "meyer" in s or "mpm" in s:
        return "mpm"
    if "toffaleti" in s:
        return "toffaleti"
    if "wilcock" in s:
        return "wilcock_crowe"
    return "yang"


def _normalize_fallvel(name: str) -> str:
    s = name.strip().lower()
    if "toffaleti" in s:
        return "toffaleti"
    if "rijn" in s:
        return "van_rijn"
    if "rub" in s:
        return "rubey"
    if "report" in s:
        return "report12"
    if "dietrich" in s:
        return "dietrich"
    if "soulsby" in s:
        return "soulsby"
    if "wu" in s:
        return "wu_wang"
    return "rubey"


def _parse_fixed_floats(lines: list[str], width: int = 8) -> list[float]:
    vals: list[float] = []
    for ln in lines:
        raw = ln.rstrip("\r\n")
        if not raw.strip():
            continue
        if len(raw) >= width and any(raw[i : i + width].strip() for i in range(0, len(raw), width)):
            ok = True
            row_vals: list[float] = []
            for i in range(0, len(raw), width):
                chunk = raw[i : i + width].strip()
                if not chunk:
                    continue
                try:
                    row_vals.append(float(chunk))
                except ValueError:
                    ok = False
                    break
            if ok and row_vals:
                vals.extend(row_vals)
                continue
        for tok in raw.split():
            try:
                vals.append(float(tok))
            except ValueError:
                pass
    return vals


def parse_ras_geom(geom_path: Path) -> list[dict[str, Any]]:
    """Parse river reaches, junctions, channel width, Manning n, length, and slope from .gNN."""
    text = geom_path.read_text(encoding="latin-1", errors="replace")
    lines = text.splitlines()

    reaches: list[dict[str, Any]] = []
    junctions: list[dict[str, Any]] = []

    cur_reach: dict[str, Any] | None = None
    cur_junct: dict[str, Any] | None = None
    i = 0
    n_lines = len(lines)

    while i < n_lines:
        ln = lines[i]
        stripped = ln.strip()

        if stripped.startswith("Junct Name="):
            cur_reach = None
            cur_junct = {"name": stripped.split("=", 1)[1].strip(), "up": [], "dn": []}
            junctions.append(cur_junct)
            i += 1
            continue

        if cur_junct is not None:
            if stripped.startswith("Up River,Reach="):
                parts = [p.strip() for p in stripped.split("=", 1)[1].split(",")]
                if len(parts) >= 2:
                    cur_junct["up"].append(f"{parts[0]} - {parts[1]}")
                i += 1
                continue
            if stripped.startswith("Dn River,Reach="):
                parts = [p.strip() for p in stripped.split("=", 1)[1].split(",")]
                if len(parts) >= 2:
                    cur_junct["dn"].append(f"{parts[0]} - {parts[1]}")
                i += 1
                continue

        if stripped.startswith("River Reach="):
            cur_junct = None
            parts = [p.strip() for p in stripped.split("=", 1)[1].split(",")]
            riv = parts[0] if parts else "River"
            rch = parts[1] if len(parts) > 1 else "Reach"
            cur_reach = {
                "river": riv,
                "reach": rch,
                "name": f"{riv} - {rch}",
                "ds_reach": "Outlet",
                "xs_widths": [],
                "xs_mann_ch": [],
                "xs_inverts": [],
                "xs_lengths": [],
            }
            reaches.append(cur_reach)
            i += 1
            continue

        if cur_reach is not None and stripped.startswith("Type RM Length L Ch R ="):
            rhs = stripped.split("=", 1)[1]
            parts = [p.strip() for p in rhs.split(",")]
            node_type = int(parts[0]) if parts and parts[0].isdigit() else 0
            ch_len = 0.0
            if len(parts) >= 4 and parts[3]:
                try:
                    ch_len = float(parts[3])
                except ValueError:
                    ch_len = 0.0
            i += 1
            if node_type != 1:
                continue

            sta_elev: list[float] = []
            mann_vals: list[float] = []
            bank_l: float | None = None
            bank_r: float | None = None

            while i < n_lines:
                s2 = lines[i].strip()
                if (
                    s2.startswith("Type RM Length L Ch R =")
                    or s2.startswith("River Reach=")
                    or s2.startswith("Junct Name=")
                ):
                    break
                if s2.startswith("#Sta/Elev="):
                    try:
                        npts = int(s2.split("=", 1)[1].strip().split()[0])
                    except ValueError:
                        npts = 0
                    i += 1
                    raw_rows: list[str] = []
                    while i < n_lines and len(_parse_fixed_floats(raw_rows)) < 2 * npts:
                        if "=" in lines[i]:
                            break
                        raw_rows.append(lines[i])
                        i += 1
                    sta_elev = _parse_fixed_floats(raw_rows)[: 2 * npts]
                    continue
                if s2.startswith("#Mann="):
                    try:
                        nmann = int(s2.split("=", 1)[1].strip().split(",")[0])
                    except ValueError:
                        nmann = 0
                    i += 1
                    raw_rows = []
                    while i < n_lines and len(_parse_fixed_floats(raw_rows)) < 3 * nmann:
                        if "=" in lines[i]:
                            break
                        raw_rows.append(lines[i])
                        i += 1
                    mann_vals = _parse_fixed_floats(raw_rows)[: 3 * nmann]
                    continue
                if s2.startswith("Bank Sta="):
                    bparts = [p.strip() for p in s2.split("=", 1)[1].split(",")]
                    if len(bparts) >= 2:
                        try:
                            bank_l = float(bparts[0])
                            bank_r = float(bparts[1])
                        except ValueError:
                            pass
                i += 1

            if ch_len > 0.0:
                cur_reach["xs_lengths"].append(ch_len)
            if len(sta_elev) >= 4:
                stas = sta_elev[0::2]
                elevs = sta_elev[1::2]
                cur_reach["xs_inverts"].append(min(elevs))
                if bank_l is not None and bank_r is not None and bank_r > bank_l:
                    cur_reach["xs_widths"].append(bank_r - bank_l)
                else:
                    cur_reach["xs_widths"].append(max(1.0, max(stas) - min(stas)))
            if len(mann_vals) >= 2:
                ch_n = mann_vals[4] if len(mann_vals) >= 5 else mann_vals[1]
                if 0.005 <= ch_n <= 0.5:
                    cur_reach["xs_mann_ch"].append(ch_n)
            continue

        i += 1

    reach_by_name = {r["name"]: r for r in reaches}
    for j in junctions:
        if j["dn"]:
            dn_name = j["dn"][0]
            for up_name in j["up"]:
                if up_name in reach_by_name:
                    reach_by_name[up_name]["ds_reach"] = dn_name

    out: list[dict[str, Any]] = []
    for r in reaches:
        total_len = sum(r["xs_lengths"]) if r["xs_lengths"] else 5000.0
        avg_w = sum(r["xs_widths"]) / len(r["xs_widths"]) if r["xs_widths"] else 100.0
        avg_n = sum(r["xs_mann_ch"]) / len(r["xs_mann_ch"]) if r["xs_mann_ch"] else 0.035
        invs = r["xs_inverts"]
        if len(invs) >= 2 and total_len > 0.0:
            slope = max(1.0e-5, (invs[0] - invs[-1]) / total_len)
        else:
            slope = 0.001
        out.append(
            {
                "name": r["name"],
                "river": r["river"],
                "reach": r["reach"],
                "ds_reach": r["ds_reach"],
                "width_ft": round(avg_w, 4),
                "side_slope": 2.0,
                "mann_n": round(avg_n, 5),
                "length_ft": round(total_len, 3),
                "slope": round(slope, 7),
            }
        )
    return out


def parse_ras_sed(sed_path: Path) -> dict[str, Any]:
    """Parse HEC-RAS .sNN XML or plain-text sediment file."""
    text = sed_path.read_text(encoding="latin-1", errors="replace").strip()
    meta: dict[str, Any] = {
        "title": sed_path.stem,
        "formula": "yang",
        "fall_velocity": "rubey",
        "sgrav": 2.65,
        "bed_gradation": [0.0] * 20,
        "upstream_load_tpy": [0.0] * 20,
    }

    if text.startswith("<"):
        root = ET.fromstring(text)
        fi = root.find("FileInfo")
        if fi is not None and fi.attrib.get("Title"):
            meta["title"] = fi.attrib["Title"]
        tf = root.find("Transport")
        if tf is not None and tf.attrib.get("Function"):
            meta["formula"] = _normalize_formula(tf.attrib["Function"])
        fv = root.find("Fall_Vel")
        if fv is not None and fv.attrib.get("Method"):
            meta["fall_velocity"] = _normalize_fallvel(fv.attrib["Method"])
        sg = root.find("Specifc_Gravity")
        if sg is None:
            sg = root.find("Specific_Gravity")
        if sg is not None and sg.attrib.get("SG"):
            meta["sgrav"] = float(sg.attrib["SG"])

        bg = root.find("Bed_Gradation")
        if bg is not None:
            sample = bg.find("Sample")
            if sample is not None:
                fmt = sample.attrib.get("Format", "Cumulative").lower()
                grad = sample.find("Gradation")
                if grad is not None:
                    raw = [0.0] * 20
                    for k in range(1, 21):
                        val = grad.attrib.get(f"GC{k}")
                        if val is not None:
                            raw[k - 1] = float(val)
                    if "cum" in fmt:
                        frac = [0.0] * 20
                        prev = 0.0
                        for k in range(20):
                            if raw[k] > prev:
                                frac[k] = (raw[k] - prev) / 100.0
                                prev = raw[k]
                        meta["bed_gradation"] = frac
                    else:
                        s = sum(max(0.0, x) for x in raw)
                        meta["bed_gradation"] = [max(0.0, x) / s if s > 0 else 0.0 for x in raw]

        ls = root.find("Load_Specification")
        if ls is not None:
            node = ls.find("Node")
            if node is not None:
                sts = node.find("Sediment_Time_Series")
                rc = node.find("Rating_Curve")
                avg_tpd = 0.0
                if sts is not None:
                    loads_el = sts.find("Loads")
                    if loads_el is not None and loads_el.attrib:
                        lvals = [float(v) for v in loads_el.attrib.values()]
                        avg_tpd = sum(lvals) / len(lvals)
                grad_vec = [0.0] * 20
                if rc is not None:
                    rec = rc.find("RC_Record")
                    if rec is not None:
                        gr = rec.find("Gradations")
                        if gr is not None:
                            for k in range(1, 21):
                                v = gr.attrib.get(f"GC{k}")
                                if v is not None:
                                    grad_vec[k - 1] = float(v)
                gsum = sum(grad_vec)
                if avg_tpd > 0.0 and gsum > 0.0:
                    meta["upstream_load_tpy"] = [avg_tpd * 365.0 * (x / gsum) for x in grad_vec]
    else:
        for ln in text.splitlines():
            if "=" not in ln:
                continue
            k, v = [p.strip() for p in ln.split("=", 1)]
            kl = k.lower()
            if "transport function" in kl:
                meta["formula"] = _normalize_formula(v)
            elif "fall velocity" in kl:
                meta["fall_velocity"] = _normalize_fallvel(v)
            elif "specific gravity" in kl:
                try:
                    meta["sgrav"] = float(v)
                except ValueError:
                    pass

    if sum(meta["bed_gradation"]) <= 0.0:
        meta["bed_gradation"][7] = 0.5
        meta["bed_gradation"][8] = 0.5
    return meta


def parse_legacy_siam_input(siam_path: Path, default_formula: str = "yang") -> dict[str, Any]:
    """Parse legacy HEC-RAS .SiamInput file (e.g. hick85.h01.SiamInput) into SIAM_cli JSON."""
    text = siam_path.read_text(encoding="latin-1", errors="replace")

    def extract_section(tag: str) -> str:
        pat = re.compile(rf"<{re.escape(tag)}>(.*?)</{re.escape(tag)}>", re.S | re.I)
        m = pat.search(text)
        return m.group(1) if m else ""

    def extract_csv_rows(section_text: str) -> list[list[str]]:
        m = re.search(r"<CSV Table>(.*?)</CSV Table", section_text, re.S | re.I)
        if not m:
            return []
        rows: list[list[str]] = []
        for ln in m.group(1).splitlines():
            s = ln.strip()
            if not s:
                continue
            rows.append([c.strip() for c in s.split(",")])
        return rows

    title_sec = extract_section("Title")
    scenario_name = siam_path.stem
    for ln in title_sec.splitlines():
        if "=" in ln:
            scenario_name = ln.split("=", 1)[1].strip()
            break

    d_mm: list[float] = []
    class_idx: dict[str, int] = {}
    for row in extract_csv_rows(extract_section("Grain Classes")):
        if len(row) >= 2:
            class_idx[row[0]] = len(d_mm)
            d_mm.append(float(row[1]))
    if not d_mm:
        d_mm = list(DEFAULT_D_MM)
    ncls = len(d_mm)

    bed_sets: dict[str, list[float]] = {}
    for row in extract_csv_rows(extract_section("Bed Material")):
        if len(row) >= 3:
            bset, gname, frac = row[0], row[1], float(row[2])
            bed_sets.setdefault(bset, [0.0] * ncls)
            if gname in class_idx and frac > 0.0:
                bed_sets[bset][class_idx[gname]] = frac

    wash_sets: dict[str, float] = {}
    for row in extract_csv_rows(extract_section("Sediment Properties")):
        if len(row) >= 2:
            wash_sets[row[0]] = float(row[1])

    hydro_sets: dict[str, list[dict[str, float]]] = {}
    for row in extract_csv_rows(extract_section("Hydrology")):
        if len(row) >= 4:
            hydro_sets.setdefault(row[0], []).append(
                {
                    "q_cfs": float(row[1]),
                    "duration_days": float(row[2]),
                    "temp_f": float(row[3]),
                }
            )

    hyd_sets: dict[str, list[dict[str, float]]] = {}
    for row in extract_csv_rows(extract_section("Hydraulics")):
        if len(row) >= 10:
            hyd_sets.setdefault(row[0], []).append(
                {
                    "q_cfs": float(row[1]),
                    "depth_ft": float(row[2]),
                    "area_ft2": float(row[3]),
                    "vel_fps": float(row[4]),
                    "rhyd_ft": float(row[5]),
                    "topw_ft": float(row[6]),
                    "sf": float(row[8]),
                    "mann_n": float(row[9]),
                }
            )

    templates: dict[str, list[float]] = {}
    for row in extract_csv_rows(extract_section("Loading Templates")):
        if len(row) >= 1 + ncls:
            templates[row[0]] = [max(0.0, float(row[1 + k])) for k in range(ncls)]

    local_src_sets: dict[str, list[dict[str, Any]]] = {}
    for row in extract_csv_rows(extract_section("Local Sources")):
        if len(row) >= 3:
            sset, mult, tmpl = row[0], float(row[1]), row[2]
            if tmpl in templates and mult > 0.0:
                local_src_sets.setdefault(sset, []).append(
                    {
                        "name": tmpl,
                        "multiplier": mult,
                        "loads_tpy": templates[tmpl],
                    }
                )

    scen_sec = extract_section("Scenarios")
    m_title = re.search(r"<Title>(.*?)</Title>", scen_sec, re.S | re.I)
    if m_title:
        scenario_name = m_title.group(1).strip()

    reaches_out: list[dict[str, Any]] = []
    for row in extract_csv_rows(scen_sec):
        if len(row) < 10:
            continue
        stream, reach, ds_reach = row[0], row[1], row[2]
        bed_key, prop_key, hydro_key, hyd_key, _cap_key, src_key = (
            row[3],
            row[4],
            row[5],
            row[6],
            row[7],
            row[8],
        )
        raw_slope = float(row[9])
        rname = f"{stream} - {reach}"

        h_bins = hydro_sets.get(hydro_key, [])
        hy_rows = hyd_sets.get(hyd_key, [])
        merged_bins: list[dict[str, float]] = []
        avg_n = 0.035
        avg_w = 100.0
        avg_sf = 0.001
        if hy_rows:
            avg_n = sum(x["mann_n"] for x in hy_rows) / len(hy_rows)
            avg_w = sum(x["topw_ft"] for x in hy_rows) / len(hy_rows)
            avg_sf = sum(x["sf"] for x in hy_rows) / len(hy_rows)

        for idx_b, hb in enumerate(h_bins):
            bdict = dict(hb)
            if idx_b < len(hy_rows):
                hy = hy_rows[idx_b]
                bdict["depth_ft"] = hy["depth_ft"]
                bdict["area_ft2"] = hy["area_ft2"]
                bdict["vel_fps"] = hy["vel_fps"]
                bdict["rhyd_ft"] = hy["rhyd_ft"]
                bdict["topw_ft"] = hy["topw_ft"]
                bdict["sf"] = hy["sf"]
            merged_bins.append(bdict)

        slope_val = raw_slope if (0.0 < raw_slope < 1.0 and math.isfinite(raw_slope)) else avg_sf
        reaches_out.append(
            {
                "name": rname,
                "ds_reach": ds_reach if ds_reach else "Outlet",
                "formula": default_formula,
                "fall_velocity": "rubey",
                "d_wash_mm": wash_sets.get(prop_key, 0.0625),
                "slope": slope_val,
                "width_ft": avg_w,
                "side_slope": 2.0,
                "mann_n": avg_n,
                "length_ft": 5000.0,
                "sgrav": 2.65,
                "gamw": 62.4,
                "bed_gradation": bed_sets.get(bed_key, [0.0] * ncls),
                "local_sources": local_src_sets.get(src_key, []),
                "flow_duration": merged_bins,
            }
        )

    return {
        "scenario_name": scenario_name,
        "units": "US",
        "default_formula": default_formula,
        "default_fall_velocity": "rubey",
        "default_d_wash_mm": 0.0625,
        "grain_classes_mm": d_mm,
        "reaches": reaches_out,
    }


def build_from_geom_sed(
    geom_path: Path,
    sed_path: Path | None = None,
    *,
    default_q_cfs: float = 1000.0,
    formula_override: str | None = None,
) -> dict[str, Any]:
    """Build SIAM_cli JSON from HEC-RAS .gNN and optional .sNN files."""
    g_reaches = parse_ras_geom(geom_path)
    sed_meta = (
        parse_ras_sed(sed_path)
        if sed_path
        else {
            "title": geom_path.stem,
            "formula": "yang",
            "fall_velocity": "rubey",
            "sgrav": 2.65,
            "bed_gradation": [0.0] * 7 + [0.5, 0.5] + [0.0] * 11,
            "upstream_load_tpy": [0.0] * 20,
        }
    )
    formula = _normalize_formula(formula_override) if formula_override else sed_meta["formula"]

    bins_template = [
        {"q_cfs": round(0.25 * default_q_cfs, 3), "duration_days": 150.0, "temp_f": 60.0},
        {"q_cfs": round(0.60 * default_q_cfs, 3), "duration_days": 110.0, "temp_f": 60.0},
        {"q_cfs": round(1.00 * default_q_cfs, 3), "duration_days": 65.0, "temp_f": 60.0},
        {"q_cfs": round(2.00 * default_q_cfs, 3), "duration_days": 30.0, "temp_f": 60.0},
        {"q_cfs": round(4.00 * default_q_cfs, 3), "duration_days": 10.0, "temp_f": 60.0},
    ]

    reaches_out: list[dict[str, Any]] = []
    for idx, r in enumerate(g_reaches):
        reaches_out.append(
            {
                "name": r["name"],
                "ds_reach": r["ds_reach"],
                "formula": formula,
                "fall_velocity": sed_meta["fall_velocity"],
                "d_wash_mm": 0.0625,
                "slope": r["slope"],
                "width_ft": r["width_ft"],
                "side_slope": r["side_slope"],
                "mann_n": r["mann_n"],
                "length_ft": r["length_ft"],
                "sgrav": sed_meta["sgrav"],
                "gamw": 62.4,
                "bed_gradation": sed_meta["bed_gradation"],
                "local_supply_tpy": sed_meta["upstream_load_tpy"] if idx == 0 else [0.0] * 20,
                "flow_duration": bins_template,
            }
        )

    return {
        "scenario_name": sed_meta["title"],
        "units": "US",
        "default_formula": formula,
        "default_fall_velocity": sed_meta["fall_velocity"],
        "default_d_wash_mm": 0.0625,
        "grain_classes_mm": list(DEFAULT_D_MM),
        "reaches": reaches_out,
    }


def _find_sibling_matching(base_file: Path, ext_re: re.Pattern[str], preferred_prefix: str) -> Path | None:
    """Find a sibling `<stem>.<prefix><digits>` file matching `base_file`'s numeric suffix first."""
    digits_m = re.search(r"(\d{2})$", base_file.suffix)
    if digits_m:
        pref = find_project_file(base_file.parent, base_file.stem, f"{preferred_prefix}{digits_m.group(1)}")
        if pref is not None:
            return pref
    stem_low = base_file.stem.lower()
    matches = sorted(
        (
            p
            for p in base_file.parent.iterdir()
            if p.is_file() and p.stem.lower() == stem_low and ext_re.match(p.suffix)
        ),
        key=lambda p: p.name.lower(),
    )
    return matches[0] if matches else None


def _find_project_siam_input(prj_path: Path) -> Path | None:
    """Find a `.SiamInput` file associated with a HEC-RAS `.prj` file (checking `Current HD=`)."""
    stem_low = prj_path.stem.lower()
    try:
        for raw in prj_path.read_text(encoding="utf-8", errors="replace").splitlines():
            if "=" in raw:
                k, v = raw.split("=", 1)
                if k.strip().lower() in ("current hd", "hd file") and v.strip():
                    hd = v.strip()
                    cand = prj_path.parent / f"{prj_path.stem}.{hd}.SiamInput"
                    if cand.is_file():
                        return cand
                    target_low = cand.name.lower()
                    for p in prj_path.parent.iterdir():
                        if p.is_file() and p.name.lower() == target_low:
                            return p
    except OSError:
        pass

    matches = sorted(
        (
            p
            for p in prj_path.parent.iterdir()
            if p.is_file()
            and p.name.lower().endswith(".siaminput")
            and p.name.lower().startswith(stem_low + ".")
        ),
        key=lambda p: p.name.lower(),
    )
    return matches[0] if matches else None


def siam_import(
    source: Path | str,
    out_json: Path | str,
    *,
    sed_file: Path | str | None = None,
    plan: str | None = None,
    formula: str | None = None,
    q_ref: float = 1000.0,
) -> dict[str, Any]:
    """Convert HEC-RAS `.prj`/`.gNN`/`.sNN`/`.SiamInput` reach data into a SIAM JSON network."""
    if q_ref <= 0.0 or not math.isfinite(q_ref):
        raise RasCliError(
            "INVALID_ARGUMENT",
            f"--q-ref must be positive finite discharge (got {q_ref})",
            exit_code=EXIT_VALIDATION,
            details={"q_ref": q_ref},
        )

    src_path = Path(source)
    if not src_path.exists():
        raise RasCliError(
            "SIAM_IMPORT_SOURCE_NOT_FOUND",
            f"SIAM import source not found: {source}",
            exit_code=EXIT_NOT_FOUND,
            details={"source": str(source)},
        )

    explicit_sed: Path | None = None
    if sed_file is not None:
        explicit_sed = Path(sed_file)
        if not explicit_sed.is_file():
            raise RasCliError(
                "SIAM_IMPORT_SOURCE_NOT_FOUND",
                f"Specified sediment file not found: {sed_file}",
                exit_code=EXIT_NOT_FOUND,
                details={"sed": str(sed_file)},
            )
        explicit_sed = explicit_sed.resolve()

    # Resolve directory input to .prj, .SiamInput, or .gNN
    if src_path.is_dir():
        prjs = sorted((p for p in src_path.iterdir() if is_hecras_prj(p)), key=lambda p: p.name.lower())
        if prjs:
            src_path = prjs[0]
        else:
            siam_files = sorted(
                (p for p in src_path.iterdir() if p.is_file() and p.name.lower().endswith(".siaminput")),
                key=lambda p: p.name.lower(),
            )
            if siam_files:
                src_path = siam_files[0]
            else:
                geom_files = sorted(
                    (p for p in src_path.iterdir() if p.is_file() and GEOM_EXT_RE.match(p.suffix)),
                    key=lambda p: p.name.lower(),
                )
                if geom_files:
                    src_path = geom_files[0]
                else:
                    raise RasCliError(
                        "SIAM_IMPORT_UNSUPPORTED_SOURCE",
                        f"No HEC-RAS .prj, .SiamInput, or .gNN file found in directory: {source}",
                        exit_code=EXIT_VALIDATION,
                        details={"source": str(source)},
                    )

    src_resolved = src_path.resolve()
    resolved_files: dict[str, str | None] = {
        "siam_input": None,
        "project": None,
        "plan": None,
        "geom": None,
        "sed": None,
    }

    source_kind: str
    payload: dict[str, Any]

    if src_resolved.name.lower().endswith(".siaminput"):
        source_kind = "siam_input"
        resolved_files["siam_input"] = str(src_resolved)
        f_norm = _normalize_formula(formula) if formula else "yang"
        payload = parse_legacy_siam_input(src_resolved, default_formula=f_norm)

    elif is_hecras_prj(src_resolved):
        resolved_files["project"] = str(src_resolved)
        siam_cand = _find_project_siam_input(src_resolved) if (plan is None and explicit_sed is None) else None
        if siam_cand is not None:
            source_kind = "siam_input"
            resolved_files["siam_input"] = str(siam_cand.resolve())
            f_norm = _normalize_formula(formula) if formula else "yang"
            payload = parse_legacy_siam_input(siam_cand, default_formula=f_norm)
        else:
            source_kind = "ras_project"
            prj_data = parse_prj(src_resolved)
            stem = src_resolved.stem
            p_dir = src_resolved.parent

            plan_ext = normalize_ext(plan, "p") if plan else (prj_data["current_plan"] or (prj_data["plan_files"][0] if prj_data["plan_files"] else ""))
            plan_path = find_project_file(p_dir, stem, plan_ext) if plan_ext else None
            geom_ext = ""
            sed_ext = ""
            if plan_path is not None:
                resolved_files["plan"] = str(plan_path.resolve())
                pdata = parse_plan(plan_path)
                geom_ext = pdata.get("geom_file") or ""
                sed_ext = pdata.get("sediment_file") or ""

            if not geom_ext and prj_data["geom_files"]:
                geom_ext = prj_data["geom_files"][0]
            if not sed_ext and prj_data["sediment_files"]:
                sed_ext = prj_data["sediment_files"][0]

            geom_path = find_project_file(p_dir, stem, geom_ext) if geom_ext else None
            if geom_path is None:
                raise RasCliError(
                    "SIAM_IMPORT_GEOM_NOT_FOUND",
                    f"Could not locate HEC-RAS geometry (.gNN) for project {src_resolved.name}",
                    exit_code=EXIT_NOT_FOUND,
                    details={"project": str(src_resolved), "plan": plan_ext or None},
                )
            sed_path = explicit_sed or (find_project_file(p_dir, stem, sed_ext) if sed_ext else None)
            resolved_files["geom"] = str(geom_path.resolve())
            resolved_files["sed"] = str(sed_path.resolve()) if sed_path is not None else None
            payload = build_from_geom_sed(
                geom_path,
                sed_path,
                default_q_cfs=q_ref,
                formula_override=formula,
            )

    elif GEOM_EXT_RE.match(src_resolved.suffix):
        source_kind = "ras_geom"
        geom_path = src_resolved
        sed_path = explicit_sed or _find_sibling_matching(geom_path, SED_EXT_RE, "s")
        resolved_files["geom"] = str(geom_path)
        resolved_files["sed"] = str(sed_path.resolve()) if sed_path is not None else None
        payload = build_from_geom_sed(
            geom_path,
            sed_path,
            default_q_cfs=q_ref,
            formula_override=formula,
        )

    elif SED_EXT_RE.match(src_resolved.suffix):
        source_kind = "ras_sed"
        sed_path = src_resolved
        geom_path = _find_sibling_matching(sed_path, GEOM_EXT_RE, "g")
        if geom_path is None:
            raise RasCliError(
                "SIAM_IMPORT_GEOM_NOT_FOUND",
                f"Could not locate matching sibling geometry (.gNN) for sediment file {src_resolved.name}",
                exit_code=EXIT_NOT_FOUND,
                details={"sed": str(src_resolved)},
            )
        resolved_files["geom"] = str(geom_path.resolve())
        resolved_files["sed"] = str(sed_path)
        payload = build_from_geom_sed(
            geom_path,
            sed_path,
            default_q_cfs=q_ref,
            formula_override=formula,
        )

    else:
        raise RasCliError(
            "SIAM_IMPORT_UNSUPPORTED_SOURCE",
            f"Unsupported SIAM import source '{src_resolved.name}'. "
            "Expected a HEC-RAS .prj, .gNN, .sNN, .SiamInput file, or project directory.",
            exit_code=EXIT_VALIDATION,
            details={"source": str(src_resolved)},
        )

    if not payload.get("reaches"):
        raise RasCliError(
            "SIAM_IMPORT_EMPTY",
            f"No reaches could be extracted from {src_resolved.name}",
            exit_code=EXIT_VALIDATION,
            details={"source": str(src_resolved), "source_kind": source_kind},
        )

    out_path = Path(out_json).resolve()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(payload, indent=2), encoding="utf-8")

    return {
        "source": str(src_resolved),
        "source_kind": source_kind,
        "resolved_files": resolved_files,
        "out_file": str(out_path),
        "scenario_name": payload["scenario_name"],
        "units": payload["units"],
        "default_formula": payload["default_formula"],
        "default_fall_velocity": payload["default_fall_velocity"],
        "default_d_wash_mm": payload["default_d_wash_mm"],
        "n_reaches": len(payload["reaches"]),
        "n_grain_classes": len(payload["grain_classes_mm"]),
        "reach_names": [r["name"] for r in payload["reaches"]],
        "network": payload,
    }
