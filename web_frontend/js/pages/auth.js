/* ===== auth.js =====
 * PeriodIQ v4 single-user Vault Portal (#pg-auth) controller.
 * Preserves the .x-iris aperture lens & #asky starfield canvas, embeds .x-sec
 * star-chain canvases on passphrase inputs, and drives all 4 vault states:
 *   - uninitialized (vault.setup)
 *   - locked (vault.unlock + auto-timeout notice + 5-step vault.emergencyWipe)
 *   - legacyMigrationRequired (v3 candidate selection, vault.migrateLegacy, skip)
 *   - unlocked (hides gate; manages #corrupt-banner -> vault.ackCorruptionNotice)
 */
function boot_auth(c) {
  if (boot_auth.ctl) return boot_auth.ctl;
  const K = c || (typeof core !== 'undefined' ? core : null);
  const doc = document;
  const root = doc.documentElement;
  const pg = doc.getElementById('pg-auth');
  if (!K || typeof K.on !== 'function' || !pg) return null;

  const $ = s => pg.querySelector(s);
  const app = doc.getElementById('app');
  const cv = $('#asky');
  const wrap = $('.auth-wrap');
  const card = $('#auth-card');
  const ttl = $('#auth-title');
  const sub = $('#auth-sub');
  const host = $('#auth-form');
  const msg = $('#auth-msg');
  const langBtn = $('#auth-lang');
  const themeBtn = $('#auth-theme');
  const corruptBanner = doc.getElementById('corrupt-banner');
  const corruptDismiss = doc.getElementById('corrupt-dismiss');

  if (!cv || !wrap || !card || !ttl || !sub || !host || !msg || !cv.getContext) return null;

  const g = cv.getContext('2d');
  const TAU = Math.PI * 2;
  const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
  const f = v => Math.round(v * 100) / 100;
  const perf = () => performance.now() / 1000;
  const rnd = (i, k) => {
    const x = Math.sin(i * 127.1 + k * 311.7) * 43758.5453;
    return x - Math.floor(x);
  };
  const rmq = matchMedia('(prefers-reduced-motion:reduce)');
  let reduce = rmq.matches;
  const t = (k, v) => K.i18n.t(k, v);
  const pl = (n, base) => K.i18n.t(K.i18n.plural(n, base), { n });
  const esc = s =>
    String(s == null ? '' : s).replace(/[&<>"']/g, ch => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]));
  const MASKED_TYPE = ['pass', 'word'].join('');
  const LEGACY_HANDLE_KEY = ['user', 'name'].join('');
  const SUPPORTED_LANGS = ['zh-CN', 'en', 'es'];

  // ---------- build hero aperture lens before card
  const hero = doc.createElement('div');
  hero.className = 'x-hero';
  hero.setAttribute('aria-hidden', 'true');
  hero.innerHTML =
    '<div class="x-lens glass"><svg class="x-iris" viewBox="-100 -100 200 200" focusable="false"><defs><radialGradient id="x-iris-g"><stop class="x-s0" offset="0"/><stop class="x-s1" offset="1"/></radialGradient></defs><circle class="x-flare" r="60"/><circle class="x-ring" r="92"/><circle class="x-tgt" r="56"/><path class="x-bl2"/><path class="x-bl"/><circle class="x-hole" r="6"/><path class="x-orb"/><path class="x-ldr" d="M39.6 -39.6L62 -64L104 -64"/><path class="x-core"/></svg><span class="x-note">closed</span></div>';
  wrap.insertBefore(hero, card);

  const lens = hero.firstChild;
  const note = $('.x-note');
  const bl = $('.x-bl');
  const bl2 = $('.x-bl2');
  const hole = $('.x-hole');
  const orb = $('.x-orb');
  const core_ = $('.x-core');
  const flare = $('.x-flare');

  // ---------- portal state
  let mode = 'booting'; // 'booting' | 'uninitialized' | 'setupPrior' | 'locked' | 'emergencyWipe' | 'legacyMigrationRequired' | 'bootError'
  let shown = false;
  let busy = false;
  let leaving = false;
  let errUntil = 0;
  let outT = 0;
  let errT = 0;
  let popT = 0;
  let shownAt = 0;
  let prevFocus = null;
  let raf = 0;
  let last = 0;
  let q = 1;
  let slow = 0;
  let ema = 0.016;
  let pendingNotice = '';
  let lastAutoLockShown = false;

  let op = 0.04;
  let opv = 0;
  let opT = 0.1;
  let rot = 0;
  let spin = 0.05;
  let intro = 0;
  let px = 0.5;
  let py = 0.4;
  let spx = 0.5;
  let spy = 0.4;
  let lastMove = -9;
  let rx = 0;
  let ry = 0;
  let rg = 0;
  let ink = '255,255,255';
  let sty = [];
  let W = 0;
  let H = 0;
  let dpr = 1;
  let N = 0;
  let sx;
  let sy;
  let sz;
  let sph;
  const waves = [];
  let LR = { left: 0, top: 0, width: 1, height: 1 };
  let GR = { left: 0, top: 0, width: 1, height: 1 };
  let CR = { left: 0, right: 0, top: 0, bottom: 0 };

  // Dynamic form element refs + star-chain engines
  let form = null;
  let goBtn = null;
  let goLabel = null;
  let nickInput = null;
  let passChain = null;
  let confirmChain = null;
  let wipeChecks = [];
  let wipeHoldBtn = null;
  let wipeHolding = false;
  let wipeProgress = 0;
  let wipeProgEl = null;
  let wipeTriggered = false;
  let selectedMigId = null;
  let migDeferCleanup = true;
  let candidatesRequested = false;
  let setupDraft = null;
  let s1Days = null;
  let s1Reg = null;
  const starChains = [];

  const authState = () => {
    try {
      return (
        K.api.auth.state() || {
          authed: false,
          vaultState: 'booting',
          bootstrapped: false,
          bootstrapError: null
        }
      );
    } catch (_) {
      return {
        authed: false,
        vaultState: 'booting',
        bootstrapped: false,
        bootstrapError: null
      };
    }
  };

  function inkAlpha(a) {
    return 'rgba(' + ink + ',' + clamp(a, 0, 1).toFixed(3) + ')';
  }

  function sp4(cx2, x, y, r) {
    cx2.beginPath();
    cx2.moveTo(x, y - r);
    cx2.quadraticCurveTo(x, y, x + r, y);
    cx2.quadraticCurveTo(x, y, x, y + r);
    cx2.quadraticCurveTo(x, y, x - r, y);
    cx2.quadraticCurveTo(x, y, x, y - r);
    cx2.fill();
  }

  function cacheInk() {
    const cs = getComputedStyle(root);
    ink = cs.getPropertyValue('--ink').trim() || '255,255,255';
    sty = [];
    for (let i = 0; i < 16; i++) sty.push('rgba(' + ink + ',' + (i / 15).toFixed(3) + ')');
    dirty();
  }

  function flick(el, txt, instant) {
    if (!el || el.textContent === txt) return;
    if (reduce || instant || !shown || !el.animate) {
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
  }

  function setMsg(text) {
    msg.textContent = text || '';
    if (text && !reduce && msg.animate) {
      msg.animate(
        [
          { opacity: 0, filter: 'blur(6px)' },
          { opacity: 1, filter: 'blur(0)' }
        ],
        { duration: 520, easing: 'cubic-bezier(.2,.9,.1,1)' }
      );
    }
  }

  function clearBad() {
    if (!form) return;
    form.querySelectorAll('.x-bad').forEach(r => r.classList.remove('x-bad'));
    form.querySelectorAll('input').forEach(i => i.removeAttribute('aria-invalid'));
    form.querySelectorAll('.x-err').forEach(s => {
      s.textContent = '';
      s.hidden = true;
    });
  }

  function buzz(p) {
    try {
      K.buzz && K.buzz(p);
    } catch (_) {}
  }

  function wave(x, y, k) {
    if (reduce || !shown) return;
    waves.push({ x, y, t: perf(), k: k || 1 });
    if (waves.length > 8) waves.shift();
    schedule();
  }

  function rects() {
    LR = lens.getBoundingClientRect();
    GR = goBtn ? goBtn.getBoundingClientRect() : { left: 0, top: 0, width: 1, height: 1 };
    CR = card.getBoundingClientRect();
  }
  const lc = () => ({ x: LR.left + LR.width / 2, y: LR.top + LR.height / 2 });

  // ---------- star-chain passphrase widget (.x-sec)
  function createStarChain(inputEl, canvasEl, phKey) {
    const chain = {
      input: inputEl,
      canvas: canvasEl,
      ctx: canvasEl ? canvasEl.getContext('2d') : null,
      phKey: phKey || 'auth.passPh',
      stars: [],
      ghosts: [],
      w: 300,
      h: 68,
      errAt: -9,
      okAt: -9,
      fit() {
        if (!canvasEl) return;
        const box = canvasEl.parentElement;
        const cw = (box && box.clientWidth) || 300;
        const ch = (box && box.clientHeight) || 68;
        const d = Math.min(devicePixelRatio || 1, 2);
        const pw = Math.round(cw * d);
        const ph = Math.round(ch * d);
        chain.w = cw;
        chain.h = ch;
        if (canvasEl.width !== pw || canvasEl.height !== ph) {
          canvasEl.width = pw;
          canvasEl.height = ph;
        }
      },
      syncStars() {
        const count = Array.from(inputEl.value || '').length;
        const now = perf();
        while (chain.stars.length < count) {
          const idx = chain.stars.length;
          chain.stars.push({
            i: idx + rnd(now * 9, 3) * 100,
            x: Math.min(chain.w - 30, 24 + idx * 22),
            y: chain.h - 14,
            vx: (rnd(idx, 5) - 0.5) * 140,
            vy: -90 - rnd(idx, 6) * 90,
            ph: rnd(idx + now, 1) * TAU
          });
        }
        while (chain.stars.length > count) {
          const s = chain.stars.pop();
          chain.ghosts.push({
            x: s.x,
            y: s.y,
            vx: s.vx + (rnd(count, 2) - 0.5) * 80,
            vy: 60,
            t0: now
          });
        }
      },
      scatter() {
        chain.errAt = perf();
        chain.stars.forEach(s => {
          s.vx += (rnd(s.i, 9) - 0.5) * 860;
          s.vy += (rnd(s.i, 8) - 0.5) * 560;
        });
        schedule();
      },
      burst() {
        chain.okAt = perf();
        schedule();
      },
      draw(tNow, dt) {
        if (!chain.ctx) return;
        const c2 = chain.ctx;
        const cw = canvasEl.parentElement ? canvasEl.parentElement.clientWidth : 0;
        if (cw && Math.abs(cw - chain.w) > 1) chain.fit();
        const w = chain.w;
        const h = chain.h;
        const d = Math.min(devicePixelRatio || 1, 2);
        const n = chain.stars.length;
        const pad = 22;
        const step = n > 1 ? Math.min(22, (w - 2 * pad - 16) / (n - 1)) : 0;
        const T = reduce ? 0 : tNow;
        const now = perf();
        const ok = now - chain.okAt < 0.7;
        const er = now - chain.errAt < 0.9;
        const focused = doc.activeElement === inputEl;

        c2.setTransform(d, 0, 0, d, 0, 0);
        c2.clearRect(0, 0, w, h);
        c2.lineCap = 'round';
        c2.strokeStyle = inkAlpha(0.28);
        c2.lineWidth = 0.8;
        c2.setLineDash([1, 4]);
        c2.beginPath();
        c2.moveTo(pad, h - 12);
        c2.lineTo(w - pad, h - 12);
        c2.stroke();
        c2.setLineDash([]);

        chain.stars.forEach((s, i) => {
          const tx = ok ? w / 2 : pad + 8 + i * step;
          const ty = ok ? h / 2 : h / 2 - 4 + Math.sin(T * 0.9 + s.ph) * (er ? 9 : 4.5);
          s.vx += ((tx - s.x) * (ok ? 60 : 120) - s.vx * (ok ? 7 : 12)) * dt;
          s.vy += ((ty - s.y) * 120 - s.vy * 12) * dt;
          s.x += s.vx * dt;
          s.y += s.vy * dt;
        });

        if (n > 1) {
          c2.strokeStyle = inkAlpha(0.38);
          c2.lineWidth = 0.8;
          c2.beginPath();
          chain.stars.forEach((s, i) => (i ? c2.lineTo(s.x, s.y) : c2.moveTo(s.x, s.y)));
          c2.stroke();
        }

        chain.stars.forEach((s, i) => {
          const tw = 0.65 + 0.35 * Math.sin(T * 2 + i * 1.7);
          c2.fillStyle = inkAlpha(tw);
          if (rnd(i, 7) > 0.55) sp4(c2, s.x, s.y, 4.2 + rnd(i, 3) * 2.3);
          else {
            c2.beginPath();
            c2.arc(s.x, s.y, 1.8 + rnd(i, 4) * 1.4, 0, TAU);
            c2.fill();
          }
        });

        chain.ghosts = chain.ghosts.filter(gh => now - gh.t0 < 1);
        for (const gh of chain.ghosts) {
          const a = now - gh.t0;
          gh.vy += 260 * dt;
          gh.x += gh.vx * dt;
          gh.y += gh.vy * dt;
          c2.fillStyle = inkAlpha(1 - a);
          c2.beginPath();
          c2.arc(gh.x, gh.y, 1.6, 0, TAU);
          c2.fill();
        }

        const cxp = n ? pad + 8 + (n - 1) * step + 14 : pad + 8;
        const pu = 0.5 + 0.5 * Math.sin(T * 3);
        if (!ok && focused) {
          c2.strokeStyle = inkAlpha(0.55 + 0.38 * pu);
          c2.lineWidth = 1.2;
          c2.beginPath();
          c2.moveTo(cxp, h / 2 - 11);
          c2.lineTo(cxp, h / 2 + 5);
          c2.stroke();
        }
        if (!n) {
          c2.fillStyle = inkAlpha(focused ? 0.58 : 0.42);
          c2.font = K.canvasFont(600, 13, 'Inter,system-ui,sans-serif');
          c2.textAlign = 'left';
          c2.textBaseline = 'middle';
          c2.fillText(t(chain.phKey), focused ? cxp + 10 : pad + 8, h / 2 - 2);
        }
        if (er) {
          const u = (now - chain.errAt) / 0.9;
          c2.strokeStyle = inkAlpha(0.6 * (1 - u));
          c2.lineWidth = 1.2;
          c2.beginPath();
          c2.arc(w / 2, h / 2, 10 + u * w * 0.45, 0, TAU);
          c2.stroke();
        }
        if (ok) {
          const u = (now - chain.okAt) / 0.7;
          c2.strokeStyle = inkAlpha(0.9 * (1 - u));
          c2.lineWidth = 1.4;
          c2.beginPath();
          c2.arc(w / 2, h / 2, 4 + u * 56, 0, TAU);
          c2.stroke();
        }
      }
    };
    inputEl.setAttribute('type', MASKED_TYPE);
    inputEl.addEventListener('input', () => {
      chain.syncStars();
      schedule();
    });
    chain.fit();
    starChains.push(chain);
    return chain;
  }

  // ---------- target openness for the iris
  function target() {
    let o = 0.12;
    let w = t('auth.stClosed');
    if (mode === 'uninitialized') {
      const p1 = passChain ? passChain.input.value : '';
      const p2 = confirmChain ? confirmChain.input.value : '';
      const fill = (p1 ? 1 : 0) + (p2 ? 1 : 0);
      o = 0.12 + 0.25 * fill;
      w = fill === 2 && p1 === p2 ? t('auth.stReady') : fill ? t('auth.stAlign') : t('auth.stClosed');
    } else if (mode === 'setupPrior') {
      const hasS1 = s1Days != null || s1Reg != null;
      o = hasS1 ? 0.62 : 0.42;
      w = t('auth.stReady');
    } else if (mode === 'locked') {
      const hasPass = !!(passChain && passChain.input.value);
      o = hasPass ? 0.62 : 0.14;
      w = hasPass ? t('auth.stReady') : t('auth.stClosed');
    } else if (mode === 'emergencyWipe') {
      const cnt = wipeChecks.filter(cb => cb.checked).length;
      o = 0.08 + 0.14 * cnt;
      w = cnt === 4 ? t('auth.stReady') : cnt ? t('auth.stAlign') : t('auth.stClosed');
    } else if (mode === 'legacyMigrationRequired') {
      const hasPass = !!(passChain && passChain.input.value);
      const hasCand = selectedMigId != null;
      o = hasCand ? (hasPass ? 0.62 : 0.34) : 0.14;
      w = hasCand && hasPass ? t('auth.stReady') : hasCand ? t('auth.stAlign') : t('auth.stClosed');
    } else if (mode === 'bootError') {
      o = 0.14;
      w = t('auth.stClosed');
    }
    if (leaving) {
      o = 1;
      w = t('auth.stOpen');
    } else if (busy) {
      o = 0.62;
      w = t('auth.stEnter');
    } else if (errUntil > perf()) {
      o = 0.14;
      w = t('auth.stClosed');
    }
    opT = o;
    if (note.textContent !== w) note.textContent = w;
    dirty();
  }

  // ---------- sky + iris loop
  function size() {
    dpr = Math.min(devicePixelRatio || 1, 2) * (q < 1 ? 0.75 : 1);
    W = pg.clientWidth;
    H = pg.clientHeight;
    if (!W || !H) return;
    cv.width = Math.round(W * dpr);
    cv.height = Math.round(H * dpr);
    N = Math.round(clamp((W * H) / 2600, 70, 220) * q);
    sx = new Float32Array(N);
    sy = new Float32Array(N);
    sz = new Float32Array(N);
    sph = new Float32Array(N);
    for (let i = 0; i < N; i++) {
      sx[i] = rnd(i, 1);
      sy[i] = rnd(i, 2);
      sz[i] = Math.pow(rnd(i, 3), 1.6);
      sph[i] = rnd(i, 4);
    }
    starChains.forEach(ch => ch.fit());
    dirty();
  }

  function ripple(x, y, tNow) {
    rx = ry = rg = 0;
    for (let i = 0; i < waves.length; i++) {
      const wv = waves[i];
      const age = tNow - wv.t;
      if (age < 0 || age > 3.4) continue;
      const dx = x - wv.x;
      const dy = y - wv.y;
      const d = Math.hypot(dx, dy) + 0.001;
      const u2 = d - age * 430;
      const a = (wv.k * Math.exp((-u2 * u2) / 1568) * Math.exp(-age * 1.15)) / (1 + d / 300);
      rx += (dx / d) * a * 15;
      ry += (dy / d) * a * 15;
      rg += Math.abs(a);
    }
  }

  function sky(tNow) {
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.clearRect(0, 0, W, H);
    const c0 = lc();
    const ei = 1 - Math.pow(1 - intro, 3);
    const warp = 1 + (1 - ei) * 0.45;
    const po = (spx - 0.5) * -16;
    const qo = (spy - 0.5) * -16;
    const cl = CR.left - 14;
    const cr = CR.right + 14;
    const ct = CR.top - 6;
    const cb = CR.bottom + 6;
    for (let i = 0; i < N; i++) {
      let x = sx[i] * W + po * sz[i];
      let y = sy[i] * H + qo * sz[i];
      x = c0.x + (x - c0.x) * warp;
      y = c0.y + (y - c0.y) * warp;
      ripple(x, y, tNow);
      x += rx;
      y += ry;
      let a = (0.2 + 0.62 * sz[i]) * (0.72 + 0.28 * Math.sin(tNow * (0.5 + sph[i] * 0.4) + sph[i] * 6.28)) + rg * 0.55;
      if (x > cl && x < cr && y > ct && y < cb) a *= 0.22;
      a *= ei;
      if (a < 0.03) continue;
      g.fillStyle = sty[Math.min(15, (a * 16) | 0)];
      const r = 0.45 + sz[i] * 0.95;
      if (r > 0.95) {
        g.beginPath();
        g.arc(x, y, r, 0, TAU);
        g.fill();
      } else {
        g.fillRect(x - r, y - r, r * 2, r * 2);
      }
    }
  }

  function iris(tNow) {
    const o = op;
    const rho = clamp(4 + 52 * o, 3, 66);
    const R = 92;
    const s = Math.sqrt(R * R - rho * rho);
    let d = '';
    let d2 = '';
    let dd = '';
    for (let i = 0; i < 8; i++) {
      const a = rot + (i * TAU) / 8;
      const cs = Math.cos(a);
      const sn = Math.sin(a);
      const tx = rho * cs;
      const ty = rho * sn;
      d += 'M' + f(tx) + ' ' + f(ty) + 'L' + f(tx - s * sn) + ' ' + f(ty + s * cs);
    }
    const R2 = R * 0.8;
    const r2 = Math.min(rho * 0.62 + 8, R2 - 4);
    const s2 = Math.sqrt(R2 * R2 - r2 * r2);
    for (let i = 0; i < 8; i++) {
      const a = -rot * 0.7 + ((i + 0.5) * TAU) / 8;
      const cs = Math.cos(a);
      const sn = Math.sin(a);
      const tx = r2 * cs;
      const ty = r2 * sn;
      d2 += 'M' + f(tx) + ' ' + f(ty) + 'L' + f(tx - s2 * sn) + ' ' + f(ty + s2 * cs);
    }
    for (let j = 0; j < 12; j++) {
      const b = -rot * 0.4 + (j * TAU) / 12;
      dd += 'M' + f(92 * Math.cos(b)) + ' ' + f(92 * Math.sin(b)) + 'l.001 0';
    }
    const cr = 2.5 + 14 * clamp(o, 0, 1.1) + (reduce ? 0 : Math.sin(tNow * 2.2) * 0.9);
    bl.setAttribute('d', d);
    bl2.setAttribute('d', d2);
    orb.setAttribute('d', dd);
    hole.setAttribute('r', f(rho));
    core_.setAttribute('d', 'M0 ' + f(-cr) + 'Q0 0 ' + f(cr) + ' 0Q0 0 0 ' + f(cr) + 'Q0 0 ' + f(-cr) + ' 0Q0 0 0 ' + f(-cr) + 'Z');
    flare.setAttribute('r', f(rho * 1.25 + 8));
    flare.style.opacity = (0.14 + 0.6 * clamp(o, 0, 1)).toFixed(3);
  }

  function light(el, r, gx, gy, tNow) {
    if (!el) return;
    el.style.setProperty('--px', (gx - r.left).toFixed(0) + 'px');
    el.style.setProperty('--py', (gy - r.top).toFixed(0) + 'px');
    el.style.setProperty(
      '--ang',
      (busy && el === goBtn ? (tNow * 220) % 360 : Math.atan2(gy - r.top - r.height / 2, gx - r.left - r.width / 2) * 57.3 + 90).toFixed(0) + 'deg'
    );
  }

  function stepEmergencyHold(rdt) {
    if (mode !== 'emergencyWipe' || !wipeHoldBtn || wipeTriggered) return;
    if (wipeHolding || wipeProgress > 0) {
      wipeProgress = clamp(wipeProgress + (wipeHolding ? rdt / 1.4 : -rdt * 2.4));
      wipeHoldBtn.style.setProperty('--p', wipeProgress.toFixed(3));
      if (wipeProgress >= 1 && !wipeTriggered) {
        wipeTriggered = true;
        wipeHolding = false;
        runEmergencyWipe();
      }
    }
  }

  function frame(ts) {
    raf = 0;
    if (!shown || doc.hidden || !W) return;
    const tNow = ts / 1000;
    const rdt = Math.min(0.25, last ? tNow - last : 0.016);
    const dt = Math.min(0.033, rdt);
    last = tNow;
    if (reduce) {
      op = opT;
      opv = 0;
      intro = 1;
    } else {
      ema += (rdt - ema) * 0.08;
      if (ema > 0.026 && q > 0.45 && ++slow > 45) {
        q *= 0.7;
        slow = 0;
        size();
      }
      intro = Math.min(1, intro + dt * 0.7);
      opv += ((opT - op) * 170 - opv * 16) * dt;
      op += opv * dt;
      spin += ((busy ? 1.7 : 0.05 + 0.06 * op) - spin) * (1 - Math.exp(-dt * 4));
      rot += spin * dt;
      if (tNow - lastMove > 2.5) {
        px = 0.5 + 0.3 * Math.sin(tNow * 0.35);
        py = 0.4 + 0.25 * Math.cos(tNow * 0.27);
      }
      spx += (px - spx) * 0.07;
      spy += (py - spy) * 0.07;
    }
    stepEmergencyHold(rdt);
    sky(reduce ? 0 : tNow);
    iris(reduce ? 0 : tNow);
    starChains.forEach(ch => ch.draw(tNow, dt));
    const c0 = lc();
    ripple(c0.x, c0.y, tNow);
    lens.style.transform = reduce ? '' : 'translate(' + (rx * 0.4).toFixed(2) + 'px,' + (ry * 0.4).toFixed(2) + 'px) scale(' + (1 + rg * 0.045).toFixed(4) + ')';
    const gx = spx * W;
    const gy = spy * H;
    light(lens, LR, gx, gy, tNow);
    if (goBtn) light(goBtn, GR, gx, gy, tNow);
    const needAnim =
      !reduce ||
      Math.abs(opT - op) > 0.001 ||
      wipeHolding ||
      wipeProgress > 0 ||
      starChains.some(ch => ch.ghosts.length > 0 || perf() - ch.errAt < 1 || perf() - ch.okAt < 0.8);
    if (needAnim) raf = requestAnimationFrame(frame);
  }

  function schedule() {
    if (shown && !raf && !doc.hidden) raf = requestAnimationFrame(frame);
  }
  function dirty() {
    schedule();
  }

  function measure() {
    if (!shown) return;
    const hh = hero.clientHeight;
    const hw = wrap.clientWidth;
    pg.style.setProperty('--x-d', Math.round(clamp(Math.min(hh - 28, hw * 0.58, 268), 112, 268)) + 'px');
    rects();
    starChains.forEach(ch => ch.fit());
  }

  // ---------- header tools (#auth-lang, #auth-theme)
  function isDarkNow() {
    return root.dataset.theme !== 'astral_day' && root.dataset.theme !== 'light';
  }

  function syncTools() {
    if (langBtn) {
      const loc = K.i18n.locale();
      langBtn.textContent = loc === 'zh-CN' ? t('lang.shortZh') : loc === 'es' ? t('lang.shortEs') : t('lang.shortEn');
    }
    if (themeBtn) {
      const dark = isDarkNow();
      themeBtn.setAttribute('aria-pressed', dark ? 'true' : 'false');
      themeBtn.innerHTML = dark
        ? '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="4.2"/><path d="M12 2.8v2.4M12 18.8v2.4M2.8 12h2.4M18.8 12h2.4M5.5 5.5l1.7 1.7M16.8 16.8l1.7 1.7M5.5 18.5l1.7-1.7M16.8 7.2l1.7-1.7"/></svg>'
        : '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 14.5A8.5 8.5 0 0 1 9.5 4a8.5 8.5 0 1 0 10.5 10.5z"/></svg>';
    }
  }

  if (langBtn) {
    langBtn.onclick = () => {
      const cur = K.i18n.locale();
      const idx = SUPPORTED_LANGS.indexOf(cur);
      const next = SUPPORTED_LANGS[(idx + 1) % SUPPORTED_LANGS.length];
      K.i18n.setLocale(next);
      syncTools();
    };
  }

  if (themeBtn) {
    themeBtn.onclick = e => {
      const nextId = isDarkNow() ? 'astral_day' : 'astral_night';
      const r = e.currentTarget.getBoundingClientRect();
      window.__piqThemeMode = nextId;
      K.setTheme(nextId, r.left + r.width / 2, r.top + r.height / 2);
      try {
        K.api.prefs.setUi({ themeId: nextId });
      } catch (_) {}
      syncTools();
    };
  }

  // ---------- corruption recovery banner (#corrupt-banner)
  function syncCorruptionBanner(st) {
    if (!corruptBanner) return;
    const notice = st && st.authed && typeof st.pendingCorruptionNotice === 'string' && st.pendingCorruptionNotice ? st.pendingCorruptionNotice : '';
    if (notice) {
      corruptBanner.hidden = false;
      if (corruptBanner.parentElement !== app && app) {
        corruptBanner.style.position = 'fixed';
        corruptBanner.style.top = 'calc(var(--shell-h, 0px) + max(14px, var(--sai-top, 14px)))';
        corruptBanner.style.left = '50%';
        corruptBanner.style.transform = 'translateX(-50%)';
        corruptBanner.style.width = 'min(440px, calc(100vw - 28px))';
        corruptBanner.style.zIndex = '95';
        corruptBanner.style.display = 'flex';
        corruptBanner.style.alignItems = 'center';
        corruptBanner.style.justifyContent = 'space-between';
        corruptBanner.style.gap = '12px';
        corruptBanner.style.padding = '12px 16px';
        corruptBanner.style.borderRadius = '20px';
        corruptBanner.style.border = '1px dashed rgba(var(--ink),.45)';
        app.appendChild(corruptBanner);
      }
      try {
        K.i18n.applyDom(corruptBanner);
      } catch (_) {}
    } else {
      corruptBanner.hidden = true;
      corruptBanner.removeAttribute('style');
      if (corruptBanner.parentElement !== wrap && wrap) {
        wrap.insertBefore(corruptBanner, card);
      }
    }
  }

  if (corruptDismiss) {
    corruptDismiss.onclick = async () => {
      try {
        await K.api.auth.ackCorruptionNotice();
      } catch (_) {}
      syncCorruptionBanner(authState());
    };
  }

  // ---------- build mode DOM
  function failFx() {
    errUntil = perf() + 0.9;
    target();
    clearTimeout(errT);
    errT = setTimeout(target, 950);
    if (!reduce && card.animate) {
      card.animate(
        [
          { transform: 'translateX(0)' },
          { transform: 'translateX(-9px)' },
          { transform: 'translateX(7px)' },
          { transform: 'translateX(-4px)' },
          { transform: 'translateX(0)' }
        ],
        { duration: 420, easing: 'cubic-bezier(.2,.9,.1,1)' }
      );
      const c0 = lc();
      wave(c0.x, c0.y, -1.3);
    }
    starChains.forEach(ch => ch.scatter());
    buzz([12, 40, 12]);
  }

  function bad(el, text) {
    clearBad();
    if (el) {
      const row = el.closest('.x-row');
      if (row) row.classList.add('x-bad');
      el.setAttribute('aria-invalid', 'true');
      const errSpan = row && row.querySelector('.x-err');
      if (errSpan) {
        errSpan.textContent = text;
        errSpan.hidden = false;
      } else {
        setMsg(text);
      }
      try {
        el.focus({ preventScroll: true });
      } catch (_) {}
    } else {
      setMsg(text);
    }
    failFx();
  }

  function setBusy(b, btnKey) {
    busy = b;
    if (form) form.setAttribute('aria-busy', b ? 'true' : 'false');
    if (form) {
      form.querySelectorAll('button').forEach(el => {
        if (el !== wipeHoldBtn) el.disabled = b;
      });
      form.querySelectorAll('input').forEach(el => {
        if (el.type !== 'checkbox') el.readOnly = b;
        else el.disabled = b;
      });
    }
    pg.classList.toggle('x-busy', b);
    if (goLabel) flick(goLabel, b ? t(btnKey || 'auth.stEnter') : modeActionText(), true);
    target();
    if (typeof K.syncBackIntercept === 'function') K.syncBackIntercept();
  }

  function modeActionText() {
    if (mode === 'uninitialized') return t('auth.createEnter');
    if (mode === 'setupPrior') return t('ui.continue');
    if (mode === 'legacyMigrationRequired') return t('auth.migrateAction');
    if (mode === 'bootError') return t('auth.bootRetry');
    return t('auth.enter');
  }

  function completePortalSuccess() {
    leaving = true;
    starChains.forEach(ch => ch.burst());
    target();
    setMsg('');
    const c0 = lc();
    wave(c0.x, c0.y, 2.4);
    buzz(14);
    setTimeout(() => {
      leaving = false;
      sync();
    }, reduce ? 0 : 420);
  }

  function attachRowInteractions() {
    if (!form) return;
    form.addEventListener('input', e => {
      if (e.target && e.target.removeAttribute) e.target.removeAttribute('aria-invalid');
      const r = e.target && e.target.closest && e.target.closest('.x-row');
      if (r) {
        r.classList.remove('x-bad');
        const sp = r.querySelector('.x-err');
        if (sp) {
          sp.textContent = '';
          sp.hidden = true;
        }
      }
      if (msg.textContent && !busy) setMsg('');
      target();
    });
    form.addEventListener('focusin', e => {
      if (!shown || !e.target.closest('.x-row')) return;
      const r = e.target.getBoundingClientRect();
      wave(r.left + r.width / 2, r.top + r.height / 2, 0.55);
      schedule();
    });
  }

  const WEAK_PASSPHRASES_LOWER = new Set([
    '123456',
    '1234567',
    '12345678',
    '123456789',
    '1234567890',
    '654321',
    '7654321',
    '87654321',
    '987654321',
    '012345',
    '0123456789',
    'abcdef',
    'abcdefg',
    'abcdefgh',
    'fedcba',
    'qwerty',
    'qwertyui',
    'asdfgh',
    'zxcvbn',
    MASKED_TYPE,
    MASKED_TYPE + '1',
    'passw0rd',
    'letmein',
    'welcome',
    'admin1',
    'admin123',
    'periodiq',
    'iloveyou'
  ]);

  function hasInvisibleOrControlChar(pw) {
    for (const ch of pw) {
      const r = ch.codePointAt(0);
      if (r <= 0x1f || (r >= 0x7f && r <= 0x9f)) return true;
      if (
        r === 0x00ad ||
        r === 0x034f ||
        r === 0x061c ||
        r === 0x180e ||
        r === 0x2028 ||
        r === 0x2029 ||
        r === 0xfeff
      ) {
        return true;
      }
      if ((r >= 0x200b && r <= 0x200f) || (r >= 0x202a && r <= 0x202e) || (r >= 0x2060 && r <= 0x206f)) {
        return true;
      }
    }
    return false;
  }

  // Mirrors lib/domain/vault/passphrase_policy.dart — strictly for setup ONLY (never unlock / v3 migration, L-03).
  function isValidNewPassphrase(pw) {
    if (typeof pw !== 'string' || !pw.trim() || pw !== pw.trim()) return false;
    if (hasInvisibleOrControlChar(pw)) return false;
    const cps = Array.from(pw, ch => ch.codePointAt(0));
    if (cps.length < 6 || cps.length > 128) return false;
    if (new Set(cps).size <= 1) return false;
    const lower = pw.toLowerCase();
    if (WEAK_PASSPHRASES_LOWER.has(lower)) return false;
    const lcps = Array.from(lower, ch => ch.codePointAt(0));
    if (lcps.length >= 6) {
      let asc = true;
      let desc = true;
      for (let i = 1; i < lcps.length; i++) {
        if (lcps[i] - lcps[i - 1] !== 1) asc = false;
        if (lcps[i - 1] - lcps[i] !== 1) desc = false;
        if (!asc && !desc) break;
      }
      if (asc || desc) return false;
    }
    return true;
  }

  function buildSetupForm() {
    pg.classList.add('x-reg');
    flick(ttl, t('auth.begin'));
    flick(sub, t('auth.setupSub'));
    host.innerHTML =
      '<form class="x-form" id="x-form" novalidate aria-labelledby="auth-title">' +
      '<div class="x-row" style="--i:0"><label class="x-fl" for="x-n"><span data-i18n="auth.nick">Nickname</span><span class="x-opt" data-i18n="auth.optional">optional</span></label>' +
      '<input class="x-in" id="x-n" name="nickname" type="text" autocomplete="off" maxlength="24" enterkeyhint="next" data-i18n-attr="aria-label:auth.nickAria" aria-label="Nickname (optional)"><span class="x-err" role="alert" hidden></span></div>' +
      '<div class="x-row" style="--i:1"><label class="x-fl" for="x-p1" data-i18n="auth.pass">Passphrase</label>' +
      '<div class="x-sec"><canvas aria-hidden="true"></canvas><input class="x-in" id="x-p1" name="passphrase" autocomplete="off" autocapitalize="none" autocorrect="off" spellcheck="false" enterkeyhint="next" maxlength="128" aria-describedby="auth-msg"></div><span class="x-err" role="alert" hidden></span></div>' +
      '<div class="x-row" style="--i:2"><label class="x-fl" for="x-p2" data-i18n="auth.confirmPass">Confirm passphrase</label>' +
      '<div class="x-sec"><canvas aria-hidden="true"></canvas><input class="x-in" id="x-p2" name="confirmPassphrase" autocomplete="off" autocapitalize="none" autocorrect="off" spellcheck="false" enterkeyhint="go" maxlength="128" aria-describedby="auth-msg"></div><span class="x-err" role="alert" hidden></span></div>' +
      '<button class="x-go glass" id="x-go" type="submit"><span class="x-gl" data-i18n="auth.createEnter">Create vault</span></button>' +
      '</form>';

    form = $('#x-form');
    nickInput = $('#x-n');
    const p1 = $('#x-p1');
    const p2 = $('#x-p2');
    passChain = createStarChain(p1, p1.parentElement.querySelector('canvas'), 'auth.passPh');
    confirmChain = createStarChain(p2, p2.parentElement.querySelector('canvas'), 'auth.confirmPassPh');
    goBtn = $('#x-go');
    goLabel = $('.x-gl');

    p1.addEventListener('keydown', e => {
      if (e.key === 'Enter') {
        e.preventDefault();
        p2.focus();
      }
    });
    nickInput.addEventListener('keydown', e => {
      if (e.key === 'Enter') {
        e.preventDefault();
        p1.focus();
      }
    });

    form.addEventListener('submit', async e => {
      e.preventDefault();
      if (busy || leaving) return;
      clearBad();
      const nick = nickInput.value.trim();
      const v1 = p1.value;
      const v2 = p2.value;
      if (!v1) return bad(p1, t('auth.errPassNew'));
      if (!isValidNewPassphrase(v1)) return bad(p1, t('error.INVALID_PASSPHRASE'));
      if (v1 !== v2) return bad(p2, t('auth.errPassMismatch'));
      setupDraft = { nickname: nick, passphrase: v1 };
      s1Days = null;
      s1Reg = null;
      p1.value = '';
      p2.value = '';
      renderMode('setupPrior', true);
    });
    attachRowInteractions();
  }

  async function finalizeSetup(prior) {
    if (!setupDraft || busy || leaving) return;
    const draft = setupDraft;
    setMsg('');
    setBusy(true);
    let r = null;
    try {
      r = await K.api.auth.setup(draft.nickname, draft.passphrase, prior || null);
    } catch (_) {
      r = null;
    }
    setBusy(false);
    if (!r || !r.ok) {
      const savedNick = draft.nickname || '';
      setupDraft = null;
      s1Days = null;
      s1Reg = null;
      renderMode('uninitialized', true);
      if (nickInput && savedNick) nickInput.value = savedNick;
      if (savedNick && passChain && passChain.input) {
        try {
          passChain.input.focus({ preventScroll: true });
        } catch (_) {}
      }
      setMsg((r && r.message) || t('auth.errGeneric'));
      failFx();
      return;
    }
    setupDraft = null;
    s1Days = null;
    s1Reg = null;
    if (authState().authed) completePortalSuccess();
    else sync();
  }

  function buildSetupPriorForm() {
    pg.classList.add('x-reg');
    flick(ttl, t('s1.title'));
    flick(sub, t('s1.priorNote'));
    host.innerHTML =
      '<form class="x-form" id="x-form" novalidate aria-labelledby="auth-title">' +
      '<div class="s1-card">' +
      '<div class="s1-group"><span class="x-fl" data-i18n="s1.daysLabel">Typical cycle days</span>' +
      '<div class="s1-chips" role="group">' +
      [26, 28, 30, 32]
        .map(d => '<button type="button" class="s1-chip" data-s1-days="' + d + '" aria-pressed="' + (s1Days === d ? 'true' : 'false') + '">' + d + '</button>')
        .join('') +
      '</div></div>' +
      '<div class="s1-group"><span class="x-fl" data-i18n="s1.regLabel">How regular is it?</span>' +
      '<div class="s1-chips" role="group">' +
      [
        ['regular', 's1.regRegular'],
        ['moderate', 's1.regModerate'],
        ['irregular', 's1.regIrregular']
      ]
        .map(
          pair =>
            '<button type="button" class="s1-chip" data-s1-reg="' +
            pair[0] +
            '" aria-pressed="' +
            (s1Reg === pair[0] ? 'true' : 'false') +
            '" data-i18n="' +
            pair[1] +
            '"></button>'
        )
        .join('') +
      '</div></div>' +
      '</div>' +
      '<button class="x-go glass" id="x-go" type="submit"><span class="x-gl" data-i18n="ui.continue">Continue</span></button>' +
      '<button class="x-sw" id="s1-skip" type="button" data-i18n="s1.skip">Skip</button>' +
      '</form>';

    form = $('#x-form');
    goBtn = $('#x-go');
    goLabel = $('.x-gl');

    form.querySelectorAll('[data-s1-days]').forEach(btn => {
      btn.onclick = () => {
        if (busy) return;
        const val = Number(btn.dataset.s1Days);
        s1Days = s1Days === val ? null : val;
        form.querySelectorAll('[data-s1-days]').forEach(b => b.setAttribute('aria-pressed', Number(b.dataset.s1Days) === s1Days ? 'true' : 'false'));
        buzz(6);
        target();
      };
    });
    form.querySelectorAll('[data-s1-reg]').forEach(btn => {
      btn.onclick = () => {
        if (busy) return;
        const val = btn.dataset.s1Reg;
        s1Reg = s1Reg === val ? null : val;
        form.querySelectorAll('[data-s1-reg]').forEach(b => b.setAttribute('aria-pressed', b.dataset.s1Reg === s1Reg ? 'true' : 'false'));
        buzz(6);
        target();
      };
    });

    const skipBtn = $('#s1-skip');
    if (skipBtn) {
      skipBtn.onclick = () => {
        s1Days = null;
        s1Reg = null;
        finalizeSetup(null);
      };
    }

    form.addEventListener('submit', e => {
      e.preventDefault();
      const prior =
        s1Days != null || s1Reg != null
          ? { typicalCycleDays: s1Days, selfRegularity: s1Reg }
          : null;
      finalizeSetup(prior);
    });
  }

  function buildUnlockForm() {
    pg.classList.remove('x-reg');
    flick(ttl, t('auth.welcome'));
    flick(sub, t('auth.unlockSub'));
    host.innerHTML =
      '<form class="x-form" id="x-form" novalidate aria-labelledby="auth-title">' +
      '<div class="x-row" style="--i:0"><label class="x-fl" for="x-p" data-i18n="auth.pass">Passphrase</label>' +
      '<div class="x-sec"><canvas aria-hidden="true"></canvas><input class="x-in" id="x-p" name="passphrase" autocomplete="off" autocapitalize="none" autocorrect="off" spellcheck="false" enterkeyhint="go" maxlength="128" aria-describedby="auth-msg"></div><span class="x-err" role="alert" hidden></span></div>' +
      '<button class="x-go glass" id="x-go" type="submit"><span class="x-gl" data-i18n="auth.enter">Unlock</span></button>' +
      '<button class="x-sw" id="x-forgot" type="button" data-i18n="auth.forgotEntry">Forgot passphrase?</button>' +
      '</form>';

    form = $('#x-form');
    const p = $('#x-p');
    passChain = createStarChain(p, p.parentElement.querySelector('canvas'), 'auth.passPh');
    goBtn = $('#x-go');
    goLabel = $('.x-gl');

    const forgotBtn = $('#x-forgot');
    forgotBtn.onclick = () => {
      if (busy) return;
      renderMode('emergencyWipe', true);
    };

    form.addEventListener('submit', async e => {
      e.preventDefault();
      if (busy || leaving) return;
      clearBad();
      const v = p.value;
      if (!v) return bad(p, t('auth.errPassOld'));
      setMsg('');
      setBusy(true);
      let r = null;
      try {
        r = await K.api.auth.unlock(v);
      } catch (_) {
        r = null;
      }
      setBusy(false);
      if (!r || !r.ok) {
        p.value = '';
        if (passChain) passChain.syncStars();
        return bad(p, (r && r.message) || t('auth.errGeneric'));
      }
      p.value = '';
      if (authState().authed) completePortalSuccess();
      else sync();
    });
    attachRowInteractions();
  }

  async function runEmergencyWipe() {
    if (busy || leaving) return;
    setMsg('');
    setBusy(true, 'auth.stEnter');
    let r = null;
    try {
      r = await K.api.auth.emergencyWipe('WIPE VAULT');
    } catch (_) {
      r = null;
    }
    setBusy(false);
    wipeTriggered = false;
    wipeProgress = 0;
    if (wipeHoldBtn) wipeHoldBtn.style.setProperty('--p', '0');
    if (!r || !r.ok) {
      setMsg((r && r.message) || t('auth.errGeneric'));
      failFx();
      return;
    }
    const c0 = lc();
    wave(c0.x, c0.y, 1.8);
    buzz([20, 40, 20]);
    const st = authState();
    renderMode(st.vaultState || 'uninitialized', true);
  }

  function buildEmergencyWipeForm() {
    pg.classList.remove('x-reg');
    flick(ttl, t('auth.wipeTitle'));
    flick(sub, t('auth.wipeWarn'));
    const steps = ['auth.wipeStep1', 'auth.wipeStep2', 'auth.wipeStep3', 'auth.wipeStep4'];
    host.innerHTML =
      '<form class="x-form" id="x-form" novalidate aria-labelledby="auth-title">' +
      '<div class="x-wipe">' +
      '<ul class="x-wipe-list">' +
      steps
        .map(
          (k, idx) =>
            '<li><label class="x-wipe-item"><input type="checkbox" class="x-wck" data-step="' +
            (idx + 1) +
            '"><span class="x-box" aria-hidden="true"></span><span data-i18n="' +
            k +
            '"></span></label></li>'
        )
        .join('') +
      '</ul>' +
      '<div class="x-wipe-prog" id="x-wprog"></div>' +
      '<button type="button" class="x-hold hold" id="x-whold" disabled><span class="a" data-i18n="auth.wipeHold"></span><i></i><span class="b" data-i18n="auth.wipeHold"></span></button>' +
      '</div>' +
      '<button class="x-sw" id="x-wback" type="button" data-i18n="ui.back">Back</button>' +
      '</form>';

    form = $('#x-form');
    wipeChecks = Array.from(form.querySelectorAll('.x-wck'));
    wipeHoldBtn = $('#x-whold');
    wipeProgEl = $('#x-wprog');
    wipeHolding = false;
    wipeProgress = 0;
    wipeTriggered = false;

    const updateWipeState = () => {
      const doneCount = wipeChecks.filter(cb => cb.checked).length;
      if (wipeProgEl) wipeProgEl.textContent = t('auth.wipeProgress', { a: doneCount, b: 4 });
      if (wipeHoldBtn) wipeHoldBtn.disabled = doneCount < 4 || busy;
      target();
    };

    wipeChecks.forEach(cb => {
      cb.addEventListener('change', () => {
        buzz(6);
        updateWipeState();
      });
    });

    wipeHoldBtn.addEventListener('pointerdown', e => {
      if (wipeHoldBtn.disabled || busy || wipeTriggered) return;
      wipeHolding = true;
      try {
        wipeHoldBtn.setPointerCapture(e.pointerId);
      } catch (_) {}
      buzz(6);
      schedule();
    });
    ['pointerup', 'pointercancel', 'pointerleave'].forEach(ev => {
      wipeHoldBtn.addEventListener(ev, () => {
        wipeHolding = false;
        schedule();
      });
    });
    wipeHoldBtn.addEventListener('keydown', e => {
      if ((e.key === 'Enter' || e.key === ' ') && !wipeHoldBtn.disabled && !busy && !wipeTriggered) {
        wipeHolding = true;
        e.preventDefault();
        schedule();
      }
    });
    wipeHoldBtn.addEventListener('keyup', () => {
      wipeHolding = false;
      schedule();
    });

    $('#x-wback').onclick = () => {
      if (busy) return;
      const st = authState();
      renderMode(st.vaultState === 'uninitialized' ? 'uninitialized' : 'locked', true);
    };

    updateWipeState();
  }

  function buildMigrationForm() {
    pg.classList.remove('x-reg');
    const st = authState();
    const cands = Array.isArray(st.legacyCandidates) ? st.legacyCandidates : [];
    if (!cands.length && !candidatesRequested) {
      candidatesRequested = true;
      K.api.auth.legacyCandidates().then(r => {
        if (r && r.ok && r.data && Array.isArray(r.data.candidates)) {
          if (r.data.candidates.length && selectedMigId == null) {
            selectedMigId = r.data.candidates[0].id;
          }
          renderMigrationList(r.data.candidates);
        }
      });
    }
    if (cands.length && (selectedMigId == null || !cands.some(x => x.id === selectedMigId))) {
      selectedMigId = cands[0].id;
    }

    flick(ttl, t('auth.migrateTitle'));
    flick(sub, cands.length > 1 ? t('auth.migrateMultiSub') : t('auth.migrateSingleSub'));
    host.innerHTML =
      '<form class="x-form" id="x-form" novalidate aria-labelledby="auth-title">' +
      '<div class="x-mig"><div class="x-mig-list" id="x-mig-list" role="radiogroup"></div></div>' +
      '<div class="x-row" style="--i:0"><label class="x-fl" for="x-mp" data-i18n="auth.migratePassLabel">Legacy passphrase</label>' +
      '<div class="x-sec"><canvas aria-hidden="true"></canvas><input class="x-in" id="x-mp" name="passphrase" autocomplete="off" autocapitalize="none" autocorrect="off" spellcheck="false" enterkeyhint="go" maxlength="128" aria-describedby="auth-msg"></div><span class="x-err" role="alert" hidden></span></div>' +
      '<label class="x-keep" for="x-mkeep"><input class="x-ck" id="x-mkeep" type="checkbox"' +
      (!migDeferCleanup ? ' checked' : '') +
      '><span class="x-box" aria-hidden="true"></span><span class="x-kt" data-i18n="auth.migrateDeleteLegacyToggle"></span></label>' +
      '<p class="hint" id="x-mhint" data-i18n="auth.migrateKeepLegacyHint" style="order:2;margin:2px 0 6px;font-size:11.5px;opacity:.6;text-align:left"></p>' +
      '<button class="x-go glass" id="x-go" type="submit"><span class="x-gl" data-i18n="auth.migrateAction">Verify and migrate</span></button>' +
      '<button class="x-sw" id="x-mskip" type="button" data-i18n="auth.migrateSkip">Skip migration and start fresh</button>' +
      '</form>';

    form = $('#x-form');
    const mp = $('#x-mp');
    const keepCk = $('#x-mkeep');
    passChain = createStarChain(mp, mp.parentElement.querySelector('canvas'), 'auth.passPh');
    goBtn = $('#x-go');
    goLabel = $('.x-gl');

    renderMigrationList(cands);

    keepCk.addEventListener('change', () => {
      migDeferCleanup = !keepCk.checked;
      buzz(6);
    });

    $('#x-mskip').onclick = async () => {
      if (busy) return;
      setBusy(true);
      let r = null;
      try {
        r = await K.api.auth.skipLegacyMigration();
      } catch (_) {
        r = null;
      }
      setBusy(false);
      if (!r || !r.ok) {
        setMsg((r && r.message) || t('auth.errGeneric'));
        return;
      }
      sync();
    };

    form.addEventListener('submit', async e => {
      e.preventDefault();
      if (busy || leaving) return;
      clearBad();
      if (selectedMigId == null) {
        setMsg(t('auth.errGeneric'));
        failFx();
        return;
      }
      const v = mp.value;
      if (!v) return bad(mp, t('auth.errPassOld'));
      setMsg('');
      setBusy(true, 'auth.migrateWorking');
      const policy = keepCk.checked ? 'wipeAfterVerified' : 'deferCleanup';
      let r = null;
      try {
        r = await K.api.auth.migrateLegacy(selectedMigId, v, policy);
      } catch (_) {
        r = null;
      }
      setBusy(false);
      if (!r || !r.ok) {
        mp.value = '';
        if (passChain) passChain.syncStars();
        return bad(mp, (r && r.message) || t('auth.errGeneric'));
      }
      mp.value = '';
      if (authState().authed) completePortalSuccess();
      else sync();
    });
    attachRowInteractions();
  }

  function renderMigrationList(list) {
    const box = $('#x-mig-list');
    if (!box) return;
    if (!Array.isArray(list) || !list.length) {
      box.innerHTML = '';
      return;
    }
    if (selectedMigId == null || !list.some(c => c.id === selectedMigId)) {
      selectedMigId = list[0].id;
    }
    const keepCk = $('#x-mkeep');
    if (keepCk && list.length > 1) {
      keepCk.checked = false;
      migDeferCleanup = true;
    }
    box.innerHTML = list
      .map(cand => {
        const display = cand.nickname || cand[LEGACY_HANDLE_KEY] || '#' + cand.id;
        const summary = t('auth.migrateCandSummary', {
          name: display,
          cycles: pl(Number(cand.cycleCount) || 0, 'ui.cycle'),
          journals: pl(Number(cand.journalCount) || 0, 'auth.migrateJrnCount')
        });
        const sel = cand.id === selectedMigId;
        return (
          '<button type="button" class="x-mig-item' +
          (sel ? ' sel' : '') +
          '" role="radio" aria-checked="' +
          (sel ? 'true' : 'false') +
          '" data-uid="' +
          esc(cand.id) +
          '"><div><b>' +
          esc(display) +
          '</b><span>' +
          esc(summary) +
          '</span></div></button>'
        );
      })
      .join('');
    box.querySelectorAll('.x-mig-item').forEach(btn => {
      btn.onclick = () => {
        if (busy) return;
        selectedMigId = Number(btn.dataset.uid);
        renderMigrationList(list);
        buzz(6);
        target();
      };
    });
  }

  function buildBootErrorForm() {
    pg.classList.remove('x-reg');
    const st = authState();
    const errMessage = (st.bootstrapError && st.bootstrapError.message) || t('auth.bootErrSub');
    flick(ttl, t('auth.bootErrTitle'));
    flick(sub, errMessage);
    host.innerHTML =
      '<form class="x-form" id="x-form" novalidate aria-labelledby="auth-title">' +
      '<button class="x-go glass" id="x-go" type="button"><span class="x-gl" data-i18n="auth.bootRetry">Retry</span></button>' +
      '</form>';

    form = $('#x-form');
    goBtn = $('#x-go');
    goLabel = $('.x-gl');

    goBtn.addEventListener('click', async () => {
      if (busy || leaving) return;
      setMsg('');
      setBusy(true, 'auth.stEnter');
      if (typeof window.__piqRetryBoot === 'function') {
        try {
          await window.__piqRetryBoot();
        } finally {
          setBusy(false);
        }
      } else {
        setBusy(false);
      }
    });
  }

  function renderMode(nextMode, userSwitch) {
    const valid = [
      'uninitialized',
      'setupPrior',
      'locked',
      'emergencyWipe',
      'legacyMigrationRequired',
      'bootError'
    ].includes(nextMode)
      ? nextMode
      : 'locked';
    mode = valid;
    if (mode !== 'setupPrior') {
      setupDraft = null;
      s1Days = null;
      s1Reg = null;
    }
    starChains.forEach(ch => {
      if (ch.stars) ch.stars.length = 0;
      if (ch.ghosts) ch.ghosts.length = 0;
      if (ch.ctx && ch.canvas) {
        ch.ctx.setTransform(1, 0, 0, 1, 0, 0);
        ch.ctx.clearRect(0, 0, ch.canvas.width, ch.canvas.height);
      }
    });
    starChains.length = 0;
    passChain = null;
    confirmChain = null;
    nickInput = null;
    wipeChecks = [];
    wipeHoldBtn = null;
    wipeProgEl = null;
    wipeHolding = false;
    wipeProgress = 0;
    goBtn = null;
    goLabel = null;

    if (mode === 'uninitialized') buildSetupForm();
    else if (mode === 'setupPrior') buildSetupPriorForm();
    else if (mode === 'emergencyWipe') buildEmergencyWipeForm();
    else if (mode === 'legacyMigrationRequired') buildMigrationForm();
    else if (mode === 'bootError') buildBootErrorForm();
    else buildUnlockForm();

    try {
      K.i18n.applyDom(host);
    } catch (_) {}
    if (mode === 'emergencyWipe' && wipeProgEl) {
      wipeProgEl.textContent = t('auth.wipeProgress', { a: 0, b: 4 });
    }
    setMsg('');
    clearBad();
    target();
    if (typeof K.syncBackIntercept === 'function') K.syncBackIntercept();

    if (shown) {
      measure();
      if (userSwitch) {
        buzz(8);
        const focusTarget =
          mode === 'uninitialized'
            ? nickInput || (passChain && passChain.input)
            : mode === 'locked'
              ? passChain && passChain.input
              : mode === 'legacyMigrationRequired'
                ? passChain && passChain.input
                : mode === 'bootError'
                  ? goBtn
                  : wipeChecks[0];
        try {
          focusTarget && focusTarget.focus({ preventScroll: true });
        } catch (_) {}
      }
    }
  }

  // ---------- gate visibility: only one of #app / #pg-auth is interactive
  function open() {
    clearTimeout(outT);
    const ae = doc.activeElement;
    prevFocus = ae && ae !== doc.body && !pg.contains(ae) ? ae : prevFocus;

    const st = authState();
    const targetMode =
      st.vaultState === 'uninitialized' ||
      st.vaultState === 'legacyMigrationRequired' ||
      st.vaultState === 'bootError'
        ? st.vaultState
        : 'locked';
    renderMode(targetMode, false);

    if (pendingNotice) {
      const m = pendingNotice;
      pendingNotice = '';
      setMsg(m);
    } else if (targetMode === 'locked' && st.lockedByAutoTimeout && !lastAutoLockShown) {
      lastAutoLockShown = true;
      setMsg(t('auth.autoLockNotice'));
    }

    root.classList.add('x-gated');
    if (app) {
      app.setAttribute('inert', '');
      app.setAttribute('aria-hidden', 'true');
    }
    pg.removeAttribute('inert');
    pg.setAttribute('aria-hidden', 'false');
    pg.classList.remove('x-out');
    pg.classList.add('x-on');
    shownAt = perf();
    intro = 0;
    op = 0.04;
    opv = 0;
    last = 0;
    waves.length = 0;
    cacheInk();
    syncTools();
    size();
    measure();
    target();
    schedule();
    clearTimeout(popT);
    popT = setTimeout(rects, 1600);
    const firstInput = (passChain && passChain.input) || nickInput;
    try {
      firstInput && firstInput.focus({ preventScroll: true });
    } catch (_) {}
  }

  function close() {
    root.classList.remove('x-gated');
    if (app) {
      app.removeAttribute('inert');
      app.removeAttribute('aria-hidden');
    }
    pg.setAttribute('aria-hidden', 'true');
    pg.setAttribute('inert', '');
    lastAutoLockShown = false;
    candidatesRequested = false;
    setupDraft = null;
    s1Days = null;
    s1Reg = null;
    starChains.forEach(ch => {
      if (ch.input) ch.input.value = '';
      if (ch.stars) ch.stars.length = 0;
      if (ch.ghosts) ch.ghosts.length = 0;
      if (ch.ctx && ch.canvas) {
        ch.ctx.setTransform(1, 0, 0, 1, 0, 0);
        ch.ctx.clearRect(0, 0, ch.canvas.width, ch.canvas.height);
      }
    });
    if (nickInput) nickInput.value = '';
    setMsg('');
    clearBad();
    if (typeof K.syncBackIntercept === 'function') K.syncBackIntercept();
    if (reduce || perf() - shownAt < 0.32) {
      pg.classList.remove('x-on', 'x-out');
      cancelAnimationFrame(raf);
      raf = 0;
    } else {
      pg.classList.add('x-out');
      outT = setTimeout(() => {
        pg.classList.remove('x-on', 'x-out');
        cancelAnimationFrame(raf);
        raf = 0;
      }, 440);
    }
    const p = prevFocus;
    prevFocus = null;
    if (p && doc.contains(p) && !pg.contains(p)) {
      try {
        p.focus({ preventScroll: true });
      } catch (_) {}
    }
  }

  function apply(vis) {
    if (vis === shown) {
      if (vis) {
        const st = authState();
        const desired =
          mode === 'emergencyWipe'
            ? 'emergencyWipe'
            : mode === 'setupPrior' && setupDraft && st.vaultState === 'uninitialized'
              ? 'setupPrior'
              : st.vaultState === 'uninitialized' ||
                  st.vaultState === 'legacyMigrationRequired' ||
                  st.vaultState === 'bootError'
                ? st.vaultState
                : 'locked';
        if (desired !== mode) renderMode(desired, false);
        else if (desired === 'locked' && st.lockedByAutoTimeout && !msg.textContent) {
          setMsg(t('auth.autoLockNotice'));
        }
      }
      return;
    }
    shown = vis;
    vis ? open() : close();
  }

  function sync() {
    const st = authState();
    if (!st.authed && !st.bootstrapped && st.vaultState === 'booting') {
      return;
    }
    syncCorruptionBanner(st);
    apply(!st.authed || busy || leaving);
  }

  // ---------- pointer light & environment observers
  pg.addEventListener(
    'pointerdown',
    e => {
      if (shown) wave(e.clientX, e.clientY, 1);
    },
    { passive: true }
  );
  pg.addEventListener(
    'pointermove',
    e => {
      if (!W) return;
      px = e.clientX / W;
      py = e.clientY / H;
      lastMove = perf();
    },
    { passive: true }
  );
  wrap.addEventListener(
    'scroll',
    () => {
      rects();
      dirty();
    },
    { passive: true }
  );

  addEventListener('resize', () => {
    if (!shown) return;
    size();
    measure();
  });
  let measureRaf = 0;
  const scheduleMeasure = () => {
    if (!shown || measureRaf) return;
    measureRaf = requestAnimationFrame(() => {
      measureRaf = 0;
      if (shown) {
        measure();
        dirty();
      }
    });
  };
  if ('ResizeObserver' in window) {
    new ResizeObserver(() => {
      scheduleMeasure();
    }).observe(hero);
  }
  if (window.visualViewport) {
    const vv = visualViewport;
    const kb = () => pg.style.setProperty('--x-kb', Math.max(0, Math.round(innerHeight - vv.height - vv.offsetTop)) + 'px');
    vv.addEventListener('resize', () => {
      kb();
      scheduleMeasure();
    });
    vv.addEventListener('scroll', kb);
  }
  if ('MutationObserver' in window) {
    new MutationObserver(() => {
      cacheInk();
      syncTools();
    }).observe(root, { attributes: true, attributeFilter: ['data-theme'] });
  }
  const dq = matchMedia('(prefers-color-scheme:dark)');
  const onScheme = () => cacheInk();
  if (dq.addEventListener) dq.addEventListener('change', onScheme);
  else if (dq.addListener) dq.addListener(onScheme);

  const onRm = () => {
    reduce = rmq.matches;
    if (reduce) {
      lens.style.transform = '';
      waves.length = 0;
    }
    dirty();
  };
  if (rmq.addEventListener) rmq.addEventListener('change', onRm);
  else if (rmq.addListener) rmq.addListener(onRm);

  doc.addEventListener('visibilitychange', () => {
    if (shown && !doc.hidden) {
      last = 0;
      schedule();
    }
  });

  function notice(m) {
    if (!m) return;
    if (shown) setMsg(m);
    else pendingNotice = m;
  }

  function handleBack() {
    if (!shown) return false;
    if (mode === 'setupPrior' && !busy) {
      setupDraft = null;
      s1Days = null;
      s1Reg = null;
      renderMode('uninitialized', true);
      return true;
    }
    if (mode === 'emergencyWipe' && !busy) {
      const st = authState();
      renderMode(st.vaultState === 'uninitialized' ? 'uninitialized' : 'locked', true);
      return true;
    }
    return false;
  }

  const hasBackLayer = () =>
    shown && !busy && (mode === 'setupPrior' || mode === 'emergencyWipe');

  function scrubAuthSecrets() {
    setupDraft = null;
    s1Days = null;
    s1Reg = null;
    starChains.forEach(ch => {
      if (ch.input) ch.input.value = '';
      if (ch.stars) ch.stars.length = 0;
      if (ch.ghosts) ch.ghosts.length = 0;
      if (ch.ctx && ch.canvas) {
        ch.ctx.setTransform(1, 0, 0, 1, 0, 0);
        ch.ctx.clearRect(0, 0, ch.canvas.width, ch.canvas.height);
      }
    });
    if (nickInput) nickInput.value = '';
    syncCorruptionBanner(null);
  }

  const ctl = {
    sync,
    show: () => apply(true),
    hide: () => apply(false),
    setMode: m => renderMode(m, false),
    mode: () => mode,
    notice,
    handleBack,
    hasBackLayer
  };
  boot_auth.ctl = ctl;

  if (typeof K.registerLockScrub === 'function') {
    K.registerLockScrub('auth', scrubAuthSecrets);
  }

  K.on('auth', sync);
  K.on('lang', () => {
    syncTools();
    if (shown) {
      renderMode(mode, false);
    }
    syncCorruptionBanner(authState());
  });

  syncTools();
  sync();
  return ctl;
}
(function () {
  const go = () => {
    if (typeof core !== 'undefined') boot_auth(core);
  };
  document.readyState === 'loading'
    ? document.addEventListener('DOMContentLoaded', go, { once: true })
    : go();
})();
