import AVFoundation
import Flutter
import Foundation
import ObjectiveC

/// iOS 音效通道：`com.yd.kesong.music/audio_effects`。
/// 实时处理由 KesongAudioTap.mm 的 MTAudioProcessingTap 调用共享 C++ DSP 核完成。
final class KesongAudioEffects {
    static let shared = KesongAudioEffects()

    private var channel: FlutterMethodChannel?
    private var lastEnabled = false
    private var lastRevision = 0
    private var tapKey: UInt8 = 0

    /// 配置变化时通知播放器：若当前 item 已就绪但还没挂上 tap，则立刻热挂。
    var onConfigChanged: (() -> Void)?

    private init() {}

    func attach(messenger: FlutterBinaryMessenger) {
        let ch = FlutterMethodChannel(
            name: "com.yd.kesong.music/audio_effects",
            binaryMessenger: messenger
        )
        ch.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result: result)
        }
        channel = ch
    }

    func dispose() {
        channel?.setMethodCallHandler(nil)
        channel = nil
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "setConfig":
            setConfig(call, result: result)
        case "getState":
            result([
                "enabled": lastEnabled,
                "revision": lastRevision,
                "attached": KesongAudioTapIsAttached(),
                "applied": true,
            ])
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func setConfig(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        let revision = (args["revision"] as? NSNumber)?.intValue ?? (lastRevision + 1)
        let enabled = args["enabled"] as? Bool ?? false
        let autoPreamp = args["autoPreamp"] as? Bool ?? true
        let limiter = args["limiter"] as? Bool ?? true
        let preampDb = (args["preampDb"] as? NSNumber)?.doubleValue ?? 0.0
        let bassDb = (args["bassDb"] as? NSNumber)?.doubleValue ?? 0.0
        let trebleDb = (args["trebleDb"] as? NSNumber)?.doubleValue ?? 0.0
        let stereoWidth = (args["stereoWidth"] as? NSNumber)?.doubleValue ?? 1.0
        let rawBands = args["bands"] as? [Any] ?? []
        var bands = [Double](repeating: 0, count: 10)
        for i in 0..<min(10, rawBands.count) {
            if let n = rawBands[i] as? NSNumber {
                bands[i] = n.doubleValue
            }
        }
        let autoEq = args["autoEq"] as? [String: Any] ?? [:]
        let autoEqEnabled = autoEq["enabled"] as? Bool ?? false
        let autoEqPreampDb = (autoEq["preampDb"] as? NSNumber)?.doubleValue ?? 0.0
        let rawFilters = autoEq["filters"] as? [Any] ?? []
        var autoEqTypes = [Int32](repeating: 0, count: 10)
        var autoEqFcHz = [Double](repeating: 0, count: 10)
        var autoEqGainDb = [Double](repeating: 0, count: 10)
        var autoEqQ = [Double](repeating: 0.7071067811865476, count: 10)
        var autoEqCount = 0
        for entry in rawFilters {
            if autoEqCount >= 10 { break }
            guard let filter = entry as? [String: Any] else { continue }
            let typeCode: Int32
            switch (filter["type"] as? String ?? "").uppercased() {
            case "PK": typeCode = 1
            case "LSC": typeCode = 2
            case "HSC": typeCode = 3
            default: continue
            }
            autoEqTypes[autoEqCount] = typeCode
            autoEqFcHz[autoEqCount] = (filter["fcHz"] as? NSNumber)?.doubleValue ?? 1000.0
            autoEqGainDb[autoEqCount] = (filter["gainDb"] as? NSNumber)?.doubleValue ?? 0.0
            autoEqQ[autoEqCount] = (filter["q"] as? NSNumber)?.doubleValue ?? 0.7071067811865476
            autoEqCount += 1
        }
        lastEnabled = enabled
        lastRevision = revision
        bands.withUnsafeBufferPointer { pointer in
            autoEqTypes.withUnsafeBufferPointer { typesPtr in
                autoEqFcHz.withUnsafeBufferPointer { fcPtr in
                    autoEqGainDb.withUnsafeBufferPointer { gainPtr in
                        autoEqQ.withUnsafeBufferPointer { qPtr in
                            KesongDspSetTarget(
                                Int32(revision),
                                enabled,
                                autoPreamp,
                                limiter,
                                preampDb,
                                pointer.baseAddress,
                                bassDb,
                                trebleDb,
                                stereoWidth,
                                autoEqEnabled,
                                autoEqPreampDb,
                                typesPtr.baseAddress,
                                fcPtr.baseAddress,
                                gainPtr.baseAddress,
                                qPtr.baseAddress,
                                Int32(autoEqCount)
                            )
                        }
                    }
                }
            }
        }
        onConfigChanged?()
        result([
            "applied": true,
            "attached": KesongAudioTapIsAttached(),
            "revision": revision,
        ])
    }

    /// 给播放器 item 挂上 tap；同一 item 只挂一次。挂上后由 DSP 内部平滑旁路，
    /// 所以即使当前音效关闭也保留 tap，用户开启时无需重建音频管线。
    func attachIfNeeded(to item: AVPlayerItem) {
        if objc_getAssociatedObject(item, &tapKey) != nil { return }
        if KesongAttachAudioTap(item) {
            objc_setAssociatedObject(
                item,
                &tapKey,
                NSNumber(value: true),
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
    }
}
