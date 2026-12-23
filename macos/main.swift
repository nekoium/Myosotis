import AppKit

// Deliberately branch before creating NSApplication, touching defaults or registering input.
if CommandLine.arguments.contains("--offscreen-test") {
  try runOffscreen()
} else {
  MainActor.assumeIsolated { runResident() }
}

@MainActor private func runResident() {
  let app = NSApplication.shared
  let resident = Resident()
  app.setActivationPolicy(.accessory)
  app.delegate = resident
  withExtendedLifetime(resident) { app.run() }
}
