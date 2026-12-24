"""Native zero-vendor HEC-DSS v6/v7 catalog & record reader via `hec_dss_core.dll`."""

from __future__ import annotations

import csv
import ctypes
import math
import os
from ctypes import (
    POINTER,
    Structure,
    byref,
    c_char,
    c_char_p,
    c_double,
    c_float,
    c_int32,
    c_void_p,
    create_string_buffer,
)
from pathlib import Path
from typing import Any

from .config import DIST_BIN64_DIR, DIST_RAS_ROOT, DIST_X64_DIR, REPO_ROOT
from .envelope import EXIT_ERROR, EXIT_NOT_FOUND, EXIT_VALIDATION, RasCliError

# Status codes from hec_dss_core.h
HEC_DSS_OK = 0
HEC_DSS_ERR_INVALID_ARG = -1
HEC_DSS_ERR_IO = -2
HEC_DSS_ERR_FORMAT = -3
HEC_DSS_ERR_NOT_FOUND = -4
HEC_DSS_ERR_READONLY = -5
HEC_DSS_ERR_BUFFER_SMALL = -6
HEC_DSS_ERR_UNSUPPORTED = -7
HEC_DSS_ERR_OOM = -8

# Standard HEC-DSS record types from hec_dss_core.h
HEC_DSS_REC_UNKNOWN = 0
HEC_DSS_REC_LOCATION = 20
HEC_DSS_REC_RTS_FLOAT = 100
HEC_DSS_REC_RTS_PROF_FLT = 102
HEC_DSS_REC_RTS_DOUBLE = 105
HEC_DSS_REC_RTS_PROF_DBL = 107
HEC_DSS_REC_ITS_FLOAT = 110
HEC_DSS_REC_ITS_DOUBLE = 115
HEC_DSS_REC_PD_FLOAT = 200
HEC_DSS_REC_PD_DOUBLE = 205
HEC_DSS_REC_TEXT = 300
HEC_DSS_REC_GRID_ALBERS = 420

# Missing / undefined sentinels
HEC_DSS_MISSING_DOUBLE = -901.0
HEC_DSS_UNDEFINED_THRESHOLD = -3.4e38

_DSS_STATUS_MESSAGES = {
    HEC_DSS_ERR_INVALID_ARG: "Invalid argument",
    HEC_DSS_ERR_IO: "File I/O error",
    HEC_DSS_ERR_FORMAT: "Invalid or corrupted DSS file format",
    HEC_DSS_ERR_NOT_FOUND: "Record or file not found",
    HEC_DSS_ERR_READONLY: "File opened read-only",
    HEC_DSS_ERR_BUFFER_SMALL: "Output buffer too small",
    HEC_DSS_ERR_UNSUPPORTED: "Unsupported DSS record type or compression",
    HEC_DSS_ERR_OOM: "Out of memory",
}

_LIB_CACHE: dict[str, ctypes.CDLL] = {}


class HecDssTsInfo(Structure):
    _fields_ = [
        ("record_type", c_int32),
        ("number_values", c_int32),
        ("start_julian", c_int32),
        ("start_time_sec", c_int32),
        ("interval_sec", c_int32),
        ("time_granularity_sec", c_int32),
        ("julian_base_date", c_int32),
        ("time_offset_sec", c_int32),
        ("is_irregular", c_int32),
        ("is_double", c_int32),
        ("compression_flag", c_int32),
        ("block_start_pos", c_int32),
        ("block_end_pos", c_int32),
        ("units", c_char * 64),
        ("data_type", c_char * 64),
        ("time_zone", c_char * 64),
    ]


class HecDssPdInfo(Structure):
    _fields_ = [
        ("record_type", c_int32),
        ("number_ordinates", c_int32),
        ("number_curves", c_int32),
        ("independent_is_x", c_int32),
        ("is_double", c_int32),
        ("units_ind", c_char * 64),
        ("type_ind", c_char * 64),
        ("units_dep", c_char * 64),
        ("type_dep", c_char * 64),
    ]


def record_type_label(record_type: int) -> str:
    """Map a numeric HEC-DSS record type code to a concise human label."""
    if record_type in (HEC_DSS_REC_RTS_FLOAT, HEC_DSS_REC_RTS_PROF_FLT):
        return "RTS-F"
    if record_type in (HEC_DSS_REC_RTS_DOUBLE, HEC_DSS_REC_RTS_PROF_DBL):
        return "RTS-D"
    if 100 <= record_type < 110:
        return "RTS-D" if (record_type % 10) >= 5 else "RTS-F"
    if 110 <= record_type < 200:
        return "ITS"
    if 200 <= record_type < 300:
        return "PD"
    if 300 <= record_type < 400:
        return "Text"
    if 400 <= record_type < 500:
        return "Grid"
    if record_type == HEC_DSS_REC_LOCATION:
        return "Location"
    if record_type == HEC_DSS_REC_UNKNOWN:
        return "Unknown"
    return f"Type-{record_type}"


def _candidate_dll_paths(dll_path: Path | str | None = None) -> list[Path]:
    if dll_path is not None:
        return [Path(dll_path)]

    env_dll = os.environ.get("HEC_DSS_CORE_DLL")
    if env_dll is not None and env_dll.strip() != "":
        return [Path(env_dll.strip())]

    # Search strictly inside portable bundle / dist_reconstructed / reconstructed (never install/)
    candidates = [
        DIST_BIN64_DIR / "hec_dss_core.dll",
        DIST_X64_DIR / "hec_dss_core.dll",
        DIST_RAS_ROOT / "hec_dss_core.dll",
        REPO_ROOT / "reconstructed" / "native_dlls" / "hec_dss" / "bin" / "hec_dss_core.dll",
    ]
    deduped: list[Path] = []
    seen: set[str] = set()
    for p in candidates:
        key = str(p).lower()
        if key not in seen:
            seen.add(key)
            deduped.append(p)
    return deduped


def resolve_dss_core_dll_path(dll_path: Path | str | None = None) -> Path | None:
    """Locate `hec_dss_core.dll` in bundle-adjacent `bin64/` or reconstructed build output."""
    for cand in _candidate_dll_paths(dll_path):
        if cand.is_file():
            return cand.resolve()
    return None


def _bind_dss_api(lib: ctypes.CDLL) -> ctypes.CDLL:
    lib.hec_dss_version_string.argtypes = []
    lib.hec_dss_version_string.restype = c_char_p

    lib.hec_dss_set_option.argtypes = [c_char_p, c_char_p, c_int32]
    lib.hec_dss_set_option.restype = c_int32

    lib.hec_dss_set_message_level.argtypes = [c_int32, c_int32]
    lib.hec_dss_set_message_level.restype = None

    lib.hec_dss_ymd_to_julian.argtypes = [c_int32, c_int32, c_int32]
    lib.hec_dss_ymd_to_julian.restype = c_int32

    lib.hec_dss_julian_to_ymd.argtypes = [
        c_int32,
        POINTER(c_int32),
        POINTER(c_int32),
        POINTER(c_int32),
    ]
    lib.hec_dss_julian_to_ymd.restype = c_int32

    lib.hec_dss_date_to_julian.argtypes = [c_char_p]
    lib.hec_dss_date_to_julian.restype = c_int32

    lib.hec_dss_julian_to_date.argtypes = [c_int32, c_char_p, c_int32]
    lib.hec_dss_julian_to_date.restype = c_int32

    lib.hec_dss_time_to_seconds.argtypes = [c_char_p]
    lib.hec_dss_time_to_seconds.restype = c_int32

    lib.hec_dss_get_date_and_time.argtypes = [
        c_int32,
        c_int32,
        c_int32,
        c_char_p,
        c_int32,
        c_char_p,
        c_int32,
    ]
    lib.hec_dss_get_date_and_time.restype = c_int32

    lib.hec_dss_interval_from_epart.argtypes = [
        c_char_p,
        POINTER(c_int32),
        POINTER(c_int32),
    ]
    lib.hec_dss_interval_from_epart.restype = c_int32

    lib.hec_dss_open.argtypes = [c_char_p, c_int32, POINTER(c_void_p)]
    lib.hec_dss_open.restype = c_int32

    lib.hec_dss_open_readonly.argtypes = [c_char_p, POINTER(c_void_p)]
    lib.hec_dss_open_readonly.restype = c_int32

    lib.hec_dss_close.argtypes = [c_void_p]
    lib.hec_dss_close.restype = c_int32

    lib.hec_dss_get_version.argtypes = [c_void_p]
    lib.hec_dss_get_version.restype = c_int32

    lib.hec_dss_get_version_string.argtypes = [c_void_p, c_char_p, c_int32]
    lib.hec_dss_get_version_string.restype = c_int32

    lib.hec_dss_catalog_count.argtypes = [c_void_p]
    lib.hec_dss_catalog_count.restype = c_int32

    lib.hec_dss_catalog_get.argtypes = [
        c_void_p,
        c_int32,
        c_char_p,
        c_int32,
        POINTER(c_int32),
    ]
    lib.hec_dss_catalog_get.restype = c_int32

    lib.hec_dss_record_exists.argtypes = [c_void_p, c_char_p]
    lib.hec_dss_record_exists.restype = c_int32

    lib.hec_dss_record_type.argtypes = [c_void_p, c_char_p]
    lib.hec_dss_record_type.restype = c_int32

    lib.hec_dss_delete_record.argtypes = [c_void_p, c_char_p]
    lib.hec_dss_delete_record.restype = c_int32

    lib.hec_dss_read_ts_info.argtypes = [c_void_p, c_char_p, POINTER(HecDssTsInfo)]
    lib.hec_dss_read_ts_info.restype = c_int32

    lib.hec_dss_read_ts.argtypes = [
        c_void_p,
        c_char_p,
        POINTER(HecDssTsInfo),
        POINTER(c_int32),
        POINTER(c_double),
        c_int32,
    ]
    lib.hec_dss_read_ts.restype = c_int32

    lib.hec_dss_write_rts_doubles.argtypes = [
        c_void_p,
        c_char_p,
        c_char_p,
        c_char_p,
        POINTER(c_double),
        c_int32,
        c_char_p,
        c_char_p,
    ]
    lib.hec_dss_write_rts_doubles.restype = c_int32

    lib.hec_dss_write_rts_floats.argtypes = [
        c_void_p,
        c_char_p,
        c_char_p,
        c_char_p,
        POINTER(c_float),
        c_int32,
        c_char_p,
        c_char_p,
    ]
    lib.hec_dss_write_rts_floats.restype = c_int32

    lib.hec_dss_write_its_doubles.argtypes = [
        c_void_p,
        c_char_p,
        POINTER(c_int32),
        POINTER(c_double),
        c_int32,
        c_int32,
        c_char_p,
        c_char_p,
        c_char_p,
    ]
    lib.hec_dss_write_its_doubles.restype = c_int32

    lib.hec_dss_write_its_floats.argtypes = [
        c_void_p,
        c_char_p,
        POINTER(c_int32),
        POINTER(c_float),
        c_int32,
        c_int32,
        c_char_p,
        c_char_p,
        c_char_p,
    ]
    lib.hec_dss_write_its_floats.restype = c_int32

    lib.hec_dss_read_pd_info.argtypes = [c_void_p, c_char_p, POINTER(HecDssPdInfo)]
    lib.hec_dss_read_pd_info.restype = c_int32

    lib.hec_dss_read_pd.argtypes = [
        c_void_p,
        c_char_p,
        POINTER(HecDssPdInfo),
        POINTER(c_double),
        c_int32,
        POINTER(c_double),
        c_int32,
    ]
    lib.hec_dss_read_pd.restype = c_int32

    lib.hec_dss_write_pd_doubles.argtypes = [
        c_void_p,
        c_char_p,
        POINTER(c_double),
        POINTER(c_double),
        c_int32,
        c_int32,
        c_char_p,
        c_char_p,
        c_char_p,
        c_char_p,
    ]
    lib.hec_dss_write_pd_doubles.restype = c_int32

    lib.hec_dss_write_pd_floats.argtypes = [
        c_void_p,
        c_char_p,
        POINTER(c_float),
        POINTER(c_float),
        c_int32,
        c_int32,
        c_char_p,
        c_char_p,
        c_char_p,
        c_char_p,
    ]
    lib.hec_dss_write_pd_floats.restype = c_int32

    return lib


def load_dss_core_dll(dll_path: Path | str | None = None) -> tuple[ctypes.CDLL, Path]:
    """Load `hec_dss_core.dll` and bind its 30-export C ABI."""
    resolved = resolve_dss_core_dll_path(dll_path)
    if resolved is None:
        searched = [str(p) for p in _candidate_dll_paths(dll_path)]
        raise RasCliError(
            "DSS_CORE_UNAVAILABLE",
            "Native HEC-DSS core library (hec_dss_core.dll) was not found. "
            "Build target `hec_dss` or place `hec_dss_core.dll` under `bin64/`.",
            exit_code=EXIT_NOT_FOUND,
            details={"searched_paths": searched},
        )

    cache_key = str(resolved).lower()
    cached = _LIB_CACHE.get(cache_key)
    if cached is not None:
        return cached, resolved

    try:
        if hasattr(os, "add_dll_directory"):
            os.add_dll_directory(str(resolved.parent))
        lib = ctypes.CDLL(str(resolved))
        _bind_dss_api(lib)
        lib.hec_dss_set_message_level(0, 0)
    except OSError as exc:
        raise RasCliError(
            "DSS_CORE_LOAD_FAILED",
            f"Failed to load native hec_dss_core.dll at {resolved}: {exc}",
            exit_code=EXIT_ERROR,
            details={"dll_path": str(resolved)},
        ) from exc

    _LIB_CACHE[cache_key] = lib
    return lib, resolved


def probe_dss_core(dll_path: Path | str | None = None) -> dict[str, Any]:
    """Non-throwing capability probe for `capabilities --json`."""
    resolved = resolve_dss_core_dll_path(dll_path)
    if resolved is None:
        return {
            "available": False,
            "dll_path": None,
            "version": None,
            "supported_versions": [6, 7],
        }
    try:
        lib, actual = load_dss_core_dll(resolved)
        raw_ver = lib.hec_dss_version_string()
        ver = raw_ver.decode("ascii", errors="replace").strip() if raw_ver else None
        return {
            "available": True,
            "dll_path": str(actual),
            "version": ver,
            "supported_versions": [6, 7],
        }
    except Exception as exc:
        return {
            "available": False,
            "dll_path": str(resolved),
            "version": None,
            "supported_versions": [6, 7],
            "error": str(exc),
        }


def _decode_cstr(raw: bytes) -> str:
    if b"\x00" in raw:
        raw = raw.split(b"\x00", 1)[0]
    return raw.decode("ascii", errors="replace").strip()


def _is_missing_value(val: float) -> bool:
    if not math.isfinite(val):
        return True
    if val <= HEC_DSS_UNDEFINED_THRESHOLD:
        return True
    if abs(val - HEC_DSS_MISSING_DOUBLE) <= 1e-6 or abs(val + 902.0) <= 1e-6:
        return True
    return False


def _clean_values(raw_values: list[float]) -> list[float | None]:
    return [None if _is_missing_value(v) else float(v) for v in raw_values]


def _compute_stats(values: list[float | None]) -> dict[str, Any]:
    valid = [v for v in values if v is not None]
    total = len(values)
    valid_count = len(valid)
    missing_count = total - valid_count
    if not valid:
        return {
            "count": total,
            "valid_count": 0,
            "missing_count": missing_count,
            "min": None,
            "max": None,
            "mean": None,
        }
    return {
        "count": total,
        "valid_count": valid_count,
        "missing_count": missing_count,
        "min": min(valid),
        "max": max(valid),
        "mean": sum(valid) / valid_count,
    }


def _split_pathname_parts(pathname: str) -> dict[str, str]:
    # Standard DSS pathname: /A/B/C/D/E/F/
    stripped = pathname.strip()
    if stripped.startswith("/"):
        stripped = stripped[1:]
    if stripped.endswith("/"):
        stripped = stripped[:-1]
    parts = stripped.split("/")
    while len(parts) < 6:
        parts.append("")
    return {
        "a": parts[0],
        "b": parts[1],
        "c": parts[2],
        "d": parts[3],
        "e": parts[4],
        "f": parts[5],
    }


def _open_dss_readonly(
    dss_file: Path | str,
    *,
    dll_path: Path | str | None = None,
) -> tuple[ctypes.CDLL, c_void_p, Path, int, str]:
    path = Path(dss_file)
    if not path.is_file():
        raise RasCliError(
            "DSS_FILE_NOT_FOUND",
            f"DSS file not found: {dss_file}",
            exit_code=EXIT_NOT_FOUND,
            details={"file": str(dss_file)},
        )

    lib, _ = load_dss_core_dll(dll_path)
    handle = c_void_p()
    bpath = str(path.resolve()).encode("utf-8")
    rc = int(lib.hec_dss_open_readonly(bpath, byref(handle)))
    if rc != HEC_DSS_OK or not handle.value:
        reason = _DSS_STATUS_MESSAGES.get(rc, f"status={rc}")
        code = "DSS_INVALID_FORMAT" if rc == HEC_DSS_ERR_FORMAT else "DSS_OPEN_FAILED"
        raise RasCliError(
            code,
            f"Failed to open DSS file {path.name}: {reason} (rc={rc})",
            exit_code=EXIT_VALIDATION if rc == HEC_DSS_ERR_FORMAT else EXIT_ERROR,
            details={"file": str(path), "rc": rc},
        )

    version = int(lib.hec_dss_get_version(handle))
    vbuf = create_string_buffer(32)
    lib.hec_dss_get_version_string(handle, vbuf, 32)
    version_str = _decode_cstr(vbuf.value)
    return lib, handle, path.resolve(), version, version_str


def _write_rfc4180_csv(csv_path: Path | str, header: list[str], rows: list[list[Any]]) -> dict[str, Any]:
    out_path = Path(csv_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("w", encoding="utf-8", newline="") as fh:
        writer = csv.writer(fh, dialect="excel", lineterminator="\r\n")
        writer.writerow(header)
        for row in rows:
            writer.writerow(["" if cell is None else cell for cell in row])
    return {
        "path": str(out_path.resolve()),
        "rows_written": len(rows),
        "columns": header,
    }


def dss_catalog(
    dss_file: Path | str,
    *,
    filter_text: str | None = None,
    limit: int | None = None,
    dll_path: Path | str | None = None,
) -> dict[str, Any]:
    """List DSS-6/DSS-7 catalog pathnames with optional substring filter and pagination limit."""
    if limit is not None and limit < 0:
        raise RasCliError(
            "INVALID_ARGUMENT",
            f"--limit must be >= 0 (got {limit})",
            exit_code=EXIT_VALIDATION,
            details={"limit": limit},
        )

    lib, handle, resolved, version, version_str = _open_dss_readonly(dss_file, dll_path=dll_path)
    try:
        total_count = int(lib.hec_dss_catalog_count(handle))
        pbuf = create_string_buffer(512)
        rt = c_int32()
        needle = filter_text.lower() if filter_text else None

        matched: list[dict[str, Any]] = []
        type_counts: dict[str, int] = {}
        for i in range(max(0, total_count)):
            rc = int(lib.hec_dss_catalog_get(handle, i, pbuf, 512, byref(rt)))
            if rc != HEC_DSS_OK:
                continue
            pathname = _decode_cstr(pbuf.value)
            if needle is not None and needle not in pathname.lower():
                continue
            code = int(rt.value)
            label = record_type_label(code)
            type_counts[label] = type_counts.get(label, 0) + 1
            matched.append(
                {
                    "pathname": pathname,
                    "record_type_code": code,
                    "record_type": label,
                    "parts": _split_pathname_parts(pathname),
                }
            )

        matched_count = len(matched)
        records = matched[:limit] if limit is not None else matched
        truncated = matched_count > len(records)

        return {
            "file": str(resolved),
            "dss_version": version,
            "dss_version_string": version_str,
            "record_count": total_count,
            "matched_count": matched_count,
            "returned_count": len(records),
            "truncated": truncated,
            "filter": filter_text,
            "limit": limit,
            "type_counts": type_counts,
            "records": records,
        }
    finally:
        lib.hec_dss_close(handle)


def _read_time_series(
    lib: ctypes.CDLL,
    handle: c_void_p,
    pathname: str,
    bpath: bytes,
    *,
    resolved: Path,
    version: int,
    version_str: str,
    rt: int,
    limit: int | None,
    csv_path: Path | str | None,
) -> dict[str, Any]:
    info = HecDssTsInfo()
    rc = int(lib.hec_dss_read_ts_info(handle, bpath, byref(info)))
    if rc != HEC_DSS_OK:
        reason = _DSS_STATUS_MESSAGES.get(rc, f"status={rc}")
        raise RasCliError(
            "DSS_READ_FAILED",
            f"Failed to read time-series header for {pathname}: {reason} (rc={rc})",
            exit_code=EXIT_ERROR,
            details={"file": str(resolved), "pathname": pathname, "rc": rc},
        )

    total_n = max(0, int(info.number_values))
    raw_times: list[int] = []
    raw_vals: list[float] = []
    if total_n > 0:
        t_arr = (c_int32 * total_n)()
        v_arr = (c_double * total_n)()
        rc = int(lib.hec_dss_read_ts(handle, bpath, byref(info), t_arr, v_arr, total_n))
        if rc != HEC_DSS_OK:
            reason = _DSS_STATUS_MESSAGES.get(rc, f"status={rc}")
            raise RasCliError(
                "DSS_READ_FAILED",
                f"Failed to read time-series data for {pathname}: {reason} (rc={rc})",
                exit_code=EXIT_ERROR,
                details={"file": str(resolved), "pathname": pathname, "rc": rc},
            )
        raw_times = [int(t_arr[i]) for i in range(total_n)]
        raw_vals = [float(v_arr[i]) for i in range(total_n)]

    gran = int(info.time_granularity_sec) or 60
    base_julian = int(info.julian_base_date)
    cleaned_all = _clean_values(raw_vals)
    stats = _compute_stats(cleaned_all)

    sel_n = min(total_n, limit) if limit is not None else total_n
    sel_values = cleaned_all[:sel_n]
    truncated = total_n > sel_n

    dbuf = create_string_buffer(32)
    tbuf = create_string_buffer(32)
    sel_timestamps: list[str] = []
    for t_unit in raw_times[:sel_n]:
        rc_dt = int(lib.hec_dss_get_date_and_time(t_unit, gran, base_julian, dbuf, 32, tbuf, 32))
        if rc_dt == HEC_DSS_OK:
            d_str = _decode_cstr(dbuf.value)
            t_str = _decode_cstr(tbuf.value)
            sel_timestamps.append(f"{d_str} {t_str}".strip())
        else:
            sel_timestamps.append(str(t_unit))

    units = _decode_cstr(info.units)
    data_type = _decode_cstr(info.data_type)
    time_zone = _decode_cstr(info.time_zone)

    csv_info = None
    if csv_path is not None:
        csv_rows = [[ts, val] for ts, val in zip(sel_timestamps, sel_values)]
        csv_info = _write_rfc4180_csv(csv_path, ["timestamp", "value"], csv_rows)

    return {
        "file": str(resolved),
        "dss_version": version,
        "dss_version_string": version_str,
        "pathname": pathname,
        "kind": "time_series",
        "record_type_code": rt,
        "record_type": record_type_label(rt),
        "is_irregular": bool(info.is_irregular),
        "is_double": bool(info.is_double),
        "interval_sec": int(info.interval_sec),
        "time_granularity_sec": gran,
        "units": units,
        "data_type": data_type,
        "time_zone": time_zone,
        "total_count": total_n,
        "returned_count": sel_n,
        "truncated": truncated,
        "stats": stats,
        "timestamps": sel_timestamps,
        "values": sel_values,
        "csv_exported": csv_info,
    }


def _read_paired_data(
    lib: ctypes.CDLL,
    handle: c_void_p,
    pathname: str,
    bpath: bytes,
    *,
    resolved: Path,
    version: int,
    version_str: str,
    rt: int,
    limit: int | None,
    csv_path: Path | str | None,
) -> dict[str, Any]:
    info = HecDssPdInfo()
    rc = int(lib.hec_dss_read_pd_info(handle, bpath, byref(info)))
    if rc != HEC_DSS_OK:
        reason = _DSS_STATUS_MESSAGES.get(rc, f"status={rc}")
        raise RasCliError(
            "DSS_READ_FAILED",
            f"Failed to read paired-data header for {pathname}: {reason} (rc={rc})",
            exit_code=EXIT_ERROR,
            details={"file": str(resolved), "pathname": pathname, "rc": rc},
        )

    n_ord = max(0, int(info.number_ordinates))
    n_crv = max(0, int(info.number_curves))
    n_val = n_ord * n_crv

    raw_ords: list[float] = []
    raw_vals: list[float] = []
    if n_ord > 0:
        o_arr = (c_double * n_ord)()
        v_arr = (c_double * max(1, n_val))()
        rc = int(lib.hec_dss_read_pd(handle, bpath, byref(info), o_arr, n_ord, v_arr, n_val))
        if rc != HEC_DSS_OK:
            reason = _DSS_STATUS_MESSAGES.get(rc, f"status={rc}")
            raise RasCliError(
                "DSS_READ_FAILED",
                f"Failed to read paired-data values for {pathname}: {reason} (rc={rc})",
                exit_code=EXIT_ERROR,
                details={"file": str(resolved), "pathname": pathname, "rc": rc},
            )
        raw_ords = [float(o_arr[i]) for i in range(n_ord)]
        raw_vals = [float(v_arr[i]) for i in range(n_val)]

    x_all = _clean_values(raw_ords)
    curves_all: list[list[float | None]] = []
    for c in range(n_crv):
        start = c * n_ord
        curves_all.append(_clean_values(raw_vals[start : start + n_ord]))

    units_ind = _decode_cstr(info.units_ind)
    type_ind = _decode_cstr(info.type_ind)
    units_dep = _decode_cstr(info.units_dep)
    type_dep = _decode_cstr(info.type_dep)

    x_label = type_ind or "x"
    y_label = type_dep or "y"
    curve_labels = [f"curve_{c + 1}" for c in range(n_crv)]

    sel_n = min(n_ord, limit) if limit is not None else n_ord
    sel_x = x_all[:sel_n]
    sel_curves = [curve[:sel_n] for curve in curves_all]
    truncated = n_ord > sel_n

    x_stats = _compute_stats(x_all)
    curve_stats = [_compute_stats(curve) for curve in curves_all]

    csv_info = None
    if csv_path is not None:
        header = [x_label, *curve_labels]
        csv_rows = [
            [sel_x[i], *[sel_curves[c][i] for c in range(n_crv)]]
            for i in range(sel_n)
        ]
        csv_info = _write_rfc4180_csv(csv_path, header, csv_rows)

    return {
        "file": str(resolved),
        "dss_version": version,
        "dss_version_string": version_str,
        "pathname": pathname,
        "kind": "paired_data",
        "record_type_code": rt,
        "record_type": record_type_label(rt),
        "is_double": bool(info.is_double),
        "independent_is_x": bool(info.independent_is_x),
        "number_ordinates": n_ord,
        "number_curves": n_crv,
        "units_ind": units_ind,
        "type_ind": type_ind,
        "units_dep": units_dep,
        "type_dep": type_dep,
        "labels": {
            "x": x_label,
            "y": y_label,
            "curves": curve_labels,
        },
        "total_count": n_ord,
        "returned_count": sel_n,
        "truncated": truncated,
        "stats": {
            "x": x_stats,
            "curves": curve_stats,
        },
        "x": sel_x,
        "curves": sel_curves,
        "csv_exported": csv_info,
    }


def dss_read(
    dss_file: Path | str,
    *,
    pathname: str,
    limit: int | None = None,
    csv_path: Path | str | None = None,
    dll_path: Path | str | None = None,
) -> dict[str, Any]:
    """Read a DSS-6/DSS-7 time-series or paired-data record, optionally exporting RFC-4180 CSV."""
    if not pathname or not pathname.strip():
        raise RasCliError(
            "INVALID_ARGUMENT",
            "--path must be a non-empty DSS pathname (e.g. /A/B/C/D/E/F/).",
            exit_code=EXIT_VALIDATION,
        )
    if limit is not None and limit < 0:
        raise RasCliError(
            "INVALID_ARGUMENT",
            f"--limit must be >= 0 (got {limit})",
            exit_code=EXIT_VALIDATION,
            details={"limit": limit},
        )

    lib, handle, resolved, version, version_str = _open_dss_readonly(dss_file, dll_path=dll_path)
    try:
        bpath = pathname.encode("ascii", errors="strict")
    except UnicodeEncodeError as exc:
        lib.hec_dss_close(handle)
        raise RasCliError(
            "INVALID_ARGUMENT",
            f"DSS pathname must be ASCII: {pathname!r}",
            exit_code=EXIT_VALIDATION,
        ) from exc

    try:
        exists = int(lib.hec_dss_record_exists(handle, bpath))
        if exists <= 0:
            raise RasCliError(
                "DSS_RECORD_NOT_FOUND",
                f"Record pathname not found in {resolved.name}: {pathname}",
                exit_code=EXIT_NOT_FOUND,
                details={"file": str(resolved), "pathname": pathname},
            )

        rt = int(lib.hec_dss_record_type(handle, bpath))
        if 100 <= rt < 200:
            return _read_time_series(
                lib,
                handle,
                pathname,
                bpath,
                resolved=resolved,
                version=version,
                version_str=version_str,
                rt=rt,
                limit=limit,
                csv_path=csv_path,
            )
        if 200 <= rt < 300:
            return _read_paired_data(
                lib,
                handle,
                pathname,
                bpath,
                resolved=resolved,
                version=version,
                version_str=version_str,
                rt=rt,
                limit=limit,
                csv_path=csv_path,
            )

        raise RasCliError(
            "DSS_UNSUPPORTED_RECORD_TYPE",
            f"Record type {rt} ({record_type_label(rt)}) is not supported for `dss read` "
            "(supported: time-series 100-199, paired-data 200-299).",
            exit_code=EXIT_VALIDATION,
            details={
                "file": str(resolved),
                "pathname": pathname,
                "record_type_code": rt,
                "record_type": record_type_label(rt),
            },
        )
    finally:
        lib.hec_dss_close(handle)


def dss_read_viewer_bundle(
    dss_file: Path | str,
    *,
    filter_text: str | None = None,
    max_records: int | None = 50,
    max_points_per_record: int = 2000,
    dll_path: Path | str | None = None,
) -> dict[str, Any]:
    """Open a DSS-6/DSS-7 file once and load catalog + up to `max_records` plottable TS/PD series."""
    if max_records is not None and max_records < 0:
        raise RasCliError(
            "INVALID_ARGUMENT",
            f"--max-records must be >= 0 (got {max_records})",
            exit_code=EXIT_VALIDATION,
            details={"max_records": max_records},
        )

    lib, handle, resolved, version, version_str = _open_dss_readonly(dss_file, dll_path=dll_path)
    try:
        total_count = int(lib.hec_dss_catalog_count(handle))
        pbuf = create_string_buffer(512)
        rt_out = c_int32()
        needle = filter_text.lower() if filter_text else None

        catalog_entries: list[dict[str, Any]] = []
        type_counts: dict[str, int] = {}
        series_list: list[dict[str, Any]] = []
        diagnostics: list[dict[str, str]] = []
        plottable_matched = 0

        for i in range(max(0, total_count)):
            rc = int(lib.hec_dss_catalog_get(handle, i, pbuf, 512, byref(rt_out)))
            if rc != HEC_DSS_OK:
                continue
            pathname = _decode_cstr(pbuf.value)
            if needle is not None and needle not in pathname.lower():
                continue
            code = int(rt_out.value)
            label = record_type_label(code)
            type_counts[label] = type_counts.get(label, 0) + 1
            parts = _split_pathname_parts(pathname)
            is_plottable = 100 <= code < 300
            if is_plottable:
                plottable_matched += 1

            series_idx: int | None = None
            can_load = is_plottable and (max_records is None or len(series_list) < max_records)
            if can_load:
                try:
                    bpath = pathname.encode("ascii", errors="strict")
                    if 100 <= code < 200:
                        rec = _read_time_series(
                            lib,
                            handle,
                            pathname,
                            bpath,
                            resolved=resolved,
                            version=version,
                            version_str=version_str,
                            rt=code,
                            limit=None,
                            csv_path=None,
                        )
                        orig_n = len(rec["values"])
                        downsampled = False
                        ts_vals = rec["timestamps"]
                        y_vals = rec["values"]
                        if max_points_per_record > 0 and orig_n > max_points_per_record:
                            sel = [
                                k * (orig_n - 1) // (max_points_per_record - 1)
                                for k in range(max_points_per_record)
                            ]
                            ts_vals = [ts_vals[k] for k in sel]
                            y_vals = [y_vals[k] for k in sel]
                            downsampled = True
                        series_idx = len(series_list)
                        series_list.append(
                            {
                                "index": series_idx,
                                "pathname": pathname,
                                "parts": parts,
                                "kind": "time_series",
                                "record_type_code": code,
                                "record_type": label,
                                "units": rec["units"],
                                "data_type": rec["data_type"],
                                "time_zone": rec["time_zone"],
                                "interval_sec": rec["interval_sec"],
                                "is_irregular": rec["is_irregular"],
                                "is_double": rec["is_double"],
                                "total_count": orig_n,
                                "returned_count": len(y_vals),
                                "downsampled": downsampled,
                                "stats": rec["stats"],
                                "timestamps": ts_vals,
                                "values": y_vals,
                            }
                        )
                    elif 200 <= code < 300:
                        rec = _read_paired_data(
                            lib,
                            handle,
                            pathname,
                            bpath,
                            resolved=resolved,
                            version=version,
                            version_str=version_str,
                            rt=code,
                            limit=None,
                            csv_path=None,
                        )
                        orig_n = len(rec["x"])
                        downsampled = False
                        x_vals = rec["x"]
                        curves_vals = rec["curves"]
                        if max_points_per_record > 0 and orig_n > max_points_per_record:
                            sel = [
                                k * (orig_n - 1) // (max_points_per_record - 1)
                                for k in range(max_points_per_record)
                            ]
                            x_vals = [x_vals[k] for k in sel]
                            curves_vals = [[c[k] for k in sel] for c in curves_vals]
                            downsampled = True
                        series_idx = len(series_list)
                        series_list.append(
                            {
                                "index": series_idx,
                                "pathname": pathname,
                                "parts": parts,
                                "kind": "paired_data",
                                "record_type_code": code,
                                "record_type": label,
                                "units_ind": rec["units_ind"],
                                "type_ind": rec["type_ind"],
                                "units_dep": rec["units_dep"],
                                "type_dep": rec["type_dep"],
                                "labels": rec["labels"],
                                "number_ordinates": orig_n,
                                "number_curves": rec["number_curves"],
                                "is_double": rec["is_double"],
                                "total_count": orig_n,
                                "returned_count": len(x_vals),
                                "downsampled": downsampled,
                                "stats": rec["stats"],
                                "x": x_vals,
                                "curves": curves_vals,
                            }
                        )
                except Exception as exc:
                    diagnostics.append(
                        {
                            "code": "DSS_RECORD_READ_SKIPPED",
                            "source": pathname,
                            "message": f"Skipped record {pathname}: {exc}",
                        }
                    )

            catalog_entries.append(
                {
                    "pathname": pathname,
                    "record_type_code": code,
                    "record_type": label,
                    "parts": parts,
                    "plottable": is_plottable,
                    "loaded": series_idx is not None,
                    "series_index": series_idx,
                }
            )

        truncated = plottable_matched > len(series_list)
        if truncated:
            diagnostics.append(
                {
                    "code": "DSS_RECORDS_TRUNCATED",
                    "source": str(resolved),
                    "message": (
                        f"Loaded {len(series_list)} of {plottable_matched} plottable records "
                        f"(max_records={max_records}). Pass --max-records or --filter to adjust."
                    ),
                }
            )

        return {
            "file": str(resolved),
            "file_name": resolved.name,
            "dss_version": version,
            "dss_version_string": version_str,
            "record_count": total_count,
            "matched_count": len(catalog_entries),
            "plottable_count": plottable_matched,
            "loaded_count": len(series_list),
            "truncated": truncated,
            "filter": filter_text,
            "max_records": max_records,
            "type_counts": type_counts,
            "catalog": catalog_entries,
            "series": series_list,
            "diagnostics": diagnostics,
        }
    finally:
        lib.hec_dss_close(handle)
