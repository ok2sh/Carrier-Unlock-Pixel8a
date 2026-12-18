#!/usr/bin/env bash
# Usage: parse_carrier_lock.sh [parcel_dump_file]   (no arg: query device via adb)

set -euo pipefail

ADB=${ADB:-adb}
BASE_DIR="$(cd "$(dirname "$0")/.." >/dev/null 2>&1 && pwd)"
PARSER="${BASE_DIR}/tools/parse_parcel.py"

if ! command -v python3 >/dev/null 2>&1; then
  echo "ERROR: python3 not found in PATH" >&2
  exit 1
fi

if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [parcel_dump_file]" >&2
  exit 2
fi

if [[ $# -eq 1 ]]; then
  exec python3 "$PARSER" "$1"
fi

if ! command -v "$ADB" >/dev/null 2>&1; then
  echo "ERROR: ${ADB} not found in PATH" >&2
  exit 1
fi

"$ADB" shell "service call phone 152 s16 com.android.shell" | python3 "$PARSER" /dev/stdin
