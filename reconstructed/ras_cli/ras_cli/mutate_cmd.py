"""Declarative atomic mutations, snapshot backups, diffs, rollbacks, and validation."""

from __future__ import annotations

import csv
import datetime as dt
import difflib
import json
import math
import re
import shutil
from pathlib import Path
from typing import Any

import numpy as np

from .envelope import EXIT_NOT_FOUND, EXIT_VALIDATION, RasCliError
from .hdf5_io import RasHdf5File
from .parsers import (
    find_project_file,
    find_sibling_hdf,
    format_f8_num,
    is_hecras_prj,
    normalize_ext,
    parse_geom_text,
    parse_plan,
    parse_prj,
    parse_ras_fixed_numbers,
    parse_steady_flow,
    parse_unsteady_flow,
    wrap_f8_rows,
)

BACKUP_DIR_NAME = ".ras_cli_backup"


def _resolve_prj(prj_or_dir: Path | str) -> Path:
    p = Path(prj_or_dir)
    if p.is_dir():
        prjs = [f for f in sorted(p.iterdir(), key=lambda x: x.name.lower()) if is_hecras_prj(f)]
        if not prjs:
            raise RasCliError("PROJECT_NOT_FOUND", f"No HEC-RAS .prj found in {p}", exit_code=EXIT_NOT_FOUND)
        return prjs[0]
    if not p.is_file() or not is_hecras_prj(p):
        raise RasCliError("PROJECT_NOT_FOUND", f"Valid HEC-RAS .prj not found: {p}", exit_code=EXIT_NOT_FOUND)
    return p


def _sha256_bytes(data: bytes) -> str:
    import hashlib
    return hashlib.sha256(data).hexdigest()


def _create_snapshot(
    project_dir: Path,
    operation: str,
    target_files: list[Path],
    created_files: list[Path] | None = None,
) -> str:
    bdir = project_dir / BACKUP_DIR_NAME
    snap_id = "snap_" + dt.datetime.now().strftime("%Y%m%d_%H%M%S_%f")
    sdir = bdir / snap_id
    sdir.mkdir(parents=True, exist_ok=True)

    backed_up: list[dict[str, Any]] = []
    seen: set[Path] = set()
    for tf in target_files:
        if tf is None or not tf.is_file() or tf in seen:
            continue
        seen.add(tf)
        dst = sdir / tf.name
        shutil.copy2(tf, dst)
        backed_up.append({"name": tf.name, "sha256": _sha256_bytes(tf.read_bytes()), "size_bytes": tf.stat().st_size})

    manifest = {
        "snapshot_id": snap_id,
        "operation": operation,
        "created_at": dt.datetime.now().isoformat(timespec="seconds"),
        "backed_up_files": backed_up,
        "created_files": [cf.name for cf in (created_files or [])],
    }
    (sdir / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    (bdir / "latest.txt").write_text(snap_id, encoding="utf-8")
    return snap_id


def _load_snapshot_manifest(project_dir: Path, snapshot_id: str | None = None) -> tuple[Path, dict[str, Any]]:
    bdir = project_dir / BACKUP_DIR_NAME
    if not bdir.is_dir():
        raise RasCliError("SNAPSHOT_NOT_FOUND", f"No backup directory found in {project_dir}", exit_code=EXIT_NOT_FOUND)
    sid = snapshot_id
    if not sid:
        latest = bdir / "latest.txt"
        if latest.is_file():
            sid = latest.read_text(encoding="utf-8").strip()
        else:
            snaps = sorted([d.name for d in bdir.iterdir() if d.is_dir() and (d / "manifest.json").is_file()])
            sid = snaps[-1] if snaps else None
    if not sid:
        raise RasCliError("SNAPSHOT_NOT_FOUND", f"No snapshots found under {bdir}", exit_code=EXIT_NOT_FOUND)
    sdir = bdir / sid
    mpath = sdir / "manifest.json"
    if not mpath.is_file():
        raise RasCliError("SNAPSHOT_NOT_FOUND", f"Snapshot manifest missing: {mpath}", exit_code=EXIT_NOT_FOUND)
    return sdir, json.loads(mpath.read_text(encoding="utf-8"))


def _resolve_plan_geom_flow(prj_path: Path, plan: str | None = None, geom: str | None = None, flow: str | None = None) -> dict[str, Any]:
    prj_meta = parse_prj(prj_path)
    pdir = prj_path.parent
    stem = prj_path.stem

    plan_path: Path | None = None
    pext = plan or prj_meta.get("current_plan") or (prj_meta["plan_files"][0] if prj_meta["plan_files"] else "")
    if pext:
        plan_path = find_project_file(pdir, stem, normalize_ext(pext, "p"))
    plan_meta = parse_plan(plan_path) if plan_path else {}

    gext = geom or plan_meta.get("geom_file") or (prj_meta["geom_files"][0] if prj_meta["geom_files"] else "")
    geom_path = find_project_file(pdir, stem, normalize_ext(gext, "g")) if gext else None

    fext = flow or plan_meta.get("flow_file")
    if not fext:
        for lst in (prj_meta["flow_files"], prj_meta["unsteady_files"], prj_meta["quasi_files"]):
            if lst:
                fext = lst[0]
                break
    flow_path = find_project_file(pdir, stem, fext.lower()) if fext else None

    return {
        "prj_meta": prj_meta,
        "plan_path": plan_path,
        "plan_meta": plan_meta,
        "geom_path": geom_path,
        "flow_path": flow_path,
    }


def validate_project_deck(prj_or_dir: Path | str, plan: str | None = None, *, geom_override_text: str | None = None) -> dict[str, Any]:
    """Validate station monotonicity, bank stations, positive Manning's n & lengths, and references."""
    prj_path = _resolve_prj(prj_or_dir)
    ctx = _resolve_plan_geom_flow(prj_path, plan=plan)
    errors: list[dict[str, Any]] = []
    warnings: list[dict[str, Any]] = []

    if ctx["plan_path"] is None:
        warnings.append({"code": "NO_PLAN_FILE", "message": "No active plan file resolved."})

    geom_path: Path | None = ctx["geom_path"]
    if geom_path is None:
        errors.append({"code": "MISSING_GEOM", "message": "Geometry file referenced by plan/project does not exist."})
        return {"valid": False, "prj_path": str(prj_path), "errors": errors, "warnings": warnings}

    if geom_override_text is not None:
        tmp_geom = geom_path.with_name(".__ras_cli_tmp_validate" + geom_path.suffix)
        try:
            tmp_geom.write_text(geom_override_text, encoding="utf-8")
            gdata = parse_geom_text(tmp_geom)
        finally:
            tmp_geom.unlink(missing_ok=True)
    else:
        gdata = parse_geom_text(geom_path)

    seen_xs: set[tuple[str, str, str]] = set()
    xs_count = len(gdata["cross_sections"])
    for xs in gdata["cross_sections"]:
        xs_tag = f"{xs.river}/{xs.reach} RS {xs.rs}"
        key = (xs.river.strip().lower(), xs.reach.strip().lower(), xs.rs.strip().lower())
        if key in seen_xs:
            errors.append({"code": "DUPLICATE_RS", "xs": xs_tag, "message": f"Duplicate cross section station in {xs_tag}"})
        seen_xs.add(key)

        if not xs.sta_elev:
            errors.append({"code": "EMPTY_STA_ELEV", "xs": xs_tag, "message": f"No #Sta/Elev points in {xs_tag}"})
            continue

        stas = [s for s, _ in xs.sta_elev]
        min_s, max_s = min(stas), max(stas)
        for idx in range(1, len(stas)):
            if stas[idx] < stas[idx - 1] - 1e-9:
                errors.append(
                    {
                        "code": "NON_MONOTONIC_STATION",
                        "xs": xs_tag,
                        "message": f"Station decreases from {stas[idx-1]} to {stas[idx]} in {xs_tag}",
                    }
                )
                break

        if xs.bank_left is None or xs.bank_right is None:
            errors.append({"code": "MISSING_BANKS", "xs": xs_tag, "message": f"Missing Bank Sta in {xs_tag}"})
        else:
            if xs.bank_left > xs.bank_right + 1e-9:
                errors.append(
                    {
                        "code": "BANK_ORDER_INVALID",
                        "xs": xs_tag,
                        "message": f"Left bank {xs.bank_left} > Right bank {xs.bank_right} in {xs_tag}",
                    }
                )
            if xs.bank_left < min_s - 1e-6 or xs.bank_right > max_s + 1e-6:
                errors.append(
                    {
                        "code": "BANK_OUT_OF_BOUNDS",
                        "xs": xs_tag,
                        "message": f"Banks [{xs.bank_left}, {xs.bank_right}] outside station bounds [{min_s}, {max_s}] in {xs_tag}",
                    }
                )

        if not xs.manning_triplets:
            errors.append({"code": "MISSING_MANNING", "xs": xs_tag, "message": f"No Manning n records in {xs_tag}"})
        else:
            prev_ms = None
            for ms, mn, _ in xs.manning_triplets:
                if not math.isfinite(mn) or mn <= 0.0:
                    errors.append(
                        {
                            "code": "NON_POSITIVE_MANNING",
                            "xs": xs_tag,
                            "message": f"Manning n={mn} must be > 0 in {xs_tag}",
                        }
                    )
                elif mn < 0.005 or mn > 0.5:
                    warnings.append({"code": "EXTREME_MANNING", "xs": xs_tag, "message": f"Unusual Manning n={mn} in {xs_tag}"})
                if prev_ms is not None and ms < prev_ms - 1e-6:
                    errors.append(
                        {
                            "code": "NON_MONOTONIC_MANNING_STA",
                            "xs": xs_tag,
                            "message": f"Manning station {ms} < previous {prev_ms} in {xs_tag}",
                        }
                    )
                prev_ms = ms

        for lname, lval in (("left", xs.len_left), ("channel", xs.len_channel), ("right", xs.len_right)):
            if not math.isfinite(lval) or lval < 0.0:
                errors.append(
                    {
                        "code": "NEGATIVE_REACH_LENGTH",
                        "xs": xs_tag,
                        "message": f"Reach {lname} length {lval} < 0 in {xs_tag}",
                    }
                )

    if ctx["plan_meta"].get("flow_file") and ctx["flow_path"] is None:
        errors.append(
            {
                "code": "MISSING_FLOW_FILE",
                "message": f"Plan references flow file {ctx['plan_meta']['flow_file']}, which is missing.",
            }
        )

    return {
        "valid": len(errors) == 0,
        "prj_path": str(prj_path),
        "geom_path": str(geom_path),
        "plan_path": str(ctx["plan_path"]) if ctx["plan_path"] else None,
        "flow_path": str(ctx["flow_path"]) if ctx["flow_path"] else None,
        "cross_sections_checked": xs_count,
        "areas_2d_count": len(gdata["areas_2d"]),
        "error_count": len(errors),
        "warning_count": len(warnings),
        "errors": errors,
        "warnings": warnings,
    }


def _match_xs(xs, *, river: str | None, reach: str | None, rs_min: float | None, rs_max: float | None) -> bool:
    if river and xs.river.strip().lower() != river.strip().lower():
        return False
    if reach and xs.reach.strip().lower() != reach.strip().lower():
        return False
    rs_num = xs.rs_numeric()
    if rs_min is not None:
        if rs_num is None or rs_num < rs_min - 1e-9:
            return False
    if rs_max is not None:
        if rs_num is None or rs_num > rs_max + 1e-9:
            return False
    return True


def _unified_diff_text(old_text: str, new_text: str, filename: str) -> str:
    return "".join(
        difflib.unified_diff(
            old_text.splitlines(keepends=True),
            new_text.splitlines(keepends=True),
            fromfile=f"a/{filename}",
            tofile=f"b/{filename}",
            n=2,
        )
    )


def _sync_geom_hdf_xs(geom_hdf_path: Path | None, xs_records: list[dict[str, Any]]) -> bool:
    """Update cross-section Manning's n / Station Elevation arrays inside `.gNN.hdf` in-place."""
    if geom_hdf_path is None or not geom_hdf_path.is_file():
        return False
    changed = False
    try:
        with RasHdf5File(geom_hdf_path, readonly=False) as h5:
            if not h5.exists("/Geometry/Cross Sections/Attributes"):
                return False
            attrs = h5.read_compound("/Geometry/Cross Sections/Attributes")
            idx_map = {
                (str(r.get("River", "")).strip().lower(), str(r.get("Reach", "")).strip().lower(), str(r.get("RS", "")).strip().lower()): idx
                for idx, r in enumerate(attrs)
            }
            minfo = h5.read_array("/Geometry/Cross Sections/Manning's n Info")
            mvals = h5.read_array("/Geometry/Cross Sections/Manning's n Values")
            seinfo = h5.read_array("/Geometry/Cross Sections/Station Elevation Info")
            sevals = h5.read_array("/Geometry/Cross Sections/Station Elevation Values")

            m_dirty = False
            se_dirty = False
            for rec in xs_records:
                k = (rec["river"].strip().lower(), rec["reach"].strip().lower(), rec["rs"].strip().lower())
                if k not in idx_map:
                    continue
                xi = idx_map[k]
                if "new_triplets" in rec and minfo is not None and mvals is not None:
                    off, cnt = int(minfo[xi, 0]), int(minfo[xi, 1])
                    if cnt == len(rec["new_triplets"]) and off + cnt <= len(mvals):
                        for ti, (ms, mn, _) in enumerate(rec["new_triplets"]):
                            mvals[off + ti, 0] = float(ms)
                            mvals[off + ti, 1] = float(mn)
                        m_dirty = True
                if "new_sta_elev" in rec and seinfo is not None and sevals is not None:
                    off, cnt = int(seinfo[xi, 0]), int(seinfo[xi, 1])
                    if cnt == len(rec["new_sta_elev"]) and off + cnt <= len(sevals):
                        for si, (sta, el) in enumerate(rec["new_sta_elev"]):
                            sevals[off + si, 0] = float(sta)
                            sevals[off + si, 1] = float(el)
                        se_dirty = True

            if m_dirty and mvals is not None:
                changed = h5.overwrite_array("/Geometry/Cross Sections/Manning's n Values", mvals) or changed
            if se_dirty and sevals is not None:
                changed = h5.overwrite_array("/Geometry/Cross Sections/Station Elevation Values", sevals) or changed
    except Exception:
        return False
    return changed


def _sync_geom_hdf_2d_manning(geom_hdf_path: Path | None, *, scale: float | None, set_val: float | None) -> bool:
    if geom_hdf_path is None or not geom_hdf_path.is_file():
        return False
    changed = False
    try:
        with RasHdf5File(geom_hdf_path, readonly=False) as h5:
            if not h5.exists("/Geometry/2D Flow Areas"):
                return False
            for name, kind in h5.list_children("/Geometry/2D Flow Areas"):
                if kind != "group":
                    continue
                p = f"/Geometry/2D Flow Areas/{name}/Cells Center Manning's n"
                arr = h5.read_array(p)
                if arr is not None and arr.size > 0:
                    new_arr = np.full_like(arr, float(set_val)) if set_val is not None else (arr * float(scale))
                    changed = h5.overwrite_array(p, new_arr) or changed
    except Exception:
        return False
    return changed


def mutate_manning(
    prj_or_dir: Path | str,
    *,
    plan: str | None = None,
    geom: str | None = None,
    zone: str = "all",
    set_val: float | None = None,
    scale: float | None = None,
    river: str | None = None,
    reach: str | None = None,
    rs_min: float | None = None,
    rs_max: float | None = None,
    dry_run: bool = False,
) -> dict[str, Any]:
    """Scale or set Manning's n for selected zones/cross-sections cleanly."""
    if (set_val is None) == (scale is None):
        raise RasCliError("INVALID_ARGS", "Specify exactly one of --set or --scale.", exit_code=EXIT_VALIDATION)
    if set_val is not None and set_val <= 0.0:
        raise RasCliError("VALIDATION_FAILED", f"--set value must be > 0 (got {set_val})", exit_code=EXIT_VALIDATION)
    if scale is not None and scale <= 0.0:
        raise RasCliError("VALIDATION_FAILED", f"--scale factor must be > 0 (got {scale})", exit_code=EXIT_VALIDATION)
    zone_l = zone.strip().lower()
    if zone_l not in ("lob", "ch", "rob", "all"):
        raise RasCliError("INVALID_ARGS", f"Invalid --zone {zone}; expected lob|ch|rob|all", exit_code=EXIT_VALIDATION)

    prj_path = _resolve_prj(prj_or_dir)
    ctx = _resolve_plan_geom_flow(prj_path, plan=plan, geom=geom)
    geom_path: Path | None = ctx["geom_path"]
    if geom_path is None:
        raise RasCliError("GEOM_NOT_FOUND", "No geometry file found for project.", exit_code=EXIT_NOT_FOUND)
    geom_hdf = find_sibling_hdf(geom_path)

    old_text = geom_path.read_text(encoding="utf-8", errors="replace")
    eol = "\r\n" if "\r\n" in old_text else "\n"
    gdata = parse_geom_text(geom_path)
    lines = list(gdata["lines"])

    # Replace bottom-up so line offsets stay valid
    replacements: list[tuple[int, int, list[str]]] = []
    updated_xs: list[dict[str, Any]] = []

    for xs in gdata["cross_sections"]:
        if not _match_xs(xs, river=river, reach=reach, rs_min=rs_min, rs_max=rs_max):
            continue
        if xs.mann_header_line is None or xs.mann_end_line is None or not xs.manning_triplets:
            continue

        lb = xs.bank_left
        rb = xs.bank_right
        new_triplets: list[tuple[float, float, float]] = []
        changed_here = False
        for idx, (ms, mn, c3) in enumerate(xs.manning_triplets):
            if lb is not None and rb is not None:
                if ms < lb - 1e-6:
                    tzone = "lob"
                elif ms < rb - 1e-6:
                    tzone = "ch"
                else:
                    tzone = "rob"
            else:
                tzone = "lob" if idx == 0 else ("ch" if idx == 1 else "rob")

            if zone_l == "all" or zone_l == tzone:
                new_n = float(set_val) if set_val is not None else float(mn) * float(scale)
                changed_here = True
            else:
                new_n = float(mn)
            new_triplets.append((ms, new_n, c3))

        if changed_here:
            flat: list[float] = []
            for ms, mn, c3 in new_triplets:
                flat.extend([ms, mn, c3])
            formatted_rows = wrap_f8_rows(flat, per_line=9)
            replacements.append((xs.mann_header_line + 1, xs.mann_end_line, formatted_rows))
            updated_xs.append(
                {
                    "river": xs.river,
                    "reach": xs.reach,
                    "rs": xs.rs,
                    "old_n": [t[1] for t in xs.manning_triplets],
                    "new_n": [t[1] for t in new_triplets],
                    "new_triplets": new_triplets,
                }
            )

    if not updated_xs and not gdata["areas_2d"]:
        raise RasCliError("NO_MATCHING_XS", "No cross-sections matched filter criteria.", exit_code=EXIT_VALIDATION)

    for start_l, end_l, rep_rows in sorted(replacements, key=lambda x: x[0], reverse=True):
        lines[start_l:end_l] = rep_rows

    new_text = eol.join(lines) + (eol if old_text.endswith(("\n", "\r")) else "")

    # Also update 2D Manning line in text if present (2D-only models like Weise)
    areas_2d_updated = 0
    if gdata["areas_2d"] and (zone_l == "all"):
        text_lines = new_text.splitlines()
        for li, ln in enumerate(text_lines):
            if ln.startswith(("2D Flow Area Mann=", "Storage Area Mann=")):
                parts = ln.split("=", 1)[1].split(",")
                cur_n = float(parts[0].strip())
                new_n = float(set_val) if set_val is not None else cur_n * float(scale)
                parts[0] = f"{new_n:.6g}"
                text_lines[li] = ln.split("=", 1)[0] + "=" + ",".join(parts)
                areas_2d_updated += 1
        new_text = eol.join(text_lines) + (eol if old_text.endswith(("\n", "\r")) else "")

    val_res = validate_project_deck(prj_path, plan=plan, geom_override_text=new_text)
    if not val_res["valid"]:
        raise RasCliError("VALIDATION_FAILED", "Post-mutation validation failed.", exit_code=EXIT_VALIDATION, details=val_res)

    diff_preview = _unified_diff_text(old_text, new_text, geom_path.name)
    snapshot_id = None
    hdf_synced = False
    if not dry_run:
        snapshot_id = _create_snapshot(prj_path.parent, "manning", [geom_path, geom_hdf] if geom_hdf else [geom_path])
        geom_path.write_text(new_text, encoding="utf-8")
        if updated_xs and geom_hdf:
            hdf_synced = _sync_geom_hdf_xs(geom_hdf, updated_xs)
        if gdata["areas_2d"] and geom_hdf and zone_l == "all":
            hdf_synced = _sync_geom_hdf_2d_manning(geom_hdf, scale=scale, set_val=set_val) or hdf_synced

    return {
        "dry_run": dry_run,
        "snapshot_id": snapshot_id,
        "geom_file": str(geom_path),
        "zone": zone_l,
        "modified_xs_count": len(updated_xs),
        "modified_2d_areas": areas_2d_updated,
        "hdf_synced": hdf_synced,
        "validation": {"valid": val_res["valid"], "warning_count": val_res["warning_count"]},
        "sample_changes": [{k: v for k, v in u.items() if k != "new_triplets"} for u in updated_xs[:8]],
        "diff": diff_preview,
    }


def mutate_channel_dredge(
    prj_or_dir: Path | str,
    *,
    plan: str | None = None,
    geom: str | None = None,
    invert_delta: float = 0.0,
    width_scale: float = 1.0,
    river: str | None = None,
    reach: str | None = None,
    rs_min: float | None = None,
    rs_max: float | None = None,
    dry_run: bool = False,
) -> dict[str, Any]:
    """Adjust main-channel bed invert elevations and/or top width between bank stations."""
    if not math.isfinite(width_scale) or width_scale <= 0.0:
        raise RasCliError("VALIDATION_FAILED", f"--width-scale must be > 0 (got {width_scale})", exit_code=EXIT_VALIDATION)
    if not math.isfinite(invert_delta):
        raise RasCliError("VALIDATION_FAILED", "--invert-delta must be finite.", exit_code=EXIT_VALIDATION)

    prj_path = _resolve_prj(prj_or_dir)
    ctx = _resolve_plan_geom_flow(prj_path, plan=plan, geom=geom)
    geom_path: Path | None = ctx["geom_path"]
    if geom_path is None:
        raise RasCliError("GEOM_NOT_FOUND", "No geometry file found.", exit_code=EXIT_NOT_FOUND)
    geom_hdf = find_sibling_hdf(geom_path)

    old_text = geom_path.read_text(encoding="utf-8", errors="replace")
    eol = "\r\n" if "\r\n" in old_text else "\n"
    gdata = parse_geom_text(geom_path)
    lines = list(gdata["lines"])

    edits: list[tuple[int, int, list[str]]] = []
    modified: list[dict[str, Any]] = []

    for xs in gdata["cross_sections"]:
        if not _match_xs(xs, river=river, reach=reach, rs_min=rs_min, rs_max=rs_max):
            continue
        if xs.bank_left is None or xs.bank_right is None or not xs.sta_elev or xs.sta_elev_header_line is None:
            continue

        lb, rb = float(xs.bank_left), float(xs.bank_right)
        strict_interior = [idx for idx, (s, _) in enumerate(xs.sta_elev) if lb + 1e-6 < s < rb - 1e-6]
        use_indices = set(strict_interior) if strict_interior else {
            idx for idx, (s, _) in enumerate(xs.sta_elev) if lb - 1e-6 <= s <= rb + 1e-6
        }

        old_w = rb - lb
        new_rb = lb + old_w * width_scale
        shift = new_rb - rb

        def map_sta(s: float) -> float:
            if s <= lb + 1e-9:
                return s
            if s <= rb + 1e-9:
                return lb + (s - lb) * width_scale
            return s + shift

        new_se: list[tuple[float, float]] = []
        for idx, (sta, el) in enumerate(xs.sta_elev):
            ns = map_sta(sta)
            ne = (el + invert_delta) if idx in use_indices else el
            new_se.append((ns, ne))

        flat_se: list[float] = []
        for s, e in new_se:
            flat_se.extend([s, e])
        edits.append((xs.sta_elev_header_line + 1, xs.sta_elev_end_line or (xs.sta_elev_header_line + 1), wrap_f8_rows(flat_se, per_line=10)))

        new_triplets: list[tuple[float, float, float]] = []
        if xs.mann_header_line is not None and xs.mann_end_line is not None and xs.manning_triplets:
            new_triplets = [(map_sta(ms), mn, c3) for ms, mn, c3 in xs.manning_triplets]
            if abs(width_scale - 1.0) > 1e-9:
                flat_m: list[float] = []
                for ms, mn, c3 in new_triplets:
                    flat_m.extend([ms, mn, c3])
                edits.append((xs.mann_header_line + 1, xs.mann_end_line, wrap_f8_rows(flat_m, per_line=9)))

        if xs.bank_sta_line is not None and abs(width_scale - 1.0) > 1e-9:
            edits.append((xs.bank_sta_line, xs.bank_sta_line + 1, [f"Bank Sta={lb:g},{new_rb:g}"]))

        modified.append(
            {
                "river": xs.river,
                "reach": xs.reach,
                "rs": xs.rs,
                "old_min_elev": min(e for _, e in xs.sta_elev),
                "new_min_elev": min(e for _, e in new_se),
                "new_bank_right": new_rb,
                "new_sta_elev": new_se,
                "new_triplets": new_triplets if new_triplets else xs.manning_triplets,
            }
        )

    if not modified:
        raise RasCliError("NO_MATCHING_XS", "No cross-sections matched channel-dredge criteria.", exit_code=EXIT_VALIDATION)

    for s_l, e_l, rep in sorted(edits, key=lambda x: x[0], reverse=True):
        lines[s_l:e_l] = rep
    new_text = eol.join(lines) + (eol if old_text.endswith(("\n", "\r")) else "")

    val_res = validate_project_deck(prj_path, plan=plan, geom_override_text=new_text)
    if not val_res["valid"]:
        raise RasCliError("VALIDATION_FAILED", "Post-dredge validation failed.", exit_code=EXIT_VALIDATION, details=val_res)

    diff_preview = _unified_diff_text(old_text, new_text, geom_path.name)
    snapshot_id = None
    hdf_synced = False
    if not dry_run:
        snapshot_id = _create_snapshot(prj_path.parent, "channel-dredge", [geom_path, geom_hdf] if geom_hdf else [geom_path])
        geom_path.write_text(new_text, encoding="utf-8")
        if geom_hdf:
            hdf_synced = _sync_geom_hdf_xs(geom_hdf, modified)

    return {
        "dry_run": dry_run,
        "snapshot_id": snapshot_id,
        "geom_file": str(geom_path),
        "invert_delta": invert_delta,
        "width_scale": width_scale,
        "modified_xs_count": len(modified),
        "hdf_synced": hdf_synced,
        "validation": {"valid": val_res["valid"], "warning_count": val_res["warning_count"]},
        "sample_changes": [
            {k: v for k, v in m.items() if k not in ("new_sta_elev", "new_triplets")}
            for m in modified[:8]
        ],
        "diff": diff_preview,
    }


def _load_external_series(path: Path) -> tuple[list[float], str | None]:
    if not path.is_file():
        raise RasCliError("FILE_NOT_FOUND", f"Hydrograph input file not found: {path}", exit_code=EXIT_NOT_FOUND)
    if path.suffix.lower() == ".json":
        obj = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(obj, list):
            return [float(x) for x in obj], None
        if isinstance(obj, dict) and "values" in obj:
            return [float(x) for x in obj["values"]], obj.get("interval")
        raise RasCliError("INVALID_HYDROGRAPH_FILE", "JSON must be a list or {\"values\": [...]}.", exit_code=EXIT_VALIDATION)

    vals: list[float] = []
    interval: str | None = None
    with path.open("r", encoding="utf-8", errors="replace", newline="") as fh:
        rows = list(csv.reader(fh))
    for row in rows:
        cells = [c.strip() for c in row if c.strip()]
        if not cells:
            continue
        if cells[0].lower().startswith("interval") and len(cells) >= 2:
            interval = cells[1]
            continue
        try:
            vals.append(float(cells[-1]))
        except ValueError:
            continue
    if not vals:
        raise RasCliError("INVALID_HYDROGRAPH_FILE", f"No numeric ordinates parsed from {path}", exit_code=EXIT_VALIDATION)
    return vals, interval


def mutate_flow(
    prj_or_dir: Path | str,
    *,
    plan: str | None = None,
    flow_file: str | None = None,
    flows_csv: str | None = None,
    scale: float | None = None,
    from_file: Path | str | None = None,
    river: str | None = None,
    reach: str | None = None,
    rs: str | None = None,
    dry_run: bool = False,
) -> dict[str, Any]:
    """Mutate steady discharges (.fNN) or unsteady hydrographs (.uNN)."""
    prj_path = _resolve_prj(prj_or_dir)
    ctx = _resolve_plan_geom_flow(prj_path, plan=plan, flow=flow_file)
    fpath: Path | None = ctx["flow_path"]
    if fpath is None:
        raise RasCliError("FLOW_NOT_FOUND", "No flow file resolved for project.", exit_code=EXIT_NOT_FOUND)

    old_text = fpath.read_text(encoding="utf-8", errors="replace")
    eol = "\r\n" if "\r\n" in old_text else "\n"
    lines = old_text.splitlines()
    ext_l = fpath.suffix.lower()

    if re.match(r"^\.f\d{2}$", ext_l):
        if flows_csv is None and scale is None:
            raise RasCliError("INVALID_ARGS", "Steady flow mutation requires --flows or --scale.", exit_code=EXIT_VALIDATION)
        override_qs = [float(x.strip()) for x in flows_csv.split(",") if x.strip()] if flows_csv else None
        if override_qs is not None and any(q <= 0 for q in override_qs):
            raise RasCliError("VALIDATION_FAILED", "All flows must be > 0.", exit_code=EXIT_VALIDATION)
        if scale is not None and scale <= 0:
            raise RasCliError("VALIDATION_FAILED", f"--scale must be > 0 (got {scale})", exit_code=EXIT_VALIDATION)

        parsed = parse_steady_flow(fpath)
        cur_num_p = parsed["num_profiles"] or 1
        edits: list[tuple[int, int, list[str]]] = []
        changed_nodes = 0

        if override_qs is not None and len(override_qs) != cur_num_p:
            new_np = len(override_qs)
            for li, ln in enumerate(lines):
                if ln.startswith("Number of Profiles="):
                    edits.append((li, li + 1, [f"Number of Profiles= {new_np} "]))
                elif ln.startswith("Profile Names="):
                    names = [f"PF {idx+1}" for idx in range(new_np)]
                    edits.append((li, li + 1, ["Profile Names=" + ",".join(names)]))
        else:
            new_np = cur_num_p

        i = 0
        while i < len(lines):
            ln = lines[i]
            if ln.startswith("River Rch & RM="):
                parts = [p.strip() for p in ln.split("=", 1)[1].split(",")]
                rriv = parts[0] if len(parts) > 0 else ""
                rrch = parts[1] if len(parts) > 1 else ""
                rrs = parts[2] if len(parts) > 2 else ""
                j = i + 1
                vals: list[float] = []
                while j < len(lines) and len(vals) < cur_num_p:
                    pnums = parse_ras_fixed_numbers(lines[j])
                    if not pnums and lines[j].strip():
                        break
                    vals.extend(pnums)
                    j += 1
                match = True
                if river and rriv.lower() != river.strip().lower():
                    match = False
                if reach and rrch.lower() != reach.strip().lower():
                    match = False
                if rs and rrs.lower() != rs.strip().lower():
                    match = False
                if match:
                    new_vals = list(override_qs) if override_qs is not None else [v * float(scale) for v in vals[:cur_num_p]]
                    edits.append((i + 1, j, wrap_f8_rows(new_vals, per_line=10)))
                    changed_nodes += 1
                i = j
                continue
            i += 1

        if changed_nodes == 0:
            raise RasCliError("NO_MATCHING_FLOW_NODE", "No matching River Rch & RM records in .fNN.", exit_code=EXIT_VALIDATION)
        for s_l, e_l, rep in sorted(edits, key=lambda x: x[0], reverse=True):
            lines[s_l:e_l] = rep
        new_text = eol.join(lines) + (eol if old_text.endswith(("\n", "\r")) else "")

    elif re.match(r"^\.u\d{2}$", ext_l):
        if scale is None and from_file is None:
            raise RasCliError("INVALID_ARGS", "Unsteady flow mutation requires --scale or --from-file.", exit_code=EXIT_VALIDATION)
        if scale is not None and scale < 0:
            raise RasCliError("VALIDATION_FAILED", f"--scale must be >= 0 (got {scale})", exit_code=EXIT_VALIDATION)
        ext_vals, ext_interval = _load_external_series(Path(from_file)) if from_file else (None, None)

        edits = []
        changed_bcs = 0
        i = 0
        while i < len(lines):
            ln = lines[i]
            if ln.startswith("Boundary Location="):
                parts = [p.strip() for p in ln.split("=", 1)[1].split(",")]
                briv = parts[0] if len(parts) > 0 else ""
                brch = parts[1] if len(parts) > 1 else ""
                brs = parts[2] if len(parts) > 2 else ""
                bsa = parts[5] if len(parts) > 5 else ""
                bbc = parts[7] if len(parts) > 7 else ""
                match = True
                if river and briv.lower() != river.strip().lower() and bsa.lower() != river.strip().lower():
                    match = False
                if reach and brch.lower() != reach.strip().lower() and bbc.lower() != reach.strip().lower():
                    match = False
                if rs and brs.lower() != rs.strip().lower() and bbc.lower() != rs.strip().lower():
                    match = False

                j = i + 1
                interval_line = None
                while j < len(lines) and not lines[j].startswith("Boundary Location="):
                    sub = lines[j]
                    if sub.startswith("Interval="):
                        interval_line = j
                    matched_key = None
                    for key in ("Flow Hydrograph=", "Lateral Inflow Hydrograph=", "Uniform Lateral Inflow Hydrograph=", "Stage Hydrograph="):
                        if sub.startswith(key):
                            matched_key = key
                            break
                    if matched_key and match:
                        cnt = int(float(sub.split("=", 1)[1].strip()))
                        k = j + 1
                        vals = []
                        while k < len(lines) and len(vals) < cnt:
                            if "=" in lines[k] and not lines[k].strip()[0:1].isdigit() and not lines[k].strip().startswith(("-", ".")):
                                break
                            vals.extend(parse_ras_fixed_numbers(lines[k]))
                            k += 1
                        if ext_vals is not None:
                            new_vals = list(ext_vals)
                        else:
                            new_vals = [v * float(scale) for v in vals[:cnt]]
                        rep = [f"{matched_key} {len(new_vals)} "] + wrap_f8_rows(new_vals, per_line=10)
                        edits.append((j, k, rep))
                        if ext_interval and interval_line is not None:
                            edits.append((interval_line, interval_line + 1, [f"Interval={ext_interval}"]))
                        changed_bcs += 1
                        j = k
                        continue
                    j += 1
                i = j
                continue
            i += 1

        if changed_bcs == 0:
            raise RasCliError("NO_MATCHING_BC", "No matching hydrograph boundary condition found in .uNN.", exit_code=EXIT_VALIDATION)
        for s_l, e_l, rep in sorted(edits, key=lambda x: x[0], reverse=True):
            lines[s_l:e_l] = rep
        new_text = eol.join(lines) + (eol if old_text.endswith(("\n", "\r")) else "")
    else:
        raise RasCliError("UNSUPPORTED_FLOW_MUTATION", f"Flow mutation supports .fNN and .uNN (got {ext_l})", exit_code=EXIT_VALIDATION)

    diff_preview = _unified_diff_text(old_text, new_text, fpath.name)
    snapshot_id = None
    if not dry_run:
        snapshot_id = _create_snapshot(prj_path.parent, "flow", [fpath])
        fpath.write_text(new_text, encoding="utf-8")

    return {
        "dry_run": dry_run,
        "snapshot_id": snapshot_id,
        "flow_file": str(fpath),
        "diff": diff_preview,
    }


def mutate_plan(
    prj_or_dir: Path | str,
    *,
    plan: str | None = None,
    clone_to: str | None = None,
    title: str | None = None,
    comp_interval: str | None = None,
    output_interval: str | None = None,
    sim_date: str | None = None,
    dry_run: bool = False,
) -> dict[str, Any]:
    """Clone `.pNN` to a new plan ID or patch computation interval / simulation window."""
    prj_path = _resolve_prj(prj_or_dir)
    ctx = _resolve_plan_geom_flow(prj_path, plan=plan)
    src_plan: Path | None = ctx["plan_path"]
    if src_plan is None:
        raise RasCliError("PLAN_NOT_FOUND", "No source plan file found.", exit_code=EXIT_NOT_FOUND)

    old_plan_text = src_plan.read_text(encoding="utf-8", errors="replace")
    eol = "\r\n" if "\r\n" in old_plan_text else "\n"
    plines = old_plan_text.splitlines()

    patches = {
        "Plan Title": title,
        "Short Identifier": title[:16].ljust(64) if title else None,
        "Computation Interval": comp_interval,
        "Output Interval": output_interval,
        "Simulation Date": sim_date,
    }
    new_plines: list[str] = []
    seen_keys: set[str] = set()
    for ln in plines:
        if "=" in ln:
            k, _ = ln.split("=", 1)
            ks = k.strip()
            if ks in patches and patches[ks] is not None:
                new_plines.append(f"{ks}={patches[ks]}")
                seen_keys.add(ks)
                continue
        new_plines.append(ln)
    new_plan_text = eol.join(new_plines) + (eol if old_plan_text.endswith(("\n", "\r")) else "")

    old_prj_text = prj_path.read_text(encoding="utf-8", errors="replace")
    target_plan_path = src_plan
    created_files: list[Path] = []
    new_prj_text = old_prj_text

    if clone_to:
        new_ext = normalize_ext(clone_to, "p")
        target_plan_path = prj_path.parent / f"{prj_path.stem}.{new_ext}"
        created_files.append(target_plan_path)
        prj_lines = old_prj_text.splitlines()
        out_prj_lines: list[str] = []
        has_plan_ref = any(l.strip().lower() == f"plan file={new_ext}" for l in prj_lines)
        for l in prj_lines:
            if l.startswith("Current Plan="):
                out_prj_lines.append(f"Current Plan={new_ext}")
            else:
                out_prj_lines.append(l)
        if not has_plan_ref:
            out_prj_lines.append(f"Plan File={new_ext}")
        new_prj_text = eol.join(out_prj_lines) + (eol if old_prj_text.endswith(("\n", "\r")) else "")

    snapshot_id = None
    if not dry_run:
        backup_list = [prj_path] if clone_to else [src_plan]
        snapshot_id = _create_snapshot(prj_path.parent, "plan", backup_list, created_files=created_files)
        target_plan_path.write_text(new_plan_text, encoding="utf-8")
        if clone_to:
            prj_path.write_text(new_prj_text, encoding="utf-8")

    return {
        "dry_run": dry_run,
        "snapshot_id": snapshot_id,
        "source_plan": str(src_plan),
        "target_plan": str(target_plan_path),
        "cloned": bool(clone_to),
        "diff": _unified_diff_text(old_plan_text, new_plan_text, target_plan_path.name),
    }


def mutate_diff(prj_or_dir: Path | str, snapshot: str | None = None) -> dict[str, Any]:
    """Show unified diff between latest (or chosen) snapshot backup and current project files."""
    prj_path = _resolve_prj(prj_or_dir)
    sdir, manifest = _load_snapshot_manifest(prj_path.parent, snapshot)
    diffs: list[dict[str, Any]] = []
    for entry in manifest.get("backed_up_files", []):
        name = entry["name"]
        bak = sdir / name
        cur = prj_path.parent / name
        if not bak.is_file():
            continue
        if name.lower().endswith(".hdf"):
            cur_hash = _sha256_bytes(cur.read_bytes()) if cur.is_file() else None
            diffs.append(
                {
                    "file": name,
                    "binary": True,
                    "changed": cur_hash != entry.get("sha256"),
                    "old_sha256": entry.get("sha256"),
                    "new_sha256": cur_hash,
                }
            )
            continue
        old_txt = bak.read_text(encoding="utf-8", errors="replace")
        cur_txt = cur.read_text(encoding="utf-8", errors="replace") if cur.is_file() else ""
        ud = _unified_diff_text(old_txt, cur_txt, name)
        diffs.append({"file": name, "binary": False, "changed": bool(ud), "unified_diff": ud})
    return {
        "snapshot_id": manifest["snapshot_id"],
        "operation": manifest["operation"],
        "created_at": manifest["created_at"],
        "files": diffs,
    }


def mutate_rollback(prj_or_dir: Path | str, snapshot: str | None = None) -> dict[str, Any]:
    """Restore backed-up project files from snapshot in `.ras_cli_backup/`."""
    prj_path = _resolve_prj(prj_or_dir)
    sdir, manifest = _load_snapshot_manifest(prj_path.parent, snapshot)
    restored: list[str] = []
    removed: list[str] = []

    for entry in manifest.get("backed_up_files", []):
        name = entry["name"]
        bak = sdir / name
        dst = prj_path.parent / name
        if bak.is_file():
            shutil.copy2(bak, dst)
            restored.append(name)

    for cname in manifest.get("created_files", []):
        cf = prj_path.parent / cname
        if cf.is_file():
            cf.unlink()
            removed.append(cname)

    return {
        "snapshot_id": manifest["snapshot_id"],
        "operation": manifest["operation"],
        "restored_files": restored,
        "removed_files": removed,
    }
