"""Execution orchestration (`ras-cli run` & `ras-cli batch`) with strict PATH isolation."""

from __future__ import annotations

import importlib.util
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from typing import Any

from .batch_report import (
    export_batch_report_csv,
    export_batch_report_html,
    format_mutation_summary,
)
from .config import (
    DIST_RASPROCESS_EXE,
    DIST_X64_DIR,
    REPO_ROOT,
    STAGER_SCRIPT,
    is_under_examples,
    isolated_engine_env,
)
from .envelope import EXIT_ENGINE, EXIT_NOT_FOUND, EXIT_VALIDATION, RasCliError
from .hdf5_io import RasHdf5File, solution_failed
from .inspect_cmd import extract_results_bundle, inspect_geom
from .mutate_cmd import (
    mutate_channel_dredge,
    mutate_flow,
    mutate_manning,
    mutate_plan,
    validate_project_deck,
)
from .parsers import (
    find_project_file,
    find_sibling_hdf,
    is_hecras_prj,
    normalize_ext,
    parse_plan,
    parse_prj,
    parse_bco,
)
from .steady_builder import sync_steady_r_file

_CACHED_STAGER = None


def _load_stager():
    """Import `bench/dropin_suite/ras_plan_stager.py` dynamically at runtime."""
    global _CACHED_STAGER
    if _CACHED_STAGER is not None:
        return _CACHED_STAGER
    if not STAGER_SCRIPT.is_file():
        raise RasCliError("STAGER_MISSING", f"Plan stager not found: {STAGER_SCRIPT}", exit_code=EXIT_NOT_FOUND)
    dropin_dir = str(STAGER_SCRIPT.parent)
    steady_direct_dir = str(REPO_ROOT / "bench" / "ex1_702_steady_direct")
    for d in (steady_direct_dir, dropin_dir):
        if d not in sys.path:
            sys.path.insert(0, d)
    spec = importlib.util.spec_from_file_location("ras_plan_stager_runtime", str(STAGER_SCRIPT))
    if spec is None or spec.loader is None:
        raise RasCliError("STAGER_LOAD_FAILED", f"Failed to load stager spec from {STAGER_SCRIPT}")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    _CACHED_STAGER = mod
    return mod


def _copy_project_tree(src_dir: Path, dst_dir: Path) -> None:
    dst_dir.mkdir(parents=True, exist_ok=True)
    ignore = shutil.ignore_patterns(".ras_cli_backup", "__pycache__")
    shutil.copytree(src_dir, dst_dir, dirs_exist_ok=True, ignore=ignore)


def _run_subprocess(cmd: list[str], cwd: Path, timeout: int) -> dict[str, Any]:
    t0 = time.perf_counter()
    try:
        # run() kills and waits for the direct child before raising TimeoutExpired.
        proc = subprocess.run(
            cmd,
            cwd=str(cwd),
            env=isolated_engine_env(),
            capture_output=True,
            text=True,
            timeout=timeout,
        )
    except subprocess.TimeoutExpired as exc:
        def tail(value):
            if isinstance(value, bytes):
                value = value.decode(errors="replace")
            return (value or "").splitlines()[-20:]

        raise RasCliError(
            "ENGINE_TIMEOUT", f"Engine exceeded timeout of {timeout} seconds: {cmd[0]}",
            exit_code=EXIT_ENGINE,
            details={"cmd": cmd, "cwd": str(cwd), "timeout_sec": timeout,
                     "returncode": None, "timed_out": True,
                     "elapsed_sec": round(time.perf_counter() - t0, 4),
                     "stdout_tail": tail(exc.stdout), "stderr_tail": tail(exc.stderr)},
        ) from exc
    except OSError as exc:
        raise RasCliError(
            "ENGINE_START_FAILED", str(exc), exit_code=EXIT_ENGINE,
            details={"cmd": cmd, "cwd": str(cwd), "timeout_sec": timeout},
        ) from exc
    dt_sec = round(time.perf_counter() - t0, 4)
    return {
        "cmd": cmd,
        "returncode": proc.returncode,
        "elapsed_sec": dt_sec,
        "stdout_tail": proc.stdout.splitlines()[-20:],
        "stderr_tail": proc.stderr.splitlines()[-20:],
    }


def _resolve_target_prj(prj_or_dir: Path | str) -> Path:
    p = Path(prj_or_dir)
    if p.is_dir():
        prjs = [f for f in sorted(p.iterdir(), key=lambda x: x.name.lower()) if is_hecras_prj(f)]
        if not prjs:
            raise RasCliError("PROJECT_NOT_FOUND", f"No HEC-RAS .prj in {p}", exit_code=EXIT_NOT_FOUND)
        return prjs[0]
    if not p.is_file() or not is_hecras_prj(p):
        raise RasCliError("PROJECT_NOT_FOUND", f"HEC-RAS .prj not found: {p}", exit_code=EXIT_NOT_FOUND)
    return p


def _scalar(val: Any) -> Any:
    return val[0] if isinstance(val, list) and len(val) == 1 else val


def _summarize_metrics(bundle: dict[str, Any]) -> dict[str, Any]:
    """Compute concise WSE, Flow, Depth, and Mass Conservation metrics from a results bundle."""
    metrics: dict[str, Any] = {"mode": bundle.get("mode")}
    if bundle.get("steady"):
        st = bundle["steady"]
        metrics["solution"] = _scalar((bundle.get("summary") or {}).get("Solution"))
        metrics["profile_count"] = st["profile_count"]
        metrics["wse_min"] = st["overall_wse"]["min"]
        metrics["wse_max"] = st["overall_wse"]["max"]
        metrics["flow_max"] = st["overall_flow"]["max"]
        if st["profiles"] and st["profiles"][0].get("wse_series"):
            metrics["upstream_wse_prof1"] = st["profiles"][0]["wse_series"][0]
            metrics["downstream_wse_prof1"] = st["profiles"][0]["wse_series"][-1]
    elif bundle.get("unsteady_1d") or bundle.get("unsteady_2d"):
        metrics["solution"] = _scalar((bundle.get("summary") or {}).get("Solution"))
        if bundle.get("unsteady_1d"):
            u1 = bundle["unsteady_1d"]
            metrics["wse_min"] = u1["wse_stats"]["min"]
            metrics["wse_max"] = u1["wse_stats"]["max"]
            metrics["flow_max"] = u1["flow_stats"]["max"]
            if u1.get("xs_max_wse"):
                metrics["upstream_peak_wse"] = float(u1["xs_max_wse"][0])
                metrics["downstream_peak_wse"] = float(u1["xs_max_wse"][-1])
        if bundle.get("unsteady_2d"):
            a0 = bundle["unsteady_2d"][0]
            metrics["area_2d_count"] = len(bundle["unsteady_2d"])
            metrics["cell_count"] = a0["cell_count"]
            metrics["wse_2d_min"] = a0["wse_stats"]["min"]
            metrics["wse_2d_max"] = a0["wse_stats"]["max"]
            metrics["max_depth_2d"] = a0.get("max_depth")
            if a0.get("bed_change_stats"):
                metrics["bed_change_min"] = a0["bed_change_stats"]["min"]
                metrics["bed_change_max"] = a0["bed_change_stats"]["max"]
        if bundle.get("sediment_bed"):
            metrics["sediment_mass_balance_error_pct"] = _scalar(
                bundle["sediment_bed"].get("Sediment Mass Balance Error Percent")
            )
        vc = bundle.get("volume_conservation") or {}
        bco = bundle.get("bco") or {}
        raw_mb = (
            bco.get("mass_balance_error_percent")
            if bco.get("mass_balance_error_percent") is not None
            else vc.get("Error Percent")
        )
        metrics["mass_balance_error_pct"] = _scalar(raw_mb)
    elif bundle.get("water_quality"):
        wq = bundle["water_quality"]
        metrics["wq_constituents"] = len(wq.get("constituents", []))
    return metrics


def _check_solution(summary: dict[str, Any]) -> bool:
    """Reject explicit failure; unknown/missing status is never a passed check."""
    solution = summary.get("Solution")
    values = solution if isinstance(solution, (list, tuple)) else [solution]
    assessed = bool(values)
    for value in values:
        if isinstance(value, bytes):
            value = value.decode(errors="replace")
        text = str(value or "").strip().lower()
        if solution_failed(text):
            raise RasCliError(
                "ENGINE_SOLUTION_FAILED", "Engine reported an unsuccessful Solution",
                exit_code=EXIT_ENGINE, details={"solution": solution},
            )
        assessed = assessed and text in {
            "steady finished successfully", "unsteady finished successfully",
            "sediment finished successfully", "quasi finished successfully",
            "finished successfully",
        }
    return assessed


def _has_stats(stats: Any) -> bool:
    return bool(isinstance(stats, dict) and stats.get("count", 0) > 0
                and all(isinstance(stats.get(k), (int, float))
                        and math.isfinite(stats[k]) for k in ("min", "max")))


def _nonempty_hdf_array(h5: RasHdf5File, path: str) -> bool:
    array = h5.read_array(path)
    return array is not None and getattr(array, "size", 0) > 0


def _validate_run_outputs(
    mode: str, hdf: Path, steps: list[dict[str, Any]],
) -> tuple[dict[str, Any], str]:
    """Validate this run's output structure, not numerical accuracy or original parity."""
    def invalid(message):
        raise RasCliError("ENGINE_OUTPUT_INVALID", message, exit_code=EXIT_ENGINE)

    if mode == "geom":
        # Geometry preprocessing has no hydraulic Solution or profiles.
        if not any("finished processing geometry" in line.lower()
                   for step in steps for line in step.get("stdout_tail", [])):
            invalid("Geometry preprocessing did not report completion")
        with RasHdf5File(hdf, readonly=True) as h5:
            if not h5.list_children("/Geometry"):
                invalid("Geometry preprocessing produced no geometry")
            tables = "/Geometry/Cross Sections/Property Tables"
            valid_1d = all(_nonempty_hdf_array(h5, f"{tables}/{name}")
                           for name in ("XSEC Info", "Cell Info", "Cell Value"))
            areas = [name for name, kind in h5.list_children("/Geometry/2D Flow Areas") if kind == "group"]
            valid_2d = bool(areas) and all(
                _nonempty_hdf_array(h5, f"/Geometry/2D Flow Areas/{area}/{name}")
                for area in areas for name in (
                    "Cells Volume Elevation Info", "Cells Volume Elevation Values",
                    "Faces Area Elevation Info", "Faces Area Elevation Values",
                )
            )
            if not (valid_1d or valid_2d):
                invalid("No nonempty geometry preprocessing property tables")
        return {"mode": mode}, "passed"

    if mode in ("quasised", "rvsm"):
        root = "/Results/Sediment" if mode == "quasised" else "/Results/Quasi"
        with RasHdf5File(hdf, readonly=True) as h5:
            summary = h5.read_attrs(f"{root}/Summary")
            _check_solution(summary)
            if not h5.exists(root):
                invalid(f"No {mode} results at {root}")
            # Current extractor does not fully decode these output blocks.
            series = (f"{root}/Output Blocks/Sediment/Sediment Time Series" if mode == "quasised"
                      else "/Quasi Time Series")
            variable = "Bed Change" if mode == "quasised" else "Water Surface"
            if not (_nonempty_hdf_array(h5, f"{series}/Time") and
                    _nonempty_hdf_array(h5, f"{series}/Cross Sections/{variable}")):
                invalid(f"No nonempty {mode} time-series output")
        return {"mode": mode, "summary": summary}, "not_assessed"

    bundle = extract_results_bundle(hdf, full_series=False)
    if mode == "wq":
        wq = bundle.get("water_quality") or {}
        if not wq:
            invalid("No water-quality results")
        if any(_has_stats(c) for c in wq.get("constituents", [])):
            return bundle, "passed"
        with RasHdf5File(hdf, readonly=True) as h5:
            for group in [f"/Concentrations/WQ Cells/Constituents/{r}" for r in wq.get("wq_cells_reaches", [])]:
                if wq.get("timestep_count", 0) > 0 and any(
                    kind == "dataset" and _nonempty_hdf_array(h5, f"{group}/{name}")
                    for name, kind in h5.list_children(group)
                ):
                    return bundle, "not_assessed"
        invalid("No water-quality concentration output")

    assessed = _check_solution(bundle.get("summary") or {})
    if mode == "steady":
        st = bundle.get("steady") or {}
        if bundle.get("mode") != "steady" or not (
            st.get("profile_count", 0) > 0 and st.get("xs_count", 0) > 0
            and _has_stats(st.get("overall_wse")) and _has_stats(st.get("overall_flow"))
        ):
            invalid("No nonempty steady water-surface and flow results")
    else:
        if not str(bundle.get("mode") or "").startswith("unsteady"):
            invalid(f"Results do not match {mode} mode")
        u1 = bundle.get("unsteady_1d") or {}
        valid_1d = (u1.get("timestep_count", 0) > 0 and u1.get("xs_count", 0) > 0
                    and _has_stats(u1.get("wse_stats")) and _has_stats(u1.get("flow_stats")))
        areas = bundle.get("unsteady_2d") or []
        valid_2d = bool(areas) and all(
            a.get("timestep_count", 0) > 0 and a.get("cell_count", 0) > 0
            and _has_stats(a.get("wse_stats")) for a in areas
        )
        if not (valid_1d or valid_2d):
            invalid("No nonempty unsteady hydraulic results")
        if mode == "unsteadysed":
            with RasHdf5File(hdf, readonly=True) as h5:
                if not (bundle.get("sediment_bed") or h5.list_children(
                    "/Results/Unsteady/Output/Output Blocks/Sediment Bed"
                )):
                    invalid("No unsteady sediment results")
            assessed = False  # Sediment arrays are not fully decoded by the extractor.
    return bundle, "passed" if assessed else "not_assessed"


def _patch_staged_b_intervals(exec_dir: Path, stem: str, num: str, p_meta: dict[str, Any]) -> None:
    """Ensure regenerated `.bNN` honors sub-hour intervals declared in `.pNN`."""
    b_path = exec_dir / f"{stem}.b{num}"
    if not b_path.is_file():
        return
    kv = p_meta.get("kv") or {}
    comp_iv = (p_meta.get("computation_interval") or "").strip()
    inst_iv = (p_meta.get("instantaneous_interval") or "").strip()
    out_iv = (kv.get("Hydrograph Output Interval") or p_meta.get("output_interval") or "").strip()
    if not (comp_iv or inst_iv or out_iv):
        return
    lines = b_path.read_bytes().decode("latin-1", errors="replace").splitlines()
    changed = False
    for idx, ln in enumerate(lines):
        if comp_iv and ln.lstrip().startswith("Computation Interval") and "=" in ln:
            lines[idx] = f"  Computation Interval  = {comp_iv}"
            changed = True
        elif inst_iv and ln.lstrip().startswith("Instantaneous Profile") and "=" in ln:
            lines[idx] = f"  Instantaneous Profile = {inst_iv}"
            changed = True
        elif out_iv and ln.lstrip().startswith("Hydrograph Interval") and "=" in ln:
            lines[idx] = f"  Hydrograph Interval   = {out_iv}"
            changed = True
    if changed:
        b_path.write_bytes(("\r\n".join(lines) + "\r\n").encode("latin-1"))


def run_plan(
    prj_or_dir: Path | str,
    *,
    plan: str | None = None,
    engine: str = "auto",
    sandbox: Path | str | None = None,
    shorten_hours: float | None = None,
    timeout: int = 300,
) -> dict[str, Any]:
    """Stage plan and execute pure 64-bit HEC-RAS engine in isolated `PATH`."""
    src_prj = _resolve_target_prj(prj_or_dir)
    src_dir = src_prj.parent
    stem = src_prj.stem

    auto_sandbox = False
    if sandbox is not None:
        run_dir = Path(sandbox).resolve()
        if run_dir == src_dir.resolve() or src_dir.resolve() in run_dir.parents:
            raise RasCliError(
                "INVALID_SANDBOX", "Sandbox must not be the source directory or its descendant",
                exit_code=EXIT_VALIDATION,
                details={"source_dir": str(src_dir.resolve()), "run_dir": str(run_dir)},
            )
        _copy_project_tree(src_dir, run_dir)
    elif is_under_examples(src_prj):
        auto_sandbox = True
        run_dir = Path(tempfile.mkdtemp(prefix=f"rascli_{stem}_"))
        _copy_project_tree(src_dir, run_dir)
    else:
        run_dir = src_dir

    run_prj = find_project_file(run_dir, stem, "prj") or (run_dir / src_prj.name)
    prj_meta = parse_prj(run_prj)
    p_ext = normalize_ext(plan, "p") if plan else (prj_meta.get("current_plan") or "p01").lower()
    p_file = find_project_file(run_dir, stem, p_ext)
    if p_file is None:
        raise RasCliError("PLAN_NOT_FOUND", f"Plan {p_ext} not found in {run_dir}", exit_code=EXIT_NOT_FOUND)
    p_meta = parse_plan(p_file)

    engine_l = engine.strip().lower()
    mode = p_meta["inferred_mode"] if engine_l == "auto" else engine_l
    valid_modes = {"geom", "steady", "unsteady", "unsteadysed", "quasised", "wq", "rvsm"}
    if mode not in valid_modes:
        raise RasCliError("INVALID_ENGINE", f"Unsupported engine {engine}", exit_code=EXIT_VALIDATION)
    if mode == "geom" and p_meta["inferred_mode"] == "steady":
        raise RasCliError(
            "UNSUPPORTED_PLAN_MODE",
            "Standalone geom currently requires unsteady work files (.xNN); "
            "steady staging only produces .rNN. Use run --engine auto or run --engine steady for this plan.",
            exit_code=EXIT_VALIDATION,
            details={"mode": mode, "inferred_mode": p_meta["inferred_mode"],
                     "plan": p_ext, "run_dir": str(run_dir), "steps": []},
        )

    num = p_ext[1:] if len(p_ext) >= 3 else "01"
    steps: list[dict[str, Any]] = []
    t_total = time.perf_counter()

    # Check if 2D exists cleanly before staging
    g_ext = normalize_ext(p_meta.get("geom_file") or "g01", "g")
    g_file = find_project_file(run_dir, stem, g_ext)
    has_2d = False
    if g_file:
        try:
            ginfo = inspect_geom(g_file)
        except Exception:
            ginfo = {}
        has_2d = bool(ginfo.get("areas_2d"))
        if mode in ("unsteady", "unsteadysed"):
            # A river-to-river weir needs a source and a sink in the two continuity equations.
            for structure in ginfo.get("structures", []):
                if structure.get("receiving_section"):
                    raise RasCliError(
                        "UNSUPPORTED_REACH_TRANSFER",
                        "当前求解器尚未支持河段间侧堰分流，已停止计算。",
                        exit_code=EXIT_VALIDATION,
                        details={"structure": structure, "plan": p_ext, "run_dir": str(run_dir), "steps": []},
                    )

    # Stage & execute in an isolated work stage_dir (never src==dst so ras_plan_stager CopyFile2 never hits WinError 32),
    # then sync finalized results back into run_dir cleanly.
    stage_parent = Path(tempfile.mkdtemp(prefix=f"rascli_stage_{stem}_"))
    try:
        exec_dir = stage_parent
        tmp_hdf = exec_dir / f"{stem}.{p_ext}.tmp.hdf"
        final_hdf = exec_dir / f"{stem}.{p_ext}.hdf"

        if mode in ("geom", "steady", "unsteady", "unsteadysed", "quasised"):
            has_mutated = (run_dir / ".ras_cli_backup").is_dir()
            force_regen = bool(has_mutated and (not has_2d) and mode == "unsteady")
            stager = _load_stager()
            stager_info = stager.stage_plan(
                run_dir,
                p_ext,
                exec_dir,
                project_stem=stem,
                rasprocess_exe=DIST_RASPROCESS_EXE if DIST_RASPROCESS_EXE.is_file() else None,
                shorten_hours=shorten_hours,
                force_regen_text=force_regen,
                clear_results=True,
                drop_missing_precip=True,
            )
            tmp_hdf = Path(stager_info["tmp_hdf"])
            if mode in ("unsteady", "unsteadysed"):
                _patch_staged_b_intervals(exec_dir, stem, num, p_meta)
        else:
            _copy_project_tree(run_dir, exec_dir)

        exec_g_file = find_project_file(exec_dir, stem, g_ext)
        output_paths = [final_hdf, tmp_hdf, exec_dir / f"{stem}.wq{num}.hdf"]
        # Compare only candidate outputs, before the engine runs. Staged inputs
        # and old source results must not establish success for this invocation.
        def output_stamp(path):
            if not path.is_file():
                return None
            stat = path.stat()
            return stat.st_mtime_ns, stat.st_size

        before_outputs = {path: output_stamp(path) for path in output_paths}

        if mode in ("geom", "unsteady", "unsteadysed"):
            gp_args = [str(DIST_X64_DIR / "RasGeomPreprocess.exe"), tmp_hdf.name, f"x{num}"]
            # Only a standalone rebuild replaces existing subgrid terrain and spatial n.
            if mode == "geom" and has_2d:
                gp_args.append("--preprocess-2d")
            gp_step = _run_subprocess(gp_args, exec_dir, timeout)
            steps.append(gp_step)
            if gp_step["returncode"] != 0:
                for line in gp_step.get("stdout_tail", []):
                    if line.startswith("INVALID_MANNING_SECTION="):
                        section = int(line.partition("=")[2])
                        raise RasCliError(
                            "INVALID_MANNING_SECTION",
                            f"请检查第 {section} 个断面的曼宁糙率，过水分区的糙率必须大于零。",
                            exit_code=EXIT_VALIDATION, details={"section": section},
                        )
                raise RasCliError(
                    "ENGINE_FAILED",
                    f"RasGeomPreprocess.exe failed (rc={gp_step['returncode']})",
                    exit_code=EXIT_ENGINE, details=gp_step,
                )
            if mode in ("unsteady", "unsteadysed"):
                try:
                    stager.finalize_unsteady_boundaries(stager_info)
                except ValueError as exc:
                    raise RasCliError("INVALID_UNSTEADY_INPUT", str(exc), exit_code=EXIT_VALIDATION) from exc

        if mode == "steady":
            f_ext = (p_meta.get("flow_file") or "f01").lower()
            f_file = find_project_file(exec_dir, stem, f_ext)
            r_file = find_project_file(exec_dir, stem, f"r{num}") or (exec_dir / f"{stem}.r{num}")
            if not r_file.is_file():
                r_cands = sorted(exec_dir.glob(f"{stem}.r*"))
                if r_cands:
                    shutil.copy2(r_cands[0], r_file)
            if exec_g_file and f_file and r_file.is_file():
                sync_steady_r_file(r_file, exec_g_file, f_file)
            exe = DIST_X64_DIR / "RasSteady.exe"
            step = _run_subprocess([str(exe), r_file.name], exec_dir, timeout)
            steps.append(step)
            if step["returncode"] != 0:
                raise RasCliError("ENGINE_FAILED", f"RasSteady.exe failed (rc={step['returncode']})", exit_code=EXIT_ENGINE, details=step)

        elif mode in ("unsteady", "unsteadysed"):
            exe_name = "RasUnsteadySediment.exe" if mode == "unsteadysed" else "RasUnsteady.exe"
            exe = DIST_X64_DIR / exe_name
            step = _run_subprocess([str(exe), tmp_hdf.name, f"x{num}"], exec_dir, timeout)
            steps.append(step)
            if step["returncode"] != 0:
                for line in step.get("stdout_tail", []):
                    if line.startswith("Unsupported 2D geometry."):
                        raise RasCliError("UNSUPPORTED_GEOMETRY", "无法读取该版本的二维网格，请重新生成几何数据。", exit_code=EXIT_VALIDATION)
                    if line.startswith("No supported river, mesh or pipe geometry"):
                        raise RasCliError("MISSING_GEOMETRY", "未找到可计算的河道、网格或管网，请检查几何文件。", exit_code=EXIT_VALIDATION)
                    if line.startswith("This plan requires a restart file."):
                        raise RasCliError("UNSUPPORTED_RESTART", "此方案要求从重启文件恢复初始状态，当前版本暂不支持。", exit_code=EXIT_VALIDATION)
                    if line.startswith("No complete hydraulic time series"):
                        raise RasCliError("INCOMPLETE_RESULTS", "未生成完整的计算结果，请检查网格和边界条件。", exit_code=EXIT_ENGINE)
                    if line.startswith("INVALID_2D_HYDROGRAPH="):
                        step["boundary"] = line.partition("=")[2].strip()
                        raise RasCliError(
                            "INVALID_2D_HYDROGRAPH",
                            "请按时间顺序填写边界过程线，检查流量或水位是否缺失。",
                            exit_code=EXIT_ENGINE,
                            details=step,
                        )
                    if line.startswith("INVALID_2D_GATE_GEOMETRY="):
                        step["area"] = line.partition("=")[2].strip()
                        raise RasCliError(
                            "INVALID_2D_GATE_GEOMETRY",
                            "请检查闸孔中心线、闸门名称和两侧的二维网格。",
                            exit_code=EXIT_ENGINE,
                            details=step,
                        )
                    if line.startswith("UNSTEADY_NONCONVERGENCE_SECONDS="):
                        seconds = float(line.partition("=")[2])
                        step["simulation_seconds"] = seconds
                        raise RasCliError(
                            "ENGINE_SOLUTION_FAILED",
                            f"Hydraulic iterations failed to converge at {seconds:g} s.",
                            exit_code=EXIT_ENGINE,
                            details=step,
                        )
                raise RasCliError("ENGINE_FAILED", f"{exe_name} failed (rc={step['returncode']})", exit_code=EXIT_ENGINE, details=step)

        elif mode == "quasised":
            exe = DIST_X64_DIR / "RasQuasiSediment.exe"
            step = _run_subprocess([str(exe), f"{stem}.{p_ext}"], exec_dir, timeout)
            steps.append(step)
            if step["returncode"] != 0:
                raise RasCliError("ENGINE_FAILED", f"RasQuasiSediment.exe failed (rc={step['returncode']})", exit_code=EXIT_ENGINE, details=step)

        elif mode == "wq":
            exe = DIST_X64_DIR / "RasWaterQuality.exe"
            target_arg = final_hdf.name if final_hdf.is_file() else tmp_hdf.name
            step = _run_subprocess([str(exe), target_arg], exec_dir, timeout)
            steps.append(step)
            if step["returncode"] != 0:
                raise RasCliError("ENGINE_FAILED", f"RasWaterQuality.exe failed (rc={step['returncode']})", exit_code=EXIT_ENGINE, details=step)

        elif mode == "rvsm":
            exe = DIST_X64_DIR / "RasQuasiRVSM.exe"
            step = _run_subprocess([str(exe), f"{stem}.{p_ext}"], exec_dir, timeout)
            steps.append(step)
            if step["returncode"] != 0:
                raise RasCliError("ENGINE_FAILED", f"RasQuasiRVSM.exe failed (rc={step['returncode']})", exit_code=EXIT_ENGINE, details=step)

        candidates = output_paths[2:] if mode == "wq" else [tmp_hdf, final_hdf]
        fresh_outputs = [path for path in candidates if path.is_file() and path.stat().st_size > 0
                         and output_stamp(path) != before_outputs[path]]
        if not fresh_outputs:
            raise RasCliError(
                "ENGINE_OUTPUT_MISSING", f"Engine produced no new nonempty {mode} output",
                exit_code=EXIT_ENGINE, details={"expected_outputs": [str(p) for p in candidates]},
            )
        try:
            bundle, output_validation = _validate_run_outputs(mode, fresh_outputs[0], steps)
            metrics = _summarize_metrics(bundle)
            # Direct HDF extraction deliberately avoids stale plan results. Read
            # this run's BCO separately to preserve the existing response fields.
            exec_bco = find_project_file(exec_dir, stem, f"bco{num}")
            if exec_bco:
                bundle["bco"] = parse_bco(exec_bco)
                metrics = _summarize_metrics(bundle)
        except RasCliError:
            raise
        except Exception as exc:
            raise RasCliError(
                "ENGINE_OUTPUT_INVALID", f"Unable to parse {mode} results: {exc}",
                exit_code=EXIT_ENGINE,
                details={"output": str(fresh_outputs[0]), "cause_type": type(exc).__name__},
            ) from exc

        result_name = fresh_outputs[0].name
        if mode in ("geom", "steady", "unsteady", "unsteadysed", "quasised") and tmp_hdf in fresh_outputs:
            shutil.copy2(tmp_hdf, final_hdf)
            result_name = final_hdf.name

        # Copy output artifacts back from exec_dir to run_dir cleanly
        out_patterns = (
            f"{stem}.{p_ext}.hdf",
            f"{stem}.{p_ext}.tmp.hdf",
            f"{stem}.bco{num}",
            f"{stem}.O{num}",
            f"{stem}.o{num}",
            f"{stem}.IC.O{num}",
            f"{stem}.ic.o{num}",
            f"{stem}.wq{num}.hdf",
            f"{stem}.LOG",
            f"{stem}.log",
        )
        wanted_lower = {p.lower() for p in out_patterns}
        for artifact in exec_dir.iterdir():
            if artifact.is_file() and artifact.name.lower() in wanted_lower:
                shutil.copy2(artifact, run_dir / artifact.name)
    except subprocess.TimeoutExpired as exc:
        # Staging can also launch subprocess.run(); preserve its own command and
        # time limit when it times out before an engine step has been returned.
        step = {"cmd": exc.cmd, "timeout_sec": exc.timeout, "timed_out": True,
                "returncode": None}
        steps.append(step)
        raise RasCliError(
            "ENGINE_TIMEOUT", f"Staging/engine command exceeded {exc.timeout} seconds: {exc.cmd}",
            exit_code=EXIT_ENGINE,
            details={**step, "steps": list(steps), "run_dir": str(run_dir), "mode": mode},
        ) from exc
    except RasCliError as exc:
        if exc.code in ("ENGINE_TIMEOUT", "ENGINE_START_FAILED"):
            steps.append(dict(exc.details))
        exc.details = {**exc.details, "steps": list(steps), "run_dir": str(run_dir), "mode": mode}
        raise
    finally:
        shutil.rmtree(stage_parent, ignore_errors=True)

    total_elapsed = round(time.perf_counter() - t_total, 4)

    bco_file = find_project_file(run_dir, stem, f"bco{num}")
    return {
        "project": str(run_prj),
        "run_dir": str(run_dir),
        "sandboxed": sandbox is not None or auto_sandbox,
        "plan": p_ext,
        "engine_mode": mode,
        "total_elapsed_sec": total_elapsed,
        "result_hdf": str(run_dir / result_name),
        "bco_file": str(bco_file) if bco_file else None,
        "steps": steps,
        "metrics": metrics,
        "warnings": (
            ["当前管网计算只考虑地表进水，未模拟管内水回流至地表。管网满流后的水位和流量需要独立复核。"]
            if mode in ("unsteady", "unsteadysed") and stager_info.get("pipe_networks") else []
        ),
        "validation": {
            "execution": "passed", "outputs": output_validation,
            "numerical": "not_assessed", "parity": "not_assessed",
        },
        "volume_conservation": (bundle or {}).get("volume_conservation"),
        "bco": (bundle or {}).get("bco"),
    }


def _apply_mutations_in_sandbox(sandbox_prj: Path, mutations: list[dict[str, Any]], plan: str | None) -> list[dict[str, Any]]:
    applied: list[dict[str, Any]] = []
    for m in mutations:
        op = str(m.get("op", "")).strip().lower()
        if op == "manning":
            applied.append(
                mutate_manning(
                    sandbox_prj,
                    plan=m.get("plan") or plan,
                    geom=m.get("geom"),
                    zone=m.get("zone", "all"),
                    set_val=m.get("set"),
                    scale=m.get("scale"),
                    river=m.get("river"),
                    reach=m.get("reach"),
                    rs_min=m.get("rs_min"),
                    rs_max=m.get("rs_max"),
                    dry_run=False,
                )
            )
        elif op in ("channel-dredge", "channel_dredge"):
            applied.append(
                mutate_channel_dredge(
                    sandbox_prj,
                    plan=m.get("plan") or plan,
                    geom=m.get("geom"),
                    invert_delta=float(m.get("invert_delta", 0.0)),
                    width_scale=float(m.get("width_scale", 1.0)),
                    river=m.get("river"),
                    reach=m.get("reach"),
                    rs_min=m.get("rs_min"),
                    rs_max=m.get("rs_max"),
                    dry_run=False,
                )
            )
        elif op == "flow":
            applied.append(
                mutate_flow(
                    sandbox_prj,
                    plan=m.get("plan") or plan,
                    flow_file=m.get("flow_file"),
                    flows_csv=m.get("flows"),
                    scale=m.get("scale"),
                    from_file=m.get("from_file"),
                    river=m.get("river"),
                    reach=m.get("reach"),
                    rs=m.get("rs"),
                    dry_run=False,
                )
            )
        elif op == "plan":
            applied.append(
                mutate_plan(
                    sandbox_prj,
                    plan=m.get("plan") or plan,
                    clone_to=m.get("clone_to"),
                    title=m.get("title"),
                    comp_interval=m.get("comp_interval"),
                    output_interval=m.get("output_interval"),
                    sim_date=m.get("sim_date"),
                    dry_run=False,
                )
            )
        else:
            raise RasCliError("UNKNOWN_MUTATION_OP", f"Unknown batch mutation op: {op}", exit_code=EXIT_VALIDATION)
    return applied


def _run_batch_item(idx: int, item: dict[str, Any], defaults: dict[str, Any]) -> dict[str, Any]:
    name = str(item.get("name") or f"scenario_{idx+1}")
    src_prj = Path(item.get("prj") or item.get("project") or defaults.get("base_project") or "")
    if not src_prj.exists():
        return {"name": name, "ok": False, "error": f"Project not found: {src_prj}"}

    plan = item.get("plan") or defaults.get("plan")
    engine = item.get("engine") or defaults.get("engine") or "auto"
    shorten = item.get("shorten_hours", defaults.get("shorten_hours"))
    timeout = int(item.get("timeout", defaults.get("timeout", 300)))

    work_root = defaults.get("work_dir")
    if item.get("sandbox"):
        sb_dir = Path(item["sandbox"])
    elif work_root:
        sb_dir = Path(work_root) / name
    else:
        sb_dir = Path(tempfile.mkdtemp(prefix=f"rascli_batch_{name}_"))

    src_dir = src_prj.parent if src_prj.is_file() else src_prj
    _copy_project_tree(src_dir, sb_dir)
    sb_prj = _resolve_target_prj(sb_dir / src_prj.name if src_prj.is_file() else sb_dir)

    mutations = item.get("mutations") or []
    mut_summary = format_mutation_summary(mutations)
    try:
        if mutations:
            _apply_mutations_in_sandbox(sb_prj, mutations, plan)
            val = validate_project_deck(sb_prj, plan=plan)
            if not val["valid"]:
                return {
                    "name": name,
                    "ok": False,
                    "error": "Validation failed",
                    "validation": val,
                    "mutations_applied": len(mutations),
                    "mutation_summary": mut_summary,
                }
        res = run_plan(
            sb_prj,
            plan=plan,
            engine=engine,
            sandbox=None,  # Already in dedicated sandbox dir
            shorten_hours=shorten,
            timeout=timeout,
        )
        return {
            "name": name,
            "ok": True,
            "run_dir": res["run_dir"],
            "plan": res["plan"],
            "engine_mode": res["engine_mode"],
            "elapsed_sec": res["total_elapsed_sec"],
            "result_hdf": res["result_hdf"],
            "metrics": res["metrics"],
            "mutations_applied": len(mutations),
            "mutation_summary": mut_summary,
        }
    except Exception as exc:
        return {
            "name": name,
            "ok": False,
            "error": str(exc),
            "mutations_applied": len(mutations),
            "mutation_summary": mut_summary,
        }


def _run_batch_item_subprocess(idx: int, item: dict[str, Any], defaults: dict[str, Any]) -> dict[str, Any]:
    """Execute one batch scenario in an isolated Python child process so HDF5 C state is never shared across threads."""
    name = str(item.get("name") or f"scenario_{idx+1}")
    tmp_dir = Path(tempfile.mkdtemp(prefix=f"rascli_bitem_{name}_"))
    spec_file = tmp_dir / "item.json"
    spec_file.write_text(json.dumps({"idx": idx, "item": item, "defaults": defaults}), encoding="utf-8")
    env = os.environ.copy()
    pkg_parent = str(Path(__file__).resolve().parents[1])
    prev_pp = env.get("PYTHONPATH", "")
    env["PYTHONPATH"] = f"{pkg_parent};{prev_pp}" if prev_pp else pkg_parent
    try:
        proc = subprocess.run(
            [sys.executable, "-m", "ras_cli.run_cmd", str(spec_file)],
            env=env,
            capture_output=True,
            text=True,
            timeout=int(item.get("timeout", defaults.get("timeout", 300))) + 30,
        )
        if proc.stdout.strip():
            return json.loads(proc.stdout)
        return {"name": name, "ok": False, "error": f"Worker exited rc={proc.returncode}: {proc.stderr.strip()}"}
    except Exception as exc:
        return {"name": name, "ok": False, "error": str(exc)}
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


def batch_run(
    spec_path: Path | str,
    *,
    workers: int = 3,
    report_html: Path | str | None = None,
    report_csv: Path | str | None = None,
) -> dict[str, Any]:
    """Execute parallel HEC-RAS parameter sweeps / plans from a JSON specification."""
    sp = Path(spec_path)
    if not sp.is_file():
        raise RasCliError("SPEC_NOT_FOUND", f"Batch spec JSON not found: {sp}", exit_code=EXIT_NOT_FOUND)
    spec = json.loads(sp.read_text(encoding="utf-8"))
    if isinstance(spec, list):
        scenarios = spec
        defaults: dict[str, Any] = {}
        spec_report_html = None
        spec_report_csv = None
    else:
        scenarios = spec.get("scenarios") or spec.get("runs") or []
        defaults = {
            "base_project": spec.get("base_project") or spec.get("project"),
            "plan": spec.get("plan"),
            "engine": spec.get("engine", "auto"),
            "work_dir": spec.get("work_dir"),
            "shorten_hours": spec.get("shorten_hours"),
            "timeout": spec.get("timeout", 300),
        }
        workers = int(spec.get("workers", workers))
        spec_report_html = spec.get("report_html")
        spec_report_csv = spec.get("report_csv")

    if not scenarios:
        raise RasCliError("EMPTY_BATCH", "Batch spec contains no scenarios.", exit_code=EXIT_VALIDATION)

    eff_report_html = report_html if report_html is not None else spec_report_html
    eff_report_csv = report_csv if report_csv is not None else spec_report_csv

    t0 = time.perf_counter()
    results_by_idx: dict[int, dict[str, Any]] = {}
    max_w = max(1, min(workers, len(scenarios)))
    if max_w == 1:
        for i, sc in enumerate(scenarios):
            results_by_idx[i] = _run_batch_item(i, sc, defaults)
    else:
        with ThreadPoolExecutor(max_workers=max_w) as pool:
            futs = {pool.submit(_run_batch_item_subprocess, i, sc, defaults): i for i, sc in enumerate(scenarios)}
            for fut in as_completed(futs):
                idx = futs[fut]
                results_by_idx[idx] = fut.result()

    ordered = [results_by_idx[i] for i in range(len(scenarios))]
    for sc, r in zip(scenarios, ordered):
        if "mutation_summary" not in r:
            r["mutation_summary"] = format_mutation_summary(sc.get("mutations"))

    base_metrics = next((r["metrics"] for r in ordered if r.get("ok") and r.get("metrics")), {})
    base_wse_max = base_metrics.get("wse_max") if base_metrics.get("wse_max") is not None else base_metrics.get("wse_2d_max")
    base_up = base_metrics.get("upstream_wse_prof1") if base_metrics.get("upstream_wse_prof1") is not None else base_metrics.get("upstream_peak_wse")

    sensitivity: list[dict[str, Any]] = []
    for r in ordered:
        m = r.get("metrics") or {}
        wmax = m.get("wse_max") if m.get("wse_max") is not None else m.get("wse_2d_max")
        up = m.get("upstream_wse_prof1") if m.get("upstream_wse_prof1") is not None else m.get("upstream_peak_wse")
        sensitivity.append(
            {
                "name": r["name"],
                "ok": r["ok"],
                "mutation_summary": r.get("mutation_summary") or "baseline",
                "wse_max": wmax,
                "delta_wse_max": (round(wmax - base_wse_max, 5) if (wmax is not None and base_wse_max is not None) else None),
                "upstream_wse": up,
                "delta_upstream_wse": (round(up - base_up, 5) if (up is not None and base_up is not None) else None),
                "max_depth_2d": m.get("max_depth_2d"),
                "flow_max": m.get("flow_max"),
                "mass_balance_error_pct": m.get("mass_balance_error_pct"),
                "elapsed_sec": r.get("elapsed_sec"),
            }
        )

    result_obj: dict[str, Any] = {
        "spec_path": str(sp),
        "workers": max_w,
        "scenario_count": len(ordered),
        "wall_elapsed_sec": round(time.perf_counter() - t0, 4),
        "scenarios": ordered,
        "sensitivity": sensitivity,
    }

    reports: dict[str, Any] = {}
    if eff_report_html:
        reports["html"] = export_batch_report_html(result_obj, eff_report_html)
    if eff_report_csv:
        reports["csv"] = export_batch_report_csv(result_obj, eff_report_csv)
    if reports:
        result_obj["reports"] = reports

    failed = [r for r in ordered if not r.get("ok")]
    if failed:
        err_details: dict[str, Any] = {"scenarios": ordered, "sensitivity": sensitivity}
        if reports:
            err_details["reports"] = reports
        raise RasCliError(
            "BATCH_PARTIAL_FAILURE",
            f"{len(failed)}/{len(ordered)} batch scenarios failed.",
            exit_code=EXIT_ENGINE,
            details=err_details,
        )

    return result_obj


if __name__ == "__main__":
    if len(sys.argv) == 2 and Path(sys.argv[1]).is_file():
        payload = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
        res = _run_batch_item(int(payload["idx"]), payload["item"], payload["defaults"])
        sys.stdout.write(json.dumps(res, default=str))
        sys.stdout.flush()
