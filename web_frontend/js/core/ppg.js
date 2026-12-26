/* ===== ppg.js =====
 * Full-screen Astral liquid-glass PPG capture sheet controller.
 * Strict Monochrome (DNA.md): zero accent colors; SQI ring states use ONLY
 * var(--ink), var(--bg), var(--hl) via opacity, stroke-dasharray, corona glow, and pulse.
 * Zero idle CPU (rAF pauses on document.hidden & stops immediately on hide/lock).
 * Lives in js/core/ to keep js/pages/ at 15 files per i18n_gate_test.dart Gate W5.
 */
(function () {
  'use strict';

  if (typeof core === 'undefined' || !core) return;

  const CIRC = 2 * Math.PI * 86;
  const DEFAULT_SEC = 25;
  let sheet = null,
    ringArc = null,
    ringCorona = null,
    valEl = null,
    subEl = null,
    stateEl = null,
    btnStart = null,
    btnStop = null,
    btnRetry = null,
    btnDone = null,
    btnClose = null;

  let isOpenFlag = false,
    phase = 'idle', // 'idle' | 'requesting' | 'capturing' | 'accepted' | 'rejected' | 'error'
    sqiState = 'poor',
    progress = 0,
    liveSqi = 0,
    elapsedSec = 0,
    durationSec = DEFAULT_SEC,
    rafId = 0,
    pulsePhase = 0,
    lastTs = 0;

  const rmq = window.matchMedia ? window.matchMedia('(prefers-reduced-motion:reduce)') : null;
  const isReduced = () => !!(rmq && rmq.matches);
  const t = (k, v) => (core.i18n && core.i18n.t ? core.i18n.t(k, v) : k);

  function bindEls() {
    if (sheet) return true;
    sheet = document.getElementById('ppg-sheet');
    if (!sheet) return false;
    ringArc = document.getElementById('ppg-ring-arc');
    ringCorona = document.getElementById('ppg-ring-corona');
    valEl = document.getElementById('ppg-val');
    subEl = document.getElementById('ppg-sub');
    stateEl = document.getElementById('ppg-state');
    btnStart = document.getElementById('ppg-start');
    btnStop = document.getElementById('ppg-stop');
    btnRetry = document.getElementById('ppg-retry');
    btnDone = document.getElementById('ppg-done');
    btnClose = document.getElementById('ppg-close');

    if (btnStart) btnStart.onclick = startCapture;
    if (btnStop) btnStop.onclick = stopCapture;
    if (btnRetry) btnRetry.onclick = startCapture;
    if (btnDone) btnDone.onclick = close;
    if (btnClose) btnClose.onclick = close;
    return true;
  }

  function stopLoop() {
    if (rafId) {
      cancelAnimationFrame(rafId);
      rafId = 0;
    }
    lastTs = 0;
  }

  function paintRing() {
    if (!sheet || !ringArc) return;
    sheet.dataset.sqi = sqiState;
    sheet.dataset.phase = phase;
    const prog = Math.max(0, Math.min(1, progress));
    if (ringArc) {
      if (phase === 'capturing') {
        ringArc.style.strokeDashoffset = String((CIRC * (1 - Math.max(0.08, prog))).toFixed(2));
      } else if (phase === 'accepted') {
        ringArc.style.strokeDashoffset = '0';
      } else {
        ringArc.style.strokeDashoffset = String((CIRC * 0.72).toFixed(2));
      }
    }
    if (ringCorona) {
      const baseOp =
        phase === 'accepted' ? 0.55 : sqiState === 'good' ? 0.42 : sqiState === 'stabilizing' ? 0.2 : 0;
      ringCorona.style.opacity = baseOp.toFixed(3);
    }
  }

  function paintUi() {
    if (!bindEls()) return;
    paintRing();
    if (btnStart) btnStart.hidden = phase !== 'idle';
    if (btnStop) btnStop.hidden = phase !== 'capturing' && phase !== 'requesting';
    if (btnRetry) btnRetry.hidden = phase !== 'rejected' && phase !== 'error';
    if (btnDone) btnDone.hidden = phase !== 'accepted' && phase !== 'rejected' && phase !== 'error';

    if (phase === 'idle' || phase === 'requesting') {
      if (valEl) valEl.textContent = String(durationSec);
      if (subEl) subEl.textContent = 's';
      if (stateEl) stateEl.textContent = t('ppg.guide');
    } else if (phase === 'capturing') {
      const rem = Math.max(0, Math.ceil(durationSec - elapsedSec));
      if (valEl) valEl.textContent = String(rem);
      if (subEl) subEl.textContent = 's';
      if (stateEl) {
        stateEl.textContent =
          sqiState === 'good'
            ? t('ppg.stateGood')
            : sqiState === 'stabilizing'
              ? t('ppg.stateStabilizing')
              : t('ppg.statePoor');
      }
    }
  }

  function tick(ts) {
    rafId = 0;
    if (!isOpenFlag || document.hidden || phase !== 'capturing' || isReduced()) return;
    const dt = Math.min(0.05, lastTs ? (ts - lastTs) / 1000 : 0.016);
    lastTs = ts;
    const rate = sqiState === 'good' ? 1.05 : sqiState === 'stabilizing' ? 0.65 : 0.25;
    pulsePhase += dt * rate * Math.PI * 2;
    if (ringCorona) {
      const wave = 0.5 + 0.5 * Math.sin(pulsePhase);
      const base = sqiState === 'good' ? 0.28 + 0.26 * wave : sqiState === 'stabilizing' ? 0.1 + 0.16 * wave : 0;
      ringCorona.style.opacity = base.toFixed(3);
      ringCorona.style.transform = 'scale(' + (1 + wave * (sqiState === 'good' ? 0.05 : 0.025)).toFixed(4) + ')';
    }
    rafId = requestAnimationFrame(tick);
  }

  function ensureLoop() {
    if (isOpenFlag && !document.hidden && phase === 'capturing' && !isReduced() && !rafId) {
      lastTs = 0;
      rafId = requestAnimationFrame(tick);
    }
  }

  async function startCapture() {
    if (!bindEls()) return;
    if (phase === 'requesting' || phase === 'capturing') return;
    phase = 'requesting';
    sqiState = 'poor';
    progress = 0;
    liveSqi = 0;
    elapsedSec = 0;
    durationSec = DEFAULT_SEC;
    paintUi();

    let r = null;
    try {
      r = await core.api.ppg.start(DEFAULT_SEC);
    } catch (_) {
      r = null;
    }
    if (!isOpenFlag || phase !== 'requesting') {
      if (r && r.ok && r.data && r.data.started === true) {
        try {
          core.api && core.api.ppg && core.api.ppg.stop();
        } catch (_) {}
      }
      return;
    }
    if (!r || !r.ok || !r.data || r.data.started !== true) {
      stopLoop();
      phase = 'error';
      if (valEl) valEl.textContent = '—';
      if (subEl) subEl.textContent = '';
      if (stateEl) {
        stateEl.textContent =
          r && r.data && r.data.permissionGranted === false
            ? t('ppg.permDenied')
            : (r && r.message) || t('ppg.resultRejected');
      }
      paintUi();
      return;
    }
    phase = 'capturing';
    paintUi();
    ensureLoop();
  }

  async function stopCapture() {
    stopLoop();
    const wasActive = phase === 'capturing' || phase === 'requesting';
    phase = 'idle';
    sqiState = 'poor';
    progress = 0;
    if (wasActive) {
      try {
        if (core.api && core.api.ppg) await core.api.ppg.stop();
      } catch (_) {}
    }
    paintUi();
  }

  function open() {
    if (!bindEls()) return;
    if (!core.platform || !core.platform.has('supportsPpg')) return;
    isOpenFlag = true;
    phase = 'idle';
    sqiState = 'poor';
    progress = 0;
    liveSqi = 0;
    elapsedSec = 0;
    durationSec = DEFAULT_SEC;
    if (ringCorona) ringCorona.style.transform = '';
    sheet.hidden = false;
    sheet.setAttribute('aria-hidden', 'false');
    sheet.removeAttribute('inert');
    document.body.classList.add('ppg-open');
    paintUi();
    try {
      if (core.i18n && core.i18n.applyDom) core.i18n.applyDom(sheet);
    } catch (_) {}
    if (btnStart && typeof btnStart.focus === 'function') {
      try {
        btnStart.focus({ preventScroll: true });
      } catch (_) {}
    }
  }

  function close() {
    const wasCapturing = phase === 'capturing' || phase === 'requesting';
    isOpenFlag = false;
    stopLoop();
    if (wasCapturing) {
      try {
        core.api && core.api.ppg && core.api.ppg.stop();
      } catch (_) {}
    }
    phase = 'idle';
    sqiState = 'poor';
    progress = 0;
    elapsedSec = 0;
    if (ringCorona) {
      ringCorona.style.opacity = '0';
      ringCorona.style.transform = '';
    }
    if (sheet) {
      sheet.hidden = true;
      sheet.setAttribute('aria-hidden', 'true');
      sheet.setAttribute('inert', '');
      sheet.dataset.phase = 'idle';
      sheet.dataset.sqi = 'poor';
    }
    document.body.classList.remove('ppg-open');
  }

  function scrub() {
    close();
    if (valEl) valEl.textContent = '';
    if (subEl) subEl.textContent = '';
    if (stateEl) stateEl.textContent = '';
  }

  function onSample(p) {
    if (!isOpenFlag || (phase !== 'capturing' && phase !== 'requesting') || !p) return;
    if (phase === 'requesting') phase = 'capturing';
    if (typeof p.durationMs === 'number' && p.durationMs > 0) {
      durationSec = p.durationMs / 1000;
    }
    if (typeof p.elapsedMs === 'number' && p.elapsedMs >= 0) {
      elapsedSec = p.elapsedMs / 1000;
    }
    if (typeof p.progress === 'number' && isFinite(p.progress)) {
      progress = Math.max(0, Math.min(1, p.progress));
    }
    if (typeof p.liveSqi === 'number' && isFinite(p.liveSqi)) {
      liveSqi = p.liveSqi;
    }
    if (p.sqiState === 'good' || p.sqiState === 'stabilizing' || p.sqiState === 'poor') {
      sqiState = p.sqiState;
    }
    paintUi();
    ensureLoop();
  }

  function onResult(p) {
    if (!isOpenFlag || !p) return;
    stopLoop();
    const accepted = !!p.accepted;
    phase = accepted ? 'accepted' : 'rejected';
    sqiState = accepted ? 'good' : 'poor';
    progress = accepted ? 1 : 0;
    if (accepted && typeof p.bpm === 'number' && isFinite(p.bpm)) {
      const bpmRounded = Math.round(p.bpm);
      if (valEl) valEl.textContent = String(bpmRounded);
      if (subEl) subEl.textContent = 'bpm';
      if (stateEl) stateEl.textContent = t('ppg.resultAccepted', { bpm: bpmRounded });
      if (core.api && core.api.hydrate) {
        core.api.hydrate().then(() => core.commit('api'), () => {});
      }
    } else {
      if (valEl) valEl.textContent = '—';
      if (subEl) subEl.textContent = '';
      if (stateEl) stateEl.textContent = t('ppg.resultRejected');
    }
    paintUi();
  }

  function onError(p) {
    if (!isOpenFlag || !p) return;
    stopLoop();
    phase = 'error';
    sqiState = 'poor';
    progress = 0;
    if (valEl) valEl.textContent = '—';
    if (subEl) subEl.textContent = '';
    if (stateEl) {
      if (p.code === 'PERMISSION_DENIED') stateEl.textContent = t('ppg.permDenied');
      else if (p.code === 'THERMAL_CUTOFF') stateEl.textContent = t('ppg.thermalCutoff');
      else stateEl.textContent = t('ppg.resultRejected');
    }
    paintUi();
  }

  if (typeof PIQCore !== 'undefined' && PIQCore && typeof PIQCore.onEvent === 'function') {
    PIQCore.onEvent('ppg:sample', onSample);
    PIQCore.onEvent('ppg:result', onResult);
    PIQCore.onEvent('ppg:error', onError);
  }

  document.addEventListener('visibilitychange', () => {
    if (document.hidden && isOpenFlag) {
      stopLoop();
      if (phase === 'capturing') {
        try {
          core.api && core.api.ppg && core.api.ppg.stop();
        } catch (_) {}
        phase = 'idle';
        sqiState = 'poor';
        progress = 0;
        paintUi();
      }
    }
  });

  core.on('lang', () => {
    if (isOpenFlag) paintUi();
  });

  core.ppg = {
    open,
    close,
    scrub,
    isOpen: () => isOpenFlag
  };
})();
