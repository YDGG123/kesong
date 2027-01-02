import Flutter
import UIKit
import MediaPlayer
import UniformTypeIdentifiers

/// 本地音乐通道（`com.yd.kesong.music/local_music`）：
/// iOS 只能访问沙盒里的文件，因此引导用户从「文件」App 导入到
/// `Documents/LocalMusic`（开启文件共享后即「文件 → 我的 iPhone → 可颂音乐」），
/// 再扫描 Documents 下支持的音频文件交给 Dart 读取标签并播放。
final class KesongLocalMusic: NSObject, UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  private let channel: FlutterMethodChannel
  private var pendingImportResult: FlutterResult?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.yd.kesong.music/local_music",
      binaryMessenger: messenger
    )
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "requestPermission":
      // 文件选择器与沙盒文件无需系统权限。
      result(true)
    case "scan":
      result(scanFiles())
    case "importFiles":
      presentPicker(result)
    case "coverCacheDir":
      result(coverDirectory().path)
    case "scanLibrary":
      scanSystemLibrary(result)
    case "libraryAuthorizationStatus":
      result(Self.libraryStatusString(MPMediaLibrary.authorizationStatus()))
    case "requestLibraryAuthorization":
      Self.requestLibraryAuthorization(result)
    case "libraryLyric":
      libraryLyric(call.arguments as? [String: Any], result)
    case "renameFile":
      renameFile(call.arguments as? [String: Any], result)
    case "deleteFile":
      deleteFile(call.arguments as? [String: Any], result)
    case "requestWritePermission":
      result(true)
    case "documentsDir":
      result(documentsDirectory().path)
    case "prepareTagEdit":
      // iOS 沙盒文件归本应用所有，直接按原路径写。
      let args = call.arguments as? [String: Any]
      let path = (args?["path"] as? String) ?? ""
      result(["mode": "direct", "workPath": path])
    case "commitTagEdit":
      let args = call.arguments as? [String: Any]
      let path = (args?["path"] as? String) ?? ""
      let attrs = try? FileManager.default.attributesOfItem(atPath: path)
      let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
      let modified = Int64(
        ((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 1000.0
      )
      result(["path": path, "size": size, "modifiedAt": modified])
    case "cancelTagEdit":
      result(nil)
    case "openSettings":
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static let audioExtensions: Set<String> = [
    "mp3", "m4a", "aac", "wav", "flac", "aiff", "aif", "aifc", "caf",
  ]

  private func documentsDirectory() -> URL {
    FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
  }

  private func scanFiles() -> [[String: Any]] {
    let fm = FileManager.default
    let root = documentsDirectory()
    // 首次打开页面就建好 LocalMusic，方便用户在「文件」App 里直接看到可放歌的目录。
    try? fm.createDirectory(
      at: root.appendingPathComponent("LocalMusic", isDirectory: true),
      withIntermediateDirectories: true
    )
    var items: [[String: Any]] = []
    let keys: [URLResourceKey] = [
      .isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
    ]
    if let enumerator = fm.enumerator(
      at: root,
      includingPropertiesForKeys: keys,
      options: [.skipsHiddenFiles, .skipsPackageDescendants]
    ) {
      for case let url as URL in enumerator {
        guard let values = try? url.resourceValues(forKeys: Set(keys)),
          values.isRegularFile == true
        else { continue }
        let ext = url.pathExtension.lowercased()
        guard Self.audioExtensions.contains(ext) else { continue }
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let relative = url.path.hasPrefix(rootPrefix)
          ? String(url.path.dropFirst(rootPrefix.count))
          : url.lastPathComponent
        let size = Int64(values.fileSize ?? 0)
        let modifiedMs = Int64(
          (values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000.0
        )
        items.append([
          "id": "i:" + relative,
          "path": url.path,
          "fileName": url.lastPathComponent,
          "size": size,
          "modifiedAt": modifiedMs,
          "ext": ext,
        ])
      }
    }
    return items
  }

  private func presentPicker(_ result: @escaping FlutterResult) {
    if pendingImportResult != nil {
      result(
        FlutterError(code: "busy", message: "文件选择器已打开，请先完成选择", details: nil))
      return
    }
    guard let presenter = Self.topViewController() else {
      result(FlutterError(code: "no-ui", message: "当前没有可用的界面", details: nil))
      return
    }
    pendingImportResult = result
    let picker = UIDocumentPickerViewController(
      forOpeningContentTypes: [UTType.audio], asCopy: true)
    picker.delegate = self
    picker.allowsMultipleSelection = true
    // 同名但扩展名不同的音频（如 a.mp3 / a.flac）在文件 App 里默认都显示成 a，
    // 打开扩展名显示才能区分。
    picker.shouldShowFileExtensions = true
    picker.modalPresentationStyle = .formSheet
    // 用户下滑关闭表单时系统不会回调 documentPickerWasCancelled，
    // 交给 presentationController 兜底，避免 pendingImportResult 永远挂起。
    picker.presentationController?.delegate = self
    presenter.present(picker, animated: true)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    let result = pendingImportResult
    pendingImportResult = nil
    guard let result else { return }
    let fm = FileManager.default
    let dir = documentsDirectory().appendingPathComponent("LocalMusic", isDirectory: true)
    do {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    } catch {
      result(
        FlutterError(
          code: "io", message: "无法创建本地音乐目录：\(error.localizedDescription)", details: nil)
      )
      return
    }
    var imported = 0
    for url in urls {
      let started = url.startAccessingSecurityScopedResource()
      defer {
        if started { url.stopAccessingSecurityScopedResource() }
      }
      let ext = url.pathExtension.lowercased()
      guard Self.audioExtensions.contains(ext) else { continue }
      let base = url.deletingPathExtension().lastPathComponent
      var dest = dir.appendingPathComponent(url.lastPathComponent)
      var suffix = 1
      while fm.fileExists(atPath: dest.path) {
        dest = dir.appendingPathComponent("\(base) (\(suffix)).\(ext)")
        suffix += 1
      }
      do {
        try fm.copyItem(at: url, to: dest)
        imported += 1
      } catch {
        // 单个文件失败不影响其他文件导入。
      }
    }
    result(imported)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishPendingImport(0)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    guard pendingImportResult != nil else { return }
    finishPendingImport(0)
  }

  private func finishPendingImport(_ value: Any) {
    let result = pendingImportResult
    pendingImportResult = nil
    result?(value)
  }


  // MARK: - 封面缓存与系统音乐资料库

  private func coverDirectory() -> URL {
    let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    let dir = base.appendingPathComponent("local_covers", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  /// 只读查询系统音乐资料库：未授权时不再自动弹系统授权框，
  /// 由 Dart 侧「连接 Apple Music 资料库」显式按钮调用 requestLibraryAuthorization。
  /// 读取系统音乐资料库曲目的内嵌歌词（仅本地同步过歌词的条目有值；
  /// Apple Music 云端歌词系统不开放，拿不到）。
  private func libraryLyric(_ args: [String: Any]?, _ result: @escaping FlutterResult) {
    guard
      let rawId = args?["persistentId"] as? String,
      let persistentId = UInt64(rawId)
    else {
      result(nil)
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let query = MPMediaQuery.songs()
      query.addFilterPredicate(
        MPMediaPropertyPredicate(
          value: NSNumber(value: persistentId),
          forProperty: MPMediaItemPropertyPersistentID,
          comparisonType: .equalTo
        )
      )
      let lyrics = query.items?.first?.lyrics?.trimmingCharacters(
        in: .whitespacesAndNewlines
      )
      DispatchQueue.main.async {
        if let lyrics, !lyrics.isEmpty {
          result(lyrics)
        } else {
          result(nil)
        }
      }
    }
  }

  private func scanSystemLibrary(_ result: @escaping FlutterResult) {
    let status = MPMediaLibrary.authorizationStatus()
    if status == .authorized {
      result(["granted": true, "items": querySystemItems()])
      return
    }
    result(["granted": false, "items": [[String: Any]]()])
  }

  private static func libraryStatusString(
    _ status: MPMediaLibraryAuthorizationStatus
  ) -> String {
    switch status {
    case .authorized: return "authorized"
    case .denied: return "denied"
    case .restricted: return "restricted"
    case .notDetermined: return "notDetermined"
    @unknown default: return "denied"
    }
  }

  private static func requestLibraryAuthorization(_ result: @escaping FlutterResult) {
    let status = MPMediaLibrary.authorizationStatus()
    if status != .notDetermined {
      result(libraryStatusString(status))
      return
    }
    MPMediaLibrary.requestAuthorization { newStatus in
      DispatchQueue.main.async {
        result(libraryStatusString(newStatus))
      }
    }
  }

  private func querySystemItems() -> [[String: Any]] {
    let query = MPMediaQuery.songs()
    guard let items = query.items else { return [] }
    let fm = FileManager.default
    let coverDir = coverDirectory()
    var out: [[String: Any]] = []
    for item in items {
      // assetURL 为空说明是 iCloud 未下载或 DRM 流媒体曲目，过滤掉。
      guard
        let assetURL = item.value(forProperty: MPMediaItemPropertyAssetURL) as? URL,
        assetURL.scheme?.lowercased() == "ipod-library" || assetURL.isFileURL
      else { continue }
      let persistentId = String(item.persistentID)
      let title = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let ext = assetURL.pathExtension.isEmpty ? "m4a" : assetURL.pathExtension.lowercased()
      // 播放页会放大封面做背景模糊，统一缓存 600×600 的方形图，避免低清放大发糊。
      var coverPath = ""
      let coverTarget = coverDir.appendingPathComponent("\(persistentId).jpg")
      if let artwork = item.artwork,
        let image = artwork.image(at: CGSize(width: 600, height: 600))
      {
        if let data = image.jpegData(compressionQuality: 0.85) {
          try? data.write(to: coverTarget, options: .atomic)
        }
      }
      // 本次没拿到 artwork 时沿用上次落盘的缓存封面，而不是直接丢封面。
      if fm.fileExists(atPath: coverTarget.path) {
        coverPath = coverTarget.path
      }
      out.append([
        "id": "sys:" + persistentId,
        "path": assetURL.absoluteString,
        "fileName": title.isEmpty ? "歌曲.\(ext)" : "\(title).\(ext)",
        "title": title,
        "artist": item.artist ?? "",
        "album": item.albumTitle ?? "",
        "durationMs": Int64(item.playbackDuration * 1000.0),
        "size": 0,
        "modifiedAt": 0,
        "ext": ext,
        "mime": ext == "mp3" ? "audio/mpeg" : "audio/mp4",
        "coverPath": coverPath,
      ])
    }
    return out
  }

  // MARK: - 重命名与删除

  private func renameFile(_ args: [String: Any]?, _ result: @escaping FlutterResult) {
    guard let path = args?["path"] as? String, !path.isEmpty else {
      result(FlutterError(code: "INVALID_NAME", message: "缺少文件路径", details: nil))
      return
    }
    guard
      let rawName = args?["newFileName"] as? String,
      let name = sanitizeFileName(rawName)
    else {
      result(FlutterError(code: "INVALID_NAME", message: "文件名不合法", details: nil))
      return
    }
    let fm = FileManager.default
    let source = URL(fileURLWithPath: path)
    guard fm.fileExists(atPath: source.path) else {
      result(FlutterError(code: "IO_FAILED", message: "文件已不存在", details: nil))
      return
    }
    let dir = source.deletingLastPathComponent()
    var target = dir.appendingPathComponent(name)
    let ext = source.pathExtension
    let stem = source.deletingPathExtension().lastPathComponent
    var suffix = 1
    while fm.fileExists(atPath: target.path) && target.path != source.path {
      target = dir.appendingPathComponent("\(stem) (\(suffix)).\(ext)")
      suffix += 1
    }
    do {
      if target.path != source.path {
        try fm.moveItem(at: source, to: target)
      }
      let attrs = try? fm.attributesOfItem(atPath: target.path)
      let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
      let modified =
        ((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 1000
      let relative = relativeToDocuments(target)
      result([
        "id": "i:" + relative,
        "path": target.path,
        "fileName": target.lastPathComponent,
        "size": size,
        "modifiedAt": Int64(modified),
      ])
    } catch {
      result(FlutterError(code: "IO_FAILED", message: "重命名失败：\(error.localizedDescription)", details: nil))
    }
  }

  private func deleteFile(_ args: [String: Any]?, _ result: @escaping FlutterResult) {
    guard let path = args?["path"] as? String, !path.isEmpty else {
      result(FlutterError(code: "INVALID_PATH", message: "缺少文件路径", details: nil))
      return
    }
    if path.hasPrefix("ipod-library://") {
      result(false)
      return
    }
    let fm = FileManager.default
    guard fm.fileExists(atPath: path) else {
      result(true)
      return
    }
    do {
      try fm.removeItem(atPath: path)
      result(true)
    } catch {
      result(FlutterError(code: "DELETE_FAILED", message: "删除失败：\(error.localizedDescription)", details: nil))
    }
  }

  private func sanitizeFileName(_ raw: String) -> String? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    for bad in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"] {
      text = text.replacingOccurrences(of: bad, with: "")
    }
    if text.isEmpty || text == "." || text == ".." { return nil }
    return text
  }

  private func relativeToDocuments(_ url: URL) -> String {
    let root = documentsDirectory().path
    let prefix = root.hasSuffix("/") ? root : root + "/"
    if url.path.hasPrefix(prefix) {
      return String(url.path.dropFirst(prefix.count))
    }
    return url.lastPathComponent
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap {
      $0 as? UIWindowScene
    }
    let window =
      scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow })
      ?? scenes.flatMap { $0.windows }.first
    var controller = window?.rootViewController
    while let presented = controller?.presentedViewController {
      controller = presented
    }
    return controller
  }
}
