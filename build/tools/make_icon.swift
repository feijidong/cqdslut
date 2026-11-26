import AppKit
import CoreGraphics

// 生成 1024×1024 应用图标：等轴测 LUT 立方体 + 渐变底色
let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let gctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = gctx
let ctx = gctx.cgContext

// 圆角矩形（macOS 图标规范：824 见方，圆角 185，居中）
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: S - inset * 2, height: S - inset * 2)
let bgPath = CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.addPath(bgPath)
ctx.clip()

let colors = [
    NSColor(srgbRed: 0.13, green: 0.16, blue: 0.42, alpha: 1).cgColor,
    NSColor(srgbRed: 0.35, green: 0.20, blue: 0.72, alpha: 1).cgColor,
    NSColor(srgbRed: 0.10, green: 0.58, blue: 0.80, alpha: 1).cgColor
] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                          locations: [0.0, 0.55, 1.0])!
ctx.drawLinearGradient(gradient,
                       start: CGPoint(x: rect.minX, y: rect.maxY),
                       end: CGPoint(x: rect.maxX, y: rect.minY),
                       options: [])

// 顶部柔光
ctx.setFillColor(NSColor.white.withAlphaComponent(0.10).cgColor)
ctx.fillEllipse(in: CGRect(x: rect.minX - 60, y: rect.maxY - 340, width: 700, height: 520))

// ---- 等轴测立方体 ----
let cx = S / 2
let cy = S / 2 - 10
let w: CGFloat = 215      // 半宽
let h: CGFloat = 122      // 顶面高度

let top      = CGPoint(x: cx, y: cy + h * 2)
let left     = CGPoint(x: cx - w, y: cy + h)
let center   = CGPoint(x: cx, y: cy)
let right    = CGPoint(x: cx + w, y: cy + h)
let bottomL  = CGPoint(x: cx - w, y: cy - h)
let bottomC  = CGPoint(x: cx, y: cy - h * 2)
let bottomR  = CGPoint(x: cx + w, y: cy - h)

func poly(_ pts: [CGPoint]) -> CGPath {
    let p = CGMutablePath()
    p.move(to: pts[0])
    for pt in pts.dropFirst() { p.addLine(to: pt) }
    p.closeSubpath()
    return p
}

// 三个面：不同色的半透明填充，象征色彩映射
let faces: [(CGPath, NSColor)] = [
    (poly([top, right, center, left]),       NSColor(srgbRed: 0.30, green: 0.95, blue: 0.85, alpha: 0.55)),
    (poly([left, center, bottomC, bottomL]), NSColor(srgbRed: 0.95, green: 0.35, blue: 0.55, alpha: 0.50)),
    (poly([right, bottomR, bottomC, center]),NSColor(srgbRed: 0.98, green: 0.80, blue: 0.25, alpha: 0.50)),
]
for (path, color) in faces {
    ctx.addPath(path)
    ctx.setFillColor(color.cgColor)
    ctx.fillPath()
}

// 白色描边
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
ctx.setLineWidth(9)
ctx.setLineJoin(.round)
for (path, _) in faces {
    ctx.addPath(path)
    ctx.strokePath()
}

// 内部网格线，强化「3D LUT」的观感
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.40).cgColor)
ctx.setLineWidth(4)
for i in 1..<4 {
    let t = CGFloat(i) / 4.0
    // 顶面纵向
    let a = CGPoint(x: top.x + (left.x - top.x) * t, y: top.y + (left.y - top.y) * t)
    let b = CGPoint(x: right.x + (center.x - right.x) * t, y: right.y + (center.y - right.y) * t)
    ctx.move(to: a); ctx.addLine(to: b)
    // 顶面横向
    let c = CGPoint(x: top.x + (right.x - top.x) * t, y: top.y + (right.y - top.y) * t)
    let d = CGPoint(x: left.x + (center.x - left.x) * t, y: left.y + (center.y - left.y) * t)
    ctx.move(to: c); ctx.addLine(to: d)
    // 左面竖线
    let e = CGPoint(x: left.x + (center.x - left.x) * t, y: left.y + (center.y - left.y) * t)
    let f = CGPoint(x: bottomL.x + (bottomC.x - bottomL.x) * t, y: bottomL.y + (bottomC.y - bottomL.y) * t)
    ctx.move(to: e); ctx.addLine(to: f)
    // 右面竖线
    let g2 = CGPoint(x: center.x + (right.x - center.x) * t, y: center.y + (right.y - center.y) * t)
    let h2 = CGPoint(x: bottomC.x + (bottomR.x - bottomC.x) * t, y: bottomC.y + (bottomR.y - bottomC.y) * t)
    ctx.move(to: g2); ctx.addLine(to: h2)
}
ctx.strokePath()

NSGraphicsContext.restoreGraphicsState()

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let png = rep.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
