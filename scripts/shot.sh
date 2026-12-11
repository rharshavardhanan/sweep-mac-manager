#!/bin/zsh
# Usage: scripts/shot.sh <name> [extra launch arguments...]
# Launches a fresh Debug build of Sweep in the background (it never comes to the front), which draws its own
# window to screenshots/<name>.png and quits. Whatever app you are using stays in front.
# Examples:
#   scripts/shot.sh p0-onboarding-dark
#   scripts/shot.sh p0-main-light -SweepSelect overview -SweepAppearance light
set -euo pipefail
cd "$(dirname "$0")/.."
name=$1
shift
mkdir -p screenshots
out="$PWD/screenshots/$name.png"
log="$PWD/screenshots/$name.log"
marker=$(mktemp)
: > "$log"   # open --stderr appends; start each shot with an empty log
# A shot that must come to the front (-SweepSnapshotFront YES, for sheets) launches the normal way: since macOS 14
# an app started in the background can't bring itself forward.
background=(-g)
[[ " $* " == *" -SweepSnapshotFront YES "* ]] && background=()
open -W -n $background build/Build/Products/Debug/Sweep.app --stderr "$log" --args -SweepSnapshot "$out" "$@"
if [[ "$out" -nt "$marker" ]]; then echo "$out"; else
  echo "no new screenshot; log:" >&2
  cat "$log" >&2
  exit 1
fi
