import Flutter
import Foundation
import UniformTypeIdentifiers
import UIKit

/// 插件宿主通道（`com.yd.kesong.music/plugin_host`）：
/// - `getPluginDirs`：返回 `<Application Support>/kesong-plugins` 与 `kesong-plugin-data`（自动创建）
/// - `pickPluginFile`：系统文件选择器选一个 `.mplugin` 并复制到临时目录（取消返回 null）
private final class PluginImportInbox {
  static let shared = PluginImportInbox()
  private let lock = NSLock()
  private var items: [[String: Any]] = []

  func append(_ item: [String: Any]) {
    lock.lock()
    items.append(item)
    lock.unlock()
  }

  func drain() -> [[String: Any]] {
    lock.lock()
    let copy = items
    items.removeAll()
    lock.unlock()
    return copy
  }
}

final class KesongPluginHost: NSObject, UIDocumentPickerDelegate {
  private static weak var activeHost: KesongPluginHost?
  private let channel: FlutterMethodChannel
  private var pendingPickResult: FlutterResult?
  private var pendingPickDefaultName = "plugin.mplugin"

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.yd.kesong.music/plugin_host", binaryMessenger: messenger)
    super.init()
    Self.activeHost = self
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
  }

  /// 由 SceneDelegate 调用：把系统交给应用的文件复制到临时目录并加入待取队列。
  static func receive(urls: [URL]) {
    let fm = FileManager.default
    for url in urls {
      let started = url.startAccessingSecurityScopedResource()
      defer {
        if started { url.stopAccessingSecurityScopedResource() }
      }
      do {
        let name = url.lastPathComponent.isEmpty ? "plugin.mplugin" : url.lastPathComponent
        let dir = fm.temporaryDirectory
          .appendingPathComponent("kesong-plugin-import", isDirectory: true)
          .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(name.replacingOccurrences(of: "/", with: "_"))
        if fm.fileExists(atPath: dest.path) {
          try fm.removeItem(at: dest)
        }
        try fm.copyItem(at: url, to: dest)
        let attrs = try? fm.attributesOfItem(atPath: dest.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        PluginImportInbox.shared.append([
          "path": dest.path,
          "name": name,
          "size": size,
        ])
      } catch {
        // 无法读取的文件直接跳过，不阻塞其它分享文件。
      }
    }
    DispatchQueue.main.async {
      activeHost?.channel.invokeMethod("pluginImportPending", arguments: nil)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "getPluginDirs":
      do {
        result(try Self.pluginDirs())
      } catch {
        result(
          FlutterError(
            code: "io", message: "无法创建插件目录：\(error.localizedDescription)", details: nil))
      }
    case "openUrl":
      let args = call.arguments as? [String: Any] ?? [:]
      guard let raw = args["url"] as? String,
        let url = URL(string: raw), url.scheme == "https", url.host != nil
      else {
        result(false)
        return
      }
      UIApplication.shared.open(url, options: [:]) { opened in
        result(opened)
      }
    case "takePendingPluginImports":
      result(PluginImportInbox.shared.drain())
    case "pickPluginFile":
      presentPicker(
        result: result, types: [UTType.data], defaultName: "plugin.mplugin")
    case "pickLxScriptFile":
      presentPicker(
        result: result,
        types: [UTType.plainText, UTType.sourceCode, UTType.data],
        defaultName: "source.js")
    case "pickAudioEffectsPresetFile":
      presentPicker(
        result: result,
        types: [UTType.json, UTType.plainText, UTType.data],
        defaultName: "effect.json")
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func presentPicker(
    result: @escaping FlutterResult,
    types: [UTType],
    defaultName: String
  ) {
    if pendingPickResult != nil {
      result(FlutterError(code: "busy", message: "文件选择器已打开", details: nil))
      return
    }
    guard let presenter = Self.topViewController() else {
      result(FlutterError(code: "no-ui", message: "当前没有可用的界面", details: nil))
      return
    }
    pendingPickResult = result
    pendingPickDefaultName = defaultName
    let picker = UIDocumentPickerViewController(
      forOpeningContentTypes: types, asCopy: true)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    picker.modalPresentationStyle = .formSheet
    presenter.present(picker, animated: true)
  }

  private static func pluginDirs() throws -> [String: String] {
    let fm = FileManager.default
    let base = try fm.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
      create: true
    )
    let plugins = base.appendingPathComponent("kesong-plugins", isDirectory: true)
    let data = base.appendingPathComponent("kesong-plugin-data", isDirectory: true)
    try fm.createDirectory(at: plugins, withIntermediateDirectories: true)
    try fm.createDirectory(at: data, withIntermediateDirectories: true)
    return [
      "plugins": plugins.path,
      "data": data.path,
    ]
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

  // MARK: - UIDocumentPickerDelegate

  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    guard let result = pendingPickResult else { return }
    pendingPickResult = nil
    guard let url = urls.first else {
      result(nil)
      return
    }
    let started = url.startAccessingSecurityScopedResource()
    defer {
      if started { url.stopAccessingSecurityScopedResource() }
    }
    do {
      let fm = FileManager.default
      let name = url.lastPathComponent.isEmpty ? pendingPickDefaultName : url.lastPathComponent
      let tempDir = fm.temporaryDirectory.appendingPathComponent(
        "kesong-plugin-pick-\(UUID().uuidString)", isDirectory: true)
      try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
      let dest = tempDir.appendingPathComponent(name)
      if fm.fileExists(atPath: dest.path) {
        try fm.removeItem(at: dest)
      }
      try fm.copyItem(at: url, to: dest)
      let attrs = try fm.attributesOfItem(atPath: dest.path)
      let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
      result([
        "path": dest.path,
        "name": name,
        "size": size,
      ])
    } catch {
      result(
        FlutterError(
          code: "io", message: "读取所选文件失败：\(error.localizedDescription)", details: nil))
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard let result = pendingPickResult else { return }
    pendingPickResult = nil
    result(nil)
  }
}