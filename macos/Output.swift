import AppKit
import ImageIO
import UniformTypeIdentifiers

func encode(_ image: CGImage, as type: UTType) -> Data? {
  let data = NSMutableData()
  guard let output = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
  else { return nil }
  CGImageDestinationAddImage(output, image, nil)
  return CGImageDestinationFinalize(output) ? data as Data : nil
}

func savePNG(_ data: Data, folder: URL, date: Date) throws -> URL {
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.dateFormat = "yyyy-MM-dd HHmmss"
  let name = "Screenshot " + formatter.string(from: date)
  // Link a complete file into place without ever replacing an existing screenshot.
  let temporary = folder.appendingPathComponent(".Myosotis-" + UUID().uuidString)
  try data.write(to: temporary, options: .withoutOverwriting)
  defer { try? FileManager.default.removeItem(at: temporary) }
  for n in 1...10000 {
    let file = folder.appendingPathComponent(name + (n == 1 ? "" : " (\(n))") + ".png")
    do {
      try FileManager.default.linkItem(at: temporary, to: file)
      return file
    } catch CocoaError.fileWriteFileExists { continue }
  }
  throw CocoaError(.fileWriteFileExists)
}

final class Output: NSObject, NSPasteboardItemDataProvider {
  static let jobs = DispatchGroup()
  private let queue = DispatchQueue(label: "org.myosotis.output")
  private let image: CGImage
  private var png: Data?
  var relinquished: (() -> Void)?
  func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) { relinquished?() }
  init(_ image: CGImage) { self.image = image }
  private func encodedPNG() -> Data? {
    if png == nil { png = encode(image, as: .png) }
    return png
  }
  func publish(to board: NSPasteboard) -> Bool {
    let item = NSPasteboardItem()
    guard item.setDataProvider(self, forTypes: [.png, .tiff]) else { return false }
    board.clearContents()
    return board.writeObjects([item])
  }
  static func screenshots() throws -> URL {
    let pictures = try FileManager.default.url(
      for: .picturesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    return pictures.appendingPathComponent("Screenshots")
  }
  func prepare(saveTo folder: (() throws -> URL)?, onFailure: @escaping () -> Void) {
    let date = Date()
    queue.async(group: Self.jobs) { [self] in
      let data = encodedPNG()
      guard let folder else { return }
      do {
        guard let data else { throw CocoaError(.fileWriteUnknown) }
        _ = try savePNG(data, folder: folder(), date: date)
      } catch {
        onFailure()
      }
    }
  }
  func pasteboard(
    _ pasteboard: NSPasteboard?, item: NSPasteboardItem,
    provideDataForType type: NSPasteboard.PasteboardType
  ) {
    let data = queue.sync { type == .png ? encodedPNG() : encode(image, as: .tiff) }
    if let data { item.setData(data, forType: type) }
  }
}
