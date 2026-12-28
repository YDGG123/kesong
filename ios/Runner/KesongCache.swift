import Flutter
import Network
import UIKit

/// 离线音频 / 封面缓存原生内核。
///
/// 目录放 Application Support：Caches 会被系统在空间紧张时清掉，离线能听就成假的了。
/// 下载完成后才落盘，原子替换；进度通过 EventChannel 推给 Dart 统一调度与淘汰。
final class KesongCache: NSObject, FlutterStreamHandler, URLSessionDownloadDelegate {
  private let methodChannel: FlutterMethodChannel
  private let eventChannel: FlutterEventChannel
  private var eventSink: FlutterEventSink?

  private lazy var cacheDir: URL = Self.migratedDir(oldName: "moe-audio", newName: "kesong-audio")
  private lazy var coverDir: URL = Self.migratedDir(oldName: "moe-cover", newName: "kesong-cover")

  /// 旧版目录（改名前）整体迁到新目录，升级后已下载的离线音频 / 封面不丢。
  private static func migratedDir(oldName: String, newName: String) -> URL {
    let fm = FileManager.default
    let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let dir = base.appendingPathComponent(newName, isDirectory: true)
    let old = base.appendingPathComponent(oldName, isDirectory: true)
    if !fm.fileExists(atPath: dir.path) && fm.fileExists(atPath: old.path) {
      if (try? fm.moveItem(at: old, to: dir)) == nil {
        try? fm.copyItem(at: old, to: dir)
        try? fm.removeItem(at: old)
      }
    }
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private lazy var session: URLSession = {
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 30
    config.timeoutIntervalForResource = 300
    config.httpMaximumConnectionsPerHost = 2
    return URLSession(configuration: config, delegate: self, delegateQueue: nil)
  }()

  private var pendingResults: [Int: FlutterResult] = [:]
  private var taskKeys: [Int: String] = [:]
  private var taskTargets: [Int: URL] = [:]
  private var tasksById: [Int: URLSessionDownloadTask] = [:]
  private var taskIdsByKey: [String: Int] = [:]
  private var canceledKeys = Set<String>()

  private let pathMonitor = NWPathMonitor()
  private let pathQueue = DispatchQueue(label: "com.yd.kesong.network")
  private let netLock = NSLock()
  private var networkType = "unknown"

  init(messenger: FlutterBinaryMessenger) {
    methodChannel = FlutterMethodChannel(name: "com.yd.kesong.music/cache", binaryMessenger: messenger)
    eventChannel = FlutterEventChannel(name: "com.yd.kesong.music/cache_events", binaryMessenger: messenger)
    super.init()
    methodChannel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    eventChannel.setStreamHandler(self)
    pathMonitor.pathUpdateHandler = { [weak self] path in
      let type: String
      if path.status != .satisfied {
        type = "none"
      } else if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) {
        type = "wifi"
      } else if path.usesInterfaceType(.cellular) {
        type = "mobile"
      } else {
        type = "unknown"
      }
      guard let self = self else { return }
      self.netLock.lock()
      self.networkType = type
      self.netLock.unlock()
    }
    pathMonitor.start(queue: pathQueue)
  }

  // MARK: - FlutterStreamHandler

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  private func emit(_ payload: [String: Any]) {
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(payload)
    }
  }

  // MARK: - 入口

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "cacheAudio":
      cacheAudio(args, result: result)
    case "cacheCover":
      cacheCover(args, result: result)
    case "cachePromote":
      cachePromote(args, result: result)
    case "cacheList":
      cacheList(result: result)
    case "cacheDelete":
      cacheDelete(args, result: result)
    case "cacheClear":
      cacheClear(args, result: result)
    case "cacheStat":
      cacheStat(result: result)
    case "cacheCancel":
      cacheCancel(args, result: result)
    case "cacheStorage":
      cacheStorage(result: result)
    case "cacheNetworkStatus":
      cacheNetworkStatus(result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func safeName(_ key: String) -> String {
    let bad = CharacterSet(charactersIn: ":/\\?%*|\"<>")
    return key.components(separatedBy: bad).joined(separator: "_")
  }

  private func coverFile(_ key: String) -> URL {
    coverDir.appendingPathComponent(safeName(key) + ".jpg")
  }

  private func fileSize(_ path: String) -> Int {
    (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
  }

  private func defaultUserAgent() -> String {
    "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
  }

  // MARK: - 音频下载

  private func cacheAudio(_ args: [String: Any], result: @escaping FlutterResult) {
    guard
      let raw = args["url"] as? String,
      let source = URL(string: raw),
      let key = args["key"] as? String,
      !key.isEmpty
    else {
      result(FlutterError(code: "bad_args", message: "缺少地址或 key", details: nil))
      return
    }
    let extRaw = (args["ext"] as? String) ?? source.pathExtension
    let ext = extRaw.isEmpty ? "m4a" : extRaw.lowercased()
    let dest = cacheDir.appendingPathComponent(safeName(key) + "." + ext)

    if FileManager.default.fileExists(atPath: dest.path) {
      result(["path": dest.path, "size": fileSize(dest.path), "skipped": true])
      return
    }

    var request = URLRequest(url: source)
    request.setValue(defaultUserAgent(), forHTTPHeaderField: "User-Agent")
    if let headers = args["headers"] as? [String: String] {
      for (name, value) in headers where name.lowercased() != "user-agent" {
        request.setValue(value, forHTTPHeaderField: name)
      }
    }
    canceledKeys.remove(key)
    let task = session.downloadTask(with: request)
    pendingResults[task.taskIdentifier] = result
    taskKeys[task.taskIdentifier] = key
    taskTargets[task.taskIdentifier] = dest
    tasksById[task.taskIdentifier] = task
    taskIdsByKey[key] = task.taskIdentifier
    emit(["key": key, "state": "start", "received": 0, "total": 0])
    task.resume()
  }

  private func cacheCancel(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let key = args["key"] as? String, !key.isEmpty else {
      result(FlutterError(code: "bad_args", message: "缺少 key", details: nil))
      return
    }
    canceledKeys.insert(key)
    if let id = taskIdsByKey[key], let task = tasksById[id] {
      task.cancel()
    }
    result(["canceled": true])
  }

  private func cacheStorage(result: @escaping FlutterResult) {
    do {
      let values = try cacheDir.resourceValues(forKeys: [
        .volumeAvailableCapacityForImportantUsageKey,
        .volumeTotalCapacityKey,
      ])
      let free = values.volumeAvailableCapacityForImportantUsage ?? 0
      let total = Int64(values.volumeTotalCapacity ?? 0)
      result(["freeBytes": max(0, free), "totalBytes": total])
    } catch {
      result(FlutterError(code: "storage_failed", message: "读取存储空间失败", details: nil))
    }
  }

  private func cacheNetworkStatus(result: @escaping FlutterResult) {
    netLock.lock()
    let type = networkType
    netLock.unlock()
    result(["type": type])
  }

  // MARK: - 封面下载

  private func cacheCover(_ args: [String: Any], result: @escaping FlutterResult) {
    guard
      let raw = args["url"] as? String,
      let source = URL(string: raw),
      let key = args["key"] as? String,
      !key.isEmpty
    else {
      result(FlutterError(code: "bad_args", message: "缺少封面地址或 key", details: nil))
      return
    }
    let dest = coverFile(key)
    if FileManager.default.fileExists(atPath: dest.path) {
      result(["path": dest.path, "size": fileSize(dest.path), "skipped": true])
      return
    }
    var request = URLRequest(url: source)
    request.timeoutInterval = 20
    request.setValue(defaultUserAgent(), forHTTPHeaderField: "User-Agent")

    URLSession.shared.downloadTask(with: request) { temp, _, error in
      guard error == nil, let temp = temp, let data = try? Data(contentsOf: temp) else {
        DispatchQueue.main.async { result(FlutterError(code: "cover_failed", message: "封面下载失败", details: nil)) }
        return
      }
      guard UIImage(data: data) != nil else {
        try? FileManager.default.removeItem(at: temp)
        DispatchQueue.main.async { result(FlutterError(code: "cover_invalid", message: "返回的不是图片", details: nil)) }
        return
      }
      try? FileManager.default.removeItem(at: dest)
      do {
        try FileManager.default.moveItem(at: temp, to: dest)
      } catch {
        DispatchQueue.main.async { result(FlutterError(code: "cover_write", message: "封面写入失败", details: nil)) }
        return
      }
      DispatchQueue.main.async { result(["path": dest.path, "size": data.count]) }
    }.resume()
  }

  // MARK: - 升级 / 列表 / 删除 / 清理 / 统计

  private func cachePromote(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let from = args["from"] as? String, let to = args["to"] as? String else {
      result(FlutterError(code: "bad_args", message: "缺少 key", details: nil))
      return
    }
    let srcName = safeName(from)
    let dstName = safeName(to)
    guard let items = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) else {
      result(FlutterError(code: "list_failed", message: "读不到缓存目录", details: nil))
      return
    }
    var moved = 0
    var finalPath = ""
    for item in items where item.deletingPathExtension().lastPathComponent == srcName {
      let ext = item.pathExtension
      let dest = cacheDir.appendingPathComponent(ext.isEmpty ? dstName : dstName + "." + ext)
      try? FileManager.default.removeItem(at: dest)
      if (try? FileManager.default.moveItem(at: item, to: dest)) != nil {
        moved += 1
        finalPath = dest.path
      }
    }
    guard moved > 0 else {
      result(FlutterError(code: "missing_temp", message: "没找到临时文件", details: nil))
      return
    }
    result(["moved": moved, "path": finalPath])
  }

  private func cacheList(result: @escaping FlutterResult) {
    var files: [[String: Any]] = []
    let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
    if let items = try? FileManager.default.contentsOfDirectory(
      at: cacheDir,
      includingPropertiesForKeys: keys,
      options: [.skipsHiddenFiles]
    ) {
      for item in items {
        let values = try? item.resourceValues(forKeys: Set(keys))
        files.append([
          "name": item.deletingPathExtension().lastPathComponent,
          "path": item.path,
          "size": values?.fileSize ?? 0,
          "mtime": Int((values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000),
        ])
      }
    }
    result(["files": files])
  }

  private func cacheDelete(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let key = args["key"] as? String else {
      result(FlutterError(code: "bad_args", message: "缺少 key", details: nil))
      return
    }
    let prefix = safeName(key)
    var removed = 0
    if let items = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) {
      for item in items where item.deletingPathExtension().lastPathComponent == prefix {
        try? FileManager.default.removeItem(at: item)
        removed += 1
      }
    }
    let cover = coverFile(key)
    if FileManager.default.fileExists(atPath: cover.path) {
      try? FileManager.default.removeItem(at: cover)
    }
    result(["removed": removed])
  }

  private func cacheClear(_ args: [String: Any], result: @escaping FlutterResult) {
    // 已下载保留的歌曲（keep）连同封面不删，只清自动缓存与其余封面。
    let keepKeys = Set((args["keep"] as? [String] ?? []).map { safeName($0) })
    var removed = 0
    if let items = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil) {
      for item in items {
        let base = item.deletingPathExtension().lastPathComponent
        if keepKeys.contains(base) { continue }
        if (try? FileManager.default.removeItem(at: item)) != nil { removed += 1 }
      }
    }
    if let covers = try? FileManager.default.contentsOfDirectory(at: coverDir, includingPropertiesForKeys: nil) {
      for item in covers {
        let base = item.deletingPathExtension().lastPathComponent
        if keepKeys.contains(base) { continue }
        try? FileManager.default.removeItem(at: item)
      }
    }
    result(["removed": removed])
  }

  private func cacheStat(result: @escaping FlutterResult) {
    var bytes = 0
    var count = 0
    if let items = try? FileManager.default.contentsOfDirectory(
      at: cacheDir,
      includingPropertiesForKeys: [.fileSizeKey],
      options: [.skipsHiddenFiles]
    ) {
      for item in items {
        let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        bytes += size
        count += 1
      }
    }
    result([
      "bytes": bytes,
      "count": count,
      "dir": cacheDir.path,
      "coverDir": coverDir.path,
    ])
  }

  // MARK: - URLSessionDownloadDelegate

  func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64,
    totalBytesExpectedToWrite: Int64
  ) {
    guard let key = taskKeys[downloadTask.taskIdentifier] else { return }
    emit([
      "key": key,
      "state": "progress",
      "received": totalBytesWritten,
      "total": totalBytesExpectedToWrite,
    ])
  }

  func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    let id = downloadTask.taskIdentifier
    guard let result = pendingResults[id], let key = taskKeys[id], let dest = taskTargets[id] else { return }
    if canceledKeys.remove(key) != nil {
      emit(["key": key, "state": "canceled", "message": "下载已取消"])
      DispatchQueue.main.async {
        result(FlutterError(code: "canceled", message: "下载已取消", details: nil))
      }
      cleanupTask(id)
      return
    }
    let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
    guard (200..<300).contains(status) else {
      emit(["key": key, "state": "error", "message": "HTTP \(status)"])
      DispatchQueue.main.async {
        result(FlutterError(code: "http_status", message: "下载失败：HTTP \(status)", details: nil))
      }
      cleanupTask(id)
      return
    }
    do {
      if FileManager.default.fileExists(atPath: dest.path) {
        try FileManager.default.removeItem(at: dest)
      }
      try FileManager.default.moveItem(at: location, to: dest)
      let size = fileSize(dest.path)
      guard size > 0 else {
        try? FileManager.default.removeItem(at: dest)
        emit(["key": key, "state": "error", "message": "文件为空"])
        DispatchQueue.main.async {
          result(FlutterError(code: "empty_file", message: "下载到的文件是空的", details: nil))
        }
        cleanupTask(id)
        return
      }
      emit(["key": key, "state": "done", "received": size, "total": size])
      DispatchQueue.main.async { result(["path": dest.path, "size": size]) }
    } catch {
      emit(["key": key, "state": "error", "message": error.localizedDescription])
      DispatchQueue.main.async {
        result(FlutterError(code: "write_failed", message: "存盘失败：\(error.localizedDescription)", details: nil))
      }
    }
    cleanupTask(id)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let id = task.taskIdentifier
    if let key = taskKeys[id], canceledKeys.remove(key) != nil {
      emit(["key": key, "state": "canceled", "message": "下载已取消"])
      if let result = pendingResults[id] {
        DispatchQueue.main.async {
          result(FlutterError(code: "canceled", message: "下载已取消", details: nil))
        }
      }
      cleanupTask(id)
      return
    }
    guard let error = error else {
      cleanupTask(id)
      return
    }
    if let key = taskKeys[id] {
      emit(["key": key, "state": "error", "message": error.localizedDescription])
    }
    if let result = pendingResults[id] {
      DispatchQueue.main.async {
        result(FlutterError(code: "download_failed", message: "下载中断：\(error.localizedDescription)", details: nil))
      }
    }
    cleanupTask(id)
  }

  private func cleanupTask(_ id: Int) {
    if let key = taskKeys[id] {
      taskIdsByKey[key] = nil
    }
    tasksById[id] = nil
    pendingResults[id] = nil
    taskKeys[id] = nil
    taskTargets[id] = nil
  }
}