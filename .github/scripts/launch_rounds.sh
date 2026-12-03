#!/usr/bin/env bash
# Launches the launch benchmark app's builds on one simulator, one launch of each per round and the order turning every
# round, so each build sees the same simulator state. Each build is installed and launched once first, and that launch
# is not kept. Each kept launch's output goes to <out>/<build>/<round>.log. A launch that does not report is tried once
# more, since a freshly booted simulator sometimes stalls one.
#   $1 simulator UDID
#   $2 output directory
#   $3 number of rounds
#   $4... NAME=APP pairs, for example none=/path/to/none.app
set -euo pipefail
udid=$1
out=$2
rounds=$3
shift 3
names=()
apps=()
for pair in "$@"; do
  names+=("${pair%%=*}")
  apps+=("${pair#*=}")
done

# Prints the bundle identifier of an app.
bundle_of() {
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Info.plist"
}

# Launches an app and prints its output until it exits; gives up after two minutes.
launch() {
  perl -e 'alarm shift; exec @ARGV' 120 xcrun simctl launch --console-pty --terminate-running-process "$udid" "$1"
}

for i in "${!apps[@]}"; do
  SECONDS=0
  xcrun simctl install "$udid" "${apps[$i]}"
  installed=$SECONDS
  launch "$(bundle_of "${apps[$i]}")" > /dev/null || true
  echo "${names[$i]}: installed in ${installed} s, first launch in $((SECONDS - installed)) s"
done

for round in $(seq 1 "$rounds"); do
  for k in "${!names[@]}"; do
    i=$(((k + round) % ${#names[@]}))
    log="$out/${names[$i]}/$round.log"
    mkdir -p "$out/${names[$i]}"
    for attempt in 1 2; do
      if launch "$(bundle_of "${apps[$i]}")" > "$log" 2>&1 && grep -q '"bench":"coldStart"' "$log"; then
        break
      elif [ "$attempt" -eq 2 ]; then
        tail -n 20 "$log"
        echo "::error::The ${names[$i]} build did not report its launch in round $round"
        exit 1
      fi
    done
  done
done
echo "$rounds rounds of ${names[*]}"
