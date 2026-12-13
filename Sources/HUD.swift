import AppKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    /// つなぎ直しても変わらない画面の番号
    var uuid: String {
        guard let u = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return "" }
        return CFUUIDCreateString(nil, u) as String
    }
    /// システム設定で「主ディスプレイ」にしている画面。
    /// NSScreen.main は「キー入力を受けている窓がある画面」で、操作のたびに変わるので使わない
    static var primary: NSScreen? {
        screens.first { $0.displayID == CGMainDisplayID() } ?? screens.first
    }
}

enum HUDPosition: String, CaseIterable {
    case bottom, top, topRight
    var label: String {
        switch self {
        case .bottom: return "下・中央"
        case .top: return "上・中央"
        case .topRight: return "右上"
        }
    }
}

/// 表示する中身。音量でも明るさでも同じ形にそろえる
struct HUDContent: Equatable {
    enum Kind { case volume, brightness }
    var kind: Kind
    var title: String     // 出力先や画面の名前
    var value: Float      // 0...1
    var muted: Bool
    var adjustable: Bool

    var percent: Int { Int((value * 100).rounded()) }
    var fixedMessage: String {
        kind == .volume ? "音量を変えられない出力です" : "明るさを変えられない画面です"
    }
}

protocol HUDSkinView: NSView {
    func set(_ c: HUDContent, animated: Bool)
}

enum HUDSkin: String, CaseIterable {
    case simple, gauge, digital, panel
    var label: String {
        switch self {
        case .gauge: return "スピードメーター"
        case .digital: return "デジタルメーター"
        case .simple: return "シンプル"
        case .panel: return "警告パネル"
        }
    }
    var size: NSSize {
        switch self {
        case .gauge: return NSSize(width: 240, height: 240)
        case .digital: return NSSize(width: 340, height: 150)
        case .simple: return NSSize(width: 300, height: 76)
        case .panel: return NSSize(width: 330, height: 128)
        }
    }
    func makeView() -> HUDSkinView {
        let frame = NSRect(origin: .zero, size: size)
        switch self {
        case .gauge: return GaugeView(frame: frame)
        case .digital: return DigitalView(frame: frame)
        case .simple: return SimpleView(frame: frame)
        case .panel: return PanelView(frame: frame)
        }
    }
}

private func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

private func drawText(_ s: String, font: NSFont, color: NSColor, in rect: NSRect, align: NSTextAlignment = .center) {
    let p = NSMutableParagraphStyle()
    p.alignment = align
    p.lineBreakMode = .byTruncatingTail
    let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
    let h = a.size().height
    a.draw(in: NSRect(x: rect.minX, y: rect.midY - h / 2, width: rect.width, height: h))
}

private func italic(_ f: NSFont) -> NSFont { NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }

// 7セグメントの数字。a〜g のどれを光らせるか
private let sevenSegments: [Character: String] = [
    "0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc", "5": "afgcd",
    "6": "afgecd", "7": "abc", "8": "abcdefg", "9": "abfgcd", "-": "g", " ": "",
]

private func drawDigit(_ ch: Character, at origin: NSPoint, w: CGFloat, h: CGFloat, t: CGFloat, on: NSColor, off: NSColor) {
    let L = t / 2, Rr = w - t / 2, B = t / 2, M = h / 2, T = h - t / 2, g: CGFloat = 1.2
    func hseg(_ x0: CGFloat, _ x1: CGFloat, _ y: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: x0, y: y)); p.line(to: NSPoint(x: x0 + t / 2, y: y + t / 2))
        p.line(to: NSPoint(x: x1 - t / 2, y: y + t / 2)); p.line(to: NSPoint(x: x1, y: y))
        p.line(to: NSPoint(x: x1 - t / 2, y: y - t / 2)); p.line(to: NSPoint(x: x0 + t / 2, y: y - t / 2))
        p.close()
        return p
    }
    func vseg(_ x: CGFloat, _ y0: CGFloat, _ y1: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: x, y: y0)); p.line(to: NSPoint(x: x + t / 2, y: y0 + t / 2))
        p.line(to: NSPoint(x: x + t / 2, y: y1 - t / 2)); p.line(to: NSPoint(x: x, y: y1))
        p.line(to: NSPoint(x: x - t / 2, y: y1 - t / 2)); p.line(to: NSPoint(x: x - t / 2, y: y0 + t / 2))
        p.close()
        return p
    }
    let paths: [(Character, NSBezierPath)] = [
        ("a", hseg(L + g, Rr - g, T)), ("b", vseg(Rr, M + g, T - g)), ("c", vseg(Rr, B + g, M - g)),
        ("d", hseg(L + g, Rr - g, B)), ("e", vseg(L, B + g, M - g)), ("f", vseg(L, M + g, T - g)),
        ("g", hseg(L + g, Rr - g, M)),
    ]
    let lit = sevenSegments[ch] ?? ""
    // 少し右に傾ける
    var m = AffineTransform(translationByX: origin.x, byY: origin.y)
    m.prepend(AffineTransform(m11: 1, m12: 0, m21: 0.12, m22: 1, tX: 0, tY: 0))
    for (name, path) in paths {
        path.transform(using: m)
        (lit.contains(name) ? on : off).setFill()
        path.fill()
    }
}

// MARK: - スピードメーター

/// スポーツカーのスピードメーター風の文字盤。0〜100 を針でさす
final class GaugeView: NSView, HUDSkinView {
    private var content = HUDContent(kind: .volume, title: "", value: 0, muted: false, adjustable: true)
    private var shown: CGFloat = 0    // 針がいまさしている値（0...1）
    private var target: CGFloat = 0
    private var timer: Timer?

    func set(_ c: HUDContent, animated: Bool) {
        content = c
        target = (c.adjustable && !c.muted) ? CGFloat(min(max(c.value, 0), 1)) : 0
        if !animated {
            shown = target
            needsDisplay = true
            return
        }
        needsDisplay = true
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let d = target - shown
        if abs(d) < 0.002 {
            shown = target
            timer?.invalidate()
            timer = nil
        } else {
            shown += d * 0.22
        }
        needsDisplay = true
    }

    /// 値 0...1 を角度（度）へ。左下 225° から右下 -45° まで、270° を時計回りに振る
    private func degrees(_ v: CGFloat) -> CGFloat { 225 - 270 * v }
    private func point(_ c: NSPoint, _ r: CGFloat, _ v: CGFloat) -> NSPoint {
        let a = degrees(v) * .pi / 180
        return NSPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
    }
    private func text(_ s: String, _ font: NSFont, _ color: NSColor, center: NSPoint, width: CGFloat = 200) {
        drawText(s, font: font, color: color, in: NSRect(x: center.x - width / 2, y: center.y - 20, width: width, height: 40))
    }

    override func draw(_ dirtyRect: NSRect) {
        let c = NSPoint(x: bounds.midX, y: bounds.midY)
        let R = min(bounds.width, bounds.height) / 2 - 2
        let live = content.adjustable && !content.muted
        let isVolume = content.kind == .volume
        // 音量は 80 から上をレッドゾーンにする。明るさにはレッドゾーンを付けない
        let redFrom: CGFloat = isVolume ? 0.8 : 2
        let bandColor = isVolume ? rgb(0xFFB020) : rgb(0x5AD1FF)

        // 外枠（金属の輪）と文字盤
        let bezel = NSBezierPath(ovalIn: NSRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2))
        NSGradient(colors: [rgb(0x8A8E96), rgb(0x2A2C31), rgb(0x0C0D10)])?.draw(in: bezel, angle: -90)
        let faceR = R - 5
        let face = NSBezierPath(ovalIn: NSRect(x: c.x - faceR, y: c.y - faceR, width: faceR * 2, height: faceR * 2))
        NSGradient(colors: [rgb(0x20242C), rgb(0x0B0C10), rgb(0x040506)])?.draw(in: face, relativeCenterPosition: NSPoint(x: 0, y: 0.15))

        // レッドゾーンの帯と、今の値までの帯
        let arcR = R - 11
        func arc(_ from: CGFloat, _ to: CGFloat, _ color: NSColor) {
            let p = NSBezierPath()
            p.appendArc(withCenter: c, radius: arcR, startAngle: degrees(from), endAngle: degrees(to), clockwise: true)
            p.lineWidth = 4
            color.setStroke()
            p.stroke()
        }
        arc(0, 1, rgb(0xFFFFFF, 0.08))
        if redFrom < 1 { arc(redFrom, 1, rgb(0xE0261A, 0.85)) }
        if shown > 0.004 {
            NSGraphicsContext.saveGraphicsState()
            let glow = NSShadow()
            glow.shadowColor = bandColor.withAlphaComponent(0.9)
            glow.shadowBlurRadius = 6
            glow.set()
            arc(0, min(shown, redFrom), bandColor)
            if shown > redFrom {
                glow.shadowColor = rgb(0xFF4030, 0.9)
                glow.set()
                arc(redFrom, shown, rgb(0xFF5A40))
            }
            NSGraphicsContext.restoreGraphicsState()
        }

        // 目盛り（5刻み。10刻みは長く太く）と数字（20刻み）
        let numberFont = italic(.monospacedDigitSystemFont(ofSize: 13, weight: .bold))
        for i in 0...20 {
            let v = CGFloat(i) / 20
            let major = i % 2 == 0
            let hot = v > redFrom + 0.001
            let tick = NSBezierPath()
            tick.move(to: point(c, arcR - 5, v))
            tick.line(to: point(c, arcR - (major ? 17 : 11), v))
            tick.lineWidth = major ? 2.4 : 1.2
            (hot ? rgb(0xFF4A3A) : rgb(0xFFFFFF, major ? 0.95 : 0.55)).setStroke()
            tick.stroke()
            if i % 4 == 0 {
                text("\(i * 5)", numberFont, hot ? rgb(0xFF5A48) : rgb(0xFFFFFF, 0.92), center: point(c, arcR - 31, v), width: 40)
            }
        }

        // 名前（中心の上）と、数字の表示（針の振れない下のすきま）
        text(content.title, .systemFont(ofSize: 9.5, weight: .medium), rgb(0xFFFFFF, 0.5),
             center: NSPoint(x: c.x, y: c.y + 30), width: R * 1.05)
        let readout = NSPoint(x: c.x, y: c.y - R * 0.50)
        let caption = NSPoint(x: c.x, y: c.y - R * 0.74)
        let captionFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
        if !content.adjustable {
            text("固定", .systemFont(ofSize: 22, weight: .heavy), rgb(0xFFFFFF, 0.75), center: readout)
            text(content.fixedMessage, .systemFont(ofSize: 8.5, weight: .medium), rgb(0xFFFFFF, 0.55), center: caption, width: R * 1.1)
        } else if content.muted {
            text("MUTE", italic(.systemFont(ofSize: 22, weight: .heavy)), rgb(0xFF4A3A), center: readout)
            text("消音", captionFont, rgb(0xFFFFFF, 0.5), center: caption)
        } else {
            text("\(content.percent)", italic(.monospacedDigitSystemFont(ofSize: 34, weight: .heavy)), .white, center: readout)
            text(isVolume ? "VOL %" : "BRIGHT %", captionFont, rgb(0xFFFFFF, 0.5), center: caption)
        }

        // 針（根元が太く、先が細い。後ろに短い尻尾）
        NSGraphicsContext.saveGraphicsState()
        let needleGlow = NSShadow()
        needleGlow.shadowColor = rgb(0xFF2A10, live ? 0.85 : 0.3)
        needleGlow.shadowBlurRadius = 7
        needleGlow.set()
        let a = degrees(shown) * .pi / 180
        let dir = NSPoint(x: cos(a), y: sin(a)), side = NSPoint(x: -sin(a), y: cos(a))
        func at(_ along: CGFloat, _ across: CGFloat) -> NSPoint {
            NSPoint(x: c.x + dir.x * along + side.x * across, y: c.y + dir.y * along + side.y * across)
        }
        let needle = NSBezierPath()
        needle.move(to: at(-20, 3.2))
        needle.line(to: at(arcR - 8, 0.9))
        needle.line(to: at(arcR - 8, -0.9))
        needle.line(to: at(-20, -3.2))
        needle.close()
        (live ? rgb(0xFF3B1F) : rgb(0x8A3A30)).setFill()
        needle.fill()
        NSGraphicsContext.restoreGraphicsState()

        // 針の軸のふた
        let capR: CGFloat = 12
        let cap = NSBezierPath(ovalIn: NSRect(x: c.x - capR, y: c.y - capR, width: capR * 2, height: capR * 2))
        NSGradient(colors: [rgb(0x4A4E56), rgb(0x0E0F12)])?.draw(in: cap, angle: -90)
        rgb(0x9A9EA6, 0.8).setStroke()
        cap.lineWidth = 1
        cap.stroke()

        // ガラスの映り込み
        NSGraphicsContext.saveGraphicsState()
        face.addClip()
        let shine = NSBezierPath(ovalIn: NSRect(x: c.x - faceR * 1.1, y: c.y + faceR * 0.25, width: faceR * 2.2, height: faceR * 1.5))
        NSGradient(colors: [rgb(0xFFFFFF, 0.0), rgb(0xFFFFFF, 0.09)])?.draw(in: shine, angle: 90)
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - デジタルメーター

/// デジタル式のメーター。棒が右へ行くほど高くなり、今の値のところまで光る
final class DigitalView: NSView, HUDSkinView {
    private var content = HUDContent(kind: .volume, title: "", value: 0, muted: false, adjustable: true)
    private var shown: CGFloat = 0    // いま光っている位置（0...1）
    private var target: CGFloat = 0
    private var timer: Timer?
    private let bars = 100   // 1本 = 1%

    func set(_ c: HUDContent, animated: Bool) {
        content = c
        target = (c.adjustable && !c.muted) ? CGFloat(min(max(c.value, 0), 1)) : 0
        needsDisplay = true
        if !animated {
            shown = target
            return
        }
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let d = target - shown
        if abs(d) < 0.004 {
            shown = target
            timer?.invalidate()
            timer = nil
        } else {
            shown += d * 0.3
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let W = bounds.width, H = bounds.height
        let isVolume = content.kind == .volume
        let live = content.adjustable && !content.muted

        // 板
        let plate = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 14, yRadius: 14)
        NSGradient(colors: [rgb(0x12161C, 0.96), rgb(0x05070A, 0.96)])?.draw(in: plate, angle: -90)
        rgb(0x3A414C).setStroke()
        plate.lineWidth = 1.5
        plate.stroke()

        // 棒。左は低く、右へ行くほど高い。色は 緑→黄→赤（明るさは水色→白）
        let x0: CGFloat = 18, base: CGFloat = 32
        let cell = (W - 36) / CGFloat(bars)
        let maxH = H - base - 14
        let lit = Int((shown * CGFloat(bars)).rounded())
        func color(_ i: Int) -> NSColor {
            let f = CGFloat(i) / CGFloat(bars)
            if !isVolume { return f >= 0.8 ? rgb(0xE8F8FF) : rgb(0x5AD1FF) }
            return f >= 0.8 ? rgb(0xFF3B2F) : (f >= 0.6 ? rgb(0xFFD23D) : rgb(0x3DFF7A))
        }
        func bar(_ i: Int) -> NSBezierPath {
            let h = 9 + (maxH - 9) * pow(CGFloat(i + 1) / CGFloat(bars), 1.7)
            return NSBezierPath(roundedRect: NSRect(x: x0 + CGFloat(i) * cell, y: base, width: cell - 1.0, height: h),
                                xRadius: 0.6, yRadius: 0.6)
        }
        // 100本あるので、同じ色の棒を1つにまとめてから塗る（光の影を1本ずつ付けると重い）
        func fillGroups(_ range: Range<Int>, alpha: CGFloat, glow: Bool) {
            var groups: [(NSColor, NSBezierPath)] = []
            for i in range {
                let c = color(i)
                if let last = groups.last, last.0 == c { last.1.append(bar(i)) } else { groups.append((c, bar(i))) }
            }
            for (c, path) in groups {
                NSGraphicsContext.saveGraphicsState()
                if glow {
                    let g = NSShadow()
                    g.shadowBlurRadius = 7
                    g.shadowColor = c.withAlphaComponent(0.8)
                    g.set()
                }
                c.withAlphaComponent(alpha).setFill()
                path.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        fillGroups(lit..<bars, alpha: 0.13, glow: false)
        NSGraphicsContext.saveGraphicsState()
        fillGroups(0..<lit, alpha: 1, glow: true)
        NSGraphicsContext.restoreGraphicsState()
        rgb(0xFFFFFF, 0.25).setFill()
        NSBezierPath(rect: NSRect(x: x0, y: base - 5, width: W - 36 - 3.2, height: 1)).fill()

        // 数字（棒が低い左上のあきに置く）
        let numberColor = live ? rgb(0xEAF6FF) : rgb(0xFF4A3A)
        let str = live ? String(format: "%3d", content.percent) : "---"
        NSGraphicsContext.saveGraphicsState()
        let numberGlow = NSShadow()
        numberGlow.shadowColor = numberColor.withAlphaComponent(0.6)
        numberGlow.shadowBlurRadius = 6
        numberGlow.set()
        for (i, ch) in str.enumerated() {
            drawDigit(ch, at: NSPoint(x: 20 + CGFloat(i) * 33, y: H - 14 - 42), w: 26, h: 42, t: 5.5,
                      on: numberColor, off: rgb(0xFFFFFF, 0.06))
        }
        NSGraphicsContext.restoreGraphicsState()
        drawText(isVolume ? "VOL %" : "BRIGHT %", font: .systemFont(ofSize: 9, weight: .bold), color: rgb(0xFFFFFF, 0.55),
                 in: NSRect(x: 126, y: H - 56, width: 70, height: 12), align: .left)

        // 下の行: 名前と状態
        let status: String
        if !content.adjustable { status = content.fixedMessage }
        else if content.muted { status = "MUTE 消音" }
        else { status = "" }
        drawText(content.title, font: .systemFont(ofSize: 9.5, weight: .medium), color: rgb(0xFFFFFF, 0.55),
                 in: NSRect(x: 18, y: 8, width: status.isEmpty ? W - 36 : W / 2 - 22, height: 14), align: .left)
        if !status.isEmpty {
            drawText(status, font: .systemFont(ofSize: 9.5, weight: .bold), color: rgb(0xFF4A3A),
                     in: NSRect(x: W / 2, y: 8, width: W / 2 - 18, height: 14), align: .right)
        }
    }
}

// MARK: - シンプル

/// 最初の見た目。すりガラスの横長の板に、アイコン・バー・数字
final class SimpleView: NSView, HUDSkinView {
    private var content = HUDContent(kind: .volume, title: "", value: 0, muted: false, adjustable: true)

    override init(frame: NSRect) {
        super.init(frame: frame)
        let fx = NSVisualEffectView(frame: bounds)
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.appearance = NSAppearance(named: .vibrantDark)
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 18
        fx.layer?.masksToBounds = true
        addSubview(fx)
        // 中身は、すりガラスの上に重ねた透明のビューに描く
        let face = SimpleFace(frame: bounds)
        face.owner = self
        addSubview(face)
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ c: HUDContent, animated: Bool) {
        content = c
        subviews.last?.needsDisplay = true
    }

    private final class SimpleFace: NSView {
        weak var owner: SimpleView?
        override func draw(_ dirtyRect: NSRect) {
            guard let c = owner?.content else { return }
            // すりガラスだけだと明るい背景で文字が読みにくいので、黒を重ねる
            rgb(0x000000, 0.42).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 18, yRadius: 18).fill()

            drawText(c.title, font: .systemFont(ofSize: 11, weight: .medium), color: rgb(0xFFFFFF, 0.7),
                     in: NSRect(x: 18, y: 48, width: bounds.width - 36, height: 16), align: .left)

            let symbol: String
            if c.kind == .brightness {
                symbol = c.value < 0.34 ? "sun.min.fill" : "sun.max.fill"
            } else if !c.adjustable || c.muted || c.value <= 0 {
                symbol = "speaker.slash.fill"
            } else if c.value < 0.34 { symbol = "speaker.wave.1.fill" }
            else if c.value < 0.67 { symbol = "speaker.wave.2.fill" }
            else { symbol = "speaker.wave.3.fill" }
            let config = NSImage.SymbolConfiguration(pointSize: 19, weight: .medium)
                .applying(.init(paletteColors: [.white]))
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                img.draw(in: NSRect(x: 16, y: 26 - img.size.height / 2, width: img.size.width, height: img.size.height))
            }

            guard c.adjustable else {
                drawText(c.fixedMessage, font: .systemFont(ofSize: 12), color: .white,
                         in: NSRect(x: 56, y: 17, width: bounds.width - 72, height: 18), align: .left)
                return
            }
            let bar = NSRect(x: 56, y: 23, width: 176, height: 6)
            rgb(0xFFFFFF, 0.22).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
            if c.value > 0 {
                var f = bar
                f.size.width = max(bar.height, bar.width * CGFloat(min(c.value, 1)))
                rgb(0xFFFFFF, c.muted ? 0.4 : 0.95).setFill()
                NSBezierPath(roundedRect: f, xRadius: 3, yRadius: 3).fill()
            }
            drawText(c.muted ? "消音" : "\(c.percent)%", font: .monospacedDigitSystemFont(ofSize: 15, weight: .semibold),
                     color: .white, in: NSRect(x: 236, y: 16, width: 48, height: 20), align: .right)
        }
    }
}

// MARK: - 警告パネル

/// 橙色のデジタル数字と警告表示の計器パネル。値が高い音量や消音のときは赤に変わる
final class PanelView: NSView, HUDSkinView {
    private var content = HUDContent(kind: .volume, title: "", value: 0, muted: false, adjustable: true)

    func set(_ c: HUDContent, animated: Bool) {
        content = c
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let W = bounds.width, H = bounds.height
        let isVolume = content.kind == .volume
        let orange = rgb(0xFF9B1A), red = rgb(0xFF2D1F)
        // 80%までは正常、81%から警告（本人の希望。80%ちょうどで赤くしない）
        let danger = content.adjustable && (content.muted || (isVolume && content.percent > 80))
        let main = danger ? red : orange
        let mincho = { (size: CGFloat) in NSFont(name: "HiraMinProN-W6", size: size) ?? .boldSystemFont(ofSize: size) }

        // 板（左上と右下の角を斜めに落とす）
        let cut: CGFloat = 16
        let plate = NSBezierPath()
        plate.move(to: NSPoint(x: 1, y: 1)); plate.line(to: NSPoint(x: W - cut, y: 1))
        plate.line(to: NSPoint(x: W - 1, y: cut)); plate.line(to: NSPoint(x: W - 1, y: H - 1))
        plate.line(to: NSPoint(x: cut, y: H - 1)); plate.line(to: NSPoint(x: 1, y: H - cut))
        plate.close()
        rgb(0x0A0605, 0.94).setFill()
        plate.fill()
        main.setStroke()
        plate.lineWidth = 2
        plate.stroke()

        // 左の警告の縞
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 9, y: 10, width: 12, height: H - 30)).addClip()
        main.setStroke()
        var y: CGFloat = -10
        while y < H {
            let s = NSBezierPath()
            s.move(to: NSPoint(x: 4, y: y)); s.line(to: NSPoint(x: 26, y: y + 18))
            s.lineWidth = 5
            s.stroke()
            y += 12
        }
        NSGraphicsContext.restoreGraphicsState()

        // 見出しと名前
        drawText(isVolume ? "音量" : "輝度", font: mincho(21), color: main,
                 in: NSRect(x: 32, y: H - 38, width: 60, height: 28), align: .left)
        drawText(isVolume ? "SOUND OUTPUT LEVEL" : "DISPLAY LUMINANCE", font: .monospacedSystemFont(ofSize: 7.5, weight: .bold),
                 color: main.withAlphaComponent(0.8), in: NSRect(x: 84, y: H - 37, width: 110, height: 12), align: .left)
        main.withAlphaComponent(0.6).setFill()
        NSBezierPath(rect: NSRect(x: 84, y: H - 23, width: 98, height: 1.5)).fill()
        drawText(content.title, font: .systemFont(ofSize: 9, weight: .semibold), color: main.withAlphaComponent(0.75),
                 in: NSRect(x: 196, y: H - 34, width: W - 196 - 12, height: 14), align: .right)

        // 7セグメントの数字（3けた）
        let showNumber = content.adjustable && !content.muted
        let str = showNumber ? String(format: "%03d", content.percent) : "---"
        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow()
        glow.shadowColor = main.withAlphaComponent(0.75)
        glow.shadowBlurRadius = 9
        glow.set()
        for (i, ch) in str.enumerated() {
            drawDigit(ch, at: NSPoint(x: 34 + CGFloat(i) * 44, y: 30), w: 34, h: 54, t: 7,
                  on: main, off: main.withAlphaComponent(0.10))
        }
        NSGraphicsContext.restoreGraphicsState()
        drawText("%", font: italic(.systemFont(ofSize: 22, weight: .heavy)), color: main,
                 in: NSRect(x: 168, y: 28, width: 30, height: 28), align: .left)

        // 右の状態の札
        let label: String
        if !content.adjustable { label = "固定" }
        else if content.muted { label = "消音" }
        else if danger { label = "警告" }
        else { label = "正常" }
        let tag = NSRect(x: W - 108, y: 42, width: 92, height: 36)
        if danger {
            main.setFill()
            NSBezierPath(rect: tag).fill()
            drawText(label, font: mincho(22), color: .black, in: tag)
        } else {
            main.setStroke()
            let frame = NSBezierPath(rect: tag.insetBy(dx: 1, dy: 1))
            frame.lineWidth = 1.5
            frame.stroke()
            drawText(label, font: mincho(21), color: main, in: tag)
        }
        if !content.adjustable {
            drawText(content.fixedMessage, font: .systemFont(ofSize: 8, weight: .medium), color: main.withAlphaComponent(0.8),
                     in: NSRect(x: W - 150, y: 28, width: 138, height: 12), align: .right)
        }

        // 下の目盛りの帯（100個 = 1%ずつ）
        let n = 100, x0: CGFloat = 34, x1 = W - 22
        let cell = (x1 - x0) / CGFloat(n)
        let lit = showNumber ? Int((content.value * Float(n)).rounded()) : 0
        // 同じ色の目盛りを1つにまとめて塗る
        var paths: [Int: NSBezierPath] = [:]   // 0:橙・点灯 1:橙・消灯 2:赤・点灯 3:赤・消灯
        for i in 0..<n {
            let hot = isVolume && Float(i) >= Float(n) * 0.8
            let key = (hot ? 2 : 0) + (i < lit ? 0 : 1)
            // NSBezierPath はクラスなので、辞書の default 付きの添字では辞書に入らない。先に入れてから足す
            let path = paths[key] ?? NSBezierPath()
            paths[key] = path
            path.appendRect(NSRect(x: x0 + CGFloat(i) * cell, y: 12, width: cell - 0.9, height: 9))
        }
        for (key, path) in paths {
            let color = key >= 2 ? red : orange
            (key % 2 == 0 ? color : color.withAlphaComponent(0.16)).setFill()
            path.fill()
        }
    }
}

// MARK: - 表示の窓

/// 決めた画面の決めた位置に表示を出し、少しして消える
final class HUD {
    private var panel = HUD.makePanel()
    /// 表示中か（消え始めてから消えきるまでも含む）
    private var showing = false
    private var skin: HUDSkin?
    private var view: HUDSkinView?
    private var hideTimer: Timer?
    private var checkWork: DispatchWorkItem?

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 240),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // フルスクリーンのアプリやほかの最前面の窓より上に出す
        panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return panel
    }

    /// 窓だけを新しくする（中身の絵はそのまま移す）
    private func replacePanel() {
        let frame = panel.frame
        panel.contentView = nil
        panel.close()
        panel = HUD.makePanel()
        panel.setFrame(frame, display: false)
        if let view { panel.contentView = view }
    }

    /// 出した窓が本当に画面に出ているかを macOS に聞く。出ていなければ1回だけ窓を作り直し、結果を記録する
    private func scheduleCheck() {
        checkWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.showing, !self.isOnScreen else { return }
            self.replacePanel()
            self.panel.alphaValue = 1
            self.panel.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                log("表示が画面に出ていなかったので窓を作り直しました（\(self.isOnScreen ? "出ました" : "まだ出ていません")）")
            }
        }
        checkWork = w
        // macOS の答えは実際の出入りより約0.3秒遅れるので、それより後に見る
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    private var isOnScreen: Bool {
        let id = CGWindowID(panel.windowNumber)
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]]
        return info?.first?[kCGWindowIsOnscreen as String] as? Bool ?? false
    }

    func show(_ c: HUDContent, on screen: NSScreen, at position: HUDPosition, skin newSkin: HUDSkin) {
        let size = newSkin.size
        // 出すたびに窓を作り直す。使い回すと、何かのきっかけで（未特定。Dock の起動し直しでは起きない）「すべてのデスクトップに出る」設定が外れ、
        // 1つのデスクトップに固定されて見えなくなることがある（2026-12-13 に実際に起きた）
        if !showing {
            replacePanel()
            showing = true
            scheduleCheck()
        }
        if skin != newSkin || view == nil {
            skin = newSkin
            let v = newSkin.makeView()
            view = v
            panel.setContentSize(size)
            panel.contentView = v
            panel.invalidateShadow()
        }
        view?.set(c, animated: true)

        let vf = screen.visibleFrame
        var origin = NSPoint(x: vf.midX - size.width / 2, y: vf.minY + 90)
        switch position {
        case .bottom: break
        case .top: origin.y = vf.maxY - size.height - 24
        case .topRight: origin = NSPoint(x: vf.maxX - size.width - 16, y: vf.maxY - size.height - 12)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: false) { [weak self] _ in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                self.panel.animator().alphaValue = 0
            }, completionHandler: {
                if self.panel.alphaValue == 0 {
                    self.panel.orderOut(nil)
                    self.showing = false
                }
            })
        }
    }
}
