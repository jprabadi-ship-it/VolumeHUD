// アプリのアイコンを描く（濃紺の角丸に、スピードメーター風の音量メーター）：swift scripts/make-icon.swift <出力.png>
import AppKit
let out = CommandLine.arguments[1]
let S: CGFloat = 1024
func rgb(_ h: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
// macOS のアイコン枠（1024 の中に 824 の角丸、影つき）
let r = NSRect(x: 100, y: 100, width: 824, height: 824)
let frame = NSBezierPath(roundedRect: r, xRadius: 185, yRadius: 185)
let sh = NSShadow(); sh.shadowColor = rgb(0, 0.35); sh.shadowBlurRadius = 28; sh.shadowOffset = NSSize(width: 0, height: -12)
NSGraphicsContext.saveGraphicsState(); sh.set(); rgb(0).setFill(); frame.fill(); NSGraphicsContext.restoreGraphicsState()
NSGradient(colors: [rgb(0x2A3346), rgb(0x0E121B)])!.draw(in: frame, angle: -90)
NSGraphicsContext.saveGraphicsState(); frame.addClip()

let c = NSPoint(x: 512, y: 470)
let R: CGFloat = 300
// 文字盤
NSGradient(colors: [rgb(0x1C2130), rgb(0x07090E)])!.draw(in: NSBezierPath(ovalIn: NSRect(x: c.x - R - 22, y: c.y - R - 22, width: 2 * R + 44, height: 2 * R + 44)), relativeCenterPosition: NSPoint(x: 0, y: 0.3))
// 目盛りの弧（0→100 を 225°→-45°）
func angle(_ v: CGFloat) -> CGFloat { 225 - 270 * v }
func arc(_ from: CGFloat, _ to: CGFloat, _ color: NSColor, _ w: CGFloat) {
    let p = NSBezierPath(); p.appendArc(withCenter: c, radius: R - 10, startAngle: angle(from), endAngle: angle(to), clockwise: true)
    p.lineWidth = w; p.lineCapStyle = .round; color.setStroke(); p.stroke()
}
arc(0, 1, rgb(0x2A3040), 30)
let glow = NSShadow(); glow.shadowColor = rgb(0xFFA21F, 0.8); glow.shadowBlurRadius = 30; glow.shadowOffset = .zero
NSGraphicsContext.saveGraphicsState(); glow.set(); arc(0, 0.62, rgb(0xFFA21F), 30); NSGraphicsContext.restoreGraphicsState()
arc(0.82, 1, rgb(0xD8261C), 30)
// 目盛り線
for i in 0...10 {
    let a = angle(CGFloat(i) / 10) * .pi / 180
    let r1 = R - 52, r2 = R - (i % 5 == 0 ? 110 : 85)
    let p = NSBezierPath()
    p.move(to: NSPoint(x: c.x + cos(a) * r1, y: c.y + sin(a) * r1))
    p.line(to: NSPoint(x: c.x + cos(a) * r2, y: c.y + sin(a) * r2))
    p.lineWidth = i % 5 == 0 ? 16 : 9; p.lineCapStyle = .round; rgb(0xF2F4F8).setStroke(); p.stroke()
}
// 針
let na = angle(0.62) * .pi / 180
let needle = NSBezierPath()
needle.move(to: NSPoint(x: c.x - cos(na) * 40, y: c.y - sin(na) * 40))
needle.line(to: NSPoint(x: c.x + cos(na) * (R - 70), y: c.y + sin(na) * (R - 70)))
needle.lineWidth = 22; needle.lineCapStyle = .round
let ng = NSShadow(); ng.shadowColor = rgb(0xFF3B2F, 0.7); ng.shadowBlurRadius = 24; ng.shadowOffset = .zero
NSGraphicsContext.saveGraphicsState(); ng.set(); rgb(0xFF3B2F).setStroke(); needle.stroke(); NSGraphicsContext.restoreGraphicsState()
NSGradient(colors: [rgb(0x5A6070), rgb(0x23262E)])!.draw(in: NSBezierPath(ovalIn: NSRect(x: c.x - 52, y: c.y - 52, width: 104, height: 104)), angle: -90)
// 下にスピーカーの記号
if let img = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: nil)?
    .withSymbolConfiguration(.init(pointSize: 120, weight: .bold)) {
    let tinted = NSImage(size: img.size, flipped: false) { rect in
        img.draw(in: rect); rgb(0xF2F4F8).set(); rect.fill(using: .sourceAtop); return true
    }
    let s = tinted.size
    tinted.draw(in: NSRect(x: c.x - s.width / 2, y: 175, width: s.width, height: s.height))
}
NSGraphicsContext.restoreGraphicsState()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print(out)
