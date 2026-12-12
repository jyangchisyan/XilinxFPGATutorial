#!/usr/bin/env python3
"""Summarise RX ILA CSVs from capture_rx_ila.tcl using the probe labels in build.log.

Usage: ila_summary.py <rx_ila dir> <label>
For each captured core, prints which probes changed and the first/last value of each.
"""
import csv
import re
import sys
from pathlib import Path


def labels(build_log):
    """{(core, probe index): label} from the ILA_PROBE lines of the build."""
    out = {}
    for line in Path(build_log).read_text(errors="replace").splitlines():
        m = re.match(r"ILA_PROBE (\S+) probe(\d+) (\S+) width=(\d+)", line)
        if m:
            out[(m.group(1), int(m.group(2)))] = m.group(3)
    return out


def main():
    directory, label = Path(sys.argv[1]), sys.argv[2]
    names = labels(directory / "build.log")
    for path in sorted(directory.glob(f"{label}_ila_*.csv")):
        rows = list(csv.reader(path.open()))
        header, radix, data = rows[0], rows[1], rows[2:]
        core = re.search(r"(ila_[a-z]+)", path.stem).group(1)
        print(f"== {path.name}: {len(data)} samples")
        for col, name in enumerate(header):
            if col < 3:
                continue
            values = [r[col] for r in data if len(r) > col]
            changes = sum(1 for a, b in zip(values, values[1:]) if a != b)
            print(f"  {name[-70:]:70s} first={values[0] if values else '-':>6} last={values[-1] if values else '-':>6} changes={changes}")
    print("probe labels:", {f"{c}.probe{i}": l for (c, i), l in sorted(names.items())})


if __name__ == "__main__":
    main()
