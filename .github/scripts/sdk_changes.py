"""Tells a workflow whether its jobs that build or test the SDK need to run."""

# On a pull request they are skipped when every file it changes is one that cannot affect them: the benchmarks, Markdown,
# the other workflows and the scripts only they use. The workflow file passed as the first argument always counts, as do
# the files matching the patterns passed after it, which name what the workflow reads among the files skipped otherwise.
# Any other event runs everything. A pattern is an fnmatch pattern, where "*" also matches "/".
#
# Writes run=true or run=false to $GITHUB_OUTPUT and lists the files that count in the job summary.
#     python3 .github/scripts/sdk_changes.py .github/workflows/<file>.yml [pattern ...]

import fnmatch
import json
import os
import subprocess
import sys

CANNOT_AFFECT_THE_SDK = [
    "Benchmarks/*",
    "*.md",
    ".codacy.yml",
    ".markdownlint.json",
    ".github/CODEOWNERS",
    ".github/dependabot.yml",
    ".github/workflows/*",
    ".github/farm/*",
    ".github/scripts/benchmark_results.py",
    ".github/scripts/benchmark_rounds.sh",
    ".github/scripts/ci_report.py",
    ".github/scripts/launch_app.sh",
    ".github/scripts/launch_rounds.sh",
    ".github/scripts/perf_gate.sh",
    ".github/scripts/perf_report.py",
    ".github/scripts/public-api.sh",
    ".github/scripts/public_api_report.sh",
    ".github/scripts/sarif_summary.py",
    ".github/scripts/simulator.py",
    ".github/scripts/size_results.py",
    ".github/scripts/thread_safety.py",
]
# the most files the pull request files endpoint lists; a longer list may be cut, so everything runs
MAX_LISTED_FILES = 3000


def changed_files(repo, pr):
    """Returns the paths the pull request adds, changes, removes or renames, a renamed file under both names."""
    out = subprocess.run(
        ["gh", "api", "--paginate", "--slurp", f"repos/{repo}/pulls/{pr}/files?per_page=100"],
        check=True, capture_output=True).stdout
    files = [entry for page in json.loads(out) for entry in page]
    paths = [entry["filename"] for entry in files]
    paths += [entry["previous_filename"] for entry in files if entry.get("previous_filename")]
    return paths, len(files)


def counts(path, kept):
    """Whether a change to the path can affect the workflow's jobs."""
    if any(fnmatch.fnmatchcase(path, pattern) for pattern in kept):
        return True
    return not any(fnmatch.fnmatchcase(path, pattern) for pattern in CANNOT_AFFECT_THE_SDK)


def main():
    """Writes the decision for the workflow named on the command line."""
    if len(sys.argv) < 2:
        sys.exit("usage: sdk_changes.py <workflow file> [pattern ...]")
    kept = sys.argv[1:]
    if os.environ.get("GITHUB_EVENT_NAME") != "pull_request":
        run, reason, listed = True, "Not a pull request, so every job runs.", []
    else:
        paths, total = changed_files(os.environ["REPO"], os.environ["PR"])
        listed = sorted(path for path in set(paths) if counts(path, kept))
        if total == 0 or total >= MAX_LISTED_FILES:
            run, reason = True, f"The pull request lists {total} files, so every job runs."
        elif listed:
            run, reason = True, f"{len(listed)} of the changed files can affect the SDK jobs, so they run."
        else:
            run, reason = False, "No changed file can affect the SDK jobs, so they are skipped."
    with open(os.environ["GITHUB_OUTPUT"], "a") as out:
        out.write(f"run={'true' if run else 'false'}\n")
    summary = [f"### Files that can affect the SDK jobs\n\n{reason}\n"] + [f"- `{path}`" for path in listed[:100]]
    if len(listed) > 100:
        summary.append(f"- and {len(listed) - 100} more")
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
        out.write("\n".join(summary) + "\n")
    print(reason)


if __name__ == "__main__":
    main()
