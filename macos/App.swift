import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import ServiceManagement

func warn(_ text: String) {
  let alert = NSAlert()
  alert.messageText = text
  alert.runModal()
}

@MainActor final class Resident: NSObject, NSApplicationDelegate {
  private let hotKey = HotKey()
  private lazy var schema = Schema(hotKey)
  private let defaults = UserDefaults.standard
  private var dark: Bool { !defaults.bool(forKey: "light") }
  private var status: NSStatusItem!
  private var previous: NSRunningApplication?
  private var windows: [CaptureWindow] = []
  private var capturing = false
  private weak var selected: Overlay?
  private var output: Output?
  private var boardVersion = -1
  private var mouseMonitor: Any?

  func applicationDidFinishLaunching(_ notification: Notification) {
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let result = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, _ in
        DispatchQueue.main.async { (NSApp.delegate as? Resident)?.capture() }
        return noErr
      }, 1, &spec, nil, nil)
    let saved =
      defaults.data(forKey: "bindings").flatMap {
        try? JSONDecoder().decode(Bindings.self, from: $0)
      } ?? Bindings()
    guard result == noErr, hotKey.install(saved) || hotKey.install(Bindings()) else {
      warn("Capture shortcut unavailable. Quit another Myosotis instance or free Control-Option-S.")
      NSApp.terminate(nil)
      return
    }
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let icon = NSApp.applicationIconImage.copy() as! NSImage
    icon.size = NSSize(width: 18, height: 18)
    status.button?.image = icon
    status.button?.target = self
    status.button?.action = #selector(clicked)
    status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    status.button?.toolTip =
      "Myosotis v"
      + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    if saved != hotKey.bindings {
      warn("Saved shortcut unavailable. Using Control-Option-S this session.")
    }
    if CommandLine.arguments.contains("--capture") { capture() }
  }
  @objc private func clicked() {
    guard !capturing else { return }
    if NSApp.currentEvent?.type == .rightMouseUp {
      let menu = NSMenu()
      menu.autoenablesItems = false
      func add(_ title: String, _ action: Selector, _ checked: Bool = false) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = checked ? .on : .off
      }
      add("Input schema", #selector(showSchema))
      menu.addItem(.separator())
      add("Dark theme", #selector(theme), dark)
      let state = SMAppService.mainApp.status
      add(
        state == .requiresApproval ? "Start at login (Approval required)" : "Start at login",
        #selector(login), state == .enabled || state == .requiresApproval)
      add("Save to local", #selector(toggleSave), defaults.bool(forKey: "save"))
      menu.addItem(.separator())
      add("Quit", #selector(quit))
      menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: status.button)
    } else if schema.isVisible {
      schema.dismiss()
    } else {
      showSchema()
    }
  }
  @objc private func showSchema() {
    schema.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    NSApp.activate()
    schema.makeKeyAndOrderFront(nil)
  }
  @objc private func theme() { defaults.set(dark, forKey: "light") }
  @objc private func login() {
    do {
      let service = SMAppService.mainApp
      if service.status == .enabled || service.status == .requiresApproval {
        try service.unregister()
      } else {
        try service.register()
      }
    } catch { warn("Could not change Start at login. Check Login Items in System Settings.") }
  }
  @objc private func toggleSave() { defaults.set(!defaults.bool(forKey: "save"), forKey: "save") }
  @objc private func quit() { NSApp.terminate(nil) }
  func applicationWillTerminate(_ notification: Notification) {
    Output.jobs.wait()
    if output != nil && NSPasteboard.general.changeCount == boardVersion {
      _ = NSPasteboard.general.data(forType: .png)
      _ = NSPasteboard.general.data(forType: .tiff)
    }
  }
  private func capture() {
    guard !capturing else { return }
    capturing = true
    previous = NSWorkspace.shared.frontmostApplication
    schema.dismiss()
    if !CGPreflightScreenCaptureAccess() {
      let alert = NSAlert()
      alert.messageText = "Screen recording access is needed for screenshots."
      alert.addButton(withTitle: "White canvas")
      alert.addButton(withTitle: "Request access")
      alert.addButton(withTitle: "Cancel")
      switch alert.runModal() {
      case .alertFirstButtonReturn: present([:])
      case .alertSecondButtonReturn:
        _ = CGRequestScreenCaptureAccess()
        closeCapture()
      default: closeCapture()
      }
      return
    }
    Task {
      do {
        let content = try await SCShareableContent.excludingDesktopWindows(
          false, onScreenWindowsOnly: true)
        var images: [CGDirectDisplayID: CGImage] = [:]
        for display in content.displays {
          let filter = SCContentFilter(display: display, excludingWindows: [])
          let config = SCStreamConfiguration()
          config.showsCursor = false
          config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
          config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
          images[display.displayID] = try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: config)
        }
        guard !images.isEmpty else { throw CocoaError(.fileReadUnknown) }
        present(images)
      } catch {
        closeCapture()
        warn("Screen capture failed. Check Screen Recording access and try again.")
      }
    }
  }
  private func present(_ images: [CGDirectDisplayID: CGImage]) {
    for screen in NSScreen.screens {
      guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
      else { continue }
      let image = images[id.uint32Value]
      guard images.isEmpty || image != nil,
        let canvas = Canvas(
          size: screen.frame.size, scale: screen.backingScaleFactor, frozen: image)
      else { continue }
      let w = CaptureWindow(
        contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
      w.isReleasedWhenClosed = false
      w.level = .screenSaver
      w.hasShadow = false
      w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      w.acceptsMouseMovedEvents = true
      let view = Overlay(
        canvas: canvas, bindings: hotKey.bindings, dark: dark,
        frame: CGRect(origin: .zero, size: screen.frame.size))
      view.claim = { [weak self, weak view] in
        guard let self, let view else { return false }
        if self.selected == nil { self.selected = view }
        self.selected?.window?.makeKey()
        return self.selected === view
      }
      view.gesture.complete = { [weak self, weak view] copy in
        guard let self, let view else { return }
        if copy { self.copy(view.gesture.canvas) } else { self.closeCapture() }
      }
      w.contentView = view
      w.makeFirstResponder(view)
      windows.append(w)
    }
    guard !windows.isEmpty else {
      closeCapture()
      warn("No display available.")
      return
    }
    NSApp.activate()
    for w in windows {
      w.orderFrontRegardless()
      if w.frame.contains(NSEvent.mouseLocation) { w.makeKey() }
    }
    mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [
      .mouseMoved, .leftMouseDown, .rightMouseDown,
    ]) { [weak self] e in
      if let self, let w = e.window as? CaptureWindow {
        let target = self.selected?.window ?? w
        if !target.isKeyWindow { target.makeKey() }
        if target !== w && e.type != .mouseMoved { return nil }
      }
      return e
    }
    NSCursor.crosshair.push()
  }
  private func copy(_ canvas: Canvas) {
    guard let image = canvas.export() else {
      NSSound.beep()
      return
    }
    let next = Output(image)
    guard next.publish() else {
      NSSound.beep()
      return
    }
    next.relinquished = { [weak self, weak next] in
      if self?.output === next { self?.output = nil }
    }
    output = next
    boardVersion = NSPasteboard.general.changeCount
    closeCapture()
    next.prepare(save: defaults.bool(forKey: "save"))
  }
  func applicationDidChangeScreenParameters(_ notification: Notification) {
    if !windows.isEmpty { closeCapture() }
  }
  private func closeCapture() {
    if let mouseMonitor {
      NSEvent.removeMonitor(mouseMonitor)
      self.mouseMonitor = nil
    }
    if !windows.isEmpty { NSCursor.pop() }
    for w in windows { w.orderOut(nil) }
    windows.removeAll()
    selected = nil
    capturing = false
    if let previous, previous != .current { previous.activate(options: []) }
    previous = nil
  }
}
