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
import android.hardware.display.DisplayManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Display
import android.view.Surface
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.sqrt
import kotlin.math.tanh

/**
 * Pure Kotlin gimbal-lock-free tilt math and dt-normalized filtering kernel.
 * Zero Android framework imports so it is directly testable on the JVM.
 */
object TiltSensorMath {
    const val ROTATION_0 = 0
    const val ROTATION_90 = 1
    const val ROTATION_180 = 2
    const val ROTATION_270 = 3

    const val MAX_TILT_RAD = 0.28f // ~16 degrees soft saturation
    const val BASELINE_TAU_SEC = 7.5f
    const val SMOOTH_TAU_SEC = 0.060f
    const val WARMUP_SETTLE_SEC = 0.15f
    const val WARMUP_RAMP_SEC = 0.35f
    const val WARMUP_BASELINE_TAU_SEC = 0.12f
    const val MAX_SLEW_PER_SEC = 3.2f
    const val ACCEL_LPF_TAU_SEC = 0.12f
    const val DEADZONE_DELTA = 0.008f
    const val ACCEL_DEADZONE_DELTA = 0.014f
    const val MIN_EMIT_INTERVAL_MS = 16L

    // Android SDK Sensor.TYPE_* integer constants (kept pure Kotlin for JVM tests).
    const val SENSOR_TYPE_ACCELEROMETER = 1
    const val SENSOR_TYPE_ROTATION_VECTOR = 11
    const val SENSOR_TYPE_GAME_ROTATION_VECTOR = 15

    const val WATCHDOG_TIMEOUT_MS = 650L
    const val MAX_CONSECUTIVE_INVALID = 6

    val DEFAULT_SENSOR_TIERS = intArrayOf(
        SENSOR_TYPE_GAME_ROTATION_VECTOR,
        SENSOR_TYPE_ROTATION_VECTOR,
        SENSOR_TYPE_ACCELEROMETER,
    )

    fun isValidRotationVector(values: FloatArray?): Boolean =
        values != null && values.size >= 3

    fun isValidQuaternion(q: FloatArray): Boolean {
        if (q.size < 4) return false
        for (i in 0..3) {
            if (!q[i].isFinite()) return false
        }
        val normSq = q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]
        return normSq.isFinite() && normSq >= 1e-6f
    }

    fun isValidAccel(values: FloatArray?): Boolean {
        if (values == null || values.size < 3) return false
        for (i in 0..2) {
            if (!values[i].isFinite()) return false
        }
        val normSq = values[0] * values[0] + values[1] * values[1] + values[2] * values[2]
        return normSq.isFinite() && normSq >= 1e-6f
    }

    fun dtAlpha(dtSec: Float, tauSec: Float): Float {
        if (!dtSec.isFinite() || dtSec <= 0f || !tauSec.isFinite() || tauSec <= 0f) {
            return 1f
        }
        return (1.0 - exp((-dtSec / tauSec).toDouble())).toFloat().coerceIn(0f, 1f)
    }

    fun normalizeVec(v: FloatArray, minNorm: Float = 1e-6f): Boolean {
        if (v.size < 3) return false
        val n = sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
        if (!n.isFinite() || n < minNorm) return false
        val inv = 1f / n
        v[0] *= inv
        v[1] *= inv
        v[2] *= inv
        return true
    }

    fun normalizeQuat(q: FloatArray): Boolean {
        if (q.size < 4) return false
        val n = sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3])
        if (!n.isFinite() || n < 1e-6f) return false
        val inv = 1f / n
        q[0] *= inv
        q[1] *= inv
        q[2] *= inv
        q[3] *= inv
        return true
    }

    /**
     * Shortest-arc NLERP pulling `qRef` toward `qCur` with dot-product sign guard.
     * Both quaternions are laid out as `[w, x, y, z]`.
     */
    fun nlerpQuat(qRef: FloatArray, qCur: FloatArray, alpha: Float): Boolean {
        if (qRef.size < 4 || qCur.size < 4) return false
        val a = alpha.coerceIn(0f, 1f)
        val dot = qRef[0] * qCur[0] + qRef[1] * qCur[1] + qRef[2] * qCur[2] + qRef[3] * qCur[3]
        val sign = if (dot < 0f) -1f else 1f
        qRef[0] += (sign * qCur[0] - qRef[0]) * a
        qRef[1] += (sign * qCur[1] - qRef[1]) * a
        qRef[2] += (sign * qCur[2] - qRef[2]) * a
        qRef[3] += (sign * qCur[3] - qRef[3]) * a
        return normalizeQuat(qRef)
    }

    /**
     * Computes relative rotation vector `(wx, wy) = (2 * qRel.x, 2 * qRel.y)`
     * from `qRel = conj(qRef) ⊗ qCur` with `qRel.w >= 0` (double-cover safe).
     * Immune to Euler gimbal lock and `±π` wraparound at every holding angle.
     */
    fun computeRelativeTilt(qRef: FloatArray, qCur: FloatArray, out: FloatArray): Boolean {
        if (qRef.size < 4 || qCur.size < 4 || out.size < 2) return false
        val r0 = qRef[0]
        val r1 = qRef[1]
        val r2 = qRef[2]
        val r3 = qRef[3]
        val c0 = qCur[0]
        val c1 = qCur[1]
        val c2 = qCur[2]
        val c3 = qCur[3]
        var rw = r0 * c0 + r1 * c1 + r2 * c2 + r3 * c3
        var rx = r0 * c1 - r1 * c0 - r2 * c3 + r3 * c2
        var ry = r0 * c2 + r1 * c3 - r2 * c0 - r3 * c1
        if (rw < 0f) {
            rx = -rx
            ry = -ry
        }
        val wx = 2f * rx
        val wy = 2f * ry
        if (!wx.isFinite() || !wy.isFinite()) return false
        out[0] = wx
        out[1] = wy
        return true
    }

    /**
     * Computes relative rotation vector `(wx, wy)` from normalized gravity vectors
     * via `uCur × uRef`, matching [computeRelativeTilt] sign parity identically
     * across Android's right-handed device frame (proper acceleration gravity).
     */
    fun computeAccelRelativeTilt(uRef: FloatArray, uCur: FloatArray, out: FloatArray): Boolean {
        if (uRef.size < 3 || uCur.size < 3 || out.size < 2) return false
        val wx = uCur[1] * uRef[2] - uCur[2] * uRef[1]
        val wy = uCur[2] * uRef[0] - uCur[0] * uRef[2]
        if (!wx.isFinite() || !wy.isFinite()) return false
        out[0] = wx
        out[1] = wy
        return true
    }

    /**
     * Remaps device-frame rotation vector `(wx, wy)` into display-frame tilt `(dx, dy)`
     * matching `Surface.ROTATION_*` CCW conventions.
     */
    fun remapDisplayRotation(wx: Float, wy: Float, rotation: Int, out: FloatArray) {
        when (rotation) {
            ROTATION_90 -> {
                out[0] = wx
                out[1] = wy
            }
            ROTATION_180 -> {
                out[0] = -wy
                out[1] = wx
            }
            ROTATION_270 -> {
                out[0] = -wx
                out[1] = -wy
            }
            else -> {
                out[0] = wy
                out[1] = -wx
            }
        }
    }

    fun softSaturate(angleRad: Float, maxTiltRad: Float = MAX_TILT_RAD): Float {
        if (!angleRad.isFinite() || !maxTiltRad.isFinite() || maxTiltRad <= 0f) return 0f
        return tanh((angleRad / maxTiltRad).toDouble()).toFloat().coerceIn(-1f, 1f)
    }
}

/**
 * Stateful dt-normalized tilt filter shared by [TiltSensorHandler] and JVM unit tests.
 */
class TiltFilterEngine(
    private val warmupSettleSec: Float = TiltSensorMath.WARMUP_SETTLE_SEC,
    private val warmupRampSec: Float = TiltSensorMath.WARMUP_RAMP_SEC,
) {
    private val qRef = FloatArray(4)
    private val uLpf = FloatArray(3)
    private val uCur = FloatArray(3)
    private val uRef = FloatArray(3)
    private val relBuf = FloatArray(2)
    private val dispBuf = FloatArray(2)

    private var quatBaselineReady = false
    private var accelBaselineReady = false
    private var lastDisplayRotation = -1
    private var lastTimestampNs = 0L
    private var elapsedWarmupSec = 0f

    var smoothX: Float = 0f
        private set
    var smoothY: Float = 0f
        private set
    private var lastSentX: Float = 0f
    private var lastSentY: Float = 0f
    private var lastEmitElapsedMs: Long = 0L

    fun reset() {
        quatBaselineReady = false
        accelBaselineReady = false
        lastDisplayRotation = -1
        lastTimestampNs = 0L
        elapsedWarmupSec = 0f
        smoothX = 0f
        smoothY = 0f
        lastSentX = 0f
        lastSentY = 0f
        lastEmitElapsedMs = 0L
    }

    private fun computeDtSec(timestampNs: Long): Float {
        val prev = lastTimestampNs
        lastTimestampNs = timestampNs
        if (prev <= 0L || timestampNs <= prev) return 0.025f
        return ((timestampNs - prev) * 1e-9).toFloat().coerceIn(0.002f, 0.25f)
    }

    private fun handleRotationChange(rotation: Int) {
        if (lastDisplayRotation != rotation) {
            quatBaselineReady = false
            accelBaselineReady = false
            lastDisplayRotation = rotation
            elapsedWarmupSec = 0f
            smoothX = 0f
            smoothY = 0f
            lastSentX = 0f
            lastSentY = 0f
            lastEmitElapsedMs = 0L
        }
    }

    private fun baselineTauSec(): Float =
        if (elapsedWarmupSec < warmupSettleSec) {
            TiltSensorMath.WARMUP_BASELINE_TAU_SEC
        } else {
            TiltSensorMath.BASELINE_TAU_SEC
        }

    fun processQuaternion(
        qInput: FloatArray,
        timestampNs: Long,
        rotation: Int,
        nowElapsedMs: Long,
        outXY: FloatArray,
    ): Boolean {
        val qCur = floatArrayOf(qInput[0], qInput[1], qInput[2], qInput[3])
        if (!TiltSensorMath.normalizeQuat(qCur)) return false
        handleRotationChange(rotation)
        val dt = computeDtSec(timestampNs)
        if (!quatBaselineReady) {
            qRef[0] = qCur[0]
            qRef[1] = qCur[1]
            qRef[2] = qCur[2]
            qRef[3] = qCur[3]
            quatBaselineReady = true
            accelBaselineReady = false
            elapsedWarmupSec = 0f
            return false
        }
        elapsedWarmupSec += dt
        val baseAlpha = TiltSensorMath.dtAlpha(dt, baselineTauSec())
        if (!TiltSensorMath.nlerpQuat(qRef, qCur, baseAlpha)) return false
        if (elapsedWarmupSec < warmupSettleSec) {
            smoothX = 0f
            smoothY = 0f
            lastSentX = 0f
            lastSentY = 0f
            return false
        }
        if (!TiltSensorMath.computeRelativeTilt(qRef, qCur, relBuf)) return false
        return finishSample(relBuf[0], relBuf[1], dt, rotation, nowElapsedMs, outXY)
    }

    fun processAccelerometer(
        ax: Float,
        ay: Float,
        az: Float,
        timestampNs: Long,
        rotation: Int,
        nowElapsedMs: Long,
        outXY: FloatArray,
    ): Boolean {
        if (!ax.isFinite() || !ay.isFinite() || !az.isFinite()) return false
        handleRotationChange(rotation)
        val dt = computeDtSec(timestampNs)
        if (!accelBaselineReady) {
            uLpf[0] = ax
            uLpf[1] = ay
            uLpf[2] = az
            uRef[0] = ax
            uRef[1] = ay
            uRef[2] = az
            if (!TiltSensorMath.normalizeVec(uRef, minNorm = 1e-3f)) return false
            accelBaselineReady = true
            quatBaselineReady = false
            elapsedWarmupSec = 0f
            return false
        }
        elapsedWarmupSec += dt
        val lpfAlpha = TiltSensorMath.dtAlpha(dt, TiltSensorMath.ACCEL_LPF_TAU_SEC)
        uLpf[0] += (ax - uLpf[0]) * lpfAlpha
        uLpf[1] += (ay - uLpf[1]) * lpfAlpha
        uLpf[2] += (az - uLpf[2]) * lpfAlpha
        uCur[0] = uLpf[0]
        uCur[1] = uLpf[1]
        uCur[2] = uLpf[2]
        if (!TiltSensorMath.normalizeVec(uCur, minNorm = 1e-3f)) return false

        val baseAlpha = TiltSensorMath.dtAlpha(dt, baselineTauSec())
        uRef[0] += (uCur[0] - uRef[0]) * baseAlpha
        uRef[1] += (uCur[1] - uRef[1]) * baseAlpha
        uRef[2] += (uCur[2] - uRef[2]) * baseAlpha
        if (!TiltSensorMath.normalizeVec(uRef, minNorm = 1e-3f)) return false

        if (elapsedWarmupSec < warmupSettleSec) {
            smoothX = 0f
            smoothY = 0f
            lastSentX = 0f
            lastSentY = 0f
            return false
        }
        if (!TiltSensorMath.computeAccelRelativeTilt(uRef, uCur, relBuf)) return false
        return finishSample(
            relBuf[0],
            relBuf[1],
            dt,
            rotation,
            nowElapsedMs,
            outXY,
            TiltSensorMath.ACCEL_DEADZONE_DELTA,
        )
    }

    private fun finishSample(
        wx: Float,
        wy: Float,
        dt: Float,
        rotation: Int,
        nowElapsedMs: Long,
        outXY: FloatArray,
        deadzoneDelta: Float = TiltSensorMath.DEADZONE_DELTA,
    ): Boolean {
        TiltSensorMath.remapDisplayRotation(wx, wy, rotation, dispBuf)
        val gain = if (warmupRampSec > 0f && elapsedWarmupSec < warmupSettleSec + warmupRampSec) {
            val u = ((elapsedWarmupSec - warmupSettleSec) / warmupRampSec).coerceIn(0f, 1f)
            (0.5 - 0.5 * cos(PI * u.toDouble())).toFloat()
        } else {
            1f
        }
        val targetX = TiltSensorMath.softSaturate(dispBuf[0]) * gain
        val targetY = TiltSensorMath.softSaturate(dispBuf[1]) * gain
        val smoothAlpha = TiltSensorMath.dtAlpha(dt, TiltSensorMath.SMOOTH_TAU_SEC)
        val nextX = smoothX + (targetX - smoothX) * smoothAlpha
        val nextY = smoothY + (targetY - smoothY) * smoothAlpha
        val maxStep = TiltSensorMath.MAX_SLEW_PER_SEC * dt
        smoothX += (nextX - smoothX).coerceIn(-maxStep, maxStep)
        smoothY += (nextY - smoothY).coerceIn(-maxStep, maxStep)
        if (abs(smoothX - lastSentX) < deadzoneDelta &&
            abs(smoothY - lastSentY) < deadzoneDelta
        ) {
            return false
        }
        if (lastEmitElapsedMs > 0L &&
            nowElapsedMs - lastEmitElapsedMs < TiltSensorMath.MIN_EMIT_INTERVAL_MS
        ) {
            return false
        }
        lastEmitElapsedMs = nowElapsedMs
        lastSentX = smoothX
        lastSentY = smoothY
        outXY[0] = smoothX
        outXY[1] = smoothY
        return true
    }
}

/**
 * Pure Kotlin session-scoped sensor tier selector with first-valid-event watchdog
 * and dead-tier blacklist (persists across OFF->ON toggles so broken virtual sensors
 * are never re-selected in the same session).
 */
class TiltSensorTierSelector(
    private val tiers: IntArray = TiltSensorMath.DEFAULT_SENSOR_TIERS,
    private val watchdogTimeoutMs: Long = TiltSensorMath.WATCHDOG_TIMEOUT_MS,
    private val maxConsecutiveInvalid: Int = TiltSensorMath.MAX_CONSECUTIVE_INVALID,
) {
    private val blacklistedTiers = mutableSetOf<Int>()

    var activeTier: Int? = null
        private set
    var registeredAtMs: Long = 0L
        private set
    var validSampleCount: Int = 0
        private set
    var consecutiveInvalidCount: Int = 0
        private set

    fun hasAvailableTier(availableTiers: Set<Int>): Boolean =
        selectNextTier(availableTiers) != null

    fun selectNextTier(availableTiers: Set<Int>): Int? {
        for (tier in tiers) {
            if (tier in availableTiers && tier !in blacklistedTiers) {
                return tier
            }
        }
        return null
    }

    fun isBlacklisted(tier: Int): Boolean = tier in blacklistedTiers

    fun onTierRegistered(tier: Int, nowMs: Long) {
        activeTier = tier
        registeredAtMs = nowMs
        validSampleCount = 0
        consecutiveInvalidCount = 0
    }

    fun onTierCleared() {
        activeTier = null
        registeredAtMs = 0L
        validSampleCount = 0
        consecutiveInvalidCount = 0
    }

    fun blacklistTier(tier: Int) {
        blacklistedTiers.add(tier)
        if (activeTier == tier) {
            onTierCleared()
        }
    }

    /**
     * Records a raw sensor callback sample validity.
     * Returns `true` when the active tier emitted [maxConsecutiveInvalid] invalid samples
     * before ever delivering a valid one, signaling caller to blacklist & fall back.
     */
    fun recordRawSample(tier: Int, valid: Boolean): Boolean {
        if (activeTier != tier) return false
        if (valid) {
            validSampleCount += 1
            consecutiveInvalidCount = 0
            return false
        }
        consecutiveInvalidCount += 1
        return validSampleCount == 0 && consecutiveInvalidCount >= maxConsecutiveInvalid
    }

    /**
     * Returns `true` if the active tier has delivered zero valid samples for at least
     * [watchdogTimeoutMs], signaling caller to blacklist & fall back to the next tier.
     */
    fun checkWatchdog(nowMs: Long): Boolean {
        val tier = activeTier ?: return false
        if (validSampleCount > 0) return false
        val elapsed = nowMs - registeredAtMs
        return tier !in blacklistedTiers && elapsed >= watchdogTimeoutMs
    }

    fun clearAllBlacklists() {
        blacklistedTiers.clear()
        onTierCleared()
    }
}

/**
 * Zero-permission Android tilt parallax stream on
 * `io.github.yui0818.periodiq/tilt_sensor`.
 *
 * Uses 3-tier hardware fallback:
 * 1. [Sensor.TYPE_GAME_ROTATION_VECTOR] (no magnetometer drift, zero permission)
 * 2. [Sensor.TYPE_ROTATION_VECTOR]
 * 3. [Sensor.TYPE_ACCELEROMETER]
 *
 * Strictly unregisters the hardware listener on `onCancel`, Activity `onPause`/`onStop`,
 * and `shutdown` so background sensor power draw is guaranteed zero (`V4-D12`).
 */
class TiltSensorHandler(
    context: Context,
    messenger: BinaryMessenger,
    private val displayRotationProvider: () -> Int = {
        defaultDisplayRotation(context.applicationContext)
    },
) : EventChannel.StreamHandler, SensorEventListener {

    companion object {
        private const val TAG = "PIQ_TILT"
        const val CHANNEL_NAME = "io.github.yui0818.periodiq/tilt_sensor"
        private const val SAMPLING_PERIOD_US = 16_667 // ~60 Hz max

        private fun defaultDisplayRotation(appContext: Context): Int {
            val dm = appContext.getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
            return dm?.getDisplay(Display.DEFAULT_DISPLAY)?.rotation ?: Surface.ROTATION_0
        }

        private fun tierName(type: Int): String = when (type) {
            Sensor.TYPE_GAME_ROTATION_VECTOR -> "GAME_ROTATION_VECTOR"
            Sensor.TYPE_ROTATION_VECTOR -> "ROTATION_VECTOR"
            Sensor.TYPE_ACCELEROMETER -> "ACCELEROMETER"
            else -> "TYPE_$type"
        }
    }

    private val sensorManager: SensorManager? =
        context.applicationContext.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val channel: EventChannel = EventChannel(messenger, CHANNEL_NAME)
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
    private val filterEngine = TiltFilterEngine()
    private val tierSelector = TiltSensorTierSelector()
    private val quatScratch = FloatArray(4)
    private val outScratch = FloatArray(2)

    private var eventSink: EventChannel.EventSink? = null
    private var activeSensor: Sensor? = null
    private var listeningRequested: Boolean = false
    private var directEnabled: Boolean = false
    // AND-006: default false until onHostStart() runs in Activity onResume().
    private var hostForeground: Boolean = false
    private var listenerRegistered: Boolean = false
    private var firstValidLogged: Boolean = false

    private val watchdogRunnable = Runnable {
        if (!listenerRegistered) return@Runnable
        val tier = tierSelector.activeTier ?: return@Runnable
        if (!tierSelector.checkWatchdog(SystemClock.elapsedRealtime())) return@Runnable
        Log.w(TAG, "watchdog_timeout tier=${tierName(tier)} sensor=${activeSensor?.name ?: "unknown"}")
        blacklistAndCascade(tier, "watchdog_timeout")
    }

    var onTiltSample: ((Double, Double) -> Unit)? = null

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
        filterEngine.reset()
        syncRegistration()
    }

    override fun onCancel(arguments: Any?) {
        listeningRequested = false
        eventSink = null
        if (!directEnabled) {
            unregisterHardware()
            filterEngine.reset()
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
            filterEngine.reset()
        } else {
            if (!listenerRegistered) {
                filterEngine.reset()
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
        filterEngine.reset()
    }

    /**
     * Returns `true` only when at least one non-blacklisted fallback sensor tier
     * exists on this Android device.
     */
    fun hasAnyTiltSensor(): Boolean {
        val mgr = sensorManager ?: return false
        return tierSelector.hasAvailableTier(availableSensorTiers(mgr))
    }

    fun shutdown() {
        listeningRequested = false
        directEnabled = false
        hostForeground = false
        eventSink = null
        onTiltSample = null
        unregisterHardware()
        tierSelector.clearAllBlacklists()
        channel.setStreamHandler(null)
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (event == null || !listenerRegistered) {
            return
        }
        if (eventSink == null && (!directEnabled || onTiltSample == null)) {
            return
        }
        val sensorType = event.sensor.type
        if (sensorType != tierSelector.activeTier) {
            return
        }
        val rotation = runCatching { displayRotationProvider() }.getOrDefault(Surface.ROTATION_0)
        val nowMs = SystemClock.elapsedRealtime()

        val rawValid: Boolean
        val emitted: Boolean
        when (sensorType) {
            Sensor.TYPE_GAME_ROTATION_VECTOR,
            Sensor.TYPE_ROTATION_VECTOR,
            -> {
                val values = event.values
                if (TiltSensorMath.isValidRotationVector(values)) {
                    SensorManager.getQuaternionFromVector(quatScratch, values)
                    rawValid = TiltSensorMath.isValidQuaternion(quatScratch)
                    emitted = if (rawValid) {
                        filterEngine.processQuaternion(quatScratch, event.timestamp, rotation, nowMs, outScratch)
                    } else {
                        false
                    }
                } else {
                    rawValid = false
                    emitted = false
                }
            }
            Sensor.TYPE_ACCELEROMETER -> {
                rawValid = TiltSensorMath.isValidAccel(event.values)
                emitted = if (rawValid) {
                    filterEngine.processAccelerometer(
                        event.values[0],
                        event.values[1],
                        event.values[2],
                        event.timestamp,
                        rotation,
                        nowMs,
                        outScratch,
                    )
                } else {
                    false
                }
            }
            else -> return
        }

        val shouldFallback = tierSelector.recordRawSample(sensorType, rawValid)
        if (shouldFallback) {
            Log.w(TAG, "invalid_samples tier=${tierName(sensorType)} sensor=${event.sensor.name}")
            blacklistAndCascade(sensorType, "consecutive_invalid")
            return
        }
        if (rawValid && !firstValidLogged) {
            firstValidLogged = true
            mainHandler.removeCallbacks(watchdogRunnable)
            Log.i(TAG, "first_valid_sample tier=${tierName(sensorType)} name=${event.sensor.name}")
        }
        if (!emitted) return

        val sink = eventSink
        val directCb = if (directEnabled) onTiltSample else null
        if (sink == null && directCb == null) return
        pendingX = outScratch[0].toDouble()
        pendingY = outScratch[1].toDouble()
        if (dispatchPending.compareAndSet(false, true)) {
            mainHandler.post(emitRunnable)
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
        // No-op: orientation tilt parallax does not require magnetometer calibration prompts.
    }

    private fun availableSensorTiers(mgr: SensorManager): Set<Int> {
        val available = mutableSetOf<Int>()
        for (sensorType in TiltSensorMath.DEFAULT_SENSOR_TIERS) {
            if (mgr.getDefaultSensor(sensorType) != null) {
                available.add(sensorType)
            }
        }
        return available
    }

    private fun blacklistAndCascade(deadTier: Int, reason: String) {
        unregisterHardware()
        tierSelector.blacklistTier(deadTier)
        filterEngine.reset()
        Log.w(TAG, "tier_blacklisted tier=${tierName(deadTier)} reason=$reason")
        syncRegistration()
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
        val available = availableSensorTiers(mgr)
        while (true) {
            val nextTier = tierSelector.selectNextTier(available)
            if (nextTier == null) {
                activeSensor = null
                listenerRegistered = false
                Log.w(TAG, "no_usable_tier available=$available")
                return
            }
            val candidate = mgr.getDefaultSensor(nextTier)
            if (candidate == null) {
                tierSelector.blacklistTier(nextTier)
                continue
            }
            firstValidLogged = false
            tierSelector.onTierRegistered(nextTier, SystemClock.elapsedRealtime())
            val registered = try {
                // AND-006: explicitly bind mainHandler so single-thread state ownership is guaranteed.
                mgr.registerListener(this, candidate, SAMPLING_PERIOD_US, 0, mainHandler)
            } catch (_: Throwable) {
                false
            }
            if (registered) {
                activeSensor = candidate
                listenerRegistered = true
                mainHandler.removeCallbacks(watchdogRunnable)
                mainHandler.postDelayed(watchdogRunnable, TiltSensorMath.WATCHDOG_TIMEOUT_MS)
                Log.i(
                    TAG,
                    "registered tier=${tierName(nextTier)} name=${candidate.name} vendor=${candidate.vendor}",
                )
                return
            }
            Log.w(TAG, "register_failed tier=${tierName(nextTier)} name=${candidate.name}")
            tierSelector.blacklistTier(nextTier)
        }
    }

    private fun unregisterHardware() {
        mainHandler.removeCallbacks(watchdogRunnable)
        mainHandler.removeCallbacks(emitRunnable)
        dispatchPending.set(false)
        firstValidLogged = false
        tierSelector.onTierCleared()
        if (listenerRegistered) {
            sensorManager?.unregisterListener(this)
            listenerRegistered = false
        }
        activeSensor = null
    }
}
