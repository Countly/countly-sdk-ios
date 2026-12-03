#!/usr/bin/env bash
# Runs the Benchmarks package's tests built against the base SDK and against the head SDK, interleaved on one simulator,
# so that each round of the two sees the same simulator state. The order flips every round, so neither side always runs
# first. Each run's output goes to <out>/<side>/<round>.log.
#   $1 the base build's derived data folder, or "-" to run the head alone
#   $2 the head build's derived data folder
#   $3 simulator UDID
#   $4 output directory
#   $5 number of rounds
# BASE_SDK is the base SDK checkout the base build was made from, BENCH_ITERATIONS the iterations of each benchmark,
# BENCH_CONFIGURATION the build configuration (Release when unset) and SANITIZER a sanitizer the builds were made with,
# such as Thread for Thread Sanitizer.
set -euo pipefail
base_build=$1
head_build=$2
udid=$3
out=$4
rounds=$5
package=$(cd "$(dirname "$0")/../../Benchmarks" && pwd)

# Runs one side's tests once and keeps the output.
#   $1 side name, $2 derived data folder, $3 round number
run_side() {
  local log="$out/$1/$3.log"
  mkdir -p "$out/$1"
  if ! (
    cd "$package"
    if [ "$1" = base ]; then export COUNTLY_SDK_PATH="$BASE_SDK"; fi
    sanitizer=()
    if [ -n "${SANITIZER:-}" ]; then sanitizer=("-enable${SANITIZER}Sanitizer" YES); fi
    TEST_RUNNER_BENCH_ITERATIONS="${BENCH_ITERATIONS:-10}" xcodebuild test-without-building \
      -scheme CountlyBenchmarks-Package -configuration "${BENCH_CONFIGURATION:-Release}" -destination "id=$udid" \
      -derivedDataPath "$2" -parallel-testing-enabled NO ${sanitizer[@]+"${sanitizer[@]}"}
  ) > "$log" 2>&1 || grep -q 'Restarting after unexpected exit' "$log"; then
    grep -E 'error|failed|Restarting' "$log" | tail -n 40 || tail -n 40 "$log"
    echo "::error::The $1 benchmarks failed in round $3"
    exit 1
  fi
  echo "round $3 $1: $(grep -c 'COUNTLY_BENCH' "$log") timings, $(grep -c 'COUNTLY_WORK' "$log") work counts"
}

for round in $(seq 1 "$rounds"); do
  if [ "$base_build" = "-" ]; then
    run_side head "$head_build" "$round"
  elif [ $((round % 2)) -eq 1 ]; then
    run_side base "$base_build" "$round"
    run_side head "$head_build" "$round"
  else
    run_side head "$head_build" "$round"
    run_side base "$base_build" "$round"
  fi
done
