#!/usr/bin/env bash
# Boots a simulator and opens Files and then the tested app once, before xcodebuild does.
#
#   bash scripts/warm-simulator.sh UDID
#
# The first start of an app on a cold simulator can take longer than XCTest waits ("Timed out while launching application"):
# its first test then fails without having run, and the next one with it (run 53025358967). Only starting this app helps; Files
# alone doesn't. It starts as the tests start it, and stays installed as after any other test.
# Then it waits, at most ten minutes, until the work of the first start is over: in three runs of the Pro tests three different
# tests ran out of time, mostly the first or second, at a load of 270 to 670 (runs 53042938005 and 53061923550). Not with
# STOP_AFTER: the services of iOS 27 keep its three cores busy for good (run 53022126070).
set -euo pipefail
cd "$(dirname "$0")/.."
UDID=$1 APP=build/Products/Debug-iphonesimulator/WidgetStudio.app

open_once() {
  local name=$1 try; shift
  for try in 1 2 3; do
    SECONDS=0
    if xcrun simctl launch "$UDID" "$name" "$@"; then
      echo "$name opened in $SECONDS s"
      sleep 20
      xcrun simctl terminate "$UDID" "$name" || true
      return 0
    fi
    echo "$name didn't open (try $try, $SECONDS s)"
  done
}

xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" > /dev/null
open_once com.apple.DocumentsApp
if [ -d "$APP" ]; then
  xcrun simctl install "$UDID" "$APP"
  open_once com.khaled.widgetstudio -uiTesting
else
  echo "::warning::$APP isn't there; the first test starts the app"
fi
if [ -z "${STOP_AFTER:-}" ]; then
  for _ in $(seq 1 20); do
    load=$(sysctl -n vm.loadavg | awk '{ print int($2) }')
    [ "$load" -lt 40 ] && break
    echo "$(date +%T) load $load, waiting for the first start to be over"
    sleep 30
  done
fi
echo "Load $(sysctl -n vm.loadavg) on $(sysctl -n hw.ncpu) cores"
