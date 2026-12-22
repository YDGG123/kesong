import Flutter
import Foundation
import Security

/// 插件安全存储通道（`com.yd.kesong.music/secrets`）：iOS Keychain 实现。
/// 命名空间写进 Keychain service，槽位作为 account；卸载/清数据可按命名空间整体清理。
final class KesongSecrets {
  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.yd.kesong.music/secrets", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
  }

  private func service(_ namespace: String) -> String {
    return "com.yd.kesong.music.plugins.\(namespace)"
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    guard let namespace = args["namespace"] as? String, !namespace.isEmpty else {
      result(FlutterError(code: "invalid-argument", message: "缺少命名空间", details: nil))
      return
    }
    let svc = service(namespace)
    switch call.method {
    case "get":
      guard let slot = args["slot"] as? String, !slot.isEmpty else {
        result(FlutterError(code: "invalid-argument", message: "缺少槽位名", details: nil))
        return
      }
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: svc,
        kSecAttrAccount as String: slot,
        kSecReturnData as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne,
      ]
      var item: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &item)
      if status == errSecSuccess {
        if let data = item as? Data {
          result(String(data: data, encoding: .utf8))
        } else {
          result(nil)
        }
      } else if status == errSecItemNotFound {
        result(nil)
      } else {
        result(FlutterError(code: "keychain", message: "读取安全存储失败（\(status)）", details: nil))
      }
    case "set":
      guard let slot = args["slot"] as? String, !slot.isEmpty,
        let value = args["value"] as? String
      else {
        result(FlutterError(code: "invalid-argument", message: "缺少槽位名或值", details: nil))
        return
      }
      let data = Data(value.utf8)
      let baseQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: svc,
        kSecAttrAccount as String: slot,
      ]
      let update: [String: Any] = [kSecValueData as String: data]
      var status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
      if status == errSecItemNotFound {
        var add = baseQuery
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        status = SecItemAdd(add as CFDictionary, nil)
      }
      if status == errSecSuccess {
        result(nil)
      } else {
        result(FlutterError(code: "keychain", message: "写入安全存储失败（\(status)）", details: nil))
      }
    case "remove":
      guard let slot = args["slot"] as? String, !slot.isEmpty else {
        result(FlutterError(code: "invalid-argument", message: "缺少槽位名", details: nil))
        return
      }
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: svc,
        kSecAttrAccount as String: slot,
      ]
      let status = SecItemDelete(query as CFDictionary)
      if status == errSecSuccess || status == errSecItemNotFound {
        result(nil)
      } else {
        result(FlutterError(code: "keychain", message: "删除安全存储失败（\(status)）", details: nil))
      }
    case "clearNamespace":
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: svc,
        kSecReturnAttributes as String: true,
        kSecMatchLimit as String: kSecMatchLimitAll,
      ]
      var items: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &items)
      if status == errSecItemNotFound {
        result(nil)
        return
      }
      if status != errSecSuccess {
        result(FlutterError(code: "keychain", message: "读取安全存储失败（\(status)）", details: nil))
        return
      }
      let list = items as? [[String: Any]] ?? []
      for item in list {
        guard let slot = item[kSecAttrAccount as String] as? String else { continue }
        let del: [String: Any] = [
          kSecClass as String: kSecClassGenericPassword,
          kSecAttrService as String: svc,
          kSecAttrAccount as String: slot,
        ]
        SecItemDelete(del as CFDictionary)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
