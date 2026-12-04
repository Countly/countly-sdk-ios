#!/usr/bin/env bash
# Turns a gated comparison's exit status into the job's outcome. A result past its limit (status 1) fails the job unless
# the pull request carries the performance-approved label, read now, so re-running the job after adding the label is
# enough; it then only warns. Writes failed=true to $GITHUB_OUTPUT when the job must fail, and exits with any other
# non-zero status, an unreadable result.
#   $1 what was compared, for the messages
#   $2 the comparison's exit status
# Needs GH_TOKEN, REPO and PR.
set -euo pipefail
what=$1
status=$2

if [ "$status" -eq 0 ]; then
  exit 0
elif [ "$status" -ne 1 ]; then
  exit "$status"
fi
approved=$(gh api "repos/$REPO/issues/$PR/labels" --jq 'any(.[]; .name == "performance-approved")')
if [ "$approved" = "true" ]; then
  echo "::warning title=$what::Past the limit; the performance-approved label accepts it."
else
  echo "::error title=$what::Past the limit. If that is deliberate, add the performance-approved label and re-run this job."
  echo "failed=true" >> "$GITHUB_OUTPUT"
fi
