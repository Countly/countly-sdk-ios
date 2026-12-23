#!/usr/bin/env python3
"""Creates and boots a new iPhone simulator on the newest iOS runtime installed, and prints its UDID."""
# Every benchmark of a job runs on this one device, created empty for the job, so nothing an earlier job left on a
# shared device changes the results.
#
# usage: simulator.py NAME

import json
import re
import subprocess
import sys


def simctl(*args):
    """Runs one simctl command and returns its standard output."""
    return subprocess.run(["xcrun", "simctl", *args], check=True, capture_output=True, text=True).stdout


def version(runtime):
    """The runtime's version as numbers, so 26.10 sorts after 26.2."""
    return tuple(int(part) for part in runtime["version"].split(".") if part.isdigit())


def main():
    """Picks the newest iOS runtime and its newest numbered Pro iPhone, then creates and boots the device."""
    if len(sys.argv) != 2:
        sys.exit("usage: simulator.py NAME")
    runtimes = [r for r in json.loads(simctl("list", "-j", "runtimes"))["runtimes"]
                if r.get("platform") == "iOS" and r.get("isAvailable")]
    if not runtimes:
        sys.exit("simulator: no iOS simulator runtime is installed")
    runtime = max(runtimes, key=version)
    phones = [t for t in runtime.get("supportedDeviceTypes", []) if t.get("productFamily") == "iPhone"]
    if not phones:
        sys.exit(f"simulator: iOS {runtime['version']} supports no iPhone")
    numbered = [t for t in phones if re.fullmatch(r"iPhone \d+ Pro", t["name"])]
    phone = max(numbered, key=lambda t: int(t["name"].split()[1])) if numbered else phones[0]
    udid = simctl("create", sys.argv[1], phone["identifier"], runtime["identifier"]).strip()
    simctl("boot", udid)
    simctl("bootstatus", udid, "-b")
    print(f"{phone['name']} on iOS {runtime['version']}", file=sys.stderr)
    print(udid)
    return 0


if __name__ == "__main__":
    sys.exit(main())
