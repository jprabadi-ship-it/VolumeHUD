import Foundation
import IOKit.hid

/// ダイヤルやキーボードのつまみが送る「音量を上げる／下げる」（HID の Consumer 0xE9 / 0xEA）を直接読む。
/// macOS はこの信号で音量を 1/64 ずつ動かすが、そのとき「今の音量を 1/64 に丸めて1つ進める」ので、
/// VolumeHUD が 1% に書き直した値と混ざると、音量の値からは回した向きが分からない（2026-12-23 実測）。
/// 向きはこの信号から取る。読むには入力監視の許可が要る
final class DialInput {
    /// 信号が来た順の向き（true = 上げる）と時刻。音量の変化が届いたら古い順に使う
    private(set) var pending: [(up: Bool, at: Date)] = []
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

    init() {
        let match: [String: Any] = [kIOHIDDeviceUsagePageKey: kHIDPage_Consumer, kIOHIDDeviceUsageKey: kHIDUsage_Csmr_ConsumerControl]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(manager, { ctx, _, _, value in
            let me = Unmanaged<DialInput>.fromOpaque(ctx!).takeUnretainedValue()
            let e = IOHIDValueGetElement(value)
            guard IOHIDElementGetUsagePage(e) == kHIDPage_Consumer, IOHIDValueGetIntegerValue(value) != 0 else { return }
            let usage = IOHIDElementGetUsage(e)
            guard usage == kHIDUsage_Csmr_VolumeIncrement || usage == kHIDUsage_Csmr_VolumeDecrement else { return }
            me.received(up: usage == kHIDUsage_Csmr_VolumeIncrement)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let r = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        // ほかのアプリ（Karabiner-Elements など）が独り占めしている機器があると、全体の答えは失敗になる。
        // 開けた機器からは届くので、機器ごとに開けるかを記録しておく
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        let names = devices.map { d -> String in
            let name = IOHIDDeviceGetProperty(d, kIOHIDProductKey as CFString) as? String ?? "?"
            let ok = IOHIDDeviceOpen(d, IOOptionBits(kIOHIDOptionsTypeNone))
            return "\(name)\(ok == kIOReturnSuccess ? "" : String(format: "（開けない 0x%x）", ok))"
        }
        log("ダイヤルの信号の読み取り: \(r == kIOReturnSuccess ? "開始" : String(format: "一部できません (0x%x)", r))、機器: \(names.sorted().joined(separator: "、"))")
    }

    private func received(up: Bool) {
        let now = Date()
        pending = pending.filter { now.timeIntervalSince($0.at) < 1 } + [(up, now)]
        if UserDefaults.standard.bool(forKey: "debugLog") { log("診断: ダイヤルの信号 \(up ? "上げる" : "下げる")") }
    }

    /// いちばん古い、1秒以内の信号の向きを取り出す
    func take() -> Bool? {
        let now = Date()
        pending = pending.filter { now.timeIntervalSince($0.at) < 1 }
        guard !pending.isEmpty else { return nil }
        return pending.removeFirst().up
    }
}
