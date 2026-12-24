"""CLI entry point for `ras-cli` (Agent-Native HEC-RAS 7.0.2 Headless Kernel)."""

from __future__ import annotations

import argparse
import json
import signal
import sys
import threading
from pathlib import Path
from typing import Any

# Ensure package resolves regardless of working directory
THIS_DIR = Path(__file__).resolve().parent
if str(THIS_DIR) not in sys.path:
    sys.path.insert(0, str(THIS_DIR))

from ras_cli import __version__  # noqa: E402
from ras_cli.envelope import (  # noqa: E402
    EXIT_ENGINE,
    EXIT_ERROR,
    EXIT_OK,
    EXIT_VALIDATION,
    RasCliError,
    emit_json,
    make_error,
    make_ok,
)
from ras_cli.batch_cmd import format_batch_human, run_batch_manifest  # noqa: E402
from ras_cli.doctor_cmd import format_doctor_human, run_doctor  # noqa: E402
from ras_cli.inspect_cmd import (  # noqa: E402
    inspect_catalog,
    inspect_flow,
    inspect_geom,
    inspect_project,
    inspect_results,
)
from ras_cli.mcp_server import serve_mcp_stdio  # noqa: E402
from ras_cli.mutate_cmd import (  # noqa: E402
    mutate_channel_dredge,
    mutate_diff,
    mutate_flow,
    mutate_manning,
    mutate_plan,
    mutate_rollback,
    validate_project_deck,
)
from ras_cli.run_cmd import batch_run, run_plan  # noqa: E402
from ras_cli.results_query import compare_results, query_results  # noqa: E402
from ras_cli.comparison_view import export_comparison_html  # noqa: E402
from ras_cli.dss_cmd import dss_catalog, dss_read  # noqa: E402
from ras_cli.schema_caps import get_schema, probe_capabilities  # noqa: E402
from ras_cli.siam_cmd import siam_compare, siam_import, siam_run  # noqa: E402
from ras_cli.view_cmd import export_view_html, serve_view_http  # noqa: E402


def _add_json_flag(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--json", action="store_true", help="Emit deterministic structured JSON envelope")


def _add_result_selection(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--plan", default=None)
    parser.add_argument("--variable", default="wse", choices=["wse", "flow", "depth", "bed_change"])
    parser.add_argument("--area", default=None, help="2D area name; omit for a 1D cross section")
    parser.add_argument("--index", type=int, default=0, help="Zero-based cross-section or cell index")
    parser.add_argument("--start", type=int, default=0, help="First time/profile index (inclusive)")
    parser.add_argument("--stop", type=int, default=None, help="Last time/profile index (exclusive)")
    parser.add_argument("--stride", type=int, default=1)
    parser.add_argument("--limit", type=int, default=1000, help="Maximum returned samples; truncation is explicit")
    _add_json_flag(parser)


def build_parser() -> argparse.ArgumentParser:
    root = argparse.ArgumentParser(
        prog="ras-cli",
        description="RiverWorkbench CLI, model inspection and local result viewer",
    )
    root.add_argument("--version", action="version", version=f"ras-cli {__version__}")
    sub = root.add_subparsers(dest="cmd")

    # capabilities
    p_cap = sub.add_parser("capabilities", help="Probe reconstructed HEC-RAS 7.0.2 binaries and libraries")
    _add_json_flag(p_cap)

    # doctor
    p_doc = sub.add_parser("doctor", help="Run environment & deployment health diagnostics for engines, SIAM, DSS, HDF5, Python, and viewer")
    p_doc.add_argument("--strict", action="store_true", help="Exit non-zero if overall health status is not 'ok'")
    _add_json_flag(p_doc)

    # schema
    p_sch = sub.add_parser("schema", help="Emit machine-readable CLI-Anything command schema")
    p_sch.add_argument("--command", default=None, help="Specific command path (e.g. 'run' or 'mutate manning')")
    _add_json_flag(p_sch)

    # inspect
    p_ins = sub.add_parser("inspect", help="Inspect projects, catalogs, geometry, flow, and HDF5/bco results")
    ins_sub = p_ins.add_subparsers(dest="subcmd")

    p_cat = ins_sub.add_parser("catalog", help="Recursively catalog .prj projects in a directory")
    p_cat.add_argument("dir", help="Root directory to scan")
    _add_json_flag(p_cat)

    p_prj = ins_sub.add_parser("project", help="Inspect full project metadata and files")
    p_prj.add_argument("prj", help="Path to .prj or project directory")
    _add_json_flag(p_prj)

    p_geo = ins_sub.add_parser("geom", help="Inspect 1D/2D/pipe geometry and .gNN.hdf attributes")
    p_geo.add_argument("target", help="Path to .prj, .gNN, or .gNN.hdf")
    p_geo.add_argument("--plan", default=None)
    p_geo.add_argument("--include-points", action="store_true")
    _add_json_flag(p_geo)

    p_flw = ins_sub.add_parser("flow", help="Inspect .fNN / .uNN / .qNN / .sNN flow and sediment files")
    p_flw.add_argument("target", help="Path to .prj or flow file")
    p_flw.add_argument("--plan", default=None)
    _add_json_flag(p_flw)

    p_res = ins_sub.add_parser("results", help="Inspect .pNN.hdf / .pNN.tmp.hdf / .wqNN.hdf / .bcoNN results")
    p_res.add_argument("target", help="Path to .prj, .pNN, or .hdf")
    p_res.add_argument("--plan", default=None)
    _add_json_flag(p_res)

    # Exact result services shared with MCP (no solver execution).
    p_results = sub.add_parser("results", help="Query or compare identified result series")
    result_sub = p_results.add_subparsers(dest="subcmd")
    p_query = result_sub.add_parser("query", help="Read one location and time/profile selection with units")
    p_query.add_argument("target")
    _add_result_selection(p_query)
    p_compare = result_sub.add_parser("compare", help="Compare strictly aligned series; no automatic tolerance")
    p_compare.add_argument("reference")
    p_compare.add_argument("candidate")
    _add_result_selection(p_compare)
    p_compare.add_argument("--atol", type=float, default=None, help="Explicit absolute tolerance in the reported unit")
    p_compare.add_argument("--export-html", default=None, help="Write an offline comparison chart and table")

    # dss (native zero-vendor HEC-DSS v6/v7 catalog & reader)
    p_dss = sub.add_parser("dss", help="Inspect and read HEC-DSS 6/7 files via native hec_dss_core.dll")
    _add_json_flag(p_dss)
    dss_sub = p_dss.add_subparsers(dest="subcmd")

    p_dss_cat = dss_sub.add_parser("catalog", help="List DSS-6/DSS-7 pathnames and record types")
    p_dss_cat.add_argument("dss_file", help="Path to .dss file")
    p_dss_cat.add_argument("--filter", dest="filter_text", default=None, help="Case-insensitive pathname substring filter")
    p_dss_cat.add_argument("--limit", type=int, default=None, help="Maximum number of matching records to return")
    _add_json_flag(p_dss_cat)

    p_dss_read = dss_sub.add_parser("read", help="Read DSS-6/DSS-7 time-series or paired-data record")
    p_dss_read.add_argument("dss_file", help="Path to .dss file")
    p_dss_read.add_argument("--path", dest="dss_path", required=True, help="Exact DSS pathname (/A/B/C/D/E/F/)")
    p_dss_read.add_argument("--limit", type=int, default=None, help="Maximum number of samples/ordinates to return")
    p_dss_read.add_argument("--csv", dest="csv_out", default=None, help="Optional output path for RFC-4180 CSV export")
    _add_json_flag(p_dss_read)

    # siam (native x64 SIAM sediment impact analysis CLI)
    p_siam = sub.add_parser("siam", help="Run, compare, and import HEC-RAS SIAM sediment budget networks via native SIAM_cli.exe")
    _add_json_flag(p_siam)
    siam_sub = p_siam.add_subparsers(dest="subcmd")

    p_siam_run = siam_sub.add_parser("run", help="Run a SIAM network JSON via native SIAM_cli.exe")
    p_siam_run.add_argument("network", help="Path to SIAM network JSON file")
    p_siam_run.add_argument("--out-json", dest="out_json", default=None, help="Optional output path for raw SIAM_cli JSON")
    p_siam_run.add_argument("--out-csv", dest="out_csv", default=None, help="Optional output path for per-reach CSV summary")
    p_siam_run.add_argument("--timeout", type=int, default=120, help="Subprocess timeout in seconds")
    _add_json_flag(p_siam_run)

    p_siam_cmp = siam_sub.add_parser("compare", help="Compare baseline vs proposed SIAM scenarios via native SIAM_cli.exe")
    p_siam_cmp.add_argument("baseline", help="Path to baseline SIAM network JSON file")
    p_siam_cmp.add_argument("proposed", help="Path to proposed SIAM network JSON file")
    p_siam_cmp.add_argument("--out-json", dest="out_json", default=None, help="Optional output path for raw SIAM_cli compare JSON")
    p_siam_cmp.add_argument("--out-csv", dest="out_csv", default=None, help="Optional output path for compare CSV summary")
    p_siam_cmp.add_argument("--timeout", type=int, default=120, help="Subprocess timeout in seconds")
    _add_json_flag(p_siam_cmp)

    p_siam_imp = siam_sub.add_parser("import", help="Convert HEC-RAS .prj/.gNN/.sNN/.SiamInput reach data into SIAM JSON")
    p_siam_imp.add_argument("source", help="Path to HEC-RAS .prj, .gNN, .sNN, .SiamInput file, or project directory")
    p_siam_imp.add_argument("--out", dest="out_json", required=True, help="Output SIAM network JSON path")
    p_siam_imp.add_argument("--sed", dest="sed_file", default=None, help="Optional explicit HEC-RAS .sNN sediment file")
    p_siam_imp.add_argument("--plan", default=None, help="Optional plan ID (e.g. p01) when importing from .prj")
    p_siam_imp.add_argument("--formula", default=None, help="Optional default transport formula override")
    p_siam_imp.add_argument("--q-ref", dest="q_ref", type=float, default=1000.0, help="Reference discharge [cfs] for .gNN/.sNN import")
    _add_json_flag(p_siam_imp)

    # mutate
    p_mut = sub.add_parser("mutate", help="Atomic declarative hydraulic mutations with snapshot/diff/rollback")
    mut_sub = p_mut.add_subparsers(dest="subcmd")

    p_man = mut_sub.add_parser("manning", help="Set or scale Manning's n by zone and river/reach/RS filter")
    p_man.add_argument("prj")
    p_man.add_argument("--plan", default=None)
    p_man.add_argument("--geom", default=None)
    p_man.add_argument("--zone", default="all", choices=["lob", "ch", "rob", "all"])
    p_man.add_argument("--set", type=float, dest="set_val", default=None)
    p_man.add_argument("--scale", type=float, default=None)
    p_man.add_argument("--river", default=None)
    p_man.add_argument("--reach", default=None)
    p_man.add_argument("--rs-min", type=float, default=None)
    p_man.add_argument("--rs-max", type=float, default=None)
    p_man.add_argument("--dry-run", action="store_true")
    _add_json_flag(p_man)

    p_dr = mut_sub.add_parser("channel-dredge", help="Adjust channel invert and/or top width between banks")
    p_dr.add_argument("prj")
    p_dr.add_argument("--plan", default=None)
    p_dr.add_argument("--geom", default=None)
    p_dr.add_argument("--invert-delta", type=float, default=0.0)
    p_dr.add_argument("--width-scale", type=float, default=1.0)
    p_dr.add_argument("--river", default=None)
    p_dr.add_argument("--reach", default=None)
    p_dr.add_argument("--rs-min", type=float, default=None)
    p_dr.add_argument("--rs-max", type=float, default=None)
    p_dr.add_argument("--dry-run", action="store_true")
    _add_json_flag(p_dr)

    p_mf = mut_sub.add_parser("flow", help="Modify steady flows (.fNN) or unsteady hydrographs (.uNN)")
    p_mf.add_argument("prj")
    p_mf.add_argument("--plan", default=None)
    p_mf.add_argument("--flow-file", default=None)
    p_mf.add_argument("--flows", default=None)
    p_mf.add_argument("--scale", type=float, default=None)
    p_mf.add_argument("--from-file", default=None)
    p_mf.add_argument("--river", default=None)
    p_mf.add_argument("--reach", default=None)
    p_mf.add_argument("--rs", default=None)
    p_mf.add_argument("--dry-run", action="store_true")
    _add_json_flag(p_mf)

    p_mp = mut_sub.add_parser("plan", help="Clone .pNN or patch simulation window/intervals")
    p_mp.add_argument("prj")
    p_mp.add_argument("--plan", default=None)
    p_mp.add_argument("--clone-to", default=None)
    p_mp.add_argument("--title", default=None)
    p_mp.add_argument("--comp-interval", default=None)
    p_mp.add_argument("--output-interval", default=None)
    p_mp.add_argument("--sim-date", default=None)
    p_mp.add_argument("--dry-run", action="store_true")
    _add_json_flag(p_mp)

    p_val = mut_sub.add_parser("validate", help="Structural deck & cross-section geometry validation")
    p_val.add_argument("prj")
    p_val.add_argument("--plan", default=None)
    _add_json_flag(p_val)

    p_dif = mut_sub.add_parser("diff", help="Show unified diff vs backup snapshot")
    p_dif.add_argument("prj")
    p_dif.add_argument("--snapshot", default=None)
    _add_json_flag(p_dif)

    p_rb = mut_sub.add_parser("rollback", help="Restore project files from backup snapshot")
    p_rb.add_argument("prj")
    p_rb.add_argument("--snapshot", default=None)
    _add_json_flag(p_rb)

    # run
    p_run = sub.add_parser("run", help="Stage and execute 64-bit HEC-RAS solver in isolated environment")
    p_run.add_argument("prj")
    p_run.add_argument("--plan", default=None)
    p_run.add_argument("--engine", default="auto", choices=["auto", "geom", "steady", "unsteady", "unsteadysed", "quasised", "wq", "rvsm"])
    p_run.add_argument("--sandbox", default=None)
    p_run.add_argument("--shorten-hours", type=float, default=None)
    p_run.add_argument("--timeout", type=int, default=300)
    _add_json_flag(p_run)

    # batch / sweep (legacy sweep spec OR `ras-cli batch run <manifest.json>`)
    p_bat = sub.add_parser(
        "batch",
        aliases=["sweep"],
        help="Run parallel parameter sweep (`batch <spec.json>`) or heterogeneous batch manifest (`batch run <manifest.json>`)",
    )
    p_bat.add_argument("spec")
    p_bat.add_argument("--workers", type=int, default=3)
    p_bat.add_argument("--report-html", default=None, help="Write self-contained HTML sensitivity summary report")
    p_bat.add_argument("--report-csv", default=None, help="Write CSV sensitivity summary table")
    _add_json_flag(p_bat)

    # view
    p_vw = sub.add_parser("view", help="Export HTML5/Canvas2D interactive viewer (project/HDF5 or direct .dss) or start live HTTP viewer")
    p_vw.add_argument("target")
    p_vw.add_argument("--plan", default=None)
    p_vw.add_argument("--compare-hdf", default=None, help="Optional comparison HDF5 or .prj for 1D profile overlay and diff subplot")
    p_vw.add_argument("--filter", dest="filter_text", default=None, help="Optional case-insensitive pathname substring filter when viewing a .dss file")
    p_vw.add_argument("--max-records", type=int, default=None, help="Maximum plottable DSS records to embed when viewing a .dss file")
    p_vw.add_argument("--theme", choices=["dark", "light"], default=None, help="Initial UI theme for generated single-file HTML viewer (dark or light)")
    p_vw.add_argument("--export-html", default=None)
    p_vw.add_argument("--serve", action="store_true")
    p_vw.add_argument("--host", default="127.0.0.1")
    p_vw.add_argument("--port", type=int, default=8765)
    p_vw.add_argument("--open-browser", action="store_true")
    _add_json_flag(p_vw)

    # mcp
    sub.add_parser("mcp", help="Run stdio JSON-RPC 2.0 MCP server")
    return root


def build_batch_run_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="ras-cli batch run",
        description="Execute heterogeneous parallel batch manifest (siam, siam-compare, plan) with NDJSON progress streaming",
    )
    p.add_argument("manifest", help="Path to batch manifest JSON file")
    p.add_argument("--workers", type=int, default=None, help="Maximum concurrent workers")
    p.add_argument("--timeout", type=int, default=None, help="Default per-job timeout in seconds")
    p.add_argument("--ndjson", action="store_true", help="Stream deterministic NDJSON progress events (job_start, job_done, batch_summary)")
    p.add_argument("--out-json", dest="out_json", default=None, help="Optional output path for full JSON batch report")
    p.add_argument("--out-csv", dest="out_csv", default=None, help="Optional output path for RFC-4180 CSV job summary")
    p.add_argument("--fail-fast", dest="fail_fast", action="store_true", help="Cancel pending jobs after the first job failure")
    _add_json_flag(p)
    return p


def _cmd_label(args: argparse.Namespace) -> str:
    c = getattr(args, "cmd", None) or "cli"
    sc = getattr(args, "subcmd", None)
    return f"{c} {sc}".strip() if sc else c


def _print_human(label: str, data: Any) -> None:
    print(f"[{label}] OK")
    if isinstance(data, dict):
        for k, v in data.items():
            if isinstance(v, (dict, list)) and len(json.dumps(v, default=str)) > 160:
                print(f"  {k}: <{type(v).__name__} len={len(v)}>")
            else:
                print(f"  {k}: {v}")


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    raw_argv = list(argv) if argv is not None else sys.argv[1:]
    want_json = "--json" in raw_argv
    is_batch_run = len(raw_argv) >= 2 and raw_argv[0] == "batch" and raw_argv[1] == "run"

    try:
        if is_batch_run:
            args = build_batch_run_parser().parse_args(raw_argv[2:])
            args.cmd = "batch"
            args.subcmd = "run"
        else:
            args = parser.parse_args(raw_argv)
    except SystemExit as sex:
        rc = int(sex.code) if isinstance(sex.code, int) else EXIT_VALIDATION
        if want_json and rc != 0:
            emit_json(make_error("batch run" if is_batch_run else "cli", "ARG_PARSE_ERROR", "Invalid CLI arguments or missing required option."))
        return rc

    if not args.cmd:
        if want_json:
            emit_json(make_error("cli", "NO_COMMAND", "No subcommand provided. Run `ras-cli schema --json`."))
            return EXIT_VALIDATION
        parser.print_help()
        return EXIT_OK

    if args.cmd == "mcp":
        return serve_mcp_stdio()

    label = _cmd_label(args)
    try:
        data: Any = None
        if args.cmd == "capabilities":
            data = probe_capabilities()
        elif args.cmd == "doctor":
            data = run_doctor(strict=args.strict)
            status = data.get("status")
            unhealthy = (status == "error") or (args.strict and status != "ok")
            if args.json:
                if unhealthy:
                    code = "DOCTOR_STRICT_FAILED" if status == "degraded" else "DOCTOR_ERROR"
                    emit_json(make_error(label, code, f"Environment health status is '{status}'.", details=data))
                    return EXIT_ERROR
                emit_json(make_ok(label, data))
                return EXIT_OK
            print(format_doctor_human(data))
            return EXIT_ERROR if unhealthy else EXIT_OK
        elif args.cmd == "schema":
            data = get_schema(args.command)
            if args.command and not data.get("found"):
                raise RasCliError("UNKNOWN_SCHEMA_COMMAND", f"Unknown command: {args.command}", exit_code=EXIT_VALIDATION, details=data)
        elif args.cmd == "inspect":
            if not args.subcmd:
                raise RasCliError("NO_SUBCOMMAND", "Specify inspect {catalog|project|geom|flow|results}", exit_code=EXIT_VALIDATION)
            if args.subcmd == "catalog":
                data = inspect_catalog(args.dir)
            elif args.subcmd == "project":
                data = inspect_project(args.prj)
            elif args.subcmd == "geom":
                data = inspect_geom(args.target, plan=args.plan, include_points=args.include_points)
            elif args.subcmd == "flow":
                data = inspect_flow(args.target, plan=args.plan)
            elif args.subcmd == "results":
                data = inspect_results(args.target, plan=args.plan)
        elif args.cmd == "results":
            if not args.subcmd:
                raise RasCliError("NO_SUBCOMMAND", "Specify results {query|compare}", exit_code=EXIT_VALIDATION)
            selection = {key: getattr(args, key) for key in ("plan", "variable", "area", "index", "start", "stop", "stride", "limit")}
            if args.subcmd == "query":
                data = query_results(args.target, **selection)
            else:
                data = compare_results(args.reference, args.candidate, atol=args.atol, **selection)
                if args.export_html:
                    data["view"] = export_comparison_html(data, args.export_html)
        elif args.cmd == "dss":
            if not args.subcmd:
                raise RasCliError("NO_SUBCOMMAND", "Specify dss {catalog|read}", exit_code=EXIT_VALIDATION)
            if args.subcmd == "catalog":
                data = dss_catalog(
                    args.dss_file,
                    filter_text=args.filter_text,
                    limit=args.limit,
                )
            elif args.subcmd == "read":
                data = dss_read(
                    args.dss_file,
                    pathname=args.dss_path,
                    limit=args.limit,
                    csv_path=args.csv_out,
                )
        elif args.cmd == "siam":
            if not args.subcmd:
                raise RasCliError("NO_SUBCOMMAND", "Specify siam {run|compare|import}", exit_code=EXIT_VALIDATION)
            if args.subcmd == "run":
                data = siam_run(
                    args.network,
                    out_json=args.out_json,
                    out_csv=args.out_csv,
                    timeout=args.timeout,
                )
            elif args.subcmd == "compare":
                data = siam_compare(
                    args.baseline,
                    args.proposed,
                    out_json=args.out_json,
                    out_csv=args.out_csv,
                    timeout=args.timeout,
                )
            elif args.subcmd == "import":
                data = siam_import(
                    args.source,
                    args.out_json,
                    sed_file=args.sed_file,
                    plan=args.plan,
                    formula=args.formula,
                    q_ref=args.q_ref,
                )
        elif args.cmd == "mutate":
            if not args.subcmd:
                raise RasCliError("NO_SUBCOMMAND", "Specify mutate {manning|channel-dredge|flow|plan|validate|diff|rollback}", exit_code=EXIT_VALIDATION)
            if args.subcmd == "manning":
                data = mutate_manning(
                    args.prj,
                    plan=args.plan,
                    geom=args.geom,
                    zone=args.zone,
                    set_val=args.set_val,
                    scale=args.scale,
                    river=args.river,
                    reach=args.reach,
                    rs_min=args.rs_min,
                    rs_max=args.rs_max,
                    dry_run=args.dry_run,
                )
            elif args.subcmd == "channel-dredge":
                data = mutate_channel_dredge(
                    args.prj,
                    plan=args.plan,
                    geom=args.geom,
                    invert_delta=args.invert_delta,
                    width_scale=args.width_scale,
                    river=args.river,
                    reach=args.reach,
                    rs_min=args.rs_min,
                    rs_max=args.rs_max,
                    dry_run=args.dry_run,
                )
            elif args.subcmd == "flow":
                data = mutate_flow(
                    args.prj,
                    plan=args.plan,
                    flow_file=args.flow_file,
                    flows_csv=args.flows,
                    scale=args.scale,
                    from_file=args.from_file,
                    river=args.river,
                    reach=args.reach,
                    rs=args.rs,
                    dry_run=args.dry_run,
                )
            elif args.subcmd == "plan":
                data = mutate_plan(
                    args.prj,
                    plan=args.plan,
                    clone_to=args.clone_to,
                    title=args.title,
                    comp_interval=args.comp_interval,
                    output_interval=args.output_interval,
                    sim_date=args.sim_date,
                    dry_run=args.dry_run,
                )
            elif args.subcmd == "validate":
                data = validate_project_deck(args.prj, plan=args.plan)
                if not data["valid"]:
                    raise RasCliError("VALIDATION_FAILED", "Structural deck validation failed.", exit_code=EXIT_VALIDATION, details=data)
            elif args.subcmd == "diff":
                data = mutate_diff(args.prj, snapshot=args.snapshot)
            elif args.subcmd == "rollback":
                data = mutate_rollback(args.prj, snapshot=args.snapshot)
        elif args.cmd == "run":
            data = run_plan(
                args.prj,
                plan=args.plan,
                engine=args.engine,
                sandbox=args.sandbox,
                shorten_hours=args.shorten_hours,
                timeout=args.timeout,
            )
        elif args.cmd == "batch" and getattr(args, "subcmd", None) == "run":
            data = run_batch_manifest(
                args.manifest,
                workers=args.workers,
                timeout=args.timeout,
                ndjson=args.ndjson,
                out_json=args.out_json,
                out_csv=args.out_csv,
                fail_fast=args.fail_fast,
            )
            if args.ndjson:
                return EXIT_OK if data.get("ok") else EXIT_ENGINE
            if args.json:
                if not data.get("ok"):
                    emit_json(
                        make_error(
                            label,
                            "BATCH_PARTIAL_FAILURE",
                            f"{data.get('failed_jobs')}/{data.get('total_jobs')} batch jobs failed.",
                            details=data,
                        )
                    )
                    return EXIT_ENGINE
                emit_json(make_ok(label, data))
                return EXIT_OK
            print(format_batch_human(data))
            return EXIT_OK if data.get("ok") else EXIT_ENGINE
        elif args.cmd in ("batch", "sweep"):
            data = batch_run(
                args.spec,
                workers=args.workers,
                report_html=args.report_html,
                report_csv=args.report_csv,
            )
        elif args.cmd == "view":
            exported = None
            view_kwargs: dict[str, Any] = {"plan": args.plan, "compare_hdf": args.compare_hdf}
            if args.filter_text is not None:
                view_kwargs["filter_text"] = args.filter_text
            if args.max_records is not None:
                view_kwargs["max_records"] = args.max_records
            if args.theme is not None:
                view_kwargs["theme"] = args.theme
            if args.export_html:
                exported = export_view_html(args.target, args.export_html, **view_kwargs)
            if args.serve:
                server = serve_view_http(
                    args.target,
                    **view_kwargs,
                    host=args.host,
                    port=args.port,
                    open_browser=args.open_browser,
                )
                actual_port = server.server_address[1]
                srv_info = {
                    "serving": True,
                    "url": f"http://{args.host}:{actual_port}/",
                    "api_summary": f"http://{args.host}:{actual_port}/api/summary",
                    "api_geom": f"http://{args.host}:{actual_port}/api/geom",
                    "api_results": f"http://{args.host}:{actual_port}/api/results",
                    "port": actual_port,
                    "exported": exported,
                }
                if args.json:
                    emit_json(make_ok(label, srv_info))
                else:
                    print(f"Serving HEC-RAS viewer at {srv_info['url']} (Ctrl+C to stop)")

                def _stop(_sig, _frame):
                    threading.Thread(target=server.shutdown, daemon=True).start()

                for sig_name in ("SIGINT", "SIGTERM"):
                    if hasattr(signal, sig_name):
                        try:
                            signal.signal(getattr(signal, sig_name), _stop)
                        except ValueError:
                            pass
                try:
                    server.serve_forever()
                finally:
                    server.server_close()
                return EXIT_OK
            data = exported or export_view_html(
                args.target,
                Path(args.target).with_suffix(".viewer.html"),
                **view_kwargs,
            )

        if args.json:
            emit_json(make_ok(label, data))
        else:
            _print_human(label, data)
        return EXIT_OK

    except RasCliError as exc:
        if want_json:
            emit_json(make_error(label, exc.code, exc.message, details=exc.details))
        else:
            sys.stderr.write(f"[ras-cli] {exc.code}: {exc.message}\n")
        return exc.exit_code
    except Exception as exc:
        if want_json:
            emit_json(make_error(label, "INTERNAL_ERROR", str(exc)))
        else:
            sys.stderr.write(f"[ras-cli] INTERNAL_ERROR: {exc}\n")
        return EXIT_ERROR


if __name__ == "__main__":
    raise SystemExit(main())
