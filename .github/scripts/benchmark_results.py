#!/usr/bin/env python3
"""Turns the Benchmarks package's output of each round into the result files perf_report.py reads."""
# Reads <ROUND_DIR>/<n>.log in round order and writes three files:
#   <PREFIX>-instructions.json  per benchmark, the instructions the calling thread and all threads retired, one median
#                               per round (the first iteration of each run left out as warm-up), in millions
#   <PREFIX>-time.json          per benchmark, the calling thread's wall time the same way, in milliseconds
#   <PREFIX>-work.json          per scenario, the exact work counts
# Timed values keep their round order, so perf_report.py pairs round i of the base with round i of the head. A work count
# must be the same in every round; one that is not is left out of the work file and named in <PREFIX>-unstable.txt.
# Where the kernel did not count instructions, the instructions file holds no entries.
#
# usage: benchmark_results.py ROUND_DIR PREFIX

import json
import os
import re
import statistics
import sys

LINE = re.compile(r"(COUNTLY_BENCH|COUNTLY_WORK) (\{.*\})\s*$")
TIMED = {
    "instructions": ("instructions", "instructions", "M instructions", 1e-6),
    "all_thread_instructions": ("instructions", "all_thread_instructions", "M instructions", 1e-6),
    "time_ms": ("time", "time", "ms", 1.0),
}
WORK_UNITS = {"storage_bytes": "bytes", "request_bytes": "bytes"}


def read_round(path):
    """The median of each timed field per benchmark, and the work counts per scenario, of one run's output."""
    timed = {}
    work = {}
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            match = LINE.search(line)
            if not match:
                continue
            fields = json.loads(match.group(2))
            if match.group(1) == "COUNTLY_WORK":
                scenario = fields.pop("scenario")
                for key, value in fields.items():
                    work[f"{scenario}.{key}"] = (WORK_UNITS.get(key, ""), value)
                continue
            if fields["iteration"] == 0:
                continue
            for key, (group, metric, unit, scale) in TIMED.items():
                if key in fields:
                    timed.setdefault((group, f"{fields['bench']}.{metric}", unit), []).append(fields[key] * scale)
    return {key: statistics.median(values) for key, values in timed.items()}, work


def write(path, entries):
    """Writes result entries as a JSON array."""
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(entries, fh, indent=2)


def main():
    """Reads every round of one side and writes its result files."""
    if len(sys.argv) != 3:
        sys.exit("usage: benchmark_results.py ROUND_DIR PREFIX")
    round_dir, prefix = sys.argv[1], sys.argv[2]
    files = sorted((f for f in os.listdir(round_dir) if re.fullmatch(r"\d+\.log", f)), key=lambda f: int(f[:-4]))
    if not files:
        sys.exit(f"benchmark_results: no rounds in {round_dir}")
    series = {}
    counts = {}
    for name in files:
        timed, work = read_round(os.path.join(round_dir, name))
        if not timed and not work:
            sys.exit(f"benchmark_results: {name} in {round_dir} holds no results")
        for key, value in timed.items():
            series.setdefault(key, []).append(round(value, 4))
        for metric, (unit, value) in work.items():
            counts.setdefault(metric, (unit, []))[1].append(value)
    for group in ("instructions", "time"):
        write(f"{prefix}-{group}.json", [
            {"metric": metric, "unit": unit, "better": "lower", "values": values}
            for (kind, metric, unit), values in sorted(series.items()) if kind == group])
    stable = {metric: (unit, values) for metric, (unit, values) in counts.items() if len(set(values)) == 1}
    write(f"{prefix}-work.json", [
        {"metric": metric, "unit": unit, "better": "lower", "value": values[0]}
        for metric, (unit, values) in sorted(stable.items())])
    with open(f"{prefix}-unstable.txt", "w", encoding="utf-8") as fh:
        for metric, (_, values) in sorted(counts.items()):
            if metric not in stable:
                fh.write(f"{metric}: {', '.join(str(v) for v in values)}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
