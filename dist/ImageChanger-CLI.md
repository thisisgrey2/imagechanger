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
