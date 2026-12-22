import Flutter
import Foundation
import QuickJSKit

/// 插件 JS 运行时通道（`com.yd.kesong.music/plugin_runtime`）。
///
/// 每个插件 runtime 一个独立串行队列执行 QuickJS：脚本执行不会卡住主线程，
/// `interrupt` 直接从调用线程置位，超时也能打断死循环。
final class KesongPluginRuntime: NSObject {
  private let channel: FlutterMethodChannel
  private let registryQueue = DispatchQueue(label: "com.yd.kesong.music.plugin-runtimes")
  private var runtimes: [Int: RuntimeBox] = [:]
  private var nextId: Int = 1

  private final class RuntimeBox {
    let id: Int
    let rt: QuickJSRuntime
    let queue: DispatchQueue

    init(id: Int, rt: QuickJSRuntime) {
      self.id = id
      self.rt = rt
      self.queue = DispatchQueue(
        label: "com.yd.kesong.music.plugin-runtime.\(id)", qos: .userInitiated)
    }
  }

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.yd.kesong.music/plugin_runtime", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
  }

  private func box(_ runtimeId: Int) -> RuntimeBox? {
    registryQueue.sync { runtimes[runtimeId] }
  }

  private static func runtimeMissing() -> String {
    return
      "{\"ok\":false,\"error\":{\"name\":\"Error\",\"message\":\"插件运行时不存在或已销毁\",\"stack\":\"\"}}"
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "create":
      let mb = (args["memoryLimitMb"] as? NSNumber)?.intValue ?? 64
      let memory = max(8, mb) * 1024 * 1024
      guard let rt = QuickJSRuntime(memoryLimit: memory, stackLimit: 512 * 1024) else {
        result(
          FlutterError(
            code: "unavailable", message: "QuickJS 初始化失败", details: nil))
        return
      }
      let id: Int = registryQueue.sync {
        let assigned = nextId
        nextId += 1
        runtimes[assigned] = RuntimeBox(id: assigned, rt: rt)
        return assigned
      }
      result(id)
    case "eval":
      guard let runtimeId = (args["runtimeId"] as? NSNumber)?.intValue,
        let target = box(runtimeId)
      else {
        result(Self.runtimeMissing())
        return
      }
      let code = args["code"] as? String ?? ""
      let filename = args["filename"] as? String ?? "plugin.js"
      target.queue.async {
        let output = target.rt.eval(code, filename: filename)
        DispatchQueue.main.async { result(output) }
      }
    case "pump":
      guard let runtimeId = (args["runtimeId"] as? NSNumber)?.intValue,
        let target = box(runtimeId)
      else {
        result("{\"error\":null}")
        return
      }
      target.queue.async {
        let output = target.rt.pump()
        DispatchQueue.main.async { result(output) }
      }
    case "takeRequests":
      guard let runtimeId = (args["runtimeId"] as? NSNumber)?.intValue,
        let target = box(runtimeId)
      else {
        result("[]")
        return
      }
      target.queue.async {
        let output = target.rt.takeRequests()
        DispatchQueue.main.async { result(output) }
      }
    case "resolve":
      guard let runtimeId = (args["runtimeId"] as? NSNumber)?.intValue,
        let target = box(runtimeId)
      else {
        result(nil)
        return
      }
      let requestId = Int32((args["id"] as? NSNumber)?.intValue ?? 0)
      let ok = (args["ok"] as? NSNumber)?.boolValue ?? false
      let payload = args["payload"] as? String ?? "null"
      target.queue.async {
        target.rt.resolve(id: requestId, ok: ok, payload: payload)
        DispatchQueue.main.async { result(nil) }
      }
    case "interrupt":
      guard let runtimeId = (args["runtimeId"] as? NSNumber)?.intValue,
        let target = box(runtimeId)
      else {
        result(nil)
        return
      }
      // 不排队：正在执行的 eval 占着串行队列，这里必须直接置中断位。
      target.rt.interrupt()
      result(nil)
    case "destroy":
      guard let runtimeId = (args["runtimeId"] as? NSNumber)?.intValue else {
        result(nil)
        return
      }
      let target: RuntimeBox? = registryQueue.sync {
        let removed = runtimes.removeValue(forKey: runtimeId)
        return removed
      }
      if let target = target {
        target.queue.async {
          target.rt.destroy()
          DispatchQueue.main.async { result(nil) }
        }
      } else {
        result(nil)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}