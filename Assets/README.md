## Asset roles

- `Appicon.heic` is the source image for the app icon. The packaging script converts it to PNGs at the required sizes and generates the bundled `AppIcon.icns`.
- `AppIcon.pxd` is a source/reference design artifact and is not used by the app at runtime or by packaging.
- `References/` contains non-runtime reference images that are kept for design context only.

If new runtime assets are added later, keep them clearly separated from reference/source design files.
