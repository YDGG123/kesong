package com.yd.kesong.music

import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.TypedValue
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 账号凭证安全存储 + 原生人机验证 / 酷狗官方 H5 登录（对应 iOS KesongAccount.swift）。
 *
 * token 使用 Android Keystore 生成的 AES-256-GCM 密钥加密后存 SharedPreferences，不落明文；
 * 人机验证与官方登录都在应用内 WebView 里由用户本人完成，不自动绕过。
 */
class KesongAccount(context: Context, messenger: BinaryMessenger) {
    private val appContext = context.applicationContext
    private val channel = MethodChannel(messenger, "com.yd.kesong.music/account")
    private val prefs = appContext.getSharedPreferences("kesong_secure", Context.MODE_PRIVATE)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val keyAlias = "kesong_account_key"
    private val prefCipher = "kesong_account_cipher"
    private val prefIv = "kesong_account_iv"
    private val legacyKeyAlias = "moe_account_key"

    init {
        migrateLegacySession()
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    /** 旧版（改名前）加密会话迁到新 Keystore 别名与偏好文件，升级后无需重新登录。 */
    private fun migrateLegacySession() {
        if (prefs.contains(prefCipher) || prefs.contains(prefIv)) return
        val legacy = appContext.getSharedPreferences("moe_secure", Context.MODE_PRIVATE)
        val oldIv = legacy.getString("moe_account_iv", null)
        val oldCipher = legacy.getString("moe_account_cipher", null)
        if (oldIv.isNullOrEmpty() || oldCipher.isNullOrEmpty()) return
        try {
            val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val oldKey = keyStore.getKey(legacyKeyAlias, null) as? SecretKey ?: return
            val decrypt = Cipher.getInstance("AES/GCM/NoPadding")
            decrypt.init(Cipher.DECRYPT_MODE, oldKey, GCMParameterSpec(128, Base64.decode(oldIv, Base64.NO_WRAP)))
            val plain = decrypt.doFinal(Base64.decode(oldCipher, Base64.NO_WRAP))
            val encrypt = Cipher.getInstance("AES/GCM/NoPadding")
            encrypt.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
            val encrypted = encrypt.doFinal(plain)
            prefs.edit()
                .putString(prefIv, Base64.encodeToString(encrypt.iv, Base64.NO_WRAP))
                .putString(prefCipher, Base64.encodeToString(encrypted, Base64.NO_WRAP))
                .apply()
            legacy.edit().clear().apply()
            try { keyStore.deleteEntry(legacyKeyAlias) } catch (_: Exception) {}
        } catch (_: Exception) {
            // 旧会话迁移失败不阻断启动，用户重新登录即可。
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "save" -> save(call, result)
            "load" -> load(result)
            "clear" -> clear(result)
            "riskVerify" -> {
                val txAppId = call.argument<String>("txAppId")
                if (txAppId.isNullOrEmpty()) {
                    result.error("bad_args", "缺少验证配置", null)
                } else {
                    presentRiskVerify(txAppId, result)
                }
            }
            "loginWeb" -> presentWebLogin(result)
            else -> result.notImplemented()
        }
    }

    // MARK: - Keystore 加密存取

    private fun getOrCreateKey(alias: String = keyAlias): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        val builder = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
        generator.init(builder.build())
        return generator.generateKey()
    }

    private fun save(call: MethodCall, result: MethodChannel.Result) {
        val token = call.argument<String>("token")
        if (token.isNullOrEmpty()) {
            result.error("bad_args", "缺少 token", null)
            return
        }
        try {
            val payload = JSONObject()
                .put("token", token)
                .put("userid", call.argument<String>("userid") ?: "")
                .put("nickname", call.argument<String>("nickname") ?: "")
                .put("avatar", call.argument<String>("avatar") ?: "")
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
            val encrypted = cipher.doFinal(payload.toString().toByteArray(Charsets.UTF_8))
            prefs.edit()
                .putString(prefIv, Base64.encodeToString(cipher.iv, Base64.NO_WRAP))
                .putString(prefCipher, Base64.encodeToString(encrypted, Base64.NO_WRAP))
                .apply()
            result.success(true)
        } catch (error: Exception) {
            result.error("keystore", "安全存储写入失败：${error.message ?: "未知错误"}", null)
        }
    }

    private fun load(result: MethodChannel.Result) {
        val ivText = prefs.getString(prefIv, null)
        val cipherText = prefs.getString(prefCipher, null)
        if (ivText.isNullOrEmpty() || cipherText.isNullOrEmpty()) {
            result.success(
                mapOf("token" to "", "userid" to "", "nickname" to "", "avatar" to "")
            )
            return
        }
        try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            val iv = Base64.decode(ivText, Base64.NO_WRAP)
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(128, iv))
            val plain = String(
                cipher.doFinal(Base64.decode(cipherText, Base64.NO_WRAP)),
                Charsets.UTF_8,
            )
            val json = JSONObject(plain)
            result.success(
                mapOf(
                    "token" to json.optString("token", ""),
                    "userid" to json.optString("userid", ""),
                    "nickname" to json.optString("nickname", ""),
                    "avatar" to json.optString("avatar", ""),
                )
            )
        } catch (_: Exception) {
            result.success(
                mapOf("token" to "", "userid" to "", "nickname" to "", "avatar" to "")
            )
        }
    }

    private fun clear(result: MethodChannel.Result) {
        prefs.edit().remove(prefIv).remove(prefCipher).apply()
        result.success(true)
    }

    // MARK: - 弹层基础

    private fun dp(context: Context, value: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value.toFloat(),
        context.resources.displayMetrics,
    ).toInt()

    private fun buildDialog(activity: Activity, title: String, cancelLabel: String, onCancel: () -> Unit): Triple<Dialog, WebView, LinearLayout> {
        val dialog = Dialog(activity)
        val root = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.parseColor("#FAF6F2"))
        }
        val bar = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(Color.parseColor("#FAF6F2"))
            gravity = android.view.Gravity.CENTER_VERTICAL
            setPadding(dp(activity, 16), dp(activity, 8), dp(activity, 16), dp(activity, 8))
        }
        val titleView = TextView(activity).apply {
            text = title
            textSize = 17f
            setTextColor(Color.parseColor("#3B2F28"))
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        val cancelView = TextView(activity).apply {
            text = cancelLabel
            textSize = 16f
            setTextColor(Color.parseColor("#A84831"))
            setPadding(dp(activity, 12), dp(activity, 8), 0, dp(activity, 8))
            setOnClickListener {
                dialog.dismiss()
                onCancel()
            }
        }
        bar.addView(titleView)
        bar.addView(cancelView)
        val webView = WebView(activity).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f,
            )
        }
        root.addView(bar)
        root.addView(webView)
        dialog.setContentView(root)
        dialog.window?.setLayout(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        )
        dialog.setCanceledOnTouchOutside(false)
        return Triple(dialog, webView, root)
    }

    // MARK: - 腾讯人机验证

    private fun presentRiskVerify(txAppId: String, result: MethodChannel.Result) {
        val activity = KesongAppState.activity ?: run {
            result.error("no_window", "当前没有可用的窗口", null)
            return
        }
        activity.runOnUiThread {
            var finished = false
            lateinit var dialog: Dialog
            lateinit var webView: WebView

            fun finish(outcome: () -> Unit) {
                if (finished) return
                finished = true
                try {
                    dialog.dismiss()
                } catch (_: Exception) {
                }
                webView.destroy()
                outcome()
            }

            val shell = buildDialog(activity, "安全验证", "关闭") {
                finish { result.error("cancelled", "已取消人机验证", null) }
            }
            dialog = shell.first
            webView = shell.second
            dialog.setOnCancelListener {
                finish { result.error("cancelled", "已取消人机验证", null) }
            }

            webView.settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                allowFileAccess = false
            }
            webView.webViewClient = object : WebViewClient() {
                private fun handle(target: Uri?): Boolean {
                    if (target == null || target.scheme != "kesong-captcha") return false
                    val map = LinkedHashMap<String, String>()
                    for (name in target.queryParameterNames) {
                        map[name] = target.getQueryParameter(name) ?: ""
                    }
                    finish { result.success(map) }
                    return true
                }

                override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                    return handle(request?.url)
                }

                @Deprecated("Deprecated in Java")
                override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
                    return handle(url?.let { Uri.parse(it) })
                }
            }
            webView.webChromeClient = WebChromeClient()

            val safeAppId = txAppId.replace("'", "")
            val html = """
                <!doctype html><html><head><meta charset="utf-8">
                <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
                <style>
                body{margin:0;font-family:sans-serif;background:#FAF6F2;color:#3B2F28;
                display:flex;align-items:center;justify-content:center;height:100vh;text-align:center;padding:24px;box-sizing:border-box}
                h2{font-size:20px;margin:0 0 10px}p{font-size:14px;line-height:1.6;color:#6F6057;margin:0 0 18px}
                button{height:44px;padding:0 22px;border:none;border-radius:999px;background:#A84831;color:#fff;font-size:15px;font-weight:600}
                </style>
                <script src="https://turing.captcha.qcloud.com/TCaptcha.js"></script></head>
                <body><div><h2>腾讯人机验证</h2><p id="tip">正在打开人机验证，请按页面提示操作…</p>
                <button id="retry" type="button">重新打开验证</button></div>
                <script>
                function launch(){
                  var tip=document.getElementById('tip');
                  if(!window.TencentCaptcha){tip.innerText='验证码脚本加载失败，请检查网络后点下面重试';return;}
                  try{
                    var cap=new TencentCaptcha('$safeAppId', function(res){
                      if(Number(res.ret)===0 && res.ticket && res.randstr){
                        window.location.href='kesong-captcha://ok?ticket='+encodeURIComponent(res.ticket)+'&randstr='+encodeURIComponent(res.randstr);
                      } else { tip.innerText='还没有完成验证，可以再点一次重新验证'; }
                    }, {type:'', showHeader:false});
                    cap.show();
                  }catch(e){ tip.innerText='验证组件打开失败：'+e; }
                }
                window.addEventListener('load', launch);
                document.getElementById('retry').addEventListener('click', launch);
                </script></body></html>
            """.trimIndent()
            webView.loadDataWithBaseURL(
                "https://turing.captcha.qcloud.com",
                html,
                "text/html",
                "utf-8",
                null,
            )
            dialog.show()
        }
    }

    // MARK: - 酷狗官方 H5 登录

    private fun parseKugouCookies(raw: String?): Pair<String, String>? {
        if (raw.isNullOrEmpty()) return null
        var token = ""
        var userid = ""
        for (part in raw.split(';')) {
            val pair = part.trim().split('=', limit = 2)
            if (pair.size != 2) continue
            when (pair[0]) {
                "token" -> token = pair[1]
                "userid" -> userid = pair[1]
            }
        }
        if (token.isEmpty()) return null
        return token to userid
    }

    private fun presentWebLogin(result: MethodChannel.Result) {
        val activity = KesongAppState.activity ?: run {
            result.error("no_window", "当前没有可用的窗口", null)
            return
        }
        activity.runOnUiThread {
            val loginUrl = "https://openapi-user.kugou.com/login/mindex.html"
            var finished = false
            var pollToken: Runnable? = null
            var checkCookies: (() -> Unit)? = null
            lateinit var dialog: Dialog
            lateinit var webView: WebView

            fun finish(outcome: () -> Unit) {
                if (finished) return
                finished = true
                pollToken?.let { mainHandler.removeCallbacks(it) }
                try {
                    dialog.dismiss()
                } catch (_: Exception) {
                }
                webView.destroy()
                outcome()
            }

            val shell = buildDialog(activity, "酷狗登录", "取消") {
                finish { result.error("cancelled", "已取消登录", null) }
            }
            dialog = shell.first
            webView = shell.second
            dialog.setOnCancelListener {
                finish { result.error("cancelled", "已取消登录", null) }
            }

            val cookieManager = CookieManager.getInstance()
            cookieManager.setAcceptCookie(true)
            cookieManager.setAcceptThirdPartyCookies(webView, true)

            webView.settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                javaScriptCanOpenWindowsAutomatically = true
                setSupportMultipleWindows(false)
                allowFileAccess = false
                mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            }
            webView.webChromeClient = WebChromeClient()
            webView.webViewClient = object : WebViewClient() {
                private fun interceptToken(target: Uri?): Boolean {
                    val token = target?.getQueryParameter("token") ?: return false
                    if (token.isEmpty()) return false
                    val userid = target.getQueryParameter("userid") ?: ""
                    finish {
                        result.success(mapOf("token" to token, "userid" to userid))
                    }
                    return true
                }

                override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                    return interceptToken(request?.url)
                }

                @Deprecated("Deprecated in Java")
                override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
                    return interceptToken(url?.let { Uri.parse(it) })
                }

                override fun onPageFinished(view: WebView?, url: String?) {
                    checkCookies?.invoke()
                }

                override fun onReceivedError(
                    view: WebView?,
                    request: WebResourceRequest?,
                    error: WebResourceError?,
                ) {
                    // 页面内错误交给网页自身处理；只有主文档失败才提示。
                    if (request?.isForMainFrame == true) {
                        checkCookies?.invoke()
                    }
                }
            }

            checkCookies = {
                if (!finished) {
                    val parsed = parseKugouCookies(cookieManager.getCookie(loginUrl))
                    if (parsed != null) {
                        finish {
                            result.success(mapOf("token" to parsed.first, "userid" to parsed.second))
                        }
                    }
                }
            }
            val poller = object : Runnable {
                override fun run() {
                    if (finished) return
                    checkCookies?.invoke()
                    if (!finished) mainHandler.postDelayed(this, 600)
                }
            }
            pollToken = poller
            mainHandler.postDelayed(poller, 600)

            dialog.show()
            cookieManager.removeAllCookies {
                cookieManager.flush()
                activity.runOnUiThread {
                    if (!finished) webView.loadUrl(loginUrl)
                }
            }
        }
    }
}