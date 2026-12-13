#!/usr/bin/env bash
# Safe Android debloat helper (phones, Android TV / Google TV, Fire TV) over ADB.
#
#   debloat.sh snapshot [DIR]      save device info + package lists (do this first)
#   debloat.sh check PKG...        dependency checks before disabling
#   debloat.sh apply [--fallback-uninstall] LIST
#                                  disable every package in LIST for user 0, write LIST.undo.log;
#                                  --fallback-uninstall: if the ROM refuses to disable a system app
#                                  (HyperOS), remove it for user 0 instead (data kept, restore undoes it)
#   debloat.sh verify LIST         show which packages in LIST are NOT disabled (e.g. after reboot/update)
#   debloat.sh ensure PKG...|LIST  must-haves: confirm each is installed for user 0 and enabled
#   debloat.sh restore LIST        put every package in LIST back: re-install for user 0, default state
#
# LIST: one package per line; '#' starts a comment; blank lines ignored.
# Target device: ANDROID_SERIAL=<serial or ip:port> if more than one is connected.
set -euo pipefail

ME=$(basename "$0")
die() { echo "error: $*" >&2; exit 2; }
command -v adb >/dev/null || die "adb not found (install Android platform-tools)"

# adb output, CR stripped; never fails (callers inspect the text). Capture before grepping:
# 'adb | grep -q' under pipefail would report SIGPIPE as failure.
sh_() { local out; out=$(adb shell "$@" 2>&1) || true; printf '%s\n' "${out//$'\r'/}"; }

# Active device admins and device/profile owners, one "pkg/component" per line. Only the
# "Enabled Device Admins" section counts: the rest of the device_policy dump lists launchers,
# keyboards and vendor-required apps that are not admins.
admins() {
  sh_ dumpsys device_policy | awk '
    /Enabled Device Admins/ { s = 1; next }
    s && /^  [^ ]/          { s = 0 }
    s && /^    [A-Za-z0-9_.]+\/[^ ]*:$/ { sub(/^ +/, ""); sub(/:$/, ""); print }
    s && /ComponentInfo\{/ { match($0, /ComponentInfo\{[^}]+\}/); print substr($0, RSTART + 14, RLENGTH - 15) }'
  sh_ dpm list-owners | grep -vi '^no owners' || true
}

valid_pkg() { [[ $1 =~ ^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$ ]]; }

PKGS=()
load_list() {  # fills PKGS, aborts on anything that is not a package name
  [[ -f $1 ]] || die "list not found: $1"
  mapfile -t PKGS < <(sed -e 's/#.*//' -e 's/[[:space:]]//g' "$1" | grep -v '^$' || true)
  [[ ${#PKGS[@]} -gt 0 ]] || die "no packages in $1"
  local p
  for p in "${PKGS[@]}"; do valid_pkg "$p" || die "not a package name: '$p' in $1"; done
}

need_device() {
  local state
  state=$(adb get-state 2>/dev/null || true)
  [[ $state == device ]] || die "no authorized device (adb get-state: '${state:-none}'). Accept the prompt on the device?"
}

installed() { local l; l=$(sh_ pm list packages -u); grep -qx "package:$1" <<<"$l"; }
disabled_set() { sh_ pm list packages -d | sed -n 's/^package://p'; }
first_err() {  # the one line that says why, not the whole Java stack trace
  local l
  l=$(grep -m1 -E '^[[:space:]]*[a-zA-Z0-9_.]+(Exception|Error): ' <<<"$1" || grep -m1 -E 'Failure|Error|failed' <<<"$1" || head -1 <<<"$1")
  sed 's/^[[:space:]]*//' <<<"$l"
}
installed_for_user() { local l; l=$(sh_ pm list packages); grep -qx "package:$1" <<<"$l"; }

cmd_snapshot() {
  need_device
  local model dir
  model=$(sh_ getprop ro.product.model | tr -c 'A-Za-z0-9_-' '_' | sed 's/_*$//')
  dir=${1:-debloat-snapshot-${model:-device}-$(date +%Y%m%d-%H%M)}
  mkdir -p "$dir"
  {
    for p in ro.product.manufacturer ro.product.model ro.product.device ro.build.version.release \
             ro.build.version.sdk ro.build.display.id ro.build.fingerprint \
             ro.mi.os.version.name ro.miui.ui.version.name ro.build.version.oneui; do
      echo "$p=$(sh_ getprop "$p")"
    done
  } > "$dir/device.txt"
  local f
  for f in "-s system" "-3 third-party" "-d disabled" "-u all-incl-uninstalled" "-i -u installers"; do
    sh_ pm list packages ${f% *} | grep '^package:' | sort > "$dir/${f##* }.txt" || true
  done
  {
    echo "# Home role";            sh_ cmd role get-role-holders android.app.role.HOME || true
    echo "# Home activity";        sh_ cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME || true
    echo "# Keyboard";             sh_ settings get secure default_input_method
    echo "# Accessibility";        sh_ settings get secure enabled_accessibility_services
    echo "# Device admins/owners"; admins
  } > "$dir/roles.txt"
  local hos; hos=$(sh_ getprop ro.mi.os.version.name)
  if [[ $hos =~ ^OS([0-9]+) ]] && [[ ${BASH_REMATCH[1]} -ge 3 ]]; then
    echo "note: HyperOS $hos: system apps usually cannot be disabled, only removed for user 0."
    echo "      Ask the owner up front whether that is OK (apply --fallback-uninstall)."
  fi
  echo "snapshot written to $dir/ ($(wc -l < "$dir/system.txt") system, $(wc -l < "$dir/third-party.txt") third-party, $(wc -l < "$dir/disabled.txt") already disabled)"
}

cmd_check() {
  need_device
  [[ $# -gt 0 ]] || die "usage: check PKG..."
  local installers home wifi tvin policy acc ime
  installers=$(sh_ pm list packages -i -u)
  local roles r
  roles=$(for r in BROWSER SMS DIALER; do echo "$r $(sh_ cmd role get-role-holders android.app.role.$r)"; done)
  home=$( { sh_ cmd role get-role-holders android.app.role.HOME; \
            sh_ cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME; } 2>/dev/null || true)
  wifi=$(sh_ dumpsys wifi | grep -iE 'creator(name|uid)|lastUpdateName' || true)
  tvin=$(sh_ dumpsys tv_input 2>/dev/null || true)
  policy=$(admins)
  acc=$(sh_ settings get secure enabled_accessibility_services)
  ime=$(sh_ settings get secure default_input_method)
  local rc=0
  for pkg in "$@"; do
    valid_pkg "$pkg" || die "not a package name: $pkg"
    echo "== $pkg"
    if ! installed "$pkg"; then echo "   not installed: nothing to do"; continue; fi
    if ! installed_for_user "$pkg"; then echo "   already removed for user 0: nothing to do"; continue; fi
    local warn=0 deps info usage
    deps=$(grep -E "installer=$pkg\$" <<<"$installers" | sed 's/^package:\([^ ]*\).*/\1/' || true)
    if [[ -n $deps ]]; then
      local n; n=$(wc -l <<<"$deps")
      echo "   WARN installer/updater of $n package(s): $(head -5 <<<"$deps" | paste -sd' ')$([[ $n -gt 5 ]] && echo ' ...')"
      echo "        (they get no more updates; keep it if the system updater or security app is among them)"; warn=1
    fi
    grep -qF "$pkg" <<<"$home" && { echo "   WARN holds the Home role / is the launcher"; warn=1; }
    r=$(awk -v p="$pkg" '{ for (i = 2; i <= NF; i++) if ($i == p) print tolower($1) }' <<<"$roles")
    [[ -n $r ]] && { echo "   WARN default $r app: install and select another one first"; warn=1; }
    grep -qF "$pkg" <<<"$wifi" && { echo "   WARN created or updated a saved Wi-Fi network"; warn=1; }
    grep -qF "$pkg" <<<"$tvin" && { echo "   WARN provides a TV input (HDMI/tuner)"; warn=1; }
    grep -qE "(^|[^A-Za-z0-9_.])${pkg//./\\.}/" <<<"$policy" && { echo "   WARN active device admin or device/profile owner"; warn=1; }
    grep -qF "$pkg" <<<"$acc" && { echo "   WARN enabled accessibility service"; warn=1; }
    grep -qF "$pkg" <<<"$ime" && { echo "   WARN current keyboard"; warn=1; }
    info=$(sh_ dumpsys package "$pkg")
    if grep -qE 'sharedUser=|userId=1000\b|appId=1000\b' <<<"$info"; then
      local uid; uid=$(grep -oE 'sharedUser=SharedUserSetting\{[^ ]+ [^/}]+|userId=1000|appId=1000' <<<"$info" | head -1 | sed 's/.* //')
      echo "   WARN shared UID ($uid): never change its permissions/app-ops; disable only if clearly unneeded"; warn=1
    fi
    if grep -qiE 'TV_INPUT_BUTTON|android\.media\.tv\.TvInputService|GLOBAL_BUTTON' <<<"$info"; then
      echo "   WARN handles remote/TV buttons or is a TV input service"; warn=1
    fi
    usage=$(sh_ dumpsys usagestats | grep -F "package=$pkg " | grep -oE 'lastTimeUsed="[^"]+"' | sort | tail -1 || true)
    [[ -n $usage ]] && echo "   info $usage"
    if [[ $warn -eq 0 ]]; then echo "   ok: no dependency found (still ask the owner)"; else rc=1; fi
  done
  return $rc
}

cmd_apply() {
  need_device
  local fallback=0
  [[ ${1:-} == --fallback-uninstall ]] && { fallback=1; shift; }
  local list=${1:?usage: apply [--fallback-uninstall] LIST} log out ok=0 rem=0 fail=0 skip=0 blocked=0
  log="$list.undo.log"
  load_list "$list"
  echo "# $(date -Iseconds) apply $list on $(sh_ getprop ro.product.model)" >> "$log"
  local dis; dis=$(disabled_set)
  for pkg in "${PKGS[@]}"; do
    if ! installed "$pkg" || ! installed_for_user "$pkg"; then
      echo "skip  $pkg (not installed for user 0)"; skip=$((skip+1)); continue
    fi
    if grep -qx "$pkg" <<<"$dis"; then echo "skip  $pkg (already disabled)"; skip=$((skip+1)); continue; fi
    out=$(sh_ pm disable-user --user 0 "$pkg" || true)
    if grep -qiE 'new state: disabled' <<<"$out"; then
      echo "off   $pkg"; echo "disabled $pkg" >> "$log"; ok=$((ok+1)); continue
    fi
    if grep -qi 'Cannot disable system packages' <<<"$out"; then
      blocked=$((blocked+1))
      if [[ $fallback -eq 1 ]]; then
        out=$(sh_ pm uninstall -k --user 0 "$pkg" || true)
        if grep -q '^Success' <<<"$out"; then
          echo "rm    $pkg (removed for user 0, data kept)"; echo "removed-for-user $pkg" >> "$log"; rem=$((rem+1)); continue
        fi
      fi
    fi
    out=$(first_err "$out")
    echo "FAIL  $pkg: $out"; echo "failed $pkg: $out" >> "$log"; fail=$((fail+1))
  done
  echo "disabled: $ok, removed-for-user: $rem, failed: $fail, skipped: $skip"
  if [[ $blocked -gt 0 && $fallback -eq 0 ]]; then
    echo "note: this ROM refuses to disable $blocked system app(s) (HyperOS does). Ask the owner, then rerun with"
    echo "      $ME apply --fallback-uninstall $list   (removes them for user 0; '$ME restore $list' brings them back)"
  fi
  [[ $((ok + rem)) -gt 0 ]] && echo "Now reboot and run: $ME verify $list"
  return 0
}

cmd_verify() {
  need_device
  local list=${1:?usage: verify LIST} dis bad=0
  load_list "$list"
  dis=$(disabled_set)
  for pkg in "${PKGS[@]}"; do
    installed "$pkg" || continue
    installed_for_user "$pkg" || continue   # removed for user 0 counts as off
    grep -qx "$pkg" <<<"$dis" || { echo "ENABLED  $pkg"; bad=$((bad+1)); }
  done
  [[ $bad -eq 0 ]] && echo "all listed packages are disabled or removed for user 0" || { echo "$bad package(s) active again"; return 1; }
}

cmd_ensure() {  # must-haves still there and enabled
  need_device
  [[ $# -gt 0 ]] || die "usage: ensure PKG... | ensure LIST"
  local pkg dis bad=0
  if [[ $# -eq 1 && -f $1 ]]; then load_list "$1"; else PKGS=("$@"); fi
  dis=$(disabled_set)
  for pkg in "${PKGS[@]}"; do
    valid_pkg "$pkg" || die "not a package name: $pkg"
    if ! installed "$pkg"; then echo "MISSING   $pkg (not on the device)"; bad=$((bad+1))
    elif ! installed_for_user "$pkg"; then echo "REMOVED   $pkg (removed for user 0)"; bad=$((bad+1))
    elif grep -qx "$pkg" <<<"$dis"; then echo "DISABLED  $pkg"; bad=$((bad+1))
    else echo "ok        $pkg"; fi
  done
  [[ $bad -eq 0 ]] || { echo "$bad must-have(s) not available"; return 1; }
  echo "all must-haves installed and enabled"
}

cmd_restore() {
  need_device
  local list=${1:?usage: restore LIST} out
  load_list "$list"
  for pkg in "${PKGS[@]}"; do
    if installed "$pkg" && ! installed_for_user "$pkg"; then
      out=$(sh_ cmd package install-existing "$pkg" || true)   # was uninstalled for user 0
      echo "reinst $pkg: $out"
    fi
    out=$(sh_ pm default-state --user 0 "$pkg" || true)          # back to the factory state
    grep -qi 'new state' <<<"$out" || out=$(sh_ pm enable --user 0 "$pkg" || true)   # older Android
    echo "on    $pkg: $(first_err "$out")"
  done
  echo "done. Reboot and test."
}

case ${1:-} in
  snapshot) shift; cmd_snapshot "$@" ;;
  check)    shift; cmd_check "$@" ;;
  apply)    shift; cmd_apply "$@" ;;
  verify)   shift; cmd_verify "$@" ;;
  ensure)   shift; cmd_ensure "$@" ;;
  restore)  shift; cmd_restore "$@" ;;
  *) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
