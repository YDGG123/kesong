package com.yd.kesong.music

import android.util.Log
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import java.nio.ByteBuffer

/**
 * Media3 音频处理器：在 PCM16 阶段调用共享 C++ DSP 核。
 *
 * 始终 isActive=true，让音频管线在开关音效时保持稳定，旁路由 DSP 内部 15ms 平滑混合完成。
 * 输入非 PCM16 或声道数不支持时抛出 UnhandledAudioFormatException，交给 Media3 的转换器处理。
 */
internal class KesongAudioProcessor : BaseAudioProcessor() {
    private var handle: Long = 0L
    private var channels: Int = 2

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT) {
            throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        }
        if (inputAudioFormat.channelCount != 1 && inputAudioFormat.channelCount != 2) {
            throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        }
        channels = inputAudioFormat.channelCount
        destroyDsp()
        handle = if (KsDspNative.available) {
            try {
                KsDspNative.nativeCreate(inputAudioFormat.sampleRate.toFloat(), channels)
            } catch (t: Throwable) {
                Log.w(TAG, "DSP create failed", t)
                0L
            }
        } else {
            0L
        }
        KesongAudioEffects.setProcessorAttached(handle != 0L)
        return inputAudioFormat
    }

    override fun isActive(): Boolean = true

    override fun onFlush() {
        if (handle != 0L) {
            try {
                KsDspNative.nativeReset(handle)
            } catch (t: Throwable) {
                Log.w(TAG, "DSP reset failed", t)
            }
        }
    }

    override fun onReset() {
        destroyDsp()
        KesongAudioEffects.setProcessorAttached(false)
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val frameSize = channels * 2
        val inputPos = inputBuffer.position()
        val remaining = inputBuffer.remaining()
        val frames = remaining / frameSize
        if (frames <= 0) {
            inputBuffer.position(inputBuffer.limit())
            return
        }
        val size = frames * frameSize
        val out = replaceOutputBuffer(size)
        var ok = false
        if (handle != 0L) {
            ok = try {
                if (inputBuffer.isDirect && out.isDirect) {
                    val processed = KsDspNative.nativeProcessI16Direct(
                        handle, inputBuffer, inputPos, out, frames,
                    )
                    // JNI 直接写入 DirectByteBuffer 的原生内存，Java 侧 position 不会自动前进；
                    // 不手动推到 size，后面的 flip() 会把输出限制成 0 字节，导致整条音频被吃掉。
                    if (processed) out.position(size)
                    processed
                } else {
                    val inArray = ByteArray(size)
                    val dup = inputBuffer.duplicate()
                    dup.position(inputPos)
                    dup.get(inArray)
                    val outArray = ByteArray(size)
                    val processed = KsDspNative.nativeProcessI16Array(handle, inArray, 0, outArray, frames)
                    if (processed) out.put(outArray)
                    processed
                }
            } catch (t: Throwable) {
                Log.w(TAG, "DSP process failed", t)
                false
            }
        }
        if (!ok) {
            val dup = inputBuffer.duplicate()
            dup.position(inputPos)
            dup.limit(inputPos + size)
            out.put(dup)
        }
        inputBuffer.position(inputBuffer.limit())
        out.flip()
    }

    private fun destroyDsp() {
        val h = handle
        handle = 0L
        if (h != 0L) {
            try {
                KsDspNative.nativeDestroy(h)
            } catch (t: Throwable) {
                Log.w(TAG, "DSP destroy failed", t)
            }
        }
    }

    companion object {
        private const val TAG = "KesongAudioProcessor"
    }
}
