# android-debloat — a Claude skill

[![tests](https://github.com/DanielStepp/android-debloat-skill/actions/workflows/tests.yml/badge.svg)](https://github.com/DanielStepp/android-debloat-skill/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

**Debloat Android phones, Android TV / Google TV and Fire TV over ADB without breaking them.**

Debloat lists tell you *what* can go. This skill teaches Claude *how* to do it on a device that
belongs to someone else (your parents' TV, a relative's phone), so it still works afterwards and
everything can be undone:

1. **Snapshot** the device: model, build, all package lists, installer map, Home/keyboard/accessibility roles.
2. **Ask and measure** what the owner really uses (`dumpsys usagestats`) before proposing anything.
3. **Dependency checks** for every candidate, the ones that bite in practice:
   - the package is the **installer/updater of other system apps** (removing it silently stops their updates)
   - it holds the **Home role** (black screen after boot)
   - it **created the saved Wi-Fi network** (TV setup wizards do this)
   - it provides a **TV input** or receives the remote's **Input button** (a "demo" app on some TVs does)
   - it runs under the **shared system UID** (app-op changes would hit the whole system)
   - device admin, accessibility service, keyboard
4. **Disable, don't uninstall**, in small batches, **reboot**, test the owner's must-haves.
5. Write a **plain-language undo guide** in the owner's language.
6. **Close ADB** again.

Built from real debloats of an Android TV, a Fire TV Stick and a HyperOS phone, including the
mistakes (see `skills/android-debloat/references/dangerous-packages.md`).

## Install

Claude Code:

```
/plugin marketplace add DanielStepp/android-debloat-skill
/plugin install android-debloat@android-debloat-skill
```

Or copy `skills/android-debloat/` to `~/.claude/skills/android-debloat/`.

Needs `adb` (Android platform-tools) and bash on the computer.

Then just ask, e.g. *"Debloat the Fire TV stick at 192.168.1.50, keep YouTube and casting"* or
*"My mum's Xiaomi is full of junk apps, clean it up carefully"*.

## The helper script

`skills/android-debloat/scripts/debloat.sh` works without Claude too:

```bash
debloat.sh snapshot                 # device info + package lists into a new folder
debloat.sh check com.vendor.app ... # dependency warnings per package
debloat.sh apply batch1.txt         # pm disable-user --user 0, writes batch1.txt.undo.log
debloat.sh apply --fallback-uninstall batch1.txt  # ROMs that refuse disabling (HyperOS 3)
adb reboot
debloat.sh verify batch1.txt        # still disabled after reboot / firmware update?
debloat.sh ensure com.whatsapp ...  # must-haves still installed and enabled?
debloat.sh restore batch1.txt       # undo: re-install for user 0, default state
```

Lists: one package per line, `#` comments. Package names are validated before anything is sent
to the device. Use `ANDROID_SERIAL=<serial or ip:port>` if several devices are connected.

## Tests

`tests/run.sh` runs the script against a fake `adb` (`tests/fake-adb/adb`) that plays a phone with
launcher, keyboard, accessibility service, device admin and owner, Wi-Fi setup app, TV input, shared
UID, a protected package and HyperOS's refusal to disable system apps. No device needed; CI runs it
with shellcheck on every push. The script was also tested on a real HyperOS 3 / Android 16 phone.

## Safety

- By default nothing is uninstalled: `disable-user` is reversible. Only with `--fallback-uninstall`
  (for ROMs such as HyperOS 3 that refuse to disable system apps) are packages removed for user 0,
  with their data kept; `restore` re-installs them and resets them to their default state.
- No root, no `/system` changes, no `pm clear`, no permission or app-op changes.
- Network ADB is a passwordless shell for anyone who can reach port 5555 with an authorized key:
  the skill turns it off at the end.
- You are responsible for the devices you change. Get the owner's OK.

## Credits

Package knowledge builds on the community lists of
[Universal Android Debloater NG](https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation)
and [CleanYourTV](https://github.com/Gathin23/cleanyourtv). This repo contains no copies of their lists.

## License

MIT
