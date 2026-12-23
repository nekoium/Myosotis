import AppKit
import Carbon.HIToolbox

final class CaptureWindow: NSWindow {
  override var canBecomeKey: Bool { true }
  var overlay: Overlay { contentView as! Overlay }

  static func make(frame: CGRect, canvas: Canvas, bindings: Bindings, dark: Bool) -> CaptureWindow {
    let w = CaptureWindow(
      contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.level = .screenSaver
    w.hasShadow = false
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    w.acceptsMouseMovedEvents = true
    w.contentView = Overlay(
      canvas: canvas, bindings: bindings, dark: dark, frame: CGRect(origin: .zero, size: frame.size)
    )
    w.makeFirstResponder(w.overlay)
    return w
  }
}

/// Keep shortcuts and gestures on the first selected display until this capture ends.
@MainActor final class CaptureRoute {
  private weak var selected: CaptureWindow?
  func claim(_ window: CaptureWindow) -> Bool {
    if selected == nil { selected = window }
    return selected === window
  }
  func target(_ window: CaptureWindow) -> CaptureWindow { selected ?? window }
  func reset() { selected = nil }
}

func symbol(_ name: String, in rect: CGRect, color: NSColor) {
  guard
    let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(
        NSImage.SymbolConfiguration(pointSize: 16, weight: .medium).applying(
          .init(paletteColors: [color])))
  else { return }
  icon.draw(
    in: CGRect(
      x: rect.midX - icon.size.width / 2, y: rect.midY - icon.size.height / 2,
      width: icon.size.width, height: icon.size.height),
    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

final class Overlay: NSView {
  let gesture: Gesture
  let bindings: Bindings
  var dark: Bool
  var claim: () -> Bool = { true }
  private var canvas: Canvas { gesture.canvas }
  private var s: CGFloat { canvas.scale }
  private var hover: Int?, timer: Timer?, edge: UInt8 = 0, armed: UInt8 = 0
  private var controlAlone = false, shiftHeld = false
  private var lockAlpha: CGFloat = 0
  private var fade: Timer?
  private var spaceDown = false
  init(canvas: Canvas, bindings: Bindings, dark: Bool, frame: CGRect) {
    gesture = Gesture(canvas)
    self.bindings = bindings
    self.dark = dark
    super.init(frame: frame)
  }
  required init?(coder: NSCoder) { fatalError() }
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  private var lastLocation: CGPoint = .zero
  private var point: CGPoint {
    // A hidden window has no live pointer. Keep synthetic input entirely window-local.
    guard let window, window.isVisible else { return lastLocation }
    let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
    return CGPoint(x: p.x * s, y: p.y * s)
  }
  private func location(_ e: NSEvent) -> CGPoint {
    let p = convert(e.locationInWindow, from: nil)
    return CGPoint(x: p.x * s, y: p.y * s)
  }
  private var selection: CGRect { canvas.selection.applying(.init(scaleX: 1 / s, y: 1 / s)) }
  private var bar: CGRect {
    let r = selection
    let y = r.maxY + 50 <= bounds.height ? r.maxY + 8 : (r.minY >= 50 ? r.minY - 48 : r.maxY - 48)
    return CGRect(
      x: max(0, min(bounds.width - 240, r.maxX - 240)), y: max(0, y), width: 240, height: 40)
  }
  private func button(_ p: CGPoint) -> Int? {
    let q = CGPoint(x: p.x / s, y: p.y / s)
    return gesture.selected && bar.contains(q) ? min(5, Int((q.x - bar.minX) / 40)) : nil
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let c = NSGraphicsContext.current?.cgContext else { return }
    c.saveGState()
    c.scaleBy(x: 1 / s, y: 1 / s)
    if let frozen = canvas.frozen {
      c.imageTopDown(frozen, in: canvas.bounds)
    } else {
      c.setFillColor(CGColor(gray: 1, alpha: 1))
      c.fill(canvas.bounds)
    }
    c.setFillColor(CGColor(gray: 0, alpha: 0.42))
    c.fill(canvas.bounds)
    let area = gesture.preview ?? canvas.selection
    if !area.isEmpty {
      canvas.draw(
        c, crop: area, blank: gesture.selected ? ink_blank(canvas.ink) : gesture.blankPreview)
      c.setStrokeColor(accent.cgColor)
      c.setLineWidth(s)
      c.stroke(area.insetBy(dx: s / 2, dy: s / 2))
    }
    c.restoreGState()
    guard gesture.selected else { return }
    let r = selection
    accent.setFill()
    for x in [r.minX, r.midX, r.maxX] {
      for y in [r.minY, r.midY, r.maxY] where x != r.midX || y != r.midY {
        NSBezierPath(ovalIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)).fill()
      }
    }
    if lockAlpha > 0 {
      symbol(
        "lock.fill", in: CGRect(x: r.maxX - 30, y: r.minY + 4, width: 26, height: 26),
        color: .black.withAlphaComponent(lockAlpha))
    }
    let background = NSColor(white: dark ? 0.13 : 0.97, alpha: 1)
    let fg: NSColor = dark ? .white : .black
    background.setFill()
    NSBezierPath(roundedRect: bar, xRadius: 8, yRadius: 8).fill()
    for i in 0..<6 {
      let cell = CGRect(x: bar.minX + CGFloat(i * 40), y: bar.minY, width: 40, height: 40)
      if i == 4 || i == gesture.tool || hover == i {
        (i == 4 ? accent : fg.withAlphaComponent(0.16)).setFill()
        NSBezierPath(roundedRect: cell.insetBy(dx: 3, dy: 3), xRadius: 6, yRadius: 6).fill()
      }
      symbol(symbols[i], in: cell, color: i == 4 ? .white : fg)
    }
    let text =
      hover.map { "\(Action(rawValue:$0)!) · \(bindings.label($0))" } ?? "Double-click to copy"
    let hint = NSAttributedString(
      string: text, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: fg])
    let size = hint.size()
    let x = bar.minX - size.width - 18 >= 0 ? bar.minX - size.width - 18 : bar.maxX + 8
    if x + size.width + 10 <= bounds.width {
      background.setFill()
      NSBezierPath(
        roundedRect: CGRect(x: x, y: bar.midY - 13, width: size.width + 10, height: 26), xRadius: 6,
        yRadius: 6
      ).fill()
      hint.draw(at: CGPoint(x: x + 5, y: bar.midY - size.height / 2))
    }
  }
  private func clearHover() {
    timer?.invalidate()
    timer = nil
    edge = 0
    armed = 0
    hover = nil
    if window?.isVisible == true { NSCursor.crosshair.set() }
  }
  private func updateHover(_ p: CGPoint) {
    let b = button(p)
    let next = b == nil ? gesture.edge(p) : 0
    guard next != edge || hover != b else { return }
    clearHover()
    hover = b
    edge = next
    needsDisplay = true
    if b != nil && window?.isVisible == true { NSCursor.pointingHand.set() }
    guard next != 0 else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
      guard let self, self.window?.isVisible == true, self.gesture.edge(self.point) == next else {
        return
      }
      self.armed = next
      (next & 5 == 0 ? NSCursor.resizeUpDown : next & 10 == 0 ? .resizeLeftRight : .openHand).set()
    }
  }
  private func source(_ event: NSEvent) -> Source {
    event.subtype == .tabletPoint ? .stylus : .mouse
  }
  private func pressure(_ e: NSEvent) -> Float { source(e) == .stylus ? e.pressure : -1 }
  private func down(_ p: CGPoint, _ src: Source, _ e: NSEvent) {
    guard claim() else { return }
    controlAlone = false
    if let i = button(p), src != .secondary {
      gesture.action(Action(rawValue: i)!, toolbar: true)
    } else {
      let resize = armed
      clearHover()
      gesture.down(
        p, source: src, time: e.timestamp, pressure: src == .stylus ? e.pressure : -1, armed: resize
      )
    }
    needsDisplay = true
  }
  private func up(_ p: CGPoint, _ src: Source, _ e: NSEvent) {
    gesture.up(p, source: src, time: e.timestamp, pressure: src == .stylus ? e.pressure : -1)
    needsDisplay = true
  }
  override func mouseDown(with e: NSEvent) { down(location(e), source(e), e) }
  override func mouseUp(with e: NSEvent) { up(location(e), source(e), e) }
  override func rightMouseDown(with e: NSEvent) { down(location(e), .secondary, e) }
  override func rightMouseUp(with e: NSEvent) { up(location(e), .secondary, e) }
  override func mouseDragged(with e: NSEvent) {
    gesture.move(location(e), time: e.timestamp, pressure: pressure(e))
    needsDisplay = true
  }
  override func rightMouseDragged(with e: NSEvent) { mouseDragged(with: e) }
  override func mouseMoved(with e: NSEvent) {
    lastLocation = location(e)
    if spaceDown { mouseDragged(with: e) } else { updateHover(lastLocation) }
  }
  override func keyDown(with e: NSEvent) {
    guard !e.isARepeat else { return }
    controlAlone = false
    switch Int(e.keyCode) {
    case kVK_Space:
      spaceDown = true
      down(point, .space, e)
    case kVK_Return, kVK_ANSI_KeypadEnter: gesture.action(.copy)
    default: if let a = bindings.action(e.keyCode) { gesture.action(a) }
    }
    needsDisplay = true
  }
  override func keyUp(with e: NSEvent) {
    if Int(e.keyCode) == kVK_Space {
      spaceDown = false
      up(point, .space, e)
    }
  }
  override func flagsChanged(with e: NSEvent) {
    let shift = e.modifierFlags.contains(.shift)
    if shift && !shiftHeld {
      gesture.toggleLock()
      fade?.invalidate()
      let end: CGFloat = gesture.locked ? 1 : 0
      let from = lockAlpha
      let start = ProcessInfo.processInfo.systemUptime
      if window?.isVisible != true || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        lockAlpha = end
      } else {
        fade = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] timer in
          guard let self else {
            timer.invalidate()
            return
          }
          let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / (end == 1 ? 0.16 : 0.10))
          self.lockAlpha = from + (end - from) * t
          self.needsDisplay = true
          if t == 1 { timer.invalidate() }
        }
      }
    }
    shiftHeld = shift
    if [kVK_Control, kVK_RightControl].contains(Int(e.keyCode)) {
      if !e.modifierFlags.contains(.control), controlAlone,
        let action = bindings.action(UInt16(kVK_Control))
      {
        gesture.action(action)
      }
      controlAlone =
        e.modifierFlags.intersection([.control, .shift, .command, .option]) == [.control]
    } else {
      controlAlone = false
    }
    needsDisplay = true
  }
}
