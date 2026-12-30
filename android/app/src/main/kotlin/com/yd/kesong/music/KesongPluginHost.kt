package com.yd.kesong.music

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

/**
 * 插件宿主通道（com.yd.kesong.music/plugin_host）：
 * - getPluginDirs：返回 filesDir 下的 kesong-plugins 与 kesong-plugin-data（自动创建）
 * - pickPluginFile：系统文件选择器选一个 .mplugin 并复制到缓存目录（取消返回 null）
 */
class KesongPluginHost(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.yd.kesong.music/plugin_host")
    private var pendingPick: MethodChannel.Result? = null
    private var pendingPickDefaultName = "plugin.mplugin"
    private val pendingImports = mutableListOf<Map<String, Any>>()

    init {
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun openPicker(
        result: MethodChannel.Result,
        title: String,
        defaultName: String,
        mimeTypes: Array<String>,
    ) {
        if (pendingPick != null) {
            result.error("busy", "文件选择器已打开", null)
            return
        }
        pendingPick = result
        pendingPickDefaultName = defaultName
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivityForResult(
                Intent.createChooser(intent, title),
                REQUEST_PICK_PLUGIN,
            )
        } catch (t: Throwable) {
            pendingPick = null
            result.error("no-ui", "无法打开文件选择器：${t.message}", null)
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getPluginDirs" -> {
                try {
                    val ctx = activity.applicationContext
                    val plugins = File(ctx.filesDir, "kesong-plugins")
                    val data = File(ctx.filesDir, "kesong-plugin-data")
                    if (!plugins.exists()) plugins.mkdirs()
                    if (!data.exists()) data.mkdirs()
                    result.success(mapOf("plugins" to plugins.absolutePath, "data" to data.absolutePath))
                } catch (t: Throwable) {
                    result.error("io", "无法创建插件目录：${t.message}", null)
                }
            }
            "openUrl" -> {
                val raw = call.argument<String>("url")
                val uri = if (raw == null) null else Uri.parse(raw)
                if (uri == null || uri.scheme != "https" || uri.host.isNullOrEmpty()) {
                    result.success(false)
                    return
                }
                try {
                    val intent = Intent(Intent.ACTION_VIEW, uri).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    activity.startActivity(intent)
                    result.success(true)
                } catch (t: Throwable) {
                    result.success(false)
                }
            }
            "takePendingPluginImports" -> {
                val items = ArrayList(pendingImports)
                pendingImports.clear()
                result.success(items)
            }
            "pickPluginFile" -> openPicker(result, "选择插件文件", "plugin.mplugin", arrayOf(
                "application/octet-stream",
                "application/zip",
                "application/x-zip-compressed",
            ))
            "pickLxScriptFile" -> openPicker(result, "选择洛雪音源脚本", "source.js", arrayOf(
                "text/*",
                "application/javascript",
                "application/x-javascript",
                "application/json",
                "application/octet-stream",
            ))
            "pickAudioEffectsPresetFile" -> openPicker(result, "选择音效预设文件", "effect.json", arrayOf(
                "application/json",
                "text/plain",
                "text/*",
                "application/octet-stream",
            ))
            else -> result.notImplemented()
        }
    }

    /**
     * 处理系统「用可颂打开」/ 分享菜单传来的插件包：
     * 复制到 cacheDir/plugin-import/<uuid>.mplugin，入待取队列并通知 Dart。
     */
    fun importFromIntent(intent: Intent?) {
        if (intent == null) return
        val uri: Uri? = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> {
                if (Build.VERSION.SDK_INT >= 33) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    (intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri)
                }
            }
            else -> null
        }
        if (uri == null) return
        try {
            val resolver = activity.contentResolver
            var name = "plugin.mplugin"
            try {
                resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) {
                            val value = cursor.getString(idx)
                            if (!value.isNullOrBlank()) name = value
                        }
                    }
                }
            } catch (_: Throwable) {
                // 某些 content provider 不支持查询显示名，回退默认文件名。
            }
            val dir = File(activity.cacheDir, "plugin-import")
            if (!dir.exists()) dir.mkdirs()
            val dest = File(dir, "${UUID.randomUUID()}.mplugin")
            resolver.openInputStream(uri)?.use { input ->
                dest.outputStream().use { output -> input.copyTo(output) }
            } ?: throw IllegalStateException("无法读取分享的插件文件")
            pendingImports.add(
                mapOf(
                    "path" to dest.absolutePath,
                    "name" to name,
                    "size" to dest.length(),
                ),
            )
            channel.invokeMethod("pluginImportPending", null)
        } catch (_: Throwable) {
            // 读取失败时丢弃本次分享，不影响应用运行。
        }
    }

    /** 由 MainActivity.onActivityResult 转发。 */
    fun onActivityResult(resultCode: Int, data: Intent?) {
        val pending = pendingPick ?: return
        pendingPick = null
        if (resultCode != Activity.RESULT_OK) {
            pending.success(null)
            return
        }
        val uri: Uri = data?.data ?: run {
            pending.success(null)
            return
        }
        try {
            val resolver = activity.contentResolver
            var name = pendingPickDefaultName
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        val value = cursor.getString(idx)
                        if (!value.isNullOrBlank()) name = value
                    }
                }
            }
            val dir = File(activity.cacheDir, "kesong-plugin-pick-${UUID.randomUUID()}")
            if (!dir.exists()) dir.mkdirs()
            val dest = File(dir, name.replace('/', '_'))
            resolver.openInputStream(uri)?.use { input ->
                dest.outputStream().use { output -> input.copyTo(output) }
            } ?: throw IllegalStateException("无法读取所选文件")
            pending.success(
                mapOf(
                    "path" to dest.absolutePath,
                    "name" to name,
                    "size" to dest.length(),
                ),
            )
        } catch (t: Throwable) {
            pending.error("io", "读取所选文件失败：${t.message}", null)
        }
    }

    companion object {
        const val REQUEST_PICK_PLUGIN = 20561
    }
}