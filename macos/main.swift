import AppKit

// Both test paths return before constructing the resident, registering input or consulting defaults.
if CommandLine.arguments.contains("--offscreen-test") {
  try runOffscreen()
} else if CommandLine.arguments.contains("--hidden-window-test") {
  MainActor.assumeIsolated { checkHiddenStartup() }
} else {
  MainActor.assumeIsolated { runResident() }
}

@MainActor private func checkHiddenStartup() {
  let app = NSApplication.shared
  guard app.setActivationPolicy(.prohibited), !app.isActive else { exit(2) }
  let frame = CGRect(x: 0, y: 0, width: 480, height: 300)
  let blank = Canvas(size: frame.size, scale: 1, frozen: nil)!
  let window = CaptureWindow.make(frame: frame, canvas: blank, bindings: Bindings(), dark: true)
  let schema = Schema(bindings: Bindings()) { _ in false }
  precondition(!window.isVisible && !window.isKeyWindow && !schema.isVisible && !app.isActive)
  precondition(window.firstResponder === window.overlay && window.level == .screenSaver)
  print("PASS: production bundle hidden AppKit startup, overlay and schema construction")
}

@MainActor private func runResident() {
  let app = NSApplication.shared
  let resident = Resident()
  app.setActivationPolicy(.accessory)
  app.delegate = resident
  withExtendedLifetime(resident) { app.run() }
}
