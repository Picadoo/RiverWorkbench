"""CLI-Anything live runtime capability probe and machine-readable JSON schema."""

from __future__ import annotations

import platform
import sys
from pathlib import Path
from typing import Any

from . import SCHEMA_VERSION, __version__
from .config import (
    DIST_BIN64_DIR,
    DIST_KINETICS_DIR,
    DIST_RAS_ROOT,
    DIST_RASPROCESS_EXE,
    DIST_X64_DIR,
    EXAMPLES_ROOT,
    REPO_ROOT,
    STAGER_SCRIPT,
)
from .dss_cmd import probe_dss_core
from .hdf5_io import get_hdf5_version
from .siam_cmd import probe_siam_cli

ENGINE_ROLES = {
    "RasSteady.exe": {"mode": "steady", "role": "1D Steady Flow Solver"},
    "RasGeomPreprocess.exe": {"mode": "geom", "role": "1D/2D Geometry & HTAB Preprocessor"},
    "RasUnsteady.exe": {"mode": "unsteady", "role": "1D/2D/Pipe Unsteady Hydraulics Solver"},
    "RasUnsteadySediment.exe": {"mode": "unsteadysed", "role": "1D/2D Unsteady Sediment Transport Solver"},
    "RasQuasiSediment.exe": {"mode": "quasised", "role": "1D Quasi-Unsteady Sediment Solver"},
    "RasWaterQuality.exe": {"mode": "wq", "role": "1D/2D/SA Water Quality Transport & Kinetics Solver"},
    "RasQuasiRVSM.exe": {"mode": "rvsm", "role": "Riverine Vegetation & Shoreline Mechanics Host"},
}


def probe_capabilities() -> dict[str, Any]:
    """Probe reconstructed HEC-RAS 7.0.2 runtime binaries, kinetics DLLs, and stager."""
    engines: list[dict[str, Any]] = []
    if DIST_X64_DIR.is_dir():
        for exe in sorted(DIST_X64_DIR.glob("*.exe"), key=lambda p: p.name.lower()):
            meta = ENGINE_ROLES.get(exe.name, {"mode": "auxiliary", "role": "Native x64 Binary"})
            engines.append(
                {
                    "name": exe.name,
                    "path": str(exe),
                    "size_bytes": exe.stat().st_size,
                    "mode": meta["mode"],
                    "role": meta["role"],
                    "present": True,
                }
            )

    kinetics_dlls: list[dict[str, Any]] = []
    if DIST_KINETICS_DIR.is_dir():
        for dll in sorted(DIST_KINETICS_DIR.glob("*.dll"), key=lambda p: p.name.lower()):
            kinetics_dlls.append(
                {
                    "name": dll.name,
                    "path": str(dll),
                    "size_bytes": dll.stat().st_size,
                }
            )

    rvsm_dlls: list[dict[str, Any]] = []
    if DIST_X64_DIR.is_dir():
        for dll in sorted(DIST_X64_DIR.glob("RVSM*.dll"), key=lambda p: p.name.lower()):
            rvsm_dlls.append(
                {
                    "name": dll.name,
                    "path": str(dll),
                    "size_bytes": dll.stat().st_size,
                }
            )

    dotnet_hosts: list[dict[str, Any]] = []
    for exe_name in (
        "RasProcess.exe",
        "PipeServer.exe",
        "KineticsInterface.exe",
        "Ras3DViewer.exe",
        "RasMapper.exe",
    ):
        p = DIST_RAS_ROOT / exe_name
        dotnet_hosts.append(
            {
                "name": exe_name,
                "path": str(p),
                "present": p.is_file(),
                "size_bytes": p.stat().st_size if p.is_file() else 0,
            }
        )

    try:
        hdf5_info = get_hdf5_version()
    except (OSError, AttributeError) as exc:
        hdf5_info = {"available": False, "version": None, "detail": str(exc)}
    dss_core_info = probe_dss_core()
    siam_cli_info = probe_siam_cli()
    return {
        "cli_version": __version__,
        "capability_scope": "File/runtime availability only; this probe does not establish numerical accuracy or equivalence to the original engines.",
        "result_services": {
            "query": "results query", "compare": "results compare",
            "variables": ["wse", "flow", "depth", "bed_change"],
            "default_limit": 1000,
            "maximum_limit": 10000,
            "maximum_dataset_elements": 2000000,
            "alignment": "Strict location, unit and time/profile alignment; no implicit interpolation.",
        },
        "schema_version": SCHEMA_VERSION,
        "repo_root": str(REPO_ROOT),
        "dist_root": str(DIST_RAS_ROOT),
        "x64_dir": str(DIST_X64_DIR),
        "bin64_dir": str(DIST_BIN64_DIR),
        "rasprocess_present": DIST_RASPROCESS_EXE.is_file(),
        "stager_present": STAGER_SCRIPT.is_file(),
        "examples_present": EXAMPLES_ROOT.is_dir(),
        "hdf5": hdf5_info,
        "dss_native_core": dss_core_info,
        "siam_cli": siam_cli_info,
        "python": {
            "executable": sys.executable,
            "version": platform.python_version(),
            "architecture": platform.architecture()[0],
        },
        "engines": engines,
        "rvsm_dlls": rvsm_dlls,
        "kinetics_dlls": kinetics_dlls,
        "dotnet_hosts": dotnet_hosts,
        "supported_run_engines": ["auto"] + [
            item["mode"] for item in engines if item["mode"] != "auxiliary"
        ],
    }


COMMAND_SCHEMAS: dict[str, Any] = {
    "capabilities": {
        "description": "Probe reconstructed HEC-RAS 7.0.2 x64 binaries, kinetics libraries, RVSM DLLs, RasProcess.exe, HDF5 runtime, native HEC-DSS core, and native SIAM CLI.",
        "args": [],
        "options": [{"name": "--json", "type": "boolean", "default": False}],
        "output_keys": ["engines", "kinetics_dlls", "rvsm_dlls", "dotnet_hosts", "hdf5", "dss_native_core", "siam_cli"],
    },
    "schema": {
        "description": "Emit CLI-Anything machine-readable schema for all commands or a single command.",
        "args": [],
        "options": [
            {"name": "--command", "type": "string", "required": False},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "inspect catalog": {
        "description": "Recursively discover HEC-RAS .prj projects, plans, flow modes, geometries, and units under a directory.",
        "args": [{"name": "dir", "type": "path", "required": True}],
        "options": [{"name": "--json", "type": "boolean", "default": False}],
    },
    "inspect project": {
        "description": "Inspect project metadata, plans (.pNN), geometries (.gNN), flows, sediment, WQ, and DSS references.",
        "args": [{"name": "prj", "type": "path", "required": True}],
        "options": [{"name": "--json", "type": "boolean", "default": False}],
    },
    "inspect geom": {
        "description": "Inspect 1D rivers/reaches/cross-sections/structures, storage areas, 2D flow areas, pipe networks, and .gNN.hdf attributes.",
        "args": [{"name": "target", "type": "path", "required": True}],
        "options": [
            {"name": "--plan", "type": "string", "required": False},
            {"name": "--include-points", "type": "boolean", "default": False},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "inspect flow": {
        "description": "Inspect steady (.fNN), unsteady (.uNN), quasi-unsteady (.qNN), or sediment (.sNN) files.",
        "args": [{"name": "target", "type": "path", "required": True}],
        "options": [
            {"name": "--plan", "type": "string", "required": False},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "inspect results": {
        "description": "Inspect steady profiles, unsteady 1D/SA time series & envelopes, 2D cell WSE/depth/bed-change, pipe networks, WQ, and .bcoNN volume conservation.",
        "args": [{"name": "target", "type": "path", "required": True}],
        "options": [
            {"name": "--plan", "type": "string", "required": False},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "mutate manning": {
        "description": "Scale or set Manning's n values for lob/ch/rob/all across filtered reaches and river stations.",
        "args": [{"name": "prj", "type": "path", "required": True}],
        "options": [
            {"name": "--plan", "type": "string"},
            {"name": "--geom", "type": "string"},
            {"name": "--zone", "type": "enum[lob,ch,rob,all]", "default": "all"},
            {"name": "--set", "type": "float"},
            {"name": "--scale", "type": "float"},
            {"name": "--river", "type": "string"},
            {"name": "--reach", "type": "string"},
            {"name": "--rs-min", "type": "float"},
            {"name": "--rs-max", "type": "float"},
            {"name": "--dry-run", "type": "boolean", "default": False},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "mutate channel-dredge": {
        "description": "Adjust main channel invert elevation and/or top width between bank stations.",
        "args": [{"name": "prj", "type": "path", "required": True}],
        "options": [
            {"name": "--plan", "type": "string"},
            {"name": "--geom", "type": "string"},
            {"name": "--invert-delta", "type": "float", "default": 0.0},
            {"name": "--width-scale", "type": "float", "default": 1.0},
            {"name": "--river", "type": "string"},
            {"name": "--reach", "type": "string"},
            {"name": "--rs-min", "type": "float"},
            {"name": "--rs-max", "type": "float"},
            {"name": "--dry-run", "type": "boolean", "default": False},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "mutate flow": {
        "description": "Override steady flows (.fNN) or scale/import unsteady hydrographs (.uNN).",
        "args": [{"name": "prj", "type": "path", "required": True}],
        "options": [
            {"name": "--plan", "type": "string"},
            {"name": "--flow-file", "type": "string"},
            {"name": "--flows", "type": "string(comma-separated floats)"},
            {"name": "--scale", "type": "float"},
            {"name": "--from-file", "type": "path(csv/json)"},
            {"name": "--river", "type": "string"},
            {"name": "--reach", "type": "string"},
            {"name": "--rs", "type": "string"},
            {"name": "--dry-run", "type": "boolean", "default": False},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "mutate plan": {
        "description": "Clone a plan .pNN to a new ID or patch simulation window / computation interval.",
        "args": [{"name": "prj", "type": "path", "required": True}],
        "options": [
            {"name": "--plan", "type": "string"},
            {"name": "--clone-to", "type": "string"},
            {"name": "--title", "type": "string"},
            {"name": "--comp-interval", "type": "string"},
            {"name": "--output-interval", "type": "string"},
            {"name": "--sim-date", "type": "string(DDMMMYYYY,HHMM,DDMMMYYYY,HHMM)"},
            {"name": "--dry-run", "type": "boolean", "default": False},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "mutate validate": {
        "description": "Run structural geometry, plan, and flow integrity checks on a HEC-RAS project.",
        "args": [{"name": "prj", "type": "path", "required": True}],
        "options": [{"name": "--plan", "type": "string"}, {"name": "--json", "type": "boolean", "default": False}],
    },
    "mutate diff": {
        "description": "Compute unified diff against latest snapshot backup in .ras_cli_backup/.",
        "args": [{"name": "prj", "type": "path", "required": True}],
        "options": [{"name": "--snapshot", "type": "string"}, {"name": "--json", "type": "boolean", "default": False}],
    },
    "mutate rollback": {
        "description": "Restore files from snapshot backup in .ras_cli_backup/.",
        "args": [{"name": "prj", "type": "path", "required": True}],
        "options": [{"name": "--snapshot", "type": "string"}, {"name": "--json", "type": "boolean", "default": False}],
    },
    "run": {
        "description": "Stage plan and execute pure 64-bit reconstructed HEC-RAS solver in isolated environment.",
        "args": [{"name": "prj", "type": "path", "required": True}],
        "options": [
            {"name": "--plan", "type": "string"},
            {"name": "--engine", "type": "enum[auto,geom,steady,unsteady,unsteadysed,quasised,wq,rvsm]", "default": "auto"},
            {"name": "--sandbox", "type": "path"},
            {"name": "--shorten-hours", "type": "float"},
            {"name": "--timeout", "type": "integer", "default": 300},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "batch": {
        "description": "Execute parallel multi-plan or parameter sweep sandboxes and return comparative sensitivity metrics (alias: sweep).",
        "args": [{"name": "spec", "type": "path(json)", "required": True}],
        "options": [
            {"name": "--workers", "type": "integer", "default": 3},
            {"name": "--report-html", "type": "path"},
            {"name": "--report-csv", "type": "path"},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "sweep": {
        "description": "Alias for `batch`: execute parallel parameter sweep sandboxes with optional HTML/CSV sensitivity reports.",
        "args": [{"name": "spec", "type": "path(json)", "required": True}],
        "options": [
            {"name": "--workers", "type": "integer", "default": 3},
            {"name": "--report-html", "type": "path"},
            {"name": "--report-csv", "type": "path"},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "view": {
        "description": "Export self-contained interactive HTML5/Canvas2D viewer (for HEC-RAS .prj/.hdf with optional 1D comparison overlay, or direct .dss DSS-6/DSS-7 explorer) or serve live HTTP viewer API.",
        "args": [{"name": "target", "type": "path", "required": True}],
        "options": [
            {"name": "--plan", "type": "string"},
            {"name": "--compare-hdf", "type": "path"},
            {"name": "--filter", "type": "string"},
            {"name": "--max-records", "type": "integer"},
            {"name": "--theme", "type": "enum[dark,light]", "default": "light"},
            {"name": "--export-html", "type": "path"},
            {"name": "--serve", "type": "boolean", "default": False},
            {"name": "--port", "type": "integer", "default": 8765},
            {"name": "--host", "type": "string", "default": "127.0.0.1"},
            {"name": "--json", "type": "boolean", "default": False},
        ],
    },
    "mcp": {
        "description": "Run stdio JSON-RPC 2.0 MCP server supporting Content-Length and newline-delimited JSON framing.",
        "args": [],
        "options": [],
    },
}


_RESULT_OPTIONS = [
    {"name": "--plan", "type": "string"},
    {"name": "--variable", "type": "enum[wse,flow,depth,bed_change]", "default": "wse"},
    {"name": "--area", "type": "string", "description": "2D area name; omitted selects 1D cross sections"},
    {"name": "--index", "type": "integer", "default": 0, "description": "Zero-based location index"},
    {"name": "--start", "type": "integer", "default": 0, "description": "Inclusive time/profile index"},
    {"name": "--stop", "type": "integer", "description": "Exclusive time/profile index"},
    {"name": "--stride", "type": "integer", "default": 1},
    {"name": "--limit", "type": "integer", "default": 1000},
    {"name": "--json", "type": "boolean", "default": False},
]
COMMAND_SCHEMAS["results query"] = {
    "description": "Query one location with units and real time/profile labels; explicit selection and truncation.",
    "args": [{"name": "target", "type": "path", "required": True}],
    "options": _RESULT_OPTIONS,
    "output_keys": ["source", "variable", "unit", "unit_source", "location", "axis", "values", "selection", "total_count", "truncated", "diagnostics"],
}
COMMAND_SCHEMAS["results compare"] = {
    "description": "Compare aligned result series. No tolerance is assumed; no whole-engine equivalence is claimed.",
    "args": [{"name": "reference", "type": "path", "required": True}, {"name": "candidate", "type": "path", "required": True}],
    "options": _RESULT_OPTIONS + [
        {"name": "--atol", "type": "float", "description": "Optional absolute tolerance in the reported unit"},
        {"name": "--export-html", "type": "path", "description": "Optional standalone comparison viewer"},
    ],
    "output_keys": ["reference", "candidate", "differences", "statistics", "atol", "within_tolerance", "comparison_scope", "diagnostics"],
}
COMMAND_SCHEMAS["dss catalog"] = {
    "description": "List HEC-DSS 6/7 pathnames and record types via native hec_dss_core.dll with optional substring filter and limit.",
    "args": [{"name": "dss_file", "type": "path", "required": True}],
    "options": [
        {"name": "--filter", "type": "string", "required": False, "description": "Case-insensitive pathname substring filter"},
        {"name": "--limit", "type": "integer", "required": False, "description": "Maximum number of records to return"},
        {"name": "--json", "type": "boolean", "default": False},
    ],
    "output_keys": ["file", "dss_version", "dss_version_string", "record_count", "matched_count", "returned_count", "truncated", "type_counts", "records"],
}
COMMAND_SCHEMAS["dss read"] = {
    "description": "Read a HEC-DSS 6/7 time-series (RTS/ITS) or paired-data (PD) record via native hec_dss_core.dll with optional RFC-4180 CSV export.",
    "args": [{"name": "dss_file", "type": "path", "required": True}],
    "options": [
        {"name": "--path", "type": "string", "required": True, "description": "Exact DSS pathname (/A/B/C/D/E/F/)"},
        {"name": "--limit", "type": "integer", "required": False, "description": "Maximum number of samples or ordinates to return"},
        {"name": "--csv", "type": "path", "required": False, "description": "Optional path to write RFC-4180 CSV"},
        {"name": "--json", "type": "boolean", "default": False},
    ],
    "output_keys": ["file", "dss_version", "pathname", "kind", "record_type", "total_count", "returned_count", "truncated", "stats", "csv_exported"],
}
COMMAND_SCHEMAS["siam run"] = {
    "description": "Invoke native x64 SIAM_cli.exe run on a SIAM network JSON and return parsed reach budgets, washload/bed-material splits, and aggradation/degradation summary.",
    "args": [{"name": "network", "type": "path(json)", "required": True}],
    "options": [
        {"name": "--out-json", "type": "path", "required": False, "description": "Optional path to write raw SIAM_cli JSON output"},
        {"name": "--out-csv", "type": "path", "required": False, "description": "Optional path to write per-reach CSV summary"},
        {"name": "--timeout", "type": "integer", "default": 120},
        {"name": "--json", "type": "boolean", "default": False},
    ],
    "output_keys": [
        "input_file",
        "exe_path",
        "out_json",
        "out_csv",
        "tool",
        "version",
        "scenario_name",
        "units",
        "n_reaches",
        "n_grain_classes",
        "grain_classes_mm",
        "network_summary",
        "washload_bed_material_split",
        "aggradation_degradation_summary",
        "reaches",
    ],
}
COMMAND_SCHEMAS["siam compare"] = {
    "description": "Invoke native x64 SIAM_cli.exe compare on baseline vs proposed SIAM network JSONs and return per-reach delta sediment balance.",
    "args": [
        {"name": "baseline", "type": "path(json)", "required": True},
        {"name": "proposed", "type": "path(json)", "required": True},
    ],
    "options": [
        {"name": "--out-json", "type": "path", "required": False, "description": "Optional path to write raw SIAM_cli compare JSON"},
        {"name": "--out-csv", "type": "path", "required": False, "description": "Optional path to write compare CSV summary"},
        {"name": "--timeout", "type": "integer", "default": 120},
        {"name": "--json", "type": "boolean", "default": False},
    ],
    "output_keys": [
        "baseline_file",
        "proposed_file",
        "exe_path",
        "out_json",
        "out_csv",
        "tool",
        "mode",
        "baseline_scenario",
        "proposed_scenario",
        "units",
        "n_reaches",
        "status_changed_count",
        "status_transitions",
        "network_delta",
        "reaches",
    ],
}
COMMAND_SCHEMAS["siam import"] = {
    "description": "Convert HEC-RAS .prj, .gNN, .sNN, or legacy .SiamInput reach data into a SIAM JSON network readable by SIAM_cli.exe.",
    "args": [{"name": "source", "type": "path", "required": True}],
    "options": [
        {"name": "--out", "type": "path(json)", "required": True, "description": "Destination SIAM network JSON path"},
        {"name": "--sed", "type": "path", "required": False, "description": "Optional explicit HEC-RAS .sNN sediment file"},
        {"name": "--plan", "type": "string", "required": False, "description": "Optional plan ID when importing from .prj"},
        {"name": "--formula", "type": "string", "required": False, "description": "Optional transport formula override"},
        {"name": "--q-ref", "type": "float", "default": 1000.0, "description": "Reference discharge [cfs] for .gNN/.sNN flow-duration synthesis"},
        {"name": "--json", "type": "boolean", "default": False},
    ],
    "output_keys": [
        "source",
        "source_kind",
        "resolved_files",
        "out_file",
        "scenario_name",
        "units",
        "default_formula",
        "default_fall_velocity",
        "default_d_wash_mm",
        "n_reaches",
        "n_grain_classes",
        "reach_names",
        "network",
    ],
}
COMMAND_SCHEMAS["batch run"] = {
    "description": "Execute a heterogeneous parallel batch manifest (siam, siam-compare, plan with isolated per-job staging copies) with optional NDJSON event streaming, JSON/CSV reports, per-job timeouts, and fail-fast.",
    "args": [{"name": "manifest", "type": "path(json)", "required": True}],
    "options": [
        {"name": "--workers", "type": "integer", "required": False, "description": "Maximum concurrent ThreadPoolExecutor workers"},
        {"name": "--timeout", "type": "integer", "required": False, "description": "Default per-job timeout in seconds"},
        {"name": "--ndjson", "type": "boolean", "default": False, "description": "Stream deterministic NDJSON progress events (job_start, job_done, batch_summary)"},
        {"name": "--out-json", "type": "path", "required": False, "description": "Optional output path for full batch JSON report"},
        {"name": "--out-csv", "type": "path", "required": False, "description": "Optional output path for RFC-4180 CSV job summary"},
        {"name": "--fail-fast", "type": "boolean", "default": False, "description": "Cancel pending jobs after the first failure"},
        {"name": "--json", "type": "boolean", "default": False},
    ],
    "output_keys": [
        "manifest",
        "batch_name",
        "ok",
        "workers",
        "timeout_sec",
        "fail_fast",
        "fail_fast_triggered",
        "total_jobs",
        "completed_jobs",
        "passed_jobs",
        "failed_jobs",
        "timed_out_jobs",
        "skipped_jobs",
        "wall_elapsed_sec",
        "sum_job_elapsed_sec",
        "effective_speedup",
        "out_json",
        "out_csv",
        "jobs",
    ],
}
COMMAND_SCHEMAS["doctor"] = {
    "description": "Run environment & deployment health diagnostics for all 7 core Ras*.exe engines, SIAM_cli.exe, hec_dss_core.dll (x64/x86), Hec.Dss.Native.dll (x64/x86), CPU/RAS_THREADS, Python, HDF5, and offline viewer templates.",
    "args": [],
    "options": [
        {"name": "--strict", "type": "boolean", "default": False, "description": "Exit non-zero if overall health status is not 'ok'"},
        {"name": "--json", "type": "boolean", "default": False},
    ],
    "output_keys": [
        "cli_version",
        "schema_version",
        "status",
        "strict",
        "strict_passed",
        "dist_root",
        "summary",
        "engines",
        "siam",
        "dss",
        "cpu_threading",
        "dependencies",
        "staging",
        "checks",
    ],
}


def get_schema(command: str | None = None) -> dict[str, Any]:
    if command:
        key = command.strip().lower()
        if key not in COMMAND_SCHEMAS:
            return {"command": command, "found": False, "available_commands": sorted(COMMAND_SCHEMAS.keys())}
        return {"command": key, "found": True, "schema": COMMAND_SCHEMAS[key]}
    return {
        "cli_name": "ras-cli",
        "cli_version": __version__,
        "schema_version": SCHEMA_VERSION,
        "success_semantics": {
            "ok": "The API operation completed, not proof of scientific validity or original-engine equivalence.",
            "run_validation": "Check data.validation.execution and outputs; numerical/parity are not_assessed without dedicated evidence.",
            "comparison": "Check data.within_tolerance; null means no tolerance supplied, false means selected samples did not pass. Statistics cover only returned rows.",
            "indices": "Zero-based. start is inclusive; stop is exclusive. limit truncation is explicit.",
        },
        "envelope": {
            "success": {"ok": True, "command": "<cmd>", "schema_version": "1.0", "data": "<object>", "diagnostics": ["..."]},
            "error": {
                "ok": False,
                "command": "<cmd>",
                "schema_version": "1.0",
                "data": None,
                "error": {"code": "<CODE>", "message": "<str>", "details": {}},
                "diagnostics": ["..."],
            },
        },
        "commands": COMMAND_SCHEMAS,
    }
