#!/bin/sh
# Builds Freeband (Release, development signing) and installs it straight onto a paired iPhone,
# over the copy that is there: the app's data and the band's key stay.
#
#   sh tools/device-install.sh <device name>     (from ios/)
#
# The device name is as `xcrun devicectl list devices` shows it; without one, the script lists
# the iPhones and stops. The build number is the commit count, as in tools/testflight.sh.
#
# Signing: the team and bundle ID are the ones in project.yml (DEVELOPMENT_TEAM,
# PRODUCT_BUNDLE_IDENTIFIER), signed automatically with the Apple ID that is signed in to Xcode
# (Xcode > Settings > Accounts). Optional, to sign without that account: ASC_KEY_ID,
# ASC_ISSUER_ID and ASC_KEY_PATH name an App Store Connect API key (AuthKey_<id>.p8), and
# SIGNING_KEYCHAIN names a keychain other than the login one.
#
# A copy from TestFlight is replaced by this one; if TestFlight then offers an "update", it is
# the older build.
set -e
IOS=$(cd "$(dirname "$0")/.." && pwd)
TEAM=$(sed -n 's/^ *DEVELOPMENT_TEAM: *//p' "$IOS/project.yml" | head -n 1)
[ -n "$TEAM" ] || { echo "no DEVELOPMENT_TEAM in project.yml" >&2; exit 1; }
BUILD=${BUILD_DIR:-/tmp/freeband-device}

DEVICE=$(sh "$(dirname "$0")/device-find.sh" "$1")

AUTH=""
if [ -n "$ASC_KEY_ID" ]; then
  P8=${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8}
  [ -f "$P8" ] || { echo "ASC_KEY_ID is set but $P8 does not exist" >&2; exit 1; }
  [ -n "$ASC_ISSUER_ID" ] || { echo "ASC_KEY_ID is set but ASC_ISSUER_ID is not" >&2; exit 1; }
  AUTH="-authenticationKeyPath $P8 -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID"
fi
KEYCHAIN_FLAG=""
[ -z "$SIGNING_KEYCHAIN" ] || KEYCHAIN_FLAG="--keychain $SIGNING_KEYCHAIN"

cd "$IOS"
xcodegen generate --quiet
# shellcheck disable=SC2086  # AUTH is a list of arguments
xcodebuild -quiet -project Freeband.xcodeproj -scheme Freeband -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$BUILD" \
  -allowProvisioningUpdates $AUTH \
  CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$TEAM" \
  CURRENT_PROJECT_VERSION="$(git -C "$IOS" rev-list --count HEAD)" \
  OTHER_CODE_SIGN_FLAGS="$KEYCHAIN_FLAG" build
# The build rewrites the string catalogs (AGENTS.md, "Committing").
git -C "$IOS" checkout -- Freeband/Resources/Localizable.xcstrings Freeband/Resources/AppShortcuts.xcstrings 2>/dev/null || true
APP="$BUILD/Build/Products/Release-iphoneos/Freeband.app"
BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")
xcrun devicectl device install app --device "$DEVICE" "$APP" >/dev/null
# An installed app does not run until it is opened, and until then nothing holds the band or
# syncs in the background (2026-11-15: 22 hours without a sync after an install).
xcrun devicectl device process launch --device "$DEVICE" "$BUNDLE" >/dev/null 2>&1 \
  || echo "installed, but couldn't open it (phone locked?): open Freeband on the phone once" >&2
xcrun devicectl device info apps --device "$DEVICE" --bundle-id "$BUNDLE" 2>/dev/null | grep Freeband
