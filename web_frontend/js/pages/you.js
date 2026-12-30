/* ===== you.js =====
 * You page planetary system coordinator: profile/avatar sigil, Zone 04 Vault &
 * Window actions (dual-step no-passphrase, change passphrase, lock, tray close action,
 * hold+passphrase wipe), Zone 05 About version from core.platform, and main rAF loop.
 */
function boot_you(core, PG) {
  const PGID = 'you';
  const $ = s => PG.querySelector(s) || core.dummy(),
    $$ = s => [...PG.querySelectorAll(s)],
    root = document.documentElement;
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
  const t = (k, v) => core.i18n.t(k, v),
    plw = (n, b) => core.i18n.t(core.i18n.plural(n, b), { n }),
    dfmt = (n, o) => core.i18n.date(n, o);

  const reduce = matchMedia('(prefers-reduced-motion:reduce)').matches,
    mq = matchMedia('(prefers-color-scheme:dark)'),
    clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)),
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
    /Android|iPhone|iPad|iPod|Mobile/i.test(navigator.userAgent) || !document.body.classList.contains('piq-shell');
  const setGlassLight = (el, px, py, ang, w, h) => {
    if (core.glassLight) {
      core.glassLight(el, px, py, ang, w, h);
      return;
    }
    const qx = Math.round(px * 10) / 10,
      qy = Math.round(py * 10) / 10,
      qa = Math.round(ang * 10) / 10;
    if (el._gpx === qx && el._gpy === qy && el._gang === qa) return;
    el._gpx = qx;
    el._gpy = qy;
    el._gang = qa;
    el.style.setProperty('--px', qx + 'px');
    el.style.setProperty('--py', qy + 'px');
    el.style.setProperty('--ang', qa + 'deg');
  };

  let dm,
    skyT = -9,
    avT = -9,
    fxT = -9,
    skyOnce = true,
    lsy = 0,
    dyReady = false;
  const cacheInk = () => {
      const cs = getComputedStyle(root);
      state.ink = cs.getPropertyValue('--ink').trim();
      state.bgc = cs.getPropertyValue('--bg').trim();
      skyOnce = true;
    },
    ik = a => `rgba(${state.ink},${clamp(a)})`,
    ib = a => `rgba(${state.bgc},${clamp(a)})`,
    wave = (x, y) => reduce || state.waves.push({ x, y, t: state.now });

  // ---------- state
  let em = 0,
    ex = 0,
    oi = -1,
    lastActiveSat = -1,
    editOpen = false,
    avDef = true,
    wiping = false;
  const rawThemeMode = window.__piqThemeMode;
  const themeMode =
    rawThemeMode === 'astral_day' || rawThemeMode === 'light'
      ? 'astral_day'
      : rawThemeMode === 'system'
        ? 'system'
        : 'astral_night';
  const state = {
    scrollY: 0,
    ink: '0,0,0',
    bgc: '255,255,255',
    dpr: 1,
    SW: 0,
    SH: 0,
    now: 0,
    px: 0.5,
    py: 0.4,
    spx: 0.5,
    spy: 0.4,
    lastMove: -9,
    waves: [],
    wipeT: -9,
    imp: 0,
    W: 394,
    pm: 0,
    intro: 0,
    hp: 0,
    holding: false,
    avCX: 0,
    avCY: 0,
    avS: 104,
    avSeed: 0,
    avForm: 0,
    appearance: themeMode,
    dS: null,
    sr: null
  };
  let srDirty = true,
    nmDirty = true,
    nmRefW = 0,
    nmRefFs = 52;
  const H0 = 660;
  let PTOP = 84,
    stageH = H0,
    PNH = H0 - PTOP - 92,
    hubY0 = 18,
    hubEditY = 18,
    edRealH = 216,
    edPush = 224,
    REST = [
      [0.17, 80, 100, 100, 0],
      [0.83, 92, 104, 104, 0],
      [0.28, 404, 176, 116, 1],
      [0.73, 470, 168, 128, 1],
      [0.47, 596, 100, 100, 1]
    ];
  function computeMetrics() {
    if (isMob) {
      const vh = innerHeight || 720,
        csRoot = getComputedStyle(root),
        saiT = parseFloat(csRoot.getPropertyValue('--sai-top')) || 0,
        saiB = parseFloat(csRoot.getPropertyValue('--sai-bottom')) || 0,
        availH = Math.round(vh - (saiT + 12 + 56) - (96 + saiB));
      stageH = clamp(availH, 636, 756);
      const extra = Math.max(0, stageH - 636);
      hubY0 = Math.round(26 + extra * 0.22);
      PTOP = Math.round(88 + extra * 0.08);
      PNH = Math.max(468, stageH - PTOP - 84);
      REST = [
        [0.17, Math.round(90 + extra * 0.22), 100, 100, 0],
        [0.83, Math.round(102 + extra * 0.22), 104, 104, 0],
        [0.28, Math.round(408 + extra * 0.56), 176, 116, 1],
        [0.73, Math.round(472 + extra * 0.64), 168, 128, 1],
        [0.47, Math.round(stageH - 60), 100, 100, 1]
      ];
      return;
    }
    PTOP = 84;
    const vh = innerHeight || 720;
    stageH = clamp(Math.round(vh - 104), 480, 700);
    PNH = Math.max(340, stageH - PTOP - 76);
    const r4 = 48,
      y4 = Math.round(Math.min(0.84 * stageH, stageH - r4 - 24)),
      maxHubY = y4 - r4 - 28 - 268;
    hubY0 = Math.round(clamp(stageH * 0.2, 44, Math.max(44, maxHubY)));
    REST = [
      [0.21, Math.round(0.27 * stageH), 102, 102, 0],
      [0.79, Math.round(0.27 * stageH), 106, 106, 0],
      [0.24, Math.round(0.67 * stageH), 172, 114, 1],
      [0.76, Math.round(0.67 * stageH), 166, 124, 1],
      [0.5, y4, r4 * 2, r4 * 2, 1]
    ];
  }
  computeMetrics();
  const prof = core.profile,
    DB = { records: [] };
  function syncDB() {
    DB.records = core.hist().map(o => ({ d: core.m.fmt(o.s), p: o.per, c: o.len }));
  }
  syncDB();

  const stage = $('#stage'),
    nm = $('#nm'),
    sbt = $('#sbt'),
    ebtn = $('#ebtn'),
    ed = $('#ed'),
    edi = ed.querySelector('.edi'),
    av = $('#av'),
    avc = $('#avc'),
    avx = avc.getContext('2d'),
    nin = $('#nin'),
    bday = PG.querySelector('#bday'),
    wkg = PG.querySelector('#wkg'),
    ncnt = $('#ncnt');
  const syncBdayEmpty = () => {
    if (bday) bday.classList.toggle('is-empty', !(bday.value || '').trim());
  };
  if (bday) {
    bday.addEventListener('input', syncBdayEmpty);
    bday.addEventListener('change', syncBdayEmpty);
  }
  function computeEditClearance() {
    const rawH = edi ? edi.scrollHeight : 0;
    edRealH = Math.max(216, rawH > 0 ? rawH + 8 : 0);
    hubEditY = isMob ? hubY0 : Math.min(hubY0, 44);
    const edTopAtEdit = isMob ? hubY0 + 308 : hubEditY + 282;
    const edBottomAtEdit = edTopAtEdit + edRealH;
    const gap = isMob ? 28 : 32;
    const minLowerTop = Math.min(
      REST[2][1] - REST[2][3] / 2,
      REST[3][1] - REST[3][3] / 2,
      REST[4][1] - REST[4][3] / 2
    );
    edPush = Math.max(0, Math.ceil(edBottomAtEdit + gap - minLowerTop));
  }
  computeEditClearance();
  let customSeed = null;
  const sats = $$('.sat').map((el, i) => {
    const face = el.querySelector('.face');
    return {
      el,
      i,
      face,
      bd: el.querySelector('.bd'),
      svgEl: face ? face.querySelector('svg') : null,
      ttEl: face ? face.querySelector('.tt') : null,
      fsEl: face ? face.querySelector('.fs') : null,
      cx: 0,
      cy: 0,
      w: 12,
      h: 12,
      vx: 0,
      vy: 0,
      vw: 0,
      vh: 0,
      e: 0,
      m: 0,
      dockBox: false,
      dy: 20.5,
      faceOp: 1,
      ttOp: 1,
      fsOp: 0.55,
      op: 1,
      ph: rnd(i, 1) * 6.28,
      ready: false
    };
  });
  const satSet = new Set(sats.map(s => s.el)),
    otherGlass = $$('.glass').filter(el => !satSet.has(el));
  const otherRects = otherGlass.map(el => ({ el, r: null }));
  let morphT = 0,
    closeT = 0,
    stHT = 0,
    lastEmSync = -9;

  const morphStart = () => {
    srDirty = true;
    if (isMob) return;
    stage.classList.add('morphing');
    clearTimeout(morphT);
    morphT = setTimeout(() => {
      stage.classList.remove('morphing');
      srDirty = true;
    }, 980);
  };
  const fadeOut = el => {
    const s = sats.find(t => t.el === el);
    if (s && !isMob) {
      s.fx = s.cx - s.w / 2;
      s.fy = s.cy - s.h / 2;
      s.fz = true;
    }
    el.classList.add('closing');
    clearTimeout(closeT);
    closeT = setTimeout(
      () =>
        sats.forEach(t => {
          t.el.classList.remove('closing');
          t.fz = false;
          t.bd.style.transform = '';
        }),
      700
    );
  };
  const setState = (i, text) => {
    sats[i].el.querySelector('.fs').textContent = text;
    const c = sats[i].el.querySelector('.fsv');
    c && (c.textContent = text);
  };
  const say = (sel, msg) => {
    const el = $(sel);
    el.textContent = msg;
    if (el.animate && !reduce) {
      el.animate(
        [
          { opacity: 0, filter: 'blur(6px)' },
          { opacity: 1, filter: 'blur(0)' }
        ],
        { duration: 560, easing: 'cubic-bezier(.2,.9,.1,1)' }
      );
    }
  };
  const flick = (el, txt) => {
    if (el.textContent === txt) return;
    if (reduce || isMob || !el.animate) {
      el.textContent = txt;
      return;
    }
    el.animate(
      [
        { opacity: 1, filter: 'blur(0)' },
        { opacity: 0, filter: 'blur(10px)' }
      ],
      { duration: 200 }
    ).onfinish = () => {
      el.textContent = txt;
      el.animate(
        [
          { opacity: 0, filter: 'blur(10px)' },
          { opacity: 1, filter: 'blur(0)' }
        ],
        { duration: 520, easing: 'cubic-bezier(.2,.9,.1,1)' }
      );
    };
  };

  // ---------- gravity: wave + shove
  function pulseAt(x, y, k = 1) {
    const sr = stage.getBoundingClientRect();
    sats.forEach(s => {
      const dx = s.cx + sr.left - x,
        dy = s.cy + sr.top - y,
        d = Math.hypot(dx, dy) + 30;
      s.vx += ((dx / d) * k * 700) / (1 + d / 70);
      s.vy += ((dy / d) * k * 700) / (1 + d / 70);
    });
  }
  const _lay = { cx: 0, cy: 0, w: 0, h: 0 };
  function layout(s) {
    const i = s.i;
    if (oi < 0) {
      const r = REST[i];
      const partX = (i === 2 ? -0.03 : i === 3 ? 0.03 : 0) * state.W * em;
      _lay.cx = clamp(r[0] * state.W + partX, r[2] / 2, Math.max(r[2] / 2, state.W - r[2] / 2));
      _lay.cy = r[1] + (r[4] ? ex : 0);
      _lay.w = r[2];
      _lay.h = r[3];
      return _lay;
    }
    if (oi === i) {
      _lay.cx = state.W / 2;
      _lay.cy = PTOP + PNH / 2;
      _lay.w = state.W;
      _lay.h = PNH;
      return _lay;
    }
    let n = 0;
    for (let k = 0; k < i; k++) if (k !== oi) n++;
    _lay.cx = state.W * (0.14 + (0.72 * n) / 3);
    _lay.cy = stageH - (isMob ? 38 : 36);
    _lay.w = 52;
    _lay.h = 52;
    return _lay;
  }
  const MOB_OPEN_DUR = 780,
    MOB_CLOSE_DUR = 660,
    MOB_SWITCH_OUT_DUR = 360,
    MOB_SWITCH_IN_DELAY = 120,
    MOB_SWITCH_IN_DUR = 720,
    MOB_SWITCH_DOCK_DUR = 420,
    MOB_OPEN_BEZ = [0.18, 0.92, 0.26, 1],
    MOB_CLOSE_BEZ = [0.22, 0.72, 0.24, 1],
    MOB_DOCK_IN_BEZ = [0.18, 0.92, 0.26, 1],
    MOB_OPEN_EASE = 'cubic-bezier(.18,.92,.26,1)',
    MOB_CLOSE_EASE = 'cubic-bezier(.22,.72,.24,1)',
    MOB_DOCK_IN_EASE = 'cubic-bezier(.18,.92,.26,1)',
    MOB_MORPH_CADENCE_MS = 32;
  const sampleBezier = (x1, y1, x2, y2, u) => {
    if (u <= 0) return 0;
    if (u >= 1) return 1;
    const cx = 3 * x1,
      bx = 3 * (x2 - x1) - cx,
      ax = 1 - cx - bx,
      cy = 3 * y1,
      by = 3 * (y2 - y1) - cy,
      ay = 1 - cy - by;
    let t = u;
    for (let k = 0; k < 6; k++) {
      const x = ((ax * t + bx) * t + cx) * t - u;
      if (Math.abs(x) < 1e-6) break;
      const dx = (3 * ax * t + 2 * bx) * t + cx;
      if (Math.abs(dx) < 1e-6) break;
      t = clamp(t - x / dx);
    }
    return ((ay * t + by) * t + cy) * t;
  };
  const mobDockSide = i => Math.min(REST[i][2], REST[i][3]);
  const mobAnims = [];
  const mobMorph = {
    active: false,
    tok: 0,
    mode: '',
    activeIdx: -1,
    outIdx: -1,
    startTs: 0,
    lastStepTs: 0,
    dur: MOB_OPEN_DUR,
    outDur: MOB_CLOSE_DUR,
    activeFrom: null,
    activeTo: null,
    outFrom: null,
    outTo: null,
    activeTrack: null,
    outs: [],
    minis: [],
    headerFrom: null,
    headerTo: null,
    headerDur: MOB_OPEN_DUR,
    headerBez: MOB_OPEN_BEZ,
    fromAvFloat: 0,
    onDone: null
  };
  function cancelMobAnims(finalize = true) {
    mobMorph.tok++;
    mobMorph.active = false;
    mobMorph.activeTrack = null;
    mobMorph.outs.length = 0;
    mobMorph.minis.length = 0;
    mobMorph.activeFrom = null;
    mobMorph.activeTo = null;
    mobMorph.outFrom = null;
    mobMorph.outTo = null;
    mobMorph.activeIdx = -1;
    mobMorph.outIdx = -1;
    mobMorph.onDone = null;
    stage.classList.remove('mob-morph');
    for (let k = 0; k < mobAnims.length; k++) {
      const a = mobAnims[k];
      if (!a) continue;
      try {
        a.onfinish = null;
        a.oncancel = null;
        a.cancel();
      } catch (_) {}
    }
    mobAnims.length = 0;
    if (finalize) {
      for (let k = 0; k < sats.length; k++) {
        if (oi < 0 || k === oi) sats[k].dockBox = false;
        sats[k].op = 1;
        sats[k].el.style.contain = '';
        sats[k].el.style.opacity = '';
        sats[k].el.style.pointerEvents = '';
      }
    }
  }
  function mobSatTransform(s, cx, cy, w, h) {
    const rw = REST[s.i][2],
      rh = REST[s.i][3],
      bw = s.dockBox ? mobDockSide(s.i) : rw,
      bh = s.dockBox ? mobDockSide(s.i) : rh,
      sx = w / bw,
      sy = h / bh;
    return Math.abs(sx - 1) < 0.002 && Math.abs(sy - 1) < 0.002
      ? `translate3d(${(cx - bw / 2).toFixed(1)}px,${(cy - bh / 2).toFixed(1)}px,0)`
      : `translate3d(${(cx - bw / 2).toFixed(1)}px,${(cy - bh / 2).toFixed(1)}px,0) scale(${sx.toFixed(4)},${sy.toFixed(4)})`;
  }
  function mobFaceTransform(s, w, h) {
    const rw = REST[s.i][2],
      rh = REST[s.i][3],
      bw = s.dockBox ? mobDockSide(s.i) : rw,
      bh = s.dockBox ? mobDockSide(s.i) : rh,
      sx = w / bw,
      sy = h / bh;
    return Math.abs(sx - 1) >= 0.002 || Math.abs(sy - 1) >= 0.002
      ? `translate3d(-50%,-50%,0) scale(${(1 / Math.max(0.15, sx)).toFixed(4)},${(1 / Math.max(0.15, sy)).toFixed(4)})`
      : 'translate3d(-50%,-50%,0)';
  }
  function applyMobRealBox(s, cx, cy, w, h, pCard, zStr) {
    const st = s.el.style,
      wS = w.toFixed(1) + 'px',
      hS = h.toFixed(1) + 'px',
      p = clamp(pCard),
      rMin = Math.min(w, h) / 2,
      rBase = lerp(rMin, 44, Math.pow(p, 0.72)),
      rBl = lerp(rMin, 14, Math.pow(p, 0.85)),
      brS = `${rBase.toFixed(1)}px ${rBase.toFixed(1)}px ${rBase.toFixed(1)}px ${rBl.toFixed(1)}px`,
      trS = `translate3d(${(cx - w / 2).toFixed(1)}px,${(cy - h / 2).toFixed(1)}px,0)`;
    if (s._w !== wS) {
      s._w = wS;
      st.width = wS;
    }
    if (s._h !== hS) {
      s._h = hS;
      st.height = hS;
    }
    if (s._br !== brS) {
      s._br = brS;
      st.borderRadius = brS;
    }
    if (s._tr !== trS) {
      s._tr = trS;
      st.transform = trS;
    }
    if (s._z !== zStr) {
      s._z = zStr;
      st.zIndex = zStr;
    }
    s.cx = cx;
    s.cy = cy;
    s.w = w;
    s.h = h;
    s.e = p;
  }
  function applyMobSatStatic(s, cx, cy, w, h, eVal, mVal) {
    const rw = REST[s.i][2],
      rh = REST[s.i][3],
      S = mobDockSide(s.i),
      bw = s.dockBox ? S : rw,
      bh = s.dockBox ? S : rh,
      wS = bw.toFixed(1) + 'px',
      hS = bh.toFixed(1) + 'px',
      brS = s.dockBox ? '50%' : (Math.min(rw, rh) / 2).toFixed(1) + 'px',
      trS = mobSatTransform(s, cx, cy, w, h),
      st = s.el.style,
      zS = oi === s.i ? '3' : '1';
    if (s._w !== wS) {
      s._w = wS;
      st.width = wS;
    }
    if (s._h !== hS) {
      s._h = hS;
      st.height = hS;
    }
    if (s._br !== brS) {
      s._br = brS;
      st.borderRadius = brS;
    }
    if (s._tr !== trS) {
      s._tr = trS;
      st.transform = trS;
    }
    if (s._z !== zS) {
      s._z = zS;
      st.zIndex = zS;
    }
    const eQ = (Math.round(eVal * 50) / 50).toFixed(2),
      mQ = (Math.round(mVal * 50) / 50).toFixed(2),
      fst = s.face.style;
    if (s._e !== eQ) {
      s._e = eQ;
      fst.setProperty('--e', eQ);
    }
    if (s._m !== mQ) {
      s._m = mQ;
      fst.setProperty('--m', mQ);
    }
    const fTr = mobFaceTransform(s, w, h);
    if (s._fTr !== fTr) {
      s._fTr = fTr;
      fst.transform = fTr;
    }
    s.cx = cx;
    s.cy = cy;
    s.w = w;
    s.h = h;
    s.e = eVal;
    s.m = mVal;
    s.faceOp = clamp(1 - eVal * 3.2);
    s.ttOp = clamp(1 - mVal * 1.4);
    s.fsOp = 0.55 * clamp(1 - mVal * 1.4);
  }
  function applyMobHeader(pmVal) {
    const hubY = hubY0,
      avOpenY = Math.round(14 + Math.max(0, stageH - 636) * 0.05),
      avY = lerp(hubY, avOpenY, pmVal);
    state.avS = 104 - 56 * pmVal;
    state.avCX = (state.W / 2 - 52) * (1 - pmVal) + state.avS / 2;
    state.avCY = avY + state.avS / 2;
    const nl = lerp(state.W / 2, 62, pmVal),
      tx = -50 * (1 - pmVal),
      avTr = `translate3d(${((state.W / 2 - 52) * (1 - pmVal)).toFixed(1)}px,${avY.toFixed(1)}px,0) scale(${(state.avS / 104).toFixed(4)})`;
    if (_avW !== '104px') {
      _avW = '104px';
      av.style.width = '104px';
      av.style.height = '104px';
      av.style.transformOrigin = '0 0';
    }
    if (_avTr !== avTr) {
      _avTr = avTr;
      av.style.transform = avTr;
    }
    const baseFs = nmRefW * 1.04 > state.W - 36 ? (52 * (state.W - 36)) / (nmRefW * 1.04) : 52,
      openMax = state.W - 78,
      openFs = nmRefW * (24 / 52) * 1.04 > openMax ? (24 * openMax) / (nmRefW * (24 / 52) * 1.04) : 24,
      sc = lerp(1, openFs / baseFs, pmVal),
      nmFsS = baseFs.toFixed(1) + 'px',
      ny = lerp(hubY0 + 118, avOpenY + 12, pmVal),
      nmTr = `translate3d(${nl.toFixed(1)}px,${ny.toFixed(1)}px,0) translateX(${tx.toFixed(2)}%) scale(${sc.toFixed(4)})`;
    if (_nmFs !== nmFsS) {
      _nmFs = nmFsS;
      nm.style.fontSize = nmFsS;
    }
    if (_nmFw !== '800') {
      _nmFw = '800';
      nm.style.fontWeight = '800';
    }
    if (_nmTr !== nmTr) {
      _nmTr = nmTr;
      nm.style.transform = nmTr;
    }
    const fo = clamp(1 - pmVal * 2.4),
      wHalf = (state.W / 2).toFixed(1) + 'px',
      sbOp = (0.6 * fo).toFixed(3),
      ebOp = fo.toFixed(3),
      ebPe = fo > 0.5 ? 'auto' : 'none';
    if (_sbL !== wHalf) {
      _sbL = wHalf;
      sbt.style.left = wHalf;
    }
    if (_sbOp !== sbOp) {
      _sbOp = sbOp;
      sbt.style.opacity = sbOp;
    }
    if (_ebL !== wHalf) {
      _ebL = wHalf;
      ebtn.style.left = wHalf;
    }
    if (_ebOp !== ebOp) {
      _ebOp = ebOp;
      ebtn.style.opacity = ebOp;
    }
    if (_ebPe !== ebPe) {
      _ebPe = ebPe;
      ebtn.style.pointerEvents = ebPe;
    }
  }
  function snapshotMobTrack(tr, nowMs) {
    if (!tr) return;
    const s = sats[tr.idx];
    if (tr.phase !== undefined && !tr.useReal) {
      if (tr.phase === 'fadeOut' && nowMs - tr.startTs < tr.fadeDur) {
        const u1 = tr.fadeDur > 0 ? clamp((nowMs - tr.startTs) / tr.fadeDur) : 1,
          p1 = sampleBezier(MOB_CLOSE_BEZ[0], MOB_CLOSE_BEZ[1], MOB_CLOSE_BEZ[2], MOB_CLOSE_BEZ[3], u1);
        s.cx = tr.from.cx;
        s.cy = tr.from.cy;
        s.w = tr.from.w;
        s.h = tr.from.h;
        s.e = tr.from.e;
        s.m = tr.from.m;
        s.faceOp = tr.from.faceOp;
        s.ttOp = tr.from.ttOp;
        s.fsOp = tr.from.fsOp;
        s.op = lerp(tr.from.op, 0, p1);
      } else {
        const dockStart = tr.phase === 'dockIn' ? tr.dockStartTs : tr.startTs + tr.fadeDur,
          u2 = tr.dockDur > 0 ? clamp((nowMs - dockStart) / tr.dockDur) : 1,
          p2 = sampleBezier(MOB_DOCK_IN_BEZ[0], MOB_DOCK_IN_BEZ[1], MOB_DOCK_IN_BEZ[2], MOB_DOCK_IN_BEZ[3], u2);
        s.cx = tr.to.cx;
        s.cy = tr.to.cy;
        s.w = tr.to.w;
        s.h = tr.to.h;
        s.e = tr.to.e;
        s.m = tr.to.m;
        s.faceOp = tr.to.faceOp;
        s.ttOp = tr.to.ttOp;
        s.fsOp = tr.to.fsOp;
        s.op = lerp(0, 1, p2);
      }
      return;
    }
    const u = clamp((nowMs - tr.startTs - (tr.delay || 0)) / Math.max(1, tr.dur)),
      p = sampleBezier(tr.bez[0], tr.bez[1], tr.bez[2], tr.bez[3], u),
      uFace = tr.faceDur > 0 ? clamp((nowMs - tr.startTs - tr.faceDelay) / tr.faceDur) : 1,
      pFace = sampleBezier(0, 0, 0.58, 1, uFace),
      uTxt = tr.txtDur > 0 ? clamp((nowMs - tr.startTs - tr.txtDelay) / tr.txtDur) : 1,
      pTxt = sampleBezier(0, 0, 0.58, 1, uTxt),
      uSvg = tr.svgDur > 0 ? clamp((nowMs - tr.startTs) / tr.svgDur) : 1,
      pSvg = sampleBezier(tr.bez[0], tr.bez[1], tr.bez[2], tr.bez[3], uSvg);
    s.cx = lerp(tr.from.cx, tr.to.cx, p);
    s.cy = lerp(tr.from.cy, tr.to.cy, p);
    s.w = lerp(tr.from.w, tr.to.w, p);
    s.h = lerp(tr.from.h, tr.to.h, p);
    s.e = lerp(tr.from.e, tr.to.e, p);
    s.m = lerp(tr.from.m, tr.to.m, pSvg);
    s.faceOp = lerp(tr.from.faceOp, tr.to.faceOp, pFace);
    s.ttOp = lerp(tr.from.ttOp, tr.to.ttOp, pTxt);
    s.fsOp = lerp(tr.from.fsOp, tr.to.fsOp, pTxt);
    s.op = 1;
  }
  function snapshotMobLive(nowMs) {
    if (!mobMorph.active) return;
    snapshotMobTrack(mobMorph.activeTrack, nowMs);
    for (let k = 0; k < mobMorph.outs.length; k++) snapshotMobTrack(mobMorph.outs[k], nowMs);
    for (let k = 0; k < mobMorph.minis.length; k++) snapshotMobTrack(mobMorph.minis[k], nowMs);
    if (mobMorph.headerFrom && mobMorph.headerTo) {
      const uH = clamp((nowMs - mobMorph.startTs) / Math.max(1, mobMorph.headerDur)),
        pH = sampleBezier(mobMorph.headerBez[0], mobMorph.headerBez[1], mobMorph.headerBez[2], mobMorph.headerBez[3], uH);
      state.pm = lerp(mobMorph.headerFrom.pm, mobMorph.headerTo.pm, pH);
      applyMobHeader(state.pm);
    }
  }
  function pushMobFaceAnims(s, from, to, easing, faceDelay, faceDur, txtDelay, txtDur, svgDur) {
    if (reduce) return;
    if (typeof s.face.animate === 'function' && Math.abs(from.faceOp - to.faceOp) > 0.01) {
      mobAnims.push(
        s.face.animate([{ opacity: from.faceOp }, { opacity: to.faceOp }], {
          duration: faceDur,
          delay: faceDelay,
          easing: 'ease-out',
          fill: 'both'
        })
      );
    }
    if (s.ttEl && typeof s.ttEl.animate === 'function' && Math.abs(from.ttOp - to.ttOp) > 0.01) {
      mobAnims.push(
        s.ttEl.animate([{ opacity: from.ttOp }, { opacity: to.ttOp }], {
          duration: txtDur,
          delay: txtDelay,
          easing: 'ease-out',
          fill: 'both'
        })
      );
    }
    if (s.fsEl && typeof s.fsEl.animate === 'function' && Math.abs(from.fsOp - to.fsOp) > 0.01) {
      mobAnims.push(
        s.fsEl.animate([{ opacity: from.fsOp }, { opacity: to.fsOp }], {
          duration: txtDur,
          delay: txtDelay,
          easing: 'ease-out',
          fill: 'both'
        })
      );
    }
    if (s.svgEl && typeof s.svgEl.animate === 'function' && Math.abs(from.m - to.m) > 0.01) {
      const y0 = `translate3d(0,${(from.m * s.dy).toFixed(1)}px,0)`,
        y1 = `translate3d(0,${(to.m * s.dy).toFixed(1)}px,0)`;
      mobAnims.push(s.svgEl.animate([{ transform: y0 }, { transform: y1 }], { duration: svgDur, easing, fill: 'both' }));
    }
  }
  function finalizeMobMorph(tok) {
    if (!mobMorph.active || mobMorph.tok !== tok) return;
    const onDone = mobMorph.onDone,
      aTr = mobMorph.activeTrack,
      outs = mobMorph.outs.slice(),
      minis = mobMorph.minis.slice();
    mobMorph.active = false;
    mobMorph.tok++;
    mobMorph.activeTrack = null;
    mobMorph.outs.length = 0;
    mobMorph.minis.length = 0;
    mobMorph.activeFrom = null;
    mobMorph.activeTo = null;
    mobMorph.outFrom = null;
    mobMorph.outTo = null;
    mobMorph.activeIdx = -1;
    mobMorph.outIdx = -1;
    mobMorph.onDone = null;
    stage.classList.remove('mob-morph');
    if (aTr) {
      const s = sats[aTr.idx];
      s.dockBox = false;
      s.el.style.contain = '';
      applyMobRealBox(s, aTr.to.cx, aTr.to.cy, aTr.to.w, aTr.to.h, aTr.to.e, '3');
      const fst = s.face.style;
      s._e = '1.00';
      s._m = '0.00';
      s._fTr = 'translate3d(-50%,-50%,0)';
      fst.setProperty('--e', '1.00');
      fst.setProperty('--m', '0.00');
      fst.transform = 'translate3d(-50%,-50%,0)';
      fst.opacity = '';
      if (s.ttEl) s.ttEl.style.opacity = '';
      if (s.fsEl) s.fsEl.style.opacity = '';
      if (s.svgEl) s.svgEl.style.transform = '';
      s.m = 0;
      s.faceOp = 0;
      s.ttOp = 1;
      s.fsOp = 0.55;
    }
    for (let k = 0; k < outs.length; k++) {
      const tr = outs[k],
        s = sats[tr.idx],
        isDock = oi >= 0 && oi !== tr.idx;
      s.dockBox = isDock;
      s.el.style.contain = '';
      applyMobSatStatic(s, tr.to.cx, tr.to.cy, tr.to.w, tr.to.h, tr.to.e, tr.to.m);
      s.face.style.opacity = '';
      if (s.ttEl) s.ttEl.style.opacity = '';
      if (s.fsEl) s.fsEl.style.opacity = '';
      if (s.svgEl) s.svgEl.style.transform = '';
    }
    for (let k = 0; k < minis.length; k++) {
      const tr = minis[k],
        s = sats[tr.idx],
        isDock = oi >= 0 && oi !== tr.idx;
      s.dockBox = isDock;
      s.el.style.contain = '';
      applyMobSatStatic(s, tr.to.cx, tr.to.cy, tr.to.w, tr.to.h, tr.to.e, tr.to.m);
      s.face.style.opacity = '';
      if (s.ttEl) s.ttEl.style.opacity = '';
      if (s.fsEl) s.fsEl.style.opacity = '';
      if (s.svgEl) s.svgEl.style.transform = '';
    }
    for (let k = 0; k < sats.length; k++) {
      sats[k]._glPx = -9;
      sats[k].op = 1;
      sats[k].el.style.opacity = '';
      sats[k].el.style.pointerEvents = '';
    }
    for (let k = 0; k < otherRects.length; k++) otherRects[k]._glPx = -9;
    srDirty = true;
    if (mobMorph.headerTo) {
      state.pm = mobMorph.headerTo.pm;
      applyMobHeader(state.pm);
    }
    for (let k = 0; k < mobAnims.length; k++) {
      try {
        mobAnims[k].onfinish = null;
        mobAnims[k].oncancel = null;
        mobAnims[k].cancel();
      } catch (_) {}
    }
    mobAnims.length = 0;
    if (typeof onDone === 'function') onDone();
  }
  function isMobMorphAllDone(nowMs) {
    const aTr = mobMorph.activeTrack;
    if (aTr && clamp((nowMs - aTr.startTs - (aTr.delay || 0)) / Math.max(1, aTr.dur)) < 1) return false;
    for (let k = 0; k < mobMorph.outs.length; k++) {
      const tr = mobMorph.outs[k];
      if (tr.useReal) {
        if (clamp((nowMs - tr.startTs - (tr.delay || 0)) / Math.max(1, tr.dur)) < 1) return false;
      } else {
        if (tr.phase !== 'dockIn') return false;
        if (tr.dockDur > 0 && clamp((nowMs - tr.dockStartTs) / tr.dockDur) < 1) return false;
      }
    }
    for (let k = 0; k < mobMorph.minis.length; k++) {
      const tr = mobMorph.minis[k];
      if (clamp((nowMs - tr.startTs - (tr.delay || 0)) / Math.max(1, tr.dur)) < 1) return false;
    }
    if (mobMorph.headerFrom && mobMorph.headerTo && clamp((nowMs - mobMorph.startTs) / Math.max(1, mobMorph.headerDur)) < 1) {
      return false;
    }
    return true;
  }
  function enterMobOutPhase2(tr, tok, nowMs) {
    if (!tr || tr.phase2Started || !mobMorph.active || mobMorph.tok !== tok) return;
    tr.phase2Started = true;
    tr.phase = 'dockIn';
    if (tr.fadeAnim) {
      try {
        tr.fadeAnim.onfinish = null;
        tr.fadeAnim.oncancel = null;
        tr.fadeAnim.cancel();
      } catch (_) {}
      tr.fadeAnim = null;
    }
    const s = sats[tr.idx],
      st = s.el.style,
      fst = s.face.style,
      isDockTarget = oi >= 0 && oi !== tr.idx,
      rw = REST[tr.idx][2],
      rh = REST[tr.idx][3],
      bw = isDockTarget ? mobDockSide(tr.idx) : rw,
      bh = isDockTarget ? mobDockSide(tr.idx) : rh,
      wS = bw.toFixed(1) + 'px',
      hS = bh.toFixed(1) + 'px',
      brS = isDockTarget ? '50%' : (Math.min(bw, bh) / 2).toFixed(1) + 'px';
    s.dockBox = isDockTarget;
    if (s._w !== wS) {
      s._w = wS;
      st.width = wS;
    }
    if (s._h !== hS) {
      s._h = hS;
      st.height = hS;
    }
    if (s._br !== brS) {
      s._br = brS;
      st.borderRadius = brS;
    }
    if (s._z !== '1') {
      s._z = '1';
      st.zIndex = '1';
    }
    st.pointerEvents = '';
    const fTr = mobFaceTransform(s, tr.to.w, tr.to.h);
    s._e = '0.00';
    s._m = isDockTarget ? '1.00' : '0.00';
    s._fTr = fTr;
    fst.setProperty('--e', s._e);
    fst.setProperty('--m', s._m);
    fst.opacity = '1';
    fst.transform = fTr;
    if (s.ttEl) s.ttEl.style.opacity = isDockTarget ? '0' : '1';
    if (s.fsEl) s.fsEl.style.opacity = isDockTarget ? '0' : '0.55';
    if (s.svgEl) s.svgEl.style.transform = `translate3d(0,${(tr.to.m * s.dy).toFixed(1)}px,0)`;
    s.cx = tr.to.cx;
    s.cy = tr.to.cy;
    s.w = tr.to.w;
    s.h = tr.to.h;
    s.e = 0;
    s.m = tr.to.m;
    s.faceOp = 1;
    s.ttOp = tr.to.ttOp;
    s.fsOp = tr.to.fsOp;
    s.op = 0;
    const sc0 = isDockTarget ? 32 / Math.max(1, bw) : 0.78,
      emergeFromTr = `translate3d(${(tr.to.cx - bw / 2).toFixed(1)}px,${(tr.to.cy - bh / 2 + 10).toFixed(1)}px,0) scale(${sc0.toFixed(4)})`,
      emergeToTr = mobSatTransform(s, tr.to.cx, tr.to.cy, tr.to.w, tr.to.h);
    s._tr = emergeToTr;
    st.transform = emergeToTr;
    st.opacity = '1';
    tr.dockStartTs = nowMs;
    if (!reduce && typeof s.el.animate === 'function') {
      const a2 = s.el.animate(
        [
          { opacity: 0, transform: emergeFromTr },
          { opacity: 1, transform: emergeToTr }
        ],
        { duration: tr.dockDur, easing: MOB_DOCK_IN_EASE, fill: 'both' }
      );
      mobAnims.push(a2);
      tr.dockAnim = a2;
      a2.onfinish = () => {
        if (!mobMorph.active || mobMorph.tok !== tok) return;
        s.op = 1;
        if (isMobMorphAllDone(performance.now() + 4)) finalizeMobMorph(tok);
      };
    } else {
      s.op = 1;
      st.opacity = '';
    }
  }
  function stepMobMorph(nowMs) {
    if (!mobMorph.active) return;
    const tok = mobMorph.tok;
    let allDone = true;
    const aTr = mobMorph.activeTrack;
    let aCx = 0,
      aCy = 0,
      aW = 0,
      aH = 0,
      aE = 0;
    if (aTr) {
      const s = sats[aTr.idx],
        u = clamp((nowMs - aTr.startTs - (aTr.delay || 0)) / Math.max(1, aTr.dur)),
        p = sampleBezier(aTr.bez[0], aTr.bez[1], aTr.bez[2], aTr.bez[3], u);
      if (u < 1) allDone = false;
      aCx = lerp(aTr.from.cx, aTr.to.cx, p);
      aCy = lerp(aTr.from.cy, aTr.to.cy, p);
      aW = lerp(aTr.from.w, aTr.to.w, p);
      aH = lerp(aTr.from.h, aTr.to.h, p);
      aE = lerp(aTr.from.e, aTr.to.e, p);
      s.cx = aCx;
      s.cy = aCy;
      s.w = aW;
      s.h = aH;
      s.e = aE;
    }
    for (let k = 0; k < mobMorph.outs.length; k++) {
      const tr = mobMorph.outs[k],
        s = sats[tr.idx];
      if (tr.useReal) {
        const u = clamp((nowMs - tr.startTs - (tr.delay || 0)) / Math.max(1, tr.dur)),
          p = sampleBezier(tr.bez[0], tr.bez[1], tr.bez[2], tr.bez[3], u);
        if (u < 1) allDone = false;
        s.cx = lerp(tr.from.cx, tr.to.cx, p);
        s.cy = lerp(tr.from.cy, tr.to.cy, p);
        s.w = lerp(tr.from.w, tr.to.w, p);
        s.h = lerp(tr.from.h, tr.to.h, p);
        s.e = lerp(tr.from.e, tr.to.e, p);
      } else {
        if (tr.phase === 'fadeOut' && nowMs - tr.startTs >= tr.fadeDur) {
          enterMobOutPhase2(tr, tok, nowMs);
        }
        if (tr.phase === 'fadeOut') {
          allDone = false;
          const u1 = tr.fadeDur > 0 ? clamp((nowMs - tr.startTs) / tr.fadeDur) : 1,
            p1 = sampleBezier(MOB_CLOSE_BEZ[0], MOB_CLOSE_BEZ[1], MOB_CLOSE_BEZ[2], MOB_CLOSE_BEZ[3], u1);
          s.cx = tr.from.cx;
          s.cy = tr.from.cy;
          s.w = tr.from.w;
          s.h = tr.from.h;
          s.e = tr.from.e;
          s.op = lerp(tr.from.op, 0, p1);
        } else {
          const u2 = tr.dockDur > 0 ? clamp((nowMs - tr.dockStartTs) / tr.dockDur) : 1,
            p2 = sampleBezier(MOB_DOCK_IN_BEZ[0], MOB_DOCK_IN_BEZ[1], MOB_DOCK_IN_BEZ[2], MOB_DOCK_IN_BEZ[3], u2);
          if (u2 < 1) allDone = false;
          s.cx = tr.to.cx;
          s.cy = tr.to.cy;
          s.w = tr.to.w;
          s.h = tr.to.h;
          s.e = tr.to.e;
          s.m = tr.to.m;
          s.op = lerp(0, 1, p2);
        }
      }
    }
    for (let k = 0; k < mobMorph.minis.length; k++) {
      const tr = mobMorph.minis[k],
        s = sats[tr.idx],
        u = clamp((nowMs - tr.startTs - (tr.delay || 0)) / Math.max(1, tr.dur)),
        p = sampleBezier(tr.bez[0], tr.bez[1], tr.bez[2], tr.bez[3], u);
      if (u < 1) allDone = false;
      s.cx = lerp(tr.from.cx, tr.to.cx, p);
      s.cy = lerp(tr.from.cy, tr.to.cy, p);
      s.w = lerp(tr.from.w, tr.to.w, p);
      s.h = lerp(tr.from.h, tr.to.h, p);
      s.e = lerp(tr.from.e, tr.to.e, p);
      s.m = lerp(tr.from.m, tr.to.m, p);
    }
    if (MOB_MORPH_CADENCE_MS > 0 && nowMs - mobMorph.lastStepTs < MOB_MORPH_CADENCE_MS && !allDone) {
      return;
    }
    mobMorph.lastStepTs = nowMs;
    if (aTr) {
      applyMobRealBox(sats[aTr.idx], aCx, aCy, aW, aH, aE, aTr.zStr);
    }
    for (let k = 0; k < mobMorph.outs.length; k++) {
      const tr = mobMorph.outs[k];
      if (!tr.useReal) continue;
      const s = sats[tr.idx];
      applyMobRealBox(s, s.cx, s.cy, s.w, s.h, s.e, tr.zStr);
    }
    if (allDone) finalizeMobMorph(tok);
  }
  function startMobMorph(opts) {
    const { mode, activeIdx, prevIdx, prevOuts, fromSnaps, fromPm, toPm, nowMs, onDone } = opts;
    const isOpen = mode === 'open',
      dur = isOpen ? MOB_OPEN_DUR : MOB_CLOSE_DUR,
      bez = isOpen ? MOB_OPEN_BEZ : MOB_CLOSE_BEZ,
      easing = isOpen ? MOB_OPEN_EASE : MOB_CLOSE_EASE;
    const tok = ++mobMorph.tok;
    mobMorph.active = true;
    mobMorph.mode = mode;
    mobMorph.activeIdx = activeIdx;
    mobMorph.outIdx = prevIdx;
    mobMorph.startTs = nowMs;
    mobMorph.lastStepTs = 0;
    mobMorph.dur = dur;
    mobMorph.outDur = MOB_CLOSE_DUR;
    mobMorph.activeTrack = null;
    mobMorph.outs = [];
    mobMorph.minis = [];
    mobMorph.activeFrom = null;
    mobMorph.activeTo = null;
    mobMorph.outFrom = null;
    mobMorph.outTo = null;
    mobMorph.onDone = onDone || null;
    stage.classList.add('mob-morph');

    const prevAvTr = _avTr || av.style.transform,
      prevNmTr = _nmTr || nm.style.transform,
      prevSbOp = parseFloat(_sbOp || (fromPm > 0.5 ? '0' : '0.6')),
      prevEbOp = parseFloat(_ebOp || (fromPm > 0.5 ? '0' : '1'));
    mobMorph.headerFrom = { pm: fromPm };
    mobMorph.headerTo = { pm: toPm };
    mobMorph.headerDur = dur;
    mobMorph.headerBez = bez;
    mobMorph.fromAvFloat = lastAvFloat;
    state.pm = toPm;
    applyMobHeader(toPm);
    const toAvTr = _avTr,
      toNmTr = _nmTr,
      toSbOp = parseFloat(_sbOp || '0'),
      toEbOp = parseFloat(_ebOp || '0');
    state.pm = fromPm;
    const avOpenY0 = Math.round(14 + Math.max(0, stageH - 636) * 0.05);
    state.avS = 104 - 56 * state.pm;
    state.avCX = (state.W / 2 - 52) * (1 - state.pm) + state.avS / 2;
    state.avCY = lerp(hubY0, avOpenY0, state.pm) + (mobMorph.fromAvFloat || 0) + state.avS / 2;

    const outSet = new Set();
    if (prevIdx >= 0 && prevIdx !== activeIdx) outSet.add(prevIdx);
    if (prevOuts && prevOuts.length) {
      for (let k = 0; k < prevOuts.length; k++) {
        const idx = prevOuts[k];
        if (idx >= 0 && idx !== activeIdx) outSet.add(idx);
      }
    }

    let mainAnim = null,
      mainAnimDur = 0;
    const trackMain = (a, d) => {
      if (a && (!mainAnim || d > mainAnimDur)) {
        mainAnim = a;
        mainAnimDur = d;
      }
    };

    if (activeIdx >= 0) {
      const s = sats[activeIdx],
        f = fromSnaps[activeIdx],
        g = layout(s),
        isSwitch = prevIdx >= 0 && prevIdx !== activeIdx,
        aDelay = isSwitch ? MOB_SWITCH_IN_DELAY : 0,
        aDur = isSwitch ? MOB_SWITCH_IN_DUR : MOB_OPEN_DUR,
        zStr = prevIdx >= 0 ? '4' : '3';
      s.dockBox = false;
      s.op = 1;
      s.el.style.opacity = '';
      s.el.style.pointerEvents = '';
      s.vx = s.vy = s.vw = s.vh = 0;
      const fst = s.face.style;
      fst.opacity = '';
      if (s.ttEl) s.ttEl.style.opacity = '';
      if (s.fsEl) s.fsEl.style.opacity = '';
      if (s.svgEl) s.svgEl.style.transform = '';
      if (s._fTr !== 'translate3d(-50%,-50%,0)') {
        s._fTr = 'translate3d(-50%,-50%,0)';
        fst.transform = 'translate3d(-50%,-50%,0)';
      }
      const from = { cx: f.cx, cy: f.cy, w: f.w, h: f.h, e: f.e, m: f.m, faceOp: f.faceOp, ttOp: f.ttOp, fsOp: f.fsOp, op: 1 },
        to = { cx: g.cx, cy: g.cy, w: g.w, h: g.h, e: 1, m: f.m, faceOp: 0, ttOp: f.ttOp, fsOp: f.fsOp, op: 1 };
      mobMorph.activeFrom = from;
      mobMorph.activeTo = to;
      mobMorph.activeTrack = {
        idx: activeIdx,
        from,
        to,
        startTs: nowMs,
        delay: aDelay,
        dur: aDur,
        bez: MOB_OPEN_BEZ,
        zStr,
        faceDelay: aDelay,
        faceDur: 150,
        txtDelay: 0,
        txtDur: 0,
        svgDur: 0
      };
      s.el.style.contain = 'layout style paint';
      applyMobRealBox(s, from.cx, from.cy, from.w, from.h, from.e, zStr);
      pushMobFaceAnims(s, from, to, MOB_OPEN_EASE, aDelay, 150, 0, 0, 0);
    }

    outSet.forEach(oIdx => {
      const s = sats[oIdx],
        f = fromSnaps[oIdx],
        g = layout(s),
        useReal = activeIdx < 0 && oIdx === prevIdx,
        toM = oi >= 0 ? 1 : 0,
        toTt = oi >= 0 ? 0 : 1,
        toFs = oi >= 0 ? 0 : 0.55,
        zStr = useReal ? '3' : '2',
        txtDelay = oi >= 0 ? 0 : 140,
        txtDur = oi >= 0 ? (f.faceOp < 0.05 ? 120 : 240) : 240,
        svgDur = oi >= 0 && f.faceOp < 0.05 ? 160 : MOB_CLOSE_DUR;
      s.dockBox = false;
      s.vx = s.vy = s.vw = s.vh = 0;
      const fst = s.face.style;
      const from = { cx: f.cx, cy: f.cy, w: f.w, h: f.h, e: f.e, m: f.m, faceOp: f.faceOp, ttOp: f.ttOp, fsOp: f.fsOp, op: f.op ?? 1 },
        to = { cx: g.cx, cy: g.cy, w: g.w, h: g.h, e: 0, m: toM, faceOp: 1, ttOp: toTt, fsOp: toFs, op: 1 };
      if (oIdx === prevIdx) {
        mobMorph.outFrom = from;
        mobMorph.outTo = to;
      }
      s.el.style.contain = 'layout style paint';
      if (useReal) {
        s.op = 1;
        s.el.style.opacity = '';
        s.el.style.pointerEvents = '';
        fst.opacity = '';
        if (s.ttEl) s.ttEl.style.opacity = '';
        if (s.fsEl) s.fsEl.style.opacity = '';
        if (s.svgEl) s.svgEl.style.transform = '';
        mobMorph.outs.push({
          idx: oIdx,
          useReal: true,
          from,
          to,
          startTs: nowMs,
          dur: MOB_CLOSE_DUR,
          bez: MOB_CLOSE_BEZ,
          zStr,
          faceDelay: 180,
          faceDur: 220,
          txtDelay,
          txtDur,
          svgDur
        });
        if (s._fTr !== 'translate3d(-50%,-50%,0)') {
          s._fTr = 'translate3d(-50%,-50%,0)';
          fst.transform = 'translate3d(-50%,-50%,0)';
        }
        applyMobRealBox(s, from.cx, from.cy, from.w, from.h, from.e, zStr);
        pushMobFaceAnims(s, from, to, MOB_CLOSE_EASE, 180, 220, txtDelay, txtDur, svgDur);
      } else {
        const fadeDur = from.op <= 0.02 ? 0 : MOB_SWITCH_OUT_DUR,
          dockDur = MOB_SWITCH_DOCK_DUR,
          tr = {
            idx: oIdx,
            useReal: false,
            from,
            to,
            startTs: nowMs,
            phase: 'fadeOut',
            fadeDur,
            dockDur,
            dur: fadeDur + dockDur,
            phase2Started: false,
            dockStartTs: nowMs + fadeDur,
            fadeAnim: null,
            dockAnim: null,
            bez: MOB_CLOSE_BEZ,
            zStr,
            faceDelay: 0,
            faceDur: 0,
            txtDelay: 0,
            txtDur: 0,
            svgDur: 0
          };
        mobMorph.outs.push(tr);
        s.el.style.pointerEvents = 'none';
        applyMobRealBox(s, from.cx, from.cy, from.w, from.h, from.e, zStr);
        s.op = from.op;
        if (fadeDur === 0) {
          s.el.style.opacity = '0';
          enterMobOutPhase2(tr, tok, nowMs);
        } else {
          const fromTr = `translate3d(${(from.cx - from.w / 2).toFixed(1)}px,${(from.cy - from.h / 2).toFixed(1)}px,0) scale(1)`,
            recedeTr = `translate3d(${(from.cx - from.w / 2).toFixed(1)}px,${(from.cy - from.h / 2 - 14).toFixed(1)}px,0) scale(0.93)`;
          s._tr = recedeTr;
          s.el.style.opacity = '0';
          if (!reduce && typeof s.el.animate === 'function') {
            const a1 = s.el.animate(
              [
                { opacity: from.op, transform: fromTr },
                { opacity: 0, transform: recedeTr }
              ],
              { duration: tr.fadeDur, easing: MOB_CLOSE_EASE, fill: 'both' }
            );
            mobAnims.push(a1);
            tr.fadeAnim = a1;
            a1.onfinish = () => enterMobOutPhase2(tr, tok, performance.now());
          } else {
            enterMobOutPhase2(tr, tok, nowMs);
          }
        }
      }
    });

    for (let k = 0; k < sats.length; k++) {
      if (k === activeIdx || outSet.has(k)) continue;
      const s = sats[k],
        f = fromSnaps[k],
        g = layout(s),
        S = mobDockSide(k),
        toM = oi >= 0 ? 1 : 0,
        toTt = oi >= 0 ? 0 : 1,
        toFs = oi >= 0 ? 0 : 0.55,
        txtDelay = oi >= 0 ? 0 : 140,
        txtDur = 240;
      s.dockBox = true;
      s.op = 1;
      s.el.style.opacity = '';
      s.el.style.pointerEvents = '';
      s.face.style.opacity = '';
      if (s.ttEl) s.ttEl.style.opacity = '';
      if (s.fsEl) s.fsEl.style.opacity = '';
      if (s.svgEl) s.svgEl.style.transform = '';
      s.vx = s.vy = s.vw = s.vh = 0;
      s.el.style.contain = 'layout style paint';
      const from = { cx: f.cx, cy: f.cy, w: f.w, h: f.h, e: f.e, m: f.m, faceOp: f.faceOp, ttOp: f.ttOp, fsOp: f.fsOp },
        to = { cx: g.cx, cy: g.cy, w: g.w, h: g.h, e: 0, m: toM, faceOp: 1, ttOp: toTt, fsOp: toFs };
      mobMorph.minis.push({
        idx: k,
        from,
        to,
        startTs: nowMs,
        dur,
        bez,
        zStr: '1',
        faceDelay: 0,
        faceDur: dur,
        txtDelay,
        txtDur,
        svgDur: dur
      });
      const st = s.el.style,
        wS = S.toFixed(1) + 'px',
        fromTr = mobSatTransform(s, from.cx, from.cy, from.w, from.h),
        toTr = mobSatTransform(s, to.cx, to.cy, to.w, to.h),
        toFaceTr = mobFaceTransform(s, to.w, to.h);
      if (s._w !== wS) {
        s._w = wS;
        st.width = wS;
      }
      if (s._h !== wS) {
        s._h = wS;
        st.height = wS;
      }
      if (s._br !== '50%') {
        s._br = '50%';
        st.borderRadius = '50%';
      }
      if (s._z !== '1') {
        s._z = '1';
        st.zIndex = '1';
      }
      s._tr = toTr;
      st.transform = toTr;
      s._fTr = toFaceTr;
      s.face.style.transform = toFaceTr;
      if (!reduce && typeof s.el.animate === 'function' && fromTr !== toTr) {
        const a = s.el.animate([{ transform: fromTr }, { transform: toTr }], { duration: dur, easing, fill: 'both' });
        mobAnims.push(a);
        trackMain(a, dur);
      }
      if (!reduce && typeof s.face.animate === 'function' && (Math.abs(from.w - to.w) > 0.2 || Math.abs(from.h - to.h) > 0.2)) {
        const fFrames = [0, 0.25, 0.5, 0.75, 1].map(o => {
          const fw = Math.max(8, lerp(from.w, to.w, o)),
            fh = Math.max(8, lerp(from.h, to.h, o));
          return { transform: `translate3d(-50%,-50%,0) scale(${(S / fw).toFixed(4)},${(S / fh).toFixed(4)})` };
        });
        mobAnims.push(s.face.animate(fFrames, { duration: dur, easing, fill: 'both' }));
      }
      pushMobFaceAnims(s, from, to, easing, 0, dur, txtDelay, txtDur, dur);
    }

    if (!reduce && typeof av.animate === 'function' && prevAvTr && prevAvTr !== toAvTr) {
      const a = av.animate([{ transform: prevAvTr }, { transform: toAvTr }], { duration: dur, easing, fill: 'both' });
      mobAnims.push(a);
      trackMain(a, dur);
    }
    if (!reduce && typeof nm.animate === 'function' && prevNmTr && prevNmTr !== toNmTr) {
      mobAnims.push(nm.animate([{ transform: prevNmTr }, { transform: toNmTr }], { duration: dur, easing, fill: 'both' }));
    }
    if (!reduce && typeof sbt.animate === 'function' && Math.abs(prevSbOp - toSbOp) > 0.01) {
      mobAnims.push(sbt.animate([{ opacity: prevSbOp }, { opacity: toSbOp }], { duration: Math.round(dur * 0.6), easing, fill: 'both' }));
    }
    if (!reduce && typeof ebtn.animate === 'function' && Math.abs(prevEbOp - toEbOp) > 0.01) {
      mobAnims.push(ebtn.animate([{ opacity: prevEbOp }, { opacity: toEbOp }], { duration: Math.round(dur * 0.6), easing, fill: 'both' }));
    }
    if (reduce) {
      finalizeMobMorph(tok);
      return;
    }
    if (mainAnim) {
      mainAnim.onfinish = () => {
        if (tok !== mobMorph.tok) return;
        if (isMobMorphAllDone(performance.now() + 4)) finalizeMobMorph(tok);
      };
    }
  }

  function openZ(i) {
    if (oi === i) return;
    const prevIdx = oi;
    const prev = oi >= 0 ? sats[oi].el : null;
    if (prevIdx === 0 && state.settings && state.settings.closeTiltInfo) state.settings.closeTiltInfo(true);
    if (isMob) {
      const nowMs = performance.now();
      if (mobMorph.active) snapshotMobLive(nowMs);
      const prevOuts = mobMorph.outs.map(o => o.idx);
      const fromSnaps = sats.map(s => {
        if (!s.ready) {
          const g = layout(s);
          s.cx = g.cx;
          s.cy = g.cy;
          s.w = g.w;
          s.h = g.h;
          s.ready = true;
        }
        return { cx: s.cx, cy: s.cy, w: s.w, h: s.h, e: s.e, m: s.m, faceOp: s.faceOp, ttOp: s.ttOp, fsOp: s.fsOp, op: s.op ?? 1 };
      });
      const fromPm = state.pm;
      cancelMobAnims(false);
      sats[i].el.classList.remove('closing');
      sats[i].fz = false;
      sats[i].bd.style.transform = '';
      if (editOpen) setEdit(false);
      oi = i;
      lastActiveSat = i;
      if (typeof PIQPerf !== 'undefined' && PIQPerf.beginExpand) {
        PIQPerf.beginExpand('you', MOB_OPEN_DUR + 40);
      }
      stage.classList.add('has-open');
      sats.forEach(s => {
        const on = s.i === i;
        s.el.classList.toggle('open', on);
        s.face.inert = on;
        s.bd.inert = !on;
        s.face.setAttribute('aria-expanded', on);
        if (on) {
          const scEl = s.bd.querySelector('.sc');
          if (scEl && scEl.scrollTop !== 0) scEl.scrollTop = 0;
        }
      });
      if (prev && prev !== sats[i].el) fadeOut(prev);
      const s = sats[i],
        sr = state.sr || stage.getBoundingClientRect();
      if (core.glassLightPrime) core.glassLightPrime(s.el);
      setGlassLight(s.el, state.W * 0.35, 86, NaN, state.W, PNH);
      if (typeof PIQPerf !== 'undefined' && PIQPerf.setOcclusion && sr) {
        PIQPerf.setOcclusion('you', sr.left, sr.top + PTOP, sr.left + state.W, sr.top + PTOP + PNH);
      }
      wave(sr.left + fromSnaps[i].cx, sr.top + fromSnaps[i].cy);
      core.buzz(10);
      fxT = -9;
      startMobMorph({
        mode: 'open',
        activeIdx: i,
        prevIdx,
        prevOuts,
        fromSnaps,
        fromPm,
        toPm: 1,
        nowMs,
        onDone: () => {
          if (typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) PIQPerf.endExpand('you');
        }
      });
      queueMicrotask(() => {
        if (oi !== i) return;
        if (i === 1) {
          state.ST = core.api.settings().data;
          state.settings.paintSettings(false);
        }
        if (i === 2 && state.transfer.refreshSnapshots) state.transfer.refreshSnapshots();
        if (i === 3) syncVaultZone();
      });
      return;
    }
    sats[i].el.classList.remove('closing');
    sats[i].fz = false;
    sats[i].bd.style.transform = '';
    if (editOpen) setEdit(false);
    oi = i;
    lastActiveSat = i;
    stage.classList.add('has-open');
    sats.forEach(s => {
      const on = s.i === i;
      s.el.classList.toggle('open', on);
      s.face.inert = on;
      s.bd.inert = !on;
      s.face.setAttribute('aria-expanded', on);
      if (on) s.bd.querySelector('.sc').scrollTop = 0;
    });
    if (prev && prev !== sats[i].el) fadeOut(prev);
    const s = sats[i],
      sr = stage.getBoundingClientRect();
    if (core.glassLightPrime) core.glassLightPrime(s.el);
    setGlassLight(s.el, state.W * 0.35, 86, 0, state.W, PNH);
    wave(sr.left + s.cx, sr.top + s.cy);
    pulseAt(sr.left + s.cx, sr.top + s.cy, 1);
    core.buzz(10);
    morphStart();
    if (i === 1) {
      state.ST = core.api.settings().data;
      state.settings.paintSettings(false);
    }
    if (i === 2 && state.transfer.refreshSnapshots) state.transfer.refreshSnapshots();
    if (i === 3) syncVaultZone();
  }
  function closeZ() {
    if (oi < 0) return;
    if (oi === 0 && state.settings && state.settings.closeTiltInfo) state.settings.closeTiltInfo(true);
    const s = sats[oi];
    if (isMob) {
      const nowMs = performance.now();
      if (mobMorph.active) snapshotMobLive(nowMs);
      const prevOuts = mobMorph.outs.map(o => o.idx);
      const closingIdx = oi;
      const fromSnaps = sats.map(t => ({
        cx: t.cx,
        cy: t.cy,
        w: t.w,
        h: t.h,
        e: t.e,
        m: t.m,
        faceOp: t.faceOp,
        ttOp: t.ttOp,
        fsOp: t.fsOp,
        op: t.op ?? 1
      }));
      const fromPm = state.pm;
      cancelMobAnims(false);
      lastActiveSat = closingIdx;
      oi = -1;
      if (typeof PIQPerf !== 'undefined' && PIQPerf.beginExpand) {
        PIQPerf.beginExpand('you', MOB_CLOSE_DUR + 40);
      }
      stage.classList.remove('has-open');
      sats.forEach(t => {
        t.el.classList.remove('open');
        t.face.inert = false;
        t.bd.inert = true;
        t.face.setAttribute('aria-expanded', false);
      });
      const sr = state.sr || stage.getBoundingClientRect();
      wave(sr.left + state.avCX, sr.top + state.avCY);
      fadeOut(s.el);
      startMobMorph({
        mode: 'close',
        activeIdx: -1,
        prevIdx: closingIdx,
        prevOuts,
        fromSnaps,
        fromPm,
        toPm: 0,
        nowMs,
        onDone: () => {
          if (typeof PIQPerf !== 'undefined') {
            if (PIQPerf.clearOcclusion) PIQPerf.clearOcclusion('you');
            if (PIQPerf.endExpand) PIQPerf.endExpand('you');
          }
        }
      });
      return;
    }
    const sr = stage.getBoundingClientRect();
    lastActiveSat = s.i;
    oi = -1;
    stage.classList.remove('has-open');
    sats.forEach(t => {
      t.el.classList.remove('open');
      t.face.inert = false;
      t.bd.inert = true;
      t.face.setAttribute('aria-expanded', false);
    });
    pulseAt(sr.left + state.W / 2, sr.top + state.avCY, 0.8);
    wave(sr.left + state.avCX, sr.top + state.avCY);
    fadeOut(s.el);
    morphStart();
  }
  sats.forEach(s => {
    s.face.onclick = () => openZ(s.i);
    s.el.querySelector('.x').onclick = closeZ;
  });
  stage.addEventListener('click', e => {
    if (e.target === stage || e.target.id === 'pf') closeZ();
  });
  addEventListener('keydown', e => {
    if (e.key === 'Escape') state.dS ? state.dialog.closeDlg() : closeZ();
  });

  // ---------- profile + avatar sigil
  const hash = s => {
    let h = 7;
    for (const c of s) h = (h * 31 + c.charCodeAt(0)) % 100003;
    return h;
  };
  function setEdit(on) {
    editOpen = on;
    flick(ebtn, on ? t('ui.cancel') : t('you.edit'));
    ebtn.setAttribute('aria-expanded', on ? 'true' : 'false');
    if (on) {
      if (state.intro < 2) state.intro = 2;
      if (oi >= 0) closeZ();
      nin.value = prof.name || '';
      if (bday) bday.value = prof.birthday || '';
      if (wkg) wkg.value = prof.weightKg != null ? String(prof.weightKg) : '';
      syncBdayEmpty();
      count();
      preview();
      computeEditClearance();
      if (isMob) {
        clearTimeout(stHT);
        ed.style.height = edRealH + 'px';
        ed.classList.toggle('open', true);
        stage.classList.toggle('ed-on', true);
        stage.style.height = stageH + edPush + 'px';
        _stH = stageH + edPush + 'px';
      }
      setTimeout(() => {
        if (editOpen) nin.focus({ preventScroll: true });
      }, isMob ? 260 : 520);
    } else {
      if (isMob) {
        clearTimeout(stHT);
        ed.classList.toggle('open', false);
        stage.classList.toggle('ed-on', false);
        stHT = setTimeout(() => {
          if (!editOpen) {
            ed.style.height = '';
            stage.style.height = stageH + 'px';
            _stH = stageH + 'px';
          }
        }, 760);
      }
      try {
        nin.blur();
        bday && bday.blur();
        wkg && wkg.blur();
      } catch (_) {}
      nin.value = prof.name || '';
      if (bday) bday.value = prof.birthday || '';
      if (wkg) wkg.value = prof.weightKg != null ? String(prof.weightKg) : '';
      syncBdayEmpty();
      count();
      preview();
      if (customSeed != null && prof.name) {
        state.avSeed = customSeed;
        avDef = false;
      } else {
        state.avSeed = prof.name ? hash(prof.name) : 0;
        avDef = !prof.name;
      }
    }
  }
  ebtn.onclick = () => setEdit(!editOpen);
  const count = () => {
    const len = Array.from(nin.value || '').length;
    ncnt.textContent = `${len} / 24`;
    ncnt.classList.toggle('hot', len >= 22);
  };
  function preview() {
    const typed = editOpen ? nin.value.trim() : '';
    flick(nm, typed || prof.name || t('you.noname'));
    nmDirty = true;
  }
  function reseed() {
    if (!avDef) state.avSeed = hash(nin.value);
    state.avForm = 0;
  }
  nin.oninput = () => {
    count();
    preview();
    avDef = !nin.value.trim();
    reseed();
  };
  $('#rav').onclick = () => {
    avDef = false;
    state.avSeed = ((Math.imul((state.avSeed || hash(nin.value || 'star')) >>> 0, 1103515245) + 12345) >>> 0) % 100003 || 17;
    state.avForm = 0;
    const r = av.getBoundingClientRect();
    wave(r.left + r.width / 2, r.top + r.height / 2);
    core.buzz(8);
  };
  async function doSave(payload) {
    const r = await core.api.auth.updateProfile(payload);
    if (!r || !r.ok) {
      flick(ncnt, (r && r.message) || core.errors.text('INTERNAL_ERROR'));
      return;
    }
    customSeed = !avDef && payload.nickname ? state.avSeed : null;
    setEdit(false);
    const b = av.getBoundingClientRect();
    wave(b.left + b.width / 2, b.top + b.height / 2);
    pulseAt(b.left + b.width / 2, b.top + b.height / 2, 1.2);
    core.buzz(12);
  }
  function validBday(raw) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(raw)) return false;
    const [yy, mm, dd] = raw.split('-').map(Number),
      d = new Date(Date.UTC(yy, mm - 1, dd));
    return d.getUTCFullYear() === yy && d.getUTCMonth() === mm - 1 && d.getUTCDate() === dd;
  }
  $('#sav').onclick = async () => {
    const name = nin.value.trim(),
      rawBday = bday ? (bday.value || '').trim() : '',
      rawWkg = wkg ? (wkg.value || '').trim() : '';
    let birthdayVal = null,
      weightVal = null;
    if (rawBday) {
      if (!validBday(rawBday)) {
        flick(ncnt, t('you.bdayErr'));
        return;
      }
      birthdayVal = rawBday;
    }
    if (rawWkg) {
      const w = Number(rawWkg);
      if (!Number.isFinite(w) || w < 20 || w > 300) {
        flick(ncnt, t('you.weightErr'));
        return;
      }
      weightVal = Math.round(w * 10) / 10;
    }
    if (!name && prof.name) {
      state.dialog.showDlg({
        origin: pos($('#sav')),
        step: '',
        title: t('you.confirmEmptyTitle'),
        text: t('you.confirmEmptyText'),
        ok: t('you.confirmEmptyOk'),
        no: t('ui.cancel'),
        K: { title: 'you.confirmEmptyTitle', text: 'you.confirmEmptyText', ok: 'you.confirmEmptyOk', no: 'ui.cancel' },
        onOk: () => ({
          ok: true,
          after: () =>
            doSave({
              nickname: '',
              birthday: birthdayVal,
              weightKg: weightVal
            })
        })
      });
      return;
    }
    if (!name) {
      flick(ncnt, t('you.nickPh'));
      return;
    }
    await doSave({
      nickname: name,
      birthday: birthdayVal,
      weightKg: weightVal
    });
  };
  av.onclick = () => {
    const r = av.getBoundingClientRect();
    wave(r.left + r.width / 2, r.top + r.height / 2);
    pulseAt(r.left + r.width / 2, r.top + r.height / 2, 1);
  };

  const TAU = Math.PI * 2,
    fmtH = h =>
      core.i18n.locale() === 'en'
        ? `${h % 12 || 12}:00 ${h < 12 ? 'AM' : 'PM'}`
        : `${String(h % 24).padStart(2, '0')}:00`,
    pl = (n, w) =>
      plw(n, w === 'cycle' ? 'ui.cycle' : w === 'daily record' ? 'you.wDRec' : w === 'prediction' ? 'you.wPred' : 'ui.record'),
    esc = s => String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  const pos = el => {
    const r = el.getBoundingClientRect();
    return { x: r.left + r.width / 2, y: r.top + r.height / 2, el };
  };

  state.root = root;
  state.isMob = isMob;
  state.stage = stage;
  state.sats = sats;
  state.reduce = reduce;
  state.ik = ik;
  state.ib = ib;
  state.sp = sp;
  state.gauss = gauss;
  state.clamp = clamp;
  state.lerp = lerp;
  state.wave = wave;
  state.pulseAt = pulseAt;
  state.say = say;
  state.setState = setState;
  state.pos = pos;
  state.TAU = TAU;
  state.fmtH = fmtH;
  state.pl = pl;
  state.esc = esc;
  state.syncDB = syncDB;
  state.stamp = stamp;
  state.avc = avc;
  state.avx = avx;
  state.rnd = rnd;
  state.mq = mq;
  state.$ = $;
  state.$$ = $$;
  state.requestAnimationFrame = requestAnimationFrame;

  // ---------- Zone 05 About: dynamic version from core.platform / app.info + read-only licenses viewer
  const aver = $('#aver'),
    avlab = $('#avlab'),
    licBtn = PG.querySelector('#lic-btn'),
    licSheet = PG.querySelector('#lic-sheet'),
    licClose = PG.querySelector('#lic-close'),
    licBody = PG.querySelector('#lic-body');
  let licReqTok = 0;

  function closeLicenses() {
    licReqTok++;
    if (licBtn) licBtn.setAttribute('aria-expanded', 'false');
    if (licSheet) {
      licSheet.hidden = true;
      licSheet.inert = true;
      licSheet.setAttribute('aria-hidden', 'true');
    }
    if (licBody) licBody.textContent = '';
    if (typeof core.syncBackIntercept === 'function') core.syncBackIntercept();
  }

  async function openLicenses() {
    if (!licSheet || !licBody) return;
    const reqTok = ++licReqTok;
    const isValid =
      core._data && typeof core._data.captureAuthGuard === 'function'
        ? core._data.captureAuthGuard()
        : () => !!(core.api && core.api.auth && core.api.auth.state().authed);
    licBody.textContent = t('you.licLoading');
    licSheet.hidden = false;
    licSheet.inert = false;
    licSheet.setAttribute('aria-hidden', 'false');
    if (licBtn) licBtn.setAttribute('aria-expanded', 'true');
    if (typeof core.syncBackIntercept === 'function') core.syncBackIntercept();
    try {
      (licClose || licBody).focus && (licClose || licBody).focus({ preventScroll: true });
    } catch (_) {}
    try {
      const bridge = core.bridge || (typeof PIQCore !== 'undefined' ? PIQCore : null);
      if (!bridge || typeof bridge.invoke !== 'function') {
        if (reqTok === licReqTok && isValid()) licBody.textContent = t('you.licLoadFail');
        return;
      }
      const res = await bridge.invoke('app.licenses', {});
      if (reqTok !== licReqTok || !isValid()) return;
      const txt = res && res.ok && res.result && typeof res.result.text === 'string' ? res.result.text : '';
      licBody.textContent = txt.trim() ? txt : t('you.licLoadFail');
    } catch (_) {
      if (reqTok === licReqTok && isValid()) licBody.textContent = t('you.licLoadFail');
    }
  }

  if (licBtn) {
    licBtn.onclick = () => {
      openLicenses();
      core.buzz(6);
    };
  }
  if (licClose) {
    licClose.onclick = () => {
      closeLicenses();
      core.buzz(4);
      try {
        licBtn && licBtn.focus && licBtn.focus({ preventScroll: true });
      } catch (_) {}
    };
  }
  if (licSheet) {
    licSheet.addEventListener('click', e => {
      if (e.target === licSheet) closeLicenses();
    });
    licSheet.addEventListener('keydown', e => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        closeLicenses();
        try {
          licBtn && licBtn.focus && licBtn.focus({ preventScroll: true });
        } catch (_) {}
      }
    });
  }

  function paintVersion() {
    const pv = core.platform && typeof core.platform.versionName === 'function' ? core.platform.versionName() : '';
    const raw = pv || (typeof core.api._version === 'string' && core.api._version ? core.api._version : '');
    const v = String(raw || '').split('+')[0].trim();
    aver.textContent = v || '—';
    avlab.textContent = v ? t('you.version') : t('you.versionNA');
  }
  function refresh() {
    syncDB();
    stamp();
    if (!editOpen) {
      if (bday) bday.value = prof.birthday || '';
      syncBdayEmpty();
      if (customSeed != null && prof.name) {
        state.avSeed = customSeed;
        avDef = false;
      } else {
        customSeed = null;
        state.avSeed = prof.name ? hash(prof.name) : 0;
        avDef = !prof.name;
      }
    }
    preview();
    state.ST = core.api.settings().data;
    state.settings.paintSettings(false);
    paintVersion();
    syncVaultZone();
    if (state.transfer.refreshSnapshots) state.transfer.refreshSnapshots();
    srDirty = true;
    nmDirty = true;
    skyOnce = true;
  }
  core.on('model', () => {
    if (core.isCur(PGID)) refresh();
    else syncVaultZone();
  });
  core.on('profile', () => {
    if (!editOpen) {
      if (bday) bday.value = prof.birthday || '';
      syncBdayEmpty();
      if (customSeed != null && prof.name) {
        state.avSeed = customSeed;
        avDef = false;
      } else {
        customSeed = null;
        state.avSeed = prof.name ? hash(prof.name) : 0;
        avDef = !prof.name;
      }
    }
    preview();
  });

  const settings = YouSettings(core, PG, state);
  state.settings = settings;
  const transfer = YouTransfer(core, PG, state);
  state.transfer = transfer;
  const dialog = YouDialog(core, PG, state);
  state.dialog = dialog;

  // ---------- Zone 04 Vault & Window close behaviour
  const al = $('#al'),
    closeActRow = $('#close-act-row'),
    caExit = $('#ca-exit'),
    caTray = $('#ca-tray');

  function setNoPassUI(on) {
    al.setAttribute('aria-checked', on ? 'true' : 'false');
    al.dataset.stateLbl = on ? t('you.stateOn') : t('you.stateOff');
    const p = pos(al.querySelector('.tk2'));
    wave(p.x, p.y);
  }

  function syncCloseAction() {
    if (!closeActRow) return;
    const supported = !!(core.platform && core.platform.has('supportsTray'));
    closeActRow.hidden = !supported;
    if (!supported) return;
    const act = core.api.devicePrefs().windowCloseAction === 'tray' ? 'tray' : 'exit';
    if (caExit) caExit.setAttribute('aria-checked', act === 'exit' ? 'true' : 'false');
    if (caTray) caTray.setAttribute('aria-checked', act === 'tray' ? 'true' : 'false');
  }

  function syncVaultZone() {
    const on = !!core.api.auth.state().noPassphraseEnabled;
    al.setAttribute('aria-checked', on ? 'true' : 'false');
    al.dataset.stateLbl = on ? t('you.stateOn') : t('you.stateOff');
    syncCloseAction();
  }

  async function pickCloseAction(act, btn) {
    const prev = core.api.devicePrefs().windowCloseAction === 'tray' ? 'tray' : 'exit';
    if (caExit) caExit.setAttribute('aria-checked', act === 'exit' ? 'true' : 'false');
    if (caTray) caTray.setAttribute('aria-checked', act === 'tray' ? 'true' : 'false');
    const p = pos(btn);
    wave(p.x, p.y);
    pulseAt(p.x, p.y, 0.6);
    core.buzz(6);
    const r = await core.api.prefs.setDevice({ windowCloseAction: act });
    if (!r || !r.ok) {
      if (caExit) caExit.setAttribute('aria-checked', prev === 'exit' ? 'true' : 'false');
      if (caTray) caTray.setAttribute('aria-checked', prev === 'tray' ? 'true' : 'false');
      say('#prs', (r && r.message) || t('you.saveSetFail'));
    } else {
      say('#prs', '');
    }
  }
  if (caExit) caExit.onclick = () => pickCloseAction('exit', caExit);
  if (caTray) caTray.onclick = () => pickCloseAction('tray', caTray);

  const needPw = r => {
    if (r && r.code === 'WRONG_PASSPHRASE') return t('you.wrongPw2');
    if (r && r.status === 422) return r.message || t('you.needPw');
    return (r && r.message) || core.errors.text('INTERNAL_ERROR');
  };

  // Dual-step no-passphrase enable / immediate disable
  al.onclick = async () => {
    if (al.getAttribute('aria-checked') === 'true') {
      const r = await core.api.auth.disableNoPassphrase();
      if (!r || !r.ok) {
        say('#prs', (r && r.message) || core.errors.text('INTERNAL_ERROR'));
        return;
      }
      setNoPassUI(false);
      core.buzz(6);
      say('#prs', t('you.prsCleared'));
      return;
    }

    const og = pos(al);
    let typedAck = '';
    state.dialog.showDlg({
      origin: og,
      step: t('you.dKeepStep'),
      title: t('noPass.title'),
      text: t('noPass.step1Body'),
      riskPhrase: t('noPass.riskPhrase'),
      riskPh: '',
      riskCheck: t('noPass.subtitle'),
      ok: t('you.cpNext'),
      no: t('ui.cancel'),
      K: {
        step: 'you.dKeepStep',
        title: 'noPass.title',
        text: 'noPass.step1Body',
        riskPhrase: 'noPass.riskPhrase',
        riskPh: null,
        riskCheck: 'noPass.subtitle',
        ok: 'you.cpNext',
        no: 'ui.cancel'
      },
      onOk: res => {
        const val = res && typeof res.phrase === 'string' ? res.phrase.trim() : '';
        if (val !== t('noPass.riskPhrase') || !res || !res.checked) {
          return { ok: false, message: t('error.RISK_ACK_REQUIRED') };
        }
        typedAck = val;
        return {
          ok: true,
          next: () => ({
            step: t('you.dKeepStep2'),
            title: t('you.dPwTitle'),
            text: t('you.dPwText'),
            secret: true,
            ok: t('you.dPwOk'),
            no: t('ui.cancel'),
            K: {
              step: 'you.dKeepStep2',
              title: 'you.dPwTitle',
              text: 'you.dPwText',
              ok: 'you.dPwOk',
              no: 'ui.cancel'
            },
            onOk: pw => {
              if (!pw) return { ok: false, message: t('you.needPw') };
              return core.api.auth
                .enableNoPassphrase(pw, {
                  understoodLocalDiskExposure: true,
                  acknowledgedPhrase: typedAck,
                  locale: core.i18n.locale()
                })
                .then(r =>
                  r && r.ok
                    ? {
                        ok: true,
                        after: () => {
                          setNoPassUI(true);
                          say('#prs', t('you.prsOn'));
                        }
                      }
                    : { ok: false, message: needPw(r) }
                );
            }
          })
        };
      }
    });
  };

  function changePassphrase(el, msg) {
    const og = pos(el);
    let cur = '';
    state.dialog.showDlg({
      origin: og,
      step: t('you.cpStep1'),
      title: t('you.cpCur'),
      text: msg || t('you.cpCurText'),
      secret: true,
      ok: t('you.cpNext'),
      no: t('ui.cancel'),
      K: {
        step: 'you.cpStep1',
        title: 'you.cpCur',
        text: msg ? null : 'you.cpCurText',
        ok: 'you.cpNext',
        no: 'ui.cancel'
      },
      onOk: pw => {
        if (!pw) return { ok: false, message: t('you.needPw') };
        cur = pw;
        return {
          ok: true,
          next: () => ({
            step: t('you.cpStep2'),
            title: t('you.cpNew'),
            text: t('you.cpNewText'),
            secret: true,
            ok: t('you.cpOk'),
            no: t('ui.cancel'),
            K: {
              step: 'you.cpStep2',
              title: 'you.cpNew',
              text: 'you.cpNewText',
              ok: 'you.cpOk',
              no: 'ui.cancel'
            },
            onOk: np => {
              if (!np) return { ok: false, message: t('you.cpNeedNew') };
              const prevCur = cur;
              cur = '';
              return core.api.auth
                .changePassphrase(prevCur, np)
                .then(r => {
                  if (r && r.ok) {
                    const nextNoPass =
                      r.data && typeof r.data.noPassphraseEnabled === 'boolean'
                        ? r.data.noPassphraseEnabled
                        : !!core.api.auth.state().noPassphraseEnabled;
                    if (typeof boot_auth === 'function' && boot_auth.ctl && boot_auth.ctl.notice) {
                      boot_auth.ctl.notice(t('auth.pwUpdated'));
                    }
                    return {
                      ok: true,
                      after: () => {
                        setNoPassUI(nextNoPass);
                        say('#prs', t('you.cpDone'));
                      }
                    };
                  }
                  if (r && r.code === 'WRONG_PASSPHRASE') {
                    return { ok: false, message: t('you.cpWrong'), then: () => changePassphrase(el, t('you.cpRetry')) };
                  }
                  return { ok: false, message: (r && r.message) || core.errors.text('INTERNAL_ERROR') };
                })
                .finally(() => {
                  cur = '';
                });
            }
          })
        };
      },
      onNo: () => {
        cur = '';
      }
    });
  }
  $('#pwb').onclick = e => changePassphrase(e.currentTarget);

  $('#lo').onclick = async () => {
    const p = pos($('#lo'));
    wave(p.x, p.y);
    pulseAt(p.x, p.y, 0.9);
    const r = await core.api.auth.lock();
    if (!r || !r.ok) {
      say('#prs', (r && r.message) || core.errors.text('INTERNAL_ERROR'));
      return;
    }
    setNoPassUI(false);
    say('#prs', t('you.loDone'));
  };

  $('#del').onclick = e =>
    state.dialog.showDlg({
      origin: pos(e.currentTarget),
      step: t('you.delStep1'),
      title: t('you.delTitle'),
      text: t('you.delText', { c: DB.records.length === 1 ? t('you.delC1') : t('you.delCN', { n: DB.records.length }) }),
      hold: true,
      no: t('you.delNo'),
      K: {
        step: 'you.delStep1',
        title: 'you.delTitle',
        text: 'you.delText',
        tvars: { c: DB.records.length === 1 ? t('you.delC1') : t('you.delCN', { n: DB.records.length }) },
        no: 'you.delNo'
      },
      onHold: () =>
        state.dialog.showDlg(
          {
            step: t('you.delStep2'),
            title: t('you.delPwTitle'),
            text: t('you.delPwText'),
            secret: true,
            ok: t('you.delOk'),
            no: t('you.delNo'),
            K: {
              step: 'you.delStep2',
              title: 'you.delPwTitle',
              text: 'you.delPwText',
              ok: 'you.delOk',
              no: 'you.delNo'
            },
            onOk: pw => {
              if (!pw) return { ok: false, message: t('you.needPw') };
              return core.api.auth.wipeAll(pw).then(r =>
                r && r.ok ? { ok: true, keepOpen: true, after: wipe } : { ok: false, message: needPw(r) }
              );
            }
          },
          true
        )
    });

  state.hb.addEventListener('pointerdown', e => {
    state.holding = true;
    try {
      state.hb.setPointerCapture(e.pointerId);
    } catch (_) {}
    core.buzz(6);
  });
  ['pointerup', 'pointercancel'].forEach(k => state.hb.addEventListener(k, () => (state.holding = false)));
  state.hb.addEventListener('keydown', e => {
    if (e.key === 'Enter' || e.key === ' ') {
      state.holding = true;
      e.preventDefault();
    }
  });
  state.hb.addEventListener('keyup', () => (state.holding = false));

  function stamp() {
    sbt.textContent = core.m.CYC.length
      ? t('you.since', { d: dfmt(core.m.CYC[0].s, { month: 'long', year: 'numeric' }) })
      : t('you.none');
  }

  function wipe(owner) {
    syncDB();
    stamp();
    wiping = true;
    state.holding = false;
    state.wipeT = state.now;
    nin.value = '';
    if (bday) bday.value = '';
    if (wkg) wkg.value = '';
    syncBdayEmpty();
    customSeed = null;
    count();
    preview();
    avDef = true;
    state.avSeed = 0;
    state.avForm = 0;
    state.ST = core.api.settings().data;
    state.settings.paintSettings(false);
    al.setAttribute('aria-checked', 'false');
    if (state.dS !== owner) {
      wiping = false;
      return;
    }
    state.dialog.dstep.textContent = t('you.done');
    state.dialog.dh.textContent = t('you.erased');
    state.dialog.dpx.textContent = t('you.erasedText');
    state.dialog.sec.classList.remove('on');
    state.dialog.demo.textContent = '';
    state.dialog.dok.hidden = true;
    state.dialog.dno.hidden = true;
    state.hb.hidden = true;
    state.dialog.derr.textContent = '';
    state.dS.secret = false;
    state.dS.hold = false;
    const sr = stage.getBoundingClientRect();
    wave(sr.left + state.avCX, sr.top + state.avCY);
    pulseAt(sr.left + state.avCX, sr.top + state.avCY, -1.6);
    core.buzz([20, 40, 20]);
    setTimeout(function () {
      if (state.dS === owner) {
        state.dialog.closeDlg();
        closeZ();
      }
      wiping = false;
    }, 300);
  }

  addEventListener('pointermove', e => {
    state.px = e.clientX / innerWidth;
    state.py = e.clientY / innerHeight;
    state.lastMove = state.now;
  });

  dm = core.dm();
  function drawFx(t, dt) {
    if (isMob) {
      if ((oi === 1 || oi === 2) && t - fxT >= 0.032) {
        fxT = t;
        if (oi === 1) state.settings.dials.forEach(d => d.draw(t, dt));
        if (oi === 2) state.transfer.drawAir(t, dt);
      }
    } else {
      if (oi === 1) state.settings.dials.forEach(d => d.draw(t, dt));
      if (oi === 2) state.transfer.drawAir(t, dt);
    }
    if (state.dS) {
      state.dialog.drawDlg(t, dt);
      if (state.dS.secret) state.dialog.drawSec(t, dt);
    }
  }
  function applyHubMetrics() {
    const hubY = isMob ? hubY0 : lerp(hubY0, hubEditY, em);
    _sbT = (isMob ? hubY0 + 204 : hubY + 186).toFixed(1) + 'px';
    _ebT = (isMob ? hubY0 + 244 : hubY + 220).toFixed(1) + 'px';
    _edT = (isMob ? hubY0 + 308 : hubY + 282).toFixed(1) + 'px';
    _avCy = (hubY + 52).toFixed(1) + 'px';
    sbt.style.top = _sbT;
    ebtn.style.top = _ebT;
    ed.style.top = _edT;
    stage.style.setProperty('--x-av-cy', _avCy);
  }
  function size() {
    computeMetrics();
    computeEditClearance();
    applyHubMetrics();
    const cw = stage.clientWidth;
    state.dpr = Math.min(devicePixelRatio || 1, 2);
    state.skyDpr = isMob ? 1 : state.dpr;
    state.SW = innerWidth;
    state.SH = innerHeight;
    const sw = Math.round(state.SW * state.skyDpr),
      sh = Math.round(state.SH * state.skyDpr),
      avPx = Math.round(104 * state.dpr);
    if (typeof PIQPerf !== 'undefined' && PIQPerf.resizeCanvas) {
      PIQPerf.resizeCanvas(state.sky, sw, sh);
      if (cw > 0) PIQPerf.resizeCanvas(avc, avPx, avPx);
    } else {
      if (state.sky.width !== sw || state.sky.height !== sh) {
        state.sky.width = sw;
        state.sky.height = sh;
      }
      if (cw > 0 && (avc.width !== avPx || avc.height !== avPx)) avc.width = avc.height = avPx;
    }
    if (isMob && editOpen) {
      ed.style.height = edRealH + 'px';
      const stH = (stageH + edPush) + 'px';
      _stH = stH;
      stage.style.height = stH;
    } else if (!editOpen) {
      const stH = stageH.toFixed(1) + 'px';
      _stH = stH;
      stage.style.height = stH;
    }
    if (cw > 0) {
      state.W = cw;
      stage.style.setProperty('--pw', cw + 'px');
      stage.style.setProperty('--ph', PNH + 'px');
      stage.style.setProperty('--x-w', cw + 'px');
      state.dialog.fitCv();
    }
    srDirty = true;
    nmDirty = true;
    skyOnce = true;
  }
  const cpRect = r =>
      r ? { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height } : null,
    shiftRect = (r, dy) => {
      if (r) {
        r.top += dy;
        r.bottom += dy;
      }
    };
  function syncStageRects() {
    state.sr = cpRect(stage.getBoundingClientRect());
    for (let i = 0; i < otherRects.length; i++) otherRects[i].r = cpRect(otherRects[i].el.getBoundingClientRect());
    srDirty = false;
    lastEmSync = state.now;
  }
  const scene = YouScene(core, PG, state);
  state.scene = scene;

  // ---------- main rAF loop
  let last = 0,
    lastPm = -1,
    lastEm = -1,
    _stH = '',
    _avW = '',
    _avTr = '',
    _nmL = '',
    _nmT = '',
    _nmFs = '',
    _nmTr = '',
    _nmFw = '',
    _sbL = '',
    _sbT = '',
    _sbOp = '',
    _ebL = '',
    _ebT = '',
    _ebOp = '',
    _ebPe = '',
    _edT = '',
    _edH = '',
    _edOp = '',
    _edPe = '',
    _avCy = '',
    _yg = '',
    _avYg = '',
    lastAvFloat = 0;
  av.style.left = av.style.top = '0px';
  sbt.style.transform = 'translateX(-50%)';
  ebtn.style.transform = 'translateX(-50%)';
  ed.style.left = '0px';
  ed.style.right = '0px';
  if (isMob) {
    _nmL = '0px';
    _nmT = '0px';
    nm.style.left = '0px';
    nm.style.top = '0px';
  }
  applyHubMetrics();

  function loop(ts) {
    const t = ts / 1000,
      rdt = Math.min(0.25, t - last || 0.016),
      dt = Math.min(0.033, rdt);
    last = t;
    state.now = t;
    state.intro = reduce ? 3 : state.intro + dt * 0.9;
    const animEm = Math.abs(em - (editOpen ? 1 : 0)) > 0.002 || Math.abs(em - lastEm) > 0.002,
      emSettled = !animEm && Math.abs(lastEm - (editOpen ? 1 : 0)) > 0.002;
    if (!state.sr || srDirty || emSettled || (animEm && t - lastEmSync >= 0.12)) {
      syncStageRects();
    }
    if (isMob && !dyReady && oi < 0 && !PG.classList.contains('entering') && sats.every(s => s.m < 0.01)) {
      let ok = true;
      sats.forEach(s => {
        const fr = s.face.getBoundingClientRect(),
          sr2 = s.face.querySelector('svg').getBoundingClientRect();
        if (fr.height >= 50 && sr2.height > 0) {
          const dyVal = fr.top + fr.height / 2 - (sr2.top + sr2.height / 2);
          s.dy = dyVal;
          s.face.style.setProperty('--dy', dyVal.toFixed(1) + 'px');
        } else ok = false;
      });
      if (ok) dyReady = true;
    }
    if (nmDirty && !PG.classList.contains('entering') && nm.offsetWidth > 0) {
      nm.style.fontSize = '52px';
      nmRefW = nm.offsetWidth;
      nmRefFs = 52;
      nmDirty = false;
      _nmFs = '';
    }
    lastPm = state.pm;
    lastEm = em;
    if (t - state.lastMove > 2.5) {
      state.px = 0.5 + 0.3 * Math.sin(t * 0.35);
      state.py = 0.4 + 0.25 * Math.cos(t * 0.27);
    }
    const pEase = t - state.lastMove > 2.5 ? 0.07 : 0.11;
    state.spx += (state.px - state.spx) * pEase;
    state.spy += (state.py - state.spy) * pEase;
    const k1 = 1 - Math.exp(-rdt * 6);
    let mobPH = 1;
    if (isMob && mobMorph.active) {
      const nowMs = Math.max(mobMorph.startTs, performance.now());
      if (mobMorph.headerFrom && mobMorph.headerTo) {
        const uH = clamp((nowMs - mobMorph.startTs) / Math.max(1, mobMorph.headerDur));
        mobPH = sampleBezier(mobMorph.headerBez[0], mobMorph.headerBez[1], mobMorph.headerBez[2], mobMorph.headerBez[3], uH);
        state.pm = lerp(mobMorph.headerFrom.pm, mobMorph.headerTo.pm, mobPH);
      }
      stepMobMorph(nowMs);
    } else {
      state.pm += ((oi >= 0 ? 1 : 0) - state.pm) * k1;
    }
    em += ((editOpen ? 1 : 0) - em) * (1 - Math.exp(-rdt * (editOpen ? 5.2 : 4.8)));
    ex = em * edPush;
    const hubY = isMob ? hubY0 : lerp(hubY0, hubEditY, em);
    if (!isMob) {
      const stH = (stageH + ex).toFixed(1) + 'px';
      if (_stH !== stH) {
        _stH = stH;
        stage.style.height = stH;
      }
    }
    const avFloat = isMob && oi < 0 && !editOpen && !mobMorph.active && !reduce ? Math.sin(t * 0.65) * 2.5 : 0,
      avOpenY = isMob ? Math.round(14 + Math.max(0, stageH - 636) * 0.05) : 10;
    if (isMob && !mobMorph.active) lastAvFloat = avFloat;
    state.avS = 104 - 56 * state.pm;
    state.avCX = (state.W / 2 - 52) * (1 - state.pm) + state.avS / 2;
    state.avCY =
      isMob && mobMorph.active
        ? lerp(hubY0, avOpenY, state.pm) + (mobMorph.fromAvFloat || 0) * (1 - mobPH) + state.avS / 2
        : lerp(hubY, avOpenY, state.pm) + avFloat + state.avS / 2;
    const nl = lerp(state.W / 2, 62, state.pm),
      tx = -50 * (1 - state.pm);
    if (isMob) {
      if (!mobMorph.active) {
        const avTr = `translate3d(${((state.W / 2 - 52) * (1 - state.pm)).toFixed(1)}px,${(lerp(hubY, avOpenY, state.pm) + avFloat).toFixed(1)}px,0) scale(${(state.avS / 104).toFixed(4)})`;
        if (_avW !== '104px') {
          _avW = '104px';
          av.style.width = '104px';
          av.style.height = '104px';
          av.style.transformOrigin = '0 0';
        }
        if (_avTr !== avTr) {
          _avTr = avTr;
          av.style.transform = avTr;
        }
      }
    } else {
      const avW = state.avS.toFixed(1) + 'px',
        avTr = `translate(${((state.W / 2 - 52) * (1 - state.pm)).toFixed(1)}px,${lerp(hubY, 10, state.pm).toFixed(1)}px)`;
      if (_avW !== avW) {
        _avW = avW;
        av.style.width = avW;
        av.style.height = avW;
      }
      if (_avTr !== avTr) {
        _avTr = avTr;
        av.style.transform = avTr;
      }
    }
    const nmFs = lerp(52, 24, state.pm),
      nmAvail = state.W - 36 - 42 * state.pm,
      estW = nmRefW * (nmFs / nmRefFs) * 1.04;
    if (isMob) {
      if (!mobMorph.active) {
        const baseFs = nmRefW * 1.04 > state.W - 36 ? (52 * (state.W - 36)) / (nmRefW * 1.04) : 52,
          openMax = state.W - 78,
          openFs = nmRefW * (24 / 52) * 1.04 > openMax ? (24 * openMax) / (nmRefW * (24 / 52) * 1.04) : 24,
          sc = lerp(1, openFs / baseFs, state.pm),
          nmFsS = baseFs.toFixed(1) + 'px',
          ny = lerp(hubY0 + 118, avOpenY + 12, state.pm),
          nmTr = `translate3d(${nl.toFixed(1)}px,${ny.toFixed(1)}px,0) translateX(${tx.toFixed(2)}%) scale(${sc.toFixed(4)})`;
        if (_nmFs !== nmFsS) {
          _nmFs = nmFsS;
          nm.style.fontSize = nmFsS;
        }
        if (_nmFw !== '800') {
          _nmFw = '800';
          nm.style.fontWeight = '800';
        }
        if (_nmTr !== nmTr) {
          _nmTr = nmTr;
          nm.style.transform = nmTr;
        }
      }
    } else {
      const nmL = nl.toFixed(1) + 'px',
        nmT = lerp(hubY + 118, 22, state.pm).toFixed(1) + 'px',
        nmFsS = (nmAvail > 0 && estW > nmAvail ? (nmFs * nmAvail) / estW : nmFs).toFixed(1) + 'px',
        nmTr = `translateX(${tx.toFixed(2)}%)`;
      if (_nmL !== nmL) {
        _nmL = nmL;
        nm.style.left = nmL;
      }
      if (_nmT !== nmT) {
        _nmT = nmT;
        nm.style.top = nmT;
      }
      if (_nmFs !== nmFsS) {
        _nmFs = nmFsS;
        nm.style.fontSize = nmFsS;
      }
      if (_nmTr !== nmTr) {
        _nmTr = nmTr;
        nm.style.transform = nmTr;
      }
      if (_nmFw !== '800') {
        _nmFw = '800';
        nm.style.fontWeight = '800';
      }
    }
    if (!(isMob && mobMorph.active)) {
      const fo = clamp(1 - state.pm * 2.4),
        wHalf = (state.W / 2).toFixed(1) + 'px',
        sbOp = (0.6 * fo).toFixed(3),
        ebOp = fo.toFixed(3),
        ebPe = fo > 0.5 ? 'auto' : 'none';
      if (_sbL !== wHalf) {
        _sbL = wHalf;
        sbt.style.left = wHalf;
      }
      if (_sbOp !== sbOp) {
        _sbOp = sbOp;
        sbt.style.opacity = sbOp;
      }
      if (_ebL !== wHalf) {
        _ebL = wHalf;
        ebtn.style.left = wHalf;
      }
      if (_ebOp !== ebOp) {
        _ebOp = ebOp;
        ebtn.style.opacity = ebOp;
      }
      if (_ebPe !== ebPe) {
        _ebPe = ebPe;
        ebtn.style.pointerEvents = ebPe;
      }
    }
    if (!isMob) {
      const sbT = (hubY + 186).toFixed(1) + 'px',
        ebT = (hubY + 220).toFixed(1) + 'px',
        edT = (hubY + 282).toFixed(1) + 'px',
        avCy = (hubY + 52).toFixed(1) + 'px',
        edH = (em * edRealH).toFixed(1) + 'px',
        edOp = clamp(em * 1.2).toFixed(3),
        edPe = em > 0.5 ? 'auto' : 'none';
      if (_sbT !== sbT) {
        _sbT = sbT;
        sbt.style.top = sbT;
      }
      if (_ebT !== ebT) {
        _ebT = ebT;
        ebtn.style.top = ebT;
      }
      if (_edT !== edT) {
        _edT = edT;
        ed.style.top = edT;
      }
      if (_avCy !== avCy) {
        _avCy = avCy;
        stage.style.setProperty('--x-av-cy', avCy);
      }
      if (_edH !== edH) {
        _edH = edH;
        ed.style.height = edH;
      }
      if (_edOp !== edOp) {
        _edOp = edOp;
        ed.style.opacity = edOp;
      }
      if (_edPe !== edPe) {
        _edPe = edPe;
        ed.style.pointerEvents = edPe;
      }
    }
    const sr = state.sr,
      mobExpanding = !!(isMob && (mobMorph.active || (typeof PIQPerf !== 'undefined' && PIQPerf.isExpanding && PIQPerf.isExpanding())));
    if (isMob && mobMorph.active) {
      const avRatio = clamp(state.avS / 104, 0.2, 1.35),
        avGlowS = (Math.round(avRatio * 50) / 50).toFixed(2),
        glowVal = lerp(avRatio, 1, state.pm),
        glowS = (Math.round(glowVal * 50) / 50).toFixed(2);
      if (_avYg !== avGlowS) {
        _avYg = avGlowS;
        av.style.setProperty('--you-glow', avGlowS);
      }
      if (_yg !== glowS) {
        _yg = glowS;
        stage.style.setProperty('--you-glow', glowS);
      }
      const dlgOpen = !!state.dS;
      if (skyOnce || (!dlgOpen && t - skyT >= 0.015)) {
        state.scene.drawSky(t);
        skyT = t;
        skyOnce = false;
      }
      if (!dlgOpen && t - avT >= 0.032) {
        state.scene.drawAv(t, dt);
        avT = t;
      }
      if (dlgOpen) drawFx(t, dt);
      requestAnimationFrame(loop);
      return;
    }
    for (let si = 0; si < sats.length; si++) {
      const s = sats[si],
        g = layout(s);
      if (!s.ready) {
        s.cx = state.avCX;
        s.cy = state.avCY;
        s.w = s.h = 10;
        s.ready = true;
        s.vx = (rnd(s.i, 5) - 0.5) * 400;
        s.vy = (rnd(s.i, 6) - 0.5) * 400;
      }
      const fl = 1 - state.pm,
        pdx = state.spx * state.SW - (sr.left + s.cx),
        pdy = state.spy * state.SH - (sr.top + s.cy),
        pd = Math.hypot(pdx, pdy) + 1,
        pull = fl * clamp(1 - pd / 340) * 16,
        fx = isMob
          ? (Math.sin(t * (0.62 + 0.11 * s.i) + s.ph) * 10 + Math.cos(t * 0.31 + s.ph * 1.7) * 4) * fl +
            (state.spx - 0.5) * 44 * fl +
            (pdx / pd) * pull
          : Math.sin(t * (0.5 + 0.1 * s.i) + s.ph) * 8 * fl + (state.spx - 0.5) * 44 * fl + (pdx / pd) * pull,
        fy = isMob
          ? (Math.cos(t * (0.52 + 0.09 * s.i) + s.ph) * 11 + Math.sin(t * 0.27 + s.ph * 1.3) * 4) * fl +
            (state.spy - 0.4) * 34 * fl +
            (pdy / pd) * pull
          : Math.cos(t * (0.42 + 0.08 * s.i) + s.ph) * 8 * fl + (state.spy - 0.4) * 34 * fl + (pdy / pd) * pull;
      const hit = clamp(state.intro * 1.6 - s.i * 0.16);
      if (reduce) {
        s.cx = g.cx;
        s.cy = g.cy;
        s.w = g.w;
        s.h = g.h;
      } else {
        const tx = hit <= 0 ? state.avCX : g.cx + fx,
          ty = hit <= 0 ? state.avCY : g.cy + fy,
          tw = hit <= 0 ? 10 : g.w,
          th = hit <= 0 ? 10 : g.h;
        s.vx += ((tx - s.cx) * 170 - s.vx * 16) * dt;
        s.cx += s.vx * dt;
        s.vy += ((ty - s.cy) * 170 - s.vy * 16) * dt;
        s.cy += s.vy * dt;
        s.vw += ((tw - s.w) * 170 - s.vw * 16) * dt;
        s.w += s.vw * dt;
        s.vh += ((th - s.h) * 170 - s.vh * 16) * dt;
        s.h += s.vh * dt;
        if (isMob && Math.abs(s.w - tw) < 0.7 && Math.abs(s.h - th) < 0.7 && Math.abs(s.vw) < 6 && Math.abs(s.vh) < 6) {
          s.w = tw;
          s.h = th;
          s.vw = 0;
          s.vh = 0;
        }
      }
      const w = Math.max(8, s.w),
        h = Math.max(8, s.h),
        e = clamp((w - REST[s.i][2]) / (state.W - REST[s.i][2])),
        mini = oi >= 0 && oi !== s.i ? 1 : 0;
      s.m += (mini - s.m) * k1;
      s.e = e;
      const q5 = v => Math.round(v * 2) / 2,
        st = s.el.style,
        zS = oi === s.i ? '3' : '1';
      if (isMob) {
        const rw = REST[s.i][2],
          rh = REST[s.i][3],
          S = mobDockSide(s.i);
        if (oi < 0 || oi === s.i) s.dockBox = false;
        if (oi === s.i) {
          applyMobRealBox(s, s.cx, s.cy, w, h, 1, zS);
          const fst = s.face.style;
          if (s._e !== '1.00') {
            s._e = '1.00';
            fst.setProperty('--e', '1.00');
          }
          if (s._m !== '0.00') {
            s._m = '0.00';
            fst.setProperty('--m', '0.00');
          }
          if (s._fTr !== 'translate3d(-50%,-50%,0)') {
            s._fTr = 'translate3d(-50%,-50%,0)';
            fst.transform = 'translate3d(-50%,-50%,0)';
          }
          s.faceOp = 0;
          s.ttOp = 1;
          s.fsOp = 0.55;
        } else {
          const bw = s.dockBox ? S : rw,
            bh = s.dockBox ? S : rh,
            wS = bw.toFixed(1) + 'px',
            hS = bh.toFixed(1) + 'px',
            brS = s.dockBox ? '50%' : (Math.min(rw, rh) / 2).toFixed(1) + 'px',
            sx = w / bw,
            sy = h / bh,
            trS =
              Math.abs(sx - 1) < 0.002 && Math.abs(sy - 1) < 0.002
                ? `translate3d(${(s.cx - bw / 2).toFixed(1)}px,${(s.cy - bh / 2).toFixed(1)}px,0)`
                : `translate3d(${(s.cx - bw / 2).toFixed(1)}px,${(s.cy - bh / 2).toFixed(1)}px,0) scale(${sx.toFixed(4)},${sy.toFixed(4)})`;
          if (s._w !== wS) {
            s._w = wS;
            st.width = wS;
          }
          if (s._h !== hS) {
            s._h = hS;
            st.height = hS;
          }
          if (s._br !== brS) {
            s._br = brS;
            st.borderRadius = brS;
          }
          if (s._tr !== trS) {
            s._tr = trS;
            st.transform = trS;
          }
          const eQ = (Math.round(e * 50) / 50).toFixed(2),
            mQ = (Math.round(s.m * 50) / 50).toFixed(2),
            fst = s.face.style;
          if (s._e !== eQ) {
            s._e = eQ;
            fst.setProperty('--e', eQ);
          }
          if (s._m !== mQ) {
            s._m = mQ;
            fst.setProperty('--m', mQ);
          }
          const fTr =
            Math.abs(sx - 1) >= 0.002 || Math.abs(sy - 1) >= 0.002
              ? `translate3d(-50%,-50%,0) scale(${(1 / Math.max(0.15, sx)).toFixed(4)},${(1 / Math.max(0.15, sy)).toFixed(4)})`
              : 'translate3d(-50%,-50%,0)';
          if (s._fTr !== fTr) {
            s._fTr = fTr;
            fst.transform = fTr;
          }
          s.faceOp = clamp(1 - e * 3.2);
          s.ttOp = clamp(1 - s.m * 1.4);
          s.fsOp = 0.55 * clamp(1 - s.m * 1.4);
        }
      } else {
        const base = lerp(Math.min(w, h) / 2, 44, Math.pow(e, 0.7)),
          wb = 1 - e,
          r0 = Math.max(2, base * (1 + wb * 0.13 * Math.sin(t * 0.7 + s.ph))),
          r1 = Math.max(2, base * (1 + wb * 0.13 * Math.sin(t * 0.9 + s.ph + 1.7))),
          r2 = Math.max(2, base * (1 + wb * 0.13 * Math.sin(t * 1.1 + s.ph + 3.4))),
          r3 = Math.max(2, base * (1 + wb * 0.13 * Math.sin(t * 1.3 + s.ph + 5.1))),
          bl = lerp(r3, 14, e);
        const wQ = q5(w),
          hQ = q5(h),
          wS = wQ.toFixed(1) + 'px',
          hS = hQ.toFixed(1) + 'px',
          trS = `translate3d(${(s.cx - wQ / 2).toFixed(1)}px,${(s.cy - hQ / 2).toFixed(1)}px,0)`,
          brS = `${q5(r0).toFixed(1)}px ${q5(r1).toFixed(1)}px ${q5(r2).toFixed(1)}px ${q5(bl).toFixed(1)}px`,
          eS = e.toFixed(3),
          mS = s.m.toFixed(3);
        if (s._w !== wS) {
          s._w = wS;
          st.width = wS;
        }
        if (s._h !== hS) {
          s._h = hS;
          st.height = hS;
        }
        if (s._tr !== trS) {
          s._tr = trS;
          st.transform = trS;
        }
        if (s._br !== brS) {
          s._br = brS;
          st.borderRadius = brS;
        }
        if (s._e !== eS) {
          s._e = eS;
          st.setProperty('--e', eS);
        }
        if (s._m !== mS) {
          s._m = mS;
          st.setProperty('--m', mS);
        }
      }
      if (s._z !== zS) {
        s._z = zS;
        st.zIndex = zS;
      }
      if (s.fz && !isMob) s.bd.style.transform = `translate(${(s.fx - (s.cx - w / 2)).toFixed(1)}px,${(s.fy - (s.cy - h / 2)).toFixed(1)}px)`;
    }

    if (typeof PIQPerf !== 'undefined') {
      if (state.dS && sr) {
        PIQPerf.setOcclusion('you', sr.left, sr.top, sr.right, sr.bottom);
      } else if (oi >= 0 && sr && (isMob || state.pm > 0.15)) {
        if (isMob) {
          PIQPerf.setOcclusion('you', sr.left, sr.top + PTOP, sr.left + state.W, sr.top + PTOP + PNH);
        } else {
          const os = sats[oi],
            ol = sr.left + os.cx - os.w / 2,
            ot = sr.top + os.cy - os.h / 2;
          PIQPerf.setOcclusion('you', ol, ot, ol + os.w, ot + os.h);
        }
      } else if (oi < 0 && state.pm < (isMob ? 0.15 : 0.05) && !state.dS) {
        PIQPerf.clearOcclusion('you');
      }
    }

    const avRatio = clamp(state.avS / 104, 0.2, 1.35),
      glowVal = lerp(avRatio, 1, state.pm),
      glowS = isMob ? (Math.round(glowVal * 50) / 50).toFixed(2) : glowVal.toFixed(3);
    if (isMob) {
      const avGlowS = (Math.round(avRatio * 50) / 50).toFixed(2);
      if (_avYg !== avGlowS) {
        _avYg = avGlowS;
        av.style.setProperty('--you-glow', avGlowS);
      }
    }
    if (_yg !== glowS && !(isMob && mobExpanding)) {
      _yg = glowS;
      stage.style.setProperty('--you-glow', glowS);
    }
    const scrolling = Math.abs(state.scrollY - lsy) > 2;
    lsy = state.scrollY;
    if (!scrolling) {
      const avX = sr.left + state.avCX,
        avY = sr.top + state.avCY,
        gx = lerp(avX, state.spx * state.SW, state.pm),
        gy = lerp(avY, state.spy * state.SH, state.pm),
        skipRim = isMob && oi >= 0,
        fullyOpen = oi >= 0 && state.pm > 0.92;
      let ol = 0,
        ot = 0,
        or2 = 0,
        ob = 0;
      if (fullyOpen) {
        const os = sats[oi];
        ol = sr.left + os.cx - os.w / 2;
        ot = sr.top + os.cy - os.h / 2;
        or2 = ol + os.w;
        ob = ot + os.h;
      }
      const activeSat = oi >= 0 ? oi : lastActiveSat;
      const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
      const inTrans = !!(perf && perf.isTransitioning && perf.isTransitioning());
      if (!inTrans) {
        for (let i = 0; i < sats.length; i++) {
          if (mobExpanding) continue;
          const s = sats[i],
            glThr = oi >= 0 && i === oi ? 0.003 : 0.008;
          if (isMob && Math.abs(state.spx - (s._glPx ?? -9)) < glThr && Math.abs(state.spy - (s._glPy ?? -9)) < glThr) continue;
          const l = sr.left + s.cx - s.w / 2,
            tp = sr.top + s.cy - s.h / 2;
          if (tp + s.h < 0 || tp > state.SH) continue;
          if (fullyOpen && i !== oi) {
            const scx = sr.left + s.cx,
              scy = sr.top + s.cy;
            if (scx >= ol && scx <= or2 && scy >= ot && scy <= ob) continue;
          }
          s._glPx = state.spx;
          s._glPy = state.spy;
          setGlassLight(s.el, gx - l, gy - tp, skipRim ? NaN : Math.atan2(gy - tp - s.h / 2, gx - l - s.w / 2) * 57.3 + 90, s.w, s.h);
        }
        for (let i = 0; i < otherRects.length; i++) {
          const oRec = otherRects[i],
            { el, r } = oRec;
          if (isMob && Math.abs(state.spx - (oRec._glPx ?? -9)) < 0.008 && Math.abs(state.spy - (oRec._glPy ?? -9)) < 0.008) continue;
          const isMobAv = isMob && el === av,
            rl = isMobAv ? sr.left + state.avCX - state.avS / 2 : r ? r.left : 0,
            rt = isMobAv ? sr.top + state.avCY - state.avS / 2 : r ? r.top : 0,
            rw = isMobAv ? state.avS : r ? r.width : 0,
            rh = isMobAv ? state.avS : r ? r.height : 0;
          if ((!isMobAv && !r) || rt + rh < 0 || rt > state.SH) continue;
          if (fullyOpen) {
            const rcx = rl + rw * 0.5,
              rcy = rt + rh * 0.5;
            if (rcx >= ol && rcx <= or2 && rcy >= ot && rcy <= ob) continue;
          }
          oRec._glPx = state.spx;
          oRec._glPy = state.spy;
          setGlassLight(el, gx - rl, gy - rt, Math.atan2(gy - rt - rh / 2, gx - rl - rw / 2) * 57.3 + 90, rw, rh);
        }
      }
    }
    if (dm && !isMob && !(typeof PIQPerf !== 'undefined' && PIQPerf.isTransitioning && PIQPerf.isTransitioning())) {
      const dmS = (30 + 12 * (oi >= 0 ? 1 : 0) * state.pm + 10 * Math.min(1, Math.abs(state.imp) + state.waves.length * 0.3)).toFixed(1);
      if (dm._sc !== dmS) {
        dm._sc = dmS;
        dm.setAttribute('scale', dmS);
      }
    }
    if (state.holding || state.hp > 0) {
      state.hp = clamp(state.hp + (state.holding ? rdt / 1.4 : -rdt * 2.4));
      state.hb.style.setProperty('--p', state.hp.toFixed(3));
      if (state.hp >= 1 && state.dS && state.dS.hold && !state.dS.held) {
        state.dS.held = true;
        state.holding = false;
        state.dS.onHold && state.dS.onHold();
      }
    }
    const age = t - state.wipeT;
    state.imp = age >= 0 && age < 1.9 ? (age < 0.8 ? Math.pow(age / 0.8, 2) : Math.max(0, 1 - (age - 0.8) / 1.1)) : 0;
    const dlgOpen = !!state.dS,
      mobCadence = 0.032;
    if (skyOnce || (!dlgOpen && ((!isMob && oi < 0) || t - skyT >= (isMob ? mobCadence : 0.032)))) {
      state.scene.drawSky(t);
      skyT = t;
      skyOnce = false;
    }
    if (!dlgOpen && (state.avForm < 1 || !isMob || t - avT >= mobCadence)) {
      state.scene.drawAv(t, dt);
      avT = t;
    }
    drawFx(t, dt);
    requestAnimationFrame(loop);
  }

  cacheInk();
  if (isMob && core.glassLightPrime) {
    for (let i = 0; i < sats.length; i++) core.glassLightPrime(sats[i].el);
  }
  state.scene.LKB();
  size();
  syncBdayEmpty();
  count();
  preview();
  stamp();
  state.settings.paintSettings(false);
  paintVersion();
  syncVaultZone();
  requestAnimationFrame(() => size());
  if ('ResizeObserver' in window) {
    let _rz,
      _rw = stage.clientWidth;
    new ResizeObserver(() => {
      const cw = stage.clientWidth;
      if (cw <= 0 || cw === _rw) return;
      _rw = cw;
      clearTimeout(_rz);
      _rz = setTimeout(size, 80);
    }).observe(stage);
  }
  {
    let _wrz;
    addEventListener('resize', () => {
      if (innerWidth === state.SW && innerHeight === state.SH) return;
      clearTimeout(_wrz);
      _wrz = setTimeout(size, 60);
    });
  }
  requestAnimationFrame(loop);
  document.fonts && document.fonts.ready.then(size);

  core.on('lang', () => {
    preview();
    stamp();
    paintVersion();
    ebtn.textContent = editOpen ? t('ui.cancel') : t('you.edit');
    state.settings.paintSettings(false);
    al.dataset.stateLbl = al.getAttribute('aria-checked') === 'true' ? t('you.stateOn') : t('you.stateOff');
    const apLabels = { astral_day: t('you.light'), astral_night: t('you.dark'), system: t('you.system') };
    state.setState(0, Object.hasOwn(apLabels, state.appearance) ? apLabels[state.appearance] : t('you.dark'));
    if (state.dS && state.dialog.repaintDlg) state.dialog.repaintDlg();
    computeEditClearance();
    nmDirty = true;
    srDirty = true;
    dyReady = false;
  });
  core.on('tilt', e => {
    if (!e || !core.isCur(PGID) || oi >= 0 || state.dS) return;
    state.px = clamp(e.x, 0.04, 0.96);
    state.py = clamp(e.y, 0.04, 0.96);
    state.lastMove = state.now;
  });

  function resetView() {
    closeLicenses();
    if (state.dS) state.dialog.closeDlg();
    if (state.settings && state.settings.closeTiltInfo) state.settings.closeTiltInfo(true);
    clearTimeout(morphT);
    clearTimeout(closeT);
    clearTimeout(stHT);
    stage.classList.remove('morphing', 'has-open', 'ed-on', 'mob-morph');
    ed.classList.remove('open');
    const wasEdit = editOpen;
    oi = -1;
    lastActiveSat = -1;
    cancelMobAnims(true);
    sats.forEach(s => {
      s.dockBox = false;
    });
    if (isMob && typeof PIQPerf !== 'undefined') {
      if (PIQPerf.endExpand) PIQPerf.endExpand('you');
      if (PIQPerf.clearOcclusion) PIQPerf.clearOcclusion('you');
    }
    state.pm = 0;
    lastPm = -1;
    editOpen = false;
    em = 0;
    ex = 0;
    lastEm = -1;
    if (wasEdit) {
      try {
        nin.blur();
        bday && bday.blur();
        wkg && wkg.blur();
      } catch (_) {}
      nin.value = prof.name || '';
      if (bday) bday.value = prof.birthday || '';
      if (wkg) wkg.value = prof.weightKg != null ? String(prof.weightKg) : '';
      syncBdayEmpty();
      count();
      preview();
      if (customSeed != null && prof.name) {
        state.avSeed = customSeed;
        avDef = false;
      } else {
        state.avSeed = prof.name ? hash(prof.name) : 0;
        avDef = !prof.name;
      }
    } else {
      syncBdayEmpty();
    }
    if (isMob) {
      ed.style.height = '';
    } else {
      _edH = '0.0px';
      _edOp = '0.000';
      _edPe = 'none';
      ed.style.height = '0.0px';
      ed.style.opacity = '0';
      ed.style.pointerEvents = 'none';
    }
    _yg = '1.000';
    stage.style.setProperty('--you-glow', '1.000');
    if (isMob) {
      _avYg = '1.00';
      av.style.setProperty('--you-glow', '1.00');
    }
    lastAvFloat = 0;
    ebtn.textContent = t('you.edit');
    ebtn.setAttribute('aria-expanded', 'false');
    const wH = (state.W / 2).toFixed(1) + 'px';
    _ebL = wH;
    _ebOp = '1.000';
    _ebPe = 'auto';
    ebtn.style.left = wH;
    ebtn.style.opacity = '1';
    ebtn.style.pointerEvents = 'auto';
    _sbL = wH;
    _sbOp = '0.600';
    sbt.style.left = wH;
    sbt.style.opacity = '0.6';
    computeMetrics();
    computeEditClearance();
    applyHubMetrics();
    state.avS = 104;
    state.avCX = state.W / 2;
    state.avCY = hubY0 + 52;
    if (isMob) {
      _avW = '104px';
      _avTr = `translate3d(${(state.W / 2 - 52).toFixed(1)}px,${hubY0.toFixed(1)}px,0) scale(1.0000)`;
      av.style.width = '104px';
      av.style.height = '104px';
      av.style.transformOrigin = '0 0';
      av.style.transform = _avTr;
    } else {
      _avW = '104.0px';
      _avTr = `translate(${(state.W / 2 - 52).toFixed(1)}px,${hubY0.toFixed(1)}px)`;
      av.style.width = _avW;
      av.style.height = _avW;
      av.style.transform = _avTr;
    }
    if (nmDirty && nm.offsetWidth > 0) {
      nm.style.fontSize = '52px';
      nmRefW = nm.offsetWidth;
      nmRefFs = 52;
      nmDirty = false;
    }
    const baseFs = isMob && nmRefW > 0 && nmRefW * 1.04 > state.W - 36 ? (52 * (state.W - 36)) / (nmRefW * 1.04) : 52;
    _nmFs = baseFs.toFixed(1) + 'px';
    _nmFw = '800';
    if (isMob) {
      _nmL = '0px';
      _nmT = '0px';
      _nmTr = `translate3d(${wH},${(hubY0 + 118).toFixed(1)}px,0) translateX(-50.00%) scale(1.0000)`;
    } else {
      _nmL = wH;
      _nmT = (hubY0 + 118).toFixed(1) + 'px';
      _nmTr = 'translateX(-50.00%)';
    }
    nm.style.left = _nmL;
    nm.style.top = _nmT;
    nm.style.fontSize = _nmFs;
    nm.style.fontWeight = '800';
    nm.style.transform = _nmTr;
    sats.forEach(s => {
      s.el.classList.remove('open', 'closing');
      s.face.inert = false;
      s.bd.inert = true;
      s.face.setAttribute('aria-expanded', 'false');
      s.fz = false;
      s.bd.style.transform = '';
      const sc = s.bd.querySelector('.sc');
      if (sc) sc.scrollTop = 0;
      const g = layout(s),
        st = s.el.style;
      s.ready = true;
      s.cx = g.cx;
      s.cy = g.cy;
      s.w = g.w;
      s.h = g.h;
      s.vx = s.vy = s.vw = s.vh = 0;
      s.e = 0;
      s.m = 0;
      s._w = g.w + 'px';
      s._h = g.h + 'px';
      s._br = (Math.min(g.w, g.h) / 2).toFixed(1) + 'px';
      s._z = '1';
      s._e = isMob ? '0.00' : '0.000';
      s._m = isMob ? '0.00' : '0.000';
      s._tr = `translate3d(${(g.cx - g.w / 2).toFixed(1)}px,${(g.cy - g.h / 2).toFixed(1)}px,0)`;
      st.width = s._w;
      st.height = s._h;
      st.borderRadius = s._br;
      st.zIndex = '1';
      if (isMob) {
        s.dockBox = false;
        s.op = 1;
        s.faceOp = 1;
        s.ttOp = 1;
        s.fsOp = 0.55;
        s._fTr = 'translate3d(-50%,-50%,0)';
        s.face.style.setProperty('--e', '0.00');
        s.face.style.setProperty('--m', '0.00');
        s.face.style.transform = 'translate3d(-50%,-50%,0)';
        s.face.style.opacity = '';
        st.contain = '';
        st.opacity = '';
        st.pointerEvents = '';
        s._glPx = -9;
        if (s.ttEl) s.ttEl.style.opacity = '';
        if (s.fsEl) s.fsEl.style.opacity = '';
        if (s.svgEl) s.svgEl.style.transform = '';
      } else {
        st.setProperty('--e', '0');
        st.setProperty('--m', '0');
      }
      st.transform = s._tr;
    });
    stage.style.height = stageH + 'px';
    _stH = stageH + 'px';
    if (state.W > 0) stage.style.setProperty('--ph', PNH + 'px');
    state.scrollY = 0;
    lsy = 0;
    srDirty = true;
    syncStageRects();
    if (typeof PIQPerf !== 'undefined') PIQPerf.clearOcclusion('you');
    state.scene.drawSky(state.now);
    state.scene.drawAv(state.now, 0);
    skyT = state.now;
    skyOnce = false;
  }

  function scrubLock() {
    closeLicenses();
    DB.records = [];
    customSeed = null;
    state.avSeed = 0;
    avDef = true;
    ['#nm', '#sbt', '#prs', '#nstat', '#nsay', '#exs', '#ims', '#snap-cnt', '#ncnt'].forEach(sel => {
      const el = PG.querySelector(sel);
      if (el) el.textContent = '';
    });
    ['#nin', '#bday', '#wkg'].forEach(sel => {
      const el = PG.querySelector(sel);
      if (el) el.value = '';
    });
    ['#sky', '#avc', '#dgc', '#secc', '#air', '#dl1', '#dl2'].forEach(sel => {
      const c = PG.querySelector(sel);
      if (c && c.getContext) {
        const g = c.getContext('2d');
        if (g) {
          g.setTransform(1, 0, 0, 1, 0, 0);
          g.clearRect(0, 0, c.width, c.height);
        }
      }
    });
    if (state.transfer && typeof state.transfer.scrubTransferCaches === 'function') {
      state.transfer.scrubTransferCaches();
    }
    resetView();
  }
  if (typeof core.registerLockScrub === 'function') {
    core.registerLockScrub('you', scrubLock);
  }

  return {
    size,
    cacheInk,
    setSY: v => {
      const prev = state.scrollY;
      state.scrollY = v;
      if (!srDirty && state.sr) {
        const dy = prev - v;
        if (dy) {
          shiftRect(state.sr, dy);
          for (let i = 0; i < otherRects.length; i++) shiftRect(otherRects[i].r, dy);
        }
      } else {
        srDirty = true;
      }
    },
    wave,
    resetView,
    refresh
  };
}
