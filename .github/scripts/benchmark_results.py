#!/usr/bin/env python3
"""Turns the benchmark output of each round into the result files perf_report.py reads."""
# Reads <ROUND_DIR>/<n>.log in round order. A COUNTLY_BENCH line holds one iteration of one benchmark; each of its
# number fields becomes the timed entry <bench>.<metric>, its unit taken from the field's suffix (time_ns is the metric
# "time" in ns; a field without a suffix is a count), with one median per round, the first iteration of each run left
# out as warm-up, so perf_report.py pairs round i of the base with round i of the head. A COUNTLY_WORK line holds the
# exact counts of one scenario, which must be the same in every round. Writes:
#   <PREFIX>-timing.json  the timed entries
#   <PREFIX>-work.json    the work counts that were the same in every round
#   <PREFIX>-unstable.txt the work counts that were not, with their values
#
# usage: benchmark_results.py ROUND_DIR PREFIX

import json
import os
import re
import statistics
import sys

LINE = re.compile(r"(COUNTLY_BENCH|COUNTLY_WORK) (\{.*\})\s*$")
UNITS = {"ns": "ns", "ms": "ms", "kb": "KB", "bytes": "bytes"}
WORK_UNITS = {"storage_bytes": "bytes", "request_bytes": "bytes"}
NOT_MEASURED = ("bench", "iteration")


def metric_of(field):
    """The metric name and unit of a benchmark field: time_ns is ("time", "ns"), instructions is ("instructions", "")."""
    name, _, suffix = field.rpartition("_")
    if name and suffix in UNITS:
        return name, UNITS[suffix]
    return field, ""


def read_round(path):
    """The median of each timed metric, and the work counts per scenario, of one run's output."""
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
            for key, value in fields.items():
                if key in NOT_MEASURED:
                    continue
                metric, unit = metric_of(key)
                timed.setdefault((f"{fields['bench']}.{metric}", unit), []).append(value)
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
    write(f"{prefix}-timing.json", [
        {"metric": metric, "unit": unit, "better": "lower", "values": values}
        for (metric, unit), values in sorted(series.items())])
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
