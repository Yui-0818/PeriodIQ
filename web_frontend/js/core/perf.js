/* ===== perf.js =====
 * Single-clock frame telemetry ring buffer, zero-GC occlusion bounds,
 * guarded Canvas backing-buffer resize, and coalesced read scheduling.
 */
const PIQPerf = (() => {
  const CAP = 240;
  const deltas = new Float64Array(CAP);
  const sortedScratch = new Float64Array(CAP);
  const occMap = Object.create(null);

  let writeIdx = 0;
  let sampleCount = 0;
  let lastTs = 0;
  let maxMs = 0;

  let transitioning = false;
  let navStartTs = 0;
  let navPending = false;
  let lastNavMs = 0;
  let navCount = 0;

  const expandTags = Object.create(null);
  let expandUntil = 0;
  const nowMs = () => (typeof performance !== 'undefined' ? performance.now() : Date.now());

  const readKeys = [];
  const readFns = Object.create(null);
  let readRaf = 0;

  const resizeCanvas = (canvas, pxW, pxH) => {
    if (!canvas) return false;
    const w = Math.max(1, Math.round(pxW)) | 0;
    const h = Math.max(1, Math.round(pxH)) | 0;
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
      return true;
    }
    return false;
  };

  const setTransitioning = on => {
    transitioning = !!on;
  };

  const isTransitioning = () => transitioning;

  const beginExpand = (tag, ms = 480) => {
    const k = String(tag || 'default');
    const deadline = nowMs() + Math.max(0, Number(ms) || 480);
    expandTags[k] = deadline;
    if (deadline > expandUntil) expandUntil = deadline;
    return deadline;
  };

  const endExpand = tag => {
    const k = String(tag || 'default');
    expandTags[k] = 0;
    let maxUntil = 0;
    for (const key in expandTags) {
      const v = expandTags[key];
      if (v > maxUntil) maxUntil = v;
    }
    expandUntil = maxUntil;
  };

  const isExpanding = () => {
    if (expandUntil <= 0) return false;
    if (nowMs() >= expandUntil) {
      expandUntil = 0;
      return false;
    }
    return true;
  };

  const clearExpand = () => {
    expandUntil = 0;
    for (const key in expandTags) {
      expandTags[key] = 0;
    }
  };

  const setOcclusion = (pageId, l, t, r, b) => {
    if (!pageId) return null;
    let o = occMap[pageId];
    if (!o) o = occMap[pageId] = { l: 0, t: 0, r: 0, b: 0, active: false };
    o.l = l;
    o.t = t;
    o.r = r;
    o.b = b;
    o.active = r > l && b > t;
    return o;
  };

  const clearOcclusion = pageId => {
    if (!pageId) return;
    const o = occMap[pageId];
    if (o) o.active = false;
  };

  const getOcclusion = pageId => {
    if (!pageId) return null;
    let o = occMap[pageId];
    if (!o) o = occMap[pageId] = { l: 0, t: 0, r: 0, b: 0, active: false };
    return o;
  };

  const isOccluded = (occ, x, y, inset = 0) =>
    !!(
      occ &&
      occ.active &&
      x >= occ.l + inset &&
      x <= occ.r - inset &&
      y >= occ.t + inset &&
      y <= occ.b - inset
    );

  const markNavStart = () => {
    navStartTs = typeof performance !== 'undefined' ? performance.now() : Date.now();
    navPending = true;
  };

  const markNavFirstFrame = () => {
    if (!navPending) return;
    navPending = false;
    const nowTs = typeof performance !== 'undefined' ? performance.now() : Date.now();
    lastNavMs = Math.max(0, nowTs - navStartTs);
    navCount++;
  };

  const resetClock = () => {
    lastTs = 0;
  };

  const tick = ts => {
    if (typeof document !== 'undefined' && document.hidden) {
      lastTs = 0;
      return;
    }
    const nowTs =
      typeof ts === 'number' && isFinite(ts)
        ? ts
        : typeof performance !== 'undefined'
          ? performance.now()
          : Date.now();
    if (lastTs > 0) {
      const dt = nowTs - lastTs;
      if (dt > 0.2 && dt < 2000) {
        deltas[writeIdx] = dt;
        writeIdx = (writeIdx + 1) % CAP;
        if (sampleCount < CAP) sampleCount++;
        if (dt > maxMs) maxMs = dt;
      }
    }
    lastTs = nowTs;
  };

  const round2 = v => Math.round(v * 100) / 100;

  const report = () => {
    if (sampleCount === 0) {
      return {
        samples: 0,
        avgFps: 0,
        avgMs: 0,
        p50Ms: 0,
        p90Ms: 0,
        p95Ms: 0,
        p99Ms: 0,
        onePercentLowFps: 0,
        maxMs: 0,
        lastNavMs: round2(lastNavMs),
        navCount
      };
    }

    let sum = 0;
    for (let i = 0; i < sampleCount; i++) {
      const d = deltas[i];
      sortedScratch[i] = d;
      sum += d;
    }
    const view = sortedScratch.subarray(0, sampleCount);
    view.sort();

    const pct = p => {
      const idx = Math.min(sampleCount - 1, Math.max(0, Math.ceil(p * sampleCount) - 1));
      return view[idx];
    };

    const avgMs = sum / sampleCount;
    const avgFps = avgMs > 0 ? 1000 / avgMs : 0;

    const lowCount = Math.max(1, Math.ceil(sampleCount * 0.01));
    let lowSum = 0;
    for (let i = sampleCount - lowCount; i < sampleCount; i++) {
      lowSum += view[i];
    }
    const lowAvgMs = lowSum / lowCount;
    const onePercentLowFps = lowAvgMs > 0 ? 1000 / lowAvgMs : 0;

    return {
      samples: sampleCount,
      avgFps: round2(avgFps),
      avgMs: round2(avgMs),
      p50Ms: round2(pct(0.5)),
      p90Ms: round2(pct(0.9)),
      p95Ms: round2(pct(0.95)),
      p99Ms: round2(pct(0.99)),
      onePercentLowFps: round2(onePercentLowFps),
      maxMs: round2(maxMs),
      lastNavMs: round2(lastNavMs),
      navCount
    };
  };

  const reset = () => {
    writeIdx = 0;
    sampleCount = 0;
    lastTs = 0;
    maxMs = 0;
    navStartTs = 0;
    navPending = false;
    lastNavMs = 0;
    navCount = 0;
    clearExpand();
  };

  const flushReads = () => {
    readRaf = 0;
    if (typeof document !== 'undefined' && document.hidden) {
      readKeys.length = 0;
      return;
    }
    const n = readKeys.length;
    for (let i = 0; i < n; i++) {
      const k = readKeys[i];
      const fn = readFns[k];
      readFns[k] = null;
      if (typeof fn === 'function') {
        try {
          fn();
        } catch (_) {}
      }
    }
    readKeys.length = 0;
  };

  const scheduleRead = (key, fn) => {
    if (typeof fn !== 'function') return;
    const k = String(key || 'default');
    if (!readFns[k]) readKeys.push(k);
    readFns[k] = fn;
    if (!readRaf && typeof requestAnimationFrame === 'function') {
      readRaf = requestAnimationFrame(flushReads);
    }
  };

  const cancelPendingReads = () => {
    if (readRaf && typeof cancelAnimationFrame === 'function') {
      cancelAnimationFrame(readRaf);
    }
    readRaf = 0;
    for (let i = 0; i < readKeys.length; i++) {
      readFns[readKeys[i]] = null;
    }
    readKeys.length = 0;
  };

  if (typeof document !== 'undefined') {
    document.addEventListener('visibilitychange', () => {
      if (document.hidden) {
        transitioning = false;
        lastTs = 0;
        clearExpand();
        cancelPendingReads();
      }
    });
  }

  return {
    resizeCanvas,
    setTransitioning,
    isTransitioning,
    beginExpand,
    endExpand,
    isExpanding,
    setOcclusion,
    clearOcclusion,
    getOcclusion,
    isOccluded,
    markNavStart,
    markNavFirstFrame,
    tick,
    resetClock,
    report,
    reset,
    scheduleRead,
    cancelPendingReads
  };
})();

if (typeof window !== 'undefined') {
  window.PIQPerf = PIQPerf;
  window.__piqPerfReport = () => PIQPerf.report();
  window.__piqPerfReset = () => PIQPerf.reset();
}
