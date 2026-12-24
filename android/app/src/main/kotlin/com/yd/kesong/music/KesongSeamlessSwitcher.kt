package com.yd.kesong.music

import android.os.Handler
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import kotlin.math.abs

/**
 * Android 无损「先播 320K、后台补无损」的无缝切换状态机。
 *
 * 原则：旧流在新流完全就绪并完成位置对齐前绝不停、绝不 seek；
 * 备用 ExoPlayer 以 volume = 0 在后台静音预滚动，与主播放器误差压到 ≤35ms 且前方有 ≥1.2s 已缓冲数据后，
 * 通过 LyricPlayer 切换 target（MediaSession/通知栏/耳机按键不重建），做 160ms 交叉淡入淡出。
 * 任何超时/失败/用户中途干预都只清理备用流，主 320K 保持原样继续播放。
 */
class KesongSeamlessSwitcher(
    private val service: KesongPlaybackService,
) {
    fun interface Callback {
        fun onSwitchFinished(switched: Boolean, position: Double, reason: String?)
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    private inner class Job(
        val mediaItem: MediaItem,
        var rate: Float,
        val expectedDurationSec: Double,
        val timeoutMs: Long,
        val callback: Callback,
        val initiallyPlaying: Boolean,
    ) {
        var completed = false
        var crossfadeStarted = false
        var readyHandled = false
        var startedPreRoll = false
        var pausedSeekIssued = false
        var pausedSeekAtMs = 0L
        var pausedTargetMs = 0L
        var lastRealignAtMs = 0L
        var attachedTo: ExoPlayer? = null

        private val timeoutRunnable = Runnable {
            safeRun {
                if (!completed && !crossfadeStarted) finish(false, "timeout")
            }
        }

        private val alignRunnable = object : Runnable {
            override fun run() {
                if (completed || crossfadeStarted) return
                safeRun { tickAlign() }
                if (!completed && !crossfadeStarted) {
                    mainHandler.postDelayed(this, 25L)
                }
            }
        }

        val standbyListener = object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_ENDED) {
                    mainHandler.post {
                        safeRun {
                            if (!completed && !crossfadeStarted) finish(false, "standby-ended")
                        }
                    }
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                mainHandler.post {
                    safeRun {
                        if (!completed && !crossfadeStarted) finish(false, "standby-error")
                    }
                }
            }
        }

        fun schedule() {
            mainHandler.postDelayed(timeoutRunnable, timeoutMs)
            mainHandler.postDelayed(alignRunnable, 25L)
        }

        private fun tickAlign() {
            val active = service.activeExoPlayer() ?: return finish(false, "no-main")
            val standby = service.standbyExoPlayer() ?: return finish(false, "no-standby")
            if (KesongPlaybackService.instance !== service || active === standby) {
                return finish(false, "service-changed")
            }
            if (active.playbackState == Player.STATE_ENDED || active.playbackState == Player.STATE_IDLE) {
                return finish(false, "main-not-playing")
            }
            if (standby.playbackState != Player.STATE_READY) return

            // 首次进入 READY：校验真实时长是否与原曲一致，防止跨源换到剪辑版导致错位。
            if (!readyHandled) {
                readyHandled = true
                val mainDurMs = if (active.duration != C.TIME_UNSET && active.duration > 0L) {
                    active.duration
                } else {
                    (expectedDurationSec * 1000.0).toLong()
                }
                val newDurMs = standby.duration
                if (newDurMs != C.TIME_UNSET && newDurMs > 0L && mainDurMs > 0L &&
                    abs(newDurMs - mainDurMs) > 1500L
                ) {
                    return finish(false, "duration-mismatch")
                }
            }

            if (initiallyPlaying) {
                // 用户在预加载途中主动暂停了原曲：放弃本次换流，不打扰用户暂停意图。
                if (!active.playWhenReady) {
                    return finish(false, "user-paused")
                }
                val mainPos = active.currentPosition.coerceAtLeast(0L)
                if (!startedPreRoll) {
                    startedPreRoll = true
                    standby.seekTo(mainPos)
                    standby.play()
                    return
                }
                if (!standby.isPlaying) return
                val subPos = standby.currentPosition.coerceAtLeast(0L)
                val diff = abs(mainPos - subPos)
                if (diff > 120L) {
                    val now = System.currentTimeMillis()
                    if (now - lastRealignAtMs >= 300L) {
                        lastRealignAtMs = now
                        standby.seekTo(mainPos)
                    }
                    return
                }
                val bufferedAheadMs = standby.bufferedPosition - subPos
                if (diff <= 35L && bufferedAheadMs >= 1200L) {
                    beginCrossfade(standby)
                }
            } else {
                // 原曲处于暂停态：备用流静音 seek 到当前位置并停稳后直接切换，下次点播放即无损。
                if (!pausedSeekIssued) {
                    pausedTargetMs = active.currentPosition.coerceAtLeast(0L)
                    pausedSeekAtMs = System.currentTimeMillis()
                    pausedSeekIssued = true
                    standby.volume = 0f
                    standby.pause()
                    standby.seekTo(pausedTargetMs)
                    return
                }
                val settled = abs(standby.currentPosition - pausedTargetMs) <= 400L &&
                    System.currentTimeMillis() - pausedSeekAtMs >= 60L
                if (settled) {
                    performPausedSwitch(standby, active)
                }
            }
        }

        private fun performPausedSwitch(standby: ExoPlayer, active: ExoPlayer) {
            if (completed || crossfadeStarted) return
            crossfadeStarted = true
            standby.volume = 1f
            standby.pause()
            service.switchActiveToStandby(syncSharedHeaders = true)
            cleanupOld(active)
            val pos = standby.currentPosition.coerceAtLeast(0L) / 1000.0
            finishInternal(true, pos, null)
        }

        private fun beginCrossfade(next: ExoPlayer) {
            val old = service.activeExoPlayer() ?: return finish(false, "no-main")
            crossfadeStarted = true

            // target 先切到新流：此刻起 MediaSession/锁屏/外部暂停/seek 全部作用于新流。
            service.switchActiveToStandby(syncSharedHeaders = false)

            var step = 0
            val totalSteps = 10
            val ticker = object : Runnable {
                override fun run() {
                    if (completed) return
                    safeRun {
                        step++
                        val ratio = step.toFloat() / totalSteps.toFloat()
                        next.volume = ratio.coerceIn(0f, 1f)
                        old.volume = (1f - ratio).coerceIn(0f, 1f)
                        if (step < totalSteps) {
                            mainHandler.postDelayed(this, 16L)
                        } else {
                            val stillCurrent = next.currentMediaItem == mediaItem
                            if (stillCurrent) {
                                next.volume = 1f
                                service.syncSharedHeadersFromStandby()
                                val pos = next.currentPosition.coerceAtLeast(0L) / 1000.0
                                cleanupOld(old)
                                finishInternal(true, pos, null)
                            } else {
                                cleanupOld(old)
                                finishInternal(false, 0.0, "replaced-during-crossfade")
                            }
                        }
                    }
                }
            }
            mainHandler.postDelayed(ticker, 16L)
        }

        private fun cleanupOld(old: ExoPlayer) {
            try {
                old.volume = 1f
                old.pause()
                old.stop()
                old.clearMediaItems()
            } catch (_: Throwable) {
            }
        }

        fun cancelAndReport(reason: String) {
            finish(false, reason)
        }

        fun disposeQuietly() {
            finishInternal(false, 0.0, "disposed", report = true)
        }

        fun serviceRef(): KesongPlaybackService = service

        fun updateRate(newRate: Float) {
            if (completed) return
            rate = newRate
            try {
                service.standbyExoPlayer()?.setPlaybackParameters(PlaybackParameters(newRate))
            } catch (_: Throwable) {
            }
        }

        private fun finish(ok: Boolean, reason: String?) {
            finishInternal(ok, 0.0, reason, report = true)
        }

        private fun finishInternal(
            ok: Boolean,
            position: Double,
            reason: String?,
            report: Boolean = true,
        ) {
            if (completed) return
            completed = true
            mainHandler.removeCallbacks(timeoutRunnable)
            mainHandler.removeCallbacks(alignRunnable)
            try {
                val standby = service.standbyExoPlayer()
                attachedTo?.removeListener(standbyListener)
                attachedTo = null
                if (!ok && standby != null && standby !== service.activeExoPlayer()) {
                    standby.volume = 0f
                    standby.pause()
                    standby.stop()
                    standby.clearMediaItems()
                }
            } catch (_: Throwable) {
            }
            if (currentJob === this) currentJob = null
            if (report) {
                callback.onSwitchFinished(ok, position, reason)
            }
        }

        private fun safeRun(block: () -> Unit) {
            try {
                block()
            } catch (t: Throwable) {
                if (!completed && !crossfadeStarted) finish(false, "exception")
            }
        }
    }

    private var currentJob: Job? = null

    fun start(
        mediaItem: MediaItem,
        headers: Map<String, String>,
        rate: Float,
        expectedDurationSec: Double,
        timeoutMs: Long,
        callback: Callback,
    ) {
        cancel("replaced")
        val active = service.activeExoPlayer()
        val standby = service.standbyExoPlayer()
        if (active == null || standby == null || active === standby ||
            KesongPlaybackService.instance !== service
        ) {
            mainHandler.post { callback.onSwitchFinished(false, 0.0, "no-player") }
            return
        }
        if (active.playbackState != Player.STATE_READY) {
            mainHandler.post { callback.onSwitchFinished(false, 0.0, "main-not-ready") }
            return
        }
        service.setStandbyRequestHeaders(headers)
        try {
            standby.volume = 0f
            standby.pause()
            standby.stop()
            standby.clearMediaItems()
            standby.setPlaybackParameters(PlaybackParameters(rate))
        } catch (t: Throwable) {
            mainHandler.post { callback.onSwitchFinished(false, 0.0, "standby-reset-failed") }
            return
        }

        val job = Job(
            mediaItem = mediaItem,
            rate = rate,
            expectedDurationSec = expectedDurationSec,
            timeoutMs = timeoutMs,
            callback = callback,
            initiallyPlaying = active.playWhenReady,
        )
        currentJob = job
        job.attachedTo = standby
        standby.addListener(job.standbyListener)
        standby.setMediaItem(mediaItem)
        standby.prepare()
        job.schedule()
    }

    /** 外部用户主动操作（切歌/暂停/拖动/停止）时取消尚未进入 crossfade 的后台换流。 */
    fun cancel(reason: String) {
        val job = currentJob ?: return
        if (job.crossfadeStarted) {
            // crossfade 只有 160ms 且不改变新流的 play/pause 状态，让音量交接自然收尾即可。
            return
        }
        currentJob = null
        job.cancelAndReport(reason)
    }

    fun dispose() {
        val job = currentJob ?: return
        currentJob = null
        job.disposeQuietly()
    }

    fun serviceRef(): KesongPlaybackService = service

        fun updateRate(newRate: Float) {
        currentJob?.updateRate(newRate)
    }

    private fun safeRun(block: () -> Unit) {
        try {
            block()
        } catch (_: Throwable) {
        }
    }
}
