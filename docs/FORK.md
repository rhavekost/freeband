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

## `device-pull.sh` still points at the old app

`ios/tools/device-pull.sh` copies from `dev.cobanov.freeband`, so it pulls the **old** app's database and only
works with a development-signed copy of it (not TestFlight or App Store), phone unlocked. To pull the fork's
database, change `--domain-identifier` to `com.kostlabs.freeband`. `ios/tools/device-install.sh` and
`ios/tools/testflight.sh` also still name the old bundle ID and the old signing keychain; the fork's signing
values are `DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER` in `ios/project.yml`. Update the scripts before
using them for the fork.
