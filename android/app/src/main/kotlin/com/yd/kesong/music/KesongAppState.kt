package com.yd.kesong.music

/**
 * 进程内共享的 Activity / 前后台状态。
 * 播放内核用它判断是否把 50ms 进度事件推给 Dart，以及是否需要申请通知权限。
 */
object KesongAppState {
    @Volatile
    var visible: Boolean = false

    @Volatile
    var activity: MainActivity? = null
}