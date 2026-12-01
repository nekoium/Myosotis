# Myosotis 1.0.2 validation

This patch packages the capture-selection banner removal from `662634c`. Application source and dependencies are unchanged from that commit. Release metadata, README download references, and distribution manifests are updated to 1.0.2.

- `cargo check --offline` refreshed only the local package version in Cargo.lock.
- `cargo test --locked`: 54 passed, 2 ignored.
- `cargo fmt --check`: passed.
- `winget validate --manifest packaging/winget`: passed; no catalog submission was made.
- `tools/Package.ps1`: 429,104 bytes downloaded and 796,747 bytes installed, within both package limits.
- Every archived file matches staging; all four bundled README image links resolve.
- Executable FileVersion and ProductVersion are 1.0.2. Embedded assembly version is 1.0.2.0.
- Removed pre-selection instruction text is absent from the packaged executable.
- ZIP SHA-256: `d376fddb44f45ae76e4185689f976eeed87a419e55a1a930d875b129db01d14f`.

No input-driving desktop suite was run. Packaging and offscreen checks do not qualify live global shortcuts, pointer input, foreground restoration, or clipboard integration.
