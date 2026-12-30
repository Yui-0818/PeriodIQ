/* ===== ppg.js =====
 * Full-screen Astral liquid-glass PPG capture sheet controller with high-clarity
 * 64x64 / dynamic-size RAM-only monochrome optical viewfinder (p5..p95 Leica stretch),
 * two-stage aligning -> measuring choreography, real-time PPG pulse waveform ribbon,
 * peak-triggered heartbeat shockwaves, rotating 36-tick astrolabe calibration dial,
 * optical shutter iris awakening, concave 4-point starflare corona ignition, and
 * unhurried ceremonial 3-phase lifecycle animations (1050ms open, 950ms shutter start, 760ms close).
 * Strict Monochrome (DNA.md): zero accent colors; uses var(--ink) & var(--bg) only.
 * Zero idle CPU (rAF pauses on document.hidden & stops immediately on hide/lock/settle).
 * Lives in js/core/ to keep js/pages/ at 15 files per i18n_gate_test.dart Gate W5.
 */
(function () {
  'use strict';

  if (typeof core === 'undefined' || !core) return;

  const CIRC = 2 * Math.PI * 86;
  const DEFAULT_SEC = 18;
  const BEAD_COUNT = 18;
  const STAGE_SIZE = 252;
  const APERTURE_SIZE = 168;
  const MAX_WAVE_LEN = 48;
  const BEAT_REFRACTORY_MS = 420;
  const DISMISS_MS = 760;
  const OPEN_SWEEP_DUR = 1.35;
  const SHUTTER_DUR = 0.95;
  const IRIS_DUR = 0.95;
  const IRIS_MIN_R = 14;

  let sheet = null,
    innerEl = null,
    hdEl = null,
    stageEl = null,
    statusStripEl = null,
    actsEl = null,
    finderCanvas = null,
    finderCtx = null,
    fxCanvas = null,
    fxCtx = null,
    ringArc = null,
    ringCorona = null,
    valEl = null,
    subEl = null,
    liveEl = null,
    cueTxt = null,
    stateEl = null,
    btnStart = null,
    btnStop = null,
    btnRetry = null,
    btnDone = null,
    btnClose = null,
    infoBtn = null,
    infoPop = null;

  // Single pre-allocated offscreen decode buffer (RAM-only, wiped on close/scrub/resize).
  let offCanvas = null,
    offCtx = null,
    lumaImgData = null,
    lumaDim = 0;

  let isOpenFlag = false,
    isClosing = false,
    phase = 'idle', // 'idle' | 'requesting' | 'capturing' | 'accepted' | 'rejected' | 'error'
    captureStage = 'idle', // 'idle' | 'aligning' | 'measuring' | 'done'
    sqiState = 'poor',
    fingerDetected = false,
    aeLocked = false,
    liveBpm = null,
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
    stallTimer = 0,
    captureGen = 0,
    lastTs = 0,
    dialAngle = 0,
    dialVel = 0,
    dialImpulse = 0,
    openSweep = 1,
    shutterT = 1,
    irisReveal = 1,
    idleBreath = 0,
    lockBlend = 0,
    goodBlend = 0,
    beatPulse = 0,
    acceptBurst = 0,
    lastBeatAt = 0,
    wavePeakArmed = true,
    lastResultBpm = null,
    lastErrorCode = '',
    lastErrorMessage = '',
    lumaMinSmooth = null,
    lumaMaxSmooth = null,
    cachedInk = '255,255,255',
    cachedBg = '0,0,0',
    isDayTheme = false,
    fxDpr = 1;

  const lumaHist = new Uint16Array(256);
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
      // Wipe previous resolution buffer before resizing cleanly.
      if (lumaImgData && lumaImgData.data) {
        lumaImgData.data.fill(0);
      }
      if (offCtx && offCanvas) {
        offCtx.clearRect(0, 0, offCanvas.width, offCanvas.height);
      }
      if (!offCanvas) offCanvas = document.createElement('canvas');
      offCanvas.width = dim;
      offCanvas.height = dim;
      offCtx = offCanvas.getContext('2d', { willReadFrequently: false });
      if (!offCtx) return false;
      lumaImgData = offCtx.createImageData(dim, dim);
      lumaDim = dim;
      lumaMinSmooth = null;
      lumaMaxSmooth = null;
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
    lumaHist.fill(0);
    waveSamples.length = 0;
    shockwaves.length = 0;
    ptsX.fill(0);
    ptsY.fill(0);
    hasLiveFrame = false;
    fingerDetected = false;
    aeLocked = false;
    liveBpm = null;
    lockBlend = 0;
    goodBlend = 0;
    beatPulse = 0;
    acceptBurst = 0;
    lastBeatAt = 0;
    wavePeakArmed = true;
    lumaMinSmooth = null;
    lumaMaxSmooth = null;
  }

  function presentFinderFrame() {
    if (!hasLiveFrame || !offCanvas || !finderCtx || !finderCanvas) return;
    const w = finderCanvas.width;
    const h = finderCanvas.height;
    if (w <= 0 || h <= 0) return;

    finderCtx.setTransform(1, 0, 0, 1, 0, 0);
    finderCtx.imageSmoothingEnabled = true;
    try {
      finderCtx.imageSmoothingQuality = 'high';
    } catch (_) {}
    finderCtx.clearRect(0, 0, w, h);

    if (!isReduced() && irisReveal < 0.999) {
      const clamped = Math.max(0, Math.min(1, irisReveal));
      const u = 1 - Math.pow(1 - clamped, 4);
      const rMin = (IRIS_MIN_R / APERTURE_SIZE) * w;
      const r = Math.max(1, rMin + (w * 0.5 - rMin) * u);
      finderCtx.save();
      finderCtx.beginPath();
      finderCtx.arc(w * 0.5, h * 0.5, r, 0, Math.PI * 2);
      finderCtx.clip();
      finderCtx.drawImage(offCanvas, 0, 0, w, h);
      finderCtx.restore();

      const rimAlpha = Math.sin(clamped * Math.PI) * (isDayTheme ? 0.36 : 0.54);
      if (rimAlpha > 0.008) {
        finderCtx.strokeStyle = 'rgba(' + cachedInk + ',' + rimAlpha.toFixed(3) + ')';
        finderCtx.lineWidth = Math.max(1, fxDpr * (1.25 - u * 0.45));
        finderCtx.beginPath();
        finderCtx.arc(w * 0.5, h * 0.5, Math.max(0.5, r - fxDpr * 0.6), 0, Math.PI * 2);
        finderCtx.stroke();
      }
    } else {
      finderCtx.drawImage(offCanvas, 0, 0, w, h);
    }
  }

  function decodeLumaFrame(b64, size) {
    if (typeof b64 !== 'string' || !b64 || !finderCtx || !finderCanvas) return;
    let bin = '';
    try {
      bin = atob(b64);
    } catch (_) {
      return;
    }
    let dim =
      typeof size === 'number' && isFinite(size) && size >= 8 && size <= 128
        ? Math.floor(size)
        : 0;
    if (!dim) {
      const side = Math.round(Math.sqrt(bin.length));
      dim = side >= 8 && side <= 128 && side * side === bin.length ? side : 32;
    }
    const pxCount = dim * dim;
    if (bin.length < pxCount) return;
    if (!ensureOffscreenBuffer(dim)) return;

    // Display-only p5..p95 percentile contrast stretch + crisp Leica-monochrome S-curve gamma.
    // Purely visual; never modifies DSP scalars.
    lumaHist.fill(0);
    for (let i = 0; i < pxCount; i++) {
      lumaHist[bin.charCodeAt(i) & 255]++;
    }
    const p5Target = Math.max(1, Math.floor(pxCount * 0.05));
    const p95Target = Math.max(p5Target + 1, Math.floor(pxCount * 0.95));
    let acc = 0;
    let p5 = 0;
    let p95 = 255;
    let foundLo = false;
    for (let v = 0; v < 256; v++) {
      acc += lumaHist[v];
      if (!foundLo && acc >= p5Target) {
        p5 = v;
        foundLo = true;
      }
      if (acc >= p95Target) {
        p95 = v;
        break;
      }
    }

    if (lumaMinSmooth === null || lumaMaxSmooth === null) {
      lumaMinSmooth = p5;
      lumaMaxSmooth = p95;
    } else {
      lumaMinSmooth += (p5 - lumaMinSmooth) * 0.28;
      lumaMaxSmooth += (p95 - lumaMaxSmooth) * 0.28;
    }
    let lo = lumaMinSmooth;
    let hi = lumaMaxSmooth;
    if (hi - lo < 28) {
      const mid = (lo + hi) * 0.5;
      lo = Math.max(0, mid - 14);
      hi = Math.min(255, lo + 28);
      lo = Math.max(0, hi - 28);
    }
    const invSpan = 1 / Math.max(28, hi - lo);

    const data = lumaImgData.data;
    const floorVal = isDayTheme ? 18 : 8;
    const spanVal = isDayTheme ? 232 : 244;
    const gamma = isDayTheme ? 0.92 : 0.86;

    for (let i = 0; i < pxCount; i++) {
      const raw = bin.charCodeAt(i) & 255;
      let norm = (raw - lo) * invSpan;
      if (norm < 0) norm = 0;
      else if (norm > 1) norm = 1;
      // Preserve true scene brightness cue while maximizing monochrome micro-contrast
      const y = norm * 0.84 + (raw / 255) * 0.16;
      const sCurve = y * y * (3 - 2 * y);
      const curved = y * 0.45 + sCurve * 0.55;
      const v = Math.round(floorVal + Math.pow(curved, gamma) * spanVal);
      const o = i << 2;
      data[o] = v;
      data[o + 1] = v;
      data[o + 2] = v;
      data[o + 3] = 255;
    }
    offCtx.putImageData(lumaImgData, 0, 0);
    hasLiveFrame = true;
    presentFinderFrame();
  }

  function bindEls() {
    if (sheet) return true;
    sheet = document.getElementById('ppg-sheet');
    if (!sheet) return false;
    innerEl = sheet.querySelector('.ppg-inner');
    hdEl = sheet.querySelector('.ppg-hd');
    stageEl = sheet.querySelector('.ppg-stage');
    statusStripEl = sheet.querySelector('.ppg-status-strip');
    actsEl = sheet.querySelector('.ppg-acts');
    finderCanvas = document.getElementById('ppg-finder');
    finderCtx = finderCanvas ? finderCanvas.getContext('2d') : null;
    fxCanvas = document.getElementById('ppg-fx');
    fxCtx = fxCanvas ? fxCanvas.getContext('2d') : null;
    ringArc = document.getElementById('ppg-ring-arc');
    ringCorona = document.getElementById('ppg-ring-corona');
    valEl = document.getElementById('ppg-val');
    subEl = document.getElementById('ppg-sub');
    liveEl = document.getElementById('ppg-live');
    cueTxt = document.getElementById('ppg-cue-txt');
    stateEl = document.getElementById('ppg-state');
    btnStart = document.getElementById('ppg-start');
    btnStop = document.getElementById('ppg-stop');
    btnRetry = document.getElementById('ppg-retry');
    btnDone = document.getElementById('ppg-done');
    btnClose = document.getElementById('ppg-close');
    infoBtn = document.getElementById('ppg-info-btn');
    infoPop = document.getElementById('ppg-info-pop');

    if (btnStart) btnStart.onclick = startCapture;
    if (btnStop) btnStop.onclick = stopCapture;
    if (btnRetry) btnRetry.onclick = startCapture;
    if (btnDone) btnDone.onclick = dismiss;
    if (btnClose) btnClose.onclick = dismiss;
    if (infoBtn && infoPop) {
      infoBtn.onclick = () => {
        const nextOpen = infoPop.hidden || infoBtn.getAttribute('aria-expanded') !== 'true';
        if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
          PIQMotion.disclosure(infoPop, nextOpen, {
            trigger: infoBtn,
            tier: 'popover',
            clipParent: innerEl,
            siblings: [hdEl, stageEl, statusStripEl, actsEl].filter(Boolean),
            durOpen: 480,
            durClose: 400
          });
        } else {
          infoPop.hidden = !nextOpen;
          infoBtn.setAttribute('aria-expanded', nextOpen ? 'true' : 'false');
        }
        if (core.buzz) core.buzz(4);
      };
    }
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
    if (phase === 'capturing' && captureStage === 'measuring') {
      return Math.max(0.02, Math.min(1, progress));
    }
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
    const measuring = phase === 'capturing' && captureStage === 'measuring';
    sheet.dataset.sqi = sqiState;
    sheet.dataset.phase = phase;
    sheet.dataset.stage = captureStage;
    sheet.dataset.locked = measuring ? 'true' : 'false';

    if (isReduced()) {
      dispProgress = targetProgress();
      dispProgressVel = 0;
      lockBlend = measuring ? (sqiState === 'good' ? 1 : sqiState === 'stabilizing' ? 0.88 : 0.72) : 0;
      goodBlend = (measuring && sqiState === 'good') || phase === 'accepted' ? 1 : 0;
      applyArcStroke(dispProgress);
      renderFx();
    }
    if (ringCorona) {
      const att = isDayTheme ? 0.52 : 1;
      const baseOp =
        phase === 'accepted'
          ? 0.52 * att
          : measuring && sqiState === 'good'
            ? 0.4 * att
            : measuring && sqiState === 'stabilizing'
              ? 0.18 * att
              : 0;
      ringCorona.style.opacity = baseOp.toFixed(3);
    }
  }

  function paintCue() {
    if (!cueTxt) return;
    if (phase === 'idle') {
      cueTxt.textContent = t('ppg.cueReady');
    } else if (phase === 'requesting') {
      cueTxt.textContent = t('ppg.cueAlign');
    } else if (phase === 'capturing') {
      if (captureStage === 'aligning') {
        cueTxt.textContent = fingerDetected ? t('ppg.cueStabilizing') : t('ppg.cueAlign');
      } else if (sqiState === 'good') {
        cueTxt.textContent = t('ppg.cueLocked');
      } else if (sqiState === 'stabilizing') {
        cueTxt.textContent = t('ppg.cueStabilizing');
      } else {
        cueTxt.textContent = t('ppg.cueLocked');
      }
    } else if (phase === 'accepted') {
      cueTxt.textContent = t('ppg.cueDone');
    } else {
      cueTxt.textContent = t('ppg.cueRetry');
    }
  }

  function paintLiveBpm() {
    if (!liveEl) return;
    const showLive =
      phase === 'capturing' &&
      captureStage === 'measuring' &&
      typeof liveBpm === 'number' &&
      isFinite(liveBpm);
    if (showLive) {
      liveEl.textContent = '· ' + liveBpm + ' bpm';
      liveEl.dataset.on = 'true';
    } else {
      liveEl.dataset.on = 'false';
      if (phase !== 'capturing') liveEl.textContent = '';
    }
  }

  function paintUi() {
    if (!bindEls()) return;
    paintRing();
    paintCue();
    paintLiveBpm();
    if (btnStart) btnStart.hidden = phase !== 'idle';
    if (btnStop) btnStop.hidden = phase !== 'capturing' && phase !== 'requesting';
    if (btnRetry) btnRetry.hidden = phase !== 'rejected' && phase !== 'error';
    if (btnDone) btnDone.hidden = phase !== 'accepted' && phase !== 'rejected' && phase !== 'error';

    if (phase === 'idle') {
      if (valEl) valEl.textContent = String(Math.round(durationSec));
      if (subEl) subEl.textContent = 's';
      if (stateEl) stateEl.textContent = t('ppg.finderWait');
    } else if (phase === 'requesting') {
      if (valEl) valEl.textContent = String(Math.round(durationSec));
      if (subEl) subEl.textContent = 's';
      if (stateEl) stateEl.textContent = t('ppg.finderAlign');
    } else if (phase === 'capturing') {
      const rem =
        captureStage === 'aligning'
          ? Math.round(durationSec)
          : Math.max(0, Math.ceil(durationSec - elapsedSec));
      if (valEl) valEl.textContent = String(rem);
      if (subEl) subEl.textContent = 's';
      if (stateEl) {
        if (captureStage === 'aligning') {
          stateEl.textContent = fingerDetected
            ? t('ppg.stateStabilizing')
            : t('ppg.finderAlign');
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
        else stateEl.textContent = lastErrorMessage || t('ppg.resultRejected');
      }
    }
  }

  function emitSkyWave() {
    if (isReduced() || !core || typeof core.wave !== 'function') return;
    const target = stageEl || innerEl;
    if (target && typeof target.getBoundingClientRect === 'function') {
      const r = target.getBoundingClientRect();
      if (r.width > 0 && r.height > 0) {
        core.wave(r.left + r.width * 0.5, r.top + r.height * 0.5);
        return;
      }
    }
    core.wave(window.innerWidth * 0.5, window.innerHeight * 0.48);
  }

  function renderFx() {
    if (!fxCtx || !fxCanvas) return;
    const c = fxCtx;
    const S = STAGE_SIZE;
    const cx = S * 0.5;
    const cy = S * 0.5;
    const apR = APERTURE_SIZE * 0.5;
    const att = isDayTheme ? 0.58 : 1;
    const ink = cachedInk;
    const measuring = phase === 'capturing' && captureStage === 'measuring';

    c.setTransform(fxDpr, 0, 0, fxDpr, 0, 0);
    c.clearRect(0, 0, S, S);

    // 1) 18-second celestial time-bead orbital track (r = 96.5px around progress orbit)
    //    Each bead illuminates smoothly from hollow ring -> luminous solid bead second by second.
    const beadR = 96.5;
    const sweepEase = openSweep >= 1 ? 1 : 1 - Math.pow(1 - openSweep, 3);
    const activeSec =
      phase === 'accepted'
        ? BEAD_COUNT
        : measuring
          ? Math.max(0, Math.min(BEAD_COUNT, dispProgress * BEAD_COUNT))
          : 0;

    // Whisper-fine outer orbital guide hairline connecting the 18 time beads
    c.strokeStyle = 'rgba(' + ink + ',' + ((0.09 + goodBlend * 0.08) * sweepEase).toFixed(3) + ')';
    c.lineWidth = 0.65;
    c.beginPath();
    c.arc(cx, cy, beadR, -Math.PI * 0.5, -Math.PI * 0.5 + Math.PI * 2 * sweepEase);
    c.stroke();

    for (let i = 0; i < BEAD_COUNT; i++) {
      const frac = i / BEAD_COUNT;
      let sweepMul = 1;
      let sweepGlow = 0;
      if (sweepEase < 1) {
        const d = (sweepEase - frac) * 3.8;
        if (d <= 0) continue;
        sweepMul = Math.min(1, d);
        sweepGlow = Math.max(0, 1 - Math.abs(d - 0.5) * 1.5) * 0.36;
      }
      const a = frac * Math.PI * 2 - Math.PI * 0.5;
      const bx = cx + Math.cos(a) * beadR;
      const by = cy + Math.sin(a) * beadR;
      const lit = phase === 'accepted' ? 1 : Math.max(0, Math.min(1, activeSec - i));
      const isHead = measuring && i === Math.min(BEAD_COUNT - 1, Math.floor(activeSec));
      const breath = 0.5 + 0.5 * Math.sin(idleBreath * 1.35 - frac * Math.PI * 2);
      const cardinal = i % 3 === 0;

      if (lit > 0.04) {
        const haloR = (4.8 + lit * 4.2 + (isHead ? beatPulse * 3.5 : beatPulse * 1.2)) * (cardinal ? 1.15 : 1);
        const haloA = (0.18 + lit * 0.28 + (isHead ? 0.16 : 0)) * sweepMul * att;
        if (typeof PIQStarAtlas !== 'undefined' && PIQStarAtlas.drawGlow) {
          PIQStarAtlas.drawGlow(c, ink, bx, by, haloR, haloA);
        }
        c.fillStyle = 'rgba(' + ink + ',' + Math.min(1, (0.38 + lit * 0.6 + sweepGlow) * sweepMul).toFixed(3) + ')';
        c.beginPath();
        c.arc(bx, by, (cardinal ? 2.15 : 1.75) + lit * 0.75 + (isHead ? beatPulse * 0.65 : 0), 0, Math.PI * 2);
        c.fill();
      } else {
        const ringAlpha = Math.min(
          0.78,
          ((cardinal ? 0.34 : 0.2) + breath * 0.12 + sweepGlow) * sweepMul
        );
        c.strokeStyle = 'rgba(' + ink + ',' + ringAlpha.toFixed(3) + ')';
        c.lineWidth = cardinal ? 1.05 : 0.8;
        c.beginPath();
        c.arc(bx, by, cardinal ? 2.2 : 1.75, 0, Math.PI * 2);
        c.stroke();
      }
    }

    // 2) Optical shutter iris awakening bloom on Start (0.95s ease-out-quart r = 14 -> 84px)
    if (shutterT < 0.999) {
      const clampedS = Math.max(0, Math.min(1, shutterT));
      const u1 = 1 - Math.pow(1 - clampedS, 4);
      const rIris = IRIS_MIN_R + (apR - IRIS_MIN_R) * u1;
      const aIris = Math.sin(clampedS * Math.PI) * 0.62 * att;
      if (aIris > 0.005) {
        c.strokeStyle = 'rgba(' + ink + ',' + aIris.toFixed(3) + ')';
        c.lineWidth = 1.85 * (1 - u1 * 0.62);
        c.beginPath();
        c.arc(cx, cy, rIris, 0, Math.PI * 2);
        c.stroke();
      }
    }

    // Subtle breathing eclipse aperture halo in idle / aligning
    if (phase === 'idle' || phase === 'requesting' || captureStage === 'aligning') {
      const breath = 0.5 + 0.5 * Math.sin(idleBreath * 1.15);
      const rHalo = apR + 1.4 + breath * 2.4;
      c.strokeStyle = 'rgba(' + ink + ',' + ((0.14 + 0.12 * breath) * att).toFixed(3) + ')';
      c.lineWidth = 0.85;
      c.beginPath();
      c.arc(cx, cy, rHalo, 0, Math.PI * 2);
      c.stroke();
    }

    // 3) Real-time monochrome PPG waveform ribbon across the lower optical chord (cy + 32, zero numeral overlap)
    if (measuring && waveSamples.length >= 2 && lockBlend > 0.03) {
      const clipR = apR - 3;
      const chordOffset = 32;
      const waveY = cy + chordOffset;
      const halfSpan = Math.max(
        28,
        Math.sqrt(Math.max(0, clipR * clipR - chordOffset * chordOffset)) - 10
      );
      const xStart = cx - halfSpan;
      const xSpan = halfSpan * 2;
      const amp = 16 * lockBlend;

      c.save();
      c.beginPath();
      c.arc(cx, cy, clipR, 0, Math.PI * 2);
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

    // 4) Concentric hairline shockwaves (Start shutter double-pulse & peak-triggered heartbeat ripples)
    for (let i = 0; i < shockwaves.length; i++) {
      const sw = shockwaves[i];
      if (sw.delay && sw.delay > 0) continue;
      const u = Math.max(0, Math.min(1, sw.t));
      const ease = sw.quart ? 1 - Math.pow(1 - u, 4) : 1 - Math.pow(1 - u, 3);
      const r0 = typeof sw.r0 === 'number' ? sw.r0 : apR;
      const span = typeof sw.span === 'number' ? sw.span : 40;
      const r = r0 + ease * span;
      const fade = sw.quart ? Math.pow(1 - u, 2.2) * Math.min(1, u * 7) : (1 - u) * (1 - u);
      const alpha = fade * (sw.quart ? 0.38 : 0.44) * sw.amp * att;
      if (alpha <= 0.004) continue;
      const baseW = typeof sw.width === 'number' ? sw.width : 1.45;
      c.strokeStyle = 'rgba(' + ink + ',' + alpha.toFixed(3) + ')';
      c.lineWidth = baseW * (1 - u) + 0.3;
      c.beginPath();
      c.arc(cx, cy, r, 0, Math.PI * 2);
      c.stroke();
    }

    // 5) Serene celestial eclipse syzygy corona on good signal lock & accepted completion
    const ringR = (86 / 200) * S;
    const coronaVis = Math.max(goodBlend, acceptBurst);
    if (coronaVis > 0.02) {
      const orbitA = dialAngle * 0.65 - Math.PI * 0.5;
      const pulseR = ringR + 2.5 + beatPulse * 4.5 + acceptBurst * 10;
      c.strokeStyle = 'rgba(' + ink + ',' + ((0.18 + goodBlend * 0.22 + acceptBurst * 0.34) * att).toFixed(3) + ')';
      c.lineWidth = 0.9 + beatPulse * 0.55;
      c.beginPath();
      c.arc(cx, cy, pulseR, 0, Math.PI * 2);
      c.stroke();

      // Orbiting twin eclipse nodes gliding softly along the syzygy halo
      for (let q = 0; q < 2; q++) {
        const a = orbitA + q * Math.PI;
        const nx = cx + Math.cos(a) * pulseR;
        const ny = cy + Math.sin(a) * pulseR;
        if (typeof PIQStarAtlas !== 'undefined' && PIQStarAtlas.drawGlow) {
          PIQStarAtlas.drawGlow(c, ink, nx, ny, 7 + beatPulse * 3.5, (0.34 + goodBlend * 0.3) * att);
        }
        c.fillStyle = 'rgba(' + ink + ',' + Math.min(1, 0.5 + goodBlend * 0.45 + acceptBurst * 0.3).toFixed(3) + ')';
        c.beginPath();
        c.arc(nx, ny, 2.2 + beatPulse * 0.7, 0, Math.PI * 2);
        c.fill();
      }
      if (acceptBurst > 0.02) {
        const bu = 1 - acceptBurst;
        const br = ringR + (1 - Math.pow(1 - bu, 3)) * 20;
        c.strokeStyle = 'rgba(' + ink + ',' + (acceptBurst * 0.48 * att).toFixed(3) + ')';
        c.lineWidth = 1.6 * acceptBurst + 0.4;
        c.beginPath();
        c.arc(cx, cy, br, 0, Math.PI * 2);
        c.stroke();
      }
    }
  }

  function needsLoop() {
    if (!isOpenFlag || isClosing || document.hidden || isReduced()) return false;
    if (phase === 'idle' || phase === 'requesting' || phase === 'capturing') return true;
    const pDiff = Math.abs(dispProgress - targetProgress());
    return (
      openSweep < 1 ||
      shutterT < 1 ||
      irisReveal < 1 ||
      dialVel > 0.004 ||
      dialImpulse > 0.004 ||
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

    if (openSweep < 1) {
      openSweep = Math.min(1, openSweep + dt / OPEN_SWEEP_DUR);
    }
    if (shutterT < 1) {
      shutterT = Math.min(1, shutterT + dt / SHUTTER_DUR);
    }
    const prevIris = irisReveal;
    if (irisReveal < 1) {
      irisReveal = Math.min(1, irisReveal + dt / IRIS_DUR);
      if (hasLiveFrame && irisReveal !== prevIris) {
        presentFinderFrame();
      }
    }

    const measuring = phase === 'capturing' && captureStage === 'measuring';
    const baseSpeed =
      phase === 'accepted'
        ? 0.032
        : measuring
          ? sqiState === 'good'
            ? 0.1
            : sqiState === 'stabilizing'
              ? 0.16
              : 0.13
          : captureStage === 'aligning'
            ? 0.15
            : 0.055;
    // Smooth two-stage orbital surge: effortless C1 acceleration + dreamy ~1.5s glide to rest
    dialImpulse *= Math.exp(-dt * 2.1);
    if (dialImpulse < 0.002) dialImpulse = 0;
    dialVel += (dialImpulse - dialVel) * (1 - Math.exp(-dt * 5.2));
    if (dialImpulse === 0 && dialVel < 0.002) dialVel = 0;
    dialAngle = (dialAngle + dt * (baseSpeed + dialVel)) % (Math.PI * 2);

    const lockTarget = measuring
      ? sqiState === 'good'
        ? 1
        : sqiState === 'stabilizing'
          ? 0.88
          : 0.72
      : 0;
    lockBlend +=
      (lockTarget - lockBlend) * (1 - Math.exp(-dt * (lockTarget > lockBlend ? 3.6 : 3.0)));

    const goodTarget = (measuring && sqiState === 'good') || phase === 'accepted' ? 1 : 0;
    goodBlend += (goodTarget - goodBlend) * (1 - Math.exp(-dt * 3.2));

    beatPulse *= Math.exp(-dt * 3.6);
    if (beatPulse < 0.002) beatPulse = 0;

    if (acceptBurst > 0) {
      acceptBurst = Math.max(0, acceptBurst - dt / 1.85);
    }

    // Critically damped spring interpolation for progress ring stroke
    const tgt = targetProgress();
    const force = (tgt - dispProgress) * 72 - dispProgressVel * 17;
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

    // Advance concentric shutter & heartbeat shockwaves
    let write = 0;
    for (let i = 0; i < shockwaves.length; i++) {
      const sw = shockwaves[i];
      if (sw.delay && sw.delay > 0) {
        sw.delay -= dt;
        if (sw.delay < 0) {
          sw.t += -sw.delay / sw.dur;
          sw.delay = 0;
        }
      } else {
        sw.t += dt / sw.dur;
      }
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
          : measuring && sqiState === 'good'
            ? (0.26 + 0.14 * ambientWave + 0.24 * beatPulse) * att
            : measuring && sqiState === 'stabilizing'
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

  function closeInfoPop(instant) {
    if (!infoPop) return;
    if (instant || infoPop.hidden) {
      if (infoBtn) infoBtn.setAttribute('aria-expanded', 'false');
      if (typeof infoPop.getAnimations === 'function') {
        try {
          infoPop.getAnimations().forEach(a => {
            a.onfinish = null;
            a.cancel();
          });
        } catch (_) {}
      }
      infoPop.hidden = true;
      infoPop.style.clipPath = '';
      infoPop.style.opacity = '';
      infoPop.style.transform = '';
      return;
    }
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(infoPop, false, {
        trigger: infoBtn,
        tier: 'popover',
        clipParent: innerEl,
        siblings: [hdEl, stageEl, statusStripEl, actsEl].filter(Boolean),
        durClose: 400
      });
    } else {
      if (infoBtn) infoBtn.setAttribute('aria-expanded', 'false');
      infoPop.hidden = true;
    }
  }

  function cancelDismiss() {
    if (dismissTimer) {
      clearTimeout(dismissTimer);
      dismissTimer = 0;
    }
  }

  function cancelStallTimer() {
    if (stallTimer) {
      clearTimeout(stallTimer);
      stallTimer = 0;
    }
  }

  function armStallTimer(gen) {
    cancelStallTimer();
    stallTimer = setTimeout(() => {
      stallTimer = 0;
      if (gen !== captureGen || !isOpenFlag || isClosing) return;
      if (phase !== 'capturing' && phase !== 'requesting') return;
      captureGen++;
      try {
        core.api && core.api.ppg && core.api.ppg.stop();
      } catch (_) {}
      phase = 'error';
      captureStage = 'done';
      sqiState = 'poor';
      progress = 0;
      shutterT = 1;
      irisReveal = 1;
      dialImpulse = 0;
      lastResultBpm = null;
      lastErrorCode = 'THERMAL_CUTOFF';
      lastErrorMessage = '';
      wipeOpticalBuffers();
      paintUi();
      ensureLoop();
    }, 40000);
  }

  async function startCapture() {
    if (!bindEls()) return;
    if (isClosing || phase === 'requesting' || phase === 'capturing') return;
    const myGen = ++captureGen;
    cancelDismiss();
    cancelStallTimer();
    closeInfoPop(false);
    readThemeTokens();
    sizeCanvases();
    wipeOpticalBuffers();
    phase = 'requesting';
    captureStage = 'aligning';
    sqiState = 'poor';
    progress = 0;
    dispProgress = 0;
    dispProgressVel = 0;
    liveSqi = 0;
    elapsedSec = 0;
    durationSec = DEFAULT_SEC;
    lastResultBpm = null;
    lastErrorCode = '';
    lastErrorMessage = '';
    // Optical shutter iris awakening (0.95s ease-out-quart) + calm double concentric pulse + dreamy ~1.5s orbital surge
    if (isReduced()) {
      shutterT = 1;
      irisReveal = 1;
      dialVel = 0;
      dialImpulse = 0;
    } else {
      shutterT = 0;
      irisReveal = 0;
      dialImpulse = 1.15;
      shockwaves.push(
        { t: 0, dur: 1.35, delay: 0, amp: 0.78, r0: 20, span: 94, width: 1.05, quart: true },
        { t: 0, dur: 1.6, delay: 0.16, amp: 0.56, r0: 14, span: 96, width: 0.85, quart: true }
      );
    }
    if (core.buzz) core.buzz(8);
    emitSkyWave();
    applyArcStroke(0);
    paintUi();
    ensureLoop();

    let r = null;
    try {
      r = await core.api.ppg.start(DEFAULT_SEC);
    } catch (_) {
      r = null;
    }
    if (myGen !== captureGen || !isOpenFlag || isClosing || phase !== 'requesting') {
      if (r && r.ok && r.data && r.data.started === true) {
        try {
          core.api && core.api.ppg && core.api.ppg.stop();
        } catch (_) {}
      }
      return;
    }
    if (!r || !r.ok || !r.data || r.data.started !== true) {
      phase = 'error';
      captureStage = 'done';
      progress = 0;
      shutterT = 1;
      irisReveal = 1;
      lastErrorCode =
        r && r.data && r.data.permissionGranted === false ? 'PERMISSION_DENIED' : 'START_FAILED';
      lastErrorMessage =
        r && r.data && r.data.permissionGranted === false
          ? ''
          : (r && r.message) || '';
      wipeOpticalBuffers();
      paintUi();
      return;
    }
    phase = 'capturing';
    captureStage = 'aligning';
    armStallTimer(myGen);
    paintUi();
    ensureLoop();
  }

  async function stopCapture() {
    const myGen = ++captureGen;
    cancelStallTimer();
    const wasActive = phase === 'capturing' || phase === 'requesting';
    phase = 'idle';
    captureStage = 'idle';
    sqiState = 'poor';
    progress = 0;
    elapsedSec = 0;
    shutterT = 1;
    irisReveal = 1;
    dialImpulse = 0;
    lastResultBpm = null;
    lastErrorCode = '';
    lastErrorMessage = '';
    wipeOpticalBuffers();
    if (wasActive) {
      try {
        if (core.api && core.api.ppg) await core.api.ppg.stop();
      } catch (_) {}
    }
    if (myGen !== captureGen || !isOpenFlag || isClosing) return;
    paintUi();
    ensureLoop();
  }

  function open(origin) {
    if (!bindEls()) return;
    if (!core.platform || !core.platform.has('supportsPpg')) return;
    cancelDismiss();
    closeInfoPop(true);
    stopLoop();
    readThemeTokens();
    sizeCanvases();
    wipeOpticalBuffers();

    isOpenFlag = true;
    isClosing = false;
    phase = 'idle';
    captureStage = 'idle';
    sqiState = 'poor';
    progress = 0;
    dispProgress = 0;
    dispProgressVel = 0;
    liveSqi = 0;
    elapsedSec = 0;
    durationSec = DEFAULT_SEC;
    openSweep = isReduced() ? 1 : 0;
    shutterT = 1;
    irisReveal = 1;
    dialVel = 0;
    dialImpulse = isReduced() ? 0 : 0.42;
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

    sheet.dataset.closing = 'false';
    sheet.dataset.open = isReduced() ? 'true' : 'false';
    sheet.dataset.phase = 'idle';
    sheet.dataset.stage = 'idle';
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
      void sheet.offsetWidth;
      openRaf = requestAnimationFrame(() => {
        openRaf = 0;
        if (isOpenFlag && !isClosing && sheet) sheet.dataset.open = 'true';
      });
    }
    ensureLoop();

    if (btnStart && typeof btnStart.focus === 'function') {
      try {
        btnStart.focus({ preventScroll: true });
      } catch (_) {}
    }
    if (typeof core.syncBackIntercept === 'function') core.syncBackIntercept();
  }

  // Serene eclipse dismissal (~760ms): immediately stops Camera2 & wipes RAM
  // optical buffers (0ms privacy & torch safety), keeps a clean static geometric
  // closing ring frame while the sheet dissolves smoothly, then finishes sync close().
  function dismiss() {
    if (!isOpenFlag) {
      close();
      return;
    }
    if (isClosing) return;

    captureGen++;
    cancelStallTimer();
    const wasCapturing = phase === 'capturing' || phase === 'requesting';
    if (wasCapturing) {
      try {
        core.api && core.api.ppg && core.api.ppg.stop();
      } catch (_) {}
    }
    stopLoop();
    closeInfoPop(true);
    wipeOpticalBuffers();
    if (isReduced() || !sheet) {
      close();
      return;
    }
    // Render clean geometric astrolabe ring (zero optical/biometric data) so the
    // ring dissolves gracefully with .ppg-stage instead of blinking out on frame 0.
    openSweep = 1;
    shutterT = 1;
    irisReveal = 1;
    renderFx();

    isClosing = true;
    document.body.classList.remove('ppg-open');
    sheet.dataset.closing = 'true';
    sheet.dataset.open = 'false';
    if (typeof core.syncBackIntercept === 'function') core.syncBackIntercept();
    cancelDismiss();
    dismissTimer = setTimeout(() => {
      dismissTimer = 0;
      close();
    }, DISMISS_MS);
  }

  // Strictly synchronous close & optical buffer wipe (used by scrubOnLock & post-dismiss).
  function close() {
    captureGen++;
    cancelDismiss();
    cancelStallTimer();
    closeInfoPop(true);
    const wasCapturing = phase === 'capturing' || phase === 'requesting';
    isOpenFlag = false;
    isClosing = false;
    stopLoop();
    if (wasCapturing) {
      try {
        core.api && core.api.ppg && core.api.ppg.stop();
      } catch (_) {}
    }
    phase = 'idle';
    captureStage = 'idle';
    sqiState = 'poor';
    progress = 0;
    dispProgress = 0;
    dispProgressVel = 0;
    liveSqi = 0;
    elapsedSec = 0;
    openSweep = 1;
    shutterT = 1;
    irisReveal = 1;
    dialVel = 0;
    dialImpulse = 0;
    wipeOpticalBuffers();
    applyArcStroke(0);
    if (ringCorona) {
      ringCorona.style.opacity = '0';
      ringCorona.style.transform = '';
    }
    if (liveEl) {
      liveEl.textContent = '';
      liveEl.dataset.on = 'false';
    }
    if (sheet) {
      sheet.hidden = true;
      sheet.setAttribute('aria-hidden', 'true');
      sheet.setAttribute('inert', '');
      sheet.dataset.open = 'false';
      sheet.dataset.closing = 'false';
      sheet.dataset.phase = 'idle';
      sheet.dataset.stage = 'idle';
      sheet.dataset.sqi = 'poor';
      sheet.dataset.locked = 'false';
    }
    document.body.classList.remove('ppg-open');
    if (typeof core.syncBackIntercept === 'function') core.syncBackIntercept();
  }

  function scrub() {
    close();
    lastResultBpm = null;
    lastErrorCode = '';
    lastErrorMessage = '';
    if (valEl) valEl.textContent = '';
    if (subEl) subEl.textContent = '';
    if (liveEl) {
      liveEl.textContent = '';
      liveEl.dataset.on = 'false';
    }
    if (stateEl) stateEl.textContent = '';
    if (cueTxt) cueTxt.textContent = '';
    const wrap = document.getElementById('ppg-entry-wrap');
    if (wrap) wrap.hidden = true;
  }

  function ingestWave(rawWave, active) {
    if (!active || !Array.isArray(rawWave) || rawWave.length === 0) {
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
          shockwaves.push({ t: 0, dur: 1.2, amp: sqiState === 'good' ? 1 : 0.68 });
          emitSkyWave();
          break;
        }
      }
    }
  }

  function onSample(p) {
    if (!isOpenFlag || isClosing || (phase !== 'capturing' && phase !== 'requesting') || !p) return;
    if (phase === 'requesting') phase = 'capturing';
    if (typeof p.durationMs === 'number' && isFinite(p.durationMs) && p.durationMs > 0) {
      durationSec = p.durationMs / 1000;
    }
    if (typeof p.liveSqi === 'number' && isFinite(p.liveSqi)) {
      liveSqi = p.liveSqi;
    }
    if (p.sqiState === 'good' || p.sqiState === 'stabilizing' || p.sqiState === 'poor') {
      sqiState = p.sqiState;
    }
    if (typeof p.aeLocked === 'boolean') {
      aeLocked = p.aeLocked;
    }
    fingerDetected =
      typeof p.fingerDetected === 'boolean'
        ? p.fingerDetected
        : sqiState === 'good' || sqiState === 'stabilizing';

    const prevStage = captureStage;
    const nextStage =
      p.stage === 'aligning' || p.stage === 'measuring'
        ? p.stage
        : fingerDetected
          ? 'measuring'
          : 'aligning';
    captureStage = nextStage;

    if (prevStage === 'measuring' && nextStage === 'aligning') {
      // Dropped back to aligning mid-capture: cleanly reset measurement indicators.
      progress = 0;
      elapsedSec = 0;
      liveBpm = null;
      waveSamples.length = 0;
      wavePeakArmed = true;
    } else if (prevStage !== 'measuring' && nextStage === 'measuring') {
      if (core.buzz) core.buzz(6);
      if (!isReduced()) dialImpulse = Math.max(dialImpulse, 0.48);
    }

    if (nextStage === 'aligning') {
      elapsedSec = 0;
      progress = 0;
      liveBpm = null;
    } else {
      if (typeof p.elapsedMs === 'number' && isFinite(p.elapsedMs) && p.elapsedMs >= 0) {
        elapsedSec = p.elapsedMs / 1000;
      }
      if (typeof p.progress === 'number' && isFinite(p.progress)) {
        progress = Math.max(0, Math.min(1, p.progress));
      }
      if (typeof p.liveBpm === 'number' && isFinite(p.liveBpm) && p.liveBpm >= 35 && p.liveBpm <= 160) {
        liveBpm = Math.round(p.liveBpm);
      } else if (p.liveBpm === null) {
        liveBpm = null;
      }
    }

    if (typeof p.lumaFrame === 'string' && p.lumaFrame) {
      decodeLumaFrame(p.lumaFrame, p.lumaSize);
    }
    ingestWave(p.wave, nextStage === 'measuring' && fingerDetected);

    paintUi();
    ensureLoop();
  }

  function onResult(p) {
    if (!isOpenFlag || isClosing || (phase !== 'capturing' && phase !== 'requesting') || !p) {
      return;
    }
    captureGen++;
    cancelStallTimer();
    const hasValidBpm =
      !!p.accepted && typeof p.bpm === 'number' && isFinite(p.bpm) && p.bpm > 0;
    phase = hasValidBpm ? 'accepted' : 'rejected';
    captureStage = 'done';
    sqiState = hasValidBpm ? 'good' : 'poor';
    progress = hasValidBpm ? 1 : 0;
    fingerDetected = false;
    aeLocked = false;
    liveBpm = null;
    waveSamples.length = 0;

    // Wipe live optical viewfinder RAM immediately when measurement finishes
    if (lumaImgData && lumaImgData.data) lumaImgData.data.fill(0);
    if (offCtx && offCanvas) offCtx.clearRect(0, 0, offCanvas.width, offCanvas.height);
    if (finderCtx && finderCanvas) {
      finderCtx.setTransform(1, 0, 0, 1, 0, 0);
      finderCtx.clearRect(0, 0, finderCanvas.width, finderCanvas.height);
    }
    ptsX.fill(0);
    ptsY.fill(0);
    hasLiveFrame = false;

    if (hasValidBpm) {
      const bpmRounded = Math.round(p.bpm);
      lastResultBpm = bpmRounded;
      lastErrorCode = '';
      lastErrorMessage = '';
      acceptBurst = isReduced() ? 0 : 1;
      if (!isReduced()) {
        if (shockwaves.length >= 6) shockwaves.shift();
        shockwaves.push({ t: 0, dur: 1.55, amp: 1 });
        emitSkyWave();
      }
      if (valEl) valEl.textContent = String(bpmRounded);
      if (subEl) subEl.textContent = 'bpm';
      if (stateEl) stateEl.textContent = t('ppg.resultAccepted', { bpm: bpmRounded });
      if (core.buzz) core.buzz(12);
      if (core.api && core.api.hydrate) {
        const ok =
          core._data && typeof core._data.captureAuthGuard === 'function'
            ? core._data.captureAuthGuard()
            : () => true;
        core.api.hydrate().then(
          () => {
            if (ok()) core.commit('api');
          },
          () => {}
        );
      }
    } else {
      lastResultBpm = null;
      lastErrorCode = '';
      lastErrorMessage = '';
      acceptBurst = 0;
      if (valEl) valEl.textContent = '—';
      if (subEl) subEl.textContent = '';
      if (stateEl) stateEl.textContent = t('ppg.resultRejected');
    }
    paintUi();
    ensureLoop();
  }

  function onError(p) {
    if (!isOpenFlag || isClosing || (phase !== 'capturing' && phase !== 'requesting') || !p) {
      return;
    }
    captureGen++;
    cancelStallTimer();
    phase = 'error';
    captureStage = 'done';
    sqiState = 'poor';
    progress = 0;
    shutterT = 1;
    irisReveal = 1;
    dialImpulse = 0;
    lastResultBpm = null;
    lastErrorCode = (p && p.code) || 'ERROR';
    lastErrorMessage = '';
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
      captureGen++;
      cancelStallTimer();
      stopLoop();
      if (phase === 'capturing' || phase === 'requesting') {
        try {
          core.api && core.api.ppg && core.api.ppg.stop();
        } catch (_) {}
        phase = 'idle';
        captureStage = 'idle';
        sqiState = 'poor';
        progress = 0;
        dispProgress = 0;
        dispProgressVel = 0;
        elapsedSec = 0;
        shutterT = 1;
        irisReveal = 1;
        dialVel = 0;
        dialImpulse = 0;
        wipeOpticalBuffers();
        applyArcStroke(0);
        paintUi();
      }
    } else if (!document.hidden && isOpenFlag && !isClosing) {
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
    if (isOpenFlag) {
      if (hasLiveFrame) presentFinderFrame();
      renderFx();
    }
  });

  core.ppg = {
    open,
    dismiss,
    close,
    scrub,
    isOpen: () => isOpenFlag
  };
  if (typeof core.registerLockScrub === 'function') {
    core.registerLockScrub('ppg', scrub);
  }
})();
