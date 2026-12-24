"""Interactive HTML5/Canvas2D result snapshot builder, exporter, and HTTP host."""

from __future__ import annotations

import json
import math
import re
import threading
import webbrowser
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

import numpy as np

from .dss_cmd import dss_read_viewer_bundle
from .envelope import EXIT_NOT_FOUND, EXIT_VALIDATION, RasCliError, sanitize_json
from .hdf5_io import RasHdf5File
from .inspect_cmd import _minimum_bed_changes, extract_results_bundle, inspect_geom, inspect_project
from .parsers import find_project_file, is_hecras_prj

TEMPLATE_PATH = Path(__file__).resolve().parent / "viewer" / "template.html"
DSS_TEMPLATE_PATH = Path(__file__).resolve().parent / "viewer" / "dss_template.html"
BASE_TS = "/Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series"
SEDIMENT_TS = "/Results/Unsteady/Output/Output Blocks/Sediment Bed/Unsteady Time Series"
MAX_FRAMES = 80
DEFAULT_DSS_MAX_RECORDS = 50


def is_dss_target(target: Path | str) -> bool:
    """Return True when target path points to a HEC-DSS file (.dss)."""
    return Path(target).suffix.lower() == ".dss"


def _finite(value: Any, decimals: int | None = 4) -> float | None:
    try:
        number = float(value)
    except (TypeError, ValueError, OverflowError):
        return None
    if not math.isfinite(number) or abs(number) > 1e20:
        return None
    return number if decimals is None else round(number, decimals)


def _stamp_key(value: Any) -> tuple[str, str] | None:
    """Normalize calendar stamps; unknown stamp formats match only identical text."""
    if isinstance(value, bytes):
        value = value.decode("utf-8", errors="replace")
    stamp = str(value).strip().strip("\x00") if value is not None else ""
    if not stamp:
        return None
    stamp = re.sub(r"\s+\.(\d+)$", r".\1", stamp)
    try:
        dt = datetime.fromisoformat(stamp.replace("Z", "+00:00"))
    except ValueError:
        match = re.fullmatch(r"(\d{1,2})([A-Za-z]{3})(\d{4})\s+(\d{2}):(\d{2})(?::(\d{2})(?:[.:](\d{1,6}))?)?", stamp)
        if not match:
            return ("stamp", stamp)
        day, month, year, hour, minute, second, fraction = match.groups()
        months = ("jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec")
        try:
            h, m, s = int(hour), int(minute), int(second or 0)
            microsecond = int((fraction or "").ljust(6, "0"))
            if h > 24 or (h == 24 and (m or s or microsecond)):
                return ("stamp", stamp)
            dt = datetime(int(year), months.index(month.lower()) + 1, int(day), 0 if h == 24 else h, m, s, microsecond)
            if h == 24:
                dt += timedelta(days=1)
        except ValueError:
            return ("stamp", stamp)
    # A zone-free HEC-RAS clock must not be assumed to be UTC.
    if dt.tzinfo is not None:
        return ("utc", dt.astimezone(timezone.utc).isoformat())
    return ("calendar", dt.isoformat())


def _axis_rows(record: dict[str, Any], count: int, *, numeric: bool = True) -> list[Any]:
    stamps, times = record.get("time_stamps") or [], record.get("time") or []
    keys = []
    for i in range(count):
        key = _stamp_key(stamps[i]) if i < len(stamps) else None
        if key is None and numeric and i < len(times):
            time = _finite(times[i], 12)
            if time is not None:
                # Preserve the actual numeric coordinate, not a rounded display value.
                key = ("time", float(times[i]))
        keys.append(key)
    return keys


def _unique_axis(keys: list[Any], source: str, diagnostics: list[dict[str, str]]) -> dict[Any, int]:
    mapping, duplicates = {}, set()
    for i, key in enumerate(keys):
        if key is None:
            continue
        if key in mapping:
            duplicates.add(key)
        mapping[key] = i
    for key in duplicates:
        del mapping[key]
    if duplicates or any(key is None for key in keys):
        diagnostics.append({"code": "UNVERIFIED_TIME_ROWS", "source": source,
                            "message": f"{len(duplicates)} duplicate time coordinates; {keys.count(None)} rows without a time coordinate. These rows are not displayed."})
    return mapping


def _build_timeline(sources: list[tuple[str, dict[str, Any], int]], diagnostics: list[dict[str, str]]) -> tuple[dict[str, Any], dict[str, list[int | None]]]:
    axes = {name: _axis_rows(record, count) for name, record, count in sources}
    # Base Output sources share one numeric clock. Use only exact, unambiguous
    # numeric/stamp pairs to bridge a source with missing calendar stamps.
    anchors: dict[float, set[Any]] = {}
    for name, record, _ in sources:
        for value, key in zip(record.get("time") or [], axes[name]):
            if key and key[0] != "time" and _finite(value, 12) is not None:
                anchors.setdefault(float(value), set()).add(key)
    for keys in axes.values():
        for i, key in enumerate(keys):
            if key and key[0] == "time" and len(anchors.get(key[1], set())) == 1:
                keys[i] = next(iter(anchors[key[1]]))
    maps = {name: _unique_axis(axes[name], name, diagnostics) for name, _, _ in sources}
    union = list(dict.fromkeys(key for mapping in maps.values() for key in mapping))
    kinds = {key[0] for key in union}
    if len(kinds) == 1 and "stamp" not in kinds:
        union.sort(key=lambda key: key[1])
    elif union:
        diagnostics.append({"code": "TIME_ORDER_UNVERIFIED", "source": "timeline",
                            "message": "Time formats are not all comparable; original source order is retained. Only exact coordinates match."})
    n = len(union)
    selected = list(range(n)) if n <= MAX_FRAMES else [i * (n - 1) // (MAX_FRAMES - 1) for i in range(MAX_FRAMES)]
    keys = [union[i] for i in selected]
    indices = {name: [mapping.get(key) for key in keys] for name, mapping in maps.items()}
    frames = [{"axis": key[0], "value": key[1],
               "label": f"计算时刻 {key[1]:g}（单位未注明）" if key[0] == "time" else key[1]} for key in keys]
    plot_values = []
    if len(kinds) == 1 and kinds <= {"time", "calendar", "utc"}:
        for key in keys:
            plot_values.append(key[1] if key[0] == "time" else (datetime.fromisoformat(key[1]) - datetime(1970, 1, 1, tzinfo=timezone.utc if key[0] == "utc" else None)).total_seconds())
    timeline = {"kind": "unsteady", "frames": frames, "plot_values": plot_values,
                "original_count": n, "displayed_count": len(keys), "max_frames": MAX_FRAMES,
                "selected_indices": selected, "sampling": "One shared union of verified hydraulic time coordinates; evenly selected indices including endpoints, at most 80 frames.",
                "matching": "Exact time/stamp matches only; no interpolation, nearest-time substitution, or row-number alignment.",
                "sources": [{"name": name, "original_rows": count, "selected_source_indices": indices[name],
                             "missing_frames": indices[name].count(None)} for name, _, count in sources]}
    if n > MAX_FRAMES:
        diagnostics.append({"code": "TIME_DOWNSAMPLED", "source": "timeline", "message": f"Showing {len(keys)} of {n} shared time coordinates; intermediate frames are omitted."})
    return timeline, indices


def _time_identity(h5: RasHdf5File, base: str) -> tuple[str, str] | None:
    """Numeric clocks across output blocks need explicit common units and origin."""
    attrs = {str(k).lower(): str(v).strip() for k, v in h5.read_attrs(f"{base}/Time").items()}
    unit = attrs.get("units") or attrs.get("unit")
    origin = attrs.get("time origin") or attrs.get("origin") or attrs.get("start date")
    if not unit:
        return None
    embedded = re.fullmatch(r"(seconds?|minutes?|hours?|days?)\s+since\s+(.+)", unit, re.I)
    if embedded:
        unit, origin = embedded.groups()
    unit = unit.lower().rstrip("s")
    epoch = _stamp_key(origin)
    if unit not in {"second", "minute", "hour", "day"} or not epoch or epoch[0] not in {"calendar", "utc"}:
        return None
    return (unit, str(epoch))


def _read_2d_velocity_series(hdf_path: Path, name: str) -> list[Any] | None:
    """Read optional 2D cell velocity matrix from Base Output if present; return None otherwise."""
    try:
        with RasHdf5File(hdf_path, readonly=True) as h5:
            for rel in (
                f"{BASE_TS}/2D Flow Areas/{name}/Cell Velocity",
                f"{BASE_TS}/2D Flow Areas/{name}/Cell Velocity Magnitude",
            ):
                mat = h5.read_array(rel)
                if mat is not None:
                    return mat.tolist()
            vx = h5.read_array(f"{BASE_TS}/2D Flow Areas/{name}/Cell Velocity - Velocity X")
            vy = h5.read_array(f"{BASE_TS}/2D Flow Areas/{name}/Cell Velocity - Velocity Y")
            if vx is not None and vy is not None:
                ax = np.asarray(vx, dtype=float)
                ay = np.asarray(vy, dtype=float)
                if ax.shape == ay.shape and ax.ndim == 2:
                    return np.hypot(ax, ay).tolist()
    except Exception:
        return None
    return None


def _read_sediment_series(hdf_path: Path, name: str, cells: int) -> dict[str, Any]:
    """Read the bed matrix and its own output-block axis, never the hydro axis."""
    with RasHdf5File(hdf_path, readonly=True) as h5:
        matrix = h5.read_array(f"{SEDIMENT_TS}/2D Flow Areas/{name}/Cell Bed Change")
        minimum = _minimum_bed_changes(h5, SEDIMENT_TS, name, cells)
        times = h5.read_array(f"{SEDIMENT_TS}/Time")
        stamps = h5.read_array(f"{SEDIMENT_TS}/Time Date Stamp (ms)")
        if stamps is None:
            stamps = h5.read_array(f"{SEDIMENT_TS}/Time Date Stamp")
        identity = _time_identity(h5, SEDIMENT_TS)
        hydro_identity = _time_identity(h5, BASE_TS)
    def values(array: Any) -> list[Any]:
        return np.asarray(array).reshape(-1).tolist() if array is not None else []
    return {"matrix": matrix, "minimum": minimum,
            "time": values(times), "time_stamps": values(stamps),
            "numeric_verified": identity is not None and identity == hydro_identity}


def _align_bed(sediment: dict[str, Any], hydro: dict[str, Any], timeline: dict[str, Any],
               nc: int, source: str, diagnostics: list[dict[str, str]]) -> tuple[Any, dict[str, Any]]:
    matrix = sediment.get("matrix")
    if matrix is None or len(matrix) == 0:
        return None, {"status": "unavailable", "reason": "No Sediment Bed / Cell Bed Change dataset; unavailable is not zero."}
    keys = _axis_rows(sediment, len(matrix), numeric=bool(sediment.get("numeric_verified")))
    # If the numeric clocks have explicit matching metadata, exact hydro pairs
    # can translate sediment Time to the calendar keys displayed on the page.
    if sediment.get("numeric_verified"):
        anchors: dict[float, set[Any]] = {}
        hkeys = _axis_rows(hydro, max(len(hydro.get("time") or []), len(hydro.get("time_stamps") or [])))
        for value, key in zip(hydro.get("time") or [], hkeys):
            if _finite(value, 12) is not None and key is not None:
                anchors.setdefault(float(value), set()).add(key)
        keys = [next(iter(anchors[key[1]])) if key and key[0] == "time" and len(anchors.get(key[1], set())) == 1 else key for key in keys]
    mapping = _unique_axis(keys, source, diagnostics)
    if not mapping:
        reason = "Sediment Bed has no verifiable time axis (calendar stamps or explicit common numeric units/origin required); bed change disabled."
        diagnostics.append({"code": "BED_TIME_UNVERIFIED", "source": source, "message": reason})
        return None, {"status": "disabled", "reason": reason}
    rows = []
    for frame in timeline["frames"]:
        index = mapping.get((frame["axis"], frame["value"]))
        row = matrix[index] if index is not None else []
        # Keep bed-change precision: rounding a small nonzero change to zero
        # would make the availability/zero distinction misleading.
        rows.append([_finite(row[i], None) if i < len(row) else None for i in range(nc)])
    available = sum(any(v is not None for v in row) for row in rows)
    missing = len(rows) - available
    missing_values = sum(v is None for row in rows for v in row)
    if missing_values:
        diagnostics.append({"code": "BED_TIME_MISSING", "source": source, "message": f"No bed-change values at {missing}/{len(rows)} displayed hydraulic times; {missing_values} null cell/frame values retained."})
    return rows, {"status": "available" if available else "no_matching_values", "original_rows": len(matrix),
                  "matched_frames": available, "missing_frames": missing, "missing_values": missing_values,
                  "reason": "Exact Sediment Bed time matches only; zero is a measured value, null is unavailable."}


def _cell_series(matrix: list[Any], indices: list[int | None], column: int, decimals: int = 4) -> list[Any]:
    return [_finite(matrix[i][column], decimals) if i is not None and i < len(matrix) and column < len(matrix[i]) else None for i in indices]


def _round_list(arr: np.ndarray | list[Any] | None, decimals: int = 3) -> list[Any]:
    if arr is None:
        return []
    out: list[Any] = []
    seq = arr.tolist() if hasattr(arr, "tolist") else arr
    for v in seq:
        if isinstance(v, (int, float)):
            if math.isnan(v) or math.isinf(v) or abs(v) > 1e20:
                out.append(None)
            else:
                out.append(round(float(v), decimals))
        else:
            out.append(v)
    return out


def _round_2d(mat: Any, decimals: int = 3) -> list[list[Any]]:
    if not mat:
        return []
    arr = np.asarray(mat, dtype=float)
    if arr.ndim != 2:
        return []
    out: list[list[Any]] = []
    for r in range(arr.shape[0]):
        row = []
        for c in range(arr.shape[1]):
            v = float(arr[r, c])
            row.append(None if (math.isnan(v) or math.isinf(v) or abs(v) > 1e20) else round(v, decimals))
        out.append(row)
    return out


def _read_2d_mesh_details(hdf_path: Path, area_name: str) -> dict[str, Any]:
    """Read cell centroids, cell polygons, minimum elevation, and perimeter from HDF5."""
    out: dict[str, Any] = {"cx": [], "cy": [], "cell_polys": [], "min_elev": [], "perimeter": [], "cell_dx": 10.0}
    with RasHdf5File(hdf_path, readonly=True) as h5:
        base = f"/Geometry/2D Flow Areas/{area_name}"
        if not h5.exists(base):
            return out
        centers = h5.read_array(f"{base}/Cells Center Coordinate")
        min_el = h5.read_array(f"{base}/Cells Minimum Elevation")
        fp_coords = h5.read_array(f"{base}/FacePoints Coordinate")
        c_fp_idx = h5.read_array(f"{base}/Cells FacePoint Indexes")
        perim = h5.read_array(f"{base}/Perimeter")
        if centers is not None and centers.ndim == 2:
            out["cx"] = [round(float(centers[i, 0]), 3) for i in range(centers.shape[0])]
            out["cy"] = [round(float(centers[i, 1]), 3) for i in range(centers.shape[0])]
        if min_el is not None:
            out["min_elev"] = [_finite(value, None) for value in min_el]
        if perim is not None and perim.ndim == 2:
            out["perimeter"] = [[round(float(perim[i, 0]), 3), round(float(perim[i, 1]), 3)] for i in range(perim.shape[0])]
        if fp_coords is not None and c_fp_idx is not None and c_fp_idx.shape[0] <= 12000:
            polys: list[list[list[float]]] = []
            n_fp = fp_coords.shape[0]
            for ci in range(c_fp_idx.shape[0]):
                ring: list[list[float]] = []
                for vi in c_fp_idx[ci]:
                    idx = int(vi)
                    if 0 <= idx < n_fp:
                        ring.append([round(float(fp_coords[idx, 0]), 3), round(float(fp_coords[idx, 1]), 3)])
                polys.append(ring)
            out["cell_polys"] = polys
    return out


def _resolve_hdf_units(target_path: Path, hdf_path: Path | None) -> tuple[str, str]:
    """Read unit system from HDF root attribute or adjacent same-stem .prj."""
    units = "Unknown"
    source = "unverified"
    prj_dir = target_path if target_path.is_dir() else target_path.parent
    named = hdf_path if target_path.is_dir() and hdf_path is not None else target_path
    stem = re.sub(r"\.p\d{2}(?:\.tmp)?\.hdf$", "", named.name, flags=re.I)
    if stem == named.name:
        stem = named.stem if not named.is_dir() else named.name
    cand_prj = find_project_file(prj_dir, stem, "prj")
    if cand_prj is not None and is_hecras_prj(cand_prj):
        try:
            u = (inspect_project(cand_prj).get("project") or {}).get("units")
            if u:
                units, source = str(u), "project"
        except Exception:
            pass
    if hdf_path is not None and hdf_path.is_file():
        try:
            with RasHdf5File(hdf_path, readonly=True) as h5:
                hdf_units = h5.read_attrs("/").get("Units System")
            if hdf_units:
                units, source = str(hdf_units), "HDF root Units System"
        except Exception:
            pass
    return units, source


def _normalize_length_unit(units: str) -> str:
    low = units.strip().lower()
    if low in {"si", "si units", "metric"}:
        return "m"
    if low in {"english", "us customary"}:
        return "ft"
    return "unverified"


def _build_1d_comparison(
    compare_target: Path | str,
    primary_xs: list[dict[str, Any]],
    timeline: dict[str, Any],
    timestamps: list[str],
    length_unit: str,
    diagnostics: list[dict[str, str]],
) -> dict[str, Any]:
    """Extract and align a comparison/baseline 1D longitudinal profile against the primary payload."""
    cpath = Path(compare_target)
    if not cpath.exists():
        raise RasCliError("COMPARE_TARGET_NOT_FOUND", f"Comparison target not found: {cpath}", exit_code=EXIT_NOT_FOUND)

    cmp_bundle = extract_results_bundle(cpath, plan=None, full_series=True)
    cmp_hdf = Path(cmp_bundle["hdf_path"]) if cmp_bundle.get("hdf_path") else (cpath if cpath.suffix.lower() == ".hdf" else None)
    cmp_units, cmp_unit_source = _resolve_hdf_units(cpath, cmp_hdf)
    cmp_length_unit = _normalize_length_unit(cmp_units)
    if length_unit != "unverified" and cmp_length_unit != "unverified" and length_unit != cmp_length_unit:
        diagnostics.append(
            {
                "code": "COMPARE_UNIT_MISMATCH",
                "source": str(cpath),
                "message": f"Comparison units ({cmp_length_unit}) differ from primary units ({length_unit}); overlaid without implicit unit conversion.",
            }
        )

    cmp_geom_xs: list[dict[str, Any]] = []
    try:
        cmp_geom = inspect_geom(cmp_hdf or cpath, include_points=False)
        cmp_geom_xs = cmp_geom.get("cross_sections") or []
    except Exception:
        pass

    n_xs = len(primary_xs)
    n_t = len(timestamps)
    cmp_steady = cmp_bundle.get("steady")
    cmp_u1d = cmp_bundle.get("unsteady_1d")
    kind = timeline.get("kind")

    cmp_xs_records: list[dict[str, Any]] = []
    all_diffs: list[float] = []
    missing_points = 0
    peak_abs_by_t: list[float | None] = [None] * n_t

    if kind == "steady_profiles" and cmp_steady:
        cmp_profs = cmp_steady.get("profiles") or []
        cmp_names = list(cmp_steady.get("profile_names") or [f"Profile {i + 1}" for i in range(len(cmp_profs))])
        name_to_idx: dict[str, int] = {}
        dup_names: set[str] = set()
        for i, nm in enumerate(cmp_names):
            if nm in name_to_idx:
                dup_names.add(nm)
            name_to_idx[nm] = i
        for nm in dup_names:
            del name_to_idx[nm]

        use_name_map = bool(timestamps) and all(nm in name_to_idx for nm in timestamps)
        sel_indices = timeline.get("selected_indices") or list(range(n_t))
        cmp_frame_idx = [
            name_to_idx[nm] if use_name_map else (sel_indices[ti] if ti < len(sel_indices) and sel_indices[ti] < len(cmp_profs) else None)
            for ti, nm in enumerate(timestamps)
        ]
        cmp_xs_count = cmp_steady.get("xs_count") or (len(cmp_profs[0].get("wse_series") or []) if cmp_profs else 0)
        if n_xs and cmp_xs_count != n_xs:
            diagnostics.append(
                {
                    "code": "COMPARE_XS_COUNT_MISMATCH",
                    "source": str(cpath),
                    "message": f"Comparison has {cmp_xs_count} cross sections vs primary {n_xs}; overlapping indices retained.",
                }
            )
        for xi, pxs in enumerate(primary_xs):
            w_by_t: list[float | None] = []
            e_by_t: list[float | None] = []
            q_by_t: list[float | None] = []
            for ci in cmp_frame_idx:
                if ci is not None and ci < len(cmp_profs):
                    prof = cmp_profs[ci]
                    ws = prof.get("wse_series") or []
                    eg = prof.get("egl_series") or []
                    fl = prof.get("flow_series") or []
                    w_by_t.append(_finite(ws[xi], 4) if xi < len(ws) else None)
                    e_by_t.append(_finite(eg[xi], 4) if xi < len(eg) else None)
                    q_by_t.append(_finite(fl[xi], 3) if xi < len(fl) else None)
                else:
                    w_by_t.append(None)
                    e_by_t.append(None)
                    q_by_t.append(None)
            cmp_min_el = cmp_geom_xs[xi].get("min_elev") if xi < len(cmp_geom_xs) else pxs.get("min_elev")
            cmp_xs_records.append(
                {
                    "index": xi,
                    "rs": pxs["rs"],
                    "min_elev": _finite(cmp_min_el, 4),
                    "wse_by_t": w_by_t,
                    "egl_by_t": e_by_t,
                    "flow_by_t": q_by_t,
                }
            )
    elif kind == "unsteady" and cmp_u1d:
        wmat = cmp_u1d.get("wse_matrix") or []
        qmat = cmp_u1d.get("flow_matrix") or []
        cmp_rows = max(len(wmat), len(qmat))
        cmp_keys = _axis_rows(cmp_u1d, cmp_rows)
        cmp_map = _unique_axis(cmp_keys, "compare_1D", diagnostics)
        sel_cmp_idx = [cmp_map.get((frame["axis"], frame["value"])) for frame in timeline.get("frames") or []]
        if any(idx is None for idx in sel_cmp_idx):
            diagnostics.append(
                {
                    "code": "COMPARE_TIME_MISSING",
                    "source": str(cpath),
                    "message": f"Comparison 1D missing {sel_cmp_idx.count(None)}/{len(sel_cmp_idx)} displayed timestamps; null values retained.",
                }
            )
        cmp_xs_count = cmp_u1d.get("xs_count") or (len(wmat[0]) if wmat else 0)
        if n_xs and cmp_xs_count != n_xs:
            diagnostics.append(
                {
                    "code": "COMPARE_XS_COUNT_MISMATCH",
                    "source": str(cpath),
                    "message": f"Comparison has {cmp_xs_count} cross sections vs primary {n_xs}; overlapping indices retained.",
                }
            )
        for xi, pxs in enumerate(primary_xs):
            cmp_min_el = cmp_geom_xs[xi].get("min_elev") if xi < len(cmp_geom_xs) else pxs.get("min_elev")
            cmp_xs_records.append(
                {
                    "index": xi,
                    "rs": pxs["rs"],
                    "min_elev": _finite(cmp_min_el, 4),
                    "wse_by_t": _cell_series(wmat, sel_cmp_idx, xi),
                    "egl_by_t": [None] * n_t,
                    "flow_by_t": _cell_series(qmat, sel_cmp_idx, xi, 3),
                }
            )
    else:
        diagnostics.append(
            {
                "code": "COMPARE_1D_UNAVAILABLE",
                "source": str(cpath),
                "message": "Comparison target has no compatible 1D profile data matching the primary timeline.",
            }
        )
        for xi, pxs in enumerate(primary_xs):
            cmp_xs_records.append(
                {
                    "index": xi,
                    "rs": pxs["rs"],
                    "min_elev": pxs.get("min_elev"),
                    "wse_by_t": [None] * n_t,
                    "egl_by_t": [None] * n_t,
                    "flow_by_t": [None] * n_t,
                }
            )

    diff_unit = "mm" if length_unit == "m" else "ft" if length_unit == "ft" else "unverified"
    diff_scale = 1000.0 if length_unit == "m" else 1.0

    for xi, (pxs, cxs) in enumerate(zip(primary_xs, cmp_xs_records)):
        diffs: list[float | None] = []
        pw_list = pxs.get("wse_by_t") or []
        cw_list = cxs.get("wse_by_t") or []
        for ti in range(n_t):
            pw = pw_list[ti] if ti < len(pw_list) else None
            cw = cw_list[ti] if ti < len(cw_list) else None
            if pw is not None and cw is not None:
                d = round(float(pw) - float(cw), 6)
                diffs.append(d)
                all_diffs.append(d)
                cur = peak_abs_by_t[ti]
                if cur is None or abs(d) > cur:
                    peak_abs_by_t[ti] = round(abs(d), 6)
            else:
                diffs.append(None)
                missing_points += 1
        cxs["wse_diff_by_t"] = diffs

    if all_diffs:
        peak_signed = max(all_diffs, key=lambda v: abs(v))
        peak_abs = round(abs(peak_signed), 6)
        peak_signed_r = round(peak_signed, 6)
        rmse = round(math.sqrt(sum(d * d for d in all_diffs) / len(all_diffs)), 6)
        mean_bias = round(sum(all_diffs) / len(all_diffs), 6)
        peak_abs_disp = round(peak_abs * diff_scale, 3)
        peak_signed_disp = round(peak_signed_r * diff_scale, 3)
    else:
        peak_abs = None
        peak_signed_r = None
        rmse = None
        mean_bias = None
        peak_abs_disp = None
        peak_signed_disp = None

    return {
        "target": str(cpath.resolve()),
        "hdf_path": str(cmp_hdf.resolve()) if cmp_hdf else None,
        "label": cpath.name,
        "mode": cmp_bundle.get("mode"),
        "units": cmp_units,
        "unit_source": cmp_unit_source,
        "length_unit": cmp_length_unit,
        "diff_convention": "primary - compare",
        "diff_unit": diff_unit,
        "diff_scale": diff_scale,
        "cross_sections": cmp_xs_records,
        "statistics": {
            "matched_points": len(all_diffs),
            "missing_points": missing_points,
            "peak_abs_diff": peak_abs,
            "peak_signed_diff": peak_signed_r,
            "peak_abs_diff_display": peak_abs_disp,
            "peak_signed_diff_display": peak_signed_disp,
            "rmse": rmse,
            "mean_bias": mean_bias,
            "peak_abs_by_t": peak_abs_by_t,
        },
    }


def build_view_payload(
    target: Path | str,
    plan: str | None = None,
    *,
    compare_hdf: Path | str | None = None,
) -> dict[str, Any]:
    """Assemble lightweight complete geometry + hydraulic results payload for HTML5 Canvas2D viewer."""
    tpath = Path(target)
    if not tpath.exists():
        raise RasCliError("TARGET_NOT_FOUND", f"View target not found: {tpath}", exit_code=EXIT_NOT_FOUND)

    bundle = extract_results_bundle(tpath, plan=plan, full_series=True)
    hdf_path = Path(bundle["hdf_path"]) if bundle.get("hdf_path") else None

    diagnostics: list[dict[str, str]] = []
    prj_info: dict[str, Any] = {}
    geom_info: dict[str, Any] = {}
    prj_dir = tpath if tpath.is_dir() else tpath.parent
    named_target = hdf_path if tpath.is_dir() and hdf_path is not None else tpath
    stem = re.sub(r"\.p\d{2}(?:\.tmp)?\.hdf$", "", named_target.name, flags=re.I)
    if stem == named_target.name:
        stem = named_target.stem if not named_target.is_dir() else named_target.name
    cand_prj = find_project_file(prj_dir, stem, "prj")
    binding = "exact_stem"
    if cand_prj is None or not is_hecras_prj(cand_prj):
        prjs = [p for p in prj_dir.iterdir() if is_hecras_prj(p)]
        cand_prj = prjs[0] if len(prjs) == 1 else None
        binding = "single_ras_project" if cand_prj is not None else "unbound"
        if cand_prj is not None:
            diagnostics.append({"code": "PROJECT_BINDING_FALLBACK", "source": str(prj_dir),
                                "message": f"No same-stem RAS project for {stem}; binding the only valid RAS project: {cand_prj.name}."})
        else:
            diagnostics.append({"code": "PROJECT_NOT_BOUND", "source": str(prj_dir),
                                "message": f"No same-stem RAS project for {stem}; found {len(prjs)} valid RAS projects. Adjacent project geometry and units are not bound."})

    if cand_prj is not None:
        try:
            prj_info = inspect_project(cand_prj)
        except Exception as exc:
            diagnostics.append({"code": "PROJECT_READ_FAILED", "source": str(cand_prj), "message": str(exc)})
        try:
            geom_info = inspect_geom(cand_prj, plan=bundle.get("plan_ext") or plan, include_points=True)
        except Exception as exc:
            diagnostics.append({"code": "GEOMETRY_READ_FAILED", "source": str(cand_prj), "message": str(exc)})
    if not geom_info and hdf_path is not None and hdf_path.is_file():
        try:
            geom_info = inspect_geom(hdf_path, include_points=True)
        except Exception as exc:
            diagnostics.append({"code": "GEOMETRY_READ_FAILED", "source": str(hdf_path), "message": str(exc)})

    title = (prj_info.get("project") or {}).get("title") or stem
    units = (prj_info.get("project") or {}).get("units") or "Unknown"
    unit_source = "project" if units != "Unknown" else "unverified"
    if hdf_path is not None and hdf_path.is_file():
        try:
            with RasHdf5File(hdf_path, readonly=True) as h5:
                hdf_units = h5.read_attrs("/").get("Units System")
            if hdf_units:
                units, unit_source = str(hdf_units), "HDF root Units System"
        except Exception as exc:
            diagnostics.append({"code": "UNITS_READ_FAILED", "source": str(hdf_path), "message": str(exc)})
    normalized_units = units.lower()
    length_unit = "m" if normalized_units in {"si", "si units", "metric"} else "ft" if normalized_units in {"english", "us customary"} else "unverified"
    flow_unit = "m3/s" if length_unit == "m" else "ft3/s" if length_unit == "ft" else "unverified"
    vel_unit = "m/s" if length_unit == "m" else "ft/s" if length_unit == "ft" else "unverified"

    # Build unified timestamps list + Cross-Section series + 2D area series
    timestamps: list[str] = []
    xs_records: list[dict[str, Any]] = []
    areas_2d: list[dict[str, Any]] = []
    storage_areas: list[dict[str, Any]] = []
    pipe_nets: list[dict[str, Any]] = []
    reaches = geom_info.get("reaches") or []

    # Prepare XS geometry base lookup
    geom_xs = geom_info.get("cross_sections") or []
    steady = bundle.get("steady")
    u1d = bundle.get("unsteady_1d")
    u2d_list = bundle.get("unsteady_2d") or []
    sources = []
    if u1d:
        sources.append(("1D", u1d, max(len(u1d.get("wse_matrix") or []), len(u1d.get("flow_matrix") or []))))
    sources.extend((f"2D:{area['name']}", area, len(area.get("wse_matrix") or [])) for area in u2d_list)
    timeline, source_indices = _build_timeline(sources, diagnostics)
    timestamps = [frame["label"] for frame in timeline["frames"]]

    if steady and not sources:
        timestamps = list(steady.get("profile_names") or [f"Profile {i+1}" for i in range(steady["profile_count"])])
        profs = steady.get("profiles") or []
        n_t = len(profs)
        count = max(n_t, len(timestamps))
        selected = list(range(count)) if count <= MAX_FRAMES else [i * (count - 1) // (MAX_FRAMES - 1) for i in range(MAX_FRAMES)]
        timestamps = [timestamps[i] if i < len(timestamps) else f"Profile {i+1}" for i in selected]
        timeline = {"kind": "steady_profiles", "original_count": count, "displayed_count": len(selected),
                    "max_frames": MAX_FRAMES, "selected_indices": selected, "frames": [], "sources": [],
                    "sampling": "Shared profile selection, at most 80; steady profiles are not elapsed time.",
                    "matching": "Profile names only; these are not timestamps."}
        for xi, gx in enumerate(geom_xs):
            wse_by_t = [_finite(profs[ti].get("wse_series", [])[xi], 4) if (ti < n_t and xi < len(profs[ti].get("wse_series") or [])) else None for ti in selected]
            egl_by_t = [_finite(profs[ti].get("egl_series", [])[xi], 4) if (ti < n_t and xi < len(profs[ti].get("egl_series") or [])) else None for ti in selected]
            flow_by_t = [_finite(profs[ti].get("flow_series", [])[xi], 3) if (ti < n_t and xi < len(profs[ti].get("flow_series") or [])) else None for ti in selected]
            vel_by_t = [_finite(profs[ti].get("vel_channel_series", [])[xi], 3) if (ti < n_t and xi < len(profs[ti].get("vel_channel_series") or [])) else None for ti in selected]
            xs_records.append(
                {
                    "index": xi,
                    "river": gx["river"],
                    "reach": gx["reach"],
                    "rs": gx["rs"],
                    "left_bank": gx["left_bank"],
                    "right_bank": gx["right_bank"],
                    "min_elev": gx["min_elev"],
                    "manning": gx["manning"],
                    "cut_line": gx.get("cut_line") or [],
                    "sta_elev": gx.get("sta_elev") or [],
                    "wse_by_t": wse_by_t,
                    "egl_by_t": egl_by_t,
                    "flow_by_t": flow_by_t,
                    "vel_by_t": vel_by_t,
                }
            )
    elif u1d:
        wmat = u1d.get("wse_matrix") or []
        qmat = u1d.get("flow_matrix") or []
        vmat = u1d.get("vel_matrix") or []
        sel_idx = source_indices["1D"]
        for xi, gx in enumerate(geom_xs):
            wse_by_t = _cell_series(wmat, sel_idx, xi)
            flow_by_t = _cell_series(qmat, sel_idx, xi, 3)
            vel_by_t = _cell_series(vmat, sel_idx, xi, 3) if vmat else [None] * len(timestamps)
            xs_records.append(
                {
                    "index": xi,
                    "river": gx["river"],
                    "reach": gx["reach"],
                    "rs": gx["rs"],
                    "left_bank": gx["left_bank"],
                    "right_bank": gx["right_bank"],
                    "min_elev": gx["min_elev"],
                    "manning": gx["manning"],
                    "cut_line": gx.get("cut_line") or [],
                    "sta_elev": gx.get("sta_elev") or [],
                    "wse_by_t": wse_by_t,
                    "egl_by_t": [None] * len(timestamps),
                    "flow_by_t": flow_by_t,
                    "vel_by_t": vel_by_t,
                }
            )

    if u2d_list and hdf_path is not None and hdf_path.is_file():
        for ares in u2d_list:
            aname = ares["name"]
            mesh = _read_2d_mesh_details(hdf_path, aname)
            wmat = ares.get("wse_matrix") or []
            sel_idx = source_indices[f"2D:{aname}"]
            # Trim ghost cells if wse columns < centers length, or keep matched cell_count
            nc = ares.get("cell_count") or len(mesh["cx"])
            cx = mesh["cx"][:nc]
            cy = mesh["cy"][:nc]
            polys = mesh["cell_polys"][:nc]
            min_el = mesh["min_elev"][:nc] if mesh["min_elev"] else []
            valid_el = [e for e in min_el if e is not None]

            w_round = [[_finite(wmat[ti][ci], None) if ti is not None and ci < len(wmat[ti]) else None for ci in range(nc)] for ti in sel_idx]
            raw_vel = ares.get("vel_matrix")
            if raw_vel is None:
                raw_vel = _read_2d_velocity_series(hdf_path, aname)
            v_round = (
                [[_finite(raw_vel[ti][ci], 3) if ti is not None and ti < len(raw_vel) and ci < len(raw_vel[ti]) else None for ci in range(nc)] for ti in sel_idx]
                if raw_vel
                else None
            )
            vel_values = [v for row in v_round or [] for v in row if v is not None]
            vel_range = [min(vel_values), max(vel_values)] if vel_values else [None, None]
            try:
                sediment = _read_sediment_series(hdf_path, aname, nc)
                b_round, bed_status = _align_bed(sediment, ares, timeline, nc, f"2D:{aname}/bed_change", diagnostics)
                if sediment["minimum"] is not None:
                    minimum, _ = _align_bed({**sediment, "matrix": sediment["minimum"]}, ares, timeline,
                                            nc, f"2D:{aname}/minimum_bed", diagnostics)
                else:
                    minimum = b_round
                moving = sediment["minimum"] is not None or sediment["matrix"] is not None
            except Exception as exc:
                moving = True
                minimum = None
                b_round = None
                bed_status = {"status": "disabled", "reason": f"Cannot verify Sediment Bed data/time axis: {exc}"}
                diagnostics.append({"code": "BED_READ_FAILED", "source": aname, "message": bed_status["reason"]})
            if moving and minimum is None:
                minimum = [[None] * nc for _ in sel_idx]
            if minimum is not None:
                valid_el = [z + dz for row in minimum for z, dz in zip(min_el, row) if z is not None and dz is not None]
            stage_stats = ares.get("wet_wse_stats", ares["wse_stats"])
            peak_wse_series = []
            for frame, row in enumerate(w_round):
                peak = None
                for cell, stage in enumerate(row):
                    if stage is None or (peak is not None and stage <= peak):
                        continue
                    ground = min_el[cell] if cell < len(min_el) else None
                    shift = minimum[frame][cell] if minimum is not None else 0.0
                    if ground is not None and shift is not None and stage - ground <= shift:
                        continue
                    peak = stage
                peak_wse_series.append(peak)
            counts = ares.get("wet_cell_counts") or []
            wet_counts = [counts[ti] if ti is not None and ti < len(counts) else None for ti in sel_idx]
            bed_values = [v for row in b_round or [] for v in row if v is not None]
            bed_range = [min(bed_values), max(bed_values)] if bed_values else [None, None]

            areas_2d.append(
                {
                    "name": aname,
                    "cx": cx,
                    "cy": cy,
                    "cell_polys": polys,
                    "min_elev": min_el,
                    "perimeter": mesh["perimeter"],
                    "wse_txc": w_round,
                    "vel_txc": v_round,
                    "bed_chg_txc": b_round,
                    "minimum_change_txc": minimum,
                    "bed_change_status": bed_status,
                    "cell_dx": mesh["cell_dx"],
                    "wse_range": [stage_stats["min"], stage_stats["max"]],
                    "elev_range": [min(valid_el), max(valid_el)] if valid_el else [None, None],
                    "depth_max": ares.get("max_depth"),
                    "vel_range": vel_range,
                    "bed_range": bed_range,
                    "peak_wse_series": peak_wse_series,
                    "wet_counts": wet_counts,
                }
            )

    # Compute spatial bounding box
    all_x: list[float] = []
    all_y: list[float] = []
    for r in reaches:
        for px, py in r.get("xy") or []:
            all_x.append(px); all_y.append(py)
    for xs in xs_records:
        for px, py in xs.get("cut_line") or []:
            all_x.append(px); all_y.append(py)
    for a in areas_2d:
        all_x.extend(a.get("cx") or [])
        all_y.extend(a.get("cy") or [])
    bounds = [min(all_x), min(all_y), max(all_x), max(all_y)] if (all_x and all_y) else [0.0, 0.0, 100.0, 100.0]

    # Top KPI summary
    vc = bundle.get("volume_conservation") or {}
    bco = bundle.get("bco") or {}
    def statistic(primary: Any, fallback: Any) -> Any:
        return primary if primary is not None else fallback
    wse_min = statistic((steady or {}).get("overall_wse", {}).get("min"), (u1d or {}).get("wse_stats", {}).get("min"))
    wse_max = statistic((steady or {}).get("overall_wse", {}).get("max"), (u1d or {}).get("wse_stats", {}).get("max"))
    flow_max = statistic((steady or {}).get("overall_flow", {}).get("max"), (u1d or {}).get("flow_stats", {}).get("max"))
    max_depth = None
    if areas_2d:
        minima = [wse_min] + [area["wse_range"][0] for area in areas_2d]
        maxima = [wse_max] + [area["wse_range"][1] for area in areas_2d]
        wse_min = min((z for z in minima if z is not None), default=None)
        wse_max = max((z for z in maxima if z is not None), default=None)
        max_depth = max((a["depth_max"] for a in areas_2d if a["depth_max"] is not None), default=None)
    if max_depth is None and xs_records:
        depths_1d = [
            max(0.0, float(w) - float(xs["min_elev"]))
            for xs in xs_records
            if xs.get("min_elev") is not None
            for w in (xs.get("wse_by_t") or [])
            if w is not None
        ]
        if depths_1d:
            max_depth = round(max(depths_1d), 4)

    comparison = None
    if compare_hdf is not None:
        comparison = _build_1d_comparison(compare_hdf, xs_records, timeline, timestamps, length_unit, diagnostics)

    mb_err = bco.get("mass_balance_error_percent") if bco.get("mass_balance_error_percent") is not None else vc.get("Error Percent")
    if isinstance(mb_err, list) and len(mb_err) == 1:
        mb_err = mb_err[0]
    prj_str = str(cand_prj if cand_prj is not None else hdf_path or tpath)
    p_ext = bundle.get("plan_ext") or "p01"

    cli_commands = [
        {"label": "Inspect Project", "cmd": f'ras-cli.exe inspect project "{prj_str}" --json'},
        {"label": "Inspect Results", "cmd": f'ras-cli.exe inspect results "{prj_str}" --plan {p_ext} --json'},
        {"label": "Scale Manning n (+25%)", "cmd": f'ras-cli.exe mutate manning "{prj_str}" --zone ch --scale 1.25 --json'},
        {"label": "Run Headless Solver", "cmd": f'ras-cli.exe run "{prj_str}" --plan {p_ext} --json'},
        {"label": "Export Self-Contained Viewer", "cmd": f'ras-cli.exe view "{prj_str}" --plan {p_ext} --export-html viewer.html --json'},
    ]

    missing_fields = []
    for source in timeline["sources"]:
        if source["missing_frames"]:
            diagnostics.append({"code": "HYDRO_TIME_MISSING", "source": source["name"], "message": f"No source row at {source['missing_frames']} displayed times; null values retained."})
    for field in ("wse_by_t", "egl_by_t", "flow_by_t"):
        missing = sum(value is None for xs in xs_records for value in xs[field])
        if missing:
            missing_fields.append(f"1D {field}: {missing} null section/frame values")
    for area in areas_2d:
        missing = sum(value is None for row in area["wse_txc"] for value in row)
        if missing:
            missing_fields.append(f"2D {area['name']} WSE: {missing} null cell/frame values")
        if area["bed_change_status"]["status"] != "available" or area["bed_change_status"].get("missing_values"):
            status = area["bed_change_status"]
            counts = (f"; {status['missing_frames']}/{len(timestamps)} frames missing, {status.get('missing_values', 0)} null cell/frame values"
                      if "missing_frames" in status else "")
            missing_fields.append(f"2D {area['name']} bed change: {status['status']}{counts} — {status['reason']}")
        if not area["min_elev"]:
            missing_fields.append(f"2D {area['name']} bed elevation / depth: unavailable")
        if not any(value is not None for value in area["wet_counts"]):
            missing_fields.append(f"2D {area['name']} wet-cell counts: unavailable")
    if length_unit == "unverified":
        missing_fields.append("Physical units unverified; no length or flow unit assumed")
    if bundle.get("storage_areas") or bundle.get("pipe_networks") or bundle.get("water_quality"):
        missing_fields.append("Storage-area, pipe-network and water-quality result series are not included in this viewer")
    if not timestamps:
        diagnostics.append({"code": "NO_VERIFIED_FRAMES", "source": "timeline", "message": "No verifiable hydraulic time coordinates or steady profiles available."})
    source_info = {"kind": "result_snapshot", "target": str(tpath.resolve()),
                   "hdf_path": str(hdf_path.resolve()) if hdf_path else None,
                   "project_path": str(cand_prj.resolve()) if cand_prj is not None else None,
                   "project_binding": binding,
                   "generated_at": datetime.now(timezone.utc).isoformat(),
                   "refresh": "Fixed result snapshot captured at export/server startup. Re-export or restart to load changed results.",
                   "unit_source": unit_source}

    summary_block: dict[str, Any] = {
        "title": title,
        "project_stem": stem,
        "plan": p_ext,
        "units": units,
        "length_unit": length_unit,
        "flow_unit": flow_unit,
        "vel_unit": vel_unit,
        "mode": bundle.get("mode"),
        "wse_min": wse_min,
        "wse_max": wse_max,
        "max_depth": max_depth,
        "flow_max": flow_max,
        "cell_count_2d": sum(len(a["cx"]) for a in areas_2d),
        "mass_balance_error_pct": mb_err,
    }
    if comparison is not None:
        cstats = comparison["statistics"]
        summary_block["peak_diff"] = cstats["peak_signed_diff"]
        summary_block["peak_abs_diff"] = cstats["peak_abs_diff"]
        summary_block["peak_diff_display"] = cstats["peak_signed_diff_display"]
        summary_block["peak_abs_diff_display"] = cstats["peak_abs_diff_display"]
        summary_block["diff_unit"] = comparison["diff_unit"]

    payload: dict[str, Any] = {
        "summary": summary_block,
        "source": source_info,
        "timeline": timeline,
        "diagnostics": diagnostics,
        "missing_fields": missing_fields,
        "timestamps": timestamps,
        "spatial": {
            "bounds": bounds,
            "reaches": reaches,
            "cross_sections": xs_records,
            "areas_2d": areas_2d,
            "storage_areas": storage_areas,
            "pipe_networks": pipe_nets,
        },
        "cli_commands": cli_commands,
    }
    if comparison is not None:
        payload["comparison"] = comparison
    return sanitize_json(payload)


def _normalize_theme(theme: str | None) -> tuple[str, bool]:
    if theme is None:
        return "light", False
    t = str(theme).strip().lower()
    if t not in ("dark", "light"):
        raise RasCliError(
            "INVALID_THEME",
            f"Unsupported viewer theme {theme!r}; expected 'dark' or 'light'.",
            exit_code=EXIT_VALIDATION,
            details={"theme": theme},
        )
    return t, True


def _apply_initial_theme_to_html(html: str, theme: str | None) -> str:
    effective, explicit = _normalize_theme(theme)
    explicit_str = "true" if explicit else "false"
    html = html.replace(
        '<html lang="zh-CN" data-theme="light">',
        f'<html lang="zh-CN" data-theme="{effective}" data-theme-explicit="{explicit_str}">',
        1,
    )
    if effective == "dark":
        html = html.replace(
            '<meta name="theme-color" content="#f1f5f9" />',
            '<meta name="theme-color" content="#0b1120" />',
            1,
        )
        html = html.replace(
            'id="btnThemeToggle" type="button" title="切换深色/浅色主题">深色模式</button>',
            'id="btnThemeToggle" type="button" title="切换深色/浅色主题" aria-pressed="true">浅色模式</button>',
            1,
        )
    return html


def render_html_from_payload(payload: dict[str, Any], *, theme: str | None = None) -> str:
    tpl = _apply_initial_theme_to_html(TEMPLATE_PATH.read_text(encoding="utf-8"), theme)
    # Escape closing script tags defensively inside embedded JSON
    data_json = json.dumps(payload, separators=(",", ":"), allow_nan=False).replace("</", "<\\/")
    return tpl.replace("__RAS_CLI_VIEW_DATA__", data_json)


def build_dss_view_payload(
    dss_file: Path | str,
    *,
    filter_text: str | None = None,
    max_records: int | None = None,
    dll_path: Path | str | None = None,
) -> dict[str, Any]:
    """Build interactive DSS-6/DSS-7 catalog + multi-series plotter payload via native hec_dss_core.dll."""
    effective_max = DEFAULT_DSS_MAX_RECORDS if max_records is None else max_records
    bundle = dss_read_viewer_bundle(
        dss_file,
        filter_text=filter_text,
        max_records=effective_max,
        dll_path=dll_path,
    )
    source_info = {
        "kind": "dss_snapshot",
        "target": bundle["file"],
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "refresh": "Fixed DSS snapshot captured at export/server startup. Re-export or restart to load changed records.",
    }
    summary = {
        "title": bundle["file_name"],
        "file_name": bundle["file_name"],
        "dss_version": bundle["dss_version"],
        "dss_version_string": bundle["dss_version_string"],
        "record_count": bundle["record_count"],
        "matched_count": bundle["matched_count"],
        "plottable_count": bundle["plottable_count"],
        "loaded_count": bundle["loaded_count"],
        "truncated": bundle["truncated"],
        "filter": bundle["filter"],
        "max_records": effective_max,
        "type_counts": bundle["type_counts"],
    }
    payload: dict[str, Any] = {
        "kind": "dss_explorer",
        "summary": summary,
        "source": source_info,
        "catalog": bundle["catalog"],
        "series": bundle["series"],
        "diagnostics": bundle["diagnostics"],
    }
    return sanitize_json(payload)


def render_dss_html_from_payload(payload: dict[str, Any], *, theme: str | None = None) -> str:
    tpl = _apply_initial_theme_to_html(DSS_TEMPLATE_PATH.read_text(encoding="utf-8"), theme)
    data_json = json.dumps(payload, separators=(",", ":"), allow_nan=False).replace("</", "<\\/")
    return tpl.replace("__RAS_CLI_DSS_DATA__", data_json)


def export_view_html(
    target: Path | str,
    out_html: Path | str,
    plan: str | None = None,
    *,
    compare_hdf: Path | str | None = None,
    filter_text: str | None = None,
    max_records: int | None = None,
    theme: str | None = None,
) -> dict[str, Any]:
    effective_theme, _ = _normalize_theme(theme)
    out_p = Path(out_html)
    out_p.parent.mkdir(parents=True, exist_ok=True)
    if is_dss_target(target):
        payload = build_dss_view_payload(target, filter_text=filter_text, max_records=max_records)
        html_text = render_dss_html_from_payload(payload, theme=theme)
        out_p.write_text(html_text, encoding="utf-8")
        return {
            "kind": "dss_explorer",
            "target": str(target),
            "out_html": str(out_p),
            "size_bytes": out_p.stat().st_size,
            "theme": effective_theme,
            "summary": payload["summary"],
            "source": payload["source"],
            "diagnostics": payload["diagnostics"],
            "catalog_count": payload["summary"]["record_count"],
            "matched_count": payload["summary"]["matched_count"],
            "loaded_records": payload["summary"]["loaded_count"],
            "truncated": payload["summary"]["truncated"],
        }

    payload = build_view_payload(target, plan=plan, compare_hdf=compare_hdf)
    html_text = render_html_from_payload(payload, theme=theme)
    out_p.write_text(html_text, encoding="utf-8")
    res: dict[str, Any] = {
        "target": str(target),
        "out_html": str(out_p),
        "size_bytes": out_p.stat().st_size,
        "theme": effective_theme,
        "summary": payload["summary"],
        "source": payload["source"],
        "timeline": payload["timeline"],
        "diagnostics": payload["diagnostics"],
        "timestep_frames": len(payload["timestamps"]),
    }
    if payload.get("comparison") is not None:
        res["compare_hdf"] = payload["comparison"]["target"]
        res["comparison_statistics"] = payload["comparison"]["statistics"]
    return res


def serve_view_http(
    target: Path | str,
    *,
    plan: str | None = None,
    compare_hdf: Path | str | None = None,
    filter_text: str | None = None,
    max_records: int | None = None,
    theme: str | None = None,
    host: str = "127.0.0.1",
    port: int = 8765,
    open_browser: bool = False,
) -> ThreadingHTTPServer:
    """Host one fixed result or DSS snapshot; this server does not watch or refresh files."""
    _normalize_theme(theme)
    if is_dss_target(target):
        payload = build_dss_view_payload(target, filter_text=filter_text, max_records=max_records)
        html_bytes = render_dss_html_from_payload(payload, theme=theme).encode("utf-8")
        summary_bytes = json.dumps({"ok": True, "source": payload["source"], "summary": payload["summary"]}, indent=2).encode("utf-8")
        geom_bytes = json.dumps({"ok": True, "source": payload["source"], "catalog": payload["catalog"]}, allow_nan=False).encode("utf-8")
        results_bytes = json.dumps({"ok": True, "source": payload["source"], "summary": payload["summary"], "series": payload["series"], "diagnostics": payload["diagnostics"]}, allow_nan=False).encode("utf-8")
    else:
        payload = build_view_payload(target, plan=plan, compare_hdf=compare_hdf)
        html_bytes = render_html_from_payload(payload, theme=theme).encode("utf-8")
        summary_bytes = json.dumps({"ok": True, "source": payload["source"], "summary": payload["summary"]}, indent=2).encode("utf-8")
        geom_bytes = json.dumps({"ok": True, "source": payload["source"], "spatial": {k: v for k, v in payload["spatial"].items()}}, allow_nan=False).encode("utf-8")
        results_bytes = json.dumps({"ok": True, "source": payload["source"], "summary": payload["summary"], "timestamps": payload["timestamps"], "timeline": payload["timeline"], "diagnostics": payload["diagnostics"], "missing_fields": payload["missing_fields"], "comparison": payload.get("comparison")}, allow_nan=False).encode("utf-8")

    class ViewerHandler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: Any) -> None:
            return  # keep stdout clean for JSON / logs

        def _send(self, status: int, content_type: str, body: bytes) -> None:
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:  # noqa: N802
            path = self.path.split("?", 1)[0]
            if path == "/" or path == "/index.html":
                self._send(200, "text/html; charset=utf-8", html_bytes)
            elif path == "/api/summary":
                self._send(200, "application/json; charset=utf-8", summary_bytes)
            elif path == "/api/geom":
                self._send(200, "application/json; charset=utf-8", geom_bytes)
            elif path == "/api/results":
                self._send(200, "application/json; charset=utf-8", results_bytes)
            else:
                self._send(404, "application/json; charset=utf-8", b'{"ok":false,"error":"Not Found"}')

    server = ThreadingHTTPServer((host, port), ViewerHandler)
    actual_port = server.server_address[1]
    url = f"http://{host}:{actual_port}/"
    if open_browser:
        threading.Timer(0.2, lambda: webbrowser.open(url)).start()
    return server
