# Installing this fork next to the upstream app

This fork builds as `com.kostlabs.freeband`. Upstream's app is `dev.cobanov.freeband`. They are two different
apps to iOS, and the fork does not replace or update the old one.

## What to expect

- The fork starts with an empty store and **no band key**. Nothing carries over from the old app: add the band
  again (Mi Fitness's folder is still the key source).
- **Two apps on one band fight over its files.** A file one app acknowledges is gone from the band for the other
  (`docs/ACTIVITY.md` section 2.6). The band's history then has holes in whichever app syncs second.
- **Both apps may export to Apple Health**, and the same night or workout would be written twice, once per
  app.

## Before the first install of the fork

In the **old** app:

1. Settings > Apple Health: turn export off.
2. Band > options: turn off "Clear the band after sync".
3. Optional, to keep its data for comparison: pull its database with `ios/tools/device-pull.sh` (see below).
4. Delete the old app.

Then install the fork. Do not run both apps against the same band while testing.

## Installing and pulling with the scripts

- `cd ios && sh tools/device-install.sh <device name>` builds and installs the fork. It signs with
  `DEVELOPMENT_TEAM` from `ios/project.yml` through the Apple ID signed in to Xcode (Xcode > Settings >
  Accounts), and opens the app by the bundle ID of what it built. The phone has to be paired with the Mac
  (cable once, Trust, Developer Mode on).
- `sh ios/tools/device-pull.sh <folder> <device name>` pulls the fork's database (the bundle ID in
  `ios/project.yml`). `BUNDLE_ID=dev.cobanov.freeband` before it pulls the old app's instead. Either way it needs a
  development-signed copy (not TestFlight or App Store) and an unlocked phone.
- `ios/tools/testflight.sh` still names upstream's team, bundle ID and signing keychain. Update it before using
  it for the fork.
