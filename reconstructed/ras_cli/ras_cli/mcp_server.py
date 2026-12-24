"""Stdio JSON-RPC 2.0 MCP Server for HEC-RAS 7.0.2 (`ras-cli mcp`)."""

from __future__ import annotations

import json
import sys
import traceback
from typing import Any, BinaryIO

from . import __version__
from .envelope import EXIT_VALIDATION, RasCliError, sanitize_json
from .inspect_cmd import (
    inspect_catalog,
    inspect_flow,
    inspect_geom,
    inspect_project,
    inspect_results,
)
from .mutate_cmd import (
    mutate_channel_dredge,
    mutate_diff,
    mutate_flow,
    mutate_manning,
    mutate_plan,
    mutate_rollback,
    validate_project_deck,
)
from .run_cmd import batch_run, run_plan
from .results_query import compare_results, query_results
from .comparison_view import export_comparison_html
from .schema_caps import probe_capabilities
from .view_cmd import export_view_html

RESULT_SELECTION_PROPERTIES = {
    "plan": {"type": "string"},
    "variable": {"type": "string", "enum": ["wse", "flow", "depth", "bed_change"], "default": "wse"},
    "area": {"type": "string", "description": "Exact 2D area name; omit for 1D cross sections"},
    "index": {"type": "integer", "minimum": 0, "default": 0, "description": "Zero-based cross-section or cell index"},
    "start": {"type": "integer", "minimum": 0, "default": 0, "description": "Inclusive time/profile index"},
    "stop": {"type": "integer", "minimum": 1, "description": "Exclusive time/profile index"},
    "stride": {"type": "integer", "minimum": 1, "default": 1},
    "limit": {"type": "integer", "minimum": 1, "maximum": 10000, "default": 1000},
}

MCP_TOOLS: list[dict[str, Any]] = [
    {
        "name": "ras_query_results",
        "description": "Read one identified cross-section/cell series with units, true time/profile labels and explicit truncation. Does not execute a solver.",
        "annotations": {"readOnlyHint": True},
        "inputSchema": {"type": "object", "properties": {"target": {"type": "string"}, **RESULT_SELECTION_PROPERTIES}, "required": ["target"], "additionalProperties": False},
    },
    {
        "name": "ras_compare_results",
        "description": "Compare same-unit, same-location, strictly aligned result series. atol is optional: no tolerance means statistics only, not a pass. Optional out_html exports an offline chart. Comparison is limited to the selected series, not whole-engine equivalence.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "reference": {"type": "string"}, "candidate": {"type": "string"},
                **RESULT_SELECTION_PROPERTIES,
                "atol": {"type": "number", "minimum": 0, "description": "Explicit absolute tolerance in the returned unit"},
                "out_html": {"type": "string", "description": "Optional output HTML path; omitted means read-only"},
            },
            "required": ["reference", "candidate"], "additionalProperties": False,
        },
    },
    {
        "name": "ras_capabilities",
        "description": "Probe reconstructed HEC-RAS 7.0.2 x64 solver binaries, Kinetics DLLs, RVSM DLLs, RasProcess.exe, and HDF5 runtime.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
    },
    {
        "name": "ras_inspect_catalog",
        "description": "Recursively discover HEC-RAS .prj projects, plans, flow modes, geometries, and unit systems in a directory.",
        "inputSchema": {
            "type": "object",
            "properties": {"dir": {"type": "string", "description": "Directory path to scan recursively"}},
            "required": ["dir"],
        },
    },
    {
        "name": "ras_inspect_project",
        "description": "Inspect project metadata, plans (.pNN), geometries (.gNN), flows, sediment, WQ, and DSS references.",
        "inputSchema": {
            "type": "object",
            "properties": {"prj": {"type": "string", "description": "Path to .prj file or project directory"}},
            "required": ["prj"],
        },
    },
    {
        "name": "ras_inspect_geom",
        "description": "Inspect 1D rivers/reaches/cross-sections/structures, storage areas, 2D flow areas, pipe networks, and HTAB info.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "target": {"type": "string", "description": "Path to .prj, .gNN, or .gNN.hdf"},
                "plan": {"type": "string", "description": "Optional plan ID (e.g. p01)"},
                "include_points": {"type": "boolean", "default": False},
            },
            "required": ["target"],
        },
    },
    {
        "name": "ras_inspect_flow",
        "description": "Inspect steady (.fNN), unsteady (.uNN), quasi-unsteady (.qNN), or sediment (.sNN) data.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "target": {"type": "string", "description": "Path to .prj or flow/sediment file"},
                "plan": {"type": "string", "description": "Optional plan ID"},
            },
            "required": ["target"],
        },
    },
    {
        "name": "ras_inspect_results",
        "description": "Inspect steady profiles, unsteady 1D/2D/pipe time series, sediment bed change, WQ concentrations, and .bcoNN conservation.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "target": {"type": "string", "description": "Path to .prj, .pNN, .pNN.hdf, or .wqNN.hdf"},
                "plan": {"type": "string", "description": "Optional plan ID"},
            },
            "required": ["target"],
        },
    },
    {
        "name": "ras_mutate",
        "description": "Perform declarative hydraulic deck mutations with backup snapshot & validation (manning, channel-dredge, flow, plan, diff, rollback).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "op": {
                    "type": "string",
                    "enum": ["manning", "channel-dredge", "flow", "plan", "diff", "rollback"],
                },
                "prj": {"type": "string", "description": "Path to .prj file or project directory"},
                "plan": {"type": "string"},
                "geom": {"type": "string"},
                "zone": {"type": "string", "enum": ["lob", "ch", "rob", "all"], "default": "all"},
                "set": {"type": "number"},
                "scale": {"type": "number"},
                "river": {"type": "string"},
                "reach": {"type": "string"},
                "rs": {"type": "string"},
                "rs_min": {"type": "number"},
                "rs_max": {"type": "number"},
                "invert_delta": {"type": "number"},
                "width_scale": {"type": "number"},
                "flows": {"type": "string", "description": "Comma-separated steady discharge profiles"},
                "from_file": {"type": "string"},
                "clone_to": {"type": "string"},
                "title": {"type": "string"},
                "comp_interval": {"type": "string"},
                "output_interval": {"type": "string"},
                "sim_date": {"type": "string"},
                "snapshot": {"type": "string"},
                "dry_run": {"type": "boolean", "default": False},
            },
            "required": ["op", "prj"],
        },
    },
    {
        "name": "ras_validate",
        "description": "Run structural geometry, station monotonicity, bank containment, Manning positivity, and plan checks.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "prj": {"type": "string"},
                "plan": {"type": "string"},
            },
            "required": ["prj"],
        },
    },
    {
        "name": "ras_run",
        "description": "Stage and execute reconstructed 64-bit HEC-RAS solver in an isolated PATH environment.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "prj": {"type": "string"},
                "plan": {"type": "string"},
                "engine": {
                    "type": "string",
                    "enum": ["auto", "geom", "steady", "unsteady", "unsteadysed", "quasised", "wq", "rvsm"],
                    "default": "auto",
                },
                "sandbox": {"type": "string"},
                "shorten_hours": {"type": "number"},
                "timeout": {"type": "integer", "default": 300},
            },
            "required": ["prj"],
        },
    },
    {
        "name": "ras_batch",
        "description": "Run parallel multi-scenario simulations from a JSON batch specification and compute comparative sensitivity metrics, with optional HTML and CSV sensitivity reports.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "spec": {"type": "string", "description": "Path to batch specification JSON file"},
                "workers": {"type": "integer", "default": 3},
                "report_html": {"type": "string", "description": "Optional path to write a self-contained HTML sensitivity summary report"},
                "report_csv": {"type": "string", "description": "Optional path to write a CSV sensitivity summary table"},
            },
            "required": ["spec"],
        },
    },
    {
        "name": "ras_export_view",
        "description": "Export a self-contained zero-dependency HTML5/Canvas2D interactive hydraulic viewer (.prj/.hdf) or HEC-DSS 6/7 explorer (.dss), with optional 1D comparison overlay.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "target": {"type": "string", "description": "Path to .prj, .pNN.hdf, or .dss"},
                "out_html": {"type": "string", "description": "Destination HTML output path"},
                "plan": {"type": "string"},
                "compare_hdf": {"type": "string", "description": "Optional comparison/baseline HDF5 or .prj path for 1D longitudinal profile overlay and signed diff subplot"},
                "filter": {"type": "string", "description": "Optional case-insensitive pathname substring filter when target is a .dss file"},
                "max_records": {"type": "integer", "minimum": 0, "description": "Optional maximum plottable DSS records to embed when target is a .dss file"},
            },
            "required": ["target", "out_html"],
        },
    },
]


def dispatch_mcp_tool(name: str, args: dict[str, Any]) -> Any:
    """Execute one MCP tool call cleanly and return JSON-serializable data."""
    if name in ("ras_query_results", "ras_compare_results"):
        selection = {key: args[key] for key in RESULT_SELECTION_PROPERTIES if key in args}
        if name == "ras_query_results":
            return query_results(args["target"], **selection)
        data = compare_results(args["reference"], args["candidate"], atol=args.get("atol"), **selection)
        if args.get("out_html"):
            data["view"] = export_comparison_html(data, args["out_html"])
        return data
    if name == "ras_capabilities":
        return probe_capabilities()
    if name == "ras_inspect_catalog":
        return inspect_catalog(args["dir"])
    if name == "ras_inspect_project":
        return inspect_project(args["prj"])
    if name == "ras_inspect_geom":
        return inspect_geom(args["target"], plan=args.get("plan"), include_points=bool(args.get("include_points", False)))
    if name == "ras_inspect_flow":
        return inspect_flow(args["target"], plan=args.get("plan"))
    if name == "ras_inspect_results":
        return inspect_results(args["target"], plan=args.get("plan"))
    if name == "ras_validate":
        data = validate_project_deck(args["prj"], plan=args.get("plan"))
        if not data["valid"]:
            raise RasCliError("VALIDATION_FAILED", "Structural deck validation failed.", exit_code=EXIT_VALIDATION, details=data)
        return data
    if name == "ras_mutate":
        op = args["op"]
        prj = args["prj"]
        dry = bool(args.get("dry_run", False))
        if op == "manning":
            return mutate_manning(
                prj,
                plan=args.get("plan"),
                geom=args.get("geom"),
                zone=args.get("zone", "all"),
                set_val=args.get("set"),
                scale=args.get("scale"),
                river=args.get("river"),
                reach=args.get("reach"),
                rs_min=args.get("rs_min"),
                rs_max=args.get("rs_max"),
                dry_run=dry,
            )
        if op == "channel-dredge":
            return mutate_channel_dredge(
                prj,
                plan=args.get("plan"),
                geom=args.get("geom"),
                invert_delta=float(args.get("invert_delta", 0.0)),
                width_scale=float(args.get("width_scale", 1.0)),
                river=args.get("river"),
                reach=args.get("reach"),
                rs_min=args.get("rs_min"),
                rs_max=args.get("rs_max"),
                dry_run=dry,
            )
        if op == "flow":
            return mutate_flow(
                prj,
                plan=args.get("plan"),
                flow_file=args.get("flow_file"),
                flows_csv=args.get("flows"),
                scale=args.get("scale"),
                from_file=args.get("from_file"),
                river=args.get("river"),
                reach=args.get("reach"),
                rs=args.get("rs"),
                dry_run=dry,
            )
        if op == "plan":
            return mutate_plan(
                prj,
                plan=args.get("plan"),
                clone_to=args.get("clone_to"),
                title=args.get("title"),
                comp_interval=args.get("comp_interval"),
                output_interval=args.get("output_interval"),
                sim_date=args.get("sim_date"),
                dry_run=dry,
            )
        if op == "diff":
            return mutate_diff(prj, snapshot=args.get("snapshot"))
        if op == "rollback":
            return mutate_rollback(prj, snapshot=args.get("snapshot"))
        raise RasCliError("UNKNOWN_MUTATE_OP", f"Unsupported mutate op: {op}")
    if name == "ras_run":
        return run_plan(
            args["prj"],
            plan=args.get("plan"),
            engine=args.get("engine", "auto"),
            sandbox=args.get("sandbox"),
            shorten_hours=args.get("shorten_hours"),
            timeout=int(args.get("timeout", 300)),
        )
    if name == "ras_batch":
        return batch_run(
            args["spec"],
            workers=int(args.get("workers", 3)),
            report_html=args.get("report_html"),
            report_csv=args.get("report_csv"),
        )
    if name == "ras_export_view":
        extra: dict[str, Any] = {}
        if args.get("filter") is not None:
            extra["filter_text"] = args.get("filter")
        if args.get("max_records") is not None:
            extra["max_records"] = int(args["max_records"])
        return export_view_html(
            args["target"],
            args["out_html"],
            plan=args.get("plan"),
            compare_hdf=args.get("compare_hdf"),
            **extra,
        )
    raise RasCliError("UNKNOWN_TOOL", f"Unknown MCP tool: {name}")


def _read_exact(stream: BinaryIO, nbytes: int) -> bytes:
    buf = bytearray()
    while len(buf) < nbytes:
        chunk = stream.read(nbytes - len(buf))
        if not chunk:
            break
        buf.extend(chunk)
    return bytes(buf)


def _read_rpc_message(stream: BinaryIO) -> tuple[dict[str, Any] | None, str]:
    """Read either `Content-Length` framed JSON-RPC or newline-delimited JSON-RPC."""
    while True:
        line = stream.readline()
        if not line:
            return None, "ndjson"
        stripped = line.strip()
        if not stripped:
            continue
        low = stripped.lower()
        if low.startswith(b"content-length:"):
            length = int(low.split(b":", 1)[1].strip())
            # Drain remaining header lines up to blank line
            while True:
                hdr = stream.readline()
                if not hdr or hdr in (b"\r\n", b"\n"):
                    break
            body = _read_exact(stream, length)
            if not body:
                return None, "content-length"
            return json.loads(body.decode("utf-8")), "content-length"
        if stripped.startswith((b"{", b"[")):
            return json.loads(stripped.decode("utf-8")), "ndjson"


def _write_rpc_message(stream: BinaryIO, payload: dict[str, Any], framing: str) -> None:
    body = json.dumps(sanitize_json(payload), separators=(",", ":"), ensure_ascii=False, allow_nan=False).encode("utf-8")
    if framing == "content-length":
        header = f"Content-Length: {len(body)}\r\n\r\n".encode("ascii")
        stream.write(header + body)
    else:
        stream.write(body + b"\n")
    stream.flush()


def serve_mcp_stdio() -> int:
    """Run blocking stdio JSON-RPC 2.0 MCP loop until stdin closes."""
    inp = sys.stdin.buffer
    out = sys.stdout.buffer

    while True:
        try:
            msg, framing = _read_rpc_message(inp)
        except Exception as exc:
            err_resp = {
                "jsonrpc": "2.0",
                "id": None,
                "error": {"code": -32700, "message": f"Parse error: {exc}"},
            }
            _write_rpc_message(out, err_resp, "ndjson")
            continue

        if msg is None:
            return 0

        req_id = msg.get("id")
        method = msg.get("method", "")
        params = msg.get("params") or {}

        # Notifications do not expect responses
        if req_id is None:
            continue

        try:
            if method == "initialize":
                proto = params.get("protocolVersion")
                version = proto if isinstance(proto, str) and proto else "2024-11-05"
                result = {
                    "protocolVersion": version,
                    "capabilities": {"tools": {"listChanged": False}},
                    "serverInfo": {"name": "ras-cli-mcp", "version": __version__},
                }
            elif method == "ping":
                result = {}
            elif method == "tools/list":
                result = {"tools": MCP_TOOLS}
            elif method == "tools/call":
                tname = params.get("name", "")
                targs = params.get("arguments") or {}
                try:
                    tdata = dispatch_mcp_tool(tname, targs)
                    envelope = {"ok": True, "tool": tname, "data": tdata}
                    result = {
                        "content": [{"type": "text", "text": json.dumps(sanitize_json(envelope), indent=2, allow_nan=False)}],
                        "structuredContent": sanitize_json(envelope),
                        "isError": False,
                    }
                except RasCliError as rerr:
                    err_env = {"ok": False, "tool": tname, "error": {"code": rerr.code, "message": rerr.message, "details": rerr.details}}
                    result = {
                        "content": [{"type": "text", "text": json.dumps(sanitize_json(err_env), indent=2, allow_nan=False)}],
                        "structuredContent": sanitize_json(err_env),
                        "isError": True,
                    }
                except Exception as exc:
                    err_env = {"ok": False, "tool": tname, "error": {"code": "TOOL_ERROR", "message": str(exc)}}
                    result = {
                        "content": [{"type": "text", "text": json.dumps(sanitize_json(err_env), indent=2, allow_nan=False)}],
                        "structuredContent": sanitize_json(err_env),
                        "isError": True,
                    }
            else:
                _write_rpc_message(
                    out,
                    {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32601, "message": f"Method not found: {method}"}},
                    framing,
                )
                continue

            _write_rpc_message(out, {"jsonrpc": "2.0", "id": req_id, "result": result}, framing)
        except Exception as exc:
            _write_rpc_message(
                out,
                {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "error": {"code": -32603, "message": str(exc), "data": traceback.format_exc()},
                },
                framing,
            )
