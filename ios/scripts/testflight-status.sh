#!/usr/bin/env bash
# TestFlight state of the newest builds (ADR-046). Uses the key and Issuer ID in the signing folder; prints neither.
set -euo pipefail
SIGNING="${WS_SIGNING_DIR:-$HOME/Documents/WidgetStudio-signing}"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
swiftc "$(dirname "$0")/testflight-status.swift" -o "$TMP/status"
"$TMP/status" "$(ls "$SIGNING"/AuthKey_*.p8 | head -1)" "${ASC_ISSUER_ID:-$(cat "$SIGNING/issuer-id.txt")}"
