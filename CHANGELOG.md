# Changelog

## 0.3.4

- Fixed a workflow editor error that blocked moving, connecting and deleting blocks, including the default Toast.
- Choose Check for Updates from the Zwei menu bar icon.

## 0.3.3 · Operation Health

- Search keeps the best match for each result in one pass. The window switcher skips repeated app name checks.
- Split workflow blocks and the macOS interface into smaller modules. Added formatting checks for Rust, Swift and Lua.

## 0.3.2

- Review optional permissions on first launch or anytime from the launcher, menu bar or Settings.
- The installer prefers signed releases when available. This release builds from source, so macOS may ask for access again.
- Find the Lua API reference in Help and use the simplified download page at [zwei.cesa.casa](https://zwei.cesa.casa).

## 0.3.1

- Capture a region, window or full screen with macOS or `pst`. Save a PNG, copy it to the clipboard or open it directly in `im` through `pst`.
- File operations reject ambiguous paths. `zwei.fs.rm` only removes files, links and empty folders. Use `zwei.fs.trash` for nonempty folders.
