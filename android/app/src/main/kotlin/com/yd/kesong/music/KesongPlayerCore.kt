package com.yd.kesong.music

import android.app.Activity
import android.content.ComponentName
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executor

/**
 * Dart 播放通道（com.yd.kesong.music/player + com.yd.kesong.music/player_events）的安卓实现。
 * 通过 MediaController 连接 [KesongPlaybackService]（ExoPlayer + MediaSession）：
 *  - 方法调用在服务尚未连上时排队，连上后按顺序执行；
 *  - 前台每 50ms 把播放进度推给 Dart；歌词元数据由服务独立驱动，退到后台也继续更新；
 *  - 耳机/通知栏/蓝牙的上一首下一首经 remote 事件回传给 Dart 的队列逻辑。
 */
class KesongPlayerCore(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : EventChannel.StreamHandler {
    private val methodChannel = MethodChannel(messenger, "com.yd.kesong.music/player")
    private val eventChannel = EventChannel(messenger, "com.yd.kesong.music/player_events")
    private val mainHandler = Handler(Looper.getMainLooper())
    private val pending = ArrayDeque<() -> Unit>()

    private var controller: MediaController? = null
    private var controllerFuture: ListenableFuture<MediaController>? = null
    private var disposed = false
    private var lastBuffering = false
    private var seamlessSwitcher: KesongSeamlessSwitcher? = null

    // 与 Dart `_kNextTrackPrefetchLead` 对齐：后台播放时，剩余多少秒补发一次进度事件。
    private val prefetchLeadSeconds = 30.0
    private var prefetchHintSent = false

    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    private val timeTick = object : Runnable {
        override fun run() {
            if (disposed) return
            val current = controller
            val sink = eventSink
            val total = if (current != null) durationSeconds(current) else 0.0
            // 媒体项为空或尚未就绪（如断点恢复后还没点播）时不要推送 position=0，
            // 否则会覆盖 Dart 侧恢复出的断点进度。
            if (current != null && sink != null &&
                current.currentMediaItem != null && total > 0
            ) {
                val pos = current.currentPosition.coerceAtLeast(0L) / 1000.0
                val playing = current.isPlaying
                val remaining = if (total > 0) total - pos else 0.0
                if (total > 0 && remaining > prefetchLeadSeconds) {
                    prefetchHintSent = false
                } else if (total > 0 && KesongAppState.visible && remaining >= 0 && playing) {
                    prefetchHintSent = true
                }
                if (KesongAppState.visible) {
                    sink.success(
                        mapOf(
                            "type" to "time",
                            "position" to pos,
                            "duration" to total,
                            "playing" to playing,
                        )
                    )
                } else if (playing && !prefetchHintSent && total > 0 &&
                    remaining >= 0 && remaining <= prefetchLeadSeconds
                ) {
                    // 后台不发 20Hz 进度，只在临近结尾补一次事件让 Dart 启动下一首预取。
                    prefetchHintSent = true
                    sink.success(
                        mapOf(
                            "type" to "time",
                            "position" to pos,
                            "duration" to total,
                            "playing" to true,
                        )
                    )
                }
            }
            mainHandler.postDelayed(this, 50)
        }
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            when (playbackState) {
                Player.STATE_BUFFERING -> {
                    lastBuffering = true
                    emit(mapOf("type" to "buffering", "buffering" to true))
                }
                Player.STATE_READY -> {
                    if (lastBuffering) {
                        lastBuffering = false
                        emit(mapOf("type" to "buffering", "buffering" to false))
                    }
                    val current = controller
                    emit(
                        mapOf(
                            "type" to "state",
                            "state" to "ready",
                            "duration" to durationSeconds(current),
                        )
                    )
                }
                Player.STATE_ENDED -> {
                    if (lastBuffering) {
                        lastBuffering = false
                        emit(mapOf("type" to "buffering", "buffering" to false))
                    }
                    emit(mapOf("type" to "ended"))
                }
                Player.STATE_IDLE -> {
                    if (lastBuffering) {
                        lastBuffering = false
                        emit(mapOf("type" to "buffering", "buffering" to false))
                    }
                }
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            val current = controller
            emit(
                mapOf(
                    "type" to "state",
                    "state" to if (isPlaying) "playing" else "paused",
                    "duration" to durationSeconds(current),
                )
            )
        }

        override fun onPlayerError(error: PlaybackException) {
            if (lastBuffering) {
                lastBuffering = false
                emit(mapOf("type" to "buffering", "buffering" to false))
            }
            val detail = error.cause?.message ?: error.errorCodeName
            emit(
                mapOf(
                    "type" to "state",
                    "state" to "error",
                    "message" to "音频加载失败：$detail",
                )
            )
        }
    }

    init {
        methodChannel.setMethodCallHandler { call, result -> handle(call, result) }
        eventChannel.setStreamHandler(this)
        connect()
        mainHandler.postDelayed(timeTick, 50)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun emit(payload: Map<String, Any?>) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            mainHandler.post { eventSink?.success(payload) }
        } else {
            eventSink?.success(payload)
        }
    }

    private fun durationSeconds(player: Player?): Double {
        val ms = player?.duration ?: C.TIME_UNSET
        return if (ms == C.TIME_UNSET || ms < 0L) 0.0 else ms / 1000.0
    }

    private fun connect() {
        val token = SessionToken(activity, ComponentName(activity, KesongPlaybackService::class.java))
        val future = MediaController.Builder(activity, token).buildAsync()
        controllerFuture = future
        future.addListener(
            {
                mainHandler.post {
                    if (disposed) return@post
                    try {
                        val c = future.get()
                        controller = c
                        c.addListener(playerListener)
                        KesongPlaybackShared.remoteListener = { action ->
                            mainHandler.post {
                                emit(mapOf("type" to "remote", "action" to action))
                            }
                        }
                        KesongPlaybackService.instance?.onLyricsChanged()
                        val queued = ArrayList(pending)
                        pending.clear()
                        for (task in queued) task()
                    } catch (error: Exception) {
                        emit(
                            mapOf(
                                "type" to "state",
                                "state" to "error",
                                "message" to "播放服务连接失败：${error.message ?: "未知错误"}",
                            )
                        )
                        pending.clear()
                    }
                }
            },
            Executor { it.run() },
        )
    }

    private fun runWhenConnected(task: () -> Unit) {
        if (controller != null) {
            task()
        } else {
            pending.addLast(task)
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setLyricLines" -> {
                setLyricLines(call)
                result.success(null)
            }
            "switchWithPreload" -> {
                runWhenConnected {
                    val svc = KesongPlaybackService.instance
                    if (svc == null || controller == null) {
                        result.success(mapOf("switched" to false, "position" to 0.0, "reason" to "no-service"))
                    } else {
                        handleSwitchWithPreload(svc, call, result)
                    }
                }
            }
            "getState" -> {
                val c = controller
                if (c == null) {
                    result.success(
                        mapOf(
                            "playing" to false,
                            "position" to 0.0,
                            "duration" to 0.0,
                            "rate" to 1.0,
                            "buffering" to false,
                        )
                    )
                } else {
                    result.success(
                        mapOf(
                            "playing" to c.isPlaying,
                            "position" to c.currentPosition.coerceAtLeast(0L) / 1000.0,
                            "duration" to durationSeconds(c),
                            "rate" to c.playbackParameters.speed.toDouble(),
                            "buffering" to (c.playbackState == Player.STATE_BUFFERING),
                        )
                    )
                }
            }
            else -> runWhenConnected {
                val c = controller
                if (c == null) {
                    result.error("not_connected", "播放服务尚未连接", null)
                    return@runWhenConnected
                }
                dispatch(c, call, result)
            }
        }
    }

    private fun cancelPendingSeamlessSwitch(method: String) {
        if (method in setOf("load", "stop", "seek", "pause", "toggle", "play")) {
            seamlessSwitcher?.cancel("user-$method")
        }
    }

    private fun dispatch(c: MediaController, call: MethodCall, result: MethodChannel.Result) {
        cancelPendingSeamlessSwitch(call.method)
        when (call.method) {
            "load" -> load(c, call, result)
            "play" -> {
                c.play()
                result.success(null)
            }
            "pause" -> {
                c.pause()
                result.success(null)
            }
            "toggle" -> {
                if (c.isPlaying) c.pause() else c.play()
                result.success(null)
            }
            "seek" -> {
                val position = (call.argument<Any>("position") as? Number)?.toDouble() ?: 0.0
                val ms = if (position.isFinite() && position > 0) (position * 1000).toLong() else 0L
                prefetchHintSent = false
                c.seekTo(ms)
                result.success(null)
            }
            "setRate" -> {
                val raw = (call.argument<Any>("rate") as? Number)?.toDouble() ?: 1.0
                val rate = if (raw.isFinite()) raw.coerceIn(0.5, 2.0) else 1.0
                seamlessSwitcher?.updateRate(rate.toFloat())
                c.setPlaybackParameters(PlaybackParameters(rate.toFloat()))
                result.success(null)
            }
            "stop" -> {
                c.stop()
                c.clearMediaItems()
                mainHandler.post { KesongPlaybackService.instance?.onLyricsChanged() }
                lastBuffering = false
                prefetchHintSent = false
                emit(mapOf("type" to "state", "state" to "stopped"))
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun load(c: MediaController, call: MethodCall, result: MethodChannel.Result) {
        val url = call.argument<String>("url") ?: ""
        if (url.isBlank()) {
            result.error("bad_args", "缺少音频地址", null)
            return
        }
        val title = call.argument<String>("title") ?: ""
        val artist = call.argument<String>("artist") ?: ""
        val album = call.argument<String>("album") ?: ""
        val cover = call.argument<String>("cover") ?: ""
        val rawRate = (call.argument<Any>("rate") as? Number)?.toDouble() ?: 1.0
        val rate = if (rawRate.isFinite()) rawRate.coerceIn(0.5, 2.0) else 1.0
        val rawStartAt = (call.argument<Any>("startAt") as? Number)?.toDouble() ?: 0.0
        val startAtMs = if (rawStartAt.isFinite() && rawStartAt > 0) (rawStartAt * 1000).toLong() else 0L

        KesongPlaybackShared.headers = headersOf(call)

        val metadata = MediaMetadata.Builder()
            .setTitle(title)
            .setArtist(artist)
            .setAlbumTitle(album)
            .setIsPlayable(true)
            .apply { artworkUriOf(cover)?.let { setArtworkUri(it) } }
            .build()
        val mediaItem = MediaItem.Builder()
            .setUri(uriOf(url))
            .setMediaMetadata(metadata)
            .build()

        prefetchHintSent = false
        c.setMediaItem(mediaItem, startAtMs)
        c.prepare()
        c.setPlaybackParameters(PlaybackParameters(rate.toFloat()))
        result.success(null)
    }

    private fun handleSwitchWithPreload(
        service: KesongPlaybackService,
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val url = call.argument<String>("url") ?: ""
        if (url.isBlank()) {
            result.error("bad_args", "缺少音频地址", null)
            return
        }
        val switcher = (seamlessSwitcher?.takeIf { it.serviceRef() === service })
            ?: KesongSeamlessSwitcher(service).also { seamlessSwitcher = it }

        val title = call.argument<String>("title") ?: ""
        val artist = call.argument<String>("artist") ?: ""
        val album = call.argument<String>("album") ?: ""
        val cover = call.argument<String>("cover") ?: ""
        val rawRate = (call.argument<Any>("rate") as? Number)?.toDouble() ?: 1.0
        val rate = (if (rawRate.isFinite()) rawRate.coerceIn(0.5, 2.0) else 1.0).toFloat()
        val duration = (call.argument<Any>("duration") as? Number)?.toDouble() ?: 0.0
        val timeoutMs = ((call.argument<Any>("timeoutMs") as? Number)?.toLong() ?: 8000L).coerceIn(1000L, 20000L)
        val headers = headersOf(call)

        val metadata = MediaMetadata.Builder()
            .setTitle(title)
            .setArtist(artist)
            .setAlbumTitle(album)
            .setIsPlayable(true)
            .apply { artworkUriOf(cover)?.let { setArtworkUri(it) } }
            .build()
        val mediaItem = MediaItem.Builder()
            .setUri(uriOf(url))
            .setMediaMetadata(metadata)
            .build()

        switcher.start(
            mediaItem = mediaItem,
            headers = headers,
            rate = rate,
            expectedDurationSec = duration,
            timeoutMs = timeoutMs,
        ) { switched, position, reason ->
            mainHandler.post {
                if (disposed) {
                    result.success(mapOf("switched" to false, "position" to 0.0, "reason" to "disposed"))
                    return@post
                }
                if (switched) {
                    val active = service.activeExoPlayer()
                    emit(
                        mapOf(
                            "type" to "time",
                            "position" to position,
                            "duration" to durationSeconds(active),
                            "playing" to (active?.isPlaying ?: false),
                        )
                    )
                    emit(
                        mapOf(
                            "type" to "state",
                            "state" to if (active?.isPlaying == true) "playing" else "paused",
                            "duration" to durationSeconds(active),
                        )
                    )
                }
                result.success(
                    mapOf(
                        "switched" to switched,
                        "position" to position,
                        "reason" to (reason ?: ""),
                    )
                )
            }
        }
    }

    private fun uriOf(raw: String): Uri {
        val trimmed = raw.trim()
        if (trimmed.startsWith("/")) return Uri.fromFile(File(trimmed))
        return Uri.parse(trimmed)
    }

    private fun artworkUriOf(raw: String): Uri? {
        if (raw.isBlank()) return null
        val trimmed = raw.trim()
        if (trimmed.startsWith("/")) return Uri.fromFile(File(trimmed))
        return Uri.parse(trimmed)
    }

    private fun headersOf(call: MethodCall): Map<String, String> {
        val raw = call.argument<Map<*, *>>("headers") ?: return emptyMap()
        val out = LinkedHashMap<String, String>()
        for ((k, v) in raw) {
            if (k is String && v is String) out[k] = v
        }
        return out
    }

    private fun setLyricLines(call: MethodCall) {
        val rawLines = call.argument<List<*>>("lines") ?: emptyList<Any>()
        val rows = ArrayList<KesongPlaybackShared.LyricLine>()
        for (item in rawLines) {
            val map = item as? Map<*, *> ?: continue
            val time = (map["t"] as? Number)?.toDouble() ?: continue
            if (!time.isFinite()) continue
            val text = (map["text"] as? String)?.trim() ?: ""
            if (text.isEmpty()) continue
            rows.add(KesongPlaybackShared.LyricLine(time, text))
        }
        rows.sortBy { it.time }
        val offsetRaw = (call.argument<Any>("offset") as? Number)?.toDouble() ?: 0.0
        val offset = if (offsetRaw.isFinite()) offsetRaw else 0.0
        val share = call.argument<Boolean>("share") ?: true
        KesongPlaybackShared.lines = rows
        KesongPlaybackShared.offset = offset
        KesongPlaybackShared.share = share
        KesongPlaybackService.instance?.onLyricsChanged()
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        mainHandler.removeCallbacks(timeTick)
        seamlessSwitcher?.dispose()
        seamlessSwitcher = null
        KesongPlaybackShared.remoteListener = null
        controller?.removeListener(playerListener)
        controller?.release()
        controller = null
        val future = controllerFuture
        if (future != null && !future.isDone) {
            MediaController.releaseFuture(future)
        }
        controllerFuture = null
        pending.clear()
    }
}