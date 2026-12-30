package com.yd.kesong.music

import android.content.Context
import androidx.media3.common.AudioAttributes
import androidx.media3.common.Format
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.audio.AudioOffloadSupport
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink

/**
 * 定制音频渲染器：强制 PCM16 输出并挂入 [KesongAudioProcessor]。
 *
 * V1 固定关闭浮点输出和 offload：保证所有来源（含 24-bit/浮点无损）都经过同一 PCM16 链路，
 * 代价是 24-bit 无损先转 16-bit 再过 DSP。后续若要保留高位深，再单独升级为浮点链路并在真机验证。
 */
internal class KesongRenderersFactory(context: Context) : DefaultRenderersFactory(context) {
    override fun buildAudioSink(
        context: Context,
        enableFloatOutput: Boolean,
        enableAudioTrackPlaybackParams: Boolean,
    ): AudioSink {
        val chain = DefaultAudioSink.DefaultAudioProcessorChain(KesongAudioProcessor())
        return DefaultAudioSink.Builder(context)
            .setEnableFloatOutput(false)
            .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
            .setAudioProcessorChain(chain)
            .setAudioOffloadSupportProvider(object : DefaultAudioSink.AudioOffloadSupportProvider {
                override fun getAudioOffloadSupport(
                    format: Format,
                    audioAttributes: AudioAttributes,
                ): AudioOffloadSupport = AudioOffloadSupport.DEFAULT_UNSUPPORTED
            })
            .build()
    }
}
