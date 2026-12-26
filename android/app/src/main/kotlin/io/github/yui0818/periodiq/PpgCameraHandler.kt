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
        private const val AE_SETTLE_LOCK_MS = 1_500L
        private const val DEFAULT_DURATION_SEC = 30
        private const val ROI_SIZE = 64
        private const val SATURATION_THRESHOLD = 254.0
        private const val LUMA_SIZE = 32
        private const val LUMA_PREVIEW_INTERVAL_MS = 90L
    }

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
    private var aeLockRunnable: Runnable? = null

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

                    val stats = computeCenterRoiRedStats(image) ?: return@setOnImageAvailableListener
                    val nowMs = SystemClock.elapsedRealtime()
                    val elapsedMs = (nowMs - captureStartMs).coerceAtLeast(0L)
                    var lumaB64: String? = null
                    if (nowMs - lastLumaEmitMs >= LUMA_PREVIEW_INTERVAL_MS) {
                        if (sampleCenterLuma32x32(image, sensorOrientationDeg)) {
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
                    val payload = HashMap<String, Any>(if (lumaB64 != null) 6 else 4).apply {
                        put("timestampMs", nowMs)
                        put("redMean", stats.first)
                        put("saturatedRatio", stats.second)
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
                    val warmupRequest = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                        addTarget(surface)
                        set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
                        set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
                        set(CaptureRequest.FLASH_MODE, CameraMetadata.FLASH_MODE_TORCH)
                        set(CaptureRequest.CONTROL_AE_LOCK, false)
                        set(CaptureRequest.CONTROL_AWB_LOCK, false)
                        set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, fpsRange)
                    }.build()
                    session.setRepeatingRequest(warmupRequest, null, handler)

                    val lockTask = Runnable {
                        val stillActive = synchronized(lock) {
                            !disposed && capturing && sessionId == captureSessionId && captureSession === session
                        }
                        if (!stillActive) return@Runnable
                        runCatching {
                            val lockedRequest = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                                addTarget(surface)
                                set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
                                set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
                                set(CaptureRequest.FLASH_MODE, CameraMetadata.FLASH_MODE_TORCH)
                                set(CaptureRequest.CONTROL_AE_LOCK, true)
                                set(CaptureRequest.CONTROL_AWB_LOCK, true)
                                set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, fpsRange)
                            }.build()
                            session.setRepeatingRequest(lockedRequest, null, handler)
                        }
                    }
                    synchronized(lock) {
                        aeLockRunnable = lockTask
                    }
                    handler.postDelayed(lockTask, AE_SETTLE_LOCK_MS)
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
        val oldAeLockTask: Runnable?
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
            oldAeLockTask = aeLockRunnable
            sink = eventSink

            captureSession = null
            cameraDevice = null
            imageReader = null
            cameraThread = null
            cameraHandler = null
            durationStopRunnable = null
            thermalCutoffRunnable = null
            aeLockRunnable = null
        }

        if (oldAeLockTask != null && oldHandler != null) {
            oldHandler.removeCallbacks(oldAeLockTask)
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

    /**
     * Computes red-channel mean and saturation ratio (`R >= 254.0`) over the
     * center `64x64` ROI in RAM using `R = clamp(Y + 1.402 * (V - 128), 0, 255)`.
     */
    private fun computeCenterRoiRedStats(image: Image): Pair<Double, Double>? {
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
        val vPlane = planes[2]
        val yBuf = yPlane.buffer
        val vBuf = vPlane.buffer
        val yRowStride = yPlane.rowStride
        val yPixelStride = yPlane.pixelStride
        val vRowStride = vPlane.rowStride
        val vPixelStride = vPlane.pixelStride
        val yLimit = yBuf.limit()
        val vLimit = vBuf.limit()

        var redSum = 0.0
        var saturatedCount = 0
        var pixelCount = 0

        for (y in startY until (startY + roiHeight)) {
            val yRowOffset = y * yRowStride
            val vRowOffset = (y shr 1) * vRowStride
            for (x in startX until (startX + roiWidth)) {
                val yIdx = yRowOffset + x * yPixelStride
                val vIdx = vRowOffset + (x shr 1) * vPixelStride
                if (yIdx >= yLimit || vIdx >= vLimit) continue
                val yVal = yBuf.get(yIdx).toInt() and 0xFF
                val vVal = vBuf.get(vIdx).toInt() and 0xFF
                var r = yVal + 1.402 * (vVal - 128)
                if (r < 0.0) {
                    r = 0.0
                } else if (r > 255.0) {
                    r = 255.0
                }
                redSum += r
                if (r >= SATURATION_THRESHOLD) {
                    saturatedCount++
                }
                pixelCount++
            }
        }

        if (pixelCount <= 0) return null
        return Pair(
            redSum / pixelCount.toDouble(),
            saturatedCount.toDouble() / pixelCount.toDouble(),
        )
    }

    /**
     * Samples a center-cropped square from the Y-plane ONLY (monochrome luma,
     * zero U/V chroma), downsampled to `32x32` and rotated upright according to
     * [orientationDeg] into [lumaScratch] in RAM.
     */
    private fun sampleCenterLuma32x32(image: Image, orientationDeg: Int): Boolean {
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
