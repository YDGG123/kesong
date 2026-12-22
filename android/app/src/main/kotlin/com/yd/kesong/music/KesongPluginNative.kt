package com.yd.kesong.music

/** QuickJS 原生封装（libkesong_qjs.so，由 cpp/Android.mk 编译）。 */
object KesongPluginNative {
    external fun create(memoryLimit: Long, stackLimit: Long): Long

    external fun destroy(handle: Long)

    external fun eval(handle: Long, code: ByteArray, filename: ByteArray): ByteArray?

    external fun pump(handle: Long): ByteArray?

    external fun takeRequests(handle: Long): ByteArray?

    external fun resolve(handle: Long, id: Int, ok: Boolean, payload: ByteArray)

    external fun interrupt(handle: Long)

    @Volatile
    private var loadAttempted = false

    @Volatile
    private var loaded = false

    /** 首次使用时加载 .so；加载失败返回 false（模拟器缺 lib 等场景不崩）。 */
    @Synchronized
    fun ensureLoaded(): Boolean {
        if (!loadAttempted) {
            loadAttempted = true
            loaded = try {
                System.loadLibrary("kesong_qjs")
                true
            } catch (e: UnsatisfiedLinkError) {
                false
            }
        }
        return loaded
    }
}