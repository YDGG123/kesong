package com.yd.kesong.music

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var playerCore: MoPlayerCore? = null
    private var share: MoShare? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        MoAppState.activity = this
        MoAppState.visible = true
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 9001)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MoPrefs(applicationContext, messenger)
        MoCache(applicationContext, messenger)
        MoAccount(applicationContext, messenger)
        playerCore = MoPlayerCore(this, messenger)
        share = MoShare(this, messenger)
    }

    override fun onResume() {
        super.onResume()
        MoAppState.activity = this
        MoAppState.visible = true
    }

    override fun onPause() {
        MoAppState.visible = false
        super.onPause()
    }

    override fun onDestroy() {
        playerCore?.dispose()
        playerCore = null
        if (MoAppState.activity === this) MoAppState.activity = null
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        share?.onRequestPermissionsResult(requestCode, grantResults)
    }
}
