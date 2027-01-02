package com.yd.kesong.music

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var playerCore: KesongPlayerCore? = null
    private var share: KesongShare? = null
    private var pluginRuntime: KesongPluginRuntime? = null
    private var pluginHost: KesongPluginHost? = null
    private var secrets: KesongSecrets? = null
    private var webSession: KesongPluginWebSession? = null
    private var audioEffects: KesongAudioEffects? = null
    private var localMusic: KesongLocalMusic? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        KesongAppState.activity = this
        KesongAppState.visible = true
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 9001)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        KesongPrefs(applicationContext, messenger)
        KesongCache(applicationContext, messenger)
        KesongAccount(applicationContext, messenger)
        playerCore = KesongPlayerCore(this, messenger)
        share = KesongShare(this, messenger)
        pluginRuntime = KesongPluginRuntime(messenger)
        pluginHost = KesongPluginHost(this, messenger)
        secrets = KesongSecrets(this, messenger)
        webSession = KesongPluginWebSession(this, messenger)
        audioEffects = KesongAudioEffects(messenger)
        localMusic = KesongLocalMusic(this, messenger)
        pluginHost?.importFromIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        pluginHost?.importFromIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        KesongAppState.activity = this
        KesongAppState.visible = true
    }

    override fun onPause() {
        KesongAppState.visible = false
        super.onPause()
    }

    override fun onDestroy() {
        playerCore?.dispose()
        playerCore = null
        pluginRuntime?.dispose()
        pluginRuntime = null
        pluginHost = null
        webSession?.dispose()
        webSession = null
        audioEffects?.dispose()
        audioEffects = null
        localMusic?.dispose()
        localMusic = null
        if (KesongAppState.activity === this) KesongAppState.activity = null
        super.onDestroy()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (localMusic?.onActivityResult(requestCode, resultCode) == true) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        if (requestCode == KesongPluginHost.REQUEST_PICK_PLUGIN) {
            pluginHost?.onActivityResult(resultCode, data)
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        share?.onRequestPermissionsResult(requestCode, grantResults)
        localMusic?.onRequestPermissionsResult(requestCode, grantResults)
    }
}
