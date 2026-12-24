"""High-throughput parallel batch runner (`ras-cli batch run`) for heterogeneous HEC-RAS & SIAM jobs."""

from __future__ import annotations

import csv
import json
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from concurrent.futures import Future, ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, TextIO

from . import SCHEMA_VERSION
from .envelope import EXIT_NOT_FOUND, EXIT_VALIDATION, RasCliError, sanitize_json
from .mutate_cmd import validate_project_deck
from .run_cmd import (
    _apply_mutations_in_sandbox,
    _copy_project_tree,
    _resolve_target_prj,
    run_plan,
)
from .siam_cmd import siam_compare, siam_run

VALID_JOB_KINDS = ("siam", "siam-compare", "plan")
DEFAULT_TIMEOUT_SEC = 120

BATCH_CSV_COLUMNS = [
    "job_index",
    "job_id",
    "kind",
    "ok",
    "status",
    "elapsed_sec",
    "timeout_sec",
    "error_code",
    "error",
    "summary",
    "out_json",
    "out_csv",
    "staging_dir",
]


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _safe_slug(text: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9._-]+", "_", text.strip())
    return cleaned.strip("._-") or "job"


def _normalize_kind(raw_kind: Any) -> str:
    s = str(raw_kind or "").strip().lower().replace("_", "-")
    if s in ("siam", "siam-run"):
        return "siam"
    if s in ("siam-compare", "siam-cmp"):
        return "siam-compare"
    if s in ("plan", "ras-plan", "hec-ras"):
        return "plan"
    return s


def _resolve_input_path(raw: Any, manifest_dir: Path) -> Path:
    if raw is None or str(raw).strip() == "":
        raise RasCliError("INVALID_JOB_SPEC", "Missing required input path in batch job.", exit_code=EXIT_VALIDATION)
    p = Path(str(raw))
    if p.is_absolute() or p.exists():
        return p
    cand = manifest_dir / p
    if cand.exists():
        return cand
    return cand


def _resolve_output_path(raw: Any, manifest_dir: Path) -> Path | None:
    if raw is None or str(raw).strip() == "":
        return None
    p = Path(str(raw))
    if p.is_absolute():
        return p
    return (manifest_dir / p).resolve()


class _NdjsonEmitter:
    """Thread-safe deterministic NDJSON event writer (`job_start`, `job_done`, `batch_summary`)."""

    def __init__(self, stream: TextIO | None) -> None:
        self._stream = stream
        self._lock = threading.Lock()
        self._seq = 0
        self.events: list[dict[str, Any]] = []

    def emit(self, event_name: str, payload: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            self._seq += 1
            record = sanitize_json(
                {
                    "event": event_name,
                    "seq": self._seq,
                    "ts": _utc_now_iso(),
                    **payload,
                }
            )
            self.events.append(record)
            if self._stream is not None:
                line = json.dumps(record, separators=(",", ":"), ensure_ascii=False, allow_nan=False)
                self._stream.write(line + "\n")
                self._stream.flush()
            return record


def _summarize_job_metrics(kind: str, result: dict[str, Any]) -> tuple[dict[str, Any], str]:
    """Extract concise scalar metrics and a one-line summary for JSON/CSV/NDJSON reporting."""
    if kind == "siam":
        ns = result.get("network_summary") or {}
        agg = result.get("aggradation_degradation_summary") or {}
        metrics = {
            "scenario_name": result.get("scenario_name"),
            "n_reaches": result.get("n_reaches"),
            "total_local_supply_tpy": ns.get("total_local_supply_tpy"),
            "total_delivery_out_tpy": ns.get("total_delivery_out_tpy"),
            "net_local_balance_tpy": agg.get("net_local_balance_tpy"),
            "aggrading_count": agg.get("aggrading_count"),
            "degrading_count": agg.get("degrading_count"),
            "equilibrium_count": agg.get("equilibrium_count"),
        }
        summary = (
            f"reaches={metrics['n_reaches']} "
            f"agg={metrics['aggrading_count']} deg={metrics['degrading_count']} eq={metrics['equilibrium_count']}"
        )
        return metrics, summary

    if kind == "siam-compare":
        nd = result.get("network_delta") or {}
        metrics = {
            "baseline_scenario": result.get("baseline_scenario"),
            "proposed_scenario": result.get("proposed_scenario"),
            "n_reaches": result.get("n_reaches"),
            "status_changed_count": result.get("status_changed_count"),
            "delta_delivery_out_tpy": nd.get("delta_total_delivery_out_tpy", nd.get("delta_delivery_out_tpy")),
            "delta_local_balance_tpy": nd.get("delta_total_local_balance_tpy", nd.get("delta_local_balance_tpy")),
        }
        summary = (
            f"reaches={metrics['n_reaches']} status_changed={metrics['status_changed_count']}"
        )
        return metrics, summary

    if kind == "plan":
        m = result.get("metrics") or {}
        metrics = {
            "plan": result.get("plan"),
            "engine_mode": result.get("engine_mode"),
            "wse_max": m.get("wse_max") if m.get("wse_max") is not None else m.get("wse_2d_max"),
            "flow_max": m.get("flow_max"),
            "mass_balance_error_pct": m.get("mass_balance_error_pct"),
            "result_hdf": result.get("result_hdf"),
        }
        parts = [f"plan={metrics['plan']}", f"mode={metrics['engine_mode']}"]
        if metrics["wse_max"] is not None:
            parts.append(f"wse_max={metrics['wse_max']}")
        return metrics, " ".join(parts)

    return {}, ""


def _prepare_isolated_plan_staging(
    src_prj: Path,
    *,
    job_index: int,
    job_id: str,
    explicit_sandbox: Path | None,
    work_dir: Path | None,
) -> tuple[Path, Path]:
    """Create a unique per-job staging copy so parallel `plan` jobs never clobber each other or source files."""
    resolved_prj = _resolve_target_prj(src_prj)
    src_dir = resolved_prj.parent.resolve()
    slug = _safe_slug(job_id)

    if explicit_sandbox is not None:
        staging_dir = explicit_sandbox.resolve()
        if staging_dir == src_dir or src_dir in staging_dir.parents:
            raise RasCliError(
                "INVALID_SANDBOX",
                "Per-job staging sandbox must not be the source project directory or its descendant.",
                exit_code=EXIT_VALIDATION,
                details={"source_dir": str(src_dir), "staging_dir": str(staging_dir)},
            )
    elif work_dir is not None:
        unique = f"{job_index:04d}_{slug}_{uuid.uuid4().hex[:6]}"
        staging_dir = (work_dir / unique).resolve()
    else:
        staging_dir = Path(tempfile.mkdtemp(prefix=f"rascli_batch_{job_index:04d}_{slug}_")).resolve()

    _copy_project_tree(src_dir, staging_dir)
    staged_prj = _resolve_target_prj(staging_dir)
    return staging_dir, staged_prj


def _execute_single_job(
    job_index: int,
    job: dict[str, Any],
    *,
    manifest_dir: Path,
    default_timeout: int,
    work_dir: Path | None,
    worker_limit: int,
    emitter: _NdjsonEmitter,
    cancel_event: threading.Event,
    fail_fast: bool,
) -> dict[str, Any]:
    job_id = str(job.get("id") or job.get("name") or f"job_{job_index + 1}")
    raw_kind = job.get("kind")
    kind = _normalize_kind(raw_kind)

    raw_timeout = job.get("timeout", default_timeout)
    try:
        job_timeout = int(raw_timeout)
    except (TypeError, ValueError):
        job_timeout = default_timeout

    if fail_fast and cancel_event.is_set():
        rec = {
            "job_index": job_index,
            "job_id": job_id,
            "kind": kind or str(raw_kind or ""),
            "ok": False,
            "status": "skipped",
            "timed_out": False,
            "elapsed_sec": 0.0,
            "timeout_sec": job_timeout,
            "error_code": "BATCH_FAIL_FAST_SKIPPED",
            "error": "Skipped due to --fail-fast after earlier job failure.",
            "metrics": {},
            "summary": "skipped (fail-fast)",
            "out_json": None,
            "out_csv": None,
            "staging_dir": None,
            "result": None,
        }
        emitter.emit(
            "job_done",
            {
                "job_index": job_index,
                "job_id": job_id,
                "kind": rec["kind"],
                "ok": False,
                "status": "skipped",
                "elapsed_sec": 0.0,
                "error_code": rec["error_code"],
                "error": rec["error"],
                "metrics": {},
            },
        )
        return rec

    emitter.emit(
        "job_start",
        {
            "job_index": job_index,
            "job_id": job_id,
            "kind": kind or str(raw_kind or ""),
            "worker_limit": worker_limit,
            "timeout_sec": job_timeout,
        },
    )

    t0 = time.perf_counter()
    staging_dir: Path | None = None
    out_json_path: Path | None = None
    out_csv_path: Path | None = None

    try:
        if job_timeout <= 0:
            raise RasCliError(
                "INVALID_TIMEOUT",
                f"Job timeout must be > 0 (got {job_timeout})",
                exit_code=EXIT_VALIDATION,
                details={"timeout": job_timeout},
            )
        if kind not in VALID_JOB_KINDS:
            raise RasCliError(
                "INVALID_JOB_KIND",
                f"Unsupported batch job kind {raw_kind!r}; expected one of {list(VALID_JOB_KINDS)}.",
                exit_code=EXIT_VALIDATION,
                details={"kind": raw_kind, "valid_kinds": list(VALID_JOB_KINDS)},
            )

        if kind == "siam":
            net_path = _resolve_input_path(
                job.get("network") or job.get("input") or job.get("file"),
                manifest_dir,
            )
            out_json_path = _resolve_output_path(job.get("out_json"), manifest_dir)
            out_csv_path = _resolve_output_path(job.get("out_csv"), manifest_dir)
            result = siam_run(
                net_path,
                out_json=out_json_path,
                out_csv=out_csv_path,
                timeout=job_timeout,
                exe_path=job.get("exe_path"),
            )

        elif kind == "siam-compare":
            base_path = _resolve_input_path(job.get("baseline"), manifest_dir)
            prop_path = _resolve_input_path(job.get("proposed"), manifest_dir)
            out_json_path = _resolve_output_path(job.get("out_json"), manifest_dir)
            out_csv_path = _resolve_output_path(job.get("out_csv"), manifest_dir)
            result = siam_compare(
                base_path,
                prop_path,
                out_json=out_json_path,
                out_csv=out_csv_path,
                timeout=job_timeout,
                exe_path=job.get("exe_path"),
            )

        else:  # kind == "plan"
            prj_path = _resolve_input_path(job.get("prj") or job.get("project"), manifest_dir)
            explicit_sb = _resolve_output_path(job.get("sandbox"), manifest_dir)
            staging_dir, staged_prj = _prepare_isolated_plan_staging(
                prj_path,
                job_index=job_index,
                job_id=job_id,
                explicit_sandbox=explicit_sb,
                work_dir=work_dir,
            )
            plan = job.get("plan")
            engine = str(job.get("engine") or "auto")
            shorten_hours = job.get("shorten_hours")
            mutations = job.get("mutations") or []
            if mutations:
                _apply_mutations_in_sandbox(staged_prj, mutations, plan)
                val = validate_project_deck(staged_prj, plan=plan)
                if not val.get("valid"):
                    raise RasCliError(
                        "VALIDATION_FAILED",
                        "Structural deck validation failed after job mutations.",
                        exit_code=EXIT_VALIDATION,
                        details=val,
                    )
            result = run_plan(
                staged_prj,
                plan=plan,
                engine=engine,
                sandbox=None,  # Already isolated in dedicated per-job staging copy
                shorten_hours=shorten_hours,
                timeout=job_timeout,
            )

        elapsed = round(time.perf_counter() - t0, 4)
        metrics, summary = _summarize_job_metrics(kind, result)
        rec = {
            "job_index": job_index,
            "job_id": job_id,
            "kind": kind,
            "ok": True,
            "status": "ok",
            "timed_out": False,
            "elapsed_sec": elapsed,
            "timeout_sec": job_timeout,
            "error_code": None,
            "error": None,
            "metrics": metrics,
            "summary": summary,
            "out_json": str(out_json_path) if out_json_path else None,
            "out_csv": str(out_csv_path) if out_csv_path else None,
            "staging_dir": str(staging_dir) if staging_dir else None,
            "result": result,
        }
        emitter.emit(
            "job_done",
            {
                "job_index": job_index,
                "job_id": job_id,
                "kind": kind,
                "ok": True,
                "status": "ok",
                "elapsed_sec": elapsed,
                "error_code": None,
                "error": None,
                "metrics": metrics,
            },
        )
        return rec

    except RasCliError as exc:
        elapsed = round(time.perf_counter() - t0, 4)
        is_timeout = "TIMEOUT" in (exc.code or "").upper() or bool((exc.details or {}).get("timed_out"))
        status = "timeout" if is_timeout else "error"
        if fail_fast:
            cancel_event.set()
        rec = {
            "job_index": job_index,
            "job_id": job_id,
            "kind": kind or str(raw_kind or ""),
            "ok": False,
            "status": status,
            "timed_out": is_timeout,
            "elapsed_sec": elapsed,
            "timeout_sec": job_timeout,
            "error_code": exc.code,
            "error": exc.message,
            "error_details": exc.details,
            "metrics": {},
            "summary": f"{status}: {exc.code}",
            "out_json": str(out_json_path) if out_json_path else None,
            "out_csv": str(out_csv_path) if out_csv_path else None,
            "staging_dir": str(staging_dir) if staging_dir else None,
            "result": None,
        }
        emitter.emit(
            "job_done",
            {
                "job_index": job_index,
                "job_id": job_id,
                "kind": rec["kind"],
                "ok": False,
                "status": status,
                "elapsed_sec": elapsed,
                "error_code": exc.code,
                "error": exc.message,
                "metrics": {},
            },
        )
        return rec

    except (subprocess.TimeoutExpired, TimeoutError) as exc:
        elapsed = round(time.perf_counter() - t0, 4)
        if fail_fast:
            cancel_event.set()
        msg = f"Job {job_id!r} exceeded timeout of {job_timeout}s: {exc}"
        rec = {
            "job_index": job_index,
            "job_id": job_id,
            "kind": kind or str(raw_kind or ""),
            "ok": False,
            "status": "timeout",
            "timed_out": True,
            "elapsed_sec": elapsed,
            "timeout_sec": job_timeout,
            "error_code": "JOB_TIMEOUT",
            "error": msg,
            "metrics": {},
            "summary": "timeout: JOB_TIMEOUT",
            "out_json": str(out_json_path) if out_json_path else None,
            "out_csv": str(out_csv_path) if out_csv_path else None,
            "staging_dir": str(staging_dir) if staging_dir else None,
            "result": None,
        }
        emitter.emit(
            "job_done",
            {
                "job_index": job_index,
                "job_id": job_id,
                "kind": rec["kind"],
                "ok": False,
                "status": "timeout",
                "elapsed_sec": elapsed,
                "error_code": "JOB_TIMEOUT",
                "error": msg,
                "metrics": {},
            },
        )
        return rec

    except Exception as exc:
        elapsed = round(time.perf_counter() - t0, 4)
        if fail_fast:
            cancel_event.set()
        err_code = f"JOB_{type(exc).__name__.upper()}"
        rec = {
            "job_index": job_index,
            "job_id": job_id,
            "kind": kind or str(raw_kind or ""),
            "ok": False,
            "status": "error",
            "timed_out": False,
            "elapsed_sec": elapsed,
            "timeout_sec": job_timeout,
            "error_code": err_code,
            "error": str(exc),
            "metrics": {},
            "summary": f"error: {err_code}",
            "out_json": str(out_json_path) if out_json_path else None,
            "out_csv": str(out_csv_path) if out_csv_path else None,
            "staging_dir": str(staging_dir) if staging_dir else None,
            "result": None,
        }
        emitter.emit(
            "job_done",
            {
                "job_index": job_index,
                "job_id": job_id,
                "kind": rec["kind"],
                "ok": False,
                "status": "error",
                "elapsed_sec": elapsed,
                "error_code": err_code,
                "error": str(exc),
                "metrics": {},
            },
        )
        return rec


def _write_batch_csv(jobs: list[dict[str, Any]], out_csv: Path) -> Path:
    out_csv.parent.mkdir(parents=True, exist_ok=True)
    with out_csv.open("w", encoding="utf-8", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=BATCH_CSV_COLUMNS)
        writer.writeheader()
        for rec in jobs:
            writer.writerow(
                {
                    "job_index": rec.get("job_index"),
                    "job_id": rec.get("job_id"),
                    "kind": rec.get("kind"),
                    "ok": rec.get("ok"),
                    "status": rec.get("status"),
                    "elapsed_sec": rec.get("elapsed_sec"),
                    "timeout_sec": rec.get("timeout_sec"),
                    "error_code": rec.get("error_code") or "",
                    "error": rec.get("error") or "",
                    "summary": rec.get("summary") or "",
                    "out_json": rec.get("out_json") or "",
                    "out_csv": rec.get("out_csv") or "",
                    "staging_dir": rec.get("staging_dir") or "",
                }
            )
    return out_csv


def _write_batch_json(payload: dict[str, Any], out_json: Path) -> Path:
    out_json.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(sanitize_json(payload), indent=2, ensure_ascii=False, allow_nan=False)
    out_json.write_text(text + "\n", encoding="utf-8")
    return out_json


def run_batch_manifest(
    manifest_path: Path | str,
    *,
    workers: int | None = None,
    timeout: int | None = None,
    ndjson: bool = False,
    ndjson_stream: TextIO | None = None,
    out_json: Path | str | None = None,
    out_csv: Path | str | None = None,
    fail_fast: bool = False,
) -> dict[str, Any]:
    """Execute a heterogeneous batch manifest in parallel using ThreadPoolExecutor."""
    mp = Path(manifest_path)
    if not mp.is_file():
        raise RasCliError(
            "MANIFEST_NOT_FOUND",
            f"Batch manifest JSON not found: {mp}",
            exit_code=EXIT_NOT_FOUND,
            details={"manifest": str(mp)},
        )

    try:
        raw_manifest = json.loads(mp.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise RasCliError(
            "INVALID_MANIFEST_JSON",
            f"Failed to parse batch manifest JSON: {exc}",
            exit_code=EXIT_VALIDATION,
            details={"manifest": str(mp)},
        ) from exc

    manifest_dir = mp.resolve().parent
    batch_name = mp.stem
    manifest_workers: int | None = None
    manifest_timeout: int | None = None
    manifest_fail_fast = False
    work_dir: Path | None = None

    if isinstance(raw_manifest, list):
        jobs = raw_manifest
    elif isinstance(raw_manifest, dict):
        batch_name = str(raw_manifest.get("name") or mp.stem)
        jobs = raw_manifest.get("jobs")
        if jobs is None:
            jobs = raw_manifest.get("tasks")
        if raw_manifest.get("workers") is not None:
            manifest_workers = int(raw_manifest["workers"])
        if raw_manifest.get("timeout") is not None:
            manifest_timeout = int(raw_manifest["timeout"])
        manifest_fail_fast = bool(raw_manifest.get("fail_fast", False))
        if raw_manifest.get("work_dir"):
            wd = Path(str(raw_manifest["work_dir"]))
            work_dir = wd if wd.is_absolute() else (manifest_dir / wd).resolve()
    else:
        raise RasCliError(
            "INVALID_MANIFEST",
            "Batch manifest must be a JSON object with a 'jobs' list or a JSON list of job objects.",
            exit_code=EXIT_VALIDATION,
        )

    if not isinstance(jobs, list) or len(jobs) == 0:
        raise RasCliError(
            "EMPTY_BATCH_MANIFEST",
            "Batch manifest contains no jobs to execute.",
            exit_code=EXIT_VALIDATION,
            details={"manifest": str(mp)},
        )

    for idx, item in enumerate(jobs):
        if not isinstance(item, dict):
            raise RasCliError(
                "INVALID_JOB_SPEC",
                f"Batch job at index {idx} must be a JSON object.",
                exit_code=EXIT_VALIDATION,
                details={"job_index": idx},
            )

    default_workers = max(1, min(4, os.cpu_count() or 1))
    eff_workers = workers if workers is not None else (manifest_workers if manifest_workers is not None else default_workers)
    if eff_workers <= 0:
        raise RasCliError(
            "INVALID_WORKERS",
            f"--workers must be >= 1 (got {eff_workers})",
            exit_code=EXIT_VALIDATION,
            details={"workers": eff_workers},
        )
    max_w = max(1, min(eff_workers, len(jobs)))

    eff_timeout = timeout if timeout is not None else (manifest_timeout if manifest_timeout is not None else DEFAULT_TIMEOUT_SEC)
    if eff_timeout <= 0:
        raise RasCliError(
            "INVALID_TIMEOUT",
            f"--timeout must be > 0 (got {eff_timeout})",
            exit_code=EXIT_VALIDATION,
            details={"timeout": eff_timeout},
        )

    eff_fail_fast = bool(fail_fast or manifest_fail_fast)
    stream = ndjson_stream if ndjson_stream is not None else (sys.stdout if ndjson else None)
    emitter = _NdjsonEmitter(stream)
    cancel_event = threading.Event()

    results_by_idx: dict[int, dict[str, Any]] = {}
    t_wall0 = time.perf_counter()

    with ThreadPoolExecutor(max_workers=max_w) as pool:
        future_to_idx: dict[Future[dict[str, Any]], int] = {}
        for idx, job in enumerate(jobs):
            fut = pool.submit(
                _execute_single_job,
                idx,
                job,
                manifest_dir=manifest_dir,
                default_timeout=eff_timeout,
                work_dir=work_dir,
                worker_limit=max_w,
                emitter=emitter,
                cancel_event=cancel_event,
                fail_fast=eff_fail_fast,
            )
            future_to_idx[fut] = idx

        for fut in as_completed(future_to_idx):
            idx = future_to_idx[fut]
            if fut.cancelled():
                continue
            rec = fut.result()
            results_by_idx[idx] = rec
            if eff_fail_fast and not rec.get("ok"):
                cancel_event.set()
                for pending_fut in future_to_idx:
                    if not pending_fut.done():
                        pending_fut.cancel()

    # Fill deterministic skipped records for any future cancelled before starting
    for idx, job in enumerate(jobs):
        if idx not in results_by_idx:
            job_id = str(job.get("id") or job.get("name") or f"job_{idx + 1}")
            kind = _normalize_kind(job.get("kind")) or str(job.get("kind") or "")
            raw_to = job.get("timeout", eff_timeout)
            try:
                j_to = int(raw_to)
            except (TypeError, ValueError):
                j_to = eff_timeout
            rec = {
                "job_index": idx,
                "job_id": job_id,
                "kind": kind,
                "ok": False,
                "status": "skipped",
                "timed_out": False,
                "elapsed_sec": 0.0,
                "timeout_sec": j_to,
                "error_code": "BATCH_FAIL_FAST_SKIPPED",
                "error": "Skipped due to --fail-fast after earlier job failure.",
                "metrics": {},
                "summary": "skipped (fail-fast)",
                "out_json": None,
                "out_csv": None,
                "staging_dir": None,
                "result": None,
            }
            results_by_idx[idx] = rec
            emitter.emit(
                "job_done",
                {
                    "job_index": idx,
                    "job_id": job_id,
                    "kind": kind,
                    "ok": False,
                    "status": "skipped",
                    "elapsed_sec": 0.0,
                    "error_code": rec["error_code"],
                    "error": rec["error"],
                    "metrics": {},
                },
            )

    wall_elapsed = round(max(time.perf_counter() - t_wall0, 1e-6), 4)
    ordered = [results_by_idx[i] for i in range(len(jobs))]

    passed_jobs = sum(1 for r in ordered if r["status"] == "ok")
    timed_out_jobs = sum(1 for r in ordered if r["status"] == "timeout")
    skipped_jobs = sum(1 for r in ordered if r["status"] == "skipped")
    failed_jobs = sum(1 for r in ordered if r["status"] in ("error", "timeout"))
    completed_jobs = len(ordered) - skipped_jobs
    sum_job_elapsed = round(sum(float(r.get("elapsed_sec") or 0.0) for r in ordered), 4)
    effective_speedup = round(sum_job_elapsed / wall_elapsed, 4) if wall_elapsed > 0 else 1.0
    all_ok = (failed_jobs == 0 and skipped_jobs == 0)

    out_json_resolved = Path(out_json).resolve() if out_json is not None else None
    out_csv_resolved = Path(out_csv).resolve() if out_csv is not None else None

    summary_event_payload = {
        "manifest": str(mp.resolve()),
        "batch_name": batch_name,
        "workers": max_w,
        "timeout_sec": eff_timeout,
        "fail_fast": eff_fail_fast,
        "fail_fast_triggered": bool(eff_fail_fast and cancel_event.is_set()),
        "total_jobs": len(ordered),
        "completed_jobs": completed_jobs,
        "passed_jobs": passed_jobs,
        "failed_jobs": failed_jobs,
        "timed_out_jobs": timed_out_jobs,
        "skipped_jobs": skipped_jobs,
        "wall_elapsed_sec": wall_elapsed,
        "sum_job_elapsed_sec": sum_job_elapsed,
        "effective_speedup": effective_speedup,
        "ok": all_ok,
    }
    emitter.emit("batch_summary", summary_event_payload)

    report: dict[str, Any] = sanitize_json(
        {
            "schema_version": SCHEMA_VERSION,
            "manifest": str(mp.resolve()),
            "batch_name": batch_name,
            "ok": all_ok,
            "workers": max_w,
            "timeout_sec": eff_timeout,
            "fail_fast": eff_fail_fast,
            "fail_fast_triggered": bool(eff_fail_fast and cancel_event.is_set()),
            "total_jobs": len(ordered),
            "completed_jobs": completed_jobs,
            "passed_jobs": passed_jobs,
            "failed_jobs": failed_jobs,
            "timed_out_jobs": timed_out_jobs,
            "skipped_jobs": skipped_jobs,
            "wall_elapsed_sec": wall_elapsed,
            "sum_job_elapsed_sec": sum_job_elapsed,
            "effective_speedup": effective_speedup,
            "out_json": str(out_json_resolved) if out_json_resolved else None,
            "out_csv": str(out_csv_resolved) if out_csv_resolved else None,
            "jobs": ordered,
        }
    )

    if out_csv_resolved is not None:
        _write_batch_csv(ordered, out_csv_resolved)
    if out_json_resolved is not None:
        _write_batch_json(report, out_json_resolved)

    return report


def format_batch_human(report: dict[str, Any]) -> str:
    """Format a concise human-readable summary of a `ras-cli batch run` execution."""
    lines = [
        f"[batch run] {report.get('batch_name')} — {'OK' if report.get('ok') else 'FAILED'}",
        (
            f"  Jobs: {report.get('passed_jobs')}/{report.get('total_jobs')} passed, "
            f"{report.get('failed_jobs')} failed ({report.get('timed_out_jobs')} timeout), "
            f"{report.get('skipped_jobs')} skipped"
        ),
        (
            f"  Timing: wall={report.get('wall_elapsed_sec')}s, "
            f"sum_jobs={report.get('sum_job_elapsed_sec')}s, "
            f"speedup={report.get('effective_speedup')}x (workers={report.get('workers')})"
        ),
    ]
    for job in report.get("jobs") or []:
        tag = job.get("status", "error").upper()
        detail = job.get("summary") or job.get("error") or ""
        lines.append(
            f"  [{tag:7s}] #{job.get('job_index')} {job.get('job_id')} "
            f"({job.get('kind')}) {job.get('elapsed_sec')}s  {detail}"
        )
    if report.get("out_json"):
        lines.append(f"  JSON report: {report['out_json']}")
    if report.get("out_csv"):
        lines.append(f"  CSV report:  {report['out_csv']}")
    return "\n".join(lines)
