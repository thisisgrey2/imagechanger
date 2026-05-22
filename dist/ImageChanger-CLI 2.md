# Image Changer CLI

`Image Changer` installs its terminal command automatically when the app is launched.

- Command name: `imagechanger`
- Wrapper path: `/usr/local/bin/imagechanger`
- Behavior: the wrapper forwards all arguments to the CLI bundled inside the current `.app`

## How it works

1. Launch `Image Changer` once.
2. The app saves its current bundle path in persistent settings.
3. The app creates or refreshes `/usr/local/bin/imagechanger`.
4. If the app is moved and launched again, the saved path and wrapper are updated automatically.
5. If the wrapper is run after the app has been deleted or moved away, the wrapper deletes itself and prints a friendly recovery message.

## Usage

```bash
imagechanger [options] <file-or-folder> ...
```

## Options

- `-f, --format <heic|png|jpg>`
  - Output format
  - Default: `heic`
- `-q, --quality <value>`
  - Quality for `jpg` and `heic`
  - Accepts `40-100` or `0.40-1.00`
  - Default: `85`
- `-h, --help`
  - Show help

## Behavior

- Folders are scanned recursively.
- Supported images are converted in place.
- Originals go to Trash only after a successful conversion.
- `png` ignores quality.

## Examples

```bash
imagechanger --format heic ~/Pictures/inbox
imagechanger -f jpg -q 72 ./cover.png ./poster.webp
imagechanger --help
```
