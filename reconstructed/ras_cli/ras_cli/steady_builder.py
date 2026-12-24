"""Sync/update HEC-RAS steady `.rNN` solver workfile from mutated `.gNN` and `.fNN`."""

from __future__ import annotations

from pathlib import Path
from typing import Any

from .parsers import format_f8_num, parse_geom_text, parse_steady_flow, wrap_f8_rows


def sync_steady_r_file(r_path: Path, geom_path: Path, flow_path: Path) -> bool:
    """Update Manning's n, Sta/Elev, Bank Sta, and profile flows inside `.rNN` from `.gNN` + `.fNN`."""
    if not r_path.is_file():
        return False

    old_text = r_path.read_text(encoding="utf-8", errors="replace")
    eol = "\r\n" if "\r\n" in old_text else "\n"
    lines = old_text.splitlines()

    gdata = parse_geom_text(geom_path)
    fdata = parse_steady_flow(flow_path)

    # Map (reach_lower, rs_lower) -> XsTextBlock
    xs_map: dict[tuple[str, str], Any] = {}
    for xs in gdata["cross_sections"]:
        xs_map[(xs.reach.strip().lower(), xs.rs.strip().lower())] = xs

    out_lines: list[str] = []
    i = 0
    n_lines = len(lines)
    updated_any = False

    while i < n_lines:
        ln = lines[i]

        # 1. Sync Flow Data section if number of profiles matches cleanly
        if ln.strip() == "Section - Flow Data" and fdata["reach_flows"]:
            out_lines.append(ln)
            i += 1
            # Map ordered list of XSs to match node indices in Flow Data
            xs_order = {
                (xs.river.strip().lower(), xs.reach.strip().lower(), xs.rs.strip().lower()): idx + 1
                for idx, xs in enumerate(gdata["cross_sections"])
            }
            rf_list = fdata["reach_flows"]
            n_prof = fdata["num_profiles"] or (len(rf_list[0]["flows"]) if rf_list else 1)
            # Check whether original Flow Data count matches cleanly; if so rewrite profiles from .fNN
            j = i
            while j < n_lines and not lines[j].startswith("Section - "):
                j += 1
            orig_block = lines[i:j]
            # Extract profile headers from orig_block or .fNN
            pnames = fdata.get("profile_names") or [f"PF {p+1}" for p in range(n_prof)]
            # Preserve exact node indices if orig_block already aligns
            orig_pairs: list[tuple[str, str, list[int]]] = []
            k = 0
            while k < len(orig_block):
                hdr = orig_block[k]
                k += 1
                # Native workfile header is count[0:8], control[8:16],
                # profile name[16:32]. Splitting on whitespace shifts the
                # name into the control field and produces blank HDF names.
                try:
                    cnt = int(hdr[:8].strip())
                except ValueError:
                    break
                control = hdr[8:16].ljust(8)
                pname = hdr[16:32].strip()
                vals: list[float] = []
                while k < len(orig_block) and len(vals) < cnt * 2:
                    raw = orig_block[k]
                    for off in range(0, len(raw), 8):
                        sub = raw[off : off + 8].strip()
                        if sub:
                            vals.append(float(sub))
                    k += 1
                node_idxs = [int(round(vals[m])) for m in range(1, min(len(vals), cnt * 2), 2)]
                orig_pairs.append((pname, control, node_idxs))

            if len(orig_pairs) == n_prof and len(rf_list) == len(orig_pairs[0][2]):
                for pi in range(n_prof):
                    pname_raw = (pnames[pi] if pi < len(pnames) and pnames[pi] else orig_pairs[pi][0])
                    node_idxs = orig_pairs[pi][2]
                    out_lines.append(f"{format_f8_num(float(len(rf_list)))}{orig_pairs[pi][1]}{pname_raw[:16].ljust(16)}")
                    flat_q: list[float] = []
                    for ri, rf in enumerate(rf_list):
                        qval = rf["flows"][pi] if pi < len(rf["flows"]) else rf["flows"][-1]
                        nidx = xs_order.get(
                            (rf["river"].strip().lower(), rf["reach"].strip().lower(), rf["rs"].strip().lower()),
                            node_idxs[ri],
                        )
                        flat_q.extend([qval, float(nidx)])
                    out_lines.extend(wrap_f8_rows(flat_q, per_line=10))
                updated_any = True
                i = j
                continue
            out_lines.extend(orig_block)
            i = j
            continue

        # 2. Sync Cross-Section NODE   1 blocks
        if ln.startswith("NODE   1") and len(ln) >= 32:
            reach_tok = ln[8:24].strip().lower()
            rs_tok = ln[24:32].strip().lower()
            xs = xs_map.get((reach_tok, rs_tok))
            if xs is not None and i + 2 < n_lines:
                out_lines.append(ln)
                i += 1
                # Copy one line (flag line e.g. "1 F")
                out_lines.append(lines[i])
                i += 1
                # Station/Elev count line
                try:
                    old_npts = int(float(lines[i].strip()))
                except ValueError:
                    old_npts = -1
                if old_npts > 0:
                    i += 1
                    # Skip old Sta/Elev coordinate lines (up to ceil(old_npts*2 / 10) lines)
                    n_se_lines = (old_npts * 2 + 9) // 10
                    i += n_se_lines
                    out_lines.append(format_f8_num(float(len(xs.sta_elev))))
                    flat_se: list[float] = []
                    for s, e in xs.sta_elev:
                        flat_se.extend([s, e])
                    out_lines.extend(wrap_f8_rows(flat_se, per_line=10))
                    updated_any = True
                # Advance to "Section - XS Manning's/Roughness Data"
                while i < n_lines and not lines[i].startswith(("Section - XS Manning's/Roughness Data", "NODE   ")):
                    out_lines.append(lines[i])
                    i += 1
                if i < n_lines and lines[i].startswith("Section - XS Manning's/Roughness Data"):
                    out_lines.append(lines[i])
                    i += 1
                    # Header line: "<cnt>       F       F       0"
                    hdr_line = lines[i]
                    toks = hdr_line.split()
                    old_mn_cnt = int(float(toks[0])) if toks else 0
                    suffix_hdr = hdr_line[8:] if len(hdr_line) > 8 else "       F       F       0"
                    new_mn_cnt = len(xs.manning_triplets)
                    out_lines.append(f"{format_f8_num(float(new_mn_cnt))}{suffix_hdr}")
                    i += 1
                    # Skip old Manning lines
                    n_mn_lines = (old_mn_cnt * 2 + 9) // 10 if old_mn_cnt > 0 else 1
                    i += n_mn_lines
                    flat_mn: list[float] = []
                    for ms, mn, _ in xs.manning_triplets:
                        flat_mn.extend([ms, mn])
                    out_lines.extend(wrap_f8_rows(flat_mn, per_line=10))
                    # Next line contains Bank Sta at columns [32:40] and [40:48]
                    if i < n_lines and xs.bank_left is not None and xs.bank_right is not None:
                        bline = lines[i]
                        prefix = bline[:32].ljust(32)
                        suffix = bline[48:] if len(bline) > 48 else ""
                        out_lines.append(prefix + format_f8_num(xs.bank_left) + format_f8_num(xs.bank_right) + suffix)
                        i += 1
                    updated_any = True
                continue

        out_lines.append(ln)
        i += 1

    if updated_any:
        r_path.write_text(eol.join(out_lines) + eol, encoding="utf-8")
    return updated_any
