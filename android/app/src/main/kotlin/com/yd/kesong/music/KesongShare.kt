package com.yd.kesong.music

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.os.Build
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

/// 歌词海报保存到相册（MediaStore）与系统分享（FileProvider + ACTION_SEND）。
class KesongShare(
  private val activity: Activity,
  messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
  private val channel = MethodChannel(messenger, "com.yd.kesong.music/share")
  private var pendingSave: PendingSave? = null
  private var pendingExport: PendingExport? = null

  private data class PendingSave(
    val bytes: ByteArray,
    val name: String,
    val result: MethodChannel.Result,
  )

  private data class PendingExport(
    val files: List<Pair<String, String>>,
    val result: MethodChannel.Result,
  )

  init {
    channel.setMethodCallHandler(this)
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "saveImage" -> {
        val bytes = call.argument<ByteArray>("bytes")
        val name = call.argument<String>("name") ?: "kesong-poster.png"
        if (bytes == null || bytes.isEmpty()) {
          result.error("BAD_ARGS", "海报图片是空的，请重试", null)
          return
        }
        if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.P &&
          activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
          PackageManager.PERMISSION_GRANTED
        ) {
          pendingSave?.result?.error("CANCELLED", "有新的保存请求", null)
          pendingSave = PendingSave(bytes, name, result)
          activity.requestPermissions(
            arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
            REQUEST_STORAGE,
          )
          return
        }
        saveImage(bytes, name, result)
      }
      "shareImage" -> {
        val bytes = call.argument<ByteArray>("bytes")
        val name = call.argument<String>("name") ?: "kesong-poster.png"
        if (bytes == null || bytes.isEmpty()) {
          result.error("BAD_ARGS", "海报图片是空的，请重试", null)
          return
        }
        shareImage(bytes, name, result)
      }
      "exportAudio" -> {
        val files = mutableListOf<Pair<String, String>>()
        val rawFiles = call.argument<List<*>>("files")
        if (rawFiles != null) {
          for (raw in rawFiles) {
            val map = raw as? Map<*, *> ?: continue
            val path = map["path"] as? String
            val name = map["name"] as? String
            if (!path.isNullOrBlank() && !name.isNullOrBlank()) {
              files.add(path to name)
            }
          }
        }
        if (files.isEmpty()) {
          result.error("BAD_ARGS", "没有可导出的歌曲", null)
          return
        }
        if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.P &&
          activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
          PackageManager.PERMISSION_GRANTED
        ) {
          pendingExport?.result?.error("CANCELLED", "有新的导出请求", null)
          pendingExport = PendingExport(files, result)
          activity.requestPermissions(
            arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
            REQUEST_EXPORT,
          )
          return
        }
        exportAudio(files, result)
      }
      "getAppVersion" -> {
        try {
          val info = activity.packageManager.getPackageInfo(activity.packageName, 0)
          val name = info.versionName ?: "2.0.0"
          val build = if (Build.VERSION.SDK_INT >= 28) {
            info.longVersionCode.toInt()
          } else {
            @Suppress("DEPRECATION")
            info.versionCode
          }
          result.success(mapOf("version" to name, "build" to build))
        } catch (error: Exception) {
          result.error("VERSION_FAILED", error.message ?: "读取版本失败", null)
        }
      }
      "getAbi" -> {
        // 按当前 App 进程实际运行的位数选 64/32 位 ABI：universal 包在 64 位机
        // 会落到 arm64-v8a，用户装的 v7a 包则是 armeabi-v7a；不涉及任何权限。
        val preferred = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
          android.os.Process.is64Bit()
        ) {
          Build.SUPPORTED_64_BIT_ABIS
        } else {
          Build.SUPPORTED_32_BIT_ABIS
        }
        val supported = if (preferred.isNotEmpty()) preferred else Build.SUPPORTED_ABIS
        val abi = supported.firstOrNull {
          it == "arm64-v8a" || it == "armeabi-v7a" || it == "x86_64" || it == "x86"
        } ?: supported.firstOrNull()
        result.success(abi)
      }
      "installApk" -> {
        val path = call.argument<String>("path")
        if (path.isNullOrBlank()) {
          result.error("BAD_ARGS", "安装包路径是空的，请重试", null)
          return
        }
        installApk(File(path), result)
      }
      "openInstallPermissionSettings" -> openInstallPermissionSettings(result)
      else -> result.notImplemented()
    }
  }

  private fun openInstallPermissionSettings(result: MethodChannel.Result) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
      result.success(true)
      return
    }
    try {
      val intent = Intent(
        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
        Uri.parse("package:${activity.packageName}"),
      )
      activity.startActivity(intent)
      result.success(true)
    } catch (error: Exception) {
      result.error("NO_SETTINGS", error.message ?: "打不开系统设置", null)
    }
  }

  private fun installApk(source: File, result: MethodChannel.Result) {
    if (!source.exists() || source.length() <= 0) {
      result.error("NO_FILE", "安装包不存在，请重新下载", null)
      return
    }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
      !activity.packageManager.canRequestPackageInstalls()
    ) {
      result.error("NEED_INSTALL_PERMISSION", "请先允许「可颂音乐」安装应用，再回来重试安装", null)
      return
    }
    Thread {
      try {
        val dir = File(activity.cacheDir, "updates")
        if (!dir.exists() && !dir.mkdirs()) {
          throw IOException("无法创建更新目录")
        }
        val target = File(dir, safeApkName(source.name))
        if (source.canonicalPath != target.canonicalPath) {
          source.inputStream().use { input ->
            target.outputStream().use { output -> input.copyTo(output) }
          }
        }
        val uri = FileProvider.getUriForFile(
          activity,
          "${activity.packageName}.fileprovider",
          target,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
          setDataAndType(uri, "application/vnd.android.package-archive")
          addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        activity.runOnUiThread {
          try {
            activity.startActivity(intent)
            result.success(true)
          } catch (error: Exception) {
            result.error("INSTALL_FAILED", error.message ?: "打开系统安装器失败，请重试", null)
          }
        }
      } catch (error: Exception) {
        activity.runOnUiThread {
          result.error("INSTALL_FAILED", error.message ?: "准备安装包失败，请重试", null)
        }
      }
    }.start()
  }

  private fun safeApkName(raw: String): String {
    val cleaned = raw.replace(Regex("[\\\\/:*?\"<>|\\u0000]"), "").trim()
    if (cleaned.isEmpty()) return "kesong-update.apk"
    return if (cleaned.endsWith(".apk", ignoreCase = true)) cleaned else "$cleaned.apk"
  }

  fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray) {
    if (requestCode == REQUEST_EXPORT) {
      val pending = pendingExport ?: return
      pendingExport = null
      if (grantResults.isNotEmpty() &&
        grantResults[0] == PackageManager.PERMISSION_GRANTED
      ) {
        exportAudio(pending.files, pending.result)
      } else {
        pending.result.error("PERMISSION_DENIED", "没有存储权限，无法导出到音乐目录", null)
      }
      return
    }
    if (requestCode != REQUEST_STORAGE) return
    val pending = pendingSave ?: return
    pendingSave = null
    if (grantResults.isNotEmpty() &&
      grantResults[0] == PackageManager.PERMISSION_GRANTED
    ) {
      saveImage(pending.bytes, pending.name, pending.result)
    } else {
      pending.result.error("PERMISSION_DENIED", "没有存储权限，无法保存到相册", null)
    }
  }

  private fun saveImage(
    bytes: ByteArray,
    name: String,
    result: MethodChannel.Result,
  ) {
    val safeName = safeName(name)
    try {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        saveToMediaStore(bytes, safeName, result)
      } else {
        saveToLegacyPictures(bytes, safeName, result)
      }
    } catch (error: Exception) {
      result.error("SAVE_FAILED", error.message ?: "保存失败，请重试", null)
    }
  }

  private fun saveToMediaStore(
    bytes: ByteArray,
    safeName: String,
    result: MethodChannel.Result,
  ) {
    val values = ContentValues().apply {
      put(MediaStore.Images.Media.DISPLAY_NAME, safeName)
      put(MediaStore.Images.Media.MIME_TYPE, "image/png")
      put(
        MediaStore.Images.Media.RELATIVE_PATH,
        "${Environment.DIRECTORY_PICTURES}/可颂",
      )
      put(MediaStore.Images.Media.IS_PENDING, 1)
    }
    val resolver = activity.contentResolver
    val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
    if (uri == null) {
      result.error("SAVE_FAILED", "保存失败，请重试", null)
      return
    }
    try {
      val stream = resolver.openOutputStream(uri)
        ?: throw IllegalStateException("无法写入相册")
      stream.use { it.write(bytes) }
      val done = ContentValues().apply {
        put(MediaStore.Images.Media.IS_PENDING, 0)
      }
      resolver.update(uri, done, null, null)
      result.success(true)
    } catch (error: Exception) {
      resolver.delete(uri, null, null)
      result.error("SAVE_FAILED", error.message ?: "保存失败，请重试", null)
    }
  }

  @Suppress("DEPRECATION")
  private fun saveToLegacyPictures(
    bytes: ByteArray,
    safeName: String,
    result: MethodChannel.Result,
  ) {
    val dir = File(
      Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
      "可颂",
    )
    if (!dir.exists() && !dir.mkdirs()) {
      throw IllegalStateException("无法创建相册目录")
    }
    var file = File(dir, safeName)
    var index = 1
    val stem = safeName.removeSuffix(".png")
    while (file.exists()) {
      file = File(dir, "${stem}_$index.png")
      index += 1
    }
    FileOutputStream(file).use { it.write(bytes) }
    MediaScannerConnection.scanFile(
      activity,
      arrayOf(file.absolutePath),
      arrayOf("image/png"),
      null,
    )
    result.success(true)
  }

  private fun shareImage(
    bytes: ByteArray,
    name: String,
    result: MethodChannel.Result,
  ) {
    try {
      val dir = File(activity.cacheDir, "posters")
      if (!dir.exists()) dir.mkdirs()
      val file = File(dir, safeName(name))
      FileOutputStream(file).use { it.write(bytes) }
      val uri = FileProvider.getUriForFile(
        activity,
        "${activity.packageName}.fileprovider",
        file,
      )
      val send = Intent(Intent.ACTION_SEND).apply {
        type = "image/png"
        putExtra(Intent.EXTRA_STREAM, uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
      }
      activity.startActivity(Intent.createChooser(send, "分享歌词海报"))
      result.success(true)
    } catch (error: Exception) {
      result.error("SHARE_FAILED", error.message ?: "分享失败，请重试", null)
    }
  }

  /// 导出歌曲：Android 10+ 写入公共音乐目录 MediaStore，老系统写文件后通知扫描。
  private fun exportAudio(
    files: List<Pair<String, String>>,
    result: MethodChannel.Result,
  ) {
    Thread {
      try {
        var exported = 0
        val insertedUris = mutableListOf<Uri>()
        val legacyFiles = mutableListOf<File>()
        try {
          for ((path, rawName) in files) {
            val source = File(path)
            if (!source.exists() || source.length() <= 0) {
              throw IOException("歌曲文件不存在，请重新下载后再导出")
            }
            val name = safeAudioName(rawName, source)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
              insertedUris.add(saveAudioToMediaStore(source, name))
            } else {
              legacyFiles.add(saveAudioToLegacy(source, name))
            }
            exported += 1
          }
        } catch (error: Exception) {
          insertedUris.forEach {
            runCatching { activity.contentResolver.delete(it, null, null) }
          }
          legacyFiles.forEach { runCatching { it.delete() } }
          throw error
        }
        val dir = "音乐/可颂音乐"
        activity.runOnUiThread {
          result.success(mapOf("count" to exported, "dir" to dir))
        }
      } catch (error: Exception) {
        activity.runOnUiThread {
          result.error("EXPORT_FAILED", error.message ?: "导出失败，请稍后再试", null)
        }
      }
    }.start()
  }

  private fun safeAudioName(raw: String, source: File): String {
    var cleaned = raw
      .replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]"), " ")
      .replace(Regex("\\s+"), " ")
      .trim()
      .trimEnd('.', ' ')
    val rawExt = source.extension.lowercase()
    val ext = if (Regex("^[a-z0-9]{1,5}$").matches(rawExt)) rawExt else "m4a"
    if (cleaned.isEmpty()) cleaned = "可颂音乐"
    if (cleaned.lowercase().endsWith(".$ext")) return cleaned
    return "$cleaned.$ext"
  }

  private fun audioMime(name: String): String =
    when (name.substringAfterLast('.', "").lowercase()) {
      "mp3" -> "audio/mpeg"
      "m4a" -> "audio/mp4"
      "flac" -> "audio/flac"
      "aac" -> "audio/aac"
      "ogg" -> "audio/ogg"
      "wav" -> "audio/wav"
      else -> "audio/*"
    }

  private fun saveAudioToMediaStore(source: File, name: String): Uri {
    val resolver = activity.contentResolver
    val relative = "${Environment.DIRECTORY_MUSIC}/可颂音乐"
    val unique = uniqueAudioName(resolver, relative, name)
    val values = ContentValues().apply {
      put(MediaStore.Audio.Media.DISPLAY_NAME, unique)
      put(MediaStore.Audio.Media.MIME_TYPE, audioMime(unique))
      put(MediaStore.Audio.Media.RELATIVE_PATH, relative)
      put(MediaStore.Audio.Media.IS_PENDING, 1)
    }
    val collection = MediaStore.Audio.Media.getContentUri(
      MediaStore.VOLUME_EXTERNAL_PRIMARY,
    )
    val uri = resolver.insert(collection, values)
      ?: throw IOException("无法写入音乐目录")
    try {
      val stream = resolver.openOutputStream(uri)
        ?: throw IOException("无法写入音乐目录")
      stream.use { out ->
        source.inputStream().use { input -> input.copyTo(out, 64 * 1024) }
      }
      val done = ContentValues().apply {
        put(MediaStore.Audio.Media.IS_PENDING, 0)
      }
      resolver.update(uri, done, null, null)
      return uri
    } catch (error: Exception) {
      runCatching { resolver.delete(uri, null, null) }
      throw error
    }
  }

  private fun uniqueAudioName(
    resolver: android.content.ContentResolver,
    relativePath: String,
    desired: String,
  ): String {
    val dot = desired.lastIndexOf('.')
    val stem = if (dot > 0) desired.substring(0, dot) else desired
    val ext = if (dot > 0) desired.substring(dot) else ""
    var candidate = desired
    var index = 2
    while (audioNameExists(resolver, relativePath, candidate)) {
      candidate = "$stem ($index)$ext"
      index += 1
    }
    return candidate
  }

  private fun audioNameExists(
    resolver: android.content.ContentResolver,
    relativePath: String,
    name: String,
  ): Boolean {
    return try {
      val selection =
        "${MediaStore.Audio.Media.DISPLAY_NAME} = ? AND " +
          "${MediaStore.Audio.Media.RELATIVE_PATH} LIKE ?"
      resolver.query(
        MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
        arrayOf(MediaStore.Audio.Media._ID),
        selection,
        arrayOf(name, "$relativePath%"),
        null,
      )?.use { cursor -> cursor.moveToFirst() } ?: false
    } catch (_: Exception) {
      false
    }
  }

  @Suppress("DEPRECATION")
  private fun saveAudioToLegacy(source: File, name: String): File {
    val base = Environment.getExternalStoragePublicDirectory(
      Environment.DIRECTORY_MUSIC,
    )
    val dir = File(base, "可颂音乐")
    if (!dir.exists() && !dir.mkdirs()) throw IOException("无法创建音乐目录")
    val dot = name.lastIndexOf('.')
    val stem = if (dot > 0) name.substring(0, dot) else name
    val ext = if (dot > 0) name.substring(dot) else ""
    var target = File(dir, name)
    var index = 2
    while (target.exists()) {
      target = File(dir, "$stem ($index)$ext")
      index += 1
    }
    source.inputStream().use { input ->
      target.outputStream().use { output -> input.copyTo(output, 64 * 1024) }
    }
    MediaScannerConnection.scanFile(
      activity,
      arrayOf(target.absolutePath),
      arrayOf(audioMime(name)),
      null,
    )
    return target
  }

  private fun safeName(raw: String): String {
    val cleaned = raw.replace(Regex("[\\\\/:*?\"<>|\\u0000]"), "").trim()
    if (cleaned.isEmpty()) return "kesong-poster.png"
    return if (cleaned.endsWith(".png")) cleaned else "$cleaned.png"
  }

  companion object {
    private const val REQUEST_STORAGE = 9012
    private const val REQUEST_EXPORT = 9013
  }
}