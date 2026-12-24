"""Offline comparison view of the same structured result consumed by AI clients."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from .envelope import EXIT_VALIDATION, RasCliError, sanitize_json


def export_comparison_html(comparison: dict[str, Any], out_html: Path | str) -> dict[str, Any]:
    """Export already-aligned data; never recalculate a tolerance or change its verdict."""
    reference = comparison.get("reference") or {}
    candidate = comparison.get("candidate") or {}
    axis = (reference.get("axis") or {}).get("values") or []
    if not axis or not (len(axis) == len(reference.get("values", [])) == len(candidate.get("values", [])) == len(comparison.get("differences", []))):
        raise RasCliError("INVALID_COMPARISON", "Comparison view requires nonempty, aligned series.", exit_code=EXIT_VALIDATION)
    out = Path(out_html).resolve()
    if out.suffix.lower() not in (".html", ".htm"):
        raise RasCliError("INVALID_VIEW_PATH", "Comparison output must use .html or .htm.", exit_code=EXIT_VALIDATION)
    data = json.dumps(sanitize_json(comparison), ensure_ascii=False, allow_nan=False).replace("</", "<\\/")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(_TEMPLATE.replace("__COMPARISON_DATA__", data), encoding="utf-8")
    return {"path": str(out), "kind": "result_series_comparison", "samples": len(axis), "snapshot": True}


_TEMPLATE = r'''<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>HEC-RAS 结果对比</title>
<style>
:root{color-scheme:light;font-family:system-ui,"Microsoft YaHei",sans-serif;color:#183043;background:#eef3f7}
body{max-width:1180px;margin:auto;padding:24px}h1{font-size:26px;margin-bottom:8px}h2{font-size:18px}
.sub{color:#52677a;line-height:1.7}.card{background:white;border:1px solid #d4dee7;border-radius:10px;padding:20px;margin:16px 0}
.metrics{display:flex;flex-wrap:wrap;gap:24px}.metric span{display:block;color:#52677a;font-size:13px}.metric strong{font-size:23px}
pre{white-space:pre-wrap;overflow-wrap:anywhere;font-size:12px}svg{display:block;width:100%;height:auto}svg text{font:12px system-ui;fill:#52677a}
.legend{display:flex;gap:24px;font-size:14px}.ref{color:#1169a8}.cand{color:#b54e09}.diff{color:#7443a5}
input[type=range]{width:100%;accent-color:#1169a8}output{display:block;min-height:26px;line-height:1.6}
.table-wrap{overflow:auto;max-height:360px}table{border-collapse:collapse;width:100%;font-size:13px}th,td{text-align:right;border-bottom:1px solid #e2e8ee;padding:8px}th:first-child,td:first-child{text-align:left}th{position:sticky;top:0;background:#f4f7fa}tr.active{background:#e7f3ff}
#status{font-weight:600}#notes{line-height:1.6}button{padding:7px 12px;border:1px solid #aebdc9;background:white;border-radius:5px;cursor:pointer}
@media(max-width:600px){body{padding:12px}.card{padding:12px}.metrics{gap:16px}}
</style></head><body>
<h1>HEC-RAS 结果对比</h1><p class="sub">同一位置、同一变量的结果快照。只评价所选样本，不代表整个求解器与原版等价。</p>
<section class="card"><div id="status"></div><p id="selection" class="sub"></p><div id="metrics" class="metrics"></div>
<details><summary>数据来源与选择范围</summary><pre id="sources"></pre></details><ul id="notes"></ul></section>
<section class="card"><h2 id="chartTitle">结果叠图</h2><div class="legend"><span class="ref">蓝色：参考结果</span><span class="cand">橙色：候选结果</span></div>
<svg id="seriesChart" viewBox="0 0 1000 280" role="img" aria-label="参考与候选结果叠图"></svg>
<h2>差值（候选 − 参考）</h2><svg id="diffChart" viewBox="0 0 1000 200" role="img" aria-label="候选与参考差值曲线"></svg>
<p class="sub">横轴按样本顺序排列，实际时间或工况标签见下方。缺失数据保留间断。</p>
<label for="sample">查看样本</label><input id="sample" type="range" min="0" value="0" step="1"><output id="readout" for="sample" aria-live="polite"></output></section>
<section class="card"><h2>逐点明细</h2><div class="table-wrap"><table><thead><tr><th>时间 / 工况</th><th>参考</th><th>候选</th><th>差值</th></tr></thead><tbody id="rows"></tbody></table></div></section>
<script id="comparison-data" type="application/json">__COMPARISON_DATA__</script>
<script>
(()=>{'use strict';
const d=JSON.parse(document.getElementById('comparison-data').textContent),r=d.reference,c=d.candidate;
const axis=r.axis.values,unit=r.unit||'单位未知',delta=d.differences,stats=d.statistics||{};
const fmt=x=>typeof x==='number'&&Number.isFinite(x)?Number(x.toPrecision(8)).toString():'缺失';
const text=(id,value)=>document.getElementById(id).textContent=value;
text('status',d.within_tolerance===null||d.within_tolerance===undefined?'未设置验收阈值：仅统计差异':(d.within_tolerance?'所选样本满足阈值':'所选样本未满足阈值')+' · 绝对容差 '+fmt(d.atol)+' '+unit);
text('selection',`${r.variable} · ${unit} · ${axis.length} 个样本 · ${JSON.stringify(r.location)}`);
text('chartTitle',`结果叠图 · ${r.variable} (${unit})`);
text('sources',JSON.stringify({reference:r.source,candidate:c.source,reference_selection:r.selection,candidate_selection:c.selection,axis:r.axis.kind,axis_unit:r.axis.unit,truncated:r.truncated||c.truncated},null,2));
for(const [label,value] of [['最大绝对差',stats.max_abs],['RMSE',stats.rmse],['平均偏差',stats.mean_bias],['缺失样本数',stats.missing_count]]){
 const box=document.createElement('div');box.className='metric';const name=document.createElement('span');name.textContent=label;const val=document.createElement('strong');val.textContent=fmt(value);box.append(name,val);document.getElementById('metrics').append(box);
}
const notes=[...(d.diagnostics||[])];if(r.truncated||c.truncated)notes.push('返回数量受到 limit 限制；当前统计与图表只覆盖返回的样本。');
for(const note of notes){const li=document.createElement('li');li.textContent=typeof note==='string'?note:JSON.stringify(note);document.getElementById('notes').append(li);}
const ns='http://www.w3.org/2000/svg';const el=(tag,attrs={})=>{const e=document.createElementNS(ns,tag);for(const [k,v]of Object.entries(attrs))e.setAttribute(k,v);return e;};
function chart(id,series,colors,height){
 const svg=document.getElementById(id),left=90,right=975,top=20,bottom=height-35;
 const finite=series.flat().filter(v=>typeof v==='number'&&Number.isFinite(v));if(!finite.length)return null;
 let lo=Math.min(...finite),hi=Math.max(...finite);const pad=Math.max((hi-lo)*.08,Math.abs(hi)*1e-6,1e-8);lo-=pad;hi+=pad;
 const x=i=>left+i/Math.max(1,axis.length-1)*(right-left),y=v=>bottom-(v-lo)/(hi-lo)*(bottom-top);
 for(let i=0;i<5;i++){const v=lo+(hi-lo)*i/4,yy=y(v);svg.append(el('line',{x1:left,x2:right,y1:yy,y2:yy,stroke:'#e1e8ef'}));const t=el('text',{x:left-8,y:yy+4,'text-anchor':'end'});t.textContent=fmt(v);svg.append(t);}
 series.forEach((values,si)=>{let path='',pen=false;values.forEach((v,i)=>{if(typeof v!=='number'||!Number.isFinite(v)){pen=false;return;}path+=(pen?'L':'M')+x(i)+' '+y(v)+' ';pen=true;});svg.append(el('path',{d:path,fill:'none',stroke:colors[si],'stroke-width':2}));if(values.length===1&&typeof values[0]==='number')svg.append(el('circle',{cx:x(0),cy:y(values[0]),r:4,fill:colors[si]}));});
 for(const i of [0,axis.length-1]){const t=el('text',{x:x(i),y:height-10,'text-anchor':i===0?'start':'end'});t.textContent=String(axis[i]);svg.append(t);}
 const marker=el('line',{x1:x(0),x2:x(0),y1:top,y2:bottom,stroke:'#516879','stroke-dasharray':'4 4'});svg.append(marker);return i=>{marker.setAttribute('x1',x(i));marker.setAttribute('x2',x(i));};
}
const mark1=chart('seriesChart',[r.values,c.values],['#1169a8','#b54e09'],280),mark2=chart('diffChart',[delta],['#7443a5'],200);
const rows=document.getElementById('rows');axis.forEach((label,i)=>{const tr=document.createElement('tr');for(const v of [String(label),fmt(r.values[i]),fmt(c.values[i]),fmt(delta[i])]){const td=document.createElement('td');td.textContent=v;tr.append(td);}rows.append(tr);});
const slider=document.getElementById('sample');slider.max=String(axis.length-1);let prior=0;
function select(){const i=Number(slider.value);if(mark1)mark1(i);if(mark2)mark2(i);rows.children[prior]?.classList.remove('active');rows.children[i]?.classList.add('active');prior=i;text('readout',`${axis[i]} | 参考 ${fmt(r.values[i])} ${unit} | 候选 ${fmt(c.values[i])} ${unit} | 差值 ${fmt(delta[i])} ${unit}`);}
slider.addEventListener('input',select);select();
})();
</script></body></html>'''
