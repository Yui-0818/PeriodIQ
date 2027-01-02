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

  const mq = matchMedia('(prefers-color-scheme:dark)'),
    rmq = matchMedia('(prefers-reduced-motion:reduce)');
  const isReduce = () => (typeof core.state === 'object' && core.state && 'reduce' in core.state ? !!core.state.reduce : rmq.matches);
  let reduce = isReduce();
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
    /Android|iPhone|iPad|iPod|Mobile/i.test(navigator.userAgent) || !document.body.classList.contains('piq-shell');
  const isAuthed = () =>
    !(core.api && core.api.auth && typeof core.api.auth.state === 'function' && !core.api.auth.state().authed);
  const captureGuard = () =>
    core._data && typeof core._data.captureAuthGuard === 'function'
      ? core._data.captureAuthGuard()
      : isAuthed;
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

  const syncReduce = next => {
    reduce = !!next;
    state.reduce = reduce;
    if (reduce) {
      if (isMob && typeof cancelAllMobAnims === 'function') {
        cancelAllMobAnims();
        if (typeof snapMobSettledState === 'function' && state.W > 0 && sats.length && sats[0].ready) {
          snapMobSettledState();
        }
      }
      state.idleMix = 0;
      state.px = 0.5;
      state.py = 0.5;
      state.spx = 0.5;
      state.spy = 0.5;
    }
  };
  if (typeof core.on === 'function') {
    core.on('reduce', v => syncReduce(typeof v === 'boolean' ? v : isReduce()));
  }
  if (rmq.addEventListener) {
    rmq.addEventListener('change', () => syncReduce(isReduce()));
  }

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
    idleMix: 0,
    waves: [],
    glints: [],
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
    sr: null,
    enterM: null,
    pgiOx: 0,
    pgiOy: 0
  };
  let srDirty = true,
    nmDirty = true,
    nmRefW = 0,
    nmRefFs = 52,
    youExpandTok = 0;
  const H0 = 660;
  let PTOP = 84,
    stageH = H0,
    PNH = H0 - PTOP - 92,
    hubY0 = 18,
    hubEditY = 18,
    edRealH = 216,
    edPush = 224,
    REST = [
      [0.16, 84, 98, 98, 0],
      [0.84, 94, 102, 102, 0],
      [0.22, 398, 118, 118, 1],
      [0.77, 442, 122, 122, 1],
      [0.44, 582, 96, 96, 1]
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
      PTOP = Math.round(82 + extra * 0.08);
      PNH = Math.max(468, stageH - PTOP - 84);
      REST = [
        [0.16, Math.round(84 + extra * 0.20), 98, 98, 0],
        [0.84, Math.round(94 + extra * 0.20), 102, 102, 0],
        [0.22, Math.round(398 + extra * 0.46), 118, 118, 1],
        [0.77, Math.round(442 + extra * 0.54), 122, 122, 1],
        [0.44, Math.round(stageH - 54), 96, 96, 1]
      ];
      return;
    }
    PTOP = 84;
    const vh = innerHeight || 720;
    stageH = clamp(Math.round(vh - 104), 480, 700);
    PNH = Math.max(340, stageH - PTOP - 76);
    const r4 = 49,
      y4 = Math.round(Math.min(0.84 * stageH, stageH - r4 - 24)),
      maxHubY = y4 - r4 - 28 - 268;
    hubY0 = Math.round(clamp(stageH * 0.2, 44, Math.max(44, maxHubY)));
    REST = [
      [0.20, Math.round(0.27 * stageH), 104, 104, 0],
      [0.80, Math.round(0.27 * stageH), 108, 108, 0],
      [0.23, Math.round(0.65 * stageH), 124, 124, 1],
      [0.77, Math.round(0.65 * stageH), 128, 128, 1],
      [0.50, y4, r4 * 2, r4 * 2, 1]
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
    el.style.setProperty('--orb-d', REST[i][2] + 'px');
    return {
      el,
      i,
      face,
      bd: el.querySelector('.bd'),
      scEl: el.querySelector('.sc'),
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
      chamberMode: false,
      morphing: false,
      _morphPlan: null,
      _animTok: 0,
      _ringT: 0,
      _closeT: 0,
      _switchT: 0,
      _switchFade: 0,
      _switchInAt: -9,
      _noRing: false,
      _svgTr: '',
      _ttOpS: '',
      _fsOpS: '',
      _yieldT: 0,
      _openAt: -9,
      _closeAt: -9,
      _glPm: -9,
      _lastScMore: false,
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
  const otherRects = otherGlass.map(el => ({ el, r: null, _glPm: -9 }));
  const mobAnims = new WeakMap(),
    allMobAnims = new Set();
  let morphT = 0,
    stHT = 0,
    lastEmSync = -9,
    yieldStartMs = -1,
    hubMorph = null,
    hubAnimTok = 0;

  const syncOrbVars = () => {
    for (let i = 0; i < sats.length; i++) {
      sats[i].el.style.setProperty('--orb-d', REST[i][2] + 'px');
    }
  };
  const syncScrollCue = s => {
    if (!s || !s.scEl) return;
    const more = s.scEl.scrollHeight > s.scEl.clientHeight + 4 && s.scEl.scrollTop + s.scEl.clientHeight < s.scEl.scrollHeight - 4;
    if (s._lastScMore !== more) {
      s._lastScMore = more;
      s.scEl.classList.toggle('has-more', more);
    }
  };
  sats.forEach(s => {
    if (s.scEl) s.scEl.addEventListener('scroll', () => syncScrollCue(s), { passive: true });
  });

  const morphStart = (durMs = 540) => {
    srDirty = true;
    stage.classList.add('morphing');
    clearTimeout(morphT);
    const tok = ++youExpandTok;
    if (isMob && typeof PIQPerf !== 'undefined' && PIQPerf.beginExpand) {
      PIQPerf.beginExpand('you', durMs + 40);
    }
    morphT = setTimeout(() => {
      if (tok !== youExpandTok) return;
      stage.classList.remove('morphing');
      srDirty = true;
      if (isMob && typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) {
        PIQPerf.endExpand('you');
      }
    }, isMob ? durMs : 980);
  };
  const clearSatTimers = s => {
    if (s._closeT) {
      clearTimeout(s._closeT);
      s._closeT = 0;
    }
    if (s._switchT) {
      clearTimeout(s._switchT);
      s._switchT = 0;
    }
    if (s._ringT) {
      clearTimeout(s._ringT);
      s._ringT = 0;
    }
  };
  const fadeOut = (el, isSwitch = false) => {
    const s = sats.find(t => t.el === el);
    if (!s) return;
    clearSatTimers(s);
    if (!isMob) {
      s.fx = s.cx - s.w / 2;
      s.fy = s.cy - s.h / 2;
      s.fz = true;
    }
    s._closeAt = performance.now();
    if (isMob) {
      if (isSwitch) {
        el.classList.remove('closing');
        el.classList.add('switching-out');
      } else {
        el.classList.remove('switching-out');
        el.classList.add('closing');
      }
      return;
    }
    el.classList.remove('switching-out');
    el.classList.add('closing');
    s._closeT = setTimeout(() => {
      s._closeT = 0;
      el.classList.remove('closing');
      s.fz = false;
      s.bd.style.transform = '';
    }, 700);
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
        isMob
          ? [
              { opacity: 0, transform: 'translate3d(0,4px,0) scale(.98)' },
              { opacity: 1, transform: 'translate3d(0,0,0) scale(1)' }
            ]
          : [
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
  // ---------- 1B++ mobile fixed-chamber compositor helpers (zero layout / mask / blur reallocation)
  function enterChamberBox(s) {
    if (!isMob || s.chamberMode) return;
    s.chamberMode = true;
    const st = s.el.style,
      wS = state.W.toFixed(1) + 'px',
      hS = PNH.toFixed(1) + 'px',
      brS = '34px 34px 34px 14px';
    s._w = wS;
    s._h = hS;
    s._br = brS;
    st.width = wS;
    st.height = hS;
    st.borderRadius = brS;
    st.contain = 'strict';
    if (core.glassLightPrime) core.glassLightPrime(s.el);
    setGlassLight(s.el, state.W * 0.35, 86, 0, state.W, PNH);
    s._glPx = -9;
    s._glPm = -9;
  }
  function exitChamberBox(s) {
    if (!isMob) return;
    s.chamberMode = false;
    const R = REST[s.i][2],
      st = s.el.style,
      wS = R.toFixed(1) + 'px',
      hS = R.toFixed(1) + 'px';
    s._w = wS;
    s._h = hS;
    s._br = '50%';
    st.width = wS;
    st.height = hS;
    st.borderRadius = '50%';
    st.contain = '';
    s._glPx = -9;
    s._glPm = -9;
    if (s.el && s.el._gl && s.el._gl.s) {
      const mid = R * 0.5;
      s.el._gl.px = mid;
      s.el._gl.py = mid;
      s.el._gl.s.style.transform = `translate3d(${mid.toFixed(1)}px,${mid.toFixed(1)}px,0) scale(4.0625)`;
    }
    if (s.face) {
      s._fTr = 'translate3d(-50%,-50%,0)';
      s.face.style.transform = 'translate3d(-50%,-50%,0)';
    }
  }

  // ---------- Compositor-locked mobile WAAPI morph engine (k=170, c=16 spring, zero JS rAF scale() churn)
  const SUPPORTS_LINEAR_EASE =
    typeof CSS !== 'undefined' && typeof CSS.supports === 'function' && CSS.supports('animation-timing-function', 'linear(0, 1)');
  function makeSpringCurve(k, c, durSec, steps = 28) {
    const al = c * 0.5,
      wd = Math.sqrt(Math.max(1e-6, k - al * al)),
      rawEnd = 1 - Math.exp(-al * durSec) * (Math.cos(wd * durSec) + (al / wd) * Math.sin(wd * durSec)),
      invEnd = Math.abs(rawEnd) > 1e-4 ? 1 / rawEnd : 1,
      pts = [];
    const evalAt = u => {
      if (u <= 0) return 0;
      if (u >= 1) return 1;
      const t = u * durSec;
      return (1 - Math.exp(-al * t) * (Math.cos(wd * t) + (al / wd) * Math.sin(wd * t))) * invEnd;
    };
    for (let i = 0; i <= steps; i++) pts.push(evalAt(i / steps).toFixed(4));
    return {
      css: SUPPORTS_LINEAR_EASE ? `linear(${pts.join(',')})` : 'cubic-bezier(.18,.92,.26,1)',
      evalAt: SUPPORTS_LINEAR_EASE ? evalAt : u => 1 - Math.pow(1 - clamp(u), 3.2)
    };
  }
  const CHAMBER_BLOOM_CURVE = {
    css: 'cubic-bezier(.16,.84,.28,1)',
    evalAt: u => 1 - Math.pow(1 - clamp(u), 3.4)
  };
  const ORB_CONDENSE_CURVE = {
    css: 'cubic-bezier(.42,.04,.74,1)',
    evalAt: u => {
      const x = clamp(u);
      return x * x * (1.8 - 0.8 * x);
    }
  };
  const CHAMBER_DISSOLVE_CURVE = {
    css: 'cubic-bezier(.32,.08,.56,1)',
    evalAt: u => {
      const x = clamp(u);
      return x * x * (2.2 - 1.2 * x);
    }
  };
  const ORB_BLOOM_SPRING = makeSpringCurve(135, 17.5, 0.44, 24);
  const HUB_CLOSE_SPRING = makeSpringCurve(135, 18.0, 0.68, 28);
  const emitGlint = (cx, cy) => {
    if (reduce || !state.sr) return;
    state.glints.push({ x: state.sr.left + cx, y: state.sr.top + cy, t: state.now });
  };

  function cancelMobAnims(el) {
    if (!el) return;
    const list = mobAnims.get(el);
    if (!list) return;
    for (let i = 0; i < list.length; i++) {
      const a = list[i];
      allMobAnims.delete(a);
      try {
        a.onfinish = null;
        a.oncancel = null;
        a.cancel();
      } catch (_) {}
    }
    mobAnims.delete(el);
  }
  function cancelSatAnims(s) {
    if (!s) return;
    s._animTok++;
    clearSatTimers(s);
    cancelMobAnims(s.el);
    cancelMobAnims(s.face);
    cancelMobAnims(s.svgEl);
    cancelMobAnims(s.ttEl);
    cancelMobAnims(s.fsEl);
    const glRw = s.el && s.el._gl && s.el._gl.r && s.el._gl.r.parentElement;
    if (glRw) cancelMobAnims(glRw);
    s.morphing = false;
    s._morphPlan = null;
  }
  function cancelAllMobAnims() {
    allMobAnims.forEach(a => {
      try {
        a.onfinish = null;
        a.oncancel = null;
        a.cancel();
      } catch (_) {}
    });
    allMobAnims.clear();
    for (let i = 0; i < sats.length; i++) {
      const s = sats[i];
      clearSatTimers(s);
      mobAnims.delete(s.el);
      mobAnims.delete(s.face);
      mobAnims.delete(s.svgEl);
      mobAnims.delete(s.ttEl);
      mobAnims.delete(s.fsEl);
      const glRw = s.el && s.el._gl && s.el._gl.r && s.el._gl.r.parentElement;
      if (glRw) mobAnims.delete(glRw);
      s.morphing = false;
      s._morphPlan = null;
      s._animTok++;
    }
    mobAnims.delete(av);
    mobAnims.delete(nm);
    mobAnims.delete(sbt);
    mobAnims.delete(ebtn);
    const avSw = av && av._gl && av._gl.s && av._gl.s.parentElement;
    if (avSw) mobAnims.delete(avSw);
    hubMorph = null;
    hubAnimTok++;
  }
  function startMobAnim(el, keyframes, opts, onDone) {
    if (!el || reduce || typeof el.animate !== 'function') {
      if (onDone) onDone();
      return null;
    }
    let anim;
    try {
      anim = el.animate(keyframes, Object.assign({ fill: 'forwards' }, opts));
    } catch (_) {
      if (onDone) onDone();
      return null;
    }
    let list = mobAnims.get(el);
    if (!list) {
      list = [];
      mobAnims.set(el, list);
    }
    list.push(anim);
    allMobAnims.add(anim);
    anim.onfinish = () => {
      allMobAnims.delete(anim);
      const arr = mobAnims.get(el);
      if (arr) {
        const idx = arr.indexOf(anim);
        if (idx >= 0) arr.splice(idx, 1);
        if (!arr.length) mobAnims.delete(el);
      }
      if (onDone) onDone();
      try {
        anim.cancel();
      } catch (_) {}
    };
    return anim;
  }
  function parseMatrix2D(tr) {
    if (!tr || tr === 'none') return null;
    if (tr.startsWith('matrix(')) {
      const p = tr.slice(7, -1).split(',').map(Number);
      if (p.length >= 6 && p.every(Number.isFinite)) return { sx: p[0], sy: p[3], tx: p[4], ty: p[5] };
    } else if (tr.startsWith('matrix3d(')) {
      const p = tr.slice(9, -1).split(',').map(Number);
      if (p.length >= 16 && p.every(Number.isFinite)) return { sx: p[0], sy: p[5], tx: p[12], ty: p[13] };
    }
    return null;
  }
  function captureLiveSat(s) {
    const R = REST[s.i][2];
    if (!s.ready) {
      const gRest = layout(s);
      s.cx = gRest.cx;
      s.cy = gRest.cy;
      s.w = R;
      s.h = R;
      s.ready = true;
    }
    let cx = s.cx,
      cy = s.cy,
      w = Math.max(16, s.w),
      h = Math.max(16, s.h),
      op = s.op,
      faceOp = s.faceOp;
    if (typeof getComputedStyle === 'function') {
      try {
        const cs = getComputedStyle(s.el);
        const m = parseMatrix2D(cs && cs.transform);
        if (m) {
          const boxW = s.chamberMode ? Math.max(1, state.W) : R,
            boxH = s.chamberMode ? Math.max(1, PNH) : R;
          cx = m.tx + boxW * 0.5;
          cy = m.ty + boxH * 0.5;
          w = Math.max(16, boxW * Math.abs(m.sx || 1));
          h = Math.max(16, boxH * Math.abs(m.sy || 1));
        }
        const oVal = cs ? parseFloat(cs.opacity) : NaN;
        if (Number.isFinite(oVal)) op = clamp(oVal);
        if (s.face) {
          const fcs = getComputedStyle(s.face);
          const foVal = fcs ? parseFloat(fcs.opacity) : NaN;
          if (Number.isFinite(foVal)) faceOp = clamp(foVal);
        }
      } catch (_) {}
    }
    return { cx, cy, w, h, op, faceOp };
  }
  function ensureNmMetrics() {
    if (nmDirty && !PG.classList.contains('entering') && nm.offsetWidth > 0) {
      nm.style.fontSize = '52px';
      nmRefW = nm.offsetWidth;
      nmRefFs = 52;
      nmDirty = false;
      _nmFs = '';
    }
    const baseFs = nmRefW > 0 && nmRefW * 1.04 > state.W - 36 ? (52 * (state.W - 36)) / (nmRefW * 1.04) : 52,
      openMax = state.W - 78,
      openFs =
        nmRefW > 0 && nmRefW * (24 / 52) * 1.04 > openMax ? (24 * openMax) / (nmRefW * (24 / 52) * 1.04) : 24;
    return { baseFs, openFs, openSc: openFs / baseFs };
  }
  function buildCounterScaleFrames(sx0, sy0, sx1, sy1, curve, fracDur, opFrom, opTo, samples = 12) {
    const frames = [];
    for (let k = 0; k <= samples; k++) {
      const f = k / samples,
        p = curve.evalAt(f * fracDur),
        sx = Math.max(0.08, lerp(sx0, sx1, p)),
        sy = Math.max(0.08, lerp(sy0, sy1, p)),
        frame = {
          offset: f,
          transform: `translate3d(-50%,-50%,0) scale(${(1 / sx).toFixed(4)},${(1 / sy).toFixed(4)})`
        };
      if (opFrom != null && opTo != null) frame.opacity = Number(lerp(opFrom, opTo, f).toFixed(3));
      frames.push(frame);
    }
    return frames;
  }
  function resetFaceSubparts(s, docked) {
    if (s.svgEl) {
      const svgTr = docked ? `translate3d(0,${s.dy.toFixed(1)}px,0)` : '';
      s._svgTr = svgTr;
      s.svgEl.style.transform = svgTr;
    }
    if (s.ttEl) {
      const ttS = docked ? '0' : '';
      s._ttOpS = ttS;
      s.ttEl.style.opacity = ttS;
    }
    if (s.fsEl) {
      const fsS = docked ? '0' : '';
      s._fsOpS = fsS;
      s.fsEl.style.opacity = fsS;
    }
    s.ttOp = docked ? 0 : 1;
    s.fsOp = docked ? 0 : 0.55;
  }
  function snapMobRestOrb(s, g) {
    const R = REST[s.i][2],
      restTr = `translate3d(${(g.cx - R * 0.5).toFixed(1)}px,${(g.cy - R * 0.5).toFixed(1)}px,0)`;
    exitChamberBox(s);
    s.cx = g.cx;
    s.cy = g.cy;
    s.w = R;
    s.h = R;
    s.vx = s.vy = s.vw = s.vh = 0;
    s.e = 0;
    s.m = 0;
    s.op = 1;
    s.faceOp = 1;
    s._tr = restTr;
    s._elOp = '';
    s._fOp = '1.000';
    s._z = '1';
    s._rwOp = '1';
    s._noRing = false;
    s.el.style.transform = restTr;
    s.el.style.opacity = '';
    s.el.style.pointerEvents = '';
    s.el.style.zIndex = '1';
    s.el.classList.remove('closing', 'switching-out');
    s.face.inert = false;
    s.bd.inert = true;
    s.face.classList.remove('no-ring');
    s.face.style.opacity = '';
    resetFaceSubparts(s, false);
    const glRw = s.el._gl && s.el._gl.r && s.el._gl.r.parentElement;
    if (glRw) glRw.style.opacity = '';
  }
  function snapMobDockOrb(s, g) {
    const R = REST[s.i][2],
      sc = 52 / R,
      inv = R / 52,
      dockTr = `translate3d(${(g.cx - R * 0.5).toFixed(1)}px,${(g.cy - R * 0.5).toFixed(1)}px,0) scale(${sc.toFixed(4)},${sc.toFixed(4)})`,
      fTr = `translate3d(-50%,-50%,0) scale(${inv.toFixed(4)},${inv.toFixed(4)})`;
    exitChamberBox(s);
    s.cx = g.cx;
    s.cy = g.cy;
    s.w = 52;
    s.h = 52;
    s.vx = s.vy = s.vw = s.vh = 0;
    s.e = 0;
    s.m = 1;
    s.op = 1;
    s.faceOp = 1;
    s._tr = dockTr;
    s._fTr = fTr;
    s._elOp = '';
    s._fOp = '1.000';
    s._z = '1';
    s._rwOp = '1';
    s._noRing = false;
    s.el.style.transform = dockTr;
    s.el.style.opacity = '';
    s.el.style.pointerEvents = '';
    s.el.style.zIndex = '1';
    s.el.classList.remove('closing', 'switching-out');
    s.face.inert = false;
    s.bd.inert = true;
    s.face.classList.remove('no-ring');
    s.face.style.transform = fTr;
    s.face.style.opacity = '';
    resetFaceSubparts(s, true);
    const glRw = s.el._gl && s.el._gl.r && s.el._gl.r.parentElement;
    if (glRw) glRw.style.opacity = '';
  }

  function runMobMorph(kind, activeIdx, prevIdx) {
    if (!isMob) return;
    const nowMs = performance.now(),
      dur = kind === 'open' ? 740 : kind === 'close' ? 680 : 640,
      sibCurve = kind === 'close' ? HUB_CLOSE_SPRING : CHAMBER_BLOOM_CURVE,
      CW = Math.max(1, state.W),
      CH = Math.max(1, PNH);

    // Snapshot live visual positions BEFORE cancelling active WAAPI animations or mutating box size
    const live = sats.map(captureLiveSat);
    let livePm = state.pm;
    if (hubMorph) {
      const u = clamp((nowMs - hubMorph.t0) / hubMorph.dur);
      livePm = clamp(lerp(hubMorph.fromPm, hubMorph.toPm, hubMorph.curve.evalAt(u)), 0, 1);
    }

    // 1. Active opening / switching-in: Celestial Singularity Handoff (Zero-Opacity Swap, max_scale = 1.000)
    if ((kind === 'open' || kind === 'switch') && activeIdx >= 0) {
      const s = sats[activeIdx],
        L = live[activeIdx],
        g = layout(s),
        R = REST[s.i][2];
      const tgtCx = g.cx,
        tgtCy = g.cy,
        tgtW = g.w,
        tgtH = g.h,
        finalTr = `translate3d(0.0px,${PTOP.toFixed(1)}px,0)`,
        toTr = `translate3d(0.0px,${PTOP.toFixed(1)}px,0) scale(1,1)`;
      cancelSatAnims(s);
      const tok = s._animTok;
      s.el.classList.remove('closing', 'switching-out');
      s._z = '3';
      s.el.style.zIndex = '3';
      s.el.style.pointerEvents = '';
      s.morphing = true;

      if (s.chamberMode) {
        // Mid-flight Stage-1 reversal while still a receding chamber: bloom directly back without shape swap!
        const sc0 = clamp(L.w / CW, 0.4, 1.0),
          revDur = 460,
          fromTr = `translate3d(${(L.cx - CW * 0.5).toFixed(1)}px,${(L.cy - CH * 0.5).toFixed(1)}px,0) scale(${sc0.toFixed(4)},${sc0.toFixed(4)})`;
        s._fTr = 'translate3d(-50%,-50%,0)';
        s._fOp = '0.000';
        s.face.style.transform = s._fTr;
        s.face.style.opacity = '0';
        s.face.classList.add('no-ring');
        s._noRing = true;
        s.faceOp = 0;
        resetFaceSubparts(s, false);
        s._morphPlan = {
          t0: nowMs,
          dur: revDur,
          curve: CHAMBER_BLOOM_CURVE,
          cx0: L.cx,
          cy0: L.cy,
          w0: L.w,
          h0: L.h,
          cx1: tgtCx,
          cy1: tgtCy,
          w1: tgtW,
          h1: tgtH,
          e0: s.e,
          e1: 1,
          m0: 0,
          m1: 0
        };
        startMobAnim(
          s.el,
          [{ transform: fromTr }, { transform: toTr }],
          { duration: revDur, easing: CHAMBER_BLOOM_CURVE.css },
          () => {
            if (tok !== s._animTok) return;
            s.morphing = false;
            s._morphPlan = null;
            s._tr = finalTr;
            s.el.style.transform = finalTr;
            s.el.style.opacity = '';
            s._elOp = '';
            s.op = 1;
            s.cx = tgtCx;
            s.cy = tgtCy;
            s.w = tgtW;
            s.h = tgtH;
            s.vx = s.vy = s.vw = s.vh = 0;
            s.e = 1;
            s.m = 0;
          }
        );
        startMobAnim(s.el, [{ opacity: L.op }, { opacity: 1 }], { duration: 180, easing: 'ease-out' }, () => {
          if (tok !== s._animTok) return;
          s.el.style.opacity = '';
          s._elOp = '';
          s.op = 1;
        });
      } else {
        // Stage 1: True 50% circle orb condenses isotropically to opacity 0 star-seed
        const d1 = kind === 'switch' ? 160 : 200,
          d2 = kind === 'switch' ? 480 : 540,
          arcRatio = kind === 'switch' ? 0.22 : 0.28,
          seedCx = lerp(L.cx, tgtCx, arcRatio),
          seedCy = lerp(L.cy, tgtCy, arcRatio),
          sc0 = clamp(L.w / R, 0.16, 1.3),
          scSeed = kind === 'switch' ? 0.16 : 0.22,
          fromTr = `translate3d(${(L.cx - R * 0.5).toFixed(1)}px,${(L.cy - R * 0.5).toFixed(1)}px,0) scale(${sc0.toFixed(4)},${sc0.toFixed(4)})`,
          seedTr = `translate3d(${(seedCx - R * 0.5).toFixed(1)}px,${(seedCy - R * 0.5).toFixed(1)}px,0) scale(${scSeed.toFixed(4)},${scSeed.toFixed(4)})`;
        s._morphPlan = {
          t0: nowMs,
          dur: d1,
          curve: ORB_CONDENSE_CURVE,
          cx0: L.cx,
          cy0: L.cy,
          w0: L.w,
          h0: L.h,
          cx1: seedCx,
          cy1: seedCy,
          w1: R * scSeed,
          h1: R * scSeed,
          e0: s.e,
          e1: 0.34,
          m0: s.m,
          m1: 0
        };
        s.face.classList.add('no-ring');
        s._noRing = true;
        startMobAnim(
          s.face,
          [{ opacity: L.faceOp }, { opacity: 0 }],
          { duration: kind === 'switch' ? 120 : 140, easing: 'ease-out' },
          () => {
            if (tok !== s._animTok) return;
            s._fTr = 'translate3d(-50%,-50%,0)';
            s._fOp = '0.000';
            s.face.style.transform = s._fTr;
            s.face.style.opacity = '0';
            s.faceOp = 0;
            resetFaceSubparts(s, false);
          }
        );
        startMobAnim(
          s.el,
          [
            { offset: 0, opacity: L.op },
            { offset: 0.6, opacity: Number((L.op * 0.85).toFixed(3)) },
            { offset: 1, opacity: 0 }
          ],
          { duration: d1, easing: 'ease-in' }
        );
        startMobAnim(
          s.el,
          [{ transform: fromTr }, { transform: seedTr }],
          { duration: d1, easing: ORB_CONDENSE_CURVE.css },
          () => {
            if (tok !== s._animTok) return;
            // Invisible singularity handoff at opacity === 0 + starlight glint
            cancelMobAnims(s.el);
            s.el.style.opacity = '0';
            s._elOp = '0.000';
            s.op = 0;
            emitGlint(lerp(L.cx, tgtCx, 0.31), lerp(L.cy, tgtCy, 0.31));
            enterChamberBox(s);
            s._fTr = 'translate3d(-50%,-50%,0)';
            s._fOp = '0.000';
            s.face.style.transform = s._fTr;
            s.face.style.opacity = '0';
            s.faceOp = 0;
            resetFaceSubparts(s, false);
            const bloomRatio = kind === 'switch' ? 0.4 : 0.35,
              bloomScale = kind === 'switch' ? 0.72 : 0.68,
              bCx = lerp(L.cx, tgtCx, bloomRatio),
              bCy = lerp(L.cy, tgtCy, bloomRatio),
              bloomFromTr = `translate3d(${(bCx - CW * 0.5).toFixed(1)}px,${(bCy - CH * 0.5).toFixed(1)}px,0) scale(${bloomScale.toFixed(4)},${bloomScale.toFixed(4)})`;
            s.el.style.transform = bloomFromTr;
            s._tr = bloomFromTr;
            const t2 = performance.now();
            s._morphPlan = {
              t0: t2,
              dur: d2,
              curve: CHAMBER_BLOOM_CURVE,
              cx0: bCx,
              cy0: bCy,
              w0: CW * bloomScale,
              h0: CH * bloomScale,
              cx1: tgtCx,
              cy1: tgtCy,
              w1: tgtW,
              h1: tgtH,
              e0: 0.34,
              e1: 1,
              m0: 0,
              m1: 0
            };
            startMobAnim(
              s.el,
              [
                { offset: 0, opacity: 0 },
                { offset: 0.37, opacity: 1 },
                { offset: 1, opacity: 1 }
              ],
              { duration: d2, easing: 'ease-out' },
              () => {
                if (tok !== s._animTok) return;
                s.el.style.opacity = '';
                s._elOp = '';
                s.op = 1;
              }
            );
            startMobAnim(
              s.el,
              [{ transform: bloomFromTr }, { transform: toTr }],
              { duration: d2, easing: CHAMBER_BLOOM_CURVE.css },
              () => {
                if (tok !== s._animTok) return;
                s.morphing = false;
                s._morphPlan = null;
                s._tr = finalTr;
                s.el.style.transform = finalTr;
                s.el.style.opacity = '';
                s._elOp = '';
                s.op = 1;
                s.cx = tgtCx;
                s.cy = tgtCy;
                s.w = tgtW;
                s.h = tgtH;
                s.vx = s.vy = s.vw = s.vh = 0;
                s.e = 1;
                s.m = 0;
              }
            );
          }
        );
      }
    }

    // 2. Closing active chamber -> Mirror Celestial Singularity Handoff (240ms chamber dissolve -> 440ms true-circle orb bloom)
    if (kind === 'close' && prevIdx >= 0) {
      const s = sats[prevIdx],
        L = live[prevIdx],
        g = layout(s),
        R = REST[s.i][2];
      const tgtCx = g.cx,
        tgtCy = g.cy;
      cancelSatAnims(s);
      const tok = s._animTok;
      const d1 = 240,
        d2 = 440;
      s._z = '2';
      s.el.style.zIndex = '2';
      s.el.style.pointerEvents = '';
      s.morphing = true;

      if (s.chamberMode) {
        // Stage 1: True 34px/14px chamber recedes isotropically (1.0 -> 0.42) & dissolves to opacity 0 while .bd exits 0..160ms
        resetFaceSubparts(s, false);
        s._fOp = '0.000';
        s.face.style.opacity = '0';
        s.faceOp = 0;
        s.face.classList.add('no-ring');
        s._noRing = true;
        const sc0 = clamp(L.w / CW, 0.4, 1.05),
          scEnd = 0.42,
          recCx = lerp(L.cx, tgtCx, 0.32),
          recCy = lerp(L.cy, tgtCy, 0.32),
          fromTr = `translate3d(${(L.cx - CW * 0.5).toFixed(1)}px,${(L.cy - CH * 0.5).toFixed(1)}px,0) scale(${sc0.toFixed(4)},${sc0.toFixed(4)})`,
          recTr = `translate3d(${(recCx - CW * 0.5).toFixed(1)}px,${(recCy - CH * 0.5).toFixed(1)}px,0) scale(${scEnd.toFixed(4)},${scEnd.toFixed(4)})`;
        s._morphPlan = {
          t0: nowMs,
          dur: d1,
          curve: CHAMBER_DISSOLVE_CURVE,
          cx0: L.cx,
          cy0: L.cy,
          w0: L.w,
          h0: L.h,
          cx1: recCx,
          cy1: recCy,
          w1: CW * scEnd,
          h1: CH * scEnd,
          e0: s.e,
          e1: 0.36,
          m0: 0,
          m1: 0
        };
        startMobAnim(
          s.el,
          [
            { offset: 0, opacity: L.op },
            { offset: 0.62, opacity: Number((L.op * 0.52).toFixed(3)) },
            { offset: 1, opacity: 0 }
          ],
          { duration: d1, easing: 'ease-in' }
        );
        startMobAnim(
          s.el,
          [{ transform: fromTr }, { transform: recTr }],
          { duration: d1, easing: CHAMBER_DISSOLVE_CURVE.css },
          () => {
            if (tok !== s._animTok) return;
            // Invisible singularity handoff at opacity === 0 -> true 50% crystal orb bloom
            cancelMobAnims(s.el);
            s.el.classList.remove('closing');
            s.el.style.opacity = '0';
            s._elOp = '0.000';
            s.op = 0;
            emitGlint(lerp(L.cx, tgtCx, 0.68), lerp(L.cy, tgtCy, 0.68));
            exitChamberBox(s);
            resetFaceSubparts(s, false);
            s.face.classList.remove('no-ring');
            s._noRing = false;
            const oCx = lerp(L.cx, tgtCx, 0.72),
              oCy = lerp(L.cy, tgtCy, 0.72),
              orbFromTr = `translate3d(${(oCx - R * 0.5).toFixed(1)}px,${(oCy - R * 0.5).toFixed(1)}px,0) scale(0.2200,0.2200)`,
              orbToTr = `translate3d(${(tgtCx - R * 0.5).toFixed(1)}px,${(tgtCy - R * 0.5).toFixed(1)}px,0) scale(1,1)`;
            s.el.style.transform = orbFromTr;
            s._tr = orbFromTr;
            const t2 = performance.now();
            s._morphPlan = {
              t0: t2,
              dur: d2,
              curve: ORB_BLOOM_SPRING,
              cx0: oCx,
              cy0: oCy,
              w0: R * 0.22,
              h0: R * 0.22,
              cx1: tgtCx,
              cy1: tgtCy,
              w1: R,
              h1: R,
              e0: 0.36,
              e1: 0,
              m0: 0,
              m1: 0
            };
            startMobAnim(
              s.el,
              [
                { offset: 0, opacity: 0 },
                { offset: 0.42, opacity: 1 },
                { offset: 1, opacity: 1 }
              ],
              { duration: d2, easing: 'ease-out' },
              () => {
                if (tok !== s._animTok) return;
                s.el.style.opacity = '';
                s._elOp = '';
                s.op = 1;
              }
            );
            startMobAnim(
              s.el,
              [{ transform: orbFromTr }, { transform: orbToTr }],
              { duration: d2, easing: ORB_BLOOM_SPRING.css },
              () => {
                if (tok !== s._animTok) return;
                s.morphing = false;
                s._morphPlan = null;
                snapMobRestOrb(s, { cx: tgtCx, cy: tgtCy });
              }
            );
            startMobAnim(
              s.face,
              [{ opacity: 0.15 }, { opacity: 1 }],
              { duration: 260, easing: CHAMBER_BLOOM_CURVE.css },
              () => {
                if (tok !== s._animTok) return;
                s._fTr = 'translate3d(-50%,-50%,0)';
                s._fOp = '1.000';
                s.face.style.transform = s._fTr;
                s.face.style.opacity = '';
                s.faceOp = 1;
              }
            );
          }
        );
      } else {
        // Mid-flight reversal while still in circle mode (Open Stage 1 or Close Stage 2): bloom true 50% circle back to rest!
        const sc0 = clamp(L.w / R, 0.18, 1.3),
          orbFromTr = `translate3d(${(L.cx - R * 0.5).toFixed(1)}px,${(L.cy - R * 0.5).toFixed(1)}px,0) scale(${sc0.toFixed(4)},${sc0.toFixed(4)})`,
          orbToTr = `translate3d(${(tgtCx - R * 0.5).toFixed(1)}px,${(tgtCy - R * 0.5).toFixed(1)}px,0) scale(1,1)`;
        s.el.classList.remove('closing');
        s.face.classList.remove('no-ring');
        s._noRing = false;
        resetFaceSubparts(s, false);
        s._morphPlan = {
          t0: nowMs,
          dur: d2,
          curve: ORB_BLOOM_SPRING,
          cx0: L.cx,
          cy0: L.cy,
          w0: L.w,
          h0: L.h,
          cx1: tgtCx,
          cy1: tgtCy,
          w1: R,
          h1: R,
          e0: s.e,
          e1: 0,
          m0: 0,
          m1: 0
        };
        startMobAnim(s.el, [{ opacity: L.op }, { opacity: 1 }], { duration: 200, easing: 'ease-out' }, () => {
          if (tok !== s._animTok) return;
          s.el.style.opacity = '';
          s._elOp = '';
          s.op = 1;
        });
        startMobAnim(
          s.el,
          [{ transform: orbFromTr }, { transform: orbToTr }],
          { duration: d2, easing: ORB_BLOOM_SPRING.css },
          () => {
            if (tok !== s._animTok) return;
            s.morphing = false;
            s._morphPlan = null;
            snapMobRestOrb(s, { cx: tgtCx, cy: tgtCy });
          }
        );
        startMobAnim(
          s.face,
          [{ opacity: L.faceOp }, { opacity: 1 }],
          { duration: 240, easing: CHAMBER_BLOOM_CURVE.css },
          () => {
            if (tok !== s._animTok) return;
            s._fTr = 'translate3d(-50%,-50%,0)';
            s._fOp = '1.000';
            s.face.style.transform = s._fTr;
            s.face.style.opacity = '';
            s.faceOp = 1;
          }
        );
      }
    }

    // 3. Previous active chamber on direct dock switch -> 200ms isotropic recede to opacity 0 -> true 50% dock orb bloom (200..560ms)
    if (kind === 'switch' && prevIdx >= 0 && prevIdx !== activeIdx) {
      const pSat = sats[prevIdx],
        L = live[prevIdx],
        g = layout(pSat),
        pR = REST[prevIdx][2];
      const dockCx = g.cx,
        dockCy = g.cy;
      cancelSatAnims(pSat);
      const tok = pSat._animTok;
      pSat._z = '2';
      pSat.el.style.zIndex = '2';
      pSat.el.style.pointerEvents = '';
      pSat.morphing = true;
      const sc0 = pSat.chamberMode ? clamp(L.w / CW, 0.4, 1.05) : clamp(L.w / pR, 0.16, 1.3),
        boxW = pSat.chamberMode ? CW : pR,
        boxH = pSat.chamberMode ? CH : pR,
        scEnd = pSat.chamberMode ? 0.46 : 0.22,
        recCx = lerp(L.cx, dockCx, 0.24),
        recCy = lerp(L.cy, dockCy, 0.24),
        fromTr = `translate3d(${(L.cx - boxW * 0.5).toFixed(1)}px,${(L.cy - boxH * 0.5).toFixed(1)}px,0) scale(${sc0.toFixed(4)},${sc0.toFixed(4)})`,
        recedeTr = `translate3d(${(recCx - boxW * 0.5).toFixed(1)}px,${(recCy - boxH * 0.5).toFixed(1)}px,0) scale(${scEnd.toFixed(4)},${scEnd.toFixed(4)})`;
      startMobAnim(
        pSat.el,
        [
          { opacity: L.op, transform: fromTr },
          { opacity: 0, transform: recedeTr }
        ],
        { duration: 200, easing: CHAMBER_DISSOLVE_CURVE.css },
        () => {
          if (tok !== pSat._animTok) return;
          snapMobDockOrb(pSat, { cx: dockCx, cy: dockCy });
          const scDock = 52 / pR,
            scStart = scDock * 0.35,
            dockFromTr = `translate3d(${(dockCx - pR * 0.5).toFixed(1)}px,${(dockCy - pR * 0.5).toFixed(1)}px,0) scale(${scStart.toFixed(4)},${scStart.toFixed(4)})`,
            dockToTr = `translate3d(${(dockCx - pR * 0.5).toFixed(1)}px,${(dockCy - pR * 0.5).toFixed(1)}px,0) scale(${scDock.toFixed(4)},${scDock.toFixed(4)})`;
          pSat.el.style.opacity = '0';
          pSat._elOp = '0.000';
          pSat.op = 0;
          startMobAnim(
            pSat.el,
            [
              { offset: 0, opacity: 0, transform: dockFromTr },
              { offset: 0.45, opacity: 1 },
              { offset: 1, opacity: 1, transform: dockToTr }
            ],
            { duration: 360, easing: ORB_BLOOM_SPRING.css },
            () => {
              if (tok !== pSat._animTok) return;
              pSat.morphing = false;
              pSat._morphPlan = null;
              pSat.el.style.opacity = '';
              pSat._elOp = '';
              pSat.op = 1;
              pSat.el.style.transform = dockToTr;
              pSat._tr = dockToTr;
            }
          );
        }
      );
    }

    // 4. Sibling orbs: tail-synced WAAPI rest <-> dock (740ms open / 680ms close / 600ms switch glide)
    const sibDur = kind === 'switch' ? 600 : dur;
    for (let i = 0; i < sats.length; i++) {
      if (i === activeIdx || (kind !== 'open' && i === prevIdx)) continue;
      const tSat = sats[i],
        L = live[i],
        R = REST[i][2],
        g = layout(tSat);
      const tgtCx = g.cx,
        tgtCy = g.cy,
        tgtW = g.w,
        tgtH = g.h,
        toDock = oi >= 0;
      cancelSatAnims(tSat);
      const tok = tSat._animTok;
      tSat.el.classList.remove('closing', 'switching-out');
      if (tSat.chamberMode) exitChamberBox(tSat);
      const sc0x = clamp(L.w / R, 0.2, 2),
        sc0y = clamp(L.h / R, 0.2, 2),
        sc1 = tgtW / R,
        fromTr = `translate3d(${(L.cx - R * 0.5).toFixed(1)}px,${(L.cy - R * 0.5).toFixed(1)}px,0) scale(${sc0x.toFixed(4)},${sc0y.toFixed(4)})`,
        toTr = `translate3d(${(tgtCx - R * 0.5).toFixed(1)}px,${(tgtCy - R * 0.5).toFixed(1)}px,0) scale(${sc1.toFixed(4)},${sc1.toFixed(4)})`;
      tSat._z = '1';
      tSat.el.style.zIndex = '1';
      tSat.el.style.pointerEvents = '';
      tSat.face.classList.remove('no-ring');
      tSat._noRing = false;
      tSat.morphing = true;
      tSat._morphPlan = {
        t0: nowMs,
        dur: sibDur,
        curve: sibCurve,
        cx0: L.cx,
        cy0: L.cy,
        w0: L.w,
        h0: L.h,
        cx1: tgtCx,
        cy1: tgtCy,
        w1: tgtW,
        h1: tgtH,
        e0: tSat.e,
        e1: 0,
        m0: tSat.m,
        m1: toDock ? 1 : 0
      };
      startMobAnim(
        tSat.el,
        [{ transform: fromTr }, { transform: toTr }],
        { duration: sibDur, easing: sibCurve.css },
        () => {
          if (tok !== tSat._animTok) return;
          tSat.morphing = false;
          tSat._morphPlan = null;
          if (toDock) snapMobDockOrb(tSat, { cx: tgtCx, cy: tgtCy });
          else snapMobRestOrb(tSat, { cx: tgtCx, cy: tgtCy });
        }
      );
      if (kind === 'switch') {
        if (L.op < 0.98) {
          startMobAnim(tSat.el, [{ opacity: L.op }, { opacity: 1 }], { duration: 200, easing: 'ease-out' }, () => {
            if (tok !== tSat._animTok) return;
            tSat.el.style.opacity = '';
            tSat._elOp = '';
            tSat.op = 1;
          });
        } else {
          tSat.el.style.opacity = '';
          tSat._elOp = '';
          tSat.op = 1;
        }
        if (Math.abs(sc0x - sc1) > 0.02 || tSat.m < 0.95) {
          const fFrames = buildCounterScaleFrames(sc0x, sc0y, sc1, sc1, sibCurve, 1, null, null, 10);
          startMobAnim(tSat.face, fFrames, { duration: sibDur, easing: 'linear' }, () => {
            if (tok !== tSat._animTok) return;
            const fFinal = `translate3d(-50%,-50%,0) scale(${(R / 52).toFixed(4)},${(R / 52).toFixed(4)})`;
            tSat._fTr = fFinal;
            tSat.face.style.transform = fFinal;
            tSat.face.style.opacity = '';
            tSat._fOp = '1.000';
            tSat.faceOp = 1;
            resetFaceSubparts(tSat, true);
          });
        }
      }
      if (kind === 'open' || kind === 'close') {
        const opFrames =
          kind === 'open'
            ? [
                { offset: 0, opacity: L.op },
                { offset: 0.2, opacity: 0.08 },
                { offset: 0.56, opacity: 0.08 },
                { offset: 0.94, opacity: 1 },
                { offset: 1, opacity: 1 }
              ]
            : [
                { offset: 0, opacity: L.op },
                { offset: 0.18, opacity: 0.08 },
                { offset: 0.48, opacity: 0.08 },
                { offset: 0.94, opacity: 1 },
                { offset: 1, opacity: 1 }
              ];
        startMobAnim(tSat.el, opFrames, { duration: sibDur, easing: 'ease-in-out' }, () => {
          if (tok !== tSat._animTok) return;
          tSat.el.style.opacity = '';
          tSat._elOp = '';
          tSat.op = 1;
        });
        // Paired .face counter-scale keeps 26px SVG crisp inside 52px dock orb
        const fFrames = buildCounterScaleFrames(sc0x, sc0y, sc1, sc1, sibCurve, 1, null, null, 12);
        startMobAnim(tSat.face, fFrames, { duration: sibDur, easing: 'linear' }, () => {
          if (tok !== tSat._animTok) return;
          const fFinal = toDock
            ? `translate3d(-50%,-50%,0) scale(${(R / 52).toFixed(4)},${(R / 52).toFixed(4)})`
            : 'translate3d(-50%,-50%,0)';
          tSat._fTr = fFinal;
          tSat.face.style.transform = fFinal;
          tSat.face.style.opacity = '';
          tSat._fOp = '1.000';
          tSat.faceOp = 1;
        });
        if (tSat.svgEl) {
          const fromSvg = `translate3d(0,${(tSat.m * tSat.dy).toFixed(1)}px,0)`,
            toSvg = toDock ? `translate3d(0,${tSat.dy.toFixed(1)}px,0)` : 'translate3d(0,0px,0)';
          startMobAnim(
            tSat.svgEl,
            [{ transform: fromSvg }, { transform: toSvg }],
            { duration: sibDur, easing: sibCurve.css },
            () => {
              if (tok !== tSat._animTok) return;
              const fin = toDock ? toSvg : '';
              tSat._svgTr = fin;
              tSat.svgEl.style.transform = fin;
            }
          );
        }
        if (tSat.ttEl) {
          const ttFrames = toDock
            ? [
                { offset: 0, opacity: tSat.ttOp },
                { offset: 0.28, opacity: 0 },
                { offset: 1, opacity: 0 }
              ]
            : [
                { offset: 0, opacity: tSat.ttOp },
                { offset: 0.44, opacity: 0 },
                { offset: 0.94, opacity: 1 },
                { offset: 1, opacity: 1 }
              ];
          startMobAnim(tSat.ttEl, ttFrames, { duration: sibDur, easing: 'ease' }, () => {
            if (tok !== tSat._animTok) return;
            tSat._ttOpS = toDock ? '0' : '';
            tSat.ttEl.style.opacity = tSat._ttOpS;
            tSat.ttOp = toDock ? 0 : 1;
          });
        }
        if (tSat.fsEl) {
          const fsFrames = toDock
            ? [
                { offset: 0, opacity: tSat.fsOp },
                { offset: 0.28, opacity: 0 },
                { offset: 1, opacity: 0 }
              ]
            : [
                { offset: 0, opacity: tSat.fsOp },
                { offset: 0.44, opacity: 0 },
                { offset: 0.94, opacity: 0.55 },
                { offset: 1, opacity: 0.55 }
              ];
          startMobAnim(tSat.fsEl, fsFrames, { duration: sibDur, easing: 'ease' }, () => {
            if (tok !== tSat._animTok) return;
            tSat._fsOpS = toDock ? '0' : '';
            tSat.fsEl.style.opacity = tSat._fsOpS;
            tSat.fsOp = toDock ? 0 : 0.55;
          });
        }
      }
    }

    // 5. Hub (#av, #nm, #sbt, #ebtn) tail-synced to exact 740ms open / 680ms close arrival clock
    if (kind === 'open' || kind === 'close') {
      const toPm = kind === 'open' ? 1 : 0,
        avOpenY = Math.round(14 + Math.max(0, stageH - 636) * 0.05),
        { baseFs, openSc } = ensureNmMetrics(),
        nmFsS = baseFs.toFixed(1) + 'px';
      hubAnimTok++;
      const hTok = hubAnimTok;
      cancelMobAnims(av);
      cancelMobAnims(nm);
      cancelMobAnims(sbt);
      cancelMobAnims(ebtn);
      const avSw = av._gl && av._gl.s && av._gl.s.parentElement;
      if (avSw) cancelMobAnims(avSw);

      if (_avW !== '104px') {
        _avW = '104px';
        av.style.width = '104px';
        av.style.height = '104px';
        av.style.transformOrigin = '0 0';
      }
      if (_nmFs !== nmFsS) {
        _nmFs = nmFsS;
        nm.style.fontSize = nmFsS;
      }
      const mkAvTr = (p, withScale) => {
        const x = (CW * 0.5 - 52) * (1 - p),
          y = lerp(hubY0, avOpenY, p) + (p < 0.01 ? lastAvFloat : 0),
          sc = (104 - 56 * p) / 104;
        return withScale
          ? `translate3d(${x.toFixed(1)}px,${y.toFixed(1)}px,0) scale(${sc.toFixed(4)})`
          : `translate3d(${x.toFixed(1)}px,${y.toFixed(1)}px,0)`;
      };
      const mkNmTr = (p, withScale) => {
        const nl = lerp(CW * 0.5, 62, p),
          ny = lerp(hubY0 + 118, avOpenY + 12, p),
          tx = -50 * (1 - p),
          sc = lerp(1, openSc, p);
        return withScale
          ? `translate3d(${nl.toFixed(1)}px,${ny.toFixed(1)}px,0) translateX(${tx.toFixed(2)}%) scale(${sc.toFixed(4)})`
          : `translate3d(${nl.toFixed(1)}px,${ny.toFixed(1)}px,0) translateX(${tx.toFixed(2)}%)`;
      };

      hubMorph = { t0: nowMs, dur, curve: sibCurve, fromPm: livePm, toPm };
      startMobAnim(
        av,
        [{ transform: mkAvTr(livePm, true) }, { transform: mkAvTr(toPm, true) }],
        { duration: dur, easing: sibCurve.css },
        () => {
          if (hTok !== hubAnimTok) return;
          hubMorph = null;
          state.pm = toPm;
          const fin = mkAvTr(toPm, toPm > 0.5);
          _avTr = fin;
          av.style.transform = fin;
        }
      );
      startMobAnim(
        nm,
        [{ transform: mkNmTr(livePm, true) }, { transform: mkNmTr(toPm, true) }],
        { duration: dur, easing: sibCurve.css },
        () => {
          if (hTok !== hubAnimTok) return;
          const fin = mkNmTr(toPm, toPm > 0.5);
          _nmTr = fin;
          nm.style.transform = fin;
        }
      );
      const wHalf = (CW * 0.5).toFixed(1) + 'px';
      if (_sbL !== wHalf) {
        _sbL = wHalf;
        sbt.style.left = wHalf;
      }
      if (_ebL !== wHalf) {
        _ebL = wHalf;
        ebtn.style.left = wHalf;
      }
      const fo0 = clamp(1 - livePm * 2.4),
        fo1 = toPm > 0.5 ? 0 : 1;
      _ebPe = fo1 > 0.5 ? 'auto' : 'none';
      ebtn.style.pointerEvents = _ebPe;
      const sbFrames =
        toPm > 0.5
          ? [
              { offset: 0, opacity: Number((0.6 * fo0).toFixed(3)) },
              { offset: 0.36, opacity: 0 },
              { offset: 1, opacity: 0 }
            ]
          : [
              { offset: 0, opacity: Number((0.6 * fo0).toFixed(3)) },
              { offset: 0.42, opacity: 0 },
              { offset: 0.94, opacity: 0.6 },
              { offset: 1, opacity: 0.6 }
            ];
      const ebFrames =
        toPm > 0.5
          ? [
              { offset: 0, opacity: Number(fo0.toFixed(3)) },
              { offset: 0.36, opacity: 0 },
              { offset: 1, opacity: 0 }
            ]
          : [
              { offset: 0, opacity: Number(fo0.toFixed(3)) },
              { offset: 0.42, opacity: 0 },
              { offset: 0.94, opacity: 1 },
              { offset: 1, opacity: 1 }
            ];
      startMobAnim(sbt, sbFrames, { duration: dur, easing: 'ease' }, () => {
        if (hTok !== hubAnimTok) return;
        const v = (0.6 * fo1).toFixed(3);
        _sbOp = v;
        sbt.style.opacity = v;
      });
      startMobAnim(ebtn, ebFrames, { duration: dur, easing: 'ease' }, () => {
        if (hTok !== hubAnimTok) return;
        const v = fo1.toFixed(3);
        _ebOp = v;
        ebtn.style.opacity = v;
      });
    }
  }

  function applyMobOrb(s, w, h, e, m, zS) {
    // Only invoked when !s.morphing (idle cosmic float / gyro parallax / pulseAt recoil).
    // ZERO scale() mutations: resting orbs stay pure translate3d at R x R; docked/open stay stationary!
    if (oi >= 0) return;
    const st = s.el.style,
      R = REST[s.i][2],
      wS = R.toFixed(1) + 'px',
      trS = `translate3d(${(s.cx - R * 0.5).toFixed(1)}px,${(s.cy - R * 0.5).toFixed(1)}px,0)`;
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
    if (s._tr !== trS) {
      s._tr = trS;
      st.transform = trS;
    }
    if (s._z !== zS) {
      s._z = zS;
      st.zIndex = zS;
    }
  }

  function openZ(i) {
    if (oi === i) return;
    const prevIdx = oi;
    const prev = oi >= 0 ? sats[oi].el : null;
    if (prevIdx === 0 && state.settings && state.settings.closeTiltInfo) state.settings.closeTiltInfo(true);
    const s = sats[i];
    clearSatTimers(s);
    s.el.classList.remove('closing', 'switching-out');
    s._switchFade = 0;
    s._switchInAt = -9;
    s.fz = false;
    s.bd.style.transform = '';
    if (editOpen) setEdit(false);
    oi = i;
    lastActiveSat = i;
    const nowMs = performance.now();
    s._openAt = nowMs;
    if (prevIdx < 0) yieldStartMs = nowMs;
    stage.classList.add('has-open');
    sats.forEach(t => {
      const on = t.i === i;
      t.el.classList.toggle('open', on);
      t.face.inert = on;
      t.bd.inert = !on;
      t.face.setAttribute('aria-expanded', on);
      if (on && t.scEl) {
        t.scEl.scrollTop = 0;
        syncScrollCue(t);
      }
    });
    if (prev && prev !== s.el) fadeOut(prev, prevIdx >= 0 && isMob);
    if (isMob) {
      runMobMorph(prevIdx >= 0 ? 'switch' : 'open', i, prevIdx);
    }
    const sr = state.sr || stage.getBoundingClientRect();
    if (core.glassLightPrime) core.glassLightPrime(s.el);
    setGlassLight(s.el, state.W * 0.35, 86, 0, state.W, PNH);
    wave(sr.left + s.cx, sr.top + s.cy);
    pulseAt(sr.left + s.cx, sr.top + s.cy, 1);
    core.buzz(10);
    morphStart(prevIdx >= 0 ? 640 : 740);
    queueMicrotask(() => {
      if (oi !== i) return;
      if (i === 1) {
        state.ST = core.api.settings().data;
        state.settings.paintSettings(false);
      }
      if (i === 2 && state.transfer.refreshSnapshots) state.transfer.refreshSnapshots();
      if (i === 3) syncVaultZone();
      syncScrollCue(s);
    });
  }
  function closeZ() {
    if (oi < 0) return;
    if (oi === 0 && state.settings && state.settings.closeTiltInfo) state.settings.closeTiltInfo(true);
    const prevIdx = oi;
    const s = sats[oi];
    const sr = state.sr || stage.getBoundingClientRect();
    lastActiveSat = s.i;
    oi = -1;
    yieldStartMs = -1;
    stage.classList.remove('has-open');
    sats.forEach(t => {
      t.el.classList.remove('open');
      t.face.inert = false;
      t.bd.inert = true;
      t.face.setAttribute('aria-expanded', false);
      if (isMob && t !== s) {
        t.el.style.pointerEvents = '';
      }
    });
    if (isMob && typeof PIQPerf !== 'undefined' && PIQPerf.clearOcclusion) {
      PIQPerf.clearOcclusion('you');
    }
    pulseAt(sr.left + state.W / 2, sr.top + state.avCY, 0.8);
    wave(sr.left + state.avCX, sr.top + state.avCY);
    fadeOut(s.el, false);
    if (isMob) runMobMorph('close', -1, prevIdx);
    morphStart(680);
  }
  sats.forEach(s => {
    s.face.onclick = () => openZ(s.i);
    s.el.querySelector('.x').onclick = closeZ;
  });
  stage.addEventListener('click', e => {
    if (e.target === stage || e.target.id === 'pf') closeZ();
  });
  addEventListener('keydown', e => {
    if (e.key === 'Escape') {
      if (licOpen) dismissLicenses();
      else if (state.dS) state.dialog.closeDlg();
      else closeZ();
    }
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
    const isValid = captureGuard();
    const r = await core.api.auth.updateProfile(payload);
    if (!isValid()) return;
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
    licInner = licSheet ? licSheet.querySelector('.lic-inner') : null,
    licClose = PG.querySelector('#lic-close'),
    licBody = PG.querySelector('#lic-body');
  if (licSheet && PG && typeof PG.appendChild === 'function' && licSheet.parentElement && licSheet.parentElement !== PG) {
    PG.appendChild(licSheet);
  }
  let licReqTok = 0,
    licOpen = false,
    licCache = null;

  function restoreLicFocus() {
    try {
      licBtn && licBtn.focus && licBtn.focus({ preventScroll: true });
    } catch (_) {}
  }

  function closeLicenses() {
    licReqTok++;
    licOpen = false;
    if (document.body) document.body.classList.remove('lic-open');
    if (licBtn) licBtn.setAttribute('aria-expanded', 'false');
    if (licSheet) {
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.modal === 'function') {
        PIQMotion.modal(licSheet, licInner, false, { durClose: 0 });
      }
      licSheet.hidden = true;
      licSheet.inert = true;
      licSheet.setAttribute('aria-hidden', 'true');
    }
    if (licBody) {
      licBody.style.opacity = '';
      licBody.textContent = '';
    }
    if (typeof core.syncBackIntercept === 'function') core.syncBackIntercept();
  }

  function dismissLicenses() {
    if (!licOpen) return;
    licOpen = false;
    licReqTok++;
    if (document.body) document.body.classList.remove('lic-open');
    if (licBtn) licBtn.setAttribute('aria-expanded', 'false');
    if (licSheet) {
      licSheet.inert = true;
      licSheet.setAttribute('aria-hidden', 'true');
    }
    const finishDismiss = () => {
      if (licOpen) return;
      if (licBody) {
        licBody.style.opacity = '';
        licBody.textContent = '';
      }
      restoreLicFocus();
      if (typeof core.syncBackIntercept === 'function') core.syncBackIntercept();
    };
    if (licSheet && typeof PIQMotion !== 'undefined' && typeof PIQMotion.modal === 'function') {
      PIQMotion.modal(licSheet, licInner, false, {
        durClose: 640,
        onClose: finishDismiss
      });
    } else {
      if (licSheet) licSheet.hidden = true;
      finishDismiss();
    }
    if (typeof core.syncBackIntercept === 'function') core.syncBackIntercept();
  }

  async function openLicenses() {
    if (!licSheet || !licBody) return;
    const reqTok = ++licReqTok;
    licOpen = true;
    if (document.body) document.body.classList.add('lic-open');
    const isValid =
      core._data && typeof core._data.captureAuthGuard === 'function'
        ? core._data.captureAuthGuard()
        : () => !!(core.api && core.api.auth && core.api.auth.state().authed);
    licBody.scrollTop = 0;
    licBody.style.opacity = '';
    licBody.textContent = licCache != null ? licCache : t('you.licLoading');
    licSheet.inert = false;
    licSheet.setAttribute('aria-hidden', 'false');
    if (licBtn) {
      licBtn.setAttribute('aria-expanded', 'true');
      const r = licBtn.getBoundingClientRect();
      wave(r.left + r.width / 2, r.top + r.height / 2);
    }
    if (licInner && core.glassLightPrime) core.glassLightPrime(licInner);
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.modal === 'function') {
      PIQMotion.modal(licSheet, licInner, true, { durOpen: 780 });
    } else {
      licSheet.hidden = false;
    }
    if (typeof core.syncBackIntercept === 'function') core.syncBackIntercept();
    try {
      (licClose || licBody).focus && (licClose || licBody).focus({ preventScroll: true });
    } catch (_) {}
    if (licCache != null) return;
    try {
      const bridge = core.bridge || (typeof PIQCore !== 'undefined' ? PIQCore : null);
      if (!bridge || typeof bridge.invoke !== 'function') {
        if (reqTok === licReqTok && licOpen && isValid()) licBody.textContent = t('you.licLoadFail');
        return;
      }
      const res = await bridge.invoke('app.licenses', {});
      if (reqTok !== licReqTok || !licOpen || !isValid()) return;
      const txt = res && res.ok && res.result && typeof res.result.text === 'string' ? res.result.text : '';
      const finalTxt = txt.trim() ? txt : t('you.licLoadFail');
      if (txt.trim()) licCache = txt;
      if (reduce) {
        licBody.textContent = finalTxt;
      } else {
        licBody.style.opacity = '0';
        requestAnimationFrame(() => {
          if (reqTok !== licReqTok || !licOpen) return;
          licBody.textContent = finalTxt;
          licBody.scrollTop = 0;
          licBody.style.opacity = '1';
        });
      }
    } catch (_) {
      if (reqTok === licReqTok && licOpen && isValid()) licBody.textContent = t('you.licLoadFail');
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
      dismissLicenses();
      core.buzz(4);
    };
  }
  if (licSheet) {
    licSheet.addEventListener('click', e => {
      if (e.target === licSheet) dismissLicenses();
    });
    licSheet.addEventListener('keydown', e => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        dismissLicenses();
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
    ebtn.textContent = editOpen ? t('ui.cancel') : t('you.edit');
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
    if (!isAuthed()) return;
    if (core.isCur(PGID)) refresh();
    else syncVaultZone();
  });
  core.on('profile', () => {
    if (!isAuthed()) return;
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
    const isValid = captureGuard();
    const prev = core.api.devicePrefs().windowCloseAction === 'tray' ? 'tray' : 'exit';
    if (caExit) caExit.setAttribute('aria-checked', act === 'exit' ? 'true' : 'false');
    if (caTray) caTray.setAttribute('aria-checked', act === 'tray' ? 'true' : 'false');
    const p = pos(btn);
    wave(p.x, p.y);
    pulseAt(p.x, p.y, 0.6);
    core.buzz(6);
    const r = await core.api.prefs.setDevice({ windowCloseAction: act });
    if (!isValid()) return;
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
      const isValid = captureGuard();
      const r = await core.api.auth.disableNoPassphrase();
      if (!isValid()) return;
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
              const ackSnap = typedAck;
              typedAck = '';
              return core.api.auth
                .enableNoPassphrase(pw, {
                  understoodLocalDiskExposure: true,
                  acknowledgedPhrase: ackSnap,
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
                )
                .finally(() => {
                  typedAck = '';
                });
            },
            onNo: () => {
              typedAck = '';
            },
            onScrub: () => {
              typedAck = '';
            }
          })
        };
      },
      onNo: () => {
        typedAck = '';
      },
      onScrub: () => {
        typedAck = '';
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
            },
            onNo: () => {
              cur = '';
            },
            onScrub: () => {
              cur = '';
            }
          })
        };
      },
      onNo: () => {
        cur = '';
      },
      onScrub: () => {
        cur = '';
      }
    });
  }
  $('#pwb').onclick = e => changePassphrase(e.currentTarget);

  $('#lo').onclick = async () => {
    const isValid = captureGuard();
    const p = pos($('#lo'));
    wave(p.x, p.y);
    pulseAt(p.x, p.y, 0.9);
    const r = await core.api.auth.lock();
    if (!r || !r.ok) {
      if (isValid()) say('#prs', (r && r.message) || core.errors.text('INTERNAL_ERROR'));
      return;
    }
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
    if (oi === 1) state.settings.dials.forEach(d => d.draw(t, dt));
    if (oi === 2) state.transfer.drawAir(t, dt);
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
  function snapMobSettledState() {
    if (!isMob || state.W <= 0 || !sats.length || !sats[0].ready) return;
    const CW = state.W,
      wHalf = (CW * 0.5).toFixed(1) + 'px',
      avOpenY = Math.round(14 + Math.max(0, stageH - 636) * 0.05),
      { baseFs, openSc } = ensureNmMetrics(),
      nmFsS = baseFs.toFixed(1) + 'px',
      avSw = av && av._gl && av._gl.s && av._gl.s.parentElement;
    youExpandTok++;
    clearTimeout(morphT);
    stage.classList.remove('morphing');
    if (typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) PIQPerf.endExpand('you');
    if (_avW !== '104px') {
      _avW = '104px';
      av.style.width = '104px';
      av.style.height = '104px';
      av.style.transformOrigin = '0 0';
    }
    _nmFs = nmFsS;
    nm.style.fontSize = nmFsS;
    _sbL = wHalf;
    sbt.style.left = wHalf;
    _ebL = wHalf;
    ebtn.style.left = wHalf;
    if (oi >= 0) {
      state.pm = 1;
      state.avS = 48;
      state.avCX = 24;
      state.avCY = avOpenY + 24;
      _avTr = `translate3d(0.0px,${avOpenY.toFixed(1)}px,0) scale(${(48 / 104).toFixed(4)})`;
      av.style.transform = _avTr;
      _nmTr = `translate3d(62.0px,${(avOpenY + 12).toFixed(1)}px,0) translateX(0.00%) scale(${openSc.toFixed(4)})`;
      nm.style.transform = _nmTr;
      _sbOp = '0.000';
      sbt.style.opacity = '0.000';
      _ebOp = '0.000';
      ebtn.style.opacity = '0.000';
      _ebPe = 'none';
      ebtn.style.pointerEvents = 'none';
      if (avSw) avSw.style.opacity = '0.32';
      sats.forEach(s => {
        const g = layout(s);
        if (s.i === oi) {
          s.el.classList.remove('closing', 'switching-out');
          s.chamberMode = false;
          enterChamberBox(s);
          const openTr = `translate3d(0.0px,${PTOP.toFixed(1)}px,0)`;
          s._tr = openTr;
          s.el.style.transform = openTr;
          s._elOp = '';
          s.el.style.opacity = '';
          s.el.style.pointerEvents = '';
          s.face.inert = true;
          s.bd.inert = false;
          s._z = '3';
          s.el.style.zIndex = '3';
          s._fTr = 'translate3d(-50%,-50%,0)';
          s.face.style.transform = s._fTr;
          s._fOp = '0.000';
          s.face.style.opacity = '0';
          s.face.classList.add('no-ring');
          s._noRing = true;
          s.faceOp = 0;
          s.op = 1;
          resetFaceSubparts(s, false);
          const glRw = s.el._gl && s.el._gl.r && s.el._gl.r.parentElement;
          if (glRw) glRw.style.opacity = '';
          s._rwOp = '1';
          s.cx = g.cx;
          s.cy = g.cy;
          s.w = g.w;
          s.h = g.h;
          s.vx = s.vy = s.vw = s.vh = 0;
          s.e = 1;
          s.m = 0;
        } else {
          snapMobDockOrb(s, g);
        }
      });
    } else {
      state.pm = 0;
      state.avS = 104;
      state.avCX = CW * 0.5;
      state.avCY = hubY0 + 52;
      _avTr = `translate3d(${(CW * 0.5 - 52).toFixed(1)}px,${hubY0.toFixed(1)}px,0)`;
      av.style.transform = _avTr;
      _nmTr = `translate3d(${wHalf},${(hubY0 + 118).toFixed(1)}px,0) translateX(-50.00%)`;
      nm.style.transform = _nmTr;
      _sbOp = '0.600';
      sbt.style.opacity = '0.600';
      _ebOp = '1.000';
      ebtn.style.opacity = '1.000';
      _ebPe = 'auto';
      ebtn.style.pointerEvents = 'auto';
      if (avSw) {
        avSw.style.opacity = '';
        if (av._gl && av._gl.s) {
          av._gl.px = 52;
          av._gl.py = 52;
          av._gl.s.style.transform = 'translate3d(52.0px,52.0px,0) scale(4.0625)';
        }
      }
      sats.forEach(s => {
        const g = layout(s);
        snapMobRestOrb(s, g);
        s.el.style.pointerEvents = '';
        s.face.inert = false;
        s.bd.inert = true;
      });
    }
    if (state.glints) state.glints.length = 0;
  }

  function size() {
    if (isMob) cancelAllMobAnims();
    computeMetrics();
    computeEditClearance();
    applyHubMetrics();
    syncOrbVars();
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
    if (isMob && cw > 0 && sats.length && sats[0].ready) {
      snapMobSettledState();
    }
    srDirty = true;
    nmDirty = true;
    skyOnce = true;
  }
  const pgi = PG.querySelector('.pgi');
  let pgiOx = 0,
    pgiOy = 0,
    wasEntering = false;
  const _emOut = { sx: 1, sy: 1, tx: 0, ty: 0 };
  function parseEnterMatrix(tr) {
    if (!tr || tr === 'none') return null;
    let start = 0,
      is3d = false;
    if (tr.charCodeAt(6) === 40 && tr.startsWith('matrix(')) {
      start = 7;
    } else if (tr.charCodeAt(8) === 40 && tr.startsWith('matrix3d(')) {
      start = 9;
      is3d = true;
    } else {
      return null;
    }
    const end = tr.length - 1;
    if (tr.charCodeAt(end) !== 41) return null;
    const need = is3d ? 16 : 6,
      iSy = is3d ? 5 : 3,
      iTx = is3d ? 12 : 4,
      iTy = is3d ? 13 : 5;
    let sx = NaN,
      sy = NaN,
      tx = NaN,
      ty = NaN,
      pos = start,
      idx = 0;
    while (pos <= end) {
      let comma = tr.indexOf(',', pos);
      if (comma < 0 || comma > end) comma = end;
      if (idx === 0) sx = parseFloat(tr.slice(pos, comma));
      else if (idx === iSy) sy = parseFloat(tr.slice(pos, comma));
      else if (idx === iTx) tx = parseFloat(tr.slice(pos, comma));
      else if (idx === iTy) ty = parseFloat(tr.slice(pos, comma));
      idx++;
      if (comma === end) break;
      pos = comma + 1;
    }
    if (idx !== need || !isFinite(sx) || !isFinite(sy) || !isFinite(tx) || !isFinite(ty)) return null;
    _emOut.sx = sx;
    _emOut.sy = sy;
    _emOut.tx = tx;
    _emOut.ty = ty;
    return _emOut;
  }
  const cpDocRect = (r, sy0) =>
      r
        ? {
            left: r.left,
            top: r.top,
            right: r.right,
            bottom: r.bottom,
            width: r.width,
            height: r.height,
            docTop: r.top + sy0,
            docBottom: r.bottom + sy0
          }
        : null,
    applyScrollRect = (r, sy0) => {
      if (r) {
        r.top = r.docTop - sy0;
        r.bottom = r.docBottom - sy0;
      }
    };
  function syncStageRects() {
    const sy0 = state.scrollY;
    state.sr = cpDocRect(stage.getBoundingClientRect(), sy0);
    for (let i = 0; i < otherRects.length; i++) otherRects[i].r = cpDocRect(otherRects[i].el.getBoundingClientRect(), sy0);
    srDirty = false;
    lastEmSync = state.now;
  }
  function prepareEnter() {
    state.scrollY = window.scrollY || 0;
    syncStageRects();
    if (pgi && typeof getComputedStyle === 'function') {
      const r = pgi.getBoundingClientRect(),
        to = getComputedStyle(pgi).transformOrigin || '',
        spIdx = to.indexOf(' '),
        ox = spIdx >= 0 ? parseFloat(to.slice(0, spIdx)) : parseFloat(to),
        oy = spIdx >= 0 ? parseFloat(to.slice(spIdx + 1)) : NaN;
      pgiOx = r.left + (isFinite(ox) ? ox : 0);
      pgiOy = r.top + (isFinite(oy) ? oy : 0);
    } else {
      pgiOx = 0;
      pgiOy = 0;
    }
    state.pgiOx = pgiOx;
    state.pgiOy = pgiOy;
  }
  function afterEnter() {
    state.enterM = null;
    wasEntering = false;
    state.scrollY = window.scrollY || 0;
    srDirty = true;
    syncStageRects();
    if (state.scene && typeof state.scene.drawSky === 'function') {
      state.scene.drawSky(state.now);
    }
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
    const entering =
      PG.classList.contains('entering') &&
      typeof PIQPerf !== 'undefined' &&
      !!(PIQPerf.isTransitioning && PIQPerf.isTransitioning());
    if (wasEntering && !entering) srDirty = true;
    wasEntering = entering;
    let enterM = null;
    if (entering && pgi && typeof getComputedStyle === 'function') {
      enterM = parseEnterMatrix(getComputedStyle(pgi).transform);
    }
    state.enterM = enterM;
    state.pgiOx = pgiOx;
    state.pgiOy = pgiOy;
    const t = ts / 1000,
      rdt = Math.min(0.25, t - last || 0.016),
      dt = Math.min(0.033, rdt);
    last = t;
    state.now = t;
    state.intro = reduce ? 3 : state.intro + dt * 0.9;
    const animEm = Math.abs(em - (editOpen ? 1 : 0)) > 0.002 || Math.abs(em - lastEm) > 0.002,
      emSettled = !animEm && Math.abs(lastEm - (editOpen ? 1 : 0)) > 0.002;
    if (!entering && (!state.sr || srDirty || emSettled || (animEm && t - lastEmSync >= 0.12))) {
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
    if (!isMob) {
      if (t - state.lastMove > 2.5 && !reduce) {
        state.px = 0.5 + 0.3 * Math.sin(t * 0.35);
        state.py = 0.4 + 0.25 * Math.cos(t * 0.27);
      }
      const pRate = t - state.lastMove > 2.5 ? 4.4 : 9.5;
      const pEase = reduce ? 1 : 1 - Math.exp(-dt * pRate);
      state.spx += (state.px - state.spx) * pEase;
      state.spy += (state.py - state.spy) * pEase;
    } else if (reduce) {
      state.idleMix = 0;
      state.spx = 0.5;
      state.spy = 0.5;
    } else {
      state.idleMix =
        t - state.lastMove > 3.2
          ? Math.min(1, state.idleMix + dt / 2.4)
          : Math.max(0, state.idleMix - dt / 0.45);
      const wIdle = state.idleMix * state.idleMix * (3 - 2 * state.idleMix);
      const ix = 0.5 + 0.22 * Math.sin(t * 0.35),
        iy = 0.5 + 0.18 * Math.cos(t * 0.27);
      const tx = state.px + (ix - state.px) * wIdle,
        ty = state.py + (iy - state.py) * wIdle;
      const pEase = 1 - Math.exp(-dt * 9.0);
      const maxStep = 2.4 * dt;
      state.spx += Math.max(-maxStep, Math.min(maxStep, (tx - state.spx) * pEase));
      state.spy += Math.max(-maxStep, Math.min(maxStep, (ty - state.spy) * pEase));
    }
    const k1 = 1 - Math.exp(-dt * 6),
      nowMs = performance.now();
    if (isMob && hubMorph) {
      const hu = clamp((nowMs - hubMorph.t0) / hubMorph.dur);
      state.pm = clamp(lerp(hubMorph.fromPm, hubMorph.toPm, hubMorph.curve.evalAt(hu)), 0, 1);
    } else {
      state.pm += ((oi >= 0 ? 1 : 0) - state.pm) * k1;
    }
    em += ((editOpen ? 1 : 0) - em) * (1 - Math.exp(-dt * (editOpen ? 5.2 : 4.8)));
    ex = em * edPush;
    const hubY = isMob ? hubY0 : lerp(hubY0, hubEditY, em);
    if (!isMob) {
      const stH = (stageH + ex).toFixed(1) + 'px';
      if (_stH !== stH) {
        _stH = stH;
        stage.style.height = stH;
      }
    }
    const avFloat = isMob && oi < 0 && !editOpen && !reduce ? Math.sin(t * 0.65) * 2.5 : 0,
      avOpenY = isMob ? Math.round(14 + Math.max(0, stageH - 636) * 0.05) : 10;
    if (isMob) lastAvFloat = avFloat;
    state.avS = 104 - 56 * state.pm;
    state.avCX = (state.W / 2 - 52) * (1 - state.pm) + state.avS / 2;
    state.avCY = lerp(hubY, avOpenY, state.pm) + avFloat + state.avS / 2;
    const nl = lerp(state.W / 2, 62, state.pm),
      tx = -50 * (1 - state.pm);
    if (isMob) {
      if (_avW !== '104px') {
        _avW = '104px';
        av.style.width = '104px';
        av.style.height = '104px';
        av.style.transformOrigin = '0 0';
      }
      // Pure translate3d at rest (zero scale() SharedImage churn); WAAPI owns #av during morph
      if (!hubMorph && oi < 0) {
        const avTr = `translate3d(${(state.W / 2 - 52).toFixed(1)}px,${(hubY + avFloat).toFixed(1)}px,0)`;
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
      if (!hubMorph && oi < 0) {
        const { baseFs } = ensureNmMetrics(),
          nmFsS = baseFs.toFixed(1) + 'px',
          nmTr = `translate3d(${(state.W / 2).toFixed(1)}px,${(hubY0 + 118).toFixed(1)}px,0) translateX(-50.00%)`;
        if (_nmFs !== nmFsS) {
          _nmFs = nmFsS;
          nm.style.fontSize = nmFsS;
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
    }
    if (!isMob || !hubMorph) {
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
    const sr = state.sr;
    for (let si = 0; si < sats.length; si++) {
      const s = sats[si],
        g = layout(s);
      if (isMob && s.morphing) {
        // WAAPI owns DOM transform/opacity; evaluate exact trajectory solely to keep you.scene.js synced!
        const plan = s._morphPlan;
        if (plan) {
          const pu = clamp((nowMs - plan.t0) / plan.dur),
            pv = plan.curve.evalAt(pu);
          s.cx = lerp(plan.cx0, plan.cx1, pv);
          s.cy = lerp(plan.cy0, plan.cy1, pv);
          s.w = Math.max(8, lerp(plan.w0, plan.w1, pv));
          s.h = Math.max(8, lerp(plan.h0, plan.h1, pv));
          s.e = clamp(lerp(plan.e0, plan.e1, clamp(pv, 0, 1)));
          s.m = clamp(lerp(plan.m0, plan.m1, clamp(pv, 0, 1)));
        }
        continue;
      }
      if (!s.ready) {
        s.cx = state.avCX;
        s.cy = state.avCY;
        s.w = s.h = isMob ? REST[s.i][2] : 10;
        s.ready = true;
        s.vx = (rnd(s.i, 5) - 0.5) * 400;
        s.vy = (rnd(s.i, 6) - 0.5) * 400;
      }
      if (isMob && oi >= 0) continue;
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
          tw = isMob ? REST[s.i][2] : hit <= 0 ? 10 : g.w,
          th = isMob ? REST[s.i][2] : hit <= 0 ? 10 : g.h;
        s.vx += ((tx - s.cx) * 170 - s.vx * 16) * dt;
        s.cx += s.vx * dt;
        s.vy += ((ty - s.cy) * 170 - s.vy * 16) * dt;
        s.cy += s.vy * dt;
        if (!isMob) {
          s.vw += ((tw - s.w) * 170 - s.vw * 16) * dt;
          s.w += s.vw * dt;
          s.vh += ((th - s.h) * 170 - s.vh * 16) * dt;
          s.h += s.vh * dt;
        } else {
          s.w = tw;
          s.h = th;
          s.vw = 0;
          s.vh = 0;
        }
      }
      const w = Math.max(8, s.w),
        h = Math.max(8, s.h),
        e = clamp((w - REST[s.i][2]) / Math.max(1, state.W - REST[s.i][2])),
        mini = oi >= 0 && oi !== s.i ? 1 : 0;
      s.m += (mini - s.m) * k1;
      s.e = e;
      const q5 = v => Math.round(v * 2) / 2,
        st = s.el.style,
        zS = oi === s.i ? '3' : s.chamberMode ? '2' : '1';
      if (isMob) {
        if (s.chamberMode) exitChamberBox(s);
        applyMobOrb(s, w, h, e, s.m, zS);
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
      } else if (oi >= 0 && sr && state.pm > 0.85) {
        const os = sats[oi],
          ol = sr.left + os.cx - os.w / 2,
          ot = sr.top + os.cy - os.h / 2;
        PIQPerf.setOcclusion('you', ol, ot, ol + os.w, ot + os.h);
      } else if (state.pm <= 0.85 && !state.dS) {
        PIQPerf.clearOcclusion('you');
      }
    }

    if (!isMob) {
      const avRatio = clamp(state.avS / 104, 0.2, 1.35),
        glowS = lerp(avRatio, 1, state.pm).toFixed(3);
      if (_yg !== glowS) {
        _yg = glowS;
        stage.style.setProperty('--you-glow', glowS);
      }
    }
    const scrolling = Math.abs(state.scrollY - lsy) > 2;
    lsy = state.scrollY;
    if (!scrolling && !isMob) {
      const avX = sr.left + state.avCX,
        avY = sr.top + state.avCY,
        gx = lerp(avX, state.spx * state.SW, state.pm),
        gy = lerp(avY, state.spy * state.SH, state.pm),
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
      const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
      const inTrans = !!(perf && perf.isTransitioning && perf.isTransitioning());
      if (!inTrans) {
        for (let i = 0; i < sats.length; i++) {
          const s = sats[i],
            glThr = oi >= 0 && i === oi ? 0.003 : 0.008;
          if (
            isMob &&
            Math.abs(state.spx - (s._glPx ?? -9)) < glThr &&
            Math.abs(state.spy - (s._glPy ?? -9)) < glThr &&
            Math.abs(state.pm - (s._glPm ?? -9)) < 0.01
          )
            continue;
          const gw = isMob && s.chamberMode ? state.W : s.w,
            gh = isMob && s.chamberMode ? PNH : s.h,
            l = sr.left + s.cx - gw / 2,
            tp = sr.top + s.cy - gh / 2;
          if (tp + gh < 0 || tp > state.SH) continue;
          if (fullyOpen && i !== oi) {
            const scx = sr.left + s.cx,
              scy = sr.top + s.cy;
            if (scx >= ol && scx <= or2 && scy >= ot && scy <= ob) continue;
          }
          s._glPx = state.spx;
          s._glPy = state.spy;
          s._glPm = state.pm;
          setGlassLight(s.el, gx - l, gy - tp, Math.atan2(gy - tp - gh / 2, gx - l - gw / 2) * 57.3 + 90, gw, gh);
        }
        for (let i = 0; i < otherRects.length; i++) {
          const oRec = otherRects[i],
            { el, r } = oRec;
          if (
            isMob &&
            Math.abs(state.spx - (oRec._glPx ?? -9)) < 0.008 &&
            Math.abs(state.spy - (oRec._glPy ?? -9)) < 0.008 &&
            Math.abs(state.pm - (oRec._glPm ?? -9)) < 0.01
          )
            continue;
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
          oRec._glPm = state.pm;
          const invAv = isMobAv && state.avS > 1 ? 104 / state.avS : 1,
            lx = (gx - rl) * invAv,
            ly = (gy - rt) * invAv,
            lw = isMobAv ? 104 : rw,
            lh = isMobAv ? 104 : rh;
          setGlassLight(el, lx, ly, Math.atan2(ly - lh / 2, lx - lw / 2) * 57.3 + 90, lw, lh);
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
    const dlgOpen = !!state.dS;
    if (skyOnce || !dlgOpen) {
      state.scene.drawSky(t);
      skyT = t;
      skyOnce = false;
    }
    if (!dlgOpen) {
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
    if (!isAuthed()) return;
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
    if (!e || !core.isCur(PGID) || state.dS) return;
    if (oi >= 0 && oi !== 0) return;
    const k = oi === 0 ? 0.45 : 1;
    state.px = clamp(0.5 + (e.x - 0.5) * k, 0.04, 0.96);
    state.py = clamp(0.5 + (e.y - 0.5) * k, 0.04, 0.96);
    state.lastMove = state.now;
  });

  function resetView() {
    if (isMob) cancelAllMobAnims();
    closeLicenses();
    if (state.dS) state.dialog.closeDlg();
    if (state.settings && state.settings.closeTiltInfo) state.settings.closeTiltInfo(true);
    youExpandTok++;
    clearTimeout(morphT);
    clearTimeout(stHT);
    stage.classList.remove('morphing', 'has-open', 'ed-on');
    ed.classList.remove('open');
    const avSw = av && av._gl && av._gl.s && av._gl.s.parentElement;
    if (avSw) avSw.style.opacity = '';
    const wasEdit = editOpen;
    oi = -1;
    lastActiveSat = -1;
    yieldStartMs = -1;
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
      _avTr = `translate3d(${(state.W / 2 - 52).toFixed(1)}px,${hubY0.toFixed(1)}px,0)`;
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
    if (isMob) {
      _nmL = '0px';
      _nmT = '0px';
      _nmTr = `translate3d(${wH},${(hubY0 + 118).toFixed(1)}px,0) translateX(-50.00%)`;
    } else {
      _nmL = wH;
      _nmT = (hubY0 + 118).toFixed(1) + 'px';
      _nmTr = 'translateX(-50.00%)';
    }
    nm.style.left = _nmL;
    nm.style.top = _nmT;
    nm.style.fontSize = _nmFs;
    nm.style.transform = _nmTr;
    sats.forEach(s => {
      clearSatTimers(s);
      s.el.classList.remove('open', 'closing', 'switching-out');
      s._switchFade = 0;
      s._switchInAt = -9;
      s._openAt = -9;
      s._closeAt = -9;
      s.face.inert = false;
      s.bd.inert = true;
      s.face.setAttribute('aria-expanded', 'false');
      s.fz = false;
      s.bd.style.transform = '';
      if (s.scEl) {
        s.scEl.scrollTop = 0;
        s.scEl.classList.remove('has-more');
        s._lastScMore = false;
      }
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
      st.setProperty('--orb-d', REST[s.i][2] + 'px');
      if (isMob) {
        exitChamberBox(s);
        s.op = 1;
        s.faceOp = 1;
        s.ttOp = 1;
        s.fsOp = 0.55;
        s._fOp = '1.000';
        s._elOp = '';
        s._rwOp = '1';
        s._noRing = false;
        s._svgTr = '';
        s._ttOpS = '';
        s._fsOpS = '';
        s._fTr = 'translate3d(-50%,-50%,0)';
        s.face.classList.remove('no-ring');
        s.face.style.transform = 'translate3d(-50%,-50%,0)';
        s.face.style.opacity = '';
        st.opacity = '';
        st.pointerEvents = '';
        s._glPx = -9;
        const glRw = s.el._gl && s.el._gl.r && s.el._gl.r.parentElement;
        if (glRw) glRw.style.opacity = '';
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
    state.enterM = null;
    wasEntering = false;
    if (state.glints) state.glints.length = 0;
    srDirty = true;
    if (!PG.classList.contains('entering')) syncStageRects();
    if (typeof PIQPerf !== 'undefined') PIQPerf.clearOcclusion('you');
    if (isAuthed()) {
      state.scene.drawSky(state.now);
      state.scene.drawAv(state.now, 0);
    }
    skyT = state.now;
    skyOnce = false;
  }

  function scrubLock() {
    licCache = null;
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
      state.scrollY = v;
      if (!srDirty && state.sr) {
        applyScrollRect(state.sr, v);
        for (let i = 0; i < otherRects.length; i++) applyScrollRect(otherRects[i].r, v);
      } else {
        srDirty = true;
      }
    },
    prepareEnter,
    afterEnter,
    wave,
    resetView,
    refresh
  };
}
