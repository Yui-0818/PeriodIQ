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
import android.view.View
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebMessagePortCompat
import androidx.webkit.WebViewAssetLoader
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.IOException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.ArrayDeque
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.ceil

class MainActivity : ComponentActivity(), MethodChannel.MethodCallHandler {

    companion object {
        private const val TAG = "PIQ_ANDROID"
        private const val TILT_TAG = "PIQ_TILT"
        private const val TILT_ACK_TIMEOUT_MS = 800L
        private const val TILT_EVAL_MIN_INTERVAL_MS = 16L
        private const val MAX_TILT_PORT_ATTEMPTS = 2
        private const val ORIGIN = "https://appassets.androidplatform.net"
        private const val HOST = "appassets.androidplatform.net"
        private const val PATH_WWW = "/www/"
        private const val PATH_FAVICON = "/favicon.ico"
        private const val BRIDGE_CHANNEL = "io.github.yui0818.periodiq/bridge"
        private const val WINDOW_CHANNEL = "io.github.yui0818.periodiq/window"
        private const val JS_BRIDGE_NAME = "PIQBridge"
        private const val MAX_PENDING_RPC = 64
        private const val MAX_RAW_RPC_UTF8_BYTES = 32 * 1024 * 1024
        private const val MAX_UI_PREFS_BYTES = 64 * 1024
        private val ALLOWED_LOCALES = setOf("zh-CN", "en", "es")
        private val VALID_THEME_SLUG = Regex("^[a-z0-9_-]{1,32}$")
        private val RESERVED_THEME_SLUGS = setOf("__proto__", "constructor", "prototype")
        private val SECURITY_HEADERS = mapOf(
            "Cache-Control" to "no-store, no-cache, must-revalidate",
            "X-Content-Type-Options" to "nosniff",
            "Content-Security-Policy" to
                "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " +
                "img-src 'self' data:; font-src 'self'; connect-src 'none'; frame-src 'none'; " +
                "frame-ancestors 'none'; child-src 'none'; object-src 'none'; media-src 'none'; " +
                "worker-src 'none'; base-uri 'none'; form-action 'none'",
        )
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
        val imeBottom: Int,
        val imeVisible: Boolean,
    )

    private data class PendingRpc(
        val rawJson: String,
        val reqId: String?,
        val navEpochSnapshot: Long,
    )

    private var flutterEngine: FlutterEngine? = null
    private var bridgeChannel: MethodChannel? = null
    private var windowChannel: MethodChannel? = null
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
    private lateinit var privacyCurtainView: View
    private lateinit var assetLoader: WebViewAssetLoader
    private lateinit var backCallback: OnBackPressedCallback

    private val mainHandler = Handler(Looper.getMainLooper())
    private val pendingRpcQueue = ArrayDeque<PendingRpc>(MAX_PENDING_RPC)
    private val bridgeToken: String = ByteArray(16).also { SecureRandom().nextBytes(it) }
        .joinToString("") { "%02x".format(it) }
    private val bridgeTokenBytes: ByteArray = bridgeToken.toByteArray(Charsets.UTF_8)
    private val navEpoch = AtomicLong(0L)

    private var useWebMessageListener: Boolean = false
    private var bridgeReady: Boolean = false
    private var pageLoaded: Boolean = false
    private var currentPageUrl: String = ""
    private var pendingNavTarget: String? = null
    private var lastInsets: InsetsState? = null
    private var lastBarInsets: IntArray? = null
    private var lastImeVisible: Boolean? = null
    private var lastImeBottom: Int? = null
    private var lastNightMode: Int = Configuration.UI_MODE_NIGHT_UNDEFINED
    private var currentThemeMode: String = "astral_night"
    private var currentIsDark: Boolean = true
    private var tiltHostPort: WebMessagePortCompat? = null
    private var tiltDirectEnabled: Boolean = false
    private var tiltPortReady: Boolean = false
    private var tiltEvalFallbackActive: Boolean = false
    private var tiltPortAttempts: Int = 0
    private var lastTiltEvalElapsedMs: Long = 0L
    private val tiltDispatchPending = AtomicBoolean(false)
    @Volatile
    private var pendingTiltX: Double = 0.0
    @Volatile
    private var pendingTiltY: Double = 0.0
    private val tiltPushRunnable = Runnable {
        tiltDispatchPending.set(false)
        emitTiltOnMain(pendingTiltX, pendingTiltY)
    }
    private val tiltAckTimeoutRunnable = Runnable {
        if (!tiltDirectEnabled || !pageLoaded || tiltPortReady) return@Runnable
        if (tiltPortAttempts < MAX_TILT_PORT_ATTEMPTS && isTrustedOrigin(currentPageUrl)) {
            Log.w(TILT_TAG, "tilt_port_ack_timeout attempt=$tiltPortAttempts action=retry")
            setupTiltMessagePort(resetAttempts = false)
        } else {
            Log.w(TILT_TAG, "tilt_port_ack_timeout attempts=$tiltPortAttempts action=eval_fallback")
            closeTiltPort(notifyJs = true)
            tiltEvalFallbackActive = true
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // AND-001 Layer 2 (API 33+): disable Recents task-switcher snapshots without
        // blocking user manual screenshots or foreground screen recording.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(false)
        }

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

        // AND-001 Layer 3: pure monochrome privacy curtain above WebView (zero wordmark).
        privacyCurtainView = View(this).apply {
            setBackgroundColor(if (currentIsDark) Color.BLACK else Color.WHITE)
            elevation = 100f
            isClickable = true
            isFocusable = true
            visibility = View.GONE
        }
        rootView.addView(
            privacyCurtainView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )

        applyHostThemeSurface(currentIsDark)

        startHeadlessEngine()
        setupInsets()
        ViewCompat.requestApplyInsets(rootView)
        setupAssetLoader()
        configureWebView(bootPrefs, systemDark)
        registerBackDispatcher()

        pendingNavTarget = extractAndConsumeNavTarget(intent)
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
        if (::privacyCurtainView.isInitialized) {
            privacyCurtainView.setBackgroundColor(bgColor)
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

        val winChannel = MethodChannel(messenger, WINDOW_CHANNEL)
        winChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setBackInterceptEnabled" -> {
                    val enabled = when (val arg = call.arguments) {
                        is Boolean -> arg
                        is Map<*, *> -> arg["enabled"] == true
                        else -> false
                    }
                    setBackInterceptEnabled(enabled)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        windowChannel = winChannel

        flutterEngine = engine

        engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(),
        )
    }

    private fun setBackInterceptEnabled(enabled: Boolean) {
        val apply = {
            if (::backCallback.isInitialized) {
                backCallback.isEnabled = enabled
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            apply()
        } else {
            mainHandler.post(apply)
        }
    }

    private fun setupInsets() {
        ViewCompat.setOnApplyWindowInsetsListener(rootView) { view, insets ->
            val bars = insets.getInsets(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout(),
            )
            val density = view.resources.displayMetrics.density
            val top = ceil(bars.top / density).toInt()
            val right = ceil(bars.right / density).toInt()
            val bottom = ceil(bars.bottom / density).toInt()
            val left = ceil(bars.left / density).toInt()
            val imeVisible = insets.isVisible(WindowInsetsCompat.Type.ime())
            val imePx = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
            val imeBottom = if (imePx > 0) ceil(imePx / density).toInt() else 0
            val state = InsetsState(top, right, bottom, left, imeBottom, imeVisible)
            lastInsets = state
            if (pageLoaded) {
                pushInsetsAndIme(state)
            }
            insets
        }
    }

    private fun pushInsetsAndIme(state: InsetsState) {
        if (!::webView.isInitialized) return
        val curBars = intArrayOf(state.top, state.right, state.bottom, state.left)
        val prevBars = lastBarInsets
        val barsChanged = prevBars == null || !prevBars.contentEquals(curBars)
        val imeChanged = lastImeVisible != state.imeVisible
        val imeBottomChanged = lastImeBottom != state.imeBottom
        if (!barsChanged && !imeChanged && !imeBottomChanged) return
        lastBarInsets = curBars
        lastImeVisible = state.imeVisible
        lastImeBottom = state.imeBottom
        val imeScript = if (imeChanged) {
            "window.__piqIme&&window.__piqIme(${state.imeVisible});"
        } else {
            ""
        }
        val resizeScript = if (barsChanged) {
            "window.__piqInsets&&window.__piqInsets();"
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
                r.style.setProperty('--piq-inset-ime','${state.imeBottom}px');
              }
              $resizeScript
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
                WebResourceResponse(mime, encoding, 200, "OK", SECURITY_HEADERS, stream)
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
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            webView.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        }

        with(webView.settings) {
            javaScriptEnabled = true
            domStorageEnabled = false
            allowFileAccess = false
            allowContentAccess = false
            cacheMode = WebSettings.LOAD_NO_CACHE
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

        val insetSeedJs = lastInsets?.let { st ->
            "r.style.setProperty('--piq-inset-top','${st.top}px');" +
                "r.style.setProperty('--piq-inset-right','${st.right}px');" +
                "r.style.setProperty('--piq-inset-bottom','${st.bottom}px');" +
                "r.style.setProperty('--piq-inset-left','${st.left}px');" +
                "r.style.setProperty('--piq-inset-ime','${st.imeBottom}px');"
        } ?: ""

        val bootScript = """
        (function(){
          window.__piqBootPrefs = $bootPrefsJson;
          window.__piqBridgeToken = ${JSONObject.quote(bridgeToken)};
          function seed(){var r=document.documentElement;if(r){r.classList.add('piq-android');$insetSeedJs}}
          if(document.documentElement){seed();}else{window.addEventListener('DOMContentLoaded',seed,{once:true});}
        })();
        """.trimIndent()

        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            WebViewCompat.addDocumentStartJavaScript(webView, bootScript, setOf(ORIGIN))
        } else {
            Log.w(TAG, "document_start_script_unsupported")
        }

        // SEAM3-001: Prefer origin-locked, main-frame WebMessageListener over all-frame @JavascriptInterface.
        if (WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
            WebViewCompat.addWebMessageListener(
                webView,
                JS_BRIDGE_NAME,
                setOf(ORIGIN),
            ) { _, message, sourceOrigin, isMainFrame, _ ->
                if (!isMainFrame || !isTrustedOriginUri(sourceOrigin)) {
                    Log.w(TAG, "rejected_web_message main=$isMainFrame")
                    return@addWebMessageListener
                }
                val rawJson = message.data ?: return@addWebMessageListener
                handleIncomingBridgeJson(rawJson, sourceAlreadyVerified = true)
            }
            useWebMessageListener = true
        } else {
            webView.addJavascriptInterface(PiqJsBridge(), JS_BRIDGE_NAME)
            useWebMessageListener = false
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(
                view: WebView,
                request: WebResourceRequest,
            ): WebResourceResponse {
                val url = request.url
                if (isFaviconUri(url)) {
                    return WebResourceResponse(
                        "image/x-icon",
                        "binary",
                        204,
                        "No Content",
                        SECURITY_HEADERS,
                        ByteArrayInputStream(ByteArray(0)),
                    )
                }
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
                if (allowed && request.isForMainFrame) {
                    currentPageUrl = uri.toString()
                }
                return !allowed
            }

            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                navEpoch.incrementAndGet()
                pendingRpcQueue.clear()
                setBackInterceptEnabled(false)
                tiltEvalFallbackActive = false
                tiltPortAttempts = 0
                closeTiltPort(notifyJs = false)
                currentPageUrl = url
                pageLoaded = false
                lastBarInsets = null
                lastImeVisible = null
                lastImeBottom = null
                super.onPageStarted(view, url, favicon)
            }

            override fun onPageFinished(view: WebView, url: String) {
                currentPageUrl = url
                pageLoaded = true
                if (tiltDirectEnabled && tiltHostPort == null) {
                    setupTiltMessagePort(resetAttempts = true)
                }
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
        // RTD-006: default disabled so Android 13–16 predictive back runs on root views;
        // frontend pushes `window.setBackInterceptEnabled(true)` only while overlays/subpages are open.
        backCallback = object : OnBackPressedCallback(false) {
            override fun handleOnBackPressed() {
                if (!::webView.isInitialized) {
                    isEnabled = false
                    onBackPressedDispatcher.onBackPressed()
                    return
                }
                val capturedEpoch = navEpoch.get()
                webView.evaluateJavascript("Boolean(window.__piqHandleBack&&window.__piqHandleBack())") { res ->
                    if (capturedEpoch != navEpoch.get()) {
                        return@evaluateJavascript
                    }
                    if (res != "true") {
                        isEnabled = false
                        onBackPressedDispatcher.onBackPressed()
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
            "hasAnyTiltSensor" -> {
                result.success(tiltSensorHandler?.hasAnyTiltSensor() ?: false)
            }
            "setTiltEnabled" -> {
                val enabled = (call.arguments as? Boolean) ?: false
                tiltDirectEnabled = enabled
                tiltSensorHandler?.setDirectEnabled(enabled)
                if (enabled) {
                    tiltEvalFallbackActive = false
                    if (pageLoaded && isTrustedOrigin(currentPageUrl) && (tiltHostPort == null || !tiltPortReady)) {
                        setupTiltMessagePort(resetAttempts = true)
                    }
                } else {
                    tiltEvalFallbackActive = false
                    tiltPortAttempts = 0
                    pushTilt(0.0, 0.0)
                    closeTiltPort(notifyJs = true)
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
            if (eventName == "vault:locked") {
                setBackInterceptEnabled(false)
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
        val currentEpoch = navEpoch.get()
        while (pendingRpcQueue.isNotEmpty()) {
            val item = pendingRpcQueue.removeFirst()
            if (item.navEpochSnapshot != currentEpoch) {
                continue
            }
            invokeDispatchJson(item.rawJson, item.reqId, item.navEpochSnapshot)
        }
    }

    private fun handleIncomingBridgeJson(rawJson: String, sourceAlreadyVerified: Boolean) {
        if (exceedsUtf8Limit(rawJson, MAX_RAW_RPC_UTF8_BYTES)) {
            Log.w(TAG, "rejected_oversized_rpc")
            return
        }
        val parsed = runCatching { JSONObject(rawJson) }.getOrNull()
        if (parsed == null) {
            Log.w(TAG, "malformed_bridge_json")
            return
        }
        val reqId = parsed.optString("id", "")
        val token = parsed.optString("bridgeToken", "")
        val capturedEpoch = navEpoch.get()
        if (token.isEmpty() || !MessageDigest.isEqual(token.toByteArray(Charsets.UTF_8), bridgeTokenBytes)) {
            Log.w(TAG, "rejected_bridge_token")
            if (reqId.isNotEmpty()) {
                val postErr = {
                    if (capturedEpoch == navEpoch.get()) {
                        val activeUrl = if (::webView.isInitialized) webView.url ?: currentPageUrl else currentPageUrl
                        if (sourceAlreadyVerified || isTrustedOrigin(activeUrl)) {
                            deliverErrorResponse(reqId, "UNAUTHORIZED", "Invalid bridge token.")
                        } else {
                            Log.w(TAG, "untrusted_origin=$activeUrl")
                        }
                    }
                }
                if (Looper.myLooper() == Looper.getMainLooper()) postErr() else mainHandler.post(postErr)
            }
            return
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            handleValidatedRpcOnMain(rawJson, reqId, parsed, capturedEpoch)
        } else {
            mainHandler.post {
                handleValidatedRpcOnMain(rawJson, reqId, parsed, capturedEpoch)
            }
        }
    }

    private fun handleValidatedRpcOnMain(
        rawJson: String,
        reqId: String,
        parsed: JSONObject,
        capturedEpoch: Long,
    ) {
        if (capturedEpoch != navEpoch.get()) {
            return
        }
        val activeUrl = if (::webView.isInitialized) webView.url ?: currentPageUrl else currentPageUrl
        if (!isTrustedOrigin(activeUrl)) {
            Log.w(TAG, "untrusted_origin=$activeUrl")
            if (reqId.isNotEmpty()) {
                deliverErrorResponse(reqId, "UNAUTHORIZED", "Untrusted origin.")
            }
            return
        }

        syncHostStateFromRpc(parsed)

        val method = parsed.optString("method", "").trim()
        if (method == "window.syncTiltPort") {
            if (tiltDirectEnabled &&
                pageLoaded &&
                isTrustedOrigin(activeUrl) &&
                (tiltHostPort == null || !tiltPortReady)
            ) {
                tiltEvalFallbackActive = false
                setupTiltMessagePort(resetAttempts = true)
            }
            if (reqId.isNotEmpty()) {
                val resJson = JSONObject()
                    .put("id", reqId)
                    .put("ok", true)
                    .put(
                        "result",
                        JSONObject()
                            .put("enabled", tiltDirectEnabled)
                            .put("ready", tiltPortReady)
                            .put("fallback", tiltEvalFallbackActive),
                    )
                    .toString()
                deliverJsBridgeCallback("__onNativeResponse", resJson, "response")
            }
            return
        }

        if (!bridgeReady) {
            if (pendingRpcQueue.size >= MAX_PENDING_RPC) {
                Log.w(TAG, "rpc_queue_full")
                if (reqId.isNotEmpty()) {
                    deliverErrorResponse(reqId, "BRIDGE_UNAVAILABLE", "Bridge startup queue full.")
                }
                return
            }
            pendingRpcQueue.addLast(
                PendingRpc(rawJson, reqId.takeIf { it.isNotEmpty() }, capturedEpoch),
            )
            return
        }

        invokeDispatchJson(rawJson, reqId.takeIf { it.isNotEmpty() }, capturedEpoch)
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
            "window.setBackInterceptEnabled" -> {
                if (params.has("enabled")) {
                    setBackInterceptEnabled(params.optBoolean("enabled", false))
                }
            }
        }
    }

    private fun invokeDispatchJson(rawJson: String, reqId: String?, capturedEpoch: Long) {
        val channel = bridgeChannel
        if (channel == null) {
            if (!reqId.isNullOrEmpty() && capturedEpoch == navEpoch.get()) {
                deliverErrorResponse(reqId, "BRIDGE_UNAVAILABLE", "Native bridge unavailable.")
            }
            return
        }
        channel.invokeMethod(
            "dispatchJson",
            rawJson,
            object : MethodChannel.Result {
                override fun success(res: Any?) {
                    if (capturedEpoch != navEpoch.get()) {
                        return
                    }
                    if (res is String && ::webView.isInitialized) {
                        deliverJsBridgeCallback("__onNativeResponse", res, "response")
                    }
                }

                override fun error(code: String, message: String?, details: Any?) {
                    if (capturedEpoch != navEpoch.get()) {
                        return
                    }
                    if (!reqId.isNullOrEmpty()) {
                        deliverErrorResponse(reqId, code, message ?: code)
                    }
                }

                override fun notImplemented() {
                    if (capturedEpoch != navEpoch.get()) {
                        return
                    }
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

    private fun setupTiltMessagePort(resetAttempts: Boolean = true) {
        closeTiltPort(notifyJs = false)
        if (!::webView.isInitialized || !isTrustedOrigin(currentPageUrl)) return
        if (resetAttempts) {
            tiltPortAttempts = 0
        }
        val canUseChannel =
            WebViewFeature.isFeatureSupported(WebViewFeature.CREATE_WEB_MESSAGE_CHANNEL) &&
                WebViewFeature.isFeatureSupported(WebViewFeature.POST_WEB_MESSAGE)
        if (!canUseChannel) {
            tiltEvalFallbackActive = true
            Log.w(TILT_TAG, "web_message_channel_unsupported action=eval_fallback")
            return
        }
        tiltPortAttempts += 1
        runCatching {
            val ports = WebViewCompat.createWebMessageChannel(webView)
            if (ports.size < 2) {
                throw IllegalStateException("createWebMessageChannel returned ${ports.size} ports")
            }
            val hostPort = ports[0]
            tiltHostPort = hostPort
            tiltPortReady = false
            hostPort.setWebMessageCallback(
                mainHandler,
                object : WebMessagePortCompat.WebMessageCallbackCompat() {
                    override fun onMessage(
                        port: WebMessagePortCompat,
                        message: WebMessageCompat?,
                    ) {
                        if (hostPort !== tiltHostPort) return
                        if (message?.data == "piq:tilt-ack") {
                            mainHandler.removeCallbacks(tiltAckTimeoutRunnable)
                            tiltPortReady = true
                            tiltEvalFallbackActive = false
                            tiltPortAttempts = 0
                            Log.i(TILT_TAG, "tilt_port_ack ready=true")
                        }
                    }
                },
            )
            WebViewCompat.postWebMessage(
                webView,
                WebMessageCompat("piq:tilt-port", arrayOf(ports[1])),
                Uri.parse(ORIGIN),
            )
            mainHandler.removeCallbacks(tiltAckTimeoutRunnable)
            mainHandler.postDelayed(tiltAckTimeoutRunnable, TILT_ACK_TIMEOUT_MS)
            Log.i(TILT_TAG, "tilt_port_sent attempt=$tiltPortAttempts")
        }.onFailure { err ->
            Log.w(TILT_TAG, "tilt_port_setup_failed err=${err.message} action=eval_fallback")
            closeTiltPort(notifyJs = true)
            tiltEvalFallbackActive = true
        }
    }

    private fun closeTiltPort(notifyJs: Boolean = true) {
        mainHandler.removeCallbacks(tiltAckTimeoutRunnable)
        val port = tiltHostPort
        tiltHostPort = null
        tiltPortReady = false
        if (port != null) {
            runCatching { port.close() }
        }
        if (notifyJs && ::webView.isInitialized && pageLoaded) {
            val resetJs = "window.__piqTiltReset&&window.__piqTiltReset();"
            if (Looper.myLooper() == Looper.getMainLooper()) {
                runCatching { webView.evaluateJavascript(resetJs, null) }
            } else {
                mainHandler.post {
                    if (::webView.isInitialized && pageLoaded) {
                        runCatching { webView.evaluateJavascript(resetJs, null) }
                    }
                }
            }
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
        if (port != null && !tiltEvalFallbackActive) {
            val msg = String.format(Locale.US, "%.3f,%.3f", x, y)
            val result = runCatching { port.postMessage(WebMessageCompat(msg)) }
            if (result.isSuccess) {
                return
            }
            Log.w(TILT_TAG, "tilt_port_post_failed err=${result.exceptionOrNull()?.message} action=eval_fallback")
            closeTiltPort(notifyJs = true)
            tiltEvalFallbackActive = true
        }
        if (!tiltEvalFallbackActive) return
        val isZeroReset = (x == 0.0 && y == 0.0)
        val nowMs = android.os.SystemClock.elapsedRealtime()
        if (!isZeroReset && lastTiltEvalElapsedMs > 0L && nowMs - lastTiltEvalElapsedMs < TILT_EVAL_MIN_INTERVAL_MS) {
            return
        }
        lastTiltEvalElapsedMs = nowMs
        val rx = String.format(Locale.US, "%.3f", x)
        val ry = String.format(Locale.US, "%.3f", y)
        runCatching { webView.evaluateJavascript("window.__piqTilt&&window.__piqTilt($rx,$ry);", null) }
    }

    private fun dispatchNavTarget(target: String) {
        if (!::webView.isInitialized) return
        val safeTarget = JSONObject.quote(target)
        webView.evaluateJavascript("window.__piqNavigate&&window.__piqNavigate($safeTarget);", null)
    }

    private fun extractAndConsumeNavTarget(intent: Intent?): String? {
        val target = intent?.getStringExtra(ReminderScheduler.EXTRA_NAV_TARGET)
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
        // AND-011: clear consumed deep-link extra so Activity recreation does not replay it.
        intent?.removeExtra(ReminderScheduler.EXTRA_NAV_TARGET)
        return target
    }

    private fun readBootUiPrefsSync(): BootUiPrefs {
        return try {
            val prefsFile = File(File(applicationContext.filesDir, "data"), "ui_prefs.json")
            if (!prefsFile.isFile || prefsFile.length() > MAX_UI_PREFS_BYTES.toLong()) {
                return BootUiPrefs()
            }
            val rawBytes = readFileCapped(prefsFile, MAX_UI_PREFS_BYTES) ?: return BootUiPrefs()
            val raw = String(rawBytes, Charsets.UTF_8)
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

    private fun readFileCapped(file: File, maxBytes: Int): ByteArray? {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(4096)
        var total = 0
        FileInputStream(file).use { fis ->
            while (true) {
                val n = fis.read(buf)
                if (n < 0) break
                if (n == 0) continue
                total += n
                if (total > maxBytes) {
                    return null
                }
                out.write(buf, 0, n)
            }
        }
        return out.toByteArray()
    }

    private fun normalizeThemeId(raw: String): String? = when (raw) {
        "dark" -> "astral_night"
        "light" -> "astral_day"
        else -> {
            if (raw !in RESERVED_THEME_SLUGS && VALID_THEME_SLUG.matches(raw)) raw else null
        }
    }

    private fun resolveDarkTheme(themeId: String, systemDark: Boolean): Boolean = when (themeId) {
        "astral_day" -> false
        "system" -> systemDark
        else -> true
    }

    private fun exceedsUtf8Limit(value: String, maxBytes: Int): Boolean {
        if (value.length > maxBytes) return true
        var bytes = 0
        var i = 0
        val len = value.length
        while (i < len) {
            val ch = value[i]
            bytes += when {
                ch.code < 0x80 -> 1
                ch.code < 0x800 -> 2
                Character.isHighSurrogate(ch) && i + 1 < len && Character.isLowSurrogate(value[i + 1]) -> {
                    i += 1
                    4
                }
                else -> 3
            }
            if (bytes > maxBytes) return true
            i += 1
        }
        return false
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

    private fun isTrustedOriginUri(uri: Uri): Boolean {
        return uri.scheme == "https" &&
            uri.host == HOST &&
            uri.port == -1 &&
            uri.encodedUserInfo == null &&
            uri.userInfo == null
    }

    private fun isFaviconUri(uri: Uri): Boolean {
        return isTrustedOriginUri(uri) && uri.path == PATH_FAVICON
    }

    private fun isTrustedUri(uri: Uri): Boolean {
        if (!isTrustedOriginUri(uri)) return false
        val path = uri.path ?: return false
        return path.startsWith(PATH_WWW) || path == PATH_FAVICON
    }

    private fun textResponse(status: Int, reason: String, body: String): WebResourceResponse {
        return WebResourceResponse(
            "text/plain",
            "utf-8",
            status,
            reason,
            SECURITY_HEADERS,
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
            handleIncomingBridgeJson(rawJson, sourceAlreadyVerified = false)
        }
    }

    override fun onStart() {
        super.onStart()
        requestHighRefreshRate()
        if (::webView.isInitialized) {
            webView.onResume()
            webView.resumeTimers()
        }
        if (bridgeReady) {
            bridgeChannel?.invokeMethod("hostLifecycle", "resumed")
        }
    }

    override fun onResume() {
        super.onResume()
        requestHighRefreshRate()
        // AND-001: clear transient pause FLAG_SECURE on API 26–32 and remove curtain.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
        if (::privacyCurtainView.isInitialized) {
            privacyCurtainView.visibility = View.GONE
        }
        if (tiltDirectEnabled && pageLoaded && isTrustedOrigin(currentPageUrl) && (tiltHostPort == null || !tiltPortReady)) {
            tiltEvalFallbackActive = false
            setupTiltMessagePort(resetAttempts = true)
        }
        tiltSensorHandler?.onHostStart()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        // AND-001: NEVER show privacyCurtainView on focus loss (exempts screenshot toolbars & dialogs).
        if (hasFocus) {
            requestHighRefreshRate()
            applyHostThemeSurface(currentIsDark)
        }
    }

    override fun onPause() {
        // AND-001: show monochrome privacy curtain synchronously on pause (and FLAG_SECURE on API 26–32).
        if (!isChangingConfigurations && !isFinishing) {
            if (::privacyCurtainView.isInitialized) {
                privacyCurtainView.setBackgroundColor(if (currentIsDark) Color.BLACK else Color.WHITE)
                privacyCurtainView.visibility = View.VISIBLE
            }
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
        }
        // AND-003: stop hardware tilt sensor immediately on pause, not only onStop.
        tiltSensorHandler?.onHostStop()
        pushTilt(0.0, 0.0)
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
        tiltEvalFallbackActive = false
        tiltPortAttempts = 0
        closeTiltPort(notifyJs = true)
        if (::webView.isInitialized) {
            webView.pauseTimers()
            webView.onPause()
        }
        super.onStop()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val target = extractAndConsumeNavTarget(intent) ?: return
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
        navEpoch.incrementAndGet()
        setBackInterceptEnabled(false)
        mainHandler.removeCallbacksAndMessages(null)
        tiltDispatchPending.set(false)
        tiltDirectEnabled = false
        tiltEvalFallbackActive = false
        tiltPortAttempts = 0
        closeTiltPort(notifyJs = false)
        pendingRpcQueue.clear()
        bridgeReady = false
        pageLoaded = false
        if (::webView.isInitialized) {
            webView.stopLoading()
            if (useWebMessageListener &&
                WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)
            ) {
                WebViewCompat.removeWebMessageListener(webView, JS_BRIDGE_NAME)
            } else {
                webView.removeJavascriptInterface(JS_BRIDGE_NAME)
            }
            if (::rootView.isInitialized) {
                rootView.removeView(webView)
            }
            webView.destroy()
        }
        windowChannel?.setMethodCallHandler(null)
        windowChannel = null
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
