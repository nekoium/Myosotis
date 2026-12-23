import AppKit

// This target has a different bundle identity and no Resident entry point. Only a deliberate
// Finder launch presents a synthetic canvas. Automation never calls run(), activate or orderFront.
func fixture() -> CGImage {
  let c = bitmap(960, 600)!
  func fill(_ rgb: (CGFloat, CGFloat, CGFloat), _ rect: CGRect, _ radius: CGFloat = 0) {
    c.setFillColor(CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1))
    c.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    c.fillPath()
  }
  fill((0.91, 0.94, 1), CGRect(x: 0, y: 0, width: 960, height: 600))
  fill((1, 1, 1), CGRect(x: 64, y: 52, width: 832, height: 496), 22)
  fill((0.17, 0.22, 0.33), CGRect(x: 96, y: 88, width: 270, height: 26), 9)
  fill((0.39, 0.43, 0.88), CGRect(x: 706, y: 80, width: 150, height: 42), 10)
  for (i, height) in [112, 196, 150, 274, 202, 300, 248].enumerated() {
    fill(
      i == 4 ? (0.96, 0.68, 0.21) : (0.43, 0.73, 0.74),
      CGRect(x: 114 + 109 * i, y: 480 - height, width: 70, height: height), 8)
  }
  return c.makeImage()!
}

@MainActor final class Preview: NSObject, NSApplicationDelegate {
  private var window: CaptureWindow?
  func applicationDidFinishLaunching(_ note: Notification) {
    let size = CGSize(width: 960, height: 600)
    guard let canvas = Canvas(size: size, scale: 1, frozen: fixture()) else {
      NSApp.terminate(nil)
      return
    }
    let w = CaptureWindow.make(
      frame: CGRect(origin: .zero, size: size), canvas: canvas,
      bindings: Bindings(), dark: true)
    w.level = .normal
    w.collectionBehavior = []
    w.overlay.gesture.complete = { copy in
      if copy {
        guard let image = canvas.export(), let png = encode(image, as: .png) else { return }
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(
          "Exports")
        do { _ = try savePNG(png, folder: folder, date: Date()) } catch {
          NSSound.beep()
          return
        }
      }
      NSApp.terminate(nil)
    }
    window = w
    w.center()
    NSApp.activate()
    w.makeKeyAndOrderFront(nil)
  }
}

@MainActor private func run() throws {
  let args = Array(CommandLine.arguments.dropFirst())
  if args.first == "--fixture" {
    guard args.count == 2, let png = encode(fixture(), as: .png) else { exit(2) }
    try png.write(to: URL(fileURLWithPath: args[1]), options: .withoutOverwriting)
    return
  }
  let app = NSApplication.shared
  if args.first?.hasPrefix("--hidden-") == true {
    guard args.count == 2, app.setActivationPolicy(.prohibited), !app.isActive else { exit(2) }
    try checkHidden(mode: args[0], root: URL(fileURLWithPath: args[1], isDirectory: true))
    precondition(!app.isActive && app.windows.allSatisfy { !$0.isVisible && !$0.isKeyWindow })
    return
  }
  guard args.allSatisfy({ $0.hasPrefix("-psn_") }) else { exit(2) }
  app.setActivationPolicy(.accessory)
  let delegate = Preview()
  app.delegate = delegate
  withExtendedLifetime(delegate) { app.run() }
}
try MainActor.assumeIsolated { try run() }
