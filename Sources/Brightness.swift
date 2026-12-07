import AppKit

/// 画面の明るさ。この Mac の画面はすべて外付けで、明るさは BetterDisplay が握っているので、
/// BetterDisplay のコマンド（0.14秒ほど）に頼む。対象は BetterDisplay の設定と同じ「マウスのある画面」
final class BrightnessControl {
    private static let bundleID = "pro.betterdisplay.BetterDisplay"
    private let queue = DispatchQueue(label: "com.gigowat.volumehud.brightness")
    private var pending = 0.0   // 実行待ちの増減（キーを押し続けたときは、まとめて1回で送る）
    private var busy = false
    /// BetterDisplay が動いているか。動いていなければ、明るさキーは受け取らない
    private(set) var available = false
    var onAvailabilityChange: (() -> Void)?

    init() {
        refresh()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == Self.bundleID { self?.refresh() }
            }
        }
    }

    private func refresh() {
        available = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
        onAvailabilityChange?()
    }

    private var cli: String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID)?
            .appendingPathComponent("Contents/MacOS/BetterDisplay").path
    }

    /// 明るさを delta（-1...1）だけ変える。終わったら変更後の値（0...1）を返す。変えられない画面では nil
    func step(_ delta: Double, done: @escaping (Float?) -> Void) {
        pending += delta
        guard !busy else { return }
        run(done)
    }

    private func run(_ done: @escaping (Float?) -> Void) {
        guard let cli else { pending = 0; done(nil); return }
        let d = pending
        pending = 0
        busy = true
        queue.async {
            let out = Self.exec(cli, ["set", "get", "-displayWithMouse", "-offset", "-brightness=\(d)"])
            let value = out.flatMap { Float($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            DispatchQueue.main.async {
                self.busy = false
                done(value)
                if self.pending != 0 { self.run(done) }
            }
        }
    }

    private static func exec(_ path: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        // 返事が来ないときに待ち続けないよう、3秒で打ち切る
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return p.terminationStatus == 0 ? String(data: data, encoding: .utf8) : nil
    }
}
