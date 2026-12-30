/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.sqrt

/**
 * Zero-permission Android tilt parallax stream on
 * `io.github.yui0818.periodiq/tilt_sensor`.
 *
 * Uses 3-tier hardware fallback:
 * 1. [Sensor.TYPE_GAME_ROTATION_VECTOR] (no magnetometer drift, zero permission)
 * 2. [Sensor.TYPE_ROTATION_VECTOR]
 * 3. [Sensor.TYPE_ACCELEROMETER]
 *
 * Strictly unregisters the hardware listener on `onCancel`, Activity `onStop`,
 * and `shutdown` so background sensor power draw is guaranteed zero (`V4-D12`).
 */
class TiltSensorHandler(
    context: Context,
    messenger: BinaryMessenger,
) : EventChannel.StreamHandler, SensorEventListener {

    companion object {
        const val CHANNEL_NAME = "io.github.yui0818.periodiq/tilt_sensor"
        private const val SAMPLING_PERIOD_US = 25_000 // 40 Hz max
        private const val MAX_TILT_RAD = 0.35f // ~20 degrees full deflection
        private const val BASELINE_ALPHA = 0.005f
        private const val SMOOTH_ALPHA = 0.22f
        private const val DEADZONE_DELTA = 0.010f
        private const val MIN_EMIT_INTERVAL_MS = 33L
    }

    private val sensorManager: SensorManager? =
        context.applicationContext.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val channel: EventChannel = EventChannel(messenger, CHANNEL_NAME)
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
    private val rotationMatrix = FloatArray(9)
    private val orientationAngles = FloatArray(3)

    private var eventSink: EventChannel.EventSink? = null
    private var activeSensor: Sensor? = null
    private var listeningRequested: Boolean = false
    private var directEnabled: Boolean = false
    private var hostForeground: Boolean = true
    private var listenerRegistered: Boolean = false

    var onTiltSample: ((Double, Double) -> Unit)? = null

    private var baselineInitialized: Boolean = false
    private var baselinePitch: Float = 0f
    private var baselineRoll: Float = 0f
    private var smoothX: Float = 0f
    private var smoothY: Float = 0f
    private var lastSentX: Float = 0f
    private var lastSentY: Float = 0f
    private var lastEmitElapsedMs: Long = 0L

    private val dispatchPending = AtomicBoolean(false)
    @Volatile
    private var pendingX: Double = 0.0
    @Volatile
    private var pendingY: Double = 0.0

    private val emitRunnable = Runnable {
        dispatchPending.set(false)
        if (!listenerRegistered) return@Runnable
        val x = pendingX
        val y = pendingY
        val sink = eventSink
        if (sink != null) {
            try {
                sink.success(doubleArrayOf(x, y))
            } catch (_: Throwable) {
                eventSink = null
                listeningRequested = false
                if (!directEnabled || onTiltSample == null) {
                    unregisterHardware()
                }
            }
        }
        if (directEnabled) {
            onTiltSample?.invoke(x, y)
        }
    }

    init {
        channel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        listeningRequested = true
        resetFilterState()
        syncRegistration()
    }

    override fun onCancel(arguments: Any?) {
        listeningRequested = false
        eventSink = null
        if (!directEnabled) {
            unregisterHardware()
            resetFilterState()
        } else {
            syncRegistration()
        }
    }

    fun setDirectEnabled(enabled: Boolean) {
        if (directEnabled == enabled) {
            return
        }
        directEnabled = enabled
        if (!directEnabled && !listeningRequested) {
            unregisterHardware()
            resetFilterState()
        } else {
            if (!listenerRegistered) {
                resetFilterState()
            }
            syncRegistration()
        }
    }

    fun onHostStart() {
        hostForeground = true
        syncRegistration()
    }

    fun onHostStop() {
        hostForeground = false
        unregisterHardware()
        resetFilterState()
    }

    fun shutdown() {
        listeningRequested = false
        directEnabled = false
        hostForeground = false
        eventSink = null
        onTiltSample = null
        unregisterHardware()
        channel.setStreamHandler(null)
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (event == null || !listenerRegistered) {
            return
        }
        if (eventSink == null && (!directEnabled || onTiltSample == null)) {
            return
        }
        val rawPitch: Float
        val rawRoll: Float
        when (event.sensor.type) {
            Sensor.TYPE_GAME_ROTATION_VECTOR,
            Sensor.TYPE_ROTATION_VECTOR,
            -> {
                SensorManager.getRotationMatrixFromVector(rotationMatrix, event.values)
                SensorManager.getOrientation(rotationMatrix, orientationAngles)
                rawPitch = orientationAngles[1]
                rawRoll = orientationAngles[2]
            }
            Sensor.TYPE_ACCELEROMETER -> {
                if (event.values.size < 3) return
                val gx = event.values[0]
                val gy = event.values[1]
                val gz = event.values[2]
                rawRoll = atan2(-gx, sqrt(gy * gy + gz * gz))
                rawPitch = atan2(gy, sqrt(gx * gx + gz * gz))
            }
            else -> return
        }

        if (!rawPitch.isFinite() || !rawRoll.isFinite()) {
            return
        }

        if (!baselineInitialized) {
            baselinePitch = rawPitch
            baselineRoll = rawRoll
            baselineInitialized = true
            return
        }

        // Slowly chase the user's resting hand posture so prolonged holding stays centered.
        baselinePitch += (rawPitch - baselinePitch) * BASELINE_ALPHA
        baselineRoll += (rawRoll - baselineRoll) * BASELINE_ALPHA

        val targetX = ((rawRoll - baselineRoll) / MAX_TILT_RAD).coerceIn(-1f, 1f)
        val targetY = ((rawPitch - baselinePitch) / MAX_TILT_RAD).coerceIn(-1f, 1f)

        smoothX += (targetX - smoothX) * SMOOTH_ALPHA
        smoothY += (targetY - smoothY) * SMOOTH_ALPHA

        if (abs(smoothX - lastSentX) < DEADZONE_DELTA &&
            abs(smoothY - lastSentY) < DEADZONE_DELTA
        ) {
            return
        }

        val nowMs = SystemClock.elapsedRealtime()
        if (nowMs - lastEmitElapsedMs < MIN_EMIT_INTERVAL_MS) {
            return
        }

        lastEmitElapsedMs = nowMs
        lastSentX = smoothX
        lastSentY = smoothY
        val sink = eventSink
        val directCb = if (directEnabled) onTiltSample else null
        if (sink == null && directCb == null) return
        pendingX = smoothX.toDouble()
        pendingY = smoothY.toDouble()
        if (dispatchPending.compareAndSet(false, true)) {
            mainHandler.post(emitRunnable)
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
        // No-op: orientation tilt parallax does not require magnetometer calibration prompts.
    }

    private fun syncRegistration() {
        val wantsSensor = (listeningRequested && eventSink != null) || (directEnabled && onTiltSample != null)
        if (!wantsSensor || !hostForeground) {
            unregisterHardware()
            return
        }
        if (listenerRegistered) {
            return
        }
        val mgr = sensorManager ?: return
        val sensorTiers = intArrayOf(
            Sensor.TYPE_GAME_ROTATION_VECTOR,
            Sensor.TYPE_ROTATION_VECTOR,
            Sensor.TYPE_ACCELEROMETER,
        )
        for (sensorType in sensorTiers) {
            val candidate = mgr.getDefaultSensor(sensorType) ?: continue
            val registered = try {
                mgr.registerListener(this, candidate, SAMPLING_PERIOD_US)
            } catch (_: Throwable) {
                false
            }
            if (registered) {
                activeSensor = candidate
                listenerRegistered = true
                return
            }
        }
        activeSensor = null
        listenerRegistered = false
    }

    private fun unregisterHardware() {
        mainHandler.removeCallbacks(emitRunnable)
        dispatchPending.set(false)
        if (listenerRegistered) {
            sensorManager?.unregisterListener(this)
            listenerRegistered = false
        }
        activeSensor = null
    }

    private fun resetFilterState() {
        baselineInitialized = false
        baselinePitch = 0f
        baselineRoll = 0f
        smoothX = 0f
        smoothY = 0f
        lastSentX = 0f
        lastSentY = 0f
        lastEmitElapsedMs = 0L
        pendingX = 0.0
        pendingY = 0.0
    }
}
