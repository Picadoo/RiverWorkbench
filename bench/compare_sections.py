"""Compare all unsteady 1D cross sections on matching time axes."""
from __future__ import annotations

import argparse
import json
import math
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "reconstructed" / "ras_cli"))
from ras_cli.hdf5_io import RasHdf5File
from ras_cli.results_query import compare_results

DATA = "/Results/Unsteady/Output/Output Blocks/Base Output/Unsteady Time Series/Cross Sections/"


def compare(reference: Path, candidate: Path, variable: str) -> dict:
    dataset = DATA + {"wse": "Water Surface", "flow": "Flow"}[variable]
    shapes = []
    for file in (reference, candidate):
        with RasHdf5File(file, readonly=True) as h5:
            shapes.append(h5.dataset_shape(dataset))
    if shapes[0] != shapes[1] or not shapes[0] or len(shapes[0]) != 2 or min(shapes[0]) <= 0:
        raise ValueError(f"Expected identical, nonempty time by section arrays, found {shapes}")
    frames, sections = shapes[0]
    maximum = -1.0
    worst = {}
    squares = []
    for index in range(sections):
        report = compare_results(reference, candidate, variable=variable, index=index, limit=10000)
        stats = report["statistics"]
        if report["comparison_scope"]["truncated"] or stats["missing_count"] or stats["count"] != frames:
            raise ValueError(f"Missing or truncated series at section {index + 1}")
        squares.append(frames * stats["rmse"] ** 2)
        if stats["max_abs"] > maximum:
            maximum = stats["max_abs"]
            step = max(range(frames), key=lambda n: abs(report["differences"][n]))
            ref = report["reference"]
            worst = dict(section_1based=index + 1, station=ref["location"]["label"],
                         timestamp=ref["axis"]["values"][step], reference=ref["values"][step],
                         candidate=report["candidate"]["values"][step], unit=ref["unit"])
    return dict(variable=variable, frames=frames, sections=sections, samples=frames * sections,
                max_abs=maximum, rmse=math.sqrt(math.fsum(squares) / (frames * sections)), worst=worst)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    result = [compare(args.reference, args.candidate, field) for field in ("wse", "flow")]
    print(json.dumps(result, indent=2, allow_nan=False))
