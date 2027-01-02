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

    private var mainSeekGeneration = 0
    private var mainSeekInFlight = false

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
    /// 本曲真正进入 playing 后只补发一次进度事件：后台不推 20Hz 进度，
    /// Dart 起播看门狗需要这一条事件确认「已经出声」，否则会在 10 秒后误判起播失败。
    private var playbackStartedReported = false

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
        KesongAudioEffects.shared.onConfigChanged = { [weak self] in
            self?.refreshAudioTap()
        }
    }

    deinit {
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
        playbackStartedReported = false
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
        player?.pause()
        wantsPlayback = false
        interruptionShouldResume = false
        updateNowPlaying(rate: 0)
        lastBuffering = false
        sendState("paused")
    }

    private func seek(_ args: [String: Any], result: @escaping FlutterResult) {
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
        updateNowPlaying(rate: player?.rate ?? 0)
        result(["rate": Double(clamped)])
    }

    private func stop(result: @escaping FlutterResult) {
        wantsPlayback = false
        interruptionShouldResume = false
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        detachObservers()
        duration = 0
        lastBuffering = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        sendState("stopped")
        result(nil)
    }

    // MARK: - 观测

    /// 配置变化后若当前 item 已就绪但尚未挂上音频 tap，立即补挂。
    func refreshAudioTap() {
        guard let item = player?.currentItem, item.status == .readyToPlay else { return }
        KesongAudioEffects.shared.attachIfNeeded(to: item)
    }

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
                DispatchQueue.main.async { [weak self, weak observed] in
                    guard let self = self, let observed = observed,
                          self.player?.currentItem === observed else { return }
                    KesongAudioEffects.shared.attachIfNeeded(to: observed)
                }
                self.updateNowPlaying(rate: self.player?.rate ?? 0)
                self.emit([
                    "type": "state",
                    "state": "ready",
                    "duration": self.duration,
                ])
            case .failed:
                let nsError = observed.error as NSError?
                let message: String
                if let error = nsError {
                    message = "\(error.localizedDescription)（\(error.domain) \(error.code)）"
                } else {
                    message = "音频加载失败"
                }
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
                let status = observed.timeControlStatus
                let waiting = status == .waitingToPlayAtSpecifiedRate
                if waiting != self.lastBuffering {
                    self.lastBuffering = waiting
                    self.emit(["type": "buffering", "buffering": waiting])
                }
                if status == .playing && !self.playbackStartedReported {
                    self.playbackStartedReported = true
                    let pos = self.currentPosition()
                    let total = self.duration.isFinite ? self.duration : 0
                    self.emit([
                        "type": "time",
                        "position": pos,
                        "duration": total,
                        "playing": true,
                    ])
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