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
      presentShare(url: fileUrl, result: result)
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
    presentShare(url: url, result: result)
  }

  private func presentShare(url: URL, result: @escaping FlutterResult) {
    guard let top = Self.topViewController() else {
      result(
        FlutterError(code: "NO_VIEW", message: "当前页面不可用，请重试", details: nil)
      )
      return
    }
    let controller = UIActivityViewController(
      activityItems: [url],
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
      result(true)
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