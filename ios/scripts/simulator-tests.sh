#!/usr/bin/env bash
# Runs a part of the app or UI tests from the packed test build (build/Products) on a simulator, and says what really ran.
#
#   bash scripts/simulator-tests.sh PART MINIMUM "SELECTORS" "REQUIRED TESTS"
#
# PART starting with "ui" runs on one simulator without clones. SIMULATOR_OS (17, 26.5…) and
# SIMULATOR_NAME (iPhone 17) pick the simulator; empty: an iPhone on the newest iOS.
# STOP_AFTER: seconds after which everything is stopped and the run fails, for machines that freeze and then leave no log.
# Leaves build/test.log, build/TestResults.xcresult and build/tests.json. A failed test always fails this script.
set -euo pipefail
cd "$(dirname "$0")/.."
PART=$1 MINIMUM=$2
read -r -a SELECTORS <<< "$3"
read -r -a REQUIRED <<< "${4:-}"

UDID=$(xcrun simctl list devices available -j | python3 scripts/pick-simulator.py "${SIMULATOR_OS:-}" "${SIMULATOR_NAME:-}")

# The machines have three cores: macOS indexing the new files and the simulator would take one of them for the whole run.
if [ -n "${CI:-}" ]; then sudo mdutil -a -i off > /dev/null 2>&1 || true; fi

machine() {
  echo "-- $(date +%T) load $(sysctl -n vm.loadavg), $(memory_pressure -Q | tail -1), $(ps -A | wc -l | tr -d ' ') processes"
}
if [ -n "${STOP_AFTER:-}" ]; then
  (while sleep 120; do machine; done) & STATE=$!
  (sleep "$STOP_AFTER"; echo "::error::Stopped after $STOP_AFTER seconds"; machine; pkill -9 xcodebuild; xcrun simctl shutdown all) & STOP=$!
  trap 'kill "$STATE" "$STOP" 2>/dev/null || true' EXIT
fi

PARALLEL=()
# A second simulator, as Xcode makes for app tests by itself, is more than the iOS 27 machines carry.
if [[ "$PART" == ui* || -n "${STOP_AFTER:-}" ]]; then PARALLEL=(-parallel-testing-enabled NO); fi
RUN=$(ls build/Products/*.xctestrun)
run_tests() {
  # The time to find the simulator: with the short default, a busy machine "has no such device" and runs nothing.
  xcodebuild test-without-building -xctestrun "$RUN" -destination "id=$UDID" -destination-timeout 300 \
    ${PARALLEL[@]+"${PARALLEL[@]}"} "${SELECTORS[@]}" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 900 -maximum-test-execution-time-allowance 1500 \
    -resultBundlePath build/TestResults.xcresult 2>&1 | tee build/test.log |
    # Each test as it happens: a machine that dies leaves no other trace.
    { grep --line-buffered -E "Test [Cc]ase.*(started|passed|failed|skipped)" || true; }
}

bash scripts/warm-simulator.sh "$UDID"
status=0
run_tests || status=$?
# Once more only when the runner failed before any test case started. A failed test is never repeated.
if [[ "$status" != 0 && "$PART" == ui* ]] &&
   grep -qiE 'test runner failed to initialize.*(Accessibility|UI testing)|Timed out while loading Accessibility|Unable to find a device matching' build/test.log &&
   ! grep -qE 'Test Case .* started' build/test.log; then
  echo "::warning::The simulator failed before tests started; restarting once."
  mv build/test.log build/test-first-attempt.log
  if [ -d build/TestResults.xcresult ]; then mv build/TestResults.xcresult build/TestResults-first-attempt.xcresult; fi
  xcrun simctl shutdown "$UDID" || true
  bash scripts/warm-simulator.sh "$UDID"
  status=0
  run_tests || status=$?
fi

# The names and times, also of a test that never ended, and what a failed Swift Testing expectation says.
grep -E "Test [Cc]ase.*(started|passed|failed|skipped)|✘|↳|Test run with|error:|exceeded|Card menu:" build/test.log | tail -200 || true
if [[ "$status" != 0 && "$PART" == ui* ]]; then
  # The steps before each failure: the log can be read from a phone, the result bundle can't.
  echo "::group::Steps before each failure"
  grep -B45 -E "error: -\[" build/test.log | grep -E "^ +t = |Membership UI state|error: -\[" | cut -c1-240 | tail -200 || true
  echo "::endgroup::"
fi

# The pictures that differ from their reference, as text: who reads only the log can look at them too.
if [ -d build/snapshots ]; then
  find build/snapshots -name '*.diff.png' | sort | head -8 | while read -r diff; do
    for picture in "${diff%.diff.png}.png" "$diff"; do
      [ -f "$picture" ] || continue
      echo "::group::PICTURE $(basename "$picture")"
      base64 < "$picture" | fold -w 1000 | sed 's/^/PNG /'
      echo "::endgroup::"
    done
  done
fi

[ -d build/TestResults.xcresult ] || { tail -40 build/test.log; echo "::error::No test result"; exit 1; }
xcrun xcresulttool get test-results summary --path build/TestResults.xcresult --compact > build/summary.json
xcrun xcresulttool get test-results tests --path build/TestResults.xcresult --compact > build/tests.json
python3 scripts/check-test-results.py build/summary.json build/tests.json "$MINIMUM" ${REQUIRED[@]+"${REQUIRED[@]}"}
exit "$status"
