/* ===== you.settings.js =====
 * You page Zone 01 (Appearance, trilingual language orbit, Android tilt parallax)
 * and Zone 02 (Offline 5-leg reminders via prefs.setDevice, instant permission feedback).
 */
const YouSettings = (core, PG, state) => {
  const t = (k, v) => core.i18n.t(k, v);
  const authGuard = () =>
    core._data && typeof core._data.captureAuthGuard === 'function'
      ? core._data.captureAuthGuard()
      : () => !!(core.api && core.api.auth && core.api.auth.state().authed);
  const normAp = m => (m === 'light' ? 'astral_day' : m === 'dark' ? 'astral_night' : m || 'astral_night');
  const apLabel = m => {
    const labels = { astral_day: t('you.light'), astral_night: t('you.dark'), system: t('you.system') };
    const k = normAp(m);
    return Object.hasOwn(labels, k) ? labels[k] : t('you.dark');
  };
  const sysDark = () =>
    typeof window.__piqSystemDark === 'boolean' ? window.__piqSystemDark : state.mq.matches;

  function applyTheme(themeId, x, y) {
    const id = normAp(themeId);
    const isDark = id === 'astral_night' || (id === 'system' && sysDark());
    core.setTheme(isDark ? 'astral_night' : 'astral_day', x, y);
  }

  async function setAppearance(m, x, y) {
    const next = normAp(m);
    const prev = normAp(state.appearance);
    window.__piqThemeMode = next;
    state.appearance = next;
    applyTheme(next, x, y);
    state.$$('[data-ap]').forEach(b => b.setAttribute('aria-pressed', normAp(b.dataset.ap) === next));
    state.setState(0, apLabel(next));
    state.wave(x, y);
    state.pulseAt(x, y, 1.2);
    core.buzz(8);
    const ok = authGuard();
    try {
      const r = await core.api.prefs.setUi({ themeId: next });
      if (!ok()) return;
      if (r && r.ok === false) {
        window.__piqThemeMode = prev;
        state.appearance = prev;
        applyTheme(prev, x, y);
        state.$$('[data-ap]').forEach(b => b.setAttribute('aria-pressed', normAp(b.dataset.ap) === prev));
        state.setState(0, apLabel(prev));
      }
    } catch (_) {}
  }

  state.$$('[data-ap]').forEach(b => {
    b.onclick = () => {
      const r = b.getBoundingClientRect();
      setAppearance(b.dataset.ap, r.left + r.width / 2, r.top + r.height / 2);
    };
  });

  state.appearance = normAp(state.appearance);
  state.$$('[data-ap]').forEach(b => b.setAttribute('aria-pressed', normAp(b.dataset.ap) === state.appearance));
  state.setState(0, apLabel(state.appearance));
  {
    const dark = state.appearance === 'astral_night' || (state.appearance === 'system' && sysDark());
    const curDark = state.root.dataset.theme !== 'astral_day' && state.root.dataset.theme !== 'light';
    if (curDark !== dark) applyTheme(state.appearance, innerWidth / 2, innerHeight / 2);
  }
  state.mq.addEventListener &&
    state.mq.addEventListener('change', () => {
      if (normAp(state.appearance) === 'system') applyTheme('system', innerWidth / 2, innerHeight / 2);
    });
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && normAp(state.appearance) === 'system') applyTheme('system', innerWidth / 2, innerHeight / 2);
  });

  // ---------- Android tilt parallax (#tilt-row)
  const tiltRow = state.$('#tilt-row'),
    tiltBtn = state.$('#s-tilt'),
    tiltInfoBtn = state.$('#tilt-info-btn'),
    tiltInfoPop = state.$('#tilt-info-pop');
  let tiltReducedNote = state.$('#tilt-reduced-note');
  if (tiltReducedNote && tiltReducedNote.id !== 'tilt-reduced-note') tiltReducedNote = null;

  function isReducedMotionActive() {
    if (typeof core.state === 'object' && core.state && 'reduce' in core.state) {
      return !!core.state.reduce;
    }
    try {
      return !!(window.matchMedia && window.matchMedia('(prefers-reduced-motion:reduce)').matches);
    } catch (_) {
      return false;
    }
  }

  function ensureTiltReducedNote() {
    if (tiltReducedNote && tiltReducedNote.isConnected) return tiltReducedNote;
    if (!tiltRow || typeof document === 'undefined' || !document.createElement) return null;
    const el = document.createElement('div');
    el.id = 'tilt-reduced-note';
    el.className = 'tilt-pop piq-callout';
    el.setAttribute('role', 'status');
    el.setAttribute('data-i18n', 'you.tiltReducedNote');
    el.hidden = true;
    tiltRow.appendChild(el);
    tiltReducedNote = el;
    return el;
  }

  function closeTiltInfo(instant) {
    if (!tiltInfoPop) return;
    if (instant || tiltInfoPop.hidden) {
      if (tiltInfoBtn) tiltInfoBtn.setAttribute('aria-expanded', 'false');
      if (typeof tiltInfoPop.getAnimations === 'function') {
        try {
          tiltInfoPop.getAnimations().forEach(a => {
            a.onfinish = null;
            a.cancel();
          });
        } catch (_) {}
      }
      tiltInfoPop.hidden = true;
      tiltInfoPop.style.clipPath = '';
      tiltInfoPop.style.opacity = '';
      tiltInfoPop.style.transform = '';
      return;
    }
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(tiltInfoPop, false, {
        trigger: tiltInfoBtn,
        tier: 'popover',
        durOpen: 680,
        durClose: 580,
        mobDurOpen: 700,
        mobDurClose: 600
      });
    } else {
      if (tiltInfoBtn) tiltInfoBtn.setAttribute('aria-expanded', 'false');
      tiltInfoPop.hidden = true;
    }
  }

  function paintTilt() {
    if (!tiltRow || !tiltBtn) return;
    const supported = !!(core.platform && core.platform.has('supportsTiltSensor'));
    tiltRow.hidden = !supported;
    if (!supported) {
      closeTiltInfo(true);
      if (tiltReducedNote) tiltReducedNote.hidden = true;
      return;
    }
    const dp = core.api.devicePrefs();
    const enabled = dp.tiltParallaxEnabled !== false;
    tiltBtn.setAttribute('aria-checked', enabled ? 'true' : 'false');
    const suppressedByReduce = enabled && isReducedMotionActive();
    if (suppressedByReduce) {
      const note = ensureTiltReducedNote();
      if (note) {
        note.textContent = t('you.tiltReducedNote');
        note.hidden = false;
      }
    } else if (tiltReducedNote) {
      tiltReducedNote.hidden = true;
    }
  }

  if (tiltInfoBtn && tiltInfoPop) {
    tiltInfoBtn.addEventListener('click', e => {
      e.stopPropagation();
      const nextOpen = tiltInfoPop.hidden || tiltInfoBtn.getAttribute('aria-expanded') !== 'true';
      const p = state.pos(tiltInfoBtn);
      state.wave(p.x, p.y);
      core.buzz(4);
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(tiltInfoPop, nextOpen, {
          trigger: tiltInfoBtn,
          tier: 'popover',
          durOpen: 680,
          durClose: 580,
          mobDurOpen: 700,
          mobDurClose: 600
        });
      } else {
        tiltInfoPop.hidden = !nextOpen;
        tiltInfoBtn.setAttribute('aria-expanded', nextOpen ? 'true' : 'false');
      }
    });
  }

  if (tiltBtn) {
    tiltBtn.onclick = async () => {
      const cur = core.api.devicePrefs().tiltParallaxEnabled !== false;
      const next = !cur;
      tiltBtn.setAttribute('aria-checked', next ? 'true' : 'false');
      const p = state.pos(tiltBtn.querySelector('.tk2') || tiltBtn);
      state.wave(p.x, p.y);
      state.pulseAt(p.x, p.y, 0.6);
      core.buzz(6);
      const ok = authGuard();
      const r = await core.api.prefs.setDevice({ tiltParallaxEnabled: next });
      if (!ok()) return;
      if (!r || !r.ok) {
        tiltBtn.setAttribute('aria-checked', cur ? 'true' : 'false');
        return;
      }
      paintTilt();
    };
  }

  // ---------- Zone 02 Notifications (offline 5-leg schedule via prefs.setDevice)
  state.ST = core.api.settings().data;
  const nmain = state.$('#nmain'),
    swRows = state.$$('.orow[data-k]'),
    orb = state.$('#orb5'),
    pl2 = orb.querySelector('.pl2'),
    dbtn = [...orb.querySelectorAll('button')];

  async function putSet(patch) {
    const ok = authGuard();
    const r = await core.api.settings(patch);
    if (!ok()) return false;
    if (r && r.ok) {
      state.ST = r.data;
      if (Object.prototype.hasOwnProperty.call(patch, 'reminder_master') && patch.reminder_master && r.reminderPermissionGranted === false) {
        state.ST.reminder_master = false;
        paintSettings();
        state.say('#nstat', t('you.permDenied'));
        return false;
      }
      state.say('#nstat', '');
      return true;
    }
    state.say('#nstat', (r && r.message) || t('you.saveSetFail'));
    state.say('#nsay', (r && r.message) || '');
    return false;
  }

  function selDays(d, anim) {
    dbtn.forEach(b => b.setAttribute('aria-checked', +b.dataset.d === d));
    const b = dbtn.find(x => +x.dataset.d === d);
    if (!b) return;
    pl2.style.transition = anim === false || state.reduce ? 'none' : '';
    pl2.style.transform = `translateX(${b.offsetLeft}px)`;
  }

  function paintSettings(anim) {
    const on = !!state.ST.reminder_master,
      lbl = on ? t('you.remindOn') : t('you.remindOff');
    nmain.setAttribute('aria-checked', on);
    state.$('#nz').classList.toggle('off', !on);
    state.$('#nlab').textContent = lbl;
    state.setState(1, lbl);
    swRows.forEach(b => b.setAttribute('aria-checked', !!state.ST[b.dataset.k]));
    state.$('#dgx').classList.toggle('on', !!state.ST.reminder_advance);
    selDays(state.ST.reminder_days, anim);
    dials[0].set(state.ST.reminder_trio_hour, true);
    dials[1].set(state.ST.reminder_fill_hour, true);
    dials[0].dimT = state.ST.reminder_advance || state.ST.reminder_on_day || state.ST.reminder_overdue ? 1 : 0.38;
    dials[1].dimT = state.ST.reminder_daily_fill ? 1 : 0.38;
  }

  nmain.onclick = async () => {
    const guard = authGuard();
    const next = !state.ST.reminder_master;
    const ok = await putSet({ reminder_master: next });
    if (!guard()) return;
    paintSettings();
    if (!ok) return;
    const p = state.pos(nmain);
    state.wave(p.x - 60, p.y);
    state.pulseAt(p.x - 60, p.y, 0.9);
    core.buzz(state.ST.reminder_master ? [8, 30, 8] : 6);
  };

  swRows.forEach(b => {
    b.onclick = async () => {
      const guard = authGuard();
      const k = b.dataset.k;
      if (!(await putSet({ [k]: !state.ST[k] }))) return;
      if (!guard()) return;
      paintSettings();
      const p = state.pos(b.querySelector('.tk2'));
      state.wave(p.x, p.y);
      state.pulseAt(p.x, p.y, 0.6);
      core.buzz(6);
    };
  });

  dbtn.forEach(b => {
    b.onclick = async () => {
      const guard = authGuard();
      const d = +b.dataset.d;
      if (d === state.ST.reminder_days) return;
      if (!(await putSet({ reminder_days: d }))) return;
      if (!guard()) return;
      selDays(d);
      const p = state.pos(b);
      state.wave(p.x, p.y);
      state.pulseAt(p.x, p.y, 0.6);
      core.buzz(6);
    };
  });

  // ---------- orbital hour dials
  function Dial(cv, cfg) {
    const d = {
        cv,
        c: cv.getContext('2d'),
        v: cfg.v,
        ang: 0,
        vel: 0,
        hold: false,
        s: 0,
        dim: 1,
        dimT: 1,
        rings: [],
        req: 0
      },
      th = h => -Math.PI / 2 + ((h - 12) / 24) * state.TAU,
      wr = a => (((a + Math.PI) % state.TAU) + state.TAU) % state.TAU - Math.PI;
    d.ang = th(cfg.v);
    d.size = () => {
      d.s = cv.clientWidth;
      cv.width = Math.round(d.s * state.dpr);
      cv.height = Math.round(d.s * state.dpr);
    };
    d.set = (h, silent) => {
      h = ((Math.round(h) % 24) + 24) % 24;
      const ch = h !== d.v;
      d.v = h;
      cv.setAttribute('aria-valuenow', h);
      cv.setAttribute('aria-valuetext', state.fmtH(h));
      cfg.label.textContent = state.fmtH(h);
      if (ch && !silent) {
        d.rings.push({ t: state.now, a: th(h) });
        core.buzz(4);
        const token = ++d.req,
          guard = authGuard(),
          p = cfg.on(h);
        if (p && typeof p.then === 'function') {
          const revert = () => {
            if (!guard() || token !== d.req) return;
            const v = state.ST[cfg.key];
            if (typeof v === 'number') d.set(v, true);
          };
          p.then(ok => {
            if (!guard()) return;
            if (!ok) revert();
          }, revert);
        }
      }
    };
    const at = e => {
        const b = cv.getBoundingClientRect();
        return Math.atan2(e.clientY - (b.top + b.height / 2), e.clientX - (b.left + b.width / 2));
      },
      hr = a => ((a + Math.PI / 2) / state.TAU) * 24 + 12;
    cv.addEventListener('pointerdown', e => {
      d.hold = true;
      try {
        cv.setPointerCapture(e.pointerId);
      } catch (_) {}
      d.set(hr(at(e)));
      try {
        cv.focus({ preventScroll: true });
      } catch (_) {}
    });
    cv.addEventListener('pointermove', e => {
      if (d.hold) d.set(hr(at(e)));
    });
    ['pointerup', 'pointercancel'].forEach(k => cv.addEventListener(k, () => (d.hold = false)));
    cv.addEventListener('keydown', e => {
      const k = e.key,
        m = { ArrowRight: 1, ArrowUp: 1, ArrowLeft: -1, ArrowDown: -1, PageUp: 3, PageDown: -3 }[k];
      if (m) {
        d.set(d.v + m);
        e.preventDefault();
      } else if (k === 'Home') {
        d.set(0);
        e.preventDefault();
      } else if (k === 'End') {
        d.set(23);
        e.preventDefault();
      }
    });
    d.draw = (t, dt) => {
      const cw = cv.clientWidth;
      if (cw && Math.abs(cw - d.s) > 0.5) d.size();
      const s = d.s;
      if (!s) return;
      const c = d.c,
        cx = s / 2,
        R = s * 0.32;
      d.vel += (wr(th(d.v) - d.ang) * (state.reduce ? 900 : 170) - d.vel * (state.reduce ? 60 : 15)) * dt;
      d.ang += d.vel * dt;
      d.dim += (d.dimT - d.dim) * (1 - Math.exp(-dt * 6));
      const A = d.dim,
        T = state.reduce ? 0 : t;
      c.globalCompositeOperation = 'source-over';
      c.setTransform(1, 0, 0, 1, 0, 0);
      c.clearRect(0, 0, cv.width, cv.height);
      c.setTransform(state.dpr, 0, 0, state.dpr, 0, 0);
      c.lineCap = 'round';
      c.lineWidth = 1;
      c.strokeStyle = state.ik(0.55 * A);
      c.beginPath();
      c.arc(cx, cx, R, -Math.PI, 0);
      c.stroke();
      c.strokeStyle = state.ik(0.2 * A);
      c.beginPath();
      c.arc(cx, cx, R, 0, Math.PI);
      c.stroke();
      c.setLineDash([1, 4]);
      c.strokeStyle = state.ik(0.28 * A);
      c.beginPath();
      c.arc(cx, cx, R * 0.62, 0, 7);
      c.stroke();
      c.setLineDash([]);
      for (let i = 0; i < 3; i++) {
        const a = T * (0.25 + 0.08 * i) + i * 2.1;
        c.fillStyle = state.ik(0.5 * A);
        c.beginPath();
        c.arc(cx + Math.cos(a) * R * 0.62, cx + Math.sin(a) * R * 0.62, 1.6, 0, 7);
        c.fill();
      }
      for (let h = 0; h < 24; h++) {
        const a = th(h),
          g = state.gauss(wr(a - d.ang), 0.28),
          maj = h % 6 === 0,
          l = (maj ? 9 : 5) + 8 * g;
        c.strokeStyle = state.ik((0.34 + 0.6 * g + (maj ? 0.2 : 0)) * A);
        c.lineWidth = maj ? 1.4 : 0.8;
        c.beginPath();
        c.moveTo(cx + Math.cos(a) * (R + 3), cx + Math.sin(a) * (R + 3));
        c.lineTo(cx + Math.cos(a) * (R + 3 + l), cx + Math.sin(a) * (R + 3 + l));
        c.stroke();
      }
      const tl = 0.8 + Math.min(1.2, Math.abs(d.vel) * 0.3);
      for (let q = 0; q < 18; q++) {
        const u = 1 - q / 18;
        c.strokeStyle = state.ik(0.8 * u * A);
        c.lineWidth = 2.4 * u + 0.4;
        c.beginPath();
        c.arc(cx, cx, R, d.ang - ((q + 1) / 18) * tl, d.ang - (q / 18) * tl);
        c.stroke();
      }
      const x = cx + Math.cos(d.ang) * R,
        y = cx + Math.sin(d.ang) * R,
        gr = c.createRadialGradient(x, y, 0, x, y, 26);
      gr.addColorStop(0, state.ik(0.55 * A));
      gr.addColorStop(1, state.ik(0));
      c.fillStyle = gr;
      c.fillRect(x - 26, y - 26, 52, 52);
      for (let i = 0; i < 5; i++) {
        const a = T * 3 + i * 1.257;
        c.fillStyle = state.ik(0.7 * A);
        c.beginPath();
        c.arc(x + Math.cos(a) * 14, y + Math.sin(a) * 14, 1.1, 0, 7);
        c.fill();
      }
      c.fillStyle = state.ik(A);
      state.sp(c, x, y, d.hold ? 11 : 8.5, 1);
      d.rings = d.rings.filter(r => t - r.t < 0.9);
      for (const r of d.rings) {
        const a = t - r.t;
        c.strokeStyle = state.ik(0.6 * (1 - a / 0.9) * A);
        c.lineWidth = 1;
        c.beginPath();
        c.arc(cx + Math.cos(r.a) * R, cx + Math.sin(r.a) * R, 8 + a * 60, 0, 7);
        c.stroke();
      }
      const h = d.v,
        gy = cx - R * 0.36;
      c.fillStyle = state.ik(0.85 * A);
      if (h >= 6 && h < 18) state.sp(c, cx, gy, 6, 1);
      else {
        c.beginPath();
        c.arc(cx, gy, 5, 0, state.TAU);
        c.fill();
        c.globalCompositeOperation = 'destination-out';
        c.beginPath();
        c.arc(cx + 2.6, gy - 1.6, 4.4, 0, state.TAU);
        c.fill();
        c.globalCompositeOperation = 'source-over';
      }
      c.fillStyle = state.ik(A);
      c.font = core.canvasFont(800, (s * 0.19).toFixed(1), 'Inter,system-ui,sans-serif', { cjk: false });
      c.textAlign = 'center';
      c.textBaseline = 'middle';
      const en = core.i18n.locale() === 'en';
      if (en) {
        c.fillText(String(h % 12 || 12), cx, cx + s * 0.02);
        c.fillStyle = state.ik(0.6 * A);
        c.font = core.canvasFont(700, (s * 0.07).toFixed(1), 'Inter,system-ui,sans-serif', { cjk: false });
        c.fillText(h < 12 ? 'AM' : 'PM', cx, cx + s * 0.15);
      } else {
        c.fillText(String(h).padStart(2, '0'), cx, cx + s * 0.02);
        c.fillStyle = state.ik(0.6 * A);
        c.font = core.canvasFont(700, (s * 0.07).toFixed(1), 'Inter,system-ui,sans-serif', { cjk: false });
        c.fillText(':00', cx, cx + s * 0.15);
      }
    };
    return d;
  }

  const dials = [
    Dial(state.$('#dl1'), {
      v: state.ST.reminder_trio_hour,
      label: state.$('#dv1'),
      key: 'reminder_trio_hour',
      on: h => putSet({ reminder_trio_hour: h })
    }),
    Dial(state.$('#dl2'), {
      v: state.ST.reminder_fill_hour,
      label: state.$('#dv2'),
      key: 'reminder_fill_hour',
      on: h => putSet({ reminder_fill_hour: h })
    })
  ];

  // ---------- trilingual language orbit (#lang-orbs already exists in index.html)
  const LANGS = ['zh-CN', 'en', 'es'],
    I = core.i18n,
    lg = state.$('#lang-orbs'),
    RX = 96,
    RY = 38,
    CY = 60,
    G = state.TAU / 3,
    FRONT = Math.PI / 2;
  let shown = 'en',
    th = FRONT,
    tg = FRONT,
    vel = 0,
    raf = 0,
    lt = 0,
    inited = false;
  const opts = () => (lg ? [...lg.querySelectorAll('.x-moon')] : []);

  function lay() {
    if (!lg) return;
    opts().forEach((b, i) => {
      const p = th + i * G,
        d = (Math.sin(p) + 1) / 2,
        st = b.style;
      st.left = `calc(50% + ${(Math.cos(p) * RX).toFixed(1)}px)`;
      st.top = (CY + Math.sin(p) * RY).toFixed(1) + 'px';
      st.transform = `translate(-50%,-12px) scale(${(0.7 + 0.3 * d).toFixed(3)})`;
      st.opacity = (0.42 + 0.58 * d).toFixed(2);
      st.zIndex = Math.round(d * 10);
    });
  }

  function step(ts) {
    const tm = ts / 1000,
      dt = Math.min(0.033, lt ? tm - lt : 0.016);
    lt = tm;
    vel += ((tg - th) * 190 - vel * 18) * dt;
    th += vel * dt;
    lay();
    if (Math.abs(tg - th) < 4e-4 && Math.abs(vel) < 4e-3) {
      th = tg;
      vel = 0;
      raf = 0;
      lay();
      return;
    }
    raf = requestAnimationFrame(step);
  }

  function turn(i, snap) {
    const to = FRONT - i * G,
      d = to - tg;
    tg += d - state.TAU * Math.round(d / state.TAU);
    if (snap || state.reduce) {
      th = tg;
      vel = 0;
      lay();
      return;
    }
    if (!raf) {
      lt = 0;
      raf = requestAnimationFrame(step);
    }
  }

  function paintLang(code, fx) {
    if (!lg) return;
    const i = Math.max(0, LANGS.indexOf(code)),
      o = opts();
    o.forEach((b, k) => {
      b.setAttribute('aria-checked', k === i);
      b.tabIndex = k === i ? 0 : -1;
    });
    turn(i, !inited);
    inited = true;
    if (fx && !state.reduce) {
      const sun = lg.querySelector('.x-sun'),
        dot = o[i] && o[i].querySelector('.x-dot');
      if (sun && sun.animate)
        sun.animate(
          [{ transform: 'scale(1)' }, { transform: 'scale(1.8)', offset: 0.3 }, { transform: 'scale(.92)', offset: 0.65 }, { transform: 'scale(1)' }],
          { duration: 820, easing: 'ease-out' }
        );
      if (dot && dot.animate)
        dot.animate(
          [{ transform: 'scale(1)' }, { transform: 'scale(1.9,.6)', offset: 0.28 }, { transform: 'scale(.9,1.14)', offset: 0.62 }, { transform: 'scale(1)' }],
          { duration: 820, easing: 'ease-out' }
        );
    }
  }

  function pickLang(code, btn) {
    const was = shown;
    shown = I.setLocale(code);
    paintLang(shown, shown !== was);
    if (shown !== was) {
      const p = state.pos(btn);
      state.wave(p.x, p.y);
      state.pulseAt(p.x, p.y, 0.7);
      core.buzz(8);
    }
  }

  const syncLang = () => {
    if (lg) {
      shown = I.locale();
      paintLang(shown);
    }
  };

  if (lg) {
    opts().forEach(b => (b.onclick = () => pickLang(b.dataset.lang, b)));
    const orbEl = lg.querySelector('.x-orbit');
    if (orbEl) {
      orbEl.onkeydown = e => {
        const o = opts(),
          m = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key],
          f = o.indexOf(e.target.closest('.x-moon'));
        let k = f < 0 ? 0 : f;
        if (m) k = (k + m + o.length) % o.length;
        else if (e.key === 'Home') k = 0;
        else if (e.key === 'End') k = o.length - 1;
        else return;
        e.preventDefault();
        pickLang(o[k].dataset.lang, o[k]);
        o[k].focus();
      };
    }
    try {
      core.on('lang', syncLang);
    } catch (_) {}
    syncLang();
  }

  paintTilt();
  try {
    core.on('model', () => {
      paintTilt();
    });
    core.on('reduce', () => {
      paintTilt();
    });
    core.on('lang', () => {
      paintTilt();
    });
  } catch (_) {}

  return {
    paintSettings: a => {
      paintSettings(a);
      paintTilt();
      syncLang();
    },
    closeTiltInfo,
    selDays,
    dials
  };
};
