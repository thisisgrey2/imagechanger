## Asset roles

- `AppIcon.png` is the only asset consumed by the packaging script. It is the single source PNG used to generate the app icon set and final `.icns`.
- `AppIcon.pxd` is a source/reference design artifact and is not used by the app at runtime or by packaging.
- `References/` contains non-runtime reference images that are kept for design context only.

If new runtime assets are added later, keep them clearly separated from reference/source design files.
