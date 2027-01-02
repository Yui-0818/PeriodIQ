/* ===== insights.js =====
 * Insights page: multi-orbit hero (sacred anchor), shortened 4+1 constellation spine,
 * unified single-glass observatory (Cycle trajectory <-> 30-day PPG RHR + bare hairline pulse),
 * merged Meridian Forecast (#x-forecast + integrated #ns crown ruler), and monochrome
 * hairline ephemeris Calculation Trace drawer (#x-trace-btn / #x-trace-body).
 */
function boot_ins(core, PG) {
  const PGID = 'ins';
  const $ = s => PG.querySelector(s) || core.dummy(),
    $$ = s => [...PG.querySelectorAll(s)],
    root = document.documentElement;
  let scrollY = 0;
  const requestAnimationFrame = f => core.raf(PGID, f);
  const addEventListener = (t, f, o) => {
    window.addEventListener(
      t,
      e => {
        if (core.isCur(PGID)) f(e);
      },
      o
    );
  };

  const D = Math.PI / 180,
    mq = matchMedia('(prefers-reduced-motion:reduce)'),
    clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)),
    fin = Number.isFinite,
    nz = v => (fin(v) ? v : null),
    T0 = 21,
    T1 = 35,
    rnd = (i, k = 1) => {
      const x = Math.sin(i * 127.1 + k * 311.7) * 43758.5453;
      return x - Math.floor(x);
    },
    sp = (c, x, y, r, f) => {
      c.beginPath();
      c.moveTo(x, y - r);
      c.quadraticCurveTo(x, y, x + r, y);
      c.quadraticCurveTo(x, y, x, y + r);
      c.quadraticCurveTo(x, y, x - r, y);
      c.quadraticCurveTo(x, y, x, y - r);
      f ? c.fill() : c.stroke();
    };
  const t = (k, v) => core.i18n.t(k, v),
    plw = (n, b) => core.i18n.t(core.i18n.plural(n, b), { n }),
    kp = (n, b) => t(core.i18n.plural(n, b), { n }),
    cw = (n, b) => t(core.i18n.plural(n, b)),
    pl = n => plw(n, 'ui.day'),
    esc = s => String(s).replace(/[&<>"]/g, c => '&#' + c.charCodeAt(0) + ';');

  // Safe optional i18n lookup with locale-aware fallback before dictionary sync
  const FALLBACKS = {
    'ins.constEb': { 'zh-CN': '星轨读数', en: 'Constellation readings', es: 'Lecturas estelares' },
    'ins.sSpanK': { 'zh-CN': '周期跨度', en: 'Cycle span', es: 'Rango del ciclo' },
    'ins.sAccK': { 'zh-CN': '预测准度', en: 'Forecast precision', es: 'Precisión' },
    'ins.sOutK': { 'zh-CN': '偏离记录', en: 'Outlier cycles', es: 'Ciclos atípicos' },
    'ins.obsCyc': { 'zh-CN': '周期轨迹', en: 'Cycle trajectory', es: 'Trayectoria' },
    'ins.obsRhr': { 'zh-CN': '静息心率', en: 'Resting heart rate', es: 'Pulso en reposo' },
    'ins.obsSwAria': { 'zh-CN': '切换观测台轨道', en: 'Switch observatory view', es: 'Cambiar vista del observatorio' },
    'ins.rhrPulseAria': { 'zh-CN': '切换静息心率全尺寸曲线', en: 'Toggle full resting heart rate curve', es: 'Alternar curva completa de pulso' },
    'ins.rhrDrag': { 'zh-CN': '左右滑动观察近 30 天静息心率', en: 'Drag across to observe 30-day resting heart rate', es: 'Arrastra para ver 30 días de pulso' }
  };
  const tOpt = (k, v) => {
    const s = t(k, v);
    if (s && s !== k) return s;
    const loc = core.i18n && core.i18n.locale ? core.i18n.locale() : 'en';
    const map = FALLBACKS[k];
    return map ? map[loc] || map.en : '';
  };

  let reduce = mq.matches,
    ink = '255,255,255',
    SW = 0,
    SH = 0,
    px = 0.5,
    py = 0.4,
    spx = 0.5,
    spy = 0.4,
    lastMove = -9,
    idleMix = 1,
    sv = 0,
    HP = 0,
    res = 0,
    waves = [],
    lensFadeUntil = 0,
    skyFocusTm = 0,
    linkPulseTm = 0,
    linkedEl = null;

  const state = {
    CH: [],
    DOM: 1,
    TD: 0,
    AV: null,
    NC: 0,
    T0,
    T1,
    Y0: T0 - 4,
    Y1: T1 + 4,
    RECD: [],
    B0: 0,
    selI: 0,
    lit: [],
    trx: 0,
    tipX: 0,
    ttx: 0,
    hold: false,
    cw: 0,
    dpr: 1,
    skyDpr: 1,
    now: 0,
    selActive: false,
    CHH: 330,
    obsMode: 'cycle',
    reduce,
    pl,
    ink: '255,255,255',
    RHR: {
      pts: [],
      winStart: 0,
      winEnd: 0,
      baseline: null,
      y0: 50,
      y1: 80,
      periodDays: [],
      ovDay: null,
      selI: 0,
      lit: [],
      trx: 0,
      tipX: 0,
      ttx: 0,
      hold: false,
      cw: 0,
      H: 330
    }
  };
  const isMob =
    /Android|iPhone|iPad|iPod|Mobile/i.test(navigator.userAgent) ||
    !document.body.classList.contains('piq-shell');
  const isAuthed = () =>
    !(core.api && core.api.auth && typeof core.api.auth.state === 'function' && !core.api.auth.state().authed);
  const wipeRoll = el => {
    if (!el) return;
    if (typeof core.clearRoll === 'function') core.clearRoll(el);
    else if (core._data && typeof core._data.clearRoll === 'function') core._data.clearRoll(el);
    else {
      el.textContent = '';
      delete el._h;
    }
  };
  if (isMob) {
    py = 0.5;
    spy = 0.5;
  }
  mq.addEventListener &&
    mq.addEventListener('change', () => {
      state.reduce = reduce = mq.matches;
    });
  const cacheInk = () => {
      ink = getComputedStyle(root).getPropertyValue('--ink').trim() || '255,255,255';
      state.ink = ink;
      state.rhrMiniKey = '';
      PIQStarAtlas.sync(ink);
      if (state.chart && state.chart.drawRhrMini && state.RHR.pts.length) {
        state.chart.drawRhrMini();
      }
    },
    ik = a => PIQStarAtlas.ik(ink, a),
    wave = (x, y) => reduce || waves.push({ x, y, t: state.now });

  const pulseSkyFocus = (ms = 780) => {
    if (reduce) return;
    clearTimeout(skyFocusTm);
    PG.classList.add('is-sky-focus');
    skyFocusTm = setTimeout(() => {
      skyFocusTm = 0;
      PG.classList.remove('is-sky-focus');
    }, ms);
  };

  const pulseLinked = el => {
    if (!el) return;
    if (linkedEl && linkedEl !== el) linkedEl.classList.remove('is-linked');
    clearTimeout(linkPulseTm);
    linkedEl = el;
    el.classList.remove('is-linked');
    void el.offsetWidth;
    el.classList.add('is-linked');
    linkPulseTm = setTimeout(() => {
      linkPulseTm = 0;
      if (linkedEl) linkedEl.classList.remove('is-linked');
      linkedEl = null;
    }, 1000);
  };

  const fd = (n, o = { month: 'short', day: 'numeric' }) => {
    if (!fin(n)) return '—';
    try {
      const s = core.i18n.date(n, o);
      return s && s !== 'Invalid Date' ? s : '—';
    } catch (_) {
      return '—';
    }
  };
  const fmtBpm = v => (Math.abs(v - Math.round(v)) < 0.05 ? String(Math.round(v)) : v.toFixed(1));
  const fmtMedian = v => (fin(v) ? v.toFixed(1) : null);

  function read() {
    const S = core.stats() || {},
      ok = a => (Array.isArray(a) ? a.filter(fin) : []),
      iv = ok(S.iv),
      st = ok(S.starts),
      validIntervals = Array.isArray(S.validIntervals)
        ? S.validIntervals
            .filter(v => v && fin(v.start) && fin(v.len))
            .map(v => (fin(v.end) ? v : { ...v, end: v.start + v.len }))
        : [],
      tot = Math.max(0, nz(S.total) ?? st.length),
      cn = Math.max(0, nz(S.complete) ?? iv.length),
      has = cn > 0,
      mn = iv.length ? Math.min(...iv) : null,
      mx = iv.length ? Math.max(...iv) : null;
    if (!validIntervals.length && iv.length && st.length > iv.length) {
      for (let i = 1; i < st.length; i++) {
        const len = st[i] - st[i - 1];
        if (len >= 7 && len <= 90) validIntervals.push({ start: st[i - 1], end: st[i], len });
      }
    }
    return {
      iv,
      validIntervals,
      starts: st,
      total: tot,
      complete: cn,
      ni: validIntervals.length,
      avg: has ? nz(S.avg) ?? (iv.length ? Math.round(iv.reduce((a, b) => a + b, 0) / iv.length) : null) : null,
      avgPer: tot ? nz(S.avgPer) : null,
      shortest: has ? nz(S.shortest) ?? mn : null,
      longest: has ? nz(S.longest) ?? mx : null,
      abn: has ? nz(S.abn) ?? iv.filter(x => x < T0 || x > T1).length : 0,
      first: tot ? nz(S.first) ?? (st.length ? st[0] : null) : null,
      last: tot ? nz(S.last) ?? (st.length ? st[st.length - 1] : null) : null
    };
  }

  function computeBacktestMeta() {
    const snap = typeof core.api.snapshot === 'function' ? core.api.snapshot() : null;
    const hasBacktest = !!(snap && Array.isArray(snap.backtest));
    const preds = snap && Array.isArray(snap.predictions) ? snap.predictions : [];
    const st = core.stats() || {};
    const errors = [];
    if (hasBacktest) {
      snap.backtest.forEach(b => {
        if (!b) return;
        if (fin(b.signedErrorDays)) {
          errors.push(b.signedErrorDays);
        } else if (b.actualDate != null && b.predictedDate != null) {
          const an = core._data.un(b.actualDate),
            pn = core._data.un(b.predictedDate);
          if (an != null && pn != null) errors.push(an - pn);
        }
      });
    } else {
      preds.forEach(p => {
        if (!p || p.actualDate == null) return;
        const pn = core._data.un(p.predictedDate),
          an = core._data.un(p.actualDate);
        if (pn != null && an != null) {
          errors.push(an - pn);
        } else if (fin(p.errorDays)) {
          errors.push(p.errorDays);
        }
      });
    }
    const scored = errors.length,
      abs = errors.map(Math.abs).sort((a, b) => a - b),
      exactMedian = scored
        ? abs.length % 2
          ? abs[(abs.length - 1) / 2]
          : (abs[abs.length / 2 - 1] + abs[abs.length / 2]) / 2
        : null,
      median = fmtMedian(exactMedian),
      status = scored >= 10 ? 'stable' : scored >= 5 ? 'provisional' : 'collecting',
      spread = st.iv && st.iv.length ? Math.max(...st.iv) - Math.min(...st.iv) : 0,
      today = core.m.TODAY,
      cp = snap && snap.currentFuturePrediction ? snap.currentFuturePrediction : null,
      rawCpPred = cp && cp.predictedDate ? core._data.un(cp.predictedDate) : null,
      cpPred = rawCpPred != null && rawCpPred > today ? rawCpPred : null,
      rawCpLo = cp && cp.predictedStartLower ? core._data.un(cp.predictedStartLower) : null,
      rawCpHi = cp && cp.predictedStartUpper ? core._data.un(cp.predictedStartUpper) : null,
      validCpWin = rawCpLo != null && rawCpHi != null && rawCpLo > today && rawCpHi >= rawCpLo,
      c = core.cycleNow() || {},
      ns = cpPred != null ? cpPred : (c.ns != null && c.ns > today ? c.ns : null),
      W = validCpWin
        ? { s: rawCpLo, e: rawCpHi }
        : (core.m.seg.pred || []).find(w => w.s > today) || null,
      nextDate = fin(ns) ? fd(ns, { month: 'short', day: 'numeric' }) : '',
      nextWindow = W ? fd(W.s, { month: 'short', day: 'numeric' }) + '–' + fd(W.e, { month: 'short', day: 'numeric' }) : '',
      conf = nextDate ? (scored < 5 ? t('ins.confSmall') : spread <= 2 ? t('ins.confSteady') : t('ins.confVar')) : '';
    return { snap, st, errors, scored, exactMedian, median, status, spread, nextDate, nextWindow, conf };
  }

  function computeRhrMeta() {
    const raw = core.m.SIGNALS && core.m.SIGNALS.ppg_rhr ? core.m.SIGNALS.ppg_rhr : null;
    const all = [];
    if (raw) {
      for (const k in raw) {
        const rec = raw[k];
        if (rec && rec.accepted !== false && typeof rec.valueNum === 'number' && fin(rec.valueNum) && fin(rec.n)) {
          all.push({ n: rec.n, v: rec.valueNum, sqi: fin(rec.sqi) ? rec.sqi : null });
        }
      }
    }
    all.sort((a, b) => a.n - b.n);
    if (!all.length) return { has: false };
    const latestAll = all[all.length - 1];
    const anchorEnd = fin(core.m.TODAY) ? Math.max(core.m.TODAY, latestAll.n) : latestAll.n;
    const baseSlice = all.filter(r => r.n >= anchorEnd - 59);
    const baseVals = (baseSlice.length ? baseSlice : all).map(r => r.v).sort((a, b) => a - b);
    const mid = baseVals.length >> 1;
    const baseline = baseVals.length % 2 ? baseVals[mid] : (baseVals[mid - 1] + baseVals[mid]) / 2;
    let winEnd = anchorEnd,
      winStart = winEnd - 29;
    let pts = all.filter(r => r.n >= winStart && r.n <= winEnd);
    if (!pts.length) {
      pts = all.slice(-30);
      winEnd = pts[pts.length - 1].n;
      winStart = Math.min(pts[0].n, winEnd - 29);
    }
    const vals = pts.map(p => p.v),
      minV = Math.min(...vals),
      maxV = Math.max(...vals),
      loV = Math.min(minV, baseline),
      hiV = Math.max(maxV, baseline),
      spanV = hiV - loV,
      pad = spanV < 6 ? (12 - spanV) / 2 : Math.max(3.5, spanV * 0.28);
    const periodDays = [];
    (core.m.CYC || []).forEach(c => {
      const s = Math.max(winStart, c.s),
        e = Math.min(winEnd, core.m.endOf(c));
      for (let d = s; d <= e; d++) periodDays.push(d);
    });
    const rawOv = core.m.seg && fin(core.m.seg.ov) ? core.m.seg.ov : null;
    const ovDay = rawOv != null && rawOv >= winStart && rawOv <= winEnd ? rawOv : null;
    const latest = pts[pts.length - 1],
      delta = latest.v - baseline,
      baseStr = fmtBpm(baseline),
      latestStr = fmtBpm(latest.v),
      minStr = fmtBpm(minV),
      maxStr = fmtBpm(maxV),
      deltaTxt =
        pts.length === 1
          ? fd(latest.n)
          : Math.abs(delta) < 0.15
            ? t('ins.rhrDeltaEq')
            : delta > 0
              ? t('ins.rhrDeltaPos', { v: Math.abs(delta).toFixed(1) })
              : t('ins.rhrDeltaNeg', { v: Math.abs(delta).toFixed(1) });
    let rhrY0 = Math.max(30, Math.floor(loV - pad)),
      rhrY1 = Math.min(180, Math.ceil(hiV + pad));
    if (rhrY1 < rhrY0 + 2) {
      if (rhrY0 + 2 <= 180) rhrY1 = rhrY0 + 2;
      else {
        rhrY1 = 180;
        rhrY0 = 178;
      }
    }
    return {
      has: true,
      pts,
      winStart,
      winEnd,
      baseline,
      baseCount: baseVals.length,
      baseStr,
      latest,
      latestStr,
      minStr,
      maxStr,
      delta,
      deltaTxt,
      y0: rhrY0,
      y1: rhrY1,
      periodDays,
      ovDay
    };
  }

  function roll(el, html, dir = 1) {
    if (!el || el._h === html) return;
    el._h = html;
    const t0 = performance.now(),
      had = el.children.length > 0,
      n = document.createElement('span');
    n.className = 'r';
    n.innerHTML = html;
    n._t = t0;
    [...el.children].forEach(o => {
      if (o.classList.contains('out') || reduce) {
        o.remove();
        return;
      }
      const young = t0 - (o._t || 0) < 320;
      o.classList.add('out');
      o.setAttribute('aria-hidden', 'true');
      o.getAnimations().forEach(a => a.cancel());
      let done = 0;
      const kill = () => {
          if (!done) {
            done = 1;
            o.remove();
          }
        },
        du = young ? 200 : 760;
      o.animate(
        isMob
          ? [
              { transform: 'translate3d(0,0,0) scale(1)', opacity: 1 },
              { transform: `translate3d(0,${-dir * 28}%,0) scale(.94)`, opacity: 0 }
            ]
          : [
              { transform: 'none', opacity: 1, filter: 'blur(0)' },
              { transform: `translateY(${-dir * 38}%) scale(.92)`, opacity: 0, filter: 'blur(9px)' }
            ],
        { duration: du, easing: 'cubic-bezier(.22,.72,.24,1)', fill: 'forwards' }
      ).onfinish = kill;
      setTimeout(kill, du + 140);
    });
    el.append(n);
    if (had && !reduce) {
      n.animate(
        isMob
          ? [
              { transform: `translate3d(0,${dir * 28}%,0) scale(1.04)`, opacity: 0 },
              { transform: 'translate3d(0,0,0) scale(1)', opacity: 1 }
            ]
          : [
              { transform: `translateY(${dir * 38}%) scale(1.08)`, opacity: 0, filter: 'blur(12px)' },
              { transform: 'none', opacity: 1, filter: 'blur(0)' }
            ],
        { duration: 1050, easing: 'cubic-bezier(.18,.92,.26,1)' }
      );
    }
  }

  function count(el, v, ms = 1000) {
    const k = (el._k = performance.now());
    if (!fin(v)) {
      el.textContent = '—';
      return;
    }
    if (reduce) {
      el.textContent = v;
      return;
    }
    const t0 = k;
    (function f(n) {
      if (el._k !== k) return;
      const u = clamp((n - t0) / ms);
      el.textContent = Math.round(v * (1 - Math.pow(1 - u, 4)));
      u < 1 && requestAnimationFrame(f);
    })(t0);
  }

  let dm = core.dm();
  const io = new IntersectionObserver(
    es =>
      es.forEach(e => {
        if (e.isIntersecting) {
          e.target.classList.add('in');
          if (e.target === cw$) {
            rectDirty = true;
            rectUntil = state.now + 1.1;
          }
        }
      }),
    { threshold: 0.08 }
  );
  $$('.rv,#cw').forEach(c => io.observe(c));
  addEventListener('pointermove', e => {
    px = e.clientX / innerWidth;
    py = e.clientY / innerHeight;
    lastMove = state.now;
  });

  // ---- Shortened 4 + 1 Constellation Glyphs ----
  const SV = '<svg viewBox="0 0 132 14" width="132" height="14">',
    nil =
      SV +
      '<line x1="1" x2="131" y1="7" y2="7" stroke="currentColor" stroke-width="1.2" stroke-dasharray="1.5 4.5" stroke-linecap="round" opacity=".55"/></svg>';
  const strip = (v, m) => {
    if (!fin(v) || v < 1) return nil;
    v = Math.min(Math.round(v), 60);
    m = Math.min(60, Math.max(v, Math.round(m) || 0));
    return `<div class="tk" style="--n:${m};--g:${m > 36 ? 1 : 1.5}px">${Array.from(
      { length: m },
      (_, i) => `<i${i < v ? ' class="f"' : ''}></i>`
    ).join('')}</div>`;
  };
  const caliper = (lo, hi) => {
    if (!fin(lo) || !fin(hi)) return nil;
    const minD = Math.min(T0 - 3, lo - 1),
      maxD = Math.max(T1 + 3, hi + 1),
      pxOf = v => 6 + ((clamp((v - minD) / Math.max(1, maxD - minD)) * 120) | 0),
      x0 = pxOf(lo),
      x1 = Math.max(x0 + 4, pxOf(hi)),
      xt0 = pxOf(T0),
      xt1 = pxOf(T1);
    return (
      SV +
      `<line x1="6" x2="126" y1="7" y2="7" stroke="currentColor" stroke-width=".85" opacity=".22"/>` +
      `<line x1="${xt0}" x2="${xt1}" y1="7" y2="7" stroke="currentColor" stroke-width="1" stroke-dasharray="2 3" opacity=".42"/>` +
      `<line x1="${x0}" x2="${x1}" y1="7" y2="7" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"/>` +
      `<line x1="${x0}" x2="${x0}" y1="2.5" y2="11.5" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/>` +
      `<line x1="${x1}" x2="${x1}" y1="2.5" y2="11.5" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/>` +
      '</svg>'
    );
  };
  const meridianGlyph = med => {
    if (!fin(med)) return nil;
    const half = clamp((med / 7) * 52, 8, 54),
      x0 = (66 - half).toFixed(1),
      x1 = (66 + half).toFixed(1);
    return (
      SV +
      `<line x1="6" x2="126" y1="7" y2="7" stroke="currentColor" stroke-width=".8" opacity=".2"/>` +
      `<rect x="${x0}" y="3.5" width="${(half * 2).toFixed(1)}" height="7" fill="currentColor" opacity=".14"/>` +
      `<line x1="${x0}" x2="${x0}" y1="2" y2="12" stroke="currentColor" stroke-width="1.2"/>` +
      `<line x1="${x1}" x2="${x1}" y1="2" y2="12" stroke="currentColor" stroke-width="1.2"/>` +
      `<path d="M66 2L67.6 5.4L71 7L67.6 8.6L66 12L64.4 8.6L61 7L64.4 5.4Z" fill="currentColor"/>` +
      '</svg>'
    );
  };
  const outlierGlyph = (iv, abn, s) => {
    if (!iv || !iv.length) {
      return (
        SV +
        `<circle cx="${s === 'L' ? 126 : 6}" cy="7" r="5" fill="none" stroke="currentColor" stroke-width="1.2" stroke-dasharray="2 2.4"/></svg>`
      );
    }
    const recent = iv.slice(-7),
      g = recent.length > 1 ? Math.min(18, 114 / (recent.length - 1)) : 0,
      xOf = i => (s === 'L' ? 124 - (recent.length - 1 - i) * g : 8 + i * g);
    let o = SV + `<line x1="6" x2="126" y1="7" y2="7" stroke="currentColor" stroke-width=".8" opacity=".18"/>`;
    for (let i = 0; i < recent.length; i++) {
      const out = recent[i] < T0 || recent[i] > T1,
        x = xOf(i).toFixed(1);
      o += out
        ? `<circle cx="${x}" cy="7" r="4.2" fill="none" stroke="currentColor" stroke-width="1.35"/>`
        : `<circle cx="${x}" cy="7" r="2.6" fill="currentColor" opacity="${abn ? '.55' : '.85'}"/>`;
    }
    return o + '</svg>';
  };
  const pulseGlyph = pts => {
    if (!pts || !pts.length) return nil;
    const slice = pts.slice(-14),
      vals = slice.map(p => p.v),
      lo = Math.min(...vals),
      hi = Math.max(...vals),
      spV = Math.max(2, hi - lo);
    let d = '';
    for (let i = 0; i < slice.length; i++) {
      const x = slice.length > 1 ? 6 + (118 * i) / (slice.length - 1) : 66,
        y = 11.5 - ((slice[i].v - lo) / spV) * 9;
      d += (i ? 'L' : 'M') + x.toFixed(1) + ' ' + y.toFixed(1);
    }
    const lx = slice.length > 1 ? 124 : 66,
      ly = (11.5 - ((slice[slice.length - 1].v - lo) / spV) * 9).toFixed(1);
    return (
      SV +
      `<line x1="6" x2="124" y1="7" y2="7" stroke="currentColor" stroke-width=".75" stroke-dasharray="2 3" opacity=".28"/>` +
      (slice.length > 1 ? `<path d="${d}" fill="none" stroke="currentColor" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round"/>` : '') +
      `<circle cx="${lx}" cy="${ly}" r="2.3" fill="currentColor"/>` +
      '</svg>'
    );
  };

  function mkConstellation(Q, fc) {
    const n = Q.complete,
      tt = Q.total,
      has = n > 0,
      dy = v => `${v} ${t(core.i18n.plural(v, 'ui.dayW'))}`;
    const spanTxt =
      has && Q.shortest != null && Q.longest != null
        ? Q.shortest === Q.longest
          ? String(Q.shortest)
          : `${Q.shortest}–${Q.longest}`
        : null;
    const medStr = fc ? fmtMedian(fc.exactMedian) : null;
    const accTxt = medStr != null ? `±${medStr}` : null;

    return [
      {
        id: 'span',
        target: 'trend',
        v: has && Q.shortest === Q.longest ? Q.shortest : null,
        txt: spanTxt,
        isSpan: !!(has && Q.shortest !== Q.longest),
        unit: has ? t(core.i18n.plural(Q.longest || 2, 'ui.dayW')) : '',
        ok: has,
        k: tOpt('ins.sSpanK'),
        g: () => caliper(Q.shortest, Q.longest),
        n: !tt
          ? t('ins.n1none')
          : !has
            ? t('ins.n2t')
            : n === 1
              ? t('ins.n4only')
              : t('ins.srcN', { a: fd(Q.first), b: fd(Q.last) })
      },
      {
        id: 'period',
        target: 'hero',
        v: Q.avgPer,
        txt: null,
        isSpan: false,
        unit: Q.avgPer != null ? t(core.i18n.plural(Q.avgPer, 'ui.dayW')) : '',
        ok: Q.avgPer != null,
        k: t('ins.kAvg'),
        g: () => strip(Q.avgPer, has ? Q.avg : Q.avgPer),
        n:
          Q.avgPer == null
            ? tt
              ? t('ins.n3none')
              : t('ins.n3wait')
            : has && Q.avg != null
              ? Q.avgPer == 1
                ? t('ins.n3is', { ap: Q.avgPer, d: dy(Q.avg) })
                : t('ins.n3are', { ap: Q.avgPer, d: dy(Q.avg) })
              : t(core.i18n.plural(tt, 'ins.n3from'), { t: tt })
      },
      {
        id: 'accuracy',
        target: 'forecast',
        v: null,
        txt: accTxt,
        isSpan: true,
        unit: accTxt ? t(core.i18n.plural(Math.round(fc.exactMedian), 'ui.dayW')) : '',
        ok: !!accTxt,
        k: tOpt('ins.sAccK'),
        g: () => meridianGlyph(fc ? fc.exactMedian : null),
        n: fc && fc.scored > 0 ? fc.conf || `${fc.scored} ${t('ins.scoredSuf')}` : t('ins.fcEmptyT')
      },
      {
        id: 'outliers',
        target: 'trend-abn',
        v: has ? Q.abn : null,
        txt: null,
        isSpan: false,
        unit: '',
        ok: has,
        k: tOpt('ins.sOutK'),
        g: s => outlierGlyph(Q.iv, Q.abn, s),
        n: !has
          ? t('ins.n6none')
          : Q.abn
            ? t('ins.n6out', { n: Q.abn, a: T0, b: T1 })
            : n == 1
              ? t('ins.n6only', { a: T0, b: T1 })
              : t('ins.n6all', { a: T0, b: T1 })
      }
    ];
  }

  const SP = 'M0-11Q0 0 11 0Q0 0 0 11Q0 0-11 0Q0 0 0-11Z',
    star = `<svg viewBox="-12 -12 24 24" width="22" height="22"><path d="${SP}" fill="currentColor"/></svg>`,
    ring =
      '<svg viewBox="-12 -12 24 24" width="22" height="22"><circle r="7" fill="none" stroke="currentColor" stroke-width="1.4" stroke-dasharray="2.4 2.6"/></svg>',
    emSvg = `<svg viewBox="0 0 220 44" width="220" height="44" aria-hidden="true"><line x1="62" x2="158" y1="22" y2="22" stroke="currentColor" stroke-width=".9" stroke-dasharray="1.5 4.5" stroke-linecap="round"/><g fill="none" stroke="currentColor" stroke-width="1" stroke-dasharray="2.4 2.6"><path d="${SP}" transform="translate(40 22) scale(1.5)"/><path d="${SP}" transform="translate(180 22) scale(1.5)"/></g></svg>`;

  const sixBox = $('#six'),
    p0ElCache = $('#p0'),
    p1ElCache = $('#p1'),
    hdElCache = $('#hd');
  let six = [],
    nodes = [],
    spineY0 = 68,
    spineStep = 138,
    SL = 1,
    pg = 0,
    spinePts = [],
    lastSpineW = 0,
    lastSpineH = 0,
    lastSpineN = 0;

  function onStarActivate(item, nodeEl, ev) {
    if (!item) return;
    const stEl = nodeEl.querySelector('.st') || nodeEl;
    const sr = stEl.getBoundingClientRect();
    const wx = ev && fin(ev.clientX) && ev.clientX > 0 ? ev.clientX : sr.left + sr.width / 2;
    const wy = ev && fin(ev.clientY) && ev.clientY > 0 ? ev.clientY : sr.top + sr.height / 2;
    wave(wx, wy);
    core.buzz(6);
    pulseSkyFocus(780);

    const scrollToEl = el => {
      if (!el || !el.scrollIntoView) return;
      el.scrollIntoView({ behavior: reduce ? 'auto' : 'smooth', block: 'center' });
    };

    if (item.target === 'hero') {
      scrollToEl(orbit);
      res = 1;
      pulseLinked(orbit);
    } else if (item.target === 'forecast') {
      const stage = PG.querySelector('.x-fc-stage') || $('#x-forecast');
      scrollToEl(stage);
      pulseLinked(stage);
    } else if (item.target === 'rhr') {
      setObsMode('rhr', { fromUser: true, silentWave: true });
      scrollToEl(cw$);
      pulseLinked(cw$);
    } else if (item.target === 'trend-abn') {
      setObsMode('cycle', { fromUser: true, silentWave: true });
      if (state.CH.length > 1 && state.chart && state.chart.setSel) {
        const abnIdx = state.CH.findIndex(p => p.len < T0 || p.len > T1);
        if (abnIdx >= 0) state.chart.setSel(abnIdx, false);
      }
      scrollToEl(cw$);
      pulseLinked(cw$);
    } else {
      setObsMode('cycle', { fromUser: true, silentWave: true });
      scrollToEl(cw$);
      pulseLinked(cw$);
    }
  }

  function syncConstellationNodes() {
    const countN = six.length;
    const isFive = countN >= 5;
    spineY0 = isFive ? 64 : 68;
    spineStep = isFive ? 128 : 138;
    const h = isFive ? 696 : 616;
    sixBox.style.height = h + 'px';
    sixBox.dataset.stars = String(countN);

    while (nodes.length > countN) {
      const dead = nodes.pop();
      dead.remove();
    }
    while (nodes.length < countN) {
      const i = nodes.length,
        L = i % 2 === 0,
        d = document.createElement('button');
      d.type = 'button';
      d.className = 'nd ' + (L ? 'L' : 'R');
      d.innerHTML =
        '<i class="st" aria-hidden="true"></i><div class="tx"><div class="num"><span>—</span><small></small></div><div class="k"></div><div class="gl" aria-hidden="true"></div><div class="nt"></div></div>';
      d.addEventListener('click', ev => {
        const idx = nodes.indexOf(d);
        if (idx >= 0 && six[idx]) onStarActivate(six[idx], d, ev);
      });
      sixBox.append(d);
      nodes.push(d);
    }

    nodes.forEach((d, i) => {
      const L = i % 2 === 0;
      d.classList.toggle('L', L);
      d.classList.toggle('R', !L);
      d.classList.toggle('is-comp', !!six[i].companion);
      d.style.top = spineY0 + spineStep * i + 'px';
      d.style.setProperty('--dx', (L ? -16 : 16) + 'px');
    });
  }

  function buildSpine(force) {
    const w = sixBox.clientWidth,
      h = sixBox.clientHeight,
      n = six.length;
    if (!w || !h || !n) return;
    if (!force && w === lastSpineW && h === lastSpineH && n === lastSpineN && SL > 1) return;
    lastSpineW = w;
    lastSpineH = h;
    lastSpineN = n;
    const p = [[w / 2, 0], ...six.map((_, i) => [w / 2 + (i % 2 ? 16 : -16), spineY0 + spineStep * i]), [w / 2, h]];
    let d = `M${p[0]}`;
    for (let i = 0; i < p.length - 1; i++) {
      const a = p[Math.max(0, i - 1)],
        b = p[i],
        c = p[i + 1],
        e = p[Math.min(p.length - 1, i + 2)];
      d += `C${b[0] + (c[0] - a[0]) / 6},${b[1] + (c[1] - a[1]) / 6} ${c[0] - (e[0] - b[0]) / 6},${
        c[1] - (e[1] - b[1]) / 6
      } ${c[0]},${c[1]}`;
    }
    p0ElCache.setAttribute('d', d);
    p1ElCache.setAttribute('d', d);
    SL = p1ElCache.getTotalLength();
    p1ElCache.style.strokeDasharray = SL;
    spinePts = [];
    const SAMPLES = 64;
    for (let i = 0; i <= SAMPLES; i++) {
      const pt = p1ElCache.getPointAtLength((SL * i) / SAMPLES);
      spinePts.push([pt.x, pt.y]);
    }
    _pg = -1;
  }

  function sampleSpinePt(u) {
    if (!spinePts.length) return { x: 0, y: 0 };
    const s = clamp(u) * (spinePts.length - 1),
      i0 = Math.floor(s),
      i1 = Math.min(spinePts.length - 1, i0 + 1),
      f = s - i0;
    return {
      x: spinePts[i0][0] + (spinePts[i1][0] - spinePts[i0][0]) * f,
      y: spinePts[i0][1] + (spinePts[i1][1] - spinePts[i0][1]) * f
    };
  }

  let _pg = -1,
    _hpStr = '';
  function renderNodeValue(n, o, lit) {
    const sn = n.querySelector('.num span'),
      sm = n.querySelector('.num small'),
      numBox = n.querySelector('.num');
    numBox.classList.toggle('is-span', !!o.isSpan);
    if (!lit) {
      n._c = 0;
      sn._k = 0;
      sn.textContent = '—';
      sm.textContent = '';
      return;
    }
    if (o.txt != null) {
      sn._k = 0;
      sn.textContent = o.txt;
      sm.textContent = o.unit || '';
    } else if (fin(o.v)) {
      if (!n._c) {
        n._c = 1;
        count(sn, o.v, 1050);
      } else {
        sn.textContent = String(o.v);
      }
      sm.textContent = o.unit || '';
    } else {
      sn._k = 0;
      sn.textContent = '—';
      sm.textContent = '';
    }
  }

  function spine() {
    const r = sixRect;
    if (!r || !r.height) return;
    if (r.bottom < -120 || r.top > SH + 120) return;
    const p = clamp((SH * 0.68 - r.top) / r.height);
    pg = reduce ? p : pg + (p - pg) * 0.14;
    if (Math.abs(pg - _pg) < 0.001 && !rectDirty) return;
    _pg = pg;
    p1ElCache.style.strokeDashoffset = (SL * (1 - pg)).toFixed(1);
    const q = sampleSpinePt(pg);
    hdElCache.setAttribute('cx', q.x.toFixed(1));
    hdElCache.setAttribute('cy', q.y.toFixed(1));
    nodes.forEach((n, i) => {
      const o = six[i];
      if (!o) return;
      const on = pg * r.height >= spineY0 + spineStep * i - 16;
      if (on !== n.classList.contains('lit')) {
        n.classList.toggle('lit', on);
        if (on && !n._c) {
          wave(innerWidth / 2, innerHeight * 0.5);
        }
        renderNodeValue(n, o, on);
      }
    });
  }

  // ---- Core Canvas & Observatory Element Handles ----
  const sky = $('#sky'),
    sc = sky.getContext('2d'),
    hb = $('#hb'),
    hf = $('#hf'),
    hbc = hb.getContext('2d'),
    hfc = hf.getContext('2d'),
    cv = $('#chart'),
    cx2 = cv.getContext('2d'),
    orbit = $('#orbit'),
    orb = $('#orb'),
    cw$ = $('#cw'),
    tip = $('#tip'),
    obsSw = PG.querySelector('#obs-sw'),
    obsTabCyc = PG.querySelector('#obs-tab-cyc'),
    obsTabRhr = PG.querySelector('#obs-tab-rhr'),
    obsInd = PG.querySelector('#obs-ind'),
    obsBeam = PG.querySelector('#obs-beam'),
    obsLede = PG.querySelector('#obs-lede') || PG.querySelector('#cht + .lede'),
    capFold = PG.querySelector('#cap-fold'),
    lensCyc = PG.querySelector('.obs-lens.is-cyc'),
    lensRhr = PG.querySelector('.obs-lens.is-rhr'),
    rhrSec = PG.querySelector('#ins-rhr-sec'),
    rhrPulseBtn = PG.querySelector('#rhr-pulse-btn'),
    rhrMiniCv = PG.querySelector('#rhr-mini'),
    rhrMiniCtx = rhrMiniCv && rhrMiniCv.getContext ? rhrMiniCv.getContext('2d') : null,
    rhrCv = PG.querySelector('#rhr-chart'),
    rhrCtx = rhrCv && rhrCv.getContext ? rhrCv.getContext('2d') : null,
    rhrTip = PG.querySelector('#rhr-tip'),
    rhrInfoBtn = PG.querySelector('#rhr-info-btn'),
    rhrInfoPop = PG.querySelector('#rhr-info-pop'),
    v2NotesBtn = PG.querySelector('#ins-v2-btn'),
    v2NotesEl = PG.querySelector('#ins-v2-notes'),
    fcSec = PG.querySelector('#x-forecast'),
    fcR = PG.querySelector('#x-forecast .x-fc-r'),
    traceWrap = PG.querySelector('#x-forecast .x-trace'),
    srctEl = PG.querySelector('#srct');

  const xe = document.createElement('div');
  xe.className = 'x-empty';
  xe.setAttribute('aria-hidden', 'true');
  xe.hidden = true;
  (lensCyc || cw$).append(xe);

  const S = Array.from({ length: 240 }, (_, i) => ({
    x: rnd(i, 1),
    y: rnd(i, 2),
    z: 0.15 + rnd(i, 3) * 0.85,
    p: rnd(i, 4) * 6.28,
    k: rnd(i, 5) > 0.93
  }));

  state.roll = roll;
  state.wave = wave;
  state.ik = ik;
  state.sp = sp;
  state.clamp = clamp;
  state.root = root;
  state.cv = cv;
  state.cx2 = cx2;
  state.cw$ = cw$;
  state.tip = tip;
  state.rhrCv = rhrCv;
  state.rhrCtx = rhrCtx;
  state.rhrCw = cw$;
  state.rhrTip = rhrTip;
  state.rhrMiniCv = rhrMiniCv;
  state.rhrMiniCtx = rhrMiniCtx;
  state.$ = $;
  state.$$ = $$;

  // Cached header strings for smooth Cycle <-> RHR observatory crossfade
  let cycHead = { eb: '', h: '', lede: '', cap: '' },
    rhrHead = { eb: '', h: '', lede: '' },
    hasRhr = false;

  let hw = 0,
    hh = 0,
    RG = [],
    rectDirty = true,
    rectUntil = 0,
    nextRectAt = 0,
    orbitRect = null,
    sixRect = null,
    cwRect = null,
    traceRect = null,
    glassRects = [];
  const cpRect = r =>
      r ? { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height } : null,
    shiftRect = (r, dy) => {
      if (r) {
        r.top += dy;
        r.bottom += dy;
      }
    };
  function syncInsOcclusion() {
    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
    if (!perf) return;
    if (cwRect && cwRect.width > 10 && cwRect.height > 10 && cwRect.bottom > 0 && cwRect.top < SH) {
      perf.setOcclusion('ins', cwRect.left, cwRect.top, cwRect.right, cwRect.bottom);
    } else {
      perf.clearOcclusion('ins');
    }
  }
  function shiftAllRects(dy) {
    if (!dy) return;
    shiftRect(orbitRect, dy);
    shiftRect(sixRect, dy);
    shiftRect(cwRect, dy);
    shiftRect(traceRect, dy);
    for (let i = 0; i < glassRects.length; i++) shiftRect(glassRects[i].r, dy);
    syncInsOcclusion();
  }

  const resizeC = (c, w, h) => {
    const pw = Math.max(0, Math.round(w)),
      ph = Math.max(0, Math.round(h)),
      perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
    if (perf) return perf.resizeCanvas(c, pw, ph);
    if (c.width !== pw || c.height !== ph) {
      c.width = pw;
      c.height = ph;
      return true;
    }
    return false;
  };

  let obsIndSynced = false;
  function syncObsIndicator() {
    if (!obsInd || !obsSw || obsSw.hidden) return;
    const activeTab = state.obsMode === 'rhr' ? obsTabRhr : obsTabCyc;
    if (!activeTab) return;
    const w = activeTab.offsetWidth,
      l = activeTab.offsetLeft;
    if (w > 0) {
      obsInd.style.width = w + 'px';
      obsInd.style.transform = `translate3d(${l}px,0,0)`;
      obsIndSynced = true;
    } else {
      obsIndSynced = false;
    }
  }

  if (obsBeam) {
    obsBeam.addEventListener('animationend', () => {
      obsBeam.classList.remove('is-sweep-fwd', 'is-sweep-back');
    });
  }

  function swapHead(el, txt, dir, anim) {
    if (!el) return;
    const next = txt == null ? '' : String(txt);
    const tok = (el._hTok = (el._hTok || 0) + 1);
    if (el._hAnim) {
      try {
        el._hAnim.onfinish = null;
        el._hAnim.cancel();
      } catch (_) {}
      el._hAnim = null;
    }
    if (el.textContent === next) return;
    if (!anim || reduce || typeof el.animate !== 'function' || !el.textContent) {
      el.textContent = next;
      return;
    }
    const a1 = el.animate(
      isMob
        ? [
            { opacity: 1, transform: 'translate3d(0,0,0)' },
            { opacity: 0, transform: `translate3d(0,${-dir * 8}px,0)` }
          ]
        : [
            { opacity: 1, transform: 'translate3d(0,0,0)', filter: 'blur(0px)' },
            { opacity: 0, transform: `translate3d(0,${-dir * 7}px,0)`, filter: 'blur(3.5px)' }
          ],
      { duration: isMob ? 280 : 210, easing: isMob ? 'cubic-bezier(.22,.61,.36,1)' : 'cubic-bezier(.22,.72,.24,1)', fill: 'forwards' }
    );
    el._hAnim = a1;
    a1.onfinish = () => {
      if (el._hTok !== tok) return;
      el.textContent = next;
      try {
        a1.cancel();
      } catch (_) {}
      const a2 = el.animate(
        isMob
          ? [
              { opacity: 0, transform: `translate3d(0,${dir * 8}px,0)` },
              { opacity: 1, transform: 'translate3d(0,0,0)' }
            ]
          : [
              { opacity: 0, transform: `translate3d(0,${dir * 9}px,0)`, filter: 'blur(4px)' },
              { opacity: 1, transform: 'translate3d(0,0,0)', filter: 'blur(0px)' }
            ],
        { duration: isMob ? 620 : 540, easing: isMob ? 'cubic-bezier(.22,.61,.36,1)' : 'cubic-bezier(.18,.92,.26,1)' }
      );
      el._hAnim = a2;
      a2.onfinish = () => {
        if (el._hTok === tok) el._hAnim = null;
      };
    };
  }

  function applyObsHeaders(animate = false) {
    const isRhr = state.obsMode === 'rhr' && hasRhr;
    const dir = isRhr ? 1 : -1;
    swapHead($('#cet'), isRhr ? rhrHead.eb : cycHead.eb, dir, animate);
    swapHead($('#cht'), isRhr ? rhrHead.h : cycHead.h, dir, animate);
    if (obsLede) obsLede.textContent = isRhr ? rhrHead.lede : cycHead.lede;
    const capEl = $('#cap');
    if (capEl) capEl.classList.toggle('is-rhr-hide', isRhr);
    if (capFold) capFold.classList.toggle('is-rhr-hide', isRhr);
    if (isRhr) {
      if (state.RHR.pts.length && state.chart && state.chart.rhrSelText) {
        state.chart.rhrSelText(state.RHR.selI, 1);
      }
    } else if (state.CH.length >= 2 && state.chart && state.chart.selText) {
      state.chart.selText(state.selI, -1);
    } else if (cycHead.cap) {
      roll($('#cap'), cycHead.cap, -1);
    }
  }

  function setObsMode(mode, opts = {}) {
    const next = mode === 'rhr' && hasRhr ? 'rhr' : 'cycle';
    const changed = next !== state.obsMode;
    state.obsMode = next;
    if (changed) {
      cw$.dataset.lensDir = next === 'rhr' ? 'fwd' : 'back';
    }
    cw$.dataset.lens = next;
    if (obsTabCyc) obsTabCyc.setAttribute('aria-selected', next === 'cycle' ? 'true' : 'false');
    if (obsTabRhr) obsTabRhr.setAttribute('aria-selected', next === 'rhr' ? 'true' : 'false');
    if (lensCyc) lensCyc.setAttribute('aria-hidden', next === 'rhr' ? 'true' : 'false');
    if (lensRhr) lensRhr.setAttribute('aria-hidden', next === 'rhr' ? 'false' : 'true');
    if (cv) cv.tabIndex = next === 'cycle' && state.CH.length >= 2 ? 0 : -1;
    if (rhrCv) rhrCv.tabIndex = next === 'rhr' && state.RHR.pts.length ? 0 : -1;
    if (rhrPulseBtn) {
      rhrPulseBtn.setAttribute('aria-pressed', next === 'rhr' ? 'true' : 'false');
      rhrPulseBtn.tabIndex = next === 'rhr' ? -1 : 0;
      rhrPulseBtn.setAttribute('aria-hidden', next === 'rhr' ? 'true' : 'false');
    }
    if (rhrSec) rhrSec.classList.toggle('is-rhr-on', next === 'rhr');

    syncObsIndicator();
    if (changed || opts.force) {
      applyObsHeaders(changed && !opts.instant);
      if (state.RHR.pts.length && state.chart) {
        if (next === 'rhr') state.chart.syncRhr();
        else state.chart.drawRhrMini();
      }
      if (changed) {
        if (!reduce && obsBeam) {
          obsBeam.classList.remove('is-sweep-fwd', 'is-sweep-back');
          void obsBeam.offsetWidth;
          obsBeam.classList.add(next === 'rhr' ? 'is-sweep-fwd' : 'is-sweep-back');
        }
        lensFadeUntil = state.now + (reduce ? 0 : 0.86);
        if (opts.fromUser && !opts.silentWave) {
          const r = cw$.getBoundingClientRect();
          wave(r.left + r.width / 2, r.top + r.height / 2);
          core.buzz(5);
          pulseSkyFocus(780);
        }
        rectDirty = true;
        rectUntil = state.now + 0.95;
      }
    }
  }

  if (obsTabCyc) {
    obsTabCyc.addEventListener('click', () => setObsMode('cycle', { fromUser: true }));
  }
  if (obsTabRhr) {
    obsTabRhr.addEventListener('click', () => setObsMode('rhr', { fromUser: true }));
  }
  if (obsSw) {
    obsSw.addEventListener('keydown', e => {
      if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') {
        e.preventDefault();
        const next = state.obsMode === 'cycle' ? 'rhr' : 'cycle';
        setObsMode(next, { fromUser: true });
        (next === 'rhr' ? obsTabRhr : obsTabCyc)?.focus();
      }
    });
  }
  if (rhrPulseBtn) {
    rhrPulseBtn.addEventListener('click', ev => {
      if (!hasRhr) return;
      const next = state.obsMode === 'rhr' ? 'cycle' : 'rhr';
      const br = rhrPulseBtn.getBoundingClientRect();
      const wx = ev && ev.clientX > 0 ? ev.clientX : br.left + br.width / 2;
      const wy = ev && ev.clientY > 0 ? ev.clientY : br.top + br.height / 2;
      wave(wx, wy);
      core.buzz(6);
      pulseSkyFocus(780);
      setObsMode(next, { fromUser: true, silentWave: true });
      if (next === 'rhr' && typeof PIQMotion !== 'undefined' && PIQMotion.floatIntoView) {
        PIQMotion.floatIntoView(cw$, { align: 'nearest' });
      }
    });
  }

  function syncRects() {
    orbitRect = cpRect(orbit.getBoundingClientRect());
    sixRect = cpRect(sixBox.getBoundingClientRect());
    cwRect = cpRect(cw$.getBoundingClientRect());
    glassRects = $$('.glass').map(el => ({ el, r: cpRect(el.getBoundingClientRect()) }));
    traceRect = null;
    if (traceBody && !traceBody.hidden) {
      const r = traceBody.getBoundingClientRect();
      if (r.width > 10 && r.height > 10) traceRect = cpRect(r);
    }
    syncInsOcclusion();
    rectDirty = false;
  }

  function size() {
    state.dpr = Math.min(devicePixelRatio || 1, 2);
    state.skyDpr = isMob ? 1 : state.dpr;
    SW = innerWidth;
    SH = innerHeight;
    resizeC(sky, SW * state.skyDpr, SH * state.skyDpr);
    hw = orbit.clientWidth;
    hh = orbit.clientHeight;
    resizeC(hb, hw * state.dpr, hh * state.dpr);
    resizeC(hf, hw * state.dpr, hh * state.dpr);
    if (hw > 0 && hh > 0 && orx < 0) {
      orx = hw * 0.5;
      ory = hh * 0.5;
      positionOrb(0);
    }
    state.cw = cw$.clientWidth;
    const ch = cw$.clientHeight || state.CHH;
    state.CHH = ch;
    state.RHR.H = ch;
    resizeC(cv, state.cw * state.dpr, state.CHH * state.dpr);
    if (rhrCv && state.cw) {
      state.RHR.cw = state.cw;
      resizeC(rhrCv, state.RHR.cw * state.dpr, state.RHR.H * state.dpr);
      if (state.RHR.pts.length && state.chart && state.chart.syncRhr) state.chart.syncRhr();
    }
    syncObsIndicator();
    buildSpine(false);
    rectDirty = true;
    rectUntil = state.now + 0.8;
    nextRectAt = 0;
  }

  function drawSky(t) {
    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null,
      trans = !!(perf && perf.isTransitioning()),
      expanding = !!(perf && perf.isExpanding && perf.isExpanding()),
      occ = !trans && !expanding && perf ? perf.getOcclusion('ins') : null,
      hasTr = !trans && !expanding && traceRect && traceRect.bottom > 0 && traceRect.top < SH,
      sdpr = state.skyDpr || state.dpr;
    sc.setTransform(sdpr, 0, 0, sdpr, 0, 0);
    sc.clearRect(0, 0, SW, SH);
    sc.lineCap = 'round';
    const sy = scrollY * 0.08,
      sl = reduce ? 0 : clamp(Math.abs(sv) * 0.035, 0, 70),
      tt = reduce ? 0 : t,
      nWaves = trans || expanding ? 0 : waves.length;
    PIQStarAtlas.sync(ink);
    for (let si = 0; si < S.length; si++) {
      const s = S[si],
        x = s.x * SW - (spx - 0.5) * 52 * s.z,
        y = (((s.y * SH - sy * s.z) % SH) + SH) % SH - (spy - 0.5) * 52 * s.z,
        tw = 0.55 + 0.45 * Math.sin(tt * (0.6 + s.z) + s.p);
      let a = (0.2 + 0.7 * s.z) * tw,
        b = 0;
      const occStar =
        trans ||
        expanding ||
        !!(perf && perf.isOccluded(occ, x, y, 6)) ||
        (hasTr && x >= traceRect.left + 6 && x <= traceRect.right - 6 && y >= traceRect.top + 6 && y <= traceRect.bottom - 6);
      if (occStar) {
        const sz = s.k ? 1.4 + 1.4 * s.z : 0.55 + s.z * 0.85;
        sc.fillStyle = ik(a);
        sc.fillRect(x - sz, y - sz, sz * 2, sz * 2);
        continue;
      }
      for (let wi = 0; wi < nWaves; wi++) {
        const w = waves[wi],
          age = t - w.t;
        if (age < 0 || age >= 1.5) continue;
        const rad = age * 430,
          dx = x - w.x,
          dy = y - w.y;
        if (Math.abs(dx) > rad + 50 || Math.abs(dy) > rad + 50) continue;
        const f = Math.max(0, 1 - Math.abs(Math.hypot(dx, dy) - rad) / 50) * Math.max(0, 1 - age / 1.5);
        a += f * 0.9;
        b += f * 2;
      }
      const l = sl * s.z;
      if (l > 1.5) {
        sc.strokeStyle = ik(a);
        sc.lineWidth = 0.6 + s.z;
        sc.beginPath();
        sc.moveTo(x, y);
        sc.lineTo(x, y - Math.sign(sv) * l);
        sc.stroke();
      } else if (s.k) {
        PIQStarAtlas.drawFlareFast(sc, x, y, 2.4 + 3.6 * s.z + b, a);
      } else {
        PIQStarAtlas.drawDotFast(sc, x, y, 0.4 + s.z * 1.1 + b * 0.5, a);
      }
    }
    sc.globalAlpha = 1;
    if (!trans && !expanding) {
      let ww = 0;
      for (let i = 0; i < waves.length; i++) {
        const w = waves[i],
          age = t - w.t;
        if (age >= 1.5) continue;
        waves[ww++] = w;
        sc.strokeStyle = ik(0.22 * (1 - age / 1.5));
        sc.lineWidth = 1;
        sc.beginPath();
        sc.arc(w.x, w.y, age * 430, 0, 7);
        sc.stroke();
      }
      waves.length = ww;
    }
  }

  // ---- SACRED ANCHOR: Hero Astrolabe (100% Untouched) ----
  let rot = 0,
    hl = [1, 1, 1],
    ox = 0,
    oy = 0,
    oh = false,
    orx = -1,
    ory = 0;
  const setO = e => {
      const r = orbit.getBoundingClientRect();
      ox = e.clientX - r.left;
      oy = e.clientY - r.top;
    },
    pulse = (x, y) => {
      res = 1;
      wave(x, y);
      fin(state.AV) && count($('#big'), state.AV, 1300);
      core.buzz(8);
    };
  orbit.tabIndex = 0;
  orbit.setAttribute('role', 'group');
  orbit.setAttribute('aria-label', t('ins.orbitAria'));
  orbit.addEventListener('pointerdown', e => {
    setO(e);
    oh = true;
    pulse(e.clientX, e.clientY);
  });
  orbit.addEventListener('keydown', e => {
    if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      const r = orbit.getBoundingClientRect();
      pulse(r.left + r.width / 2, r.top + r.height / 2);
    }
  });
  orbit.addEventListener('pointermove', e => {
    if (e.pointerType === 'mouse' || oh) {
      setO(e);
      oh = true;
    }
  });
  ['pointerup', 'pointercancel', 'pointerleave'].forEach(k => orbit.addEventListener(k, () => (oh = false)));

  const chart = InsightsChart(core, PG, state);
  state.chart = chart;

  function positionOrb(rs) {
    if (isMob) {
      orb.style.transform = `translate3d(${(orx - 66).toFixed(1)}px,${(ory - 66).toFixed(1)}px,0)`;
    } else {
      orb.style.transform = `translate(${orx - 66}px,${ory - 66}px) scale(${1 + 0.1 * (oh ? 1 : 0) + 0.06 * rs})`;
    }
  }

  function prepareEnter() {
    scrollY = 0;
    lsy = 0;
    sv = 0;
    HP = 0;
    _hpStr = '0';
    oh = false;
    PG.style.setProperty('--hp', '0');
    if ((!hw || !hh || !state.cw) && (orbit.clientWidth || cw$.clientWidth)) {
      size();
    }
    syncRects();
    if (hw > 0 && hh > 0) {
      orx = hw * 0.5;
      ory = hh * 0.5;
      drawHero(state.now, 0);
    }
  }

  function drawHero(t, dt) {
    const NR = RG.length,
      R = Math.min(hw * 0.46, 182),
      cx = hw / 2,
      cy = hh * 0.48,
      tilt = (62 - 24 * HP) * D + (spy - 0.5) * 0.24,
      rl = -11 * D + (spx - 0.5) * 0.24,
      cT = Math.cos(tilt),
      sT = Math.sin(tilt),
      cR = Math.cos(rl),
      sR = Math.sin(rl);
    rot += reduce ? 0 : dt * (0.05 + clamp(sv * 0.0004, -3, 3));
    res = Math.max(0, res - dt * 0.9);
    const rs = reduce ? 0 : res;
    for (const c of [hbc, hfc]) {
      c.setTransform(state.dpr, 0, 0, state.dpr, 0, 0);
      c.clearRect(0, 0, hw, hh);
      c.lineCap = 'round';
    }
    const P = (a, k) => {
        const r = R * k * (1 + 0.035 * rs * Math.sin(t * 9 - k * 8)),
          y0 = r * Math.sin(a),
          z = y0 * sT,
          s = 1 / (1 - z / (R * 4.2)),
          X = r * Math.cos(a) * s,
          Y = y0 * cT * s;
        return [cx + X * cR - Y * sR, cy + X * sR + Y * cR, z / R, s];
      },
      dep = z => 0.55 + (0.45 * (z + 1)) / 2;
    const arc = (c, k, a, b) => {
      c.beginPath();
      for (let i = 0; i <= 60; i++) {
        const q = P(a + ((b - a) * i) / 60, k);
        i ? c.lineTo(q[0], q[1]) : c.moveTo(q[0], q[1]);
      }
      c.stroke();
    };
    const off = state.CH.length - RG.length,
      rgSel = state.selI - off,
      hasMatch = state.selActive && rgSel >= 0 && rgSel < RG.length;
    for (let i = 0; i < 3; i++) hl[i] += ((hasMatch ? (i == rgSel ? 1.5 : 0.3) : 1) - hl[i]) * (1 - Math.exp(-dt * 8));
    const a0 = -Math.PI / 2 + rot;
    hbc.strokeStyle = ik(0.28);
    hbc.lineWidth = 0.7;
    {
      const q1 = P(a0, NR ? 0.5 : 1),
        q2 = P(a0, 1);
      hbc.beginPath();
      hbc.moveTo(q1[0], q1[1]);
      hbc.lineTo(q2[0], q2[1]);
      hbc.stroke();
    }
    for (let r = 0; r <= NR; r++) {
      const k = NR ? 0.5 + (0.5 * r) / NR : 1,
        live = r == NR,
        h = live ? 1 : hl[r],
        DL = live ? RG.cur : RG[r].len,
        PD = live ? RG.curPer : RG[r].per;
      hbc.lineWidth = hfc.lineWidth = 0.6;
      hbc.strokeStyle = hfc.strokeStyle = ik(0.13 * Math.min(1.4, h) * (live ? 1.4 : 1));
      hbc.setLineDash(live ? [2, 4] : []);
      hfc.setLineDash(live ? [2, 4] : []);
      arc(hbc, k, -Math.PI, 0);
      arc(hfc, k, 0, Math.PI);
      hbc.setLineDash([]);
      hfc.setLineDash([]);
      for (let i = 0; i < DL; i++) {
        if (live && RG.open && i >= RG.cd) break;
        const q = P(a0 + (i / DL) * 6.2832, k),
          c = q[2] > 0 ? hfc : hbc,
          pd = i < PD,
          on = live ? i < RG.cd : true,
          A = dep(q[2]) * Math.min(1, h) * (on ? 1 : 0.85),
          sz = (pd ? 3.5 : 1.6) * q[3] * (h > 1 ? 1.25 : 1) * (1 + 0.6 * rs * Math.max(0, Math.sin(t * 9 - i * 0.5)));
        c.fillStyle = c.strokeStyle = ik(A);
        c.lineWidth = 1;
        c.beginPath();
        c.arc(q[0], q[1], sz, 0, 7);
        on ? c.fill() : c.stroke();
        if (live && i == RG.cd - 1) {
          PIQStarAtlas.drawGlow(c, ink, q[0], q[1], 24, 0.8);
          c.fillStyle = ik(1);
          c.beginPath();
          c.arc(q[0], q[1], 4.2, 0, 7);
          c.fill();
        }
      }
    }
    orx < 0 && ((orx = hw / 2), (ory = hh / 2));
    const tx = oh
        ? ox
        : reduce
          ? hw / 2
          : clamp(hw / 2 + (spx - 0.5) * hw * 0.62 + Math.sin(t * 0.55) * hw * 0.16, 66, Math.max(66, hw - 66)),
      ty = oh
        ? oy
        : reduce
          ? hh * 0.5
          : clamp(hh * 0.5 + (spy - (isMob ? 0.5 : 0.4)) * hh * 0.46 + Math.cos(t * 0.4) * hh * 0.1, 66, Math.max(66, hh - 66)),
      f = reduce ? 1 : 1 - Math.exp(-dt * (oh ? 14 : 2.2));
    orx += (tx - orx) * f;
    ory += (ty - ory) * f;
    positionOrb(rs);
  }

  let last = 0,
    lsy = 0,
    vis = r => !!r && r.bottom > -60 && r.top < SH + 60;

  function loop(ts) {
    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
    const inTrans = !!(perf && perf.isTransitioning && perf.isTransitioning());
    const t = ts / 1000;
    const dt = Math.min(0.05, t - last || 0.016);
    last = t;
    state.now = t;
    if (!inTrans && !state.cw && cw$.clientWidth) size();
    if (!inTrans && hasRhr && cw$.clientWidth && state.RHR.cw !== cw$.clientWidth) {
      state.RHR.cw = cw$.clientWidth;
      resizeC(rhrCv, state.RHR.cw * state.dpr, state.RHR.H * state.dpr);
      state.chart.syncRhr();
      syncObsIndicator();
    }
    if (!inTrans && hasRhr && rhrMiniCv && rhrMiniCv.clientWidth > 0) {
      const wantKey = `${ink}|${state.obsMode}|${rhrMiniCv.clientWidth}|${state.dpr}|${state.RHR.pts.length}|${state.RHR.baseline}`;
      if (state.rhrMiniKey !== wantKey) state.chart.drawRhrMini();
    }
    if (!inTrans && hasRhr && !obsIndSynced && obsSw && !obsSw.hidden) {
      syncObsIndicator();
    }
    if (!inTrans && !document.body.classList.contains('busy') && window.scrollY !== scrollY) {
      const prev = scrollY;
      scrollY = window.scrollY;
      if (!rectDirty && orbitRect) shiftAllRects(prev - scrollY);
      else rectDirty = true;
    }
    if (!inTrans && (rectDirty || (t < rectUntil && t >= nextRectAt))) {
      syncRects();
      nextRectAt = t + 0.11;
    } else if (!inTrans && rectUntil > 0 && t >= rectUntil) {
      rectUntil = 0;
      syncRects();
    }
    const sy = scrollY;
    sv += ((sy - lsy) / dt - sv) * 0.15;
    lsy = sy;
    HP = hh ? clamp(sy / (hh * 0.9)) : 0;
    const hpStr = HP.toFixed(3);
    if (!inTrans && hpStr !== _hpStr) {
      _hpStr = hpStr;
      PG.style.setProperty('--hp', hpStr);
    }
    if (isMob) {
      if (reduce) {
        spx = 0.5;
        spy = 0.5;
      } else {
        const idleAge = t - lastMove;
        if (idleAge > 3.2) {
          idleMix = Math.min(1, idleMix + dt / 2.4);
        } else {
          idleMix = Math.max(0, idleMix - dt / 0.45);
        }
        const sm = idleMix * idleMix * (3 - 2 * idleMix);
        const idleX = 0.5 + 0.22 * Math.sin(t * 0.32);
        const idleY = 0.5 + 0.18 * Math.cos(t * 0.25);
        const tgtX = px + (idleX - px) * sm;
        const tgtY = py + (idleY - py) * sm;
        const pEase = 1 - Math.exp(-dt * 9.0);
        const maxStep = 2.4 * dt;
        spx += clamp((tgtX - spx) * pEase, -maxStep, maxStep);
        spy += clamp((tgtY - spy) * pEase, -maxStep, maxStep);
      }
    } else {
      if (t - lastMove > 2.5) {
        if (reduce) {
          px = 0.5;
          py = 0.5;
        } else {
          px = 0.5 + 0.3 * Math.sin(t * 0.35);
          py = 0.4 + 0.25 * Math.cos(t * 0.27);
        }
      }
      const pEase = 1 - Math.exp(-dt * 9.5);
      spx += (px - spx) * pEase;
      spy += (py - spy) * pEase;
    }
    const gx = spx * SW,
      gy = spy * SH;
    if (!inTrans) {
      for (let i = 0; i < glassRects.length; i++) {
        const { el, r } = glassRects[i];
        if (r.width < 2 || r.height < 2 || r.bottom < 0 || r.top > SH) continue;
        core.glassLight(
          el,
          gx - r.left,
          gy - r.top,
          Math.atan2(gy - r.top - r.height / 2, gx - r.left - r.width / 2) * 57.3 + 90,
          r.width,
          r.height
        );
      }
      if (dm) {
        const dmS = (30 + (reduce ? 0 : 10 * Math.min(1, Math.abs(sv) / 900) + (state.hold || state.RHR.hold ? 12 : 0))).toFixed(1);
        if (dm._sc !== dmS) {
          dm._sc = dmS;
          dm.setAttribute('scale', dmS);
        }
      }
    }
    drawSky(t);
    if (vis(orbitRect)) drawHero(t, dt);
    if (!inTrans) spine();
    if (vis(cwRect)) {
      const fading = t < lensFadeUntil;
      if (state.obsMode === 'rhr' && hasRhr) {
        if (fading) state.chart.drawChart(t, dt);
        state.chart.drawRhr(t, dt);
      } else {
        state.chart.drawChart(t, dt);
        if (fading && hasRhr) state.chart.drawRhr(t, dt);
      }
    }
    requestAnimationFrame(loop);
  }

  // ---- Algorithm Trace Ephemeris Ledger (#x-trace-btn + #x-trace-body) ----
  const traceBtn = $('#x-trace-btn'),
    traceBody = $('#x-trace-body');
  let liveTrace = null,
    liveDiag = null,
    traceReqToken = 0;

  const isDiagObj = v => !!(v && typeof v === 'object' && !Array.isArray(v));
  const fmtTrim = v => (typeof v === 'string' && v.trim() ? v.trim() : '');
  const fmtNum = (v, dp) => {
    if (!fin(v)) return '—';
    const clean = Math.abs(v) < 1e-9 ? 0 : v;
    const s = clean.toFixed(dp);
    return clean < 0 ? '−' + s.slice(1) : s;
  };
  const fmtSigned = (v, dp) => {
    if (!fin(v)) return '—';
    const clean = Math.abs(v) < 1e-9 ? 0 : v;
    const body = Math.abs(clean).toFixed(dp);
    return (clean > 0 ? '+' : clean < 0 ? '−' : '') + body;
  };
  const fmtPct = (v, dp) => (fin(v) ? fmtNum(v * 100, dp) + '%' : '—');
  const fmtSignedPct = (v, dp) => (fin(v) ? fmtSigned(v * 100, dp) + '%' : '—');
  const fmtDay = (v, dp) => (fin(v) ? t('ins.trDayUnit', { v: fmtNum(v, dp) }) : '—');

  function regimeText(regime) {
    const r = fmtTrim(regime);
    if (r === 'bayesian_layer12') return t('ins.trRegBayes');
    if (r === 'mature_hybrid_ml') return t('ins.trRegHybrid');
    if (r === 'fallback') return t('ins.trRegFallback');
    return r || '—';
  }

  function driftInfo(stateVal) {
    const s = fmtTrim(stateVal);
    if (s === 'stable') return { key: 'stable', label: t('ins.trDriftStable') };
    if (s === 'monitoring') return { key: 'monitoring', label: t('ins.trDriftMon') };
    if (s === 'soft_reset') return { key: 'soft_reset', label: t('ins.trDriftReset') };
    return { key: 'unknown', label: '—' };
  }

  function regLabelText(reg) {
    const r = fmtTrim(reg);
    if (r === 'regular') return t('s1.regRegular');
    if (r === 'moderate') return t('s1.regModerate');
    if (r === 'irregular') return t('s1.regIrregular');
    return r;
  }

  function buildDiagnosticsHtml(diag) {
    const post = isDiagObj(diag.posterior) ? diag.posterior : null;
    const skip = isDiagObj(diag.skipTrack) ? diag.skipTrack : null;
    const cp = isDiagObj(diag.changepoint) ? diag.changepoint : null;
    const ci = isDiagObj(diag.conformalInterval) ? diag.conformalInterval : null;
    const sig = isDiagObj(diag.signals) ? diag.signals : null;

    const engineId = fmtTrim(diag.engineId);
    const fbLevel = fmtTrim(diag.fallbackLevel);
    const regTxt = regimeText(diag.regime);

    const covVal =
      ci && fin(ci.targetCoverage) && ci.targetCoverage > 0 && ci.targetCoverage <= 1
        ? String(Math.round(ci.targetCoverage * 100))
        : '80';
    const ciRange =
      ci && fin(ci.qLoDays) && fin(ci.qHiDays)
        ? t('ins.trDayUnit', { v: fmtNum(ci.qLoDays, 1) + '–' + fmtNum(ci.qHiDays, 1) })
        : '—';
    const ciSubParts = [];
    if (ci && fin(ci.widthDays)) ciSubParts.push(t('ins.trWidth', { w: fmtNum(ci.widthDays, 1) }));
    const ciTier = ci ? fmtTrim(ci.tier) : '';
    if (ciTier === 'calibrated') ciSubParts.push(t('ins.trTierCal'));
    else if (ciTier === 'uncalibrated') ciSubParts.push(t('ins.trTierUncal'));
    else if (ciTier) ciSubParts.push(ciTier);
    const ciSub = ciSubParts.length ? ciSubParts.join(' · ') : '—';

    const neffStr = fin(diag.effectiveSampleSize) ? fmtNum(diag.effectiveSampleSize, 1) : '—';
    const sampleStr = fin(diag.sampleCount) && diag.sampleCount >= 0 ? String(Math.round(diag.sampleCount)) : '';
    const hasGate = fin(diag.hermiteGate);
    const gateStr = hasGate ? fmtNum(diag.hermiteGate, 2) : '—';
    const gatePct = hasGate ? clamp(diag.hermiteGate, 0, 1) * 100 : 0;

    const drift = driftInfo(cp ? cp.state : null);
    const resetSub =
      cp && fin(cp.resetCount) && cp.resetCount >= 0
        ? t('ins.trResets', { n: String(Math.round(cp.resetCount)) })
        : '—';

    const stripHtml =
      '<div class="x-tr-strip">' +
      '<div class="x-tr-cell">' +
      `<span class="x-tr-k">${esc(t('ins.trRegime'))}</span>` +
      `<div class="x-tr-v x-tr-v-row"><span class="x-tr-reg">${esc(regTxt)}</span>${
        fbLevel ? `<span class="x-tr-lvl">${esc(fbLevel)}</span>` : ''
      }</div>` +
      `<span class="x-tr-sub x-tr-code">${esc(engineId || '—')}</span>` +
      '</div>' +
      '<div class="x-tr-cell">' +
      `<span class="x-tr-k">${esc(t('ins.trConformal', { cov: covVal }))}</span>` +
      `<div class="x-tr-v">${esc(ciRange)}</div>` +
      `<span class="x-tr-sub">${esc(ciSub)}</span>` +
      '</div>' +
      '<div class="x-tr-cell">' +
      `<span class="x-tr-k">${esc(t('ins.trKish'))}</span>` +
      `<div class="x-tr-v">${esc(neffStr)}${sampleStr ? `<small class="x-tr-den">/ ${esc(sampleStr)}</small>` : ''}</div>` +
      `<span class="x-tr-sub">${esc(t('ins.trGate', { g: gateStr }))}</span>` +
      `<span class="x-tr-gate" aria-hidden="true"><i style="width:${gatePct.toFixed(1)}%"></i></span>` +
      '</div>' +
      '<div class="x-tr-cell">' +
      `<span class="x-tr-k">${esc(t('ins.trDrift'))}</span>` +
      `<div class="x-tr-v x-tr-v-row"><i class="x-tr-dot" data-state="${esc(drift.key)}" aria-hidden="true"></i><span>${esc(
        drift.label
      )}</span></div>` +
      `<span class="x-tr-sub">${esc(resetSub)}</span>` +
      '</div>' +
      '</div>';

    const muMain = post ? fmtDay(post.muDays, 1) : '—';
    const muLog = post && fin(post.logMuN) ? `ln ${fmtNum(post.logMuN, 3)}` : '';
    const sigMain = post
      ? fin(post.sigmaDays)
        ? fmtDay(post.sigmaDays, 2)
        : fin(post.logSigmaPost)
          ? `ln ${fmtNum(post.logSigmaPost, 3)}`
          : '—'
      : '—';
    const sigLog = post && fin(post.sigmaDays) && fin(post.logSigmaPost) ? `ln ${fmtNum(post.logSigmaPost, 3)}` : '';
    const priorMain = post ? fmtDay(post.priorMuDays, 1) : '—';

    const pNormStr = skip ? fmtPct(skip.pNormal, 1) : '—';
    const hasPSkip = !!(skip && fin(skip.pSkipped));
    const pSkipStr = hasPSkip ? fmtPct(skip.pSkipped, 1) : '—';

    const sPosStr = cp ? fmtNum(cp.sPos, 2) : '—';
    const sNegStr = cp ? fmtNum(cp.sNeg, 2) : '—';
    const sVarStr = cp ? fmtNum(cp.sVar, 2) : '—';

    const ledgerHtml =
      '<div class="x-tr-ledger">' +
      '<div class="x-tr-row">' +
      `<span class="x-tr-rk">${esc(t('ins.trPost'))}</span>` +
      '<div class="x-tr-rv">' +
      `<span class="x-tr-m"><em>μ<sub>n</sub></em><b>${esc(muMain)}</b>${muLog ? `<small>${esc(muLog)}</small>` : ''}</span>` +
      `<span class="x-tr-m"><em>σ<sub>post</sub></em><b>${esc(sigMain)}</b>${sigLog ? `<small>${esc(sigLog)}</small>` : ''}</span>` +
      `<span class="x-tr-m"><em>${esc(t('ins.trPrior'))}</em><b>${esc(priorMain)}</b></span>` +
      '</div>' +
      '</div>' +
      '<div class="x-tr-row">' +
      `<span class="x-tr-rk">${esc(t('ins.trSkip'))}</span>` +
      '<div class="x-tr-rv">' +
      `<span class="x-tr-m"><em>P(normal)</em><b>${esc(pNormStr)}</b><small>${esc(t('ins.trSkipNorm'))}</small></span>` +
      (hasPSkip
        ? `<span class="x-tr-m"><em>P(skip)</em><b>${esc(pSkipStr)}</b><small>${esc(t('ins.trSkipMiss'))}</small></span>`
        : '') +
      '</div>' +
      '</div>' +
      '<div class="x-tr-row">' +
      `<span class="x-tr-rk">${esc(t('ins.trCusum'))}</span>` +
      '<div class="x-tr-rv">' +
      `<span class="x-tr-m"><em>S<sup>+</sup></em><b>${esc(sPosStr)}</b></span>` +
      `<span class="x-tr-m"><em>S<sup>−</sup></em><b>${esc(sNegStr)}</b></span>` +
      `<span class="x-tr-m"><em>S<sub>var</sub></em><b>${esc(sVarStr)}</b></span>` +
      '</div>' +
      '</div>' +
      '</div>';

    const sigTags = [];
    if (sig) {
      const s1Parts = [];
      if (fin(sig.s1PriorDays) && sig.s1PriorDays > 0) s1Parts.push(t('ins.trDayUnit', { v: fmtNum(sig.s1PriorDays, 0) }));
      const s1Reg = regLabelText(sig.s1Regularity);
      if (s1Reg) s1Parts.push(s1Reg);
      if (s1Parts.length) sigTags.push(t('ins.trSigS1', { v: s1Parts.join(' · ') }));

      if (fin(sig.disruptorMaskedCount) && sig.disruptorMaskedCount > 0) {
        sigTags.push(t('ins.trSigDisrupt', { n: String(Math.round(sig.disruptorMaskedCount)) }));
      }
      if (fin(sig.weightDeltaPct) || sig.weightShiftWidened === true) {
        const wParts = [fin(sig.weightDeltaPct) ? fmtSignedPct(sig.weightDeltaPct, 1) : '—'];
        if (sig.weightShiftWidened === true) wParts.push(t('ins.trSigWidened'));
        sigTags.push(t('ins.trSigWeight', { v: wParts.join(' · ') }));
      }
      if (fin(sig.tzJumpHours) && Math.abs(sig.tzJumpHours) > 0) {
        const absTz = Math.abs(sig.tzJumpHours);
        const tzStr = fmtNum(absTz, Math.abs(absTz - Math.round(absTz)) < 1e-6 ? 0 : 1);
        sigTags.push(t('ins.trSigTz', { h: tzStr }));
      }
      if ((fin(sig.mucusPeakDay) && sig.mucusPeakDay > 0) || sig.mucusNarrowed === true) {
        const mBase =
          fin(sig.mucusPeakDay) && sig.mucusPeakDay > 0
            ? t('ins.trSigMucus', { day: String(Math.round(sig.mucusPeakDay)) })
            : t('ins.trSigMucusAct');
        sigTags.push(sig.mucusNarrowed === true ? `${mBase} · ${t('ins.trSigNarrowed')}` : mBase);
      }
      if (fin(sig.ppgRhrDeltaBpm) || (fin(sig.ppgAcceptedCount) && sig.ppgAcceptedCount > 0)) {
        const pParts = [];
        if (fin(sig.ppgRhrDeltaBpm)) pParts.push(`${fmtSigned(sig.ppgRhrDeltaBpm, 1)} bpm`);
        if (fin(sig.ppgAcceptedCount) && sig.ppgAcceptedCount > 0) pParts.push(`n=${Math.round(sig.ppgAcceptedCount)}`);
        sigTags.push(t('ins.trSigPpg', { v: pParts.join(' · ') }));
      }
    }

    const fusionHtml =
      '<div class="x-tr-fusion">' +
      `<span class="x-tr-sec-k">${esc(t('ins.trFusion'))}</span>` +
      (sigTags.length
        ? `<div class="x-tr-tags">${sigTags.map(tag => `<span class="x-tr-tag">${esc(tag)}</span>`).join('')}</div>`
        : `<span class="x-tr-none">${esc(t('ins.trSigNone'))}</span>`) +
      '</div>';

    const shapList = Array.isArray(diag.treeShap)
      ? diag.treeShap.filter(item => isDiagObj(item) && fmtTrim(item.feature) && fin(item.contributionDays))
      : [];
    let shapHtml = '';
    if (shapList.length) {
      const maxAbs = Math.max(...shapList.map(item => Math.abs(item.contributionDays)), 0.05);
      const rows = shapList
        .map(item => {
          const rawFeat = fmtTrim(item.feature);
          const dispFeat = rawFeat.replace(/_/g, ' ');
          const val = Math.abs(item.contributionDays) < 1e-9 ? 0 : item.contributionDays;
          const pct = clamp((Math.abs(val) / maxAbs) * 48, 2, 48);
          const bar =
            val > 1e-6
              ? `<i class="x-tr-shap-bar is-pos" style="width:${pct.toFixed(1)}%" aria-hidden="true"></i>`
              : val < -1e-6
                ? `<i class="x-tr-shap-bar is-neg" style="width:${pct.toFixed(1)}%" aria-hidden="true"></i>`
                : '<i class="x-tr-shap-zero" aria-hidden="true"></i>';
          const valTxt = t('ins.trDayUnit', { v: fmtSigned(val, 2) });
          return (
            '<div class="x-tr-shap-row">' +
            `<span class="x-tr-shap-f" title="${esc(rawFeat)}">${esc(dispFeat)}</span>` +
            `<span class="x-tr-shap-track" aria-hidden="true"><i class="x-tr-shap-axis"></i>${bar}</span>` +
            `<span class="x-tr-shap-v">${esc(valTxt)}</span>` +
            '</div>'
          );
        })
        .join('');
      shapHtml =
        '<div class="x-tr-shap">' +
        `<div class="x-tr-shap-head"><span class="x-tr-sec-k">${esc(t('ins.trShap'))}</span><span class="x-tr-shap-note">${esc(
          t('ins.trShapNote')
        )}</span></div>` +
        `<div class="x-tr-shap-list">${rows}</div>` +
        '</div>';
    }

    return stripHtml + ledgerHtml + fusionHtml + shapHtml;
  }

  function renderTrace(tr, diag) {
    if (!traceBody) return;
    const hasSteps = !!(tr && Array.isArray(tr.steps) && tr.steps.length);
    const hasDiag = isDiagObj(diag);
    if (!hasSteps && !hasDiag) {
      traceBody.innerHTML = `<p class="x-trace-empty">${esc(t('ins.traceEmpty'))}</p>`;
      return;
    }
    const parts = [];
    if (tr && typeof tr === 'object') {
      const lenStr = fin(tr.predictedCycleLength) ? String(Math.round(tr.predictedCycleLength * 10) / 10) : '—',
        ivStr = fin(tr.interval) ? String(Math.round(tr.interval * 10) / 10) : '—',
        confStr = fin(tr.confidence) ? String(Math.round(tr.confidence * 100)) : '—',
        nVal = fin(tr.sampleCount) && tr.sampleCount >= 0 ? Math.round(tr.sampleCount) : 0,
        meta = t('ins.traceMeta', {
          stage: fmtTrim(tr.stageLabel) || '—',
          n: nVal,
          len: lenStr,
          iv: ivStr,
          conf: confStr
        });
      parts.push(`<p class="x-trace-meta">${esc(meta)}</p>`);
    }
    if (hasDiag) parts.push(buildDiagnosticsHtml(diag));
    if (hasSteps) {
      const stepsHtml = tr.steps
        .map(
          (s, i) =>
            `<div class="x-trace-step"><span class="x-trace-idx">${String(i + 1).padStart(2, '0')}</span><b>${esc(
              (s && s.name) || ''
            )} · ${esc((s && s.valueText) || '')}</b><span>${esc((s && s.description) || '')}</span></div>`
        )
        .join('');
      if (hasDiag) parts.push(`<span class="x-tr-sec-k x-tr-steps-k">${esc(t('ins.trSteps'))}</span>`);
      parts.push(`<div class="x-trace-steps">${stepsHtml}</div>`);
    }
    traceBody.innerHTML = parts.join('');
  }

  // ---- Complete Sibling Resolution & Unhurried Symmetric Disclosures (#112) ----
  const rhrPopSibs = () => [fcSec].filter(Boolean);
  const v2NotesSibs = () => [traceWrap, fcR, srctEl].filter(Boolean);
  const traceSibs = () => {
    const isShell = !!(document.body && document.body.classList.contains('piq-shell'));
    return (isShell ? [srctEl] : [fcR, srctEl]).filter(Boolean);
  };

  function closePopInstant(el, btn) {
    if (btn && btn.tagName === 'BUTTON') btn.setAttribute('aria-expanded', 'false');
    if (!el) return;
    if (typeof el.getAnimations === 'function') {
      try {
        el.getAnimations().forEach(a => {
          a.onfinish = null;
          a.cancel();
        });
      } catch (_) {}
    }
    el.hidden = true;
    el.style.clipPath = '';
    el.style.opacity = '';
    el.style.transform = '';
  }

  function closeRhrPop(instant) {
    if (!rhrInfoPop) return;
    if (instant || rhrInfoPop.hidden) {
      closePopInstant(rhrInfoPop, rhrInfoBtn);
      return;
    }
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(rhrInfoPop, false, {
        trigger: rhrInfoBtn,
        tier: 'popover',
        siblings: rhrPopSibs(),
        durClose: 580,
        mobDurClose: 600,
        onClose: () => {
          rectDirty = true;
        }
      });
    } else {
      closePopInstant(rhrInfoPop, rhrInfoBtn);
    }
  }

  function closeV2Notes(instant) {
    if (!v2NotesEl) return;
    if (instant || v2NotesEl.hidden) {
      closePopInstant(v2NotesEl, v2NotesBtn);
      return;
    }
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(v2NotesEl, false, {
        trigger: v2NotesBtn,
        tier: 'popover',
        siblings: v2NotesSibs(),
        durClose: 580,
        mobDurClose: 600,
        onClose: () => {
          rectDirty = true;
        }
      });
    } else {
      closePopInstant(v2NotesEl, v2NotesBtn);
    }
  }

  if (rhrInfoBtn && rhrInfoPop) {
    rhrInfoBtn.addEventListener('click', ev => {
      const nextOpen = rhrInfoPop.hidden || rhrInfoBtn.getAttribute('aria-expanded') !== 'true';
      const br = rhrInfoBtn.getBoundingClientRect();
      wave(ev && ev.clientX > 0 ? ev.clientX : br.left + br.width / 2, ev && ev.clientY > 0 ? ev.clientY : br.top + br.height / 2);
      rectDirty = true;
      rectUntil = state.now + (nextOpen ? 0.82 : 0.74);
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(rhrInfoPop, nextOpen, {
          trigger: rhrInfoBtn,
          tier: 'popover',
          siblings: rhrPopSibs(),
          durOpen: 680,
          durClose: 580,
          mobDurOpen: 700,
          mobDurClose: 600,
          onOpen: () => {
            rectDirty = true;
          },
          onClose: () => {
            rectDirty = true;
          }
        });
      } else {
        rhrInfoPop.hidden = !nextOpen;
        rhrInfoBtn.setAttribute('aria-expanded', nextOpen ? 'true' : 'false');
      }
      core.buzz(4);
    });
  }

  if (v2NotesBtn && v2NotesEl) {
    v2NotesBtn.addEventListener('click', ev => {
      const nextOpen = v2NotesEl.hidden || v2NotesBtn.getAttribute('aria-expanded') !== 'true';
      const br = v2NotesBtn.getBoundingClientRect();
      wave(ev && ev.clientX > 0 ? ev.clientX : br.left + br.width / 2, ev && ev.clientY > 0 ? ev.clientY : br.top + br.height / 2);
      rectDirty = true;
      rectUntil = state.now + (nextOpen ? 0.82 : 0.74);
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(v2NotesEl, nextOpen, {
          trigger: v2NotesBtn,
          tier: 'popover',
          siblings: v2NotesSibs(),
          durOpen: 680,
          durClose: 580,
          mobDurOpen: 700,
          mobDurClose: 600,
          onOpen: () => {
            rectDirty = true;
          },
          onClose: () => {
            rectDirty = true;
          }
        });
      } else {
        v2NotesEl.hidden = !nextOpen;
        v2NotesBtn.setAttribute('aria-expanded', nextOpen ? 'true' : 'false');
      }
      core.buzz(4);
    });
  }

  function scrubTraceDrawer() {
    liveTrace = null;
    liveDiag = null;
    traceRect = null;
    if (traceBtn && traceBtn.tagName === 'BUTTON') {
      traceBtn.setAttribute('aria-expanded', 'false');
    }
    if (traceBody) {
      if (typeof traceBody.getAnimations === 'function') {
        try {
          traceBody.getAnimations().forEach(a => {
            a.onfinish = null;
            a.cancel();
          });
        } catch (_) {}
      }
      traceBody.hidden = true;
      traceBody.style.height = '';
      traceBody.style.overflow = '';
      traceBody.style.opacity = '';
      traceBody.style.clipPath = '';
      traceBody.style.transform = '';
      traceBody.textContent = '';
    }
  }

  if (traceBtn && traceBody && traceBtn.tagName === 'BUTTON') {
    traceBtn.addEventListener('click', ev => {
      const nextOpen = traceBtn.getAttribute('aria-expanded') !== 'true';
      if (nextOpen && !traceBody.firstChild) {
        const curSnap = typeof core.api.snapshot === 'function' ? core.api.snapshot() : null;
        if (curSnap) {
          liveTrace = curSnap.trace || null;
          liveDiag = isDiagObj(curSnap.traceDiagnostics) ? curSnap.traceDiagnostics : null;
        }
        renderTrace(liveTrace, liveDiag);
      }
      const br = traceBtn.getBoundingClientRect();
      wave(ev && ev.clientX > 0 ? ev.clientX : br.left + br.width / 2, ev && ev.clientY > 0 ? ev.clientY : br.top + br.height / 2);
      core.buzz(5);
      pulseSkyFocus(780);
      rectDirty = true;
      rectUntil = state.now + (nextOpen ? 0.95 : 0.82);
      if (typeof PIQPerf !== 'undefined' && PIQPerf.beginExpand) {
        PIQPerf.beginExpand('ins-trace', nextOpen ? 840 : 700);
      }
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(traceBody, nextOpen, {
          trigger: traceBtn,
          tier: 'card',
          siblings: traceSibs(),
          revealChildren: '.x-trace-meta, .x-tr-strip, .x-tr-ledger, .x-tr-fusion, .x-tr-shap, .x-trace-steps, .x-trace-empty',
          durOpen: 780,
          durClose: 640,
          mobDurOpen: 800,
          mobDurClose: 660,
          autoFloat: nextOpen,
          floatOpts: { align: 'nearest' },
          onOpen: () => {
            if (typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) PIQPerf.endExpand('ins-trace');
            rectDirty = true;
            rectUntil = state.now + 0.2;
          },
          onClose: () => {
            if (typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) PIQPerf.endExpand('ins-trace');
            rectDirty = true;
            rectUntil = state.now + 0.2;
          }
        });
      } else {
        traceBody.hidden = !nextOpen;
        traceBtn.setAttribute('aria-expanded', nextOpen ? 'true' : 'false');
      }
    });
  }

  // Meridian funnel row starfield linkage
  $$('#x-forecast .x-fc-h').forEach(row => {
    const ping = ev => {
      const r = row.getBoundingClientRect();
      wave(ev && ev.clientX > 0 ? ev.clientX : r.left + r.width / 2, ev && ev.clientY > 0 ? ev.clientY : r.top + r.height / 2);
      core.buzz(4);
    };
    row.addEventListener('pointerdown', ping);
    row.addEventListener('keydown', e => {
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        ping(null);
      }
    });
  });

  function bindData(first) {
    const Q = read(),
      m = core.m,
      c = core.cycleNow() || {},
      n = Q.complete,
      tt = Q.total,
      ni = Q.ni,
      iv = Q.iv,
      vi = Q.validIntervals,
      st = Q.starts,
      f = fd,
      AV = Q.avg,
      cd = fin(c.cd) && c.cd > 0 ? c.cd : 0,
      cs = nz(c.cs),
      ns = nz(c.ns),
      ln = fin(c.len) && c.len > 0 ? c.len : cs != null && ns != null && ns > cs ? ns - cs : 0,
      k0c = Math.max(0, ni - 5),
      base = ni ? vi[k0c].start : 0,
      plot = n > 1 && ni > 1,
      pn = cw(n, 'ui.cycleW'),
      spd = Q.shortest != null && Q.longest != null ? Math.max(0, Q.longest - Q.shortest) : 0,
      big = $('#big'),
      mo0 = f(Q.first, { month: 'short' }),
      mo1 = f(Q.last, { month: 'short' }),
      nx = $('#ns'),
      tk = $('#ntk'),
      mk = $('#ns .mkr'),
      live = cs != null && cd > 0,
      mark = p => {
        mk.style.left = (clamp(p) * 100).toFixed(1) + '%';
        mk.dataset.a = p < 0.22 ? 'l' : p > 0.78 ? 'r' : '';
      },
      ticks = (len, d) => Array.from({ length: Math.min(len, 120) }, (_, i) => `<i${i < d ? ' class="f"' : ''}></i>`).join('');

    state.B0 = base;
    state.AV = AV;
    state.NC = n;
    RG = [];
    const validVi = Array.isArray(Q.validIntervals) ? Q.validIntervals : [];
    const viStart = Math.max(0, validVi.length - 3);
    for (let k = viStart; k < validVi.length; k++) {
      const v = validVi[k];
      if (v && fin(v.len)) {
        RG.push({ len: v.len, per: fin(v.per) && v.per > 0 ? v.per : Q.avgPer || 0 });
      }
    }
    RG.cd = cd;
    RG.open = !ln;
    RG.cur = cd ? Math.max(cd, ln || AV || state.T1) : 0;
    RG.curPer = fin(c.per) && c.per > 0 ? c.per : 0;

    // Sacred Hero bindings (untouched)
    $('#capt').textContent = n ? t('ins.avgBase', { n, c: pn }) : t('ins.avgNone');
    const capUnit = $('.cap b');
    capUnit.textContent = fin(AV) ? t(core.i18n.plural(AV, 'ui.dayW')) : '';
    capUnit.hidden = !fin(AV);
    $('#obs').textContent =
      tt && Q.first != null ? t('ins.obsRange', { r: mo0 === mo1 ? mo0 : mo0 + ' – ' + mo1 }) : t('ins.obs');
    $('#h1t').textContent = !tt
      ? t('ins.hero1')
      : !n
        ? t('ins.hero2')
        : n < 2
          ? t('ins.hero3')
          : spd <= 2 && !Q.abn
            ? t('ins.hero4')
            : Q.abn
              ? t('ins.hero5')
              : t('ins.hero6');
    let h = !tt
      ? t('ins.hArchive')
      : !n
        ? t('ins.hOneMore')
        : n > 1 && AV != null && spd == 0
          ? t('ins.hDay', { n, d: AV })
          : n > 1 && Q.shortest != null
            ? t('ins.hRange', { n, a: Q.shortest, b: Q.longest })
            : AV != null
              ? t('ins.hAvg', { n, c: pn, av: AV, d: plw(AV, 'ui.dayW') })
              : t('ins.hOnly', { n, c: pn });
    if (n) h += t(core.i18n.plural(Q.abn, 'ins.abnSuf'), { n: Q.abn });
    $('#h1s').textContent = h;
    $('#h1k').textContent = '';

    // Constellation section eyebrow
    const sixEbEl = PG.querySelector('#six-eb');
    if (sixEbEl) sixEbEl.textContent = tOpt('ins.constEb');

    // Observatory switcher localized labels
    if (obsSw) obsSw.setAttribute('aria-label', tOpt('ins.obsSwAria'));
    if (obsTabCyc) obsTabCyc.textContent = tOpt('ins.obsCyc');
    if (obsTabRhr) obsTabRhr.textContent = tOpt('ins.obsRhr');
    if (rhrPulseBtn) rhrPulseBtn.setAttribute('aria-label', tOpt('ins.rhrPulseAria'));

    // Integrated Meridian Crown Horizon (#ns inside #x-forecast)
    nx.classList.toggle('x-idle', !live);
    nx.classList.add('in');
    if (live && ln && ns != null) {
      const un = fin(c.until) ? c.until : ns - m.TODAY;
      $('#nxt').textContent = t('ins.nxtExp', { d: f(ns) });
      $('#nxl').textContent = un > 0 ? t('ins.inN', { d: plw(un, 'ui.day') }) : un == 0 ? t('ins.today0') : '';
      $('#mkt').textContent = t('ins.todayDay', { n: cd });
      $('#nl1').textContent = t('ins.day1', { d: f(cs) });
      $('#nl2').textContent = f(ns);
      tk.style.setProperty('--n', Math.min(ln, 120));
      tk.innerHTML = ticks(ln, cd);
      mark((cd - 0.5) / ln);
    } else if (live) {
      $('#nxt').textContent = t('ins.noProjDate');
      $('#nxl').textContent = t('ins.todayDay', { n: cd });
      $('#mkt').textContent = t('ins.todayDay', { n: cd });
      $('#nl1').textContent = t('ins.day1', { d: f(cs) });
      $('#nl2').textContent = '';
      tk.style.setProperty('--n', Math.min(cd, 120));
      tk.innerHTML = ticks(cd, cd);
      mark((cd - 0.5) / cd);
    } else {
      $('#nxt').textContent = t('ins.nothingProj');
      $('#nxl').textContent = '';
      $('#mkt').textContent = t('ins.today0');
      $('#nl1').textContent = '';
      $('#nl2').textContent = '';
      tk.innerHTML = '';
      mark(0);
    }
    $('#srct').textContent = '';

    big._k = 0;
    big.classList.toggle('x-w3', AV != null && String(AV).length > 2);
    big.classList.toggle('x-dash', AV == null);
    if (AV == null) big.textContent = '—';
    else {
      big.textContent = first ? '0' : String(AV);
      count(big, AV, first ? 1600 : 1100);
    }

    if (!plot) {
      state.CH = [];
      state.DOM = 1;
      state.TD = 0;
      state.RECD = [];
      state.selI = 0;
      state.lit = [];
      state.selActive = false;
      state.trx = state.tipX = state.ttx = state.chart.X(0);
      const em = !tt
        ? [t('ins.emT'), t('ins.emS1')]
        : !n
          ? [t('ins.emT'), t('ins.emS2')]
          : n == 1 && iv.length
            ? [t('ins.em3T'), t('ins.em3S', { n: iv[0], d: plw(iv[0], 'ui.dayW') })]
            : [t('ins.emT'), t('ins.emS4')];
      xe.innerHTML = emSvg + `<b>${esc(em[0])}</b>`;
      xe.hidden = false;
      tip.classList.add('x-off');
      cv.removeAttribute('tabindex');
      cycHead = {
        eb: t('ins.cetFew', { n: Math.min(n, 2) }),
        h: n == 1 ? t('ins.chtOne') : t('ins.chtNone'),
        lede: t('ins.emS4'),
        cap: em[1]
      };
      state.roll($('#t1'), '');
      state.roll($('#t2'), '');
      $('#chart').setAttribute('aria-label', n == 1 ? t('ins.ariaOne') : t('ins.ariaNone'));
      applyObsHeaders();
      return;
    }

    state.CH = [];
    for (let k = k0c; k < ni; k++) {
      const v = vi[k];
      state.CH.push({ d: v.end - base, n: k + 1, len: v.len });
    }
    state.TD = fin(m.TODAY) ? m.TODAY - base : 0;
    state.DOM = Math.max(1, state.CH[state.CH.length - 1].d, state.TD);
    state.RECD = [0, ...state.CH.map(p => p.d)].filter((v, i, a) => a.indexOf(v) == i);
    const ls = state.CH.map(p => p.len),
      lo = Math.min(...ls),
      hi = Math.max(...ls),
      cl = state.CH.length;
    state.Y0 = Math.min(state.T0 - 4, lo - 3);
    state.Y1 = Math.max(state.T1 + 4, hi + 4);
    state.selI = cl - 1;
    state.selActive = false;
    state.lit = state.CH.map((_, i) => (i == state.selI ? 1 : 0));
    state.trx = state.tipX = state.ttx = state.chart.X(state.CH[state.selI].d);
    xe.hidden = true;
    tip.classList.add('x-off');
    cv.tabIndex = state.obsMode === 'cycle' ? 0 : -1;
    cycHead = {
      eb: t('ins.cetLast', { n: cl }),
      h: hi - lo <= 1 ? t('ins.chtSame', { n: cl }) : t('ins.chtRange', { n: cl, a: lo, b: hi }),
      lede: '',
      cap: ''
    };
    $('#chart').setAttribute(
      'aria-label',
      t('ins.ariaN', { n: cl, r: lo === hi ? plw(lo, 'ui.day') : t('hist.daysRange', { a: lo, b: hi }) })
    );
    applyObsHeaders();
  }

  function fillNodes(fcMeta) {
    six = mkConstellation(read(), fcMeta);
    syncConstellationNodes();
    nodes.forEach((d, i) => {
      const o = six[i],
        L = i % 2 === 0,
        lit = d.classList.contains('lit');
      d.querySelector('.k').textContent = o.k;
      d.querySelector('.gl').innerHTML = o.g(L ? 'L' : 'R');
      d.querySelector('.nt').textContent = o.n;
      d.querySelector('.st').innerHTML = o.ok ? star : ring;
      d.classList.toggle('x-nil', !o.ok);
      d.setAttribute('aria-label', `${o.k}: ${o.txt != null ? o.txt : fin(o.v) ? o.v : '—'} ${o.unit || ''}`.trim());
      renderNodeValue(d, o, lit);
    });
    buildSpine(true);
  }

  function fillForecast(fromLang, fcMeta) {
    if (!fcSec) return;
    const fc = fcMeta || computeBacktestMeta(),
      { snap, st, errors, scored, median, status, spread, nextDate, nextWindow, conf } = fc,
      set = (sel, val) => {
        fcSec.querySelectorAll(sel).forEach(e => {
          e.textContent = val;
        });
      };

    fcSec.dataset.fcStatus = status;
    const fcLede = fcSec.querySelector('.lede');
    if (fcLede) {
      fcLede.textContent = '';
      fcLede.hidden = true;
    }
    set('[data-fc=mode]', t('ins.fcMode'));
    set('[data-fc=next-date]', nextDate);
    set('[data-fc=next-window]', nextWindow);
    set('[data-fc=confidence]', conf);
    const compN = st.complete || 0;
    const confReason = !conf
      ? ''
      : compN === 0
        ? t('ins.confReasonZero')
        : compN === 1
          ? t('ins.confReasonOne')
          : t('ins.confReason', { n: compN, s: spread });
    set('[data-fc=confidence-reason]', confReason);
    set('[data-fc=scored]', String(scored));
    set('[data-fc=median-error]', median == null ? '—' : median);

    const byRow = { 1: [], 3: [], 5: [], 7: [] };
    errors.forEach(e => {
      const cl = Math.max(-7, Math.min(7, e)),
        ae = Math.abs(cl),
        rd = ae <= 1 ? 1 : ae <= 3 ? 3 : ae <= 5 ? 5 : 7;
      byRow[rd].push(cl);
    });
    fcSec.querySelectorAll('[data-fc=horizon]').forEach(row => {
      const d = +row.dataset.days,
        hit = errors.length ? errors.filter(e => Math.abs(e) <= d).length : 0;
      row.querySelector('[data-fc=hit]').textContent = String(hit);
      row.querySelector('[data-fc=scored]').textContent = String(scored);
      row.querySelector('[data-fc=status]').textContent =
        scored < 5 ? t('ins.collecting') : scored ? Math.round((hit / scored) * 100) + '%' : '0%';
      const dotsBox = row.querySelector('[data-fc=dots]');
      if (dotsBox) {
        dotsBox.textContent = '';
        const list = byRow[d] || [],
          cnt = new Map(),
          idx = new Map();
        list.forEach(v => cnt.set(v, (cnt.get(v) || 0) + 1));
        list.forEach(v => {
          const total = cnt.get(v),
            k = idx.get(v) || 0;
          idx.set(v, k + 1);
          const dot = document.createElement('i');
          dot.className = 'x-fc-dot';
          dot.style.left = (4 + ((v + 7) / 14) * 92).toFixed(2) + '%';
          let dx = 0,
            dy = 0;
          if (total === 2) dy = k === 0 ? -5 : 5;
          else if (total > 2) {
            dx = (k - (total - 1) / 2) * 5;
            dy = k % 2 ? -5 : 5;
          }
          if (dx || dy) {
            dot.style.setProperty('--dx', dx.toFixed(1) + 'px');
            dot.style.setProperty('--dy', dy.toFixed(1) + 'px');
          }
          dotsBox.append(dot);
        });
      }
    });
    const empty = fcSec.querySelector('[data-fc=empty]');
    if (empty) empty.hidden = scored > 0;
    const box = fcSec.querySelector('[data-fc=errors]');
    if (box) box.textContent = '';

    if (!fromLang) {
      liveTrace = snap ? snap.trace || null : null;
      liveDiag = snap && isDiagObj(snap.traceDiagnostics) ? snap.traceDiagnostics : null;
    } else if (!liveDiag && snap && isDiagObj(snap.traceDiagnostics)) {
      liveDiag = snap.traceDiagnostics;
    }
    renderTrace(liveTrace, liveDiag);

    if (v2NotesEl) {
      const notes = [];
      const hasFlagged = (core.m.CYC || []).some(q => (q.disruptorFlags | 0) > 0);
      if (hasFlagged) notes.push(t('disrupt.insNote'));
      if (snap && snap.weightShiftWidened) notes.push(t('weight.shiftNote'));
      if (snap && snap.mucusNarrowed) notes.push(t('mucus.insNote'));
      const hasPrior = core.profile && (core.profile.typicalCycleDays != null || core.profile.selfRegularity != null);
      if (hasPrior && (st.complete || 0) < 2) notes.push(t('s1.priorNote'));
      if (notes.length) {
        v2NotesEl.innerHTML = notes.map(n => `<p class="ins-v2-note">${esc(n)}</p>`).join('');
        if (v2NotesBtn) v2NotesBtn.hidden = false;
        const keepOpen = !!(fromLang && v2NotesBtn && v2NotesBtn.getAttribute('aria-expanded') === 'true');
        if (!keepOpen) closeV2Notes(true);
      } else {
        closeV2Notes(true);
        if (v2NotesBtn) v2NotesBtn.hidden = true;
        v2NotesEl.textContent = '';
      }
    }
  }

  function bindRhr(rhrMeta) {
    const meta = rhrMeta || computeRhrMeta();
    if (!meta.has) {
      hasRhr = false;
      closeRhrPop(true);
      if (rhrSec) rhrSec.hidden = true;
      if (obsSw) obsSw.hidden = true;
      state.chart.resetRhr(true);
      setObsMode('cycle', { force: true });
      $('#rhr-ht').textContent = '';
      $('#rhr-strip').textContent = '';
      $('#rhr-t1').textContent = '';
      $('#rhr-t2').textContent = '';
      $('#rhr-cap').textContent = '';
      return;
    }

    hasRhr = true;
    const R = state.RHR;
    R.pts = meta.pts;
    R.winStart = meta.winStart;
    R.winEnd = meta.winEnd;
    R.baseline = meta.baseline;
    R.y0 = meta.y0;
    R.y1 = meta.y1;
    R.periodDays = meta.periodDays;
    R.ovDay = meta.ovDay;
    R.selI = meta.pts.length - 1;

    const spanTxt =
      meta.minStr === meta.maxStr
        ? `${meta.minStr}<small>bpm</small>`
        : `${meta.minStr}–${meta.maxStr}<small>bpm</small>`;
    const rhrTitle =
      meta.pts.length === 1
        ? t('ins.rhrHtOne', { b: meta.baseStr })
        : Math.abs(meta.delta) < 0.8
          ? t('ins.rhrHtSteady', { b: meta.baseStr })
          : meta.delta > 0
            ? t('ins.rhrHtUp', { b: meta.baseStr })
            : t('ins.rhrHtDown', { b: meta.baseStr });

    rhrHead = {
      eb: t('ins.srcN', { a: fd(meta.winStart), b: fd(meta.winEnd) }),
      h: rhrTitle,
      lede: ''
    };

    $('#rhr-ht').textContent = `${meta.baseStr} bpm`;
    const stripEl = $('#rhr-strip');
    if (meta.pts.length === 1) {
      stripEl.classList.add('is-one');
      stripEl.innerHTML =
        `<div class="rhr-c"><span class="rhr-k">${esc(t('ins.rhrLatest'))}</span><b class="rhr-v">${esc(
          meta.latestStr
        )}<small>bpm</small></b><span class="rhr-d">${esc(
          t('ins.rhrLastDate', { d: fd(meta.latest.n) })
        )}</span></div>`;
    } else {
      stripEl.classList.remove('is-one');
      stripEl.innerHTML =
        `<div class="rhr-c"><span class="rhr-k">${esc(t('ins.rhrLatest'))}</span><b class="rhr-v">${esc(
          meta.latestStr
        )}<small>bpm</small></b><span class="rhr-d">${esc(meta.deltaTxt)}</span></div>` +
        `<div class="rhr-c"><span class="rhr-k">${esc(t('ins.rhrBase'))}</span><b class="rhr-v">${esc(
          meta.baseStr
        )}<small>bpm</small></b><span class="rhr-d">${esc(t('ins.rhrMedN', { n: meta.baseCount }))}</span></div>` +
        `<div class="rhr-c"><span class="rhr-k">${esc(t('ins.rhrSpan'))}</span><b class="rhr-v">${spanTxt}</b><span class="rhr-d">${esc(
          t('ins.rhrLastDate', { d: fd(meta.latest.n) })
        )}</span></div>`;
    }

    if (rhrSec) rhrSec.hidden = false;
    if (obsSw) obsSw.hidden = false;
    if (rhrCv && cw$.clientWidth) {
      R.cw = cw$.clientWidth;
      R.H = cw$.clientHeight || state.CHH;
      resizeC(rhrCv, R.cw * state.dpr, R.H * state.dpr);
    }
    state.chart.syncRhr();
    setObsMode(state.obsMode, { force: true });
    rectDirty = true;
    rectUntil = state.now + 0.6;
  }

  function syncAll(first, fromLang) {
    const fcMeta = computeBacktestMeta();
    const rhrMeta = computeRhrMeta();
    bindData(first);
    fillNodes(fcMeta);
    fillForecast(fromLang, fcMeta);
    bindRhr(rhrMeta);
    syncObsIndicator();
  }

  cacheInk();
  size();
  syncAll(true, false);
  requestAnimationFrame(loop);
  document.fonts && document.fonts.ready.then(size);

  core.on('model', e => {
    if (!isAuthed()) return;
    if (e && e.src === 'api' && core.isCur(PGID)) {
      syncAll(false, false);
      rectDirty = true;
      rectUntil = state.now + 0.5;
    }
  });

  core.on('lang', () => {
    if (!isAuthed()) return;
    orbit.setAttribute('aria-label', t('ins.orbitAria'));
    syncAll(false, true);
    rectDirty = true;
    const loc = core.i18n.locale();
    if (core.api.analysis && typeof core.api.analysis.trace === 'function') {
      const reqTok = ++traceReqToken;
      const isValid =
        core._data && typeof core._data.captureAuthGuard === 'function'
          ? core._data.captureAuthGuard()
          : () => !!(core.api && core.api.auth && core.api.auth.state().authed);
      core.api.analysis
        .trace(loc)
        .then(r => {
          if (reqTok !== traceReqToken || !isValid()) return;
          if (r && r.ok && r.data) {
            liveTrace = r.data.trace || null;
            if (isDiagObj(r.data.traceDiagnostics)) liveDiag = r.data.traceDiagnostics;
            renderTrace(liveTrace, liveDiag);
            rectDirty = true;
          }
        })
        .catch(() => {});
    }
  });

  core.on('tilt', e => {
    if (!e || !core.isCur(PGID)) return;
    px = clamp(e.x, 0.04, 0.96);
    py = clamp(e.y, 0.04, 0.96);
    lastMove = state.now;
  });
  core.on('reduce', r => {
    if (r) {
      px = 0.5;
      py = 0.5;
      idleMix = 0;
    }
  });

  function resetView() {
    const authed = isAuthed();
    scrollY = 0;
    lsy = 0;
    sv = 0;
    HP = 0;
    oh = false;
    if (hw > 0 && hh > 0) {
      orx = hw * 0.5;
      ory = hh * 0.5;
    } else {
      orx = -1;
      ory = 0;
    }
    lensFadeUntil = 0;
    clearTimeout(skyFocusTm);
    clearTimeout(linkPulseTm);
    PG.classList.remove('is-sky-focus');
    if (linkedEl) {
      linkedEl.classList.remove('is-linked');
      linkedEl = null;
    }
    scrubTraceDrawer();
    closeRhrPop(true);
    closeV2Notes(true);
    const rawRhr = authed && core.m.SIGNALS && core.m.SIGNALS.ppg_rhr ? core.m.SIGNALS.ppg_rhr : null;
    const keepRhr = !!(
      rawRhr &&
      Object.keys(rawRhr).some(k => {
        const rec = rawRhr[k];
        return rec && rec.accepted !== false && typeof rec.valueNum === 'number' && fin(rec.valueNum);
      })
    );
    state.obsMode = 'cycle';
    delete cw$.dataset.lensDir;
    if (obsBeam) obsBeam.classList.remove('is-sweep-fwd', 'is-sweep-back');
    state.rhrMiniKey = '';
    state.chart.resetRhr(!keepRhr);
    if (!keepRhr) {
      hasRhr = false;
      if (rhrSec) {
        rhrSec.hidden = true;
        rhrSec.classList.remove('is-rhr-on');
      }
      if (obsSw) obsSw.hidden = true;
      ['#rhr-ht', '#rhr-strip', '#rhr-t1', '#rhr-t2', '#rhr-cap'].forEach(sel => {
        const el = PG.querySelector(sel);
        if (el) wipeRoll(el);
      });
    }
    if (authed) {
      setObsMode('cycle', { force: true, instant: true });
    } else {
      cw$.dataset.lens = 'cycle';
      const capEl = PG.querySelector('#cap');
      if (capEl) capEl.classList.remove('is-rhr-hide');
      if (capFold) capFold.classList.remove('is-rhr-hide');
      if (obsTabCyc) obsTabCyc.setAttribute('aria-selected', 'true');
      if (obsTabRhr) obsTabRhr.setAttribute('aria-selected', 'false');
    }
    lensFadeUntil = 0;
    if (typeof PIQPerf !== 'undefined') PIQPerf.clearOcclusion('ins');
    _hpStr = '0';
    PG.style.setProperty('--hp', '0');
    rectDirty = true;
    rectUntil = state.now + 0.6;
  }

  function scrubLock() {
    traceReqToken++;
    six = [];
    RG = [];
    state.CH = [];
    state.RHR.pts = [];
    state.rhrMiniKey = '';
    hasRhr = false;
    cycHead = { eb: '', h: '', lede: '', cap: '' };
    rhrHead = { eb: '', h: '', lede: '' };
    scrubTraceDrawer();
    closeRhrPop(true);
    closeV2Notes(true);
    if (sixBox) {
      while (nodes.length) {
        const dead = nodes.pop();
        dead.remove();
      }
      sixBox.querySelectorAll('.nd').forEach(el => el.remove());
      sixBox.dataset.stars = '0';
    }
    PG.querySelectorAll('#big,#capt,#h1t,#h1s,#h1k,#cet,#cht,#obs-lede,#t1,#t2,#cap,#nxl,#nxt,#mkt,#ntk,#nl1,#nl2,#srct,#rhr-ht,#rhr-strip,#rhr-t1,#rhr-t2,#rhr-cap,#x-trace-body,#ins-v2-notes').forEach(el => {
      wipeRoll(el);
    });
    if (tip) tip.classList.add('x-off');
    if (rhrTip) rhrTip.classList.add('x-off');
    PG.querySelectorAll(
      '#x-forecast [data-fc=mode], #x-forecast [data-fc=next-date], #x-forecast [data-fc=next-window], #x-forecast [data-fc=confidence], #x-forecast [data-fc=confidence-reason], #x-forecast [data-fc=scored], #x-forecast [data-fc=median-error], #x-forecast [data-fc=hit], #x-forecast [data-fc=status], #x-forecast [data-fc=dots]'
    ).forEach(el => {
      el.textContent = '';
    });
    ['#chart', '#rhr-chart'].forEach(sel => {
      const el = PG.querySelector(sel);
      if (el) el.removeAttribute('aria-label');
    });
    [sky, hb, hf, cv, rhrCv, rhrMiniCv].forEach(c => {
      if (c && c.getContext) {
        const g = c.getContext('2d');
        if (g) {
          g.setTransform(1, 0, 0, 1, 0, 0);
          g.clearRect(0, 0, c.width, c.height);
        }
      }
    });
    if (state.chart && typeof state.chart.resetRhr === 'function') state.chart.resetRhr(true);
    resetView();
  }
  if (typeof core.registerLockScrub === 'function') {
    core.registerLockScrub('ins', scrubLock);
  }

  return {
    size,
    prepareEnter,
    afterEnter: () => {
      scrollY = window.scrollY || 0;
      lsy = scrollY;
      rectDirty = true;
      syncRects();
      rectUntil = state.now + 0.35;
    },
    cacheInk,
    setSY: v => {
      const prev = scrollY;
      scrollY = v;
      if (!rectDirty && orbitRect) {
        shiftAllRects(prev - v);
      } else {
        rectDirty = true;
        rectUntil = state.now + 0.5;
      }
    },
    wave,
    resetView,
    refresh: () => {
      orbit.setAttribute('aria-label', t('ins.orbitAria'));
      syncAll(false, false);
      res = 1;
      rectDirty = true;
      rectUntil = state.now + 0.5;
    }
  };
}
