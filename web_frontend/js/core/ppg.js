/* ===== ppg.js =====
 * Full-screen Astral liquid-glass PPG capture sheet controller with live RAM-only
 * monochrome circular optical viewfinder, real-time PPG pulse waveform ribbon,
 * peak-triggered heartbeat shockwaves, rotating 36-tick astrolabe calibration dial,
 * concave 4-point starflare corona ignition, and spring-interpolated progress arc.
 * Strict Monochrome (DNA.md): zero accent colors; uses var(--ink) & var(--bg) only.
 * Zero idle CPU (rAF pauses on document.hidden & stops immediately on hide/lock/settle).
 * Lives in js/core/ to keep js/pages/ at 15 files per i18n_gate_test.dart Gate W5.
 */
(function () {
  'use strict';

  if (typeof core === 'undefined' || !core) return;

  const CIRC = 2 * Math.PI * 86;
  const DEFAULT_SEC = 25;
  const STAGE_SIZE = 236;
  const APERTURE_SIZE = 152;
  const MAX_WAVE_LEN = 48;
  const BEAT_REFRACTORY_MS = 420;
  const STAR_WAIST = 0.055; // concave 4-point starflare (<= 0.06 per design DNA)

  let sheet = null,
    innerEl = null,
    finderCanvas = null,
    finderCtx = null,
    fxCanvas = null,
    fxCtx = null,
    ringArc = null,
    ringCorona = null,
    valEl = null,
    subEl = null,
    cueTxt = null,
    stateEl = null,
    btnStart = null,
    btnStop = null,
    btnRetry = null,
    btnDone = null,
    btnClose = null;

  // Single pre-allocated offscreen decode buffer (RAM-only, wiped on close/scrub).
  let offCanvas = null,
    offCtx = null,
    lumaImgData = null,
    lumaDim = 0;

  let isOpenFlag = false,
    phase = 'idle', // 'idle' | 'requesting' | 'capturing' | 'accepted' | 'rejected' | 'error'
    sqiState = 'poor',
    fingerDetected = false,
    hasLiveFrame = false,
    progress = 0,
    dispProgress = 0,
    dispProgressVel = 0,
    liveSqi = 0,
    elapsedSec = 0,
    durationSec = DEFAULT_SEC,
    rafId = 0,
    openRaf = 0,
    dismissTimer = 0,
    lastTs = 0,
    dialAngle = 0,
    idleBreath = 0,
    lockBlend = 0,
    goodBlend = 0,
    beatPulse = 0,
    acceptBurst = 0,
    lastBeatAt = 0,
    wavePeakArmed = true,
    lastResultBpm = null,
    lastErrorCode = '',
    lumaMinSmooth = null,
    lumaMaxSmooth = null,
    cachedInk = '255,255,255',
    cachedBg = '0,0,0',
    isDayTheme = false,
    fxDpr = 1;

  const waveSamples = [];
  const shockwaves = [];
  const ptsX = new Float32Array(MAX_WAVE_LEN);
  const ptsY = new Float32Array(MAX_WAVE_LEN);

  const rmq = window.matchMedia ? window.matchMedia('(prefers-reduced-motion:reduce)') : null;
  const isReduced = () => !!(rmq && rmq.matches);
  const t = (k, v) => (core.i18n && core.i18n.t ? core.i18n.t(k, v) : k);

  function readThemeTokens() {
    try {
      const root = document.documentElement;
      const cs = getComputedStyle(root);
      cachedInk = cs.getPropertyValue('--ink').trim() || '255,255,255';
      cachedBg = cs.getPropertyValue('--bg').trim() || '0,0,0';
      const th = root.getAttribute('data-theme') || '';
      isDayTheme = th === 'astral_day' || th === 'light';
    } catch (_) {
      cachedInk = '255,255,255';
      cachedBg = '0,0,0';
      isDayTheme = false;
    }
  }

  function sizeCanvases() {
    fxDpr = Math.min(window.devicePixelRatio || 1, 2);
    if (finderCanvas) {
      const fw = Math.round(APERTURE_SIZE * fxDpr);
      if (finderCanvas.width !== fw || finderCanvas.height !== fw) {
        finderCanvas.width = fw;
        finderCanvas.height = fw;
      }
    }
    if (fxCanvas) {
      const sw = Math.round(STAGE_SIZE * fxDpr);
      if (fxCanvas.width !== sw || fxCanvas.height !== sw) {
        fxCanvas.width = sw;
        fxCanvas.height = sw;
      }
    }
  }

  function ensureOffscreenBuffer(dim) {
    if (offCanvas && offCtx && lumaImgData && lumaDim === dim) return true;
    try {
      if (!offCanvas) offCanvas = document.createElement('canvas');
      offCanvas.width = dim;
      offCanvas.height = dim;
      offCtx = offCanvas.getContext('2d', { willReadFrequently: false });
      if (!offCtx) return false;
      lumaImgData = offCtx.createImageData(dim, dim);
      lumaDim = dim;
      return true;
    } catch (_) {
      return false;
    }
  }

  function wipeOpticalBuffers() {
    if (lumaImgData && lumaImgData.data) {
      lumaImgData.data.fill(0);
    }
    if (offCtx && offCanvas) {
      offCtx.clearRect(0, 0, offCanvas.width, offCanvas.height);
    }
    if (finderCtx && finderCanvas) {
      finderCtx.setTransform(1, 0, 0, 1, 0, 0);
      finderCtx.clearRect(0, 0, finderCanvas.width, finderCanvas.height);
    }
    if (fxCtx && fxCanvas) {
      fxCtx.setTransform(1, 0, 0, 1, 0, 0);
      fxCtx.clearRect(0, 0, fxCanvas.width, fxCanvas.height);
    }
    waveSamples.length = 0;
    shockwaves.length = 0;
    hasLiveFrame = false;
    fingerDetected = false;
    lockBlend = 0;
    goodBlend = 0;
    beatPulse = 0;
    acceptBurst = 0;
    lastBeatAt = 0;
    wavePeakArmed = true;
    lumaMinSmooth = null;
    lumaMaxSmooth = null;
  }

  function decodeLumaFrame(b64, size) {
    if (typeof b64 !== 'string' || !b64 || !finderCtx || !finderCanvas) return;
    const dim =
      typeof size === 'number' && isFinite(size) && size >= 8 && size <= 128
        ? Math.floor(size)
        : 32;
    if (!ensureOffscreenBuffer(dim)) return;
    let bin = '';
    try {
      bin = atob(b64);
    } catch (_) {
      return;
    }
    const pxCount = dim * dim;
    if (bin.length < pxCount) return;

    // Display-only adaptive monochrome contrast stretch (min span >= 36, never alters DSP scalars).
    let fMin = 255;
    let fMax = 0;
    for (let i = 0; i < pxCount; i++) {
      const b = bin.charCodeAt(i);
      if (b < fMin) fMin = b;
      if (b > fMax) fMax = b;
    }
    if (lumaMinSmooth === null || lumaMaxSmooth === null) {
      lumaMinSmooth = fMin;
      lumaMaxSmooth = fMax;
    } else {
      lumaMinSmooth += (fMin - lumaMinSmooth) * 0.25;
      lumaMaxSmooth += (fMax - lumaMaxSmooth) * 0.25;
    }
    let lo = lumaMinSmooth;
    let hi = lumaMaxSmooth;
    if (hi - lo < 36) {
      const mid = (lo + hi) * 0.5;
      lo = Math.max(0, mid - 18);
      hi = Math.min(255, lo + 36);
      lo = Math.max(0, hi - 36);
    }
    const invSpan = 1 / Math.max(36, hi - lo);

    const data = lumaImgData.data;
    const floorVal = isDayTheme ? 26 : 12;
    const spanVal = isDayTheme ? 222 : 238;
    for (let i = 0; i < pxCount; i++) {
      const raw = bin.charCodeAt(i);
      let norm = (raw - lo) * invSpan;
      if (norm < 0) norm = 0;
      else if (norm > 1) norm = 1;
      const y = norm * 0.72 + (raw / 255) * 0.28;
      let c = 0.5 + (y - 0.5) * 1.18;
      if (c < 0) c = 0;
      else if (c > 1) c = 1;
      const v = Math.round(floorVal + Math.pow(c, 0.9) * spanVal);
      const o = i << 2;
      data[o] = v;
      data[o + 1] = v;
      data[o + 2] = v;
      data[o + 3] = 255;
    }
    offCtx.putImageData(lumaImgData, 0, 0);
    finderCtx.setTransform(1, 0, 0, 1, 0, 0);
    finderCtx.imageSmoothingEnabled = true;
    try {
      finderCtx.imageSmoothingQuality = 'high';
    } catch (_) {}
    finderCtx.clearRect(0, 0, finderCanvas.width, finderCanvas.height);
    finderCtx.drawImage(offCanvas, 0, 0, finderCanvas.width, finderCanvas.height);
    hasLiveFrame = true;
  }

  function bindEls() {
    if (sheet) return true;
    sheet = document.getElementById('ppg-sheet');
    if (!sheet) return false;
    innerEl = sheet.querySelector('.ppg-inner');
    finderCanvas = document.getElementById('ppg-finder');
    finderCtx = finderCanvas ? finderCanvas.getContext('2d') : null;
    fxCanvas = document.getElementById('ppg-fx');
    fxCtx = fxCanvas ? fxCanvas.getContext('2d') : null;
    ringArc = document.getElementById('ppg-ring-arc');
    ringCorona = document.getElementById('ppg-ring-corona');
    valEl = document.getElementById('ppg-val');
    subEl = document.getElementById('ppg-sub');
    cueTxt = document.getElementById('ppg-cue-txt');
    stateEl = document.getElementById('ppg-state');
    btnStart = document.getElementById('ppg-start');
    btnStop = document.getElementById('ppg-stop');
    btnRetry = document.getElementById('ppg-retry');
    btnDone = document.getElementById('ppg-done');
    btnClose = document.getElementById('ppg-close');

    if (btnStart) btnStart.onclick = startCapture;
    if (btnStop) btnStop.onclick = stopCapture;
    if (btnRetry) btnRetry.onclick = startCapture;
    if (btnDone) btnDone.onclick = dismiss;
    if (btnClose) btnClose.onclick = dismiss;
    sheet.addEventListener('click', e => {
      if (e.target === sheet && phase !== 'capturing' && phase !== 'requesting') {
        dismiss();
      }
    });
    return true;
  }

  function stopLoop() {
    if (rafId) {
      cancelAnimationFrame(rafId);
      rafId = 0;
    }
    if (openRaf) {
      cancelAnimationFrame(openRaf);
      openRaf = 0;
    }
    lastTs = 0;
  }

  function targetProgress() {
    if (phase === 'capturing') return Math.max(0.02, Math.min(1, progress));
    if (phase === 'accepted') return 1;
    return 0;
  }

  function applyArcStroke(p) {
    if (!ringArc) return;
    const clamped = Math.max(0, Math.min(1, p));
    ringArc.style.strokeDashoffset = (CIRC * (1 - clamped)).toFixed(2);
  }

  function paintRing() {
    if (!sheet) return;
    const locked = phase === 'capturing' && fingerDetected;
    sheet.dataset.sqi = sqiState;
    sheet.dataset.phase = phase;
    sheet.dataset.locked = locked ? 'true' : 'false';

    if (isReduced()) {
      dispProgress = targetProgress();
      dispProgressVel = 0;
      lockBlend = locked ? (sqiState === 'good' ? 1 : sqiState === 'stabilizing' ? 0.86 : 0.65) : 0;
      goodBlend = (phase === 'capturing' && sqiState === 'good') || phase === 'accepted' ? 1 : 0;
      applyArcStroke(dispProgress);
      renderFx();
    }
    if (ringCorona) {
      const att = isDayTheme ? 0.52 : 1;
      const baseOp =
        phase === 'accepted'
          ? 0.52 * att
          : sqiState === 'good'
            ? 0.4 * att
            : sqiState === 'stabilizing'
              ? 0.18 * att
              : 0;
      ringCorona.style.opacity = baseOp.toFixed(3);
    }
  }

  function paintCue() {
    if (!cueTxt) return;
    if (phase === 'idle' || phase === 'requesting') {
      cueTxt.textContent = t('ppg.cueReady');
    } else if (phase === 'capturing') {
      if (!fingerDetected) cueTxt.textContent = t('ppg.cueAlign');
      else if (sqiState === 'good') cueTxt.textContent = t('ppg.cueLocked');
      else if (sqiState === 'stabilizing') cueTxt.textContent = t('ppg.cueStabilizing');
      else cueTxt.textContent = t('ppg.cueAlign');
    } else if (phase === 'accepted') {
      cueTxt.textContent = t('ppg.cueDone');
    } else {
      cueTxt.textContent = t('ppg.cueRetry');
    }
  }

  function paintUi() {
    if (!bindEls()) return;
    paintRing();
    paintCue();
    if (btnStart) btnStart.hidden = phase !== 'idle';
    if (btnStop) btnStop.hidden = phase !== 'capturing' && phase !== 'requesting';
    if (btnRetry) btnRetry.hidden = phase !== 'rejected' && phase !== 'error';
    if (btnDone) btnDone.hidden = phase !== 'accepted' && phase !== 'rejected' && phase !== 'error';

    if (phase === 'idle' || phase === 'requesting') {
      if (valEl) valEl.textContent = String(Math.round(durationSec));
      if (subEl) subEl.textContent = 's';
      if (stateEl) stateEl.textContent = t('ppg.finderWait');
    } else if (phase === 'capturing') {
      const rem = Math.max(0, Math.ceil(durationSec - elapsedSec));
      if (valEl) valEl.textContent = String(rem);
      if (subEl) subEl.textContent = 's';
      if (stateEl) {
        if (!fingerDetected) {
          stateEl.textContent = t('ppg.finderAlign');
        } else if (sqiState === 'good') {
          stateEl.textContent = t('ppg.stateGood');
        } else if (sqiState === 'stabilizing') {
          stateEl.textContent = t('ppg.finderLocked');
        } else {
          stateEl.textContent = t('ppg.statePoor');
        }
      }
    } else if (phase === 'accepted') {
      if (lastResultBpm != null) {
        if (valEl) valEl.textContent = String(lastResultBpm);
        if (subEl) subEl.textContent = 'bpm';
        if (stateEl) stateEl.textContent = t('ppg.resultAccepted', { bpm: lastResultBpm });
      }
    } else if (phase === 'rejected') {
      if (valEl) valEl.textContent = '—';
      if (subEl) subEl.textContent = '';
      if (stateEl) stateEl.textContent = t('ppg.resultRejected');
    } else if (phase === 'error') {
      if (valEl) valEl.textContent = '—';
      if (subEl) subEl.textContent = '';
      if (stateEl && lastErrorCode) {
        if (lastErrorCode === 'PERMISSION_DENIED') stateEl.textContent = t('ppg.permDenied');
        else if (lastErrorCode === 'THERMAL_CUTOFF') stateEl.textContent = t('ppg.thermalCutoff');
        else stateEl.textContent = t('ppg.resultRejected');
      }
    }
  }

  function drawStar4(c, x, y, r, waistFactor) {
    const w = r * waistFactor;
    c.beginPath();
    c.moveTo(x, y - r);
    c.quadraticCurveTo(x + w, y - w, x + r, y);
    c.quadraticCurveTo(x + w, y + w, x, y + r);
    c.quadraticCurveTo(x - w, y + w, x - r, y);
    c.quadraticCurveTo(x - w, y - w, x, y - r);
    c.closePath();
    c.fill();
  }

  function renderFx() {
    if (!fxCtx || !fxCanvas) return;
    const c = fxCtx;
    const S = STAGE_SIZE;
    const cx = S * 0.5;
    const cy = S * 0.5;
    const att = isDayTheme ? 0.58 : 1;
    const ink = cachedInk;

    c.setTransform(fxDpr, 0, 0, fxDpr, 0, 0);
    c.clearRect(0, 0, S, S);

    // 1) Rotating 36-tick astrolabe calibration ring (radius 83..92.5px between aperture & progress arc)
    const tickCount = 36;
    const baseTickAlpha =
      phase === 'accepted'
        ? 0.42
        : phase === 'capturing'
          ? 0.24 + goodBlend * 0.24 + beatPulse * 0.14
          : 0.18 + 0.06 * Math.sin(idleBreath * 1.4);
    c.save();
    c.translate(cx, cy);
    c.rotate(dialAngle);
    for (let i = 0; i < tickCount; i++) {
      const a = (i / tickCount) * Math.PI * 2;
      const major = i % 3 === 0;
      const cardinal = i % 9 === 0;
      const r0 = major ? 83 : 85.5;
      const r1 = cardinal ? 92.5 : major ? 90.5 : 88.5;
      const alpha = Math.min(0.9, baseTickAlpha * (cardinal ? 1.55 : major ? 1.15 : 0.65));
      c.strokeStyle = 'rgba(' + ink + ',' + alpha.toFixed(3) + ')';
      c.lineWidth = cardinal ? 1.3 : major ? 0.95 : 0.65;
      c.beginPath();
      c.moveTo(Math.cos(a) * r0, Math.sin(a) * r0);
      c.lineTo(Math.cos(a) * r1, Math.sin(a) * r1);
      c.stroke();
    }
    c.restore();

    // Subtle breathing aperture calibration halo in idle / aligning
    if (phase === 'idle' || phase === 'requesting' || (phase === 'capturing' && !fingerDetected)) {
      const breath = 0.5 + 0.5 * Math.sin(idleBreath * 1.9);
      const rHalo = 76 + breath * 2.4;
      c.strokeStyle = 'rgba(' + ink + ',' + ((0.14 + 0.12 * breath) * att).toFixed(3) + ')';
      c.lineWidth = 0.85;
      c.beginPath();
      c.arc(cx, cy, rHalo, 0, Math.PI * 2);
      c.stroke();
    }

    // 2) Real-time monochrome PPG waveform ribbon across the lower optical chord (zero numeral overlap)
    if (phase === 'capturing' && waveSamples.length >= 2 && lockBlend > 0.03) {
      const apR = APERTURE_SIZE * 0.5 - 2;
      const chordOffset = 32;
      const waveY = cy + chordOffset;
      const halfSpan = Math.max(
        24,
        Math.sqrt(Math.max(0, apR * apR - chordOffset * chordOffset)) - 14
      );
      const xStart = cx - halfSpan;
      const xSpan = halfSpan * 2;
      const amp = 15 * lockBlend;

      c.save();
      c.beginPath();
      c.arc(cx, cy, apR, 0, Math.PI * 2);
      c.clip();

      // Horizontal datum hairline along the lower chord
      c.strokeStyle = 'rgba(' + ink + ',' + (0.14 * lockBlend).toFixed(3) + ')';
      c.lineWidth = 0.65;
      c.beginPath();
      c.moveTo(xStart, waveY);
      c.lineTo(xStart + xSpan, waveY);
      c.stroke();

      const n = Math.min(waveSamples.length, MAX_WAVE_LEN);
      for (let i = 0; i < n; i++) {
        ptsX[i] = xStart + (i / (n - 1)) * xSpan;
        ptsY[i] = waveY - waveSamples[i] * amp;
      }

      const traceSpline = () => {
        c.beginPath();
        c.moveTo(ptsX[0], ptsY[0]);
        for (let i = 1; i < n - 1; i++) {
          const mx = (ptsX[i] + ptsX[i + 1]) * 0.5;
          const my = (ptsY[i] + ptsY[i + 1]) * 0.5;
          c.quadraticCurveTo(ptsX[i], ptsY[i], mx, my);
        }
        c.lineTo(ptsX[n - 1], ptsY[n - 1]);
      };

      // Tapered monochrome horizontal gradient (soft tail -> luminous leading tip)
      const grad = c.createLinearGradient(xStart, waveY, xStart + xSpan, waveY);
      grad.addColorStop(0, 'rgba(' + ink + ',0.04)');
      grad.addColorStop(0.28, 'rgba(' + ink + ',' + (0.34 * lockBlend).toFixed(3) + ')');
      grad.addColorStop(0.78, 'rgba(' + ink + ',' + (0.78 * lockBlend).toFixed(3) + ')');
      grad.addColorStop(1, 'rgba(' + ink + ',' + (0.98 * lockBlend).toFixed(3) + ')');

      // Outer luminous glow ribbon
      c.lineCap = 'round';
      c.lineJoin = 'round';
      traceSpline();
      c.strokeStyle = 'rgba(' + ink + ',' + (0.18 * lockBlend * att).toFixed(3) + ')';
      c.lineWidth = 5.2;
      c.stroke();

      // Core monochrome pulse ribbon
      traceSpline();
      c.strokeStyle = grad;
      c.lineWidth = 1.85;
      c.stroke();

      // Luminous leading spark bead
      const lx = ptsX[n - 1];
      const ly = ptsY[n - 1];
      const sparkR = 8 + beatPulse * 4.5;
      const sg = c.createRadialGradient(lx, ly, 0, lx, ly, sparkR);
      sg.addColorStop(0, 'rgba(' + ink + ',' + (0.9 * lockBlend * att).toFixed(3) + ')');
      sg.addColorStop(0.42, 'rgba(' + ink + ',' + (0.28 * lockBlend * att).toFixed(3) + ')');
      sg.addColorStop(1, 'rgba(' + ink + ',0)');
      c.fillStyle = sg;
      c.beginPath();
      c.arc(lx, ly, sparkR, 0, Math.PI * 2);
      c.fill();

      c.fillStyle = 'rgba(' + ink + ',' + (0.98 * lockBlend).toFixed(3) + ')';
      c.beginPath();
      c.arc(lx, ly, 2.3 + beatPulse * 0.9, 0, Math.PI * 2);
      c.fill();

      c.restore();
    }

    // 3) Real peak-triggered concentric heartbeat shockwaves expanding from aperture rim
    for (let i = 0; i < shockwaves.length; i++) {
      const sw = shockwaves[i];
      const u = Math.max(0, Math.min(1, sw.t));
      const ease = 1 - Math.pow(1 - u, 3);
      const r = 76 + ease * 39;
      const alpha = (1 - u) * (1 - u) * 0.44 * sw.amp * att;
      if (alpha <= 0.004) continue;
      c.strokeStyle = 'rgba(' + ink + ',' + alpha.toFixed(3) + ')';
      c.lineWidth = 1.45 * (1 - u) + 0.35;
      c.beginPath();
      c.arc(cx, cy, r, 0, Math.PI * 2);
      c.stroke();
    }

    // 4) Concave 4-point starflare corona ignition at 0/90/180/270 deg on progress ring
    const ringR = (86 / 200) * S; // matches SVG r="86" in viewBox="0 0 200 200"
    const starVis = Math.max(goodBlend, acceptBurst);
    if (starVis > 0.02) {
      const baseStarR = 5.5 + goodBlend * 4.5 + beatPulse * 3.4 + acceptBurst * 9.5;
      const starAlpha = Math.min(1, (0.35 + goodBlend * 0.55 + acceptBurst * 0.45) * (isDayTheme ? 0.78 : 1));
      c.fillStyle = 'rgba(' + ink + ',' + starAlpha.toFixed(3) + ')';
      for (let q = 0; q < 4; q++) {
        const a = (q * Math.PI) / 2 - Math.PI / 2;
        const sx = cx + Math.cos(a) * ringR;
        const sy = cy + Math.sin(a) * ringR;
        drawStar4(c, sx, sy, baseStarR, STAR_WAIST);
      }
      if (acceptBurst > 0.02) {
        const bu = 1 - acceptBurst;
        const br = ringR + (1 - Math.pow(1 - bu, 3)) * 16;
        c.strokeStyle = 'rgba(' + ink + ',' + (acceptBurst * 0.48 * att).toFixed(3) + ')';
        c.lineWidth = 1.6 * acceptBurst + 0.4;
        c.beginPath();
        c.arc(cx, cy, br, 0, Math.PI * 2);
        c.stroke();
      }
    }
  }

  function needsLoop() {
    if (!isOpenFlag || document.hidden || isReduced()) return false;
    if (phase === 'idle' || phase === 'requesting' || phase === 'capturing') return true;
    const pDiff = Math.abs(dispProgress - targetProgress());
    return (
      acceptBurst > 0.004 ||
      shockwaves.length > 0 ||
      beatPulse > 0.006 ||
      pDiff > 0.001 ||
      Math.abs(dispProgressVel) > 0.002
    );
  }

  function tick(ts) {
    rafId = 0;
    if (!needsLoop()) return;

    const dt = Math.min(0.05, lastTs ? (ts - lastTs) / 1000 : 0.016);
    lastTs = ts;

    idleBreath += dt;
    const speed =
      phase === 'accepted'
        ? 0.04
        : phase === 'capturing'
          ? sqiState === 'good'
            ? 0.14
            : sqiState === 'stabilizing'
              ? 0.28
              : 0.18
          : phase === 'requesting'
            ? 0.24
            : 0.08;
    dialAngle = (dialAngle + dt * speed) % (Math.PI * 2);

    const lockTarget =
      phase === 'capturing' && fingerDetected
        ? sqiState === 'good'
          ? 1
          : sqiState === 'stabilizing'
            ? 0.86
            : 0.62
        : 0;
    lockBlend += (lockTarget - lockBlend) * (1 - Math.exp(-dt * (lockTarget > lockBlend ? 5.4 : 4.2)));

    const goodTarget =
      (phase === 'capturing' && sqiState === 'good') || phase === 'accepted' ? 1 : 0;
    goodBlend += (goodTarget - goodBlend) * (1 - Math.exp(-dt * 4.5));

    beatPulse *= Math.exp(-dt * 4.8);
    if (beatPulse < 0.002) beatPulse = 0;

    if (acceptBurst > 0) {
      acceptBurst = Math.max(0, acceptBurst - dt / 1.35);
    }

    // Critically damped spring interpolation for progress ring stroke
    const tgt = targetProgress();
    const force = (tgt - dispProgress) * 110 - dispProgressVel * 21;
    dispProgressVel += force * dt;
    dispProgress += dispProgressVel * dt;
    if (dispProgress < 0) {
      dispProgress = 0;
      if (dispProgressVel < 0) dispProgressVel = 0;
    } else if (dispProgress > 1) {
      dispProgress = 1;
      if (dispProgressVel > 0) dispProgressVel = 0;
    }
    applyArcStroke(dispProgress);

    // Advance heartbeat shockwaves
    let write = 0;
    for (let i = 0; i < shockwaves.length; i++) {
      const sw = shockwaves[i];
      sw.t += dt / sw.dur;
      if (sw.t < 1) shockwaves[write++] = sw;
    }
    shockwaves.length = write;

    // Synchronize SVG corona glow with real beats & SQI lock
    if (ringCorona) {
      const att = isDayTheme ? 0.52 : 1;
      const ambientWave = 0.5 + 0.5 * Math.sin(idleBreath * (sqiState === 'good' ? 3.2 : 2.1));
      const base =
        phase === 'accepted'
          ? (0.36 + 0.34 * acceptBurst) * att
          : sqiState === 'good'
            ? (0.26 + 0.14 * ambientWave + 0.24 * beatPulse) * att
            : sqiState === 'stabilizing'
              ? (0.1 + 0.12 * ambientWave + 0.14 * beatPulse) * att
              : 0;
      const scale =
        phase === 'accepted'
          ? 1 + acceptBurst * 0.06
          : 1 + beatPulse * 0.045 + ambientWave * (sqiState === 'good' ? 0.018 : 0.01);
      ringCorona.style.opacity = base.toFixed(3);
      ringCorona.style.transform = 'scale(' + scale.toFixed(4) + ')';
    }

    renderFx();

    if (needsLoop()) {
      rafId = requestAnimationFrame(tick);
    }
  }

  function ensureLoop() {
    if (needsLoop() && !rafId) {
      lastTs = 0;
      rafId = requestAnimationFrame(tick);
    }
  }

  function cancelDismiss() {
    if (dismissTimer) {
      clearTimeout(dismissTimer);
      dismissTimer = 0;
    }
  }

  async function startCapture() {
    if (!bindEls()) return;
    if (phase === 'requesting' || phase === 'capturing') return;
    cancelDismiss();
    readThemeTokens();
    sizeCanvases();
    wipeOpticalBuffers();
    phase = 'requesting';
    sqiState = 'poor';
    progress = 0;
    dispProgress = 0;
    dispProgressVel = 0;
    liveSqi = 0;
    elapsedSec = 0;
    durationSec = DEFAULT_SEC;
    lastResultBpm = null;
    lastErrorCode = '';
    applyArcStroke(0);
    paintUi();
    ensureLoop();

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
      phase = 'error';
      progress = 0;
      lastErrorCode =
        r && r.data && r.data.permissionGranted === false ? 'PERMISSION_DENIED' : 'START_FAILED';
      wipeOpticalBuffers();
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
    const wasActive = phase === 'capturing' || phase === 'requesting';
    phase = 'idle';
    sqiState = 'poor';
    progress = 0;
    lastResultBpm = null;
    lastErrorCode = '';
    wipeOpticalBuffers();
    if (wasActive) {
      try {
        if (core.api && core.api.ppg) await core.api.ppg.stop();
      } catch (_) {}
    }
    paintUi();
    ensureLoop();
  }

  function open(origin) {
    if (!bindEls()) return;
    if (!core.platform || !core.platform.has('supportsPpg')) return;
    cancelDismiss();
    stopLoop();
    readThemeTokens();
    sizeCanvases();
    wipeOpticalBuffers();

    isOpenFlag = true;
    phase = 'idle';
    sqiState = 'poor';
    progress = 0;
    dispProgress = 0;
    dispProgressVel = 0;
    liveSqi = 0;
    elapsedSec = 0;
    durationSec = DEFAULT_SEC;
    lastResultBpm = null;
    lastErrorCode = '';
    applyArcStroke(0);

    if (ringCorona) {
      ringCorona.style.opacity = '0';
      ringCorona.style.transform = '';
    }
    if (innerEl && origin && typeof origin.x === 'number' && typeof origin.y === 'number') {
      innerEl.style.transformOrigin = '50% 62%';
    } else if (innerEl) {
      innerEl.style.transformOrigin = '';
    }

    sheet.dataset.open = isReduced() ? 'true' : 'false';
    sheet.dataset.phase = 'idle';
    sheet.dataset.sqi = 'poor';
    sheet.dataset.locked = 'false';
    sheet.hidden = false;
    sheet.setAttribute('aria-hidden', 'false');
    sheet.removeAttribute('inert');
    document.body.classList.add('ppg-open');

    try {
      if (core.i18n && core.i18n.applyDom) core.i18n.applyDom(sheet);
    } catch (_) {}
    paintUi();
    renderFx();

    if (!isReduced()) {
      openRaf = requestAnimationFrame(() => {
        openRaf = 0;
        if (isOpenFlag && sheet) sheet.dataset.open = 'true';
      });
    }
    ensureLoop();

    if (btnStart && typeof btnStart.focus === 'function') {
      try {
        btnStart.focus({ preventScroll: true });
      } catch (_) {}
    }
  }

  // Smooth user-initiated dismissal: immediately stops camera & wipes RAM frames,
  // animates sheet out cleanly, then finishes synchronous close().
  function dismiss() {
    if (!isOpenFlag) {
      close();
      return;
    }
    const wasCapturing = phase === 'capturing' || phase === 'requesting';
    if (wasCapturing) {
      try {
        core.api && core.api.ppg && core.api.ppg.stop();
      } catch (_) {}
    }
    stopLoop();
    wipeOpticalBuffers();
    if (isReduced() || !sheet) {
      close();
      return;
    }
    sheet.dataset.open = 'false';
    cancelDismiss();
    dismissTimer = setTimeout(() => {
      dismissTimer = 0;
      close();
    }, 240);
  }

  // Strictly synchronous close & optical buffer wipe.
  function close() {
    cancelDismiss();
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
    dispProgress = 0;
    dispProgressVel = 0;
    liveSqi = 0;
    elapsedSec = 0;
    wipeOpticalBuffers();
    applyArcStroke(0);
    if (ringCorona) {
      ringCorona.style.opacity = '0';
      ringCorona.style.transform = '';
    }
    if (sheet) {
      sheet.hidden = true;
      sheet.setAttribute('aria-hidden', 'true');
      sheet.setAttribute('inert', '');
      sheet.dataset.open = 'false';
      sheet.dataset.phase = 'idle';
      sheet.dataset.sqi = 'poor';
      sheet.dataset.locked = 'false';
    }
    document.body.classList.remove('ppg-open');
  }

  function scrub() {
    close();
    lastResultBpm = null;
    lastErrorCode = '';
    if (valEl) valEl.textContent = '';
    if (subEl) subEl.textContent = '';
    if (stateEl) stateEl.textContent = '';
    if (cueTxt) cueTxt.textContent = '';
    const wrap = document.getElementById('ppg-entry-wrap');
    if (wrap) wrap.hidden = true;
  }

  function ingestWave(rawWave, detected) {
    if (!detected || !Array.isArray(rawWave) || rawWave.length === 0) {
      waveSamples.length = 0;
      wavePeakArmed = true;
      return;
    }
    const count = Math.min(rawWave.length, MAX_WAVE_LEN);
    const start = rawWave.length - count;
    waveSamples.length = count;
    for (let i = 0; i < count; i++) {
      const v = rawWave[start + i];
      waveSamples[i] = typeof v === 'number' && isFinite(v) ? Math.max(-1, Math.min(1, v)) : 0;
    }

    const tailVal = waveSamples[count - 1];
    if (tailVal < 0.12) {
      wavePeakArmed = true;
    }

    const now = performance.now();
    if (
      wavePeakArmed &&
      count >= 3 &&
      sqiState !== 'poor' &&
      now - lastBeatAt >= BEAT_REFRACTORY_MS
    ) {
      const scanFrom = Math.max(1, count - 4);
      for (let i = scanFrom; i <= count - 2; i++) {
        const curV = waveSamples[i];
        if (curV > 0.32 && curV > waveSamples[i - 1] && curV >= waveSamples[i + 1]) {
          lastBeatAt = now;
          wavePeakArmed = false;
          beatPulse = 1;
          if (shockwaves.length >= 6) shockwaves.shift();
          shockwaves.push({ t: 0, dur: 0.96, amp: sqiState === 'good' ? 1 : 0.68 });
          break;
        }
      }
    }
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
    fingerDetected =
      typeof p.fingerDetected === 'boolean'
        ? p.fingerDetected
        : sqiState === 'good' || sqiState === 'stabilizing';

    if (typeof p.lumaFrame === 'string' && p.lumaFrame) {
      decodeLumaFrame(p.lumaFrame, p.lumaSize);
    }
    ingestWave(p.wave, fingerDetected);

    paintUi();
    ensureLoop();
  }

  function onResult(p) {
    if (!isOpenFlag || !p) return;
    const accepted = !!p.accepted;
    phase = accepted ? 'accepted' : 'rejected';
    sqiState = accepted ? 'good' : 'poor';
    progress = accepted ? 1 : 0;
    fingerDetected = false;
    waveSamples.length = 0;

    // Wipe live optical viewfinder RAM immediately when measurement finishes
    if (lumaImgData && lumaImgData.data) lumaImgData.data.fill(0);
    if (offCtx && offCanvas) offCtx.clearRect(0, 0, offCanvas.width, offCanvas.height);
    if (finderCtx && finderCanvas) {
      finderCtx.setTransform(1, 0, 0, 1, 0, 0);
      finderCtx.clearRect(0, 0, finderCanvas.width, finderCanvas.height);
    }
    hasLiveFrame = false;

    if (accepted && typeof p.bpm === 'number' && isFinite(p.bpm)) {
      const bpmRounded = Math.round(p.bpm);
      lastResultBpm = bpmRounded;
      lastErrorCode = '';
      acceptBurst = isReduced() ? 0 : 1;
      if (!isReduced()) {
        if (shockwaves.length >= 6) shockwaves.shift();
        shockwaves.push({ t: 0, dur: 1.15, amp: 1 });
      }
      if (valEl) valEl.textContent = String(bpmRounded);
      if (subEl) subEl.textContent = 'bpm';
      if (stateEl) stateEl.textContent = t('ppg.resultAccepted', { bpm: bpmRounded });
      if (core.buzz) core.buzz(12);
      if (core.api && core.api.hydrate) {
        core.api.hydrate().then(() => core.commit('api'), () => {});
      }
    } else {
      lastResultBpm = null;
      lastErrorCode = '';
      acceptBurst = 0;
      if (valEl) valEl.textContent = '—';
      if (subEl) subEl.textContent = '';
      if (stateEl) stateEl.textContent = t('ppg.resultRejected');
    }
    paintUi();
    ensureLoop();
  }

  function onError(p) {
    if (!isOpenFlag || !p) return;
    phase = 'error';
    sqiState = 'poor';
    progress = 0;
    lastResultBpm = null;
    lastErrorCode = (p && p.code) || 'ERROR';
    wipeOpticalBuffers();
    if (valEl) valEl.textContent = '—';
    if (subEl) subEl.textContent = '';
    if (stateEl) {
      if (p.code === 'PERMISSION_DENIED') stateEl.textContent = t('ppg.permDenied');
      else if (p.code === 'THERMAL_CUTOFF') stateEl.textContent = t('ppg.thermalCutoff');
      else stateEl.textContent = t('ppg.resultRejected');
    }
    paintUi();
    ensureLoop();
  }

  if (typeof PIQCore !== 'undefined' && PIQCore && typeof PIQCore.onEvent === 'function') {
    PIQCore.onEvent('ppg:sample', onSample);
    PIQCore.onEvent('ppg:result', onResult);
    PIQCore.onEvent('ppg:error', onError);
  }

  document.addEventListener('visibilitychange', () => {
    if (document.hidden && isOpenFlag) {
      stopLoop();
      if (phase === 'capturing' || phase === 'requesting') {
        try {
          core.api && core.api.ppg && core.api.ppg.stop();
        } catch (_) {}
        phase = 'idle';
        sqiState = 'poor';
        progress = 0;
        dispProgress = 0;
        dispProgressVel = 0;
        wipeOpticalBuffers();
        applyArcStroke(0);
        paintUi();
      }
    } else if (!document.hidden && isOpenFlag) {
      ensureLoop();
    }
  });

  document.addEventListener('keydown', e => {
    if (e.key === 'Escape' && isOpenFlag) {
      e.preventDefault();
      dismiss();
    }
  });

  core.on('lang', () => {
    if (isOpenFlag) paintUi();
  });

  core.on('theme', () => {
    readThemeTokens();
    if (isOpenFlag) renderFx();
  });

  core.ppg = {
    open,
    close,
    scrub,
    isOpen: () => isOpenFlag
  };
})();
