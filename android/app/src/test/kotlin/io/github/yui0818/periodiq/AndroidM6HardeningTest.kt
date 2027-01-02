/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import java.security.InvalidKeyException
import java.security.ProviderException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class AndroidM6HardeningTest {

    // -----------------------------------------------------------------------
    // AND-001: Tilt WebMessagePort handshake livelock & fallback persistence
    // -----------------------------------------------------------------------

    @Test
    fun tiltSyncRetriesAt850msNeverLivelockAndReachEvalFallback() {
        val fsm = TiltPortStateMachine(maxAttempts = 2)
        // t = 0 ms: tilt enabled on trusted loaded page -> attempt 1
        assertEquals(TiltPortAction.START_PORT_ATTEMPT, fsm.onSetEnabled(true, canHandshake = true))
        assertEquals(TiltPortState.HANDSHAKING, fsm.state)
        assertEquals(1, fsm.attempts)

        // t = 800 ms: native ack timeout #1 -> attempt 2
        assertEquals(TiltPortAction.START_PORT_ATTEMPT, fsm.onAckTimeout(canHandshake = true))
        assertEquals(TiltPortState.HANDSHAKING, fsm.state)
        assertEquals(2, fsm.attempts)

        // t = 850 ms: premature JS syncTiltPort retry MUST NOT reset attempts or restart channel
        assertEquals(TiltPortAction.NONE, fsm.onSyncRequested(canHandshake = true))
        assertEquals(TiltPortState.HANDSHAKING, fsm.state)
        assertEquals(2, fsm.attempts)

        // t = 1600 ms: native ack timeout #2 -> transitions cleanly to EVAL_FALLBACK
        assertEquals(TiltPortAction.FALLBACK_TO_EVAL, fsm.onAckTimeout(canHandshake = true))
        assertTrue(fsm.evalFallbackActive)
        assertFalse(fsm.portReady)

        // Subsequent syncTiltPort, onStop(), and onResume() MUST preserve EVAL_FALLBACK
        assertEquals(TiltPortAction.NONE, fsm.onSyncRequested(canHandshake = true))
        assertTrue(fsm.evalFallbackActive)
        fsm.onHostStop()
        assertTrue(fsm.evalFallbackActive)
        assertEquals(TiltPortAction.NONE, fsm.onSyncRequested(canHandshake = true))
        assertTrue(fsm.evalFallbackActive)

        // Redundant setTiltEnabled(true) also preserves EVAL_FALLBACK
        assertEquals(TiltPortAction.NONE, fsm.onSetEnabled(true, canHandshake = true))
        assertTrue(fsm.evalFallbackActive)

        // Only page navigation resets fallback state back to IDLE
        fsm.onPageStarted()
        assertEquals(TiltPortState.IDLE, fsm.state)
        assertEquals(0, fsm.attempts)
        assertEquals(TiltPortAction.START_PORT_ATTEMPT, fsm.onPageFinished(canHandshake = true))
        assertEquals(TiltPortState.HANDSHAKING, fsm.state)
    }

    @Test
    fun tiltAckTransitionsToPortReadyAndClearsAttempts() {
        val fsm = TiltPortStateMachine(maxAttempts = 2)
        assertEquals(TiltPortAction.START_PORT_ATTEMPT, fsm.onSetEnabled(true, canHandshake = true))
        assertEquals(TiltPortAction.START_PORT_ATTEMPT, fsm.onAckTimeout(canHandshake = true))
        fsm.onAckReceived()
        assertTrue(fsm.portReady)
        assertFalse(fsm.evalFallbackActive)
        assertEquals(0, fsm.attempts)
        assertEquals(TiltPortAction.NONE, fsm.onSyncRequested(canHandshake = true))
    }

    // -----------------------------------------------------------------------
    // AND-005: setTiltEnabled(false) emits (0,0) BEFORE clearing evalFallback
    // -----------------------------------------------------------------------

    @Test
    fun disableEmitsZeroRecenterBeforeClearingEvalFallback() {
        val fsm = TiltPortStateMachine()
        fsm.onSetEnabled(true, canHandshake = true)
        fsm.onChannelUnsupported()
        assertTrue(fsm.evalFallbackActive)

        val events = mutableListOf<String>()
        fsm.disable(
            emitZero = {
                events.add("emitZero:fallback=${fsm.evalFallbackActive}")
            },
            closePort = {
                events.add("closePort:fallback=${fsm.evalFallbackActive}:state=${fsm.state}")
            },
        )
        assertEquals(
            listOf(
                "emitZero:fallback=true",
                "closePort:fallback=false:state=IDLE",
            ),
            events,
        )
        assertFalse(fsm.enabled)
        assertFalse(fsm.evalFallbackActive)
        assertEquals(TiltPortState.IDLE, fsm.state)
    }

    // -----------------------------------------------------------------------
    // AND-002: Legacy WebView < 79 one-shot virtual token script injection
    // -----------------------------------------------------------------------

    @Test
    fun legacyInjectScriptInsertsBeforeBootOrBridgeWithoutUnsafeInline() {
        val sampleWithBoot = """
            <html><head>
            <script src="js/core/boot.js"></script>
            </head><body>
            <script src="js/core/bridge.js"></script>
            </body></html>
        """.trimIndent()
        val injected = LegacyBootBootstrap.injectIntoIndexHtml(sampleWithBoot)
        val tokenIdx = injected.indexOf(LegacyBootBootstrap.SCRIPT_TAG)
        val bootIdx = injected.indexOf("js/core/boot.js")
        val bridgeIdx = injected.indexOf("js/core/bridge.js")
        assertTrue(tokenIdx >= 0)
        assertTrue("token script must precede boot.js", tokenIdx < bootIdx)
        assertTrue("token script must precede bridge.js", tokenIdx < bridgeIdx)
        // Idempotent: second call must not duplicate
        assertEquals(injected, LegacyBootBootstrap.injectIntoIndexHtml(injected))

        val sampleBridgeOnly = """<body><script src="js/bridge.js"></script></body>"""
        val injectedBridge = LegacyBootBootstrap.injectIntoIndexHtml(sampleBridgeOnly)
        assertTrue(injectedBridge.indexOf(LegacyBootBootstrap.SCRIPT_TAG) < injectedBridge.indexOf("js/bridge.js"))
    }

    @Test
    fun legacyTokenGateIsSingleUseAndNoOpWhenDocumentStartSupported() {
        val legacyGate = LegacyBootTokenGate(documentStartSupported = false)
        assertTrue(legacyGate.shouldInjectHtml())
        // Unarmed fetch yields empty no-op
        assertEquals("", legacyGate.consumeScriptOrEmpty(isMainFrame = false) { "secret" })
        // Arm for page load
        legacyGate.armForPageLoad()
        // Main-frame navigation must NOT consume token
        assertEquals("", legacyGate.consumeScriptOrEmpty(isMainFrame = true) { "secret" })
        // First subresource fetch consumes token once
        assertEquals("window.__piqBridgeToken='abc';", legacyGate.consumeScriptOrEmpty(isMainFrame = false) {
            "window.__piqBridgeToken='abc';"
        })
        // Second fetch returns empty 200 no-op
        assertEquals("", legacyGate.consumeScriptOrEmpty(isMainFrame = false) {
            "window.__piqBridgeToken='abc';"
        })

        // Modern WebView where DOCUMENT_START_SCRIPT IS supported
        val modernGate = LegacyBootTokenGate(documentStartSupported = true)
        assertFalse(modernGate.shouldInjectHtml())
        modernGate.armForPageLoad()
        assertEquals("", modernGate.consumeScriptOrEmpty(isMainFrame = false) { "secret" })
    }

    // -----------------------------------------------------------------------
    // AND-003: Write-only AndroidKeyStore self-heal
    // -----------------------------------------------------------------------

    @Test
    fun secureStoreWriteSelfHealsOnceOnInvalidKeyAndDisablesUnlockedRequiredOnAuthError() {
        var deleteCount = 0
        val flags = mutableListOf<Boolean>()
        var attempts = 0

        SecureStoreSelfHeal.runWriteWithSelfHeal(
            isRecoverableKeyError = { it is InvalidKeyException || it is ProviderException },
            isAuthNotSatisfied = { it is ProviderException },
            deleteAlias = { deleteCount += 1 },
            attemptWrite = { disableUnlocked ->
                attempts += 1
                flags.add(disableUnlocked)
                if (attempts == 1) {
                    throw ProviderException("auth required")
                }
            },
        )
        assertEquals(1, deleteCount)
        assertEquals(listOf(false, true), flags)

        // Non-recoverable error must NOT delete alias
        deleteCount = 0
        try {
            SecureStoreSelfHeal.runWriteWithSelfHeal(
                isRecoverableKeyError = { it is InvalidKeyException },
                isAuthNotSatisfied = { false },
                deleteAlias = { deleteCount += 1 },
                attemptWrite = { throw IllegalStateException("disk full") },
            )
            fail("Expected IllegalStateException")
        } catch (_: IllegalStateException) {
            assertEquals(0, deleteCount)
        }

        // Second recoverable error must propagate after exactly 1 delete (no infinite loop)
        deleteCount = 0
        attempts = 0
        try {
            SecureStoreSelfHeal.runWriteWithSelfHeal(
                isRecoverableKeyError = { it is InvalidKeyException },
                isAuthNotSatisfied = { false },
                deleteAlias = { deleteCount += 1 },
                attemptWrite = {
                    attempts += 1
                    throw InvalidKeyException("permanently broken")
                },
            )
            fail("Expected InvalidKeyException")
        } catch (_: InvalidKeyException) {
            assertEquals(1, deleteCount)
            assertEquals(2, attempts)
        }
    }

    // -----------------------------------------------------------------------
    // AND-004: PPG stale session guard
    // -----------------------------------------------------------------------

    @Test
    fun ppgStaleSessionGuardBlocksOldSessionAbortingNewCapture() {
        assertFalse(
            PpgSessionGuards.isCurrentCaptureSession(
                disposed = false,
                capturing = true,
                callbackSessionId = 1L,
                activeSessionId = 2L,
            ),
        )
        assertFalse(
            PpgSessionGuards.isCurrentCaptureSession(
                disposed = false,
                capturing = false,
                callbackSessionId = 2L,
                activeSessionId = 2L,
            ),
        )
        assertFalse(
            PpgSessionGuards.isCurrentCaptureSession(
                disposed = true,
                capturing = true,
                callbackSessionId = 2L,
                activeSessionId = 2L,
            ),
        )
        assertTrue(
            PpgSessionGuards.isCurrentCaptureSession(
                disposed = false,
                capturing = true,
                callbackSessionId = 2L,
                activeSessionId = 2L,
            ),
        )
    }

    // -----------------------------------------------------------------------
    // AND-010: ZeroingByteBuffer copy & wipe
    // -----------------------------------------------------------------------

    @Test
    fun zeroingByteBufferGrowsAndWipesCleanly() {
        val buf = ZeroingByteBuffer(initialCapacity = 64)
        val initialBacking = buf.backingArrayForTest()
        val firstChunk = ByteArray(50) { (it + 1).toByte() }
        val secondChunk = ByteArray(50) { (it + 51).toByte() }
        // First write lands inside initialBacking without growth.
        buf.write(firstChunk, 0, firstChunk.size)
        assertTrue("expected non-zero bytes in initial backing before growth", initialBacking.any { it != 0.toByte() })
        // Second write forces growth to a new backing array and MUST zero the superseded array.
        buf.write(secondChunk, 0, secondChunk.size)
        val grownBacking = buf.backingArrayForTest()
        assertTrue("expected growth to allocate a new backing array", grownBacking !== initialBacking)
        assertTrue(
            "superseded backing array must be zeroed on growth",
            initialBacking.all { it == 0.toByte() },
        )
        val expected = firstChunk + secondChunk
        assertArrayEquals(expected, buf.toByteArray())
        assertTrue("expected non-zero bytes in grown backing before wipe", grownBacking.any { it != 0.toByte() })

        // wipe() MUST overwrite the active backing array bytes in place, not just reset count.
        buf.wipe()
        assertEquals(0, buf.toByteArray().size)
        assertTrue(
            "active backing array must be zeroed after wipe()",
            grownBacking.all { it == 0.toByte() },
        )
    }

    // -----------------------------------------------------------------------
    // CI-003: Host chrome mutations require Dart ok:true validation
    // -----------------------------------------------------------------------

    @Test
    fun hostChromeMutationsApplyOnlyOnOkTrueAndAvoidBackInterceptDoubleApply() {
        // ok == false must NEVER mutate host chrome
        assertEquals(
            HostChromeMutation.None,
            HostChromeSyncHelper.resolveValidatedMutation(
                method = "prefs.setUi",
                ok = false,
                rawThemeId = "astral_day",
                rawIsDark = null,
                rawBackInterceptEnabled = null,
                windowChannelHandledBackIntercept = false,
            ),
        )
        // Reserved theme slug rejected
        assertEquals(
            HostChromeMutation.None,
            HostChromeSyncHelper.resolveValidatedMutation(
                method = "prefs.setUi",
                ok = true,
                rawThemeId = "__proto__",
                rawIsDark = null,
                rawBackInterceptEnabled = null,
                windowChannelHandledBackIntercept = false,
            ),
        )
        // Valid theme normalized
        assertEquals(
            HostChromeMutation.ThemeId("astral_day"),
            HostChromeSyncHelper.resolveValidatedMutation(
                method = "prefs.setUi",
                ok = true,
                rawThemeId = "light",
                rawIsDark = null,
                rawBackInterceptEnabled = null,
                windowChannelHandledBackIntercept = false,
            ),
        )
        // Valid dark appearance
        assertEquals(
            HostChromeMutation.DarkAppearance(false),
            HostChromeSyncHelper.resolveValidatedMutation(
                method = "window.setDarkAppearance",
                ok = true,
                rawThemeId = null,
                rawIsDark = false,
                rawBackInterceptEnabled = null,
                windowChannelHandledBackIntercept = false,
            ),
        )
        // Valid back intercept when windowChannel hasn't handled it
        assertEquals(
            HostChromeMutation.BackIntercept(true),
            HostChromeSyncHelper.resolveValidatedMutation(
                method = "window.setBackInterceptEnabled",
                ok = true,
                rawThemeId = null,
                rawIsDark = null,
                rawBackInterceptEnabled = true,
                windowChannelHandledBackIntercept = false,
            ),
        )
        // Suppressed when windowChannel already handled it (zero double-apply)
        assertEquals(
            HostChromeMutation.None,
            HostChromeSyncHelper.resolveValidatedMutation(
                method = "window.setBackInterceptEnabled",
                ok = true,
                rawThemeId = null,
                rawIsDark = null,
                rawBackInterceptEnabled = true,
                windowChannelHandledBackIntercept = true,
            ),
        )
    }
}
