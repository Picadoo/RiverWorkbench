"""Implementation of `ras-cli inspect {catalog,project,geom,flow,results}`."""

from __future__ import annotations

import os
from pathlib import Path
from typing import Any

import numpy as np

from .envelope import EXIT_NOT_FOUND, RasCliError
from .hdf5_io import RasHdf5File
from .parsers import (
    FLOW_EXT_RE,
    GEOM_EXT_RE,
    PLAN_EXT_RE,
    QUASI_EXT_RE,
    SED_EXT_RE,
    UNSTEADY_EXT_RE,
    WQ_EXT_RE,
    find_project_file,
    find_sibling_hdf,
    is_hecras_prj,
    normalize_ext,
    parse_bco,
    parse_geom_hdf,
    parse_geom_text,
    parse_plan,
    parse_prj,
    parse_quasi_flow,
    parse_sediment_file,
    parse_steady_flow,
    parse_unsteady_flow,
)


def _finite_stats(arr: np.ndarray | None) -> dict[str, Any]:
    """Compute min/max/mean on finite non-sentinel HEC-RAS float arrays."""
    if arr is None or arr.size == 0:
        return {"min": None, "max": None, "mean": None, "count": 0}
    mask = np.isfinite(arr) & (np.abs(arr) < 1e20)
    if not np.any(mask):
        return {"min": None, "max": None, "mean": None, "count": 0}
    vals = arr[mask]
    return {
        "min": float(np.min(vals)),
        "max": float(np.max(vals)),
        "mean": float(np.mean(vals)),
        "count": int(vals.size),
    }


def _lowest_bed_offsets(info: Any, columns: int) -> np.ndarray:
    """Map physical cells to the first elevation of each storage curve."""
    table = np.asarray(info)
    if table.ndim != 2 or table.shape[1] != 2 or table.dtype.kind not in "iu":
        raise ValueError("Invalid cell volume-elevation index")
    first, count = table.astype(np.int64).T
    valid = count > 0
    if (not valid.any() or np.any(first[valid] < 0) or np.any(count[valid] > columns)
            or np.any(first[valid] > columns - count[valid]) or (first[valid] + count[valid]).max() != columns):
        raise ValueError("Hydraulic bed changes do not match the volume-elevation curves")
    return np.where(valid, first, -1)


def _minimum_bed_changes(h5: RasHdf5File, sediment: str, area: str, cells: int) -> np.ndarray | None:
    changes = h5.read_array(f"{sediment}/2D Flow Areas/{area}/Subcell Hydraulic Bed Change")
    if changes is None:
        return None
    changes = np.asarray(changes)
    if changes.ndim != 2:
        raise ValueError("Invalid hydraulic bed change layout")
    info = h5.read_array(f"/Geometry/2D Flow Areas/{area}/Cells Volume Elevation Info")
    offsets = _lowest_bed_offsets(info, changes.shape[1])[:cells]
    if len(offsets) != cells:
        raise ValueError("Missing cell volume-elevation indexes")
    result = changes[:, offsets].astype(float, copy=False)
    result[:, offsets < 0] = np.nan
    return result


def _depth_series(
    surface: np.ndarray, ground: np.ndarray, times: np.ndarray | None,
    change: np.ndarray | None, bed_times: np.ndarray | None,
) -> np.ndarray:
    """Match bed change to water levels by simulation day, preserving gaps."""
    depth = np.full(surface.shape, np.nan, dtype=np.float64)
    if surface.ndim != 2 or ground.shape != (surface.shape[1],):
        return depth
    valid = np.isfinite(surface) & (np.abs(surface) < 1e20)
    valid &= np.isfinite(ground) & (np.abs(ground) < 1e20)
    if change is None:
        np.subtract(surface, ground, out=depth, where=valid)
    else:
        if (times is None or bed_times is None or change.ndim != 2
                or times.shape != (len(surface),) or bed_times.shape != (len(change),)
                or not np.isfinite(times).all() or not np.isfinite(bed_times).all()
                or np.any(np.diff(bed_times) <= 0)):
            return depth
        width = min(surface.shape[1], change.shape[1])
        for row, index in enumerate(np.searchsorted(bed_times, times - 1e-9)):
            if index >= len(change) or abs(bed_times[index] - times[row]) > 1e-9:
                continue
            shift = change[index, :width]
            mask = valid[row, :width] & np.isfinite(shift) & (np.abs(shift) < 1e20)
            depth[row, :width][mask] = surface[row, :width][mask] - ground[:width][mask] - shift[mask]
    return np.maximum(depth, 0.0, out=depth)


def _resolve_plan_file(prj_path: Path, prj_meta: dict[str, Any], plan_arg: str | None) -> Path | None:
    pdir = prj_path.parent
    stem = prj_path.stem
    if plan_arg:
        cand = Path(plan_arg)
        if cand.is_file():
            return cand
        ext = normalize_ext(plan_arg, "p")
        found = find_project_file(pdir, stem, ext)
        if found is None:
            raise RasCliError("PLAN_NOT_FOUND", f"Plan {ext} not found for {prj_path.name}", exit_code=EXIT_NOT_FOUND)
        return found

    if prj_meta.get("current_plan"):
        found = find_project_file(pdir, stem, prj_meta["current_plan"].lower())
        if found is not None:
            return found

    for pext in prj_meta.get("plan_files", []):
        found = find_project_file(pdir, stem, pext.lower())
        if found is not None:
            return found

    for f in sorted(pdir.iterdir(), key=lambda x: x.name.lower()):
        if f.is_file() and f.stem.lower() == stem.lower() and PLAN_EXT_RE.match(f.suffix):
            return f
    return None


def inspect_project(prj_or_dir: Path | str) -> dict[str, Any]:
    """Inspect a HEC-RAS `.prj` project and all linked plans, geometries, flows, and outputs."""
    p = Path(prj_or_dir)
    if p.is_dir():
        prjs = [f for f in sorted(p.iterdir(), key=lambda x: x.name.lower()) if is_hecras_prj(f)]
        if not prjs:
            raise RasCliError("PROJECT_NOT_FOUND", f"No HEC-RAS .prj found in directory {p}", exit_code=EXIT_NOT_FOUND)
        p = prjs[0]
    if not p.is_file():
        raise RasCliError("PROJECT_NOT_FOUND", f"Project file not found: {p}", exit_code=EXIT_NOT_FOUND)
    if not is_hecras_prj(p):
        raise RasCliError("INVALID_PROJECT", f"File is not a HEC-RAS project (.prj): {p}", exit_code=EXIT_NOT_FOUND)

    prj_meta = parse_prj(p)
    pdir = p.parent
    stem = p.stem

    plans: list[dict[str, Any]] = []
    geoms: list[dict[str, Any]] = []
    flows: list[dict[str, Any]] = []
    dss_files: list[str] = []
    rasmap_files: list[str] = []

    for f in sorted(pdir.iterdir(), key=lambda x: x.name.lower()):
        if not f.is_file():
            continue
        suf = f.suffix
        if f.stem.lower() == stem.lower():
            if PLAN_EXT_RE.match(suf):
                plans.append(parse_plan(f))
            elif GEOM_EXT_RE.match(suf):
                hdf = find_sibling_hdf(f)
                geoms.append({"ext": suf.lstrip(".").lower(), "path": str(f), "has_hdf": hdf is not None, "hdf_path": str(hdf) if hdf else None})
            elif FLOW_EXT_RE.match(suf):
                flows.append({"ext": suf.lstrip(".").lower(), "kind": "steady", "path": str(f)})
            elif UNSTEADY_EXT_RE.match(suf):
                flows.append({"ext": suf.lstrip(".").lower(), "kind": "unsteady", "path": str(f)})
            elif QUASI_EXT_RE.match(suf):
                flows.append({"ext": suf.lstrip(".").lower(), "kind": "quasi", "path": str(f)})
            elif SED_EXT_RE.match(suf):
                raw_head = f.read_text(encoding="utf-8", errors="replace")[:32].lstrip()
                kind = "sediment" if raw_head.startswith("<") else "steady_or_legacy_s"
                flows.append({"ext": suf.lstrip(".").lower(), "kind": kind, "path": str(f)})
            elif WQ_EXT_RE.match(suf):
                flows.append({"ext": suf.lstrip(".").lower(), "kind": "wq", "path": str(f)})
        if suf.lower() == ".dss":
            dss_files.append(f.name)
        elif suf.lower() == ".rasmap":
            rasmap_files.append(f.name)

    modes = sorted({pl["inferred_mode"] for pl in plans}) if plans else []
    return {
        "project": prj_meta,
        "plans": [{k: v for k, v in pl.items() if k != "kv"} for pl in plans],
        "geometries": geoms,
        "flows": flows,
        "dss_files": dss_files,
        "rasmap_files": rasmap_files,
        "detected_modes": modes,
    }


def inspect_catalog(root_dir: Path | str) -> dict[str, Any]:
    """Recursively discover all true HEC-RAS projects, plans, flow modes, and spatial dimensions."""
    root = Path(root_dir)
    if not root.exists():
        raise RasCliError("DIR_NOT_FOUND", f"Catalog directory not found: {root}", exit_code=EXIT_NOT_FOUND)

    projects: list[dict[str, Any]] = []
    mode_counts: dict[str, int] = {}

    for cur_root, _, files in os.walk(root):
        cur_path = Path(cur_root)
        for fname in sorted(files, key=str.lower):
            if not fname.lower().endswith(".prj"):
                continue
            prj_file = cur_path / fname
            if not is_hecras_prj(prj_file):
                continue
            try:
                proj = inspect_project(prj_file)
            except Exception:
                continue

            modes = set(proj["detected_modes"])
            has_2d = False
            has_pipes = False
            for g in proj["geometries"]:
                hdf_p = g.get("hdf_path")
                if hdf_p and Path(hdf_p).is_file():
                    try:
                        with RasHdf5File(hdf_p, readonly=True) as h5:
                            if h5.exists("/Geometry/2D Flow Areas/Attributes"):
                                has_2d = True
                            if h5.exists("/Geometry/Pipe Networks/Attributes"):
                                has_pipes = True
                    except Exception:
                        pass
                else:
                    try:
                        gtxt = Path(g["path"]).read_text(encoding="utf-8", errors="replace")
                        if "2D Flow Area=" in gtxt or "Storage Area Is2D=" in gtxt:
                            has_2d = True
                        if "Pipe Network=" in gtxt:
                            has_pipes = True
                    except OSError:
                        pass

            if has_2d:
                modes.add("2d")
            if has_pipes:
                modes.add("pipes")
            for m in modes:
                mode_counts[m] = mode_counts.get(m, 0) + 1

            rel = str(prj_file.relative_to(root)) if root != prj_file else prj_file.name
            projects.append(
                {
                    "title": proj["project"]["title"] or prj_file.stem,
                    "stem": prj_file.stem,
                    "prj_path": str(prj_file),
                    "relative_path": rel,
                    "units": proj["project"]["units"],
                    "current_plan": proj["project"]["current_plan"],
                    "plan_count": len(proj["plans"]),
                    "geometry_count": len(proj["geometries"]),
                    "modes": sorted(modes),
                }
            )

    return {
        "root_dir": str(root),
        "project_count": len(projects),
        "mode_counts": mode_counts,
        "projects": projects,
    }


def inspect_geom(target: Path | str, plan: str | None = None, include_points: bool = False) -> dict[str, Any]:
    """Inspect 1D rivers/reaches/cross-sections/structures, SAs, 2D areas, and pipes."""
    p = Path(target)
    if not p.exists():
        raise RasCliError("GEOM_NOT_FOUND", f"Geometry target not found: {p}", exit_code=EXIT_NOT_FOUND)

    geom_text_path: Path | None = None
    geom_hdf_path: Path | None = None

    if p.suffix.lower() == ".hdf":
        geom_hdf_path = p
        cand = p.with_name(p.name[:-4])
        if cand.is_file():
            geom_text_path = cand
    elif GEOM_EXT_RE.match(p.suffix):
        geom_text_path = p
        geom_hdf_path = find_sibling_hdf(p)
    elif p.suffix.lower() == ".prj" or p.is_dir():
        if p.is_dir():
            prjs = [f for f in sorted(p.iterdir(), key=lambda x: x.name.lower()) if is_hecras_prj(f)]
            if not prjs:
                raise RasCliError("PROJECT_NOT_FOUND", f"No HEC-RAS .prj found in {p}", exit_code=EXIT_NOT_FOUND)
            p = prjs[0]
        prj_meta = parse_prj(p)
        pfile = _resolve_plan_file(p, prj_meta, plan)
        g_ext = ""
        if pfile is not None:
            g_ext = parse_plan(pfile).get("geom_file", "")
        if not g_ext and prj_meta.get("geom_files"):
            g_ext = prj_meta["geom_files"][0]
        if not g_ext:
            raise RasCliError("GEOM_NOT_FOUND", f"No Geom File specified in {p}", exit_code=EXIT_NOT_FOUND)
        geom_text_path = find_project_file(p.parent, p.stem, normalize_ext(g_ext, "g"))
        if geom_text_path is None:
            raise RasCliError("GEOM_NOT_FOUND", f"Geometry file {g_ext} not found for {p}", exit_code=EXIT_NOT_FOUND)
        geom_hdf_path = find_sibling_hdf(geom_text_path)
    else:
        raise RasCliError("INVALID_TARGET", f"Unsupported geometry target: {p}", exit_code=EXIT_NOT_FOUND)

    text_info: dict[str, Any] | None = None
    if geom_text_path and geom_text_path.is_file():
        text_info = parse_geom_text(geom_text_path)

    hdf_info: dict[str, Any] | None = None
    if geom_hdf_path and geom_hdf_path.is_file():
        hdf_info = parse_geom_hdf(geom_hdf_path, include_points=include_points)

    xs_list: list[dict[str, Any]] = []
    if text_info:
        for idx, xs in enumerate(text_info["cross_sections"]):
            etas = [e for _, e in xs.sta_elev]
            stas = [s for s, _ in xs.sta_elev]
            entry: dict[str, Any] = {
                "index": idx,
                "river": xs.river,
                "reach": xs.reach,
                "rs": xs.rs,
                "len_left": xs.len_left,
                "len_channel": xs.len_channel,
                "len_right": xs.len_right,
                "left_bank": xs.bank_left,
                "right_bank": xs.bank_right,
                "contr": xs.contr,
                "expan": xs.expan,
                "sta_min": min(stas) if stas else None,
                "sta_max": max(stas) if stas else None,
                "min_elev": min(etas) if etas else None,
                "max_elev": max(etas) if etas else None,
                "station_count": len(xs.sta_elev),
                "manning": xs.manning_summary(),
            }
            if include_points:
                entry["sta_elev"] = xs.sta_elev
                entry["manning_triplets"] = xs.manning_triplets
                entry["cut_line"] = xs.cut_line
            xs_list.append(entry)

    areas_2d = hdf_info["areas_2d"] if hdf_info and hdf_info["areas_2d"] else (text_info["areas_2d"] if text_info else [])
    pipe_networks = hdf_info["pipe_networks"] if hdf_info and hdf_info["pipe_networks"] else (text_info["pipe_networks"] if text_info else [])
    storage_areas = (
        hdf_info["storage_areas"]
        if hdf_info and hdf_info["storage_areas"]
        else (text_info["storage_areas"] if text_info else [])
    )

    reaches_out = []
    if text_info:
        for r in text_info["reaches"]:
            rc = {"river": r["river"], "reach": r["reach"], "xy_count": len(r["xy"])}
            if include_points:
                rc["xy"] = r["xy"]
            reaches_out.append(rc)

    return {
        "geom_file": str(geom_text_path) if geom_text_path else None,
        "geom_hdf": str(geom_hdf_path) if geom_hdf_path else None,
        "title": (text_info or {}).get("title", ""),
        "program_version": (text_info or {}).get("program_version", ""),
        "reaches": reaches_out,
        "junctions": (text_info or {}).get("junctions", []),
        "cross_section_count": len(xs_list),
        "cross_sections": xs_list,
        "structures": (text_info or {}).get("structures", []),
        "storage_areas": storage_areas,
        "areas_2d": areas_2d,
        "bc_lines": (hdf_info or {}).get("bc_lines", []),
        "pipe_networks": pipe_networks,
        "pipe_conduits_count": (hdf_info or {}).get("pipe_conduits_count", 0),
        "pipe_nodes_count": (hdf_info or {}).get("pipe_nodes_count", 0),
        "htab": (hdf_info or {}).get("htab", {}),
    }


def inspect_flow(target: Path | str, plan: str | None = None) -> dict[str, Any]:
    """Inspect steady (.fNN), unsteady (.uNN), quasi-unsteady (.qNN), or sediment (.sNN) files."""
    p = Path(target)
    if not p.exists():
        raise RasCliError("FLOW_NOT_FOUND", f"Flow target not found: {p}", exit_code=EXIT_NOT_FOUND)

    flow_path: Path | None = None
    sed_path: Path | None = None

    if p.suffix.lower() == ".prj" or p.is_dir():
        if p.is_dir():
            prjs = [f for f in sorted(p.iterdir(), key=lambda x: x.name.lower()) if is_hecras_prj(f)]
            if not prjs:
                raise RasCliError("PROJECT_NOT_FOUND", f"No HEC-RAS .prj found in {p}", exit_code=EXIT_NOT_FOUND)
            p = prjs[0]
        prj_meta = parse_prj(p)
        pfile = _resolve_plan_file(p, prj_meta, plan)
        f_ext = ""
        s_ext = ""
        if pfile is not None:
            pl = parse_plan(pfile)
            f_ext = pl.get("flow_file", "")
            s_ext = pl.get("sediment_file", "")
        if not f_ext:
            for lst in (prj_meta["flow_files"], prj_meta["unsteady_files"], prj_meta["quasi_files"]):
                if lst:
                    f_ext = lst[0]
                    break
        if f_ext:
            flow_path = find_project_file(p.parent, p.stem, f_ext.lower())
        if s_ext:
            sed_path = find_project_file(p.parent, p.stem, s_ext.lower())
    else:
        flow_path = p

    if flow_path is None or not flow_path.is_file():
        raise RasCliError("FLOW_NOT_FOUND", f"Flow file not found for target: {p}", exit_code=EXIT_NOT_FOUND)

    suf = flow_path.suffix
    if FLOW_EXT_RE.match(suf):
        parsed = parse_steady_flow(flow_path)
    elif UNSTEADY_EXT_RE.match(suf):
        parsed = parse_unsteady_flow(flow_path)
    elif QUASI_EXT_RE.match(suf):
        parsed = parse_quasi_flow(flow_path)
    elif SED_EXT_RE.match(suf):
        parsed = parse_sediment_file(flow_path)
    else:
        raise RasCliError("UNSUPPORTED_FLOW_FILE", f"Unsupported flow file extension: {suf}", exit_code=EXIT_NOT_FOUND)

    result: dict[str, Any] = {"flow": parsed}
    if sed_path and sed_path.is_file() and sed_path != flow_path:
        result["sediment"] = parse_sediment_file(sed_path)
    return result


def _locate_results_files(target: Path, plan: str | None) -> dict[str, Any]:
    """Resolve `.pNN.hdf`/`.pNN.tmp.hdf`, `.bcoNN`, `.wqNN.hdf`, and `.prj`/`.gNN` context."""
    hdf_path: Path | None = None
    wq_hdf_path: Path | None = None
    bco_path: Path | None = None
    prj_path: Path | None = None
    geom_path: Path | None = None
    plan_ext: str | None = None

    if target.is_dir():
        prjs = [f for f in sorted(target.iterdir(), key=lambda x: x.name.lower()) if is_hecras_prj(f)]
        if not prjs:
            raise RasCliError("PROJECT_NOT_FOUND", f"No HEC-RAS .prj in {target}", exit_code=EXIT_NOT_FOUND)
        target = prjs[0]

    if target.suffix.lower() == ".hdf":
        lname = target.name.lower()
        if ".wq" in lname:
            wq_hdf_path = target
        else:
            hdf_path = target
        stem = target.name.split(".", 1)[0]
        cand_prj = find_project_file(target.parent, stem, "prj")
        if cand_prj:
            prj_path = cand_prj
    elif target.suffix.lower() == ".prj":
        prj_path = target
        prj_meta = parse_prj(prj_path)
        pfile = _resolve_plan_file(prj_path, prj_meta, plan)
        if pfile is None:
            raise RasCliError("PLAN_NOT_FOUND", f"No plan found for {prj_path}", exit_code=EXIT_NOT_FOUND)
        plan_ext = pfile.suffix.lstrip(".").lower()
        pl_meta = parse_plan(pfile)
        if pl_meta.get("geom_file"):
            geom_path = find_project_file(prj_path.parent, prj_path.stem, pl_meta["geom_file"].lower())
        num = plan_ext[1:] if len(plan_ext) >= 3 else "01"
        hdf_path = (
            find_project_file(prj_path.parent, prj_path.stem, f"{plan_ext}.hdf")
            or find_project_file(prj_path.parent, prj_path.stem, f"{plan_ext}.tmp.hdf")
        )
        bco_path = find_project_file(prj_path.parent, prj_path.stem, f"bco{num}")
        wq_hdf_path = find_project_file(prj_path.parent, prj_path.stem, f"wq{num}.hdf")
    elif PLAN_EXT_RE.match(target.suffix):
        plan_ext = target.suffix.lstrip(".").lower()
        num = plan_ext[1:]
        stem = target.stem
        prj_path = find_project_file(target.parent, stem, "prj")
        hdf_path = (
            find_project_file(target.parent, stem, f"{plan_ext}.hdf")
            or find_project_file(target.parent, stem, f"{plan_ext}.tmp.hdf")
        )
        bco_path = find_project_file(target.parent, stem, f"bco{num}")
        wq_hdf_path = find_project_file(target.parent, stem, f"wq{num}.hdf")
    else:
        raise RasCliError("INVALID_TARGET", f"Unsupported results target: {target}", exit_code=EXIT_NOT_FOUND)

    return {
        "hdf_path": hdf_path,
        "wq_hdf_path": wq_hdf_path,
        "bco_path": bco_path,
        "prj_path": prj_path,
        "geom_path": geom_path,
        "plan_ext": plan_ext,
    }


def _extract_wq_hdf(wq_path: Path) -> dict[str, Any]:
    wq_out: dict[str, Any] = {"path": str(wq_path), "constituents": [], "areas_2d": [], "storage_areas": [], "wq_cells_reaches": []}
    with RasHdf5File(wq_path, readonly=True) as h5:
        if h5.exists("/Concentrations/Constituents"):
            for name, kind in h5.list_children("/Concentrations/Constituents"):
                if kind == "dataset":
                    arr = h5.read_array(f"/Concentrations/Constituents/{name}")
                    wq_out["constituents"].append({"name": name, "shape": list(arr.shape) if arr is not None else [], **_finite_stats(arr)})
        if h5.exists("/Concentrations/2D Flow Areas"):
            for area_name, kind in h5.list_children("/Concentrations/2D Flow Areas"):
                if kind == "group":
                    wq_out["areas_2d"].append(area_name)
        if h5.exists("/Concentrations/WQ Cells/Constituents"):
            for rname, kind in h5.list_children("/Concentrations/WQ Cells/Constituents"):
                if kind == "group":
                    wq_out["wq_cells_reaches"].append(rname)
        if h5.exists("/Concentrations/Time"):
            t = h5.read_array("/Concentrations/Time")
            wq_out["timestep_count"] = int(t.shape[0]) if t is not None else 0
    return wq_out


def extract_results_bundle(target: Path | str, plan: str | None = None, full_series: bool = False) -> dict[str, Any]:
    """Extract unified hydraulic, 2D, pipe, sediment, WQ, and volume balance results."""
    tpath = Path(target)
    if not tpath.exists():
        raise RasCliError("TARGET_NOT_FOUND", f"Results target not found: {tpath}", exit_code=EXIT_NOT_FOUND)

    locs = _locate_results_files(tpath, plan)
    hdf_path: Path | None = locs["hdf_path"]
    wq_hdf_path: Path | None = locs["wq_hdf_path"]
    bco_path: Path | None = locs["bco_path"]

    if (hdf_path is None or not hdf_path.is_file()) and (wq_hdf_path is None or not wq_hdf_path.is_file()):
        raise RasCliError(
            "RESULTS_NOT_FOUND",
            f"No .pNN.hdf, .pNN.tmp.hdf, or .wqNN.hdf results found for {tpath}",
            exit_code=EXIT_NOT_FOUND,
        )

    out: dict[str, Any] = {
        "hdf_path": str(hdf_path) if hdf_path else None,
        "wq_hdf_path": str(wq_hdf_path) if wq_hdf_path else None,
        "bco_path": str(bco_path) if bco_path else None,
        "plan_ext": locs["plan_ext"],
        "mode": None,
        "summary": {},
        "steady": None,
        "unsteady_1d": None,
        "unsteady_2d": [],
        "storage_areas": None,
        "pipe_networks": [],
        "sediment_bed": None,
        "water_quality": None,
        "volume_conservation": None,
        "bco": None,
    }

    if bco_path and bco_path.is_file():
        out["bco"] = parse_bco(bco_path)

    if wq_hdf_path and wq_hdf_path.is_file():
        out["water_quality"] = _extract_wq_hdf(wq_hdf_path)
        if hdf_path is None:
            out["mode"] = "wq"
            return out

    assert hdf_path is not None
    with RasHdf5File(hdf_path, readonly=True) as h5:
        has_steady = h5.exists("/Results/Steady/Output/Output Blocks/Base Output/Steady Profiles/Cross Sections")
        has_unsteady = h5.exists("/Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series")
        if has_steady:
            out["mode"] = "steady"
            out["summary"] = h5.read_attrs("/Results/Steady/Summary")
            base = "/Results/Steady/Output/Output Blocks/Base Output/Steady Profiles"
            pnames_raw = h5.read_array(f"{base}/Profile Names")
            profile_names = pnames_raw if isinstance(pnames_raw, list) else []
            xs_base = f"{base}/Cross Sections"
            wse = h5.read_array(f"{xs_base}/Water Surface")
            egl = h5.read_array(f"{xs_base}/Energy Grade")
            flow = h5.read_array(f"{xs_base}/Flow")
            crit = h5.read_array(f"{xs_base}/Additional Variables/Critical Water Surface")
            vel = h5.read_array(f"{xs_base}/Additional Variables/Velocity Channel")
            topw = h5.read_array(f"{xs_base}/Additional Variables/Top Width Total")
            xs_attrs = h5.read_compound("/Results/Steady/Output/Geometry Info/Cross Section Attributes")
            xs_only = h5.read_array("/Results/Steady/Output/Geometry Info/Cross Section Only")

            profiles_summary: list[dict[str, Any]] = []
            n_prof = int(wse.shape[0]) if wse is not None and wse.ndim == 2 else 0
            for pi in range(n_prof):
                pname = profile_names[pi] if pi < len(profile_names) else f"Profile {pi+1}"
                rec: dict[str, Any] = {
                    "index": pi,
                    "name": pname,
                    "wse": _finite_stats(wse[pi]),
                    "egl": _finite_stats(egl[pi]) if egl is not None else None,
                    "flow": _finite_stats(flow[pi]) if flow is not None else None,
                    "vel_channel": _finite_stats(vel[pi]) if vel is not None else None,
                }
                if full_series or n_prof * int(wse.shape[1]) <= 2000:
                    rec["wse_series"] = wse[pi].tolist()
                    if egl is not None:
                        rec["egl_series"] = egl[pi].tolist()
                    if flow is not None:
                        rec["flow_series"] = flow[pi].tolist()
                    if crit is not None:
                        rec["critical_ws_series"] = crit[pi].tolist()
                    if vel is not None:
                        rec["vel_channel_series"] = vel[pi].tolist()
                    if topw is not None:
                        rec["top_width_series"] = topw[pi].tolist()
                profiles_summary.append(rec)

            out["steady"] = {
                "profile_count": n_prof,
                "profile_names": profile_names,
                "xs_count": int(wse.shape[1]) if wse is not None and wse.ndim == 2 else 0,
                "xs_labels": xs_only if isinstance(xs_only, list) else [],
                "xs_attrs": xs_attrs,
                "profiles": profiles_summary,
                "overall_wse": _finite_stats(wse),
                "overall_flow": _finite_stats(flow),
            }

        elif has_unsteady:
            out["summary"] = h5.read_attrs("/Results/Unsteady/Summary")
            vol_acc = h5.read_attrs("/Results/Unsteady/Summary/Volume Accounting")
            if vol_acc:
                out["volume_conservation"] = vol_acc

            ts_base = "/Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series"
            times = h5.read_array(f"{ts_base}/Time")
            stamps = h5.read_array(f"{ts_base}/Time Date Stamp (ms)")
            if stamps is None:
                stamps = h5.read_array(f"{ts_base}/Time Date Stamp")
            t_list = times.tolist() if times is not None else []
            stamp_list = stamps if isinstance(stamps, list) else []

            # 1D Cross Sections
            xs_ts = f"{ts_base}/Cross Sections"
            if h5.exists(f"{xs_ts}/Water Surface"):
                wse = h5.read_array(f"{xs_ts}/Water Surface")
                flow = h5.read_array(f"{xs_ts}/Flow")
                vel = h5.read_array(f"{xs_ts}/Velocity Channel")
                xs_only = h5.read_array("/Results/Unsteady/Geometry Info/Cross Section Only")
                xs_attrs = h5.read_compound("/Results/Unsteady/Geometry Info/Cross Section Attributes")
                max_wse = h5.read_array("/Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Cross Sections/Maximum Water Surface")
                min_wse = h5.read_array("/Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Cross Sections/Minimum Water Surface")
                max_q = h5.read_array("/Results/Unsteady/Output/Output Blocks/Base Output/Summary Output/Cross Sections/Maximum Flow")
                u1d: dict[str, Any] = {
                    "timestep_count": int(wse.shape[0]) if wse is not None else 0,
                    "xs_count": int(wse.shape[1]) if wse is not None and wse.ndim == 2 else 0,
                    "time": t_list,
                    "time_stamps": stamp_list,
                    "xs_labels": xs_only if isinstance(xs_only, list) else [],
                    "xs_attrs": xs_attrs,
                    "wse_stats": _finite_stats(wse),
                    "flow_stats": _finite_stats(flow),
                    "velocity_stats": _finite_stats(vel),
                    "xs_max_wse": max_wse[0].tolist() if max_wse is not None and max_wse.ndim == 2 else (np.max(wse, axis=0).tolist() if wse is not None else []),
                    "xs_min_wse": min_wse[0].tolist() if min_wse is not None and min_wse.ndim == 2 else (np.min(wse, axis=0).tolist() if wse is not None else []),
                    "xs_final_wse": wse[-1].tolist() if wse is not None and wse.shape[0] > 0 else [],
                    "xs_max_flow": max_q[0].tolist() if max_q is not None and max_q.ndim == 2 else (np.max(flow, axis=0).tolist() if flow is not None else []),
                }
                if full_series:
                    u1d["wse_matrix"] = wse.tolist() if wse is not None else []
                    u1d["flow_matrix"] = flow.tolist() if flow is not None else []
                    if vel is not None:
                        u1d["vel_matrix"] = vel.tolist()
                else:
                    # Include compact hydrograph series for upstream (idx 0) & downstream (idx -1) XS
                    if wse is not None and wse.shape[1] > 0:
                        u1d["upstream_wse_series"] = wse[:, 0].tolist()
                        u1d["downstream_wse_series"] = wse[:, -1].tolist()
                    if flow is not None and flow.shape[1] > 0:
                        u1d["upstream_flow_series"] = flow[:, 0].tolist()
                        u1d["downstream_flow_series"] = flow[:, -1].tolist()
                out["unsteady_1d"] = u1d

            # Storage Areas
            sa_ts = f"{ts_base}/Storage Areas"
            if h5.exists(f"{sa_ts}/Water Surface"):
                sa_wse = h5.read_array(f"{sa_ts}/Water Surface")
                sa_flow = h5.read_array(f"{sa_ts}/Flow")
                sa_names = h5.read_array("/Results/Unsteady/Geometry Info/Storage Area(s)")
                out["storage_areas"] = {
                    "names": sa_names if isinstance(sa_names, list) else [],
                    "wse_stats": _finite_stats(sa_wse),
                    "flow_stats": _finite_stats(sa_flow),
                    "final_wse": sa_wse[-1].tolist() if sa_wse is not None and sa_wse.shape[0] > 0 else [],
                }
                if full_series and sa_wse is not None:
                    out["storage_areas"]["wse_matrix"] = sa_wse.tolist()

            # 2D Flow Areas
            areas_base = f"{ts_base}/2D Flow Areas"
            if h5.exists(areas_base):
                sed_base = "/Results/Unsteady/Output/Output Blocks/Sediment Bed/Unsteady Time Series"
                for area_name, kind in h5.list_children(areas_base):
                    if kind != "group":
                        continue
                    ag = f"{areas_base}/{area_name}"
                    wse_2d = h5.read_array(f"{ag}/Water Surface")
                    fvel_2d = h5.read_array(f"{ag}/Face Velocity")
                    geom = f"/Geometry/2D Flow Areas/{area_name}"
                    min_el = h5.read_array(f"{geom}/Cells Minimum Elevation")
                    vertices = h5.read_array(f"{geom}/Cells FacePoint Indexes")
                    # Exterior ghost cells have only the two endpoints of a boundary face.
                    # Preserve the HDF indices of every physical cell.
                    if wse_2d is not None and wse_2d.ndim == 2 and vertices is not None and vertices.ndim == 2:
                        physical = np.count_nonzero(vertices >= 0, axis=1) >= 3
                        count = int(physical.sum())
                        if count and physical[:count].all() and count <= wse_2d.shape[1] <= len(physical):
                            wse_2d = wse_2d[:, :count]
                            if min_el is not None:
                                min_el = min_el[:count]
                    bed_chg = h5.read_array(f"{sed_base}/2D Flow Areas/{area_name}/Cell Bed Change")
                    bed_times = h5.read_array(f"{sed_base}/Time")
                    depth_2d = None
                    wet_counts: list[int | None] = []
                    if wse_2d is not None and min_el is not None and wse_2d.ndim == 2:
                        try:
                            minimum = _minimum_bed_changes(h5, sed_base, area_name, wse_2d.shape[1])
                        except ValueError:
                            minimum = np.empty((0, 0))
                        change = minimum if minimum is not None else bed_chg
                        depth_2d = _depth_series(wse_2d, min_el, times, change, bed_times)
                        wet_counts = [int(np.count_nonzero(row > 0)) if np.isfinite(row).any() else None
                                      for row in depth_2d]
                    depth_stats = _finite_stats(depth_2d) if depth_2d is not None else None
                    comp_vol = h5.read_array(f"{ag}/Computations/Volume")
                    comp_err = h5.read_array(f"{ag}/Computations/Volume Error")
                    area_rec: dict[str, Any] = {
                        "name": area_name,
                        "timestep_count": int(wse_2d.shape[0]) if wse_2d is not None else 0,
                        "cell_count": int(wse_2d.shape[1]) if wse_2d is not None and wse_2d.ndim == 2 else 0,
                        "time": t_list,
                        "time_stamps": stamp_list,
                        "wse_stats": _finite_stats(wse_2d),
                        "depth_stats": depth_stats,
                        "max_depth": depth_stats["max"] if depth_stats else None,
                        "face_velocity_stats": _finite_stats(fvel_2d),
                        "wet_cell_counts": wet_counts,
                        "final_volume": float(comp_vol[-1, 0]) if comp_vol is not None and comp_vol.size else None,
                        "final_volume_error": float(comp_err[-1, 0]) if comp_err is not None and comp_err.size else None,
                        "bed_change_stats": _finite_stats(bed_chg) if bed_chg is not None else None,
                    }
                    if full_series and wse_2d is not None:
                        if depth_2d is not None:
                            # A dry cell records terrain elevation in the water surface array.
                            # Preserve raw values for queries, but exclude dry land from water levels.
                            area_rec["wet_wse_stats"] = _finite_stats(np.where(depth_2d == 0, np.nan, wse_2d))
                        area_rec["wse_matrix"] = wse_2d.tolist()
                        if min_el is not None:
                            area_rec["min_elev"] = min_el.tolist()
                        if bed_chg is not None:
                            area_rec["bed_change_matrix"] = bed_chg.tolist()
                    out["unsteady_2d"].append(area_rec)

            # Pipe Networks
            pipes_base = f"{ts_base}/Pipe Networks"
            if h5.exists(pipes_base):
                for net_name, kind in h5.list_children(pipes_base):
                    if kind != "group":
                        continue
                    ng = f"{pipes_base}/{net_name}"
                    nwse = h5.read_array(f"{ng}/Nodes/Water Surface")
                    ndep = h5.read_array(f"{ng}/Nodes/Depth")
                    qin = h5.read_array(f"{ng}/Nodes/Top + Side Inlet Flow")
                    qds = h5.read_array(f"{ng}/Pipes/Pipe Flow DS")
                    qus = h5.read_array(f"{ng}/Pipes/Pipe Flow US")
                    pacc = h5.read_attrs(f"/Results/Unsteady/Summary/Volume Accounting/Volume Accounting Pipe Networks/{net_name}")
                    out["pipe_networks"].append(
                        {
                            "name": net_name,
                            "node_count": int(nwse.shape[1]) if nwse is not None and nwse.ndim == 2 else 0,
                            "pipe_count": int(qds.shape[1]) if qds is not None and qds.ndim == 2 else 0,
                            "timestep_count": int(nwse.shape[0]) if nwse is not None else 0,
                            "node_wse_stats": _finite_stats(nwse),
                            "node_depth_stats": _finite_stats(ndep),
                            "inlet_flow_stats": _finite_stats(qin),
                            "pipe_flow_ds_stats": _finite_stats(qds),
                            "pipe_flow_us_stats": _finite_stats(qus),
                            "volume_accounting": pacc,
                        }
                    )

            # Sediment Accounting
            sed_acc = h5.read_attrs("/Results/Unsteady/Summary/Sediment Accounting")
            if sed_acc:
                out["sediment_bed"] = sed_acc

            if out["unsteady_2d"] and out["sediment_bed"]:
                out["mode"] = "unsteadysed"
            elif out["pipe_networks"] and out["unsteady_2d"]:
                out["mode"] = "unsteady_2d_pipes"
            elif out["unsteady_2d"]:
                out["mode"] = "unsteady_2d"
            elif out["unsteady_1d"]:
                out["mode"] = "unsteady_1d"
            else:
                out["mode"] = "unsteady"

        elif h5.exists("/Results/Sediment") or h5.exists("/Results/QuasiUnsteady"):
            out["mode"] = "quasised"
            out["summary"] = h5.read_attrs("/Results")
        else:
            out["mode"] = "preprocessed_or_empty"
            out["top_groups"] = [n for n, _ in h5.list_children("/")]

    return out


def inspect_results(target: Path | str, plan: str | None = None) -> dict[str, Any]:
    """Public summary helper for `ras-cli inspect results`."""
    return extract_results_bundle(target, plan=plan, full_series=False)
