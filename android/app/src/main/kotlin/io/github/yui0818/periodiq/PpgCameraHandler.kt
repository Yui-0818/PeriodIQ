/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.OutputConfiguration
import android.hardware.camera2.params.SessionConfiguration
import android.media.Image
import android.media.ImageReader
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import android.util.Range
import android.util.Size
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor
import kotlin.math.abs

/**
 * Opt-in rear-camera + torch Camera2 PPG scalar stream handler.
 *
 * Streams ONLY `(timestampMs, redMean, saturatedRatio, elapsedMs)` computed
 * from the center `64x64` ROI in RAM at ~30 Hz. Never writes camera frames to
 * disk, cache, or logs; enforces a hard `35s` thermal torch cutoff; and
 * immediately releases Camera2 + torch on `onHostPause` / `stopCapture` /
 * `shutdown`.
 */
class PpgCameraHandler(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        const val METHOD_CHANNEL_NAME = "periodiq.v4/ppg"
        const val EVENT_CHANNEL_NAME = "periodiq.v4/ppg_stream"
        private const val REQUEST_CAMERA_PERMISSION = 4301
        private const val HARD_THERMAL_CUTOFF_SEC = 35
        private const val HARD_THERMAL_CUTOFF_MS = 35_000L
        private const val EXPOSURE_EVAL_INTERVAL_MS = 320L
        private const val AE_STABLE_LOCK_MS = 850L
        private const val AE_UNLOCK_LOST_MS = 600L
        private const val AE_UNLOCK_SAT_MS = 600L
        private const val DEFAULT_DURATION_SEC = 30
        private const val ROI_SIZE = 64
        private const val SATURATION_THRESHOLD = 250.0
        private const val LUMA_SIZE = 64
        private const val LUMA_PREVIEW_INTERVAL_MS = 75L
        private const val LUMA_LOCKED_PREVIEW_INTERVAL_MS = 250L
    }

    private data class RoiRgbStats(
        val redMean: Double,
        val greenMean: Double,
        val blueMean: Double,
        val saturatedRatio: Double,
    )

    private val appContext: Context = activity.applicationContext
    private val cameraManager: CameraManager? =
        appContext.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
    private val methodChannel: MethodChannel = MethodChannel(messenger, METHOD_CHANNEL_NAME)
    private val eventChannel: EventChannel = EventChannel(messenger, EVENT_CHANNEL_NAME)
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
    private val lock = Any()
    private val permissionLock = Any()
    private val lumaLock = Any()
    private val lumaScratch = ByteArray(LUMA_SIZE * LUMA_SIZE)

    @Volatile
    private var disposed: Boolean = false
    private var capturing: Boolean = false
    private var captureSessionId: Long = 0L
    private var captureStartMs: Long = 0L
    @Volatile
    private var sensorOrientationDeg: Int = 90
    private var lastLumaEmitMs: Long = 0L

    private var eventSink: EventChannel.EventSink? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var imageReader: ImageReader? = null
    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null

    private var durationStopRunnable: Runnable? = null
    private var thermalCutoffRunnable: Runnable? = null

    private var activeFpsRange: Range<Int> = Range(30, 30)
    private var activeSupportsAfOff: Boolean = false
    private var activeSupportsFocusDist: Boolean = false
    private var activeMinEv: Int = 0
    private var activeMaxEv: Int = 0
    private var activeEvStep: Int = 0

    @Volatile
    private var aeLocked: Boolean = false
    private var aeComp: Int = 0
    private var lastExposureEvalMs: Long = 0L
    private var stableSinceMs: Long = 0L
    private var lostFingerSinceMs: Long = 0L
    private var uncoveredSinceMs: Long = 0L
    private var saturatedSinceMs: Long = 0L

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        synchronized(lock) {
            if (disposed) {
                events?.endOfStream()
                return
            }
            eventSink = events
        }
    }

    override fun onCancel(arguments: Any?) {
        stopCaptureInternal(emitCode = null, emitMessage = null, endStream = false)
        synchronized(lock) {
            eventSink = null
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed) {
            result.error("UNAVAILABLE", "PPG handler is shut down.", null)
            return
        }
        when (call.method) {
            "checkAvailability" -> result.success(findRearFlashCameraId() != null)
            "requestPermission" -> handleRequestPermission(result)
            "startCapture" -> handleStartCapture(call, result)
            "stopCapture" -> {
                stopCaptureInternal(emitCode = null, emitMessage = null, endStream = true)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CAMERA_PERMISSION) {
            return false
        }
        val active = synchronized(permissionLock) {
            val current = pendingPermissionResult
            pendingPermissionResult = null
            current
        } ?: return true

        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        active.success(if (granted) "granted" else "denied")
        return true
    }

    fun onHostPause() {
        val wasCapturing = synchronized(lock) { capturing }
        if (wasCapturing) {
            stopCaptureInternal(
                emitCode = "CANCELLED",
                emitMessage = "Capture stopped because app moved to background.",
                endStream = false,
            )
        } else {
            stopCaptureInternal(emitCode = null, emitMessage = null, endStream = false)
        }
    }

    fun shutdown() {
        disposed = true
        stopCaptureInternal(emitCode = null, emitMessage = null, endStream = true)
        synchronized(lumaLock) {
            lumaScratch.fill(0)
            lastLumaEmitMs = 0L
        }
        synchronized(lock) {
            eventSink = null
        }
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        val dangling = synchronized(permissionLock) {
            val current = pendingPermissionResult
            pendingPermissionResult = null
            current
        }
        dangling?.success("denied")
    }

    private fun handleRequestPermission(result: MethodChannel.Result) {
        if (findRearFlashCameraId() == null) {
            result.success("unavailable")
            return
        }
        val granted = appContext.checkSelfPermission(Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED
        if (granted) {
            result.success("granted")
            return
        }
        val acquired = synchronized(permissionLock) {
            if (pendingPermissionResult != null) {
                false
            } else {
                pendingPermissionResult = result
                true
            }
        }
        if (!acquired) {
            result.success("denied")
            return
        }
        try {
            activity.requestPermissions(
                arrayOf(Manifest.permission.CAMERA),
                REQUEST_CAMERA_PERMISSION,
            )
        } catch (_: Throwable) {
            synchronized(permissionLock) { pendingPermissionResult = null }
            result.success("denied")
        }
    }

    @SuppressLint("MissingPermission")
    private fun handleStartCapture(call: MethodCall, result: MethodChannel.Result) {
        val cameraId = findRearFlashCameraId()
        if (cameraId == null) {
            emitErrorAsync("UNAVAILABLE", "No rear camera with flash available.")
            result.success(false)
            return
        }
        if (appContext.checkSelfPermission(Manifest.permission.CAMERA) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            emitErrorAsync("PERMISSION_DENIED", "Camera permission not granted.")
            result.success(false)
            return
        }

        val mgr = cameraManager
        if (mgr == null) {
            emitErrorAsync("UNAVAILABLE", "Camera service unavailable.")
            result.success(false)
            return
        }

        val requestedSec = (call.argument<Number>("maxDurationSec")?.toInt() ?: DEFAULT_DURATION_SEC)
            .coerceIn(1, HARD_THERMAL_CUTOFF_SEC)

        val characteristics = try {
            mgr.getCameraCharacteristics(cameraId)
        } catch (ex: Throwable) {
            emitErrorAsync("CAMERA_ERROR", ex.message ?: "Unable to read camera characteristics.")
            result.success(false)
            return
        }

        val previewSize = selectPpgSize(characteristics)
        if (previewSize == null) {
            emitErrorAsync("UNAVAILABLE", "No supported YUV_420_888 stream size.")
            result.success(false)
            return
        }
        val fpsRange = selectFpsRange(characteristics)
        val afModes = characteristics.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)
        val supportsAfOff = afModes != null && afModes.contains(CameraMetadata.CONTROL_AF_MODE_OFF)
        val minFocusDist = characteristics.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE)
        val supportsFocusDist = minFocusDist != null && minFocusDist.isFinite() && minFocusDist >= 0.0f
        val aeRange = characteristics.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_RANGE)
        val minEv = if (aeRange != null && aeRange.lower < 0) aeRange.lower else 0
        val maxEv = if (aeRange != null) aeRange.upper else 0
        val evStep = if (minEv < 0) maxOf(1, (0 - minEv) / 6) else 0
        val rawOrientation = characteristics.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
        val normalizedOrientation = ((rawOrientation % 360) + 360) % 360
        sensorOrientationDeg = when (normalizedOrientation) {
            0, 90, 180, 270 -> normalizedOrientation
            else -> 90
        }

        // Ensure any prior session is torn down completely before opening a new one.
        stopCaptureInternal(emitCode = null, emitMessage = null, endStream = false)

        val sessionId: Long
        val thread: HandlerThread
        val handler: Handler
        val reader: ImageReader
        synchronized(lock) {
            if (disposed) {
                result.success(false)
                return
            }
            captureSessionId += 1L
            sessionId = captureSessionId
            capturing = true
            captureStartMs = SystemClock.elapsedRealtime()

            activeFpsRange = fpsRange
            activeSupportsAfOff = supportsAfOff
            activeSupportsFocusDist = supportsFocusDist
            activeMinEv = minEv
            activeMaxEv = maxEv
            activeEvStep = evStep
            aeLocked = false
            aeComp = 0
            lastExposureEvalMs = 0L
            stableSinceMs = 0L
            lostFingerSinceMs = 0L
            uncoveredSinceMs = 0L
            saturatedSinceMs = 0L

            thread = HandlerThread("piq_ppg_camera").apply { start() }
            handler = Handler(thread.looper)
            reader = ImageReader.newInstance(
                previewSize.width,
                previewSize.height,
                ImageFormat.YUV_420_888,
                2,
            )
            cameraThread = thread
            cameraHandler = handler
            imageReader = reader
        }

        reader.setOnImageAvailableListener(
            { r ->
                val image = try {
                    r.acquireLatestImage()
                } catch (_: Throwable) {
                    null
                } ?: return@setOnImageAvailableListener

                try {
                    val active = synchronized(lock) {
                        !disposed && capturing && sessionId == captureSessionId
                    }
                    if (!active) return@setOnImageAvailableListener

                    val stats = computeCenterRoiRgbStats(image) ?: return@setOnImageAvailableListener
                    val nowMs = SystemClock.elapsedRealtime()
                    val elapsedMs = (nowMs - captureStartMs).coerceAtLeast(0L)
                    val blownOutCover =
                        stats.redMean >= 235.0 &&
                            stats.saturatedRatio >= 0.40 &&
                            stats.redMean >= stats.greenMean
                    val normalFinger =
                        (stats.redMean >= 55.0 &&
                            stats.redMean >= stats.greenMean * 1.32 &&
                            stats.redMean >= stats.blueMean * 1.40) ||
                            (stats.redMean >= 190.0 &&
                                (stats.redMean - stats.greenMean >= 25.0 ||
                                    stats.redMean >= stats.greenMean * 1.15) &&
                                stats.redMean >= stats.blueMean * 1.25)
                    val fingerCovering = normalFinger || blownOutCover

                    if (nowMs - lastExposureEvalMs >= EXPOSURE_EVAL_INTERVAL_MS) {
                        lastExposureEvalMs = nowMs
                        evaluateAndSteerExposure(
                            sessionId = sessionId,
                            nowMs = nowMs,
                            stats = stats,
                            fingerCovering = fingerCovering,
                            blownOutCover = blownOutCover,
                            handler = handler,
                        )
                    }

                    val lumaInterval = if (aeLocked && fingerCovering) {
                        LUMA_LOCKED_PREVIEW_INTERVAL_MS
                    } else {
                        LUMA_PREVIEW_INTERVAL_MS
                    }
                    var lumaB64: String? = null
                    if (nowMs - lastLumaEmitMs >= lumaInterval) {
                        if (sampleCenterLuma(image, sensorOrientationDeg)) {
                            lastLumaEmitMs = nowMs
                            lumaB64 = synchronized(lumaLock) {
                                val stillActive = synchronized(lock) {
                                    !disposed && capturing && sessionId == captureSessionId
                                }
                                if (stillActive) {
                                    Base64.encodeToString(lumaScratch, Base64.NO_WRAP)
                                } else {
                                    null
                                }
                            }
                        }
                    }
                    val lockedSnapshot = aeLocked
                    val payload = HashMap<String, Any>(if (lumaB64 != null) 10 else 8).apply {
                        put("timestampMs", nowMs)
                        put("redMean", stats.redMean)
                        put("greenMean", stats.greenMean)
                        put("blueMean", stats.blueMean)
                        put("saturatedRatio", stats.saturatedRatio)
                        put("fingerCovered", fingerCovering)
                        put("aeLocked", lockedSnapshot)
                        put("elapsedMs", elapsedMs)
                        if (lumaB64 != null) {
                            put("lumaFrame", lumaB64)
                            put("lumaSize", LUMA_SIZE)
                        }
                    }
                    mainHandler.post {
                        synchronized(lock) {
                            if (!disposed && capturing && sessionId == captureSessionId) {
                                eventSink?.success(payload)
                            }
                        }
                    }
                } finally {
                    image.close()
                }
            },
            handler,
        )

        scheduleCutoffs(sessionId, requestedSec)

        try {
            mgr.openCamera(
                cameraId,
                object : CameraDevice.StateCallback() {
                    override fun onOpened(camera: CameraDevice) {
                        val shouldStart = synchronized(lock) {
                            if (disposed || !capturing || sessionId != captureSessionId) {
                                false
                            } else {
                                cameraDevice = camera
                                true
                            }
                        }
                        if (!shouldStart) {
                            runCatching { camera.close() }
                            return
                        }
                        createPpgCaptureSession(camera, reader, fpsRange, sessionId, handler)
                    }

                    override fun onDisconnected(camera: CameraDevice) {
                        runCatching { camera.close() }
                        val isCurrent = synchronized(lock) { sessionId == captureSessionId && capturing }
                        if (isCurrent) {
                            stopCaptureInternal(
                                emitCode = "CAMERA_ERROR",
                                emitMessage = "Camera disconnected during PPG capture.",
                                endStream = false,
                            )
                        }
                    }

                    override fun onError(camera: CameraDevice, error: Int) {
                        runCatching { camera.close() }
                        val isCurrent = synchronized(lock) { sessionId == captureSessionId && capturing }
                        if (isCurrent) {
                            stopCaptureInternal(
                                emitCode = "CAMERA_ERROR",
                                emitMessage = "Camera2 error code $error.",
                                endStream = false,
                            )
                        }
                    }
                },
                handler,
            )
            result.success(true)
        } catch (se: SecurityException) {
            stopCaptureInternal(
                emitCode = "PERMISSION_DENIED",
                emitMessage = se.message ?: "Camera permission denied.",
                endStream = false,
            )
            result.success(false)
        } catch (ex: Throwable) {
            stopCaptureInternal(
                emitCode = "CAMERA_ERROR",
                emitMessage = ex.message ?: "Failed to open Camera2.",
                endStream = false,
            )
            result.success(false)
        }
    }

    private fun createPpgCaptureSession(
        camera: CameraDevice,
        reader: ImageReader,
        fpsRange: Range<Int>,
        sessionId: Long,
        handler: Handler,
    ) {
        val surface = reader.surface
        val sessionCallback = object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(session: CameraCaptureSession) {
                val active = synchronized(lock) {
                    if (disposed || !capturing || sessionId != captureSessionId) {
                        false
                    } else {
                        captureSession = session
                        true
                    }
                }
                if (!active) {
                    runCatching { session.close() }
                    return
                }
                try {
                    val initialRequest = buildPpgCaptureRequest(
                        camera = camera,
                        surface = surface,
                        fpsRange = fpsRange,
                        lockExposure = false,
                        evComp = 0,
                    )
                    session.setRepeatingRequest(initialRequest, null, handler)
                } catch (ex: Throwable) {
                    stopCaptureInternal(
                        emitCode = "CAMERA_ERROR",
                        emitMessage = ex.message ?: "Failed to start repeating torch capture.",
                        endStream = false,
                    )
                }
            }

            override fun onConfigureFailed(session: CameraCaptureSession) {
                runCatching { session.close() }
                val isCurrent = synchronized(lock) { sessionId == captureSessionId && capturing }
                if (isCurrent) {
                    stopCaptureInternal(
                        emitCode = "CAMERA_ERROR",
                        emitMessage = "Failed to configure Camera2 PPG session.",
                        endStream = false,
                    )
                }
            }
        }

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val config = SessionConfiguration(
                    SessionConfiguration.SESSION_REGULAR,
                    listOf(OutputConfiguration(surface)),
                    Executor { command -> handler.post(command) },
                    sessionCallback,
                )
                camera.createCaptureSession(config)
            } else {
                @Suppress("DEPRECATION")
                camera.createCaptureSession(listOf(surface), sessionCallback, handler)
            }
        } catch (ex: Throwable) {
            stopCaptureInternal(
                emitCode = "CAMERA_ERROR",
                emitMessage = ex.message ?: "Failed to create Camera2 session.",
                endStream = false,
            )
        }
    }

    private fun scheduleCutoffs(sessionId: Long, requestedSec: Int) {
        val thermalTask = Runnable {
            val shouldStop = synchronized(lock) {
                !disposed && capturing && sessionId == captureSessionId
            }
            if (shouldStop) {
                stopCaptureInternal(
                    emitCode = "THERMAL_CUTOFF",
                    emitMessage = "Torch reached 35s thermal safety cutoff.",
                    endStream = false,
                )
            }
        }

        val durationTask: Runnable? = if (requestedSec < HARD_THERMAL_CUTOFF_SEC) {
            Runnable {
                val shouldStop = synchronized(lock) {
                    !disposed && capturing && sessionId == captureSessionId
                }
                if (shouldStop) {
                    stopCaptureInternal(
                        emitCode = null,
                        emitMessage = null,
                        endStream = true,
                    )
                }
            }
        } else {
            null
        }

        synchronized(lock) {
            thermalCutoffRunnable = thermalTask
            durationStopRunnable = durationTask
        }

        mainHandler.postDelayed(thermalTask, HARD_THERMAL_CUTOFF_MS)
        if (durationTask != null) {
            mainHandler.postDelayed(durationTask, requestedSec * 1000L)
        }
    }

    private fun stopCaptureInternal(
        emitCode: String?,
        emitMessage: String?,
        endStream: Boolean,
    ) {
        val oldSession: CameraCaptureSession?
        val oldDevice: CameraDevice?
        val oldReader: ImageReader?
        val oldThread: HandlerThread?
        val oldHandler: Handler?
        val oldDurationTask: Runnable?
        val oldThermalTask: Runnable?
        val sink: EventChannel.EventSink?

        synchronized(lock) {
            captureSessionId += 1L
            capturing = false
            oldSession = captureSession
            oldDevice = cameraDevice
            oldReader = imageReader
            oldThread = cameraThread
            oldHandler = cameraHandler
            oldDurationTask = durationStopRunnable
            oldThermalTask = thermalCutoffRunnable
            sink = eventSink

            captureSession = null
            cameraDevice = null
            imageReader = null
            cameraThread = null
            cameraHandler = null
            durationStopRunnable = null
            thermalCutoffRunnable = null
            aeLocked = false
            aeComp = 0
            lastExposureEvalMs = 0L
            stableSinceMs = 0L
            lostFingerSinceMs = 0L
            uncoveredSinceMs = 0L
            saturatedSinceMs = 0L
        }

        if (oldDurationTask != null) {
            mainHandler.removeCallbacks(oldDurationTask)
        }
        if (oldThermalTask != null) {
            mainHandler.removeCallbacks(oldThermalTask)
        }

        if (oldSession != null) {
            runCatching { oldSession.stopRepeating() }
            runCatching { oldSession.abortCaptures() }
            runCatching { oldSession.close() }
        }
        if (oldDevice != null) {
            runCatching { oldDevice.close() }
        }
        if (oldReader != null) {
            runCatching { oldReader.setOnImageAvailableListener(null, null) }
            runCatching { oldReader.close() }
        }
        if (oldThread != null) {
            val posted = oldHandler?.postDelayed(
                { runCatching { oldThread.quitSafely() } },
                120L,
            ) ?: false
            if (!posted) {
                runCatching { oldThread.quitSafely() }
            }
        }
        synchronized(lumaLock) {
            lumaScratch.fill(0)
            lastLumaEmitMs = 0L
        }

        if (emitCode != null && sink != null) {
            mainHandler.post {
                sink.error(emitCode, emitMessage ?: emitCode, null)
            }
        } else if (endStream && sink != null) {
            mainHandler.post {
                sink.endOfStream()
            }
        }
    }

    private fun emitErrorAsync(code: String, message: String) {
        val sink = synchronized(lock) { eventSink } ?: return
        mainHandler.post {
            sink.error(code, message, null)
        }
    }

    private fun findRearFlashCameraId(): String? {
        val mgr = cameraManager ?: return null
        return try {
            for (id in mgr.cameraIdList) {
                val chars = mgr.getCameraCharacteristics(id)
                val facing = chars.get(CameraCharacteristics.LENS_FACING)
                val hasFlash = chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
                val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                val supportsYuv = map?.getOutputSizes(ImageFormat.YUV_420_888)?.isNotEmpty() == true
                if (facing == CameraCharacteristics.LENS_FACING_BACK && hasFlash && supportsYuv) {
                    return id
                }
            }
            null
        } catch (_: CameraAccessException) {
            null
        } catch (_: Throwable) {
            null
        }
    }

    private fun selectPpgSize(characteristics: CameraCharacteristics): Size? {
        val map = characteristics.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            ?: return null
        val sizes = map.getOutputSizes(ImageFormat.YUV_420_888) ?: return null
        if (sizes.isEmpty()) return null

        sizes.firstOrNull { it.width == 176 && it.height == 144 }?.let { return it }
        sizes.firstOrNull { it.width == 320 && it.height == 240 }?.let { return it }
        val valid = sizes.filter { it.width >= ROI_SIZE && it.height >= ROI_SIZE }
        if (valid.isNotEmpty()) {
            return valid.minByOrNull { it.width * it.height }
        }
        return sizes.minByOrNull { it.width * it.height }
    }

    private fun selectFpsRange(characteristics: CameraCharacteristics): Range<Int> {
        val ranges = characteristics.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
        if (ranges == null || ranges.isEmpty()) {
            return Range(30, 30)
        }
        var best: Range<Int>? = null
        var bestScore = Int.MAX_VALUE
        for (range in ranges) {
            if (range.lower == 30 && range.upper == 30) {
                return range
            }
            val contains30 = range.lower <= 30 && range.upper >= 30
            val dist = abs(range.upper - 30) * 100 + abs(range.lower - 30)
            val penalty = if (contains30) 0 else 10_000
            val score = penalty + dist
            if (score < bestScore) {
                bestScore = score
                best = range
            }
        }
        return best ?: Range(30, 30)
    }

    private fun buildPpgCaptureRequest(
        camera: CameraDevice,
        surface: android.view.Surface,
        fpsRange: Range<Int>,
        lockExposure: Boolean,
        evComp: Int,
    ): CaptureRequest {
        return camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
            addTarget(surface)
            set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
            set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
            set(CaptureRequest.FLASH_MODE, CameraMetadata.FLASH_MODE_TORCH)
            set(CaptureRequest.CONTROL_AE_LOCK, lockExposure)
            set(CaptureRequest.CONTROL_AWB_LOCK, lockExposure)
            set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, fpsRange)
            if (activeMinEv < activeMaxEv) {
                set(
                    CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION,
                    evComp.coerceIn(activeMinEv, activeMaxEv),
                )
            }
            if (activeSupportsAfOff) {
                set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_OFF)
                if (activeSupportsFocusDist) {
                    set(CaptureRequest.LENS_FOCUS_DISTANCE, 0.0f)
                }
            }
        }.build()
    }

    private fun updateRepeatingExposure(
        sessionId: Long,
        lockExposure: Boolean,
        evComp: Int,
        handler: Handler,
    ) {
        val session: CameraCaptureSession?
        val camera: CameraDevice?
        val surface: android.view.Surface?
        val fpsRange: Range<Int>
        synchronized(lock) {
            if (disposed || !capturing || sessionId != captureSessionId) {
                return
            }
            session = captureSession
            camera = cameraDevice
            surface = imageReader?.surface
            fpsRange = activeFpsRange
        }
        if (session == null || camera == null || surface == null) {
            return
        }
        runCatching {
            val req = buildPpgCaptureRequest(
                camera = camera,
                surface = surface,
                fpsRange = fpsRange,
                lockExposure = lockExposure,
                evComp = evComp,
            )
            session.setRepeatingRequest(req, null, handler)
        }
    }

    private fun evaluateAndSteerExposure(
        sessionId: Long,
        nowMs: Long,
        stats: RoiRgbStats,
        fingerCovering: Boolean,
        blownOutCover: Boolean,
        handler: Handler,
    ) {
        if (!aeLocked) {
            if (fingerCovering) {
                uncoveredSinceMs = 0L
                if ((blownOutCover || stats.saturatedRatio > 0.02 || stats.redMean > 228.0) &&
                    aeComp > activeMinEv
                ) {
                    val baseStep = maxOf(1, activeEvStep)
                    val step = if (stats.saturatedRatio > 0.40) baseStep * 2 else baseStep
                    aeComp = maxOf(activeMinEv, aeComp - step)
                    stableSinceMs = 0L
                    updateRepeatingExposure(sessionId, lockExposure = false, evComp = aeComp, handler = handler)
                } else if (stats.redMean < 105.0 && aeComp < 0) {
                    aeComp = minOf(0, aeComp + 1)
                    stableSinceMs = 0L
                    updateRepeatingExposure(sessionId, lockExposure = false, evComp = aeComp, handler = handler)
                } else if (!blownOutCover &&
                    stats.saturatedRatio <= 0.04 &&
                    stats.redMean in 60.0..238.0
                ) {
                    if (stableSinceMs == 0L) {
                        stableSinceMs = nowMs
                    }
                    if (nowMs - stableSinceMs >= AE_STABLE_LOCK_MS) {
                        aeLocked = true
                        lostFingerSinceMs = 0L
                        saturatedSinceMs = 0L
                        updateRepeatingExposure(sessionId, lockExposure = true, evComp = aeComp, handler = handler)
                    }
                } else {
                    stableSinceMs = 0L
                }
            } else {
                stableSinceMs = 0L
                if (aeComp != 0) {
                    if (uncoveredSinceMs == 0L) {
                        uncoveredSinceMs = nowMs
                    }
                    if (nowMs - uncoveredSinceMs >= AE_UNLOCK_LOST_MS) {
                        aeComp = 0
                        uncoveredSinceMs = 0L
                        updateRepeatingExposure(sessionId, lockExposure = false, evComp = 0, handler = handler)
                    }
                } else {
                    uncoveredSinceMs = 0L
                }
            }
        } else {
            if (!fingerCovering || stats.redMean < 45.0) {
                saturatedSinceMs = 0L
                if (lostFingerSinceMs == 0L) {
                    lostFingerSinceMs = nowMs
                }
                if (nowMs - lostFingerSinceMs >= AE_UNLOCK_LOST_MS) {
                    aeLocked = false
                    aeComp = 0
                    stableSinceMs = 0L
                    lostFingerSinceMs = 0L
                    uncoveredSinceMs = 0L
                    updateRepeatingExposure(sessionId, lockExposure = false, evComp = 0, handler = handler)
                }
            } else {
                lostFingerSinceMs = 0L
                if (stats.saturatedRatio > 0.15) {
                    if (saturatedSinceMs == 0L) {
                        saturatedSinceMs = nowMs
                    }
                    if (nowMs - saturatedSinceMs >= AE_UNLOCK_SAT_MS) {
                        aeLocked = false
                        if (aeComp > activeMinEv) {
                            val baseStep = maxOf(1, activeEvStep)
                            val step = if (stats.saturatedRatio > 0.40) baseStep * 2 else baseStep
                            aeComp = maxOf(activeMinEv, aeComp - step)
                        }
                        stableSinceMs = 0L
                        saturatedSinceMs = 0L
                        updateRepeatingExposure(sessionId, lockExposure = false, evComp = aeComp, handler = handler)
                    }
                } else {
                    saturatedSinceMs = 0L
                }
            }
        }
    }

    /**
     * Computes RGB channel means and red saturation ratio (`R >= 250.0`) over
     * the center `64x64` ROI in RAM from `YUV_420_888`.
     */
    private fun computeCenterRoiRgbStats(image: Image): RoiRgbStats? {
        val planes = image.planes
        if (planes.size < 3) return null
        val width = image.width
        val height = image.height
        if (width <= 0 || height <= 0) return null

        val roiWidth = minOf(ROI_SIZE, width)
        val roiHeight = minOf(ROI_SIZE, height)
        val startX = (width - roiWidth) / 2
        val startY = (height - roiHeight) / 2

        val yPlane = planes[0]
        val uPlane = planes[1]
        val vPlane = planes[2]
        val yBuf = yPlane.buffer
        val uBuf = uPlane.buffer
        val vBuf = vPlane.buffer
        val yRowStride = yPlane.rowStride
        val yPixelStride = yPlane.pixelStride
        val uRowStride = uPlane.rowStride
        val uPixelStride = uPlane.pixelStride
        val vRowStride = vPlane.rowStride
        val vPixelStride = vPlane.pixelStride
        val yLimit = yBuf.limit()
        val uLimit = uBuf.limit()
        val vLimit = vBuf.limit()

        var redSum = 0.0
        var greenSum = 0.0
        var blueSum = 0.0
        var saturatedCount = 0
        var pixelCount = 0

        for (y in startY until (startY + roiHeight)) {
            val yRowOffset = y * yRowStride
            val uRowOffset = (y shr 1) * uRowStride
            val vRowOffset = (y shr 1) * vRowStride
            for (x in startX until (startX + roiWidth)) {
                val yIdx = yRowOffset + x * yPixelStride
                val uIdx = uRowOffset + (x shr 1) * uPixelStride
                val vIdx = vRowOffset + (x shr 1) * vPixelStride
                if (yIdx >= yLimit || uIdx >= uLimit || vIdx >= vLimit) continue
                val yVal = yBuf.get(yIdx).toInt() and 0xFF
                val uDelta = (uBuf.get(uIdx).toInt() and 0xFF) - 128
                val vDelta = (vBuf.get(vIdx).toInt() and 0xFF) - 128

                var r = yVal + 1.402 * vDelta
                if (r < 0.0) r = 0.0 else if (r > 255.0) r = 255.0

                var g = yVal - 0.344136 * uDelta - 0.714136 * vDelta
                if (g < 0.0) g = 0.0 else if (g > 255.0) g = 255.0

                var b = yVal + 1.772 * uDelta
                if (b < 0.0) b = 0.0 else if (b > 255.0) b = 255.0

                redSum += r
                greenSum += g
                blueSum += b
                if (r >= SATURATION_THRESHOLD) {
                    saturatedCount++
                }
                pixelCount++
            }
        }

        if (pixelCount <= 0) return null
        val denom = pixelCount.toDouble()
        return RoiRgbStats(
            redMean = redSum / denom,
            greenMean = greenSum / denom,
            blueMean = blueSum / denom,
            saturatedRatio = saturatedCount.toDouble() / denom,
        )
    }

    /**
     * Samples a center-cropped square from the Y-plane ONLY (monochrome luma,
     * zero U/V chroma), downsampled to `64x64` and rotated upright according to
     * [orientationDeg] into [lumaScratch] in RAM.
     */
    private fun sampleCenterLuma(image: Image, orientationDeg: Int): Boolean {
        val planes = image.planes
        if (planes.isEmpty()) return false
        val width = image.width
        val height = image.height
        val side = minOf(width, height)
        if (side <= 0) return false

        val cropX = (width - side) / 2
        val cropY = (height - side) / 2
        val yPlane = planes[0]
        val yBuf = yPlane.buffer
        val yRowStride = yPlane.rowStride
        val yPixelStride = yPlane.pixelStride
        val yLimit = yBuf.limit()
        if (yRowStride <= 0 || yPixelStride <= 0 || yLimit <= 0) return false

        synchronized(lumaLock) {
            for (dy in 0 until LUMA_SIZE) {
                for (dx in 0 until LUMA_SIZE) {
                    val sxNorm: Int
                    val syNorm: Int
                    when (orientationDeg) {
                        0 -> {
                            sxNorm = dx
                            syNorm = dy
                        }
                        180 -> {
                            sxNorm = (LUMA_SIZE - 1) - dx
                            syNorm = (LUMA_SIZE - 1) - dy
                        }
                        270 -> {
                            sxNorm = (LUMA_SIZE - 1) - dy
                            syNorm = dx
                        }
                        else -> {
                            sxNorm = dy
                            syNorm = (LUMA_SIZE - 1) - dx
                        }
                    }
                    val srcX = (cropX + (sxNorm * side) / LUMA_SIZE).coerceIn(0, width - 1)
                    val srcY = (cropY + (syNorm * side) / LUMA_SIZE).coerceIn(0, height - 1)
                    val yIdx = srcY * yRowStride + srcX * yPixelStride
                    lumaScratch[dy * LUMA_SIZE + dx] =
                        if (yIdx in 0 until yLimit) yBuf.get(yIdx) else 0
                }
            }
        }
        return true
    }
}
