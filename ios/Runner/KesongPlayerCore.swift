import AVFoundation
import Flutter
import MediaPlayer
import UIKit

/// 可颂 iOS 原生播放内核（Flutter 版）。
///
/// 沿用旧版验证过的 AVPlayer + AVAudioSession + MPNowPlayingInfoCenter 路线，
/// 去掉 Capacitor 依赖，改为 MethodChannel / EventChannel 与 Flutter 通信。
/// 高频进度由原生每 0.05s 推给 Dart，Dart 再用帧时钟插值驱动逐字歌词；
/// 蓝牙/车机歌词仍由原生按时间挑选当前句写进 Now Playing 字段，后台也照常工作。
final class KesongPlayerCore: NSObject, FlutterStreamHandler {
    private let methodChannel: FlutterMethodChannel
    private let eventChannel: FlutterEventChannel
    private var eventSink: FlutterEventSink?

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var timeControlObserver: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?

    // 后台无损预加载与无缝换流（独立备用 AVPlayer，就绪对齐前不触碰主播放器）
    private var preloadPlayer: AVPlayer?
    private var preloadItem: AVPlayerItem?
    private var preloadTimer: Timer?
    private var preloadTimeoutTimer: Timer?
    private var preloadCompletion: ((Bool, Double, String) -> Void)?
    private var preloadInitiallyPlaying = false
    private var preloadStartedPreroll = false
    private var preloadSeekingPreroll = false
    private var preloadLastRealignAt = Date.distantPast
    private var preloadPausedSeekIssued = false
    private var preloadPausedSeekAt = Date.distantPast
    private var preloadPausedTarget: Double = 0
    private var preloadDurationChecked = false
    private var mainSeekGeneration = 0
    private var mainSeekInFlight = false
    private var crossfadeTimer: Timer?
    private var isCrossfading = false

    private var title = ""
    private var artist = ""
    private var album = ""
    private var cover = ""
    private var duration: Double = 0
    private var playbackRate: Float = 1.0

    // 打断时不手动 pause，让 AVPlayer 原生暂停并保持进程存活，后台才能及时收到
    // interruption ended；结束时若系统允许且用户没有主动暂停，再由原生激活会话续播。
    private var wantsPlayback = false
    private var interruptionShouldResume = false

    private var baseCover: UIImage?
    private var coverKey = ""
    private var lyricLine = ""
    private var lyricRows: [(time: Double, text: String)] = []
    private var lyricOffset: Double = 0
    private var lyricShare = true
    private var lastBuffering = false

    /// 与 Dart `_kNextTrackPrefetchLead` 对齐：后台播放时，剩余多少秒补发一次进度事件。
    private let prefetchLeadSeconds: Double = 30.0
    private var prefetchHintSent = false

    private lazy var artworkSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    init(messenger: FlutterBinaryMessenger) {
        methodChannel = FlutterMethodChannel(
            name: "com.yd.kesong.music/player",
            binaryMessenger: messenger
        )
        eventChannel = FlutterEventChannel(
            name: "com.yd.kesong.music/player_events",
            binaryMessenger: messenger
        )
        super.init()
        eventChannel.setStreamHandler(self)
        methodChannel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result: result)
        }
        configureAudioSession()
        setupRemoteCommands()
        observeSystemNotifications()
    }

    deinit {
        cancelPreloadSwitch(reason: "deinit")
        crossfadeTimer?.invalidate()
        crossfadeTimer = nil
        detachObservers()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - FlutterStreamHandler

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        eventSink = events
        if player != nil {
            sendState((player?.rate ?? 0) > 0 ? "playing" : "paused")
            let pos = currentPosition()
            events([
                "type": "time",
                "position": pos,
                "duration": duration,
                "playing": (player?.rate ?? 0) > 0,
            ])
        }
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        eventSink = nil
        return nil
    }

    // MARK: - 方法路由

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "load":
            loadTrack(args, result: result)
        case "switchWithPreload":
            switchWithPreload(args, result: result)
        case "play":
            play(result: result)
        case "pause":
            pause(result: result)
        case "toggle":
            toggle(result: result)
        case "seek":
            seek(args, result: result)
        case "setRate":
            setRate(args, result: result)
        case "stop":
            stop(result: result)
        case "getState":
            result([
                "playing": (player?.rate ?? 0) > 0,
                "position": currentPosition(),
                "duration": duration,
                "rate": Double(playbackRate),
                "buffering": lastBuffering,
            ])
        case "setLyricLines":
            setLyricLines(args, result: result)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - 播放控制

    private func loadTrack(_ args: [String: Any], result: @escaping FlutterResult) {
        wantsPlayback = false
        interruptionShouldResume = false
        mainSeekGeneration += 1
        mainSeekInFlight = false
        prefetchHintSent = false
        cancelPreloadSwitch(reason: "load")
        guard let rawUrl = args["url"] as? String, let url = resolveUrl(rawUrl) else {
            result(FlutterError(code: "bad_url", message: "缺少播放地址", details: nil))
            return
        }

        title = args["title"] as? String ?? ""
        artist = args["artist"] as? String ?? ""
        album = args["album"] as? String ?? ""
        cover = args["cover"] as? String ?? ""
        duration = (args["duration"] as? NSNumber)?.doubleValue ?? 0
        if let rate = (args["rate"] as? NSNumber)?.floatValue, rate.isFinite {
            playbackRate = max(0.5, min(2.0, rate))
        }
        lyricLine = ""
        lyricRows = []
        lyricOffset = 0

        let headers = args["headers"] as? [String: String] ?? [:]
        let asset: AVURLAsset
        if url.isFileURL || headers.isEmpty {
            asset = AVURLAsset(url: url)
        } else {
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        }
        let item = AVPlayerItem(asset: asset)
        // 倍速保持音调，避免 1.5 倍变成花栗鼠。
        item.audioTimePitchAlgorithm = .timeDomain

        if let player = player {
            player.replaceCurrentItem(with: item)
        } else {
            let created = AVPlayer(playerItem: item)
            created.automaticallyWaitsToMinimizeStalling = true
            player = created
        }
        attachObservers(to: item)
        configureAudioSession()
        lastBuffering = false
        updateNowPlaying(rate: 0)
        sendState("loading")
        result(nil)
    }

    private func play(result: @escaping FlutterResult) {
        cancelPreloadSwitch(reason: "play")
        guard let player = player else {
            result(FlutterError(code: "no_track", message: "还没有装载歌曲", details: nil))
            return
        }
        activateSession()
        player.play()
        player.rate = playbackRate
        wantsPlayback = true
        updateNowPlaying(rate: player.rate)
        sendState("playing")
        result(nil)
    }

    private func pause(result: @escaping FlutterResult) {
        performPause()
        result(nil)
    }

    private func toggle(result: @escaping FlutterResult) {
        guard let player = player else {
            result(FlutterError(code: "no_track", message: "还没有装载歌曲", details: nil))
            return
        }
        if player.rate > 0 {
            performPause()
        } else {
            activateSession()
            player.play()
            player.rate = playbackRate
            wantsPlayback = true
            updateNowPlaying(rate: player.rate)
            sendState("playing")
        }
        result(nil)
    }

    private func performPause() {
        cancelPreloadSwitch(reason: "pause")
        player?.pause()
        wantsPlayback = false
        interruptionShouldResume = false
        updateNowPlaying(rate: 0)
        lastBuffering = false
        sendState("paused")
    }

    private func seek(_ args: [String: Any], result: @escaping FlutterResult) {
        cancelPreloadSwitch(reason: "seek")
        guard let player = player, let position = (args["position"] as? NSNumber)?.doubleValue else {
            result(FlutterError(code: "bad_args", message: "缺少播放位置", details: nil))
            return
        }
        let clamped = max(0, position.isFinite ? position : 0)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        mainSeekGeneration += 1
        let generation = mainSeekGeneration
        mainSeekInFlight = true
        prefetchHintSent = false
        let startedAt = Date()
        // 50ms/100ms 容差避免网络流零容差帧级重定位反复拉流；seek 期间屏蔽旧 currentTime 推流防进度弹回。
        player.seek(
            to: target,
            toleranceBefore: CMTime(seconds: 0.05, preferredTimescale: 600),
            toleranceAfter: CMTime(seconds: 0.1, preferredTimescale: 600)
        ) { [weak self] finished in
            DispatchQueue.main.async {
                guard let self = self else { return }
                let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1000)
                guard generation == self.mainSeekGeneration, self.player === player else {
                    // 已被更新的 seek 或切歌取代，直接回执取消，不向外推旧时间污染新进度。
                    result([
                        "target": clamped,
                        "position": self.currentPosition(),
                        "finished": false,
                        "elapsedMs": elapsedMs,
                    ])
                    return
                }
                self.mainSeekInFlight = false
                let pos = self.currentPosition()
                self.emit([
                    "type": "time",
                    "position": pos,
                    "duration": self.duration,
                    "playing": (self.player?.rate ?? 0) > 0,
                ])
                self.updateNowPlaying(rate: self.player?.rate ?? 0)
                result([
                    "target": clamped,
                    "position": pos,
                    "finished": finished,
                    "elapsedMs": elapsedMs,
                ])
            }
        }
    }

    private func setRate(_ args: [String: Any], result: @escaping FlutterResult) {
        let raw = (args["rate"] as? NSNumber)?.floatValue ?? 1.0
        let clamped = max(0.5, min(2.0, raw.isFinite ? raw : 1.0))
        playbackRate = clamped
        if let player = player, player.rate > 0 {
            player.rate = clamped
        }
        if let standby = preloadPlayer, standby.rate != 0 {
            standby.rate = clamped
        }
        updateNowPlaying(rate: player?.rate ?? 0)
        result(["rate": Double(clamped)])
    }

    private func stop(result: @escaping FlutterResult) {
        wantsPlayback = false
        interruptionShouldResume = false
        cancelPreloadSwitch(reason: "stop")
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        detachObservers()
        duration = 0
        lastBuffering = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        sendState("stopped")
        result(nil)
    }

    // MARK: - 后台无损预加载与无缝换流

    private func switchWithPreload(_ args: [String: Any], result: @escaping FlutterResult) {
        cancelPreloadSwitch(reason: "replaced")
        guard let rawUrl = args["url"] as? String, let url = resolveUrl(rawUrl) else {
            result(["switched": false, "position": 0.0, "reason": "bad-url"])
            return
        }
        guard let mainPlayer = player, mainPlayer.currentItem != nil else {
            result(["switched": false, "position": 0.0, "reason": "no-main"])
            return
        }

        let mainHeaders = args["headers"] as? [String: String] ?? [:]
        let asset: AVURLAsset
        if url.isFileURL || mainHeaders.isEmpty {
            asset = AVURLAsset(url: url)
        } else {
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": mainHeaders])
        }
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain

        let standby = AVPlayer(playerItem: item)
        standby.automaticallyWaitsToMinimizeStalling = true
        standby.volume = 0
        standby.pause()

        if let rate = (args["rate"] as? NSNumber)?.floatValue, rate.isFinite {
            playbackRate = max(0.5, min(2.0, rate))
        }

        preloadPlayer = standby
        preloadItem = item
        preloadInitiallyPlaying = mainPlayer.rate > 0
        preloadStartedPreroll = false
        preloadSeekingPreroll = false
        preloadPausedSeekIssued = false
        preloadDurationChecked = false

        activateSession()
        let timeoutMs = (args["timeoutMs"] as? NSNumber)?.doubleValue ?? 8000
        let timeoutSec = max(1.0, min(20.0, timeoutMs / 1000.0))
        let timeoutTimer = Timer(timeInterval: timeoutSec, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.finishPreload(switched: false, position: 0, reason: "timeout")
        }
        RunLoop.main.add(timeoutTimer, forMode: .common)
        preloadTimeoutTimer = timeoutTimer

        let completionClosure: (Bool, Double, String) -> Void = { switched, pos, reason in
            result([
                "switched": switched,
                "position": pos,
                "reason": reason,
            ])
        }
        preloadCompletion = completionClosure

        let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in
            self?.tickPreloadSwitch()
        }
        RunLoop.main.add(timer, forMode: .common)
        preloadTimer = timer
    }

    private func cancelPreloadSwitch(reason: String) {
        if isCrossfading {
            // crossfade 只改音量、不改变新流播放状态，让 150ms 交接自然结束即可。
            return
        }
        guard preloadCompletion != nil || preloadPlayer != nil else { return }
        finishPreload(switched: false, position: 0, reason: reason)
    }

    private func finishPreload(switched: Bool, position: Double, reason: String) {
        preloadTimer?.invalidate()
        preloadTimer = nil
        preloadTimeoutTimer?.invalidate()
        preloadTimeoutTimer = nil

        if !switched {
            if let standby = preloadPlayer {
                standby.pause()
                standby.volume = 1.0
                standby.replaceCurrentItem(with: nil)
            }
        }
        preloadPlayer = nil
        preloadItem = nil
        preloadSeekingPreroll = false
        preloadStartedPreroll = false

        let completion = preloadCompletion
        preloadCompletion = nil
        completion?(switched, position, reason)
    }

    private func bufferedAheadSeconds(item: AVPlayerItem, at position: Double) -> Double {
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            let start = range.start.seconds
            let end = CMTimeAdd(range.start, range.duration).seconds
            if start.isFinite && end.isFinite && start <= position + 0.1 && end >= position {
                return max(0, end - position)
            }
        }
        return 0
    }

    private func tickPreloadSwitch() {
        guard !isCrossfading, let standby = preloadPlayer, let item = preloadItem,
              let mainPlayer = player, mainPlayer !== standby else { return }

        switch item.status {
        case .failed:
            finishPreload(switched: false, position: 0, reason: "standby-failed")
            return
        case .readyToPlay:
            break
        default:
            return
        }

        if !preloadDurationChecked {
            preloadDurationChecked = true
            let newDur = item.duration.seconds
            let mainItemDur = mainPlayer.currentItem?.duration.seconds ?? 0
            let mainDur = (mainItemDur.isFinite && mainItemDur > 0) ? mainItemDur : duration
            if newDur.isFinite && newDur > 0 && mainDur.isFinite && mainDur > 0 && abs(newDur - mainDur) > 1.5 {
                finishPreload(switched: false, position: 0, reason: "duration-mismatch")
                return
            }
        }

        let subPosRaw = standby.currentTime().seconds
        let subPos = (subPosRaw.isFinite && subPosRaw > 0) ? subPosRaw : 0
        let mainPos = currentPosition()

        if preloadInitiallyPlaying {
            // 预加载途中用户主动暂停了主播放器：取消本次换流。
            if mainPlayer.rate == 0 {
                finishPreload(switched: false, position: 0, reason: "user-paused")
                return
            }
            if preloadSeekingPreroll { return }

            if !preloadStartedPreroll {
                seekStandbyForPreroll(standby, to: mainPos)
                return
            }
            if standby.rate == 0 {
                standby.playImmediately(atRate: playbackRate)
                standby.volume = 0
            }
            // 首次 preroll 之后改用静音倍速追赶，不再每 0.3s 零容差 seek 打断网络流缓冲。
            let signedDiff = subPos - mainPos
            let absDiff = abs(signedDiff)
            if absDiff > 1.5 {
                // 流中途重新缓冲导致的大偏差，每 1.5s 最多兜底 seek 一次并补偿 0.2s 网络延迟。
                if Date().timeIntervalSince(preloadLastRealignAt) >= 1.5 {
                    seekStandbyForPreroll(standby, to: mainPos + 0.2)
                }
                return
            }
            if absDiff > 0.06 {
                let factor = min(1.3, max(0.7, 1.0 - signedDiff * 0.6))
                let targetRate = playbackRate * Float(factor)
                if abs(standby.rate - targetRate) > 0.01 {
                    standby.playImmediately(atRate: targetRate)
                    standby.volume = 0
                }
                return
            }
            if abs(standby.rate - playbackRate) > 0.005 {
                standby.playImmediately(atRate: playbackRate)
                standby.volume = 0
            }
            if bufferedAheadSeconds(item: item, at: subPos) >= 0.5 {
                beginPreloadCrossfade(standby: standby, item: item)
            }
        } else {
            if !preloadPausedSeekIssued {
                preloadPausedSeekIssued = true
                preloadPausedTarget = mainPos
                preloadPausedSeekAt = Date()
                standby.pause()
                standby.seek(to: CMTime(seconds: max(0, mainPos), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                return
            }
            if Date().timeIntervalSince(preloadPausedSeekAt) >= 0.06 && abs(subPos - preloadPausedTarget) <= 0.4 {
                performPausedPreloadSwitch(standby: standby, item: item)
            } else if Date().timeIntervalSince(preloadPausedSeekAt) >= 0.4 {
                preloadPausedSeekAt = Date()
                standby.seek(to: CMTime(seconds: max(0, mainPos), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
    }

    private func seekStandbyForPreroll(_ standby: AVPlayer, to position: Double) {
        preloadStartedPreroll = true
        preloadSeekingPreroll = true
        preloadLastRealignAt = Date()
        let target = CMTime(seconds: max(0, position), preferredTimescale: 600)
        standby.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak standby] finished in
            DispatchQueue.main.async {
                guard let self = self, let standby = standby else { return }
                self.preloadSeekingPreroll = false
                guard self.preloadPlayer === standby else { return }
                if finished {
                    standby.playImmediately(atRate: self.playbackRate)
                    standby.volume = 0
                }
            }
        }
    }

    private func performPausedPreloadSwitch(standby: AVPlayer, item: AVPlayerItem) {
        guard let oldPlayer = player else {
            finishPreload(switched: false, position: 0, reason: "no-main")
            return
        }
        isCrossfading = true
        detachObservers()
        oldPlayer.pause()
        oldPlayer.volume = 1.0

        standby.volume = 1.0
        standby.pause()
        self.player = standby
        let newDur = item.duration.seconds
        if newDur.isFinite && newDur > 0 { duration = newDur }
        lastBuffering = false
        isCrossfading = false

        attachObservers(to: item)
        updateNowPlaying(rate: 0)
        let pos = currentPosition()
        emit(["type": "time", "position": pos, "duration": duration, "playing": false])
        sendState("paused")

        // 清理备用引用字段但绝不 pause 已转正的新播放器
        finishPreload(switched: true, position: pos, reason: "")
        oldPlayer.replaceCurrentItem(with: nil)
    }

    private func beginPreloadCrossfade(standby: AVPlayer, item: AVPlayerItem) {
        guard let oldPlayer = player, oldPlayer !== standby else { return }
        // 在进入交接前先摘掉旧流观察器，再把主引用切到 standby 并挂上新观察器。
        // 从这一刻起，外部 pause / seek / remote 命令全部作用在新流上。
        detachObservers()
        self.player = standby
        let newDur = item.duration.seconds
        if newDur.isFinite && newDur > 0 { duration = newDur }
        lastBuffering = false
        isCrossfading = true

        attachObservers(to: item)
        updateNowPlaying(rate: standby.rate)

        var step = 0
        let totalSteps = 10
        let timer = Timer(timeInterval: 0.016, repeats: true) { [weak self, weak oldPlayer, weak standby] timerRef in
            guard let self = self, let oldPlayer = oldPlayer, let standby = standby else {
                timerRef.invalidate()
                return
            }
            step += 1
            let ratio = Float(step) / Float(totalSteps)
            standby.volume = min(1, ratio)
            oldPlayer.volume = max(0, 1 - ratio)
            if step >= totalSteps {
                timerRef.invalidate()
                self.crossfadeTimer = nil
                oldPlayer.volume = 1.0
                oldPlayer.pause()

                // 若用户在 150ms 内切了歌（load 可能复用同一 AVPlayer 替换 item），绝不去动新歌也不误报成功。
                let stillCurrent = (self.player === standby) && (standby.currentItem === item)
                standby.volume = 1.0
                self.isCrossfading = false

                // 先摘掉旧流 item 释放解码资源（oldPlayer 不被外部 load 复用，因为 load 复用的是切换后的 self.player）
                oldPlayer.replaceCurrentItem(with: nil)

                if stillCurrent {
                    self.updateNowPlaying(rate: standby.rate)
                    let pos = self.currentPosition()
                    self.emit(["type": "time", "position": pos, "duration": self.duration, "playing": standby.rate > 0])
                    self.sendState(standby.rate > 0 ? "playing" : "paused")
                    self.finishPreload(switched: true, position: pos, reason: "")
                } else {
                    self.finishPreload(switched: false, position: 0, reason: "replaced-during-crossfade")
                }
            }
        }
        crossfadeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: - 观测

    private func attachObservers(to item: AVPlayerItem) {
        detachObservers()

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            self.wantsPlayback = false
            self.updateNowPlaying(rate: 0)
            self.emit(["type": "ended"])
        }

        statusObserver = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            guard let self = self else { return }
            switch observed.status {
            case .readyToPlay:
                let seconds = observed.duration.seconds
                if seconds.isFinite && seconds > 0 {
                    self.duration = seconds
                }
                self.updateNowPlaying(rate: self.player?.rate ?? 0)
                self.emit([
                    "type": "state",
                    "state": "ready",
                    "duration": self.duration,
                ])
            case .failed:
                let message = observed.error?.localizedDescription ?? "音频加载失败"
                self.emit([
                    "type": "state",
                    "state": "error",
                    "message": message,
                ])
            default:
                break
            }
        }

        if let player = player {
            timeControlObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] observed, _ in
                guard let self = self else { return }
                let waiting = observed.timeControlStatus == .waitingToPlayAtSpecifiedRate
                if waiting != self.lastBuffering {
                    self.lastBuffering = waiting
                    self.emit(["type": "buffering", "buffering": waiting])
                }
            }

            // 0.05s 一拍：给 Dart 进度基准，同时由原生挑当前歌词句推给蓝牙/车机。
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.05, preferredTimescale: 600),
                queue: .main
            ) { [weak self] time in
                guard let self = self else { return }
                let seconds = time.seconds
                let pos = seconds.isFinite ? seconds : 0
                let active = UIApplication.shared.applicationState == .active
                let playing = (self.player?.rate ?? 0) > 0
                let total = self.duration.isFinite ? self.duration : 0
                let remaining = total > 0 ? total - pos : 0
                if total > 0 && remaining > self.prefetchLeadSeconds {
                    self.prefetchHintSent = false
                } else if total > 0 && active && remaining >= 0 && playing {
                    self.prefetchHintSent = true
                }
                if active && !self.mainSeekInFlight {
                    self.emit([
                        "type": "time",
                        "position": pos,
                        "duration": total,
                        "playing": playing,
                    ])
                } else if !active && !self.mainSeekInFlight && playing && !self.prefetchHintSent &&
                    total > 0 && remaining >= 0 && remaining <= self.prefetchLeadSeconds {
                    // 后台不发 20Hz 进度，只在临近结尾补一次事件让 Dart 启动下一首预取。
                    self.prefetchHintSent = true
                    self.emit([
                        "type": "time",
                        "position": pos,
                        "duration": total,
                        "playing": true,
                    ])
                }
                self.syncLyricToTime()
            }
        }
    }

    private func detachObservers() {
        if let observer = timeObserver {
            player?.removeTimeObserver(observer)
            timeObserver = nil
        }
        timeControlObserver?.invalidate()
        timeControlObserver = nil
        statusObserver?.invalidate()
        statusObserver = nil
        if let endObserver = endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    // MARK: - 音频会话 / 遥控

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
        } catch {
            NSLog("可颂：音频会话分类设置失败 \(error.localizedDescription)")
        }
    }

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            NSLog("可颂：音频会话激活失败 \(error.localizedDescription)")
        }
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            guard let self = self, let player = self.player else { return .commandFailed }
            self.cancelPreloadSwitch(reason: "remote-play")
            self.activateSession()
            player.play()
            player.rate = self.playbackRate
            self.wantsPlayback = true
            self.updateNowPlaying(rate: player.rate)
            self.sendState("playing")
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self = self, self.player != nil else { return .commandFailed }
            self.performPause()
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self = self, let player = self.player else { return .commandFailed }
            if player.rate > 0 {
                self.performPause()
            } else {
                self.activateSession()
                player.play()
                player.rate = self.playbackRate
                self.wantsPlayback = true
                self.updateNowPlaying(rate: player.rate)
                self.sendState("playing")
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard self?.player != nil else { return .commandFailed }
            self?.emit(["type": "remote", "action": "next"])
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard self?.player != nil else { return .commandFailed }
            self?.emit(["type": "remote", "action": "prev"])
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard
                let self = self,
                let player = self.player,
                let positionEvent = event as? MPChangePlaybackPositionCommandEvent
            else { return .commandFailed }
            let target = CMTime(seconds: max(0, positionEvent.positionTime), preferredTimescale: 600)
            self.prefetchHintSent = false
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            self.updateNowPlaying(rate: player.rate)
            return .success
        }
    }

    private func observeSystemNotifications() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let self = self,
                let info = notification.userInfo,
                let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                let type = AVAudioSession.InterruptionType(rawValue: raw)
            else { return }

            if type == .began {
                // 不手动暂停：AVPlayer 会自动响应音频会话打断，进程保持存活，
                // 后台才能及时收到 ended 通知。这里只取消预加载换流并同步 UI/锁屏状态。
                let wasPlaying = self.wantsPlayback || (self.player?.rate ?? 0) > 0
                self.cancelPreloadSwitch(reason: "interruption")
                self.interruptionShouldResume = wasPlaying
                if wasPlaying {
                    self.updateNowPlaying(rate: 0)
                    self.sendState("paused")
                }
                self.emit([
                    "type": "interruption",
                    "began": true,
                    "wasPlaying": wasPlaying,
                ])
            } else {
                let options = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
                let shouldResumeNow = self.interruptionShouldResume && shouldResume && self.wantsPlayback
                self.interruptionShouldResume = false
                var resumed = false
                if let player = self.player {
                    if shouldResumeNow {
                        if player.rate <= 0 {
                            self.activateSession()
                            player.play()
                            player.rate = self.playbackRate
                        }
                        self.wantsPlayback = true
                        resumed = true
                        self.updateNowPlaying(rate: player.rate)
                        self.sendState("playing")
                    } else if !shouldResume {
                        // 系统明确不让恢复（例如用户切去用了别的音乐 App），清掉播放意图。
                        self.wantsPlayback = false
                    }
                } else if !shouldResume {
                    self.wantsPlayback = false
                }
                self.emit([
                    "type": "interruption",
                    "began": false,
                    "shouldResume": shouldResume,
                    "resumed": resumed,
                ])
            }
        }

        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let self = self,
                let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
            else { return }
            // 耳机拔出：按系统习惯暂停，避免突然外放。
            if reason == .oldDeviceUnavailable, (self.player?.rate ?? 0) > 0 {
                self.performPause()
            }
        }
    }

    // MARK: - 锁屏 / 蓝牙歌词

    /// 蓝牙/手表/车机只读 Now Playing 的「歌名 + 歌手」两行。
    /// 开歌词共享后把当前歌词句放进 title，album 放歌名，artist 始终只放歌手，
    /// 避免歌手行被拼上歌名又被设备当成跑马灯滚动。
    private func updateNowPlaying(rate: Float) {
        guard let player = player else { return }
        let singing = !lyricLine.isEmpty && lyricShare
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: singing ? lyricLine : title,
            MPMediaItemPropertyArtist: artist,
            MPMediaItemPropertyAlbumTitle: singing ? title : album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentPosition(),
            MPNowPlayingInfoPropertyPlaybackRate: rate,
        ]
        if duration > 0 && duration.isFinite {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if !lyricLine.isEmpty {
            info[MPMediaItemPropertyLyrics] = lyricLine
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        refreshArtwork()
    }

    private func setLyricLines(_ args: [String: Any], result: @escaping FlutterResult) {
        let rawLines = args["lines"] as? [[String: Any]] ?? []
        let rows: [(time: Double, text: String)] = rawLines.compactMap { dict in
            guard let number = dict["t"] as? NSNumber, let raw = dict["text"] as? String else { return nil }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return (time: number.doubleValue, text: text)
        }.sorted { $0.time < $1.time }
        let offset = (args["offset"] as? NSNumber)?.doubleValue ?? 0
        let share = args["share"] as? Bool ?? true
        DispatchQueue.main.async {
            self.lyricRows = rows
            self.lyricOffset = offset.isFinite ? offset : 0
            self.lyricShare = share
            self.lyricLine = self.lyricText(at: self.currentPosition())
            self.updateNowPlaying(rate: self.player?.rate ?? 0)
            result(nil)
        }
    }

    private func lyricText(at seconds: Double) -> String {
        guard !lyricRows.isEmpty else { return "" }
        let cursor = (seconds.isFinite ? seconds : 0) + lyricOffset
        var line = ""
        for row in lyricRows {
            if row.time <= cursor {
                line = row.text
            } else {
                break
            }
        }
        return line
    }

    private func syncLyricToTime() {
        guard let player = player, !lyricRows.isEmpty else { return }
        let line = lyricText(at: player.currentTime().seconds)
        guard line != lyricLine else { return }
        lyricLine = line
        updateNowPlaying(rate: player.rate)
    }

    private func refreshArtwork() {
        if cover == coverKey {
            applyArtwork()
            return
        }
        coverKey = cover
        baseCover = nil
        if cover.isEmpty {
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] = nil
            return
        }
        // 本地文件（后续离线缓存/封面缓存）直接读，不走网络。
        if cover.hasPrefix("/") || cover.hasPrefix("file://"),
           let local = resolveUrl(cover),
           let image = UIImage(contentsOfFile: local.path) {
            baseCover = image
            applyArtwork()
            return
        }
        guard let url = URL(string: cover) else { return }
        let key = cover
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
            forHTTPHeaderField: "User-Agent"
        )
        artworkSession.dataTask(with: request) { [weak self] data, _, _ in
            guard let data = data, let image = UIImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self = self, self.coverKey == key else { return }
                self.baseCover = image
                self.applyArtwork()
            }
        }.resume()
    }

    private func applyArtwork() {
        guard let base = baseCover else { return }
        let artwork = MPMediaItemArtwork(boundsSize: base.size) { _ in base }
        guard var current = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        current[MPMediaItemPropertyArtwork] = artwork
        MPNowPlayingInfoCenter.default().nowPlayingInfo = current
    }

    // MARK: - 工具

    private func currentPosition() -> Double {
        let seconds = player?.currentTime().seconds ?? 0
        return seconds.isFinite ? max(0, seconds) : 0
    }

    private func sendState(_ state: String) {
        emit(["type": "state", "state": state, "duration": duration])
    }

    private func emit(_ payload: [String: Any]) {
        guard let sink = eventSink else { return }
        if Thread.isMainThread {
            sink(payload)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.eventSink?(payload)
            }
        }
    }

    private func resolveUrl(_ raw: String) -> URL? {
        if raw.hasPrefix("file://") {
            if let url = URL(string: raw) { return url }
            return URL(fileURLWithPath: String(raw.dropFirst("file://".count)))
        }
        if raw.hasPrefix("/") { return URL(fileURLWithPath: raw) }
        return URL(string: raw)
    }
}

/// 简单的键值存储桥：让 Dart 不依赖第三方插件也能持久化设备指纹、歌词偏移和断点续播。
final class KesongPrefs: NSObject {
    private let channel: FlutterMethodChannel

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "com.yd.kesong.music/prefs", binaryMessenger: messenger)
        super.init()
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result: result)
        }
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let defaults = UserDefaults.standard
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "get":
            guard let key = args["key"] as? String else {
                result(nil)
                return
            }
            result(defaults.string(forKey: key))
        case "set":
            guard let key = args["key"] as? String, let value = args["value"] as? String else {
                result(false)
                return
            }
            defaults.set(value, forKey: key)
            result(true)
        case "remove":
            if let key = args["key"] as? String {
                defaults.removeObject(forKey: key)
            }
            result(true)
        default:
            result(FlutterMethodNotImplemented)
        }
    }
}