#!/usr/bin/env bash

set -euo pipefail

BASE_DIR="$(cd "$(dirname "$0")/.." >/dev/null 2>&1 && pwd)"
export BASE_DIR

# shellcheck source=scripts/lib/common.sh
source "${BASE_DIR}/scripts/lib/common.sh"

require_cmd "$ADB" "Install Android platform-tools and set ADB env variable."
require_cmd python3 "Install Python 3 and retry."
require_cmd shasum "Install a SHA-256 checksum utility and retry."

KSUD="${KSUD_REMOTE}"
PACKAGE="com.google.android.apps.work.oobconfig"
USER_ID=0
STATE_DIR="/data/system/users/${USER_ID}"
STATE="${STATE_DIR}/package-restrictions.xml"
RESERVE="${STATE}.reservecopy"
NVRAM="/mnt/vendor/nvdata/md/NVRAM/NVD_DATA/USER_MERGE"
PARSER="${BASE_DIR}/tools/parse_parcel.py"
STAMP="$(date +%Y%m%d-%H%M%S)"
RUN_DIR="${RUN_DIR:-${BASE_DIR}/logs/unlock-${STAMP}}"

mkdir -p "$RUN_DIR"
exec > >(tee "$RUN_DIR/operation.log") 2>&1

LOGCAT_PID=
FORCE_STOPPED=0
PACKAGE_STATE_REPLACED=0
SUCCESS=0
ORIGINAL_AIRPLANE=
REMOTE_WORK=
DEVICE=
BUILD=
BACKUP_DIR=

root_run() {
  local commands=$1
  printf '%s\n' "$commands" | "$ADB" shell "$KSUD debug su"
}

set_airplane() {
  root_run "set -eu; cmd connectivity airplane-mode $1"
}

restore_failure_state() {
  if [[ $PACKAGE_STATE_REPLACED == 1 && -n $REMOTE_WORK ]]; then
    log "Restoring original PackageManager state files"
    root_run "set -eu; cp '$REMOTE_WORK/rollback.main' '$REMOTE_WORK/recover.main'; cp '$REMOTE_WORK/rollback.reserve' '$REMOTE_WORK/recover.reserve'; chown system:system '$REMOTE_WORK/recover.main' '$REMOTE_WORK/recover.reserve'; chmod 660 '$REMOTE_WORK/recover.main' '$REMOTE_WORK/recover.reserve'; mv -f '$REMOTE_WORK/recover.main' '$STATE'; mv -f '$REMOTE_WORK/recover.reserve' '$RESERVE'; restorecon '$STATE' '$RESERVE'; sync" || true
  fi
  if [[ $FORCE_STOPPED == 1 ]]; then
    log "Removing $PACKAGE force-stop state"
    root_run "pm unstop --user $USER_ID $PACKAGE" || true
  fi
  if [[ $ORIGINAL_AIRPLANE == 0 || $ORIGINAL_AIRPLANE == 1 ]]; then
    log "Restoring original airplane-mode state"
    set_airplane "$([[ $ORIGINAL_AIRPLANE == 1 ]] && printf enable || printf disable)" || true
  fi
}

cleanup() {
  local rc=$?
  trap - EXIT
  set +e
  if [[ -n $LOGCAT_PID ]]; then
    kill "$LOGCAT_PID" 2>/dev/null || true
    wait "$LOGCAT_PID" 2>/dev/null || true
  fi
  if [[ $rc -ne 0 && $SUCCESS -ne 1 ]]; then
    restore_failure_state
  fi
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

read_rules() {
  local output=$1
  "$ADB" shell service call phone 152 | python3 "$PARSER" /dev/stdin > "$output"
  cat "$output"
}

assert_unlocked() {
  local output=$1
  grep -Fqx 'Allowed carriers: 0' "$output" &&
    grep -Fqx 'Excluded carriers: 0' "$output" &&
    grep -Fqx 'Policy Config Default Type: 1 (CARRIER_RESTRICTION_DEFAULT_ALLOWED)' "$output" &&
    grep -Fqx 'Multi-SIM Behavior Policy : 0 (MULTISIM_POLICY_NONE)' "$output" &&
    grep -Fqx 'Restriction Status        : 1 (NOT_RESTRICTED)' "$output"
}

verify_package_xml() {
  python3 - "$1" "$PACKAGE" <<'PY'
import sys
import xml.etree.ElementTree as ET

path, package = sys.argv[1:]
entries = [entry for entry in ET.parse(path).getroot().iter("pkg") if entry.attrib.get("name") == package]
assert len(entries) == 1, f"expected one package entry, found {len(entries)}"
expected = {"inst": "false", "stopped": "true", "nl": "true"}
for key, value in expected.items():
    actual = entries[0].attrib.get(key)
    assert actual == value, f"{key}: expected {value}, found {actual}"
print("Verified package entry:", entries[0].attrib)
PY
}

DEVICE="$(get_device_codename)"
BUILD="$(get_device_build)"
case "${DEVICE}:${BUILD}" in
  akita:CP2A.260805.005|akita:CP3A.261005.005|grizzly:CD1A.260905.001.A1)
    ;;
  *)
    err "Unsupported device/build: ${DEVICE:-unknown}/${BUILD:-unknown}"
    err "Add an explicit device/build profile only after validating the transaction IDs and NVRAM path."
    exit 1
    ;;
esac
BACKUP_DIR="${BACKUP_DIR:-${BASE_DIR}/backups/${DEVICE}-${STAMP}}"
if [[ -e $BACKUP_DIR && -n $(ls -A "$BACKUP_DIR" 2>/dev/null) ]]; then
  err "Backup directory is not empty: $BACKUP_DIR"
  exit 1
fi
mkdir -p "$BACKUP_DIR"

ROOT_ID="$(root_run 'id' | tr -d '\r')"
log "Device=$DEVICE Build=$BUILD"
log "root=$ROOT_ID"
if ! grep -q 'uid=0(root)' <<<"$ROOT_ID"; then
  err "KernelSU root is not active."
  exit 1
fi

ORIGINAL_AIRPLANE="$("$ADB" shell settings get global airplane_mode_on | tr -d '\r')"
if [[ $ORIGINAL_AIRPLANE != 0 && $ORIGINAL_AIRPLANE != 1 ]]; then
  err "Unknown airplane-mode state: $ORIGINAL_AIRPLANE"
  exit 1
fi

log "Capturing rules before modification"
read_rules "$RUN_DIR/rules.before.txt"
cp "$RUN_DIR/rules.before.txt" "$BACKUP_DIR/rules.before.txt"

REMOTE_WORK="/data/local/tmp/carrier-unlock-work-$$"
log "Backing up PackageManager and modem state"
root_run "set -eu; rm -rf '$REMOTE_WORK'; mkdir -p '$REMOTE_WORK'; cp '$STATE' '$REMOTE_WORK/rollback.main'; cp '$RESERVE' '$REMOTE_WORK/rollback.reserve'; cp '$NVRAM' '$REMOTE_WORK/USER_MERGE.before'; abx2xml '$STATE' '$REMOTE_WORK/plain.xml'; chown -R shell:shell '$REMOTE_WORK'; chmod -R u=rwX,go=rX '$REMOTE_WORK'"
"$ADB" pull "$REMOTE_WORK/rollback.main" "$BACKUP_DIR/package-restrictions.xml" >/dev/null
"$ADB" pull "$REMOTE_WORK/rollback.reserve" "$BACKUP_DIR/package-restrictions.xml.reservecopy" >/dev/null
"$ADB" pull "$REMOTE_WORK/USER_MERGE.before" "$BACKUP_DIR/USER_MERGE.bin" >/dev/null
"$ADB" pull "$REMOTE_WORK/plain.xml" "$RUN_DIR/package-restrictions.before.xml" >/dev/null
(
  cd "$BACKUP_DIR"
  shasum -a 256 USER_MERGE.bin package-restrictions.xml package-restrictions.xml.reservecopy rules.before.txt > SHA256SUMS.device
  shasum -a 256 -c SHA256SUMS.device
)

log "Preparing and validating PackageManager state patch"
python3 - "$RUN_DIR/package-restrictions.before.xml" "$RUN_DIR/package-restrictions.patched.xml" "$PACKAGE" <<'PY'
import re
import sys
from pathlib import Path

source, destination, package = sys.argv[1:]
text = Path(source).read_text()
pattern = re.compile(r'<pkg\b[^>]*\bname="' + re.escape(package) + r'"[^>]*/>')
matches = list(pattern.finditer(text))
assert len(matches) == 1, f"expected one self-closing package entry, found {len(matches)}"
tag = matches[0].group(0)
for key, value in {"inst": "false", "stopped": "true", "nl": "true"}.items():
    attr = re.compile(r"\s" + key + r'="[^"]*"')
    if attr.search(tag):
        tag = attr.sub(f' {key}="{value}"', tag)
    else:
        tag = tag[:-2] + f' {key}="{value}" />'
text = text[: matches[0].start()] + tag + text[matches[0].end() :]
Path(destination).write_text(text)
PY
verify_package_xml "$RUN_DIR/package-restrictions.patched.xml"
"$ADB" push "$RUN_DIR/package-restrictions.patched.xml" "$REMOTE_WORK/patched.xml" >/dev/null
root_run "set -eu; xml2abx '$REMOTE_WORK/patched.xml' '$REMOTE_WORK/patched.abx'; abx2xml '$REMOTE_WORK/patched.abx' '$REMOTE_WORK/verified.xml'; chown shell:shell '$REMOTE_WORK/verified.xml'; chmod 644 '$REMOTE_WORK/verified.xml'"
"$ADB" pull "$REMOTE_WORK/verified.xml" "$RUN_DIR/package-restrictions.verified.xml" >/dev/null
verify_package_xml "$RUN_DIR/package-restrictions.verified.xml"
log "ABX round-trip verification passed; live package files have not been replaced"

FORCE_STOPPED=1
root_run "set -eu; am force-stop $PACKAGE"
"$ADB" logcat -T 1 -v threadtime > "$RUN_DIR/modem.logcat" &
LOGCAT_PID=$!

log "Disabling airplane mode and waiting for radio availability"
set_airplane disable
sleep 8
[[ $("$ADB" shell settings get global airplane_mode_on | tr -d '\r') == 0 ]] || {
  err "Airplane mode did not turn off"
  exit 1
}
read_rules "$RUN_DIR/rules.radio-ready.txt"

log "Calling SET_ALLOWED_CARRIERS"
if ! root_run 'set -eu; service call phone 151 i32 1 i32 0 i32 0 i32 1 i32 0 i32 1 i32 0 i32 0 i32 0' > "$RUN_DIR/set_allowed_carriers.out" 2>&1; then
  cat "$RUN_DIR/set_allowed_carriers.out"
  err "SET_ALLOWED_CARRIERS command failed"
  exit 1
fi
cat "$RUN_DIR/set_allowed_carriers.out"
sleep 3
read_rules "$RUN_DIR/rules.after-set.txt"
if ! assert_unlocked "$RUN_DIR/rules.after-set.txt"; then
  err "Modem did not confirm unrestricted rules; aborting before persistence cycle"
  exit 1
fi

log "Cycling airplane mode to flush modem NVRAM"
set_airplane enable
sleep 15
set_airplane disable
sleep 8
read_rules "$RUN_DIR/rules.after-radio-cycle.txt"
if ! assert_unlocked "$RUN_DIR/rules.after-radio-cycle.txt"; then
  err "Unrestricted rules did not survive the radio cycle"
  exit 1
fi

log "Capturing post-change USER_MERGE"
root_run "set -eu; cp '$NVRAM' '$REMOTE_WORK/USER_MERGE.after'; chown shell:shell '$REMOTE_WORK/USER_MERGE.after'; chmod 644 '$REMOTE_WORK/USER_MERGE.after'; sync"
"$ADB" pull "$REMOTE_WORK/USER_MERGE.after" "$RUN_DIR/USER_MERGE.after.bin" >/dev/null
shasum -a 256 "$BACKUP_DIR/USER_MERGE.bin" "$RUN_DIR/USER_MERGE.after.bin" | tee "$RUN_DIR/USER_MERGE.hashes.txt"
if cmp -s "$BACKUP_DIR/USER_MERGE.bin" "$RUN_DIR/USER_MERGE.after.bin"; then
  log "USER_MERGE is byte-identical before and after the operation"
else
  log "USER_MERGE changed; before/after copies are preserved"
fi

log "Installing verified PackageManager state"
PACKAGE_STATE_REPLACED=1
root_run "set -eu; cp '$REMOTE_WORK/patched.abx' '$REMOTE_WORK/new.main'; cp '$REMOTE_WORK/patched.abx' '$REMOTE_WORK/new.reserve'; chown system:system '$REMOTE_WORK/new.main' '$REMOTE_WORK/new.reserve'; chmod 660 '$REMOTE_WORK/new.main' '$REMOTE_WORK/new.reserve'; mv -f '$REMOTE_WORK/new.main' '$STATE'; mv -f '$REMOTE_WORK/new.reserve' '$RESERVE'; restorecon '$STATE' '$RESERVE'; sync; chown -R shell:shell '$REMOTE_WORK'"

log "Rebooting to reload PackageManager state"
reboot_and_wait || exit 1
read_rules "$RUN_DIR/rules.after-reboot.txt"
if ! assert_unlocked "$RUN_DIR/rules.after-reboot.txt"; then
  err "Unrestricted rules did not survive reboot"
  exit 1
fi

"$ADB" shell dumpsys package "$PACKAGE" > "$RUN_DIR/oobconfig.after-reboot.txt"
if ! grep -q 'installed=false' "$RUN_DIR/oobconfig.after-reboot.txt" ||
  ! grep -q 'stopped=true' "$RUN_DIR/oobconfig.after-reboot.txt" ||
  ! grep -q 'notLaunched=true' "$RUN_DIR/oobconfig.after-reboot.txt"; then
  err "$PACKAGE did not retain its disabled state after reboot"
  exit 1
fi
log "SELinux status after reboot: $("$ADB" shell getenforce | tr -d '\r')"
"$ADB" shell "rm -rf '$REMOTE_WORK'" || warn "Recovery files remain at $REMOTE_WORK"

SUCCESS=1
log "Unlock verified after reboot; $PACKAGE remains disabled and the modem is unrestricted"
log "Verified original backup: $BACKUP_DIR"
log "Run artifacts: $RUN_DIR"
log "Test with a SIM from a carrier that was not previously allowlisted."
