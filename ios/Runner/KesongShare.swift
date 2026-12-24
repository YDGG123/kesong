import Flutter
import Photos
import UIKit

/// 歌词海报保存到相册与系统分享（UIActivityViewController）。
final class KesongShare: NSObject {
  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.yd.kesong.music/share",
      binaryMessenger: messenger
    )
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "getAppVersion":
      let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        ?? "2.0.0"
      let buildRaw =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
      result(["version": version, "build": Int(buildRaw) ?? 1])
      return
    case "shareFile":
      guard let path = args["path"] as? String, !path.isEmpty else {
        result(
          FlutterError(code: "BAD_ARGS", message: "安装包路径是空的，请重试", details: nil)
        )
        return
      }
      let fileUrl = URL(fileURLWithPath: path)
      guard FileManager.default.fileExists(atPath: path) else {
        result(
          FlutterError(code: "NO_FILE", message: "安装包不存在，请重新下载", details: nil)
        )
        return
      }
      presentShare(urls: [fileUrl], result: result)
      return
    case "exportAudio":
      exportAudio(args, result: result)
      return
    case "saveImage", "shareImage":
      break
    default:
      result(FlutterMethodNotImplemented)
      return
    }
    guard
      let typed = args["bytes"] as? FlutterStandardTypedData,
      !typed.data.isEmpty
    else {
      result(
        FlutterError(code: "BAD_ARGS", message: "海报图片是空的，请重试", details: nil)
      )
      return
    }
    let rawName = (args["name"] as? String) ?? "kesong-poster.png"
    let name = Self.safeName(rawName)
    switch call.method {
    case "saveImage":
      saveImage(data: typed.data, result: result)
    case "shareImage":
      shareImage(data: typed.data, name: name, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func safeName(_ raw: String) -> String {
    let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\u{0}")
    let cleaned = raw.components(separatedBy: invalid).joined()
    let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return "kesong-poster.png" }
    return trimmed.hasSuffix(".png") ? trimmed : "\(trimmed).png"
  }

  private func saveImage(data: Data, result: @escaping FlutterResult) {
    guard let image = UIImage(data: data) else {
      result(
        FlutterError(code: "BAD_IMAGE", message: "图片解析失败，请重试", details: nil)
      )
      return
    }
    let save: () -> Void = {
      PHPhotoLibrary.shared().performChanges({
        PHAssetChangeRequest.creationRequestForAsset(from: image)
      }) { success, error in
        DispatchQueue.main.async {
          if success {
            result(true)
          } else {
            result(
              FlutterError(
                code: "SAVE_FAILED",
                message: error?.localizedDescription ?? "保存失败，请重试",
                details: nil
              )
            )
          }
        }
      }
    }

    switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
    case .authorized, .limited:
      save()
    case .notDetermined:
      PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
        DispatchQueue.main.async {
          if status == .authorized || status == .limited {
            save()
          } else {
            result(
              FlutterError(
                code: "PERMISSION_DENIED",
                message: "没有相册权限，请在系统设置中允许可颂音乐添加照片",
                details: nil
              )
            )
          }
        }
      }
    default:
      result(
        FlutterError(
          code: "PERMISSION_DENIED",
          message: "没有相册权限，请在系统设置中允许可颂音乐添加照片",
          details: nil
        )
      )
    }
  }

  private func shareImage(
    data: Data,
    name: String,
    result: @escaping FlutterResult
  ) {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    do {
      try data.write(to: url, options: .atomic)
    } catch {
      result(
        FlutterError(code: "WRITE_FAILED", message: "临时文件写入失败，请重试", details: nil)
      )
      return
    }
    presentShare(urls: [url], result: result)
  }

  /// 导出歌曲：把缓存文件复制成「歌手 - 歌名.扩展名」到临时目录，
  /// 再拉起系统分享面板，用户可存储到「文件」或分享给其他 App。
  private func exportAudio(_ args: [String: Any], result: @escaping FlutterResult) {
    let fm = FileManager.default
    guard let rawFiles = args["files"] as? [[String: Any]], !rawFiles.isEmpty else {
      result(
        FlutterError(code: "BAD_ARGS", message: "没有可导出的歌曲", details: nil)
      )
      return
    }
    let exportDir = fm.temporaryDirectory.appendingPathComponent(
      "kesong-exports", isDirectory: true
    )
    do {
      if fm.fileExists(atPath: exportDir.path) {
        try fm.removeItem(at: exportDir)
      }
      try fm.createDirectory(at: exportDir, withIntermediateDirectories: true)
      var urls: [URL] = []
      var used = Set<String>()
      for raw in rawFiles {
        guard let path = raw["path"] as? String, !path.isEmpty else {
          throw NSError(
            domain: "kesong", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "导出文件路径为空"]
          )
        }
        guard fm.fileExists(atPath: path) else {
          throw NSError(
            domain: "kesong", code: 2,
            userInfo: [NSLocalizedDescriptionKey: "歌曲文件不存在，请重新下载后再导出"]
          )
        }
        let ext = (path as NSString).pathExtension
        let desired = (raw["name"] as? String) ?? (path as NSString).lastPathComponent
        let safe = Self.safeAudioName(desired, ext: ext)
        let unique = Self.uniqueName(safe, used: &used)
        let dst = exportDir.appendingPathComponent(unique)
        try fm.copyItem(at: URL(fileURLWithPath: path), to: dst)
        urls.append(dst)
      }
      presentShare(
        urls: urls,
        result: result,
        response: ["count": urls.count, "shared": true]
      )
    } catch {
      result(
        FlutterError(
          code: "EXPORT_FAILED",
          message: error.localizedDescription,
          details: nil
        )
      )
    }
  }

  private static func safeAudioName(_ raw: String, ext: String) -> String {
    let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\u{0}")
    let cleaned = raw.components(separatedBy: invalid).joined()
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    let suffix = cleanExt.isEmpty ? "m4a" : cleanExt.lowercased()
    if cleaned.isEmpty { return "可颂音乐.\(suffix)" }
    if cleaned.lowercased().hasSuffix(".\(suffix)") { return cleaned }
    return "\(cleaned).\(suffix)"
  }

  private static func uniqueName(_ name: String, used: inout Set<String>) -> String {
    var candidate = name
    let ns = name as NSString
    let ext = ns.pathExtension
    let stem = ns.deletingPathExtension
    var index = 2
    while used.contains(candidate.lowercased()) {
      candidate = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
      index += 1
    }
    used.insert(candidate.lowercased())
    return candidate
  }

  private func presentShare(
    urls: [URL],
    result: @escaping FlutterResult,
    response: Any? = nil
  ) {
    guard let top = Self.topViewController() else {
      result(
        FlutterError(code: "NO_VIEW", message: "当前页面不可用，请重试", details: nil)
      )
      return
    }
    let controller = UIActivityViewController(
      activityItems: urls,
      applicationActivities: nil
    )
    if let popover = controller.popoverPresentationController {
      popover.sourceView = top.view
      popover.sourceRect = CGRect(
        x: top.view.bounds.midX,
        y: top.view.bounds.midY,
        width: 1,
        height: 1
      )
      popover.permittedArrowDirections = []
    }
    top.present(controller, animated: true) {
      result(response ?? true)
    }
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap {
      $0 as? UIWindowScene
    }
    let windows = scenes.flatMap { $0.windows }
    let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
    guard var top = window?.rootViewController else { return nil }
    while let presented = top.presentedViewController, !presented.isBeingDismissed {
      top = presented
    }
    if let nav = top as? UINavigationController, let visible = nav.visibleViewController {
      return visible
    }
    if let tab = top as? UITabBarController, let selected = tab.selectedViewController {
      return selected
    }
    return top
  }
}