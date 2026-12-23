# macOS source preview

[Issue #26](https://github.com/nekoium/Myosotis/issues/26) · [Design](../DESIGN.md)

## Build and check without taking over the desktop

Use macOS 14 or later, a recent Xcode with the macOS SDK, and stable Rust for the host architecture. From the repository root:

```sh
bash macos/build.sh --test
```

This builds the shared Rust modules as a static library, links Swift and the native frameworks, generates an icon from the existing artwork, signs locally (ad hoc), verifies the bundle and checks the size limits. Outputs: `target/macos/Myosotis.app` and `target/macos/Myosotis-<architecture>.zip`. This is not Developer ID signing, notarization or a public distribution package. Use `bash macos/build.sh` to build without tests. The Windows Cargo target and its settings are unchanged.

`--test` runs the Rust tests and launches the packaged executable with `--offscreen-test`. That path runs before `NSApplication` startup and never registers a hotkey, captures a display, reads preferences, opens a window, uses the system pasteboard or changes login items. It draws a synthetic two-color display, exports in memory and tests collision handling in a temporary subfolder of `.tmp/`. Run it only from a writable project directory. To repeat just this check:

```sh
target/macos/Myosotis.app/Contents/MacOS/Myosotis --offscreen-test
```

### Split-host option

With a Rust toolchain that has the matching `aarch64-apple-darwin` standard library, run these commands in a POSIX shell on the Rust host (use `.exe` for the test binary on Windows):

```sh
mkdir -p target/macos
rustc --edition 2021 --test macos/core.rs -o target/macos/core-tests
target/macos/core-tests
MACOSX_DEPLOYMENT_TARGET=14.0 rustc --edition 2021 --target aarch64-apple-darwin \
  --crate-type staticlib -C opt-level=3 -C panic=abort -C lto macos/core.rs \
  -o target/macos/arm64.a
```

Transfer only your own verified `arm64.a` to the corresponding `target/macos/` directory of the same revision on an Apple Silicon Mac. Compare SHA-256 checksums and run `MYOSOTIS_CORE="$PWD/target/macos/arm64.a" bash macos/build.sh --test`. This explicitly skips compiling Rust and running its unit tests on the Mac; the packaged executable still exercises the Rust bridge. Never reuse a library across source changes.

## Interactive use

On your own available desktop, launch the app bundle. It runs in the menu bar without a Dock icon. Click the flower to edit shortcuts; secondary-click for settings or Quit. Dark is the default. Preferences are per-user macOS defaults under `io.github.nekoium.Myosotis`; they do not import or modify Windows TOML or Windows key codes. The Input schema uses physical key positions with US labels. Capture requires Control, Option or Command plus a supported key; overlay actions use single keys. Space, Shift and Return remain fixed.

- Press **Control+Option+S** to capture. If Screen Recording access is missing, choose a white canvas, request access explicitly or cancel. The app doesn't need Accessibility permission to register its shortcut. macOS may require a relaunch after an access change.
- Click for a whole display or drag for a region. Secondary-click or drag for white instead. Once selected, secondary-click toggles the background when a screenshot is available. Displays are captured sequentially; select within one display. Hover briefly over an edge or corner before dragging to resize.
- Use **1–4** for pen, arrow, rectangle and numbered marks. **Space** acts like drawing with the mouse. **Z/Y/R** undo, redo and clear. **Shift** toggles the canvas lock. When unlocked, double-click, tap Control alone or press Return to copy; Escape cancels. The toolbar's Copy and Cancel remain available when locked. Paste with **Command+V**.
- The pasteboard offers PNG and TIFF. Pasteboard managers and Universal Clipboard may receive copied images. The app itself has no network service. **Save to local** is off by default; enabling it also writes successful copies to `~/Pictures/Screenshots` without overwriting existing files. A synchronized Pictures folder may sync them elsewhere. **Start at login** is opt-in and subject to system approval.

## Evidence and limits

Apple Silicon validation used macOS 26.4.1, Xcode 26.6 and the split-host Rust 1.99.0 build. The final ad hoc app measured 586,587 bytes of file contents and 300,897 bytes zipped. Synthetic tests passed for 2× crop orientation, background switching, all four tools, history, resize, double-tap, lock, PNG/TIFF decoding, duplicate filenames and blank mode. The 100×100 stress case replayed 20,000 samples with 2,000 offscreen draws and matched the PNG after undo/redo. This is a cache correctness check, not a presentation latency measurement. Rust bridge and shared-module tests passed (13); Windows regression tests passed (54, two ignored) and the separate offscreen stroke stress passed.

The offscreen launch does **not** qualify resident startup, real Screen Recording or protected content, keyboard delivery, shortcut conflicts, panel interaction, focus restoration, pasteboard ownership/paste after quit, login registration, real local preferences, stylus hardware, multi-display/Spaces behavior, HDR or responsiveness. The schema uses native panel controls rather than duplicating the Windows animations. Intel and minimum-version hardware, the all-on-Mac build path, distribution signing and notarization remain untested. Interactive testing requires a separate available desktop and explicit permission for the actions being checked. Do not treat this preview as release acceptance.
