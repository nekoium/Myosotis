import AppKit
import Carbon.HIToolbox

struct Bindings: Codable, Equatable {
  var keys = [
    kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_Control, kVK_Escape,
    kVK_ANSI_Z, kVK_ANSI_Y, kVK_ANSI_R, kVK_ANSI_S,
  ].map { UInt16($0) }
  var modifiers = UInt32(controlKey | optionKey)
  static let labels: [UInt16: String] = {
    var labels: [UInt16: String] = [:]
    let codes = [
      0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
      29, 18, 19, 20, 21, 23, 22, 26, 28, 25,
    ]
    for (code, key) in zip(codes, "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789") {
      labels[UInt16(code)] = String(key)
    }
    labels[UInt16(kVK_Control)] = "⌃"
    labels[UInt16(kVK_Escape)] = "Esc"
    labels[UInt16(kVK_Delete)] = "⌫"
    return labels
  }()
  var valid: Bool {
    keys.count == Action.allCases.count && keys.allSatisfy { Self.labels[$0] != nil }
      && Set(keys.dropLast()).count == keys.count - 1 && keys.last != UInt16(kVK_Control)
      && modifiers & UInt32(controlKey | optionKey | cmdKey) != 0
      && modifiers & ~UInt32(controlKey | optionKey | cmdKey | shiftKey) == 0
  }
  func action(_ code: UInt16) -> Action? {
    guard let i = keys.dropLast().firstIndex(of: code) else { return nil }
    return Action(rawValue: i)
  }
  func label(_ i: Int) -> String {
    var text = ""
    if i == Action.capture.rawValue {
      for (flag, glyph) in [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
      where modifiers & UInt32(flag) != 0 { text += glyph }
    }
    return text + (Self.labels[keys[i]] ?? "?")
  }
  mutating func record(_ index: Int, event: NSEvent) {
    keys[index] = event.keyCode
    if index == Action.capture.rawValue {
      modifiers = 0
      for (flag, mask) in [
        (NSEvent.ModifierFlags.control, controlKey), (.command, cmdKey), (.option, optionKey),
        (.shift, shiftKey),
      ] where event.modifierFlags.contains(flag) { modifiers |= UInt32(mask) }
    }
  }
}

final class HotKey {
  private var current: EventHotKeyRef?
  private var serial: UInt32 = 0
  private(set) var bindings = Bindings()
  func install(_ next: Bindings) -> Bool {
    guard next.valid else { return false }
    if current == nil || bindings.keys.last != next.keys.last
      || bindings.modifiers != next.modifiers
    {
      serial &+= 1
      var replacement: EventHotKeyRef?
      let id = EventHotKeyID(signature: 0x4d59_4f53, id: serial)
      guard
        RegisterEventHotKey(
          UInt32(next.keys.last!), next.modifiers, id, GetApplicationEventTarget(), 0, &replacement)
          == noErr
      else { return false }
      if let current { UnregisterEventHotKey(current) }
      current = replacement
    }
    bindings = next
    return true
  }
  deinit { if let current { UnregisterEventHotKey(current) } }
}

final class Schema: NSPanel {
  let hotKey: HotKey
  private var buttons: [NSButton] = []
  private var recording: Int?
  private let resetButton = NSButton()
  override var canBecomeKey: Bool { true }
  init(_ hotKey: HotKey) {
    self.hotKey = hotKey
    super.init(
      contentRect: CGRect(x: 0, y: 0, width: 344, height: 294), styleMask: [.borderless],
      backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    isMovableByWindowBackground = true
    hidesOnDeactivate = false
    let title = NSTextField(labelWithString: "Input schema")
    title.frame = CGRect(x: 40, y: 259, width: 170, height: 20)
    contentView?.addSubview(title)
    let flower = NSImageView(frame: CGRect(x: 13, y: 260, width: 18, height: 18))
    flower.image = NSApp.applicationIconImage
    contentView?.addSubview(flower)
    for action in Action.allCases {
      let i = action.rawValue
      let capture = action == .capture
      let x = 16 + (i % 6) * 52
      let y = i < 6 ? 114 : 33
      let icon = NSImageView(
        frame: CGRect(x: capture ? 22 : x, y: capture ? 199 : y + 32, width: 42, height: 28))
      icon.image = NSImage(
        systemSymbolName: symbols[i], accessibilityDescription: String(describing: action))
      if action == .copy { icon.contentTintColor = accent }
      contentView?.addSubview(icon)
      let b = NSButton(title: "", target: self, action: #selector(editKey(_:)))
      b.tag = i
      b.frame = CGRect(
        x: capture ? 212 : x, y: capture ? 199 : y, width: capture ? 112 : 46, height: 28)
      b.setAccessibilityLabel(String(describing: action))
      buttons.append(b)
      contentView?.addSubview(b)
    }
    for (b, x, name, action) in [
      (resetButton, 264, "arrow.counterclockwise", #selector(resetKeys)),
      (NSButton(), 302, "xmark", #selector(dismiss)),
    ] {
      b.frame = CGRect(x: x, y: 254, width: 30, height: 30)
      b.image = NSImage(systemSymbolName: name, accessibilityDescription: name)
      b.target = self
      b.action = action
      b.isBordered = false
      contentView?.addSubview(b)
    }
    refresh()
    center()
  }
  private func refresh() {
    for b in buttons { b.title = b.tag == recording ? "…" : hotKey.bindings.label(b.tag) }
    resetButton.isEnabled = hotKey.bindings != Bindings()
  }
  private func save(_ next: Bindings) {
    guard let data = try? JSONEncoder().encode(next), hotKey.install(next) else { return }
    UserDefaults.standard.set(data, forKey: "bindings")
    recording = nil
    refresh()
  }
  @objc private func resetKeys() { save(Bindings()) }
  @objc private func editKey(_ sender: NSButton) {
    recording = sender.tag
    refresh()
  }
  @objc func dismiss() {
    recording = nil
    refresh()
    orderOut(nil)
  }
  override func resignKey() {
    super.resignKey()
    if isVisible { dismiss() }
  }
  override func sendEvent(_ e: NSEvent) {
    if e.type == .leftMouseDown {
      recording = nil
      refresh()
    }
    if e.type == .keyDown
      || (e.type == .flagsChanged && Int(e.keyCode) == kVK_Control
        && e.modifierFlags.contains(.control))
    {
      if e.type == .keyDown && e.isARepeat { return }
      if Int(e.keyCode) == kVK_Tab {
        recording = nil
        refresh()
        selectNextKeyView(nil)
        return
      }
      if let recording {
        if recording == Action.capture.rawValue && e.type == .flagsChanged { return }
        var next = hotKey.bindings
        next.record(recording, event: e)
        save(next)
        return
      }
      if Int(e.keyCode) == kVK_Escape {
        dismiss()
        return
      }
    }
    super.sendEvent(e)
  }
}
