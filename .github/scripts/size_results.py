#!/usr/bin/env python3
"""Measures what a built SDK binary adds to an app and writes it in the result format perf_report.py reads."""
# For each Mach-O binary: its size once debug symbols are stripped, the size of its code and C strings (log text
# included) and of its data sections, and how many Objective-C classes and methods it defines. Every value is exact
# and none depends on the folder the binary was built in, so builds of the base and the head compare byte for byte.
#
# usage: size_results.py --out FILE NAME=BINARY [NAME=BINARY ...]

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile


def run(*args):
    """Runs a command and returns its standard output."""
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout


def sections(binary):
    """The size of every section of the binary, keyed by (segment, section), zero-fill sections left out."""
    sizes = {}
    segment = None
    for line in run("size", "-m", binary).splitlines():
        match = re.match(r"Segment (\S+):", line)
        if match:
            segment = match.group(1)
            continue
        match = re.match(r"\s+Section (\S+): (\d+)(.*)", line)
        if match and segment and "zerofill" not in match.group(3):
            sizes[(segment, match.group(1))] = int(match.group(2))
    return sizes


def measure(name, binary):
    """The size entries of one binary, named <name>.<metric>."""
    with tempfile.TemporaryDirectory() as work:
        stripped = os.path.join(work, "stripped")
        subprocess.run(["strip", "-S", "-x", "-o", stripped, binary], check=True, capture_output=True)
        stripped_bytes = os.path.getsize(stripped)
    sizes = sections(binary)
    if not sizes:
        sys.exit(f"size_results: no sections read from {binary}")
    data = sum(size for (segment, _), size in sizes.items() if segment.startswith("__DATA"))
    symbols = run("nm", "-U", binary).splitlines()
    classes = sum(1 for line in symbols if "_OBJC_CLASS_$_" in line)
    methods = sum(1 for line in symbols if re.search(r" [tT] [-+]\[", line))

    def entry(metric, unit, value):
        """One exact count, lower is better."""
        return {"metric": f"{name}.{metric}", "unit": unit, "better": "lower", "value": value}

    return [
        entry("binary_bytes", "bytes", stripped_bytes),
        entry("code_bytes", "bytes", sizes.get(("__TEXT", "__text"), 0)),
        entry("cstring_bytes", "bytes", sizes.get(("__TEXT", "__cstring"), 0)),
        entry("data_bytes", "bytes", data),
        entry("classes", "", classes),
        entry("methods", "", methods),
    ]


def main():
    """Parses the arguments and writes the entries of every binary to the output file."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", required=True, help="result file to write")
    parser.add_argument("binaries", nargs="+", metavar="NAME=BINARY", help="a name for the entries and the binary")
    args = parser.parse_args()
    entries = []
    for pair in args.binaries:
        name, sep, binary = pair.partition("=")
        if not sep or not os.path.isfile(binary):
            sys.exit(f"size_results: expected NAME=BINARY with an existing binary, got {pair}")
        entries += measure(name, binary)
    with open(args.out, "w", encoding="utf-8") as fh:
        json.dump(entries, fh, indent=2)
    return 0


if __name__ == "__main__":
    sys.exit(main())
