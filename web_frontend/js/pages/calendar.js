/* ===== calendar.js =====
 * Calendar page assembly, month swipe gesture, 5-item de-gendered legend,
 * starfield & gate canvas, and 120Hz rAF loop. Dynamic core.m.TODAY reading.
 */
function boot_cal(core, PG) {
  const PGID = 'cal';
  const $ = s => PG.querySelector(s) || core.dummy(),
    $$ = s => [...PG.querySelectorAll(s)],
    root = document.documentElement;
  let scrollY = 0;
  const scrollBy = (...a) => core.isCur(PGID) && window.scrollBy(...a);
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

  const mqReduce = matchMedia('(prefers-reduced-motion:reduce)');
  let reduce = mqReduce.matches;
  const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)),
    lerp = (a, b, t) => a + (b - a) * t,
    rnd = (i, k = 1) => {
      const x = Math.sin(i * 127.1 + k * 311.7) * 43758.5453;
      return x - Math.floor(x);
    },
    gauss = (d, s) => Math.exp((-d * d) / (2 * s * s)),
    sp = (c, x, y, r, f) => {
      c.beginPath();
      c.moveTo(x, y - r);
      c.quadraticCurveTo(x, y, x + r, y);
      c.quadraticCurveTo(x, y, x, y + r);
      c.quadraticCurveTo(x, y, x - r, y);
      c.quadraticCurveTo(x, y, x, y - r);
      f ? c.fill() : c.stroke();
    };
  const isMob =
    /Android|iPhone|iPad|iPod|Mobile/i.test(navigator.userAgent) ||
    !document.body.classList.contains('piq-shell');
  let dm;
  const state = {
    ink: '255,255,255',
    dpr: 1,
    skyDpr: 1,
    SW: 0,
    SH: 0,
    now: 0,
    px: 0.5,
    py: isMob ? 0.5 : 0.4,
    spx: 0.5,
    spy: isMob ? 0.5 : 0.4,
    lastMove: -9,
    waves: [],
    motes: [],
    W: 394,
    cw: 56,
    off: 0,
    offV: 0,
    tgt: 0,
    drift: 0,
    warpV: 0,
    dragging: false,
    suppress: false,
    L3: [],
    view: { y: 0, m: 0 },
    sel: null,
    pOpen: false,
    edgeFade: 0,
    edgeSet: -1,
    gateR: 'notperiod',
    cutDay: null,
    cal: null,
    TDY: 0,
    TDM: 0,
    T0: null
  };
  const buzz = p => {
      try {
        navigator.userActivation &&
          navigator.userActivation.hasBeenActive &&
          navigator.vibrate &&
          navigator.vibrate(p);
      } catch (_) {}
    },
    cacheInk = () => {
      state.ink = getComputedStyle(root).getPropertyValue('--ink').trim() || '255,255,255';
      PIQStarAtlas.sync(state.ink);
    },
    ik = a => PIQStarAtlas.ik(state.ink, a),
    wave = (x, y, d = 0) => reduce || state.waves.push({ x, y, t: state.now + d });

  function roll(el, html, dir = 1) {
    if (el._h === html) return;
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
      const young = t0 - (o._t || 0) < 260;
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
        du = isMob ? (young ? 280 : 640) : young ? 180 : 680;
      o.animate(
        isMob
          ? [
              { transform: 'translate3d(0,0,0) scale(1)', opacity: 1 },
              { transform: `translate3d(0,${-dir * 28}%,0) scale(.96)`, opacity: 0 }
            ]
          : [
              { transform: 'none', opacity: 1, filter: 'blur(0)' },
              { transform: `translateY(${-dir * 34}%) scale(.94)`, opacity: 0, filter: 'blur(9px)' }
            ],
        { duration: du, easing: isMob ? 'cubic-bezier(.22,.61,.36,1)' : 'cubic-bezier(.5,0,.2,1)', fill: 'forwards' }
      ).onfinish = kill;
      setTimeout(kill, du + 120);
    });
    el.append(n);
    if (had && !reduce) {
      n.animate(
        isMob
          ? [
              { transform: `translate3d(0,${dir * 28}%,0) scale(.96)`, opacity: 0 },
              { transform: 'translate3d(0,0,0) scale(1)', opacity: 1 }
            ]
          : [
              { transform: `translateY(${dir * 34}%) scale(1.06)`, opacity: 0, filter: 'blur(12px)' },
              { transform: 'none', opacity: 1, filter: 'blur(0)' }
            ],
        { duration: isMob ? 780 : 960, easing: isMob ? 'cubic-bezier(.22,.61,.36,1)' : 'cubic-bezier(.2,.9,.1,1)' }
      );
    }
  }

  const { toN, dOf } = core.m;
  const eio = t => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);

  const sky = $('#sky'),
    sc = sky.getContext('2d'),
    S = Array.from({ length: 230 }, (_, i) => ({
      x: rnd(i, 1),
      y: rnd(i, 2),
      z: 0.15 + rnd(i, 3) * 0.85,
      p: rnd(i, 4) * 6.28,
      k: rnd(i, 5) > 0.93,
      bt: null
    }));
  const SPX = new Float32Array(S.length),
    SPY = new Float32Array(S.length);
  function drawSky(t) {
    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null,
      trans = !!(perf && ((perf.isTransitioning && perf.isTransitioning()) || (perf.isExpanding && perf.isExpanding()))),
      occ = !trans && perf ? perf.getOcclusion('cal') : null,
      sdpr = state.skyDpr || state.dpr;
    sc.setTransform(sdpr, 0, 0, sdpr, 0, 0);
    sc.clearRect(0, 0, state.SW, state.SH);
    sc.lineCap = 'round';
    const lt = root.dataset.theme === 'astral_day' || root.dataset.theme === 'light',
      lb = lt ? 1.3 : 1,
      sl = clamp(Math.abs(state.warpV) * 0.03, 0, 110),
      sg = Math.sign(state.warpV),
      nWaves = trans ? 0 : state.waves.length;
    PIQStarAtlas.sync(state.ink);
    const starPar = isMob ? 38 : 24;
    for (let i = 0; i < S.length; i++) {
      const s = S[i],
        x = ((((s.x * state.SW + state.drift * s.z * 0.35 - (state.spx - 0.5) * starPar * s.z) % state.SW) + state.SW) % state.SW),
        y =
          (((s.y * state.SH - scrollY * (0.05 + 0.22 * s.z)) % state.SH) + state.SH) % state.SH -
          (state.spy - 0.5) * starPar * s.z;
      SPX[i] = x;
      SPY[i] = y;
      const tw = 0.55 + 0.45 * Math.sin(t * (0.6 + s.z) + s.p);
      let a = (0.2 + 0.7 * s.z) * tw * lb,
        b = 0;
      if (trans || (perf && perf.isOccluded(occ, x, y, 6))) {
        const sz = (s.k ? 1.4 + 1.5 * s.z : 0.55 + s.z * 0.85) * (lt ? 1.2 : 1);
        sc.fillStyle = ik(a);
        sc.fillRect(x - sz, y - sz, sz * 2, sz * 2);
        continue;
      }
      for (let wi = 0; wi < nWaves; wi++) {
        const w = state.waves[wi],
          age = t - w.t;
        if (age < 0 || age >= 1.5) continue;
        const rad = age * 430,
          dx = x - w.x,
          dy = y - w.y;
        if (Math.abs(dx) > rad + 50 || Math.abs(dy) > rad + 50) continue;
        const f =
          Math.max(0, 1 - Math.abs(Math.hypot(dx, dy) - rad) / 50) *
          Math.max(0, 1 - age / 1.5);
        a += f * 0.9;
        b += f * 2;
      }
      if (s.bt != null) {
        const g = Math.max(0, 1 - (t - s.bt) / 1.3);
        a += g;
        b += g * 3;
      }
      const l = sl * s.z;
      if (l > 2) {
        sc.strokeStyle = ik(a);
        sc.lineWidth = 0.6 + s.z;
        sc.beginPath();
        sc.moveTo(x, y);
        sc.lineTo(x - sg * l, y);
        sc.stroke();
      } else if (s.k) {
        PIQStarAtlas.drawFlareFast(sc, x, y, (2.4 + 3.6 * s.z) * (lt ? 1.3 : 1) + b, a);
      } else {
        PIQStarAtlas.drawDotFast(sc, x, y, (0.4 + s.z * 1.1) * (lt ? 1.35 : 1) + b * 0.5, a);
      }
    }
    sc.globalAlpha = 1;
    if (!trans) {
      let ww = 0;
      for (let i = 0; i < state.waves.length; i++) {
        const w = state.waves[i],
          age = t - w.t;
        if (age >= 1.5) continue;
        state.waves[ww++] = w;
        if (age < 0) continue;
        sc.strokeStyle = ik(0.22 * (1 - age / 1.5));
        sc.lineWidth = 1;
        sc.beginPath();
        sc.arc(w.x, w.y, age * 430, 0, 7);
        sc.stroke();
      }
      state.waves.length = ww;
      let mw = 0;
      for (let i = 0; i < state.motes.length; i++) {
        const q = state.motes[i];
        if (t < q.t0) {
          state.motes[mw++] = q;
          continue;
        }
        const u = clamp((t - q.t0) / q.dur),
          tgX = S[q.ti] ? SPX[q.ti] : q.x,
          tgY = S[q.ti] ? SPY[q.ti] : q.y;
        for (let j = 5; j >= 0; j--) {
          const e2 = eio(clamp(u - j * 0.035)),
            px_ = lerp(q.x, tgX, e2) + Math.sin(e2 * Math.PI) * q.cx,
            py_ = lerp(q.y, tgY, e2) - Math.sin(e2 * Math.PI) * 34;
          sc.fillStyle = ik((1 - j / 6) * 0.8 * (1 - u * 0.4));
          sc.beginPath();
          sc.arc(px_, py_, 1.8 * (1 - j / 8), 0, 7);
          sc.fill();
        }
        if (u >= 1) {
          if (S[q.ti]) S[q.ti].bt = t;
        } else {
          state.motes[mw++] = q;
        }
      }
      state.motes.length = mw;
      const u = (t % 9) / 1.2;
      if (u < 1) {
        const mi = Math.floor(t / 9),
          ma = (152 + (rnd(mi, 31) - 0.5) * 14) * (Math.PI / 180),
          vx = Math.cos(ma),
          vy = Math.sin(ma),
          span = Math.min(state.SW * 0.84, Math.hypot(state.SW, state.SH) * 0.48),
          tail = Math.max(68, Math.min(132, span * 0.34)),
          x0 = state.SW * (0.84 + rnd(mi, 32) * 0.14),
          y0 = state.SH * (0.05 + rnd(mi, 33) * 0.11),
          eu = 1 - Math.pow(1 - u, 1.5),
          x = x0 + vx * span * eu,
          y = y0 + vy * span * eu,
          tx = x - vx * tail,
          ty = y - vy * tail,
          al = Math.sin(Math.PI * u) * 0.92,
          g = sc.createLinearGradient(x, y, tx, ty);
        g.addColorStop(0, ik(al));
        g.addColorStop(1, ik(0));
        sc.strokeStyle = g;
        sc.lineWidth = 1.2;
        sc.beginPath();
        sc.moveTo(x, y);
        sc.lineTo(tx, ty);
        sc.stroke();
        sc.fillStyle = ik(al);
        sc.beginPath();
        sc.arc(x, y, 1.35, 0, 7);
        sc.fill();
      }
    }
  }

  function syncTodayAnchor() {
    const t0 = dOf(core.m.TODAY);
    state.T0 = t0;
    state.TDY = t0.getUTCFullYear();
    state.TDM = t0.getUTCMonth();
  }

  const cal = $('#cal');
  state.cal = cal;
  syncTodayAnchor();
  state.view = { y: state.TDY, m: state.TDM };
  state.reduce = reduce;
  if (mqReduce.addEventListener) {
    mqReduce.addEventListener('change', e => {
      reduce = e.matches;
      state.reduce = reduce;
    });
  }
  state.ik = ik;
  state.sp = sp;
  state.clamp = clamp;
  state.lerp = lerp;
  state.gauss = gauss;
  state.eio = eio;
  state.rnd = rnd;
  state.buzz = buzz;
  state.wave = wave;
  state.roll = roll;
  state.gsize = gsize;
  state.legend = legend;
  state.unm = unm;
  state.scrollBy = scrollBy;
  state.addEventListener = addEventListener;
  state.syncCalRects = syncCalRects;
  state.startCalScrollGlide = startCalScrollGlide;
  state.cancelCalScrollGlide = cancelCalScrollGlide;
  state.finishCalScrollGlide = finishCalScrollGlide;
  state.S = S;
  state.$ = $;
  state.$$ = $$;

  const grid = CalendarGrid(core, PG, state);
  state.grid = grid;

  let pd = null,
    lx0 = 0,
    lt0 = 0,
    vx = 0;
  state.cal.addEventListener('pointerdown', e => {
    state.detail && state.detail.cancelQlTimer && state.detail.cancelQlTimer();
    pd = { x: e.clientX, y: e.clientY, o: state.off, id: e.pointerId };
    lx0 = e.clientX;
    lt0 = e.timeStamp;
    vx = 0;
  });
  state.cal.addEventListener('pointermove', e => {
    if (!pd) return;
    const dx = e.clientX - pd.x,
      dy = e.clientY - pd.y;
    if (!state.dragging) {
      if (Math.abs(dx) > 10 && Math.abs(dx) > Math.abs(dy) * 1.2) {
        state.dragging = true;
        state.tgt = 0;
        try {
          state.cal.setPointerCapture(pd.id);
        } catch (_) {}
      } else return;
    }
    let o = pd.o + dx;
    if ((o > 0 && !state.grid.canGo(-1)) || (o < 0 && !state.grid.canGo(1))) o *= 0.28;
    state.off = o;
    const dtm = Math.max(1, e.timeStamp - lt0);
    vx = lerp(vx, ((e.clientX - lx0) / dtm) * 1000, 0.5);
    lx0 = e.clientX;
    lt0 = e.timeStamp;
    state.offV = vx;
  });
  const endDrag = () => {
    if (!pd) return;
    if (state.dragging) {
      state.dragging = false;
      state.suppress = true;
      setTimeout(() => (state.suppress = false), 80);
      if ((state.off < -state.W * 0.22 || (vx < -450 && state.off < 0)) && state.grid.canGo(1)) {
        state.tgt = -state.W;
      } else if ((state.off > state.W * 0.22 || (vx > 450 && state.off > 0)) && state.grid.canGo(-1)) {
        state.tgt = state.W;
      } else state.tgt = 0;
    }
    pd = null;
  };
  ['pointerup', 'pointercancel'].forEach(k => state.cal.addEventListener(k, endDrag));

  const detail = CalendarDetail(core, PG, state);
  state.detail = detail;
  let gw = 0;

  // ================= Persistent Celestial「轨道校准」(S1 Cycle Baseline) + Android-only #6 PPG =================
  const orbBtn = PG.querySelector('#orb-cal-btn'),
    orbLbl = PG.querySelector('#orb-cal-lbl'),
    orbPanel = PG.querySelector('#orb-cal-panel'),
    orbReset = PG.querySelector('#orb-cal-reset'),
    orbDaysVal = PG.querySelector('#orb-days-val'),
    orbDaysUnit = PG.querySelector('#orb-days-unit'),
    orbDec = PG.querySelector('#orb-days-dec'),
    orbInc = PG.querySelector('#orb-days-inc'),
    orbTrack = PG.querySelector('#orb-arc-track'),
    orbArcLit = PG.querySelector('#orb-arc-lit'),
    orbArcTicks = PG.querySelector('#orb-arc-ticks'),
    orbArcHalo = PG.querySelector('#orb-arc-halo'),
    orbArcNode = PG.querySelector('#orb-arc-node'),
    orbStops = [...PG.querySelectorAll('#orb-cal-panel [data-s1-days]')],
    orbWaves = [...PG.querySelectorAll('#orb-cal-panel [data-s1-reg]')],
    ppgRow = PG.querySelector('#ppg-optin-row'),
    ppgBtn = PG.querySelector('#s-ppg'),
    ppgInfoBtn = PG.querySelector('#ppg-optin-info-btn'),
    ppgInfoPop = PG.querySelector('#ppg-optin-info-pop');
  const ORB_MIN = 18,
    ORB_MAX = 60,
    ORB_LOG_K = 7,
    ORB_LOG_DEN = Math.log(1 + (ORB_MAX - ORB_MIN) / ORB_LOG_K);
  let orbArcLen = 224,
    orbDays = null,
    orbReg = null,
    orbSaveTm = 0,
    orbOpen = false,
    orbDragging = false,
    needRemount = false;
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

  const orbDaysToFrac = d =>
    Math.log(1 + clamp(d - ORB_MIN, 0, ORB_MAX - ORB_MIN) / ORB_LOG_K) / ORB_LOG_DEN;
  const orbFracToDays = u =>
    ORB_MIN + ORB_LOG_K * (Math.exp(clamp(u, 0, 1) * ORB_LOG_DEN) - 1);

  const orbArcPt = frac => {
    const u = clamp(frac, 0, 1),
      v = 1 - u;
    return [
      v * v * 16 + 2 * v * u * 120 + u * u * 224,
      v * v * 44 + 2 * v * u * 6 + u * u * 44
    ];
  };

  if (orbArcLit && typeof orbArcLit.getTotalLength === 'function') {
    const measured = orbArcLit.getTotalLength();
    if (Number.isFinite(measured) && measured > 20) orbArcLen = measured;
  }

  if (orbArcTicks && !orbArcTicks.childNodes.length) {
    const ns = 'http://www.w3.org/2000/svg';
    const vernierTargets = { 26: 30, 28: 90, 30: 150, 32: 210 };
    const tickDays = [
      18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 36, 38, 40, 45, 50, 55, 60
    ];
    const majorSet = new Set([18, 21, 24, 26, 28, 30, 32, 40, 50, 60]);
    const labelSet = new Set([18, 28, 40, 60]);
    for (let i = 0; i < tickDays.length; i++) {
      const d = tickDays[i],
        f = orbDaysToFrac(d),
        [x, y] = orbArcPt(f),
        maj = majorSet.has(d),
        ln = document.createElementNS(ns, 'line');
      ln.setAttribute('x1', x.toFixed(1));
      ln.setAttribute('y1', (y + 3).toFixed(1));
      ln.setAttribute('x2', x.toFixed(1));
      ln.setAttribute('y2', (y + (maj ? 9.5 : 5.8)).toFixed(1));
      ln.setAttribute('class', maj ? 'maj' : 'min');
      orbArcTicks.append(ln);
      if (labelSet.has(d)) {
        const tx = document.createElementNS(ns, 'text');
        tx.setAttribute('x', x.toFixed(1));
        tx.setAttribute('y', (y - 11.5).toFixed(1));
        tx.setAttribute('class', 'lbl');
        tx.textContent = String(d);
        orbArcTicks.append(tx);
      }
      if (vernierTargets[d] != null) {
        const vl = document.createElementNS(ns, 'line');
        vl.setAttribute('x1', x.toFixed(1));
        vl.setAttribute('y1', (y + 10.5).toFixed(1));
        vl.setAttribute('x2', String(vernierTargets[d]));
        vl.setAttribute('y2', '66');
        vl.setAttribute('class', 'ver');
        orbArcTicks.append(vl);
      }
    }
  }

  function orbSiblings() {
    const isDesktopWide =
      document.body.classList.contains('piq-shell') && window.innerWidth >= 880;
    const dpwEl = PG.querySelector('#dpw');
    const lgdEl = PG.querySelector('#lgd');
    const base = [PG.querySelector('#mt'), PG.querySelector('#wk'), PG.querySelector('#cal')];
    if (isDesktopWide) {
      if (dpwEl && dpwEl.classList.contains('open') && lgdEl) base.push(lgdEl);
      base.push(PG.querySelector('#unm'));
      return base.filter(Boolean);
    }
    return base.concat([lgdEl, PG.querySelector('#unm'), dpwEl]).filter(Boolean);
  }

  function orbRegText(r) {
    if (r === 'regular') return core.i18n.t('s1.regRegular');
    if (r === 'moderate') return core.i18n.t('s1.regModerate');
    if (r === 'irregular') return core.i18n.t('s1.regIrregular');
    return '';
  }

  function paintOrbital() {
    const prof = core.profile || {};
    const days = orbDays != null ? orbDays : prof.typicalCycleDays != null ? Math.round(prof.typicalCycleDays) : null;
    const reg = orbReg != null ? orbReg : prof.selfRegularity || null;
    const hasAny = days != null || reg != null;
    if (orbLbl) {
      if (days != null) {
        orbLbl.textContent = core.i18n.has('orb.calCompact')
          ? core.i18n.t('orb.calCompact', { d: days })
          : core.i18n.t('orb.calReadoutDays', { d: days });
      } else if (reg) {
        orbLbl.textContent = core.i18n.has('orb.calCompactReg')
          ? core.i18n.t('orb.calCompactReg', { reg: orbRegText(reg) })
          : core.i18n.t('orb.calReadoutReg', { reg: orbRegText(reg) });
      } else {
        orbLbl.textContent = core.i18n.t('orb.calTitle');
      }
    }
    if (orbBtn) orbBtn.classList.toggle('is-set', hasAny);
    if (orbReset) orbReset.hidden = !hasAny;
    if (orbDaysVal) orbDaysVal.textContent = days != null ? String(days) : '—';
    if (orbDaysUnit) {
      orbDaysUnit.hidden = days == null;
      if (days != null) orbDaysUnit.textContent = core.i18n.t(core.i18n.plural(days, 'ui.dayW'));
    }
    const shown = days != null ? clamp(days, ORB_MIN, ORB_MAX) : 28;
    const frac = orbDaysToFrac(shown);
    const [nx, ny] = orbArcPt(frac);
    if (orbArcHalo) {
      orbArcHalo.setAttribute('cx', nx.toFixed(1));
      orbArcHalo.setAttribute('cy', ny.toFixed(1));
      orbArcHalo.classList.toggle('is-unset', days == null);
    }
    if (orbArcNode) {
      orbArcNode.setAttribute('cx', nx.toFixed(1));
      orbArcNode.setAttribute('cy', ny.toFixed(1));
      orbArcNode.classList.toggle('is-unset', days == null);
    }
    if (orbArcLit) {
      orbArcLit.style.strokeDasharray = orbArcLen.toFixed(1);
      orbArcLit.style.strokeDashoffset = (days == null ? orbArcLen : orbArcLen * (1 - frac)).toFixed(1);
    }
    if (orbTrack) {
      orbTrack.setAttribute('aria-valuenow', String(shown));
      orbTrack.setAttribute('aria-valuetext', days != null ? core.i18n.t(core.i18n.plural(days, 'ui.day'), { n: days }) : core.i18n.t('orb.calTitle'));
    }
    if (orbDec) orbDec.disabled = days != null && days <= ORB_MIN;
    if (orbInc) orbInc.disabled = days != null && days >= ORB_MAX;
    orbStops.forEach(b => b.setAttribute('aria-pressed', days != null && Number(b.dataset.s1Days) === days ? 'true' : 'false'));
    orbWaves.forEach(b => b.setAttribute('aria-pressed', reg && b.dataset.s1Reg === reg ? 'true' : 'false'));
    paintCalPpg();
  }

  function closePpgInfo(instant) {
    if (!ppgInfoPop) return;
    if (instant || ppgInfoPop.hidden) {
      if (ppgInfoBtn) ppgInfoBtn.setAttribute('aria-expanded', 'false');
      if (typeof ppgInfoPop.getAnimations === 'function') {
        try {
          ppgInfoPop.getAnimations().forEach(a => {
            a.onfinish = null;
            a.cancel();
          });
        } catch (_) {}
      }
      ppgInfoPop.hidden = true;
      ppgInfoPop.style.clipPath = '';
      ppgInfoPop.style.opacity = '';
      ppgInfoPop.style.transform = '';
      return;
    }
    const isShell = document.body.classList.contains('piq-shell');
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(ppgInfoPop, false, {
        trigger: ppgInfoBtn,
        tier: 'popover',
        durClose: 580,
        siblings: orbSiblings(),
        clipParent: !isShell && orbPanel ? orbPanel : null,
        onClose: () => {
          rectDirty = true;
        }
      });
    } else {
      if (ppgInfoBtn) ppgInfoBtn.setAttribute('aria-expanded', 'false');
      ppgInfoPop.hidden = true;
    }
  }

  function paintCalPpg() {
    const canPpg = !!(core.platform && typeof core.platform.has === 'function' && core.platform.has('supportsPpg'));
    if (ppgRow) ppgRow.hidden = !canPpg;
    if (!canPpg) closePpgInfo(true);
    if (ppgBtn && canPpg && core.api && typeof core.api.devicePrefs === 'function') {
      const dp = core.api.devicePrefs();
      ppgBtn.setAttribute('aria-checked', dp && dp.ppgEnabled ? 'true' : 'false');
    }
  }

  function syncOrbitalFromProfile(force) {
    if (!force && orbOpen && (orbSaveTm !== 0 || orbDragging)) return;
    const prof = core.profile || {};
    orbDays = prof.typicalCycleDays != null ? Math.round(prof.typicalCycleDays) : null;
    orbReg = prof.selfRegularity || null;
    paintOrbital();
  }

  function commitOrbital(immediate) {
    clearTimeout(orbSaveTm);
    orbSaveTm = 0;
    const daysSnap = orbDays;
    const regSnap = orbReg;
    const isValid =
      core._data && typeof core._data.captureAuthGuard === 'function'
        ? core._data.captureAuthGuard()
        : () => !!(core.api && core.api.auth && core.api.auth.state().authed);
    const run = async () => {
      orbSaveTm = 0;
      if (!isValid()) return;
      if (!core.api || !core.api.auth || typeof core.api.auth.updateProfile !== 'function') return;
      await core.api.auth.updateProfile({
        typicalCycleDays: daysSnap,
        selfRegularity: regSnap
      });
    };
    if (immediate) run();
    else orbSaveTm = setTimeout(run, 220);
  }

  function closeOrbital(instant, opts) {
    if (!orbPanel || !orbBtn) return;
    orbOpen = false;
    const cancel = !!(opts && opts.cancel);
    if (orbSaveTm) {
      clearTimeout(orbSaveTm);
      orbSaveTm = 0;
      if (!cancel) commitOrbital(true);
    }
    closePpgInfo(true);
    if (instant) {
      orbPanel.hidden = true;
      orbBtn.setAttribute('aria-expanded', 'false');
      return;
    }
    const isOpen = !orbPanel.hidden || orbBtn.getAttribute('aria-expanded') === 'true';
    if (!isOpen) {
      orbBtn.setAttribute('aria-expanded', 'false');
      return;
    }
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(orbPanel, false, {
        trigger: orbBtn,
        tier: 'card',
        durClose: 640,
        siblings: orbSiblings(),
        onClose: () => {
          rectDirty = true;
        }
      });
    } else {
      orbPanel.hidden = true;
      orbBtn.setAttribute('aria-expanded', 'false');
    }
    rectDirty = true;
  }

  if (orbBtn && orbPanel) {
    orbBtn.addEventListener('click', e => {
      const next = orbPanel.hidden || orbBtn.getAttribute('aria-expanded') !== 'true';
      orbOpen = next;
      if (next) syncOrbitalFromProfile();
      else closePpgInfo(true);
      if (next && core.glassLightPrime && !document.body.classList.contains('piq-shell')) {
        core.glassLightPrime(orbPanel);
      }
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(orbPanel, next, {
          trigger: orbBtn,
          tier: 'card',
          durOpen: 780,
          durClose: 640,
          siblings: orbSiblings(),
          onOpen: () => {
            rectDirty = true;
          },
          onClose: () => {
            rectDirty = true;
          }
        });
      } else {
        orbPanel.hidden = !next;
        orbBtn.setAttribute('aria-expanded', next ? 'true' : 'false');
      }
      const r = e.currentTarget.getBoundingClientRect();
      wave(r.left + r.width / 2, r.top + r.height / 2);
      buzz(6);
      rectDirty = true;
    });
  }

  if (orbDec) {
    orbDec.addEventListener('click', e => {
      orbDays = clamp((orbDays != null ? orbDays : 28) - 1, ORB_MIN, ORB_MAX);
      paintOrbital();
      const r = e.currentTarget.getBoundingClientRect();
      wave(r.left + r.width / 2, r.top + r.height / 2);
      buzz(4);
      commitOrbital(false);
    });
  }
  if (orbInc) {
    orbInc.addEventListener('click', e => {
      orbDays = clamp((orbDays != null ? orbDays : 28) + 1, ORB_MIN, ORB_MAX);
      paintOrbital();
      const r = e.currentTarget.getBoundingClientRect();
      wave(r.left + r.width / 2, r.top + r.height / 2);
      buzz(4);
      commitOrbital(false);
    });
  }
  if (orbTrack) {
    const scrubArc = e => {
      const r = orbTrack.getBoundingClientRect();
      if (r.width <= 0) return;
      const pad = r.width * (16 / 240);
      const frac = clamp((e.clientX - r.left - pad) / Math.max(1, r.width - pad * 2), 0, 1);
      const next = clamp(Math.round(orbFracToDays(frac)), ORB_MIN, ORB_MAX);
      if (next !== orbDays) {
        orbDays = next;
        paintOrbital();
        buzz(3);
      }
    };
    orbTrack.addEventListener('pointerdown', e => {
      orbDragging = true;
      try {
        orbTrack.setPointerCapture(e.pointerId);
      } catch (_) {}
      scrubArc(e);
    });
    orbTrack.addEventListener('pointermove', e => {
      if (orbDragging) scrubArc(e);
    });
    const endArc = () => {
      if (!orbDragging) return;
      orbDragging = false;
      const r = orbTrack.getBoundingClientRect();
      wave(r.left + r.width / 2, r.top + r.height / 2);
      commitOrbital(true);
    };
    orbTrack.addEventListener('pointerup', endArc);
    orbTrack.addEventListener('pointercancel', endArc);
    orbTrack.addEventListener('keydown', e => {
      const delta = { ArrowLeft: -1, ArrowDown: -1, ArrowRight: 1, ArrowUp: 1 }[e.key];
      let next = null;
      if (delta != null) next = clamp((orbDays != null ? orbDays : 28) + delta, ORB_MIN, ORB_MAX);
      else if (e.key === 'Home') next = ORB_MIN;
      else if (e.key === 'End') next = ORB_MAX;
      else return;
      e.preventDefault();
      e.stopPropagation();
      orbDays = next;
      paintOrbital();
      buzz(3);
      commitOrbital(false);
    });
  }

  orbStops.forEach(btn => {
    btn.addEventListener('click', e => {
      const v = Number(btn.dataset.s1Days);
      orbDays = orbDays === v ? null : v;
      paintOrbital();
      const r = e.currentTarget.getBoundingClientRect();
      wave(r.left + r.width / 2, r.top + r.height / 2);
      buzz(6);
      commitOrbital(true);
    });
  });

  orbWaves.forEach(btn => {
    btn.addEventListener('click', e => {
      const v = btn.dataset.s1Reg;
      orbReg = orbReg === v ? null : v;
      paintOrbital();
      const r = e.currentTarget.getBoundingClientRect();
      wave(r.left + r.width / 2, r.top + r.height / 2);
      buzz(6);
      commitOrbital(true);
    });
  });

  if (orbReset) {
    orbReset.addEventListener('click', e => {
      orbDays = null;
      orbReg = null;
      paintOrbital();
      const r = e.currentTarget.getBoundingClientRect();
      wave(r.left + r.width / 2, r.top + r.height / 2);
      buzz(6);
      commitOrbital(true);
    });
  }

  if (ppgInfoBtn && ppgInfoPop) {
    ppgInfoBtn.addEventListener('click', e => {
      e.stopPropagation();
      const isShell = document.body.classList.contains('piq-shell');
      const next = ppgInfoPop.hidden || ppgInfoBtn.getAttribute('aria-expanded') !== 'true';
      const r = e.currentTarget.getBoundingClientRect();
      wave(r.left + r.width / 2, r.top + r.height / 2);
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(ppgInfoPop, next, {
          trigger: ppgInfoBtn,
          tier: 'popover',
          durOpen: 680,
          durClose: 580,
          siblings: orbSiblings(),
          clipParent: !isShell && orbPanel ? orbPanel : null,
          onOpen: () => {
            rectDirty = true;
          },
          onClose: () => {
            rectDirty = true;
          }
        });
      } else {
        ppgInfoPop.hidden = !next;
        ppgInfoBtn.setAttribute('aria-expanded', next ? 'true' : 'false');
      }
      buzz(4);
      rectDirty = true;
    });
  }

  if (ppgBtn) {
    ppgBtn.addEventListener('click', async e => {
      if (!core.api || !core.api.prefs || typeof core.api.prefs.setDevice !== 'function') return;
      const cur = !!(core.api.devicePrefs && core.api.devicePrefs().ppgEnabled);
      const next = !cur;
      ppgBtn.setAttribute('aria-checked', next ? 'true' : 'false');
      const r = e.currentTarget.getBoundingClientRect();
      wave(r.left + r.width / 2, r.top + r.height / 2);
      buzz(6);
      const res = await core.api.prefs.setDevice({ ppgEnabled: next });
      if (!res || !res.ok) {
        ppgBtn.setAttribute('aria-checked', cur ? 'true' : 'false');
        return;
      }
      paintCalPpg();
      const canPpg = !!(core.platform && core.platform.has('supportsPpg'));
      const showPpg = canPpg && next;
      const wrap = document.getElementById('ppg-entry-wrap');
      if (wrap) wrap.hidden = !showPpg;
      const trig = document.getElementById('ppg-trigger');
      if (trig) trig.hidden = !showPpg;
      if (!showPpg) {
        const bpmNum = document.getElementById('ppg-bpm-num');
        if (bpmNum) {
          bpmNum.hidden = true;
          bpmNum.textContent = '';
        }
      }
      if (typeof core.emit === 'function') core.emit('profile');
    });
  }

  function legend() {
    const S = core.m.seg,
      has = {
        p: core.m.CYC.length > 0,
        d: S.pred.length > 0,
        o: S.ov != null,
        ow: !!S.ovWin,
        l: S.lc.length > 0
      };
    $$('#lgd span[data-k]').forEach(e => e.classList.toggle('off', !has[e.dataset.k]));
  }

  function unm() {
    const S = core.m.seg,
      hz = Math.max(-1, ...[S.ov, S.ovWin && S.ovWin.e, ...S.pred.map(w => w.e), ...S.lc.map(w => w.e)].filter(x => x != null)),
      t = hz < 0 ? core.i18n.t('cal.unmNoModel') : toN(state.view.y, state.view.m, 1) > hz ? core.i18n.t('cal.unmBeyond') : '',
      el = $('#unm');
    if (el._h !== t) {
      el._h = t;
      if (t) el.textContent = t;
      el.classList.toggle('on', !!t);
    }
  }

  const gt = $('#gt');
  function gsize() {
    gw = gt.clientWidth;
    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null,
      w = Math.round(gw * state.dpr),
      h = Math.round(112 * state.dpr);
    if (perf) perf.resizeCanvas(gt, w, h);
    else {
      gt.width = w;
      gt.height = h;
    }
  }
  function drawGate(t) {
    if (!gw || !$('#gate').classList.contains('on')) return;
    const c = gt.getContext('2d'),
      w = gw,
      h = 112,
      T = reduce ? 1.5 : t,
      br = 0.5 + 0.5 * Math.sin(T * 1.7);
    c.setTransform(state.dpr, 0, 0, state.dpr, 0, 0);
    c.clearRect(0, 0, w, h);
    c.lineCap = 'round';
    if (state.gateR == 'future') {
      const sx = w * 0.84,
        sy = 30,
        ex = w * 0.16,
        ey = 80,
        bz = u => {
          const v = 1 - u;
          return [v * v * (sx - 14) + 2 * v * u * w * 0.5 + u * u * (ex + 10), v * v * (sy + 6) + 2 * v * u * (sy + 46) + u * u * ey];
        };
      c.strokeStyle = ik(0.4 + 0.2 * br);
      c.lineWidth = 1;
      sp(c, sx + Math.sin(T * 0.7) * 1.5, sy + Math.cos(T * 0.6) * 1.5, 9 + 2 * br, 0);
      c.strokeStyle = ik(0.2);
      c.setLineDash([1.5, 5]);
      c.beginPath();
      for (let i = 0; i <= 30; i++) {
        const q = bz(i / 30);
        i ? c.lineTo(q[0], q[1]) : c.moveTo(q[0], q[1]);
      }
      c.stroke();
      c.setLineDash([]);
      for (let i = 0; i < 6; i++) {
        const u = (T * 0.1 + i / 6) % 1,
          q = bz(u);
        c.fillStyle = ik(0.12 + 0.8 * u);
        c.beginPath();
        c.arc(q[0], q[1], 1 + 1.7 * u, 0, 7);
        c.fill();
      }
      c.strokeStyle = ik(0.55);
      c.setLineDash([2, 3]);
      c.beginPath();
      c.arc(ex, ey, 10 + 2 * br, 0, 7);
      c.stroke();
      c.setLineDash([]);
    } else if (state.gateR == 'old') {
      const cx = w / 2,
        cy = 56;
      c.strokeStyle = ik(0.28);
      c.lineWidth = 0.8;
      c.beginPath();
      c.arc(cx, cy, 34, 0, 7);
      c.stroke();
      c.strokeStyle = ik(0.14);
      c.beginPath();
      c.arc(cx, cy, 22, 0, 7);
      c.stroke();
      for (let i = 0; i < 36; i++) {
        const a = (i / 36) * 6.2832,
          r2 = i % 3 == 0 ? 46 : 42;
        c.strokeStyle = ik(i % 3 == 0 ? 0.6 : 0.35);
        c.lineWidth = i % 3 == 0 ? 1.2 : 0.8;
        c.beginPath();
        c.moveTo(cx + Math.cos(a) * 38, cy + Math.sin(a) * 38);
        c.lineTo(cx + Math.cos(a) * r2, cy + Math.sin(a) * r2);
        c.stroke();
      }
      const ga = ((T % 12) / 12) * 6.2832;
      c.strokeStyle = ik(0.85);
      c.lineWidth = 1.6;
      c.beginPath();
      c.arc(cx, cy, 34, ga, ga + 0.3);
      c.stroke();
      const g = c.createRadialGradient(cx, cy, 0, cx, cy, 20);
      g.addColorStop(0, ik(0.5));
      g.addColorStop(1, ik(0));
      c.fillStyle = g;
      c.fillRect(cx - 20, cy - 20, 40, 40);
      c.fillStyle = ik(0.95);
      sp(c, cx, cy, 8, 1);
    } else {
      const cx = w / 2,
        cy = 56,
        gp = 28;
      c.setLineDash([2, 6]);
      c.strokeStyle = ik(0.25);
      c.lineWidth = 1;
      c.beginPath();
      c.moveTo(w * 0.1, cy + 10);
      c.lineTo(cx - gp, cy);
      c.moveTo(cx + gp, cy);
      c.lineTo(w * 0.9, cy + 10);
      c.stroke();
      c.setLineDash([]);
      const g = c.createRadialGradient(cx, cy, 0, cx, cy, 30);
      g.addColorStop(0, ik(0.08 + 0.14 * br));
      g.addColorStop(1, ik(0));
      c.fillStyle = g;
      c.fillRect(cx - 30, cy - 30, 60, 60);
      c.strokeStyle = ik(0.5);
      c.lineWidth = 1;
      c.beginPath();
      c.arc(cx, cy, 3.4, 0, 7);
      c.stroke();
      for (const sd of [-1, 1]) {
        const u = (T * 0.18 + (sd > 0 ? 0.5 : 0)) % 1,
          x = sd < 0 ? lerp(w * 0.1, cx - gp, u) : lerp(w * 0.9, cx + gp, u),
          y = lerp(cy + 10, cy, u);
        c.fillStyle = ik(0.12 + 0.5 * u);
        c.beginPath();
        c.arc(x, y, 1.4, 0, 7);
        c.fill();
      }
    }
  }

  dm = core.dm();
  addEventListener('pointermove', e => {
    state.px = e.clientX / innerWidth;
    state.py = e.clientY / innerHeight;
    state.lastMove = state.now;
  });

  let rectDirty = true,
    rectUntil = 0,
    nextRectAt = 0,
    glassRects = [],
    lastPOpen = false,
    lastCfOpen = false,
    idleMix = 1;
  const cfEl = PG.querySelector('#cf');
  core.on('tilt', ({ x, y }) => {
    if (core.isCur(PGID)) {
      state.px = clamp(x, 0.04, 0.96);
      state.py = clamp(y, 0.04, 0.96);
      state.lastMove = state.now;
    }
  });
  core.on('reduce', r => {
    reduce = !!r;
    state.reduce = reduce;
    if (reduce) {
      cancelCalScrollGlide();
      state.px = 0.5;
      state.py = 0.5;
      idleMix = 0;
    }
  });

  const sampleBezier = (x1, y1, x2, y2, u) => {
    const t0 = clamp(u, 0, 1);
    if (t0 <= 0) return 0;
    if (t0 >= 1) return 1;
    let t = t0;
    for (let i = 0; i < 5; i++) {
      const it = 1 - t;
      const x = 3 * it * it * t * x1 + 3 * it * t * t * x2 + t * t * t - t0;
      const dx = 3 * it * it * x1 + 6 * it * t * (x2 - x1) + 3 * t * t * (1 - x2);
      if (Math.abs(dx) < 1e-6) break;
      t = clamp(t - x / dx, 0, 1);
    }
    const it = 1 - t;
    return 3 * it * it * t * y1 + 3 * it * t * t * y2 + t * t * t;
  };
  const calScrollGlide = {
    active: false,
    from: 0,
    to: 0,
    startTs: 0,
    dur: 0,
    easeKind: 'open',
    guardUntil: 0
  };
  function cancelCalScrollGlide() {
    calScrollGlide.active = false;
    calScrollGlide.dur = 0;
  }
  function applyInstantScroll(dest) {
    const prev = scrollY;
    const maxSY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
    const clampedDest = clamp(Number.isFinite(dest) ? dest : 0, 0, maxSY);
    try {
      window.scrollTo({ top: clampedDest, behavior: 'instant' });
    } catch (_) {
      window.scrollTo(0, clampedDest);
    }
    scrollY = window.scrollY || 0;
    if (!rectDirty && state.calRect) {
      const dy = prev - scrollY;
      if (dy) {
        shiftRect(state.calRect, dy);
        for (let i = 0; i < glassRects.length; i++) shiftRect(glassRects[i].r, dy);
        syncCalOcclusion();
      }
    }
  }
  function finishCalScrollGlide() {
    if (!calScrollGlide.active) return;
    const dest = calScrollGlide.to;
    calScrollGlide.active = false;
    calScrollGlide.dur = 0;
    if (!core.isCur(PGID)) return;
    if (Math.abs((window.scrollY || 0) - dest) > 0.25) applyInstantScroll(dest);
  }
  function startCalScrollGlide(targetSY, durMs, easeKind = 'open') {
    cancelCalScrollGlide();
    if (!core.isCur(PGID)) return;
    const maxSY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
    const dest = clamp(Number.isFinite(targetSY) ? targetSY : 0, 0, maxSY);
    const cur = window.scrollY || 0;
    if (reduce || !durMs || durMs <= 0 || Math.abs(dest - cur) < 0.5) {
      if (Math.abs(dest - cur) >= 0.5) applyInstantScroll(dest);
      else scrollY = cur;
      return;
    }
    const nowMs = performance.now();
    calScrollGlide.active = true;
    calScrollGlide.from = cur;
    calScrollGlide.to = dest;
    calScrollGlide.startTs = nowMs;
    calScrollGlide.dur = durMs;
    calScrollGlide.easeKind = easeKind === 'close' ? 'close' : 'open';
    calScrollGlide.guardUntil = nowMs + 40;
  }
  const cancelGlideOnInput = ev => {
    if (!calScrollGlide.active) return;
    if ((ev.type === 'pointerdown' || ev.type === 'touchstart') && performance.now() < calScrollGlide.guardUntil) return;
    cancelCalScrollGlide();
  };
  ['touchstart', 'touchmove', 'wheel', 'pointerdown'].forEach(evName => {
    addEventListener(evName, cancelGlideOnInput, { passive: true });
  });

  function size() {
    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
    state.dpr = Math.min(devicePixelRatio || 1, 2);
    state.skyDpr = isMob ? 1 : state.dpr;
    state.gridDpr = isMob ? Math.min(state.dpr, 1.5) : state.dpr;
    state.SW = innerWidth;
    state.SH = innerHeight;
    const sw = Math.round(state.SW * state.skyDpr),
      sh = Math.round(state.SH * state.skyDpr);
    if (perf) perf.resizeCanvas(sky, sw, sh);
    else {
      sky.width = sw;
      sky.height = sh;
    }
    const cw_ = state.cal.clientWidth || state.cal.getBoundingClientRect().width;
    if (cw_ > 0) {
      state.W = cw_;
      state.cw = (state.W - 36) / 7;
      state.L3.forEach(state.grid.sizeLayer);
    }
    state.detail.invalidateDetailSize();
    if (state.pOpen) {
      state.detail.ensureDetailSized(true);
    }
    rectDirty = true;
  }

  const cpRect = r =>
      r ? { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height } : null,
    shiftRect = (r, dy) => {
      if (r) {
        r.top += dy;
        r.bottom += dy;
      }
    };
  function syncCalOcclusion() {
    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
    if (!perf) return;
    if (cfEl && !cfEl.hidden) {
      perf.setOcclusion('cal', 0, 0, state.SW, state.SH);
      return;
    }
    if (state.pOpen) {
      const dpEntry = glassRects.find(g => g.el && g.el.id === 'dp');
      if (dpEntry && dpEntry.r.width > 10 && dpEntry.r.height > 10) {
        perf.setOcclusion('cal', dpEntry.r.left, dpEntry.r.top, dpEntry.r.right, dpEntry.r.bottom);
        return;
      }
    }
    perf.clearOcclusion('cal');
  }

  function syncCalRects() {
    state.calRect = cpRect(state.cal.getBoundingClientRect());
    glassRects = $$('.glass').map(el => ({ el, r: cpRect(el.getBoundingClientRect()) }));
    rectDirty = false;
    syncCalOcclusion();
  }

  let last = 0,
    lastDpSubMs = 0,
    dpSubDt = 0;
  function loop(ts) {
    const t = ts / 1000,
      rdt = Math.min(0.25, t - last || 0.016),
      dt = Math.min(0.033, rdt);
    last = t;
    state.now = t;
    if (calScrollGlide.active) {
      if (!core.isCur(PGID)) {
        cancelCalScrollGlide();
      } else if (reduce) {
        finishCalScrollGlide();
      } else {
        const u = clamp((ts - calScrollGlide.startTs) / calScrollGlide.dur, 0, 1);
        const e =
          calScrollGlide.easeKind === 'close'
            ? sampleBezier(0.22, 0.68, 0.32, 1, u)
            : sampleBezier(0.22, 0.61, 0.36, 1, u);
        const nextY = u >= 1 ? calScrollGlide.to : calScrollGlide.from + (calScrollGlide.to - calScrollGlide.from) * e;
        if (u >= 1) calScrollGlide.active = false;
        applyInstantScroll(nextY);
      }
    }
    if (isMob) {
      if (reduce) {
        state.spx = 0.5;
        state.spy = 0.5;
      } else {
        const idleAge = t - state.lastMove;
        if (idleAge > 3.2) {
          idleMix = Math.min(1, idleMix + dt / 2.4);
        } else {
          idleMix = Math.max(0, idleMix - dt / 0.45);
        }
        const sm = idleMix * idleMix * (3 - 2 * idleMix);
        const idleX = 0.5 + 0.22 * Math.sin(t * 0.32);
        const idleY = 0.5 + 0.18 * Math.cos(t * 0.25);
        const tgtX = state.px + (idleX - state.px) * sm;
        const tgtY = state.py + (idleY - state.py) * sm;
        const pEase = 1 - Math.exp(-dt * 9.0);
        const maxStep = 2.4 * dt;
        state.spx += clamp((tgtX - state.spx) * pEase, -maxStep, maxStep);
        state.spy += clamp((tgtY - state.spy) * pEase, -maxStep, maxStep);
      }
    } else {
      if (!reduce && t - state.lastMove > 2.5) {
        state.px = 0.5 + 0.3 * Math.sin(t * 0.35);
        state.py = 0.4 + 0.25 * Math.cos(t * 0.27);
      }
      const pEase = 1 - Math.exp(-dt * 9.5);
      state.spx += (state.px - state.spx) * pEase;
      state.spy += (state.py - state.spy) * pEase;
    }
    if (!state.dragging) {
      state.offV += ((state.tgt - state.off) * 150 - state.offV * 19) * dt;
      state.off += state.offV * dt;
      if (Math.abs(state.off - state.tgt) < 0.6 && Math.abs(state.offV) < 10) {
        state.off = state.tgt;
        state.offV = 0;
        if (state.tgt !== 0) state.grid.commit(state.tgt < 0 ? 1 : -1);
      }
    }
    const edgeTgt = clamp(Math.abs(state.offV) / 800 + (state.dragging ? 0.55 : 0), 0, 1) * 32;
    state.edgeFade += (edgeTgt - state.edgeFade) * (1 - Math.exp(-dt * 13));
    if (Math.abs(state.edgeFade - state.edgeSet) > 0.2) {
      state.edgeSet = state.edgeFade;
      state.cal.style.setProperty('--cf', state.edgeFade.toFixed(1) + 'px');
    }
    state.warpV += (state.offV - state.warpV) * 0.2;
    state.drift += -state.warpV * dt * 1;
    state.grid.layout();
    const gx = state.spx * state.SW,
      gy = state.spy * state.SH,
      cfOpen = !!(cfEl && !cfEl.hidden);
    if (state.pOpen !== lastPOpen || cfOpen !== lastCfOpen) {
      const cfChanged = cfOpen !== lastCfOpen;
      lastPOpen = state.pOpen;
      lastCfOpen = cfOpen;
      if (!isMob) {
        rectDirty = true;
        rectUntil = t + 1.05;
        nextRectAt = 0;
      } else if (cfChanged) {
        rectDirty = true;
        nextRectAt = 0;
      }
    }
    const moving = state.dragging || Math.abs(state.offV) > 1;
    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
    const inTrans = !!(perf && perf.isTransitioning && perf.isTransitioning());
    if (!inTrans && (rectDirty || (t < rectUntil && t >= nextRectAt) || (moving && t >= nextRectAt))) {
      syncCalRects();
      nextRectAt = t + 0.11;
    } else if (!inTrans && rectUntil > 0 && t >= rectUntil) {
      rectUntil = 0;
      syncCalRects();
    }
    if (!inTrans) {
      for (let i = 0; i < glassRects.length; i++) {
        const { el, r } = glassRects[i];
        if (r.width < 2 || r.height < 2) continue;
        if (r.bottom < 0 || r.top > state.SH) continue;
        core.glassLight(
          el,
          gx - r.left,
          gy - r.top,
          Math.atan2(gy - r.top - r.height / 2, gx - r.left - r.width / 2) * 57.3 + 90,
          r.width,
          r.height
        );
      }
    }
    if (dm && !inTrans) {
      const dmScale = (30 + 14 * Math.min(1, Math.abs(state.warpV) / 900)).toFixed(1);
      if (dm._sc !== dmScale) {
        dm._sc = dmScale;
        dm.setAttribute('scale', dmScale);
      }
    }
    for (let li = 0; li < state.L3.length; li++) {
      const L = state.L3[li];
      if (L._vis !== 'hidden') {
        if (Math.abs(L.x) < state.W * 1.05) state.grid.drawLayer(L, t);
        state.grid.lens(L, dt);
      }
    }
    if (state.pOpen) {
      dpSubDt += dt;
      const subDt = Math.min(0.05, dpSubDt || dt);
      dpSubDt = 0;
      lastDpSubMs = ts;
      state.detail.RF.draw(t, subDt);
      state.detail.RP.draw(t, subDt);
      state.detail.RM.draw(t, subDt);
      drawGate(t);
      state.detail.drawNote(t, subDt);
    } else {
      dpSubDt = 0;
      lastDpSubMs = 0;
    }
    drawSky(t);
    requestAnimationFrame(loop);
  }

  cacheInk();
  size();
  state.grid.mount();
  state.grid.setMonthTitle(1);
  legend();
  syncOrbitalFromProfile();
  requestAnimationFrame(loop);
  document.fonts && document.fonts.ready.then(size);

  const syncAll = () => {
    syncTodayAnchor();
    if (
      needRemount ||
      !state.L3.length ||
      !state.L3[1] ||
      !state.L3[1].v ||
      state.L3[1].v.y !== state.view.y ||
      state.L3[1].v.m !== state.view.m
    ) {
      needRemount = false;
      state.grid.mount();
    } else {
      state.L3.forEach(L => state.grid.refresh(L));
    }
    state.grid.setMonthTitle(0);
    legend();
    unm();
    syncOrbitalFromProfile(true);
    if (state.pOpen) state.detail.fill(0);
  };
  core.on('model', e => {
    if (!isAuthed()) return;
    if (e && e.src === 'api' && core.isCur(PGID)) syncAll();
  });
  core.on('profile', () => {
    if (!isAuthed()) return;
    syncOrbitalFromProfile(false);
  });
  core.on('lang', () => {
    if (!isAuthed()) return;
    state.grid.setMonthTitle(0);
    state.L3.forEach(L => state.grid.refresh(L, false, true));
    unm();
    paintOrbital();
    if (state.detail && state.detail.retxt) state.detail.retxt();
  });

  function resetView() {
    const authed = isAuthed();
    cancelCalScrollGlide();
    state.detail && state.detail.cancelQlTimer && state.detail.cancelQlTimer();
    syncTodayAnchor();
    if (state.pOpen) state.detail.closeP();
    if (state.detail && state.detail.resetDetailScrub) state.detail.resetDetailScrub();
    closeOrbital(true, { cancel: !authed });
    orbDays = null;
    orbReg = null;
    if (authed) paintOrbital();
    const cf = $('#cf');
    if (cf && !cf.hidden) {
      cf.hidden = true;
      cf.setAttribute('aria-hidden', 'true');
    }
    document.body.classList.remove('cf-open');
    if (typeof PIQPerf !== 'undefined') PIQPerf.clearOcclusion('cal');
    state.off = 0;
    state.offV = 0;
    state.tgt = 0;
    state.dragging = false;
    state.edgeFade = 0;
    if (state.edgeSet !== 0) {
      state.edgeSet = 0;
      state.cal.style.setProperty('--cf', '0px');
    }
    if (state.view.y !== state.TDY || state.view.m !== state.TDM) {
      state.view = { y: state.TDY, m: state.TDM };
      if (authed) {
        needRemount = false;
        state.grid.mount();
        state.grid.setMonthTitle(0);
      } else {
        needRemount = true;
      }
    } else if (authed) {
      state.grid.layout();
    }
    scrollY = 0;
    rectDirty = true;
  }

  function scrubLock() {
    cancelCalScrollGlide();
    clearTimeout(orbSaveTm);
    orbSaveTm = 0;
    orbDragging = false;
    orbDays = null;
    orbReg = null;
    closeOrbital(true, { cancel: true });
    if (state.L3 && state.L3.length) {
      state.L3.forEach(L => {
        if (L) L._lblLoc = '';
        if (L && L.el) {
          L.el.querySelectorAll('.c[aria-label]').forEach(b => b.removeAttribute('aria-label'));
          L.el.querySelectorAll('canvas').forEach(cv => {
            if (cv && cv.getContext) {
              const g = cv.getContext('2d');
              if (g) {
                g.setTransform(1, 0, 0, 1, 0, 0);
                g.clearRect(0, 0, cv.width, cv.height);
              }
            }
          });
        }
      });
    }
    PG.querySelectorAll('#mt,#unm,#dd,#dt,#ds,#s1,#s2,#s3,#lqt,#bxs,#bxm,#sv,#fv,#fc,#pn,#pc,#mv,#mc,#mucus-val,#mucus-sub,#druler,#mtags,#cfm,#cft').forEach(el => {
      wipeRoll(el);
    });
    const unmEl = PG.querySelector('#unm');
    if (unmEl) unmEl.classList.remove('on');
    const ntEl = PG.querySelector('#nt');
    if (ntEl) ntEl.value = '';
    [sky, PG.querySelector('#gt'), PG.querySelector('#rf'), PG.querySelector('#rp'), PG.querySelector('#rm'), PG.querySelector('#nc')].forEach(c => {
      if (c && c.getContext) {
        const g = c.getContext('2d');
        if (g) {
          g.setTransform(1, 0, 0, 1, 0, 0);
          g.clearRect(0, 0, c.width, c.height);
        }
      }
    });
    if (state.detail && state.detail.cancelQlTimer) state.detail.cancelQlTimer();
    if (state.detail && state.detail.resetDetailScrub) state.detail.resetDetailScrub();
    resetView();
  }
  if (typeof core.registerLockScrub === 'function') {
    core.registerLockScrub('cal', scrubLock);
  }

  return {
    size,
    afterEnter: () => {
      rectDirty = true;
    },
    cacheInk,
    setSY: v => {
      const prev = scrollY;
      scrollY = v;
      if (!rectDirty && state.calRect) {
        const dy = prev - v;
        if (dy) {
          shiftRect(state.calRect, dy);
          for (let i = 0; i < glassRects.length; i++) shiftRect(glassRects[i].r, dy);
          syncCalOcclusion();
        }
      } else {
        rectDirty = true;
      }
    },
    wave,
    refresh: syncAll,
    resetView,
    focusDate: n => {
      const d = dOf(n);
      state.view = { y: d.getUTCFullYear(), m: d.getUTCMonth() };
      if (state.pOpen) state.detail.closeP();
      state.grid.mount();
      state.off = 0;
      state.offV = 0;
      state.tgt = 0;
      size();
      state.grid.setMonthTitle(1);
    },
    cellCenter: n => {
      const b = state.L3[1].el.querySelector('.c[data-n="' + n + '"]');
      if (!b) return null;
      const r = b.getBoundingClientRect();
      return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
    },
    selectDay: n => {
      if (!(state.pOpen && state.sel === n)) state.detail.selectDay(n);
    }
  };
}
