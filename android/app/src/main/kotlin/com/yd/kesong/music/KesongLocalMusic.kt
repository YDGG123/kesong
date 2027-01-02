package com.yd.kesong.music

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/// 本地音乐通道（`com.yd.kesong.music/local_music`）：
/// Android 走 MediaStore 音频库（只读扫描，不修改/删除文件），不申请全盘文件权限。
class KesongLocalMusic(
  private val activity: Activity,
  messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
  private val channel = MethodChannel(messenger, "com.yd.kesong.music/local_music")
  private val background = Executors.newSingleThreadExecutor()
  private val main = Handler(Looper.getMainLooper())
  private var pendingPermission: MethodChannel.Result? = null
  private var pendingDeleteResult: MethodChannel.Result? = null
  private var pendingWriteResult: MethodChannel.Result? = null
  private var pendingRenameResult: MethodChannel.Result? = null
  private var pendingRenamePayload: RenamePayload? = null
  private val tagEditSessions = ConcurrentHashMap<String, Uri>()

  private data class RenamePayload(
    val uri: Uri,
    val id: String,
    val path: String,
    val newFileName: String,
  )

  init {
    channel.setMethodCallHandler(this)
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "requestPermission" -> requestPermission(result)
      "scan" -> scan(result)
      "importFiles" -> result.success(0)
      "coverCacheDir" -> {
        try {
          val dir = java.io.File(activity.filesDir, "local_covers")
          if (!dir.exists()) dir.mkdirs()
          result.success(dir.absolutePath)
        } catch (t: Throwable) {
          result.error("IO_FAILED", t.message ?: "无法创建封面缓存目录", null)
        }
      }
      "renameFile" -> renameFile(
        call.argument<String>("id").orEmpty(),
        call.argument<String>("path").orEmpty(),
        call.argument<String>("newFileName").orEmpty(),
        result,
      )
      "deleteFile" -> deleteFile(
        call.argument<String>("id").orEmpty(),
        call.argument<String>("path").orEmpty(),
        result,
      )
      "requestWritePermission" -> requestWritePermission(call, result)
      "documentsDir" -> result.success(null)
      "prepareTagEdit" -> prepareTagEdit(
        call.argument<String>("id").orEmpty(),
        call.argument<String>("path").orEmpty(),
        result,
      )
      "commitTagEdit" -> commitTagEdit(
        call.argument<String>("id").orEmpty(),
        call.argument<String>("path").orEmpty(),
        call.argument<String>("workPath").orEmpty(),
        result,
      )
      "cancelTagEdit" -> cancelTagEdit(
        call.argument<String>("workPath").orEmpty(),
        result,
      )
      "scanLibrary" -> result.success(mapOf("granted" to false, "items" to emptyList<Any?>()))
      "openSettings" -> {
        try {
          val intent = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.parse("package:" + activity.packageName),
          ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
          activity.startActivity(intent)
          result.success(null)
        } catch (t: Throwable) {
          result.error("SETTINGS_FAILED", t.message ?: "无法打开系统设置", null)
        }
      }
      else -> result.notImplemented()
    }
  }

  private fun requiredPermission(): String =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
      Manifest.permission.READ_MEDIA_AUDIO
    } else {
      Manifest.permission.READ_EXTERNAL_STORAGE
    }

  private fun hasPermission(): Boolean =
    activity.checkSelfPermission(requiredPermission()) == PackageManager.PERMISSION_GRANTED

  private fun requestPermission(result: MethodChannel.Result) {
    if (hasPermission()) {
      result.success(true)
      return
    }
    val previous = pendingPermission
    if (previous != null) {
      pendingPermission = null
      previous.error("CANCELLED", "有新的权限请求", null)
    }
    pendingPermission = result
    try {
      activity.requestPermissions(arrayOf(requiredPermission()), REQUEST_AUDIO)
    } catch (t: Throwable) {
      pendingPermission = null
      result.error("PERMISSION_REQUEST_FAILED", t.message ?: "无法申请读取音频权限", null)
    }
  }

  /// 由 MainActivity.onRequestPermissionsResult 转发。
  fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray) {
    if (requestCode != REQUEST_AUDIO) return
    val result = pendingPermission ?: return
    pendingPermission = null
    val granted = grantResults.isNotEmpty() &&
      grantResults[0] == PackageManager.PERMISSION_GRANTED
    result.success(granted)
  }

  private fun scan(result: MethodChannel.Result) {
    if (!hasPermission()) {
      result.error("PERMISSION_DENIED", "需要允许访问本地音频", null)
      return
    }
    background.execute {
      try {
        val items = queryMediaStore()
        main.post { result.success(items) }
      } catch (t: Throwable) {
        main.post {
          result.error("SCAN_FAILED", t.message ?: "扫描本地音乐失败", null)
        }
      }
    }
  }

  @Suppress("DEPRECATION")
  private fun queryMediaStore(): List<Map<String, Any?>> {
    val out = ArrayList<Map<String, Any?>>()
    val seenPaths = HashSet<String>()
    val projection = arrayOf(
      MediaStore.Audio.Media._ID,
      MediaStore.Audio.Media.DISPLAY_NAME,
      MediaStore.Audio.Media.TITLE,
      MediaStore.Audio.Media.ARTIST,
      MediaStore.Audio.Media.ALBUM,
      MediaStore.Audio.Media.DURATION,
      MediaStore.Audio.Media.SIZE,
      MediaStore.Audio.Media.DATE_MODIFIED,
      MediaStore.Audio.Media.MIME_TYPE,
      MediaStore.Audio.Media.DATA,
    )
    val selection = "${MediaStore.Audio.Media.DURATION} >= ?"
    val selectionArgs = arrayOf(MIN_DURATION_MS.toString())
    val sortOrder = "${MediaStore.Audio.Media.DATE_MODIFIED} DESC"
    activity.contentResolver.query(
      MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
      projection,
      selection,
      selectionArgs,
      sortOrder,
    )?.use { cursor ->
      val idCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
      val nameCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME)
      val titleCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
      val artistCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
      val albumCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
      val durationCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
      val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
      val modifiedCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_MODIFIED)
      val mimeCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.MIME_TYPE)
      val dataCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
      while (cursor.moveToNext() && out.size < MAX_ITEMS) {
        val data = cursor.getString(dataCol)?.trim().orEmpty()
        if (data.isEmpty() || !seenPaths.add(data)) continue
        val name = cursor.getString(nameCol)?.trim().orEmpty().ifEmpty { File(data).name }
        val ext = name.substringAfterLast('.', "").lowercase(Locale.US)
        if (!SUPPORTED_EXTENSIONS.contains(ext)) continue
        val file = File(data)
        if (!file.exists()) continue
        val duration = cursor.getLong(durationCol)
        if (duration < MIN_DURATION_MS) continue
        out.add(
          mapOf(
            "id" to "a:" + cursor.getLong(idCol),
            "path" to data,
            "fileName" to name,
            "title" to cursor.getString(titleCol).orEmpty().trim(),
            "artist" to cursor.getString(artistCol).orEmpty().trim(),
            "album" to cursor.getString(albumCol).orEmpty().trim(),
            "durationMs" to duration,
            "size" to cursor.getLong(sizeCol),
            "modifiedAt" to cursor.getLong(modifiedCol) * 1000L,
            "mime" to cursor.getString(mimeCol).orEmpty().trim(),
            "ext" to ext,
          )
        )
      }
    }
    return out
  }


  /// 返回 true 表示已消费该 activityResult。
  fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
    if (requestCode == REQUEST_DELETE) {
      val pending = pendingDeleteResult
      pendingDeleteResult = null
      pending?.success(resultCode == Activity.RESULT_OK)
      return true
    }
    if (requestCode == REQUEST_WRITE) {
      val pending = pendingWriteResult
      pendingWriteResult = null
      pending?.success(resultCode == Activity.RESULT_OK)
      return true
    }
    if (requestCode == REQUEST_RENAME) {
      val payload = pendingRenamePayload
      val result = pendingRenameResult
      pendingRenamePayload = null
      pendingRenameResult = null
      if (payload == null || result == null) return true
      if (resultCode == Activity.RESULT_OK) {
        background.execute {
          performRename(payload.id, payload.path, payload.newFileName, result)
        }
      } else {
        result.error("PERMISSION_DENIED", "未允许修改这个文件", null)
      }
      return true
    }
    return false
  }

  private fun isOwnedUri(uri: Uri): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return true
    return try {
      activity.contentResolver.query(
        uri,
        arrayOf(MediaStore.MediaColumns.OWNER_PACKAGE_NAME),
        null,
        null,
        null,
      )?.use { cursor ->
        cursor.moveToFirst() && cursor.getString(0) == activity.packageName
      } ?: false
    } catch (_: Throwable) {
      false
    }
  }

  private fun mediaUriOf(id: String, path: String): Uri? {
    val numericId = id.removePrefix("a:").toLongOrNull()
    val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
    if (numericId != null) {
      return Uri.withAppendedPath(collection, numericId.toString())
    }
    if (path.isEmpty()) return null
    return activity.contentResolver.query(
      collection,
      arrayOf(MediaStore.Audio.Media._ID),
      "${MediaStore.Audio.Media.DATA} = ?",
      arrayOf(path),
      null,
    )?.use { cursor ->
      if (cursor.moveToFirst()) {
        Uri.withAppendedPath(collection, cursor.getLong(0).toString())
      } else {
        null
      }
    }
  }

  private fun uniqueTargetFile(source: java.io.File, wantedName: String): java.io.File {
    val parent = source.parentFile ?: return java.io.File(wantedName)
    val dot = wantedName.lastIndexOf('.')
    val stem = if (dot > 0) wantedName.substring(0, dot) else wantedName
    val ext = if (dot > 0) wantedName.substring(dot) else ""
    var candidate = java.io.File(parent, wantedName)
    var index = 1
    while (candidate.absolutePath != source.absolutePath && candidate.exists()) {
      candidate = java.io.File(parent, "$stem ($index)$ext")
      index++
    }
    return candidate
  }

  private fun queryMetaByUri(uri: Uri): Map<String, Any?>? {
    return activity.contentResolver.query(
      uri,
      arrayOf(
        MediaStore.Audio.Media.DATA,
        MediaStore.Audio.Media.SIZE,
        MediaStore.Audio.Media.DATE_MODIFIED,
      ),
      null,
      null,
      null,
    )?.use { cursor ->
      if (!cursor.moveToFirst()) return@use null
      mapOf(
        "path" to cursor.getString(0).orEmpty(),
        "size" to cursor.getLong(1),
        "modifiedAt" to cursor.getLong(2) * 1000L,
      )
    }
  }

  private fun renameFile(
    id: String,
    path: String,
    newFileName: String,
    result: MethodChannel.Result,
  ) {
    if (newFileName.isBlank() || newFileName.contains('/') || newFileName.contains('\\')) {
      result.error("INVALID_NAME", "文件名不合法", null)
      return
    }
    if (!hasPermission()) {
      result.error("PERMISSION_DENIED", "需要允许访问本地音频", null)
      return
    }
    background.execute {
      // Android 11+ 非本应用拥有的媒体文件，先走 createWriteRequest 拿系统授权再改 DISPLAY_NAME。
      try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
          val grantUri = mediaUriOf(id, path)
          if (grantUri != null && !isOwnedUri(grantUri)) {
            main.post {
              if (pendingRenameResult != null) {
                result.error("BUSY", "已有重命名授权弹窗", null)
                return@post
              }
              try {
                val request = MediaStore.createWriteRequest(
                  activity.contentResolver,
                  listOf(grantUri),
                )
                pendingRenameResult = result
                pendingRenamePayload = RenamePayload(grantUri, id, path, newFileName)
                activity.startIntentSenderForResult(
                  request.intentSender,
                  REQUEST_RENAME,
                  null,
                  0,
                  0,
                  0,
                )
              } catch (t: Throwable) {
                pendingRenameResult = null
                pendingRenamePayload = null
                result.error("RENAME_FAILED", t.message ?: "无法弹出重命名授权", null)
              }
            }
            return@execute
          }
        }
        performRename(id, path, newFileName, result)
      } catch (t: Throwable) {
        main.post { result.error("IO_FAILED", t.message ?: "重命名失败", null) }
      }
    }
  }

  private fun performRename(
    id: String,
    path: String,
    newFileName: String,
    result: MethodChannel.Result,
  ) {
    try {
        val uri = mediaUriOf(id, path)
        if (uri != null) {
          try {
            val values = ContentValues().apply {
              put(MediaStore.Audio.Media.DISPLAY_NAME, newFileName)
            }
            val updated = activity.contentResolver.update(uri, values, null, null)
            if (updated > 0) {
              val meta = queryMetaByUri(uri)
              val newPath = meta?.get("path") as? String
              val finalPath = if (!newPath.isNullOrEmpty()) newPath else path
              val finalName = java.io.File(finalPath).name.ifEmpty { newFileName }
              main.post {
                result.success(
                  mapOf(
                    "id" to id,
                    "path" to finalPath,
                    "fileName" to finalName,
                    "size" to (meta?.get("size") ?: 0L),
                    "modifiedAt" to (meta?.get("modifiedAt") ?: 0L),
                  ),
                )
              }
              return
            }
          } catch (_: SecurityException) {
            // 继续尝试文件系统改名
          }
        }
        val source = java.io.File(path)
        if (!source.exists()) {
          main.post { result.error("IO_FAILED", "文件已不存在", null) }
          return
        }
        val target = uniqueTargetFile(source, newFileName)
        val ok = source.renameTo(target)
        main.post {
          if (ok) {
            result.success(
              mapOf(
                "id" to id,
                "path" to target.absolutePath,
                "fileName" to target.name,
                "size" to target.length(),
                "modifiedAt" to target.lastModified(),
              ),
            )
          } else {
            result.error("IO_FAILED", "重命名失败，请检查文件是否可写", null)
          }
        }
    } catch (t: Throwable) {
      main.post { result.error("IO_FAILED", t.message ?: "重命名失败", null) }
    }
  }

  private fun prepareTagEdit(id: String, path: String, result: MethodChannel.Result) {
    background.execute {
      try {
        val source = File(path)
        if (path.isEmpty() || !source.exists()) {
          main.post { result.error("IO_FAILED", "文件已不存在，无法修改标签", null) }
          return@execute
        }
        val uri = mediaUriOf(id, path)
        val needsCopy = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
          uri != null && !isOwnedUri(uri)
        if (!needsCopy) {
          main.post { result.success(mapOf("mode" to "direct", "workPath" to path)) }
          return@execute
        }
        val dir = File(activity.cacheDir, "tag_edit").apply { mkdirs() }
        val work = File(dir, "edit_" + System.currentTimeMillis() + "_" + source.name)
        val input = activity.contentResolver.openInputStream(uri!!)
        if (input == null) {
          main.post { result.error("IO_FAILED", "无法读取原文件", null) }
          return@execute
        }
        input.use { ins -> work.outputStream().use { out -> ins.copyTo(out) } }
        tagEditSessions[work.absolutePath] = uri
        main.post {
          result.success(mapOf("mode" to "copy", "workPath" to work.absolutePath))
        }
      } catch (t: Throwable) {
        main.post { result.error("IO_FAILED", t.message ?: "准备编辑标签失败", null) }
      }
    }
  }

  private fun commitTagEdit(
    id: String,
    path: String,
    workPath: String,
    result: MethodChannel.Result,
  ) {
    background.execute {
      try {
        val uri = tagEditSessions.remove(workPath)
        if (uri != null) {
          val work = File(workPath)
          if (!work.exists()) {
            main.post { result.error("IO_FAILED", "临时文件已丢失，请重试", null) }
            return@execute
          }
          val output = activity.contentResolver.openOutputStream(uri, "wt")
          if (output == null) {
            tagEditSessions[workPath] = uri
            main.post { result.error("IO_FAILED", "无法写回原文件", null) }
            return@execute
          }
          output.use { out -> work.inputStream().use { it.copyTo(out) } }
          try {
            val values = ContentValues().apply {
              put(MediaStore.Audio.Media.SIZE, work.length())
              put(MediaStore.Audio.Media.DATE_MODIFIED, System.currentTimeMillis() / 1000L)
            }
            activity.contentResolver.update(uri, values, null, null)
          } catch (_: Throwable) {
            // 列更新失败不影响文件内容，下面的 size 会回退到实际文件大小。
          }
          try {
            work.delete()
          } catch (_: Throwable) {
          }
        }
        val meta = if (uri != null) queryMetaByUri(uri) else null
        val metaPath = meta?.get("path") as? String
        val finalPath = if (!metaPath.isNullOrEmpty()) metaPath else path
        val file = File(finalPath)
        val metaSize = (meta?.get("size") as? Long) ?: 0L
        val size = if (metaSize > 0L) metaSize else if (file.exists()) file.length() else 0L
        var modifiedAt = (meta?.get("modifiedAt") as? Long) ?: 0L
        if (modifiedAt <= 0L && file.exists()) modifiedAt = file.lastModified()
        main.post {
          result.success(
            mapOf(
              "path" to finalPath,
              "size" to size,
              "modifiedAt" to modifiedAt,
            ),
          )
        }
      } catch (t: Throwable) {
        main.post { result.error("IO_FAILED", t.message ?: "保存标签失败", null) }
      }
    }
  }

  private fun cancelTagEdit(workPath: String, result: MethodChannel.Result) {
    val uri = tagEditSessions.remove(workPath)
    if (uri != null && workPath.isNotEmpty()) {
      try {
        File(workPath).delete()
      } catch (_: Throwable) {
      }
    }
    result.success(null)
  }

  private fun deleteFile(id: String, path: String, result: MethodChannel.Result) {
    if (!hasPermission()) {
      result.error("PERMISSION_DENIED", "需要允许访问本地音频", null)
      return
    }
    try {
      val uri = mediaUriOf(id, path)
      if (uri != null) {
        try {
          val removed = activity.contentResolver.delete(uri, null, null)
          if (removed > 0) {
            result.success(true)
            return
          }
        } catch (security: SecurityException) {
          // 非所有者文件需要系统确认弹窗
          if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val request = MediaStore.createDeleteRequest(
              activity.contentResolver,
              listOf(uri),
            )
            startDeleteIntent(request.intentSender, result)
            return
          } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            security is android.app.RecoverableSecurityException
          ) {
            startDeleteIntent(security.userAction.actionIntent.intentSender, result)
            return
          }
        }
      }
      val file = java.io.File(path)
      val ok = !file.exists() || file.delete()
      result.success(ok)
    } catch (t: Throwable) {
      result.error("DELETE_FAILED", t.message ?: "删除文件失败", null)
    }
  }

  private fun startDeleteIntent(
    sender: android.content.IntentSender,
    result: MethodChannel.Result,
  ) {
    if (pendingDeleteResult != null) {
      result.error("BUSY", "已有删除确认弹窗", null)
      return
    }
    pendingDeleteResult = result
    try {
      activity.startIntentSenderForResult(sender, REQUEST_DELETE, null, 0, 0, 0)
    } catch (t: Throwable) {
      pendingDeleteResult = null
      result.error("DELETE_FAILED", t.message ?: "无法弹出系统删除确认", null)
    }
  }

  @Suppress("UNCHECKED_CAST")
  private fun requestWritePermission(call: MethodCall, result: MethodChannel.Result) {
    val items = call.argument<List<Map<String, Any?>>>("items") ?: emptyList()
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || items.isEmpty()) {
      result.success(true)
      return
    }
    try {
      val uris = ArrayList<Uri>()
      for (item in items) {
        val id = item["id"] as? String ?: ""
        val path = item["path"] as? String ?: ""
        val uri = mediaUriOf(id, path)
        if (uri != null) uris.add(uri)
      }
      if (uris.isEmpty()) {
        result.success(true)
        return
      }
      val request = MediaStore.createWriteRequest(activity.contentResolver, uris)
      if (pendingWriteResult != null) {
        result.error("BUSY", "已有写入授权弹窗", null)
        return
      }
      pendingWriteResult = result
      activity.startIntentSenderForResult(request.intentSender, REQUEST_WRITE, null, 0, 0, 0)
    } catch (t: Throwable) {
      pendingWriteResult = null
      result.success(true)
    }
  }

  fun dispose() {
    pendingPermission?.error("DISPOSED", "页面已关闭", null)
    pendingPermission = null
    pendingDeleteResult?.error("DISPOSED", "页面已关闭", null)
    pendingDeleteResult = null
    pendingWriteResult?.error("DISPOSED", "页面已关闭", null)
    pendingWriteResult = null
    pendingRenameResult?.error("DISPOSED", "页面已关闭", null)
    pendingRenameResult = null
    pendingRenamePayload = null
    for (workPath in tagEditSessions.keys) {
      try {
        File(workPath).delete()
      } catch (_: Throwable) {
      }
    }
    tagEditSessions.clear()
    channel.setMethodCallHandler(null)
    background.shutdownNow()
  }

  companion object {
    private const val REQUEST_AUDIO = 20571
    private const val REQUEST_DELETE = 20572
    private const val REQUEST_WRITE = 20573
    private const val REQUEST_RENAME = 20574
    private const val MIN_DURATION_MS = 30_000L
    private const val MAX_ITEMS = 5_000

    private val SUPPORTED_EXTENSIONS = setOf(
      "mp3", "flac", "m4a", "aac", "wav", "ogg", "opus",
    )
  }
}
