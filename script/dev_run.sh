#!/usr/bin/env bash
# Development helper used during integration testing: rebuilds dist/Pluck.app and runs its
# executable from the current shell. A process started this way inherits the shell's
# Accessibility trust, which avoids re-approving ad-hoc builds on every iteration.
# The supported way to launch Pluck is ./script/build_and_run.sh (Launch Services).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$ROOT/script/build_and_run.sh" --no-launch "$@"
pkill -f "/Pluck.app/Contents/MacOS/Pluck$" 2>/dev/null || true
sleep 0.5
nohup "$ROOT/dist/Pluck.app/Contents/MacOS/Pluck" >"$ROOT/build/logs/pluck-dev.log" 2>&1 &
echo "Development Pluck running (pid $!)"
