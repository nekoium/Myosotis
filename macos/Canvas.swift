import AppKit
import CoreText

let coral = CGColor(srgbRed: 199 / 255, green: 70 / 255, blue: 86 / 255, alpha: 1)
let accent = NSColor(srgbRed: 88 / 255, green: 101 / 255, blue: 216 / 255, alpha: 1)

func bitmap(_ width: Int, _ height: Int) -> CGContext? {
  guard
    let c = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  else { return nil }
  c.translateBy(x: 0, y: CGFloat(height))
  c.scaleBy(x: 1, y: -1)
  return c
}

extension CGContext {
  func imageTopDown(_ image: CGImage, in rect: CGRect) {
    saveGState()
    translateBy(x: rect.minX, y: rect.maxY)
    scaleBy(x: 1, y: -1)
    draw(image, in: CGRect(origin: .zero, size: rect.size))
    restoreGState()
  }
}

func paint(
  _ target: UnsafeMutableRawPointer?, _ tool: UInt32, _ x: Float, _ y: Float,
  _ x2: Float, _ y2: Float, _ width: Float, _ end: Float, _ number: Int
) {
  let c = Unmanaged<CGContext>.fromOpaque(target!).takeUnretainedValue()
  let p = CGPoint(x: CGFloat(x), y: CGFloat(y))
  let q = CGPoint(x: CGFloat(x2), y: CGFloat(y2))
  let w = CGFloat(width)
  let scale = w / 3
  let dx = q.x - p.x
  let dy = q.y - p.y
  let length = hypot(dx, dy)
  c.setFillColor(coral)
  c.setStrokeColor(coral)
  c.setLineCap(.round)
  c.setLineJoin(.round)
  c.setLineWidth(2 * scale)
  switch tool {
  case 0:
    let a = w / 2
    let b = CGFloat(end) / 2
    func disk(_ point: CGPoint, _ radius: CGFloat) {
      c.fillEllipse(
        in: CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius))
    }
    disk(p, a)
    if length > 0 {
      let u = -dy / length
      let v = dx / length
      c.addLines(between: [
        CGPoint(x: p.x + u * a, y: p.y + v * a), CGPoint(x: q.x + u * b, y: q.y + v * b),
        CGPoint(x: q.x - u * b, y: q.y - v * b), CGPoint(x: p.x - u * a, y: p.y - v * a),
      ])
      c.fillPath()
      disk(q, b)
    }
  case 1:
    let angle = atan2(dy, dx)
    let head = min(12 * scale, length * 0.5)
    func wing(_ a: CGFloat) -> CGPoint { CGPoint(x: q.x - cos(a) * head, y: q.y - sin(a) * head) }
    c.addLines(between: [p, q])
    c.addLines(between: [wing(angle - 0.5), q, wing(angle + 0.5)])
    c.strokePath()
  case 2:
    c.stroke(CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(dx), height: abs(dy)))
  default:
    let label = NSAttributedString(
      string: String(number),
      attributes: [
        .font: NSFont.systemFont(ofSize: 14 * scale, weight: .semibold),
        .foregroundColor: NSColor.white,
      ])
    let line = CTLineCreateWithAttributedString(label)
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    let h = 24 * scale
    let badge = max(h, bounds.width + 16 * scale)
    let r = CGRect(x: p.x - badge / 2, y: p.y - h / 2, width: badge, height: h)
    c.addPath(CGPath(roundedRect: r, cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
    c.fillPath()
    c.saveGState()
    c.translateBy(x: p.x - bounds.midX, y: p.y + bounds.midY)
    c.scaleBy(x: 1, y: -1)
    c.textMatrix = .identity
    c.textPosition = .zero
    CTLineDraw(line, c)
    c.restoreGState()
  }
}

final class Canvas {
  let ink: OpaquePointer
  let scale: CGFloat
  let bounds: CGRect
  let frozen: CGImage?
  private let raster: CGContext

  init?(size: CGSize, scale: CGFloat, frozen: CGImage?) {
    let width = Int((size.width * scale).rounded())
    let height = Int((size.height * scale).rounded())
    guard let raster = bitmap(width, height),
      let ink = ink_new(Float(width), Float(height), Float(scale))
    else { return nil }
    self.raster = raster
    self.ink = ink
    self.scale = scale
    self.frozen = frozen
    bounds = CGRect(x: 0, y: 0, width: width, height: height)
  }
  deinit { ink_free(ink) }

  var selection: CGRect {
    let a = ink_area(ink)
    return CGRect(
      x: CGFloat(a.left), y: CGFloat(a.top), width: CGFloat(a.right - a.left),
      height: CGFloat(a.bottom - a.top))
  }
  func select(_ r: CGRect, blank: Bool) {
    ink_select(
      ink,
      Area(left: Float(r.minX), top: Float(r.minY), right: Float(r.maxX), bottom: Float(r.maxY)),
      blank || frozen == nil)
  }
  @discardableResult func draw(_ c: CGContext, crop: CGRect, blank: Bool) -> Bool {
    c.saveGState()
    defer { c.restoreGState() }
    c.clip(to: crop)
    if !blank, let frozen {
      c.imageTopDown(frozen, in: bounds)
    } else {
      c.setFillColor(CGColor(gray: 1, alpha: 1))
      c.fill(crop)
    }
    if ink_invalidated(ink) { raster.clear(bounds) }
    ink_flush(ink, Unmanaged.passUnretained(raster).toOpaque(), paint)
    // Don't retain a snapshot across flushes: the next segment can reuse the backing store.
    guard let base = raster.makeImage() else { return false }
    c.imageTopDown(base, in: bounds)
    ink_preview(ink, Unmanaged.passUnretained(c).toOpaque(), paint)
    return true
  }
  func export() -> CGImage? {
    let r = selection
    guard !r.isEmpty, let c = bitmap(Int(r.width), Int(r.height)) else { return nil }
    c.translateBy(x: -r.minX, y: -r.minY)
    guard draw(c, crop: r, blank: ink_blank(ink)) else { return nil }
    return c.makeImage()
  }
}
