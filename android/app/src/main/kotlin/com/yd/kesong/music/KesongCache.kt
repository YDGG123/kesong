package com.yd.kesong.music

import android.content.Context
import android.graphics.BitmapFactory
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/**
 * 安卓离线音频 / 封面缓存原生内核。
 *
 * 与 iOS KesongCache.swift 保持同一套通道协议：文件放 filesDir/kesong-audio 与 filesDir/kesong-cover
 * （不用 cacheDir，避免系统空间紧张时清掉导致“离线能听”变假）；
 * 下载先写隐藏临时文件，校验 HTTP 2xx 且非空后再改名落盘；进度经 EventChannel 推给 Dart。
 */
class KesongCache(context: Context, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val methodChannel = MethodChannel(messenger, "com.yd.kesong.music/cache")
    private val eventChannel = EventChannel(messenger, "com.yd.kesong.music/cache_events")
    private val mainHandler = Handler(Looper.getMainLooper())
    private val appContext = context.applicationContext
    private val executor = Executors.newCachedThreadPool()

    /** 正在下载的连接与取消标记，供批量队列暂停/取消时立即中断。 */
    private val activeAudio = ConcurrentHashMap<String, HttpURLConnection>()
    private val canceledAudio = ConcurrentHashMap.newKeySet<String>()

    private val cacheDir: File by lazy { migratedDir("moe-audio", "kesong-audio") }
    private val coverDir: File by lazy { migratedDir("moe-cover", "kesong-cover") }

    /** 旧版目录（改名前）整体迁到新目录，升级后已下载的离线音频 / 封面不丢。 */
    private fun migratedDir(oldName: String, newName: String): File {
        val base = appContext.filesDir
        val dir = File(base, newName)
        val old = File(base, oldName)
        if (!dir.exists() && old.exists()) {
            if (!old.renameTo(dir)) {
                old.copyRecursively(dir, overwrite = true)
                old.deleteRecursively()
            }
        }
        dir.mkdirs()
        return dir
    }

    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    init {
        methodChannel.setMethodCallHandler { call, result -> handle(call, result) }
        eventChannel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun emit(payload: Map<String, Any?>) {
        mainHandler.post { eventSink?.success(payload) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "cacheAudio" -> cacheAudio(call, result)
            "cacheCover" -> cacheCover(call, result)
            "cachePromote" -> cachePromote(call, result)
            "cacheList" -> cacheList(result)
            "cacheDelete" -> cacheDelete(call, result)
            "cacheClear" -> cacheClear(call, result)
            "cacheStat" -> cacheStat(result)
            "cacheCancel" -> cacheCancel(call, result)
            "cacheStorage" -> cacheStorage(result)
            "cacheNetworkStatus" -> cacheNetworkStatus(result)
            else -> result.notImplemented()
        }
    }

    private fun safeName(key: String): String {
        val bad = ":/\\?%*|\"<>"
        val out = StringBuilder(key.length)
        for (ch in key) out.append(if (bad.indexOf(ch) >= 0) '_' else ch)
        return out.toString()
    }

    private fun coverFile(key: String): File = File(coverDir, safeName(key) + ".jpg")

    private fun defaultUserAgent(): String =
        "Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) " +
            "Chrome/126.0.0.0 Mobile Safari/537.36"

    private fun headersOf(call: MethodCall): Map<String, String> {
        val raw = call.argument<Map<*, *>>("headers") ?: return emptyMap()
        val out = LinkedHashMap<String, String>()
        for ((k, v) in raw) {
            if (k is String && v is String) out[k] = v
        }
        return out
    }

    private fun extensionOf(url: String, explicit: String?): String {
        if (!explicit.isNullOrEmpty()) {
            val clean = explicit.trim().lowercase().filter { it.isLetterOrDigit() }
            if (clean.isNotEmpty()) return clean
        }
        val segment = Uri.parse(url).lastPathSegment ?: ""
        val dot = segment.lastIndexOf('.')
        if (dot in 1 until segment.length - 1) {
            val ext = segment.substring(dot + 1).lowercase()
            if (ext.matches(Regex("[a-z0-9]{1,6}"))) return ext
        }
        return "m4a"
    }

    private class HttpStatusException(val status: Int) : IOException("HTTP $status")
    private class DownloadCanceledException : IOException("已取消")

    private fun openConnection(
        raw: String,
        headers: Map<String, String>,
        readTimeoutMs: Int,
        cancelKey: String? = null,
    ): HttpURLConnection {
        var url = URL(raw)
        for (i in 0 until 5) {
            val conn = url.openConnection() as HttpURLConnection
            if (cancelKey != null) {
                activeAudio[cancelKey] = conn
                if (canceledAudio.contains(cancelKey)) {
                    conn.disconnect()
                    throw DownloadCanceledException()
                }
            }
            conn.instanceFollowRedirects = false
            conn.connectTimeout = 15_000
            conn.readTimeout = readTimeoutMs
            conn.setRequestProperty("User-Agent", defaultUserAgent())
            for ((name, value) in headers) {
                if (!name.equals("user-agent", ignoreCase = true)) {
                    conn.setRequestProperty(name, value)
                }
            }
            val code = try {
                conn.responseCode
            } catch (error: IOException) {
                if (cancelKey != null && canceledAudio.contains(cancelKey)) {
                    conn.disconnect()
                    throw DownloadCanceledException()
                }
                throw error
            }
            if (code in 300..399) {
                val location = conn.getHeaderField("Location")
                conn.disconnect()
                if (!location.isNullOrEmpty()) {
                    url = URL(url, location)
                    continue
                }
            }
            return conn
        }
        throw IOException("重定向次数过多")
    }

    // MARK: - 音频下载

    private fun cacheAudio(call: MethodCall, result: MethodChannel.Result) {
        val raw = call.argument<String>("url")
        val key = call.argument<String>("key")
        if (raw.isNullOrEmpty() || key.isNullOrEmpty()) {
            result.error("bad_args", "缺少地址或 key", null)
            return
        }
        val ext = extensionOf(raw, call.argument<String>("ext"))
        val dest = File(cacheDir, safeName(key) + "." + ext)
        if (dest.exists()) {
            result.success(mapOf("path" to dest.absolutePath, "size" to dest.length(), "skipped" to true))
            return
        }
        val headers = headersOf(call)
        // 清掉上一次同 key 结束残留的取消标记，避免误伤这次下载。
        canceledAudio.remove(key)
        emit(mapOf("key" to key, "state" to "start", "received" to 0, "total" to 0))

        executor.execute {
            var conn: HttpURLConnection? = null
            var temp: File? = null
            try {
                conn = openConnection(raw, headers, 300_000, key)
                if (canceledAudio.contains(key)) throw DownloadCanceledException()
                val status = conn.responseCode
                if (status !in 200..299) throw HttpStatusException(status)
                val total = conn.getHeaderField("Content-Length")?.trim()?.toLongOrNull()?.takeIf { it > 0 } ?: 0L
                temp = File.createTempFile("dl-", ".part", cacheDir)
                conn.inputStream.use { input ->
                    FileOutputStream(temp).use { output ->
                        val buffer = ByteArray(32 * 1024)
                        var received = 0L
                        var lastEmit = 0L
                        while (true) {
                            if (canceledAudio.contains(key)) throw DownloadCanceledException()
                            val read = input.read(buffer)
                            if (read < 0) break
                            output.write(buffer, 0, read)
                            received += read
                            val now = System.currentTimeMillis()
                            if (now - lastEmit >= 120) {
                                lastEmit = now
                                emit(
                                    mapOf(
                                        "key" to key,
                                        "state" to "progress",
                                        "received" to received,
                                        "total" to total,
                                    )
                                )
                            }
                        }
                        output.flush()
                    }
                }
                if (canceledAudio.contains(key)) throw DownloadCanceledException()
                val size = temp.length()
                if (size <= 0L) {
                    temp.delete()
                    emit(mapOf("key" to key, "state" to "error", "message" to "文件为空"))
                    mainHandler.post { result.error("empty_file", "下载到的文件是空的", null) }
                    return@execute
                }
                if (dest.exists()) dest.delete()
                if (!temp.renameTo(dest)) {
                    temp.copyTo(dest, overwrite = true)
                    temp.delete()
                }
                val finalSize = dest.length()
                emit(mapOf("key" to key, "state" to "done", "received" to finalSize, "total" to finalSize))
                mainHandler.post {
                    result.success(mapOf("path" to dest.absolutePath, "size" to finalSize))
                }
            } catch (error: Exception) {
                temp?.delete()
                if (error is DownloadCanceledException || canceledAudio.contains(key)) {
                    canceledAudio.remove(key)
                    emit(mapOf("key" to key, "state" to "canceled", "message" to "下载已取消"))
                    mainHandler.post {
                        result.error("canceled", "下载已取消", null)
                    }
                } else if (error is HttpStatusException) {
                    emit(mapOf("key" to key, "state" to "error", "message" to "HTTP ${error.status}"))
                    mainHandler.post {
                        result.error("http_status", "下载失败：HTTP ${error.status}", null)
                    }
                } else {
                    val message = error.localizedMessage ?: "下载失败"
                    emit(mapOf("key" to key, "state" to "error", "message" to message))
                    mainHandler.post {
                        result.error("download_failed", "下载中断：$message", null)
                    }
                }
            } finally {
                conn?.disconnect()
                activeAudio.remove(key)
            }
        }
    }

    private fun cacheCancel(call: MethodCall, result: MethodChannel.Result) {
        val key = call.argument<String>("key")
        if (key.isNullOrEmpty()) {
            result.error("bad_args", "缺少 key", null)
            return
        }
        canceledAudio.add(key)
        activeAudio[key]?.let { conn ->
            try {
                conn.disconnect()
            } catch (_: Exception) {
            }
        }
        result.success(mapOf("canceled" to true))
    }

    private fun cacheStorage(result: MethodChannel.Result) {
        try {
            val stat = StatFs(cacheDir.absolutePath)
            result.success(
                mapOf(
                    "freeBytes" to stat.availableBytes,
                    "totalBytes" to stat.totalBytes,
                )
            )
        } catch (error: Exception) {
            result.error("storage_failed", error.localizedMessage ?: "读取存储空间失败", null)
        }
    }

    private fun cacheNetworkStatus(result: MethodChannel.Result) {
        try {
            val cm = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val network = cm?.activeNetwork
            val caps = if (cm != null && network != null) cm.getNetworkCapabilities(network) else null
            val type = when {
                caps == null -> "none"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "wifi"
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) -> "mobile"
                else -> "none"
            }
            result.success(mapOf("type" to type))
        } catch (_: Exception) {
            result.success(mapOf("type" to "unknown"))
        }
    }

    // MARK: - 封面下载

    private fun cacheCover(call: MethodCall, result: MethodChannel.Result) {
        val raw = call.argument<String>("url")
        val key = call.argument<String>("key")
        if (raw.isNullOrEmpty() || key.isNullOrEmpty()) {
            result.error("bad_args", "缺少封面地址或 key", null)
            return
        }
        val dest = coverFile(key)
        if (dest.exists()) {
            result.success(mapOf("path" to dest.absolutePath, "size" to dest.length(), "skipped" to true))
            return
        }
        executor.execute {
            var conn: HttpURLConnection? = null
            var temp: File? = null
            try {
                conn = openConnection(raw, emptyMap(), 20_000)
                val status = conn.responseCode
                if (status !in 200..299) throw HttpStatusException(status)
                temp = File.createTempFile("cov-", ".part", coverDir)
                conn.inputStream.use { input ->
                    FileOutputStream(temp).use { output -> input.copyTo(output, 32 * 1024) }
                }
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(temp.absolutePath, bounds)
                if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
                    temp.delete()
                    mainHandler.post { result.error("cover_invalid", "返回的不是图片", null) }
                    return@execute
                }
                val size = temp.length()
                if (dest.exists()) dest.delete()
                if (!temp.renameTo(dest)) {
                    temp.copyTo(dest, overwrite = true)
                    temp.delete()
                }
                mainHandler.post {
                    result.success(mapOf("path" to dest.absolutePath, "size" to size))
                }
            } catch (error: Exception) {
                temp?.delete()
                val message = if (error is HttpStatusException) "HTTP ${error.status}" else (error.localizedMessage ?: "封面下载失败")
                mainHandler.post { result.error("cover_failed", "封面下载失败：$message", null) }
            } finally {
                conn?.disconnect()
            }
        }
    }

    // MARK: - 升级 / 列表 / 删除 / 清理 / 统计

    private fun cachePromote(call: MethodCall, result: MethodChannel.Result) {
        val from = call.argument<String>("from")
        val to = call.argument<String>("to")
        if (from.isNullOrEmpty() || to.isNullOrEmpty()) {
            result.error("bad_args", "缺少 key", null)
            return
        }
        val srcName = safeName(from)
        val dstName = safeName(to)
        val files = cacheDir.listFiles() ?: run {
            result.error("list_failed", "读不到缓存目录", null)
            return
        }
        var moved = 0
        var finalPath = ""
        for (item in files) {
            if (item.isFile && item.nameWithoutExtension == srcName) {
                val ext = item.extension
                val dest = File(cacheDir, if (ext.isEmpty()) dstName else "$dstName.$ext")
                if (dest.exists()) dest.delete()
                if (item.renameTo(dest)) {
                    moved += 1
                    finalPath = dest.absolutePath
                }
            }
        }
        if (moved == 0) {
            result.error("missing_temp", "没找到临时文件", null)
            return
        }
        result.success(mapOf("moved" to moved, "path" to finalPath))
    }

    private fun cacheList(result: MethodChannel.Result) {
        val files = ArrayList<Map<String, Any?>>()
        cacheDir.listFiles()?.forEach { item ->
            if (item.isFile && !item.isHidden && !item.name.startsWith(".")) {
                files.add(
                    mapOf(
                        "name" to item.nameWithoutExtension,
                        "path" to item.absolutePath,
                        "size" to item.length(),
                        "mtime" to item.lastModified(),
                    )
                )
            }
        }
        result.success(mapOf("files" to files))
    }

    private fun cacheDelete(call: MethodCall, result: MethodChannel.Result) {
        val key = call.argument<String>("key")
        if (key == null) {
            result.error("bad_args", "缺少 key", null)
            return
        }
        val prefix = safeName(key)
        var removed = 0
        cacheDir.listFiles()?.forEach { item ->
            if (item.isFile && item.nameWithoutExtension == prefix) {
                if (item.delete()) removed += 1
            }
        }
        val cover = coverFile(key)
        if (cover.exists()) cover.delete()
        result.success(mapOf("removed" to removed))
    }

    private fun cacheClear(call: MethodCall, result: MethodChannel.Result) {
        // 已下载保留的歌曲（keep）连同封面不删，只清自动缓存与其余封面。
        val keep = (call.argument<List<*>>("keep") ?: emptyList<Any?>())
            .mapNotNull { it as? String }
            .map { safeName(it) }
            .toSet()
        var removed = 0
        cacheDir.listFiles()?.forEach { item ->
            if (item.isFile && !keep.contains(item.nameWithoutExtension) && item.delete()) {
                removed += 1
            }
        }
        coverDir.listFiles()?.forEach { item ->
            if (item.isFile && !keep.contains(item.nameWithoutExtension)) {
                item.delete()
            }
        }
        result.success(mapOf("removed" to removed))
    }

    private fun cacheStat(result: MethodChannel.Result) {
        var bytes = 0L
        var count = 0
        cacheDir.listFiles()?.forEach { item ->
            if (item.isFile && !item.isHidden && !item.name.startsWith(".")) {
                bytes += item.length()
                count += 1
            }
        }
        result.success(
            mapOf(
                "bytes" to bytes,
                "count" to count,
                "dir" to cacheDir.absolutePath,
                "coverDir" to coverDir.absolutePath,
            )
        )
    }
}