package com.yd.kesong.music

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * 插件 JS 运行时通道（com.yd.kesong.music/plugin_runtime）。
 *
 * 每个插件 runtime 一个独立单线程 executor 串行执行 QuickJS；interrupt 直接跨线程置位，
 * 超时也能打断死循环。
 */
class KesongPluginRuntime(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.yd.kesong.music/plugin_runtime")
    private val main = Handler(Looper.getMainLooper())
    private val registry = Any()
    private var nextId = 1
    private val runtimes = mutableMapOf<Int, RuntimeBox>()

    private class RuntimeBox(val id: Int, @Volatile var handle: Long) {
        val lock = Any()
        val executor = Executors.newSingleThreadExecutor { r ->
            Thread(r, "kesong-plugin-runtime-$id").apply { isDaemon = true }
        }
    }

    init {
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun boxOf(runtimeId: Int): RuntimeBox? = synchronized(registry) { runtimes[runtimeId] }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val runtimeId = call.argument<Number>("runtimeId")?.toInt()
        when (call.method) {
            "create" -> {
                val mb = (call.argument<Number>("memoryLimitMb")?.toInt() ?: 64).coerceAtLeast(8)
                if (!KesongPluginNative.ensureLoaded()) {
                    result.error("unavailable", "QuickJS 原生库未加载", null)
                    return
                }
                val handle = try {
                    KesongPluginNative.create(mb.toLong() * 1024L * 1024L, 512L * 1024L)
                } catch (t: Throwable) {
                    0L
                }
                if (handle == 0L) {
                    result.error("unavailable", "QuickJS 初始化失败", null)
                    return
                }
                val id: Int = synchronized(registry) {
                    val assigned = nextId++
                    runtimes[assigned] = RuntimeBox(assigned, handle)
                    assigned
                }
                result.success(id)
            }
            "eval" -> {
                val box = runtimeId?.let { boxOf(it) }
                if (box == null) {
                    result.success(MISSING_RUNTIME)
                    return
                }
                val code = (call.argument<String>("code") ?: "").toByteArray(Charsets.UTF_8)
                val filename = (call.argument<String>("filename") ?: "plugin.js").toByteArray(Charsets.UTF_8)
                box.executor.execute {
                    val h = box.handle
                    val out: String? = if (h == 0L) null else KesongPluginNative.eval(h, code, filename)?.toString(Charsets.UTF_8)
                    val payload = out ?: MISSING_RUNTIME
                    main.post { result.success(payload) }
                }
            }
            "pump" -> {
                val box = runtimeId?.let { boxOf(it) }
                if (box == null) {
                    result.success("{\"error\":null}")
                    return
                }
                box.executor.execute {
                    val h = box.handle
                    val out = (if (h == 0L) null else KesongPluginNative.pump(h)?.toString(Charsets.UTF_8)) ?: "{\"error\":null}"
                    main.post { result.success(out) }
                }
            }
            "takeRequests" -> {
                val box = runtimeId?.let { boxOf(it) }
                if (box == null) {
                    result.success("[]")
                    return
                }
                box.executor.execute {
                    val h = box.handle
                    val out = (if (h == 0L) null else KesongPluginNative.takeRequests(h)?.toString(Charsets.UTF_8)) ?: "[]"
                    main.post { result.success(out) }
                }
            }
            "resolve" -> {
                val box = runtimeId?.let { boxOf(it) }
                if (box == null) {
                    result.success(null)
                    return
                }
                val id = call.argument<Number>("id")?.toInt() ?: 0
                val ok = call.argument<Boolean>("ok") ?: false
                val payload = (call.argument<String>("payload") ?: "null").toByteArray(Charsets.UTF_8)
                box.executor.execute {
                    val h = box.handle
                    if (h != 0L) KesongPluginNative.resolve(h, id, ok, payload)
                    main.post { result.success(null) }
                }
            }
            "interrupt" -> {
                // 不排队：正在执行的 eval 占着 executor，这里必须直接置中断位。
                val box = runtimeId?.let { boxOf(it) }
                if (box != null) {
                    synchronized(box.lock) {
                        if (box.handle != 0L) {
                            try {
                                KesongPluginNative.interrupt(box.handle)
                            } catch (_: Throwable) {
                            }
                        }
                    }
                }
                result.success(null)
            }
            "destroy" -> {
                val box: RuntimeBox? = if (runtimeId == null) null else synchronized(registry) {
                    runtimes.remove(runtimeId)
                }
                if (box == null) {
                    result.success(null)
                    return
                }
                box.executor.execute {
                    synchronized(box.lock) {
                        if (box.handle != 0L) {
                            try {
                                KesongPluginNative.destroy(box.handle)
                            } catch (_: Throwable) {
                            }
                            box.handle = 0L
                        }
                    }
                    box.executor.shutdown()
                    main.post { result.success(null) }
                }
            }
            else -> result.notImplemented()
        }
    }

    /** MainActivity.onDestroy 时释放所有 runtime（不回调 Flutter）。 */
    fun dispose() {
        val boxes: List<RuntimeBox> = synchronized(registry) {
            val copy = runtimes.values.toList()
            runtimes.clear()
            copy
        }
        for (box in boxes) {
            try {
                box.executor.execute {
                    synchronized(box.lock) {
                        if (box.handle != 0L) {
                            try {
                                KesongPluginNative.destroy(box.handle)
                            } catch (_: Throwable) {
                            }
                            box.handle = 0L
                        }
                    }
                    box.executor.shutdown()
                }
            } catch (_: Throwable) {
            }
        }
    }

    private companion object {
        const val MISSING_RUNTIME =
            "{\"ok\":false,\"error\":{\"name\":\"Error\",\"message\":\"插件运行时不存在或已销毁\",\"stack\":\"\"}}"
    }
}