#!/bin/bash
# Notarizes and staples Furl. scripts/make_dmg.sh calls this; you can also run it by hand.
#
#   ./scripts/notarize.sh app [path/to/Furl.app]   notarize the app (zipped) and staple it
#   ./scripts/notarize.sh dmg [path/to/Furl.dmg]   sign the DMG, notarize it, staple it, check it
#
# The app must be signed with a Developer ID Application certificate (scripts/build_app.sh does it when
# one is in the keychain). Each submission usually takes a few minutes.
#
#   FURL_NOTARY_PROFILE  notarytool keychain profile (default: notary-profile)
#   FURL_SIGN_IDENTITY   identity for signing the DMG (default: the one that signed the app inside it)
#
# One-time setup (the release machine only). The password never goes into this repo or a script:
#   1. Make the Developer ID Application certificate (see the header of scripts/build_app.sh).
#   2. At account.apple.com › Sign-In and Security › App-Specific Passwords, make one (any name, e.g. "Furl notarization").
#   3. Store it in the keychain. notarytool asks for the password itself:
#        xcrun notarytool store-credentials notary-profile --apple-id <your Apple ID> --team-id <TEAMID>
#      Your team ID is the 10 characters in brackets in `security find-identity -v -p codesigning`.
#   4. Check: xcrun notarytool history --keychain-profile notary-profile
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROFILE="${FURL_NOTARY_PROFILE:-notary-profile}"
MODE="${1:-}"

die() { echo "Error: $*" >&2; exit 1; }

# Prints the Developer ID Application authority that signed $1, or nothing.
developer_id_of() {
  codesign -dvv "$1" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p' | head -n 1
}

# Submits $1 and waits. On failure, prints Apple's log so the reason is visible.
submit() {
  local file="$1" out id
  echo "Submitting $(basename "$file") for notarization (profile $PROFILE)..."
  if out="$(xcrun notarytool submit "$file" --keychain-profile "$PROFILE" --wait 2>&1)"; then :; fi
  echo "$out"
  if ! grep -q "status: Accepted" <<<"$out"; then
    id="$(awk '/^ *id: / { print $2; exit }' <<<"$out")"
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$PROFILE" >&2 || true
    die "notarization of $(basename "$file") wasn't accepted."
  fi
}

check_profile() {
  xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
    || die "no notarytool credentials named \"$PROFILE\". Run the one-time setup in the header of $0."
}

case "$MODE" in
  app)
    APP="${2:-$ROOT/build/Furl.app}"
    [[ -d "$APP" ]] || die "$APP not found. Run scripts/build_app.sh first."
    [[ -n "$(developer_id_of "$APP")" ]] || die "$APP isn't signed with a Developer ID Application certificate."
    codesign --verify --strict --deep "$APP"
    check_profile
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT
    # notarytool takes a zip, DMG or pkg, not a bare .app.
    ditto -c -k --keepParent "$APP" "$WORK/Furl.zip"
    submit "$WORK/Furl.zip"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
    spctl -a -vvv -t exec "$APP"
    echo "Notarized and stapled: $APP"
    ;;
  dmg)
    DMG="${2:-$ROOT/build/Furl.dmg}"
    [[ -f "$DMG" ]] || die "$DMG not found. Run scripts/make_dmg.sh first."
    MOUNT="$(mktemp -d)"
    hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" "$DMG"
    trap 'hdiutil detach "$MOUNT" -quiet 2>/dev/null || true; rmdir "$MOUNT" 2>/dev/null || true' EXIT
    INNER="$MOUNT/Furl.app"
    [[ -d "$INNER" ]] || die "$DMG doesn't contain Furl.app."
    codesign --verify --strict --deep "$INNER"
    AUTHORITY="$(developer_id_of "$INNER")"
    [[ -n "$AUTHORITY" ]] || die "the Furl.app in $DMG isn't signed with a Developer ID Application certificate."
    hdiutil detach "$MOUNT" -quiet
    check_profile
    codesign --force --sign "${FURL_SIGN_IDENTITY:-$AUTHORITY}" --timestamp "$DMG"
    codesign --verify --strict "$DMG"
    submit "$DMG"
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
    # A DMG is assessed as a document to open; this check must pass.
    spctl -a -vvv -t open --context context:primary-signature "$DMG"
    # -t install is meant for installer packages; shown for reference, but it doesn't fail the run.
    spctl -a -vvv -t install "$DMG" || echo "Note: spctl -t install didn't accept the DMG (expected for some macOS versions)." >&2
    echo "Notarized and stapled: $DMG"
    ;;
  *)
    echo "Usage: $0 app [Furl.app] | dmg [Furl.dmg]" >&2
    exit 2
    ;;
esac
