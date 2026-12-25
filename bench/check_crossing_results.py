"""Compare complete, calculation-step 1D section series for the same crossing plan.

Pass three independently computed HDFs, ordered reference, baseline, candidate.
Only pre-simulation warmup rows are reported separately. Use the same geometry,
boundaries and computational time step for all three runs.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent / "ex1_702_steady_direct"))
import hdf5_ras as hdf

SERIES = "Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/"
FIELDS = ("Water Surface", "Flow")


def read(path):
    if "Finished Successfully" not in hdf.read_attr_string(path, "/Results/Unsteady/Summary", "Solution"):
        raise ValueError(f"Incomplete solution in {path.name}")
    units = hdf.read_attr_string(path, "/", "Units System").strip()
    if units not in {"US Customary", "SI", "Metric"}:
        raise ValueError(f"Unrecognized units in {path.name}")
    rows = hdf.read_xs_attributes(path, SERIES + "Cross Sections/Cross Section Attributes")
    stations = [(row["River"].strip(), row["Reach"].strip(), row["Station"].strip()) for row in rows]
    if not stations or len(set(stations)) != len(stations) or not all(all(x) for x in stations):
        raise ValueError(f"Missing or ambiguous section IDs in {path.name}")
    times = hdf.read_numeric_dataset(path, SERIES + "Time").astype(float).ravel() * 86400
    if not np.isfinite(times).all() or not np.all(np.diff(times) > 0):
        raise ValueError(f"Invalid time axis in {path.name}")
    start = int(np.searchsorted(times, -1.e-6))
    stamps = hdf.read_string_dataset(path, SERIES + "Time Date Stamp")
    if len(stamps) != len(times) or len(times) - start < 2 or abs(times[start]) > 1.e-6:
        raise ValueError(f"Missing timestamps or initial state in {path.name}")
    data = {}
    for name in FIELDS:
        values = hdf.read_numeric_dataset(path, SERIES + "Cross Sections/" + name).astype(float)
        if values.shape != (len(times), len(stations)) or not np.isfinite(values).all():
            raise ValueError(f"Incomplete {name} in {path.name}")
        if np.any(np.abs(values) >= 1.e30):
            raise ValueError(f"Missing-value sentinel in {path.name}")
        data[name] = values[start:]
    return (units, stations, [s.strip().upper() for s in stamps[start:]], times[start:], data, start)


def stats(x, y, stations, times, factor):
    delta = (y - x) * factor
    row, col = map(int, np.unravel_index(np.argmax(abs(delta)), delta.shape))
    valid = x != 0
    rel = np.abs((y[valid] - x[valid]) / x[valid]) * 100
    return dict(maximum=abs(delta[row, col]), rmse=np.mean(delta**2)**.5, bias=np.mean(delta),
                zero_reference=int(np.count_nonzero(~valid)),
                max_relative_percent=float(rel.max()) if rel.size else None,
                worst=dict(time_seconds=times[row], station=stations[col],
                           reference=x[row, col] * factor, calculated=y[row, col] * factor))


def compare(reference: Path, baseline: Path, candidate: Path, step: float):
    if not np.isfinite(step) or step <= 0:
        raise ValueError("Invalid calculation step in seconds")
    units, stations, dates, times, truth, warm = read(reference)
    if not np.allclose(np.diff(times), step, atol=1.e-6, rtol=0):
        raise ValueError("Reference must contain every computation step")
    report = dict(frames=len(times), sections=len(stations), samples=len(times)*len(stations),
                  start=dates[0], end=dates[-1], calculation_seconds=step, warmup=dict(reference=warm),
                  units={"Water Surface": "mm", "Flow": "ft3/s" if units == "US Customary" else "m3/s"},
                  regressions=[])
    for tag, path in (("baseline", baseline), ("candidate", candidate)):
        system, locs, stamps, elapsed, values, skipped = read(path)
        if system != units or locs != stations or stamps != dates:
            raise ValueError(f"Units, sections or timestamps differ for {tag}")
        if not np.allclose(times, elapsed, atol=1.e-6, rtol=0):
            raise ValueError(f"Elapsed times differ for {tag}")
        report["warmup"][tag] = skipped
        report[tag] = {}
        for name in FIELDS:
            factor = 1. if name == "Flow" else (304.8 if units == "US Customary" else 1000.)
            report[tag][name] = stats(truth[name], values[name], stations, times, factor)
    for name in FIELDS:
        for field in ("maximum", "rmse"):
            if report["candidate"][name][field] > report["baseline"][name][field]:
                report["regressions"].append([name, field])
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("reference", "baseline", "candidate"):
        parser.add_argument(arg, type=Path)
    parser.add_argument("--step", required=True, type=float, help="calculation step in seconds")
    result = compare(**vars(parser.parse_args()))
    print(json.dumps(result, indent=2, allow_nan=False))
    sys.exit(int(bool(result["regressions"])))
