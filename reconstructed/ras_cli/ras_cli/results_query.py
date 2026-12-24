"""Bounded, read-only result series and strict comparisons of native RAS HDFs.

Only the requested variable and its axis/location metadata are read. The existing
ctypes reader selects one column for large 2D fields. Metadata and whole
dataset reads are bounded by MAX_DATASET_ELEMENTS. No solver, unit conversion, interpolation or equivalence
claim is involved. Comparison differences are candidate minus reference.
"""

from __future__ import annotations

import math
import re
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any

from .envelope import EXIT_NOT_FOUND, EXIT_VALIDATION, RasCliError
from .hdf5_io import RasHdf5File
from .inspect_cmd import _locate_results_files, _lowest_bed_offsets
from .parsers import find_project_file, is_hecras_prj

MAX_DATASET_ELEMENTS = 2_000_000
MAX_LIMIT = 10_000
_STEADY = "/Results/Steady/Output/Output Blocks/Base Output/Steady Profiles"
_BLOCKS = "/Results/Unsteady/Output/Output Blocks"
_BASE = f"{_BLOCKS}/Base Output/Unsteady Time Series"
_BED = f"{_BLOCKS}/Sediment Bed/Unsteady Time Series"
_PLAN_INFO = "/Plan Data/Plan Information"


def _error(code: str, message: str, **details: Any) -> None:
    raise RasCliError(code, message, exit_code=EXIT_VALIDATION, details=details)


def _plain(value: Any) -> Any:
    if hasattr(value, "tolist"):
        value = value.tolist()
    if isinstance(value, bytes):
        return value.decode("utf-8", errors="replace").rstrip("\0").strip()
    if isinstance(value, (list, tuple)):
        return [_plain(v) for v in value]
    return value


def _text(value: Any) -> str:
    value = _plain(value)
    return value.strip() if isinstance(value, str) else ""


def _attrs(h5: RasHdf5File, path: str) -> dict[str, Any]:
    return {k.lower().replace("_", " "): _plain(v)
            for k, v in h5.read_attrs(path).items()}


def _read(h5: RasHdf5File, path: str) -> Any:
    shape = h5.dataset_shape(path)
    if shape is None:
        _error("RESULT_FIELD_NOT_FOUND", "Required HDF dataset is absent.", dataset=path)
    if math.prod(shape) > MAX_DATASET_ELEMENTS:
        _error("RESULT_DATASET_TOO_LARGE", "Whole-dataset reader limit exceeded; use a smaller output dataset.",
               dataset=path, shape=list(shape), max_elements=MAX_DATASET_ELEMENTS)
    value = h5.read_array(path)
    if value is None:
        _error("RESULT_READ_FAILED", "Cannot read the required HDF dataset.", dataset=path)
    return _plain(value)


def _vector(h5: RasHdf5File, path: str, count: int) -> list[Any]:
    shape = h5.dataset_shape(path)
    if shape not in ((count,), (count, 1)):
        _error("RESULT_AXIS_MISMATCH", "Dataset does not match the result row count.",
               dataset=path, expected_count=count, shape=shape)
    values = _read(h5, path)
    return [row[0] for row in values] if shape == (count, 1) else values


def _resolve(target: Path | str, plan: str | None) -> tuple[Path, Path | None]:
    path = Path(target).resolve()
    if not path.exists():
        raise RasCliError("TARGET_NOT_FOUND", f"Results target not found: {path}", exit_code=EXIT_NOT_FOUND)
    if path.is_dir():
        projects = [p for p in path.iterdir() if is_hecras_prj(p)]
        if len(projects) != 1:
            _error("AMBIGUOUS_RESULTS_TARGET", "Directory must contain exactly one RAS project; specify a file.",
                   projects=[str(p) for p in projects])
        path = projects[0]
    if path.suffix.lower() == ".hdf":
        # Preserve dots in project names; do not choose an unrelated nearby PRJ.
        stem = re.sub(r"\.p\d{2}(?:\.tmp)?\.hdf$", "", path.name, flags=re.I)
        if stem == path.name:
            stem = path.stem
        return path, find_project_file(path.parent, stem, "prj")
    located = _locate_results_files(path, plan)
    hdf = located["hdf_path"]
    if hdf is None or not hdf.is_file():
        raise RasCliError("RESULTS_NOT_FOUND", f"No native plan HDF results found for {path}", exit_code=EXIT_NOT_FOUND)
    return hdf.resolve(), located["prj_path"]


def _physical_unit(value: Any, variable: str) -> str | None:
    s = _text(value).lower().replace(" ", "").replace("³", "3").replace("^", "")
    units = {"m": "m", "meter": "m", "meters": "m", "metre": "m", "metres": "m",
             "ft": "ft", "foot": "ft", "feet": "ft",
             "m3/s": "m3/s", "m3/sec": "m3/s", "cms": "m3/s", "cumec": "m3/s",
             "ft3/s": "ft3/s", "ft3/sec": "ft3/s", "cfs": "ft3/s"}
    unit = units.get(s)
    return unit if unit in (("m3/s", "ft3/s") if variable == "flow" else ("m", "ft")) else None


def _unit(h5: RasHdf5File, dataset: str, variable: str, project: Path | None,
          diagnostics: list[str]) -> tuple[str | None, str | None]:
    # Variable_Unit may be only the classification "Stage", or ["Stage", "ft"].
    # A classification alone is never accepted as a physical unit.
    for path in (dataset, dataset.rsplit("/", 1)[0]):
        attrs = _attrs(h5, path)
        for key in ("units", "unit", "variable unit"):
            raw = attrs.get(key)
            candidates = raw if isinstance(raw, list) else [raw]
            found = {_physical_unit(v, variable) for v in candidates} - {None}
            if len(found) > 1:
                _error("RESULT_UNIT_CONFLICT", "Conflicting physical units on HDF object.", dataset=path)
            if found:
                return found.pop(), f"HDF:{path}@{key}"
            if raw is not None and key != "variable unit":
                diagnostics.append(f"Unrecognized physical unit at HDF:{path}@{key}: {raw!r}.")
                return None, f"HDF:{path}@{key}"
    for path in (dataset, dataset.rsplit("/", 1)[0], "/Results", "/"):
        system = _text(_attrs(h5, path).get("units system")).lower()
        if system in ("si", "si units", "metric"):
            return ("m3/s" if variable == "flow" else "m"), f"HDF:{path}@Units System"
        if system in ("english", "english units", "us customary", "us customary units"):
            return ("ft3/s" if variable == "flow" else "ft"), f"HDF:{path}@Units System"
    if project is not None:
        markers = set()
        description = False
        for line in project.read_text(encoding="utf-8", errors="replace").splitlines():
            marker = line.strip().lower()
            if marker == "begin description:":
                description = True
            elif marker == "end description:":
                description = False
            elif not description:
                markers.add(marker)
        si, english = "si units" in markers, "english units" in markers
        if si and english:
            _error("RESULT_UNIT_CONFLICT", "Adjacent project declares both SI and English units.", project=str(project))
        if si or english:
            unit = ("m3/s" if si else "ft3/s") if variable == "flow" else ("m" if si else "ft")
            source = f"PRJ:{project} ({'SI Units' if si else 'English Units'})"
            diagnostics.append(f"HDF physical units absent; units taken from {source}.")
            return unit, source
    diagnostics.append("Physical unit is unknown; no recognized HDF unit or explicit adjacent PRJ unit declaration.")
    return None, None


def _timestamp(value: Any) -> datetime:
    # Native RAS uses both HH:MM:SS:mmm and HH:MM:SS .fraction.
    raw = re.sub(r"(\d{2}:\d{2}:\d{2}):(\d{3})$", r"\1.\2", _text(value))
    raw = re.sub(r"\s+\.(\d+)$", r".\1", raw)
    try:
        return datetime.fromisoformat(raw)
    except ValueError:
        match = re.fullmatch(r"(\d{1,2})([A-Za-z]{3})(\d{4})\s+(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))?", raw)
        if not match:
            _error("RESULT_AXIS_UNVERIFIED", "Unrecognized native time stamp.", value=raw)
        day, month, year, hour, minute, second, fraction = match.groups()
        months = {m: i for i, m in enumerate("JAN FEB MAR APR MAY JUN JUL AUG SEP OCT NOV DEC".split(), 1)}
        try:
            hour, minute, second = int(hour), int(minute), int(second)
            microsecond = int((fraction or "").ljust(6, "0"))
            rollover = hour == 24
            if rollover and (minute or second or microsecond):
                raise ValueError("24-hour notation requires exact midnight")
            result = datetime(int(year), months[month.upper()], int(day), 0 if rollover else hour,
                              minute, second, microsecond)
            return result + timedelta(days=1) if rollover else result
        except (KeyError, ValueError, OverflowError):
            _error("RESULT_AXIS_UNVERIFIED", "Invalid native time stamp.", value=raw)


def _axis(h5: RasHdf5File, base: str, count: int, steady: bool) -> tuple[dict[str, Any], str, bool]:
    if steady:
        path = f"{base}/Profile Names"
        values = [_text(v) for v in _vector(h5, path, count)]
        verified = all(values) and len(set(values)) == count
        return {"kind": "profile", "values": values, "unit": None}, path, bool(verified)
    # All lookups stay in this output block, including Sediment Bed.
    for name in ("Time Date Stamp (ms)", "Time Date Stamp"):
        path = f"{base}/{name}"
        if h5.exists(path):
            dates = [_timestamp(v) for v in _vector(h5, path, count)]
            break
    else:
        path = f"{base}/Time"
        if not h5.exists(path):
            _error("RESULT_AXIS_UNVERIFIED", "This output block has no verifiable time axis.", output_block=base)
        values = _vector(h5, path, count)
        attrs = _attrs(h5, path)
        raw_units = attrs.get("units", attrs.get("unit", attrs.get("variable unit")))
        units = raw_units if isinstance(raw_units, list) else [raw_units]
        scales = {"s": 1, "sec": 1, "second": 1, "seconds": 1, "min": 60, "minutes": 60,
                  "minute": 60, "h": 3600, "hr": 3600, "hour": 3600, "hours": 3600,
                  "d": 86400, "day": 86400, "days": 86400}
        factors = {scales[_text(v).lower()] for v in units if _text(v).lower() in scales}
        origin = attrs.get("time origin", attrs.get("start time"))
        if origin is None:
            origin = _attrs(h5, _PLAN_INFO).get("simulation start time")
        if len(factors) != 1 or not origin:
            _error("RESULT_AXIS_UNVERIFIED", "Numeric time requires explicit time units and an origin; row pairing is forbidden.",
                   dataset=path)
        start = _timestamp(origin)
        try:
            factor = factors.pop()
            dates = [start + timedelta(seconds=float(v) * factor) for v in values]
        except (TypeError, ValueError, OverflowError):
            _error("RESULT_AXIS_UNVERIFIED", "Invalid numeric time values.", dataset=path)
    try:
        if any(a >= b for a, b in zip(dates, dates[1:])):
            _error("RESULT_AXIS_UNVERIFIED", "Time axis must be strictly increasing with no duplicate instants.", dataset=path)
    except TypeError:
        _error("RESULT_AXIS_UNVERIFIED", "Time axis mixes incompatible timezone conventions.", dataset=path)
    return {"kind": "time", "values": [d.isoformat(timespec="microseconds") for d in dates], "unit": "ISO-8601"}, path, True


def _identity(row: dict[str, Any]) -> dict[str, str] | None:
    lower = {k.lower(): _text(v) for k, v in row.items()}
    identity = {k: lower.get(k, "") for k in ("river", "reach", "station")}
    return identity if all(identity.values()) else None


def _location(h5: RasHdf5File, steady: bool, area: str | None, index: int, count: int,
              project: Path | None, diagnostics: list[str]) -> dict[str, Any]:
    location: dict[str, Any] = {"kind": "cell" if area else "cross_section", "index": index,
                                "label": None, "area": area, "identity": None}
    if area:
        path = f"/Geometry/2D Flow Areas/{area}/Cells Center Coordinate"
        if h5.dataset_shape(path) != (count, 2):
            diagnostics.append("Cell coordinates absent or inconsistent; location cannot be verified for comparison.")
            return location
        coords = _read(h5, path)
        xy = [_number(v) for v in coords[index]]
        unit, source = _unit(h5, path, "wse", project, diagnostics)
        location.update(coordinates=xy, coordinate_unit=unit, coordinate_unit_source=source)
        projection = _text(_attrs(h5, "/Geometry").get("projection")) or _text(_attrs(h5, "/").get("projection"))
        if h5.exists("/Projection"):
            p = _read(h5, "/Projection")
            projection = _text(p[0]) if isinstance(p, list) and len(p) == 1 else _text(p)
        location["projection"] = projection or None
        if None not in xy and unit is not None and sum(list(row) == xy for row in coords) == 1:
            location["identity"] = {"area": area, "coordinates": xy, "coordinate_unit": unit,
                                    "projection": projection or None}
            location["label"] = f"{area} ({xy[0]}, {xy[1]})"
        else:
            diagnostics.append("Cell position is missing, ambiguous, or has unknown coordinate units.")
        return location
    base = "/Results/Steady/Output/Geometry Info" if steady else "/Results/Unsteady/Geometry Info"
    path = f"{base}/Cross Section Attributes"
    if h5.dataset_shape(path) != (count,):
        diagnostics.append("River/reach/station metadata absent or inconsistent; section identity is unverified.")
        return location
    if count > 100_000:
        _error("RESULT_DATASET_TOO_LARGE", "Cross section metadata exceeds bounded-reader limit.", dataset=path)
    rows = h5.read_compound(path)
    if len(rows) == count:
        identity = _identity(rows[index])
        if identity is not None and sum(_identity(row) == identity for row in rows) == 1:
            location["identity"] = identity
            location["label"] = " / ".join(identity.values())
    if location["identity"] is None:
        diagnostics.append("Cross section river/reach/station identity is missing or not unique.")
    return location


def _number(value: Any, missing: tuple[float, ...] = ()) -> float | None:
    if value is None or isinstance(value, (str, bytes, bool)):
        return None
    try:
        result = float(value)
    except (TypeError, ValueError, OverflowError):
        return None
    # RAS commonly uses extreme floating point sentinels. Never turn them into
    # evidence of agreement; honor declared dataset missing values as well.
    return result if math.isfinite(result) and abs(result) < 1e20 and result not in missing else None


def _missing_values(h5: RasHdf5File, path: str) -> tuple[float, ...]:
    attrs = _attrs(h5, path)
    values: list[float] = []
    for key in (" fillvalue", "fillvalue", "fill value", "missing value", "nodata", "no data value"):
        raw = attrs.get(key)
        for v in (raw if isinstance(raw, list) else [raw]):
            try:
                if v is not None:
                    values.append(float(v))
            except (TypeError, ValueError):
                continue
    return tuple(values)


def _column(h5: RasHdf5File, path: str, shape: tuple[int, ...], index: int) -> list[Any]:
    if math.prod(shape) <= MAX_DATASET_ELEMENTS:
        return [row[index] for row in _read(h5, path)]
    if shape[0] > MAX_DATASET_ELEMENTS:
        _error("RESULT_DATASET_TOO_LARGE", "Result series exceeds the reader limit.", dataset=path)
    series = h5.read_column(path, index)
    if series is None:
        _error("RESULT_READ_FAILED", "Cannot read the requested result column.", dataset=path)
    return series.tolist()


def _bed_shifts(h5, area, index, stamps, project, unit, diagnostics):
    path = f"{_BED}/2D Flow Areas/{area}/Subcell Hydraulic Bed Change"
    if not h5.exists(path):
        return [0.0] * len(stamps)
    shape = h5.dataset_shape(path)
    if not shape or len(shape) != 2:
        _error("UNSUPPORTED_RESULT_LAYOUT", "Expected hydraulic bed changes by time and elevation.", dataset=path)
    info = _read(h5, f"/Geometry/2D Flow Areas/{area}/Cells Volume Elevation Info")
    try:
        offsets = _lowest_bed_offsets(info, shape[1])
    except ValueError as exc:
        _error("RESULT_AXIS_MISMATCH", str(exc), dataset=path)
    if index >= len(offsets) or offsets[index] < 0:
        _error("INVALID_RESULT_SELECTION", "Cell has no hydraulic bed elevation.", index=index)
    if _unit(h5, path, "wse", project, diagnostics)[0] != unit:
        _error("RESULT_UNIT_MISMATCH", "Hydraulic bed changes must use the water-surface unit.", dataset=path)
    axis, _, _ = _axis(h5, _BED, shape[0], False)
    changes = _column(h5, path, shape, int(offsets[index]))
    missing = _missing_values(h5, path)
    lookup = dict(zip(axis["values"], changes))
    diagnostics.append("Depth includes the lowest hydraulic bed change at matching sediment times.")
    return [_number(lookup.get(stamp), missing) for stamp in stamps]


def query_results(target, *, plan=None, variable="wse", area=None, index=0,
                  start=0, stop=None, stride=1, limit=1000):
    """Return one section/cell series, sliced by zero-based time/profile rows.

    stop is exclusive. total_count is the full source axis length; selected_count
    is the requested slice before limit. Unknown units/identities remain explicit
    and prevent comparison. Depth falls back to max(WSE - minimum bed, 0) only
    when no native Depth dataset exists and both operand units are confirmed.
    """
    if area == "":
        area = None
    for key, value, minimum in (("index", index, 0), ("start", start, 0), ("stride", stride, 1), ("limit", limit, 1)):
        if isinstance(value, bool) or not isinstance(value, int) or value < minimum:
            _error("INVALID_RESULT_SELECTION", f"{key} must be an integer >= {minimum}.", field=key, value=value)
    if stop is not None and (isinstance(stop, bool) or not isinstance(stop, int) or stop < 0):
        _error("INVALID_RESULT_SELECTION", "stop must be a nonnegative integer or null.", field="stop", value=stop)
    if limit > MAX_LIMIT:
        _error("INVALID_RESULT_SELECTION", f"limit must be <= {MAX_LIMIT}.", field="limit", value=limit)
    if area is not None and (not isinstance(area, str) or not area.strip() or "/" in area or "\\" in area):
        _error("INVALID_RESULT_SELECTION", "area must be an explicit, nonempty HDF area name.", field="area")
    supported = ("wse", "depth", "bed_change") if area else ("wse", "flow")
    if variable not in supported:
        _error("UNSUPPORTED_RESULT_VARIABLE", "Unsupported variable for the requested dimensional branch.",
               variable=variable, area=area, supported=list(supported))
    hdf, project = _resolve(target, plan)
    diagnostics = [f"Read-only native HDF query; whole-dataset limit is {MAX_DATASET_ELEMENTS} elements."]
    try:
        with RasHdf5File(hdf, readonly=True) as h5:
            steady = not area and h5.exists(f"{_STEADY}/Cross Sections")
            base = _STEADY if steady else (_BED if variable == "bed_change" else _BASE)
            group = f"{base}/2D Flow Areas/{area}" if area else f"{base}/Cross Sections"
            field = {"wse": "Water Surface", "flow": "Flow", "depth": "Depth", "bed_change": "Cell Bed Change"}[variable]
            dataset = f"{group}/{field}"
            derived_depth = variable == "depth" and not h5.exists(dataset)
            if derived_depth:
                dataset = f"{group}/Water Surface"
            shape = h5.dataset_shape(dataset)
            if shape is None:
                _error("RESULT_FIELD_NOT_FOUND", "Requested native result field is absent.", variable=variable, dataset=dataset)
            if len(shape) != 2:
                _error("UNSUPPORTED_RESULT_LAYOUT", "Expected result layout is [time/profile, section/cell].", dataset=dataset, shape=shape)
            count, locations = shape
            if index >= locations:
                _error("INVALID_RESULT_SELECTION", "Location index is outside the dataset.", index=index, location_count=locations)
            effective_stop = count if stop is None else stop
            if start >= count or effective_stop > count or effective_stop <= start:
                _error("INVALID_RESULT_SELECTION", "Selection is empty or outside the source axis.",
                       start=start, stop=stop, total_count=count)
            # Check allocation bound before metadata or full variable reads.
            if (count if area else math.prod(shape)) > MAX_DATASET_ELEMENTS:
                _error("RESULT_DATASET_TOO_LARGE", "Requested dataset exceeds whole-dataset reader limit.",
                       dataset=dataset, shape=list(shape), max_elements=MAX_DATASET_ELEMENTS)
            axis, axis_source, axis_verified = _axis(h5, base, count, steady)
            if not axis_verified:
                diagnostics.append("Profile names are empty or duplicated; profile identity cannot be compared.")
            unit, unit_source = _unit(h5, dataset, variable, project, diagnostics)
            location = _location(h5, steady, area, index, locations, project, diagnostics)
            rows = range(start, effective_stop, stride)
            selected_count = len(rows)
            chosen = rows[:limit]
            data = _column(h5, dataset, shape, index)
            missing = _missing_values(h5, dataset)
            values = [_number(data[i], missing) for i in chosen]
            if derived_depth:
                bed_path = f"/Geometry/2D Flow Areas/{area}/Cells Minimum Elevation"
                bed_values = _vector(h5, bed_path, locations)
                bed = _number(bed_values[index], _missing_values(h5, bed_path))
                bed_unit, bed_unit_source = _unit(h5, bed_path, "wse", project, diagnostics)
                if unit is None or bed_unit != unit:
                    _error("RESULT_UNIT_MISMATCH", "Derived depth requires verified, identical water-surface and bed units.",
                           water_surface_unit=unit, bed_unit=bed_unit)
                shifts = _bed_shifts(h5, area, index, [axis["values"][i] for i in chosen], project, unit, diagnostics)
                values = [max(0.0, v - bed - dz) if v is not None and bed is not None and dz is not None else None
                          for v, dz in zip(values, shifts)]
                diagnostics.append(f"Depth uses the minimum bed elevation in {unit} from {bed_unit_source}.")
            if selected_count > len(chosen):
                diagnostics.append(f"Selection truncated by limit: {len(chosen)} of {selected_count} selected rows returned.")
            missing_count = sum(v is None for v in values)
            if missing_count:
                diagnostics.append(f"{missing_count} missing/nonfinite/sentinel values returned as null.")
            return {
                "source": str(hdf), "mode": "steady" if steady else ("unsteadysed" if variable == "bed_change" else "unsteady_2d" if area else "unsteady_1d"),
                "variable": variable, "unit": unit, "unit_source": unit_source, "location": location,
                "axis": {**axis, "values": [axis["values"][i] for i in chosen]},
                "axis_source": axis_source, "axis_identity_verified": axis_verified,
                "values": values, "selection": {"index": index, "start": start, "stop": effective_stop,
                    "stride": stride, "limit": limit, "selected_count": selected_count, "returned_count": len(chosen)},
                "total_count": count, "truncated": selected_count > len(chosen), "dataset": dataset,
                "diagnostics": diagnostics,
            }
    except RasCliError:
        raise
    except (OSError, ValueError, TypeError, IndexError) as exc:
        _error("RESULT_READ_FAILED", "Unable to read native HDF result series.", source=str(hdf), reason=str(exc))


def compare_results(reference, candidate, *, plan=None, variable="wse", area=None,
                    index=0, start=0, stop=None, stride=1, limit=1000, atol=None):
    """Strictly compare the returned series only; never assert original equivalence.

    Identical axis order, unit and verified section/cell identity are required.
    There is no intersection, interpolation, unit conversion or automatic atol.
    statistics.count counts finite pairs; missing_count counts all other pairs.
    """
    if atol is not None:
        if isinstance(atol, bool) or not isinstance(atol, (int, float)):
            _error("INVALID_RESULT_TOLERANCE", "atol must be a finite nonnegative number or null.")
        try:
            atol = float(atol)
        except OverflowError:
            _error("INVALID_RESULT_TOLERANCE", "atol must be a finite nonnegative number or null.")
        if not math.isfinite(atol) or atol < 0:
            _error("INVALID_RESULT_TOLERANCE", "atol must be a finite nonnegative number or null.")
    args = dict(plan=plan, variable=variable, area=area, index=index, start=start, stop=stop, stride=stride, limit=limit)
    ref = query_results(reference, **args)
    cand = query_results(candidate, **args)
    if ref["variable"] != cand["variable"] or ref["mode"] != cand["mode"]:
        _error("RESULT_COMPARISON_MISMATCH", "Comparison requires the same variable and result mode.")
    if ref["unit"] is None or cand["unit"] is None:
        _error("RESULT_UNIT_UNKNOWN", "Comparison requires verified physical units on both sources.")
    if ref["unit"] != cand["unit"]:
        _error("RESULT_UNIT_MISMATCH", "Comparison requires identical physical units; conversion is not automatic.",
               reference_unit=ref["unit"], candidate_unit=cand["unit"])
    if (not ref["axis_identity_verified"] or not cand["axis_identity_verified"] or ref["axis"] != cand["axis"]
            or ref["selection"]["selected_count"] != cand["selection"]["selected_count"]
            or len(ref["values"]) != len(cand["values"])):
        _error("RESULT_AXIS_MISMATCH", "Time/profile identities, order and selected lengths must match exactly.")
    rloc, cloc = ref["location"], cand["location"]
    if rloc["kind"] != cloc["kind"] or rloc.get("identity") is None or cloc.get("identity") is None:
        _error("RESULT_LOCATION_UNVERIFIED", "Both section identities or cell positions must be verified.")
    if rloc["identity"] != cloc["identity"]:
        _error("RESULT_LOCATION_MISMATCH", "River/reach/station or area/cell coordinates do not match exactly.",
               reference_location=rloc, candidate_location=cloc)
    differences = [b - a if a is not None and b is not None else None
                   for a, b in zip(ref["values"], cand["values"])]
    valid = [d for d in differences if d is not None]
    count = len(valid)
    missing_count = len(differences) - count
    max_abs = max(map(abs, valid)) if valid else None
    statistics = {"count": count, "max_abs": max_abs,
                  "rmse": math.hypot(*valid) / math.sqrt(count) if count else None,
                  "mean_bias": math.fsum(d / count for d in valid) if count else None,
                  "missing_count": missing_count}
    within = None if atol is None else bool(count and not missing_count and max_abs <= atol)
    diagnostics = ["Differences are candidate minus reference; exact axis and location identity matching, with no interpolation or unit conversion.",
                   "Statistics apply only to returned rows at the selected location; they do not establish original-program equivalence."]
    if ref["truncated"] or cand["truncated"]:
        diagnostics.append("Comparison is limited to rows returned under limit; omitted rows are not assessed.")
    if missing_count:
        diagnostics.append("Missing/nonfinite/sentinel pairs are excluded from statistics and prevent tolerance acceptance.")
    if rloc["kind"] == "cell" and not rloc.get("projection"):
        diagnostics.append("Cell identity uses identical area, local coordinates and coordinate units; neither source declares a projection.")
    return {"reference": ref, "candidate": cand, "differences": differences, "statistics": statistics,
            "atol": atol, "within_tolerance": within, "diagnostics": diagnostics,
            "comparison_scope": {"variable": variable, "unit": ref["unit"], "location": rloc,
                "axis_kind": ref["axis"]["kind"], "axis_unit": ref["axis"]["unit"],
                "selection": ref["selection"], "compared_count": len(differences),
                "truncated": ref["truncated"] or cand["truncated"],
                "difference_convention": "candidate - reference", "original_equivalence": False}}
