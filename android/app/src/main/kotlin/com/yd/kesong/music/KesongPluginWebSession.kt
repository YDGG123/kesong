package com.yd.kesong.music

import android.app.Activity
import android.app.Dialog
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.URI

/**
 * 插件隔离网页登录 / 安全验证弹层（com.yd.kesong.music/web_session）。
 * 独立 WebView 放在 Dialog 里，宿主不代填账号；普通登录按 cookie / urlPrefix / 按钮（OR）结束，
 * mode=captcha 时改为紧凑圆角弹窗，通过只读检测跳转或成功文案自动关闭，不提供手动「已完成」按钮。
 * 取消 -> cancelled，超时 -> timeout。Android CookieManager 是进程共享的，因此开始前和结束后都清理。
 */
class KesongPluginWebSession(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "com.yd.kesong.music/web_session")
    private val mainHandler = Handler(Looper.getMainLooper())

    private var dialog: Dialog? = null
    private var webView: WebView? = null
    private var pendingResult: MethodChannel.Result? = null
    private var finished = true

    private var initialUrl: String? = null
    private var finishCookie: String? = null
    private var finishUrlPrefix: String? = null
    private var timeoutRunnable: Runnable? = null
    private var pollRunnable: Runnable? = null

    private var captchaMode = false
    private var initialPageLoaded = false
    private var initialPageUrl: String? = null
    private var captchaBaselineProbed = false
    private var captchaBaselineHit = false
    private var captchaProbeInFlight = false

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> open(call, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun dp(value: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value.toFloat(),
        activity.resources.displayMetrics,
    ).toInt()

    private fun open(call: MethodCall, result: MethodChannel.Result) {
        if (!finished) {
            result.error("unavailable", "已有登录网页正在进行", null)
            return
        }
        if (activity.isFinishing || activity.isDestroyed) {
            result.error("unavailable", "当前页面已关闭", null)
            return
        }
        val args = call.arguments as? Map<*, *>
        if (args == null) {
            result.error("invalid-argument", "登录网页参数不合法", null)
            return
        }
        val url = (args["url"] as? String)?.trim().orEmpty()
        val uri = try {
            URI(url)
        } catch (_: Throwable) {
            null
        }
        if (uri == null || !uri.scheme.equals("https", ignoreCase = true) || uri.host.isNullOrEmpty()) {
            result.error("invalid-argument", "登录网页地址仅支持 HTTPS", null)
            return
        }
        val captchaMode = ((args["mode"] as? String) ?: "").lowercase() == "captcha"
        val titleText = (args["title"] as? String)?.trim()?.takeIf { it.isNotEmpty() } ?: "登录"
        val userAgent = (args["userAgent"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
        val finish = args["finish"] as? Map<*, *> ?: emptyMap<String, Any?>()
        val cookie = (finish["cookie"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
        val prefix = (finish["urlPrefix"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
        val button = if (captchaMode) null else (finish["button"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
        if (prefix != null && !prefix.startsWith("https://")) {
            result.error("invalid-argument", "finish.urlPrefix 必须以 https:// 开头", null)
            return
        }
        val timeoutMs = ((args["timeoutMs"] as? Number)?.toLong() ?: 600000L).coerceIn(1000L, 900000L)

        try {
            showDialog(
                url = url,
                titleText = titleText,
                userAgent = userAgent,
                cookie = cookie,
                prefix = prefix,
                button = button,
                captchaMode = captchaMode,
                timeoutMs = timeoutMs,
                result = result,
            )
        } catch (t: Throwable) {
            cleanup()
            result.error("unavailable", "无法打开登录网页", null)
        }
    }

    private fun showDialog(
        url: String,
        titleText: String,
        userAgent: String?,
        cookie: String?,
        prefix: String?,
        button: String?,
        captchaMode: Boolean,
        timeoutMs: Long,
        result: MethodChannel.Result,
    ) {
        val ctx = activity
        val dialog = Dialog(ctx)
        val cancelMessage = if (captchaMode) "已取消安全验证" else "已取消网页登录"
        val root = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            if (captchaMode) {
                val bg = GradientDrawable().apply {
                    shape = GradientDrawable.RECTANGLE
                    cornerRadius = dp(22).toFloat()
                    setColor(Color.WHITE)
                }
                background = bg
                clipToOutline = true
            } else {
                setBackgroundColor(Color.WHITE)
            }
        }
        val bar = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(14), dp(6), dp(6), dp(6))
        }
        val title = TextView(ctx).apply {
            text = titleText
            textSize = 16f
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        bar.addView(title)
        if (button != null) {
            val finishButton = Button(ctx).apply {
                text = button
                isAllCaps = false
                setOnClickListener { finishSuccess() }
            }
            bar.addView(finishButton)
        }
        val cancelButton = Button(ctx).apply {
            text = if (captchaMode) "关闭" else "取消"
            isAllCaps = false
            setOnClickListener { finishError("cancelled", cancelMessage) }
        }
        bar.addView(cancelButton)
        root.addView(bar)

        val web = WebView(ctx).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f,
            )
            setBackgroundColor(Color.WHITE)
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.javaScriptCanOpenWindowsAutomatically = false
            settings.setSupportMultipleWindows(false)
            settings.mediaPlaybackRequiresUserGesture = true
            settings.cacheMode = android.webkit.WebSettings.LOAD_DEFAULT
            if (userAgent != null) settings.userAgentString = userAgent
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                    val target = request.url ?: return true
                    val next = target.toString()
                    val scheme = target.scheme?.lowercase().orEmpty()
                    if (scheme != "https" && next != "about:blank") {
                        if (captchaMode) {
                            val callbacks = setOf("kesong-captcha", "qqmusic", "tencentmusic", "mqq", "mqqapi")
                            if (callbacks.contains(scheme)) finishSuccess()
                        }
                        return true
                    }
                    if (captchaMode && request.isForMainFrame && initialPageLoaded) {
                        val base = initialPageUrl.orEmpty()
                        if (normalizedUrl(next) != normalizedUrl(base)) {
                            if (isTrustedTencentHost(target.host)) {
                                finishSuccess()
                            }
                            return true
                        }
                    }
                    return false
                }

                override fun onReceivedHttpError(
                    view: WebView,
                    request: WebResourceRequest,
                    errorResponse: android.webkit.WebResourceResponse,
                ) {
                    if (captchaMode && request.isForMainFrame && !initialPageLoaded) {
                        val status = errorResponse.statusCode
                        if (status >= 400) {
                            finishError(
                                "unavailable",
                                "安全验证页面打不开（HTTP $status），请稍后重试或改用扫码登录",
                            )
                        }
                    }
                }

                override fun onPageFinished(view: WebView, loadedUrl: String) {
                    if (captchaMode) {
                        if (!initialPageLoaded) {
                            initialPageLoaded = true
                            initialPageUrl = loadedUrl
                            injectCaptchaHook(view)
                            probeCaptchaSuccess(view)
                        } else if (normalizedUrl(loadedUrl) != normalizedUrl(initialPageUrl.orEmpty())) {
                            if (isTrustedTencentHost(Uri.parse(loadedUrl).host)) finishSuccess()
                        }
                        return
                    }
                    evaluateFinish(loadedUrl)
                }
            }
        }
        root.addView(web)

        dialog.setContentView(root)
        dialog.setCancelable(true)
        dialog.setCanceledOnTouchOutside(true)
        dialog.setOnCancelListener { finishError("cancelled", cancelMessage) }
        dialog.setOnDismissListener {
            if (!finished) finishError("cancelled", cancelMessage)
        }
        dialog.show()
        dialog.window?.let { window ->
            val metrics = ctx.resources.displayMetrics
            if (captchaMode) {
                window.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
                window.setLayout(
                    (metrics.widthPixels * 0.92).toInt(),
                    minOf((metrics.heightPixels * 0.64).toInt(), dp(540)),
                )
            } else {
                window.setLayout(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    (metrics.heightPixels * 0.88).toInt(),
                )
            }
            window.setGravity(Gravity.CENTER)
            window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
        }

        this.dialog = dialog
        this.webView = web
        this.initialUrl = url
        this.finishCookie = cookie
        this.finishUrlPrefix = prefix
        this.pendingResult = result
        this.finished = false
        this.captchaMode = captchaMode
        this.initialPageLoaded = false
        this.initialPageUrl = null
        this.captchaBaselineProbed = false
        this.captchaBaselineHit = false
        this.captchaProbeInFlight = false

        try {
            val cookies = CookieManager.getInstance()
            cookies.removeAllCookies(null)
            cookies.flush()
        } catch (_: Throwable) {
            // Cookie 清理失败不阻塞打开（仅影响隔离强度）。
        }

        val timeout = Runnable {
            finishError("timeout", if (captchaMode) "安全验证超时" else "网页登录超时")
        }
        timeoutRunnable = timeout
        mainHandler.postDelayed(timeout, timeoutMs)

        val poll = object : Runnable {
            override fun run() {
                if (finished) return
                evaluateFinish(web.url ?: initialUrl)
                if (!finished) mainHandler.postDelayed(this, 600L)
            }
        }
        pollRunnable = poll
        mainHandler.postDelayed(poll, 600L)

        web.loadUrl(url)
    }

    private fun normalizedUrl(raw: String): String =
        raw.substringBefore("#")

    private fun isTrustedTencentHost(host: String?): Boolean {
        val h = host?.lowercase().orEmpty()
        if (h.isEmpty()) return false
        return listOf("qq.com", "tencent.com", "qcloud.com", "gtimg.com").any { domain ->
            h == domain || h.endsWith(".$domain")
        }
    }

    private fun injectCaptchaHook(view: WebView) {
        try {
            view.evaluateJavascript(CAPTCHA_HOOK_JS, null)
        } catch (_: Throwable) {}
    }

    private fun probeCaptchaSuccess(view: WebView) {
        if (!captchaMode || !initialPageLoaded || finished || captchaProbeInFlight) return
        captchaProbeInFlight = true
        try {
            view.evaluateJavascript(CAPTCHA_PROBE_JS) { raw ->
                captchaProbeInFlight = false
                if (finished || !captchaMode) return@evaluateJavascript
                val value = raw?.trim()?.trim('"').orEmpty()
                val hit = value == "success"
                if (!captchaBaselineProbed) {
                    captchaBaselineProbed = true
                    captchaBaselineHit = hit
                    return@evaluateJavascript
                }
                if (hit && !captchaBaselineHit) {
                    finishSuccess()
                }
            }
        } catch (_: Throwable) {
            captchaProbeInFlight = false
        }
    }

    private fun evaluateFinish(url: String?) {
        if (finished) return
        val current = url ?: return
        if (captchaMode) {
            if (!initialPageLoaded) return
            val base = initialPageUrl.orEmpty()
            if (normalizedUrl(current) != normalizedUrl(base) &&
                isTrustedTencentHost(Uri.parse(current).host)
            ) {
                finishSuccess()
                return
            }
            webView?.let { probeCaptchaSuccess(it) }
            return
        }
        val prefix = finishUrlPrefix
        if (prefix != null && current.startsWith(prefix)) {
            finishSuccess()
            return
        }
        val cookieName = finishCookie ?: return
        val raw = try {
            CookieManager.getInstance().getCookie(current)
        } catch (_: Throwable) {
            null
        }
        if (raw.isNullOrEmpty()) return
        val matched = raw.split(';').any { part ->
            val trimmed = part.trim()
            trimmed.startsWith("$cookieName=")
        }
        if (matched) finishSuccess()
    }

    private fun collectCookies(url: String?): Map<String, String> {
        if (url.isNullOrEmpty()) return emptyMap()
        val raw = try {
            CookieManager.getInstance().getCookie(url)
        } catch (_: Throwable) {
            null
        }
        if (raw.isNullOrEmpty()) return emptyMap()
        val out = LinkedHashMap<String, String>()
        for (part in raw.split(';')) {
            val index = part.indexOf('=')
            if (index <= 0) continue
            val name = part.substring(0, index).trim()
            val value = part.substring(index + 1).trim()
            if (name.isNotEmpty()) out[name] = value
        }
        return out
    }

    private fun finishSuccess() {
        if (finished) return
        val currentUrl = webView?.url ?: initialUrl ?: ""
        val cookies = collectCookies(currentUrl)
        val result = pendingResult
        pendingResult = null
        finished = true
        cleanup()
        result?.success(
            mapOf(
                "url" to currentUrl,
                "cookies" to cookies,
            ),
        )
    }

    private fun finishError(code: String, message: String) {
        if (finished) {
            cleanup()
            return
        }
        finished = true
        val result = pendingResult
        pendingResult = null
        cleanup()
        result?.error(code, message, null)
    }

    private fun cleanup() {
        timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        timeoutRunnable = null
        pollRunnable?.let { mainHandler.removeCallbacks(it) }
        pollRunnable = null

        val dialogRef = dialog
        dialog = null
        dialogRef?.setOnCancelListener(null)
        dialogRef?.setOnDismissListener(null)
        try {
            dialogRef?.dismiss()
        } catch (_: Throwable) {}

        val web = webView
        webView = null
        if (web != null) {
            try {
                web.stopLoading()
                web.webViewClient = WebViewClient()
                (web.parent as? ViewGroup)?.removeView(web)
                web.removeAllViews()
                web.destroy()
            } catch (_: Throwable) {}
        }
        try {
            val cookies = CookieManager.getInstance()
            cookies.removeAllCookies(null)
            cookies.flush()
        } catch (_: Throwable) {}
        captchaMode = false
        initialPageLoaded = false
        initialPageUrl = null
        captchaBaselineProbed = false
        captchaBaselineHit = false
        captchaProbeInFlight = false
    }

    /// Activity 销毁时调用：若还有等待结果的登录弹层，按 cancelled 结束避免 Dart 永久挂起。
    fun dispose() {
        if (!finished) {
            finishError("cancelled", if (captchaMode) "已取消安全验证" else "已取消网页登录")
        } else {
            cleanup()
        }
        channel.setMethodCallHandler(null)
    }

    private companion object {
        const val CAPTCHA_HOOK_JS =
            "try{if(!window.__ksCaptchaHooked){window.__ksCaptchaHooked=true;" +
                "window.close=function(){try{window.location.href='kesong-captcha://done';}catch(e){}};}}catch(e){}"

        const val CAPTCHA_PROBE_JS = """
(function(){
  try {
    if (!document.body) return 'pending';
    var exact = /^(验证成功|验证通过|验证已完成|已完成验证|安全验证成功|通过验证|验证完成)[!！。.，,：:\s]*$/;
    var follow = /^(验证成功|验证通过|验证已完成|已完成验证|安全验证成功|通过验证|验证完成)[!！。.，,：:\s]+(请|即将|正在|您|返回|关闭|继续)/;
    var isSuccess = function(s) { return exact.test(s) || follow.test(s); };
    if (isSuccess((document.title || '').trim())) return 'success';
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null);
    var node;
    while ((node = walker.nextNode())) {
      var text = (node.nodeValue || '').trim();
      if (!text || text.length > 24 || !isSuccess(text)) continue;
      var el = node.parentElement;
      if (!el || el.offsetParent === null) continue;
      var rect = el.getBoundingClientRect();
      if (rect.width > 0 && rect.height > 0) return 'success';
    }
    return 'pending';
  } catch (e) { return 'pending'; }
})();
"""
    }
}
