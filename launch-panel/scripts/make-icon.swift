// 生成 1024×1024 的应用图标底图。用法：make-icon <输出.png>
import AppKit

let size = 1024
guard CommandLine.arguments.count == 2,
      let rep = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: rep)
else {
    FileHandle.standardError.write(Data("用法：make-icon <输出.png>\n".utf8))
    exit(2)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context

// macOS 图标网格：1024 画布里放 824 的圆角方块。
let plate = NSBezierPath(
    roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(
    starting: NSColor(calibratedRed: 0.20, green: 0.56, blue: 1.00, alpha: 1),
    ending: NSColor(calibratedRed: 0.10, green: 0.28, blue: 0.80, alpha: 1)
)?.draw(in: plate, angle: -90)

let configuration = NSImage.SymbolConfiguration(pointSize: 440, weight: .semibold)
    .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
if let symbol = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?
    .withSymbolConfiguration(configuration) {
    let s = symbol.size
    symbol.draw(in: NSRect(
        x: (CGFloat(size) - s.width) / 2, y: (CGFloat(size) - s.height) / 2,
        width: s.width, height: s.height))
}

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
