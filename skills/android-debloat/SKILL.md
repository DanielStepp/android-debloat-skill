---
name: android-debloat
description: Safely debloat an Android phone, Android TV / Google TV or Amazon Fire TV over ADB without breaking it. Use when the user wants to remove or disable preinstalled apps, bloatware, ads, telemetry or OEM junk, make a TV or stick faster, clean up a relative's device, or undo a debloat. Covers inventory and backup, the dependency checks that prevent bricked features (installers of other apps, Home/launcher, Wi-Fi owner, TV inputs, shared system UID), batch-and-reboot testing, a plain-language undo guide for the device owner, and closing ADB afterwards.
---

# Android debloat, the safe way

Goal: a leaner device that still does everything its owner uses, and every change reversible.
Speed matters less than not breaking a device that belongs to someone who cannot fix it.

## Ground rules

1. **Disable, don't uninstall.** Default to `pm disable-user --user 0 <pkg>`. Undo:
   `pm default-state --user 0 <pkg>` (older Android: `pm enable <pkg>`).
   Use `pm uninstall -k --user 0 <pkg>` only if disabling is refused and the owner agrees; undo with
   `cmd package install-existing <pkg>`. Never touch `/system` or root.
   HyperOS 3 (Android 16) refuses `disable-user` for **every** system app ("Cannot disable system
   packages"), so there removing for user 0 is the only way: `apply --fallback-uninstall`, after asking.
2. **Snapshot first.** Run `scripts/debloat.sh snapshot` before any change and keep the folder.
3. **Ask the owner what they use.** "Not needed" is their call. Check real usage too (step 2) —
   people forget they use the voice button or casting.
4. **Small batches, reboot between them.** A batch is 5–15 related packages. After each: reboot,
   then test the owner's must-haves (step 5).
5. **When unsure, keep it.** A package you can't explain stays. Write down why it stayed.
6. **Leave the device as locked down as you found it.** Turn ADB off at the end (step 7).

## Workflow

### 1. Connect and identify

- USB: enable Developer options (tap *Build number* 7×) → USB debugging.
- TV / Fire TV over network: Developer options → ADB/Network debugging, then `adb connect <ip>:5555`.
  The device shows "Allow USB debugging?" once — someone must accept it **at the device**.
- If several devices are attached, `export ANDROID_SERIAL=<serial or ip:port>`.
- Record model, OS and build: `scripts/debloat.sh snapshot` does this.
- TVs sleep and drop Wi-Fi after a few idle minutes: send `adb shell input keyevent KEYCODE_WAKEUP`
  before long steps, or disable the sleep timer for the session.

### 2. Build the candidate list

- `scripts/debloat.sh snapshot` writes system/third-party/disabled package lists and the installer map.
- Start from a curated list for the vendor if one exists (see `references/sources.md`), then trim it
  to this device: only packages that are actually installed.
- Look at usage before proposing removals: `adb shell dumpsys usagestats | grep -A3 <pkg>`
  (`lastTimeUsed`). Recently used → ask before touching.
- Sort candidates into: telemetry/ads, OEM extras, unused Google apps, owner's choice. Present the
  list grouped, with a one-line reason each, and let the owner strike lines.

### 3. Dependency checks (do these for every candidate)

`scripts/debloat.sh check <pkg>` runs them; read `references/dangerous-packages.md` for why.

| Check | Why it matters |
|---|---|
| Is it the **installer/updater of other packages**? | Removing it silently stops updates for those apps (a vendor "app store" can be the updater of the system updater itself). |
| Does it hold the **Home role** / is it the launcher? | No launcher = black screen after boot. Install and select a replacement first. |
| Does it **own a saved Wi-Fi network** (`creatorName`)? | Some TV setup wizards own the Wi-Fi config; disabling them can drop the network. |
| Does it provide a **TV input** or receive the remote's **input/TV buttons**? | HDMI/tuner inputs or the remote's Input key stop working. |
| **sharedUserId / UID 1000** (`android.uid.system`)? | Never change permissions or app-ops of such apps: `appops --uid` hits the whole system. |
| Is it a **device admin, accessibility service, keyboard, or default SMS/dialer**? | Disabling breaks the feature or locks the owner out. |
| Is it **protected** (disable fails for this one package, e.g. `Failure -1000`)? | Leave it; don't escalate to uninstall just to win. |
| Does the ROM refuse **all** system apps ("Cannot disable system packages", HyperOS)? | That is ROM policy, not protection. With the owner's OK use `apply --fallback-uninstall` (removes for user 0, data kept, `restore` undoes it). |

### 4. Apply in batches

```bash
scripts/debloat.sh apply batch1.txt     # one package per line, '#' comments allowed
adb reboot
scripts/debloat.sh verify batch1.txt    # are they still disabled after reboot?
```

`apply` writes an undo log next to the list. If it reports that the ROM refuses to disable system
apps, ask the owner, then run `apply --fallback-uninstall batch1.txt`. `verify` counts both
disabled and removed-for-user packages as off. Firmware updates can re-enable packages: `verify`
again after an update.

### 5. Test what the owner actually uses

After every reboot: Home screen loads, Wi-Fi, remote / voice button, inputs (HDMI, tuner),
casting, their streaming apps, app store updates, phone calls/SMS on phones, camera QR scanner.
Anything broken → `scripts/debloat.sh restore batchN.txt`, then bisect that batch.

### 6. Hand over an undo guide

Write a short note **in the owner's language**, for a non-technical reader:
what was changed (count + list file), what was kept on purpose, how to turn ADB on again,
the one-line restore command, and how to re-enable a single app. Store it with the snapshot.

### 7. Close ADB

```bash
adb shell settings put global adb_enabled 0
```

Verify: `adb devices` no longer lists it / port 5555 refuses. Some OEM skins (e.g. HyperOS) refuse
this without `WRITE_SECURE_SETTINGS`: then switch USB debugging off by hand on the device and say so.
Network ADB is a passwordless root-ish shell for anyone who can reach the port with an authorized
key — never leave it open on a shared Wi-Fi, and prefer a VPN (e.g. Tailscale) for remote help.

## Platform notes

- **Fire TV (Fire OS):** the Amazon launcher is protected and stays; many telemetry packages are
  protected too. Ads in the hero banner come from the launcher feed and cannot be removed by package.
  Keep the Appstore, settings, IME, remote/Bluetooth services and OTA. Casting and Live TV are
  owner's choice (some IPTV apps need casting).
- **Android TV / Google TV:** keep the TV input services of the SoC/board vendor (MediaTek, Vestel,
  etc.), `partnercustomizer`, the setup wizard if it owns Wi-Fi, and any "demo" app that receives
  the remote's Input key. Disabling the Assistant also kills the mic button.
  A device without a Google account gets no Play updates: offer Aurora Store or F-Droid instead.
- **Phones (Xiaomi/HyperOS, Samsung, …):** conservative by default. Vendor app stores are often
  updaters of system components — check the installer map. Prefer leaving dialer, messages,
  camera, security center and updater alone. HyperOS 3 only allows removing system apps for user 0
  (see ground rule 1); `check` reports packages that are already removed.

## What not to do

- No "remove everything on the big list" runs. Lists are starting points, not verdicts.
- No `pm clear`, no `pm revoke`/`appops` on system UIDs, no root, no flashing.
- Don't delete the snapshot folder or the ADB key used (`~/.android/adbkey`) — the device trusts it.
