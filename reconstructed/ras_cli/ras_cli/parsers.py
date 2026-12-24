"""Parsers for HEC-RAS 7.0.2 project, plan, geometry, steady/unsteady flow, quasi, sediment, and bco files."""

from __future__ import annotations

import math
import re
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .hdf5_io import RasHdf5File

PLAN_EXT_RE = re.compile(r"^\.p\d{2}$", re.IGNORECASE)
GEOM_EXT_RE = re.compile(r"^\.g\d{2}$", re.IGNORECASE)
FLOW_EXT_RE = re.compile(r"^\.f\d{2}$", re.IGNORECASE)
UNSTEADY_EXT_RE = re.compile(r"^\.u\d{2}$", re.IGNORECASE)
QUASI_EXT_RE = re.compile(r"^\.q\d{2}$", re.IGNORECASE)
SED_EXT_RE = re.compile(r"^\.s\d{2}$", re.IGNORECASE)
WQ_EXT_RE = re.compile(r"^\.w\d{2}$", re.IGNORECASE)
PLAN_ID_RE = re.compile(r"^p?(\d{2})$", re.IGNORECASE)


def normalize_ext(tag: str, prefix: str) -> str:
    """Normalize `p1`, `01`, `.p01` -> `p01` (lowercase single-letter + 2-digit)."""
    s = tag.strip().lstrip(".")
    if s.lower().startswith(prefix.lower()):
        s = s[len(prefix) :]
    if s.isdigit():
        return f"{prefix.lower()}{int(s):02d}"
    return f"{prefix.lower()}{s.lower()}"


def parse_ras_fixed_numbers(line: str, width: int = 8) -> list[float]:
    """Parse fixed-width numeric line (HEC-RAS standard 8-char Fortran fields, whitespace fallback)."""
    raw = line.rstrip("\r\n")
    if not raw.strip():
        return []
    vals: list[float] = []
    if len(raw) % width == 0 or ("." in raw and " " not in raw.strip()):
        for idx in range(0, len(raw), width):
            tok = raw[idx : idx + width].strip()
            if tok:
                vals.append(float(tok))
            else:
                vals.append(0.0)
        return vals
    for idx in range(0, len(raw), width):
        tok = raw[idx : idx + width].strip()
        if not tok:
            continue
        try:
            vals.append(float(tok))
        except ValueError:
            vals.extend(float(p) for p in tok.split())
    return vals


def format_f8_num(val: float) -> str:
    """Format a number cleanly into an 8-character right-aligned HEC-RAS numeric token."""
    if abs(val) < 1e-12:
        return "       0"
    if abs(val - round(val)) < 1e-9 and abs(val) < 9999999:
        s = str(int(round(val)))
        if len(s) <= 8:
            return s.rjust(8)
    for dec in (5, 4, 3, 2, 1, 0):
        s = f"{val:.{dec}f}"
        if "." in s:
            s = s.rstrip("0").rstrip(".")
            if s.startswith("0."):
                s = s[1:]
            elif s.startswith("-0."):
                s = "-" + s[2:]
        if not s or s == "-":
            s = "0"
        if len(s) <= 8:
            return s.rjust(8)
    return f"{val:.2e}"[:8].rjust(8)


def wrap_f8_rows(values: list[float], per_line: int = 10) -> list[str]:
    """Format list of floats into HEC-RAS fixed-8 lines (`per_line` values per line)."""
    out: list[str] = []
    for idx in range(0, len(values), per_line):
        chunk = values[idx : idx + per_line]
        out.append("".join(format_f8_num(v) for v in chunk))
    return out


def is_hecras_prj(path: Path) -> bool:
    """Distinguish true HEC-RAS .prj files from ESRI GIS shapefile .prj files."""
    if not path.is_file() or path.suffix.lower() != ".prj":
        return False
    try:
        head = path.read_text(encoding="utf-8", errors="replace")[:512]
    except OSError:
        return False
    u = head.upper()
    if u.lstrip().startswith(("PROJCS[", "GEOGCS[", "COMPD_CS[", "VERTCS[")):
        return False
    return "PROJ TITLE=" in u or "CURRENT PLAN=" in u or "GEOM FILE=" in u or "ENGLISH UNITS" in u or "SI UNITS" in u


def find_project_file(project_dir: Path, stem: str, ext_no_dot: str) -> Path | None:
    """Find `<stem>.<ext>` case-insensitively inside `project_dir`."""
    target_lower = f"{stem}.{ext_no_dot}".lower()
    exact = project_dir / f"{stem}.{ext_no_dot}"
    if exact.is_file():
        return exact
    for cand in project_dir.iterdir():
        if cand.is_file() and cand.name.lower() == target_lower:
            return cand
    return None


def find_sibling_hdf(deck_path: Path) -> Path | None:
    """Return `<deck_path>.hdf` if it exists (case-insensitive check)."""
    cand = deck_path.with_name(deck_path.name + ".hdf")
    if cand.is_file():
        return cand
    target = (deck_path.name + ".hdf").lower()
    for p in deck_path.parent.iterdir():
        if p.is_file() and p.name.lower() == target:
            return p
    return None


def parse_prj(prj_path: Path) -> dict[str, Any]:
    """Parse HEC-RAS `.prj` project file."""
    text = prj_path.read_text(encoding="utf-8", errors="replace")
    lines = text.splitlines()
    data: dict[str, Any] = {
        "path": str(prj_path),
        "project_dir": str(prj_path.parent),
        "stem": prj_path.stem,
        "title": "",
        "current_plan": "",
        "units": "English",
        "default_exp_contr": [],
        "geom_files": [],
        "flow_files": [],
        "unsteady_files": [],
        "quasi_files": [],
        "sediment_files": [],
        "wq_files": [],
        "plan_files": [],
        "dss_export_filename": "",
        "description": "",
    }
    in_desc = False
    desc_lines: list[str] = []
    for raw in lines:
        line = raw.rstrip("\r\n")
        s = line.strip()
        if s == "BEGIN DESCRIPTION:":
            in_desc = True
            continue
        if s == "END DESCRIPTION:":
            in_desc = False
            data["description"] = "\n".join(desc_lines).strip()
            continue
        if in_desc:
            desc_lines.append(line)
            continue
        if s == "English Units":
            data["units"] = "English"
        elif s == "SI Units":
            data["units"] = "SI"
        elif "=" in line:
            k, v = line.split("=", 1)
            kl = k.strip().lower()
            vs = v.strip()
            if kl == "proj title":
                data["title"] = vs
            elif kl == "current plan":
                data["current_plan"] = vs
            elif kl == "default exp/contr":
                data["default_exp_contr"] = [p.strip() for p in vs.split(",") if p.strip()]
            elif kl == "geom file" and vs:
                data["geom_files"].append(vs)
            elif kl == "flow file" and vs:
                data["flow_files"].append(vs)
            elif kl in ("unsteady flow file", "unsteady file") and vs:
                data["unsteady_files"].append(vs)
            elif kl in ("quasi-unsteady flow file", "quasisteady file", "quasi file") and vs:
                data["quasi_files"].append(vs)
            elif kl == "sediment file" and vs:
                data["sediment_files"].append(vs)
            elif kl in ("water quality file", "wq file") and vs:
                data["wq_files"].append(vs)
            elif kl == "plan file" and vs:
                data["plan_files"].append(vs)
            elif kl == "dss export filename":
                data["dss_export_filename"] = vs
    return data


def _parse_flag(val: str) -> bool:
    vs = val.strip()
    if vs in ("-1", "1", "True", "true"):
        return True
    return False


def parse_plan(plan_path: Path) -> dict[str, Any]:
    """Parse HEC-RAS `.pNN` plan file and infer execution mode."""
    text = plan_path.read_text(encoding="utf-8", errors="replace")
    lines = text.splitlines()
    ext = plan_path.suffix.lstrip(".").lower()
    data: dict[str, Any] = {
        "ext": ext,
        "path": str(plan_path),
        "title": "",
        "short_id": "",
        "program_version": "",
        "simulation_date": "",
        "geom_file": "",
        "flow_file": "",
        "sediment_file": "",
        "wq_file": "",
        "flow_regime": "Subcritical",
        "computation_interval": "",
        "output_interval": "",
        "instantaneous_interval": "",
        "mapping_interval": "",
        "run_htab": False,
        "run_unet": False,
        "run_sediment": False,
        "run_postprocess": False,
        "run_wq": False,
        "run_rasmapper": False,
        "run_rvsm": False,
        "has_hdf": False,
        "has_tmp_hdf": False,
        "has_bco": False,
        "inferred_mode": "steady",
        "kv": {},
    }
    for raw in lines:
        s = raw.strip()
        if s in ("Subcritical Flow", "Supercritical Flow", "Mixed Flow"):
            data["flow_regime"] = s.replace(" Flow", "")
        if "=" not in raw:
            continue
        k, v = raw.split("=", 1)
        ks = k.strip()
        kl = ks.lower()
        vs = v.strip()
        data["kv"][ks] = vs
        if kl == "plan title":
            data["title"] = vs
        elif kl == "short identifier":
            data["short_id"] = vs
        elif kl == "program version":
            data["program_version"] = vs
        elif kl == "simulation date":
            data["simulation_date"] = vs
        elif kl == "geom file":
            data["geom_file"] = vs
        elif kl == "flow file":
            data["flow_file"] = vs
        elif kl == "sediment file":
            data["sediment_file"] = vs
        elif kl in ("water quality file", "wq file"):
            data["wq_file"] = vs
        elif kl == "computation interval":
            data["computation_interval"] = vs
        elif kl == "output interval":
            data["output_interval"] = vs
        elif kl == "instantaneous interval":
            data["instantaneous_interval"] = vs
        elif kl == "mapping interval":
            data["mapping_interval"] = vs
        elif kl == "run htab":
            data["run_htab"] = _parse_flag(vs)
        elif kl == "run unet":
            data["run_unet"] = _parse_flag(vs)
        elif kl == "run sediment":
            data["run_sediment"] = _parse_flag(vs)
        elif kl == "run postprocess":
            data["run_postprocess"] = _parse_flag(vs)
        elif kl == "run wqnet":
            data["run_wq"] = _parse_flag(vs)
        elif kl == "run rasmapper":
            data["run_rasmapper"] = _parse_flag(vs)
        elif kl == "run rvsm":
            data["run_rvsm"] = _parse_flag(vs)

    # Infer primary engine mode matching HEC-RAS 7.0.2 conventions
    fl = data["flow_file"].lower()
    if data["run_wq"] or data["wq_file"] or fl.startswith("w"):
        mode = "wq"
    elif data["run_rvsm"]:
        mode = "rvsm"
    elif fl.startswith("q"):
        mode = "quasised"
    elif fl.startswith("u"):
        if data["sediment_file"] and (data["run_sediment"] or not data["run_unet"]):
            mode = "unsteadysed"
        elif data["run_sediment"] and data["sediment_file"]:
            mode = "unsteadysed"
        else:
            mode = "unsteady"
    elif data["sediment_file"] and data["run_sediment"]:
        mode = "quasised"
    else:
        mode = "steady"
    data["inferred_mode"] = mode

    stem = plan_path.stem
    pdir = plan_path.parent
    num = ext[1:] if len(ext) >= 3 else "01"
    data["has_hdf"] = find_project_file(pdir, stem, f"{ext}.hdf") is not None
    data["has_tmp_hdf"] = find_project_file(pdir, stem, f"{ext}.tmp.hdf") is not None
    data["has_bco"] = find_project_file(pdir, stem, f"bco{num}") is not None
    return data


def _read_counted_pairs(lines: list[str], start_idx: int, n_vals: int) -> tuple[list[float], int]:
    """Read `n_vals` numeric fields starting at `lines[start_idx]`, returning values and next line index."""
    vals: list[float] = []
    idx = start_idx
    while idx < len(lines) and len(vals) < n_vals:
        ln = lines[idx]
        # Stop defensively if a new keyword line appears unexpectedly
        if "=" in ln and not ln.strip()[0:1].isdigit() and not ln.strip().startswith(("-", ".")):
            break
        parsed = parse_ras_fixed_numbers(ln)
        if not parsed and ln.strip():
            break
        vals.extend(parsed)
        idx += 1
    return vals[:n_vals], idx


@dataclass
class XsTextBlock:
    """Exact cross-section block from `.gNN` text with line indices for clean surgical edits."""

    river: str
    reach: str
    rs: str
    node_type: int
    len_left: float
    len_channel: float
    len_right: float
    start_line: int
    end_line: int
    bank_left: float | None = None
    bank_right: float | None = None
    contr: float = 0.1
    expan: float = 0.3
    sta_elev: list[tuple[float, float]] = field(default_factory=list)
    manning_triplets: list[tuple[float, float, float]] = field(default_factory=list)
    sta_elev_header_line: int | None = None
    sta_elev_end_line: int | None = None
    mann_header_line: int | None = None
    mann_end_line: int | None = None
    bank_sta_line: int | None = None
    cut_line: list[tuple[float, float]] = field(default_factory=list)
    node_name: str = ""

    def rs_numeric(self) -> float | None:
        m = re.match(r"^\s*([+-]?\d+(?:\.\d+)?)", self.rs)
        return float(m.group(1)) if m else None

    def manning_summary(self) -> dict[str, Any]:
        """Classify Manning n triplets into LOB / Channel / ROB based on bank stations."""
        if not self.manning_triplets:
            return {"lob": None, "ch": None, "rob": None, "count": 0}
        lb = self.bank_left
        rb = self.bank_right
        if lb is None or rb is None:
            if len(self.manning_triplets) >= 3:
                return {
                    "lob": self.manning_triplets[0][1],
                    "ch": self.manning_triplets[1][1],
                    "rob": self.manning_triplets[2][1],
                    "count": len(self.manning_triplets),
                }
            return {"lob": None, "ch": self.manning_triplets[0][1], "rob": None, "count": len(self.manning_triplets)}
        lob_vals = [n for s, n, _ in self.manning_triplets if s < lb - 1e-6]
        ch_vals = [n for s, n, _ in self.manning_triplets if lb - 1e-6 <= s < rb - 1e-6]
        rob_vals = [n for s, n, _ in self.manning_triplets if s >= rb - 1e-6]
        return {
            "lob": lob_vals[0] if lob_vals else None,
            "ch": ch_vals[0] if ch_vals else None,
            "rob": rob_vals[0] if rob_vals else None,
            "count": len(self.manning_triplets),
        }


def _safe_float(v: str, default: float = 0.0) -> float:
    try:
        return float(v.strip())
    except (ValueError, AttributeError):
        return default


def parse_geom_text(geom_path: Path) -> dict[str, Any]:
    """Parse HEC-RAS `.gNN` ASCII geometry file preserving block offsets."""
    text = geom_path.read_text(encoding="utf-8", errors="replace")
    lines = text.splitlines()

    title = ""
    program_version = ""
    reaches: list[dict[str, Any]] = []
    junctions: list[dict[str, Any]] = []
    cross_sections: list[XsTextBlock] = []
    structures: list[dict[str, Any]] = []
    storage_areas: list[dict[str, Any]] = []
    areas_2d: list[dict[str, Any]] = []
    pipe_networks: list[dict[str, Any]] = []

    cur_river = ""
    cur_reach = ""
    i = 0
    n_lines = len(lines)

    while i < n_lines:
        ln = lines[i]
        s = ln.strip()

        if ln.startswith("Geom Title="):
            title = ln.split("=", 1)[1].strip()
            i += 1
            continue
        if ln.startswith("Program Version="):
            program_version = ln.split("=", 1)[1].strip()
            i += 1
            continue
        if ln.startswith("Junct Name="):
            jname = ln.split("=", 1)[1].strip()
            jinfo: dict[str, Any] = {"name": jname, "up_reaches": [], "dn_reaches": [], "xy": None}
            i += 1
            while i < n_lines and not lines[i].startswith(("River Reach=", "Junct Name=", "Storage Area=", "2D Flow Area=", "Pipe Network=")):
                sub = lines[i]
                if sub.startswith("Up River,Reach="):
                    jinfo["up_reaches"].append(sub.split("=", 1)[1].strip())
                elif sub.startswith("Dn River,Reach="):
                    jinfo["dn_reaches"].append(sub.split("=", 1)[1].strip())
                elif sub.startswith("Junct X Y & Text X Y="):
                    parts = [p.strip() for p in sub.split("=", 1)[1].split(",")]
                    if len(parts) >= 2:
                        jinfo["xy"] = [_safe_float(parts[0]), _safe_float(parts[1])]
                elif sub.strip() == "":
                    i += 1
                    break
                i += 1
            junctions.append(jinfo)
            continue

        if ln.startswith("River Reach="):
            rest = ln.split("=", 1)[1]
            parts = rest.split(",", 1)
            cur_river = parts[0].strip()
            cur_reach = parts[1].strip() if len(parts) > 1 else ""
            reach_xy: list[list[float]] = []
            i += 1
            if i < n_lines and lines[i].startswith("Reach XY="):
                cnt = int(_safe_float(lines[i].split("=", 1)[1]))
                coords, next_i = _read_counted_pairs(lines, i + 1, cnt * 2)
                for k in range(0, len(coords) - 1, 2):
                    reach_xy.append([coords[k], coords[k + 1]])
                i = next_i
            reaches.append({"river": cur_river, "reach": cur_reach, "xy": reach_xy})
            continue

        if ln.startswith("Type RM Length L Ch R ="):
            start_line = i
            hdr = ln.split("=", 1)[1].split(",")
            ntype = int(_safe_float(hdr[0])) if len(hdr) > 0 else 1
            rs = hdr[1].strip() if len(hdr) > 1 else ""
            len_l = _safe_float(hdr[2]) if len(hdr) > 2 else 0.0
            len_c = _safe_float(hdr[3]) if len(hdr) > 3 else 0.0
            len_r = _safe_float(hdr[4]) if len(hdr) > 4 else 0.0

            if ntype == 1:
                xs = XsTextBlock(
                    river=cur_river,
                    reach=cur_reach,
                    rs=rs,
                    node_type=ntype,
                    len_left=len_l,
                    len_channel=len_c,
                    len_right=len_r,
                    start_line=start_line,
                    end_line=start_line,
                )
                i += 1
                in_desc = False
                while i < n_lines:
                    sub = lines[i]
                    subs = sub.strip()
                    if subs == "BEGIN DESCRIPTION:":
                        in_desc = True
                        i += 1
                        continue
                    if subs == "END DESCRIPTION:":
                        in_desc = False
                        i += 1
                        continue
                    if in_desc:
                        i += 1
                        continue
                    if sub.startswith(
                        (
                            "Type RM Length L Ch R =",
                            "River Reach=",
                            "Junct Name=",
                            "Storage Area=",
                            "2D Flow Area=",
                            "Connection=",
                            "Pipe Network=",
                            "Chan Stop Cuts=",
                        )
                    ):
                        break
                    if sub.startswith("Node Name="):
                        xs.node_name = sub.split("=", 1)[1].strip()
                    elif sub.startswith("XS GIS Cut Line="):
                        cnt = int(_safe_float(sub.split("=", 1)[1]))
                        vals, next_i = _read_counted_pairs(lines, i + 1, cnt * 2)
                        for k in range(0, len(vals) - 1, 2):
                            xs.cut_line.append((vals[k], vals[k + 1]))
                        i = next_i
                        continue
                    elif sub.startswith("#Sta/Elev="):
                        cnt = int(_safe_float(sub.split("=", 1)[1]))
                        xs.sta_elev_header_line = i
                        vals, next_i = _read_counted_pairs(lines, i + 1, cnt * 2)
                        xs.sta_elev_end_line = next_i
                        for k in range(0, len(vals) - 1, 2):
                            xs.sta_elev.append((vals[k], vals[k + 1]))
                        i = next_i
                        continue
                    elif sub.startswith("#Mann="):
                        hdr_parts = sub.split("=", 1)[1].split(",")
                        cnt = int(_safe_float(hdr_parts[0]))
                        xs.mann_header_line = i
                        vals, next_i = _read_counted_pairs(lines, i + 1, cnt * 3)
                        xs.mann_end_line = next_i
                        for k in range(0, len(vals) - 2, 3):
                            xs.manning_triplets.append((vals[k], vals[k + 1], vals[k + 2]))
                        i = next_i
                        continue
                    elif sub.startswith("Bank Sta="):
                        xs.bank_sta_line = i
                        bparts = sub.split("=", 1)[1].split(",")
                        if len(bparts) >= 2:
                            xs.bank_left = _safe_float(bparts[0])
                            xs.bank_right = _safe_float(bparts[1])
                    elif sub.startswith("Exp/Cntr="):
                        eparts = sub.split("=", 1)[1].split(",")
                        if len(eparts) >= 2:
                            xs.expan = _safe_float(eparts[0], 0.3)
                            xs.contr = _safe_float(eparts[1], 0.1)
                    i += 1
                xs.end_line = i
                cross_sections.append(xs)
                continue
            else:
                type_map = {2: "culvert", 3: "bridge", 4: "multiple_opening", 5: "inline_structure", 6: "lateral_structure"}
                stype = type_map.get(ntype, f"structure_type_{ntype}")
                node_name = ""
                culvert_groups = 0
                bridge_gates = 0
                receiving_section = None
                i += 1
                while i < n_lines:
                    sub = lines[i]
                    if sub.startswith(
                        (
                            "Type RM Length L Ch R =",
                            "River Reach=",
                            "Junct Name=",
                            "Storage Area=",
                            "2D Flow Area=",
                            "Connection=",
                            "Pipe Network=",
                        )
                    ):
                        break
                    if sub.startswith("Node Name="):
                        node_name = sub.split("=", 1)[1].strip()
                    elif ntype == 6 and sub.startswith("Lateral Weir End="):
                        end = [part.strip() for part in sub.split("=", 1)[1].split(",")]
                        if len(end) >= 3 and all(end[:3]):
                            receiving_section = {"river": end[0], "reach": end[1], "rs": end[2]}
                    elif sub.startswith("Culvert="):
                        culvert_groups += 1
                    elif sub.startswith("BC Gate=") or sub.startswith("IW Gate=") or sub.startswith("LW Gate="):
                        bridge_gates += 1
                    i += 1
                structures.append(
                    {
                        "type": stype,
                        "node_type": ntype,
                        "river": cur_river,
                        "reach": cur_reach,
                        "rs": rs,
                        "node_name": node_name,
                        "culvert_groups": culvert_groups,
                        "gates": bridge_gates,
                        **({"receiving_section": receiving_section} if receiving_section else {}),
                    }
                )
                continue

        if ln.startswith("Storage Area="):
            raw_name = ln.split("=", 1)[1].split(",")[0].strip()
            sa_poly: list[list[float]] = []
            sa_mode = "area_min_elev"
            sa_area = None
            sa_min_elev = None
            is_2d = False
            i += 1
            while i < n_lines:
                sub = lines[i]
                if sub.startswith(("Storage Area=", "2D Flow Area=", "Connection=", "River Reach=", "Junct Name=", "Pipe Network=")):
                    break
                if sub.startswith("Storage Area Is2D=") and "-1" in sub:
                    is_2d = True
                elif sub.startswith("Storage Area 2D="):
                    is_2d = True
                elif sub.startswith("Storage Area Surface Line="):
                    cnt = int(_safe_float(sub.split("=", 1)[1]))
                    vals, next_i = _read_counted_pairs(lines, i + 1, cnt * 2)
                    for k in range(0, len(vals) - 1, 2):
                        sa_poly.append([vals[k], vals[k + 1]])
                    i = next_i
                    continue
                elif sub.startswith("Storage Area Vol Elev="):
                    sa_mode = "elev_vol_curve"
                elif sub.startswith("Storage Area Area="):
                    sa_area = _safe_float(sub.split("=", 1)[1])
                elif sub.startswith("Storage Area Min El="):
                    sa_min_elev = _safe_float(sub.split("=", 1)[1])
                i += 1
            if is_2d:
                areas_2d.append({"name": raw_name, "perimeter": sa_poly, "source": "text"})
            else:
                storage_areas.append(
                    {
                        "name": raw_name,
                        "mode": sa_mode,
                        "area": sa_area,
                        "min_elev": sa_min_elev,
                        "perimeter_points_count": len(sa_poly),
                    }
                )
            continue

        if ln.startswith("2D Flow Area="):
            aname = ln.split("=", 1)[1].split(",")[0].strip()
            poly: list[list[float]] = []
            default_mann = None
            i += 1
            while i < n_lines:
                sub = lines[i]
                if sub.startswith(("2D Flow Area=", "Storage Area=", "Connection=", "River Reach=", "Pipe Network=")):
                    break
                if sub.startswith("2D Flow Area Perimeter=") or sub.startswith("Storage Area Surface Line="):
                    cnt = int(_safe_float(sub.split("=", 1)[1]))
                    vals, next_i = _read_counted_pairs(lines, i + 1, cnt * 2)
                    for k in range(0, len(vals) - 1, 2):
                        poly.append([vals[k], vals[k + 1]])
                    i = next_i
                    continue
                if sub.startswith("2D Flow Area Mann=") or sub.startswith("Storage Area Mann="):
                    default_mann = _safe_float(sub.split("=", 1)[1].split(",")[0])
                i += 1
            areas_2d.append({"name": aname, "perimeter": poly, "default_manning": default_mann, "source": "text"})
            continue

        if ln.startswith("Connection="):
            cname = ln.split("=", 1)[1].split(",")[0].strip()
            structures.append({"type": "sa_2d_connection", "node_type": 7, "river": "", "reach": "", "rs": cname, "node_name": cname})
            i += 1
            continue

        if ln.startswith("Pipe Network="):
            pname = ln.split("=", 1)[1].strip()
            pipe_networks.append({"name": pname})
            i += 1
            continue

        i += 1

    return {
        "path": str(geom_path),
        "ext": geom_path.suffix.lstrip(".").lower(),
        "title": title,
        "program_version": program_version,
        "reaches": reaches,
        "junctions": junctions,
        "cross_sections": cross_sections,
        "structures": structures,
        "storage_areas": storage_areas,
        "areas_2d": areas_2d,
        "pipe_networks": pipe_networks,
        "lines": lines,
    }


def parse_geom_hdf(hdf_path: Path, include_points: bool = False) -> dict[str, Any]:
    """Read subgrid, 2D flow areas, HTAB property tables, and pipe networks from `.gNN.hdf`."""
    out: dict[str, Any] = {
        "path": str(hdf_path),
        "attrs": {},
        "cross_sections_count": 0,
        "river_centerlines": [],
        "storage_areas": [],
        "areas_2d": [],
        "bc_lines": [],
        "pipe_networks": [],
        "pipe_conduits_count": 0,
        "pipe_nodes_count": 0,
        "htab": {"has_property_tables": False, "xsec_count": 0, "cell_info_count": 0},
    }
    with RasHdf5File(hdf_path, readonly=True) as h5:
        out["attrs"] = h5.read_attrs("/Geometry")
        if h5.exists("/Geometry/Cross Sections/Attributes"):
            xs_rows = h5.read_compound("/Geometry/Cross Sections/Attributes")
            out["cross_sections_count"] = len(xs_rows)
            hp_starts = [r["HP Start Elev"] for r in xs_rows if r.get("HP Start Elev") is not None]
            out["htab"]["xs_hp_start_range"] = [min(hp_starts), max(hp_starts)] if hp_starts else None
        if h5.exists("/Geometry/Cross Sections/Property Tables/XSEC Info"):
            xi = h5.read_array("/Geometry/Cross Sections/Property Tables/XSEC Info")
            ci = h5.read_array("/Geometry/Cross Sections/Property Tables/Cell Info")
            out["htab"]["has_property_tables"] = True
            out["htab"]["xsec_count"] = int(xi.shape[0]) if xi is not None else 0
            out["htab"]["cell_info_count"] = int(ci.shape[0]) if ci is not None else 0
        if h5.exists("/Geometry/River Centerlines/Attributes"):
            out["river_centerlines"] = h5.read_compound("/Geometry/River Centerlines/Attributes")
        if h5.exists("/Geometry/Storage Areas/Attributes"):
            out["storage_areas"] = h5.read_compound("/Geometry/Storage Areas/Attributes")
        if h5.exists("/Geometry/Boundary Condition Lines/Attributes"):
            out["bc_lines"] = h5.read_compound("/Geometry/Boundary Condition Lines/Attributes")

        if h5.exists("/Geometry/2D Flow Areas"):
            attrs_map: dict[str, dict[str, Any]] = {}
            if h5.exists("/Geometry/2D Flow Areas/Attributes"):
                for r in h5.read_compound("/Geometry/2D Flow Areas/Attributes"):
                    attrs_map[str(r.get("Name", "")).strip()] = r
            for child, kind in h5.list_children("/Geometry/2D Flow Areas"):
                if kind != "group":
                    continue
                gpath = f"/Geometry/2D Flow Areas/{child}"
                gattrs = h5.read_attrs(gpath)
                centers = h5.read_array(f"{gpath}/Cells Center Coordinate")
                min_el = h5.read_array(f"{gpath}/Cells Minimum Elevation")
                surf_area = h5.read_array(f"{gpath}/Cells Surface Area")
                mann = h5.read_array(f"{gpath}/Cells Center Manning's n")
                perim = h5.read_array(f"{gpath}/Perimeter")
                fp_coords = h5.read_array(f"{gpath}/FacePoints Coordinate")
                row = attrs_map.get(child, {})
                valid_min = min_el[~((min_el != min_el) | (min_el > 1e20) | (min_el < -1e20))] if min_el is not None and len(min_el) else []
                entry: dict[str, Any] = {
                    "name": child,
                    "cell_count": int(row.get("Cell Count") or (len(centers) if centers is not None else 0)),
                    "total_cell_entries": int(len(centers)) if centers is not None else 0,
                    "facepoint_count": int(len(fp_coords)) if fp_coords is not None else 0,
                    "default_manning": row.get("Mann"),
                    "dx": row.get("Spacing dx"),
                    "dy": row.get("Spacing dy"),
                    "extents": gattrs.get("Extents"),
                    "min_cell_elevation": float(min(valid_min)) if len(valid_min) else None,
                    "max_cell_elevation": float(max(valid_min)) if len(valid_min) else None,
                    "mean_manning": float(mann.mean()) if mann is not None and len(mann) else None,
                    "total_surface_area": float(surf_area[surf_area > 0].sum()) if surf_area is not None and len(surf_area) else None,
                    "perimeter": perim.tolist() if perim is not None else [],
                }
                if include_points and centers is not None:
                    entry["cells_center"] = centers.tolist()
                    if min_el is not None:
                        entry["cells_min_elev"] = min_el.tolist()
                out["areas_2d"].append(entry)

        if h5.exists("/Geometry/Pipe Networks/Attributes"):
            pnets = h5.read_compound("/Geometry/Pipe Networks/Attributes")
            out["pipe_networks"] = pnets
        if h5.exists("/Geometry/Pipe Conduits/Attributes"):
            pcon = h5.read_compound("/Geometry/Pipe Conduits/Attributes", max_rows=5000)
            out["pipe_conduits_count"] = len(pcon)
        if h5.exists("/Geometry/Pipe Nodes/Attributes"):
            pnd = h5.read_compound("/Geometry/Pipe Nodes/Attributes", max_rows=5000)
            out["pipe_nodes_count"] = len(pnd)
    return out


def parse_steady_flow(flow_path: Path) -> dict[str, Any]:
    """Parse `.fNN` steady flow file."""
    lines = flow_path.read_text(encoding="utf-8", errors="replace").splitlines()
    title = ""
    num_profiles = 0
    profile_names: list[str] = []
    reach_flows: list[dict[str, Any]] = []
    boundaries: list[dict[str, Any]] = []

    i = 0
    while i < len(lines):
        ln = lines[i]
        if ln.startswith("Flow Title="):
            title = ln.split("=", 1)[1].strip()
        elif ln.startswith("Number of Profiles="):
            num_profiles = int(_safe_float(ln.split("=", 1)[1]))
        elif ln.startswith("Profile Names="):
            profile_names = [p.strip() for p in ln.split("=", 1)[1].split(",") if p.strip()]
        elif ln.startswith("River Rch & RM="):
            parts = ln.split("=", 1)[1].split(",")
            river = parts[0].strip() if len(parts) > 0 else ""
            reach = parts[1].strip() if len(parts) > 1 else ""
            rs = parts[2].strip() if len(parts) > 2 else ""
            n_q = max(1, num_profiles)
            vals, next_i = _read_counted_pairs(lines, i + 1, n_q)
            reach_flows.append({"river": river, "reach": reach, "rs": rs, "flows": vals})
            i = next_i
            continue
        elif ln.startswith("Boundary for River Rch & Prof#="):
            parts = [p.strip() for p in ln.split("=", 1)[1].split(",")]
            river = parts[0] if len(parts) > 0 else ""
            reach = parts[1] if len(parts) > 1 else ""
            prof = parts[2] if len(parts) > 2 else ""
            bc: dict[str, Any] = {"river": river, "reach": reach, "profile": prof}
            j = i + 1
            while j < len(lines) and not lines[j].startswith(("Boundary for ", "River Rch & RM=", "Flow Title=")):
                sub = lines[j]
                if sub.startswith(("Up Type=", "Dn Type=", "Up Slope=", "Dn Slope=", "Up Known WS=", "Dn Known WS=")):
                    k, v = sub.split("=", 1)
                    bc[k.strip()] = v.strip()
                j += 1
            boundaries.append(bc)
            i = j
            continue
        i += 1

    return {
        "kind": "steady",
        "path": str(flow_path),
        "ext": flow_path.suffix.lstrip(".").lower(),
        "title": title,
        "num_profiles": num_profiles,
        "profile_names": profile_names,
        "reach_flows": reach_flows,
        "boundaries": boundaries,
    }


def parse_unsteady_flow(flow_path: Path) -> dict[str, Any]:
    """Parse `.uNN` unsteady flow file cleanly."""
    lines = flow_path.read_text(encoding="utf-8", errors="replace").splitlines()
    title = ""
    program_version = ""
    use_restart = False
    boundaries: list[dict[str, Any]] = []

    i = 0
    while i < len(lines):
        ln = lines[i]
        if ln.startswith("Flow Title="):
            title = ln.split("=", 1)[1].strip()
        elif ln.startswith("Program Version="):
            program_version = ln.split("=", 1)[1].strip()
        elif ln.startswith("Use Restart="):
            use_restart = "-1" in ln or "= 1" in ln
        elif ln.startswith("Boundary Location="):
            raw_loc = ln.split("=", 1)[1]
            parts = [p.strip() for p in raw_loc.split(",")]
            bc: dict[str, Any] = {
                "river": parts[0] if len(parts) > 0 else "",
                "reach": parts[1] if len(parts) > 1 else "",
                "rs": parts[2] if len(parts) > 2 else "",
                "storage_area": parts[5] if len(parts) > 5 else "",
                "sa_2d": parts[5] if len(parts) > 5 else "",
                "bc_line": parts[7] if len(parts) > 7 else "",
                "bc_type": None,
                "interval": "",
                "series_key": None,
                "values": [],
                "extra": {},
            }
            j = i + 1
            while j < len(lines) and not lines[j].startswith("Boundary Location="):
                sub = lines[j]
                matched_series = False
                for key in (
                    "Flow Hydrograph=",
                    "Stage Hydrograph=",
                    "Lateral Inflow Hydrograph=",
                    "Uniform Lateral Inflow Hydrograph=",
                    "Stage/Flow Hydrograph=",
                    "Precipitation Hydrograph=",
                    "GW Flow Hydrograph=",
                ):
                    if sub.startswith(key):
                        cnt = int(_safe_float(sub.split("=", 1)[1]))
                        vals, next_j = _read_counted_pairs(lines, j + 1, cnt)
                        bc["bc_type"] = key.rstrip("=")
                        bc["series_key"] = key.rstrip("=")
                        bc["values"] = vals
                        j = next_j
                        matched_series = True
                        break
                if matched_series:
                    continue
                if sub.startswith("Interval="):
                    bc["interval"] = sub.split("=", 1)[1].strip()
                elif sub.startswith("Friction Slope="):
                    bc["bc_type"] = bc["bc_type"] or "Normal Depth"
                    bc["extra"]["friction_slope"] = _safe_float(sub.split("=", 1)[1].split(",")[0])
                elif sub.startswith("Rating Curve="):
                    bc["bc_type"] = "Rating Curve"
                elif sub.startswith("Flow Ratio="):
                    bc["extra"]["flow_ratio"] = sub.split("=", 1)[1].strip()
                j += 1
            if bc["values"]:
                bc["count"] = len(bc["values"])
                bc["min_value"] = min(bc["values"])
                bc["max_value"] = max(bc["values"])
            else:
                bc["count"] = 0
                bc["min_value"] = None
                bc["max_value"] = None
            boundaries.append(bc)
            i = j
            continue
        i += 1

    return {
        "kind": "unsteady",
        "path": str(flow_path),
        "ext": flow_path.suffix.lstrip(".").lower(),
        "title": title,
        "program_version": program_version,
        "use_restart": use_restart,
        "boundaries": boundaries,
    }


def parse_quasi_flow(quasi_path: Path) -> dict[str, Any]:
    """Parse XML `.qNN` quasi-unsteady flow file."""
    text = quasi_path.read_text(encoding="utf-8", errors="replace").strip()
    root = ET.fromstring(text)
    fi = root.find("FileInfo")
    bcs: list[dict[str, Any]] = []
    bc_root = root.find("Boundary_Conditions")
    if bc_root is not None:
        for node in bc_root.findall("Node"):
            btype_el = node.find("Boundary")
            flows_el = node.find("Flows")
            stages_el = node.find("Stages")
            dur_el = node.find("Durations")
            bcs.append(
                {
                    "river": node.attrib.get("River", ""),
                    "reach": node.attrib.get("Reach", ""),
                    "rs": node.attrib.get("RS", ""),
                    "type": btype_el.attrib.get("Type", "") if btype_el is not None else "",
                    "flows": [ _safe_float(v) for v in (flows_el.attrib.values() if flows_el is not None else []) ],
                    "stages": [ _safe_float(v) for v in (stages_el.attrib.values() if stages_el is not None else []) ],
                    "durations": [ _safe_float(v) for v in (dur_el.attrib.values() if dur_el is not None else []) ],
                }
            )
    return {
        "kind": "quasi",
        "path": str(quasi_path),
        "ext": quasi_path.suffix.lstrip(".").lower(),
        "title": fi.attrib.get("Title", "") if fi is not None else "",
        "version": fi.attrib.get("Version", "") if fi is not None else "",
        "boundaries": bcs,
    }


def parse_sediment_file(sed_path: Path) -> dict[str, Any]:
    """Parse XML or ASCII `.sNN` sediment transport file."""
    raw = sed_path.read_text(encoding="utf-8", errors="replace").strip()
    if not raw.startswith("<"):
        return {
            "kind": "sediment",
            "format": "non-xml",
            "path": str(sed_path),
            "ext": sed_path.suffix.lstrip(".").lower(),
            "line_count": len(raw.splitlines()),
        }
    root = ET.fromstring(raw)
    fi = root.find("FileInfo")
    tf = root.find("Transport")
    sm = root.find("Sorting")
    bs = root.find("Bed_Shear")
    grain_classes: list[dict[str, Any]] = []
    gc_el = root.find("Grain_Classes")
    if gc_el is not None:
        labels = gc_el.find("Labels")
        mids = gc_el.find("Midpoints")
        if labels is not None:
            for k, lbl in labels.attrib.items():
                if k.startswith("Label") and k[5:].isdigit():
                    idx = int(k[5:])
                    mid = _safe_float(mids.attrib.get(f"Midpoint{idx}", "0")) if mids is not None else None
                    grain_classes.append({"index": idx, "label": lbl, "midpoint_mm": mid})
    gradations: list[str] = [s.attrib.get("Name", "") for s in root.findall("./Bed_Gradation/Sample")]
    return {
        "kind": "sediment",
        "format": "xml",
        "path": str(sed_path),
        "ext": sed_path.suffix.lstrip(".").lower(),
        "title": fi.attrib.get("Title", "") if fi is not None else "",
        "version": fi.attrib.get("Version", "") if fi is not None else "",
        "transport_function": tf.attrib.get("Function", "") if tf is not None else "",
        "sorting_method": sm.attrib.get("Method", "") if sm is not None else "",
        "bed_shear_method": bs.attrib.get("Method", "") if bs is not None else "",
        "grain_classes": grain_classes,
        "bed_gradations": gradations,
    }


def parse_bco(bco_path: Path) -> dict[str, Any]:
    """Parse `.bcoNN` volume conservation summary file."""
    text = bco_path.read_text(encoding="utf-8", errors="replace")
    out: dict[str, Any] = {
        "path": str(bco_path),
        "total_flux_in": None,
        "total_flux_out": None,
        "starting_volume": None,
        "ending_volume": None,
        "mass_balance_error_percent": None,
        "raw_tail": text.splitlines()[-25:],
    }
    patterns = {
        "total_flux_in": re.compile(r"Total Boundary Flux In\s*:\s*([+-]?\d+(?:\.\d+)?)"),
        "total_flux_out": re.compile(r"Total Boundary Flux Out\s*:\s*([+-]?\d+(?:\.\d+)?)"),
        "starting_volume": re.compile(r"Starting Volume\s*:\s*([+-]?\d+(?:\.\d+)?)"),
        "ending_volume": re.compile(r"Ending Volume\s*:\s*([+-]?\d+(?:\.\d+)?)"),
        "mass_balance_error_percent": re.compile(r"Mass Balance Error \(%\)\s*:\s*([+-]?\d+(?:\.\d+)?)"),
    }
    for key, pat in patterns.items():
        m = pat.search(text)
        if m:
            v = float(m.group(1))
            if not math.isnan(v):
                out[key] = v
    return out
