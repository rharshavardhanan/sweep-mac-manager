#!/bin/zsh
# Usage: scripts/verify-scan.sh
# Checks Space Lens on this Mac with the Debug build of Sweep. Everything here only reads.
#  1. Sweep scans the home folder and runs /usr/bin/du itself, so both read with Sweep's Full Disk Access.
#     The totals must agree within 1%.
#  2. Sweep starts the full Space Lens scan, cancels it after 3 seconds, and times how long stopping takes.
#     It must stop in under 1 second.
# Results: screenshots/verify-scan.json and screenshots/verify-cancel.json.
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/Build/Products/Debug/Sweep.app
mkdir -p screenshots
scan="$PWD/screenshots/verify-scan.json"
cancel="$PWD/screenshots/verify-cancel.json"
marker=$(mktemp)

open -W -n "$app" --args -SweepVerifyScan "$scan"
open -W -n "$app" --args -SweepVerifyScan "$cancel" -SweepCancelScanAfter 3
if [[ ! "$scan" -nt "$marker" || ! "$cancel" -nt "$marker" ]]; then
  echo "Sweep wrote no new results" >&2
  exit 1
fi

value() { plutil -extract "$2" raw -o - "$1"; }
print "Full Disk Access: $(value "$scan" fullDiskAccess)"
print "Home: Sweep $(value "$scan" sweepBytes) bytes in $(value "$scan" sweepSeconds) s, du $(value "$scan" duBytes) bytes in $(value "$scan" duSeconds) s"
print "Difference: $(value "$scan" difference)   Skipped (iCloud placeholders): $(plutil -extract skipped json -o - "$scan")"
print "Cancel: stopped in $(value "$cancel" stopSeconds) s with $(value "$cancel" stoppedWith), after $(value "$cancel" itemsCountedBeforeCancel) items"
awk -v d="$(value "$scan" difference)" -v s="$(value "$cancel" stopSeconds)" \
  'BEGIN { if (d < 0) d = -d; ok = (d <= 0.01 && s < 1); print (ok ? "PASS" : "FAIL"); exit !ok }'
