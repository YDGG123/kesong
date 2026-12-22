import Foundation
import CQuickJS

/// 一个隔离的 QuickJS runtime 句柄。
/// 所有方法都应在同一个串行队列上调用（`interrupt` 例外，可从任意线程调用）。
public final class QuickJSRuntime {
    private var handle: OpaquePointer?
    private let lock = NSLock()

    public init?(memoryLimit: Int = 0, stackLimit: Int = 0) {
        handle = kesong_qjs_create(memoryLimit, stackLimit)
        if handle == nil { return nil }
    }

    deinit {
        destroy()
    }

    public func eval(_ code: String, filename: String) -> String {
        guard let rt = handle else {
            return "{\"ok\":false,\"error\":{\"name\":\"Error\",\"message\":\"runtime 已销毁\",\"stack\":\"\"}}"
        }
        let result: UnsafeMutablePointer<CChar>? = code.withCString { codePtr in
            filename.withCString { filePtr in
                kesong_qjs_eval(rt, codePtr, filePtr)
            }
        }
        return Self.takeString(result)
    }

    public func pump() -> String {
        guard let rt = handle else {
            return "{\"error\":null}"
        }
        return Self.takeString(kesong_qjs_pump(rt))
    }

    public func takeRequests() -> String {
        guard let rt = handle else {
            return "[]"
        }
        return Self.takeString(kesong_qjs_take_requests(rt))
    }

    public func resolve(id: Int32, ok: Bool, payload: String) {
        guard let rt = handle else { return }
        payload.withCString { ptr in
            kesong_qjs_resolve(rt, id, ok ? 1 : 0, ptr)
        }
    }

    /// 可从任意线程调用：置位中断标记，正在执行的脚本会在下一个检查点停下。
    public func interrupt() {
        lock.lock()
        if let rt = handle {
            kesong_qjs_interrupt(rt)
        }
        lock.unlock()
    }

    public func destroy() {
        lock.lock()
        let rt = handle
        handle = nil
        lock.unlock()
        if let rt = rt {
            kesong_qjs_destroy(rt)
        }
    }

    private static func takeString(_ raw: UnsafeMutablePointer<CChar>?) -> String {
        guard let raw = raw else { return "" }
        defer { kesong_qjs_free(raw) }
        return String(cString: raw)
    }
}