#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="Masked Email"
BUILD_DIR="build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
BINARY="$MACOS_DIR/MaskedEmail"

mkdir -p "$MACOS_DIR" "$CONTENTS/Resources"

ARCH="$(uname -m)"

swiftc \
    -swift-version 6 \
    -O \
    -target "$ARCH-apple-macos14.0" \
    -framework AppKit \
    -framework Security \
    -framework ServiceManagement \
    -o "$BINARY" \
    main.swift Fastmail.swift

cp assets/AppIcon.icns assets/venetian-mask.svg assets/LUCIDE-LICENSE "$CONTENTS/Resources/"

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>MaskedEmail</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.masked-email-menu</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Masked Email</string>
    <key>CFBundleDisplayName</key>
    <string>Masked Email</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
</dict>
</plist>
PLIST

IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Apple Development/ { print $2; exit }')"

if [ -n "$IDENTITY" ]; then
    echo "Signing with: $IDENTITY"
    codesign --force --sign "$IDENTITY" "$APP_DIR"
else
    echo "No Apple Development identity found; signing ad-hoc."
    codesign --force --sign - "$APP_DIR"
fi

echo "Built: $(pwd)/$APP_DIR"

if [ "${1:-}" = "install" ]; then
    DEST="$HOME/Applications"
    mkdir -p "$DEST"
    # Otherwise `open` just reactivates the old running copy.
    pkill -x MaskedEmail || true
    rm -rf "$DEST/$APP_NAME.app"
    cp -R "$APP_DIR" "$DEST/"
    echo "Installed: $DEST/$APP_NAME.app"
    open "$DEST/$APP_NAME.app"
fi
