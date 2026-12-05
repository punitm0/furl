#!/usr/bin/env bash
# Builds build/Furl.app (release, universal) and signs it.
#
# Signing:
#   - With a "Developer ID Application" certificate in the keychain, the app is signed with it, with the
#     hardened runtime, a secure timestamp and Resources/Furl.entitlements. That build can be notarized
#     (scripts/make_dmg.sh does it; see scripts/notarize.sh).
#   - Without one, it falls back to ad-hoc signing, so anyone can still build and run Furl.
#
#   FURL_SIGN_IDENTITY   a codesigning identity (name or SHA-1) to use instead of auto-detecting one;
#                        "-" forces ad-hoc signing.
#
# One-time setup for Developer ID signing (the release machine only):
#   1. Xcode › Settings › Accounts › your team › Manage Certificates… › + › Developer ID Application.
#      (Or create it at developer.apple.com and double-click the downloaded .cer.)
#   2. Check: security find-identity -v -p codesigning   lists "Developer ID Application: … (TEAMID)".
#   3. For notarization, see the header of scripts/notarize.sh.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Furl"
BUNDLE_DIR="$ROOT_DIR/build/$APP_NAME.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "Building $APP_NAME (release, Apple silicon + Intel)..."
cd "$ROOT_DIR"
ARCH_FLAGS=(--arch arm64 --arch x86_64)
swift build --disable-sandbox -c release "${ARCH_FLAGS[@]}" --product "$APP_NAME"

BIN_PATH="$(swift build --disable-sandbox -c release "${ARCH_FLAGS[@]}" --show-bin-path)/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

# Shortcuts actions (Sources/Furl/Intents). The Shortcuts app only lists them when the bundle has
# Resources/Metadata.appintents, which Xcode normally makes and SwiftPM doesn't. The Swift build
# already writes the constant-value files the extractor needs (*.swiftconstvalues), so run Apple's
# extractor on them here. Metadata is the same for both architectures; arm64's is used.
OBJ_DIR="$(dirname "$(dirname "$(dirname "$BIN_PATH")")")/Intermediates.noindex/$APP_NAME.build/Release/$APP_NAME-p.build/Objects-normal/arm64"
CONST_VALUES=("$OBJ_DIR"/*.swiftconstvalues)
if [[ ! -e "${CONST_VALUES[0]}" ]]; then
  echo "Error: no .swiftconstvalues in $OBJ_DIR; Shortcuts actions would be missing." >&2
  exit 1
fi
if ! xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
  echo "Error: appintentsmetadataprocessor not found. Install Xcode and run xcode-select -s." >&2
  exit 1
fi
INTENTS_TMP="$(mktemp -d)"
trap 'rm -rf "$INTENTS_TMP"' EXIT
if [[ -f "$OBJ_DIR/$APP_NAME.SwiftFileList" ]]; then
  cp "$OBJ_DIR/$APP_NAME.SwiftFileList" "$INTENTS_TMP/sources.list"
else
  find "$ROOT_DIR/Sources/$APP_NAME" -name '*.swift' > "$INTENTS_TMP/sources.list"
fi
printf '%s\n' "${CONST_VALUES[@]}" > "$INTENTS_TMP/constvalues.list"
SWIFTC_PATH="$(xcrun --find swiftc)"
xcrun appintentsmetadataprocessor \
  --output "$RESOURCES_DIR" \
  --toolchain-dir "${SWIFTC_PATH%/usr/bin/swiftc}" \
  --module-name "$APP_NAME" \
  --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
  --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" \
  --platform-family macOS \
  --deployment-target 14.0 \
  --target-triple arm64-apple-macos14.0 \
  --source-file-list "$INTENTS_TMP/sources.list" \
  --swift-const-vals-list "$INTENTS_TMP/constvalues.list" \
  --quiet-warnings 2>&1 | grep -v -e "Starting appintentsmetadataprocessor" -e "Writing Metadata.appintents" -e "Metadata root:" || true
if [[ ! -f "$RESOURCES_DIR/Metadata.appintents/extract.actionsdata" ]]; then
  echo "Error: Metadata.appintents was not generated; Shortcuts actions would be missing." >&2
  exit 1
fi

ICON_PATH="$ROOT_DIR/Resources/AppIcon.icns"
if [[ ! -f "$ICON_PATH" ]]; then
  echo "Generating app icon..."
  swift "$ROOT_DIR/scripts/make_icon.swift" "$ICON_PATH"
fi
cp "$ICON_PATH" "$RESOURCES_DIR/AppIcon.icns"
# MIT: the licence travels with the binary.
cp "$ROOT_DIR/LICENSE" "$RESOURCES_DIR/LICENSE"

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Furl</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>app.getfurl.furl</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Furl</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.5.0</string>
    <key>CFBundleVersion</key>
    <string>6</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright (c) 2026 Punit Makwana. MIT License.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Furl asks Finder to empty the Trash when it can’t read the Trash folder itself.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

printf "APPL????" > "$CONTENTS_DIR/PkgInfo"

# Pick the signing identity: FURL_SIGN_IDENTITY, else the first Developer ID Application certificate.
SIGN_IDENTITY="${FURL_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/"Developer ID Application: / { print $2; exit }')"
fi

# Nested code is signed before the code that contains it (never --deep). Today the bundle has only the
# main executable; this picks up frameworks, helpers or plug-ins if any are added later.
sign_nested() {
  local dir
  for dir in Frameworks Helpers PlugIns Library/LoginItems XPCServices; do
    [[ -d "$CONTENTS_DIR/$dir" ]] || continue
    find "$CONTENTS_DIR/$dir" -depth \( -name '*.dylib' -o -name '*.framework' -o -name '*.app' \
      -o -name '*.xpc' -o -name '*.appex' -o \( -type f -perm -u+x \) \) -print0 \
      | while IFS= read -r -d '' item; do "$@" "$item"; done
  done
}

if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
  echo "Signing with: $SIGN_IDENTITY"
  ENTITLEMENTS="$ROOT_DIR/Resources/Furl.entitlements"
  sign_nested codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp
  codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS" --identifier app.getfurl.furl "$BUNDLE_DIR"
  codesign --verify --strict --deep "$BUNDLE_DIR"
  # Read it into a variable first: with pipefail, `grep -q` quitting early fails the pipe through SIGPIPE.
  SIGN_INFO="$(codesign -dvv "$BUNDLE_DIR" 2>&1)"
  if [[ "$SIGN_INFO" != *$'\nAuthority=Developer ID Application'* ]]; then
    echo "Warning: $SIGN_IDENTITY isn't a Developer ID Application certificate, so this build can't be notarized." >&2
  fi
else
  # Ad-hoc: seal the bundle so Info.plist and resources are covered. An unsealed bundle downloaded
  # from the web is reported as "damaged" with no way to open it; a sealed ad-hoc one gets the normal
  # "Open Anyway" path instead. It can't be notarized.
  echo "No Developer ID Application certificate found; signing ad-hoc (can't be notarized)."
  sign_nested codesign --force --sign -
  codesign --force --sign - --identifier app.getfurl.furl "$BUNDLE_DIR"
  codesign --verify --strict "$BUNDLE_DIR"
fi

echo "Packaged: $BUNDLE_DIR"
