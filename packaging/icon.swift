import AppKit
// 图标：深底、鼠标轮廓发丝线、一块白色斜切滚轮。输出 iconset 目录。
let out = CommandLine.arguments[1]
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext; c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024); c.translateBy(x: 0, y: 1024); c.scaleBy(x: 1, y: -1)
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)); c.setFillColor(CGColor(gray: 0.07, alpha: 1)); c.fillPath()
    let p = CGMutablePath(), k: CGFloat = 5.3
    for s: CGFloat in [1, -1] {
        p.move(to: CGPoint(x: 0, y: 0))
        p.addCurve(to: CGPoint(x: s * 25.5, y: 2.6), control1: CGPoint(x: s * 9, y: -0.4), control2: CGPoint(x: s * 20, y: 0.2))
        p.addCurve(to: CGPoint(x: s * 29.6, y: 16), control1: CGPoint(x: s * 28.8, y: 4.4), control2: CGPoint(x: s * 29.8, y: 9))
        p.addCurve(to: CGPoint(x: s * 28.3, y: 54), control1: CGPoint(x: s * 29.2, y: 30), control2: CGPoint(x: s * 27.6, y: 42))
        p.addCurve(to: CGPoint(x: s * 32.15, y: 86), control1: CGPoint(x: s * 29, y: 66), control2: CGPoint(x: s * 32.15, y: 74))
        p.addCurve(to: CGPoint(x: 0, y: 120.8), control1: CGPoint(x: s * 32.15, y: 107), control2: CGPoint(x: s * 19, y: 120.8))
    }
    var t = CGAffineTransform(translationX: 512, y: 512 - 60.4 * k).scaledBy(x: k, y: k)
    c.addPath(p.copy(using: &t)!); c.setStrokeColor(CGColor(gray: 1, alpha: 0.9)); c.setLineWidth(px < 64 ? 34 : 15); c.setLineJoin(.round); c.strokePath()
    c.setStrokeColor(CGColor(gray: 1, alpha: 0.4)); c.setLineWidth(px < 64 ? 0 : 8)
    c.move(to: CGPoint(x: 512 - 27.8 * k, y: 512 - 18 * k)); c.addLine(to: CGPoint(x: 512 + 27.8 * k, y: 512 - 18 * k)); if px >= 64 { c.strokePath() } else { c.beginPath() }
    c.addLines(between: [CGPoint(x: 498, y: 262), CGPoint(x: 560, y: 262), CGPoint(x: 526, y: 382), CGPoint(x: 464, y: 382)]); c.closePath(); c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fillPath()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] { for m in [1, 2] { try! draw(s * m).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)\(m == 2 ? "@2x" : "").png")) } }
