#!/usr/bin/env python3
"""Headless HEC-RAS 7.0.2 plan stager (.prj + .pNN + .gMM.hdf + .f/.u/.q/.s -> .pNN.tmp.hdf + .r/.x/.b).

Stages official 7.0.2 example projects into clean sandbox directories with valid
HDF5 temporary plan files and text workfiles accepted by shipped x64 compute engines
(RasGeomPreprocess.exe, RasSteady.exe, RasUnsteady.exe, RasQuasiSediment.exe).
"""

from __future__ import annotations

import argparse
import ctypes
from datetime import datetime, timedelta
import heapq
from itertools import groupby
import json
import math
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import xml.etree.ElementTree as ET

import numpy as np

REPO_ROOT = Path(__file__).resolve().parents[2]
HDF5_RAS_DIR = REPO_ROOT / "bench" / "ex1_702_steady_direct"
if str(HDF5_RAS_DIR) not in sys.path:
    sys.path.insert(0, str(HDF5_RAS_DIR))

import hdf5_ras  # noqa: E402

h5 = hdf5_ras.H5
H5T_NATIVE_INT32 = ctypes.c_int32.in_dll(h5, "H5T_NATIVE_INT32_g").value
H5T_NATIVE_FLOAT = ctypes.c_int32.in_dll(h5, "H5T_NATIVE_FLOAT_g").value
H5T_C_S1 = ctypes.c_int32.in_dll(h5, "H5T_C_S1_g").value

h5.H5Screate_simple.argtypes = [ctypes.c_int, ctypes.POINTER(ctypes.c_uint64), ctypes.c_void_p]
h5.H5Screate_simple.restype = ctypes.c_int64
h5.H5Ocopy.argtypes = [
    ctypes.c_int64,
    ctypes.c_char_p,
    ctypes.c_int64,
    ctypes.c_char_p,
    ctypes.c_int64,
    ctypes.c_int64,
]
h5.H5Ocopy.restype = ctypes.c_int
h5.H5Tinsert.argtypes = [ctypes.c_int32, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_int32]
h5.H5Tinsert.restype = ctypes.c_int

ASSET_DIRS = (
    "Land Classification",
    "Terrain",
    "GIS",
    "GISData",
    "GIS_Data",
    "Precipitation",
    "Soils Data",
    "External Dependencies",
)


def h5_exists(fid: int, path: str) -> bool:
    """Check HDF5 link existence segment-by-segment without emitting HDF5-DIAG errors."""
    parts = [p for p in path.strip("/").split("/") if p]
    cur = ""
    for part in parts:
        cur = f"{cur}/{part}"
        if h5.H5Lexists(fid, cur.encode("ascii"), 0) <= 0:
            return False
    return True


def _set_str_attr(loc_id: int, name: str, val: str) -> None:
    b = (val or " ").encode("ascii", errors="replace")
    tid = h5.H5Tcopy(H5T_C_S1)
    h5.H5Tset_size(tid, len(b))
    sid = h5.H5Screate(0)
    if h5.H5Aexists(loc_id, name.encode("ascii")) > 0:
        h5.H5Adelete(loc_id, name.encode("ascii"))
    aid = h5.H5Acreate2(loc_id, name.encode("ascii"), tid, sid, 0, 0)
    h5.H5Awrite(aid, tid, ctypes.create_string_buffer(b, len(b)))
    h5.H5Aclose(aid)
    h5.H5Sclose(sid)
    h5.H5Tclose(tid)


def _set_i32_attr(loc_id: int, name: str, val: int) -> None:
    sid = h5.H5Screate(0)
    if h5.H5Aexists(loc_id, name.encode("ascii")) > 0:
        h5.H5Adelete(loc_id, name.encode("ascii"))
    aid = h5.H5Acreate2(loc_id, name.encode("ascii"), H5T_NATIVE_INT32, sid, 0, 0)
    h5.H5Awrite(aid, H5T_NATIVE_INT32, (ctypes.c_int32 * 1)(int(val)))
    h5.H5Aclose(aid)
    h5.H5Sclose(sid)


def _set_f32_attr(loc_id: int, name: str, val: float) -> None:
    sid = h5.H5Screate(0)
    if h5.H5Aexists(loc_id, name.encode("ascii")) > 0:
        h5.H5Adelete(loc_id, name.encode("ascii"))
    aid = h5.H5Acreate2(loc_id, name.encode("ascii"), H5T_NATIVE_FLOAT, sid, 0, 0)
    h5.H5Awrite(aid, H5T_NATIVE_FLOAT, (ctypes.c_float * 1)(float(val)))
    h5.H5Aclose(aid)
    h5.H5Sclose(sid)


def _set_arr_attr(loc_id: int, name: str, arr: list, dtype_kind: str) -> None:
    if not arr:
        return
    dims = (ctypes.c_uint64 * 1)(len(arr))
    sid = h5.H5Screate_simple(1, dims, None)
    if h5.H5Aexists(loc_id, name.encode("ascii")) > 0:
        h5.H5Adelete(loc_id, name.encode("ascii"))
    if dtype_kind == "str":
        enc = [str(s).encode("ascii", errors="replace") for s in arr]
        max_len = max(1, max(len(x) for x in enc))
        tid = h5.H5Tcopy(H5T_C_S1)
        h5.H5Tset_size(tid, max_len)
        h5.H5Tset_strpad(tid, 1)
        aid = h5.H5Acreate2(loc_id, name.encode("ascii"), tid, sid, 0, 0)
        buf = ctypes.create_string_buffer(
            b"".join(x.ljust(max_len, b"\x00") for x in enc),
            max_len * len(arr),
        )
        h5.H5Awrite(aid, tid, buf)
        h5.H5Aclose(aid)
        h5.H5Tclose(tid)
    elif dtype_kind == "i32":
        aid = h5.H5Acreate2(loc_id, name.encode("ascii"), H5T_NATIVE_INT32, sid, 0, 0)
        h5.H5Awrite(aid, H5T_NATIVE_INT32, (ctypes.c_int32 * len(arr))(*[int(v) for v in arr]))
        h5.H5Aclose(aid)
    elif dtype_kind == "f32":
        aid = h5.H5Acreate2(loc_id, name.encode("ascii"), H5T_NATIVE_FLOAT, sid, 0, 0)
        h5.H5Awrite(aid, H5T_NATIVE_FLOAT, (ctypes.c_float * len(arr))(*[float(v) for v in arr]))
        h5.H5Aclose(aid)
    h5.H5Sclose(sid)


def _read_attr_str(obj_id: int, name: str) -> str | None:
    if h5.H5Aexists(obj_id, name.encode("ascii")) <= 0:
        return None
    aid = h5.H5Aopen(obj_id, name.encode("ascii"), 0)
    tid = h5.H5Aget_type(aid)
    sz = h5.H5Tget_size(tid)
    buf = ctypes.create_string_buffer(max(1, sz + 1))
    h5.H5Aread(aid, tid, buf)
    h5.H5Tclose(tid)
    h5.H5Aclose(aid)
    return buf.raw[:sz].split(b"\x00", 1)[0].decode("ascii", errors="replace").strip()


def _write_ds(fid: int, dpath: str, arr: np.ndarray, tid: int) -> int:
    parent = "/" + "/".join(p for p in dpath.strip("/").split("/")[:-1])
    if parent != "/":
        hdf5_ras._ensure_group(fid, parent)
    ep = ("/" + dpath.lstrip("/")).encode("ascii")
    if h5_exists(fid, dpath):
        h5.H5Ldelete(fid, ep, 0)
    arr_c = np.ascontiguousarray(arr)
    dims = (ctypes.c_uint64 * arr_c.ndim)(*arr_c.shape)
    sid = h5.H5Screate_simple(arr_c.ndim, dims, None)
    did = h5.H5Dcreate2(fid, ep, tid, sid, 0, 0, 0)
    h5.H5Dwrite(did, tid, 0, 0, 0, arr_c.ctypes.data_as(ctypes.c_void_p))
    h5.H5Sclose(sid)
    return did


def _write_f32_ds(fid: int, dpath: str, arr) -> int:
    return _write_ds(fid, dpath, np.asarray(arr, dtype=np.float32), H5T_NATIVE_FLOAT)


def _write_i32_ds(fid: int, dpath: str, arr) -> int:
    return _write_ds(fid, dpath, np.asarray(arr, dtype=np.int32), H5T_NATIVE_INT32)


def _write_str_ds(fid: int, dpath: str, vals: list[str], slen: int) -> None:
    parent = "/" + "/".join(p for p in dpath.strip("/").split("/")[:-1])
    if parent != "/":
        hdf5_ras._ensure_group(fid, parent)
    ep = ("/" + dpath.lstrip("/")).encode("ascii")
    if h5_exists(fid, dpath):
        h5.H5Ldelete(fid, ep, 0)
    tid = h5.H5Tcopy(H5T_C_S1)
    h5.H5Tset_size(tid, slen)
    h5.H5Tset_strpad(tid, 1)  # H5T_STR_NULLPAD
    dims = (ctypes.c_uint64 * 1)(len(vals))
    sid = h5.H5Screate_simple(1, dims, None)
    did = h5.H5Dcreate2(fid, ep, tid, sid, 0, 0, 0)
    raw = b"".join(str(v).encode("ascii", errors="replace")[:slen].ljust(slen, b"\x00") for v in vals)
    buf = ctypes.create_string_buffer(raw, len(raw))
    h5.H5Dwrite(did, tid, 0, 0, 0, buf)
    h5.H5Dclose(did)
    h5.H5Sclose(sid)
    h5.H5Tclose(tid)


def _write_compound_ds(fid: int, dpath: str, fields: list[tuple[str, str, int]], rows: list[dict[str, object]]) -> None:
    """Write a 1D HDF5 compound dataset. fields: [(name, 'str'|'f32'|'i32', size_or_4)]."""
    parent = "/" + "/".join(p for p in dpath.strip("/").split("/")[:-1])
    if parent != "/":
        hdf5_ras._ensure_group(fid, parent)
    ep = ("/" + dpath.lstrip("/")).encode("ascii")
    if h5_exists(fid, dpath):
        h5.H5Ldelete(fid, ep, 0)
    dt_spec = []
    for nm, kind, sz in fields:
        if kind == "str":
            dt_spec.append((nm, f"S{sz}"))
        elif kind == "f32":
            dt_spec.append((nm, "<f4"))
        elif kind == "i32":
            dt_spec.append((nm, "<i4"))
    dt = np.dtype(dt_spec)
    arr = np.zeros(len(rows), dtype=dt)
    for idx, row in enumerate(rows):
        for nm, kind, sz in fields:
            val = row.get(nm, "" if kind == "str" else 0)
            if kind == "str":
                arr[idx][nm] = str(val).encode("ascii", errors="replace")[:sz]
            elif kind == "f32":
                arr[idx][nm] = float(val)
            else:
                arr[idx][nm] = int(val)
    tid = h5.H5Tcreate(6, dt.itemsize)
    str_tids: list[int] = []
    for nm, kind, sz in fields:
        off = dt.fields[nm][1]
        if kind == "str":
            ts = h5.H5Tcopy(H5T_C_S1)
            h5.H5Tset_size(ts, sz)
            h5.H5Tset_strpad(ts, 1)
            str_tids.append(ts)
            h5.H5Tinsert(tid, nm.encode("ascii"), off, ts)
        elif kind == "f32":
            h5.H5Tinsert(tid, nm.encode("ascii"), off, H5T_NATIVE_FLOAT)
        else:
            h5.H5Tinsert(tid, nm.encode("ascii"), off, H5T_NATIVE_INT32)
    dims = (ctypes.c_uint64 * 1)(len(rows))
    sid = h5.H5Screate_simple(1, dims, None)
    did = h5.H5Dcreate2(fid, ep, tid, sid, 0, 0, 0)
    if rows:
        h5.H5Dwrite(did, tid, 0, 0, 0, arr.ctypes.data_as(ctypes.c_void_p))
    h5.H5Dclose(did)
    h5.H5Sclose(sid)
    for ts in str_tids:
        h5.H5Tclose(ts)
    h5.H5Tclose(tid)


def _fnum(s: str | None, default: float = 0.0) -> float:
    if s is None:
        return default
    t = str(s).strip()
    if not t:
        return default
    try:
        return float(t)
    except ValueError:
        return default


def _inum(s: str | None, default: int = 0) -> int:
    if s is None:
        return default
    t = str(s).strip()
    if not t:
        return default
    try:
        return int(float(t))
    except ValueError:
        return default


def _resolve_htab(start: float, step: float, count: int, points: list, attrs: dict) -> tuple[float, float, int]:
    """Legacy geometries use zero for an automatic hydraulic table length."""
    if count > 0:
        return start, step, count
    if attrs.get("HP Count", 0) > 0 and attrs.get("HP Vert Incr", 0) > 0:
        return attrs["HP Start Elev"], attrs["HP Vert Incr"], attrs["HP Count"]
    if step <= 0 or not points:
        raise ValueError("Cannot generate a hydraulic table without elevations and a positive increment")
    # Keep the text increment and cover the surveyed section, with at least the
    # same number of levels as a section with the count omitted.
    top = max(z for _, z in points)
    return start, step, max(20, math.ceil((top - start) / step))


def _parse_culv(cp: list[str], bar_stas: list[float], bot_n: float) -> dict[str, object]:
    nb = _inum(cp[11] if len(cp) > 11 else "1", 1)
    return {
        "shape": _inum(cp[0] if cp else "1", 1),
        "rise": _fnum(cp[1] if len(cp) > 1 else "0", 0.0),
        "span": _fnum(cp[2]) if len(cp) > 2 and cp[2] else None,
        "length": _fnum(cp[3] if len(cp) > 3 else "0", 0.0),
        "mann_n": _fnum(cp[4] if len(cp) > 4 else "0.013", 0.013),
        "ke": _fnum(cp[5] if len(cp) > 5 else "0.5", 0.5),
        "kexit": _fnum(cp[6] if len(cp) > 6 else "1.0", 1.0),
        "chart": _inum(cp[7] if len(cp) > 7 else "1", 1),
        "scale": _inum(cp[8] if len(cp) > 8 else "1", 1),
        "us_inv": _fnum(cp[9] if len(cp) > 9 else "0", 0.0),
        "ds_inv": _fnum(cp[10] if len(cp) > 10 else "0", 0.0),
        "us_dist": _fnum(cp[14]) if len(cp) > 14 else 0.0,
        "n_barrels": max(1, nb),
        "name": cp[12] if len(cp) > 12 else "Culvert",
        "depth_blk": _fnum(cp[14]) if len(cp) > 14 and cp[14] else None,
        "barrel_stas": [(bar_stas[2 * k], bar_stas[2 * k + 1]) for k in range(max(1, nb)) if 2 * k + 1 < len(bar_stas)],
        "bot_n": bot_n,
    }

def _culvert_record(lines: list[str], index: int) -> tuple[dict, int]:
    values = [v.strip() for v in lines[index].split("=", 1)[1].split(",")]
    if len(values) < 12 or not 0 < _inum(values[11]) <= 10000:
        raise ValueError("涵洞缺少有效的孔数或进出口参数")
    count = int(values[11])
    stations, end = _steady_read_f8_fixed(lines, index + 1, 2 * count, float("nan"))
    if len(stations) != count * 2 or not all(np.isfinite(stations)):
        raise ValueError("涵洞孔数与进出口中心桩号不一致")
    bottom = 0.0
    while end < len(lines) and lines[end].startswith(("BC Culvert Barrel=", "IW Culvert Barrel=", "LW Culvert Barrel=")):
        end += 1
    if end < len(lines) and lines[end].startswith(("IW Culv Bottom n=", "LW Culv Bottom n=", "Culvert Bottom n=")):
        bottom = float(lines[end].split("=", 1)[1])
        end += 1
    cv = _parse_culv(values, stations, bottom)
    if min(cv["rise"], cv["length"], cv["mann_n"]) <= 0:
        raise ValueError("涵洞高度、长度和糙率必须大于零")
    return cv, end


def _culvert_lines(groups: list[dict]) -> list[str]:
    lines = []
    for cv in groups:
        lines.extend([
            _steady_i8(cv["shape"]) + _steady_i8(cv["n_barrels"]) + f"{cv['name'][:16]:<16}"
            + _steady_l8(False) + _steady_i8(0) * 2 + _steady_l8(False)
            + _steady_f8_num(cv["bot_n"] or cv["mann_n"]),
            "".join(_steady_i8(n) for n in (cv["chart"], cv["scale"], 20, 0)),
            "".join(_steady_f8_num(v) for v in (
                cv["mann_n"], cv["ke"], cv["kexit"], cv["rise"], cv["span"], cv["length"],
                cv["us_inv"], cv["ds_inv"], 0.01, 0.001, cv["depth_blk"])),
            *_steady_wrap_pairs(cv["barrel_stas"]),
        ])
    return lines


def _crossing(lines: list[str], index: int, kind: int, river: str, reach: str, rs: str) -> tuple[int, dict]:
    """Read both faces of the road, the low chords, piers and barrel groups."""
    end, st = _parse_structure(lines, index, kind, river, reach, rs)
    st.update(type="Bridge" if kind == 3 else "Culvert", piers=[], coef=[], limits={},
              momentum_friction=True, momentum_weight=False, pressure_eg=True, critical_us=True)
    i = index + 1
    while i < end:
        line = lines[i]
        if line.startswith("Bridge Culvert-"):
            # The first dash is a delimiter. Negative one also means true.
            switches = line.removeprefix("Bridge Culvert-").split(",")
            for key, raw in zip(("momentum_friction", "momentum_weight", "pressure_eg", "critical_us"), switches):
                if raw.strip():
                    st[key] = bool(_inum(raw))
        if line.startswith("Deck Dist Width WeirC"):
            fields = [v.strip() for v in lines[i + 1].split(",")]
            st.update(distance=float(fields[0]), ww=float(fields[1]), wc=float(fields[2]),
                      skew=_fnum(fields[3]), submergence=_fnum(fields[8], 0.95), ogee=bool(_inum(fields[9])))
            i += 2
            st["spill_height"] = _fnum(fields[12], math.nan) if len(fields) > 12 else math.nan
            st["design_head"] = _fnum(fields[13], math.nan) if len(fields) > 13 else math.nan
            for side, count in zip(("US", "DS"), map(int, fields[4:6])):
                x, i = _steady_read_f8_fixed(lines, i, count, float("nan"))
                z, i = _steady_read_f8_fixed(lines, i, count, float("nan"))
                lid, i = _steady_read_f8_fixed(lines, i, count, float("nan"))
                if count < 2 or not all(np.isfinite(x + z)) or min(np.diff(x)) < 0:
                    raise ValueError(f"桥涵 {rs} 的桥面桩号或高程无效")
                st[side] = list(zip(x, z))
                st[side + "_lid"] = [(s, h) for s, h in zip(x, lid) if np.isfinite(h)]
            st["wm"] = min(y for _, y in st["US"])
            continue
        if line.startswith("Pier Skew, UpSta & Num, DnSta & Num="):
            values = line.split("=", 1)[1].split(",")
            pier = {}
            i += 1
            for side, offset in (("US", 1), ("DS", 3)):
                count = int(values[offset + 1])
                width, i = _steady_read_f8_fixed(lines, i, count, float("nan"))
                height, i = _steady_read_f8_fixed(lines, i, count, float("nan"))
                if count < 1 or not all(np.isfinite(width + height)):
                    raise ValueError(f"桥梁 {rs} 的桥墩剖面不完整")
                pier[side] = (float(values[offset]), list(zip(width, height)))
            st["piers"].append(pier)
            continue
        if line.startswith("Culvert="):
            fields = [v.strip() for v in line.split("=", 1)[1].split(",")]
            stations = [float(fields[10]), float(fields[12])]
            group = fields[:10] + [fields[11], "1"] + fields[13:]
            bottom = 0.0
            if i+1 < end and lines[i+1].startswith("Culvert Bottom n="):
                bottom = float(lines[i+1].split("=", 1)[1])
            st["culvs"].append(_parse_culv(group, stations, bottom))
        if line.startswith("Multiple Barrel Culv="):
            cv, i = _culvert_record(lines, i)
            st["culvs"].append(cv)
            continue
        if line.startswith("BC HTab "):
            key, value = line[8:].split("=", 1)
            st["limits"][key] = _fnum(value)
        if line.startswith("BC Use User HTab Curves=") and _inum(line.split("=", 1)[1]):
            raise ValueError(f"桥涵 {rs} 使用自定义水力曲线，请提供配套的几何工作文件")
        if line.startswith("BR Coef="):
            st["coef"] = [v.strip() for v in line.split("=", 1)[1].split(",")]
        i += 1
    if "US" not in st or (kind == 2 and not st["culvs"]) or (kind == 3 and not st["US_lid"]):
        raise ValueError(f"桥涵 {rs} 缺少桥面、桥底或涵洞尺寸")
    return end, st


def _bridge_opening(xs: dict, st: dict, side: str) -> tuple[list, list, list, list]:
    # Intersect channel and low chord at both horizontal and vertical breaks.
    bed = xs["sta_elev"]
    lid = st[side + "_lid"]
    if len(lid) < 2:
        raise ValueError(f"桥梁 {st['rs']} 缺少梁底高程")
    x, y = zip(*bed)
    def ground(s):
        return float(np.interp(s, x, y))

    segments = []
    for (a, za), (b, zb) in zip(lid, lid[1:]):
        if b <= a or a >= x[-1] or b <= x[0]:
            continue
        def chord(s):
            return za + (zb - za) * (s - a) / (b - a)
        stations = [max(a, x[0]), *(s for s in x if a < s < b), min(b, x[-1])]
        for u, v in zip(stations, stations[1:]):
            du, dv = chord(u) - ground(u), chord(v) - ground(v)
            if v <= u or max(du, dv) <= 0:
                continue
            if min(du, dv) < 0:
                cut = u + (v-u) * du / (du-dv)
                if du < 0:
                    u = cut
                else:
                    v = cut
            segments.append((u, chord(u), v, chord(v)))
    if not segments:
        raise ValueError(f"桥梁 {st['rs']} 的梁底与河床之间没有有效过水断面")
    left, right = segments[0][0], segments[-1][2]
    def ceiling(s):
        return max(z1 + (z2-z1)*(s-u)/(v-u) for u,z1,v,z2 in segments if u <= s <= v)
    raw = [(left, ground(left)), *((s,h) for s,h in bed if left < s < right), (right, ground(right))]
    roof = [(left, ground(left))]
    for u, z1, v, z2 in segments:
        if roof[-1] != (u, z1):
            roof.append((u, z1))
        roof.append((v, z2))
    roof.append((right, ground(right)))
    piers = []
    for pier in st["piers"]:
        center, shape = pier[side]
        if not left < center < right:
            continue
        width = max(w for w, _ in shape)
        lo, hi = max(left, center-width/2), min(right, center+width/2)
        if hi > lo:
            piers.append((lo, hi))
    blocked = [(s,z) for s,z in raw if not any(lo <= s <= hi for lo,hi in piers)]
    for lo, hi in piers:
        blocked.extend([(lo,ground(lo)), (lo,ceiling(lo)), (hi,ceiling(hi)), (hi,ground(hi))])
    return raw, sorted(blocked, key=lambda p: p[0]), piers, roof


def _crossing_lines(st: dict, us: dict, ds: dict) -> tuple[list[str], int, int]:
    def record(*values):
        return "".join(_steady_l8(v) if isinstance(v, bool) else _steady_f8_num(v) for v in values)

    bridge = st["type"] == "Bridge"
    limits = st["limits"]
    lines = [
        f"NODE   {3 if bridge else 2}{st['rch'][:16]:<16}{st['rs'][:8]:<8}{'':24}{0:8d}{'':16}",
        record(50, 50, 20, limits.get("HWMax"), limits.get("TWMax"), 0, limits.get("MaxFlow")),
        record("HWMax" in limits, "TWMax" in limits, False, "MaxFlow" in limits),
    ]
    counts = [0, 0]
    def profile(points):
        # At a ground/chord intersection the two ordinates can round
        # to exactly the same 8-column record. Keep vertical faces.
        points = [next(group) for _, group in groupby(points, key=lambda xy: record(*xy))]
        lines.extend([_steady_i8(len(points)), *_steady_wrap_pairs(points)])
        counts[1] += len(points)

    def section(xs, points):
        counts[0] += len(xs["mann"])
        lines.append(record(1, False))
        profile(points)
        lines.extend(["Section - XS Manning's/Roughness Data", record(len(xs["mann"]), False, False, 0),
                      *_steady_wrap_pairs([(s, n) for s,n,_ in xs["mann"]]), _bank_and_levee_line(xs),
                      record(0, 0, False), record(len(xs["ineffective"]), False)])
        lines.extend(record(*area) for area in xs["ineffective"])
        lines.append(record(*xs["htab"]))

    for side, xs in (("US", us), ("DS", ds)):
        a, b = xs["sta_elev"][0][0], xs["sta_elev"][-1][0]
        deck = st[side]
        x, y = zip(*deck)
        clipped = [(a, float(np.interp(a, x, y))), *((s,h) for s,h in deck if a < s < b), (b, float(np.interp(b, x, y)))]
        section(xs, [point for point, _ in groupby(clipped)])
    lines.append(record(bool(st["skew"]), st["wc"], st["submergence"], st["ogee"], None, st["design_head"], False, False, True, False))
    if bridge:
        bc = st["coef"] + [""] * 12
        if _inum(bc[4]):
            raise ValueError(f"桥梁 {st['rs']} 使用 WSPRO，请提供配套的几何工作文件")
        low = max(z for _,z in st["US_lid"])
        # The UNET record orders Yarnell before momentum, unlike BR Coef.
        # The bridge method and the pressure criterion are separate fields.
        lines.extend([
            record(True, _inum(bc[10]), low, _fnum(bc[7],0.8), float(bc[6]) if bc[6] else None,
                   not bool(bc[6]), 0.01, 0.001, 20),
            record(bool(_inum(bc[0])), bool(_inum(bc[2])), False, bool(_inum(bc[8])),
                   bool(_inum(bc[1])), int(st["pressure_eg"])),
            record(st["distance"], st["ww"], us["C"] - st["distance"] - st["ww"],
                   st["momentum_friction"], st["momentum_weight"], st["critical_us"]),
            record(_fnum(bc[3], math.nan), _fnum(bc[9], math.nan), False, False),
        ])
        for side, xs in (("US", us), ("DS", ds)):
            raw, blocked, piers, lid = _bridge_opening(xs, st, side)
            section(xs, raw)
            lines.append(_steady_i8(0))
            profile(blocked)
            lines.extend([_steady_i8(len(piers)), *_steady_wrap_pairs(piers)])
            profile(lid)
        lines.append(_steady_i8(len(st["piers"])))
        for pier in st["piers"]:
            for side in ("US", "DS"):
                station, points = pier[side]
                lines.extend([record(len(points), station), *_steady_wrap_pairs(points)])
    else:
        groups = st["culvs"]
        first = groups[0]
        lines.append(record(len(groups), first["us_dist"], first["length"], first["depth_blk"],
                            False, False, False, min(h for _,h in us["sta_elev"]), min(h for _,h in ds["sta_elev"])))
        lines.extend(_culvert_lines(groups))
    lines.append(_steady_l8(False))
    return lines, counts[0], counts[1]



def _parse_structure(lines: list[str], i: int, rtype: int, riv: str, rch: str, rs: str) -> tuple[int, dict]:
    stype = "Inline Structure" if rtype == 5 else "Lateral Structur"
    us_type, us_sa, ds_type, ds_sa = "River", "", "River", ""
    weir_coef, weir_width, weir_min = 3.0, 20.0, float("nan")
    lw_dist, lw_span, flap = 0.0, 0, 0
    prof, gates, culvs = [], [], []
    distance, submergence, ogee, spill_height, design_head = 0.0, 0.95, False, 0.0, 0.0
    edited = ""
    j = i + 1
    while j < len(lines) and not lines[j].startswith(("Type RM Length L Ch R =", "Storage Area=", "River Reach=", "Connection=")):
        s = lines[j]
        if s.startswith("Node Last Edited Time="):
            edited = s.split("=", 1)[1].strip()
        elif s.startswith("Lateral Weir End="):
            ep = s.split("=", 1)[1].split(",")
            if len(ep) >= 4 and ep[3].strip():
                ds_type, ds_sa = "Storage Area", ep[3].strip()
        elif s.startswith("Lateral Weir Distance="):
            lw_dist = _fnum(s.split("=", 1)[1], 0.0)
        elif s.startswith("Lateral Weir TW Multiple XS="):
            lw_span = _inum(s.split("=", 1)[1], 0)
        elif s.startswith("Lateral Weir WD="):
            weir_width = _fnum(s.split("=", 1)[1], weir_width)
        elif s.startswith("Lateral Weir Coef="):
            weir_coef = _fnum(s.split("=", 1)[1], weir_coef)
        elif s.startswith(("Lateral Weir Flap Gates=", "Inline Weir Flap Gates=")):
            flap = _inum(s.split("=", 1)[1], 0)
        elif s.startswith(("Lateral Weir SE=", "#Inline Weir SE=")):
            cnt = _inum(s.split("=", 1)[1], 0)
            j += 1
            vals = []
            while len(vals) < 2 * cnt and j < len(lines):
                row = lines[j]
                for k in range(0, len(row), 8):
                    chunk = row[k:k + 8].strip()
                    if chunk:
                        vals.append(float(chunk))
                j += 1
            for k in range(0, min(len(vals) - 1, 2 * cnt), 2):
                prof.append((vals[k], vals[k + 1]))
            continue
        elif s.startswith("IW Dist,WD,Coef") and j + 1 < len(lines):
            ip = lines[j + 1].split(",")
            distance = _fnum(ip[0])
            if len(ip) >= 9:
                submergence = _fnum(ip[4], 0.95)
                ogee = _inum(ip[6]) != 0
                spill_height, design_head = _fnum(ip[7]), _fnum(ip[8])
            if len(ip) > 1:
                weir_width = _fnum(ip[1], weir_width)
            if len(ip) > 2:
                weir_coef = _fnum(ip[2], weir_coef)
            if len(ip) > 5 and ip[5].strip():
                weir_min = _fnum(ip[5], float("nan"))
            j += 1
        elif s.startswith(("IW Gate Name", "LW Gate Name")) and j + 1 < len(lines):
            gp = lines[j + 1].split(",")
            gname = gp[0].strip() if len(gp) > 0 else "Gate #1"
            gw = _fnum(gp[1], 10.0) if len(gp) > 1 else 10.0
            gh = _fnum(gp[2], 10.0) if len(gp) > 2 else 10.0
            ginv = _fnum(gp[3], 0.0) if len(gp) > 3 else 0.0
            gcoef = _fnum(gp[4], 0.6) if len(gp) > 4 else 0.6
            e_o = _fnum(gp[6], 1.0) if len(gp) > 6 else 1.0
            e_h = _fnum(gp[7], 0.5) if len(gp) > 7 else 0.5
            gtype = _inum(gp[8], 0) if len(gp) > 8 else 0
            wcoef = _fnum(gp[9], 3.1) if len(gp) > 9 else 3.1
            nopen = _inum(gp[13], 1) if len(gp) > 13 else 1
            oc = _fnum(gp[15], 0.8) if len(gp) > 15 else 0.8
            if not 0 < nopen <= 10000:
                raise ValueError(f"闸门 {gname} 的孔数无效")
            centers, _ = _steady_read_f8_fixed(lines, j + 2, nopen, float("nan"))
            if not all(np.isfinite(centers)):
                raise ValueError(f"闸门 {gname} 缺少闸孔中心桩号")
            gates.append(dict(
                centers=centers, trunnion=_fnum(gp[14]) if len(gp) > 14 else 0.0,
                name=gname, openings=nopen, method=gtype, width=gw, height=gh, invert=ginv,
                sluice_cd=gcoef, radial_cd=gcoef, orif_cd=oc, weir_cd=wcoef, open_exp=e_o, head_exp=e_h,
            ))
            j += 1
        elif s.startswith(("IW Culv=", "LW Culv=")):
            cv, j = _culvert_record(lines, j)
            culvs.append(cv)
            continue
        j += 1
    if weir_min != weir_min and prof:
        weir_min = min(e for _, e in prof)
    return j, dict(
        edited=edited, distance=distance, submergence=submergence, ogee=ogee, spill_height=spill_height, design_head=design_head,
        type=stype, riv=riv, rch=rch, rs=rs, us_type=us_type, us_sa=us_sa,
        ds_type=ds_type, ds_sa=ds_sa, wc=weir_coef, wm=weir_min, ww=weir_width,
        lw_dist=lw_dist, lw_span=lw_span, flap=flap, prof=prof, gates=gates, culvs=culvs,
    )


def _write_structures(fid: int, structures: list[dict]) -> None:
    base = "/Geometry/Structures"
    attrs, indices, profile, gates, culverts = [], [], [], [], []
    openings, barrels = [], []
    piers, pier_data, coefficients = [], [], []
    for sid, st in enumerate(structures):
        attrs.append({
            "SNN ID": st["node"], "Connection": "", "Last Edited": st["edited"],
            "Mode": "Weir/Gate/Culverts" if st["type"].startswith(("Lateral", "Inline")) else "",
            "Culvert Groups": len(st["culvs"]), "Groupname": f"{st['riv']}, {st['rch']} ({st['rs']})",
            "Type": st["type"], "River": st["riv"], "Reach": st["rch"], "RS": st["rs"],
            "US Type": st["us_type"], "US SA/2D": st["us_sa"], "DS Type": st["ds_type"], "DS SA/2D": st["ds_sa"],
            "Weir Coef": st["wc"], "Weir Min Elevation": st["wm"], "Weir Width": st["ww"],
            "LW HW Distance": st["lw_dist"], "LW Span Multiple": st["lw_span"],
            "Culverts Flap Gates": st["flap"], "Gate Groups": len(st["gates"]),
        })
        info = {"Centerline Profile (Index)": len(profile), "Centerline Profile (Count)": len(st["prof"])}
        indices.append(info)
        profile.extend(st["prof"])
        limits = st.get("limits", {})
        attrs[-1].update({
            "HTAB FF Points": 50, "HTAB RC Count": 50, "HTAB RC Points": 20,
            "HTAB HW Max": limits.get("HWMax", 0), "HTAB TW Max": limits.get("TWMax", 0),
            "HTAB Max Flow": limits.get("MaxFlow", 0), "Upstream Distance": st["distance"],
            "Weir Max Submergence": st["submergence"],
            "Weir Design EG Head": st["design_head"], "Weir Design Spillway HT": st["spill_height"],
            "Use Friction in Momentum": int(st.get("momentum_friction", False)),
            "Use Weight in Momentum": int(st.get("momentum_weight", False)),
            "Use EG for Pressure Criteria": int(st.get("pressure_eg", False)),
            "Use Critical US": int(st.get("critical_us", False)),
        })
        for side in ("US", "DS"):
            for title, suffix in (("Weir", ""), ("Lid", "_lid")):
                points = st.get(side + suffix, [])
                info[f"{side} BR {title} Profile (Index)"] = len(profile)
                info[f"{side} BR {title} Profile (Count)"] = len(points)
                profile.extend(points)
        if st["type"] == "Bridge":
            bc = st["coef"] + [""] * 12
            coefficients.append({
                "Structure ID": sid, "Method": _inum(bc[10]), "Low Standard Step": int(bool(_inum(bc[0]))),
                "Use Momentum": int(bool(_inum(bc[1]))), "Momentum Cd": _fnum(bc[9], math.nan),
                "Use Yarnell": int(bool(_inum(bc[2]))), "Yarnell K": _fnum(bc[3], math.nan),
                "Use High Standard Step": int(bool(_inum(bc[8]))),
                "Submerged Inlet Cd": _fnum(bc[6], math.nan), "Submerged Inlet-Outlet Cd": _fnum(bc[7], math.nan),
            })
            for pier in st["piers"]:
                row = {"Structure ID": sid}
                for side in ("US", "DS"):
                    station, points = pier[side]
                    row[side + " Station"] = station
                    row[side + " Profile (Index)"] = len(pier_data)
                    row[side + " Profile (Count)"] = len(points)
                    pier_data.extend(points)
                piers.append(row)
        for gate in st["gates"]:
            for number, station in enumerate(gate["centers"], 1):
                openings.append({"Structure ID": sid, "Gate Group ID": len(gates), "Name": f"Opening #{number}",
                                 "Station": station, "Default Centerline": 1})
            gates.append({
                "Structure ID": sid, "Name": gate["name"], "Method": gate["method"], "Openings": gate["openings"],
                "Width": gate["width"], "Height": gate["height"], "Invert": gate["invert"],
                "Sluice Coef": gate["sluice_cd"], "Radial Coef": gate["radial_cd"], "Orifice Coef": gate["orif_cd"],
                "Weir Coef": gate["weir_cd"], "Open Exponent": gate["open_exp"], "Head Exponent": gate["head_exp"],
            })
        for culvert in st["culvs"]:
            for us, ds in culvert["barrel_stas"]:
                barrels.append({"Structure ID": sid, "Culvert Group ID": len(culverts),
                                "US Station": us, "DS Station": ds, "Default Centerline": 1})
            culverts.append({
                "Name": culvert["name"],
                "Structure ID": sid, "Shape": culvert["shape"], "Barrels": culvert["n_barrels"],
                "Rise": culvert["rise"], "Span": culvert["span"] or culvert["rise"], "Length": culvert["length"],
                "Mann Top": culvert["mann_n"], "Entrance Loss": culvert["ke"], "Exit Loss": culvert["kexit"],
                "US Invert": culvert["us_inv"], "DS Invert": culvert["ds_inv"],
                "Mann Bottom": culvert["bot_n"] or culvert["mann_n"], "Chart": culvert["chart"], "Scale": culvert["scale"],
            })
    _write_compound_ds(fid, base + "/Attributes", [
        ("HTAB FF Points", "i32", 4), ("HTAB RC Count", "i32", 4), ("HTAB RC Points", "i32", 4),
        ("HTAB HW Max", "f32", 4), ("HTAB TW Max", "f32", 4), ("HTAB Max Flow", "f32", 4),
        ("Upstream Distance", "f32", 4), ("Weir Max Submergence", "f32", 4),
        ("Weir Design EG Head", "f32", 4), ("Weir Design Spillway HT", "f32", 4),
        ("Use Friction in Momentum", "i32", 4), ("Use Weight in Momentum", "i32", 4),
        ("Use EG for Pressure Criteria", "i32", 4), ("Use Critical US", "i32", 4),
        ("SNN ID", "i32", 4), ("Connection", "str", 16), ("Last Edited", "str", 24),
        ("Mode", "str", 32), ("Culvert Groups", "i32", 4), ("Use Velocity into 2D", "i32", 4),
        ("Type", "str", 16), ("River", "str", 16), ("Reach", "str", 16), ("RS", "str", 16), ("Groupname", "str", 64),
        ("US Type", "str", 16), ("US SA/2D", "str", 16), ("DS Type", "str", 16), ("DS SA/2D", "str", 16),
        ("Weir Coef", "f32", 4), ("Weir Min Elevation", "f32", 4), ("Weir Width", "f32", 4),
        ("LW HW Distance", "f32", 4), ("LW Span Multiple", "i32", 4), ("Culverts Flap Gates", "i32", 4), ("Gate Groups", "i32", 4),
    ], attrs)
    _write_compound_ds(fid, base + "/Table Info", [
        ("Centerline Profile (Index)", "i32", 4), ("Centerline Profile (Count)", "i32", 4),
        *((f"{side} BR {part} Profile ({field})", "i32", 4)
          for side in ("US", "DS") for part in ("Weir", "Lid") for field in ("Index", "Count")),
    ], indices)
    if profile:
        h5.H5Dclose(_write_f32_ds(fid, base + "/Profile Data", profile))
    if coefficients:
        _write_compound_ds(fid, base + "/Bridge Coefficient Attributes", [
            ("Structure ID", "i32", 4), ("Method", "i32", 4), ("Low Standard Step", "i32", 4), ("Use Momentum", "i32", 4),
            ("Momentum Cd", "f32", 4), ("Use Yarnell", "i32", 4), ("Yarnell K", "f32", 4),
            ("Use High Standard Step", "i32", 4), ("Submerged Inlet Cd", "f32", 4),
            ("Submerged Inlet-Outlet Cd", "f32", 4),
        ], coefficients)
    if piers:
        _write_compound_ds(fid, base + "/Pier Attributes", [
            ("Structure ID", "i32", 4), ("US Station", "f32", 4), ("DS Station", "f32", 4),
            *((f"{side} Profile ({field})", "i32", 4) for side in ("US", "DS") for field in ("Index", "Count")),
        ], piers)
        h5.H5Dclose(_write_f32_ds(fid, base + "/Pier Data", pier_data))
    if gates:
        _write_compound_ds(fid, base + "/Gate Groups/Attributes", [
            ("Structure ID", "i32", 4), ("Name", "str", 32), ("Openings", "i32", 4), ("Method", "i32", 4),
            ("Width", "f32", 4), ("Height", "f32", 4), ("Invert", "f32", 4),
            ("Sluice Coef", "f32", 4), ("Radial Coef", "f32", 4), ("Orifice Coef", "f32", 4),
            ("Weir Coef", "f32", 4), ("Open Exponent", "f32", 4), ("Head Exponent", "f32", 4),
        ], gates)
        _write_compound_ds(fid, base + "/Gate Groups/Openings/Attributes", [
            ("Structure ID", "i32", 4), ("Gate Group ID", "i32", 4), ("Name", "str", 32),
            ("Station", "f32", 4), ("Default Centerline", "i32", 4),
        ], openings)
    if culverts:
        _write_compound_ds(fid, base + "/Culvert Groups/Attributes", [
            ("Structure ID", "i32", 4), ("Shape", "i32", 4), ("Barrels", "i32", 4),
            ("Rise", "f32", 4), ("Span", "f32", 4), ("Length", "f32", 4), ("Mann Top", "f32", 4),
            ("Entrance Loss", "f32", 4), ("Exit Loss", "f32", 4), ("US Invert", "f32", 4), ("DS Invert", "f32", 4),
            ("Mann Bottom", "f32", 4), ("Chart", "i32", 4), ("Scale", "i32", 4),
            ("Name", "str", 32),
        ], culverts)
        _write_compound_ds(fid, base + "/Culvert Groups/Barrels/Attributes", [
            ("Structure ID", "i32", 4), ("Culvert Group ID", "i32", 4), ("Name", "str", 32),
            ("US Station", "f32", 4), ("DS Station", "f32", 4), ("Default Centerline", "i32", 4),
        ], barrels)


def _storage_areas(lines: list[str]) -> list[dict]:
    areas = []
    for i, line in enumerate(lines):
        if not line.startswith("Storage Area="):
            continue
        name = line.split("=", 1)[1].split(",")[0].strip()
        area, minimum = 0.0, 0.0
        mode, is_2d = None, False
        curve = []
        for j in range(i + 1, len(lines)):
            entry = lines[j]
            if entry.startswith(("Storage Area=", "River Reach=", "Type RM Length", "Connection=")):
                break
            key, _, value = entry.partition("=")
            if key in ("Storage Area Area", "Storage Area Surface Area", "Storage Area Surface"):
                area = _fnum(value.split(",")[0], area)
            elif key == "Storage Area Min Elev":
                minimum = _fnum(value, minimum)
            elif key == "Storage Area Type":
                mode = _inum(value)
            elif key == "Storage Area Is2D":
                is_2d = value.strip().lower() in ("-1", "1", "true", "t")
            elif key == "Storage Area Vol Elev" and _inum(value) >= 2:
                values, _ = _steady_read_f8_fixed(lines, j + 1, 2 * _inum(value), float("nan"))
                curve = list(zip(values[::2], values[1::2]))
        # A constant-area record can carry an inactive, blank curve.
        if mode == 0 or is_2d:
            curve = []
        elif mode == 1 or curve:
            if (len(curve) < 2 or not np.isfinite(curve).all() or curve[0][1] != 0
                    or any(z1 <= z0 or v1 < v0 for (z0, v0), (z1, v1) in zip(curve, curve[1:]))):
                raise ValueError(f"Invalid elevation-volume curve for storage area {name}")
            minimum = curve[0][0]
        areas.append(dict(name=name, area=area, minimum=minimum, curve=curve, is_2d=is_2d))
    return areas


def _ineffective_areas(lines: list[str], index: int, profile: list[tuple[float, float]]) -> tuple[list, int]:
    count, _, mode = lines[index].split("=", 1)[1].partition(",")
    count = _inum(count)
    values, end = _steady_read_f8_fixed(lines, index + 1, 3 * count, float("nan"), cols_per_line=9)
    permanent = []
    if end < len(lines) and lines[end].startswith("Permanent Ineff="):
        end += 1
        while end < len(lines) and len(permanent) < count and "=" not in lines[end]:
            permanent.extend(token.upper() == "T" for token in lines[end].split())
            end += 1
    blocks = []
    for k in range(count):
        left, right, trigger = values[3*k:3*k+3]
        if not np.isfinite(trigger) or not profile:
            continue
        if _inum(mode) == 0:
            # Normal ineffective areas extend from the outer limits to the
            # specified stations. Older files use zero for the unused field.
            if k == 0:
                left = profile[0][0]
            elif k == 1:
                right = profile[-1][0]
        if right > left:
            blocks.append((left, right, trigger, k < len(permanent) and permanent[k]))
    return blocks, end


def _build_1d_geom_hdf_from_text(geom_path: Path, ghdf_path: Path, *, include_structures: bool = True) -> None:
    """Build minimal 1D .gNN.hdf from HEC-RAS geometry text when .gNN.hdf is absent."""
    lines = geom_path.read_text(encoding="latin-1", errors="replace").splitlines()
    riv, rch = "River", "Reach"
    xs_list: list[dict] = []
    sas = _storage_areas(lines)
    structs: list[dict] = []
    junctions = []
    junction_flags = ("Momentum", "Add Weight", "Add Friction", "Unsteady Energy")
    i = 0
    while i < len(lines):
        ln = lines[i]
        if ln.startswith("Junct Name="):
            junctions.append({"Name": ln.split("=", 1)[1].strip()})
        elif ln.startswith("Junct Desc=") and junctions:
            description, *flags = ln.split("=", 1)[1].rsplit(",", 4)
            junctions[-1]["Description"] = description.strip()
            for field, flag in zip(junction_flags, flags):
                junctions[-1][field] = int(_inum(flag, 0) != 0)
        elif ln.startswith("River Reach="):
            parts = ln.split("=", 1)[1].split(",")
            riv = parts[0].strip()
            rch = parts[1].strip() if len(parts) > 1 else ""
        elif ln.startswith("Type RM Length L Ch R ="):
            parts = ln.split("=", 1)[1].split(",")
            rtype = _inum(parts[0], 0)
            rs = parts[1].strip()
            ll = _fnum(parts[2] if len(parts) > 2 else "", 0.0)
            lc = _fnum(parts[3] if len(parts) > 3 else "", 0.0)
            lr = _fnum(parts[4] if len(parts) > 4 else "", 0.0)
            if rtype == 1:
                sta_elev, mann, banks = [], [], [0.0, 0.0]
                ineffective = []
                expansion, contraction = 0.3, 0.1
                hp_cnt, hp_z0, hp_dz = 20, 0.0, 1.0
                j = i + 1
                while j < len(lines) and not lines[j].startswith(("Type RM Length", "Storage Area=", "River Reach=", "Connection=")):
                    s = lines[j]
                    if s.startswith("#Sta/Elev="):
                        cnt = _inum(s.split("=", 1)[1].strip().split()[0], 0)
                        j += 1
                        vals = []
                        while len(vals) < 2 * cnt and j < len(lines):
                            row = lines[j]
                            for k in range(0, len(row), 8):
                                chunk = row[k : k + 8].strip()
                                if chunk:
                                    vals.append(_fnum(chunk))
                            j += 1
                        for k in range(0, 2 * cnt, 2):
                            if k + 1 < len(vals):
                                sta_elev.append((vals[k], vals[k + 1]))
                        continue
                    elif s.startswith("#Mann="):
                        cnt = _inum(s.split("=", 1)[1].strip().split(",")[0], 0)
                        records, j = _read_manning_records(lines, j + 1, cnt)
                        mann.extend(records)
                        continue
                    elif s.startswith("Exp/Cntr="):
                        expansion, contraction = _expansion_contraction(s)
                    elif s.startswith("#XS Ineff="):
                        ineffective, j = _ineffective_areas(lines, j, sta_elev)
                        continue
                    elif s.startswith("Bank Sta="):
                        bp = s.split("=", 1)[1].split(",")
                        if len(bp) >= 2:
                            banks = [_fnum(bp[0]), _fnum(bp[1])]
                    elif s.startswith("XS HTab Starting El and Incr="):
                        hp = s.split("=", 1)[1].split(",")
                        if len(hp) >= 3:
                            hp_z0 = _fnum(hp[0], 0.0)
                            hp_dz = _fnum(hp[1], 1.0)
                            hp_cnt = _inum(hp[2], 20)
                    j += 1
                if sta_elev and abs(hp_z0) < 1e-12:
                    hp_z0 = min(el for _, el in sta_elev)
                hp_z0, hp_dz, hp_cnt = _resolve_htab(hp_z0, hp_dz, hp_cnt, sta_elev, {})
                xs_list.append(dict(
                    riv=riv, rch=rch, rs=rs, ll=ll, lc=lc, lr=lr,
                    banks=banks, se=sta_elev, mann=[(s, n) for s, n, _ in _edge_roughness(mann, sta_elev)],
                    expansion=expansion, contraction=contraction, ineffective=ineffective, hp=(hp_cnt, hp_z0, hp_dz),
                ))
                i = j
                continue
            elif rtype in (2, 3, 5, 6):
                parse = _crossing if rtype in (2, 3) else _parse_structure
                j, structure = parse(lines, i, rtype, riv, rch, rs)
                structure["node"] = len(sas) + len(structs) + len(xs_list) + 1
                structs.append(structure)
                i = j
                continue
        i += 1

    fid = h5.H5Fcreate(str(ghdf_path).encode("ascii"), 2, 0, 0)
    try:
        hdf5_ras._ensure_group(fid, "/Geometry/Cross Sections")
        hdf5_ras._ensure_group(fid, "/Geometry/River Centerlines")
        hdf5_ras._ensure_group(fid, "/Geometry/Storage Areas")
        if junctions:
            hdf5_ras._ensure_group(fid, "/Geometry/Junctions")
            fields = [("Name", "str", 16), ("Description", "str", 64)]
            fields.extend((field, "i32", 4) for field in junction_flags)
            _write_compound_ds(fid, "/Geometry/Junctions/Attributes", fields, junctions)
        if xs_list:
            rows = []
            se_info = np.zeros((len(xs_list), 2), dtype=np.int32)
            mn_info = np.zeros((len(xs_list), 2), dtype=np.int32)
            ineffective_info = np.zeros_like(mn_info)
            blocks = []
            se_vals_all: list[tuple[float, float]] = []
            mn_vals_all: list[tuple[float, float]] = []
            for idx, x in enumerate(xs_list):
                rows.append({
                    "River": x["riv"],
                    "Reach": x["rch"],
                    "RS": x["rs"],
                    "Len Left": x["ll"],
                    "Len Channel": x["lc"],
                    "Len Right": x["lr"],
                    "Left Bank": x["banks"][0],
                    "Right Bank": x["banks"][1],
                    "Friction Mode": "Basic Mann n",
                    "Contr": x["contraction"],
                    "Expan": x["expansion"],
                    "HP Count": x["hp"][0],
                    "HP Start Elev": x["hp"][1],
                    "HP Vert Incr": x["hp"][2],
                    "HP LOB Slices": 5,
                    "HP Chan Slices": 5,
                    "HP ROB Slices": 5,
                })
                se_info[idx, 0] = len(se_vals_all)
                se_info[idx, 1] = len(x["se"])
                se_vals_all.extend(x["se"])
                mn_info[idx, 0] = len(mn_vals_all)
                mn_info[idx, 1] = len(x["mann"])
                mn_vals_all.extend(x["mann"])
                ineffective_info[idx] = len(blocks), len(x["ineffective"])
                for left, right, trigger, permanent in x["ineffective"]:
                    blocks.append({"Left Sta": left, "Right Sta": right, "Elevation": trigger, "Permanent": int(permanent)})
            xs_fields = [
                ("River", "str", 16), ("Reach", "str", 16), ("RS", "str", 16),
                ("Len Left", "f32", 4), ("Len Channel", "f32", 4), ("Len Right", "f32", 4),
                ("Left Bank", "f32", 4), ("Right Bank", "f32", 4),
                ("Friction Mode", "str", 16), ("Contr", "f32", 4), ("Expan", "f32", 4),
                ("HP Count", "i32", 4), ("HP Start Elev", "f32", 4), ("HP Vert Incr", "f32", 4),
                ("HP LOB Slices", "i32", 4), ("HP Chan Slices", "i32", 4), ("HP ROB Slices", "i32", 4),
            ]
            _write_compound_ds(fid, "/Geometry/Cross Sections/Attributes", xs_fields, rows)
            h5.H5Dclose(_write_i32_ds(fid, "/Geometry/Cross Sections/Station Elevation Info", se_info))
            se_arr = np.array(se_vals_all if se_vals_all else [(0.0, 0.0)], dtype=np.float32)
            h5.H5Dclose(_write_f32_ds(fid, "/Geometry/Cross Sections/Station Elevation Values", se_arr))
            h5.H5Dclose(_write_i32_ds(fid, "/Geometry/Cross Sections/Manning's n Info", mn_info))
            mn_arr = np.array(mn_vals_all if mn_vals_all else [(0.0, 0.03)], dtype=np.float32)
            h5.H5Dclose(_write_f32_ds(fid, "/Geometry/Cross Sections/Manning's n Values", mn_arr))
            if blocks:
                block_fields = [("Left Sta", "f32", 4), ("Right Sta", "f32", 4), ("Elevation", "f32", 4), ("Permanent", "i32", 4)]
                h5.H5Dclose(_write_i32_ds(fid, "/Geometry/Cross Sections/Ineffective Info", ineffective_info))
                _write_compound_ds(fid, "/Geometry/Cross Sections/Ineffective Blocks", block_fields, blocks)
        sa_fields = [("Name", "str", 16), ("Mode", "str", 16), ("Avg Area", "f32", 4), ("Min Elev", "f32", 4)]
        sa_rows = []
        curve_info = np.zeros((len(sas), 2), dtype=np.int32)
        curve_values = []
        for idx, sa in enumerate(sas):
            mode = "Elev Vol RC" if sa["curve"] else "Simple Area"
            sa_rows.append({"Name": sa["name"], "Mode": mode, "Avg Area": sa["area"], "Min Elev": sa["minimum"]})
            curve_info[idx] = len(curve_values), len(sa["curve"])
            curve_values.extend((volume, elevation) for elevation, volume in sa["curve"])
        _write_compound_ds(fid, "/Geometry/Storage Areas/Attributes", sa_fields, sa_rows)
        if curve_values:
            h5.H5Dclose(_write_i32_ds(fid, "/Geometry/Storage Areas/Volume Elevation Info", curve_info))
            h5.H5Dclose(_write_f32_ds(fid, "/Geometry/Storage Areas/Volume Elevation Values", np.asarray(curve_values, dtype=np.float32)))
        if structs and include_structures:
            _write_structures(fid, structs)
    finally:
        h5.H5Fclose(fid)


def _interval_days(iv_str: str) -> float:
    m = re.match(r"(\d+(?:\.\d+)?|\.\d+)\s*(SEC|MIN|HOUR|DAY)", (iv_str or "1HOUR").strip().upper())
    if not m:
        return 1.0 / 24.0
    n, u = float(m.group(1)), m.group(2)
    return n / {"SEC": 86400.0, "MIN": 1440.0, "HOUR": 24.0, "DAY": 1.0}[u]


def _flow_multiplier(setting: str) -> float:
    value = setting.split("=", 1)[1].strip()
    factor = float(value) if value else 1.0
    if not math.isfinite(factor):
        raise ValueError(f"Invalid hydrograph multiplier: {value}")
    return factor


def _boundary_days(boundary: dict, sim_start: str, count: int) -> np.ndarray:
    days = np.arange(count, dtype=np.float32) * np.float32(_interval_days(boundary["interval"]))
    if boundary.get("fixed"):
        date, _, time = boundary.get("fixed_start", "").partition(",")
        if not date.strip() or not time.strip():
            raise ValueError(f"Missing fixed start time for {boundary['bcline']}")
        offset = _parse_ras_dt(date, time) - _parse_ras_dt(*sim_start.split())
        days += np.float32(offset.total_seconds() / 86400.0)
    return days


def _populate_unsteady_bcs_from_u(tmp_hdf: Path, u_path: Path, sim_start_attr: str) -> None:
    """Populate missing 2D BCs and Precipitation Hydrographs from .uKK text into tmp_hdf."""
    if not u_path.exists():
        return
    lines = u_path.read_text(encoding="latin-1", errors="replace").splitlines()
    bcs: list[dict] = []
    cur: dict | None = None
    reading_arr: str | None = None
    arr_n = 0
    arr_vals: list[float] = []
    for ln in lines:
        if ln.startswith("Boundary Location="):
            if cur:
                bcs.append(cur)
            parts = [p.strip() for p in ln.split("=", 1)[1].split(",")]
            cur = {
                "sa2d": parts[5] if len(parts) > 5 else "",
                "bcline": parts[7] if len(parts) > 7 else "",
                "interval": "1HOUR",
                "kind": None,
                "vals": [],
                "slope": 0.001,
                "use_init_stage": False,
                "tw_check": True,
                "precip_vals": [],
                "precip_iv": "1HOUR",
            }
            reading_arr = None
            continue
        if cur is None:
            continue
        if reading_arr:
            for pos in range(0, len(ln), 8):
                tok = ln[pos : pos + 8].strip()
                if tok:
                    try:
                        arr_vals.append(float(tok))
                    except ValueError:
                        pass
            if len(arr_vals) >= arr_n:
                if reading_arr == "Precip":
                    cur["precip_vals"] = arr_vals[:arr_n]
                else:
                    cur["vals"] = arr_vals[:arr_n]
                reading_arr = None
            continue
        if ln.startswith("Interval="):
            cur["interval"] = ln.split("=", 1)[1].strip()
            cur["precip_iv"] = cur["interval"]
        elif ln.startswith("Flow Hydrograph="):
            cur["kind"] = "Flow"
            arr_n = _inum(ln.split("=", 1)[1].strip().split()[0], 0)
            arr_vals, reading_arr = [], "Flow"
        elif ln.startswith("Stage Hydrograph="):
            cur["kind"] = "Stage"
            arr_n = _inum(ln.split("=", 1)[1].strip().split()[0], 0)
            arr_vals, reading_arr = [], "Stage"
        elif ln.startswith("Precipitation Hydrograph="):
            arr_n = _inum(ln.split("=", 1)[1].strip().split()[0], 0)
            arr_vals, reading_arr = [], "Precip"
        elif ln.startswith("Use Fixed Start Time="):
            cur["fixed"] = ln.split("=", 1)[1].strip().lower() in ("true", "t", "-1", "1")
        elif ln.startswith("Fixed Start Date/Time="):
            cur["fixed_start"] = ln.split("=", 1)[1].strip()
        elif ln.startswith("Flow Hydrograph QMult="):
            cur["multiplier"] = _flow_multiplier(ln)
        elif ln.startswith("Flow Hydrograph Slope="):
            cur["slope"] = _fnum(ln.split("=", 1)[1].split(",")[0], cur["slope"])
        elif ln.startswith("Friction Slope="):
            cur["kind"] = "Normal"
            cur["slope"] = _fnum(ln.split("=", 1)[1].split(",")[0], cur["slope"])
        elif ln.startswith("Stage Hydrograph Use Initial Stage="):
            cur["use_init_stage"] = ln.split("=", 1)[1].strip() in ("-1", "1", "T", "True")
        elif ln.startswith("Stage Hydrograph TW Check="):
            cur["tw_check"] = ln.split("=", 1)[1].strip() in ("-1", "1", "T", "True")
    if cur:
        bcs.append(cur)

    bcs_2d = [b for b in bcs if b["sa2d"] and (b["bcline"] and b["kind"] or b["precip_vals"])]
    if not bcs_2d:
        return

    existing = set(hdf5_ras.list_hdf_paths(tmp_hdf))
    if "Geometry/GeomPreprocess/Node Info/Node Attributes" not in existing:
        return
    has_boundaries = any(
        p.startswith("Event Conditions/Unsteady/Boundary Conditions/") and p.count("/") >= 4
        for p in existing
    )
    # A supplied stage/flow boundary need not include local rainfall.
    if has_boundaries and not any(b["precip_vals"] for b in bcs_2d):
        return
    bclines: list[tuple[int, str, str]] = []
    node_idx_by_name: dict[str, int] = {}
    line_lengths: dict[int, float] = {}
    ext_faces: list[tuple[int, int, int, int, float, float]] = []
    fid = h5.H5Fopen(str(tmp_hdf).encode("ascii"), 0, 0)
    try:
        if "Geometry/Boundary Condition Lines/Attributes" in existing:
            did = h5.H5Dopen2(fid, b"/Geometry/Boundary Condition Lines/Attributes", 0)
            if did >= 0:
                tid = h5.H5Dget_type(did)
                sid = h5.H5Dget_space(did)
                dims = (ctypes.c_uint64 * 2)()
                h5.H5Sget_simple_extent_dims(sid, dims, None)
                n, esz = int(dims[0]), h5.H5Tget_size(tid)
                buf = (ctypes.c_ubyte * (n * esz))()
                h5.H5Dread(did, tid, 0, 0, 0, buf)
                raw = bytes(buf)
                nm_off, nm_sz, sa_off, sa_sz = 0, 64, 64, 64
                length_field = None
                h5.H5Tget_member_name.restype = ctypes.c_char_p
                for mi in range(h5.H5Tget_nmembers(tid)):
                    mn = h5.H5Tget_member_name(tid, mi).decode("ascii", errors="replace")
                    off = h5.H5Tget_member_offset(tid, mi)
                    mt = h5.H5Tget_member_type(tid, mi)
                    sz = h5.H5Tget_size(mt)
                    h5.H5Tclose(mt)
                    if mn == "Name":
                        nm_off, nm_sz = off, sz
                    elif mn == "SA-2D":
                        sa_off, sa_sz = off, sz
                    elif mn == "Length" and sz in (4, 8):
                        length_field = (off, "<f" if sz == 4 else "<d")
                for i_bc in range(n):
                    rec = raw[i_bc * esz : (i_bc + 1) * esz]
                    nm = rec[nm_off : nm_off + nm_sz].split(b"\x00", 1)[0].decode("ascii", errors="replace").strip()
                    sa = rec[sa_off : sa_off + sa_sz].split(b"\x00", 1)[0].decode("ascii", errors="replace").strip()
                    bclines.append((i_bc, nm, sa))
                    if length_field is not None:
                        offset, fmt = length_field
                        line_lengths[i_bc] = struct.unpack_from(fmt, rec, offset)[0]
                h5.H5Sclose(sid)
                h5.H5Tclose(tid)
                h5.H5Dclose(did)

        if "Geometry/GeomPreprocess/Node Info/Node Attributes" in existing:
            did = h5.H5Dopen2(fid, b"/Geometry/GeomPreprocess/Node Info/Node Attributes", 0)
            if did >= 0:
                tid = h5.H5Dget_type(did)
                sid = h5.H5Dget_space(did)
                dims = (ctypes.c_uint64 * 2)()
                h5.H5Sget_simple_extent_dims(sid, dims, None)
                n2, esz2 = int(dims[0]), h5.H5Tget_size(tid)
                buf2 = (ctypes.c_ubyte * (n2 * esz2))()
                h5.H5Dread(did, tid, 0, 0, 0, buf2)
                raw2 = bytes(buf2)
                for i_n in range(n2):
                    rec = raw2[i_n * esz2 : (i_n + 1) * esz2]
                    nt = int.from_bytes(rec[esz2 - 4 : esz2], "little", signed=True)
                    riv = rec[40:56].split(b"\x00", 1)[0].decode("ascii", errors="replace").strip()
                    if nt == 8:
                        node_idx_by_name[riv] = i_n + 1
                h5.H5Sclose(sid)
                h5.H5Tclose(tid)
                h5.H5Dclose(did)

        if "Geometry/Boundary Condition Lines/External Faces" in existing:
            did_ef = h5.H5Dopen2(fid, b"/Geometry/Boundary Condition Lines/External Faces", 0)
            if did_ef >= 0:
                tid_ef = h5.H5Dget_type(did_ef)
                sid_ef = h5.H5Dget_space(did_ef)
                dims_ef = (ctypes.c_uint64 * 2)()
                h5.H5Sget_simple_extent_dims(sid_ef, dims_ef, None)
                nef, sz_ef = int(dims_ef[0]), h5.H5Tget_size(tid_ef)
                buf_ef = (ctypes.c_ubyte * (nef * sz_ef))()
                h5.H5Dread(did_ef, tid_ef, 0, 0, 0, buf_ef)
                raw_ef = bytes(buf_ef)
                h5.H5Sclose(sid_ef)
                h5.H5Tclose(tid_ef)
                h5.H5Dclose(did_ef)
                for idx in range(nef):
                    ext_faces.append(struct.unpack("<iiiiff", raw_ef[idx * sz_ef : (idx + 1) * sz_ef]))
    finally:
        h5.H5Fclose(fid)

    faces_by_line: dict[int, list[tuple[int, int, int, float]]] = {}
    for line, face, p0, p1, start, end in ext_faces:
        # A boundary may begin or end partway along a mesh face. Keep
        # zero-overlap end faces in the same order as the point chain.
        low, high = sorted((start, end))
        length = line_lengths.get(line, 0.0)
        fraction = 1.0
        if length > 0 and high > low:
            overlap = min(high, length) - max(low, 0.0)
            fraction = max(0.0, overlap) / (high - low)
        faces_by_line.setdefault(line, []).append((face, p0, p1, fraction))

    fid = h5.H5Fopen(str(tmp_hdf).encode("ascii"), hdf5_ras.H5F_ACC_RDWR, 0)
    try:
        for b in bcs_2d:
            node_idx = node_idx_by_name.get(b["sa2d"], 1)
            if b["precip_vals"]:
                p_path = f"/Event Conditions/Unsteady/Boundary Conditions/Precipitation Hydrographs/2D: {b['sa2d']}"
                if not h5_exists(fid, p_path):
                    if b["sa2d"] not in node_idx_by_name:
                        raise ValueError("降雨过程对应的二维区域不在几何节点表中，请检查区域名称。")
                    dt_d = _interval_days(b["precip_iv"])
                    vals = np.array(b["precip_vals"], dtype=np.float32)
                    arr = np.column_stack([np.arange(len(vals), dtype=np.float32) * np.float32(dt_d), vals])
                    did = _write_f32_ds(fid, p_path, arr)
                    _set_i32_attr(did, "Node Index", node_idx)
                    _set_str_attr(did, "Start Date", sim_start_attr)
                    h5.H5Dclose(did)
            if has_boundaries or not (b["bcline"] and b["kind"]):
                continue
            bc_id = next((idx for idx, nm, sa in bclines if nm == b["bcline"] and sa == b["sa2d"]), None)
            if bc_id is None:
                continue
            faces = faces_by_line.get(bc_id, [])
            fp_chain = [faces[0][1]] + [face[2] for face in faces] if faces else []
            if b["kind"] == "Flow":
                dpath = f"/Event Conditions/Unsteady/Boundary Conditions/Flow Hydrographs/BCLine: {b['bcline']}"
                if h5_exists(fid, dpath):
                    continue
                vals = np.asarray([q * b.get("multiplier", 1.0) for q in b["vals"]], dtype=np.float32)
                arr = np.column_stack([_boundary_days(b, sim_start_attr, len(vals)), vals])
                did = _write_f32_ds(fid, dpath, arr)
                _set_i32_attr(did, "Node Index", node_idx)
                _set_str_attr(did, "BC Line", b["bcline"])
                _set_str_attr(did, "Start Date", sim_start_attr)
                _set_f32_attr(did, "EG Slope For Distributing Flow", b["slope"])
                _set_str_attr(did, "Check TW Stage", "True" if b["tw_check"] else "False")
                if fp_chain:
                    _set_arr_attr(did, "Face Point Indexes", fp_chain, "i32")
                    _set_arr_attr(did, "Face Indexes", [face[0] for face in faces], "i32")
                    _set_arr_attr(did, "Face Fraction", [face[3] for face in faces], "f32")
                h5.H5Dclose(did)
            elif b["kind"] == "Stage":
                dpath = f"/Event Conditions/Unsteady/Boundary Conditions/Stage Hydrographs/BCLine: {b['bcline']}"
                if h5_exists(fid, dpath):
                    continue
                vals = np.array(b["vals"], dtype=np.float32)
                arr = np.column_stack([_boundary_days(b, sim_start_attr, len(vals)), vals])
                did = _write_f32_ds(fid, dpath, arr)
                _set_i32_attr(did, "Node Index", node_idx)
                _set_str_attr(did, "BC Line", b["bcline"])
                _set_str_attr(did, "Start Date", sim_start_attr)
                _set_str_attr(did, "Use Initial Stage", "True" if b["use_init_stage"] else "False")
                if fp_chain:
                    _set_arr_attr(did, "Face Point Indexes", fp_chain, "i32")
                h5.H5Dclose(did)
            elif b["kind"] == "Normal":
                dpath = f"/Event Conditions/Unsteady/Boundary Conditions/Normal Depths/BCLine: {b['bcline']}"
                if h5_exists(fid, dpath):
                    continue
                did = _write_f32_ds(fid, dpath, np.array([b["slope"]], dtype=np.float32))
                _set_i32_attr(did, "Node Index", node_idx)
                _set_str_attr(did, "BC Line", b["bcline"])
                if fp_chain:
                    _set_arr_attr(did, "Face Point Indexes", fp_chain, "i32")
                h5.H5Dclose(did)
    finally:
        h5.H5Fclose(fid)


def _parse_q_series(el: ET.Element | None, prefix: str) -> list[float]:
    if el is None:
        return []
    txt = (el.text or "").strip()
    if txt:
        out: list[float] = []
        for tok in txt.replace("\n", ",").split(","):
            tok = tok.strip()
            if tok:
                v = _fnum(tok)
                if abs(v) < 1e30:
                    out.append(v)
        if out:
            return out
    indexed: list[tuple[int, float]] = []
    for k, v in el.attrib.items():
        if k.startswith(prefix):
            idx = _inum(k[len(prefix) :], -1)
            if idx >= 0:
                fv = _fnum(v)
                if abs(fv) < 1e30:
                    indexed.append((idx, fv))
    indexed.sort()
    return [v for _, v in indexed]


def _align_quasiunsteady_series(
    q_path: Path,
    sim_date: str,
    is_si: bool,
    shorten_hours: float | None = None,
) -> list[dict[str, object]]:
    """Parse .qNN XML and align Flow, DS BC (Stage/Normal Depth), and Temperature onto step intervals."""
    total_hr = 24.0
    parts = [p.strip() for p in sim_date.split(",")]
    if len(parts) >= 4 and parts[0] and parts[2]:
        try:
            dt0 = _parse_ras_dt(parts[0], parts[1])
            dt1 = _parse_ras_dt(parts[2], parts[3])
            span = (dt1 - dt0).total_seconds() / 3600.0
            if span > 0.0:
                total_hr = span
        except Exception:
            pass
    if shorten_hours is not None and shorten_hours > 0.0:
        total_hr = min(total_hr, float(shorten_hours))

    flows: list[float] = []
    f_durs: list[float] = []
    f_cis: list[float] = []
    ds_type = 3  # 1=Known WSE (Stage Series), 3=Normal Depth
    ds_slope = 0.0005
    stages: list[float] = []
    s_durs: list[float] = []
    temps: list[float] = []
    t_durs: list[float] = []

    if q_path.exists():
        txt = q_path.read_text(encoding="latin-1", errors="replace").strip()
        if txt.startswith("<"):
            try:
                root = ET.fromstring(txt)
                for nd in root.findall(".//Boundary_Conditions/Node"):
                    b = nd.find("Boundary")
                    btype = (b.attrib.get("Type", "") if b is not None else "").lower()
                    if "flow" in btype:
                        flows = _parse_q_series(nd.find("Flows"), "Q")
                        f_durs = _parse_q_series(nd.find("Durations"), "Dur")
                        f_cis = _parse_q_series(nd.find("Comp_Inc"), "CI")
                    elif "stage" in btype:
                        ds_type = 1
                        stages = _parse_q_series(nd.find("Stages"), "Stage")
                        s_durs = _parse_q_series(nd.find("Durations"), "Dur")
                    elif "normal" in btype:
                        ds_type = 3
                        ndp = nd.find("Normal_Depth")
                        if ndp is not None and "Friction_Slope" in ndp.attrib:
                            ds_slope = _fnum(ndp.attrib["Friction_Slope"], ds_slope)
                td = root.find("Temperature_Data")
                if td is not None:
                    temps = _parse_q_series(td.find("Temp_Series"), "Temp")
                    t_durs = _parse_q_series(td.find("Durations"), "Dur")
            except ET.ParseError:
                pass

    if not flows:
        flows = [1000.0]
    if not f_durs:
        f_durs = [total_hr] * len(flows)
    n_f = min(len(flows), len(f_durs))
    flows, f_durs = flows[:n_f], f_durs[:n_f]
    if not f_cis:
        f_cis = [min(1.0, d) for d in f_durs]
    elif len(f_cis) < n_f:
        f_cis = f_cis + [f_cis[-1]] * (n_f - len(f_cis))
    else:
        f_cis = f_cis[:n_f]

    def_temp = 15.0 if is_si else 60.0
    if not temps:
        temps = [def_temp]
    if not t_durs:
        t_durs = [total_hr] * len(temps)
    n_t = min(len(temps), len(t_durs))
    temps, t_durs = temps[:n_t], t_durs[:n_t]

    if ds_type == 1:
        if not stages:
            stages = [10.0]
        if not s_durs:
            s_durs = [total_hr] * len(stages)
        n_s = min(len(stages), len(s_durs))
        stages, s_durs = stages[:n_s], s_durs[:n_s]

    def _to_intervals(vals: list[float], durs: list[float]) -> list[tuple[float, float, float]]:
        out: list[tuple[float, float, float]] = []
        t = 0.0
        for v, d in zip(vals, durs):
            if d <= 0.0:
                continue
            out.append((t, t + d, v))
            t += d
            if t >= total_hr - 1e-9:
                break
        return out

    def _sample(ivs: list[tuple[float, float, float]], t_mid: float, default_v: float) -> float:
        for t0, t1, v in ivs:
            if t0 - 1e-9 <= t_mid <= t1 + 1e-9:
                return v
        return ivs[-1][2] if ivs else default_v

    f_ivs = _to_intervals(flows, f_durs)
    ci_ivs = _to_intervals(f_cis, f_durs)
    t_ivs = _to_intervals(temps, t_durs)
    s_ivs = _to_intervals(stages, s_durs) if ds_type == 1 else []

    # Collect union of breakpoints inside [0, total_hr]
    pts_set = {0.0, total_hr}
    for ivs in (f_ivs, t_ivs, s_ivs):
        for t0, t1, _ in ivs:
            if 0.0 < t0 < total_hr:
                pts_set.add(round(t0, 6))
            if 0.0 < t1 < total_hr:
                pts_set.add(round(t1, 6))
    pts = sorted(pts_set)

    steps: list[dict[str, object]] = []
    for a, b in zip(pts[:-1], pts[1:]):
        dur = b - a
        if dur <= 1e-6:
            continue
        t_mid = 0.5 * (a + b)
        q_v = _sample(f_ivs, t_mid, flows[-1])
        ci_v = min(dur, max(1e-4, _sample(ci_ivs, t_mid, f_cis[-1])))
        tmp_v = _sample(t_ivs, t_mid, temps[-1])
        ds_v = _sample(s_ivs, t_mid, stages[-1]) if ds_type == 1 else ds_slope
        steps.append({
            "dur": dur,
            "ci": ci_v,
            "q": q_v,
            "ds_type": ds_type,
            "ds_val": ds_v,
            "temp": tmp_v,
        })
    if not steps:
        steps.append({
            "dur": total_hr,
            "ci": min(1.0, total_hr),
            "q": flows[0],
            "ds_type": ds_type,
            "ds_val": stages[0] if ds_type == 1 else ds_slope,
            "temp": temps[0],
        })
    return steps


def _populate_quasiunsteady_hdf(
    fid: int,
    q_path: Path,
    tw: str,
    durations_override: list[float] | None = None,
) -> None:
    """Populate /Event Conditions/QuasiUnsteady from .qNN XML."""
    hdf5_ras._ensure_group(fid, "/Event Conditions/QuasiUnsteady/Boundary Conditions/Flow Series")
    hdf5_ras._ensure_group(fid, "/Event Conditions/QuasiUnsteady/Boundary Conditions/Normal Depths")
    hdf5_ras._ensure_group(fid, "/Event Conditions/QuasiUnsteady/Boundary Conditions/Temperatures")
    qu = h5.H5Gopen2(fid, b"/Event Conditions/QuasiUnsteady", 0)
    _set_str_attr(qu, "Time Window", tw)
    h5.H5Gclose(qu)
    durations: list[float] = list(durations_override) if durations_override else []
    if not durations and q_path.exists():
        txt = q_path.read_text(encoding="latin-1", errors="replace").strip()
        if txt.startswith("<"):
            try:
                root = ET.fromstring(txt)
                for d_el in root.iter("Durations"):
                    cand = _parse_q_series(d_el, "Dur")
                    if len(cand) > len(durations):
                        durations = cand
            except ET.ParseError:
                pass
    if not durations:
        durations = [24.0]
    h5.H5Dclose(_write_f32_ds(fid, "/Event Conditions/QuasiUnsteady/Boundary Conditions/Duration", np.asarray(durations, dtype=np.float32)))


_DEFAULT_GC_NAMES = [
    "Clay", "VFM", "FM", "MM", "CM", "VFS", "FS", "MS", "CS", "VCS",
    "VFG", "FG", "MG", "CG", "VCG", "SC", "LC", "SB", "MB", "LB",
]
_DEFAULT_GC_LOWER = [
    0.002, 0.004, 0.008, 0.016, 0.032, 0.0625, 0.125, 0.25, 0.5, 1.0,
    2.0, 4.0, 8.0, 16.0, 32.0, 64.0, 128.0, 256.0, 512.0, 1024.0,
]
_DEFAULT_GC_UPPER = [
    0.004, 0.008, 0.016, 0.032, 0.0625, 0.125, 0.25, 0.5, 1.0, 2.0,
    4.0, 8.0, 16.0, 32.0, 64.0, 128.0, 256.0, 512.0, 1024.0, 2048.0,
]


def _simulation_components(value: str, capacity_only: int) -> str:
    # The project stores a zero-based index. The engine matches the HDF text.
    modes = ("Capacity Only", "Concentration Only", "Gradation (no Elev)",
             "Bed Elev (no Grad)", "All Components")
    value = value.strip()
    if not value:
        return modes[0] if capacity_only else modes[4]
    if value in ("Bed", "Bed,Grad"):
        return modes[3] if value == "Bed" else modes[4]
    for index, name in enumerate(modes):
        if value in (str(index), name):
            return name
    raise ValueError(f"无法识别二维泥沙计算模式 {value!r}")


def _write_bed_methods(fid: int, root: ET.Element) -> None:
    """Transfer explicitly selected 1D bed methods, including zero-valued veneer."""
    options = root.find("Bed_Change/Global_Parameters")
    if options is None:
        return
    for process in ("Deposition", "Erosion"):
        path = "/Sediment/Options/Bed Change/Global/" + process
        for zone, prefix in (("Channel", "Ch"), ("Overbank", "OB")):
            entry = options.find(f"{prefix}_{process[0]}_Method")
            if entry is None or not entry.get("Method", "").strip():
                continue
            value = int(entry.attrib["Method"])
            hdf5_ras._ensure_group(fid, path)
            group = h5.H5Gopen2(fid, path.encode("ascii"), 0)
            if group < 0:
                raise ValueError("无法写入河床冲淤设置")
            try:
                _set_f32_attr(group, f"{zone} {process} Method", value)
            finally:
                h5.H5Gclose(group)


def _populate_sediment_hdf(
    fid: int,
    s_path: Path,
    p_kv: dict[str, str],
    tw: str,
    areas_2d: list[str],
    is_si: bool,
    n_xs: int,
    *,
    quasi_unsteady: bool = False,
) -> None:
    """Populate /Plan Data/.../Sediment, /Event Conditions/Sediment, and /Sediment/... from .sNN XML."""
    for grp in (
        "/Plan Data/Plan Information/Sediment/Output Parameters",
        "/Plan Data/Plan Information/Sediment/Sediment Run Parameters",
        "/Plan Data/Sediment/Output Parameters",
        "/Plan Data/Sediment/Sediment Run Parameters",
        "/Event Conditions/Sediment/Boundary Conditions",
        "/Sediment/Grain Class Data",
        "/Sediment/Bed Gradation Data",
        "/Sediment/Boundary Conditions",
        "/Sediment/Options/2D Methods",
        "/Sediment/Options/AD Parameters/Bed Load",
        "/Sediment/Options/AD Parameters/Dispersion",
        "/Sediment/Options/AD Parameters/Suspended Load",
        "/Sediment/Options/AD Parameters/Total",
        "/Sediment/Options/Bed Change/Deposition",
        "/Sediment/Options/Bed Change/Erosion",
        "/Sediment/Options/Bed Change/Global",
        "/Sediment/Options/Cohesive Parameters/Consolidation",
        "/Sediment/Options/Cohesive Parameters/Flocculation",
        *(["/Sediment/Options/Cohesive Parameters/Global Parameters"] if areas_2d else []),
        "/Sediment/Options/Global",
        "/Sediment/Options/Mixing Parameters",
        "/Sediment/Options/Non Newtonian",
        "/Sediment/Options/Transport Calibration/Coefficients",
        "/Sediment/Options/Transport Calibration/Ratios",
        "/Sediment/Options/Transport Function",
        "/Sediment/Sediment Control Volume",
        "/Sediment/XS Parameters",
    ):
        hdf5_ras._ensure_group(fid, grp)

    transport_fn = "Wu" if areas_2d else "Yang"
    fall_vel = "Soulsby" if areas_2d else "Rubey"
    sorting_m = "Active Layer" if areas_2d else "Thomas (Ex5)"
    act_method = "X d90"
    act_mult = 3.0 if areas_2d else 50.0
    min_act = 0.1
    total_load = {}
    hiding_m = "Wu et al" if areas_2d else "None"
    hiding_b = 0.6 if areas_2d else 0.8
    exch_m = "Mix Active Layer First" if areas_2d else "Toro-Escobar Ratio"
    exch_bed_frac = 0.7
    exch_act_frac = 0.3
    coh_method = "Transport Function"
    coh_global_mat = np.zeros((3, 6), dtype=np.float32)
    shape_f = 0.6
    cap_part = 0
    cap_pct = 10.0
    trans_ratio = 1.0
    mob_ratio = 1.0
    cal_flag = 0
    cal_meth = 0

    gc_names = list(_DEFAULT_GC_NAMES)
    gc_lower = list(_DEFAULT_GC_LOWER)
    gc_upper = list(_DEFAULT_GC_UPPER)
    gc_mid = [math.sqrt(lo * hi) for lo, hi in zip(gc_lower, gc_upper)]
    gc_sg = [2.65] * 20
    gc_por = [0.82 if i == 0 else (0.61 if i < 5 else 0.30) for i in range(20)]
    # Both aggregate and per-class XML values use the project's units.
    uw_clay, uw_silt, uw_sand = (480.0, 1041.0, 1489.0) if is_si else (30.0, 65.0, 93.0)
    gc_uw = [uw_clay] + [uw_silt] * 4 + [uw_sand] * 15
    gc_de = [1.0 if i < 6 else (0.4 if i == 6 else 0.09) for i in range(20)]
    gc_coh = [1 if i < 5 else 0 for i in range(20)]

    grad_names: list[str] = []
    grad_rows: list[list[float]] = []
    layer_to_grad: dict[str, str] = {}
    soil_assocs: list[tuple[int, str]] = []
    bc_rows: list[dict[str, object]] = []
    twod_attrs = {
        "MorphAcc": 1.0,
        "Angle_Repose": 32.0,
        "Max_Itteration": 10,
        "Relaxation_Factor": 0.25,
        "Capacity_Only": 0,
        "Hindered_Settling": 0,
        "TwoDEr": 1,
        "Avalanch_Flag": 0,
        "Slope_Corr": 0.0,
        "Simulation_Components": "",
    }
    xs_mob_rows: list[dict[str, object]] = []

    if s_path.exists():
        txt = s_path.read_text(encoding="latin-1", errors="replace").strip()
        if txt.startswith("<"):
            try:
                root = ET.fromstring(txt)
                if quasi_unsteady:
                    _write_bed_methods(fid, root)
                if areas_2d:
                    total = root.find("Routing/Partition/Total_Load")
                    if total is not None:
                        total_load = total.attrib
                t_el = root.find("Transport")
                if t_el is not None and t_el.attrib.get("Function"):
                    transport_fn = t_el.attrib["Function"]
                fv_el = root.find("Fall_Vel")
                if fv_el is not None and fv_el.attrib.get("Method"):
                    fall_vel = fv_el.attrib["Method"]
                sr_el = root.find("Sorting")
                if sr_el is not None:
                    if sr_el.attrib.get("Method"):
                        sorting_m = sr_el.attrib["Method"]
                    mo = sr_el.find("Mixing_Options")
                    if mo is not None:
                        al = mo.find("Active_Layer")
                        if al is not None:
                            act_method = al.attrib.get("Method", act_method)
                            # In 2D the legacy XML field is the lower bound for X*d90.
                            thickness = _fnum(al.attrib.get("Max_Thickness"))
                            if areas_2d and 0 < thickness < 1e30:
                                min_act = thickness
                            mp = al.find("Multiplier")
                            if mp is not None:
                                act_mult = _fnum(mp.attrib.get("X"), act_mult)
                        hd = mo.find("Hiding")
                        if hd is not None:
                            h_m = hd.attrib.get("Method", "").strip()
                            if h_m:
                                if h_m.isdigit():
                                    hiding_code_map = {
                                        "0": "None",
                                        "1": "Egiazaroff",
                                        "2": "Ashida and Michiue",
                                        "3": "Hayashi et al",
                                        "4": "Parker et al",
                                        "5": "Proffitt and Sutherland",
                                        "6": "Wu et al",
                                    }
                                    hiding_m = hiding_code_map.get(h_m, hiding_m)
                                else:
                                    hiding_m = h_m
                            hb = hd.find("Hiding")
                            if hb is not None:
                                hiding_b = _fnum(hb.attrib.get("Beta"), hiding_b)
                        ex = mo.find("Exchange_Increment")
                        if ex is not None:
                            if ex.attrib.get("Method"):
                                exch_m = ex.attrib["Method"]
                            ef = ex.find("Exchange_Fraction")
                            if ef is not None:
                                bf = _fnum(ef.attrib.get("Bedload"), 70.0)
                                af = _fnum(ef.attrib.get("Active"), 30.0)
                                exch_bed_frac = bf / 100.0 if bf > 1.0 else bf
                                exch_act_frac = af / 100.0 if af > 1.0 else af
                        cp = mo.find("Capacity_Partitioning")
                        if cp is not None:
                            cap_part = _inum(cp.attrib.get("Method"), 0)
                            inf = cp.find("Inflow")
                            if inf is not None:
                                cap_pct = _fnum(inf.attrib.get("Percentage"), cap_pct)
                coh_el = root.find("Cohesive")
                if coh_el is not None:
                    if coh_el.attrib.get("Method"):
                        coh_method = coh_el.attrib["Method"]
                    al_el = coh_el.find("Active_Layer")
                    if al_el is not None:
                        vals_al = [
                            _fnum(al_el.attrib.get("Shear_Threshold"), 0.0),
                            _fnum(al_el.attrib.get("Shear_Rate"), 0.0),
                            _fnum(al_el.attrib.get("Mass_Wasting"), 0.0),
                            _fnum(al_el.attrib.get("Mass_Wasting_Rate"), 0.0),
                        ]
                        coh_global_mat[0, :4] = vals_al
                        coh_global_mat[1, :4] = vals_al
                    il_el = coh_el.find("Inactive_Layer")
                    if il_el is not None:
                        coh_global_mat[1, :4] = [
                            _fnum(il_el.attrib.get("Shear_Threshold"), float(coh_global_mat[0, 0])),
                            _fnum(il_el.attrib.get("Shear_Rate"), float(coh_global_mat[0, 1])),
                            _fnum(il_el.attrib.get("Mass_Wasting"), float(coh_global_mat[0, 2])),
                            _fnum(il_el.attrib.get("Mass_Wasting_Rate"), float(coh_global_mat[0, 3])),
                        ]
                sg_el = root.find("Specifc_Gravity")
                if sg_el is not None and "SG" in sg_el.attrib:
                    sg_v = _fnum(sg_el.attrib.get("SG"), 2.65)
                    if 1.0 <= sg_v <= 5.0:
                        gc_sg = [sg_v] * 20
                uw_el = root.find("Unit_Weight")
                if uw_el is not None:
                    uw_sub = uw_el.find("UW")
                    if uw_sub is not None and ("Sand" in uw_sub.attrib or "Silt" in uw_sub.attrib or "Clay" in uw_sub.attrib):
                        uw_sand = _fnum(uw_sub.attrib.get("Sand"), uw_sand)
                        uw_silt = _fnum(uw_sub.attrib.get("Silt"), uw_silt)
                        uw_clay = _fnum(uw_sub.attrib.get("Clay"), uw_clay)
                        gc_uw = [uw_clay] + [uw_silt] * 4 + [uw_sand] * 15
                sf_el = root.find("Shape_Factor")
                if sf_el is not None:
                    shape_f = _fnum(sf_el.attrib.get("SF"), shape_f)
                cal_el = root.find("Calibrate")
                if cal_el is not None:
                    cal_flag = _inum(cal_el.attrib.get("Transport"), 0)
                    cal_meth = _inum(cal_el.attrib.get("Calibration_Method"), 0)
                    cr = cal_el.find("Calibration_Ratios")
                    if cr is not None:
                        trans_ratio = _fnum(cr.attrib.get("Transport_Ratio"), 1.0)
                        mob_ratio = _fnum(cr.attrib.get("Mobility_Ratio"), 1.0)
                gcs = root.find("Grain_Classes")
                if gcs is not None:
                    for gp in gcs.findall("Grain_Class_Parameter"):
                        bnd = gp.attrib.get("Bound", "")
                        for idx in range(20):
                            k_i = idx + 1
                            if bnd == "Label" and f"Label{k_i}" in gp.attrib:
                                gc_names[idx] = gp.attrib[f"Label{k_i}"]
                            elif bnd == "Upper" and f"GC{k_i}" in gp.attrib:
                                gc_upper[idx] = _fnum(gp.attrib[f"GC{k_i}"], gc_upper[idx])
                            elif bnd == "Lower" and f"GC{k_i}" in gp.attrib:
                                gc_lower[idx] = _fnum(gp.attrib[f"GC{k_i}"], gc_lower[idx])
                            elif bnd == "Midpoint" and f"GC{k_i}" in gp.attrib:
                                gc_mid[idx] = _fnum(gp.attrib[f"GC{k_i}"], gc_mid[idx])
                            elif bnd == "SpecificGravity" and f"SG{k_i}" in gp.attrib:
                                gc_sg[idx] = _fnum(gp.attrib[f"SG{k_i}"], gc_sg[idx])
                            elif bnd == "Porosity" and f"Porosity{k_i}" in gp.attrib:
                                gc_por[idx] = _fnum(gp.attrib[f"Porosity{k_i}"], gc_por[idx])
                            elif bnd == "Unit_Weight" and f"UW{k_i}" in gp.attrib:
                                gc_uw[idx] = _fnum(gp.attrib[f"UW{k_i}"], gc_uw[idx])
                            elif bnd == "SettleDepth" and f"De{k_i}" in gp.attrib:
                                gc_de[idx] = _fnum(gp.attrib[f"De{k_i}"], gc_de[idx])
                            elif bnd == "Cohesive" and f"KP{k_i}" in gp.attrib:
                                gc_coh[idx] = _inum(gp.attrib[f"KP{k_i}"], gc_coh[idx])

                bg_el = root.find("Bed_Gradation")
                if bg_el is not None:
                    for samp in bg_el.findall("Sample"):
                        sname = samp.attrib.get("Name", f"Grad{len(grad_names) + 1}")
                        fmt = samp.attrib.get("Format", "Cumulative")
                        gr = samp.find("Gradation")
                        row = [0.0] * 20
                        if gr is not None:
                            last_set = -1
                            for idx in range(20):
                                val_s = gr.attrib.get(f"GC{idx + 1}")
                                if val_s is not None and val_s.strip() != "":
                                    row[idx] = _fnum(val_s, 0.0)
                                    last_set = idx
                            if "Cum" in fmt:
                                cur_v = 0.0
                                for idx in range(20):
                                    if idx <= last_set:
                                        cur_v = max(cur_v, row[idx])
                                    else:
                                        cur_v = 100.0 if cur_v > 0.0 else 0.0
                                    row[idx] = cur_v
                            else:
                                tot = sum(row)
                                cur_v = 0.0
                                for idx in range(20):
                                    cur_v += (row[idx] / tot * 100.0) if tot > 0 else 0.0
                                    row[idx] = cur_v
                        grad_names.append(sname)
                        grad_rows.append(row)

                blg = root.find("Bed_Layer_Groups")
                if blg is not None:
                    for lg in blg.findall("Layer_Group"):
                        lname = lg.attrib.get("Name", "")
                        lgr = lg.find("Layer_Gradation")
                        if lname and lgr is not None:
                            l1 = lgr.attrib.get("Layer1", "")
                            if l1:
                                layer_to_grad[lname] = l1

                t2d_assoc = root.find("TwoD_Soil_Grad_Associations")
                if t2d_assoc is not None:
                    for tg in t2d_assoc.findall("TwoDGradation"):
                        sid_i = _inum(tg.attrib.get("SoilID"), len(soil_assocs) + 1)
                        gname = tg.attrib.get("Gradation", "")
                        gname = layer_to_grad.get(gname, gname)
                        soil_assocs.append((sid_i, gname))

                ls_el = root.find("Load_Specification")
                if ls_el is not None:
                    code_map = {
                        "Equilibrium Load": "EQ",
                        "Rating Curve": "RC",
                        "Sediment Load Series": "TSRC",
                        "Gradation-Load Series": "TSGC",
                        "Clear Water": "CW",
                        "Capacity Ratio": "CR",
                    }
                    for nd in ls_el.findall("Node"):
                        lt = nd.find("Load_Type")
                        t_raw = lt.attrib.get("Type", "") if lt is not None else ""
                        if not t_raw:
                            continue
                        bcline = nd.attrib.get("BCLine", "")
                        rs_val = nd.attrib.get("RS", "")
                        t_out = t_raw if bcline else code_map.get(t_raw, t_raw)
                        bc_rows.append({
                            "River": nd.attrib.get("River", ""),
                            "Reach": nd.attrib.get("Reach", ""),
                            "RS": rs_val,
                            "Junc": nd.attrib.get("Junc", ""),
                            "BC Line": bcline,
                            "Type": t_out,
                        })

                t2d_sed = root.find("TwoD_Sediment")
                if t2d_sed is not None:
                    tm = t2d_sed.find("TwoD_Method")
                    if tm is not None:
                        for k in twod_attrs:
                            if k in tm.attrib:
                                raw_v = tm.attrib[k]
                                if k == "Simulation_Components":
                                    twod_attrs[k] = raw_v
                                elif isinstance(twod_attrs[k], int):
                                    twod_attrs[k] = _inum(raw_v, twod_attrs[k])
                                else:
                                    v_f = _fnum(raw_v, twod_attrs[k])
                                    twod_attrs[k] = 0.0 if v_f > 1e30 else v_f

                mbd = root.find("Moveable_Bed_Data")
                if mbd is not None:
                    for rv in mbd.findall("River"):
                        for rc_el in rv.findall("Reach"):
                            for rs_el in rc_el.findall("RS"):
                                l_el = rs_el.find("Left")
                                r_el = rs_el.find("Right")
                                l_raw = l_el.attrib.get("Station1") if l_el is not None else rs_el.attrib.get("Sta_Left")
                                r_raw = r_el.attrib.get("Station1") if r_el is not None else rs_el.attrib.get("Sta_Right")
                                lim_t = _inum(rs_el.attrib.get("Limit_Type"), 1)
                                md_raw = rs_el.attrib.get("Max_Erod_Depth")
                                me_raw = rs_el.attrib.get("Min_Erod_Elev")
                                max_d = _fnum(md_raw, 10.0) if (lim_t in (1, 3) and md_raw is not None and md_raw.strip() != "") else float("nan")
                                min_e = _fnum(me_raw, float("nan")) if (lim_t in (2, 3) and me_raw is not None and me_raw.strip() != "") else float("nan")
                                xs_mob_rows.append({
                                    "rs": rs_el.attrib.get("Name", "").strip(),
                                    "max_depth": max_d,
                                    "min_elev": min_e,
                                    "l_sta": _fnum(l_raw, 0.0),
                                    "r_sta": _fnum(r_raw, 100.0),
                                    "grad": rs_el.attrib.get("Bed_Gradation", ""),
                                })
            except ET.ParseError:
                pass

    if not grad_names:
        grad_names = ["Default Bed"]
        grad_rows = [[0.0] * 6 + [25.0, 60.0, 85.0] + [100.0] * 11]

    # Slot 0 reserved = duplicate of slot 1 (matches HEC-RAS HDF5 convention)
    names_h5 = [grad_names[0]] + grad_names
    grads_h5 = [grad_rows[0]] + grad_rows

    sed_tsx = max(1, _inum(p_kv.get("Sediment TS Multiplier"), 1))
    if total_load:
        # A length alone leaves the native solver on its default 30 ft.
        group = h5.H5Gopen2(fid, b"/Sediment/Options/AD Parameters/Total", 0)
        try:
            length = _fnum(total_load.get("Adapt_L"))
            if _inum(total_load.get("Adapt_Method"), 0) == 0 and 0 < length < 1e30:
                _set_i32_attr(group, "Adaptation Method", 0)
                _set_f32_attr(group, "Adaptation Length", length)
            correction = _inum(total_load.get("Total_Corr"), -1)
            if correction in (0, 1):
                _set_i32_attr(group, "Total Load Correction", correction)
        finally:
            h5.H5Gclose(group)
    out_level = _inum(p_kv.get("Sediment Output Level"), 1 if areas_2d else 3)
    out_inc_t = _inum(p_kv.get("Output Increment Type"), 4 if areas_2d else 1)
    prof_mult = _inum(p_kv.get("Profile and TS Output Increment", p_kv.get("Output Increment")), 1)
    xs_flag = _inum(p_kv.get("XS Output Flag"), 0 if areas_2d else 1)
    xs_mult = _inum(p_kv.get("XS Output Multiple", p_kv.get("XS Output Increment")), 30 if areas_2d else 10)
    write_bin = _inum(p_kv.get("Write Binary Output"), 0)

    for base in ("/Plan Data/Plan Information/Sediment", "/Plan Data/Sediment"):
        op = h5.H5Gopen2(fid, (base + "/Output Parameters").encode("ascii"), 0)
        for k, v in (
            ("DSS Sediment Output Type", 0),
            ("HDF Output Level", 3),
            ("Mass/Vol", 0),
            ("Output Increment Type", out_inc_t),
            ("Output Level", out_level),
            ("Profile/TS Output Multiple", prof_mult),
            ("Read Gradation Hotstart", 0),
            ("Read HDF5 Sediment Hotstart", 0),
            ("Transport Output Increment", 1),
            ("Write Binary Output", write_bin),
            ("Write Gradation Hotstart", 0),
            ("Write HDF5 Output", 1),
            ("XS Output Flag", xs_flag),
            ("XS Output Multiple", xs_mult),
        ):
            _set_i32_attr(op, k, v)
        h5.H5Gclose(op)

        srp = h5.H5Gopen2(fid, (base + "/Sediment Run Parameters").encode("ascii"), 0)
        is_pi = base.startswith("/Plan Data/Plan Information")
        _set_i32_attr(srp, "Clear Water", 0)
        _set_i32_attr(srp, "Sediment Time Step X", sed_tsx)
        _set_str_attr(srp, "Fall Velocity Method", fall_vel)
        _set_str_attr(srp, "Transport Function", transport_fn)
        _set_str_attr(srp, "Time Window", tw)
        _set_str_attr(srp, "Summary Reaches", "")
        # The plan and the sediment HDF both store these optional periods in days.
        for phase in ("Bathymetry", "Concentration", "Gradation"):
            key = f"Warm Up Duration - {phase}"
            _set_f32_attr(srp, key, max(0.0, _fnum(p_kv.get(key))))
        if areas_2d:
            _set_str_attr(srp, "Active Layer Method", act_method)
            _set_str_attr(srp, "Advection Scheme", "UPWIND")
            _set_str_attr(srp, "Bed Roughness Predictor", "FLOW")
            _set_str_attr(srp, "Matrix Solver", "FGMRES-SOR")
            _set_str_attr(srp, "Processes Affected by Predictor", "Sediment Only")
            _set_str_attr(srp, "Subcell Deposition Methods", "CONSTANT")
            _set_str_attr(srp, "Subcell Erosion Methods", "CONSTANT")
            _set_f32_attr(srp, "Convergence Maximum Absolute", _fnum(p_kv.get("Convergence Maximum Absolute"), 0.01))
            _set_f32_attr(srp, "Convergence Maximum Gradation Err", _fnum(p_kv.get("Grain Fractions Max Abs Error"), 0.0001))
            _set_i32_attr(srp, "Convergence Maximum Iterations", _inum(p_kv.get("Maximum Outer Loop Convergence Iterations"), 5))
            _set_f32_attr(srp, "Convergence RMSE", _fnum(p_kv.get("Convergence RMSE"), 0.001))
            _set_f32_attr(srp, "Implicit Weighting Factor", _fnum(p_kv.get("Implicit Weighting Factor"), 1.0))
            for key, default in (("Initial Layer Thickness", 0.2), ("Max Layer Thickness", 0.5),
                                 ("Min Layer Thickness", 0.1)):
                value = _fnum(p_kv.get(key), default)
                if is_pi:
                    _set_f32_attr(srp, key, value)
                else:
                    _set_str_attr(srp, key, f"{value:.9g}")
            if is_pi:
                _set_f32_attr(srp, "Active Multiplier", act_mult)
                _set_f32_attr(srp, "Max Subgrid Length Scale", 3.402823e38)
                _set_i32_attr(srp, "Max Subgrid Regions", 1)
                _set_f32_attr(srp, "Min Active Thickness", min_act)
                _set_i32_attr(srp, "Number of Layers", _inum(p_kv.get("Number of Layers"), 5))
            else:
                _set_str_attr(srp, "Active Multiplier", f"{act_mult:g}")
                _set_str_attr(srp, "Max Subgrid Length Scale", "3.402823E+38")
                _set_str_attr(srp, "Max Subgrid Regions", "1")
                _set_str_attr(srp, "Min Active Thickness", f"{min_act:g}")
                _set_str_attr(srp, "Number of Layers", str(_inum(p_kv.get("Number of Layers"), 5)))
        h5.H5Gclose(srp)

    for gpath in (
        "/Sediment",
        "/Sediment/Options",
        "/Sediment/Options/Global",
        "/Sediment/Options/Transport Function",
    ):
        g = h5.H5Gopen2(fid, gpath.encode("ascii"), 0)
        _set_str_attr(g, "Fall Velocity Method", fall_vel)
        _set_str_attr(g, "Sorting Method", sorting_m)
        _set_str_attr(g, "Transport Function", transport_fn)
        h5.H5Gclose(g)

    if areas_2d:
        components = _simulation_components(twod_attrs["Simulation_Components"], twod_attrs["Capacity_Only"])
    om2 = h5.H5Gopen2(fid, b"/Sediment/Options/2D Methods", 0)
    _set_str_attr(om2, "Fall Velocity Method", fall_vel)
    _set_str_attr(om2, "Sorting Method", sorting_m)
    _set_str_attr(om2, "Transport Function", transport_fn)
    if areas_2d:
        _set_f32_attr(om2, "Angle of Repose", twod_attrs["Angle_Repose"])
        _set_str_attr(om2, "Apply Morph Fact to TS", "False")
        _set_i32_attr(om2, "Capacity Only", int(components == "Capacity Only"))
        _set_i32_attr(om2, "Hindered Settling", twod_attrs["Hindered_Settling"])
        _set_i32_attr(om2, "Load Partition Eq", 0)
        _set_i32_attr(om2, "Maximum Av Iterations", twod_attrs["Max_Itteration"])
        _set_f32_attr(om2, "Morphological Acceleration", twod_attrs["MorphAcc"])
        _set_f32_attr(om2, "Relaxation Coefficient", twod_attrs["Relaxation_Factor"])
        _set_str_attr(om2, "Simulation Components", components)
        _set_f32_attr(om2, "Slope Correction Factor", twod_attrs["Slope_Corr"])
        _set_str_attr(om2, "Splash Erosion Method", "None")
        _set_f32_attr(om2, "Transverse Slope Correction Factor", 0.0)
        _set_i32_attr(om2, "TwoD Erodibility", twod_attrs["TwoDEr"])
        _set_i32_attr(om2, "Use Avalanching", twod_attrs["Avalanch_Flag"])
    h5.H5Gclose(om2)

    mx = h5.H5Gopen2(fid, b"/Sediment/Options/Mixing Parameters", 0)
    _set_str_attr(mx, "Active Layer Method", act_method)
    _set_f32_attr(mx, "Active Multiplier", act_mult)
    _set_str_attr(mx, "Exchange Increment Method", exch_m)
    _set_f32_attr(mx, "Hiding Beta", hiding_b)
    _set_str_attr(mx, "Hiding Function", hiding_m)
    _set_f32_attr(mx, "Min Active Thickness", min_act)
    _set_f32_attr(mx, "Shape Factor", shape_f)
    _set_str_attr(mx, "Sorting Method", sorting_m)
    if not areas_2d:
        _set_i32_attr(mx, "Capacity Partitioning Method", cap_part)
        _set_f32_attr(mx, "Capacity Percentage", cap_pct)
        _set_f32_attr(mx, "Exchange Inc Bed Fraction", exch_bed_frac)
        _set_f32_attr(mx, "Exchange Inc Active Fraction", exch_act_frac)
    h5.H5Gclose(mx)

    cp_g = h5.H5Gopen2(fid, b"/Sediment/Options/Cohesive Parameters", 0)
    _set_str_attr(cp_g, "Cohesive Method", coh_method)
    h5.H5Gclose(cp_g)
    if not areas_2d:
        h5.H5Dclose(_write_f32_ds(fid, "/Sediment/Options/Cohesive Parameters/Global Parameters", coh_global_mat))

    tc = h5.H5Gopen2(fid, b"/Sediment/Options/Transport Calibration", 0)
    _set_i32_attr(tc, "Calibration Method", cal_meth)
    _set_i32_attr(tc, "Use Calibration Factors", cal_flag)
    h5.H5Gclose(tc)
    tr = h5.H5Gopen2(fid, b"/Sediment/Options/Transport Calibration/Ratios", 0)
    _set_f32_attr(tr, "Mobility Ratio", mob_ratio)
    _set_f32_attr(tr, "Transport Ratio", trans_ratio)
    h5.H5Gclose(tr)

    # Grain Class Data
    # RasQuasiSediment divides Density Data[:, 2] by 2000 (lb/ft³ to tons/ft³).
    # The unsteady engine reads project units for both 1D and 2D.
    uw_scale = 0.06242796 if is_si and quasi_unsteady else 1.0
    dens_mat = np.array([[gc_sg[i], gc_por[i], round(gc_uw[i] * uw_scale, 3)] for i in range(20)], dtype=np.float32)
    bnds_mat = np.array([[gc_lower[i], gc_mid[i], gc_upper[i]] for i in range(20)], dtype=np.float32)
    h5.H5Dclose(_write_i32_ds(fid, "/Sediment/Grain Class Data/Cohesive Classes", np.asarray(gc_coh, dtype=np.int32)))
    h5.H5Dclose(_write_f32_ds(fid, "/Sediment/Grain Class Data/Density Data", dens_mat))
    h5.H5Dclose(_write_f32_ds(fid, "/Sediment/Grain Class Data/Grain Class Bounds", bnds_mat))
    _write_str_ds(fid, "/Sediment/Grain Class Data/Grain Class Names", gc_names, 8)
    h5.H5Dclose(_write_f32_ds(fid, "/Sediment/Grain Class Data/Settling Depth", np.asarray(gc_de, dtype=np.float32)))

    # Bed Gradation Data
    _write_str_ds(fid, "/Sediment/Bed Gradation Data/Names", names_h5, 32)
    h5.H5Dclose(_write_f32_ds(fid, "/Sediment/Bed Gradation Data/Gradation Collection", np.asarray(grads_h5, dtype=np.float32)))
    n_base = n_xs if (not areas_2d and n_xs > 0) else len(names_h5)
    h5.H5Dclose(_write_f32_ds(fid, "/Sediment/Bed Gradation Data/Base Cohesive", np.zeros((n_base, 5), dtype=np.float32)))

    if areas_2d:
        if not soil_assocs:
            soil_assocs = [(1, grad_names[0])]
        # Mesh classifications and XML SoilID start at one. The lookup
        # table in the sediment engine uses classification minus one.
        sid_map = {s: (g if g in grad_names else grad_names[0]) for s, g in soil_assocs if s > 0}
        soil_ids = list(range(max(sid_map, default=1)))
        soil_grads = [sid_map.get(s + 1, grad_names[0]) for s in soil_ids]
        for td_base in ("/Sediment/Bed Gradation Data/TwoD Soil Grad", "/Sediment/TwoD Soil Grad"):
            _write_str_ds(fid, f"{td_base}/Soil Type Gradations", soil_grads, 32)
            h5.H5Dclose(_write_i32_ds(fid, f"{td_base}/Soil Type ID", np.asarray(soil_ids, dtype=np.int32)))
    elif n_xs > 0:
        grad_by_name = dict(zip(grad_names, grad_rows))
        base_grad = np.zeros((n_xs, 20), dtype=np.float32)
        bot = np.zeros((n_xs, 2), dtype=np.float32)
        mbl = np.zeros((n_xs, 2), dtype=np.float32)
        len_scale_1d = 3.280839895 if is_si else 1.0
        for ix in range(n_xs):
            xm = xs_mob_rows[ix] if ix < len(xs_mob_rows) else {"max_depth": 10.0, "min_elev": float("nan"), "l_sta": 0.0, "r_sta": 100.0, "grad": grad_names[0]}
            row = grad_by_name.get(xm["grad"], grad_rows[0])
            base_grad[ix, :] = row
            md_v = xm["max_depth"]
            me_v = xm.get("min_elev", float("nan"))
            bot[ix, :] = [
                md_v * len_scale_1d if math.isfinite(md_v) else md_v,
                me_v * len_scale_1d if math.isfinite(me_v) else me_v,
            ]
            mbl[ix, :] = [xm["l_sta"] * len_scale_1d, xm["r_sta"] * len_scale_1d]
        h5.H5Dclose(_write_f32_ds(fid, "/Sediment/Bed Gradation Data/Base Gradation", base_grad))
        h5.H5Dclose(_write_f32_ds(fid, "/Sediment/Sediment Control Volume/Bottom", bot))
        h5.H5Dclose(_write_f32_ds(fid, "/Sediment/Sediment Control Volume/Movable Bed Limits", mbl))
        h5.H5Dclose(_write_f32_ds(fid, "/Sediment/XS Parameters/Bottom", bot))
        h5.H5Dclose(_write_f32_ds(fid, "/Sediment/XS Parameters/Movable Bed Limits", mbl))
        h5.H5Dclose(_write_i32_ds(fid, "/Sediment/XS Parameters/Pass Through", np.zeros(n_xs, dtype=np.int32)))
        h5.H5Dclose(_write_i32_ds(fid, "/Sediment/XS Parameters/Pool Pass Through", np.zeros(n_xs, dtype=np.int32)))
        h5.H5Dclose(_write_f32_ds(fid, "/Sediment/XS Parameters/Subsidence", np.zeros(n_xs, dtype=np.float32)))
        hdf5_ras._ensure_group(fid, "/Sediment/Options/Bed Change/XS Specific/Method")
        bc_g = h5.H5Gopen2(fid, b"/Sediment/Options/Bed Change", 0)
        _set_f32_attr(bc_g, "Widen CEM", 0.0)
        h5.H5Gclose(bc_g)
        h5.H5Dclose(_write_f32_ds(fid, "/Sediment/Options/Bed Change/XS Specific/Properties", np.zeros((n_xs, 8), dtype=np.float32)))
        defs = ["Default"] * n_xs
        for mname in ("Deposition Channel", "Deposition Overbank", "Erosion Channel", "Erosion Overbank"):
            _write_str_ds(fid, f"/Sediment/Options/Bed Change/XS Specific/Method/{mname}", defs, 16)
        hdf5_ras._ensure_group(fid, "/Sediment/XS Parameters/XS Specific")
        xsm = h5.H5Gopen2(fid, b"/Sediment/XS Parameters/XS Specific", 0)
        _set_f32_attr(xsm, "Widen CEM", 0.0)
        h5.H5Gclose(xsm)
        for mname in ("Deposition Channel", "Deposition Overbank", "Erosion Channel", "Erosion Overbank"):
            _write_str_ds(fid, f"/Sediment/XS Parameters/XS Specific/Method/{mname}", defs, 16)
        hdf5_ras._ensure_group(fid, "/Sediment/XS Parameters/XS Specific/Properties")

    if not bc_rows:
        bc_rows = [{"River": "", "Reach": "", "RS": "", "Junc": "", "BC Line": "", "Type": "Equilibrium Load" if areas_2d else "EQ"}]
    bc_fields = [
        ("River", "str", 16), ("Reach", "str", 16), ("RS", "str", 8),
        ("Junc", "str", 16), ("BC Line", "str", 32), ("Type", "str", 32),
    ]
    _write_compound_ds(fid, "/Sediment/Boundary Conditions/Boundary Condition Types", bc_fields, bc_rows)


def _steady_f8_num(val: float | None) -> str:
    if val is None or (isinstance(val, float) and math.isnan(val)):
        return " " * 8
    if abs(val) < 1e-12:
        return "       0"
    for fmt in (".6g", ".5g", ".4g", ".3g"):
        s = format(val, fmt)
        if s.startswith("0."):
            s = s[1:]
        elif s.startswith("-0."):
            s = "-" + s[2:]
        if len(s) <= 8 and "e" not in s.lower():
            return s.rjust(8)
    for fmt in (".2f", ".1f"):
        s = format(val, fmt)
        if len(s) <= 8:
            return s.rjust(8)
    return f"{int(round(val))}".rjust(8)[:8]


def _steady_i8(val: int) -> str:
    return f"{int(val):8d}"


def _steady_l8(val: bool) -> str:
    return "       T" if val else "       F"


def _steady_wrap_pairs(pairs: list[tuple[float, float]], per_line: int = 5) -> list[str]:
    return [
        "".join(_steady_f8_num(a) + _steady_f8_num(b) for a, b in pairs[k : k + per_line])
        for k in range(0, len(pairs), per_line)
    ]


def _steady_wrap_floats10(vals: list[float]) -> list[str]:
    return ["".join(_steady_f8_num(v) for v in vals[k : k + 10]) for k in range(0, len(vals), 10)]


def _steady_read_f8_floats(lines: list[str], start: int, count: int) -> tuple[list[float], int]:
    vals: list[float] = []
    idx = start
    while len(vals) < count and idx < len(lines):
        ln = lines[idx]
        for c in range(0, len(ln), 8):
            tok = ln[c : c + 8].strip()
            if tok:
                vals.append(_fnum(tok))
        idx += 1
    return vals[:count], idx


def _steady_read_f8_opt_floats(lines: list[str], start: int, count: int) -> tuple[list[float | None], int]:
    vals: list[float | None] = []
    idx = start
    while len(vals) < count and idx < len(lines):
        ln = lines[idx].rstrip("\r\n")
        rem = count - len(vals)
        ncols = min(10, rem)
        padded = ln.ljust(ncols * 8)
        for k in range(ncols):
            tok = padded[k * 8 : (k + 1) * 8].strip()
            vals.append(_fnum(tok) if tok else None)
        idx += 1
    return vals[:count], idx


def _read_manning_records(lines: list[str], start: int, count: int) -> tuple[list[tuple[float, float, float]], int]:
    # Each row holds three fixed-width triples. A blank overbank n still
    # occupies its column, even when the bank coincides with the channel edge.
    values, end = _steady_read_f8_fixed(lines, start, 3 * count, cols_per_line=9)
    records = []
    for i in range(count):
        offset = (i % 3) * 24
        station = lines[start + i // 3][offset:offset + 8].strip()
        x, n, flag = values[3*i:3*i+3]
        # Some legacy records contain padding triples with an empty station.
        if not station and n == 0 and flag == 0:
            continue
        records.append((x, n, flag))
    return records, end


def _edge_roughness(records: list[tuple[float, float, float]],
                    profile: list[tuple[float, float]]) -> list[tuple[float, float, float]]:
    """Avoid division by zero at coincident stations without assigning n to a wet panel."""
    if not records or not profile:
        return records
    result = records.copy()
    right = profile[-1][0]
    if len(result) > 1 and result[-1][0] == right and result[-1][1] == 0:
        result[-1] = (right, result[-2][1], result[-1][2])
    for i in range(len(result) - 2, -1, -1):
        x, n, flag = result[i]
        if x == result[i+1][0] and n == 0:
            result[i] = (x, result[i+1][1], flag)
    return result


def _expansion_contraction(line: str) -> tuple[float, float]:
    expansion, _, contraction = line.split("=", 1)[1].partition(",")
    return _fnum(expansion, 0.3), _fnum(contraction, 0.1)


def _steady_read_f8_fixed(
    lines: list[str],
    start: int,
    count: int,
    default: float = 0.0,
    cols_per_line: int = 10,
) -> tuple[list[float], int]:
    if count <= 0:
        return [], start
    nlines = (count + cols_per_line - 1) // cols_per_line
    vals: list[float] = []
    for k in range(nlines):
        if start + k >= len(lines):
            break
        padded = lines[start + k].ljust(cols_per_line * 8)
        for j in range(cols_per_line):
            if len(vals) >= count:
                break
            tok = padded[j * 8 : (j + 1) * 8].strip()
            vals.append(_fnum(tok, default) if tok else default)
    while len(vals) < count:
        vals.append(default)
    return vals, start + nlines


def _resolve_steady_profile_bcs(
    bcs: dict[tuple[str, str, int], dict[str, object]],
    river: str,
    reach: str,
    n_prof: int,
) -> list[dict[str, object]]:
    """Resolve per-profile steady Up/Dn BCs, propagating Type=0 (inherit) from Profile 1 / prior explicit profile.

    In HEC-RAS .fNN files, Profile 1 may define e.g. Dn Type=4 (Rating Curve) while
    Profiles 2..N specify Dn Type=0 (or omit the boundary record entirely) to indicate
    inheritance of the reach boundary condition. Emitting Type=0 in .rNN causes vendor
    RasSteady.exe to abandon the rating curve; propagating the active base BC keeps all
    profiles consistent.
    """
    empty_bc: dict[str, object] = {
        "up_type": 0, "up_val": None, "up_rc": [],
        "dn_type": 0, "dn_val": None, "dn_rc": [],
    }
    base = dict(bcs.get((river, reach, 1), empty_bc))
    last_up = (int(base["up_type"]), base["up_val"], list(base["up_rc"]))
    last_dn = (int(base["dn_type"]), base["dn_val"], list(base["dn_rc"]))
    resolved: list[dict[str, object]] = []
    for ip in range(1, n_prof + 1):
        bc = bcs.get((river, reach, ip), empty_bc)
        ut = int(bc.get("up_type", 0))
        if ut != 0:
            uv = bc.get("up_val")
            urc = list(bc.get("up_rc") or [])
            if ut == 4 and not urc and last_up[0] == 4:
                urc = list(last_up[2])
            last_up = (ut, uv, urc)
        else:
            ut, uv, urc = last_up[0], last_up[1], list(last_up[2])

        dt = int(bc.get("dn_type", 0))
        if dt != 0:
            dv = bc.get("dn_val")
            drc = list(bc.get("dn_rc") or [])
            if dt == 4 and not drc and last_dn[0] == 4:
                drc = list(last_dn[2])
            last_dn = (dt, dv, drc)
        else:
            dt, dv, drc = last_dn[0], last_dn[1], list(last_dn[2])

        resolved.append({
            "up_type": ut, "up_val": uv, "up_rc": urc,
            "dn_type": dt, "dn_val": dv, "dn_rc": drc,
        })
    return resolved


def _emit_steady_bc_lines(
    btype: int,
    bval: float | None,
    rcurve: list[tuple[float, float]],
    rc_emitted: list[bool],
) -> list[str]:
    """Format one profile's steady .rNN external boundary record.

    For Type 4 (Rating Curve), vendor RasSteady.exe reads the number of points on the
    next line followed by the discharge (Q) array first and water-surface (WS) array
    second (10F8 per line) once per reach boundary; subsequent Type 4 profiles emit
    only the single '       4' line to reuse that rating curve.
    """
    if btype == 1:
        return [_steady_i8(1) + _steady_f8_num(bval) + (" " * 8)]
    if btype == 2:
        return [_steady_i8(2) + (" " * 16)]
    if btype == 3:
        return [_steady_i8(3) + _steady_i8(0) + _steady_f8_num(bval)]
    if btype == 4:
        lines = [_steady_i8(4)]
        if not rc_emitted[0] and rcurve:
            rc_emitted[0] = True
            lines.append(_steady_i8(len(rcurve)))
            lines.extend(_steady_wrap_floats10([q for q, _ in rcurve]))
            lines.extend(_steady_wrap_floats10([ws for _, ws in rcurve]))
        return lines
    return [_steady_i8(0) + _steady_i8(0) + (" " * 8)]


def _parse_steady_f_file(f_path: Path) -> dict[str, object]:
    lines = f_path.read_text(encoding="latin-1", errors="replace").splitlines()
    n_prof = 1
    prof_names: list[str] = []
    flows: list[tuple[str, str, str, list[float]]] = []
    bcs: dict[tuple[str, str, int], dict[str, object]] = {}
    sa_elevs: dict[str, list[float]] = {}
    i = 0
    while i < len(lines):
        ln = lines[i]
        if ln.startswith("Number of Profiles="):
            n_prof = _inum(ln.split("=", 1)[1], 1)
        elif ln.startswith("Profile Names="):
            prof_names = [x.strip() for x in ln.split("=", 1)[1].split(",")]
        elif ln.startswith("River Rch & RM="):
            parts = [x.strip() for x in ln.split("=", 1)[1].split(",")]
            qvals, nxt_i = _steady_read_f8_floats(lines, i + 1, n_prof)
            if len(parts) >= 3:
                flows.append((parts[0], parts[1], parts[2], qvals))
            i = nxt_i - 1
        elif ln.startswith("Boundary for River Rch & Prof#="):
            parts = [x.strip() for x in ln.split("=", 1)[1].split(",")]
            riv, rch, ip = parts[0], parts[1], _inum(parts[2] if len(parts) > 2 else "1", 1)
            bc: dict[str, object] = {
                "up_type": 0, "up_val": None, "up_rc": [],
                "dn_type": 0, "dn_val": None, "dn_rc": [],
            }
            while i + 1 < len(lines) and lines[i + 1].startswith(("Up ", "Dn ")):
                i += 1
                nxt = lines[i]
                if nxt.startswith("Up Type="):
                    bc["up_type"] = _inum(nxt.split("=", 1)[1], 0)
                elif nxt.startswith(("Up Slope=", "Up Known WS=")):
                    bc["up_val"] = _fnum(nxt.split("=", 1)[1])
                elif nxt.startswith("Up Rating Curve # Pts="):
                    npts = _inum(nxt.split("=", 1)[1], 0)
                    rc, nxt_i = _steady_read_f8_floats(lines, i + 1, 2 * npts)
                    bc["up_rc"] = [(rc[2 * k], rc[2 * k + 1]) for k in range(len(rc) // 2)]
                    i = nxt_i - 1
                elif nxt.startswith("Dn Type="):
                    bc["dn_type"] = _inum(nxt.split("=", 1)[1], 0)
                elif nxt.startswith(("Dn Slope=", "Dn Known WS=")):
                    bc["dn_val"] = _fnum(nxt.split("=", 1)[1])
                elif nxt.startswith("Dn Rating Curve # Pts="):
                    npts = _inum(nxt.split("=", 1)[1], 0)
                    rc, nxt_i = _steady_read_f8_floats(lines, i + 1, 2 * npts)
                    bc["dn_rc"] = [(rc[2 * k], rc[2 * k + 1]) for k in range(len(rc) // 2)]
                    i = nxt_i - 1
            bcs[(riv, rch, ip)] = bc
        elif ln.startswith("Storage Area Elev="):
            parts = [x.strip() for x in ln.split("=", 1)[1].split(",")]
            sname = parts[0]
            cnt = _inum(parts[1], n_prof) if len(parts) > 1 and parts[1] else n_prof
            svals, nxt_i = _steady_read_f8_fixed(lines, i + 1, cnt, 0.0)
            sa_elevs[sname] = svals
            i = nxt_i - 1
        i += 1
    while len(prof_names) < n_prof:
        prof_names.append(f"PF {len(prof_names) + 1}")
    return {
        "n_prof": n_prof,
        "prof_names": prof_names[:n_prof],
        "flows": flows,
        "bcs": bcs,
        "sa_elevs": sa_elevs,
    }


def _steady_hager_record(node, values, crest, tolerance):
    try:
        return _steady_hager_fields(node, values, crest, tolerance)
    except (ValueError, KeyError, OverflowError):
        return None


def _steady_hager_fields(node, values, crest, tolerance):
    """Free lateral overflow along a straight reach, with automatic stationing."""
    def row(*fields):
        return "".join(_steady_l8(v) if isinstance(v, bool) else
                       _steady_i8(v) if isinstance(v, int) else _steady_f8_num(v) for v in fields)

    def flag(name):
        return _inum(values.get(name, "0").split(",")[0], 0) != 0

    raw = values.get("Hagers EQN", "").split(",")
    raw += [""] * max(0, 6 - len(raw))
    end = values.get("End", "").strip(" ,")
    pos = _inum(values.get("Pos", ""), -1)
    if (_inum(raw[0], 0) != 1 or pos not in (0, 2, 3) or end or
            not flag("WSCriteria") or flag("TW Multiple XS") or flag("Flap Gates") or
            _fnum(raw[4], 0.) != 0. or node.get("special_lateral") or
            flag("Type") or flag("Connection Pos and Dist") or len(crest) < 2 or len(crest) > 750):
        return None
    s0, h, slope = (float(v) for v in raw[1:4])
    dist, coeff = float(values["Distance"]), float(values["Coef"])
    sharp, zero, ogee = (flag("Is " + name) for name in ("Sharp", "ZeroHeight", "Ogee"))
    width = float(raw[5] if ogee and raw[5].strip() else values["WD"])
    design_head = float(values["Design EG"]) if ogee else None
    if (not all(math.isfinite(v) for pair in crest for v in pair) or
            any(a[0] > b[0] for a, b in zip(crest, crest[1:])) or crest[-1][0] <= crest[0][0] or
            not all(math.isfinite(v) for v in (s0, h, slope, width, dist, coeff, tolerance)) or
            dist < 0. or width <= 0. or coeff <= 0. or tolerance <= 0. or
            sum((sharp, zero, ogee)) > 1 or (ogee and not (math.isfinite(design_head) and design_head > 0))):
        return None
    # Use automatic intersections only when no explicit links were supplied.
    return [
        f"NODE   6{node['reach'][:16]:<16}{node['rm'].rstrip('*')[:8]:<8}" + " " * 24 + _steady_i8(0),
        row(ogee, coeff, .98, False, None, design_head,
            False, sharp, not (zero or sharp or ogee), zero),
        row(s0, len(crest), True, {0: 2, 2: 3, 3: 4}[pos], dist,
            False, 0, True, tolerance, False, True, True, False, h, slope, width, None, False, False, 0),
        row(False, 0, False, 0, False, False, False, 0, 0, True, 0, 0, False),
        row(0),
        *_steady_wrap_pairs(crest, 5),
        " 3.4E+38",
        "Section - Gate Data",
    ]


def _synthesize_steady_r_file(
    r_path: Path,
    geom_path: Path,
    f_path: Path,
    *,
    plan_path: Path | None = None,
    is_si: bool = False,
) -> tuple[int, int]:
    """Synthesize a vendor-valid HEC-RAS 7.0.2 steady run file (.rNN) from .gNN + .fNN (+ .pNN)."""
    p_info: dict[str, object] = {
        "title": "",
        "short_id": "",
        "regime": 0,
        "k_sum_by_gr": 0,
        "std_tol": 0.01,
        "crit_tol": 0.01,
        "n_trials": 20,
        "max_err": 0.3,
        "flow_tol": 0.001,
        "sf_method": 1,
        "crit_every_xs": False,
        "crit_parabolic": False,
        "cc_default": 0.1,
        "ce_default": 0.3,
        "split_ntrial": 30,
        "split_tol": 0.02,
        "opt_junc": "",
    }
    selected_weirs = set()
    if plan_path is not None and plan_path.exists():
        for ln in plan_path.read_text(encoding="latin-1", errors="replace").splitlines():
            if "=" in ln:
                k, v = [x.strip() for x in ln.split("=", 1)]
                if k == "Plan Title":
                    p_info["title"] = v
                elif k == "Short Identifier":
                    p_info["short_id"] = v
                elif k == "K Sum by GR":
                    p_info["k_sum_by_gr"] = _inum(v, 0)
                elif k == "Std Step Tol":
                    p_info["std_tol"] = _fnum(v, 0.01)
                elif k == "Critical Tol":
                    p_info["crit_tol"] = _fnum(v, 0.01)
                elif k == "Num of Std Step Trials":
                    p_info["n_trials"] = _inum(v, 20)
                elif k == "Max Error Tol":
                    p_info["max_err"] = _fnum(v, 0.3)
                elif k == "Flow Tol Ratio":
                    p_info["flow_tol"] = _fnum(v, 0.001)
                elif k == "Friction Slope Method":
                    p_info["sf_method"] = _inum(v, 1)
                elif k == "Split Flow NTrial":
                    p_info["split_ntrial"] = _inum(v, 30)
                elif k == "Split Flow Tol":
                    p_info["split_tol"] = _fnum(v, 0.02)
                elif k == "Encroach Node" or (
                        k == "Encroach Param" and len(v.split(",")) >= 4 and _inum(v.split(",")[3]) > 0):
                    raise ValueError("此方案设置了洪泛区侵占范围。当前恒定流转换器尚不支持这项设置。")
                elif k == "Optimized Weir":
                    selected_weirs.add(tuple(field.strip() for field in v.split(",")[:3]))
                elif k == "Optimized Junction":
                    p_info["opt_junc"] = v
            else:
                s = ln.strip()
                if s == "Subcritical Flow":
                    p_info["regime"] = 0
                elif s == "Supercritical Flow":
                    p_info["regime"] = 1
                elif s == "Mixed Flow":
                    p_info["regime"] = 2
                elif s.startswith(("Crit Every XS", "Always Compute Critical", "Calc Critical at every XS")):
                    p_info["crit_every_xs"] = True
                elif s == "Parabolic Critical Depth":
                    p_info["crit_parabolic"] = True
                elif s in ("Multiple Critical Depth", "Multiple Critical Depth Search"):
                    p_info["crit_parabolic"] = False

    # Parse geometry (.gNN)
    g_lines = geom_path.read_text(encoding="latin-1", errors="replace").splitlines() if geom_path.exists() else []
    juncs: dict[str, dict[str, object]] = {}
    junc_order: list[str] = []
    reaches: list[dict[str, object]] = []
    all_nodes: list[dict[str, object]] = []
    storage_areas: list[dict[str, object]] = []
    cur_junc: dict[str, object] | None = None
    cur_reach: dict[str, object] | None = None
    cur_sa: dict[str, object] | None = None

    i = 0
    while i < len(g_lines):
        ln = g_lines[i]
        if ln.startswith("Junct Name="):
            jname = ln.split("=", 1)[1].strip()
            cur_junc = {
                "name": jname, "is_mom": False, "is_split": False,
                "add_weight": False, "add_friction": False,
                "us_keys": [], "ds_keys": [], "lengths": [], "angles": [],
            }
            juncs[jname] = cur_junc
            junc_order.append(jname)
        elif ln.startswith("Junct Desc=") and cur_junc is not None:
            flags = [x.strip() for x in ln.split("=", 1)[1].split(",")[1:]]
            if flags:
                cur_junc["is_mom"] = (flags[0] == "-1")
            if len(flags) >= 2:
                cur_junc["add_weight"] = (flags[1] == "-1")
            if len(flags) >= 3:
                cur_junc["add_friction"] = (flags[2] == "-1")
        elif ln.startswith("Up River,Reach=") and cur_junc is not None:
            parts = [x.strip() for x in ln.split("=", 1)[1].split(",")]
            if len(parts) >= 2:
                cur_junc["us_keys"].append((parts[0], parts[1]))
        elif ln.startswith("Dn River,Reach=") and cur_junc is not None:
            parts = [x.strip() for x in ln.split("=", 1)[1].split(",")]
            if len(parts) >= 2:
                cur_junc["ds_keys"].append((parts[0], parts[1]))
        elif ln.startswith(("Junc L&A=", "Junct L&A=")) and cur_junc is not None:
            vals = [x.strip() for x in ln.split("=", 1)[1].split(",")]
            l0 = _fnum(vals[0] if vals else "", 0.0)
            ang = _fnum(vals[1] if len(vals) > 1 else "", 0.0)
            cur_junc["lengths"].append((l0, l0, l0))
            cur_junc["angles"].append(ang)
        elif ln.startswith("Storage Area="):
            parts = [x.strip() for x in ln.split("=", 1)[1].split(",")]
            cur_sa = {"name": parts[0], "area": 0.0, "min_el": 0.0}
            storage_areas.append(cur_sa)
        elif ln.startswith("Storage Area Area=") and cur_sa is not None:
            cur_sa["area"] = _fnum(ln.split("=", 1)[1], 0.0)
        elif ln.startswith("Storage Area Min Elev=") and cur_sa is not None:
            cur_sa["min_el"] = _fnum(ln.split("=", 1)[1], 0.0)
        elif ln.startswith("River Reach="):
            parts = [x.strip() for x in ln.split("=", 1)[1].split(",")]
            cur_reach = {
                "river": parts[0],
                "reach": parts[1] if len(parts) > 1 else "",
                "up_junc": "", "dn_junc": "", "nodes": [],
            }
            reaches.append(cur_reach)
        elif ln.startswith("Junct Up Dn=") and cur_reach is not None:
            parts = [x.strip() for x in ln.split("=", 1)[1].split(",")]
            cur_reach["up_junc"] = parts[0] if parts else ""
            cur_reach["dn_junc"] = parts[1] if len(parts) > 1 else ""
        elif ln.startswith("Type RM Length L Ch R =") and cur_reach is not None:
            parts = [x.strip() for x in ln.split("=", 1)[1].split(",")]
            ntype = _inum(parts[0], 0)
            rm = parts[1] if len(parts) > 1 else ""
            nd: dict[str, object] = {
                "river": cur_reach["river"],
                "reach": cur_reach["reach"],
                "ntype": ntype,
                "rm": rm,
                "len_l": _fnum(parts[2] if len(parts) > 2 else "", 0.0),
                "len_c": _fnum(parts[3] if len(parts) > 3 else "", 0.0),
                "len_r": _fnum(parts[4] if len(parts) > 4 else "", 0.0),
                "sta_elev": [],
                "mann": [],
                "bank_l": None,
                "bank_r": None,
                "lev_l": None,
                "lev_r": None,
                "cc": 0.1,
                "ce": 0.3,
                "ineff": [],
                "blocked": [],
                "ice": None,
                "deck": None,
                "br_piers": [],
                "br_ctrl": {},
                "culverts": [],
            }
            lateral = {}
            crest = []
            while i + 1 < len(g_lines):
                nxt = g_lines[i + 1]
                if nxt.startswith(("Type RM Length L Ch R =", "River Reach=", "Junct Name=", "Junct Desc=", "Chan Mod ", "Storage Area=")):
                    break
                i += 1
                if ntype == 6 and nxt.startswith("Lateral Weir SE="):
                    count = int(nxt.split("=", 1)[1].strip())
                    points, end = _steady_read_f8_fixed(g_lines, i + 1, 2 * count, math.nan)
                    crest = list(zip(points[::2], points[1::2]))
                    i = end - 1
                elif ntype == 6 and nxt.startswith("Lateral Weir ") and "=" in nxt:
                    key, value = nxt[len("Lateral Weir "):].split("=", 1)
                    lateral[key] = value.strip()
                    if ("HW " in key or "Connections" in key) and _inum(value.split(",")[0], 0):
                        nd["special_lateral"] = True
                elif ntype == 6 and (nxt.startswith(("LW Gate", "LW Culv")) or
                                     (nxt.startswith("LW Div RC=") and _inum(nxt.split("=")[1].split(",")[0], 0))):
                    nd["special_lateral"] = True
                elif nxt.startswith("#Sta/Elev="):
                    npts = _inum(nxt.split("=", 1)[1].split(",")[0], 0)
                    vals, nxt_i = _steady_read_f8_floats(g_lines, i + 1, 2 * npts)
                    nd["sta_elev"] = [(vals[2 * k], vals[2 * k + 1]) for k in range(len(vals) // 2)]
                    i = nxt_i - 1
                elif nxt.startswith("#Mann="):
                    npts = _inum(nxt.split("=", 1)[1].split(",")[0], 0)
                    nd["mann"], nxt_i = _read_manning_records(g_lines, i + 1, npts)
                    i = nxt_i - 1
                elif nxt.startswith("Bank Sta="):
                    bp = [x.strip() for x in nxt.split("=", 1)[1].split(",")]
                    if len(bp) >= 2:
                        nd["bank_l"] = _fnum(bp[0])
                        nd["bank_r"] = _fnum(bp[1])
                elif nxt.startswith("Levee="):
                    lp = [x.strip() for x in nxt.split("=", 1)[1].split(",")]
                    if len(lp) >= 3 and lp[0] in ("-1", "1") and lp[1] and lp[2]:
                        nd["lev_l"] = (_fnum(lp[1]), _fnum(lp[2]))
                    if len(lp) >= 6 and lp[3] in ("-1", "1") and lp[4] and lp[5]:
                        nd["lev_r"] = (_fnum(lp[4]), _fnum(lp[5]))
                elif nxt.startswith("Exp/Cntr="):
                    ep = [x.strip() for x in nxt.split("=", 1)[1].split(",")]
                    if len(ep) >= 2:
                        nd["ce"] = _fnum(ep[0], 0.3)
                        nd["cc"] = _fnum(ep[1], 0.1)
                elif nxt.startswith("#XS Ineff="):
                    npts = _inum(nxt.split("=", 1)[1].split(",")[0], 0)
                    vals, nxt_i = _steady_read_f8_opt_floats(g_lines, i + 1, 3 * npts)
                    i = nxt_i - 1
                    perms = [False] * npts
                    if i + 1 < len(g_lines) and g_lines[i + 1].startswith("Permanent Ineff="):
                        i += 1
                        p_idx = 0
                        while p_idx < npts and i + 1 < len(g_lines):
                            row = g_lines[i + 1]
                            if row.startswith(("Bank", "XS ", "Exp/", "Levee", "#", "Ice ", "Node ")):
                                break
                            i += 1
                            for c in range(0, len(row), 8):
                                if p_idx < npts:
                                    perms[p_idx] = (row[c : c + 8].strip().upper() == "T")
                                    p_idx += 1
                    nd["ineff"] = [(vals[3 * k], vals[3 * k + 1], vals[3 * k + 2], perms[k]) for k in range(npts)]
                elif nxt.startswith("#Block Obstruct="):
                    npts = _inum(nxt.split("=", 1)[1].split(",")[0], 0)
                    vals, nxt_i = _steady_read_f8_fixed(g_lines, i + 1, 3 * npts, 0.0)
                    nd["blocked"] = [(vals[3 * k], vals[3 * k + 1], vals[3 * k + 2]) for k in range(npts)]
                    i = nxt_i - 1
                elif nxt.startswith("Ice Thickness="):
                    tp = [x.strip() for x in nxt.split("=", 1)[1].split(",")]
                    ice = nd["ice"] or {
                        "tl": 0.0, "tc": 0.0, "tr": 0.0,
                        "nl": 0.05, "nc": 0.05, "nr": 0.05,
                        "sg": 0.916, "isch": False, "isob": False,
                        "phi": 45.0, "por": 0.4, "k1": 0.33, "vmax": 5.0,
                        "coh": 0.0, "fn": True,
                    }
                    ice["tl"] = float(tp[0]) if len(tp) > 0 and tp[0] else 0.0
                    ice["tc"] = float(tp[1]) if len(tp) > 1 and tp[1] else 0.0
                    ice["tr"] = float(tp[2]) if len(tp) > 2 and tp[2] else 0.0
                    nd["ice"] = ice
                elif nxt.startswith("Ice ") and nd["ice"] is not None:
                    ice = nd["ice"]
                    val_s = nxt.split("=", 1)[1].strip()
                    if nxt.startswith("Ice Mann="):
                        mp = [x.strip() for x in val_s.split(",")]
                        ice["nl"] = float(mp[0]) if len(mp) > 0 and mp[0] else 0.05
                        ice["nc"] = float(mp[1]) if len(mp) > 1 and mp[1] else 0.05
                        ice["nr"] = float(mp[2]) if len(mp) > 2 and mp[2] else 0.05
                    elif nxt.startswith("Ice Specific Gravity="):
                        ice["sg"] = float(val_s) if val_s else 0.916
                    elif nxt.startswith("Ice Is Channel="):
                        ice["isch"] = (val_s == "-1" or val_s == "1")
                    elif nxt.startswith("Ice Is OB="):
                        ice["isob"] = (val_s == "-1" or val_s == "1")
                    elif nxt.startswith("Ice Friction Angle="):
                        ice["phi"] = float(val_s) if val_s else 45.0
                    elif nxt.startswith("Ice Porosity="):
                        ice["por"] = float(val_s) if val_s else 0.4
                    elif nxt.startswith("Ice K1="):
                        ice["k1"] = float(val_s) if val_s else 0.33
                    elif nxt.startswith("Ice Max Mean Vel="):
                        ice["vmax"] = float(val_s) if val_s else 5.0
                    elif nxt.startswith("Ice Cohesion="):
                        ice["coh"] = float(val_s) if val_s else 0.0
                    elif nxt.startswith("Ice Fixed Mann="):
                        ice["fn"] = (val_s != "0")
                elif nxt.startswith("Deck Dist Width WeirC") and i + 1 < len(g_lines):
                    i += 1
                    hdr = [x.strip() for x in g_lines[i].split(",")]
                    nup, ndn = _inum(hdr[4], 0), _inum(hdr[5], 0)
                    us, i2 = _steady_read_f8_fixed(g_lines, i + 1, nup, 0.0)
                    uh, i2 = _steady_read_f8_fixed(g_lines, i2, nup, 0.0)
                    ul, i2 = _steady_read_f8_fixed(g_lines, i2, nup, 0.0)
                    ds, i2 = _steady_read_f8_fixed(g_lines, i2, ndn, 0.0)
                    dh, i2 = _steady_read_f8_fixed(g_lines, i2, ndn, 0.0)
                    dl, i2 = _steady_read_f8_fixed(g_lines, i2, ndn, 0.0)
                    nd["deck"] = {
                        "dist": _fnum(hdr[0], 0.0), "width": _fnum(hdr[1], 0.0),
                        "weir_c": _fnum(hdr[2], 2.6), "skew": _fnum(hdr[3], 0.0),
                        "min_lo": _fnum(hdr[6]) if len(hdr) > 6 and hdr[6] else None,
                        "max_hi": _fnum(hdr[7]) if len(hdr) > 7 and hdr[7] else None,
                        "max_sub": _fnum(hdr[8], 0.95) if len(hdr) > 8 else 0.95,
                        "is_ogee": (len(hdr) > 9 and hdr[9] not in ("", "0")),
                        "up": list(zip(us, uh, ul)), "dn": list(zip(ds, dh, dl)),
                    }
                    i = i2 - 1
                elif nxt.startswith("Pier Skew, UpSta & Num, DnSta & Num="):
                    pp = [x.strip() for x in nxt.split("=", 1)[1].split(",")]
                    up_sta = _fnum(pp[1] if len(pp) > 1 else "", 0.0)
                    up_num = _inum(pp[2] if len(pp) > 2 else "", 0)
                    dn_sta = _fnum(pp[3] if len(pp) > 3 else "", up_sta)
                    dn_num = _inum(pp[4] if len(pp) > 4 else "", 0)
                    uw, i2 = _steady_read_f8_fixed(g_lines, i + 1, up_num, 0.0)
                    ue, i2 = _steady_read_f8_fixed(g_lines, i2, up_num, 0.0)
                    dw, i2 = _steady_read_f8_fixed(g_lines, i2, dn_num, 0.0)
                    de, i2 = _steady_read_f8_fixed(g_lines, i2, dn_num, 0.0)
                    nd["br_piers"].append({
                        "up_sta": up_sta, "up_pts": list(zip(uw, ue)),
                        "dn_sta": dn_sta, "dn_pts": list(zip(dw, de)),
                    })
                    i = i2 - 1
                elif nxt.startswith("BR Coef="):
                    nd["br_ctrl"]["br_coef"] = [x.strip() for x in nxt.split("=", 1)[1].split(",")]
                elif nxt.startswith("WSPro="):
                    nd["br_ctrl"]["wspro"] = [x.strip() for x in nxt.split("=", 1)[1].split(",")]
                elif nxt.startswith("Multiple Barrel Culv="):
                    cp = [x.strip() for x in nxt.split("=", 1)[1].split(",")]
                    nb = _inum(cp[11] if len(cp) > 11 else "1", 1)
                    bar_stas, i2 = _steady_read_f8_fixed(g_lines, i + 1, 2 * nb, 0.0)
                    bot_n = 0.0
                    i = i2 - 1
                    if i + 1 < len(g_lines) and g_lines[i + 1].startswith("Culvert Bottom n="):
                        i += 1
                        bot_n = _fnum(g_lines[i].split("=", 1)[1], 0.0)
                    nd["culverts"].append(_parse_culv(cp, bar_stas, bot_n))
            if (ntype == 6 and not is_si and
                    (nd["river"], nd["reach"], rm) in selected_weirs and p_info["regime"] == 0):
                nd["lateral"] = _steady_hager_record(nd, lateral, crest, float(p_info["split_tol"]))
            cur_reach["nodes"].append(nd)
            all_nodes.append(nd)
        i += 1

    f_info = _parse_steady_f_file(f_path) if f_path.exists() else {
        "n_prof": 1, "prof_names": ["PF 1"], "flows": [], "bcs": {}, "sa_elevs": {},
    }

    if is_si:
        ft_m = 1.0 / 0.3048
        cfs_cms = ft_m ** 3
        for jc in juncs.values():
            jc["lengths"] = [(a * ft_m, b * ft_m, c * ft_m) for a, b, c in jc["lengths"]]
        for nd in all_nodes:
            nd["len_l"] = float(nd["len_l"]) * ft_m
            nd["len_c"] = float(nd["len_c"]) * ft_m
            nd["len_r"] = float(nd["len_r"]) * ft_m
            nd["sta_elev"] = [(s * ft_m, e * ft_m) for s, e in nd["sta_elev"]]
            nd["mann"] = [(s * ft_m, n, v) for s, n, v in nd["mann"]]
            if nd["bank_l"] is not None:
                nd["bank_l"] = float(nd["bank_l"]) * ft_m
            if nd["bank_r"] is not None:
                nd["bank_r"] = float(nd["bank_r"]) * ft_m
            if nd["lev_l"] is not None:
                nd["lev_l"] = (nd["lev_l"][0] * ft_m, nd["lev_l"][1] * ft_m)
            if nd["lev_r"] is not None:
                nd["lev_r"] = (nd["lev_r"][0] * ft_m, nd["lev_r"][1] * ft_m)
            nd["ineff"] = [
                (a * ft_m if a is not None else None, b * ft_m if b is not None else None, c * ft_m if c is not None else None, p)
                for a, b, c, p in nd["ineff"]
            ]
            nd["blocked"] = [(a * ft_m, b * ft_m, c * ft_m) for a, b, c in nd["blocked"]]
            if nd["ice"] is not None:
                for key in ("tl", "tc", "tr", "vmax"):
                    nd["ice"][key] *= ft_m
                nd["ice"]["coh"] *= 0.020885434233150127  # Pa to lbf/ft^2
            if nd["deck"] is not None:
                dk = nd["deck"]
                dk["dist"] *= ft_m
                dk["width"] *= ft_m
                dk["up"] = [(s * ft_m, h * ft_m, l * ft_m) for s, h, l in dk["up"]]
                dk["dn"] = [(s * ft_m, h * ft_m, l * ft_m) for s, h, l in dk["dn"]]
        f_info["flows"] = [(r, rc, rm, [q * cfs_cms for q in qs]) for r, rc, rm, qs in f_info["flows"]]
        for bc in f_info["bcs"].values():
            if bc["up_type"] == 1 and bc["up_val"] is not None:
                bc["up_val"] = float(bc["up_val"]) * ft_m
            if bc["dn_type"] == 1 and bc["dn_val"] is not None:
                bc["dn_val"] = float(bc["dn_val"]) * ft_m
            bc["up_rc"] = [(q * cfs_cms, w * ft_m) for q, w in bc["up_rc"]]
            bc["dn_rc"] = [(q * cfs_cms, w * ft_m) for q, w in bc["dn_rc"]]

    nodes: list[dict[str, object]] = []
    reach_bounds: list[tuple[int, int, dict[str, object]]] = []
    for rch in reaches:
        s_i = len(nodes) + 1
        for nd in rch["nodes"]:
            # A shorter node list changes the flow indices and can make
            # a gated model appear to run as an unobstructed river.
            kind = nd["ntype"]
            if ((kind not in (1, 2, 3) and not nd.get("lateral")) or
                    (kind in (2, 3) and nd.get("deck") is None) or
                    (kind == 2 and not nd.get("culverts"))):
                name = {2: "涵洞", 3: "桥梁", 4: "多孔结构", 5: "拦河结构", 6: "侧向结构"}.get(kind, "结构")
                raise ValueError(
                    f"恒定流输入无法完整重建 {nd['river']} 的 {nd['reach']} 河段桩号 {nd['rm']} 处的{name}，"
                    "请使用该方案配套的恒定流工作文件。"
                )
            nodes.append(nd)
        e_i = len(nodes)
        reach_bounds.append((s_i, e_i, rch))

    reach_idx_by_key = {(r["river"], r["reach"]): ir for ir, (_, _, r) in enumerate(reach_bounds, 1)}
    junc_list: list[dict[str, object]] = []
    junc_idx_by_name: dict[str, int] = {}
    for jname in junc_order:
        jc = juncs[jname]
        for k in jc["us_keys"]:
            if k in reach_idx_by_key:
                reach_bounds[reach_idx_by_key[k] - 1][2]["dn_junc"] = jname
        for k in jc["ds_keys"]:
            if k in reach_idx_by_key:
                reach_bounds[reach_idx_by_key[k] - 1][2]["up_junc"] = jname
        us_r = [reach_idx_by_key[k] for k in jc["us_keys"] if k in reach_idx_by_key]
        if len(us_r) != len([ir for ir, (_, _, r) in enumerate(reach_bounds, 1) if r["dn_junc"] == jname]):
            us_r = [ir for ir, (_, _, r) in enumerate(reach_bounds, 1) if r["dn_junc"] == jname]
        ds_r = [reach_idx_by_key[k] for k in jc["ds_keys"] if k in reach_idx_by_key]
        if len(ds_r) != len([ir for ir, (_, _, r) in enumerate(reach_bounds, 1) if r["up_junc"] == jname]):
            ds_r = [ir for ir, (_, _, r) in enumerate(reach_bounds, 1) if r["up_junc"] == jname]
        if us_r and ds_r:
            junc_idx_by_name[jname] = len(junc_list) + 1
            junc_list.append({**jc, "us_reaches": us_r, "ds_reaches": ds_r, "is_split": (len(ds_r) > 1)})

    rm_to_idx: dict[tuple[str, str, str], int] = {}
    for idx1, nd in enumerate(nodes, 1):
        rm_to_idx[(nd["river"], nd["reach"], str(nd["rm"]).rstrip("*").strip())] = idx1
        rm_to_idx[(nd["river"], nd["reach"], str(nd["rm"]).strip())] = idx1

    n_prof = int(f_info["n_prof"])
    flow_changes_per_prof: list[tuple[str, list[tuple[float, int]]]] = []
    for ip in range(n_prof):
        pname = f_info["prof_names"][ip]
        fc: list[tuple[float, int]] = []
        for riv, rch, rm, qvals in f_info["flows"]:
            nidx = rm_to_idx.get((riv, rch, rm.rstrip("*").strip()))
            if nidx is not None and ip < len(qvals):
                fc.append((qvals[ip], nidx))
        fc.sort(key=lambda x: x[1])
        flow_changes_per_prof.append((pname, fc))
    max_flow_changes = max((len(fc) for _, fc in flow_changes_per_prof), default=1)

    n_nodes = len(nodes)
    n_reach = len(reaches)
    n_junc = len(junc_list)
    n_xs = sum(1 for nd in nodes if nd["ntype"] == 1)
    n_bridges = sum(1 for nd in nodes if nd["ntype"] == 3 and nd.get("deck") is not None)
    n_culv_nodes = sum(1 for nd in nodes if nd["ntype"] == 2 and nd.get("culverts"))
    n_culv_groups = sum(len(nd.get("culverts", [])) for nd in nodes if nd["ntype"] == 2)
    n_lateral = sum(1 for nd in nodes if nd.get("lateral"))
    if n_lateral and (n_lateral != 1 or len(reaches) != 1 or n_bridges or n_culv_nodes or
                      nodes[0]["ntype"] != 1 or nodes[-1]["ntype"] != 1):
        raise ValueError("仅支持单条河段上的一处自由出流侧堰，且上下游均须有实测断面。")
    n_br_clv = n_bridges + n_culv_nodes
    n_sa = len(storage_areas) if f_info.get("sa_elevs") else 0
    n_ineff = sum(1 for nd in nodes if nd["ntype"] == 1 and nd.get("ineff"))
    extra_br_pts = sum(
        4 * len(nd.get("br_piers", [])) + 2 * len(nd["deck"]["up"]) + 2 * len(nd["deck"]["dn"])
        for nd in nodes if nd["ntype"] in (2, 3) and nd.get("deck") is not None
    )
    max_pts = max(
        max(
            [len(nd["sta_elev"]) for nd in nodes if nd["ntype"] == 1]
            + [
                len(nodes[k - 1]["sta_elev"]) + 4 * len(nd.get("br_piers", [])) + 10
                for k, nd in enumerate(nodes) if k > 0 and nd["ntype"] in (2, 3)
            ],
            default=20,
        ),
        20,
    )
    sum_pts = sum(len(nd["sta_elev"]) for nd in nodes if nd["ntype"] == 1) + sum(
        2 * len(nodes[k - 1]["sta_elev"]) + 2 * len(nodes[k + 1]["sta_elev"]) + 8 * len(nd.get("br_piers", [])) + 40
        for k, nd in enumerate(nodes) if 0 < k < len(nodes) - 1 and nd["ntype"] in (2, 3) and nd.get("deck") is not None
    )
    sum_man = sum(len(nd["mann"]) for nd in nodes if nd["ntype"] == 1) + 4 * sum(
        len(nodes[k - 1]["mann"]) + len(nodes[k + 1]["mann"])
        for k, nd in enumerate(nodes) if 0 < k < len(nodes) - 1 and nd["ntype"] in (2, 3) and nd.get("deck") is not None
    )
    max_man = max((len(nd["mann"]) for nd in nodes if nd["ntype"] == 1), default=3)
    n_xs_all = n_nodes + 8 * n_bridges + 4 * n_culv_nodes

    ec_list: list[tuple[float, float, int]] = []
    last_ec = None
    for idx, nd in enumerate(nodes, 1):
        if nd["ntype"] == 1:
            cur = (round(float(nd["cc"]), 6), round(float(nd["ce"]), 6))
            if cur != last_ec:
                ec_list.append((float(nd["cc"]), float(nd["ce"]), idx))
                last_ec = cur
    if not ec_list:
        ec_list = [(float(p_info["cc_default"]), float(p_info["ce_default"]), 1)]

    is_mixed = (int(p_info["regime"]) == 2)
    is_sup = (int(p_info["regime"]) == 1)
    title = (str(p_info["short_id"]) or str(p_info["title"]) or r_path.stem)[:64]

    def _emit_xs(nd: dict[str, object], sta_elev: list[tuple[float, float]] | None = None, emit_hdist: bool = False) -> list[str]:
        se = sta_elev if sta_elev is not None else nd["sta_elev"]
        bl = nd["bank_l"] if nd["bank_l"] is not None else (se[0][0] if se else 0.0)
        br = nd["bank_r"] if nd["bank_r"] is not None else (se[-1][0] if se else 0.0)
        xs_out = [_steady_i8(1) + _steady_l8(False), _steady_i8(len(se))]
        xs_out.extend(_steady_wrap_pairs(se, 5))
        xs_out.append("Section - XS Manning's/Roughness Data")
        xs_out.append(_steady_i8(len(nd["mann"])) + _steady_l8(False) + _steady_l8(False) + _steady_i8(0))
        xs_out.extend(_steady_wrap_pairs([(s, n) for s, n, _ in nd["mann"]], 5))
        ice = nd.get("ice") if sta_elev is None and not emit_hdist else None
        lev_l = nd.get("lev_l")
        lev_r = nd.get("lev_r")
        xs_out.append(
            (_steady_f8_num(lev_l[0]) + _steady_f8_num(lev_l[1]) if lev_l is not None else " " * 16)
            + (_steady_f8_num(lev_r[0]) + _steady_f8_num(lev_r[1]) if lev_r is not None else " " * 16)
            + _steady_l8(lev_l is not None) + _steady_l8(lev_r is not None)
            + _steady_f8_num(bl) + _steady_f8_num(br) + _steady_l8(emit_hdist) + _steady_l8(ice is not None)
            + _steady_f8_num(nd["cc"]) + _steady_f8_num(nd["ce"]) + (" " * 16)
        )
        xs_out.append(_steady_i8(len(nd["blocked"])) + _steady_i8(0) + _steady_l8(False))
        for s1, s2, el in nd["blocked"]:
            xs_out.append(_steady_f8_num(s1) + _steady_f8_num(s2) + _steady_f8_num(el))
        xs_out.append(_steady_i8(len(nd["ineff"])) + _steady_l8(False))
        for s1, s2, el, perm in nd["ineff"]:
            xs_out.append(_steady_f8_num(s1) + _steady_f8_num(s2) + _steady_f8_num(el) + _steady_l8(perm))
        if ice is not None:
            xs_out.append("".join(_steady_f8_num(ice[key]) for key in ("tl", "tc", "tr", "nl", "nc", "nr")))
            xs_out.append(
                "".join(_steady_f8_num(ice[key]) for key in ("sg", "phi", "por", "k1", "vmax"))
                + _steady_l8(ice["isob"]) + _steady_l8(ice["isch"])
                + _steady_f8_num(ice["coh"]) + _steady_l8(ice["fn"])
            )
        return xs_out

    out: list[str] = [
        "HEC-RAS 7.0.2 March 2025",
        "Section - Arrays Sizes",
        f"{title:<64s}",
        _steady_i8(n_reach) + _steady_i8(len(ec_list)) + _steady_i8(n_junc) + _steady_i8(max(40, sum_man)) + _steady_i8(max(200, sum_pts + extra_br_pts)) + _steady_l8(False),
        _steady_i8(n_prof) + _steady_i8(max(1, max_flow_changes)) + _steady_i8(0) + _steady_i8(0),
        _steady_i8(n_nodes) + _steady_i8(max(n_xs_all, max_pts, max_man)) + _steady_i8(2 * n_bridges) + _steady_i8(n_br_clv) + _steady_i8(n_bridges) + _steady_i8(n_culv_groups) + _steady_i8(n_br_clv + n_lateral) + _steady_i8(max(n_ineff, n_xs if n_bridges else 0)),
        _steady_i8(0) + _steady_i8(0) + _steady_i8(n_nodes if (is_mixed or is_sup) else 0) + _steady_l8(n_sa > 0) + "       F" + _steady_i8(n_lateral) + "       0       0" + _steady_i8(n_sa) + "       0       0       0",
        "       0       0       F       F       0       0       0       F       0       0       F",
        "       0",
        "       0       0",
        (
            _steady_i8(n_reach) + _steady_i8(len(ec_list)) + _steady_i8(n_junc) + _steady_l8(is_sup)
            + _steady_l8(not is_sup) + _steady_l8(is_mixed) + _steady_i8(0)
            + _steady_i8(n_nodes) + _steady_i8(int(p_info["split_ntrial"])) + _steady_l8(False)
            + _steady_l8(False) + _steady_l8(False) + _steady_i8(0)
        ),
        _steady_i8(n_prof),
        (
            _steady_i8(int(p_info["k_sum_by_gr"])) + _steady_f8_num(float(p_info["std_tol"]))
            + _steady_l8(bool(p_info["crit_every_xs"])) + _steady_f8_num(float(p_info["crit_tol"]))
            + _steady_i8(int(p_info["n_trials"])) + _steady_f8_num(float(p_info["max_err"]))
            + _steady_f8_num(float(p_info["flow_tol"])) + _steady_l8(False) + _steady_i8(5)
            + _steady_l8(bool(p_info["crit_parabolic"])) + _steady_l8(False)
        ),
        "Section - Expansion and Contraction Coefficients",
    ]
    ce_chunks = [_steady_f8_num(c1) + _steady_f8_num(c2) + _steady_i8(idx_ce) for c1, c2, idx_ce in ec_list]
    for k in range(0, len(ce_chunks), 3):
        out.append("".join(ce_chunks[k : k + 3]))
    out.append("Section - Job Control")
    out.append(_steady_i8(int(p_info["sf_method"])) + "       1       1       F       F       1")
    out.append("Section - Flow Data")
    for pname, fc in flow_changes_per_prof:
        out.append(_steady_i8(len(fc)) + _steady_i8(0) + f"{pname:<16s}"[:16])
        for k in range(0, len(fc), 5):
            out.append("".join(_steady_f8_num(q) + _steady_i8(ni) for q, ni in fc[k : k + 5]))
    out.append("Section - Flow and Seasonal Roughness Flag (plan)")
    out.append("       F       F")
    out.append("Section - Junction Information")
    opt_junc = str(p_info.get("opt_junc", ""))
    for jc in junc_list:
        us_r = jc["us_reaches"]
        ds_r = jc["ds_reaches"]
        out.append(
            _steady_l8(bool(jc["is_mom"])) + _steady_i8(len(us_r)) + _steady_i8(len(ds_r))
            + _steady_l8(bool(jc["is_split"])) + _steady_f8_num(float(p_info["split_tol"])) + _steady_l8(jc["name"] == opt_junc)
        )
        if len(us_r) == 1:
            out.append(_steady_i8(us_r[0]))
        else:
            for k in range(0, len(us_r), 5):
                out.append("".join(_steady_i8(ur) + _steady_i8(0) for ur in us_r[k : k + 5]))
        if len(ds_r) == 1:
            out.append(_steady_i8(ds_r[0]))
        else:
            for k in range(0, len(ds_r), 5):
                out.append("".join(_steady_i8(dr) + _steady_i8(0) for dr in ds_r[k : k + 5]))
        if jc["is_mom"]:
            angs = jc.get("angles", [])
            ang1 = angs[0] if len(angs) > 0 else 0.0
            ang2 = angs[1] if len(angs) > 1 else 0.0
            out.append(
                _steady_i8(0) + _steady_l8(bool(jc.get("add_weight", False)))
                + _steady_l8(bool(jc.get("add_friction", False))) + _steady_f8_num(ang1) + _steady_f8_num(ang2)
            )
        lens = jc["lengths"]
        n_l = max(len(us_r), len(ds_r))
        out.append("".join(
            _steady_f8_num(lens[k][0] if k < len(lens) else 0.0)
            + _steady_f8_num(lens[k][1] if k < len(lens) else 0.0)
            + _steady_f8_num(lens[k][2] if k < len(lens) else 0.0)
            for k in range(n_l)
        ))

    out.append("Section - Reach Boundaries")
    for us_idx, ds_idx, rch in reach_bounds:
        up_j = junc_idx_by_name.get(str(rch["up_junc"]), 0)
        dn_j = junc_idx_by_name.get(str(rch["dn_junc"]), 0)
        has_us = (up_j == 0)
        has_ds = (dn_j == 0)
        out.append(
            _steady_l8(has_us) + _steady_l8(has_ds) + _steady_i8(us_idx) + _steady_i8(ds_idx)
            + (" " * 8) + f"{str(rch['river'])[:16]:<16s}" + _steady_l8(False) + _steady_l8(False)
        )
        resolved_bcs = _resolve_steady_profile_bcs(f_info["bcs"], str(rch["river"]), str(rch["reach"]), n_prof)
        if has_us:
            us_rc_emitted = [False]
            for rbc in resolved_bcs:
                out.extend(_emit_steady_bc_lines(int(rbc["up_type"]), rbc["up_val"], rbc["up_rc"], us_rc_emitted))
        else:
            out.append(_steady_i8(up_j))
        if has_ds:
            dn_rc_emitted = [False]
            for rbc in resolved_bcs:
                out.extend(_emit_steady_bc_lines(int(rbc["dn_type"]), rbc["dn_val"], rbc["dn_rc"], dn_rc_emitted))
        else:
            out.append(_steady_i8(dn_j))

    out.append("Section - Encroachment Data")
    out.append("Section - Observed Water Surface Data")
    if is_mixed or is_sup:
        for idx_obs in range(1, n_nodes + 1):
            out.append(_steady_i8(idx_obs) + _steady_f8_num(0.0) + _steady_l8(False))
            for k in range(0, n_prof, 10):
                out.append(" 3.4E+38" * min(10, n_prof - k))
    out.extend([
        "Section - Roughness Change Factors",
        "Section - Breach Data",
        "Section - Storage Area Data",
    ])
    if n_sa > 0:
        out.append(_steady_i8(n_sa))
        sa_elevs = f_info.get("sa_elevs", {})
        for sa_idx, sa in enumerate(storage_areas, 1):
            out.append(_steady_i8(sa_idx) + _steady_f8_num(sa.get("area", 0.0)) + _steady_f8_num(sa.get("min_el", 0.0)) + _steady_f8_num(0.0))
            ev_list = sa_elevs.get(sa["name"], [0.0] * n_prof)
            for ip in range(n_prof):
                ev = ev_list[ip] if ip < len(ev_list) else (ev_list[-1] if ev_list else 0.0)
                out.append(_steady_f8_num(ev) + _steady_f8_num(0.0))
    out.extend([
        "Section - Storage Area Connection Data",
        "Section - Pump Station Data",
        "Section - River Reach Data",
    ])

    for idx, nd in enumerate(nodes):
        if nd["ntype"] == 1:
            out.append(
                f"NODE   1{str(nd['reach'])[:16]:<16s}{str(nd['rm']).rstrip('*')[:8]:<8s}"
                + _steady_f8_num(nd["len_l"]) + _steady_f8_num(nd["len_c"]) + _steady_f8_num(nd["len_r"])
                + _steady_i8(0)
            )
            out.extend(_emit_xs(nd))
        elif nd.get("lateral"):
            out.extend(nd["lateral"])
        elif nd["ntype"] == 2 and nd.get("culverts") and nd.get("deck") is not None:
            dk = nd["deck"]
            us_xs, ds_xs = nodes[idx - 1], nodes[idx + 1]
            culvs = nd["culverts"]
            out.append(f"NODE   2{str(nd['reach'])[:16]:<16s}{str(nd['rm']).rstrip('*')[:8]:<8s}" + (" " * 24) + _steady_i8(0))
            out.extend(_emit_xs(us_xs, [(s, h) for s, h, _ in dk["up"]]))
            out.extend(_emit_xs(ds_xs, [(s, h) for s, h, _ in dk["dn"]]))
            min_lo, max_hi = dk.get("min_lo"), dk.get("max_hi")
            out.append(
                _steady_l8(abs(dk.get("skew", 0.0)) > 1e-6) + _steady_f8_num(dk["weir_c"]) + _steady_f8_num(dk["max_sub"])
                + _steady_l8(min_lo is not None) + (_steady_f8_num(min_lo) if min_lo is not None else " " * 8)
                + (_steady_f8_num(max_hi) if max_hi is not None else " " * 8)
                + _steady_l8(False) * 2 + _steady_l8(True) + _steady_l8(False)
            )
            c0 = culvs[0]
            out.append(
                _steady_i8(len(culvs)) + _steady_i8(sum(c["n_barrels"] for c in culvs)) + _steady_f8_num(c0["length"])
                + (_steady_f8_num(c0["depth_blk"]) if c0["depth_blk"] is not None else " " * 8)
                + _steady_l8(False) * 3 + _steady_f8_num(c0["us_inv"]) + _steady_f8_num(c0["ds_inv"])
            )
            for cv in culvs:
                cname = f"{cv['name']:<16s}"[:16]
                out.append(
                    _steady_i8(cv["shape"]) + _steady_i8(cv["n_barrels"]) + cname
                    + _steady_l8(False) + _steady_i8(0) + _steady_i8(0) + _steady_l8(False)
                    + _steady_f8_num(cv["bot_n"] if cv["bot_n"] > 0 else cv["mann_n"])
                )
                out.append(_steady_i8(cv["chart"]) + _steady_i8(cv["scale"]) + _steady_i8(20) + _steady_i8(0))
                out.append(
                    _steady_f8_num(cv["mann_n"]) + _steady_f8_num(cv["ke"]) + _steady_f8_num(cv.get("kexit", 1.0))
                    + _steady_f8_num(cv["rise"]) + (_steady_f8_num(cv["span"]) if cv["span"] is not None else " " * 8)
                    + _steady_f8_num(cv["length"]) + _steady_f8_num(cv["us_inv"]) + _steady_f8_num(cv["ds_inv"])
                    + _steady_f8_num(0.01) + _steady_f8_num(0.001)
                    + (_steady_f8_num(cv["depth_blk"]) if cv["depth_blk"] is not None else " " * 8)
                )
                out.extend(_steady_wrap_pairs(cv["barrel_stas"], 5))
        elif nd["ntype"] == 3 and nd.get("deck") is not None:
            dk = nd["deck"]
            us_xs, ds_xs = nodes[idx - 1], nodes[idx + 1]

            def _clip(dpts: list[tuple[float, float, float]], xpts: list[tuple[float, float]]) -> list[tuple[float, float]]:
                x0, x1 = xpts[0][0], xpts[-1][0]
                seen: list[tuple[float, float]] = []
                for s, hi, _ in dpts:
                    sc = max(x0, min(x1, s))
                    if seen and abs(seen[-1][0] - sc) < 1e-6 and abs(seen[-1][1] - hi) < 1e-6:
                        continue
                    seen.append((sc, hi))
                return seen

            br_c = nd["br_ctrl"].get("br_coef", [])
            wsp_c = nd["br_ctrl"].get("wspro", [])

            def _bbool(arr: list[str], k: int, default: bool = False) -> bool:
                return default if (k >= len(arr) or not arr[k]) else (arr[k] in ("-1", "1", "T", "t"))

            def _bflt(arr: list[str], k: int, default: float = 0.0) -> float:
                return default if (k >= len(arr) or not arr[k]) else _fnum(arr[k], default)

            def _bint(arr: list[str], k: int, default: int = 0) -> int:
                return default if (k >= len(arr) or not arr[k]) else _inum(arr[k], default)

            is_wspro = _bbool(br_c, 4, False)
            use_energy = _bbool(br_c, 0, not is_wspro)
            use_mom = _bbool(br_c, 1, False)
            use_yarnell = _bbool(br_c, 2, False)
            pier_cd = _bflt(br_c, 3, 1.25)
            min_lo = max((l for _, _, l in dk["up"] if l > 0), default=(dk.get("min_lo") or 0.0))
            out.append(f"NODE   3{str(nd['reach'])[:16]:<16s}{str(nd['rm']).rstrip('*')[:8]:<8s}" + (" " * 24) + _steady_i8(0))
            out.extend(_emit_xs(us_xs, _clip(dk["up"], us_xs["sta_elev"])))
            out.extend(_emit_xs(ds_xs, _clip(dk["dn"], ds_xs["sta_elev"])))
            ds_dist = max(0.0, float(us_xs["len_c"]) - dk["dist"] - dk["width"])
            out.append(_steady_l8(False) + _steady_f8_num(dk["weir_c"]) + _steady_f8_num(dk["max_sub"]) + _steady_l8(dk["is_ogee"]) + (" " * 16) + _steady_l8(False) * 2 + _steady_l8(True) + _steady_l8(False))
            out.append(_steady_l8(True) + _steady_i8(2 if is_wspro else _bint(br_c, 9, 0)) + _steady_f8_num(min_lo) + _steady_f8_num(_bflt(br_c, 7, 0.8)) + (" " * 8) + _steady_l8(True) + _steady_f8_num(0.01) + _steady_f8_num(0.001) + _steady_i8(20))
            out.append(_steady_l8(use_energy) + _steady_l8(use_mom) + _steady_l8(is_wspro) + _steady_l8(use_yarnell) + _steady_l8(True) + _steady_i8(_bint(br_c, 10, 1)))
            out.append(_steady_f8_num(dk["dist"]) + _steady_f8_num(dk["width"]) + _steady_f8_num(ds_dist) + _steady_l8(True) * 3)
            if is_wspro:
                out.append(
                    _steady_f8_num(_bflt(wsp_c, 0, 0.0)) + _steady_f8_num(_bflt(wsp_c, 1, 0.0))
                    + _steady_f8_num(_bflt(wsp_c, 2, 0.0)) + _steady_f8_num(_bflt(wsp_c, 3, 0.0))
                    + _steady_i8(_bint(wsp_c, 4, 3)) + _steady_i8(_bint(wsp_c, 5, 1))
                    + _steady_f8_num(_bflt(wsp_c, 6, 0.0)) + _steady_f8_num(_bflt(wsp_c, 7, 0.0)) + (" " * 16)
                )
                out.append((" " * 64) + _steady_l8(False) + "        ")
                out.append(_steady_f8_num(0.0) + _steady_i8(0) + _steady_i8(0) + _steady_l8(False) * 5 + _steady_f8_num(0.0) + _steady_f8_num(0.0))
                out.append(_steady_l8(False) * 6 + _steady_f8_num(0.0) * 4)
            out.append(" " * 8 + _steady_f8_num(pier_cd) + _steady_l8(False) * 2)
            for bxs in (us_xs, ds_xs):
                out.extend(_emit_xs(bxs, emit_hdist=True))
                out.append(_steady_i8(0) + _steady_f8_num(5.0) + _steady_f8_num(20.0) + _steady_f8_num(5.0))
                out.append(_steady_i8(0))
                out.append(_steady_i8(len(bxs["sta_elev"])))
                out.extend(_steady_wrap_pairs(bxs["sta_elev"], 5))
                out.append(_steady_i8(0))
                out.append(_steady_i8(0))
            piers = nd.get("br_piers", [])
            out.append(_steady_i8(len(piers)))
            for pr in piers:
                out.append(_steady_i8(len(pr["up_pts"])) + _steady_f8_num(pr["up_sta"]))
                out.extend(_steady_wrap_pairs(pr["up_pts"], 5))
                out.append(_steady_i8(len(pr["dn_pts"])) + _steady_f8_num(pr["dn_sta"]))
                out.extend(_steady_wrap_pairs(pr["dn_pts"], 5))

    out.append("Section - End of File")
    r_path.write_bytes(("\r\n".join(out) + "\r\n").encode("latin-1", errors="replace"))
    return n_prof, n_xs


def _synthesize_quasised_r_file(
    r_path: Path,
    geom_path: Path,
    sed_path: Path,
    p_kv: dict[str, str],
    is_si: bool,
    aligned_steps: list[dict[str, object]],
) -> int:
    """Synthesize 7.0.2 fixed-width Unit-15 .rNN file for vendor & reconstructed RasQuasiSediment.exe."""
    def _i8(v: int) -> str:
        return f"{int(v):8d}"

    def _l8(b: bool) -> str:
        return "       T" if b else "       F"

    def _f8_val(v: float) -> str:
        return _f8(float(v))

    # Parse 1D cross-sections from .gNN text geometry
    g_lines = geom_path.read_text(encoding="latin-1", errors="replace").splitlines() if geom_path.exists() else []
    riv, rch = "River", "Reach"
    xs_list: list[dict[str, object]] = []
    i = 0
    while i < len(g_lines):
        ln = g_lines[i]
        if ln.startswith("River Reach="):
            parts = ln.split("=", 1)[1].split(",")
            riv = parts[0].strip()
            rch = parts[1].strip() if len(parts) > 1 else riv
        elif ln.startswith("Type RM Length L Ch R ="):
            parts = ln.split("=", 1)[1].split(",")
            rtype = _inum(parts[0], 0)
            if rtype == 1:
                rs = parts[1].strip()
                ll = _fnum(parts[2] if len(parts) > 2 else "", 0.0)
                lc = _fnum(parts[3] if len(parts) > 3 else "", 0.0)
                lr = _fnum(parts[4] if len(parts) > 4 else "", 0.0)
                se: list[tuple[float, float]] = []
                mn: list[tuple[float, float]] = []
                banks = [0.0, 0.0]
                ce, cc = 0.3, 0.1
                ineff_areas: list[tuple[float, float, float, bool]] = []
                block_obs: list[tuple[float, float, float]] = []
                j = i + 1
                while j < len(g_lines) and not g_lines[j].startswith(("Type RM Length", "River Reach=", "Storage Area=", "Connection=")):
                    s = g_lines[j]
                    if s.startswith("#Sta/Elev="):
                        cnt = _inum(s.split("=", 1)[1].strip().split()[0], 0)
                        j += 1
                        vals: list[float] = []
                        while len(vals) < 2 * cnt and j < len(g_lines):
                            row = g_lines[j]
                            for k in range(0, len(row), 8):
                                tok = row[k : k + 8].strip()
                                if tok:
                                    vals.append(_fnum(tok))
                            j += 1
                        for k in range(0, min(len(vals) - 1, 2 * cnt), 2):
                            se.append((vals[k], vals[k + 1]))
                        continue
                    elif s.startswith("#Mann="):
                        cnt = _inum(s.split("=", 1)[1].strip().split(",")[0], 0)
                        records, j = _read_manning_records(g_lines, j + 1, cnt)
                        mn.extend((sta, n) for sta, n, _ in records)
                        continue
                    elif s.startswith("Bank Sta="):
                        bp = s.split("=", 1)[1].split(",")
                        if len(bp) >= 2:
                            banks = [_fnum(bp[0]), _fnum(bp[1])]
                    elif s.startswith("Exp/Cntr="):
                        ep = s.split("=", 1)[1].split(",")
                        if len(ep) >= 2:
                            ce = _fnum(ep[0], 0.3)
                            cc = _fnum(ep[1], 0.1)
                    elif s.startswith("#Block Obstruct="):
                        bparts = s.split("=", 1)[1].split(",")
                        bcnt = _inum(bparts[0], 0)
                        bmode = _inum(bparts[1], 0) if len(bparts) > 1 else 0
                        j += 1
                        brows: list[str] = []
                        n_rows_need = max(1, (bcnt + 2) // 3)
                        for _ in range(n_rows_need):
                            if j < len(g_lines) and "=" not in g_lines[j] and not g_lines[j].startswith("#"):
                                brows.append(g_lines[j])
                                j += 1
                        b_raw = "".join(r_ln.ljust(72) for r_ln in brows)
                        x_min = se[0][0] if se else 0.0
                        x_max = se[-1][0] if se else 0.0
                        for k in range(bcnt):
                            c0 = b_raw[k * 24 : k * 24 + 8].strip()
                            c1 = b_raw[k * 24 + 8 : k * 24 + 16].strip()
                            c2 = b_raw[k * 24 + 16 : k * 24 + 24].strip()
                            if not (c0 or c1 or c2):
                                continue
                            if bmode == 0:
                                if k == 0 and not c0 and c1:
                                    sl_v, sr_v, el_v = x_min, _fnum(c1), _fnum(c2)
                                elif k == 1 and c0 and not c1:
                                    sl_v, sr_v, el_v = _fnum(c0), x_max, _fnum(c2)
                                else:
                                    sl_v, sr_v, el_v = _fnum(c0, x_min), _fnum(c1, x_max), _fnum(c2)
                            else:
                                sl_v, sr_v, el_v = _fnum(c0, x_min), _fnum(c1, x_max), _fnum(c2)
                            if sr_v > sl_v:
                                block_obs.append((sl_v, sr_v, el_v))
                        continue
                    elif s.startswith("#XS Ineff="):
                        iparts = s.split("=", 1)[1].split(",")
                        icnt = _inum(iparts[0], 0)
                        imode = _inum(iparts[1], 0) if len(iparts) > 1 else 0
                        j += 1
                        irows: list[str] = []
                        n_rows_need = max(1, (icnt + 2) // 3)
                        for _ in range(n_rows_need):
                            if j < len(g_lines) and "=" not in g_lines[j] and not g_lines[j].startswith("#"):
                                irows.append(g_lines[j])
                                j += 1
                        perm_flags: list[bool] = [False] * icnt
                        if j < len(g_lines) and g_lines[j].startswith("Permanent Ineff="):
                            j += 1
                            if j < len(g_lines) and "=" not in g_lines[j] and not g_lines[j].startswith("#"):
                                p_row = g_lines[j]
                                for pk in range(icnt):
                                    chunk = p_row[pk * 8 : (pk + 1) * 8].strip()
                                    if chunk:
                                        perm_flags[pk] = chunk.upper().startswith("T")
                                j += 1
                        i_raw = "".join(r_ln.ljust(72) for r_ln in irows)
                        x_min = se[0][0] if se else 0.0
                        x_max = se[-1][0] if se else 0.0
                        for k in range(icnt):
                            c0 = i_raw[k * 24 : k * 24 + 8].strip()
                            c1 = i_raw[k * 24 + 8 : k * 24 + 16].strip()
                            c2 = i_raw[k * 24 + 16 : k * 24 + 24].strip()
                            if not (c0 or c1 or c2):
                                continue
                            if imode == 0:
                                if k == 0 and not c0 and c1:
                                    sl_v, sr_v, el_v = x_min, _fnum(c1), _fnum(c2)
                                elif k == 1 and c0 and not c1:
                                    sl_v, sr_v, el_v = _fnum(c0), x_max, _fnum(c2)
                                else:
                                    sl_v, sr_v, el_v = _fnum(c0, x_min), _fnum(c1, x_max), _fnum(c2)
                            else:
                                sl_v, sr_v, el_v = _fnum(c0, x_min), _fnum(c1, x_max), _fnum(c2)
                            if sr_v > sl_v:
                                ineff_areas.append((sl_v, sr_v, el_v, perm_flags[k]))
                        continue
                    j += 1
                if se and banks == [0.0, 0.0]:
                    banks = [se[0][0], se[-1][0]]
                if not mn and se:
                    mn = [(se[0][0], 0.035)]
                xs_list.append({
                    "riv": riv, "rch": rch, "rs": rs,
                    "ll": ll, "lc": lc, "lr": lr,
                    "se": se, "mn": mn, "banks": banks,
                    "cc": cc, "ce": ce, "ineff": ineff_areas, "blocks": block_obs,
                })
                i = j
                continue
        i += 1

    n_xs = len(xs_list)
    if n_xs == 0:
        return 0

    tot_se = sum(len(x["se"]) for x in xs_list)
    tot_mn = sum(len(x["mn"]) for x in xs_list)
    n_ineff_tot = sum(len(x["ineff"]) for x in xs_list)
    n_blk_tot = sum(len(x["blocks"]) for x in xs_list)

    # Parse .sNN XML parameters needed in Unit 15 sediment section
    sg_val = 2.65
    sf_val = 0.6
    pass_thr = 0
    uw_sand = 1489.0 if is_si else 93.0
    uw_silt = 1041.0 if is_si else 65.0
    uw_clay = 480.0 if is_si else 30.0
    sed_bcs: list[dict[str, object]] = []

    rs_to_idx = {str(x["rs"]).strip(): idx + 1 for idx, x in enumerate(xs_list)}
    if sed_path.exists():
        stxt = sed_path.read_text(encoding="latin-1", errors="replace").strip()
        if stxt.startswith("<"):
            try:
                sroot = ET.fromstring(stxt)
                sg_el = sroot.find("Specifc_Gravity")
                if sg_el is not None:
                    sg_val = _fnum(sg_el.attrib.get("SG"), sg_val)
                sf_el = sroot.find("Shape_Factor")
                if sf_el is not None:
                    sf_val = _fnum(sf_el.attrib.get("SF"), sf_val)
                pt_el = sroot.find("Pass_Through")
                if pt_el is not None:
                    pass_thr = _inum(pt_el.attrib.get("Boundary"), 0)
                uw_el = sroot.find("Unit_Weight")
                if uw_el is not None:
                    uws = uw_el.find("UW")
                    if uws is not None:
                        uw_sand = _fnum(uws.attrib.get("Sand"), uw_sand)
                        uw_silt = _fnum(uws.attrib.get("Silt"), uw_silt)
                        uw_clay = _fnum(uws.attrib.get("Clay"), uw_clay)
                ls_el = sroot.find("Load_Specification")
                if ls_el is not None:
                    code_map = {
                        "Equilibrium Load": "EQ",
                        "Rating Curve": "RC",
                        "Sediment Load Series": "TS",
                        "Sediment Time Series": "TS",
                        "Gradation-Load Series": "TSGC",
                        "Clear Water": "CW",
                        "Capacity Ratio": "Eq_Ratio",
                    }
                    for nd in ls_el.findall("Node"):
                        lt = nd.find("Load_Type")
                        t_raw = lt.attrib.get("Type", "") if lt is not None else ""
                        if not t_raw:
                            continue
                        code = code_map.get(t_raw, "EQ")
                        rs_k = nd.attrib.get("RS", "").strip()
                        nidx = rs_to_idx.get(rs_k, 1)
                        bc_rec: dict[str, object] = {"node_idx": nidx, "code": code, "rc_pts": [], "rc_mode": 0, "ts_loads": []}
                        if code == "TS":
                            ts_el = nd.find("Sediment_Time_Series")
                            ts_durs: list[float] = []
                            ts_lds: list[float] = []
                            if ts_el is not None:
                                d_el = ts_el.find("Durations")
                                l_el = ts_el.find("Loads")
                                if d_el is not None and l_el is not None:
                                    idx_t = 1
                                    while f"Dur{idx_t}" in d_el.attrib or f"Load{idx_t}" in l_el.attrib:
                                        ts_durs.append(_fnum(d_el.attrib.get(f"Dur{idx_t}"), 24.0))
                                        ts_lds.append(_fnum(l_el.attrib.get(f"Load{idx_t}"), 0.0))
                                        idx_t += 1
                                    if not ts_durs and d_el.text:
                                        ts_durs = [_fnum(t) for t in d_el.text.split(",") if t.strip()]
                                    if not ts_lds and l_el.text:
                                        ts_lds = [_fnum(t) for t in l_el.text.split(",") if t.strip()]
                            # Align sediment time-series step function onto aligned_steps midpoints
                            aligned_lds: list[float] = []
                            t_acc = 0.0
                            for st in aligned_steps:
                                t_mid = t_acc + 0.5 * float(st["dur"])
                                t_acc += float(st["dur"])
                                val = ts_lds[-1] if ts_lds else 0.0
                                ts_t = 0.0
                                for d_v, l_v in zip(ts_durs, ts_lds):
                                    if t_mid <= ts_t + max(d_v, 1e-9):
                                        val = l_v
                                        break
                                    ts_t += max(d_v, 1e-9)
                                aligned_lds.append(val)
                            bc_rec["ts_loads"] = aligned_lds
                        if code in ("RC", "TS"):
                            rc_el = nd.find("Rating_Curve")
                            if rc_el is not None:
                                bc_rec["rc_mode"] = _inum(rc_el.attrib.get("LoadOrConc"), 0)
                                pts: list[tuple[float, float, list[float]]] = []
                                for rec in rc_el.findall("RC_Record"):
                                    fl_v = _fnum(rec.attrib.get("Flow"), 0.0)
                                    ld_v = _fnum(rec.attrib.get("Load"), 0.0)
                                    g_el = rec.find("Gradations")
                                    gc = [0.0] * 20
                                    if g_el is not None:
                                        for gk in range(20):
                                            gv = g_el.attrib.get(f"GC{gk + 1}")
                                            if gv is not None and gv.strip() != "":
                                                gc[gk] = _fnum(gv, 0.0)
                                    s_gc = sum(max(0.0, v) for v in gc)
                                    if s_gc > 0.0:
                                        gc = [max(0.0, v) / s_gc for v in gc]
                                    pts.append((fl_v, ld_v, gc))
                                bc_rec["rc_pts"] = pts
                        sed_bcs.append(bc_rec)
            except ET.ParseError:
                pass
    if not sed_bcs:
        sed_bcs = [{"node_idx": 1, "code": "EQ", "rc_pts": [], "rc_mode": 0, "ts_loads": []}]

    # Expansion/contraction table (dedup consecutive runs; Expansion first, Contraction second)
    ec_runs: list[tuple[float, float, int]] = []
    for idx, x in enumerate(xs_list):
        pair = (float(x["ce"]), float(x["cc"]))
        if not ec_runs or (ec_runs[-1][0], ec_runs[-1][1]) != pair:
            ec_runs.append((pair[0], pair[1], idx + 1))

    n_prof = len(aligned_steps)
    short_id = p_kv.get("Short Identifier", p_kv.get("Plan Title", "Sediment"))[:64]
    ws_tol = _fnum(p_kv.get("Std Step Tol"), 0.01)
    crit_tol = _fnum(p_kv.get("Critical Tol"), 0.01)
    max_iter = _inum(p_kv.get("Num of Std Step Trials"), 20)
    max_err = _fnum(p_kv.get("Max Error Tol"), 0.3)
    fric_meth = _inum(p_kv.get("Friction Slope Method"), 1)
    split_ntrial = _inum(p_kv.get("Split Flow NTrial"), 30)

    r: list[str] = []
    r.append("HEC-RAS 7.0.2 June 2026")
    r.append("Section - Arrays Sizes")
    r.append(short_id.ljust(64))
    # Line 4: (5I8,L8) n_reach, n_exp_cnt, n_junc, tot_mann_pts, tot_se_pts, l_si
    r.append(_i8(1) + _i8(len(ec_runs)) + _i8(0) + _i8(tot_mn + 50) + _i8(tot_se + 50) + _l8(is_si))
    # Line 5: (4I8) n_prof, n_flow_change_locs, 0, 0
    r.append(_i8(n_prof) + _i8(1) + _i8(0) + _i8(0))
    # Line 6: 9 I8 ints (7.0.2 READ_SIZ!)
    r.append(_i8(n_xs) + _i8(n_xs) + _i8(n_ineff_tot) + _i8(0) * 6)
    # Line 7: (3I8,2L8,7I8)
    r.append(_i8(0) * 3 + _l8(False) * 2 + _i8(0) * 7)
    # Line 8: (2I8,2L8,3I8,L8,2I8,L8) -> col 32 = is_si, col 88 = T (Sediment Transport Analysis!)
    r.append(_i8(0) * 2 + _l8(False) + _l8(is_si) + _i8(0) * 3 + _l8(False) + _i8(0) * 2 + _l8(True))
    # Line 9: (1I8)
    r.append(_i8(0))
    # Line 10: (2I8)
    r.append(_i8(0) + _i8(0))
    # Line 11: READ_BEG header (n_reach, n_exp_cnt, n_junc, ..., n_xs, split_ntrial, ...)
    r.append(_i8(1) + _i8(len(ec_runs)) + _i8(0) + _l8(False) + _l8(True) + _l8(False) + _i8(0) + _i8(n_xs) + _i8(split_ntrial) + _l8(False) * 3 + _i8(0))
    # Line 12: n_prof
    r.append(_i8(n_prof))
    # Line 13: tolerances
    r.append(_f8_val(0.0) + _f8_val(0.01) + _l8(False) + _f8_val(ws_tol) + _i8(max_iter) + _f8_val(max_err) + _f8_val(crit_tol) + _l8(False) + _i8(5) + _l8(True) + _l8(False))
    r.append("Section - Expansion and Contraction Coefficients")
    for k in range(0, len(ec_runs), 3):
        r.append("".join(_f8_val(c) + _f8_val(e) + _i8(idx) for c, e, idx in ec_runs[k : k + 3]))
    r.append("Section - Job Control")
    r.append(_i8(fric_meth) + _i8(1) + _i8(1) + _l8(False) + _l8(False) + _i8(1))
    # HEC-RAS 7.0.2 GUI always writes Unit 15 (.rNN) values in US customary units
    # (ft, cfs, short tons/day, deg F, lb/ft^3); l_si=True instructs RasQuasiSediment.exe
    # to convert outputs to SI (m, m^3/s, metric tonnes, m^3).
    len_k = 3.280839895 if is_si else 1.0
    q_k = 35.31466672 if is_si else 1.0
    load_k = 1.10231131 if is_si else 1.0
    uw_k = 0.06242796 if is_si else 1.0

    r.append("Section - Flow Data")
    for p_idx, st in enumerate(aligned_steps, start=1):
        r.append(_i8(1) + "        " + f"PF {p_idx}".ljust(16))
        r.append(_f8_val(float(st["q"]) * q_k) + _i8(1))
    r.append("Section - Flow and Seasonal Roughness Flag (plan)")
    r.append(_l8(False) + _l8(False))
    r.append("Section - Junction Information")
    r.append("Section - Reach Boundaries")
    r.append(_l8(True) + _l8(True) + _i8(1) + _i8(n_xs) + "        " + str(xs_list[0]["riv"])[:16].ljust(16) + _l8(False) + _l8(False))
    # Upstream BCs (unused for subcritical)
    for _ in aligned_steps:
        r.append(_i8(0) + _i8(0) + "        ")
    # Downstream BCs: 1 = Known WSE in col 8, 3 = Normal Depth slope in col 16
    for st in aligned_steps:
        if int(st["ds_type"]) == 1:
            r.append(_i8(1) + _f8_val(float(st["ds_val"]) * len_k))
        else:
            r.append(_i8(3) + _i8(0) + _f8_val(float(st["ds_val"])))
    r.append("Section - Encroachment Data")
    r.append("Section - Observed Water Surface Data")
    r.append("Section - Roughness Change Factors")
    r.append("Section - Breach Data")
    r.append("Section - Storage Area Data")
    r.append("Section - Storage Area Connection Data")
    r.append("Section - Pump Station Data")
    r.append("Section - River Reach Data")
    for x in xs_list:
        rch_s = str(x["rch"])[:16].ljust(16)
        rs_s = str(x["rs"])[:8].ljust(8)
        r.append(f"NODE   1{rch_s}{rs_s}{_f8_val(float(x['ll']) * len_k)}{_f8_val(float(x['lc']) * len_k)}{_f8_val(float(x['lr']) * len_k)}{_i8(0)}")
        r.append(_i8(1) + _l8(False))
        se_pts = x["se"]
        r.append(_i8(len(se_pts)))
        flat_se = [tok for st_v, el_v in se_pts for tok in (_f8_val(st_v * len_k), _f8_val(el_v * len_k))]
        for k in range(0, len(flat_se), 10):
            r.append("".join(flat_se[k : k + 10]))
        r.append("Section - XS Manning's/Roughness Data")
        mn_pts = x["mn"]
        r.append(_i8(len(mn_pts)) + _l8(False) + _l8(False) + _i8(0))
        flat_mn = [tok for st_v, n_v in mn_pts for tok in (_f8_val(st_v * len_k), _f8_val(n_v))]
        for k in range(0, len(flat_mn), 10):
            r.append("".join(flat_mn[k : k + 10]))
        bk = x["banks"]
        r.append(" " * 32 + _l8(False) + _l8(False) + _f8_val(bk[0] * len_k) + _f8_val(bk[1] * len_k) + _l8(False) + _l8(False))
        # Blocked obstructions FIRST, then Ineffective flow areas SECOND
        blk_list = x["blocks"]
        r.append(_i8(len(blk_list)) + _i8(0) + _l8(False))
        for sl, sr, el in blk_list:
            r.append(_f8_val(sl * len_k) + _f8_val(sr * len_k) + _f8_val(el * len_k))
        ineff_list = x["ineff"]
        r.append(_i8(len(ineff_list)) + _l8(False))
        for sl, sr, el, perm in ineff_list:
            r.append(_f8_val(sl * len_k) + _f8_val(sr * len_k) + _f8_val(el * len_k) + _l8(perm))

    # Sediment Transport Section (consumed by READ_SED_TRANS)
    sort_iter = _inum(p_kv.get("Sorting and Armoring Iterations"), 10)
    eg_meth = _inum(p_kv.get("Energy Slope Method"), 1)
    vol_meth = _inum(p_kv.get("Volume Change Method"), 1)
    xs_thresh = _fnum(p_kv.get("XS Update Threshold"), 0.02)
    hyd_thresh = _fnum(p_kv.get("Hydraulics Update Threshold"), 0.02)
    n_us_w = _inum(p_kv.get("Number of US Weighted Cross Sections"), 1)
    n_ds_w = _inum(p_kv.get("Number of DS Weighted Cross Sections"), 1)
    w_us = _fnum(p_kv.get("Upstream XS Weight"), 0.25)
    w_main = _fnum(p_kv.get("Main XS Weight"), 0.5)
    w_ds = _fnum(p_kv.get("Downstream XS Weight"), 0.25)
    n_ds_with_us = _inum(p_kv.get("Number of DS XS's Weighted with US Boundary"), 1)
    w_us_bnd = _fnum(p_kv.get("Upstream Boundary Weight"), 1.0)
    w_xs_us_bnd = _fnum(p_kv.get("Weight of XSs Associated with US Boundary"), 0.0)
    n_us_with_ds = _inum(p_kv.get("Number of US XS's Weighted with DS Boundary"), 1)
    w_ds_bnd = _fnum(p_kv.get("Downstream Boundary Weight"), 0.5)
    w_xs_ds_bnd = _fnum(p_kv.get("Weight of XSs Associated with DS Boundary"), 0.5)

    r.append(_i8(sort_iter) + _i8(eg_meth) + _i8(vol_meth) + _f8_val(xs_thresh * len_k) + _f8_val(hyd_thresh * len_k) + _i8(0) + _i8(0))
    r.append(_f8_val(sg_val) + _f8_val(sf_val) + _i8(pass_thr) + _i8(0) + _i8(0))
    r.append(_i8(0) + _f8_val(0.0))
    r.append(_f8_val(uw_sand * uw_k) + _f8_val(uw_silt * uw_k) + _f8_val(uw_clay * uw_k) + _i8(1))
    r.append(_i8(n_us_w) + _i8(n_ds_w) + _f8_val(w_main) + _f8_val(w_us) + _f8_val(w_ds))
    r.append(_i8(n_ds_with_us) + _f8_val(w_us_bnd) + _f8_val(w_xs_us_bnd))
    r.append(_i8(n_us_with_ds) + _f8_val(w_ds_bnd) + _f8_val(w_xs_ds_bnd))
    r.append("Section - Sediment Output")
    r.append("Section - Grain Classes")
    r.append("Section - Lateral Structures")
    r.append(_i8(0))
    r.append("Section - Sediment Boundary Conditions")
    r.append(_i8(len(sed_bcs)))
    for bc in sed_bcs:
        code = str(bc["code"])
        r.append(_i8(int(bc["node_idx"])) + code)
        if code == "TS":
            ts_lds = [float(v) * load_k for v in bc.get("ts_loads", [])]
            if not ts_lds:
                ts_lds = [0.0] * len(aligned_steps)
            for k in range(0, len(ts_lds), 10):
                r.append("".join(_f8_val(v) for v in ts_lds[k : k + 10]))
        if code == "RC":
            pts = bc["rc_pts"]
            r.append(_i8(len(pts)) + _i8(int(bc["rc_mode"])))
            for fl_v, ld_v, gc in pts:
                r.append(_f8_val(fl_v * q_k) + _f8_val(ld_v * load_k) + "".join(_f8_val(g) for g in gc))
        elif code == "TS":
            pts = bc["rc_pts"]
            r.append(_i8(len(pts)) + _i8(int(bc["rc_mode"])))
            for _fl_v, ld_v, gc in pts:
                r.append(_f8_val(ld_v * load_k) + "".join(_f8_val(g) for g in gc))

    # Durations, Computational Increments, Temperatures (10F8 per line; min 2 values when n_prof == 1)
    durs_out = [float(st["dur"]) for st in aligned_steps]
    cis_out = [float(st["ci"]) for st in aligned_steps]
    tmps_out = [float(st["temp"]) * 1.8 + 32.0 if is_si else float(st["temp"]) for st in aligned_steps]
    if len(durs_out) == 1:
        durs_out = [durs_out[0], durs_out[0]]
        cis_out = [cis_out[0], cis_out[0]]
        tmps_out = [tmps_out[0], tmps_out[0]]
    for arr_vals in (durs_out, cis_out, tmps_out):
        for k in range(0, len(arr_vals), 10):
            r.append("".join(_f8_val(v) for v in arr_vals[k : k + 10]))
    r.append(_i8(0))

    r_path.write_bytes(("\r\n".join(r) + "\r\n").encode("ascii", errors="replace"))
    return n_xs


def _parse_kv_file(path: Path) -> dict[str, str]:
    kv: dict[str, str] = {}
    for ln in path.read_text(encoding="latin-1", errors="replace").splitlines():
        if "=" in ln and not ln.startswith("END "):
            k, v = ln.split("=", 1)
            k = k.strip()
            if k not in kv:
                kv[k] = v.strip()
    return kv


def _parse_ras_dt(date_str: str, time_str: str) -> datetime:
    t = time_str.strip()
    if ":" in t:
        parts = t.split(":")
        if len(parts) not in (2, 3):
            raise ValueError(f"Invalid HEC-RAS time {t!r}")
        hh, mm, ss = map(int, parts if len(parts) == 3 else [*parts, "0"])
    else:
        t = t.zfill(4)
        if len(t) not in (4, 6):
            raise ValueError(f"Invalid HEC-RAS time {t!r}")
        hh, mm, ss = int(t[:2]), int(t[2:4]), int(t[4:] or "0")
    day = datetime.strptime(date_str.strip().upper(), "%d%b%Y")
    if hh == 24 and mm == ss == 0:
        return day + timedelta(days=1)
    return day.replace(hour=hh, minute=mm, second=ss)


def _fmt_ras_dt_pair(dt0: datetime, dt1: datetime) -> tuple[str, str, str, str, str]:
    """Return (time_window, sim_start, sim_end, b_start, b_end)."""
    def _cap(dt: datetime) -> str:
        mon = dt.strftime("%b").capitalize()
        return f"{dt.day:02d}{mon}{dt.year:04d} {dt.hour:02d}:{dt.minute:02d}:00"

    def _up(dt: datetime) -> str:
        return f"{dt.day:02d}{dt.strftime('%b').upper()}{dt.year:04d} {dt.hour:02d}:{dt.minute:02d}:00"

    def _b(dt: datetime) -> str:
        return f"{dt.day:02d}{dt.strftime('%b').upper()}{dt.year:04d} {dt.hour:02d}{dt.minute:02d}"

    return (
        f"{_up(dt0)} to {_up(dt1)}",
        _cap(dt0),
        _cap(dt1),
        _b(dt0),
        _b(dt1),
    )


def _format_tw_from_plan(sim_date: str, shorten_hours: float | None = None) -> tuple[str, str, str, str, str] | None:
    parts = [p.strip() for p in sim_date.split(",")]
    if len(parts) == 4 and parts[0] and parts[2]:
        try:
            dt0 = _parse_ras_dt(parts[0], parts[1])
            dt1 = _parse_ras_dt(parts[2], parts[3])
            if shorten_hours is not None and shorten_hours > 0:
                candidate = dt0 + timedelta(hours=float(shorten_hours))
                if candidate < dt1:
                    dt1 = candidate
            return _fmt_ras_dt_pair(dt0, dt1)
        except (ValueError, OverflowError):
            pass
    return None


def _inspect_geometry_text(g_path: Path) -> tuple[list[str], bool, bool]:
    """Return (2d_area_names, has_1d_xs, has_pipes) from geometry text."""
    lines = g_path.read_text(encoding="latin-1", errors="replace").splitlines()
    areas: list[str] = []
    cur: str | None = None
    is_2d = False
    has_1d = False
    has_pipes = False
    for ln in lines:
        if ln.startswith("Type RM Length L Ch R ="):
            try:
                ntyp = int(ln.split("=", 1)[1].split(",")[0].strip())
                if ntyp == 1:
                    has_1d = True
            except Exception:
                has_1d = True
        elif ln.startswith("Pipe Network="):
            has_pipes = True
        elif ln.startswith("Storage Area="):
            if cur and is_2d:
                areas.append(cur)
            cur = ln.split("=", 1)[1].split(",")[0].strip()
            is_2d = False
        elif ln.startswith("Storage Area Is2D="):
            is_2d = ln.split("=", 1)[1].strip() in ("-1", "1", "True")
    if cur and is_2d:
        areas.append(cur)
    return areas, has_1d, has_pipes


def _list_pipe_networks_hdf(hdf_path: Path) -> list[str]:
    fid = h5.H5Fopen(str(hdf_path).encode("ascii"), 0, hdf5_ras.H5P_DEFAULT)
    names: list[str] = []
    try:
        if not h5_exists(fid, "/Geometry/Pipe Networks"):
            return names
        gid = h5.H5Gopen2(fid, b"/Geometry/Pipe Networks", 0)
        try:
            # Check attribute or iterate child groups via H5Literate / H5Gget_info
            # Simply probe known pipe network attributes or list members using ctypes H5Gget_num_objs
            n = ctypes.c_uint64(0)
            h5.H5Gget_num_objs.argtypes = [ctypes.c_int64, ctypes.POINTER(ctypes.c_uint64)]
            h5.H5Gget_num_objs.restype = ctypes.c_int
            h5.H5Gget_objname_by_idx.argtypes = [ctypes.c_int64, ctypes.c_uint64, ctypes.c_char_p, ctypes.c_size_t]
            h5.H5Gget_objname_by_idx.restype = ctypes.c_ssize_t
            h5.H5Gget_objtype_by_idx.argtypes = [ctypes.c_int64, ctypes.c_uint64]
            h5.H5Gget_objtype_by_idx.restype = ctypes.c_int
            if h5.H5Gget_num_objs(gid, ctypes.byref(n)) >= 0:
                for i in range(n.value):
                    if h5.H5Gget_objtype_by_idx(gid, i) == 0:  # H5G_GROUP
                        buf = ctypes.create_string_buffer(256)
                        sz = h5.H5Gget_objname_by_idx(gid, i, buf, 256)
                        if sz > 0:
                            names.append(buf.raw[:sz].split(b"\x00", 1)[0].decode("ascii", errors="replace"))
        finally:
            h5.H5Gclose(gid)
    finally:
        h5.H5Fclose(fid)
    return names


def _build_tw_2d_chain_0based(
    hdf_path: Path,
    area_name: str,
    centerline: list[tuple[float, float]],
    hint_pts: list[tuple[int, float]],
    min_sta: float | None = None,
    max_sta: float | None = None,
) -> list[tuple[int, float]]:
    """Build 0-based perimeter FacePoint -> station chain for lateral structures tied to a 2D area."""
    fpts = hdf5_ras.read_numeric_dataset(hdf_path, f"Geometry/2D Flow Areas/{area_name}/FacePoints Coordinate")
    is_p = hdf5_ras.read_numeric_dataset(hdf_path, f"Geometry/2D Flow Areas/{area_name}/FacePoints Is Perimeter")
    f_fpts = hdf5_ras.read_numeric_dataset(hdf_path, f"Geometry/2D Flow Areas/{area_name}/Faces FacePoint Indexes")
    f_cells = hdf5_ras.read_numeric_dataset(hdf_path, f"Geometry/2D Flow Areas/{area_name}/Faces Cell Indexes")
    c_finfo = hdf5_ras.read_numeric_dataset(hdf_path, f"Geometry/2D Flow Areas/{area_name}/Cells Face and Orientation Info")

    fp_cells: dict[int, set[int]] = {}
    perim_adj: dict[int, list[int]] = {}
    for fi, (a, b) in enumerate(f_fpts):
        a, b = int(a), int(b)
        real_c = [int(c) for c in f_cells[fi] if c >= 0 and c_finfo[c][1] > 1]
        for c in real_c:
            fp_cells.setdefault(a, set()).add(c)
            fp_cells.setdefault(b, set()).add(c)
        if is_p[a] != 0 and is_p[b] != 0 and len(real_c) >= 1:
            perim_adj.setdefault(a, []).append(b)
            perim_adj.setdefault(b, []).append(a)

    if not centerline:
        return [(p - 1 if p > 0 else p, s) for p, s in hint_pts]

    cl_cum = [0.0]
    for (x0, y0), (x1, y1) in zip(centerline, centerline[1:]):
        cl_cum.append(cl_cum[-1] + math.hypot(x1 - x0, y1 - y0))

    def project_station(px: float, py: float) -> float:
        best_d2 = 1e30
        best_s = 0.0
        for idx in range(len(centerline) - 1):
            x0, y0 = centerline[idx]
            x1, y1 = centerline[idx + 1]
            dx, dy = x1 - x0, y1 - y0
            L2 = dx * dx + dy * dy
            t = 0.0 if L2 == 0 else ((px - x0) * dx + (py - y0) * dy) / L2
            tc = max(0.0, min(1.0, t))
            qx, qy = x0 + tc * dx, y0 + tc * dy
            d2 = (px - qx) ** 2 + (py - qy) ** 2
            if d2 < best_d2:
                best_d2 = d2
                best_s = cl_cum[idx] + t * math.sqrt(L2)
        return best_s

    def dist_to_cl(px: float, py: float) -> float:
        best = 1e30
        for (x0, y0), (x1, y1) in zip(centerline, centerline[1:]):
            dx, dy = x1 - x0, y1 - y0
            L2 = dx * dx + dy * dy
            t = 0.0 if L2 == 0 else max(0.0, min(1.0, ((px - x0) * dx + (py - y0) * dy) / L2))
            best = min(best, math.hypot(px - (x0 + t * dx), py - (y0 + t * dy)))
        return best

    perim_fps = [i for i, v in enumerate(is_p) if v != 0 and i in perim_adj]
    if not perim_fps:
        return hint_pts
    start_fp = min(perim_fps, key=lambda i: math.hypot(float(fpts[i][0]) - centerline[0][0], float(fpts[i][1]) - centerline[0][1]))
    end_fp = min(perim_fps, key=lambda i: math.hypot(float(fpts[i][0]) - centerline[-1][0], float(fpts[i][1]) - centerline[-1][1]))

    pq: list[tuple[float, int]] = [(0.0, start_fp)]
    prev: dict[int, int | None] = {start_fp: None}
    best_cost = {start_fp: 0.0}
    while pq:
        cost, u = heapq.heappop(pq)
        if u == end_fp:
            break
        if cost > best_cost.get(u, 1e30):
            continue
        for v in perim_adj.get(u, []):
            nc = cost + 1.0 + dist_to_cl(float(fpts[v][0]), float(fpts[v][1])) * 0.1
            if nc < best_cost.get(v, 1e30):
                best_cost[v] = nc
                prev[v] = u
                heapq.heappush(pq, (nc, v))

    if end_fp not in prev:
        return hint_pts
    path_fps: list[int] = []
    cur: int | None = end_fp
    while cur is not None:
        path_fps.append(cur)
        cur = prev[cur]
    path_fps.reverse()

    pairs = [(fp, project_station(float(fpts[fp][0]), float(fpts[fp][1]))) for fp in path_fps]
    # Extend perimeter chain outward if endpoints do not cover lateral weir station range
    used = set(path_fps)
    if min_sta is not None and pairs and pairs[0][1] > min_sta:
        cur_fp, cur_sta = pairs[0]
        cands = [
            (v, project_station(float(fpts[v][0]), float(fpts[v][1])))
            for v in perim_adj.get(cur_fp, [])
            if v not in used
        ]
        cands = [c for c in cands if c[1] < cur_sta]
        if cands:
            best_v, best_s = min(cands, key=lambda c: c[1])
            pairs.insert(0, (best_v, best_s))
            used.add(best_v)
    if max_sta is not None and pairs and pairs[-1][1] < max_sta:
        cur_fp, cur_sta = pairs[-1]
        cands = [
            (v, project_station(float(fpts[v][0]), float(fpts[v][1])))
            for v in perim_adj.get(cur_fp, [])
            if v not in used
        ]
        cands = [c for c in cands if c[1] > cur_sta]
        if cands:
            best_v, best_s = max(cands, key=lambda c: c[1])
            pairs.append((best_v, best_s))
            used.add(best_v)
    return pairs


def _f8(val: float) -> str:
    if abs(val) < 1e-12:
        return f"{0:8d}"
    for fmt in (".6f", ".5f", ".4f", ".3f", ".2f", ".1f", ".0f"):
        s = format(val, fmt)
        if "." in s:
            s = s.rstrip("0").rstrip(".") or "0"
        if s.startswith("0."):
            s = s[1:]
        elif s.startswith("-0."):
            s = "-" + s[2:]
        if len(s) <= 8:
            return f"{s:>8s}"
    return f"{val:8.2G}"


def _fmt_id_sta_line(pairs: list[tuple[int, float]]) -> list[str]:
    out: list[str] = []
    cur = ""
    for idx, sta in pairs:
        cur += f"{int(idx):8d}" + _f8(sta)
        if len(cur) == 80:
            out.append(cur)
            cur = ""
    if cur:
        out.append(cur)
    return out


def _fmt_pairs_line(pairs: list[tuple[float, float]]) -> list[str]:
    out: list[str] = []
    cur = ""
    for a, b in pairs:
        cur += _f8(a) + _f8(b)
        if len(cur) == 80:
            out.append(cur)
            cur = ""
    if cur:
        out.append(cur)
    return out


def _culvert_header(st: dict) -> str:
    return _steady_i8(len(st["culvs"])) + _steady_l8(st["flap"] == 2) + _steady_l8(st["flap"] == 1)


def _gate_lines(gates: list[dict]) -> list[str]:
    def fields(*values) -> str:
        return "".join(f"{v:>8}" if isinstance(v, str) else _f8(v) for v in values)

    lines = []
    # Geometry text stores width then height. The .x gate record uses height then width.
    for gate in gates:
        count = gate["openings"]
        overflow = gate["method"] in (2, 3)
        lines.extend([
            f"{gate['name'][:16]:<16}" + fields(gate["height"], gate["width"], gate["invert"], gate["orif_cd"], "F", count, "F"),
            "Section - Hydraulic Gate Computation Data",
            fields(gate["trunnion"], "" if overflow else gate["sluice_cd"], 0, gate["open_exp"], gate["head_exp"],
                   gate["weir_cd"], "", "F", "T" if overflow else "F", "T" if overflow else "F"),
            fields("T" if gate["method"] == 3 else "F", "F", "F", 1, ""),
            "Section - Gate Opening Data", fields(count, gate["width"]),
            "Section - Gate Centerline Data", fields(count),
            *_steady_wrap_floats10(gate["centers"]),
        ])
    return lines


def _inline_node_lines(st: dict, upstream: dict) -> list[str]:
    """Write the structure node, gate groups, and crest in fixed-width .x format."""
    def fields(*values) -> str:
        return "".join(f"{v:>8}" if isinstance(v, str) else _f8(v) for v in values)

    gates = st["gates"]
    distance = st["distance"]
    downstream = upstream["C"] - distance - st["ww"]
    lines = [
        f"NODE   5{st['rch'][:16]:<16}{st['rs'][:8]:<8}{'':24}{0:8d}{'':16}",
        fields("F", st["wc"], st["submergence"], "T" if st["ogee"] else "F",
               st["design_head"], st["spill_height"], "F", "F", "T", "F"),
        fields("T" if gates else "F", len(gates), distance, st["ww"], downstream, "F", 0, "F", "F", "T" if st["culvs"] else "F", "F", "F"),
        "Section - Gate Data",
    ]
    lines.extend(_gate_lines(gates))
    if st["culvs"]:
        lines.extend(["Inline Structure Culverts", _culvert_header(st), *_culvert_lines(st["culvs"])])
    lines.extend([fields(1, "F"), fields(len(st["prof"])), *_fmt_pairs_line(st["prof"])])
    return lines


def _navigation_dam_lines(lines: list[str], start: int, location: tuple[str, ...],
                          node_numbers: dict[tuple[str, ...], int]) -> list[str]:
    """Convert navigation controls to fixed-width boundary records in geometry node order."""
    def record(*fields) -> str:
        return "".join(f"{v:>8}" if isinstance(v, str) else _f8(v) for v in fields)

    attrs = {}
    limits = []
    for index in range(start, len(lines)):
        key, _, value = lines[index].partition("=")
        if key == "Boundary Location":
            break
        if key.startswith("Navigation Dam"):
            attrs[key] = value
        if key == "Navigation Dam SFT" and int(value) > 0:
            # Each column in the flow file starts on a new line. The boundary
            # file stores three (flow, high stage, low stage) triples per line.
            cursor = index + 1
            for _ in range(3):
                column, cursor = _steady_read_f8_floats(lines, cursor, int(value))
                if len(column) != int(value):
                    raise ValueError(f"Incomplete navigation limits at {location}")
                limits.append(column)

    def node_for(key: str) -> int:
        river, reach, station = attrs[key].split(",", 2)
        return node_numbers[river.strip(), reach.strip(), station[:8].strip()]

    river, reach, station = location
    dam = node_numbers[location]
    interval, rapid, first_change, minimum, opening, closing, _mode, maximum = map(float, attrs["Navigation Dam"].split(","))
    monitor = node_for("Navigation Dam Flow Monitor RRR")
    controls = []
    for control in ("Hinge Point", "Min Pool", "Max Pool"):
        fields = attrs.get("Navigation Dam CP " + control, "").split(",")
        if not fields[0].strip():
            continue
        target = node_for("Navigation Dam Hinge Point RRR") if control == "Hinge Point" else dam - 1
        if len(fields) != 15:
            raise ValueError(f"Incomplete navigation targets at {location}")
        controls.append((target, list(map(float, fields))))
    if not controls:
        raise ValueError(f"Missing navigation controls at {location}")
    rows = list(zip(*limits))
    result = [
        f"Navigation Dam Data for: {river:<16.16}{reach:<16.16}{station:<8.8}", record(dam),
        record(len(controls), len(rows), first_change, interval, rapid, "T", "T", minimum, maximum, 1),
        record(monitor), record(opening, closing),
    ]
    for i in range(0, len(rows), 3):
        result.append("".join(record(*row) for row in rows[i:i + 3]))
    for target, values in controls:
        result.extend([record(target), record(*values[:9]), record(*values[9:])])
    return result


def _bank_and_levee_line(section: dict) -> str:
    """Emit the two levee station/elevation pairs and the bank stations in .xNN order."""
    fields = section.get("levees", [])
    pairs = []
    flags = []
    for offset in (0, 3):
        enabled = bool(fields and _inum(fields[offset]))
        flags.append(_steady_l8(enabled))
        if not enabled:
            pairs.append(" " * 16)
            continue
        station = float(fields[offset + 1])
        elevation = fields[offset + 2].strip()
        if elevation:
            crest = float(elevation)
        else:
            stations, levels = zip(*section["sta_elev"])
            if not stations[0] <= station <= stations[-1]:
                raise ValueError(f"Levee outside surveyed section at {section['rs']}")
            crest = float(np.interp(station, stations, levels))
        pairs.append(_f8(station) + _f8(crest))
    left, right = section["bank"]
    return "".join(pairs + flags) + _f8(left) + _f8(right) + "       F       F"


def _unsteady_reaches(lines: list[str], nodes: list[dict], first_node: int):
    """Number reaches in geometry order and attach junctions to their internal ends."""
    reaches = {}
    start = first_node
    for key, group in groupby(nodes, lambda node: (node["river"], node["reach"])):
        if key in reaches:
            raise ValueError(f"Noncontiguous river reach: {key}")
        end = start + sum(1 for _ in group) - 1
        reaches[key] = (start, end)
        start = end + 1
    if not reaches:
        # The 2D workfile format reserves an empty reach.
        reaches[("", "")] = (first_node, first_node - 1)

    numbers = {key: i for i, key in enumerate(reaches, 1)}
    junctions = []
    for line in lines:
        if line.startswith("Junct Name="):
            junctions.append({"up": [], "down": [], "lengths": []})
        elif junctions and line.startswith(("Up River,Reach=", "Dn River,Reach=")):
            key = tuple(part.strip() for part in line.split("=", 1)[1].split(",")[:2])
            if key not in numbers:
                raise ValueError(f"Unknown junction reach: {key}")
            side = "up" if line.startswith("Up ") else "down"
            junctions[-1][side].append(key)
        elif junctions and line.startswith(("Junc L&A=", "Junct L&A=")):
            length = float(line.split("=", 1)[1].split(",")[0])
            junctions[-1]["lengths"].append(length)

    internal_up = {}
    internal_down = {}
    junction_lines = []
    for number, junction in enumerate(junctions, 1):
        up, down = junction["up"], junction["down"]
        branches = max(len(up), len(down))
        if min(len(up), len(down)) != 1 or not 2 <= branches <= 4 or len(junction["lengths"]) != branches:
            raise ValueError(f"Invalid junction connections or lengths at junction {number}")
        junction_lines.append(f"       F{len(up):8d}{len(down):8d}       F     .02       F")
        for members, ends in ((up, internal_down), (down, internal_up)):
            for key in members:
                if key in ends:
                    raise ValueError(f"Reach end belongs to multiple junctions: {key}")
                ends[key] = number
            junction_lines.append("".join(f"{numbers[key]:8d}{0:8d}" for key in members))
        junction_lines.append("".join(_f8(length) * 3 for length in junction["lengths"]))

    reach_lines = []
    inlets, outlets = [], []
    for key, (start, end) in reaches.items():
        us, ds = internal_up.get(key), internal_down.get(key)
        reach_lines.append(
            f"{_steady_l8(us is None)}{_steady_l8(ds is None)}{start:8d}{end:8d}"
            f"        {key[0]:<16.16}       F       F"
        )
        if us is not None:
            reach_lines.append(f"{us:8d}")
        elif nodes:
            inlets.append((*key, nodes[start - first_node]["rs"]))
        if ds is not None:
            reach_lines.append(f"{ds:8d}")
        elif nodes:
            outlets.append((*key, nodes[end - first_node]["rs"]))
    return reaches, len(junctions), junction_lines, reach_lines, inlets, outlets


def _generate_x_and_b_from_text(
    *,
    stem: str,
    pnum: str,
    prj_path: Path,
    plan_path: Path,
    geom_path: Path,
    geom_hdf_path: Path,
    flow_path: Path,
    out_dir: Path,
    b_start: str,
    b_end: str,
    geometry_workfile: Path | None = None,
) -> tuple[Path, Path]:
    """Generate Fortran-ready .xNN and .bNN workfiles from .prj + .pNN + .gMM(.hdf) + .uKK."""
    g_lines = geom_path.read_text(encoding="latin-1", errors="replace").splitlines()
    p_kv = _parse_kv_file(plan_path)
    prj_kv = _parse_kv_file(prj_path)
    u_lines = flow_path.read_text(encoding="latin-1", errors="replace").splitlines()

    plan_title = p_kv.get("Plan Title", stem)
    short_id = p_kv.get("Short Identifier", stem)
    proj_title = prj_kv.get("Proj Title", stem)

    def _parse_pairs_8(lines_arr: list[str], start_idx: int, count: int) -> tuple[list[float], int]:
        vals: list[float] = []
        idx = start_idx
        while len(vals) < count and idx < len(lines_arr):
            ln = lines_arr[idx]
            for pos in range(0, len(ln), 8):
                tok = ln[pos : pos + 8].strip()
                if tok:
                    vals.append(float(tok))
                    if len(vals) == count:
                        break
            idx += 1
        return vals, idx

    # Parse storage / 2D areas
    sas = _storage_areas(g_lines)

    # Parse river/reach nodes in geometry order
    nodes: list[dict] = []
    cur_river = ""
    cur_reach = ""
    i = 0
    while i < len(g_lines):
        ln = g_lines[i]
        if ln.startswith("River Reach="):
            parts = ln.split("=", 1)[1].split(",")
            cur_river = parts[0].strip()
            cur_reach = parts[1].strip() if len(parts) > 1 else ""
        elif ln.startswith("Type RM Length L Ch R ="):
            rhs = ln.split("=", 1)[1].split(",")
            ntype = int(rhs[0].strip())
            rs = rhs[1].strip()
            L = float(rhs[2]) if len(rhs) > 2 and rhs[2].strip() else 0.0
            C = float(rhs[3]) if len(rhs) > 3 and rhs[3].strip() else 0.0
            R = float(rhs[4]) if len(rhs) > 4 and rhs[4].strip() else 0.0
            if ntype == 1:
                xs: dict = {
                    "type": 1,
                    "river": cur_river,
                    "reach": cur_reach,
                    "rs": rs,
                    "L": L,
                    "C": C,
                    "R": R,
                    "sta_elev": [],
                    "mann": [],
                    "bank": (0.0, 0.0),
                    "losses": (0.3, 0.1),
                    "ineffective": [],
                    "htab": None,
                }
                j = i + 1
                while j < len(g_lines):
                    sub = g_lines[j]
                    if sub.startswith(("Type RM Length", "Storage Area=", "River Reach=", "Connection=")):
                        break
                    if sub.startswith("#Sta/Elev="):
                        cnt = int(sub.split("=")[1].strip())
                        vals, j = _parse_pairs_8(g_lines, j + 1, cnt * 2)
                        xs["sta_elev"] = [(vals[k], vals[k + 1]) for k in range(0, len(vals) - 1, 2)]
                        continue
                    if sub.startswith("#Mann="):
                        cnt = int(sub.split("=")[1].split(",")[0].strip())
                        xs["mann"], j = _read_manning_records(g_lines, j + 1, cnt)
                        continue
                    if sub.startswith("Bank Sta="):
                        b = sub.split("=")[1].split(",")
                        xs["bank"] = (_fnum(b[0] if len(b) > 0 else "", 0.0), _fnum(b[1] if len(b) > 1 else "", 0.0))
                    elif sub.startswith("Levee="):
                        xs["levees"] = sub.split("=", 1)[1].split(",")
                    elif sub.startswith("Exp/Cntr="):
                        xs["losses"] = _expansion_contraction(sub)
                    elif sub.startswith("#XS Ineff="):
                        xs["ineffective"], j = _ineffective_areas(g_lines, j, xs["sta_elev"])
                        continue
                    elif sub.startswith("XS HTab Starting El and Incr="):
                        h = sub.split("=")[1].split(",")
                        xs["htab"] = (
                            _fnum(h[0] if len(h) > 0 else "", 0.0),
                            _fnum(h[1] if len(h) > 1 else "", 0.5),
                            _inum(h[2] if len(h) > 2 else "", 20),
                        )
                    j += 1
                xs["mann"] = _edge_roughness(xs["mann"], xs["sta_elev"])
                nodes.append(xs)
                i = j
                continue
            elif ntype in (2, 3, 5):
                parse = _crossing if ntype in (2, 3) else _parse_structure
                i, structure = parse(g_lines, i, ntype, cur_river, cur_reach, rs)
                nodes.append({"type": ntype, "river": cur_river, "reach": cur_reach, "rs": rs, "structure": structure})
                continue
            elif ntype == 6:
                lw: dict = {
                    "type": 6,
                    "river": cur_river,
                    "reach": cur_reach,
                    "rs": rs,
                    "wd": 20.0,
                    "coef": 2.0,
                    "se": [],
                    "hw": [],
                    "tw": [],
                    "cl": [],
                    "end": "",
                }
                j = i + 1
                while j < len(g_lines):
                    sub = g_lines[j]
                    if sub.startswith(("Type RM Length", "Storage Area=", "River Reach=", "Connection=")):
                        break
                    if sub.startswith("Lateral Weir End="):
                        target = [v.strip() for v in sub.split("=", 1)[1].split(",")]
                        lw["end"] = target[3] if len(target) > 3 else ""
                        if not lw["end"] and any(target[:3]):
                            raise ValueError(f"侧向结构 {rs} 连接另一条河道，尚不支持重建该连接的水力边界")
                    elif sub.startswith("Lateral Weir WD="):
                        lw["wd"] = float(sub.split("=")[1].strip())
                    elif sub.startswith("Lateral Weir Coef="):
                        lw["coef"] = float(sub.split("=")[1].strip())
                    elif sub.startswith("Lateral Weir SE="):
                        cnt = int(sub.split("=")[1].strip())
                        vals, j = _parse_pairs_8(g_lines, j + 1, cnt * 2)
                        lw["se"] = [(vals[k], vals[k + 1]) for k in range(0, len(vals) - 1, 2)]
                        continue
                    elif sub.startswith("Lateral Weir Centerline="):
                        cnt = int(sub.split("=")[1].strip())
                        vals = []
                        j += 1
                        while len(vals) < cnt * 2 and j < len(g_lines):
                            for p in range(0, len(g_lines[j]), 16):
                                s = g_lines[j][p : p + 16].strip()
                                if s:
                                    vals.append(float(s))
                            j += 1
                        lw["cl"] = [(vals[k], vals[k + 1]) for k in range(0, len(vals) - 1, 2)]
                        continue
                    elif sub.startswith("Lateral Weir HW RS Station="):
                        p2 = sub.split("=")[1].split(",")
                        if len(p2) >= 2 and p2[0].strip():
                            lw["hw"].append((p2[0].strip(), _fnum(p2[1], 0.0)))
                    elif sub.startswith("Lateral Weir TW RS Station="):
                        p2 = sub.split("=")[1].split(",")
                        if len(p2) >= 2 and p2[0].strip():
                            lw["tw"].append((_inum(p2[0], 0), _fnum(p2[1], 0.0)))
                    j += 1
                _, lw["structure"] = _parse_structure(g_lines, i, ntype, cur_river, cur_reach, rs)
                nodes.append(lw)
                i = j
                continue
        i += 1

    automatic = [xs for xs in nodes if xs["type"] == 1 and (xs["htab"] is None or xs["htab"][2] <= 0)]
    if automatic:
        attrs = {}
        if geom_hdf_path.is_file() and "Geometry/Cross Sections/Attributes" in hdf5_ras.list_hdf_paths(geom_hdf_path):
            for row in hdf5_ras.read_xs_attributes(geom_hdf_path):
                attrs[(row["River"], row["Reach"], row["RS"])] = row
        for xs in automatic:
            key = (xs["river"], xs["reach"], xs["rs"])
            table = xs["htab"]
            if table is None:
                table = (min(z for _, z in xs["sta_elev"]), 1.0, 0)
            xs["htab"] = _resolve_htab(*table, xs["sta_elev"], attrs.get(key, {}))

    n_sa = len(sas)
    sa_idx_map = {str(sa["name"]): idx + 1 for idx, sa in enumerate(sas)}
    sa_2d_names = {str(sa["name"]) for sa in sas if sa["is_2d"]}
    rs_to_gnode: dict[tuple[str, str, str], int] = {}
    for idx_n, nd in enumerate(nodes):
        if nd["type"] == 1:
            rs_to_gnode[nd["river"], nd["reach"], nd["rs"].strip()] = n_sa + idx_n + 1

    for nd in nodes:
        if nd["type"] == 6:
            nd["hw_pairs"] = []
            for station, distance in nd["hw"]:
                key = (nd["river"], nd["reach"], station)
                if key not in rs_to_gnode:
                    raise ValueError(f"侧向结构 {nd['rs']} 找不到上游断面 {station}")
                nd["hw_pairs"].append((rs_to_gnode[key], distance))
            nd["tw_sa_idx"] = sa_idx_map.get(nd["end"], 0)
            if nd["end"] in sa_2d_names and geom_hdf_path.exists():
                min_se = nd["se"][0][0] if nd["se"] else None
                max_se = nd["se"][-1][0] if nd["se"] else None
                nd["tw_pairs"] = _build_tw_2d_chain_0based(geom_hdf_path, nd["end"], nd["cl"], nd["tw"], min_sta=min_se, max_sta=max_se)
            elif nd["tw_sa_idx"] > 0:
                nd["tw_pairs"] = []
            else:
                nd["tw_pairs"] = list(nd["tw"])
            if nd["tw_pairs"] and nd["se"]:
                if nd["tw_pairs"][0][1] > nd["se"][0][0]:
                    nd["tw_pairs"][0] = (nd["tw_pairs"][0][0], nd["se"][0][0] - 10.0)
                if nd["tw_pairs"][-1][1] < nd["se"][-1][0]:
                    nd["tw_pairs"][-1] = (nd["tw_pairs"][-1][0], nd["se"][-1][0] + 10.0)

    total_mann = sum(len(n["mann"]) for n in nodes if n["type"] == 1)
    total_se = sum(len(n["sta_elev"]) for n in nodes if n["type"] == 1)
    n_lw = sum(1 for n in nodes if n["type"] == 6)
    node_numbers = {(nd["river"], nd["reach"], nd["rs"]): n_sa + i + 1 for i, nd in enumerate(nodes)}
    n_culv_groups = sum(len(nd["structure"]["culvs"]) for nd in nodes if "structure" in nd)
    n_culv_sites = sum(bool(nd["structure"]["culvs"]) for nd in nodes if "structure" in nd)
    n_bridges = sum(nd["type"] == 3 for nd in nodes)
    n_crossings = sum(nd["type"] in (2, 3) for nd in nodes)
    n_inline = sum(nd["type"] == 5 for nd in nodes)
    for idx, nd in enumerate(nodes):
        if nd["type"] in (2, 3):
            if idx == 0 or idx+1 == len(nodes) or any(
                neighbor["type"] != 1 or neighbor["river"] != nd["river"] or neighbor["reach"] != nd["reach"]
                for neighbor in (nodes[idx-1], nodes[idx+1])
            ):
                raise ValueError(f"桥涵 {nd['rs']} 缺少相邻的上下游断面")
            nd["records"], extra_n, extra_z = _crossing_lines(nd["structure"], nodes[idx-1], nodes[idx+1])
            total_mann += extra_n
            total_se += extra_z
        if nd["type"] == 5:
            if not idx or nodes[idx - 1]["type"] != 1:
                raise ValueError(f"Missing upstream cross section at {nd['rs']}")
            total_se += len(nd["structure"]["prof"])
            total_mann += len(nodes[idx - 1]["mann"])
    n_nodes = len(nodes)
    first_reach_node = n_sa + 1
    last_reach_node = n_sa + n_nodes
    # Geometry stores expansion first. The UNET workfile expects contraction first.
    loss_rows = []
    last_losses = None
    for node_number, node in enumerate(nodes, first_reach_node):
        if node["type"] == 1 and node["losses"] != last_losses:
            last_losses = node["losses"]
            expansion, contraction = last_losses
            loss_rows.append(f"{_f8(contraction)}{_f8(expansion)}{node_number:8d}")
    if not loss_rows:
        loss_rows.append(f"{0:8d}{0:8d}{first_reach_node:8d}")
    n_losses = len(loss_rows)
    n_total_nodes = last_reach_node + 2 * n_inline + 4 * n_culv_sites + 8 * n_bridges + n_lw
    reaches, n_junc, junction_lines, reach_lines, inlets, outlets = _unsteady_reaches(
        g_lines, nodes, first_reach_node
    )
    n_reach = len(reaches)

    x_lines: list[str] = [
        "HEC-RAS 6.3.0",
        "Section - Arrays Sizes",
        f"{short_id:<64s}"[:64],
        f"{n_reach:8d}{n_losses:8d}{n_junc:8d}{total_mann:8d}{total_se:8d}{'F':>8s}",
        f"{last_reach_node:8d}{n_total_nodes:8d}{2 * n_bridges:8d}{n_culv_sites + n_bridges:8d}{n_bridges:8d}{n_culv_groups:8d}{n_lw + n_inline + n_crossings:8d}{0:8d}",
        f"{0:8d}{n_inline:8d}{0:8d}{'F':>8s}{'T':>8s}{n_lw:8d}{0:8d}{0:8d}{n_sa:8d}{0:8d}{0:8d}{0:8d}",
        f"{0:8d}{0:8d}{'F':>8s}{'F':>8s}{0:8d}{0:8d}{0:8d}{'F':>8s}{0:8d}{0:8d}{'F':>8s}",
        f"{0:8d}",
        f"{n_reach:8d}{n_losses:8d}{n_junc:8d}{'F':>8s}{'T':>8s}{'F':>8s}{0:8d}{last_reach_node:8d}{30:8d}{'F':>8s}{'F':>8s}{'F':>8s}{0:8d}",
        f"{0:8d}{'     .01':>8s}{'F':>8s}{'     .01':>8s}{20:8d}{'      .3':>8s}{'     .01':>8s}{'T':>8s}{5:8d}{'T':>8s}{'F':>8s}",
        "Section - Expansion and Contraction Coefficients",
        *("".join(loss_rows[k:k+3]) for k in range(0, n_losses, 3)),
        "Section - Job Control",
        f"{1:8d}{1:8d}{1:8d}{'F':>8s}{'F':>8s}{1:8d}",
        "Section - Junction Information",
        *junction_lines,
        "Section - Reach Boundaries",
        *reach_lines,
        "Section - Encroachment Data",
        "Section - Observed Water Surface Data",
        "Section - Roughness Change Factors",
        "Section - Breach Data",
        "Section - Storage Area Data",
    ]
    for sa in sas:
        x_lines.append(f"SA     8                                                        {str(sa['name']):<16s}")
        x_lines.append(f"{_f8(sa['area'])}{_f8(sa['minimum'])}{len(sa['curve']):8d}{0:8d}{_steady_l8(sa['is_2d'])}")
        if sa["curve"]:
            x_lines.extend(_fmt_pairs_line(sa["curve"]))
    x_lines.extend([
        "Section - Storage Area Connection Data",
        "Section - Pump Station Data",
        "Section - River Reach Data",
    ])

    for node_index, n in enumerate(nodes):
        reach_name = n["reach"]
        if n["type"] == 1:
            rs_s = n["rs"].ljust(8)[:8]
            x_lines.append(f"NODE   1{reach_name:<16s}{rs_s}{_f8(n['L'])}{_f8(n['C'])}{_f8(n['R'])}{0:8d}")
            x_lines.append(f"{1:8d}{'F':>8s}")
            x_lines.append(f"{len(n['sta_elev']):8d}")
            x_lines.extend(_fmt_pairs_line(n["sta_elev"]))
        elif n["type"] in (2, 3):
            x_lines.extend(n["records"])
        elif n["type"] == 5:
            upstream = nodes[node_index - 1]
            x_lines.extend(_inline_node_lines(n["structure"], upstream))
        if n["type"] in (1, 5):
            # The crest carries its upstream section's roughness and hydraulic table.
            section = nodes[node_index - 1] if n["type"] == 5 else n
            x_lines.append("Section - XS Manning's/Roughness Data")
            x_lines.append(f"{len(section['mann']):8d}{'F':>8s}{'F':>8s}{0:8d}")
            x_lines.extend(_fmt_pairs_line([(s, mn) for s, mn, _ in section["mann"]]))
            x_lines.append(_bank_and_levee_line(section))
            x_lines.append(f"{0:8d}{0:8d}{'F':>8s}")
            blocks = n.get("ineffective", [])
            x_lines.append(f"{len(blocks):8d}{'F':>8s}")
            for left, right, elevation, permanent in blocks:
                x_lines.append(_f8(left) + _f8(right) + _f8(elevation) + _steady_l8(permanent))
            x_lines.append(f"{_f8(section['htab'][0])}{_f8(section['htab'][1])}{section['htab'][2]:8d}")
        elif n["type"] == 6:
            rs_s = n["rs"].ljust(8)[:8]
            x_lines.append(f"NODE   6{reach_name:<16s}{rs_s}{'':32s}{0:8d}{'':16s}")
            x_lines.append(f"{'F':>8s}{_f8(n['coef'])}{'     .98':>8s}{'F':>8s}{'':16s}{'F':>8s}{'F':>8s}{'T':>8s}{'F':>8s}")
            st = n["structure"]
            x_lines.append(
                f"{_f8(n['coef'])}{len(n['se']):8d}{'T':>8s}{4:8d}{_f8(st['lw_dist'])}"
                f"{_steady_l8(bool(st['gates']))}{len(st['gates']):8d}{'F':>8s}"
                f"{'     .02':>8s}{_steady_l8(bool(st['culvs']))}{'F':>8s}{'F':>8s}{'F':>8s}{'':16s}{_f8(n['wd'])}{'':8s}{'F':>8s}{'F':>8s}{0:8d}"
            )
            hw_n = len(n["hw_pairs"])
            tw_n = len(n["tw_pairs"])
            x_lines.append(f"{'T':>8s}{n['tw_sa_idx']:8d}{'F':>8s}{0:8d}{'F':>8s}{'F':>8s}{'F':>8s}{0:8d}{0:8d}{'T':>8s}{hw_n:8d}{tw_n:8d}{'T':>8s}")
            if hw_n > 0:
                x_lines.extend(_fmt_id_sta_line([(int(nid), st) for nid, st in n["hw_pairs"]]))
            if tw_n > 0:
                x_lines.extend(_fmt_id_sta_line([(int(fp), st) for fp, st in n["tw_pairs"]]))
            x_lines.extend(_fmt_pairs_line(n["se"]))
            x_lines.append(" 3.4E+38")
            x_lines.append("Section - Gate Data")
            x_lines.extend(_gate_lines(st["gates"]))
            if st["culvs"]:
                x_lines.extend([_culvert_header(st), *_culvert_lines(st["culvs"])])

    x_out = out_dir / f"{stem}.x{pnum}"
    if geometry_workfile is not None:
        x_lines = geometry_workfile.read_text(encoding="latin-1").splitlines()
    x_out.write_bytes(("\r\n".join(x_lines) + "\r\n").encode("latin-1"))
    # A 2D connection occupies a geometry node but has no river or station.
    connection_nodes = {}
    for number, row in enumerate((row for row in x_lines if row.startswith(("SA ", "Conn ", "NODE "))), 1):
        if row.startswith("Conn "):
            connection_nodes[row[64:].strip()] = number

    # Parse Flow Hydrograph, Normal Depth, SA Initial Elevations, and Gate Openings from .uKK
    def hydrograph(index: int, hours: float) -> list[tuple[float, float]]:
        count = int(u_lines[index].split("=", 1)[1])
        values, end = _parse_pairs_8(u_lines, index + 1, count)
        if count < 1 or len(values) != count or hours <= 0 or not all(map(math.isfinite, values)):
            raise ValueError(f"Invalid {u_lines[index]} at {cur_bc_loc}")
        fixed = False
        shift = None
        multiplier = 1.0
        is_flow = u_lines[index].startswith(("Flow Hydrograph=", "Lateral Inflow Hydrograph="))
        for setting in u_lines[end:]:
            if setting.startswith(("Boundary Location=", "Gate Name=")):
                break
            if is_flow and setting.startswith(("Flow Hydrograph QMult=", "Lateral Inflow Hydrograph QMult=")):
                multiplier = _flow_multiplier(setting)
            if setting.startswith("Use Fixed Start Time="):
                fixed = setting.split("=", 1)[1].strip().lower() in ("true", "-1", "1")
            if setting.startswith("Fixed Start Date/Time=") and fixed:
                date, time = setting.split("=", 1)[1].split(",", 1)
                shift = (_parse_ras_dt(date, time) - _parse_ras_dt(*b_start.split())).total_seconds() / 3600.0
        if fixed and shift is None:
            raise ValueError(f"Missing fixed start time at {cur_bc_loc}")
        shift = shift or 0.0
        return [(shift + i * hours, value * multiplier) for i, value in enumerate(values)]

    def value_at_start(series: list[tuple[float, float]]) -> float:
        times, values = zip(*series)
        return float(np.interp(0.0, times, values))

    upstream_flows = {}
    initial_flows = {}
    downstream = {}
    rating_count = 0
    interval_hours = 1.0
    lateral_inflows: list[tuple[int, list[tuple[float, float]]]] = []
    navigation_dams: list[list[str]] = []
    gate_blocks: list[dict] = []
    sa_init_by_name: dict[str, float] = {}
    sa_init_order: list[float] = []
    cur_bc_loc: list[str] = ["", "", ""]
    connection = ""
    cur_gate: dict | None = None
    in_go = False
    go_n = 0
    for line_index, ln in enumerate(u_lines):
        if ln.startswith("Initial Flow Loc=") and nodes:
            loc = [v.strip() for v in ln.split("=", 1)[1].split(",")]
            if len(loc) >= 4 and loc[3] and tuple(loc[:3]) in node_numbers:
                initial_flows[node_numbers[tuple(loc[:3])]] = float(loc[3])
        if ln.startswith("Interval="):
            interval_hours = _interval_days(ln.split("=", 1)[1]) * 24
        key = tuple(cur_bc_loc)
        if key in outlets and ln.startswith(("Rating Curve=", "Stage Hydrograph=", "Friction Slope=")):
            if key in downstream:
                raise ValueError(f"Duplicate downstream boundary at {key}")
            if ln.startswith("Rating Curve="):
                count = int(ln.split("=", 1)[1])
                vals, _ = _parse_pairs_8(u_lines, line_index + 1, 2 * count)
                if count < 2 or len(vals) != 2 * count or not all(map(math.isfinite, vals)):
                    raise ValueError(f"Invalid rating curve at {key}")
                rating = list(zip(vals[::2], vals[1::2]))
                rating_count += 1
                ds_initial = [f"{4:8d}", f"{len(rating):8d}", *_steady_wrap_floats10([q for z, q in rating]),
                              *_steady_wrap_floats10([z for z, q in rating])]
                ds_data = ["       F       F       F       F       T", "Downstream Rating Curve",
                           f"{len(rating):8d}", *_fmt_pairs_line(rating)]
            elif ln.startswith("Stage Hydrograph="):
                stages = hydrograph(line_index, interval_hours)
                ds_initial = [f"{1:8d}{0:8d}{_f8(value_at_start(stages))}"]
                ds_data = ["       F       T       F       F       F", "Downstream Stage Hydrograph",
                           f"{len(stages):8d}", *_fmt_pairs_line(stages)]
            else:
                slope = ln.split("=", 1)[1].split(",")[0].strip()
                if not slope:
                    continue
                normal_slope = slope.rjust(8) if len(slope) <= 8 else _f8(float(slope))
                ds_initial = [f"{3:8d}{0:8d}{normal_slope}"]
                ds_data = ["       F       F       F       T       F", "Downstream Normal Depth", normal_slope]
            downstream[key] = (ds_initial, ds_data)
            continue
        if ln.startswith("Initial Storage Elev="):
            parts = ln.split("=", 1)[1].split(",")
            if len(parts) >= 2 and parts[1].strip():
                sa_nm = parts[0].strip()
                sa_el = _fnum(parts[1], 0.0)
                if sa_nm:
                    sa_init_by_name[sa_nm] = sa_el
                    sa_init_by_name[sa_nm.lower()] = sa_el
                sa_init_order.append(sa_el)
            continue
        if ln.startswith("Boundary Location="):
            in_go = False
            parts = ln.split("=", 1)[1].split(",")
            cur_bc_loc = [parts[i].strip() if i < len(parts) else "" for i in range(3)]
            connection = parts[4].strip() if len(parts) > 4 else ""
            cur_gate = None
            interval_hours = 1.0
            continue
        if ln.startswith("Lateral Inflow Hydrograph="):
            node = node_numbers[tuple(cur_bc_loc)]
            lateral_inflows.append((node, hydrograph(line_index, interval_hours)))
            continue
        if ln.startswith("Navigation Dam="):
            navigation_dams.append(_navigation_dam_lines(u_lines, line_index, tuple(cur_bc_loc), node_numbers))
            continue
        if in_go and cur_gate is not None:
            if "=" in ln or ln.startswith(("Boundary ", "Rule ", "Stage ", "Flow ", "Normal ", "Gate ")):
                in_go = False
            else:
                for pos in range(0, len(ln), 8):
                    tok = ln[pos : pos + 8].strip()
                    if tok:
                        opening = float(tok)
                        if not math.isfinite(opening) or abs(opening) >= 1e30:
                            raise ValueError(f"闸门 {cur_gate['name']} 的开度过程存在缺测值")
                        cur_gate["vals"].append(opening)
                if len(cur_gate["vals"]) >= go_n:
                    cur_gate["vals"] = cur_gate["vals"][:go_n]
                    in_go = False
                continue
        if ln.startswith("Gate Name="):
            cur_gate = {
                "river": connection or cur_bc_loc[0],
                "reach": cur_bc_loc[1],
                "rs": cur_bc_loc[2],
                "name": ln.split("=", 1)[1].strip(),
                "vals": [],
            }
            gate_blocks.append(cur_gate)
            continue
        if ln.startswith("Gate Use DSS=") and cur_gate is not None and ln.split("=", 1)[1].strip().lower() in ("true", "1"):
            raise ValueError(f"闸门 {cur_gate['name']} 需要从 DSS 载入开度过程，请提供配套的边界工作文件")
        if ln.startswith("Gate Use Fixed Start Time=") and cur_gate is not None:
            cur_gate["fixed"] = ln.split("=", 1)[1].strip().lower() in ("true", "1")
        if ln.startswith("Gate Fixed Start Date/Time=") and cur_gate is not None and cur_gate.get("fixed"):
            date, clock = ln.split("=", 1)[1].split(",")
            fixed = _parse_ras_dt(date.strip(), clock.strip())
            cur_gate["offset"] = (fixed - _parse_ras_dt(*b_start.split())).total_seconds() / 3600
        if ln.startswith("Gate Time Interval=") and cur_gate is not None:
            cur_gate["hours"] = _interval_days(ln.split("=", 1)[1]) * 24
        if ln.startswith("Gate Openings=") and cur_gate is not None:
            go_n = _inum(ln.split("=", 1)[1].strip().split()[0], 0)
            cur_gate["count"] = go_n
            in_go = go_n > 0
            continue
        if ln.startswith("Flow Hydrograph=") and key in inlets:
            if key in upstream_flows:
                raise ValueError(f"Duplicate upstream hydrograph at {cur_bc_loc}")
            upstream_flows[key] = hydrograph(line_index, interval_hours)

    # Boundary records follow reach order, which can differ from the order in the flow file.
    for key in inlets:
        if key not in upstream_flows:
            raise ValueError(f"Missing upstream flow hydrograph for 1D routing at {key}")
        initial_flows.setdefault(node_numbers[key], value_at_start(upstream_flows[key]))
    for key in outlets:
        if key not in downstream:
            raise ValueError(f"Missing downstream stage, rating curve or normal-depth slope at {key}")
    inlet_series = [upstream_flows[key] for key in inlets]
    outlet_series = [downstream[key] for key in outlets]
    if not nodes:
        # The 2D boundary series are read from the Event Conditions datasets.
        # The legacy workfile still requires the placeholder reach fields.
        first_reach_node = n_sa + len(connection_nodes) + 1
        initial_flows[first_reach_node] = 3.1e38
        inlet_series = [[(0.0, 0.0), (1.0, 0.0)]]
        outlet_series = [(["       3       0    .001"],
                          ["       F       F       F       T       F", "Downstream Normal Depth", "    .001"])]

    sa_init_lines: list[str] = []
    for idx_sa, sa in enumerate(sas):
        sa_name = str(sa["name"]).strip()
        if sa_name in sa_init_by_name:
            v_init = sa_init_by_name[sa_name]
        elif sa_name.lower() in sa_init_by_name:
            v_init = sa_init_by_name[sa_name.lower()]
        elif not sa_init_by_name and idx_sa < len(sa_init_order):
            v_init = sa_init_order[idx_sa]
        else:
            # Dry 2D areas use the native missing-stage marker. Zero is a
            # real stage and would flood cells with a negative elevation.
            v_init = 3.1e38 if sa["is_2d"] else 0.0
        sa_init_lines.append(f"{v_init:8.2f}" if -1e3 < v_init < 1e4 else _f8(v_init))

    dss_out = str((out_dir / f"{stem}.dss").resolve())
    write_dss = p_kv.get("Write DSS File", "0").strip() in ("-1", "1", "T", "True")
    profile = [(q, node) for node, q in sorted(initial_flows.items())]
    flow_header = f"{1:8d}{n_reach:8d}{rating_count:8d}{0:8d}"
    warmup_steps = _inum(p_kv.get("UNET MaxInSteps"), 20) if nodes else 0
    reduce_inertia = p_kv.get("UNET Froude Reduction", "").strip().lower() in ("true", "t", "-1", "1")
    mapping_interval = p_kv.get("Mapping Interval") or p_kv.get("Output Interval") or "1HOUR"
    if len(mapping_interval) > 8:
        raise ValueError(f"Mapping interval exceeds the workfile field width: {mapping_interval}")
    b_lines: list[str] = [
        "HEC-RAS 6.3.0",
        flow_header,
        f"{0:8d}{0:8d}",
        f"{'F':>8s}{'F':>8s}",
        f"{1:8d}",
        "Initial Conditions Flow Information",
        f"{len(profile):8d}        Initial Profile",
        *_fmt_pairs_line(profile),
        "Flow and Seasonal Roughness Flag (plan)",
        f"{'F':>8s}{'F':>8s}",
        *([f"{2:8d}{0:8d}{0:8d}"] * len(inlet_series)),
        *(line for initial, _ in outlet_series for line in initial),
        *sa_init_lines,
        flow_header,
        f"{0:8d}{0:8d}",
        f"{'F':>8s}",
        "Project Title, Plan Title and Plan ShortID",
        proj_title,
        plan_title,
        f"{short_id:<64s}"[:64],
        "Job Control Information",
        f"  Computation Interval  = {p_kv.get('Computation Interval', '10SEC')}",
        f"  Warmup Interval       = {_f8(_fnum(p_kv.get('UNET DtIC')))}",
        f"  Instantaneous Profile = {p_kv.get('Instantaneous Interval', '5MIN')}",
        f"  Hydrograph Interval   = {p_kv.get('Hydrograph Output Interval', p_kv.get('Output Interval', '1HOUR'))}",
        f"  Theta Simulation      = {_f8(_fnum(p_kv.get('UNET Theta'), 1))}",
        f"  Theta Warmup          = {_f8(_fnum(p_kv.get('UNET Theta Warmup'), 1))}",
        f"  Friction Slope Method = {_inum(p_kv.get('Unsteady Friction Slope Method'), 2):8d}",
        f"  Maximum Iterations    = {_inum(p_kv.get('UNET MxIter'), 20):8d}",
        f"  Max Iter WOImprovement= {_inum(p_kv.get('UNET Max Iter WO Improvement')):8d}",
        f"  Number Warmup Steps   = {warmup_steps:8d}",
        f"  Abort DZ Tolerance    = {_f8(_fnum(p_kv.get('UNET DZMax Abort'), 100))}",
        f"  DZ Tolerance          = {_f8(_fnum(p_kv.get('UNET ZTol'), 0.01))}",
        f"  DZSA Tolerance        = {_f8(_fnum(p_kv.get('UNET ZSATol'), 0.01))}",
        f"  DQ Tolerance          = {_f8(_fnum(p_kv.get('UNET QTol'), 3.1e38))}",
        f"  Weir Flow Stability   = {_f8(_fnum(p_kv.get('UNET WFStab'), 2))}",
        f"  Spillway Stability    = {_f8(_fnum(p_kv.get('UNET SFStab'), 1))}",
        "  Write Restart File    =        F       F",
        "  Echo Input TS         =        F",
        "  Echo Parameters       =        F",
        "  Echo Output TS        =        F",
        "  DSS Message Level     =        4",
        "  Write HDF5 File       =        T",
        f"  Write DSS File        =        {'T' if write_dss else 'F'}",
    ]
    if write_dss:
        b_lines.append(dss_out)
    b_lines.extend([
        "Computational Time Window",
        f"  Start Date/Time       = {b_start}",
        f"  End Date/Time         = {b_end}",
        "Initial Conditions (use restart file?)",
        f"{'F':>8s}",
        "Log File Information",
        f"{'F':>8s}{0:8d}{0:8d}",
        "Computation Level Output",
        f"{'F':>8s}{'-3.4E+38':>8s}{' 3.4E+38':>8s}" + f"{'F':>8s}" * 9 + f"{mapping_interval:>8s}",
        "Mixed Flow - Acceleration term reduction based on Froude number",
        f"{'T' if reduce_inertia else 'F':>8s}{_inum(p_kv.get('UNET Froude Power'), 4):8d}"
        f"{_f8(_fnum(p_kv.get('UNET Froude Limit'), 0.8))}{1:8d}",
        "Number of Gate Groups and Internal Boundaries with Gates",
    ])
    for gate in gate_blocks:
        if len(gate["vals"]) != gate.get("count", 0):
            raise ValueError(f"闸门 {gate['name']} 的开度记录数量与声明不符")
        if gate.get("fixed") and "offset" not in gate:
            raise ValueError(f"闸门 {gate['name']} 缺少开度过程起始时间")
    active_gates = [g for g in gate_blocks if g["vals"]]
    if active_gates:
        # Group multiple gate groups belonging to the same structure (river, reach, rs)
        # under a single header with the actual gate-group count in field 2.
        gate_structs: list[tuple[tuple[str, str, str], list[dict]]] = []
        struct_idx_map: dict[tuple[str, str, str], int] = {}
        for g in active_gates:
            skey = (g["river"], g["reach"], g["rs"])
            if skey not in struct_idx_map:
                struct_idx_map[skey] = len(gate_structs)
                gate_structs.append((skey, []))
            gate_structs[struct_idx_map[skey]][1].append(g)
        max_pts = max(len(g["vals"]) for g in active_gates)
        b_lines.append(f"{len(active_gates):8d}{max_pts:8d}{len(gate_structs):8d}{len(navigation_dams):8d}")
        for (g_riv, g_rch, g_rs), grp_list in gate_structs:
            b_lines.append(f"Time Series of Gate Opening Data for:{g_riv[:16]:<16s}{g_rch[:16]:<16s}{g_rs[:8]:<8s}")
            node_id = (node_numbers.get((g_riv, g_rch, g_rs)) if g_rch or g_rs
                       else connection_nodes.get(g_riv))
            if node_id is None:
                raise ValueError(f"在几何文件中找不到闸门位置 {g_riv} {g_rch} {g_rs}".rstrip())
            b_lines.append(f"{node_id:8d}{len(grp_list):8d}{'T':>8s}{'F':>8s}{'F':>8s}")
            for g in grp_list:
                b_lines.append(f"Gate:{g['name'][:12]:<12s}")
                b_lines.append(f"{len(g['vals']):8d}")
                b_lines.extend(_fmt_pairs_line([(g.get("offset", 0.0) + idx * g.get("hours", 1.0), val) for idx, val in enumerate(g["vals"])]))
    else:
        b_lines.append(f"{0:8d}{0:8d}{0:8d}{len(navigation_dams):8d}")
    for dam in navigation_dams:
        b_lines.extend(dam)
    b_lines.extend([
        "Breach Data",
        f"{0:8d}",
        "Hydrograph Data",
        f"{len(inlet_series):8d}",
    ])
    for series in inlet_series:
        b_lines.extend([
            "       F       F       T       F       F", "Upstream Flow Hydrograph",
            f"{len(series):8d}", *_fmt_pairs_line(series), " 3.4E+38",
        ])
    b_lines.extend([
        *(line for _, records in outlet_series for line in records),
        "Internal Observed Stage/Flow Boundaries",
        f"{0:8d}",
        "Ground Water Interflows",
        f"{0:8d}",
        "Old River Diversions",
        f"{'F':>8s}",
        "Lateral Inflows, Ungaged Lateral Inflows, Outlet TS, and Observed DSS",
        f"{len(lateral_inflows):8d}{0:8d}{0:8d}{0:8d}",
    ])
    for node_id, series in lateral_inflows:
        b_lines.extend([
            f"{node_id:8d}{0:8d}       F       F                       F",
            "Lateral Inflow Time Series", f"{len(series):8d}", *_fmt_pairs_line(series), " 3.4E+38",
        ])
    b_lines.extend([
        "Stage and Flow Boundary and Ungaged Areas",
        f"{0:8d}{0:8d}",
    ])
    # Guard: vendor RasUnsteady divides by zero (rc=164 in HDF_SET_COMPRESSION.for)
    # when a 1D/1D-2D model has HYDROGRAPH LOCATIONS = 0. Always emit at least
    # first_reach_node and last_reach_node whenever 1D reach nodes are present.
    hydro_nodes = [first_reach_node, last_reach_node] if n_nodes else []
    if navigation_dams or lateral_inflows or n_reach > 1 or len(profile) > 1:
        # Cross-section indices omit inline structures and storage area nodes.
        hydro_nodes = [n_sa + i + 1 for i, node in enumerate(nodes) if node["type"] == 1]
    b_lines.extend([
        "Time Slicing Parameters",
        f"{'F':>8s}",
        "HYDROGRAPH LOCATIONS",
        f" {len(hydro_nodes)} ",
    ])
    for i in range(0, len(hydro_nodes), 10):
        b_lines.append("".join(f"{node:8d}" for node in hydro_nodes[i:i + 10]))
    b_lines.extend([
        "Rules (number of rule sets, number of lookbacks, number of tables)",
        f"{0:8d}{0:8d}{0:8d}",
        "Extra Commands",
        f"{0:8d}",
    ])
    b_out = out_dir / f"{stem}.b{pnum}"
    b_out.write_bytes(("\r\n".join(b_lines) + "\r\n").encode("latin-1"))
    return x_out, b_out


def _rewrite_b_file(
    b_path: Path, out_dir: Path, stem: str, b_end: str | None, plan: dict[str, str] | None = None,
    *, b_start: str | None = None,
) -> None:
    lines = b_path.read_bytes().decode("latin-1", errors="replace").splitlines()
    dss_path = str((out_dir / f"{stem}.dss").resolve())
    # Both engines read these fields from the workfile after reading the plan.
    # Keep the original records when the plan leaves an interval unspecified.
    plan = plan or {}
    settings = {
        "Start Date/Time": b_start,
        "End Date/Time": b_end,
        "Computation Interval": plan.get("Computation Interval"),
        "Instantaneous Profile": plan.get("Instantaneous Interval"),
        "Hydrograph Interval": plan.get("Hydrograph Output Interval") or plan.get("Output Interval"),
    }
    out_lines: list[str] = []
    write_dss_flag: bool | None = None
    for ln in lines:
        s = ln.strip()
        key, sep, previous = ln.partition("=")
        value = settings.get(key.strip())
        if sep and value:
            # A saved 2400 timestamp and the following 0000 are equivalent.
            if key.strip() in ("Start Date/Time", "End Date/Time"):
                fields = previous.split()
                if len(fields) == 2:
                    try:
                        if _parse_ras_dt(*fields) == _parse_ras_dt(*value.split()):
                            out_lines.append(ln)
                            continue
                    except (ValueError, OverflowError):
                        pass
            out_lines.append(f"{key}= {value.strip()}")
            continue
        if s.startswith("Write DSS File") and "=" in ln:
            rhs = ln.split("=", 1)[1].strip().upper()
            write_dss_flag = rhs in ("T", "TRUE", "-1", "1")
            out_lines.append(ln)
            continue
        if s.lower().endswith(".dss"):
            if write_dss_flag is False:
                continue
            out_lines.append(dss_path)
            continue
        if s.startswith("DSS File") and "=" in ln:
            out_lines.append(f"  DSS File              = {dss_path}")
            continue
        out_lines.append(ln)
    b_path.write_bytes(("\r\n".join(out_lines) + "\r\n").encode("latin-1"))


def finalize_unsteady_boundaries(staged: dict) -> None:
    """Resolve local rainfall after geometry preprocessing has built the node table."""
    src = Path(staged["boundary_source"])
    if not src.is_file():
        return
    text = src.read_text(encoding="latin-1")
    if re.search(r"(?im)^Use Restart=[ \t]*(?:-?1|true)[ \t]*$", text):
        raise ValueError("此方案要求从重启文件恢复初始状态，当前版本暂不支持。")
    if (re.search(r"(?im)^Precipitation Mode=[ \t]*Enable[ \t]*$", text)
            and re.search(r"(?im)^Met BC=Precipitation\|Mode=[ \t]*Gridded[ \t]*$", text)):
        raise ValueError("此方案启用了网格降雨，当前版本还不能读取这种降雨输入。")
    if not staged.get("areas_2d"):
        return
    tmp = Path(staged["tmp_hdf"])
    _populate_unsteady_bcs_from_u(tmp, src, staged["simulation_start"])
    # Do not treat a partially prepared file as a dry run.
    paths = set(hdf5_ras.list_hdf_paths(tmp))
    for block in text.split("Boundary Location=")[1:]:
        fields = block.splitlines()[0].split(",")
        area = fields[5].strip() if len(fields) > 5 else ""
        if not area or not re.search(r"(?m)^Precipitation Hydrograph=[ \t]*[1-9]", block):
            continue
        key = "Event Conditions/Unsteady/Boundary Conditions/Precipitation Hydrographs/2D: " + area
        if key not in paths:
            raise ValueError("二维区域的降雨过程未写入计算文件，请检查区域名称和几何节点表。")


def _check_breach_targets(plan: Path, geometry: Path) -> None:
    """Reject active breaches before touching prior results, ignoring stale locations."""
    targets = []
    for line in plan.read_text(encoding="latin-1").splitlines():
        if not line.startswith("Breach Loc="):
            continue
        fields = [x.strip().lower() for x in line.split("=", 1)[1].split(",")] + [""] * 5
        if fields[3] in ("false", "0", "f"):
            continue
        if fields[3] not in ("true", "1", "-1", "t") or not (fields[4] or all(fields[:3])):
            raise ValueError("无法识别溃口位置或启用状态，请检查方案文件。")
        targets.append(fields)
    if not targets:
        return
    if not geometry.is_file():
        raise ValueError("未找到几何文件，无法核实溃口位置。")
    reach = ("", "")
    known = False
    for line in geometry.read_text(encoding="latin-1").splitlines():
        if not line.startswith(("River Reach=", "Connection=", "Type RM Length L Ch R =")):
            continue
        parts = [x.strip().lower() for x in line.split("=", 1)[1].split(",")]
        if line.startswith("River Reach="):
            reach = tuple(parts[:2])
            continue
        if line.startswith("Connection="):
            match = parts[0] and any(t[4] == parts[0] for t in targets)
        else:
            if len(parts) < 2 or not parts[0].isdigit():
                raise ValueError("无法识别几何节点，无法核实溃口位置。")
            if int(parts[0]) not in (5, 6):
                known = True
                continue
            match = any(reach == tuple(t[:2]) and
                        (parts[1] == t[2] or abs(_fnum(parts[1], math.nan) - _fnum(t[2], math.nan)) < 1e-7)
                        for t in targets)
        if match:
            raise ValueError("当前几何中的结构启用了溃口，暂不支持溃口发展计算。已停止计算，以免产生坝体完好的错误结果。")
        known = True
    if not known:
        raise ValueError("无法核实溃口位置，请检查几何文件。")


def stage_plan(
    project_dir: Path | str,
    plan_ext: str,
    out_dir: Path | str,
    *,
    project_stem: str | None = None,
    rasprocess_exe: Path | str | None = None,
    shorten_hours: float | None = None,
    force_regen_text: bool = False,
    clear_results: bool = True,
    drop_missing_precip: bool = True,
) -> dict[str, object]:
    """Stage a HEC-RAS project plan into out_dir for headless x64 engine execution."""
    src_in = Path(project_dir).resolve()
    if src_in.is_file() and src_in.suffix.lower() == ".prj":
        prj_src = src_in
        src_dir = src_in.parent
    else:
        src_dir = src_in
        prj_files = sorted(src_dir.glob("*.prj"))
        if not prj_files:
            raise FileNotFoundError(f"No .prj file found in {src_dir}")
        if project_stem:
            matched = [p for p in prj_files if p.stem.lower() == project_stem.lower()]
            if not matched:
                raise FileNotFoundError(f"Missing project {project_stem}.prj in {src_dir}")
            prj_src = matched[0]
        else:
            prj_src = prj_files[0]
    dst_dir = Path(out_dir).resolve()
    dst_dir.mkdir(parents=True, exist_ok=True)

    stem = prj_src.stem
    prj_kv = _parse_kv_file(prj_src)
    prj_raw_txt = prj_src.read_text(encoding="latin-1", errors="replace")
    is_si = ("SI Units" in prj_raw_txt)
    units_str = "SI Units" if is_si else "US Customary"

    pext = plan_ext.lstrip(".").lower()
    if not pext.startswith("p"):
        pext = f"p{pext}"
    pnum = pext[1:]
    plan_src = src_dir / f"{stem}.{pext}"
    if not plan_src.exists():
        # Case-insensitive fallback (e.g. EX1.P01)
        matches = [p for p in src_dir.iterdir() if p.is_file() and p.name.lower() == f"{stem}.{pext}".lower()]
        if not matches:
            raise FileNotFoundError(f"Missing plan file {stem}.{pext} in {src_dir}")
        plan_src = matches[0]

    p_kv = _parse_kv_file(plan_src)
    gext = p_kv.get("Geom File", prj_kv.get("Geom File", "g01")).lower()
    flow_ref = p_kv.get("Flow File", prj_kv.get("Unsteady File", prj_kv.get("Flow File", "u01"))).lower()
    sext = p_kv.get("Sediment File", "").lower()

    if flow_ref.startswith("f"):
        mode = "steady"
    elif flow_ref.startswith("q"):
        mode = "quasised"
    else:
        mode = "unsteady_sediment" if sext else "unsteady"

    if mode.startswith("unsteady"):
        _check_breach_targets(plan_src, src_dir / f"{stem}.{gext}")

    # Copy project files (skip stale runtime outputs, unrelated HDFs, and .dss)
    keep_hdfs = {f"{stem}.{gext}.hdf".lower(), f"{stem}.{flow_ref}.hdf".lower()}
    for p in src_dir.iterdir():
        if not p.is_file():
            continue
        lname = p.name.lower()
        if p.suffix.lower() in (".dss",) or re.match(r"^\.bco\d+$", p.suffix.lower()):
            continue
        if lname.endswith(".hdf"):
            if lname not in keep_hdfs and not lname.startswith("terrain") and not lname.startswith("landcover"):
                continue
        shutil.copy2(p, dst_dir / p.name)

    for sub in ASSET_DIRS:
        if (src_dir / sub).exists() and not (dst_dir / sub).exists():
            shutil.copytree(src_dir / sub, dst_dir / sub)

    def _find_case_insensitive(name_lower: str) -> Path | None:
        for p in dst_dir.iterdir():
            if p.is_file() and p.name.lower() == name_lower:
                return p
        return None

    plan_dst = _find_case_insensitive(f"{stem}.{pext}".lower()) or (dst_dir / f"{stem}.{pext}")
    geom_dst = _find_case_insensitive(f"{stem}.{gext}".lower()) or (dst_dir / f"{stem}.{gext}")
    flow_dst = _find_case_insensitive(f"{stem}.{flow_ref}".lower()) or (dst_dir / f"{stem}.{flow_ref}")
    ghdf_dst = _find_case_insensitive(f"{stem}.{gext}.hdf".lower()) or (dst_dir / f"{stem}.{gext}.hdf")
    uhdf_dst = _find_case_insensitive(f"{stem}.{flow_ref}.hdf".lower())
    rasmap_dst = _find_case_insensitive(f"{stem}.rasmap".lower())

    plan_window = _format_tw_from_plan(p_kv.get("Simulation Date", ""), shorten_hours)
    if plan_window is None:
        start = datetime(2000, 1, 1)
        tw, sim_start, sim_end, b_start, b_end = _fmt_ras_dt_pair(start, start + timedelta(hours=float(shorten_hours or 24.0)))
    else:
        tw, sim_start, sim_end, b_start, b_end = plan_window
    if shorten_hours is not None and shorten_hours > 0:
        # Every staged input must describe the same shortened window. Keep the
        # source project untouched; native components may also read the .pNN.
        staged_sim_date = ",".join((*b_start.split(), *b_end.split()))
        plan_lines = plan_dst.read_text(encoding="latin-1").splitlines()
        plan_lines = ["Simulation Date=" + staged_sim_date
                      if line.split("=", 1)[0].strip() == "Simulation Date" else line
                      for line in plan_lines]
        plan_dst.write_bytes(("\r\n".join(plan_lines) + "\r\n").encode("latin-1"))
        p_kv["Simulation Date"] = staged_sim_date
    tmp_hdf = dst_dir / f"{stem}.{pext}.tmp.hdf"

    if mode == "steady":
        # Copy/prepare .rNN and .pNN.tmp.hdf
        r_dst = _find_case_insensitive(f"{stem}.r{pnum}".lower())
        if force_regen_text or r_dst is None:
            r_dst = dst_dir / f"{stem}.r{pnum}"
            if geom_dst.exists() and flow_dst.exists():
                _synthesize_steady_r_file(r_dst, geom_dst, flow_dst, plan_path=plan_dst, is_si=is_si)
            else:
                raise ValueError(
                    f"方案 {pext} 缺少配套的恒定流工作文件 {r_dst.name}，"
                    "也没有完整的几何和流量文件可供重建。"
                )
        if not ghdf_dst.exists() and geom_dst.exists():
            _build_1d_geom_hdf_from_text(geom_dst, ghdf_dst)
        hdf5_ras.prepare_steady_tmp_hdf(ghdf_dst, tmp_hdf)
        engine = "RasSteady.exe"
        engine_args = [r_dst.name]
        return {
            "mode": mode,
            "stem": stem,
            "plan": pext,
            "out_dir": str(dst_dir),
            "tmp_hdf": str(tmp_hdf),
            "workfile": str(r_dst),
            "engine": engine,
            "engine_args": engine_args,
        }

    if mode == "quasised":
        if not ghdf_dst.exists() and geom_dst.exists():
            _build_1d_geom_hdf_from_text(geom_dst, ghdf_dst)
        aligned_steps = _align_quasiunsteady_series(
            flow_dst,
            p_kv.get("Simulation Date", ""),
            is_si,
            shorten_hours=shorten_hours,
        )
        aligned_durs = [float(st["dur"]) for st in aligned_steps]
        if ghdf_dst.exists():
            shutil.copy2(ghdf_dst, tmp_hdf)
            fid = h5.H5Fopen(str(tmp_hdf).encode("ascii"), hdf5_ras.H5F_ACC_RDWR, 0)
        else:
            fid = h5.H5Fcreate(str(tmp_hdf).encode("ascii"), 2, 0, 0)
        try:
            if clear_results and h5_exists(fid, "/Results"):
                h5.H5Ldelete(fid, b"/Results", 0)
            root_g = h5.H5Gopen2(fid, b"/", 0)
            _set_str_attr(root_g, "File Type", "HEC-RAS Results")
            _set_str_attr(root_g, "File Version", "HEC-RAS 7.0.2 June 2026")
            _set_str_attr(root_g, "Units System", units_str)
            h5.H5Gclose(root_g)

            hdf5_ras._ensure_group(fid, "/Plan Data/Plan Information")
            hdf5_ras._ensure_group(fid, "/Plan Data/Plan Parameters")
            pi = h5.H5Gopen2(fid, b"/Plan Data/Plan Information", 0)
            for k, v in (
                ("Plan Title", p_kv.get("Plan Title", stem)),
                ("Plan ShortID", p_kv.get("Short Identifier", stem)),
                ("Plan Name", p_kv.get("Plan Title", stem)),
                ("Plan File", str(plan_dst)),
                ("Geometry Filename", str(geom_dst)),
                ("Flow Filename", str(flow_dst)),
                ("Project Filename", str(dst_dir / prj_src.name)),
                ("Geometry File", gext),
                ("Flow File", flow_ref),
                ("Base Output Interval", p_kv.get("Output Interval", "1HOUR")),
                ("Time Window", tw),
            ):
                _set_str_attr(pi, k, v)
            if sext:
                _set_str_attr(pi, "Sediment Filename", str(dst_dir / f"{stem}.{sext}"))
                _set_str_attr(pi, "Sediment File", sext)
            h5.H5Gclose(pi)

            _populate_quasiunsteady_hdf(fid, flow_dst, tw, durations_override=aligned_durs)
            n_xs = 0
            if geom_dst.exists():
                n_xs = sum(1 for ln in geom_dst.read_text(encoding="latin-1", errors="replace").splitlines() if ln.startswith("Type RM Length L Ch R = 1"))
                if n_xs == 0:
                    n_xs = sum(1 for ln in geom_dst.read_text(encoding="latin-1", errors="replace").splitlines() if re.match(r"Type RM Length L Ch R\s*=\s*1\b", ln))
            sed_dst = _find_case_insensitive(f"{stem}.{sext}".lower()) or (dst_dir / f"{stem}.{sext}") if sext else Path()
            if sext:
                _populate_sediment_hdf(fid, sed_dst, p_kv, tw, [], is_si, n_xs, quasi_unsteady=True)
        finally:
            h5.H5Fclose(fid)
        r_dst = dst_dir / f"{stem}.r{pnum}"
        n_r_xs = _synthesize_quasised_r_file(r_dst, geom_dst, sed_dst, p_kv, is_si, aligned_steps)
        work_dst = r_dst if n_r_xs > 0 else plan_dst
        return {
            "mode": mode,
            "stem": stem,
            "plan": pext,
            "out_dir": str(dst_dir),
            "tmp_hdf": str(tmp_hdf),
            "workfile": str(work_dst),
            "engine": "RasQuasiSediment.exe",
            "engine_args": [work_dst.name],
        }

    # Unsteady / Unsteady+Sediment
    areas, has_1d, has_pipes = _inspect_geometry_text(geom_dst)
    if not ghdf_dst.exists() and geom_dst.exists():
        _build_1d_geom_hdf_from_text(geom_dst, ghdf_dst)
    if areas and ghdf_dst.exists():
        fid = h5.H5Fopen(str(ghdf_dst).encode("ascii"), 0, hdf5_ras.H5P_DEFAULT)
        try:
            need_cg = not h5_exists(fid, f"/Geometry/2D Flow Areas/{areas[0]}/Cells Surface Area")
        finally:
            h5.H5Fclose(fid)
        if need_cg and rasmap_dst and rasprocess_exe:
            subprocess.run(
                [str(rasprocess_exe), "-Command=CompleteGeometry", f"-GeomFilename={ghdf_dst}", f"-RasMapFilename={rasmap_dst}"],
                cwd=str(dst_dir),
                stdin=subprocess.DEVNULL,
                capture_output=True,
                text=True,
                timeout=60,
                check=False,
            )

    shutil.copy2(ghdf_dst, tmp_hdf)

    # Copy /Event Conditions from .uKK.hdf if present
    if uhdf_dst and uhdf_dst.exists():
        f_src = h5.H5Fopen(str(uhdf_dst).encode("ascii"), 0, hdf5_ras.H5P_DEFAULT)
        f_dst = h5.H5Fopen(str(tmp_hdf).encode("ascii"), hdf5_ras.H5F_ACC_RDWR, hdf5_ras.H5P_DEFAULT)
        try:
            if h5_exists(f_src, "/Event Conditions"):
                if h5_exists(f_dst, "/Event Conditions"):
                    h5.H5Ldelete(f_dst, b"/Event Conditions", 0)
                h5.H5Ocopy(f_src, b"/Event Conditions", f_dst, b"/Event Conditions", hdf5_ras.H5P_DEFAULT, hdf5_ras.H5P_DEFAULT)
        finally:
            h5.H5Fclose(f_dst)
            h5.H5Fclose(f_src)

    # Stage .xNN and .bNN
    gnum = gext[1:]
    x_dst = dst_dir / f"{stem}.x{pnum}"
    b_dst = dst_dir / f"{stem}.b{pnum}"
    # Geometry workfiles may be shared by plans referencing that geometry.
    # Boundary workfiles belong exclusively to the selected plan.
    x_src_cand = _find_case_insensitive(f"{stem}.x{gnum}".lower()) or _find_case_insensitive(f"{stem}.x{pnum}".lower())
    b_src_cand = _find_case_insensitive(f"{stem}.b{pnum}".lower())

    if not force_regen_text and x_src_cand and b_src_cand and geom_dst.exists():
        if x_src_cand.resolve() != x_dst.resolve():
            shutil.copy2(x_src_cand, x_dst)
        if b_src_cand.resolve() != b_dst.resolve():
            shutil.copy2(b_src_cand, b_dst)
        x_raw = x_dst.read_bytes().decode("latin-1", errors="replace").splitlines()
        x_dst.write_bytes(("\r\n".join(x_raw) + "\r\n").encode("latin-1"))
        # A cached run can cover a different window even without --shorten-hours.
        # Never replace valid cached dates with the synthetic fallback window.
        _rewrite_b_file(
            b_dst, dst_dir, stem, b_end if plan_window or (shorten_hours and shorten_hours > 0) else None, p_kv,
            b_start=b_start if plan_window else None,
        )
    else:
        _generate_x_and_b_from_text(
            stem=stem,
            pnum=pnum,
            prj_path=dst_dir / prj_src.name,
            plan_path=plan_dst,
            geom_path=geom_dst,
            geom_hdf_path=ghdf_dst,
            flow_path=flow_dst,
            out_dir=dst_dir,
            b_start=b_start,
            b_end=b_end,
            geometry_workfile=x_src_cand if not has_1d else None,
        )

    pipe_names = _list_pipe_networks_hdf(tmp_hdf)

    fid = h5.H5Fopen(str(tmp_hdf).encode("ascii"), hdf5_ras.H5F_ACC_RDWR, hdf5_ras.H5P_DEFAULT)
    try:
        if clear_results and h5_exists(fid, "/Results"):
            h5.H5Ldelete(fid, b"/Results", 0)
        if drop_missing_precip and h5_exists(fid, "/Event Conditions/Meteorology/Precipitation"):
            # Drop gridded precip if DSS file referenced in flow/plan is missing (prevents engine AV on missing precip.*.dss)
            precip_dss = list(dst_dir.glob("precip*.dss"))
            if not precip_dss:
                h5.H5Ldelete(fid, b"/Event Conditions/Meteorology", 0)

        for grp in (
            "/Plan Data",
            "/Plan Data/Plan Information",
            "/Plan Data/Plan Parameters",
            "/Event Conditions",
            "/Event Conditions/Unsteady",
            "/Event Conditions/Unsteady/Initial Conditions",
            "/Event Conditions/Unsteady/Boundary Conditions",
            "/Event Conditions/Unsteady/Boundary Conditions/Flow Hydrographs",
            "/Event Conditions/Unsteady/Boundary Conditions/Stage Hydrographs",
            "/Event Conditions/Unsteady/Boundary Conditions/Rating Curves",
            "/Event Conditions/Unsteady/Boundary Conditions/Normal Depths",
            "/Event Conditions/Unsteady/Boundary Conditions/Ground Water Inflows",
        ):
            hdf5_ras._ensure_group(fid, grp)

        pi = h5.H5Gopen2(fid, b"/Plan Data/Plan Information", 0)
        for k, v in (
            ("Plan ShortID", p_kv.get("Short Identifier", stem)),
            ("Plan Name", p_kv.get("Plan Title", stem)),
            ("Plan Title", p_kv.get("Plan Title", stem)),
            ("Plan File", str(plan_dst)),
            ("Geometry Filename", str(geom_dst)),
            ("Flow Filename", str(flow_dst)),
            ("Project Filename", str(dst_dir / prj_src.name)),
            ("Project Title", prj_kv.get("Proj Title", stem)),
            ("Computation Time Step Base", p_kv.get("Computation Interval", "1MIN")),
            ("Base Output Interval", p_kv.get("Output Interval", "10MIN")),
            ("Time Window", tw),
            ("Simulation Start Time", sim_start),
            ("Simulation End Time", sim_end),
        ):
            _set_str_attr(pi, k, v)
        if sext:
            _set_str_attr(pi, "Sediment Filename", str(dst_dir / f"{stem}.{sext}"))
        h5.H5Gclose(pi)

        pp = h5.H5Gopen2(fid, b"/Plan Data/Plan Parameters", 0)
        _set_str_attr(pp, "2D Only", "False" if has_1d else "True")
        _set_str_attr(pp, "1D Methodology", p_kv.get("UNET 1D Methodology", "Finite Difference"))
        _set_str_attr(pp, "HDF Additional Output Variables", "None")
        _set_str_attr(pp, "2D Boundary Condition Volume Check", "False")
        for k, v in (
            ("2D Cores", 4),
            ("1D-2D Maximum Iterations", 20),
            ("HDF Write Warmup", 0),
            ("HDF Write Time Slices", 1),
            ("HDF Flush Buffer", 10),
            ("HDF Flush", 0),
            ("HDF Compression", 0),
            ("HDF Chunk Size", 10),
            ("HDF Spatial Parts", 1),
            ("HDF Fixed Rows", 0),
            ("HDF Use Max Rows", 0),
            ("HDF Write Cell Depths", 0),
            ("HDF Write Cell Velocity", 0),
            ("HDF Write Cell Net Inflow", 0),
            ("HDF Write Cell and Face Eddy Viscosity", 0),
            ("HDF Write Face Flow", 0),
            ("HDF Write Face WSEL", 0),
            ("HDF Write Face Tangential Velocity", 0),
            ("HDF Write Face Shear Stress", 0),
            ("HDF Write Face Node Velocities", 0),
        ):
            _set_i32_attr(pp, k, v)
        for k, v in (
            ("1D-2D Water Surface Tolerance", 0.01),
            ("1D-2D Flow Tolerance", 0.01),
            ("1D-2D Minimum Flow Tolerance", 0.0),
        ):
            _set_f32_attr(pp, k, v)

        if areas:
            n2 = len(areas)
            # Plan defaults precede mesh-specific parameters. The attribute arrays
            # must follow the geometry's area order, not the plan's block order.
            defaults = {}
            overrides = {}
            settings = defaults
            for line in plan_dst.read_text(encoding="latin-1").splitlines():
                key, _, value = line.partition("=")
                if key == "UNET D2 Name":
                    settings = overrides.setdefault(value.strip().casefold(), {})
                elif key.startswith("UNET D2 "):
                    settings[key] = value.strip()
            area_settings = [defaults | overrides.get(name.casefold(), {}) for name in areas]
            equations = {0: "Diffusion Wave", 1: "SWE-ELM", 2: "SWE-EM"}
            equation_ids = [int(opts.get("UNET D2 Equation") or 0) for opts in area_settings]
            if not all(eq in equations for eq in equation_ids):
                raise ValueError(f"Unknown 2D equation set: {equation_ids}")
            _set_arr_attr(pp, "2D Names", areas, "str")
            _set_arr_attr(pp, "2D Equation Set", [equations[eq] for eq in equation_ids], "str")
            _set_arr_attr(pp, "2D Matrix Solver", ["Pardiso (Direct)"] * n2, "str")
            _set_arr_attr(pp, "2D Turbulence Formulation",
                          [opts.get("UNET D2 Turbulence Formulation") or "None" for opts in area_settings], "str")
            _set_arr_attr(pp, "2D Secondary Flow Approach", ["None"] * n2, "str")
            _set_arr_attr(pp, "2D Advanced Convergence", ["False"] * n2, "str")
            _set_arr_attr(pp, "2D Cores (per mesh)", [4] * n2, "i32")
            for attr, key, default in (
                ("2D Maximum Iterations", "Max Iterations", 20),
                ("2D Number of Time Slices", "TimeSlices", 1),
                ("2D Coriolis", "Coriolis", 0),
            ):
                _set_arr_attr(pp, attr, [_inum(opts.get("UNET D2 " + key), default) for opts in area_settings], "i32")
            for attr, key, default in (
                ("2D Initial Conditions Ramp Up Time (hrs)", "TotalICTime", 0.0),
                ("2D Boundary Condition Ramp Up Fraction", "RampUpFraction", 0.5),
                ("2D Water Surface Tolerance", "Z Tol", 0.01),
                ("2D WS Max Tolerance", "WS Max Tol", 0.01),
                ("2D WS RMS Tolerance", "WS RMS Tol", 0.01),
                ("2D WS Stalling Tolerance", "WS Stall Tol", 0.01),
                ("2D Volume Tolerance", "Volume Tol", 0.01),
                ("2D Theta", "Theta", 1.0),
                ("2D Theta Warmup", "Theta Warmup", 1.0),
                ("2D Latitude for Coriolis", "Latitude", 0.0),
                ("2D Longitudinal Mixing Coefficient", "Eddy Viscosity", 0.0),
                ("2D Transverse Mixing Coefficient", "Transverse Eddy Viscosity", 0.0),
                ("2D Smagorinsky Mixing Coefficient", "Smagorinsky Mixing", 0.0),
                ("2D Spiral Intensity Factor", "Spiral Intensity Factor", 0.0),
            ):
                _set_arr_attr(pp, attr, [_fnum(opts.get("UNET D2 " + key), default) for opts in area_settings], "f32")

        if pipe_names:
            np_cnt = len(pipe_names)
            _set_str_attr(pp, "PS Iterate With 2D", "False")
            _set_str_attr(pp, "PS Project Initial WSE from DS", "True")
            _set_str_attr(pp, "PS Ramp Up Initial WSE from US", "True")
            _set_str_attr(pp, "PS Advance Time Step", "True")
            _set_str_attr(pp, "PS Use Momentum Exiting", "False")
            _set_arr_attr(pp, "PS Names", pipe_names, "str")
            _set_arr_attr(pp, "PS Equation Set", ["Diffusion Wave"] * np_cnt, "str")
            _set_arr_attr(pp, "PS Theta", [1.0] * np_cnt, "f32")
            _set_arr_attr(pp, "PS Water Surface Tolerance", [0.01] * np_cnt, "f32")
            _set_arr_attr(pp, "PS Volume Tolerance", [0.01] * np_cnt, "f32")
            _set_arr_attr(pp, "PS Maximum Iterations", [20] * np_cnt, "i32")
            _set_arr_attr(pp, "PS Target Courant", [0.9] * np_cnt, "f32")
            _set_arr_attr(pp, "PS Number of Time Slices", [1] * np_cnt, "i32")
            _set_arr_attr(pp, "PS Cores", [1] * np_cnt, "i32")

        h5.H5Gclose(pp)
        root_g = h5.H5Gopen2(fid, b"/", 0)
        for ak, av in (
            ("File Type", "HEC-RAS Results"),
            ("File Version", "HEC-RAS 7.0.2 June 2026"),
            ("Units System", units_str),
        ):
            if _read_attr_str(root_g, ak) is None:
                _set_str_attr(root_g, ak, av)
        h5.H5Gclose(root_g)
        if sext:
            n_xs = 0
            if geom_dst.exists():
                n_xs = sum(1 for ln in geom_dst.read_text(encoding="latin-1", errors="replace").splitlines() if re.match(r"Type RM Length L Ch R\s*=\s*1\b", ln))
            sed_dst = _find_case_insensitive(f"{stem}.{sext}".lower()) or (dst_dir / f"{stem}.{sext}")
            _populate_sediment_hdf(fid, sed_dst, p_kv, tw, areas, is_si, n_xs)
    finally:
        h5.H5Fclose(fid)

    if flow_dst.exists():
        _populate_unsteady_bcs_from_u(tmp_hdf, flow_dst, sim_start)

    return {
        "mode": mode,
        "stem": stem,
        "plan": pext,
        "out_dir": str(dst_dir),
        "tmp_hdf": str(tmp_hdf),
        "x_file": str(x_dst),
        "b_file": str(b_dst),
        "boundary_source": str(flow_dst),
        "simulation_start": sim_start,
        "areas_2d": areas,
        "pipe_networks": pipe_names,
        "engine": "RasUnsteadySediment.exe" if sext else "RasUnsteady.exe",
        "engine_args": [tmp_hdf.name, f"x{pnum}"],
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="Headless HEC-RAS 7.0.2 plan stager")
    ap.add_argument("--project", required=True, help="Source project directory containing .prj")
    ap.add_argument("--plan", required=True, help="Plan extension (e.g. p01, p04)")
    ap.add_argument("--out", required=True, help="Output staging directory")
    ap.add_argument("--rasprocess", default=None, help="Optional RasProcess.exe path for CompleteGeometry")
    ap.add_argument("--shorten-hours", type=float, default=None, help="Trim end time to start + N hours")
    ap.add_argument("--force-regen", action="store_true", help="Force regenerate .xNN/.bNN from geometry/flow text")
    ap.add_argument("--json", action="store_true", help="Emit result metadata as JSON")
    args = ap.parse_args()

    res = stage_plan(
        args.project,
        args.plan,
        args.out,
        rasprocess_exe=args.rasprocess,
        shorten_hours=args.shorten_hours,
        force_regen_text=args.force_regen,
    )
    if args.json:
        print(json.dumps(res, indent=2))
    else:
        print(f"Staged {res['stem']}.{res['plan']} ({res['mode']}) -> {res['out_dir']} [engine={res['engine']}]")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
