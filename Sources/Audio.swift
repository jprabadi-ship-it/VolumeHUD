import CoreAudio
import Foundation

/// 今の出力先の音量の様子
struct VolumeState: Equatable {
    var deviceName: String
    var volume: Float   // 0...1
    var muted: Bool
    var adjustable: Bool  // Mac から音量を変えられる出力か
}

/// 既定の出力先の音量を読み書きし、変化を知らせる
final class AudioOutput {
    var onChange: (() -> Void)?

    private var watched: [(AudioObjectID, AudioObjectPropertyAddress)] = []
    private lazy var block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onChange?() }
    /// ミュートの項目を持たない出力で、ミュート前の音量を覚えておく
    private var softMuteRestore: Float?
    /// キーで合わせた「ねらいの音量」（表示に使う）と、そのとき機器が返した値。
    /// 機器は音量を自分の刻み（Shanling UA4 は 0.5dB）に丸めるので、0.53 と書いても 0.5248 が返る。
    /// 表示は機器の値ではなく、ねらいの値で出す。機器の値がほかから変わったら、ねらいは捨てる
    private var intended: (device: AudioObjectID, value: Float, readback: Float)?

    init() {
        var a = Self.addr(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { [weak self] _, _ in
            self?.softMuteRestore = nil
            self?.intended = nil
            self?.rewatch()
            self?.onChange?()
        }
        rewatch()
    }

    // MARK: 読み取り

    func state() -> VolumeState {
        let dev = device()
        let vol = displayedVolume(dev, actual: readVolume(dev) ?? 0)
        let muted = readMute(dev) ?? (softMuteRestore != nil && vol == 0)
        return VolumeState(deviceName: name(dev), volume: vol, muted: muted,
                           adjustable: !settableVolumeElements(dev).isEmpty)
    }

    /// 表示に使う音量。キーで合わせた直後から機器の値が動いていなければ、ねらいの値を返す
    private func displayedVolume(_ dev: AudioObjectID, actual: Float) -> Float {
        guard let i = intended, i.device == dev else { return actual }
        if abs(actual - i.readback) < 0.0005 { return i.value }
        intended = nil   // ほか（コントロールセンターなど）で変えられた
        return actual
    }

    // MARK: 操作

    /// 音量を1段上げ下げする。steps は全体を何段に分けるか（純正は16、1%刻みは100）
    func step(up: Bool, steps: Float) {
        let dev = device()
        guard !settableVolumeElements(dev).isEmpty else { return }
        let actual = readVolume(dev) ?? 0
        var cur = displayedVolume(dev, actual: actual)
        if let restore = softMuteRestore, cur == 0 { cur = restore }
        softMuteRestore = nil
        if readMute(dev) == true { setMute(dev, false) }
        // 次の刻みを決める。ねらいの値があればそれは刻みにのっているのでそのまま、
        // 機器の値から始めるときは、丸めを見込んで「いちばん近い刻み」にそろえてから1つ進める
        let base = (cur * steps).rounded()
        let n = min(max(up ? base + 1 : base - 1, 0), steps)
        let target = n / steps
        setVolume(dev, target)
        var readback = readVolume(dev) ?? target
        // 機器の刻みが粗いと、書いても値が変わらないことがある（0.52 も 0.53 も 0.5248 になる）。
        // そのときは押した向きに少しずつ足して、機器の次の刻みまで動かす。表示はねらいの値のまま
        if (up && readback <= actual + 0.0001 && target > actual) || (!up && readback >= actual - 0.0001 && target < actual) {
            for extra in [Float(0.003), 0.006, 0.01, 0.015] {
                setVolume(dev, min(max(target + (up ? extra : -extra), 0), 1))
                readback = readVolume(dev) ?? readback
                if up ? readback > actual + 0.0001 : readback < actual - 0.0001 { break }
            }
        }
        intended = (dev, target, readback)
    }

    func toggleMute() {
        let dev = device()
        if let m = readMute(dev), setMute(dev, !m) { return }
        // ミュートの項目が無い出力は、音量0で代える
        guard !settableVolumeElements(dev).isEmpty else { return }
        let cur = readVolume(dev) ?? 0
        if let restore = softMuteRestore, cur == 0 {
            softMuteRestore = nil
            setVolume(dev, restore)
            intended = (dev, restore, readVolume(dev) ?? restore)
        } else if cur > 0 {
            softMuteRestore = displayedVolume(dev, actual: cur)
            intended = nil
            setVolume(dev, 0)
        }
    }

    // MARK: CoreAudio

    private static func addr(_ sel: AudioObjectPropertySelector,
                             _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput,
                             _ element: UInt32 = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: element)
    }

    private func get<T>(_ obj: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var a = address
        var v = initial
        var size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(obj, &a) else { return nil }
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    private func settable(_ obj: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var a = address
        var s: DarwinBoolean = false
        return AudioObjectHasProperty(obj, &a)
            && AudioObjectIsPropertySettable(obj, &a, &s) == noErr && s.boolValue
    }

    @discardableResult
    private func set<T>(_ obj: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T) -> Bool {
        guard settable(obj, address) else { return false }
        var a = address
        var v = value
        return AudioObjectSetPropertyData(obj, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v) == noErr
    }

    private func device() -> AudioObjectID {
        get(AudioObjectID(kAudioObjectSystemObject),
            Self.addr(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal),
            AudioObjectID(0)) ?? 0
    }

    private func name(_ dev: AudioObjectID) -> String {
        let initial: Unmanaged<CFString>? = nil
        guard let u = get(dev, Self.addr(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal), initial),
              let s = u else { return "" }
        return s.takeRetainedValue() as String
    }

    /// 左右のチャンネル番号（全体の音量を持たない出力で使う）
    private func stereoChannels(_ dev: AudioObjectID) -> [UInt32] {
        let pair = get(dev, Self.addr(kAudioDevicePropertyPreferredChannelsForStereo), (UInt32(1), UInt32(2))) ?? (1, 2)
        return [pair.0, pair.1]
    }

    private func settableVolumeElements(_ dev: AudioObjectID) -> [UInt32] {
        if settable(dev, Self.addr(kAudioDevicePropertyVolumeScalar)) { return [kAudioObjectPropertyElementMain] }
        return stereoChannels(dev).filter { settable(dev, Self.addr(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput, $0)) }
    }

    private func readVolume(_ dev: AudioObjectID) -> Float? {
        if let v = get(dev, Self.addr(kAudioDevicePropertyVolumeScalar), Float32(0)) { return v }
        let vs = stereoChannels(dev).compactMap {
            get(dev, Self.addr(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput, $0), Float32(0))
        }
        return vs.isEmpty ? nil : vs.reduce(0, +) / Float(vs.count)
    }

    private func setVolume(_ dev: AudioObjectID, _ v: Float) {
        for e in settableVolumeElements(dev) {
            set(dev, Self.addr(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput, e), Float32(v))
        }
    }

    private func muteElements(_ dev: AudioObjectID) -> [UInt32] {
        if settable(dev, Self.addr(kAudioDevicePropertyMute)) { return [kAudioObjectPropertyElementMain] }
        return stereoChannels(dev).filter { settable(dev, Self.addr(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, $0)) }
    }

    /// ミュートの項目を持たない出力では nil
    private func readMute(_ dev: AudioObjectID) -> Bool? {
        guard let e = muteElements(dev).first,
              let m = get(dev, Self.addr(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, e), UInt32(0)) else { return nil }
        return m != 0
    }

    @discardableResult
    private func setMute(_ dev: AudioObjectID, _ on: Bool) -> Bool {
        let es = muteElements(dev)
        for e in es { set(dev, Self.addr(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, e), UInt32(on ? 1 : 0)) }
        return !es.isEmpty
    }

    /// 出力先が替わったら、音量とミュートの見張りを付け直す
    private func rewatch() {
        for (obj, a) in watched {
            var a = a
            AudioObjectRemovePropertyListenerBlock(obj, &a, .main, block)
        }
        watched = []
        let dev = device()
        guard dev != 0 else { return }
        let elements = Array(Set([kAudioObjectPropertyElementMain] + stereoChannels(dev)))
        for sel in [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute] {
            for e in elements {
                var a = Self.addr(sel, kAudioDevicePropertyScopeOutput, e)
                guard AudioObjectHasProperty(dev, &a) else { continue }
                if AudioObjectAddPropertyListenerBlock(dev, &a, .main, block) == noErr { watched.append((dev, a)) }
            }
        }
    }
}
