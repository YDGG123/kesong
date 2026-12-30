package com.yd.kesong.music

import java.nio.ByteBuffer

/** JNI 桥：共享 C++ DSP 核（native/dsp/kesong_dsp.cpp）。 */
internal object KsDspNative {
    private val loaded: Boolean = try {
        System.loadLibrary("kesong_dsp")
        true
    } catch (_: Throwable) {
        false
    }

    val available: Boolean get() = loaded

    external fun nativeCreate(sampleRate: Float, channels: Int): Long

    external fun nativeDestroy(handle: Long)

    external fun nativeReset(handle: Long)

    external fun nativeSetTarget(
        revision: Int,
        enabled: Boolean,
        autoPreamp: Boolean,
        limiter: Boolean,
        preampDb: Double,
        bands: DoubleArray,
        bassDb: Double,
        trebleDb: Double,
        stereoWidth: Double,
        autoEqEnabled: Boolean,
        autoEqPreampDb: Double,
        autoEqTypes: IntArray,
        autoEqFcHz: DoubleArray,
        autoEqGainDb: DoubleArray,
        autoEqQ: DoubleArray,
    ): Int

    external fun nativeProcessI16Direct(
        handle: Long,
        input: ByteBuffer,
        inputOffsetBytes: Int,
        output: ByteBuffer,
        frames: Int,
    ): Boolean

    external fun nativeProcessI16Array(
        handle: Long,
        input: ByteArray,
        inputOffsetBytes: Int,
        output: ByteArray,
        frames: Int,
    ): Boolean
}
