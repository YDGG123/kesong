package com.yd.kesong.music

import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.CommandButton
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionResult
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture

/** 原生播放内核与 Dart/会话共享的歌词与请求头状态（同一进程内）。 */
object KesongPlaybackShared {
    data class LyricLine(val time: Double, val text: String)

    @Volatile
    var lines: List<LyricLine> = emptyList()

    @Volatile
    var offset: Double = 0.0

    @Volatile
    var share: Boolean = true

    @Volatile
    var headers: Map<String, String> = emptyMap()

    @Volatile
    var remoteListener: ((String) -> Unit)? = null
}

private const val ACTION_NEXT = "com.yd.kesong.music.NEXT"
private const val ACTION_PREV = "com.yd.kesong.music.PREV"
private const val UA =
    "Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) " +
        "Chrome/126.0.0.0 Mobile Safari/537.36"

/**
 * 播放器代理：把 MediaMetadata 动态替换成「当前歌词句」，
 * 并在歌词句切换时手动通知 MediaSession 的监听器，让系统媒体控件 / 蓝牙 AVRCP / 手表
 * 在不重启 ExoPlayer 播放的前提下拿到最新歌词（与 iOS Now Playing 行为对齐）。
 */
class LyricPlayer(
    base: Player,
    private val metadataProvider: () -> MediaMetadata,
) : SwitchablePlayer(base) {
    override fun getMediaMetadata(): MediaMetadata = metadataProvider()

    fun dispatchMetadata(metadata: MediaMetadata) {
        for (listener in listeners) {
            listener.onMediaMetadataChanged(metadata)
        }
    }
}

/**
 * Android 原生播放服务：ExoPlayer + Media3 MediaSession + 前台媒体通知。
 * 负责：后台播放、音频焦点/耳机拔出暂停、通知栏/蓝牙控制、锁屏与穿戴设备歌词元数据。
 */
class KesongPlaybackService : MediaSessionService() {
    private var player: ExoPlayer? = null
    private var standbyExo: ExoPlayer? = null
    private var standbyHeaders: Map<String, String> = emptyMap()
    private var corePlayerListener: Player.Listener? = null
    private var session: MediaSession? = null
    private var lyricPlayer: LyricPlayer? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var trackTitle = ""
    private var artist = ""
    private var album = ""
    private var coverUri: Uri? = null
    private var lyricLine = ""
    private var lastDispatched: MediaMetadata? = null

    private val notificationTicker = object : Runnable {
        override fun run() {
            val current = player ?: return
            if (current.isPlaying) syncLyric()
            mainHandler.postDelayed(this, 100)
        }
    }

    override fun onCreate() {
        super.onCreate()
        instance = this

        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()

        fun createHttpFactory(headersProvider: () -> Map<String, String>) = object : DataSource.Factory {
            override fun createDataSource(): DataSource {
                val factory = DefaultHttpDataSource.Factory()
                    .setAllowCrossProtocolRedirects(true)
                    .setConnectTimeoutMs(15_000)
                    .setReadTimeoutMs(30_000)
                    .setUserAgent(UA)
                val headers = headersProvider()
                if (headers.isNotEmpty()) {
                    factory.setDefaultRequestProperties(headers)
                }
                return factory.createDataSource()
            }
        }

        fun buildExo(headersProvider: () -> Map<String, String>, handleFocus: Boolean): ExoPlayer {
            val dataSourceFactory = DefaultDataSource.Factory(this, createHttpFactory(headersProvider))
            val mediaSourceFactory = DefaultMediaSourceFactory(this)
                .setDataSourceFactory(dataSourceFactory)
            return ExoPlayer.Builder(this)
                .setMediaSourceFactory(mediaSourceFactory)
                .setAudioAttributes(audioAttributes, handleFocus)
                .setHandleAudioBecomingNoisy(handleFocus)
                .setWakeMode(C.WAKE_MODE_NETWORK)
                .build()
        }

        player = buildExo({ KesongPlaybackShared.headers }, handleFocus = true)
        // 备用播放器只做后台静音预加载与预滚动：绝不抢占音频焦点、不处理拔耳机噪声。
        standbyExo = buildExo({ standbyHeaders }, handleFocus = false)
        standbyExo?.volume = 0f

        val exo = player!!
        val wrapped = LyricPlayer(exo) { buildMetadata() }
        lyricPlayer = wrapped

        val buttons = listOf(
            CommandButton.Builder(CommandButton.ICON_PREVIOUS)
                .setSessionCommand(SessionCommand(ACTION_PREV, Bundle.EMPTY))
                .setDisplayName("上一首")
                .setSlots(CommandButton.SLOT_BACK)
                .build(),
            CommandButton.Builder(CommandButton.ICON_NEXT)
                .setSessionCommand(SessionCommand(ACTION_NEXT, Bundle.EMPTY))
                .setDisplayName("下一首")
                .setSlots(CommandButton.SLOT_FORWARD)
                .build(),
        )

        fun accepted(session: MediaSession, controller: MediaSession.ControllerInfo): MediaSession.ConnectionResult {
            val base = MediaSession.ConnectionResult.AcceptedResultBuilder(session, controller).build()
            val commands = base.availableSessionCommands.buildUpon()
                .add(SessionCommand(ACTION_NEXT, Bundle.EMPTY))
                .add(SessionCommand(ACTION_PREV, Bundle.EMPTY))
                .build()
            return MediaSession.ConnectionResult.AcceptedResultBuilder(session)
                .setAvailableSessionCommands(commands)
                .setAvailablePlayerCommands(base.availablePlayerCommands)
                .setMediaButtonPreferences(buttons)
                .build()
        }

        val callback = object : MediaSession.Callback {
            override fun onConnect(
                session: MediaSession,
                controller: MediaSession.ControllerInfo,
            ): MediaSession.ConnectionResult = accepted(session, controller)

            override fun onConnectAsync(
                session: MediaSession,
                controller: MediaSession.ControllerInfo,
            ): ListenableFuture<MediaSession.ConnectionResult> =
                Futures.immediateFuture(accepted(session, controller))

            override fun onMediaButtonEvent(
                session: MediaSession,
                controllerInfo: MediaSession.ControllerInfo,
                intent: Intent,
            ): Boolean {
                if (intent.action == Intent.ACTION_MEDIA_BUTTON) {
                    val event: KeyEvent? = intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT)
                    if (event != null) {
                        when (event.keyCode) {
                            KeyEvent.KEYCODE_MEDIA_NEXT -> {
                                KesongPlaybackShared.remoteListener?.invoke("next")
                                return true
                            }
                            KeyEvent.KEYCODE_MEDIA_PREVIOUS -> {
                                KesongPlaybackShared.remoteListener?.invoke("prev")
                                return true
                            }
                        }
                    }
                }
                return super.onMediaButtonEvent(session, controllerInfo, intent)
            }

            override fun onCustomCommand(
                session: MediaSession,
                controller: MediaSession.ControllerInfo,
                customCommand: SessionCommand,
                args: Bundle,
            ): ListenableFuture<SessionResult> {
                when (customCommand.customAction) {
                    ACTION_NEXT -> {
                        KesongPlaybackShared.remoteListener?.invoke("next")
                        return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
                    }
                    ACTION_PREV -> {
                        KesongPlaybackShared.remoteListener?.invoke("prev")
                        return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
                    }
                }
                return super.onCustomCommand(session, controller, customCommand, args)
            }
        }

        val builder = MediaSession.Builder(this, wrapped)
            .setCallback(callback)
            .setMediaButtonPreferences(buttons)
            .setPeriodicPositionUpdateEnabled(true)
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        if (launchIntent != null) {
            val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            builder.setSessionActivity(PendingIntent.getActivity(this, 0, launchIntent, flags))
        }
        session = builder.build()

        val coreListener = object : Player.Listener {
            override fun onMediaMetadataChanged(mediaMetadata: MediaMetadata) {
                trackTitle = mediaMetadata.title?.toString() ?: ""
                artist = mediaMetadata.artist?.toString() ?: ""
                album = mediaMetadata.albumTitle?.toString() ?: ""
                coverUri = mediaMetadata.artworkUri
                mainHandler.post {
                    lyricLine = lyricTextAt((player?.currentPosition ?: 0L) / 1000.0)
                    lastDispatched = null
                    dispatchMetadata()
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (isPlaying) syncLyric()
            }

            override fun onPositionDiscontinuity(
                oldPosition: Player.PositionInfo,
                newPosition: Player.PositionInfo,
                reason: Int,
            ) {
                syncLyric()
            }
        }
        corePlayerListener = coreListener
        exo.addListener(coreListener)

        mainHandler.postDelayed(notificationTicker, 100)
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        val current = player ?: return
        if (!current.playWhenReady || current.mediaItemCount == 0 ||
            current.playbackState == Player.STATE_ENDED
        ) {
            stopSelf()
        }
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(notificationTicker)
        instance = null
        session?.release()
        session = null
        lyricPlayer = null
        player?.release()
        player = null
        standbyExo?.release()
        standbyExo = null
        super.onDestroy()
    }

    // MARK: - 歌词 → 系统媒体元数据

    fun onLyricsChanged() {
        lyricLine = lyricTextAt((player?.currentPosition ?: 0L) / 1000.0)
        lastDispatched = null
        dispatchMetadata()
    }

    private fun lyricTextAt(seconds: Double): String {
        val rows = KesongPlaybackShared.lines
        if (rows.isEmpty()) return ""
        val cursor = (if (seconds.isFinite()) seconds else 0.0) + KesongPlaybackShared.offset
        var line = ""
        for (row in rows) {
            if (row.time <= cursor) line = row.text else break
        }
        return line
    }

    private fun syncLyric() {
        val current = player ?: return
        val line = lyricTextAt(current.currentPosition / 1000.0)
        if (line == lyricLine) return
        lyricLine = line
        dispatchMetadata()
    }

    private fun buildMetadata(): MediaMetadata {
        val singing = lyricLine.isNotEmpty() && KesongPlaybackShared.share
        val builder = MediaMetadata.Builder()
            .setTitle(if (singing) lyricLine else trackTitle)
            .setArtist(artist)
            .setAlbumTitle(if (singing) trackTitle else album)
            .setIsPlayable(true)
        if (coverUri != null) builder.setArtworkUri(coverUri)
        return builder.build()
    }

    private fun dispatchMetadata() {
        val metadata = buildMetadata()
        if (metadata == lastDispatched) return
        lastDispatched = metadata
        lyricPlayer?.dispatchMetadata(metadata)
    }

    // MARK: - 后台无损预加载与无缝换流支持

    fun activeExoPlayer(): ExoPlayer? = player

    fun standbyExoPlayer(): ExoPlayer? = standbyExo

    fun lyricPlayerProxy(): LyricPlayer? = lyricPlayer

    fun setStandbyRequestHeaders(headers: Map<String, String>) {
        standbyHeaders = headers
    }

    /**
     * 把当前 MediaSession 的 LyricPlayer 指向备用 ExoPlayer，并交换主/备槽位引用。
     * MediaSession 与 MediaController 本身不重建，锁屏/蓝牙控制保持连续。
     */
    fun switchActiveToStandby(syncSharedHeaders: Boolean) {
        val old = player ?: return
        val next = standbyExo ?: return
        lyricPlayer?.switchTarget(next, true)
        player = next
        standbyExo = old

        corePlayerListener?.let { listener ->
            old.removeListener(listener)
            next.addListener(listener)
        }
        val md = next.mediaMetadata
        if (md != null) {
            trackTitle = md.title?.toString() ?: trackTitle
            artist = md.artist?.toString() ?: artist
            album = md.albumTitle?.toString() ?: album
            if (md.artworkUri != null) coverUri = md.artworkUri
        }
        lyricLine = lyricTextAt((next.currentPosition.coerceAtLeast(0L)) / 1000.0)
        lastDispatched = null
        dispatchMetadata()
        if (syncSharedHeaders) {
            KesongPlaybackShared.headers = standbyHeaders
        }
    }

    fun syncSharedHeadersFromStandby() {
        KesongPlaybackShared.headers = standbyHeaders
    }

    companion object {
        @Volatile
        var instance: KesongPlaybackService? = null
            private set
    }
}