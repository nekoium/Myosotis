import AppKit

// This entry point never requests screen access, opens windows, or uses a pasteboard.
func runOffscreen() throws {
  var bindings = Bindings()
  precondition(bindings.valid && bindings.action(18) == .pen)
  bindings.keys[0] = bindings.keys[1]
  precondition(!bindings.valid)
  let fixture = bitmap(400, 300)!
  fixture.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
  fixture.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
  fixture.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
  fixture.fill(CGRect(x: 0, y: 0, width: 400, height: 100))
  let canvas = Canvas(size: CGSize(width: 200, height: 150), scale: 2, frozen: fixture.makeImage())!
  let g = Gesture(canvas)
  var copies = 0
  var cancels = 0
  g.complete = { if $0 { copies += 1 } else { cancels += 1 } }
  func drag(_ a: CGPoint, _ b: CGPoint, _ t: Double, _ source: Source = .mouse, armed: UInt8 = 0) {
    g.down(a, source: source, time: t, armed: armed)
    g.up(b, source: source, time: t + 0.01)
  }
  func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
    let data = image.dataProvider!.data!
    return Array(
      UnsafeBufferPointer(start: CFDataGetBytePtr(data)! + image.bytesPerRow * y + x * 4, count: 3))
  }
  let a = CGPoint(x: 20, y: 30)
  let b = CGPoint(x: 360, y: 260)
  let p = CGPoint(x: 100, y: 110)
  drag(b, a, 1)
  let crop = canvas.export()!
  precondition(crop.width == 340 && crop.height == 230)
  precondition(pixel(crop, 0, 0) == [0, 255, 0] && pixel(crop, 0, 229) == [0, 0, 255])
  drag(p, p, 2, .secondary)
  precondition(pixel(canvas.export()!, 0, 0) == [255, 255, 255])
  drag(p, CGPoint(x: 250, y: 110), 3, .space)
  let coral: [UInt8] = [199, 70, 86]
  precondition(pixel(canvas.export()!, 140, 80) == coral)
  g.action(.undo)
  precondition(pixel(canvas.export()!, 140, 80) != coral)
  g.action(.redo)
  precondition(pixel(canvas.export()!, 140, 80) == coral)
  g.action(.clear)
  precondition(pixel(canvas.export()!, 140, 80) != coral)
  g.action(.undo)
  drag(a, CGPoint(x: 40, y: 50), 4, armed: g.edge(a))
  precondition(pixel(canvas.export()!, 120, 60) == coral)
  g.action(.arrow)
  drag(CGPoint(x: 90, y: 180), CGPoint(x: 240, y: 180), 5)
  precondition(pixel(canvas.export()!, 110, 130) == coral)
  g.action(.rectangle)
  drag(CGPoint(x: 90, y: 210), CGPoint(x: 260, y: 240), 6)
  precondition(pixel(canvas.export()!, 110, 160) == coral)
  g.action(.number)
  drag(p, p, 7)
  drag(p, p, 7.1)
  precondition(copies == 1 && pixel(canvas.export()!, 60, 47) != coral)
  g.toggleLock()
  drag(p, p, 8)
  drag(p, p, 8.1)
  g.action(.copy)
  g.action(.cancel)
  precondition(copies == 1 && cancels == 0 && pixel(canvas.export()!, 60, 47) == coral)
  g.action(.copy, toolbar: true)
  g.action(.cancel, toolbar: true)
  precondition(copies == 2 && cancels == 1)
  let final = canvas.export()!
  let png = encode(final, as: .png)!
  let tiff = encode(final, as: .tiff)!
  for data in [png, tiff] { precondition(NSBitmapImageRep(data: data)?.pixelsWide == 320) }
  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
    ".tmp/mac-test-" + UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let now = Date()
  let one = try savePNG(png, folder: root, date: now)
  let two = try savePNG(png, folder: root, date: now)
  let bytes = try Data(contentsOf: one)
  precondition(bytes == png && two != one && two.lastPathComponent.hasSuffix(" (2).png"))
  let blank = Canvas(size: CGSize(width: 100, height: 100), scale: 1, frozen: nil)!
  let tap = Gesture(blank)
  tap.down(a, source: .mouse, time: 0)
  tap.up(a, source: .mouse, time: 0.1)
  precondition(blank.selection == blank.bounds && ink_blank(blank.ink))
  let surface = bitmap(100, 100)!
  let start = ProcessInfo.processInfo.systemUptime
  tap.down(a, source: .stylus, time: 1, pressure: 0.4)
  for n in 1...20_000 {
    let p = CGPoint(x: 10 + n % 80, y: 10 + (n / 80) % 80)
    tap.move(p, time: 1 + Double(n) / 1000, pressure: 0.7)
    if n % 10 == 0 { precondition(blank.draw(surface, crop: blank.bounds, blank: true)) }
  }
  tap.up(CGPoint(x: 10, y: 20), source: .stylus, time: 21, pressure: 0.7)
  let incremental = encode(blank.export()!, as: .png)
  tap.action(.undo)
  tap.action(.redo)
  precondition(incremental != nil && incremental == encode(blank.export()!, as: .png))
  print("PASS: 20,000 samples / 2,000 offscreen draws and history replay in \(ProcessInfo.processInfo.systemUptime - start)s")
  print(
    "PASS: selection, 2x crop orientation, background, Natural ink, undo/redo/reset, resize, arrows, rectangles, numbered marks, lock, double tap, PNG/TIFF, exclusive saves and permission-free blank canvas"
  )
}
