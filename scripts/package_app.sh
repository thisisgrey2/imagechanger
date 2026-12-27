#!/bin/zsh

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ImageChanger"
EXECUTABLE_NAME="ImageRenamerApp"
BUILD_CONFIGURATION="${BUILD_CONFIGURATION:-release}"
SKIP_BUILD="${SKIP_BUILD:-0}"
BUNDLE_IDENTIFIER="${BUNDLE_IDENTIFIER:-com.grey.imagechanger}"
BUNDLE_SHORT_VERSION="${BUNDLE_SHORT_VERSION:-1.1.0}"
BUNDLE_VERSION="${BUNDLE_VERSION:-3}"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE_PATH="$DIST_DIR/$APP_NAME.app"
CLI_DOC_PATH="$DIST_DIR/${APP_NAME}-CLI.md"
ICON_SOURCE="$ROOT_DIR/Assets/Appicon.heic"
WEBP_ENCODER_DIR="$ROOT_DIR/Vendor/WebPEncoder"
REQUIRED_TOOLS=(swift sips iconutil xattr codesign ditto mktemp)

require_tool() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing required tool: $1" >&2
    exit 1
  fi
}

for tool in "${REQUIRED_TOOLS[@]}"; do
  require_tool "$tool"
done

if [[ ! -x /usr/libexec/PlistBuddy ]]; then
  echo "Missing required tool: /usr/libexec/PlistBuddy" >&2
  exit 1
fi

if [[ ! -f "$ICON_SOURCE" ]]; then
  echo "Missing app icon source at $ICON_SOURCE" >&2
  exit 1
fi

ICON_WIDTH="$(sips -g pixelWidth "$ICON_SOURCE" | awk '/pixelWidth:/ {print $2}')"
ICON_HEIGHT="$(sips -g pixelHeight "$ICON_SOURCE" | awk '/pixelHeight:/ {print $2}')"

if [[ -z "$ICON_WIDTH" || -z "$ICON_HEIGHT" ]]; then
  echo "Could not determine icon dimensions for $ICON_SOURCE" >&2
  exit 1
fi

if [[ "$ICON_WIDTH" != "$ICON_HEIGHT" ]]; then
  echo "App icon must be square. Found ${ICON_WIDTH}x${ICON_HEIGHT}." >&2
  exit 1
fi

if (( ICON_WIDTH < 1024 )); then
  echo "App icon must be at least 1024x1024. Found ${ICON_WIDTH}x${ICON_HEIGHT}." >&2
  exit 1
fi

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
TOOLS_DIR="$RESOURCES_DIR/Tools"
FRAMEWORKS_DIR="$RESOURCES_DIR/Frameworks"
INFO_PLIST="$CONTENTS_DIR/Info.plist"
ICON_ICNS="$RESOURCES_DIR/AppIcon.icns"
trap 'rm -rf "$ICONSET_BASE_DIR" "$STAGING_DIR"' EXIT

mkdir -p "$DIST_DIR"
rm -f "$CLI_DOC_PATH" "$DIST_DIR/.DS_Store"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$TOOLS_DIR" "$FRAMEWORKS_DIR"

if [[ ! -x "$EXECUTABLE_PATH" ]]; then
  echo "Missing release executable at $EXECUTABLE_PATH" >&2
  echo "Run 'swift build -c release' first." >&2
  exit 1
fi

cp "$EXECUTABLE_PATH" "$MACOS_DIR/$EXECUTABLE_NAME"
chmod 755 "$MACOS_DIR/$EXECUTABLE_NAME"

if [[ ! -x "$WEBP_ENCODER_DIR/bin/cwebp" ]]; then
  echo "Missing bundled WEBP encoder at $WEBP_ENCODER_DIR/bin/cwebp" >&2
  exit 1
fi

cp "$WEBP_ENCODER_DIR/bin/cwebp" "$TOOLS_DIR/cwebp"
chmod 755 "$TOOLS_DIR/cwebp"

webp_encoder_libraries=("$WEBP_ENCODER_DIR"/lib/*.dylib(N))
if (( ${#webp_encoder_libraries[@]} == 0 )); then
  echo "Missing bundled WEBP encoder libraries in $WEBP_ENCODER_DIR/lib" >&2
  exit 1
fi

cp "${webp_encoder_libraries[@]}" "$FRAMEWORKS_DIR/"
chmod 755 "$FRAMEWORKS_DIR"/*.dylib

mkdir -p "$ICONSET_DIR"

for size in 16 32 128 256 512; do
  sips -s format png -z "$size" "$size" "$ICON_SOURCE" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
done

for size in 16 32 128 256 512; do
  double_size=$((size * 2))
  sips -s format png -z "$double_size" "$double_size" "$ICON_SOURCE" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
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
  <string>${BUNDLE_IDENTIFIER}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Image Changer</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${BUNDLE_SHORT_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUNDLE_VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>27.0</string>
</dict>
</plist>
PLIST

# Keep the XML heredoc quoted, then write the configured values as plist data.
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_IDENTIFIER" "$INFO_PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $BUNDLE_SHORT_VERSION" "$INFO_PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUNDLE_VERSION" "$INFO_PLIST"

codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

# The app bundle is the only distribution artifact.
rm -rf "$APP_BUNDLE_PATH"
ditto --noextattr --noqtn "$APP_DIR" "$APP_BUNDLE_PATH"
# File Provider may reapply Finder metadata after copying the strictly verified bundle.
xattr -d com.apple.FinderInfo "$APP_BUNDLE_PATH" 2>/dev/null || true
codesign --verify --deep --strict=symlinks "$APP_BUNDLE_PATH"

cat > "$CLI_DOC_PATH" <<'MARKDOWN'
# Image Changer CLI

`Image Changer` installs its terminal command automatically when the app is launched.

- Command name: `imagechanger`
- Wrapper path: `/usr/local/bin/imagechanger` when writable, otherwise `~/.local/bin/imagechanger`
- Behavior: the wrapper forwards all arguments to the CLI bundled inside the current `.app`

## How it works

1. Launch `Image Changer` once.
2. The app saves its current bundle path in persistent settings.
3. The app creates or refreshes the wrapper in `/usr/local/bin` when writable, otherwise `~/.local/bin`.
4. If the app is moved and launched again, the saved path and wrapper are updated automatically.
5. If the wrapper is run after the app has been deleted or moved away, the wrapper deletes itself and prints a friendly recovery message.

## Usage

```bash
imagechanger [options] <file-or-folder> ...
```

## Options

- `-f, --format <heic|webp|png|jpg>`
  - Output format
  - Default: `heic`
- `-q, --quality <value>`
  - Quality for `heic`, `webp`, and `jpg`
  - Accepts `40-100` or `0.40-1.00`
  - Default: `85`
- `-h, --help`
  - Show help
- `--keep-originals`
  - Save converted images alongside originals without requiring Trash access

## Install without opening the GUI

```bash
"/path/to/ImageChanger.app/Contents/MacOS/ImageRenamerApp" --install-cli
```

If the command is installed in `~/.local/bin`, that directory must be on your shell's `PATH`.
Setup failures are reported rather than silently ignored.

## Behavior

- The CLI opens input folders through macOS in a background app process, supplying the same folder access as a Finder drop. No app window is shown.
- For individual images, the containing folder is opened for access and only the specified images are processed.
- Relative input paths are resolved using the terminal's working directory before launch.
- Conversion output and the exit status return to the terminal. Failed conversions exit with status 1.
- Folders are scanned recursively.
- Supported images are converted in place.
- Originals go to Trash only after a successful conversion.
- `--keep-originals` preserves originals when converting protected or shared files.
- `png` ignores quality.
- `webp` output uses the encoder bundled inside the app.

## Examples

```bash
imagechanger --format heic ~/Pictures/inbox
imagechanger --format heic --keep-originals ~/Pictures/inbox
imagechanger --format webp -q 80 ~/Pictures/screenshots
imagechanger -f jpg -q 72 ./cover.png ./poster.webp
imagechanger --help
```
MARKDOWN


# Apply the transparent Finder icon after signing and final metadata cleanup.
/usr/bin/swift - "$APP_BUNDLE_PATH" <<'FINDER_ICON' || exit 1
import AppKit
let app = URL(fileURLWithPath: CommandLine.arguments[1])
let icon = app.appendingPathComponent("Contents/Resources/AppIcon.icns")
guard let image = NSImage(contentsOf: icon),
      NSWorkspace.shared.setIcon(image, forFile: app.path, options: []) else {
    fputs("Failed to apply Finder icon from \(icon.path)\n", stderr)
    exit(1)
}
FINDER_ICON

echo "Packaged app:"
echo "  $APP_BUNDLE_PATH"
echo "  $CLI_DOC_PATH"
