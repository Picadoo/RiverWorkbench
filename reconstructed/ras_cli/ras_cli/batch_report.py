"""Self-contained HTML & CSV sensitivity report generators for `ras-cli batch` / `sweep`."""

from __future__ import annotations

import csv
import json
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from .envelope import sanitize_json

CSV_COLUMNS = [
    "scenario",
    "ok",
    "engine_mode",
    "plan",
    "mutations_applied",
    "mutation_summary",
    "wse_max",
    "delta_wse_max",
    "upstream_wse",
    "delta_upstream_wse",
    "max_depth_2d",
    "flow_max",
    "mass_balance_error_pct",
    "elapsed_sec",
    "result_hdf",
    "error",
]


def format_mutation_summary(mutations: list[dict[str, Any]] | None) -> str:
    """Format a compact human-readable description of scenario mutations."""
    if not mutations:
        return "baseline"
    parts: list[str] = []
    for m in mutations:
        if not isinstance(m, dict):
            parts.append(str(m))
            continue
        op = str(m.get("op") or "mutate").strip()
        kv = [
            f"{k}={v}"
            for k, v in m.items()
            if k not in ("op", "plan", "geom", "flow_file") and v is not None
        ]
        parts.append(f"{op}({', '.join(kv)})" if kv else op)
    return "; ".join(parts)


def build_batch_report_payload(batch_result: dict[str, Any]) -> dict[str, Any]:
    """Normalize `batch_run` output into a structured sensitivity report payload."""
    scenarios = batch_result.get("scenarios") or []
    sensitivity = batch_result.get("sensitivity") or []
    sens_by_name = {str(s.get("name")): s for s in sensitivity if isinstance(s, dict)}

    rows: list[dict[str, Any]] = []
    source_items = scenarios if scenarios else sensitivity
    for idx, item in enumerate(source_items):
        name = str(item.get("name") or f"scenario_{idx + 1}")
        sens = sens_by_name.get(name, item)
        metrics = item.get("metrics") or {}
        wse_max = sens.get("wse_max")
        if wse_max is None:
            wse_max = metrics.get("wse_max") if metrics.get("wse_max") is not None else metrics.get("wse_2d_max")
        up_wse = sens.get("upstream_wse")
        if up_wse is None:
            up_wse = metrics.get("upstream_wse_prof1") if metrics.get("upstream_wse_prof1") is not None else metrics.get("upstream_peak_wse")
        mut_summary = sens.get("mutation_summary") or item.get("mutation_summary")
        if not mut_summary:
            mut_summary = format_mutation_summary(item.get("mutations"))

        rows.append(
            {
                "scenario": name,
                "ok": bool(item.get("ok", sens.get("ok", False))),
                "engine_mode": item.get("engine_mode") or metrics.get("mode") or "",
                "plan": item.get("plan") or "",
                "mutations_applied": int(item.get("mutations_applied", len(item.get("mutations") or []))),
                "mutation_summary": mut_summary,
                "wse_max": wse_max,
                "delta_wse_max": sens.get("delta_wse_max"),
                "upstream_wse": up_wse,
                "delta_upstream_wse": sens.get("delta_upstream_wse"),
                "max_depth_2d": sens.get("max_depth_2d") if sens.get("max_depth_2d") is not None else metrics.get("max_depth_2d"),
                "flow_max": sens.get("flow_max") if sens.get("flow_max") is not None else metrics.get("flow_max"),
                "mass_balance_error_pct": (
                    sens.get("mass_balance_error_pct")
                    if sens.get("mass_balance_error_pct") is not None
                    else metrics.get("mass_balance_error_pct")
                ),
                "elapsed_sec": item.get("elapsed_sec") if item.get("elapsed_sec") is not None else sens.get("elapsed_sec"),
                "result_hdf": item.get("result_hdf") or "",
                "error": item.get("error") or "",
            }
        )

    passed = sum(1 for r in rows if r["ok"])
    failed = len(rows) - passed
    base_row = next((r for r in rows if r["ok"]), rows[0] if rows else None)

    def _extrema(key: str) -> tuple[float | None, float | None]:
        vals = [float(r[key]) for r in rows if r.get(key) is not None]
        if not vals:
            return None, None
        return max(vals), min(vals)

    max_dw, min_dw = _extrema("delta_wse_max")
    max_du, min_du = _extrema("delta_upstream_wse")

    return sanitize_json(
        {
            "spec_path": batch_result.get("spec_path"),
            "workers": batch_result.get("workers"),
            "scenario_count": len(rows),
            "passed_count": passed,
            "failed_count": failed,
            "wall_elapsed_sec": batch_result.get("wall_elapsed_sec"),
            "generated_at": datetime.now(timezone.utc).isoformat(),
            "baseline": {
                "scenario": base_row["scenario"] if base_row else None,
                "wse_max": base_row["wse_max"] if base_row else None,
                "upstream_wse": base_row["upstream_wse"] if base_row else None,
            },
            "summary": {
                "max_delta_wse_max": max_dw,
                "min_delta_wse_max": min_dw,
                "max_delta_upstream_wse": max_du,
                "min_delta_upstream_wse": min_du,
            },
            "rows": rows,
        }
    )


def export_batch_report_csv(batch_result: dict[str, Any], out_csv: Path | str) -> dict[str, Any]:
    """Write a flat RFC-4180 CSV sensitivity summary table for a batch sweep."""
    payload = build_batch_report_payload(batch_result)
    rows = payload["rows"]
    out_p = Path(out_csv)
    out_p.parent.mkdir(parents=True, exist_ok=True)
    with out_p.open("w", encoding="utf-8", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=CSV_COLUMNS, lineterminator="\n")
        writer.writeheader()
        for row in rows:
            writer.writerow({k: ("" if row.get(k) is None else row.get(k)) for k in CSV_COLUMNS})
    return {
        "path": str(out_p),
        "kind": "batch_sensitivity_csv",
        "rows": len(rows),
        "size_bytes": out_p.stat().st_size,
    }


def render_batch_report_html(payload: dict[str, Any]) -> str:
    """Render self-contained offline HTML sensitivity report from a normalized payload."""
    data_json = json.dumps(sanitize_json(payload), separators=(",", ":"), ensure_ascii=False, allow_nan=False).replace("</", "<\\/")
    return _HTML_TEMPLATE.replace("__RAS_BATCH_REPORT_DATA__", data_json)


def export_batch_report_html(batch_result: dict[str, Any], out_html: Path | str) -> dict[str, Any]:
    """Write a self-contained zero-CDN HTML sensitivity summary report."""
    payload = build_batch_report_payload(batch_result)
    html_text = render_batch_report_html(payload)
    out_p = Path(out_html)
    out_p.parent.mkdir(parents=True, exist_ok=True)
    out_p.write_text(html_text, encoding="utf-8")
    return {
        "path": str(out_p),
        "kind": "batch_sensitivity_report",
        "scenarios": payload["scenario_count"],
        "passed": payload["passed_count"],
        "failed": payload["failed_count"],
        "size_bytes": out_p.stat().st_size,
    }


_HTML_TEMPLATE = r'''<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>HEC-RAS 批量敏感性分析报告</title>
<style>
:root{color-scheme:light;--bg:#f4f6f7;--paper:#fff;--ink:#1c343d;--muted:#637780;--line:#dfe7ea;--accent:#087f8c;--accent-soft:#e8f5f4;--pos:#c84b31;--neg:#087f8c;--ok:#15803d;--bad:#b91c1c;--font:"Segoe UI","Microsoft YaHei",system-ui,sans-serif}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:14px/1.55 var(--font)}
.shell{max-width:1280px;margin:0 auto;padding:24px 28px 40px}
.topbar{display:flex;justify-content:space-between;align-items:flex-start;gap:16px;flex-wrap:wrap;padding-bottom:18px;border-bottom:1px solid var(--line)}
h1{margin:0;font-size:24px;font-weight:600;letter-spacing:-.02em}.sub{color:var(--muted);font-size:12px;margin-top:6px}
.actions{display:flex;gap:10px;align-items:center}
button,select,input{font:inherit}
.btn{border:1px solid #c9d8dc;border-radius:7px;background:#fff;color:var(--ink);padding:7px 14px;font-size:12px;cursor:pointer}
.btn:hover{background:var(--accent-soft);border-color:var(--accent);color:var(--accent)}
.kpi-row{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:14px;margin:20px 0}
.kpi{background:var(--paper);border:1px solid var(--line);border-radius:12px;padding:15px 18px}
.kpi .lbl{font-size:11px;color:var(--muted)}.kpi .val{font-size:22px;font-weight:600;margin-top:4px;font-variant-numeric:tabular-nums}
.card{background:var(--paper);border:1px solid var(--line);border-radius:14px;padding:20px 22px;margin-bottom:20px}
.card-head{display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap;margin-bottom:14px}
.card-head h2{margin:0;font-size:16px;font-weight:600}
.controls{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.controls select,.controls input{border:1px solid var(--line);border-radius:7px;padding:6px 10px;font-size:12px;background:#fff;color:var(--ink)}
.chart-wrap{width:100%;overflow-x:auto}
svg#chartSvg{display:block;width:100%;height:auto;min-width:560px}
svg text{font:12px var(--font);fill:var(--ink)}
svg .axis-lbl{font-size:11px;fill:var(--muted)}
.table-wrap{overflow-x:auto}
table{width:100%;border-collapse:collapse;font-size:13px;font-variant-numeric:tabular-nums}
th,td{padding:10px 10px;border-bottom:1px solid var(--line);text-align:right;white-space:nowrap}
th:first-child,td:first-child,th:nth-child(2),td:nth-child(2),th:nth-child(3),td:nth-child(3){text-align:left}
th{background:#f7fafb;color:#455d66;font-weight:600;cursor:pointer;user-select:none;position:sticky;top:0}
th:hover{background:#edf4f5;color:var(--accent)}
th .arrow{margin-left:4px;font-size:10px;color:var(--accent)}
tr:hover td{background:#f9fcfc}
.pill{display:inline-block;padding:2px 8px;border-radius:999px;font-size:11px;font-weight:600}
.pill.ok{background:#dcfce7;color:var(--ok)}.pill.bad{background:#fee2e2;color:var(--bad)}
.delta-pos{color:var(--pos);font-weight:600}.delta-neg{color:var(--neg);font-weight:600}
.mut-cell{max-width:280px;overflow:hidden;text-overflow:ellipsis;color:#4a6068}
.foot{color:var(--muted);font-size:11px;display:flex;justify-content:space-between;flex-wrap:wrap;gap:8px;margin-top:8px}
@media(max-width:640px){.shell{padding:14px}}
</style>
</head>
<body>
<div class="shell">
  <header class="topbar">
    <div>
      <h1>HEC-RAS 批量参数敏感性分析报告</h1>
      <div class="sub" id="reportMeta">正在加载场景数据…</div>
    </div>
    <div class="actions">
      <button class="btn" id="btnExportCsv" type="button">导出 CSV</button>
    </div>
  </header>

  <section class="kpi-row" id="kpiRow" aria-label="敏感性关键指标"></section>

  <section class="card">
    <div class="card-head">
      <h2 id="chartTitle">方案对比图</h2>
      <div class="controls">
        <label for="metricSelect">对比指标</label>
        <select id="metricSelect">
          <option value="delta_upstream_wse">上游水位变化 ΔUpstream WSE</option>
          <option value="delta_wse_max">最高水位变化 ΔMax WSE</option>
          <option value="upstream_wse">上游水位 Upstream WSE</option>
          <option value="wse_max">最高水位 Max WSE</option>
          <option value="flow_max">最大流量 Max Flow</option>
          <option value="elapsed_sec">运行耗时 Elapsed (s)</option>
        </select>
      </div>
    </div>
    <div class="chart-wrap">
      <svg id="chartSvg" role="img" aria-label="批量敏感性方案对比图"></svg>
    </div>
  </section>

  <section class="card">
    <div class="card-head">
      <h2>方案明细表（点击列标题排序）</h2>
      <div class="controls">
        <input id="filterInput" type="search" placeholder="筛选方案名或参数…" aria-label="筛选方案" />
      </div>
    </div>
    <div class="table-wrap">
      <table id="scenarioTable">
        <thead>
          <tr>
            <th data-sort="scenario">方案<span class="arrow"></span></th>
            <th data-sort="ok">状态<span class="arrow"></span></th>
            <th data-sort="mutation_summary">参数扰动<span class="arrow"></span></th>
            <th data-sort="wse_max">最高水位<span class="arrow"></span></th>
            <th data-sort="delta_wse_max">Δ 最高水位<span class="arrow"></span></th>
            <th data-sort="upstream_wse">上游水位<span class="arrow"></span></th>
            <th data-sort="delta_upstream_wse">Δ 上游水位<span class="arrow"></span></th>
            <th data-sort="flow_max">最大流量<span class="arrow"></span></th>
            <th data-sort="mass_balance_error_pct">水量误差 %<span class="arrow"></span></th>
            <th data-sort="elapsed_sec">耗时 (s)<span class="arrow"></span></th>
          </tr>
        </thead>
        <tbody id="tableBody"></tbody>
      </table>
    </div>
  </section>

  <footer class="foot">
    <span id="footSpec"></span>
    <span id="footTime"></span>
  </footer>
</div>

<script id="ras-batch-report-data" type="application/json">__RAS_BATCH_REPORT_DATA__</script>
<script>
(function () {
  "use strict";
  const DATA = JSON.parse(document.getElementById("ras-batch-report-data").textContent || "{}");
  const rows = DATA.rows || [];
  const state = { sortKey: "scenario", sortDir: 1, filter: "", metric: "delta_upstream_wse" };

  // Pick best default metric that has non-null data
  const metricOrder = ["delta_upstream_wse", "delta_wse_max", "upstream_wse", "wse_max", "flow_max", "elapsed_sec"];
  for (const key of metricOrder) {
    if (rows.some(r => typeof r[key] === "number" && Number.isFinite(r[key]))) {
      state.metric = key;
      break;
    }
  }
  const metricSelect = document.getElementById("metricSelect");
  metricSelect.value = state.metric;

  function fmt(v, d = 4) {
    if (v === null || v === undefined || Number.isNaN(Number(v))) return "—";
    const n = Number(v);
    if (!Number.isFinite(n)) return "—";
    const f = n.toFixed(d);
    return n !== 0 && Number(f) === 0 ? n.toExponential(2) : f;
  }
  function fmtSigned(v, d = 4) {
    if (v === null || v === undefined || !Number.isFinite(Number(v))) return "—";
    const n = Number(v);
    return (n > 0 ? "+" : "") + fmt(n, d);
  }

  document.getElementById("reportMeta").textContent =
    `共 ${DATA.scenario_count || rows.length} 个方案 · 成功 ${DATA.passed_count ?? 0} / 失败 ${DATA.failed_count ?? 0} · 并行度 ${DATA.workers ?? "—"} · 总耗时 ${fmt(DATA.wall_elapsed_sec, 2)} s`;
  document.getElementById("footSpec").textContent = `配置文件：${DATA.spec_path || "未注明"}`;
  document.getElementById("footTime").textContent = `生成时间：${DATA.generated_at || "未注明"}`;

  const base = DATA.baseline || {};
  const sum = DATA.summary || {};
  const kpis = [
    ["方案总数", `${DATA.scenario_count ?? rows.length}`],
    ["通过 / 失败", `${DATA.passed_count ?? 0} / ${DATA.failed_count ?? 0}`],
    ["基准最高水位", fmt(base.wse_max, 3)],
    ["最大正向 ΔWSE", fmtSigned(sum.max_delta_upstream_wse ?? sum.max_delta_wse_max, 4)],
    ["最大负向 ΔWSE", fmtSigned(sum.min_delta_upstream_wse ?? sum.min_delta_wse_max, 4)],
    ["总挂钟耗时", `${fmt(DATA.wall_elapsed_sec, 2)} s`]
  ];
  const kpiRow = document.getElementById("kpiRow");
  for (const [lbl, val] of kpis) {
    const box = document.createElement("div");
    box.className = "kpi";
    const l = document.createElement("div"); l.className = "lbl"; l.textContent = lbl;
    const v = document.createElement("div"); v.className = "val"; v.textContent = val;
    box.append(l, v);
    kpiRow.appendChild(box);
  }

  function filteredSortedRows() {
    const q = state.filter.trim().toLowerCase();
    const list = rows.filter(r => {
      if (!q) return true;
      return String(r.scenario || "").toLowerCase().includes(q)
        || String(r.mutation_summary || "").toLowerCase().includes(q)
        || (r.ok ? "pass ok" : "fail error").includes(q);
    });
    const key = state.sortKey;
    const dir = state.sortDir;
    return list.slice().sort((a, b) => {
      const av = a[key], bv = b[key];
      const an = av === null || av === undefined || av === "";
      const bn = bv === null || bv === undefined || bv === "";
      if (an && bn) return 0;
      if (an) return 1;
      if (bn) return -1;
      if (typeof av === "number" && typeof bv === "number") return (av - bv) * dir;
      if (typeof av === "boolean" && typeof bv === "boolean") return (Number(av) - Number(bv)) * dir;
      return String(av).localeCompare(String(bv)) * dir;
    });
  }

  const SVG_NS = "http://www.w3.org/2000/svg";
  function svgEl(tag, attrs) {
    const el = document.createElementNS(SVG_NS, tag);
    for (const [k, v] of Object.entries(attrs || {})) el.setAttribute(k, String(v));
    return el;
  }

  function renderChart(displayRows) {
    const svg = document.getElementById("chartSvg");
    while (svg.firstChild) svg.removeChild(svg.firstChild);
    const key = state.metric;
    const isDelta = key.startsWith("delta_");
    const opt = metricSelect.querySelector(`option[value="${key}"]`);
    document.getElementById("chartTitle").textContent = `方案对比图 · ${opt ? opt.textContent : key}`;

    const rowH = 34, padL = 175, padR = 95, padT = 20, padB = 30;
    const w = 960;
    const h = Math.max(120, padT + padB + displayRows.length * rowH);
    svg.setAttribute("viewBox", `0 0 ${w} ${h}`);

    const vals = displayRows.map(r => r[key]).filter(v => typeof v === "number" && Number.isFinite(v));
    if (!vals.length) {
      const t = svgEl("text", { x: 24, y: 48, class: "axis-lbl" });
      t.textContent = "当前所选指标没有可绘制的数值。";
      svg.appendChild(t);
      return;
    }

    let lo = Math.min(...vals), hi = Math.max(...vals);
    if (isDelta) {
      const mag = Math.max(Math.abs(lo), Math.abs(hi), 1e-4);
      lo = -mag * 1.15;
      hi = mag * 1.15;
    } else {
      const span = Math.max(Math.abs(hi - lo), Math.abs(hi) * 0.05, 1e-4);
      lo = Math.min(0, lo - span * 0.1);
      hi = hi + span * 0.1;
    }
    const toX = v => padL + ((v - lo) / Math.max(1e-9, hi - lo)) * (w - padL - padR);
    const zeroX = toX(Math.max(lo, Math.min(hi, 0)));

    for (let i = 0; i <= 4; i++) {
      const gv = lo + (hi - lo) * i / 4;
      const gx = toX(gv);
      svg.appendChild(svgEl("line", { x1: gx, x2: gx, y1: padT, y2: h - padB, stroke: "#e6eef0", "stroke-width": 1 }));
      const lbl = svgEl("text", { x: gx, y: h - 10, "text-anchor": "middle", class: "axis-lbl" });
      lbl.textContent = isDelta ? fmtSigned(gv, 3) : fmt(gv, 3);
      svg.appendChild(lbl);
    }
    svg.appendChild(svgEl("line", { x1: zeroX, x2: zeroX, y1: padT, y2: h - padB, stroke: "#6c818a", "stroke-width": 1.3 }));

    displayRows.forEach((r, i) => {
      const cy = padT + i * rowH + rowH * 0.5;
      const nameTxt = svgEl("text", { x: padL - 10, y: cy + 4, "text-anchor": "end" });
      nameTxt.textContent = String(r.scenario || "").slice(0, 24);
      svg.appendChild(nameTxt);

      const v = r[key];
      if (typeof v === "number" && Number.isFinite(v)) {
        const vx = toX(v);
        const bx = Math.min(zeroX, vx);
        const bw = Math.max(2, Math.abs(vx - zeroX));
        const fill = !r.ok ? "#9ca3af" : isDelta ? (v > 0 ? "#c84b31" : v < 0 ? "#087f8c" : "#64748b") : "#087f8c";
        const rect = svgEl("rect", { x: bx, y: cy - 9, width: bw, height: 18, rx: 4, fill });
        const title = svgEl("title");
        title.textContent = `${r.scenario}: ${isDelta ? fmtSigned(v, 5) : fmt(v, 5)} (${r.mutation_summary || ""})`;
        rect.appendChild(title);
        svg.appendChild(rect);

        const valTxt = svgEl("text", {
          x: v >= 0 ? Math.max(vx, zeroX) + 6 : Math.min(vx, zeroX) - 6,
          y: cy + 4,
          "text-anchor": v >= 0 ? "start" : "end",
          class: "axis-lbl"
        });
        valTxt.textContent = isDelta ? fmtSigned(v, 4) : fmt(v, 3);
        svg.appendChild(valTxt);
      }
    });
  }

  function renderTable(displayRows) {
    const tbody = document.getElementById("tableBody");
    while (tbody.firstChild) tbody.removeChild(tbody.firstChild);
    for (const r of displayRows) {
      const tr = document.createElement("tr");
      const tdName = document.createElement("td"); tdName.textContent = r.scenario; tr.appendChild(tdName);
      const tdOk = document.createElement("td");
      const pill = document.createElement("span");
      pill.className = "pill " + (r.ok ? "ok" : "bad");
      pill.textContent = r.ok ? "PASS" : "FAIL";
      if (r.error) pill.title = r.error;
      tdOk.appendChild(pill);
      tr.appendChild(tdOk);
      const tdMut = document.createElement("td");
      tdMut.className = "mut-cell";
      tdMut.textContent = r.mutation_summary || "baseline";
      tdMut.title = r.mutation_summary || "";
      tr.appendChild(tdMut);

      const cells = [
        [fmt(r.wse_max, 4), ""],
        [fmtSigned(r.delta_wse_max, 5), r.delta_wse_max > 0 ? "delta-pos" : r.delta_wse_max < 0 ? "delta-neg" : ""],
        [fmt(r.upstream_wse, 4), ""],
        [fmtSigned(r.delta_upstream_wse, 5), r.delta_upstream_wse > 0 ? "delta-pos" : r.delta_upstream_wse < 0 ? "delta-neg" : ""],
        [fmt(r.flow_max, 2), ""],
        [fmt(r.mass_balance_error_pct, 4), ""],
        [fmt(r.elapsed_sec, 3), ""]
      ];
      for (const [text, cls] of cells) {
        const td = document.createElement("td");
        if (cls) td.className = cls;
        td.textContent = text;
        tr.appendChild(td);
      }
      tbody.appendChild(tr);
    }
    document.querySelectorAll("th[data-sort]").forEach(th => {
      const arrow = th.querySelector(".arrow");
      if (arrow) arrow.textContent = th.dataset.sort === state.sortKey ? (state.sortDir > 0 ? "▲" : "▼") : "";
    });
  }

  function render() {
    const displayRows = filteredSortedRows();
    renderChart(displayRows);
    renderTable(displayRows);
  }

  document.querySelectorAll("th[data-sort]").forEach(th => {
    th.addEventListener("click", () => {
      const key = th.dataset.sort;
      if (state.sortKey === key) state.sortDir *= -1;
      else { state.sortKey = key; state.sortDir = 1; }
      render();
    });
  });
  document.getElementById("filterInput").addEventListener("input", e => {
    state.filter = e.target.value;
    render();
  });
  metricSelect.addEventListener("change", () => {
    state.metric = metricSelect.value;
    render();
  });

  function csvEscape(v) {
    if (v === null || v === undefined) return "";
    const s = String(v);
    return /[",\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
  }
  function buildCsvContent() {
    const cols = ["scenario","ok","engine_mode","plan","mutations_applied","mutation_summary","wse_max","delta_wse_max","upstream_wse","delta_upstream_wse","max_depth_2d","flow_max","mass_balance_error_pct","elapsed_sec","result_hdf","error"];
    const lines = [cols.join(",")];
    for (const r of filteredSortedRows()) {
      lines.push(cols.map(c => csvEscape(r[c])).join(","));
    }
    return lines.join("\r\n") + "\r\n";
  }
  document.getElementById("btnExportCsv").onclick = () => {
    const blob = new Blob(["\uFEFF" + buildCsvContent()], { type: "text/csv;charset=utf-8;" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = "ras_batch_sensitivity.csv";
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  };

  render();
})();
</script>
</body>
</html>
'''
