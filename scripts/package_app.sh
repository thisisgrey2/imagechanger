#!/bin/zsh

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ImageChanger"
EXECUTABLE_NAME="ImageRenamerApp"
BUILD_CONFIGURATION="${BUILD_CONFIGURATION:-release}"
SKIP_BUILD="${SKIP_BUILD:-0}"
DIST_DIR="$ROOT_DIR/dist"
ZIP_PATH="$DIST_DIR/$APP_NAME.zip"
ICON_SOURCE_PNG="$ROOT_DIR/Assets/AppIcon.png"

if [[ "$SKIP_BUILD" != "1" ]]; then
  swift build -c "$BUILD_CONFIGURATION" --package-path "$ROOT_DIR"
fi

BIN_DIR="$(swift build -c "$BUILD_CONFIGURATION" --package-path "$ROOT_DIR" --show-bin-path)"
EXECUTABLE_PATH="$BIN_DIR/$EXECUTABLE_NAME"
ICONSET_BASE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ImageChanger.iconset.XXXXXX")"
ICONSET_DIR="$ICONSET_BASE_DIR/AppIcon.iconset"
STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ImageChanger.bundle.XXXXXX")"
APP_DIR="$STAGING_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
INFO_PLIST="$CONTENTS_DIR/Info.plist"
ICON_ICNS="$RESOURCES_DIR/AppIcon.icns"
trap 'rm -rf "$ICONSET_BASE_DIR" "$STAGING_DIR"' EXIT

mkdir -p "$DIST_DIR"
rm -f "$ZIP_PATH"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

if [[ ! -x "$EXECUTABLE_PATH" ]]; then
  echo "Missing release executable at $EXECUTABLE_PATH" >&2
  echo "Run 'swift build -c release' first." >&2
  exit 1
fi

if [[ ! -f "$ICON_SOURCE_PNG" ]]; then
  echo "Missing app icon source PNG at $ICON_SOURCE_PNG" >&2
  exit 1
fi

cp "$EXECUTABLE_PATH" "$MACOS_DIR/$EXECUTABLE_NAME"
mkdir -p "$ICONSET_DIR"

for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
done

for size in 16 32 128 256 512; do
  double_size=$((size * 2))
  sips -z "$double_size" "$double_size" "$ICON_SOURCE_PNG" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
done

cat > "$ICONSET_DIR/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "icon_16x16.png", "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "filename" : "icon_16x16@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "filename" : "icon_32x32.png", "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "filename" : "icon_32x32@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "filename" : "icon_128x128.png", "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "filename" : "icon_128x128@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "filename" : "icon_256x256.png", "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "filename" : "icon_256x256@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "filename" : "icon_512x512.png", "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "filename" : "icon_512x512@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON

iconutil -c icns "$ICONSET_DIR" -o "$ICON_ICNS"

cat > "$INFO_PLIST" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Image Changer</string>
  <key>CFBundleExecutable</key>
  <string>ImageRenamerApp</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.grey.imagechanger</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Image Changer</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

xattr -cr "$APP_DIR"
codesign --force --deep --sign - "$APP_DIR"
rm -rf "$DIST_DIR/$APP_NAME.app"
ditto "$APP_DIR" "$DIST_DIR/$APP_NAME.app"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

echo "Packaged app:"
echo "  $DIST_DIR/$APP_NAME.app"
echo "  $ZIP_PATH"
