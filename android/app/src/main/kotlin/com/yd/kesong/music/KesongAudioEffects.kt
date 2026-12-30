package com.yd.kesong.music

import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Dart ↔ 原生音效通道：`com.yd.kesong.music/audio_effects`。
 * 配置写入共享 C++ DSP 核的全局目标快照，实时线程按 64 帧块平滑逼近。
 */
class KesongAudioEffects(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, CHANNEL)
    @Volatile private var lastEnabled: Boolean = false
    @Volatile private var lastRevision: Int = 0

    init {
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setConfig" -> setConfig(call, result)
            "getState" -> result.success(
                mapOf(
                    "enabled" to lastEnabled,
                    "revision" to lastRevision,
                    "attached" to processorAttached,
                    "applied" to true,
                )
            )
            else -> result.notImplemented()
        }
    }

    private fun setConfig(call: MethodCall, result: MethodChannel.Result) {
        val revision = (call.argument<Number>("revision") ?: (lastRevision + 1)).toInt()
        val enabled = call.argument<Boolean>("enabled") ?: false
        val autoPreamp = call.argument<Boolean>("autoPreamp") ?: true
        val limiter = call.argument<Boolean>("limiter") ?: true
        val preampDb = (call.argument<Number>("preampDb") ?: 0.0).toDouble()
        val bassDb = (call.argument<Number>("bassDb") ?: 0.0).toDouble()
        val trebleDb = (call.argument<Number>("trebleDb") ?: 0.0).toDouble()
        val stereoWidth = (call.argument<Number>("stereoWidth") ?: 1.0).toDouble()
        val rawBands = call.argument<List<Number>>("bands")
        val bands = DoubleArray(BAND_COUNT)
        if (rawBands != null) {
            for (i in 0 until minOf(BAND_COUNT, rawBands.size)) {
                bands[i] = rawBands[i].toDouble()
            }
        }
        val autoEq = call.argument<Map<String, Any?>>("autoEq")
        val autoEqEnabled = autoEq?.get("enabled") as? Boolean ?: false
        val autoEqPreampDb = (autoEq?.get("preampDb") as? Number)?.toDouble() ?: 0.0
        val autoEqTypes = IntArray(AUTOEQ_MAX_FILTERS)
        val autoEqFcHz = DoubleArray(AUTOEQ_MAX_FILTERS)
        val autoEqGainDb = DoubleArray(AUTOEQ_MAX_FILTERS)
        val autoEqQ = DoubleArray(AUTOEQ_MAX_FILTERS)
        val rawFilters = autoEq?.get("filters") as? List<*>
        if (rawFilters != null) {
            var count = 0
            for (entry in rawFilters) {
                if (count >= AUTOEQ_MAX_FILTERS) break
                val filter = entry as? Map<*, *> ?: continue
                val type = when ((filter["type"] as? String)?.uppercase()) {
                    "PK" -> 1
                    "LSC" -> 2
                    "HSC" -> 3
                    else -> 0
                }
                if (type == 0) continue
                autoEqTypes[count] = type
                autoEqFcHz[count] = (filter["fcHz"] as? Number)?.toDouble() ?: 1000.0
                autoEqGainDb[count] = (filter["gainDb"] as? Number)?.toDouble() ?: 0.0
                autoEqQ[count] = (filter["q"] as? Number)?.toDouble() ?: 0.7071067811865476
                count += 1
            }
        }
        lastEnabled = enabled
        lastRevision = revision
        var applied = false
        if (KsDspNative.available) {
            try {
                KsDspNative.nativeSetTarget(
                    revision = revision,
                    enabled = enabled,
                    autoPreamp = autoPreamp,
                    limiter = limiter,
                    preampDb = preampDb,
                    bands = bands,
                    bassDb = bassDb,
                    trebleDb = trebleDb,
                    stereoWidth = stereoWidth,
                    autoEqEnabled = autoEqEnabled,
                    autoEqPreampDb = autoEqPreampDb,
                    autoEqTypes = autoEqTypes,
                    autoEqFcHz = autoEqFcHz,
                    autoEqGainDb = autoEqGainDb,
                    autoEqQ = autoEqQ,
                )
                applied = true
            } catch (t: Throwable) {
                Log.w(TAG, "setTarget failed", t)
            }
        }
        result.success(
            mapOf(
                "applied" to applied,
                "attached" to processorAttached,
                "revision" to revision,
            )
        )
    }

    companion object {
        private const val TAG = "KesongAudioEffects"
        private const val CHANNEL = "com.yd.kesong.music/audio_effects"
        private const val BAND_COUNT = 10
        private const val AUTOEQ_MAX_FILTERS = 10

        @Volatile private var processorAttached: Boolean = false

        internal fun setProcessorAttached(attached: Boolean) {
            processorAttached = attached
        }
    }
}
