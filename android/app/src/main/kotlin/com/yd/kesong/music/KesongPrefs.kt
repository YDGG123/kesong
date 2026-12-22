package com.yd.kesong.music

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 键值存储桥：对应 iOS 的 UserDefaults 版本，让 Dart 不引第三方插件也能持久化
 * 设备指纹、搜索历史、本地库、缓存索引与断点续播。
 */
class KesongPrefs(context: Context, messenger: BinaryMessenger) {
    private val appContext = context.applicationContext
    private val channel = MethodChannel(messenger, "com.yd.kesong.music/prefs")
    private val prefs = appContext.getSharedPreferences("kesong_prefs", Context.MODE_PRIVATE)

    init {
        migrateLegacyPrefs()
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    /** 旧版偏好文件（改名前）整体复制到新文件后清空，旧键名由 Dart 层按需迁移。 */
    private fun migrateLegacyPrefs() {
        val legacy = appContext.getSharedPreferences("moe_prefs", Context.MODE_PRIVATE)
        val all = legacy.all
        if (all.isEmpty()) return
        val editor = prefs.edit()
        for ((key, value) in all) {
            if (!prefs.contains(key) && value is String) editor.putString(key, value)
        }
        editor.apply()
        legacy.edit().clear().apply()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "get" -> {
                val key = call.argument<String>("key")
                if (key == null) {
                    result.success(null)
                    return
                }
                result.success(prefs.getString(key, null))
            }
            "set" -> {
                val key = call.argument<String>("key")
                val value = call.argument<String>("value")
                if (key == null || value == null) {
                    result.success(false)
                    return
                }
                prefs.edit().putString(key, value).apply()
                result.success(true)
            }
            "remove" -> {
                val key = call.argument<String>("key")
                if (key != null) prefs.edit().remove(key).apply()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }
}