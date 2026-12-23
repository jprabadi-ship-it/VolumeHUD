import AppKit
import ApplicationServices
import ServiceManagement

// 音量キーと明るさキーを macOS やほかのアプリより先に受け取り（そちらの表示は出なくなる）、
// 自分で値を変えて、決めた画面に表示を出す常駐アプリ。

enum Product {
    static let slug = "volumehud"
    static let page = URL(string: "https://volumehud.gigowat.com/")!
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
}

func log(_ s: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/VolumeHUD.log")
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let line = "\(f.string(from: Date())) \(s)\n"
    if let h = try? FileHandle(forWritingTo: url) {
        h.seekToEndOfFile()
        h.write(line.data(using: .utf8)!)
        try? h.close()
    } else {
        try? line.write(to: url, atomically: true, encoding: .utf8)
    }
}

// メディアキーの番号（IOKit の ev_keymap.h）
private let keySoundUp = 0, keySoundDown = 1, keyBrightnessUp = 2, keyBrightnessDown = 3, keyMute = 7
// F14・F15（明るさキーの代わりに使われる）
private let keyCodeF14: Int64 = 107, keyCodeF15: Int64 = 113

/// 修飾キーの組み合わせで、どう扱うかを決める。nil は「受け取らず macOS に渡す」
/// （⌥だけ＝設定を開く、⌘・⌃つき＝ほかのアプリの操作）。true は細かい刻み（⌥⇧）
private func fineStep(option: Bool, shift: Bool, command: Bool, control: Bool) -> Bool? {
    if command || control || (option && !shift) { return nil }
    return option && shift
}

private func tapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                         refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    let app = Unmanaged<AppDelegate>.fromOpaque(refcon!).takeUnretainedValue()
    let pass = Unmanaged.passUnretained(event)
    // macOS はタップを一方的に止めることがある。戻さないと止まったままになる
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = app.tap { CGEvent.tapEnable(tap: tap, enable: true) }
        log("タップが止められたので戻しました (\(type.rawValue))")
        return pass
    }
    // ふつうのキーは F14・F15 だけを見る。ほかのキーは中身を見ずにそのまま渡す
    if type == .keyDown || type == .keyUp {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        guard code == keyCodeF14 || code == keyCodeF15, app.brightnessActive else { return pass }
        let f = event.flags
        guard let fine = fineStep(option: f.contains(.maskAlternate), shift: f.contains(.maskShift),
                                  command: f.contains(.maskCommand), control: f.contains(.maskControl)) else { return pass }
        if type == .keyDown { app.handleBrightness(up: code == keyCodeF15, fine: fine) }
        return nil
    }
    guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return pass }
    let key = (ns.data1 & 0xFFFF0000) >> 16
    let flags = ns.data1 & 0xFFFF
    let down = ((flags & 0xFF00) >> 8) == 0xA
    let isRepeat = (flags & 1) == 1
    let isVolume = key == keySoundUp || key == keySoundDown || key == keyMute
    let isBrightness = (key == keyBrightnessUp || key == keyBrightnessDown) && app.brightnessActive
    guard isVolume || isBrightness else { return pass }
    let mods = ns.modifierFlags
    guard let fine = fineStep(option: mods.contains(.option), shift: mods.contains(.shift),
                              command: mods.contains(.command), control: mods.contains(.control)) else { return pass }
    if down {
        if isVolume { app.handleKey(key, fine: fine, isRepeat: isRepeat) }
        else { app.handleBrightness(up: key == keyBrightnessUp, fine: fine) }
    }
    return nil  // macOS には渡さない
}

/// メニューバーのアイコン（デジタルメーター風: 右へ行くほど高くなる棒）。
/// 色はメニューバーに合わせて自動で変わる。光っていない棒は薄く描く。
/// lit は光らせる本数（0〜5）。muted のときは全部薄くして斜線を引く
let statusIconBars = 5   // 1本 = 20%
func makeStatusIcon(lit: Int = 3, muted: Bool = false) -> NSImage {
    let size = NSSize(width: 20, height: 16)
    let img = NSImage(size: size, flipped: false) { _ in
        let count = statusIconBars
        let lit = muted ? 0 : lit
        let gap: CGFloat = 1.2, x0: CGFloat = 1, base: CGFloat = 2.5
        let w = (size.width - 2 * x0 - gap * CGFloat(count - 1)) / CGFloat(count)
        let maxH = size.height - base - 1
        for i in 0..<count {
            let h = 3 + (maxH - 3) * pow(CGFloat(i + 1) / CGFloat(count), 1.4)
            let r = NSRect(x: x0 + CGFloat(i) * (w + gap), y: base, width: w, height: h)
            NSColor.black.withAlphaComponent(i < lit ? 1 : 0.35).setFill()
            NSBezierPath(roundedRect: r, xRadius: 0.8, yRadius: 0.8).fill()
        }
        // 下の目盛りの線
        NSColor.black.setFill()
        NSBezierPath(rect: NSRect(x: x0, y: 0.5, width: size.width - 2 * x0, height: 1)).fill()
        if muted {
            // 斜線のまわりを少し抜いてから引くと、小さくても読める
            let slash = NSBezierPath()
            slash.move(to: NSPoint(x: 3, y: 1.5))
            slash.line(to: NSPoint(x: size.width - 3, y: size.height - 1))
            slash.lineCapStyle = .round
            NSGraphicsContext.current?.compositingOperation = .clear
            slash.lineWidth = 4
            slash.stroke()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setStroke()
            slash.lineWidth = 1.8
            slash.stroke()
        }
        return true
    }
    img.isTemplate = true
    return img
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var tap: CFMachPort?
    private let audio = AudioOutput()
    private lazy var dial = DialInput()
    private let hud = HUD()
    private let brightness = BrightnessControl()
    /// 明るさキーを受け取るか（設定がオンで、BetterDisplay が動いているとき）
    private(set) var brightnessActive = false
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let defaults = UserDefaults.standard
    private var retryTimer: Timer?
    private var lastShown: VolumeState?
    private var trustedFailures = 0
    private var tapSource: CFRunLoopSource?
    private var retapWork: [DispatchWorkItem] = []
    private var retakes: [Date] = []
    private var orderPausedUntil = Date.distantPast
    private var iconState: (lit: Int, muted: Bool)?
    /// 最後に表示した音量の数字と、その出力先（数字を1つずつ進めるのに使う）
    private var shownPercent: Int?
    private var shownDevice = ""
    private var tickTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["dialAsOnePercent": true, "brightnessKeys": true, "volumeSteps": 100, "checkUpdates": true])
        item.button?.image = makeStatusIcon()
        item.button?.setAccessibilityLabel("VolumeHUD")
        brightness.onAvailabilityChange = { [weak self] in self?.updateBrightnessActive() }
        updateBrightnessActive()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu

        audio.onChange = { [weak self] in self?.externalChange() }
        if defaults.bool(forKey: "dialAsOnePercent") { _ = dial }
        lastShown = audio.state()
        updateIcon(audio.state())

        if !createTap() {
            log("タップを作れませんでした。アクセシビリティの許可を求めます")
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            // 許可が出るまで、3秒おきに作り直してみる
            retryTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.retry() }
        }
        // 新しい版の確認（gigowat の Mac アプリ共通の部品。原本は ~/総合/GigowatUpdater、写しを直接直さない）
        if defaults.bool(forKey: "checkUpdates") { GigowatUpdater.shared.checkOnLaunch(slug: Product.slug) }
    }

    // MARK: 音量キー

    private func createTap() -> Bool {
        guard tap == nil else { return true }
        guard installTap() else { return false }
        log("音量キーの受け取りを始めました")
        watchForLaterTaps()
        return true
    }

    /// タップを新しく作り、うまくいったら古いほうを捨てる。
    /// キーは後から作ったタップが先に受け取るので、作り直せば先頭に戻れる
    private func installTap() -> Bool {
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: (CGEventMask(1) << 14) | (CGEventMask(1) << 10) | (CGEventMask(1) << 11), callback: tapCallback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        if let old = tap {
            CGEvent.tapEnable(tap: old, enable: false)
            if let src = tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
            CFMachPortInvalidate(old)
        }
        let src = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        tap = t
        tapSource = src
        return true
    }

    /// ほかのアプリ（BetterDisplay など）が後から起動して先にキーを取るのを防ぐ。
    /// アプリの起動とスリープ明けのたびに、少し待ってから取り直す
    private func watchForLaterTaps() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let name = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.localizedName ?? "?"
            self?.scheduleRetap("\(name) の起動")
        }
        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRetap("スリープ明け")
        }
        // ログイン直後は、通知に出ない常駐プログラムが後から動き出すこともあるので、念のため
        scheduleRetap("起動後の念押し", delays: [20, 60])
        // 起動もスリープもなしに、ほかのアプリが受け取りを作り直して前に出ることがある
        // （2026-12-14 に BetterDisplay で実際に起きた）。順番そのものを見張る
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkTapOrder() }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
    }

    /// ほかのアプリに先を越されていたら、先頭を取り返す。
    /// 相手も同じように取り返してくるときは、1分に5回で10分休む（取り合いを続けない）
    private func checkTapOrder() {
        let now = Date()
        guard tap != nil, now >= orderPausedUntil, let rival = tapAhead() else { return }
        let name = NSRunningApplication(processIdentifier: rival)?.localizedName ?? "pid \(rival)"
        retakes = retakes.filter { now.timeIntervalSince($0) < 60 } + [now]
        guard retakes.count <= 5 else {
            orderPausedUntil = now.addingTimeInterval(600)
            retakes = []
            log("\(name) と受け取りの取り合いになっているので、10分休みます")
            return
        }
        log(installTap() ? "\(name) が先に受け取っていたので、先頭を取り返しました" : "\(name) が先に受け取っていますが、取り返せませんでした")
    }

    /// 自分より先に音量キーを受け取り、止めることができるアプリ（一覧は新しく作った順。先頭に割り込む受け取りなら、受け取る順と同じ）
    private func tapAhead() -> pid_t? {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return nil }
        var list = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &list, &count) == .success else { return nil }
        let keys = list.prefix(Int(count)).filter {
            $0.enabled && $0.tapPoint == .cgSessionEventTap && $0.options == .defaultTap && $0.eventsOfInterest & (1 << 14) != 0
        }
        guard let first = keys.first, first.tappingProcess != getpid(),
              keys.contains(where: { $0.tappingProcess == getpid() }) else { return nil }
        return first.tappingProcess
    }

    private func scheduleRetap(_ reason: String, delays: [TimeInterval] = [3, 15]) {
        retapWork.forEach { $0.cancel() }
        retapWork = delays.map { d in
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.tap != nil else { return }
                if !self.installTap() { log("受け取りの取り直しに失敗しました（\(reason)）") }
                else if d == delays.last { log("受け取りを取り直しました（\(reason)）") }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + d, execute: w)
            return w
        }
    }

    private func retry() {
        if createTap() {
            retryTimer?.invalidate()
            retryTimer = nil
            return
        }
        guard AXIsProcessTrusted() else { return }
        // 許可は出ているのに作れない。許可は起動し直すまで効かないことがあるので、1回だけ起動し直す
        trustedFailures += 1
        if trustedFailures == 1 && !CommandLine.arguments.contains("--relaunched") {
            log("許可は出ているのでアプリを起動し直します")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\" --args --relaunched", Bundle.main.bundlePath]
            try? p.run()
            NSApp.terminate(nil)
        } else if trustedFailures == 2 {
            log("起動し直しても作れません。入力監視の許可も求めます")
            CGRequestListenEventAccess()
        }
    }

    /// 音量キー1回で変える段数（100 = 1%刻み、16 = 純正と同じ約6%刻み）
    private static let volumeStepChoices: [(steps: Int, label: String)] = [
        (100, "1%"), (50, "2%"), (20, "5%"), (16, "約6%（純正と同じ）"),
    ]
    private var volumeSteps: Int {
        let v = defaults.integer(forKey: "volumeSteps")
        return Self.volumeStepChoices.contains { $0.steps == v } ? v : 100
    }

    func handleKey(_ key: Int, fine: Bool, isRepeat: Bool) {
        if key == keyMute {
            if isRepeat { return }
            audio.toggleMute()
        } else {
            // ⌥⇧ を押しながらのときは、選んだ刻みにかかわらず 1%。
            // macOS 純正でも ⌥⇧＋音量キーは「細かく」なので、手がそれを覚えている（逆向きにして6%で困った）
            audio.step(up: key == keySoundUp, steps: fine ? 100 : Float(volumeSteps))
        }
        present(audio.state())
    }

    /// 明るさキー。対象は BetterDisplay の設定と同じ「マウスのある画面」
    func handleBrightness(up: Bool, fine: Bool) {
        let p = NSEvent.mouseLocation
        let name = (NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.primary)?.localizedName ?? ""
        brightness.step((up ? 1 : -1) * (fine ? 1.0 / 64 : 1.0 / 16)) { [weak self] value in
            self?.show(HUDContent(kind: .brightness, title: name, value: value ?? 0, muted: false, adjustable: value != nil))
        }
    }

    private func updateBrightnessActive() {
        brightnessActive = defaults.bool(forKey: "brightnessKeys") && brightness.available
    }

    /// キー以外（コントロールセンターやほかのアプリ）で音量が変わったとき
    private func externalChange() {
        // ダイヤル（Ulanzi など）は音量を 1/64 ずつ直接動かす。その1目盛りを1%に置き換えて、
        // メーターの数字が1目盛りごとに必ず1つずつ進むようにする（2026-12-23 本人の希望）
        if defaults.bool(forKey: "dialAsOnePercent") { audio.absorbCoarseStep(direction: dial.take()) }
        let s = audio.state()
        updateIcon(s)
        guard s != lastShown else { return }
        if defaults.bool(forKey: "showExternal") { present(s) } else { lastShown = s }
    }

    /// メニューバーのアイコンの光る本数を、今の音量に合わせる。20%ごとに1本（1〜20%で1本、81〜100%で5本、0%は0本）
    private func updateIcon(_ s: VolumeState) {
        let lit = s.volume <= 0 ? 0 : min(statusIconBars, max(1, Int((s.volume * Float(statusIconBars) - 0.001).rounded(.up))))
        let muted = s.muted || !s.adjustable
        // 読み上げ用の値は、棒の本数が変わらなくても毎回いまの値にする
        item.button?.setAccessibilityValue(muted ? "消音" : "音量 \(Int((s.volume * 100).rounded()))%")
        if let cur = iconState, cur.lit == lit, cur.muted == muted { return }
        iconState = (lit, muted)
        item.button?.image = makeStatusIcon(lit: lit, muted: muted)
    }

    private func present(_ s: VolumeState) {
        lastShown = s
        updateIcon(s)
        tickTimer?.invalidate()
        tickTimer = nil
        let content = HUDContent(kind: .volume, title: s.deviceName, value: s.volume, muted: s.muted, adjustable: s.adjustable)
        // 表示の数字は、どう変えても1つずつ進める。出力先によっては音量を粗くしか持てず
        // （SoundSource の出力は 1/64 ≒ 1.6% 刻み）、キー以外で変えると 80→81→83 と飛ぶため。
        // 大きく動いたときは、途中の数字を1つずつ目で追える間隔（1%あたり0.1秒）で出してから止める。
        // 0.03秒だと速すぎて、1.56%刻みの出力では「2つ飛んだ」としか見えなかった（2026-12-23 本人の指摘）
        if let from = shownPercent, shownDevice == s.deviceName, !s.muted, s.adjustable,
           abs(content.percent - from) > 1 {
            var cur = from
            let dir = content.percent > from ? 1 : -1
            // 大きく動いたとき（ほかのアプリで一気に変えたなど）は全体で0.6秒に収める
            let gap = min(0.1, 0.6 / Double(abs(content.percent - from)))
            tickTimer = Timer.scheduledTimer(withTimeInterval: gap, repeats: true) { [weak self] t in
                guard let self else { t.invalidate(); return }
                cur += dir
                if cur == content.percent {
                    t.invalidate()
                    self.tickTimer = nil
                    self.showVolume(content)
                } else {
                    var c = content
                    c.value = Float(cur) / 100
                    self.showVolume(c)
                }
            }
            return
        }
        showVolume(content)
    }

    private func showVolume(_ c: HUDContent) {
        shownPercent = c.muted || !c.adjustable ? nil : c.percent
        shownDevice = c.title
        // 確かめる用: `defaults write com.gigowat.volumehud debugLog -bool true` のときだけ、出した数字を記録する
        if defaults.bool(forKey: "debugLog") { log("表示した音量 \(c.percent)%\(c.muted ? "（消音）" : "")") }
        show(c)
    }

    private func show(_ c: HUDContent) {
        guard let screen = targetScreen() else { return }
        hud.show(c, on: screen, at: HUDPosition(rawValue: defaults.string(forKey: "position") ?? "") ?? .bottom,
                 skin: HUDSkin(rawValue: defaults.string(forKey: "skin") ?? "") ?? .gauge)
    }

    private func targetScreen() -> NSScreen? {
        let choice = defaults.string(forKey: "screen") ?? "main"
        if choice == "mouse" {
            let p = NSEvent.mouseLocation
            return NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.primary
        }
        // 選んだ画面が外れているときは、メインディスプレイに出す
        return NSScreen.screens.first { $0.uuid == choice } ?? NSScreen.primary
    }

    // MARK: メニュー

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if tap != nil {
            menu.addItem(withTitle: "音量キーを受け取っています", action: nil, keyEquivalent: "")
        } else {
            add(menu, "アクセシビリティの許可が必要です（設定を開く）", #selector(openAccessibility))
        }
        menu.addItem(.separator())

        let choice = defaults.string(forKey: "screen") ?? "main"
        let screens = NSMenu()
        add(screens, "メインディスプレイ", #selector(pickScreen(_:)), on: choice == "main", tag: "main")
        add(screens, "マウスのある画面", #selector(pickScreen(_:)), on: choice == "mouse", tag: "mouse")
        screens.addItem(.separator())
        for s in NSScreen.screens {
            let px = "\(Int(s.frame.width))×\(Int(s.frame.height))"
            add(screens, "\(s.localizedName)（\(px)）", #selector(pickScreen(_:)), on: choice == s.uuid, tag: s.uuid)
        }
        let screenItem = menu.addItem(withTitle: "表示する画面", action: nil, keyEquivalent: "")
        screenItem.submenu = screens

        let pos = defaults.string(forKey: "position") ?? HUDPosition.bottom.rawValue
        let positions = NSMenu()
        for p in HUDPosition.allCases {
            add(positions, p.label, #selector(pickPosition(_:)), on: pos == p.rawValue, tag: p.rawValue)
        }
        let posItem = menu.addItem(withTitle: "表示する位置", action: nil, keyEquivalent: "")
        posItem.submenu = positions

        let skin = defaults.string(forKey: "skin") ?? HUDSkin.gauge.rawValue
        let skins = NSMenu()
        for k in HUDSkin.allCases {
            add(skins, k.label, #selector(pickSkin(_:)), on: skin == k.rawValue, tag: k.rawValue)
        }
        let skinItem = menu.addItem(withTitle: "デザイン", action: nil, keyEquivalent: "")
        skinItem.submenu = skins

        let stepMenu = NSMenu()
        for c in Self.volumeStepChoices {
            add(stepMenu, c.label, #selector(pickVolumeStep(_:)), on: volumeSteps == c.steps, tag: String(c.steps))
        }
        stepMenu.addItem(.separator())
        stepMenu.addItem(withTitle: "⌥⇧＋音量キーは、いつも 1% ずつ", action: nil, keyEquivalent: "")
        let stepItem = menu.addItem(withTitle: "音量の刻み", action: nil, keyEquivalent: "")
        stepItem.submenu = stepMenu

        menu.addItem(.separator())
        if brightness.available {
            add(menu, "明るさキーも置き換える（BetterDisplay 経由）", #selector(toggleBrightness), on: defaults.bool(forKey: "brightnessKeys"))
        } else {
            menu.addItem(withTitle: "明るさキー: BetterDisplay が動いていないので受け取りません", action: nil, keyEquivalent: "")
        }
        add(menu, "キー以外で変えたときも表示", #selector(toggleExternal), on: defaults.bool(forKey: "showExternal"))
        add(menu, "ログイン時に起動", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        add(menu, "表示を試す", #selector(preview))
        menu.addItem(.separator())
        add(menu, "起動時に新しい版を確認する", #selector(toggleUpdates), on: defaults.bool(forKey: "checkUpdates"))
        add(menu, "新しい版を確認…", #selector(checkNow))
        add(menu, "VolumeHUD について（版 \(Product.version)）", #selector(openPage))
        menu.addItem(withTitle: "終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, on: Bool = false, tag: String? = nil) -> NSMenuItem {
        let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        i.target = self
        i.state = on ? .on : .off
        i.representedObject = tag
        return i
    }

    @objc private func pickScreen(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? String, forKey: "screen")
        preview()
    }

    @objc private func pickPosition(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? String, forKey: "position")
        preview()
    }

    @objc private func pickVolumeStep(_ sender: NSMenuItem) {
        if let v = Int(sender.representedObject as? String ?? "") { defaults.set(v, forKey: "volumeSteps") }
    }

    @objc private func pickSkin(_ sender: NSMenuItem) {
        defaults.set(sender.representedObject as? String, forKey: "skin")
        preview()
    }

    @objc private func toggleBrightness() {
        defaults.set(!defaults.bool(forKey: "brightnessKeys"), forKey: "brightnessKeys")
        updateBrightnessActive()
    }

    @objc private func toggleExternal() {
        defaults.set(!defaults.bool(forKey: "showExternal"), forKey: "showExternal")
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            log("ログイン時の起動を切り替えられませんでした: \(error.localizedDescription)")
        }
    }

    @objc private func preview() { present(audio.state()) }
    @objc private func toggleUpdates() { defaults.set(!defaults.bool(forKey: "checkUpdates"), forKey: "checkUpdates") }
    @MainActor @objc private func checkNow() { GigowatUpdater.shared.checkNow(slug: Product.slug) }
    @objc private func openPage() { NSWorkspace.shared.open(Product.page) }

    @objc private func openAccessibility() {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

let app = NSApplication.shared

// 見た目の確認用: VolumeHUD --snapshot <gauge|digital|simple|panel|icon> <volume|brightness> <0〜100|mute|fixed> <保存先.png>
// で、表示を画像に書き出して終わる
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 4 {
    let args = Array(CommandLine.arguments[(i + 1)...])
    let view: NSView
    if args[0] == "icon" {
        let v = NSImageView(frame: NSRect(x: 0, y: 0, width: 20, height: 16))
        let icon = args[2] == "mute" ? makeStatusIcon(muted: true) : makeStatusIcon(lit: Int(args[2]) ?? 4)
        icon.isTemplate = false
        v.image = icon
        view = v
    } else {
        let skin = HUDSkin(rawValue: args[0]) ?? .gauge
        let kind: HUDContent.Kind = args[1] == "brightness" ? .brightness : .volume
        let v = skin.makeView()
        v.set(HUDContent(kind: kind, title: kind == .volume ? "外部ヘッドフォン" : "ディスプレイ", value: (Float(args[2]) ?? 50) / 100,
                         muted: args[2] == "mute", adjustable: args[2] != "fixed"), animated: false)
        view = v
    }
    let scale = args[0] == "icon" ? 8 : 2
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[3]))
    exit(0)
}

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
