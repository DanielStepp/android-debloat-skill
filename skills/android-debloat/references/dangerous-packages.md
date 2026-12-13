# Packages that look like bloat but break things

Real cases. The pattern matters more than the exact name: run `scripts/debloat.sh check` on
every candidate, because vendors rename packages between firmware versions.

## Installers and updaters of other apps
- **Xiaomi / HyperOS `com.xiaomi.discover`** ("System apps updater"): looks like a promo app, but is
  the installer of ~25 system apps, including the system updater (`com.android.updater`), the
  security center and push services. Disabling it stops their updates. Keep it when those are in its
  installer list; if `check` shows only ordinary apps (weather, notes), it is the owner's call.
  Not to be confused with GetApps, the Xiaomi app store: `com.xiaomi.mipicks`.
- Vendor app stores in general (Samsung Galaxy Store, Xiaomi GetApps, Amazon Appstore
  `com.amazon.venezia` on Fire TV): check `pm list packages -i -u | grep installer=<pkg>` first.

## Home / launcher
- `com.google.android.tvlauncher`, `com.google.android.apps.tv.launcherx` (Google TV),
  `com.amazon.tv.launcher` (Fire TV, protected anyway). Only disable the stock launcher after a
  replacement is installed **and** selected as Home, and keep the recommendations provider until then.

## Wi-Fi owner
- **`com.google.android.tungsten.setupwraith`** (Android TV setup wizard) can be the creator of the
  saved Wi-Fi network. `dumpsys wifi | grep -i creatorName` shows it. Keep it if it shows up there.

## TV inputs and remote buttons
- Board vendor TV services (`com.mediatek.*`, `com.vestel.*`, `com.realtek.*`, `com.droidlogic.*`,
  `partnercustomizer`): tuner, HDMI inputs, picture settings. Keep.
- A **"demo"** package on Vestel boards (`fusion.android.tv.demo`) declares the receiver for the
  remote's Input button. Looks like store-demo junk; disabling kills the Input key.
- `com.google.android.katniss` is the Assistant / voice search: disabling it is fine if wanted, but the
  remote's mic button stops working. Say so.
- Fire TV: `com.amazon.tv.livetv` opens inputs and channel rows; on a stick without inputs it is
  safe, on a Fire TV Edition television it is not.

## Shared system UID (`android.uid.system`, UID 1000)
- Some harmless-looking apps (e.g. Xiaomi App Vault, `com.mi.android.globalminusscreen` or
  `com.mi.globalminusscreen` depending on the ROM, the screen
  recorder) run as UID 1000. Their "dangerous" permissions mean nothing, and
  `appops set --uid` on them changes the app-ops of the whole system (telephony, location,
  system UI). Never touch permissions or app-ops of UID-1000 apps. Disabling is a separate question.

## Protected packages
- Fire OS: `com.amazon.minerva.client.api`, `com.amazon.device.logmanager`,
  `com.amazon.device.crashmanager`, `com.amazon.diode`, `com.fireos.usagestats.proxy`,
  `com.amazon.device.metrics` and others refuse to be disabled. Leave them.
- HyperOS: some packages (e.g. `com.xiaomi.midrop`) fail with `Failure -1000`. Leave them.

## Things that are not packages
- Fire TV hero-banner ads and promo rows come from the launcher's own content feed.
- Privacy toggles (ad ID, data collection, featured-content autoplay) are set by hand in Settings.
- Some HyperOS settings (turning off USB debugging) need `WRITE_SECURE_SETTINGS`: do it on the phone.
