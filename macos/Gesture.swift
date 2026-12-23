import Foundation

enum Source { case mouse, stylus, space, secondary }
enum Action: Int, CaseIterable {
  case pen, arrow, rectangle, number, copy, cancel, undo, redo, clear, capture
}
let symbols = [
  "pencil", "arrow.up.right", "rectangle", "1.circle", "doc.on.doc", "xmark",
  "arrow.uturn.backward", "arrow.uturn.forward", "eraser", "camera",
]

final class Gesture {
  private struct Tap {
    let source: Source, point: CGPoint, time: Double
    func matches(_ next: Tap, scale: CGFloat) -> Bool {
      source == next.source && (0...0.25).contains(next.time - time)
        && distance(next.point) < 6 * scale
    }
    func distance(_ p: CGPoint) -> CGFloat { abs(point.x - p.x) + abs(point.y - p.y) }
  }
  let canvas: Canvas
  private var ink: OpaquePointer { canvas.ink }
  private(set) var tool = 0
  private(set) var locked = false
  private var start: Tap?, pending: Tap?
  private var resizing: UInt8 = 0
  private var dragged = false
  var preview: CGRect?
  var blankPreview = false
  var complete: (Bool) -> Void = { _ in }
  var selected: Bool { !canvas.selection.isEmpty }
  var busy: Bool { start != nil }
  init(_ canvas: Canvas) { self.canvas = canvas }

  func edge(_ p: CGPoint) -> UInt8 { ink_edge(ink, Float(p.x), Float(p.y)) }
  func toggleLock() {
    if !busy { commit() }
    locked.toggle()
  }
  private func commit() {
    ink_finish(ink, false)
    pending = nil
  }
  func action(_ action: Action, toolbar: Bool = false) {
    if locked && !toolbar && (action == .cancel || action == .copy) { return }
    if action == .cancel {
      complete(false)
      return
    }
    guard selected else { return }
    commit()
    start = nil
    resizing = 0
    switch action {
    case .copy: complete(true)
    case .undo: ink_history(ink, -1)
    case .redo: ink_history(ink, 1)
    case .clear: ink_history(ink, 0)
    case .pen, .arrow, .rectangle, .number: tool = action.rawValue
    default: break
    }
  }
  private func millis(_ time: Double) -> UInt32 { UInt32(truncatingIfNeeded: Int64(time * 1000)) }
  func down(_ p: CGPoint, source: Source, time: Double, pressure: Float = -1, armed: UInt8 = 0) {
    guard !busy else { return }
    let tap = Tap(source: source, point: p, time: time)
    if !locked, source != .secondary, armed == 0, pending?.matches(tap, scale: canvas.scale) == true
    {
      ink_finish(ink, true)
      pending = nil
      complete(true)
      return
    }
    commit()
    start = tap
    dragged = false
    blankPreview = source == .secondary || canvas.frozen == nil
    guard selected else { return }
    if source == .secondary {
      canvas.select(canvas.selection, blank: !ink_blank(ink))
      return
    }
    if armed != 0 && armed == edge(p) {
      resizing = armed
      return
    }
    ink_begin(ink, UInt32(tool), Float(p.x), Float(p.y), pressure, millis(time))
  }
  func move(_ p: CGPoint, time: Double, pressure: Float = -1) {
    guard let start else { return }
    dragged = dragged || start.distance(p) >= 6 * canvas.scale
    if !selected {
      if dragged {
        let a = start.point
        preview = CGRect(
          x: min(a.x, p.x), y: min(a.y, p.y), width: max(1, abs(p.x - a.x)),
          height: max(1, abs(p.y - a.y))
        ).intersection(canvas.bounds)
      }
    } else if resizing != 0 {
      ink_resize(ink, resizing, Float(p.x), Float(p.y))
    } else if start.source != .secondary {
      ink_move(ink, Float(p.x), Float(p.y), pressure, millis(time))
    }
  }
  func up(_ p: CGPoint, source: Source, time: Double, pressure: Float = -1) {
    guard let tap = start, tap.source == source else { return }
    move(p, time: time, pressure: pressure)
    if !selected {
      canvas.select(preview ?? canvas.bounds, blank: blankPreview)
      preview = nil
    }
    if selected && !dragged && !locked && resizing == 0 && source != .secondary
      && tap.matches(Tap(source: source, point: p, time: time), scale: canvas.scale)
    {
      pending = tap
    } else {
      commit()
    }
    start = nil
    resizing = 0
  }
}
