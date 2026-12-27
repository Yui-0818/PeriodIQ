/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.webkit.WebViewAssetLoader
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.ArrayDeque
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.ceil
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebMessagePortCompat
import org.json.JSONObject

class MainActivity : ComponentActivity(), MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "PIQ_ANDROID"
        private const val ORIGIN = "https://appassets.androidplatform.net"
        private const val PATH_WWW = "/www/"
        private const val BRIDGE_CHANNEL = "io.github.yui0818.periodiq/bridge"
        private const val JS_BRIDGE_NAME = "PIQBridge"
        private const val MAX_PENDING_RPC = 64
        private val ALLOWED_LOCALES = setOf("zh-CN", "en", "es")
        private val NO_STORE = mapOf("Cache-Control" to "no-store, no-cache, must-revalidate")
    }

    private data class BootUiPrefs(
        val themeId: String = "astral_night",
        val locale: String? = null,
    )

    private data class InsetsState(
        val top: Int,
        val right: Int,
        val bottom: Int,
        val left: Int,
        val imeVisible: Boolean,
    )

    private data class PendingRpc(
        val rawJson: String,
        val reqId: String?,
    )

    private var flutterEngine: FlutterEngine? = null
    private var bridgeChannel: MethodChannel? = null
    private var secureStoreHandler: SecureStoreHandler? = null
    private var storagePathsHandler: StoragePathsHandler? = null
    private var pbkdf2Handler: Pbkdf2Handler? = null
    private var appInfoHandler: AppInfoHandler? = null
    private var fileIoHandler: FileIoHandler? = null
    private var tiltSensorHandler: TiltSensorHandler? = null
    private var reminderHandler: ReminderHandler? = null
    private var ppgCameraHandler: PpgCameraHandler? = null

    private lateinit var rootView: FrameLayout
    private lateinit var webView: WebView
    private lateinit var assetLoader: WebViewAssetLoader
    private lateinit var backCallback: OnBackPressedCallback

    private val mainHandler = Handler(Looper.getMainLooper())
    private val pendingRpcQueue = ArrayDeque<PendingRpc>(MAX_PENDING_RPC)
    private val bridgeToken: String = ByteArray(16).also { SecureRandom().nextBytes(it) }
        .joinToString("") { "%02x".format(it) }
    private val bridgeTokenBytes: ByteArray = bridgeToken.toByteArray(Charsets.UTF_8)

    private var bridgeReady: Boolean = false
    private var pageLoaded: Boolean = false
    private var currentPageUrl: String = ""
    private var pendingNavTarget: String? = null
    private var lastInsets: InsetsState? = null
    private var lastImeVisible: Boolean? = null
    private var lastNightMode: Int = Configuration.UI_MODE_NIGHT_UNDEFINED
    private var currentThemeMode: String = "astral_night"
    private var currentIsDark: Boolean = true
    private var tiltHostPort: WebMessagePortCompat? = null
    private val tiltDispatchPending = AtomicBoolean(false)
    @Volatile
    private var pendingTiltX: Double = 0.0
    @Volatile
    private var pendingTiltY: Double = 0.0
    private val tiltPushRunnable = Runnable {
        tiltDispatchPending.set(false)
        emitTiltOnMain(pendingTiltX, pendingTiltY)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val bootPrefs = readBootUiPrefsSync()
        lastNightMode = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        val systemDark = lastNightMode == Configuration.UI_MODE_NIGHT_YES
        currentThemeMode = bootPrefs.themeId
        currentIsDark = resolveDarkTheme(bootPrefs.themeId, systemDark)

        configureEdgeToEdge()
        requestHighRefreshRate()

        rootView = FrameLayout(this)
        setContentView(rootView)

        webView = WebView(this)
        rootView.addView(
            webView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )
        applyHostThemeSurface(currentIsDark)

        startHeadlessEngine()
        setupInsets()
        ViewCompat.requestApplyInsets(webView)
        setupAssetLoader()
        configureWebView(bootPrefs, systemDark)
        registerBackDispatcher()

        pendingNavTarget = extractNavTarget(intent)
        webView.loadUrl("$ORIGIN${PATH_WWW}index.html")
    }

    private fun configureEdgeToEdge() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        @Suppress("DEPRECATION")
        window.clearFlags(
            WindowManager.LayoutParams.FLAG_TRANSLUCENT_STATUS or
                WindowManager.LayoutParams.FLAG_TRANSLUCENT_NAVIGATION,
        )
        window.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS)
        @Suppress("DEPRECATION")
        window.statusBarColor = Color.TRANSPARENT
        @Suppress("DEPRECATION")
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            @Suppress("DEPRECATION")
            window.navigationBarDividerColor = Color.TRANSPARENT
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                    } else {
                        WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                    }
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }
    }

    private fun requestHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        runCatching {
            val activeDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                @Suppress("DEPRECATION")
                display ?: windowManager.defaultDisplay
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            } ?: return@runCatching

            val currentMode = activeDisplay.mode ?: return@runCatching
            val supported = activeDisplay.supportedModes ?: return@runCatching
            val best = supported
                .filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }
                .maxByOrNull { it.refreshRate }
                ?: return@runCatching

            val attrs = window.attributes
            if (attrs.preferredDisplayModeId != best.modeId ||
                attrs.preferredRefreshRate != best.refreshRate
            ) {
                window.attributes = attrs.apply {
                    preferredDisplayModeId = best.modeId
                    preferredRefreshRate = best.refreshRate
                }
            }
        }
    }

    private fun applyHostThemeSurface(isDark: Boolean) {
        val bgColor = if (isDark) Color.BLACK else Color.WHITE
        window.setBackgroundDrawable(ColorDrawable(bgColor))
        window.decorView.setBackgroundColor(bgColor)
        @Suppress("DEPRECATION")
        window.statusBarColor = Color.TRANSPARENT
        @Suppress("DEPRECATION")
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }
        if (::rootView.isInitialized) {
            rootView.setBackgroundColor(bgColor)
        }
        if (::webView.isInitialized) {
            webView.setBackgroundColor(bgColor)
        }
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.isAppearanceLightStatusBars = !isDark
        controller.isAppearanceLightNavigationBars = !isDark
    }

    private fun startHeadlessEngine() {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)

        val engine = FlutterEngine(applicationContext)
        val messenger = engine.dartExecutor.binaryMessenger

        secureStoreHandler = SecureStoreHandler(applicationContext, messenger)
        storagePathsHandler = StoragePathsHandler(applicationContext, messenger)
        pbkdf2Handler = Pbkdf2Handler(messenger)
        appInfoHandler = AppInfoHandler(applicationContext, messenger)
        fileIoHandler = FileIoHandler(this, messenger)
        tiltSensorHandler = TiltSensorHandler(applicationContext, messenger).apply {
            onTiltSample = { x, y -> pushTilt(x, y) }
        }
        reminderHandler = ReminderHandler(this, messenger)
        ppgCameraHandler = PpgCameraHandler(this, messenger)

        val channel = MethodChannel(messenger, BRIDGE_CHANNEL)
        channel.setMethodCallHandler(this)
        bridgeChannel = channel
        flutterEngine = engine

        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(),
        )
    }

    private fun setupInsets() {
        ViewCompat.setOnApplyWindowInsetsListener(webView) { view, insets ->
            val bars = insets.getInsets(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout(),
            )
            val density = view.resources.displayMetrics.density
            val top = ceil(bars.top / density).toInt()
            val right = ceil(bars.right / density).toInt()
            val bottom = ceil(bars.bottom / density).toInt()
            val left = ceil(bars.left / density).toInt()
            val imeVisible = insets.isVisible(WindowInsetsCompat.Type.ime())
            val state = InsetsState(top, right, bottom, left, imeVisible)
            lastInsets = state
            if (pageLoaded) {
                pushInsetsAndIme(state)
            }
            insets
        }
    }

    private fun pushInsetsAndIme(state: InsetsState) {
        if (!::webView.isInitialized) return
        val imeChanged = lastImeVisible != state.imeVisible
        lastImeVisible = state.imeVisible
        val imeScript = if (imeChanged) {
            "window.__piqIme&&window.__piqIme(${state.imeVisible});"
        } else {
            ""
        }
        webView.evaluateJavascript(
            """
            (function(){
              var r=document.documentElement;
              if(r){
                r.classList.add('piq-android');
                r.style.setProperty('--piq-inset-top','${state.top}px');
                r.style.setProperty('--piq-inset-right','${state.right}px');
                r.style.setProperty('--piq-inset-bottom','${state.bottom}px');
                r.style.setProperty('--piq-inset-left','${state.left}px');
              }
              $imeScript
            })();
            """.trimIndent(),
            null,
        )
    }

    private fun setupAssetLoader() {
        val assetHandler = WebViewAssetLoader.PathHandler { path ->
            val cleanPath = path.trimStart('/')
            if (isUnsafeAssetPath(cleanPath)) {
                Log.w(TAG, "blocked_traversal=$cleanPath")
                return@PathHandler textResponse(404, "Not Found", "Not Found")
            }
            val relPath = if (cleanPath.isEmpty()) "index.html" else cleanPath
            val assetPath = "flutter_assets/web_frontend/$relPath"
            try {
                val stream = assets.open(assetPath)
                val mime = mimeOf(assetPath)
                val encoding = if (mime.startsWith("text/") || mime == "application/json" || mime == "image/svg+xml") {
                    "utf-8"
                } else {
                    "binary"
                }
                WebResourceResponse(mime, encoding, 200, "OK", NO_STORE, stream)
            } catch (_: FileNotFoundException) {
                Log.w(TAG, "asset_404=$assetPath")
                textResponse(404, "Not Found", "")
            } catch (ex: IOException) {
                Log.e(TAG, "asset_500=$assetPath err=${ex.message}")
                textResponse(500, "Internal Error", "")
            }
        }

        assetLoader = WebViewAssetLoader.Builder()
            .addPathHandler(PATH_WWW, assetHandler)
            .build()
    }

    private fun configureWebView(bootPrefs: BootUiPrefs, systemDark: Boolean) {
        val isDebuggable = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (isDebuggable) {
            WebView.setWebContentsDebuggingEnabled(true)
        }

        with(webView.settings) {
            javaScriptEnabled = true
            domStorageEnabled = false
            allowFileAccess = false
            allowContentAccess = false
            @Suppress("DEPRECATION")
            allowFileAccessFromFileURLs = false
            @Suppress("DEPRECATION")
            allowUniversalAccessFromFileURLs = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                setAlgorithmicDarkeningAllowed(false)
            }
        }

        val bootPrefsJson = JSONObject().apply {
            put("themeId", bootPrefs.themeId)
            put("locale", bootPrefs.locale ?: JSONObject.NULL)
            put("systemDark", systemDark)
        }.toString()

        val bootScript = """
        (function(){
          window.__piqBootPrefs = $bootPrefsJson;
          window.__piqBridgeToken = ${JSONObject.quote(bridgeToken)};
          if(document.documentElement){document.documentElement.classList.add('piq-android');}else{window.addEventListener('DOMContentLoaded',function(){if(document.documentElement)document.documentElement.classList.add('piq-android');},{once:true});}
        })();
        """.trimIndent()

        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            WebViewCompat.addDocumentStartJavaScript(webView, bootScript, setOf(ORIGIN))
        } else {
            Log.w(TAG, "document_start_script_unsupported")
        }

        webView.addJavascriptInterface(PiqJsBridge(), JS_BRIDGE_NAME)

        webView.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(
                view: WebView,
                request: WebResourceRequest,
            ): WebResourceResponse {
                val url = request.url
                if (isTrustedUri(url)) {
                    val intercepted = assetLoader.shouldInterceptRequest(url)
                    if (intercepted != null) {
                        return intercepted
                    }
                }
                Log.w(TAG, "blocked_request=${url.scheme}://${url.host}${url.path}")
                return textResponse(404, "Blocked Offline", "")
            }

            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val uri = request.url
                val allowed = isTrustedUri(uri)
                if (allowed) {
                    currentPageUrl = uri.toString()
                }
                return !allowed
            }

            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                closeTiltPort()
                currentPageUrl = url
                pageLoaded = false
                lastImeVisible = null
                super.onPageStarted(view, url, favicon)
            }

            override fun onPageFinished(view: WebView, url: String) {
                currentPageUrl = url
                pageLoaded = true
                setupTiltMessagePort()
                lastInsets?.let { pushInsetsAndIme(it) }
                pendingNavTarget?.let { target ->
                    pendingNavTarget = null
                    dispatchNavTarget(target)
                }
                super.onPageFinished(view, url)
            }
        }
    }

    private fun registerBackDispatcher() {
        backCallback = object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (!::webView.isInitialized) {
                    isEnabled = false
                    onBackPressedDispatcher.onBackPressed()
                    return
                }
                webView.evaluateJavascript("Boolean(window.__piqHandleBack&&window.__piqHandleBack())") { res ->
                    if (res != "true") {
                        isEnabled = false
                        onBackPressedDispatcher.onBackPressed()
                        if (!isFinishing && !isDestroyed) {
                            isEnabled = true
                        }
                    }
                }
            }
        }
        onBackPressedDispatcher.addCallback(this, backCallback)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "bridgeReady" -> {
                val queued = pendingRpcQueue.size
                bridgeReady = true
                Log.i(TAG, "bridge_ready queued=$queued")
                flushPendingRpcQueue()
                result.success(null)
            }
            "onEvent" -> {
                val eventJson = call.arguments as? String
                if (eventJson != null) {
                    deliverNativeEvent(eventJson)
                }
                result.success(null)
            }
            "setTiltEnabled" -> {
                val enabled = (call.arguments as? Boolean) ?: false
                tiltSensorHandler?.setDirectEnabled(enabled)
                if (!enabled) {
                    pushTilt(0.0, 0.0)
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun deliverNativeEvent(eventJson: String) {
        val deliver = {
            if (::webView.isInitialized) {
                deliverJsBridgeCallback("__onNativeEvent", eventJson, "event")
            }
            val parsed = runCatching { JSONObject(eventJson) }.getOrNull()
            val eventName = parsed?.optString("event", "")
            val reason = parsed?.optJSONObject("payload")?.optString("reason", "")
            if (eventName == "vault:locked" && reason == "wipe") {
                wipeNativeWebViewData()
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            deliver()
        } else {
            mainHandler.post(deliver)
        }
    }

    private fun wipeNativeWebViewData() {
        WebStorage.getInstance().deleteAllData()
        CookieManager.getInstance().removeAllCookies(null)
        CookieManager.getInstance().flush()
        if (::webView.isInitialized) {
            webView.clearCache(true)
            webView.clearFormData()
            webView.clearHistory()
        }
    }

    private fun flushPendingRpcQueue() {
        while (pendingRpcQueue.isNotEmpty()) {
            val item = pendingRpcQueue.removeFirst()
            invokeDispatchJson(item.rawJson, item.reqId)
        }
    }

    private fun handleValidatedRpcOnMain(rawJson: String, reqId: String, parsed: JSONObject) {
        val activeUrl = if (::webView.isInitialized) webView.url ?: currentPageUrl else currentPageUrl
        if (!isTrustedOrigin(activeUrl)) {
            Log.w(TAG, "untrusted_origin=$activeUrl")
            if (reqId.isNotEmpty()) {
                deliverErrorResponse(reqId, "UNAUTHORIZED", "Untrusted origin.")
            }
            return
        }

        syncHostStateFromRpc(parsed)

        if (!bridgeReady) {
            if (pendingRpcQueue.size >= MAX_PENDING_RPC) {
                Log.w(TAG, "rpc_queue_full")
                if (reqId.isNotEmpty()) {
                    deliverErrorResponse(reqId, "BRIDGE_UNAVAILABLE", "Bridge startup queue full.")
                }
                return
            }
            pendingRpcQueue.addLast(PendingRpc(rawJson, reqId.takeIf { it.isNotEmpty() }))
            return
        }

        invokeDispatchJson(rawJson, reqId.takeIf { it.isNotEmpty() })
    }

    private fun syncHostStateFromRpc(parsed: JSONObject) {
        val method = parsed.optString("method", "").trim()
        val params = parsed.optJSONObject("params") ?: return
        when (method) {
            "prefs.setUi" -> {
                val rawTheme = params.optString("themeId", "")
                    .ifEmpty { params.optString("themeMode", "") }
                if (rawTheme.isNotEmpty()) {
                    currentThemeMode = normalizeThemeId(rawTheme) ?: currentThemeMode
                    val systemDark = (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
                        Configuration.UI_MODE_NIGHT_YES
                    currentIsDark = resolveDarkTheme(currentThemeMode, systemDark)
                    applyHostThemeSurface(currentIsDark)
                }
            }
            "window.setDarkAppearance" -> {
                if (params.has("isDark")) {
                    val isDark = params.optBoolean("isDark", currentIsDark)
                    currentIsDark = isDark
                    applyHostThemeSurface(isDark)
                }
            }
        }
    }

    private fun invokeDispatchJson(rawJson: String, reqId: String?) {
        val channel = bridgeChannel
        if (channel == null) {
            if (!reqId.isNullOrEmpty()) {
                deliverErrorResponse(reqId, "BRIDGE_UNAVAILABLE", "Native bridge unavailable.")
            }
            return
        }
        channel.invokeMethod(
            "dispatchJson",
            rawJson,
            object : MethodChannel.Result {
                override fun success(res: Any?) {
                    if (res is String && ::webView.isInitialized) {
                        deliverJsBridgeCallback("__onNativeResponse", res, "response")
                    }
                }

                override fun error(code: String, message: String?, details: Any?) {
                    if (!reqId.isNullOrEmpty()) {
                        deliverErrorResponse(reqId, code, message ?: code)
                    }
                }

                override fun notImplemented() {
                    if (!reqId.isNullOrEmpty()) {
                        deliverErrorResponse(reqId, "METHOD_NOT_FOUND", "Bridge method not implemented.")
                    }
                }
            },
        )
    }

    private fun deliverErrorResponse(reqId: String, code: String, message: String) {
        if (!::webView.isInitialized) return
        val errJson = JSONObject()
            .put("id", reqId)
            .put("ok", false)
            .put("error", JSONObject().put("code", code).put("message", message))
            .toString()
        deliverJsBridgeCallback("__onNativeResponse", errJson, "error")
    }

    private fun deliverJsBridgeCallback(methodName: String, rawJson: String, kind: String) {
        if (!::webView.isInitialized) return
        val quoted = JSONObject.quote(rawJson)
        val script =
            "(function(){var p=window.PIQCore||globalThis.PIQCore;" +
                "if(p&&typeof p.$methodName==='function'){p.$methodName($quoted);return 1;}" +
                "return 0;})()"
        webView.evaluateJavascript(script) { res ->
            if (res != "1" && res != "\"1\"") {
                Log.w(TAG, "js_callback_dropped kind=$kind res=$res")
            }
        }
    }

    private fun setupTiltMessagePort() {
        closeTiltPort()
        if (!::webView.isInitialized || !isTrustedOrigin(currentPageUrl)) return
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.CREATE_WEB_MESSAGE_CHANNEL) ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.POST_WEB_MESSAGE)
        ) {
            return
        }
        runCatching {
            val ports = WebViewCompat.createWebMessageChannel(webView)
            if (ports.size >= 2) {
                tiltHostPort = ports[0]
                WebViewCompat.postWebMessage(
                    webView,
                    WebMessageCompat("piq:tilt-port", arrayOf(ports[1])),
                    Uri.parse(ORIGIN),
                )
            }
        }
    }

    private fun closeTiltPort() {
        val port = tiltHostPort
        tiltHostPort = null
        if (port != null) {
            runCatching { port.close() }
        }
    }

    private fun pushTilt(x: Double, y: Double) {
        if (!::webView.isInitialized || !pageLoaded) return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            tiltDispatchPending.set(false)
            emitTiltOnMain(x, y)
        } else {
            pendingTiltX = x
            pendingTiltY = y
            if (tiltDispatchPending.compareAndSet(false, true)) {
                mainHandler.post(tiltPushRunnable)
            }
        }
    }

    private fun emitTiltOnMain(x: Double, y: Double) {
        if (!::webView.isInitialized || !pageLoaded) return
        val port = tiltHostPort
        if (port != null) {
            val msg = String.format(Locale.US, "%.3f,%.3f", x, y)
            runCatching { port.postMessage(WebMessageCompat(msg)) }
            return
        }
        val rx = String.format(Locale.US, "%.3f", x)
        val ry = String.format(Locale.US, "%.3f", y)
        webView.evaluateJavascript("window.__piqTilt&&window.__piqTilt($rx,$ry);", null)
    }

    private fun dispatchNavTarget(target: String) {
        if (!::webView.isInitialized) return
        val safeTarget = JSONObject.quote(target)
        webView.evaluateJavascript("window.__piqNavigate&&window.__piqNavigate($safeTarget);", null)
    }

    private fun extractNavTarget(intent: Intent?): String? {
        return intent?.getStringExtra(ReminderScheduler.EXTRA_NAV_TARGET)
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
    }

    private fun readBootUiPrefsSync(): BootUiPrefs {
        return try {
            val prefsFile = File(File(applicationContext.filesDir, "data"), "ui_prefs.json")
            if (!prefsFile.isFile) {
                return BootUiPrefs()
            }
            val raw = prefsFile.readText(Charsets.UTF_8)
            if (raw.isBlank()) {
                return BootUiPrefs()
            }
            val json = JSONObject(raw)
            if (json.optInt("schemaVersion", -1) != 1) {
                return BootUiPrefs()
            }
            val themeRaw = when {
                json.has("themeId") && !json.isNull("themeId") -> json.optString("themeId", "")
                json.has("themeMode") && !json.isNull("themeMode") -> json.optString("themeMode", "")
                else -> ""
            }
            val themeId = normalizeThemeId(themeRaw) ?: return BootUiPrefs()
            val locale = if (json.has("locale") && !json.isNull("locale")) {
                val loc = json.optString("locale", "")
                if (loc in ALLOWED_LOCALES) loc else return BootUiPrefs()
            } else {
                null
            }
            BootUiPrefs(themeId = themeId, locale = locale)
        } catch (_: Throwable) {
            BootUiPrefs()
        }
    }

    private fun normalizeThemeId(raw: String): String? = when (raw) {
        "astral_night", "dark" -> "astral_night"
        "astral_day", "light" -> "astral_day"
        "system" -> "system"
        else -> null
    }

    private fun resolveDarkTheme(themeId: String, systemDark: Boolean): Boolean = when (themeId) {
        "astral_day" -> false
        "system" -> systemDark
        else -> true
    }

    private fun isUnsafeAssetPath(cleanPath: String): Boolean {
        if (cleanPath.contains('\\') || cleanPath.contains("..")) return true
        if (cleanPath.isEmpty()) return false
        return cleanPath.split('/').any { it == ".." || it == "." }
    }

    private fun isTrustedOrigin(url: String): Boolean {
        if (url.isEmpty()) return false
        val uri = runCatching { Uri.parse(url) }.getOrNull() ?: return false
        return isTrustedUri(uri)
    }

    private fun isTrustedUri(uri: Uri): Boolean {
        return uri.scheme == "https" && uri.host == "appassets.androidplatform.net" && uri.port == -1
    }

    private fun textResponse(status: Int, reason: String, body: String): WebResourceResponse {
        return WebResourceResponse(
            "text/plain",
            "utf-8",
            status,
            reason,
            NO_STORE,
            ByteArrayInputStream(body.toByteArray(Charsets.UTF_8)),
        )
    }

    private fun mimeOf(assetPath: String): String = when (assetPath.substringAfterLast('.', "").lowercase()) {
        "html", "htm" -> "text/html"
        "js", "mjs" -> "text/javascript"
        "css" -> "text/css"
        "json" -> "application/json"
        "svg" -> "image/svg+xml"
        "png" -> "image/png"
        "webp" -> "image/webp"
        "woff" -> "font/woff"
        "woff2" -> "font/woff2"
        "ttf" -> "font/ttf"
        else -> "application/octet-stream"
    }

    inner class PiqJsBridge {
        @JavascriptInterface
        fun postMessage(rawJson: String) {
            val parsed = runCatching { JSONObject(rawJson) }.getOrNull()
            if (parsed == null) {
                Log.w(TAG, "malformed_bridge_json")
                return
            }
            val reqId = parsed.optString("id", "")
            val token = parsed.optString("bridgeToken", "")
            if (token.isEmpty() || !MessageDigest.isEqual(token.toByteArray(Charsets.UTF_8), bridgeTokenBytes)) {
                Log.w(TAG, "rejected_bridge_token")
                if (reqId.isNotEmpty()) {
                    mainHandler.post {
                        val activeUrl = if (::webView.isInitialized) webView.url ?: currentPageUrl else currentPageUrl
                        if (isTrustedOrigin(activeUrl)) {
                            deliverErrorResponse(reqId, "UNAUTHORIZED", "Invalid bridge token.")
                        } else {
                            Log.w(TAG, "untrusted_origin=$activeUrl")
                        }
                    }
                }
                return
            }
            mainHandler.post {
                handleValidatedRpcOnMain(rawJson, reqId, parsed)
            }
        }
    }

    override fun onStart() {
        super.onStart()
        requestHighRefreshRate()
        if (::webView.isInitialized) {
            webView.onResume()
        }
        tiltSensorHandler?.onHostStart()
        if (bridgeReady) {
            bridgeChannel?.invokeMethod("hostLifecycle", "resumed")
        }
    }

    override fun onResume() {
        super.onResume()
        requestHighRefreshRate()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            requestHighRefreshRate()
            applyHostThemeSurface(currentIsDark)
        }
    }

    override fun onPause() {
        ppgCameraHandler?.onHostPause()
        super.onPause()
    }

    override fun onStop() {
        ppgCameraHandler?.onHostPause()
        if (bridgeReady) {
            bridgeChannel?.invokeMethod("hostLifecycle", "paused")
        }
        tiltSensorHandler?.onHostStop()
        pushTilt(0.0, 0.0)
        if (::webView.isInitialized) {
            webView.onPause()
        }
        super.onStop()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val target = extractNavTarget(intent) ?: return
        if (pageLoaded && ::webView.isInitialized) {
            dispatchNavTarget(target)
        } else {
            pendingNavTarget = target
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        val nightMode = newConfig.uiMode and Configuration.UI_MODE_NIGHT_MASK
        if (nightMode != lastNightMode) {
            lastNightMode = nightMode
            val dark = nightMode == Configuration.UI_MODE_NIGHT_YES
            if (currentThemeMode == "system") {
                currentIsDark = dark
                applyHostThemeSurface(dark)
            }
            if (::webView.isInitialized && pageLoaded) {
                webView.evaluateJavascript(
                    "document.dispatchEvent(new CustomEvent('piq-system-theme',{detail:{dark:$dark}}));",
                    null,
                )
            }
        }
    }

    @Deprecated("Required for pre-AndroidX SAF activity result forwarding")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (fileIoHandler?.onActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (reminderHandler?.onRequestPermissionsResult(requestCode, permissions, grantResults) == true) {
            return
        }
        if (ppgCameraHandler?.onRequestPermissionsResult(requestCode, permissions, grantResults) == true) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        mainHandler.removeCallbacksAndMessages(null)
        tiltDispatchPending.set(false)
        closeTiltPort()
        pendingRpcQueue.clear()
        bridgeReady = false
        pageLoaded = false
        if (::webView.isInitialized) {
            webView.stopLoading()
            webView.removeJavascriptInterface(JS_BRIDGE_NAME)
            webView.destroy()
        }
        bridgeChannel?.setMethodCallHandler(null)
        bridgeChannel = null
        secureStoreHandler?.shutdown()
        secureStoreHandler = null
        storagePathsHandler?.shutdown()
        storagePathsHandler = null
        pbkdf2Handler?.shutdown()
        pbkdf2Handler = null
        appInfoHandler?.shutdown()
        appInfoHandler = null
        fileIoHandler?.shutdown()
        fileIoHandler = null
        tiltSensorHandler?.shutdown()
        tiltSensorHandler = null
        reminderHandler?.shutdown()
        reminderHandler = null
        ppgCameraHandler?.shutdown()
        ppgCameraHandler = null
        flutterEngine?.destroy()
        flutterEngine = null
        super.onDestroy()
    }
}
