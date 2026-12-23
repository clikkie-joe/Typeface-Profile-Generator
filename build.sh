#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/Build"
APP="$ROOT/Typeface Profile Generator.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

rm -rf "$APP"
mkdir -p "$MACOS" "$RESOURCES" "$BUILD"

SOURCES=(
  "$ROOT/Sources/App.swift"
  "$ROOT/Sources/ContentView.swift"
  "$ROOT/Sources/FontInspector.swift"
  "$ROOT/Sources/ProfileBuilder.swift"
)

echo "Compiling arm64..."
swiftc -O -parse-as-library -target arm64-apple-macos13.0 "${SOURCES[@]}" -o "$BUILD/app_arm64"

echo "Compiling x86_64..."
swiftc -O -parse-as-library -target x86_64-apple-macos13.0 "${SOURCES[@]}" -o "$BUILD/app_x86_64"

echo "Creating Universal binary..."
lipo -create "$BUILD/app_arm64" "$BUILD/app_x86_64" -output "$MACOS/TypefaceProfileGenerator"

cp "$ROOT/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES/AppIcon.icns"
cp "$ROOT/Resources/RedHatText-VariableFont_wght.ttf" "$RESOURCES/RedHatText-VariableFont_wght.ttf"
cp "$ROOT/Resources/Inter-VariableFont_opsz,wght.ttf" "$RESOURCES/Inter-VariableFont_opsz,wght.ttf"

echo "Ad-hoc signing..."
codesign --force --deep --sign - "$APP"

echo "Built: $APP"
file "$MACOS/TypefaceProfileGenerator"
du -sh "$APP"
