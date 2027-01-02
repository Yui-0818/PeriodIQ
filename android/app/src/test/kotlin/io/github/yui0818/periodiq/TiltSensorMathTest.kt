/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TiltSensorMathTest {
    private fun quatFromAxisAngle(ax: Float, ay: Float, az: Float, angleRad: Float): FloatArray {
        val half = angleRad * 0.5f
        val s = sin(half)
        val q = floatArrayOf(cos(half), ax * s, ay * s, az * s)
        assertTrue(TiltSensorMath.normalizeQuat(q))
        return q
    }

    private fun quatMul(a: FloatArray, b: FloatArray): FloatArray = floatArrayOf(
        a[0] * b[0] - a[1] * b[1] - a[2] * b[2] - a[3] * b[3],
        a[0] * b[1] + a[1] * b[0] + a[2] * b[3] - a[3] * b[2],
        a[0] * b[2] - a[1] * b[3] + a[2] * b[0] + a[3] * b[1],
        a[0] * b[3] + a[1] * b[2] - a[2] * b[1] + a[3] * b[0],
    )

    // World-up (0, 0, 1) transformed into device frame by conj(q) * (0,0,1) * q
    private fun gravityInDeviceFrame(q: FloatArray): FloatArray {
        val conj = floatArrayOf(q[0], -q[1], -q[2], -q[3])
        val up = floatArrayOf(0f, 0f, 0f, 1f) // [w, x, y, z] = world +Z
        val rotated = quatMul(quatMul(conj, up), q)
        return floatArrayOf(rotated[1], rotated[2], rotated[3])
    }

    @Test
    fun quaternionAndAccelMatchSignAcrossAllFourDisplayRotations() {
        val rotations = intArrayOf(
            TiltSensorMath.ROTATION_0,
            TiltSensorMath.ROTATION_90,
            TiltSensorMath.ROTATION_180,
            TiltSensorMath.ROTATION_270,
        )
        val qRef = floatArrayOf(1f, 0f, 0f, 0f)
        val uRef = gravityInDeviceFrame(qRef)
        val qDelta = quatMul(
            quatFromAxisAngle(0f, 1f, 0f, 0.16f), // right edge down
            quatFromAxisAngle(1f, 0f, 0f, 0.11f), // top edge up
        )
        val qCur = quatMul(qRef, qDelta)
        val uCur = gravityInDeviceFrame(qCur)

        val relQ = FloatArray(2)
        val relA = FloatArray(2)
        assertTrue(TiltSensorMath.computeRelativeTilt(qRef, qCur, relQ))
        assertTrue(TiltSensorMath.computeAccelRelativeTilt(uRef, uCur, relA))

        val dispQ = FloatArray(2)
        val dispA = FloatArray(2)
        for (rot in rotations) {
            TiltSensorMath.remapDisplayRotation(relQ[0], relQ[1], rot, dispQ)
            TiltSensorMath.remapDisplayRotation(relA[0], relA[1], rot, dispA)
            assertEquals("rot=$rot x parity", dispQ[0], dispA[0], 0.02f)
            assertEquals("rot=$rot y parity", dispQ[1], dispA[1], 0.02f)
        }
    }

    @Test
    fun rotation90And180And270TransformPortraitRightAndTopTilts() {
        val qRef = floatArrayOf(1f, 0f, 0f, 0f)
        // Tilt around device +Y (+0.15 rad => right edge down in portrait)
        val qRight = quatFromAxisAngle(0f, 1f, 0f, 0.15f)
        val rel = FloatArray(2)
        val disp = FloatArray(2)
        assertTrue(TiltSensorMath.computeRelativeTilt(qRef, qRight, rel))

        TiltSensorMath.remapDisplayRotation(rel[0], rel[1], TiltSensorMath.ROTATION_0, disp)
        assertTrue(disp[0] > 0.1f)
        assertEquals(0f, disp[1], 1e-4f)

        // Rotated 90 CCW: old +X (right) is now screen TOP, so right-edge-down becomes top-edge-down (+dy)
        TiltSensorMath.remapDisplayRotation(rel[0], rel[1], TiltSensorMath.ROTATION_90, disp)
        assertEquals(0f, disp[0], 1e-4f)
        assertTrue(disp[1] > 0.1f)

        // Rotated 180: inverted X
        TiltSensorMath.remapDisplayRotation(rel[0], rel[1], TiltSensorMath.ROTATION_180, disp)
        assertTrue(disp[0] < -0.1f)
        assertEquals(0f, disp[1], 1e-4f)

        // Rotated 270: old +X is screen BOTTOM, so right-edge-down becomes top-edge-up (-dy)
        TiltSensorMath.remapDisplayRotation(rel[0], rel[1], TiltSensorMath.ROTATION_270, disp)
        assertEquals(0f, disp[0], 1e-4f)
        assertTrue(disp[1] < -0.1f)
    }

    @Test
    fun gimbalLockAndPiWraparoundImmunityAtVerticalAndOverheadAngles() {
        val baseAngles = listOf(
            // 90 deg vertical holding
            quatFromAxisAngle(1f, 0f, 0f, (PI / 2.0).toFloat()),
            // Slightly past vertical (95 deg)
            quatFromAxisAngle(1f, 0f, 0f, (95.0 * PI / 180.0).toFloat()),
            // Overhead lying in bed (175 deg)
            quatFromAxisAngle(1f, 0f, 0f, (175.0 * PI / 180.0).toFloat()),
            // Exact pi roll boundary
            quatFromAxisAngle(0f, 1f, 0f, PI.toFloat()),
        )
        val rel = FloatArray(2)
        for (qRef in baseAngles) {
            val qCur = quatMul(qRef, quatFromAxisAngle(0f, 1f, 0f, 0.12f))
            // Flip sign to simulate double-cover discontinuity q === -q
            val qNeg = floatArrayOf(-qCur[0], -qCur[1], -qCur[2], -qCur[3])
            assertTrue(TiltSensorMath.computeRelativeTilt(qRef, qCur, rel))
            assertEquals(0f, rel[0], 1e-4f)
            assertEquals(2f * sin(0.06f), rel[1], 1e-4f)

            val relNeg = FloatArray(2)
            assertTrue(TiltSensorMath.computeRelativeTilt(qRef, qNeg, relNeg))
            assertEquals(rel[0], relNeg[0], 1e-4f)
            assertEquals(rel[1], relNeg[1], 1e-4f)
        }
    }

    @Test
    fun dtNormalizedBaselineAndDeadbandAndSoftSaturation() {
        // Same physical elapsed duration at 20Hz vs 100Hz converges identically
        val q20 = floatArrayOf(1f, 0f, 0f, 0f)
        val q100 = floatArrayOf(1f, 0f, 0f, 0f)
        val target = quatFromAxisAngle(0f, 1f, 0f, 0.25f)
        val a20 = TiltSensorMath.dtAlpha(0.05f, TiltSensorMath.BASELINE_TAU_SEC)
        val a100 = TiltSensorMath.dtAlpha(0.01f, TiltSensorMath.BASELINE_TAU_SEC)
        repeat(90) { assertTrue(TiltSensorMath.nlerpQuat(q20, target, a20)) } // 4.5s
        repeat(450) { assertTrue(TiltSensorMath.nlerpQuat(q100, target, a100)) } // 4.5s
        for (k in 0..3) {
            assertEquals(q20[k], q100[k], 0.005f)
        }

        // Soft tanh saturation around +/- 16 deg (0.28 rad)
        val atMax = TiltSensorMath.softSaturate(TiltSensorMath.MAX_TILT_RAD)
        assertTrue(atMax in 0.75f..0.77f) // tanh(1) ~= 0.7616
        assertTrue(TiltSensorMath.softSaturate(1.2f) in 0.99f..1.0f)
        assertTrue(TiltSensorMath.softSaturate(-1.2f) in -1.0f..-0.99f)

        // Engine deadband suppresses tiny MEMS tremor (< 0.008 normalized delta)
        val engine = TiltFilterEngine(warmupSettleSec = 0f, warmupRampSec = 0f)
        val out = FloatArray(2)
        assertFalse(engine.processQuaternion(floatArrayOf(1f, 0f, 0f, 0f), 1_000_000_000L, 0, 1000L, out))
        val tinyTilt = quatFromAxisAngle(0f, 1f, 0f, 0.002f)
        assertFalse(engine.processQuaternion(tinyTilt, 1_020_000_000L, 0, 1020L, out))
        val clearTilt = quatFromAxisAngle(0f, 1f, 0f, 0.2f)
        assertTrue(engine.processQuaternion(clearTilt, 1_060_000_000L, 0, 1060L, out))
        // Slew cap over 40ms at MAX_SLEW_PER_SEC=3.2f -> <= 0.128f (+ tiny residual from prior tremor sample)
        assertTrue(abs(out[0]) > 0.08f && abs(out[0]) <= 0.135f)
    }

    @Test
    fun warmupSettleSuppressesEmissionsAndReLocksBaseline() {
        val engine = TiltFilterEngine()
        val out = FloatArray(2)
        val qStart = floatArrayOf(1f, 0f, 0f, 0f)
        val qHeld = quatFromAxisAngle(0f, 1f, 0f, 0.25f)
        val baseNs = 1_000_000_000L
        assertFalse(engine.processQuaternion(qStart, baseNs, 0, 1000L, out))
        // During the 150ms settle window (7 * 20ms = 140ms), emissions stay suppressed
        // while the fast baseline pulls smoothly onto the settled holding posture.
        for (i in 1..7) {
            val tNs = baseNs + i * 20_000_000L
            assertFalse(engine.processQuaternion(qHeld, tNs, 0, 1000L + i * 20L, out))
        }
        // Immediately after settle ends, cosine gain is near zero and baseline is mostly locked.
        engine.processQuaternion(qHeld, baseNs + 160_000_000L, 0, 1160L, out)
        assertTrue("expected settled residual near zero, got ${engine.smoothX}", abs(engine.smoothX) < 0.05f)
    }

    @Test
    fun warmupCosineRampEasesSmoothlyWithoutJump() {
        val engine = TiltFilterEngine(warmupSettleSec = 0f, warmupRampSec = 0.35f)
        val out = FloatArray(2)
        val qRef = floatArrayOf(1f, 0f, 0f, 0f)
        val qTilt = quatFromAxisAngle(0f, 1f, 0f, 0.30f)
        val baseNs = 1_000_000_000L
        assertFalse(engine.processQuaternion(qRef, baseNs, 0, 1000L, out))
        // Early ramp (20ms): cosine gain ~= 0.008, stays suppressed / near zero.
        engine.processQuaternion(qTilt, baseNs + 20_000_000L, 0, 1020L, out)
        val early = abs(engine.smoothX)
        assertTrue("early ramp should be near zero, got $early", early < 0.01f)
        // Later ramp (40ms..500ms): climbs smoothly without abrupt jump.
        var prev = early
        var maxDelta = 0f
        for (i in 2..25) {
            val tNs = baseNs + i * 20_000_000L
            engine.processQuaternion(qTilt, tNs, 0, 1000L + i * 20L, out)
            val cur = abs(engine.smoothX)
            val step = abs(cur - prev)
            if (step > maxDelta) maxDelta = step
            prev = cur
        }
        assertTrue("expected smooth climb past 0.50, got $prev", prev > 0.50f)
        assertTrue("max per-20ms step exceeded slew bound: $maxDelta", maxDelta <= 0.065f)
    }

    @Test
    fun slewCapPreventsSuddenPacketJump() {
        val engine = TiltFilterEngine(warmupSettleSec = 0f, warmupRampSec = 0f)
        val out = FloatArray(2)
        val qRef = floatArrayOf(1f, 0f, 0f, 0f)
        val qExtreme = quatFromAxisAngle(0f, 1f, 0f, 1.0f) // huge sudden step
        val baseNs = 1_000_000_000L
        assertFalse(engine.processQuaternion(qRef, baseNs, 0, 1000L, out))
        // Single 20ms frame: maxStep = 3.2f * 0.02f = 0.064f
        assertTrue(engine.processQuaternion(qExtreme, baseNs + 20_000_000L, 0, 1020L, out))
        val firstX = out[0]
        assertEquals(0.064f, abs(firstX), 0.001f)
        // Opposite extreme on next 20ms frame: cannot snap across zero; capped at 0.064f delta
        val qNeg = quatFromAxisAngle(0f, 1f, 0f, -1.0f)
        assertTrue(engine.processQuaternion(qNeg, baseNs + 40_000_000L, 0, 1040L, out))
        assertTrue(
            "expected slew-capped step <= 0.065, got ${abs(out[0] - firstX)}",
            abs(out[0] - firstX) <= 0.065f,
        )
    }

    @Test
    fun watchdogCascadesDeadGameRotationVectorToRotationVectorAndAccelerometer() {
        val selector = TiltSensorTierSelector(watchdogTimeoutMs = 650L)
        val available = setOf(
            TiltSensorMath.SENSOR_TYPE_GAME_ROTATION_VECTOR,
            TiltSensorMath.SENSOR_TYPE_ROTATION_VECTOR,
            TiltSensorMath.SENSOR_TYPE_ACCELEROMETER,
        )

        val first = selector.selectNextTier(available)
        assertEquals(TiltSensorMath.SENSOR_TYPE_GAME_ROTATION_VECTOR, first)
        selector.onTierRegistered(first!!, nowMs = 1_000L)
        assertFalse(selector.checkWatchdog(1_500L))
        assertTrue(selector.checkWatchdog(1_650L))

        selector.blacklistTier(first)
        val second = selector.selectNextTier(available)
        assertEquals(TiltSensorMath.SENSOR_TYPE_ROTATION_VECTOR, second)
        selector.onTierRegistered(second!!, nowMs = 1_650L)
        assertTrue(selector.checkWatchdog(2_300L))

        selector.blacklistTier(second)
        val third = selector.selectNextTier(available)
        assertEquals(TiltSensorMath.SENSOR_TYPE_ACCELEROMETER, third)
        assertTrue(selector.hasAvailableTier(available))
    }

    @Test
    fun sessionBlacklistPersistsAcrossOffOnToggles() {
        val selector = TiltSensorTierSelector(watchdogTimeoutMs = 650L)
        val available = setOf(
            TiltSensorMath.SENSOR_TYPE_GAME_ROTATION_VECTOR,
            TiltSensorMath.SENSOR_TYPE_ROTATION_VECTOR,
            TiltSensorMath.SENSOR_TYPE_ACCELEROMETER,
        )

        selector.onTierRegistered(TiltSensorMath.SENSOR_TYPE_GAME_ROTATION_VECTOR, 1_000L)
        selector.blacklistTier(TiltSensorMath.SENSOR_TYPE_GAME_ROTATION_VECTOR)

        // Simulate user toggling tilt OFF then ON multiple times.
        selector.onTierCleared()
        assertEquals(
            TiltSensorMath.SENSOR_TYPE_ROTATION_VECTOR,
            selector.selectNextTier(available),
        )
        assertTrue(selector.isBlacklisted(TiltSensorMath.SENSOR_TYPE_GAME_ROTATION_VECTOR))
        selector.onTierRegistered(TiltSensorMath.SENSOR_TYPE_ROTATION_VECTOR, 2_000L)
        selector.onTierCleared()
        assertEquals(
            TiltSensorMath.SENSOR_TYPE_ROTATION_VECTOR,
            selector.selectNextTier(available),
        )
    }

    @Test
    fun allBlacklistedReturnsNullAndHasAvailableFalse() {
        val selector = TiltSensorTierSelector()
        val available = setOf(
            TiltSensorMath.SENSOR_TYPE_GAME_ROTATION_VECTOR,
            TiltSensorMath.SENSOR_TYPE_ACCELEROMETER,
        )
        assertTrue(selector.hasAvailableTier(available))
        selector.blacklistTier(TiltSensorMath.SENSOR_TYPE_GAME_ROTATION_VECTOR)
        assertTrue(selector.hasAvailableTier(available))
        selector.blacklistTier(TiltSensorMath.SENSOR_TYPE_ACCELEROMETER)
        assertFalse(selector.hasAvailableTier(available))
        assertEquals(null, selector.selectNextTier(available))
    }

    @Test
    fun consecutiveZeroAndNaNQuaternionsRejectAndTriggerFallback() {
        val engine = TiltFilterEngine()
        val out = FloatArray(2)
        val zeroQuat = floatArrayOf(0f, 0f, 0f, 0f)
        val nanQuat = floatArrayOf(Float.NaN, 0f, 0f, 0f)
        val infQuat = floatArrayOf(Float.POSITIVE_INFINITY, 0f, 0f, 0f)
        assertFalse(TiltSensorMath.isValidQuaternion(zeroQuat))
        assertFalse(TiltSensorMath.isValidQuaternion(nanQuat))
        assertFalse(TiltSensorMath.isValidQuaternion(infQuat))
        assertFalse(engine.processQuaternion(zeroQuat, 1_000_000_000L, 0, 1000L, out))
        assertFalse(engine.processQuaternion(nanQuat, 1_020_000_000L, 0, 1020L, out))
        assertFalse(engine.processQuaternion(infQuat, 1_040_000_000L, 0, 1040L, out))

        val selector = TiltSensorTierSelector(maxConsecutiveInvalid = 6)
        val tier = TiltSensorMath.SENSOR_TYPE_GAME_ROTATION_VECTOR
        selector.onTierRegistered(tier, 1_000L)
        repeat(5) {
            assertFalse(selector.recordRawSample(tier, valid = false))
        }
        assertTrue(selector.recordRawSample(tier, valid = false))
    }

    @Test
    fun validRawSampleCancelsWatchdogEvenWhenPhoneIsStationary() {
        val selector = TiltSensorTierSelector(watchdogTimeoutMs = 650L)
        val tier = TiltSensorMath.SENSOR_TYPE_GAME_ROTATION_VECTOR
        selector.onTierRegistered(tier, 1_000L)
        assertFalse(selector.recordRawSample(tier, valid = true))
        assertEquals(1, selector.validSampleCount)
        assertFalse(selector.checkWatchdog(5_000L))
        // Occasional invalid packet after valid stream does not falsely kill healthy tier.
        repeat(10) {
            assertFalse(selector.recordRawSample(tier, valid = false))
        }
    }

    @Test
    fun shortRotationVectorAndAccelArraysRejectedWithoutCrashAndTriggerFallback() {
        assertFalse(TiltSensorMath.isValidRotationVector(null))
        assertFalse(TiltSensorMath.isValidRotationVector(FloatArray(0)))
        assertFalse(TiltSensorMath.isValidRotationVector(FloatArray(1)))
        assertFalse(TiltSensorMath.isValidRotationVector(FloatArray(2)))
        assertTrue(TiltSensorMath.isValidRotationVector(floatArrayOf(0f, 0f, 0f)))
        assertTrue(TiltSensorMath.isValidRotationVector(floatArrayOf(0f, 0f, 0f, 1f)))

        assertFalse(TiltSensorMath.isValidAccel(null))
        assertFalse(TiltSensorMath.isValidAccel(FloatArray(0)))
        assertFalse(TiltSensorMath.isValidAccel(FloatArray(2)))

        val selector = TiltSensorTierSelector(maxConsecutiveInvalid = 6)
        val tier = TiltSensorMath.SENSOR_TYPE_GAME_ROTATION_VECTOR
        selector.onTierRegistered(tier, 1_000L)
        repeat(5) {
            val valid = TiltSensorMath.isValidRotationVector(FloatArray(2))
            assertFalse(selector.recordRawSample(tier, valid = valid))
        }
        val finalValid = TiltSensorMath.isValidRotationVector(FloatArray(1))
        assertTrue(selector.recordRawSample(tier, valid = finalValid))
    }
}
