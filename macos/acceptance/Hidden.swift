import AppKit
import Carbon.HIToolbox

// Report a failed test without crashing a GUI process or invoking the system crash reporter.
private func precondition(_ condition: @autoclosure () -> Bool, line: UInt = #line) {
  guard condition() else {
    print("FAIL: hidden assertion at Hidden.swift:\(line)")
    exit(1)
  }
}

// Test persistence across processes without reading or writing any preferences domain.
private final class FixtureStore: PreferenceStore {
  private let url: URL
  private var values: [String: Any] = [:]
  init(_ root: URL) throws {
    url = root.appendingPathComponent("preferences.plist")
    if FileManager.default.fileExists(atPath: url.path) {
      values =
        try PropertyListSerialization.propertyList(
          from: Data(contentsOf: url), format: nil) as! [String: Any]
    }
  }
  func data(forKey key: String) -> Data? { values[key] as? Data }
  func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
  func set(_ value: Any?, forKey key: String) {
    values[key] = value
    let data = try! PropertyListSerialization.data(
      fromPropertyList: values, format: .binary, options: 0)
    try! data.write(to: url, options: .atomic)
  }
}

@MainActor private func key(
  _ window: NSWindow, _ code: Int, _ type: NSEvent.EventType = .keyDown,
  flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false
) -> NSEvent {
  NSEvent.keyEvent(
    with: type, location: .zero, modifierFlags: flags, timestamp: 100,
    windowNumber: window.windowNumber, context: nil, characters: "",
    charactersIgnoringModifiers: "",
    isARepeat: repeatKey, keyCode: UInt16(code))!
}

@MainActor private func checkSchema(_ preferences: Preferences) {
  let panel = Schema(bindings: preferences.bindings) { next in
    // Exercise recording and validation, never Carbon registration or real user defaults.
    preferences.update(next) { $0.keys.last == UInt16(kVK_ANSI_S) }
  }
  precondition(!panel.isVisible && !panel.isKeyWindow && panel.canBecomeKey)
  let buttons = panel.contentView!.subviews.compactMap { $0 as? NSButton }
  let pen = buttons.first { $0.title == "1" }!
  func click(_ b: NSButton) {
    precondition(NSApp.sendAction(b.action!, to: b.target, from: b))
  }
  click(pen)
  panel.sendEvent(key(panel, kVK_ANSI_2))  // duplicate
  panel.sendEvent(key(panel, kVK_ANSI_A, repeatKey: true))
  precondition(pen.title == "…" && preferences.bindings == Bindings())
  panel.sendEvent(key(panel, kVK_ANSI_A))
  precondition(pen.title == "A" && preferences.bindings.action(UInt16(kVK_ANSI_A)) == .pen)
  let capture = buttons.first { $0.title == Bindings().label(Action.capture.rawValue) }!
  click(capture)
  panel.sendEvent(key(panel, kVK_ANSI_P, flags: [.control, .option]))  // simulated conflict
  precondition(preferences.bindings.keys.last == UInt16(kVK_ANSI_S))
  panel.dismiss()
  precondition(!panel.isVisible && !panel.isKeyWindow)
  print(
    "PASS: hidden NSPanel recording, repeat and duplicate rejection, simulated registration conflict"
  )
}

@MainActor private func checkWindows(_ preferences: Preferences) -> CGImage {
  let route = CaptureRoute()
  func display(_ frame: CGRect, _ scale: CGFloat) -> CaptureWindow {
    let c = Canvas(size: frame.size, scale: scale, frozen: fixture())!
    let w = CaptureWindow.make(
      frame: frame, canvas: c, bindings: preferences.bindings, dark: preferences.dark)
    w.overlay.claim = { [weak w] in
      guard let w else { return false }
      return route.claim(w)
    }
    precondition(!w.isVisible && !w.isKeyWindow && w.canBecomeKey && w.level == .screenSaver)
    precondition(w.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
    precondition(w.makeFirstResponder(nil) && w.makeFirstResponder(w.overlay))
    precondition(w.firstResponder === w.overlay && w.overlay.isFlipped)
    return w
  }
  let left = display(CGRect(x: -480, y: -120, width: 480, height: 300), 2)
  let right = display(CGRect(x: 0, y: 0, width: 960, height: 600), 1)
  let g = left.overlay.gesture
  var copies = 0
  var cancels = 0
  g.complete = { if $0 { copies += 1 } else { cancels += 1 } }
  func mouse(
    _ w: CaptureWindow, _ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ time: Double
  ) {
    let location = w.overlay.convert(CGPoint(x: x, y: y), to: nil)
    let e = NSEvent.mouseEvent(
      with: type, location: location, modifierFlags: [], timestamp: time,
      windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0)!
    let receiver = w.firstResponder!
    switch type {
    case .leftMouseDown: receiver.mouseDown(with: e)
    case .leftMouseDragged: receiver.mouseDragged(with: e)
    case .leftMouseUp: receiver.mouseUp(with: e)
    case .rightMouseDown: receiver.rightMouseDown(with: e)
    case .rightMouseUp: receiver.rightMouseUp(with: e)
    case .mouseMoved: receiver.mouseMoved(with: e)
    default: preconditionFailure()
    }
  }
  func press(_ k: Int) { left.firstResponder!.keyDown(with: key(left, k)) }
  func modifier(_ k: Int, _ flags: NSEvent.ModifierFlags) {
    left.firstResponder!.flagsChanged(with: key(left, k, .flagsChanged, flags: flags))
  }
  mouse(left, .leftMouseDown, 32, 24, 1)
  mouse(left, .leftMouseDragged, 520, 250, 1.1)
  mouse(left, .leftMouseUp, 520, 250, 1.2)
  precondition(g.canvas.selection == CGRect(x: 64, y: 48, width: 896, height: 452))
  precondition(route.target(right) === left)
  mouse(right, .leftMouseDown, 50, 50, 2)
  mouse(right, .leftMouseUp, 50, 50, 2.1)
  precondition(!right.overlay.gesture.selected)
  mouse(left, .rightMouseDown, 160, 130, 3)
  mouse(left, .rightMouseUp, 160, 130, 3.1)
  precondition(ink_blank(g.canvas.ink))
  press(kVK_ANSI_3)
  precondition(g.tool == 2)
  mouse(left, .leftMouseDown, 80, 60, 4)
  mouse(left, .leftMouseDragged, 210, 140, 4.1)
  mouse(left, .leftMouseUp, 210, 140, 4.2)
  let rectangle = encode(g.canvas.export()!, as: .png)!
  press(kVK_ANSI_A)
  precondition(g.tool == 0)
  mouse(left, .mouseMoved, 120, 90, 5)
  press(kVK_Space)
  mouse(left, .mouseMoved, 190, 115, 100.1)
  left.firstResponder!.keyUp(with: key(left, kVK_Space, .keyUp))
  let ink = encode(g.canvas.export()!, as: .png)!
  precondition(ink != rectangle)
  press(kVK_ANSI_Z)
  precondition(encode(g.canvas.export()!, as: .png) == rectangle)
  press(kVK_ANSI_Y)
  precondition(encode(g.canvas.export()!, as: .png) == ink)
  press(kVK_ANSI_R)
  precondition(encode(g.canvas.export()!, as: .png) != ink)
  press(kVK_ANSI_Z)
  modifier(kVK_Shift, .shift)
  modifier(kVK_Shift, [])
  press(kVK_Return)
  press(kVK_Escape)
  precondition(g.locked && copies == 0 && cancels == 0)
  // Paint the actual NSView including its toolbar/lock, without ever ordering the window in.
  let context = bitmap(480, 300)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
  left.overlay.draw(left.overlay.bounds)
  NSGraphicsContext.restoreGraphicsState()
  precondition(encode(g.canvas.export()!, as: .png) == ink)
  mouse(left, .leftMouseDown, 420, 275, 101)  // toolbar Copy remains available while locked
  mouse(left, .leftMouseUp, 420, 275, 101.1)
  precondition(copies == 1)
  modifier(kVK_Shift, .shift)
  modifier(kVK_Shift, [])
  modifier(kVK_Control, .control)
  modifier(kVK_Control, [])
  press(kVK_Return)
  press(kVK_Escape)
  precondition(!g.locked && copies == 3 && cancels == 1)
  // Match Windows' strict <6 logical-pixel threshold even on Retina.
  mouse(left, .leftMouseDown, 90, 86, 102)
  mouse(left, .leftMouseUp, 90, 86, 102.05)
  mouse(left, .leftMouseDown, 95, 86, 102.1)
  mouse(left, .leftMouseUp, 95, 86, 102.15)
  precondition(copies == 4 && encode(g.canvas.export()!, as: .png) == ink)
  // Exactly six points, a held tap, or an intervening key must not trigger completion.
  mouse(left, .leftMouseDown, 4, 6, 103)
  mouse(left, .leftMouseUp, 4, 6, 103.01)
  mouse(left, .leftMouseDown, 10, 6, 103.1)
  mouse(left, .leftMouseUp, 10, 6, 103.15)
  mouse(left, .leftMouseDown, 10, 6, 104)
  mouse(left, .leftMouseUp, 10, 6, 104.3)
  modifier(kVK_Control, .control)
  press(kVK_ANSI_A)
  modifier(kVK_Control, [])
  left.firstResponder!.keyDown(with: key(left, kVK_Return, repeatKey: true))
  precondition(copies == 4 && encode(g.canvas.export()!, as: .png) == ink)
  route.reset()
  mouse(right, .leftMouseDown, 720, 430, 103)
  mouse(right, .leftMouseUp, -90, -70, 103.2)
  precondition(
    right.overlay.gesture.canvas.selection == CGRect(x: 0, y: 0, width: 720, height: 430))
  precondition(!left.isVisible && !right.isVisible && !NSApp.isActive)
  print(
    "PASS: hidden capture windows, firstResponder, configured level, local NSEvents, toolbar, lock, history, 1x/2x synthetic display clipping and routing"
  )
  return g.canvas.export()!
}

@MainActor private func checkBoard(_ image: CGImage, _ folder: URL) throws {
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  precondition(board.name != NSPasteboard.Name.general)
  let item = Output(image)
  precondition(item.publish(to: board))
  item.prepare(saveTo: { folder }) { preconditionFailure("synthetic save failed") }
  guard let png = board.data(forType: .png), let tiff = board.data(forType: .tiff) else {
    preconditionFailure("missing private pasteboard representation")
  }
  for data in [png, tiff] {
    let decoded = NSBitmapImageRep(data: data)!
    precondition(decoded.pixelsWide == image.width && decoded.pixelsHigh == image.height)
  }
  let later = Output(image)
  precondition(later.publish(to: board))
  later.prepare(saveTo: { folder }) { preconditionFailure("replacement canceled save") }
  board.clearContents()
  precondition(board.setString("replacement", forType: .string))
  precondition(Output.jobs.wait(timeout: .now() + 5) == .success)
  precondition(board.string(forType: .string) == "replacement" && board.data(forType: .png) == nil)
  let files = try FileManager.default.contentsOfDirectory(
    at: folder, includingPropertiesForKeys: nil)
  precondition(files.count == 2)
  for file in files {
    let bytes = try Data(contentsOf: file)
    precondition(bytes == png)
  }
  let failure = DispatchSemaphore(value: 0)
  let retry = Output(image)
  precondition(retry.publish(to: board))
  // A file is not a directory. Failing the optional save must not invalidate the copy.
  retry.prepare(saveTo: { files[0] }) { failure.signal() }
  precondition(failure.wait(timeout: .now() + 5) == .success)
  precondition(board.data(forType: .png) == png)
  let previous = try Data(contentsOf: files[0])
  precondition(previous == png)
  print(
    "PASS: unique private pasteboard PNG/TIFF, replacement, byte-matched async saves and save failure recovery"
  )
}

@MainActor func checkHidden(mode: String, root: URL) throws {
  let store = try FixtureStore(root)
  let preferences = Preferences(store: store)
  let folder = root.appendingPathComponent("Exports")
  switch mode {
  case "--hidden-write":
    precondition(preferences.dark && !preferences.save && preferences.bindings == Bindings())
    preferences.dark = false
    preferences.save = true
    print("Checking hidden schema")
    checkSchema(preferences)
    print("Checking capture views")
    let image = checkWindows(preferences)
    print("Checking private pasteboard")
    try checkBoard(image, folder)
  case "--hidden-restart":
    precondition(
      !preferences.dark && preferences.save && preferences.bindings.keys[0] == UInt16(kVK_ANSI_A))
    let files = try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil)
    precondition(files.count == 2)
    for url in files {
      let data = try Data(contentsOf: url)
      precondition(NSBitmapImageRep(data: data)?.pixelsWide == 896)
    }
    store.set(Data([0]), forKey: "bindings")
    precondition(preferences.bindings == Bindings() && !preferences.dark && preferences.save)
    print(
      "PASS: fresh process, isolated preferences, malformed shortcut fallback, saved files survive restart"
    )
  default: exit(2)
  }
}
