#!/usr/bin/env bash
# Prints the compilation conditions given to it, with WS_XL27 in front when this Xcode has the iOS 27 SDK (ADR-030, ADR-056):
#   bash scripts/build-conditions.sh WS_DEVELOPER WS_APPSTORE
set -euo pipefail
major=$(xcodebuild -version | awk '/^Xcode/ {split($2, v, "."); print v[1]}')
if [ "${major:-0}" -ge 27 ]; then set -- WS_XL27 "$@"; fi
echo "$*"
