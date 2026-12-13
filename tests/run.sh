#!/usr/bin/env bash
# Tests for debloat.sh against a fake adb (tests/fake-adb/adb). No device needed.
#   tests/run.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$HERE/../skills/android-debloat/scripts/debloat.sh
export PATH="$HERE/fake-adb:$PATH"
unset ANDROID_SERIAL
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

pass=0 fail=0 OUT="" RC=0
ok()  { pass=$((pass+1)); }
bad() { fail=$((fail+1)); echo "FAIL [$CASE] $*"; }
run() { OUT=$(cd "$WORK" && bash "$SCRIPT" "$@" 2>&1); RC=$?; }
has()    { grep -qF -- "$1" <<<"$OUT" && ok || bad "output lacks: $1"$'\n'"$OUT"; }
hasnt()  { grep -qF -- "$1" <<<"$OUT" && bad "output should not contain: $1"$'\n'"$OUT" || ok; }
rc()     { [[ $RC -eq $1 ]] && ok || bad "exit code $RC, expected $1"$'\n'"$OUT"; }
state()  { awk -F'\t' -v p="$1" '$1 == p { print $3 " " $4 }' "$FAKE_DEVICE/packages.tsv"; }
is()     { local got; got=$(state "$1"); [[ $got == "$2" ]] && ok || bad "$1 is '$got', expected '$2'"; }
list()   { printf '%s\n' "$@" > "$WORK/batch.txt"; rm -f "$WORK/batch.txt.undo.log"; }

device() {  # fresh fake phone
  export FAKE_DEVICE=$WORK/device
  rm -rf "$FAKE_DEVICE"; mkdir -p "$FAKE_DEVICE"
  printf '%s\t%s\t%s\t%s\t%s\n' \
    com.vendor.launcher   system 0 true  null \
    com.vendor.store      system 0 true  null \
    com.vendor.weather    system 0 true  com.vendor.store \
    com.vendor.notes      system 0 true  com.vendor.store \
    com.vendor.ads        system 0 true  null \
    com.vendor.analytics  system 0 true  null \
    com.vendor.setup      system 0 true  null \
    com.vendor.tvinput    system 0 true  null \
    com.vendor.core       system 0 true  null \
    com.vendor.locked     system 0 true  null \
    com.vendor.removed    system 0 false null \
    com.vendor.browser    system 0 true  null \
    com.vendor.sms        system 0 true  null \
    com.google.keyboard   system 0 true  null \
    com.corp.mdm          third  0 true  com.android.vending \
    com.corp.mdmx         third  0 true  com.android.vending \
    com.example.owner     third  0 true  com.android.vending \
    com.screen.reader     third  0 true  com.android.vending \
    com.example.game      third  0 true  com.android.vending \
    > "$FAKE_DEVICE/packages.tsv"
  echo 2311TEST                                     > "$FAKE_DEVICE/model"
  echo com.vendor.launcher/.Launcher                > "$FAKE_DEVICE/home"
  echo com.google.keyboard/.LatinIME                > "$FAKE_DEVICE/ime"
  echo com.screen.reader/.ReaderService             > "$FAKE_DEVICE/accessibility"
  echo '  creatorName=com.vendor.setup'             > "$FAKE_DEVICE/wifi"
  echo '  Input: com.vendor.tvinput/.HdmiService'   > "$FAKE_DEVICE/tv_input"
  echo com.vendor.core                              > "$FAKE_DEVICE/shared_uid"
  echo com.vendor.locked                            > "$FAKE_DEVICE/protected"
  echo com.vendor.tvinput                           > "$FAKE_DEVICE/tv_buttons"
  echo com.vendor.browser                           > "$FAKE_DEVICE/role_BROWSER"
  echo com.vendor.sms                               > "$FAKE_DEVICE/role_SMS"
  echo '  package=com.example.game totalTime=10 lastTimeUsed="2026-12-01 10:00:00"' > "$FAKE_DEVICE/usage"
  cat > "$FAKE_DEVICE/device_policy" <<'EOF'
Current Device Policy Manager state:
  Enabled Device Admins (User 0, provisioningState: 3):
    com.corp.mdm/com.corp.mdm.AdminReceiver:
      uid=10200

    mPasswordOwner=-1
  Constants:
PersonalAppsSuspensionHelper
  launcher packages: 1 apps
    0: com.vendor.launcher
  input method packages: 1 apps
    0: com.google.keyboard
EOF
}

CASE="usage"; device
run; rc 2; has "debloat.sh apply [--fallback-uninstall] LIST"; has "Target device"

CASE="no device"; device; touch "$FAKE_DEVICE/offline"
run check com.vendor.ads; rc 2; has "no authorized device"

CASE="snapshot"; device
run snapshot snap; rc 0; has "13 system, 5 third-party, 0 already disabled"; hasnt "HyperOS"
for f in device system third-party disabled all-incl-uninstalled installers roles; do
  [[ -s $WORK/snap/$f.txt || $f == disabled ]] && ok || bad "snapshot file $f.txt missing or empty"
done
grep -qx 'com.corp.mdm/com.corp.mdm.AdminReceiver' "$WORK/snap/roles.txt" && ok || bad "roles.txt lacks the device admin"
grep -q 'com.vendor.launcher' <(sed -n '/Device admins/,$p' "$WORK/snap/roles.txt") && bad "launcher listed as device admin" || ok

CASE="check: each dependency"; device; echo 'User  0: admin=com.example.owner/.Receiver,DeviceOwner' > "$FAKE_DEVICE/owners"
run check com.vendor.store;     rc 1; has "installer/updater of 2 package(s): com.vendor.weather com.vendor.notes"; hasnt "..."; has "get no more updates"
run check com.vendor.browser;   rc 1; has "default browser app"
run check com.vendor.sms;       rc 1; has "default sms app"
run check com.vendor.launcher;  rc 1; has "holds the Home role"; hasnt "device admin"
run check com.google.keyboard;  rc 1; has "current keyboard";    hasnt "device admin"
run check com.screen.reader;    rc 1; has "enabled accessibility service"
run check com.vendor.setup;     rc 1; has "saved Wi-Fi network"
run check com.vendor.tvinput;   rc 1; has "provides a TV input"; has "handles remote/TV buttons"
run check com.vendor.core;      rc 1; has "shared UID (android.uid.system)"
run check com.corp.mdm;         rc 1; has "active device admin"
run check com.corp.mdmx;        rc 0; hasnt "device admin"; has "ok: no dependency found"
run check com.example.owner;    rc 1; has "device/profile owner"
run check com.example.game;     rc 0; has 'lastTimeUsed="2026-12-01 10:00:00"'
run check com.vendor.removed;   rc 0; has "already removed for user 0"
run check com.not.there;        rc 0; has "not installed"
run check 'bad;name';           rc 2; has "not a package name"
run check com.vendor.ads com.vendor.store; rc 1; has "== com.vendor.ads"; has "== com.vendor.store"

CASE="apply/verify/restore (stock Android)"; device
list '# batch' com.vendor.ads '' 'com.vendor.analytics  # comment' com.vendor.removed com.not.there com.vendor.locked
run apply batch.txt; rc 0
has "off   com.vendor.ads"; has "off   com.vendor.analytics"
has "skip  com.vendor.removed"; has "skip  com.not.there"
has "FAIL  com.vendor.locked: java.lang.IllegalArgumentException: Failure -1000"; hasnt "at com.android.server"
has "disabled: 2, removed-for-user: 0, failed: 1, skipped: 2"; hasnt "fallback-uninstall"; has "Now reboot and run: debloat.sh verify"
is com.vendor.ads "3 true"; is com.vendor.analytics "3 true"; is com.vendor.locked "0 true"
grep -qx "disabled com.vendor.ads" "$WORK/batch.txt.undo.log" && ok || bad "undo log lacks com.vendor.ads"
list com.vendor.ads com.vendor.analytics
run verify batch.txt; rc 0; has "all listed packages are disabled"
awk -F'\t' -v OFS='\t' '$1 == "com.vendor.ads" { $3 = 0 } { print }' "$FAKE_DEVICE/packages.tsv" > "$WORK/t" && mv "$WORK/t" "$FAKE_DEVICE/packages.tsv"
run verify batch.txt; rc 1; has "ENABLED  com.vendor.ads"; has "1 package(s) active again"
run restore batch.txt; rc 0; is com.vendor.ads "0 true"; is com.vendor.analytics "0 true"; has "new state: default"

CASE="invalid list changes nothing"; device
list com.vendor.ads 'rm -rf /'
run apply batch.txt; rc 2; has "not a package name"; is com.vendor.ads "0 true"
[[ -e $WORK/batch.txt.undo.log ]] && bad "undo log written for an invalid list" || ok
run apply missing.txt; rc 2; has "list not found"

CASE="HyperOS: refuses, fallback, restore"; device; echo hyperos > "$FAKE_DEVICE/rom"; echo ro.mi.os.version.name=OS3.0 > "$FAKE_DEVICE/props"
run snapshot snap2; rc 0; has "HyperOS OS3.0: system apps usually cannot be disabled"
grep -qx 'ro.mi.os.version.name=OS3.0' "$WORK/snap2/device.txt" && ok || bad "device.txt lacks the HyperOS version"
list com.vendor.ads
run apply batch.txt; rc 0; hasnt "Now reboot"
list com.vendor.ads com.example.game
run apply batch.txt; rc 0
has "FAIL  com.vendor.ads: java.lang.SecurityException: Cannot disable system packages."
has "off   com.example.game"; has "refuses to disable 1 system app(s)"; has "apply --fallback-uninstall"
is com.vendor.ads "0 true"
run apply --fallback-uninstall batch.txt; rc 0
has "rm    com.vendor.ads (removed for user 0, data kept)"; has "skip  com.example.game (already disabled)"; hasnt "refuses to disable"
is com.vendor.ads "0 false"
grep -qx "removed-for-user com.vendor.ads" "$WORK/batch.txt.undo.log" && ok || bad "undo log lacks removed-for-user"
run verify batch.txt; rc 0; has "disabled or removed for user 0"
run check com.vendor.ads; rc 0; has "already removed for user 0"
run restore batch.txt; rc 0; has "reinst com.vendor.ads"
is com.vendor.ads "0 true"; is com.example.game "0 true"

CASE="ensure must-haves"; device
run ensure com.vendor.launcher com.google.keyboard; rc 0; has "all must-haves installed and enabled"
list com.vendor.ads; run apply batch.txt
run ensure com.vendor.launcher com.vendor.ads com.vendor.removed com.not.there; rc 1
has "ok        com.vendor.launcher"; has "DISABLED  com.vendor.ads"; has "REMOVED   com.vendor.removed"; has "MISSING   com.not.there"
printf '%s\n' '# must-haves' com.vendor.launcher com.google.keyboard > "$WORK/keep.txt"
run ensure keep.txt; rc 0; has "ok        com.google.keyboard"

CASE="adb off takes the device away"; device
OUT=$(FAKE_DEVICE=$FAKE_DEVICE "$HERE/fake-adb/adb" shell settings put global adb_enabled 0)
run check com.vendor.ads; rc 2; has "no authorized device"

echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
