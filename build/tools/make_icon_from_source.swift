import AppKit
import CoreGraphics

// 把源图裁成 macOS 规范图标：1024 画布 + 824 圆角实体 + 100 边距
let src = CommandLine.arguments[1]
let dst = CommandLine.arguments[2]

guard let image = NSImage(contentsOfFile: src),
      let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    FileHandle.standardError.write("无法读取源图\n".data(using: .utf8)!)
    exit(1)
}

let S: CGFloat = 1024
let inset: CGFloat = 100
let body: CGFloat = S - inset * 2
let radius: CGFloat = 185

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let gctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = gctx
let ctx = gctx.cgContext

let rect = CGRect(x: inset, y: inset, width: body, height: body)
ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
ctx.clip()

ctx.interpolationQuality = .high
ctx.draw(cg, in: rect)

NSGraphicsContext.restoreGraphicsState()

let png = rep.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: dst))
print("macOS 图标已生成：\(dst)")
