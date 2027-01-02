/* ===== calendar.detail.js =====
 * Calendar day detail drawer: boundary editor, 3 hairline rulers (flow/pain/mood),
 * 18 controlled mood/body tag chips (#mtags), 1,000-code-point journal (#nt),
 * and privacy disclosure toggle (#nt-lock / #nt-tip).
 */
const CalendarDetail = (core, PG, state) => {
  const { typeOf, softOf, info, endOf, cycAt, tierOf } = core.m,
    api = core.api;
  const isAuthed = () =>
    !(core.api && core.api.auth && typeof core.api.auth.state === 'function' && !core.api.auth.state().authed);
  const captureGuard = () =>
    core._data && typeof core._data.captureAuthGuard === 'function'
      ? core._data.captureAuthGuard()
      : isAuthed;
  const dpw = state.$('#dpw');
  const cf = state.$('#cf'),
    cfi = cf ? cf.querySelector('.x-cfi') : null,
    cft = state.$('#cft'),
    cfm = state.$('#cfm'),
    cfyes = state.$('#cfyes'),
    cfno = state.$('#cfno');
  let cfOpen = false,
    cfRun = null,
    cfBack = null;

  function hideCF(restore) {
    if (!cf || !cfOpen) return;
    cfOpen = false;
    cfRun = null;
    const b = cfBack;
    cfBack = null;
    if (restore && b) {
      try {
        b.focus({ preventScroll: true });
      } catch (_) {}
    } else if (cf.contains(document.activeElement)) {
      try {
        document.activeElement.blur();
      } catch (_) {}
    }
    cf.setAttribute('aria-hidden', 'true');
    document.body.classList.remove('cf-open');
    if (cf.hidden) return;
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.modal === 'function') {
      PIQMotion.modal(cf, cfi, false, {
        onClose: () => {
          if (restore && b && document.activeElement !== b) {
            try {
              b.focus({ preventScroll: true });
            } catch (_) {}
          }
        }
      });
    } else {
      cf.hidden = true;
    }
  }

  function showCF(title, msg, ok, run, opener) {
    if (!cf) return;
    cfBack = opener || document.activeElement || null;
    cfRun = run;
    cfOpen = true;
    cft.textContent = title;
    cfm.textContent = msg;
    cfyes.textContent = ok;
    cf.setAttribute('aria-hidden', 'false');
    document.body.classList.add('cf-open');
    const focusCancel = () => {
      if (!cfOpen) return;
      try {
        cfno.focus({ preventScroll: true });
      } catch (_) {}
    };
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.modal === 'function') {
      PIQMotion.modal(cf, cfi, true, {
        onOpen: () => {
          if (cfOpen && !cf.contains(document.activeElement)) focusCancel();
        }
      });
      focusCancel();
    } else {
      cf.hidden = false;
      focusCancel();
    }
  }

  function askDelete(kind, n, opener) {
    const c = cycAt(n);
    if (!c) {
      doEdit(kind);
      return;
    }
    const e = endOf(c),
      days = e - c.s + 1,
      span = `${dfmt(c.s, md)} – ${dfmt(e, md)} · ${core.i18n.t(core.i18n.plural(days, 'ui.day'), { n: days })}`;
    let title, msg, ok;
    if (kind == 'remove' || c.s == e) {
      title = core.i18n.t('cal.cfDelTitle');
      ok = core.i18n.t('cal.cfDelOk');
      msg = core.i18n.t('cal.cfDelMsg', { span });
    } else if (n == c.s) {
      title = core.i18n.t('cal.cfClrTitle');
      ok = core.i18n.t('cal.cfClrOk');
      msg = core.i18n.t('cal.cfClrStart', { d: dfmt(n, md), next: dfmt(n + 1, md) });
    } else if (n == e) {
      title = core.i18n.t('cal.cfClrTitle');
      ok = core.i18n.t('cal.cfClrOk');
      msg = core.i18n.t('cal.cfClrEnd', { d: dfmt(n, md), prev: dfmt(n - 1, md) });
    } else {
      title = core.i18n.t('cal.cfClrTitle');
      ok = core.i18n.t('cal.cfClrOk');
      msg = core.i18n.t('cal.cfClrSplit', { d: dfmt(n, md) });
    }
    showCF(title, msg, ok, () => doEdit(kind), opener);
  }

  cfyes.onclick = () => {
    if (!cfOpen) return;
    const run = cfRun;
    hideCF(false);
    if (run) run();
  };
  cfno.onclick = () => hideCF(true);
  cf.addEventListener('click', e => {
    if (e.target === cf && cfOpen) hideCF(true);
  });
  cf.addEventListener('keydown', e => {
    if (e.key !== 'Tab') return;
    const f = [cfno, cfyes],
      i = f.indexOf(document.activeElement);
    e.preventDefault();
    const nx = e.shiftKey ? (i <= 0 ? f.length - 1 : i - 1) : i < 0 || i >= f.length - 1 ? 0 : i + 1;
    f[nx].focus();
  });
  window.addEventListener(
    'keydown',
    e => {
      if (e.key !== 'Escape' || !cf || !cfOpen || cf.hidden || !core.isCur('cal')) return;
      e.preventDefault();
      e.stopPropagation();
      hideCF(true);
    },
    true
  );

  let dpAnim = null,
    dpChildAnims = [],
    dpTok = 0,
    dpSnapRaf = 0,
    dpScrollT = 0,
    dpCloseT = 0,
    qlTimer = null;

  function cancelQlTimer() {
    if (qlTimer !== null) {
      clearTimeout(qlTimer);
      qlTimer = null;
    }
  }

  function cancelDpAnim() {
    if (dpCloseT) {
      clearTimeout(dpCloseT);
      dpCloseT = 0;
    }
    dpw.classList.remove('dp-closing');
    if (dpAnim) {
      try {
        dpAnim.onfinish = null;
        dpAnim.oncancel = null;
        dpAnim.cancel();
      } catch (_) {}
      dpAnim = null;
    }
    for (let i = 0; i < dpChildAnims.length; i++) {
      const a = dpChildAnims[i];
      if (!a) continue;
      try {
        a.onfinish = null;
        a.oncancel = null;
        a.cancel();
      } catch (_) {}
    }
    dpChildAnims.length = 0;
  }

  function computeDpScrollTarget() {
    const vh = window.innerHeight || document.documentElement.clientHeight || 800;
    const curSY = window.scrollY || 0;
    const hdr = PG.querySelector('header');
    const dock = document.getElementById('dock');
    const hdrRect = hdr ? hdr.getBoundingClientRect() : null;
    const dockRect = dock ? dock.getBoundingClientRect() : null;
    const dpwRect = dpw.getBoundingClientRect();
    const topSafe = Math.max(hdrRect && hdrRect.bottom > 0 ? hdrRect.bottom : 56, 56) + 10;
    const botSafe = dockRect && dockRect.top > topSafe + 80 ? dockRect.top - 16 : vh - 112;
    const bandH = Math.max(120, botSafe - topSafe);
    const dpH = dpwRect.height;
    const dpDocTop = dpwRect.top + curSY;
    const desiredTopInView = dpH <= bandH ? topSafe + (bandH - dpH) * 0.44 : topSafe + 10;
    const maxSY = Math.max(0, document.documentElement.scrollHeight - vh);
    return state.clamp(dpDocTop - desiredTopInView, 0, maxSY);
  }

  function selectDay(n) {
    if (state.sel === n && state.pOpen) {
      closeP();
      return;
    }
    const wasOpen = state.pOpen,
      prevSel = state.sel,
      isMobView = !document.body.classList.contains('piq-shell');
    if (n !== state.sel) {
      flushPendingSave();
      if (nt === document.activeElement) nt.blur();
      closeNtTip(wasOpen ? 580 : 1);
      closeCalOvPop(wasOpen ? 580 : 1);
      closeMucusInfo(wasOpen ? 580 : 1);
      closeDisruptPanel(wasOpen ? 580 : 1);
    }
    state.sel = n;
    state.pOpen = true;
    const c = state.L3[1].byN[n];
    if (c) dpw.style.setProperty('--ox', c.x + 0 + 'px');

    if (isMobView) {
      const dp = state.$('#dp');
      const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
      if (!wasOpen) {
        const tok = ++dpTok;
        clearTimeout(dpScrollT);
        dpScrollT = 0;
        if (state.cancelCalScrollGlide) state.cancelCalScrollGlide();
        if (dpSnapRaf) {
          cancelAnimationFrame(dpSnapRaf);
          dpSnapRaf = 0;
        }
        cancelDpAnim();
        if (perf && perf.beginExpand) perf.beginExpand('cal-dp', 840);
        if (core.glassLightPrime) core.glassLightPrime(dp);
        dp.classList.add('dp-snap');
        dpw.classList.add('open');
        fill(prevSel != null && wasOpen && n < prevSel ? -1 : 1);
        ensureDetailSized();
        // Single batched layout read window at t=0: scroll target + rects + stagger eligibility
        const targetSY = computeDpScrollTarget();
        const dpSections = !state.reduce
          ? ['.dh', '#druler', '.sts', '#bxw', '#dtl']
              .map(s => dp.querySelector(s))
              .filter(el => el && el.isConnected && el.offsetHeight > 0 && typeof el.animate === 'function')
              .slice(0, 5)
          : [];
        if (state.syncCalRects) state.syncCalRects();
        dpSnapRaf = requestAnimationFrame(() => {
          dpSnapRaf = 0;
          if (tok === dpTok) dp.classList.remove('dp-snap');
        });
        if (c) {
          state.wave(...ptOf(c));
          state.buzz(8);
        }
        if (!state.reduce && typeof dp.animate === 'function') {
          const SILK_OPEN = 'cubic-bezier(.22,.61,.36,1)';
          dpAnim = dp.animate(
            [
              { offset: 0, opacity: 0, transform: 'translate3d(0,26px,0) scale(.972)' },
              { offset: 0.55, opacity: 0.88 },
              { offset: 1, opacity: 1, transform: 'translate3d(0,0,0) scale(1)' }
            ],
            { duration: 780, easing: SILK_OPEN, fill: 'both' }
          );
          dpSections.forEach((el, idx) => {
            try {
              const ca = el.animate(
                [
                  { opacity: 0, transform: 'translate3d(0,12px,0)' },
                  { opacity: 1, transform: 'translate3d(0,0,0)' }
                ],
                { duration: 560, delay: 75 + idx * 45, easing: SILK_OPEN, fill: 'backwards' }
              );
              dpChildAnims.push(ca);
              ca.onfinish = () => {
                if (tok !== dpTok) return;
                const pos = dpChildAnims.indexOf(ca);
                if (pos >= 0) dpChildAnims.splice(pos, 1);
              };
            } catch (_) {}
          });
          if (state.startCalScrollGlide) state.startCalScrollGlide(targetSY, 780, 'open');
          dpAnim.onfinish = () => {
            if (tok !== dpTok) return;
            if (dpAnim) {
              try {
                dpAnim.onfinish = null;
                dpAnim.oncancel = null;
                dpAnim.cancel();
              } catch (_) {}
              dpAnim = null;
            }
            if (perf && perf.endExpand) perf.endExpand('cal-dp');
            if (state.syncCalRects) state.syncCalRects();
          };
        } else {
          if (state.startCalScrollGlide) state.startCalScrollGlide(targetSY, 0, 'open');
          if (perf && perf.endExpand) perf.endExpand('cal-dp');
          if (state.syncCalRects) state.syncCalRects();
        }
      } else {
        if (state.cancelCalScrollGlide) state.cancelCalScrollGlide();
        dpw.classList.add('open');
        fill(prevSel != null && n < prevSel ? -1 : 1);
        if (state.syncCalRects) state.syncCalRects();
        if (c) {
          state.wave(...ptOf(c));
          state.buzz(8);
        }
      }
      return;
    }

    dpw.classList.add('open');
    fill(prevSel != null && wasOpen && n < prevSel ? -1 : 1);
    ensureDetailSized();
    if (c) {
      state.wave(...ptOf(c));
      state.buzz(8);
    }
    if (!wasOpen) {
      setTimeout(() => {
        const r = dpw.getBoundingClientRect();
        if (r.bottom > innerHeight - 110) {
          state.scrollBy({ top: Math.min(r.bottom - innerHeight + 130, r.top - 90), behavior: 'smooth' });
        }
      }, 700);
    }
  }

  const ptOf = c => {
    const r = state.cal.getBoundingClientRect();
    return [r.left + 18 + c.x, r.top + c.y];
  };

  function closeP() {
    if (!ntComp && isAuthed()) flushPendingSave();
    cancelQlTimer();
    const isMobView = !document.body.classList.contains('piq-shell');
    state.pOpen = false;
    hideCF(false);
    closeNtTip(580);
    closeCalOvPop(580);
    closeMucusInfo(580);
    closeDisruptPanel(580);
    clearSvTimer();

    if (isMobView) {
      const dp = state.$('#dp');
      const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
      const tok = ++dpTok;
      clearTimeout(dpScrollT);
      dpScrollT = 0;
      if (state.cancelCalScrollGlide) state.cancelCalScrollGlide();
      if (dpSnapRaf) {
        cancelAnimationFrame(dpSnapRaf);
        dpSnapRaf = 0;
        dp.classList.remove('dp-snap');
      }
      let fromOp = 1;
      let fromTr = 'translate3d(0,0,0) scale(1)';
      if (dpAnim) {
        try {
          const cs = getComputedStyle(dp);
          const op = parseFloat(cs.opacity);
          if (Number.isFinite(op)) fromOp = op;
          if (cs.transform && cs.transform !== 'none') fromTr = cs.transform;
        } catch (_) {}
      }
      cancelDpAnim();
      dxDown = null;
      if (dpw.classList.contains('open') && !state.reduce && typeof dp.animate === 'function' && core.isCur('cal')) {
        if (perf && perf.beginExpand) perf.beginExpand('cal-dp', 720);
        dpw.classList.add('dp-closing');
        if (nt && nt === document.activeElement) {
          try {
            nt.blur();
          } catch (_) {}
        }
        const curSY = window.scrollY || 0;
        const shouldGlideTop = curSY > 0.5;
        if (shouldGlideTop && state.startCalScrollGlide) {
          state.startCalScrollGlide(0, 660, 'close');
        }
        let closeDone = false;
        const finishClose = () => {
          if (closeDone || tok !== dpTok) return;
          closeDone = true;
          if (dpCloseT) {
            clearTimeout(dpCloseT);
            dpCloseT = 0;
          }
          if (shouldGlideTop && state.finishCalScrollGlide) {
            state.finishCalScrollGlide();
          }
          dpw.classList.remove('open');
          cancelDpAnim();
          if (perf && perf.endExpand) perf.endExpand('cal-dp');
          if (state.syncCalRects) state.syncCalRects();
        };
        dpAnim = dp.animate(
          [
            { opacity: fromOp, transform: fromTr },
            { opacity: 0, transform: 'translate3d(0,20px,0) scale(.976)' }
          ],
          { duration: 660, easing: 'cubic-bezier(.22,.68,.32,1)', fill: 'both' }
        );
        dpAnim.onfinish = finishClose;
        dpCloseT = setTimeout(finishClose, 720);
      } else {
        if (nt && nt === document.activeElement) {
          try {
            nt.blur();
          } catch (_) {}
        }
        dpw.classList.remove('open');
        if (core.isCur('cal') && (window.scrollY || 0) > 0.5 && state.startCalScrollGlide) {
          state.startCalScrollGlide(0, 0, 'close');
        }
        if (perf && perf.endExpand) perf.endExpand('cal-dp');
        if (state.syncCalRects) state.syncCalRects();
      }
      return;
    }

    dpw.classList.remove('open');
  }
  const dxBtn = state.$('#dx');
  let dxDown = null,
    dxClosedAt = 0;
  dxBtn.addEventListener('pointerdown', e => {
    if (e.isPrimary === false) return;
    if (state.cancelCalScrollGlide) state.cancelCalScrollGlide();
    if (e.pointerType !== 'keyboard') e.preventDefault();
    dxDown = { id: e.pointerId, x: e.clientX, y: e.clientY };
  });
  window.addEventListener('pointerup', e => {
    if (!dxDown || e.pointerId !== dxDown.id) return;
    const d = dxDown;
    dxDown = null;
    if (!state.pOpen || !core.isCur('cal')) return;
    if (Math.hypot(e.clientX - d.x, e.clientY - d.y) <= 18) {
      dxClosedAt = performance.now();
      closeP();
    }
  });
  window.addEventListener('pointercancel', e => {
    if (dxDown && e.pointerId === dxDown.id) dxDown = null;
  });
  dxBtn.onclick = () => {
    if (performance.now() - dxClosedAt < 450) return;
    closeP();
  };

  const dfmt = (n, o) => core.i18n.date(n, o),
    md = { month: 'short', day: 'numeric' },
    GATE = {
      future: ['cal.gateFutureT', 'cal.gateFutureS'],
      old: ['cal.gateOldT', 'cal.gateOldS'],
      notperiod: ['cal.gateQuietT', 'cal.gateQuietS']
    },
    GC = {
      edit: 'cal.gcEdit',
      daily: 'cal.gcEdit',
      future: 'cal.gcFuture',
      old: 'cal.gcOld',
      notperiod: 'cal.gcNone'
    },
    KMSG = {
      create: 'cal.kCreate',
      'pull-start': 'cal.kPull',
      extend: 'cal.kExtend',
      'trim-head': 'cal.kTrimS',
      'trim-tail': 'cal.kTrimE',
      close: 'cal.kClose',
      split: 'cal.kSplit',
      delete: 'cal.kDelete'
    },
    BLANK = () => ({ pain_present: false, pain_level: null, flow_level: 4, mood_level: null, mood_tags: [] }),
    fade = (el, m) => {
      el.textContent = m;
      if (state.reduce || !m) return;
      const isMobView = !document.body.classList.contains('piq-shell');
      el.animate(
        isMobView
          ? [
              { opacity: 0, transform: 'translate3d(0,6px,0)' },
              { opacity: 0.75, transform: 'translate3d(0,0,0)' }
            ]
          : [
              { opacity: 0, filter: 'blur(6px)' },
              { opacity: 0.75, filter: 'blur(0)' }
            ],
        { duration: 680, easing: 'cubic-bezier(.2,.9,.1,1)' }
      );
    },
    clearSvTimer = () => {
      if (svClearT) {
        clearTimeout(svClearT);
        svClearT = 0;
      }
    },
    say = m => {
      clearSvTimer();
      fade(state.$('#sv'), m);
    },
    sayTransientSaved = m => {
      clearSvTimer();
      const svEl = state.$('#sv');
      if (!svEl) return;
      svEl.hidden = false;
      svEl.style.opacity = '';
      fade(svEl, m);
      svClearT = setTimeout(() => {
        svClearT = 0;
        if (!svEl || svEl.textContent !== m) return;
        if (state.reduce || typeof svEl.animate !== 'function') {
          svEl.textContent = '';
          return;
        }
        const a = svEl.animate(
          [{ opacity: 0.75 }, { opacity: 0 }],
          { duration: 520, easing: 'cubic-bezier(.22,.72,.24,1)', fill: 'forwards' }
        );
        a.onfinish = () => {
          if (svEl.textContent === m) svEl.textContent = '';
          try {
            a.cancel();
          } catch (_) {}
          svEl.style.opacity = '';
        };
      }, 2400);
    },
    bsay = m => fade(state.$('#bxm'), m);

  let D = BLANK(),
    saveT = 0,
    saveSnap = null,
    svClearT = 0,
    wasOk = null,
    noteN = 0,
    wasFull = false,
    nsp = [];
  const dtl = state.$('#dtl');
  const druler = PG.querySelector('#druler');
  const calOvRow = PG.querySelector('#cal-ov-row'),
    calOvBtn = PG.querySelector('#cal-ov-btn'),
    calOvPop = PG.querySelector('#cal-ov-pop');
  const mtagsBox = state.$('#mtags');
  const ntLock = state.$('#nt-lock'),
    ntTip = state.$('#nt-tip');
  const disruptBox = PG.querySelector('#disrupt-box'),
    disruptToggle = PG.querySelector('#disrupt-toggle'),
    disruptPanel = PG.querySelector('#disrupt-panel'),
    mucusBox = PG.querySelector('#mucus-box'),
    mucusTog = PG.querySelector('#mucus-tog'),
    mucusGx = PG.querySelector('#mucus-gx'),
    mucusVal = PG.querySelector('#mucus-val'),
    mucusSub = PG.querySelector('#mucus-sub'),
    mucusInfoBtn = PG.querySelector('#mucus-info-btn'),
    mucusInfoPop = PG.querySelector('#mucus-info-pop');
  let mucusOpen = false;

  function closeDisruptPanel(durClose = 580) {
    if (!disruptPanel) return;
    const isOpen =
      !disruptPanel.hidden ||
      (disruptToggle && disruptToggle.getAttribute('aria-expanded') === 'true');
    if (!isOpen) {
      if (disruptToggle) disruptToggle.setAttribute('aria-expanded', 'false');
      return;
    }
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(disruptPanel, false, {
        trigger: disruptToggle,
        tier: 'popover',
        durClose,
        siblings: [PG.querySelector('#dtl')].filter(Boolean),
        clipParent: null
      });
    } else {
      disruptPanel.hidden = true;
      if (disruptToggle) disruptToggle.setAttribute('aria-expanded', 'false');
    }
  }

  if (disruptToggle && disruptPanel) {
    disruptToggle.addEventListener('click', e => {
      const next = disruptPanel.hidden || disruptToggle.getAttribute('aria-expanded') !== 'true';
      const r = e.currentTarget.getBoundingClientRect();
      state.wave(r.left + r.width / 2, r.top + r.height / 2);
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(disruptPanel, next, {
          trigger: disruptToggle,
          tier: 'popover',
          durOpen: 680,
          durClose: 580,
          siblings: [PG.querySelector('#dtl')].filter(Boolean),
          clipParent: null
        });
      } else {
        disruptPanel.hidden = !next;
        disruptToggle.setAttribute('aria-expanded', next ? 'true' : 'false');
      }
      state.buzz(5);
    });
    disruptPanel.querySelectorAll('.d-pill').forEach(btn => {
      btn.addEventListener('click', async e => {
        const c = cycAt(state.sel);
        if (!c || !core.api.cycles || typeof core.api.cycles.setDisruptors !== 'function') return;
        const isValid = captureGuard();
        const bit = Number(btn.dataset.flag) | 0;
        const curFlags = c.disruptorFlags | 0;
        const nextFlags = curFlags ^ bit;
        c.disruptorFlags = nextFlags;
        syncDisruptors(c);
        const r = e.currentTarget.getBoundingClientRect();
        state.wave(r.left + r.width / 2, r.top + r.height / 2);
        state.buzz(6);
        const r_ = await core.api.cycles.setDisruptors(c.id, nextFlags);
        if (!isValid()) return;
        if (!r_ || !r_.ok) {
          c.disruptorFlags = curFlags;
          const curC = state.sel != null ? cycAt(state.sel) : null;
          if (curC && curC.id === c.id) syncDisruptors(curC);
        }
      });
    });
  }

  function syncDisruptors(c) {
    if (!disruptBox || !disruptPanel) return;
    if (!c) {
      disruptBox.hidden = true;
      closeDisruptPanel(1);
      return;
    }
    const flags = c.disruptorFlags | 0;
    disruptBox.hidden = false;
    disruptPanel.querySelectorAll('.d-pill').forEach(btn => {
      const bit = Number(btn.dataset.flag) | 0;
      btn.setAttribute('aria-pressed', (flags & bit) !== 0 ? 'true' : 'false');
    });
  }

  const MUCUS_KEYS = { dry: 'mucus.dry', sticky: 'mucus.sticky', eggwhite: 'mucus.eggwhite' };

  function closeMucusInfo(durClose = 580) {
    if (!mucusInfoPop) return;
    const isOpen = !mucusInfoPop.hidden || (mucusInfoBtn && mucusInfoBtn.getAttribute('aria-expanded') === 'true');
    if (!isOpen) {
      if (mucusInfoBtn) mucusInfoBtn.setAttribute('aria-expanded', 'false');
      return;
    }
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(mucusInfoPop, false, {
        trigger: mucusInfoBtn,
        tier: 'popover',
        durClose,
        siblings: [mucusGx, PG.querySelector('#nt-rd'), PG.querySelector('#sv')].filter(Boolean),
        clipParent: null
      });
    } else {
      mucusInfoPop.hidden = true;
      if (mucusInfoBtn) mucusInfoBtn.setAttribute('aria-expanded', 'false');
    }
  }

  if (mucusInfoBtn && mucusInfoPop) {
    mucusInfoBtn.addEventListener('click', e => {
      const next = mucusInfoPop.hidden || mucusInfoBtn.getAttribute('aria-expanded') !== 'true';
      const r = e.currentTarget.getBoundingClientRect();
      state.wave(r.left + r.width / 2, r.top + r.height / 2);
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(mucusInfoPop, next, {
          trigger: mucusInfoBtn,
          tier: 'popover',
          durOpen: 680,
          durClose: 580,
          siblings: [mucusGx, PG.querySelector('#nt-rd'), PG.querySelector('#sv')].filter(Boolean),
          clipParent: null
        });
      } else {
        mucusInfoPop.hidden = !next;
        mucusInfoBtn.setAttribute('aria-expanded', next ? 'true' : 'false');
      }
      state.buzz(5);
    });
  }

  if (mucusTog) {
    mucusTog.addEventListener('click', async e => {
      if (state.sel == null || state.sel !== core.m.TODAY) return;
      const cur = core.m.mucusAt ? core.m.mucusAt(state.sel) : null;
      const nextOpen = !mucusOpen;
      mucusOpen = nextOpen;
      mucusTog.setAttribute('aria-pressed', nextOpen ? 'true' : 'false');
      if (mucusGx) mucusGx.classList.toggle('on', nextOpen);
      const r = e.currentTarget.getBoundingClientRect();
      state.wave(r.left + r.width / 2, r.top + r.height / 2);
      state.buzz(6);
      if (!nextOpen && cur != null && core.api.signals && typeof core.api.signals.upsertMucus === 'function') {
        const isValid = captureGuard();
        const targetN = state.sel;
        const dateIso = core._data.iso(targetN);
        if (mucusBox) {
          mucusBox.querySelectorAll('.mucus-seg').forEach(b => b.setAttribute('aria-pressed', 'false'));
        }
        if (mucusVal) mucusVal.textContent = '—';
        if (mucusSub) mucusSub.textContent = core.i18n.t('mucus.none');
        const res = await core.api.signals.upsertMucus(null, dateIso);
        if (!isValid()) return;
        if (!res || !res.ok) {
          if (state.sel === targetN) syncMucus(targetN);
        }
      }
    });
  }

  if (mucusBox) {
    mucusBox.querySelectorAll('.mucus-seg').forEach(btn => {
      btn.addEventListener('click', async e => {
        if (state.sel == null || state.sel !== core.m.TODAY) return;
        if (!core.api.signals || typeof core.api.signals.upsertMucus !== 'function') return;
        const tier = btn.dataset.mucus;
        const cur = core.m.mucusAt ? core.m.mucusAt(state.sel) : null;
        const next = cur === tier ? null : tier;
        const dateIso = core._data.iso(state.sel);
        mucusBox.querySelectorAll('.mucus-seg').forEach(b => {
          b.setAttribute('aria-pressed', next && b.dataset.mucus === next ? 'true' : 'false');
        });
        if (mucusVal) mucusVal.textContent = next && MUCUS_KEYS[next] ? core.i18n.t(MUCUS_KEYS[next]) : '—';
        if (mucusSub) mucusSub.textContent = next ? core.i18n.t('ui.today') : core.i18n.t('mucus.none');
        const r = e.currentTarget.getBoundingClientRect();
        state.wave(r.left + r.width / 2, r.top + r.height / 2);
        state.buzz(6);
        const isValid = captureGuard();
        const res = await core.api.signals.upsertMucus(next, dateIso);
        if (!isValid()) return;
        if (!res || !res.ok) syncMucus(state.sel);
      });
    });
  }

  function syncMucus(n) {
    if (!mucusBox) return;
    const today = core.m.TODAY;
    const isToday = n != null && n === today;
    const isPast = n != null && n < today;
    const cur = n != null && core.m.mucusAt ? core.m.mucusAt(n) : null;
    if (isToday) {
      mucusBox.hidden = false;
      mucusBox.classList.remove('is-ro');
      mucusOpen = cur != null || mucusOpen;
      if (mucusTog) {
        mucusTog.hidden = false;
        mucusTog.disabled = false;
        mucusTog.setAttribute('aria-disabled', 'false');
        mucusTog.setAttribute('aria-pressed', mucusOpen ? 'true' : 'false');
      }
      if (mucusGx) mucusGx.classList.toggle('on', mucusOpen);
      if (mucusVal) mucusVal.textContent = cur && MUCUS_KEYS[cur] ? core.i18n.t(MUCUS_KEYS[cur]) : '—';
      if (mucusSub) mucusSub.textContent = cur ? core.i18n.t('ui.today') : core.i18n.t('mucus.none');
      mucusBox.querySelectorAll('.mucus-seg').forEach(b => {
        b.disabled = false;
        b.setAttribute('aria-disabled', 'false');
        b.setAttribute('aria-pressed', cur && b.dataset.mucus === cur ? 'true' : 'false');
      });
    } else if (isPast && cur) {
      mucusBox.hidden = false;
      mucusBox.classList.add('is-ro');
      mucusOpen = false;
      if (mucusTog) {
        mucusTog.hidden = true;
        mucusTog.setAttribute('aria-pressed', 'false');
      }
      if (mucusGx) mucusGx.classList.remove('on');
      if (mucusVal) mucusVal.textContent = MUCUS_KEYS[cur] ? core.i18n.t(MUCUS_KEYS[cur]) : cur;
      if (mucusSub) mucusSub.textContent = core.i18n.t('mucus.readonly');
      mucusBox.querySelectorAll('.mucus-seg').forEach(b => {
        b.disabled = true;
        b.setAttribute('aria-disabled', 'true');
        b.setAttribute('aria-pressed', b.dataset.mucus === cur ? 'true' : 'false');
      });
    } else {
      mucusBox.hidden = true;
      mucusBox.classList.remove('is-ro');
      mucusOpen = false;
      closeMucusInfo(1);
      if (mucusTog) {
        mucusTog.hidden = true;
        mucusTog.setAttribute('aria-pressed', 'false');
      }
      if (mucusGx) mucusGx.classList.remove('on');
      mucusBox.querySelectorAll('.mucus-seg').forEach(b => {
        b.setAttribute('aria-pressed', 'false');
      });
    }
  }

  function closeCalOvPop(durClose = 580) {
    if (!calOvPop) return;
    const isOpen = !calOvPop.hidden || (calOvBtn && calOvBtn.getAttribute('aria-expanded') === 'true');
    if (!isOpen) {
      if (calOvBtn) calOvBtn.setAttribute('aria-expanded', 'false');
      return;
    }
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(calOvPop, false, {
        trigger: calOvBtn,
        tier: 'popover',
        durClose,
        siblings: [PG.querySelector('#bxw'), PG.querySelector('#dtl')].filter(Boolean),
        clipParent: null
      });
    } else {
      calOvPop.hidden = true;
      if (calOvBtn) calOvBtn.setAttribute('aria-expanded', 'false');
    }
  }

  if (calOvBtn && calOvPop) {
    calOvBtn.addEventListener('click', e => {
      const next = calOvPop.hidden || calOvBtn.getAttribute('aria-expanded') !== 'true';
      const r = e.currentTarget.getBoundingClientRect();
      state.wave(r.left + r.width / 2, r.top + r.height / 2);
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(calOvPop, next, {
          trigger: calOvBtn,
          tier: 'popover',
          durOpen: 680,
          durClose: 580,
          siblings: [PG.querySelector('#bxw'), PG.querySelector('#dtl')].filter(Boolean),
          clipParent: null
        });
      } else {
        calOvPop.hidden = !next;
        calOvBtn.setAttribute('aria-expanded', next ? 'true' : 'false');
      }
    });
  }

  if (druler) {
    let drDrag = null,
      drSup = false;
    druler.addEventListener('pointerdown', e => {
      drDrag = { x: e.clientX, y: e.clientY, id: e.pointerId, act: false };
    });
    druler.addEventListener('pointermove', e => {
      if (!drDrag) return;
      const dx = e.clientX - drDrag.x,
        dy = e.clientY - drDrag.y;
      if (!drDrag.act) {
        if (Math.abs(dx) > 10 && Math.abs(dx) > Math.abs(dy)) {
          drDrag.act = true;
          try {
            druler.setPointerCapture(drDrag.id);
          } catch (_) {}
        } else return;
      }
      const stepW = Math.max(28, (druler.clientWidth || 280) / 7);
      while (Math.abs(e.clientX - drDrag.x) >= stepW * 0.78) {
        const curDx = e.clientX - drDrag.x;
        const dir = curDx > 0 ? -1 : 1;
        drDrag.x += curDx > 0 ? stepW * 0.78 : -stepW * 0.78;
        if (state.sel != null) selectDay(state.sel + dir);
      }
    });
    const endDr = () => {
      if (drDrag && drDrag.act) {
        drSup = true;
        setTimeout(() => (drSup = false), 80);
      }
      drDrag = null;
    };
    druler.addEventListener('pointerup', endDr);
    druler.addEventListener('pointercancel', endDr);
    druler.addEventListener('click', e => {
      if (drSup) return;
      const btn = e.target && e.target.closest ? e.target.closest('.dr-d') : null;
      if (!btn) return;
      const d = Number(btn.dataset.d);
      if (Number.isFinite(d) && d !== state.sel) selectDay(d);
    });
  }

  function renderRuler(n) {
    if (!druler) return;
    const today = core.m.TODAY;
    const hadFocus = druler.contains(document.activeElement);
    const f = document.createDocumentFragment();
    for (let d = n - 3; d <= n + 3; d++) {
      const ty = typeOf(d),
        sf = softOf(d),
        tyCls =
          ty === 'period'
            ? 'ty-period'
            : ty === 'pred'
              ? 'ty-pred'
              : ty === 'ov'
                ? 'ty-ov'
                : ty === 'ovWin'
                  ? 'ty-ow'
                  : sf
                    ? 'ty-lc'
                    : '';
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'dr-d' + (tyCls ? ' ' + tyCls : '') + (d === n ? ' cur' : '') + (d === today ? ' td' : '');
      btn.dataset.d = String(d);
      btn.setAttribute('aria-label', dfmt(d, { weekday: 'short', month: 'short', day: 'numeric' }));
      if (d === n) btn.setAttribute('aria-current', 'date');
      const wk = document.createElement('span');
      wk.className = 'dr-wk';
      wk.textContent = dfmt(d, { weekday: 'narrow' });
      const dot = document.createElement('i');
      dot.className = 'dr-dot';
      dot.setAttribute('aria-hidden', 'true');
      const num = document.createElement('span');
      num.className = 'dr-num';
      num.textContent = String(core.m.dOf(d).getUTCDate());
      btn.append(wk, dot, num);
      f.append(btn);
    }
    druler.textContent = '';
    druler.append(f);
    if (hadFocus) {
      const curBtn = druler.querySelector('.dr-d.cur');
      if (curBtn) {
        try {
          curBtn.focus({ preventScroll: true });
        } catch (_) {}
      }
    }
  }

  function closeNtTip(durClose = 580) {
    if (!ntTip) return;
    const isOpen = !ntTip.hidden || (ntLock && ntLock.getAttribute('aria-expanded') === 'true');
    if (!isOpen) {
      if (ntLock) ntLock.setAttribute('aria-expanded', 'false');
      return;
    }
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(ntTip, false, {
        trigger: ntLock,
        tier: 'popover',
        durClose,
        siblings: [PG.querySelector('#ntw'), PG.querySelector('#sv')].filter(Boolean)
      });
    } else {
      ntTip.hidden = true;
      if (ntLock) ntLock.setAttribute('aria-expanded', 'false');
    }
  }

  if (ntLock && ntTip) {
    ntLock.addEventListener('click', e => {
      const next = ntTip.hidden || ntLock.getAttribute('aria-expanded') !== 'true';
      const r = e.currentTarget.getBoundingClientRect();
      state.wave(r.left + r.width / 2, r.top + r.height / 2);
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(ntTip, next, {
          trigger: ntLock,
          tier: 'popover',
          durOpen: 680,
          durClose: 580,
          siblings: [PG.querySelector('#ntw'), PG.querySelector('#sv')].filter(Boolean)
        });
      } else {
        ntTip.hidden = !next;
        ntLock.setAttribute('aria-expanded', next ? 'true' : 'false');
      }
    });
  }

  const MOOD_STARS = ['calm', 'happy', 'energetic', 'steady', 'irritable', 'anxious', 'sad', 'sensitive'],
    BODY_STARS = ['cramps', 'headache', 'bloating', 'back_ache', 'tender_breasts', 'fatigue', 'nausea', 'cravings', 'insomnia'],
    PLANET_STYLES = ['saturn', 'double', 'crescent', 'moonlet', 'banded'],
    MAX_TAGS = 8;

  let legacyTags = [];

  function planetSeed(id) {
    let h = 2166136261;
    for (let i = 0; i < id.length; i++) {
      h ^= id.charCodeAt(i);
      h = Math.imul(h, 16777619);
    }
    const u1 = ((h >>> 0) % 1000) / 1000,
      u2 = (((h >>> 8) ^ h) >>> 0) % 1000 / 1000,
      u3 = (((h >>> 16) ^ (h << 3)) >>> 0) % 1000 / 1000;
    const size = 16 + Math.round(u3 * 3);
    return {
      style: PLANET_STYLES[(h >>> 0) % PLANET_STYLES.length],
      dur: (3.8 + u1 * 3.0).toFixed(2) + 's',
      del: (-0.2 - u2 * 5.8).toFixed(2) + 's',
      amp: (2.5 + u3 * 2.0).toFixed(2) + 'px',
      tilt: (-26 + u2 * 44).toFixed(1) + 'deg',
      size: size + 'px',
      sizeSm: Math.max(14, size - 2) + 'px',
      ringAlpha: (0.28 + u1 * 0.16).toFixed(2)
    };
  }

  function buildPlanetBtn(id, mode, isLegacy, editable, onToggle) {
    const p = planetSeed(id);
    const isLit = mode === 'lit';
    const isGhost = mode === 'ghost';
    const isSelected = isLit || isGhost;
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className =
      'mtag pt-planet' +
      (isLit ? ' is-lit' : '') +
      (isGhost ? ' is-ghost' : '') +
      (isLegacy ? ' is-legacy' : '');
    btn.dataset.tag = id;
    btn.setAttribute('aria-pressed', isSelected ? 'true' : 'false');
    btn.disabled = !editable;
    btn.setAttribute('aria-disabled', editable ? 'false' : 'true');
    btn.style.setProperty('--pt-dur', p.dur);
    btn.style.setProperty('--pt-del', p.del);
    btn.style.setProperty('--pt-amp', p.amp);
    btn.style.setProperty('--pt-tilt', p.tilt);
    btn.style.setProperty('--pt-size', p.size);
    btn.style.setProperty('--pt-size-sm', p.sizeSm);
    btn.style.setProperty('--pt-ring', p.ringAlpha);

    const orb = document.createElement('i');
    orb.className = 'pt-orb';
    orb.dataset.pstyle = p.style;
    orb.setAttribute('aria-hidden', 'true');

    const lbl = document.createElement('span');
    lbl.className = 'pt-lbl';
    const tk = 'mood.tag.' + id;
    lbl.textContent = core.i18n.has(tk) ? core.i18n.t(tk) : id.replace(/_/g, ' ');

    btn.append(orb, lbl);
    btn.onclick = e => onToggle(id, btn, e);
    return btn;
  }

  function renderTags(editable, flipInfo) {
    if (!mtagsBox) return;
    const selectedList = Array.isArray(D.mood_tags) ? D.mood_tags : [];
    const selectedSet = new Set(selectedList);
    const cap = api.moodTags && typeof api.moodTags.limit === 'number' ? api.moodTags.limit : MAX_TAGS;

    if (!flipInfo) {
      legacyTags = [];
    }
    selectedList.forEach(id => {
      if (!MOOD_STARS.includes(id) && !BODY_STARS.includes(id) && !legacyTags.includes(id)) {
        legacyTags.push(id);
      }
    });

    mtagsBox.classList.toggle('is-maxed', selectedList.length >= cap);

    const toggleTag = (id, btn) => {
      if (!api.gate(state.sel).ok) return;
      const list = Array.isArray(D.mood_tags) ? D.mood_tags.slice() : [];
      const idx = list.indexOf(id);
      const toLit = idx < 0;
      if (!toLit) {
        list.splice(idx, 1);
      } else {
        if (list.length >= cap) {
          mtagsBox.classList.add('is-maxed');
          state.buzz(4);
          if (!state.reduce && typeof btn.animate === 'function') {
            btn.animate(
              [
                { transform: 'translate3d(0, 0, 0)' },
                { transform: 'translate3d(-4px, 0, 0)' },
                { transform: 'translate3d(4px, 0, 0)' },
                { transform: 'translate3d(-2.5px, 0, 0)' },
                { transform: 'translate3d(1.5px, 0, 0)' },
                { transform: 'translate3d(0, 0, 0)' }
              ],
              { duration: 260, easing: 'ease-out' }
            );
          }
          return;
        }
        list.push(id);
      }

      const curTray = mtagsBox.querySelector('.pt-tray');
      const wasFocused = document.activeElement === btn;
      let firstRect = null;
      if (toLit) {
        const orb = btn.querySelector('.pt-orb') || btn;
        firstRect = orb.getBoundingClientRect();
      } else {
        const trayBtn = curTray
          ? Array.from(curTray.querySelectorAll('.pt-planet[data-tag]')).find(el => el.dataset.tag === id)
          : null;
        const srcEl = trayBtn ? (trayBtn.querySelector('.pt-orb') || trayBtn) : (btn.querySelector('.pt-orb') || btn);
        firstRect = srcEl.getBoundingClientRect();
      }

      const prevTrayRects = new Map();
      if (curTray) {
        curTray.querySelectorAll('.pt-planet[data-tag]').forEach(el => {
          prevTrayRects.set(el.dataset.tag, el.getBoundingClientRect());
        });
      }

      D.mood_tags = list;
      state.buzz(4);
      state.wave(firstRect.left + firstRect.width / 2, firstRect.top + firstRect.height / 2);
      renderTags(true, { tag: id, toLit, firstRect, prevTrayRects, wasFocused });
      save();
    };

    const tray = document.createElement('div');
    tray.className =
      'pt-tray' +
      (selectedList.length ? '' : ' is-empty') +
      (selectedList.length >= 8 ? ' is-crowded' : '');
    tray.dataset.count = String(selectedList.length);
    tray.setAttribute('aria-label', core.i18n.t('cal.tagsLbl'));
    if (selectedList.length) {
      selectedList.forEach(id => {
        const isLeg = !MOOD_STARS.includes(id) && !BODY_STARS.includes(id);
        tray.append(buildPlanetBtn(id, 'lit', isLeg, editable, toggleTag));
      });
    } else {
      const dot = document.createElement('i');
      dot.className = 'pt-tray-dot';
      dot.setAttribute('aria-hidden', 'true');
      tray.append(dot);
    }

    const buildPoolBand = (bandKey, lblKey, ids) => {
      const band = document.createElement('div');
      band.className = 'pt-band';
      band.dataset.band = bandKey;

      const hd = document.createElement('div');
      hd.className = 'pt-hd';
      const eb = document.createElement('span');
      eb.className = 'eb';
      eb.textContent = core.i18n.t(lblKey);
      hd.append(eb);

      const pool = document.createElement('div');
      pool.className = 'pt-pool';
      ids.forEach(id => {
        const isLeg = !MOOD_STARS.includes(id) && !BODY_STARS.includes(id);
        const mode = selectedSet.has(id) ? 'ghost' : 'idle';
        pool.append(buildPlanetBtn(id, mode, isLeg, editable, toggleTag));
      });

      band.append(hd, pool);
      return band;
    };

    const bodyPoolIds = BODY_STARS.concat(legacyTags);
    mtagsBox.textContent = '';
    mtagsBox.append(
      tray,
      buildPoolBand('mood', 'cal.tagsMoodLbl', MOOD_STARS),
      buildPoolBand('body', 'cal.tagsBodyLbl', bodyPoolIds)
    );

    if (flipInfo) {
      const trayEls = Array.from(tray.querySelectorAll('.pt-planet[data-tag]'));
      const poolEls = Array.from(mtagsBox.querySelectorAll('.pt-pool .pt-planet[data-tag]'));
      const target = flipInfo.toLit
        ? trayEls.find(el => el.dataset.tag === flipInfo.tag)
        : poolEls.find(el => el.dataset.tag === flipInfo.tag);

      if (flipInfo.wasFocused && target) {
        try {
          target.focus({ preventScroll: true });
        } catch (_) {}
      }

      if (!state.reduce && typeof Element.prototype.animate === 'function') {
        if (target && flipInfo.firstRect) {
          const lastOrb = target.querySelector('.pt-orb') || target;
          const lastRect = lastOrb.getBoundingClientRect();
          const dx = (flipInfo.firstRect.left + flipInfo.firstRect.width / 2) - (lastRect.left + lastRect.width / 2);
          const dy = (flipInfo.firstRect.top + flipInfo.firstRect.height / 2) - (lastRect.top + lastRect.height / 2);
          if (Math.hypot(dx, dy) >= 1.5) {
            if (flipInfo.toLit) {
              target.classList.add('pt-flying');
              const anim = target.animate(
                [
                  { transform: `translate3d(${dx}px, ${dy}px, 0) scale(0.9)`, opacity: 0.72 },
                  { transform: 'translate3d(0, 0, 0) scale(1)', opacity: 1 }
                ],
                { duration: 620, easing: 'cubic-bezier(.22,.61,.36,1)' }
              );
              const done = () => target.classList.remove('pt-flying');
              anim.onfinish = done;
              anim.oncancel = done;
            } else {
              target.animate(
                [
                  { transform: `translate3d(${dx}px, ${dy}px, 0) scale(0.92)`, opacity: 0.9 },
                  { transform: 'translate3d(0, 0, 0) scale(1)', opacity: 1 }
                ],
                { duration: 540, easing: 'cubic-bezier(.22,.61,.36,1)' }
              );
            }
          }
        }

        trayEls.forEach(el => {
          const tag = el.dataset.tag;
          if (flipInfo.toLit && tag === flipInfo.tag) return;
          const prev = flipInfo.prevTrayRects && flipInfo.prevTrayRects.get(tag);
          if (!prev) return;
          const next = el.getBoundingClientRect();
          const dx = (prev.left + prev.width / 2) - (next.left + next.width / 2);
          if (Math.abs(dx) < 1.5) return;
          try {
            el.animate(
              [
                { transform: `translate3d(${dx}px, 0, 0)` },
                { transform: 'translate3d(0, 0, 0)' }
              ],
              { duration: 460, easing: 'cubic-bezier(.22,.61,.36,1)', composite: 'add' }
            );
          } catch (_) {
            el.animate(
              [
                { transform: `translate3d(${dx}px, 0, 0)` },
                { transform: 'translate3d(0, 0, 0)' }
              ],
              { duration: 460, easing: 'cubic-bezier(.22,.61,.36,1)' }
            );
          }
        });
      }
    }
  }

  const subOf = (n, c) => {
    const g = api.getDaily(n);
    return g
      ? core.i18n.t('cal.subFlow', {
          f: g.flow_level,
          p: g.pain_present ? core.i18n.t('cal.subPain', { p: g.pain_level }) : core.i18n.t('cal.subNoPain'),
          m: g.mood_level
        })
      : core.i18n.t('cal.logged');
  };

  function fill(dir) {
    const today = core.m.TODAY;
    state.$('#bxm').textContent = '';
    const n = state.sel,
      ty = typeOf(n),
      sf = softOf(n),
      f = info(n),
      future = n > today,
      c = cycAt(n),
      S = core.m.seg;
    state.$('#dd').textContent =
      dfmt(n, { weekday: 'short', month: 'short', day: 'numeric', year: 'numeric' }) +
      (n == today ? ' · ' + core.i18n.t('ui.today') : '');
    renderRuler(n);
    let hl, sub, s3;
    if (ty == 'period') {
      hl = core.i18n.t('cal.periodDayN', { n: n - c.s + 1 });
      sub = subOf(n, c);
      s3 =
        c.e == null
          ? `<b class="w">${core.i18n.t('cal.ongoing')}</b><span>${core.i18n.t('cal.statThisPeriod')}</span>`
          : `<b>${core.i18n.t('cal.statSpanDays', { n: c.e - c.s + 1 })}</b><span>${core.i18n.t('cal.statThisPeriod')}</span>`;
    } else if (ty == 'pred') {
      const w = S.pred.find(q => n >= q.s && n <= q.e);
      hl = core.i18n.t('cal.predDayN', { n: n - w.s + 1 });
      sub = core.i18n.t('cal.predEst');
      const snap =
        typeof api.snapshot === 'function'
          ? api.snapshot()
          : core._data && typeof core._data.snapshot === 'function'
            ? core._data.snapshot()
            : null;
      const pConf =
        snap &&
        snap.currentFuturePrediction &&
        typeof snap.currentFuturePrediction.confidence === 'number' &&
        isFinite(snap.currentFuturePrediction.confidence)
          ? snap.currentFuturePrediction.confidence
          : snap && snap.trace && typeof snap.trace.confidence === 'number' && isFinite(snap.trace.confidence)
            ? snap.trace.confidence
            : null;
      s3 =
        pConf != null
          ? `<b>${Math.round(pConf * 100)}%</b><span>${core.i18n.t('cal.statConf')}</span>`
          : `<b>${n - w.s + 1}<small class="x-of"> / ${w.e - w.s + 1}</small></b><span>${core.i18n.t('cal.statPredDay')}</span>`;
    } else if (ty == 'ov') {
      hl = core.i18n.t('cal.statOv');
      sub =
        n == today
          ? core.i18n.t('cal.peakNow')
          : n < today
            ? core.i18n.t('cal.peakEst')
            : core.i18n.t('cal.peakExpect');
      const ovConf =
        S.ovWin && typeof S.ovWin.confidence === 'number' && isFinite(S.ovWin.confidence) ? S.ovWin.confidence : null;
      s3 =
        ovConf != null
          ? `<b>${Math.round(ovConf * 100)}%</b><span>${core.i18n.t('cal.statConf')}</span>`
          : `<b class="w">${core.i18n.t('cal.statPeak')}</b><span>${core.i18n.t('cal.statOv')}</span>`;
    } else if (ty == 'ovWin') {
      const w = S.ovWin,
        o = S.ov;
      hl = core.i18n.t('cal.ovWinDayN', { a: n - w.s + 1, b: w.e - w.s + 1 });
      sub =
        n == w.e
          ? n == today
            ? core.i18n.t('cal.ovWinClosesToday')
            : core.i18n.t('cal.ovWinLast')
          : o != null && o > n
            ? core.i18n.t(core.i18n.plural(o - n, 'cal.ovIn'), { n: o - n })
            : core.i18n.t(core.i18n.plural(w.e - n, 'cal.closesIn'), { n: w.e - n });
      const owConf = w && typeof w.confidence === 'number' && isFinite(w.confidence) ? w.confidence : null;
      s3 =
        owConf != null
          ? `<b>${Math.round(owConf * 100)}%</b><span>${core.i18n.t('cal.statConf')}</span>`
          : `<b class="w">${core.i18n.t('cal.statOvWin')}</b><span>${core.i18n.t('cal.statWin')}</span>`;
    } else if (sf) {
      hl = core.i18n.t('cal.lcT');
      sub = core.i18n.t('cal.lcS');
      s3 = `<b class="w">${core.i18n.t('cal.statHazy')}</b><span>${core.i18n.t('cal.statLc')}</span>`;
    } else {
      hl = core.i18n.t('cal.quietT');
      sub = '';
      s3 = `<b class="w">${core.i18n.t('cal.statQuiet')}</b><span>${core.i18n.t('cal.statNone')}</span>`;
    }
    if (calOvRow) {
      const showOvNote = ty === 'ov' || ty === 'ovWin' || ty === 'pred' || !!sf;
      calOvRow.hidden = !showOvNote;
      if (!showOvNote) closeCalOvPop(1);
    }
    const mkCls = ty == 'period' ? 'p' : ty == 'pred' ? 'd' : ty == 'ov' ? 'o' : ty == 'ovWin' ? 'ow' : sf ? 'l' : 'q';
    s3 = `<i class="mk ${mkCls}"></i>` + s3;
    state.roll(state.$('#dt'), hl, dir);
    state.roll(state.$('#ds'), sub || '&nbsp;', dir);
    state.roll(
      state.$('#s1'),
      f.cd != null ? `<b>${f.cd}</b><span>${core.i18n.t('cal.stCd')}</span>` : `<b>—</b><span>${core.i18n.t('cal.stCd')}</span>`,
      dir
    );
    state.roll(
      state.$('#s2'),
      f.until != null ? `<b>${f.until}</b><span>${core.i18n.t('cal.stUntil')}</span>` : `<b>—</b><span>${core.i18n.t('cal.stNext')}</span>`,
      dir
    );
    state.roll(state.$('#s3'), s3, dir);
    state.$('#bxw').classList.toggle('on', !future);
    bnd();
    det();
  }

  function bnd() {
    const today = core.m.TODAY;
    const n = state.sel,
      c = cycAt(n),
      pv = [...core.m.CYC].reverse().find(q => endOf(q) < n);
    state.$('#lqt').textContent = c
      ? n == today && c.e == null
        ? core.i18n.t('cal.qStill')
        : core.i18n.t('cal.qInside')
      : n == today
        ? core.i18n.t('cal.qStartToday')
        : core.i18n.t('cal.qWas');
    state.$('#bs').setAttribute('aria-pressed', !!c && n == c.s);
    state.$('#be').setAttribute('aria-pressed', !!c && c.e != null && c.e == n);
    state.$('#be').setAttribute('aria-disabled', !c && !pv);
    state.$('#bc').setAttribute('aria-disabled', !c);
    state.$('#brm').classList.toggle('on', !!c);
    state.$('#bxs').textContent = c
      ? core.i18n.t('cal.periodRange', {
          a: dfmt(c.s, md),
          e: c.e == null ? core.i18n.t('cal.ongoing') : dfmt(c.e, md),
          d: core.i18n.t(core.i18n.plural(endOf(c) - c.s + 1, 'ui.day'), { n: endOf(c) - c.s + 1 })
        })
      : core.i18n.t('cal.noPeriodDay');
    syncDisruptors(c);
  }

  function det() {
    const n = state.sel,
      g = api.gate(n),
      ok = g.ok,
      jw = api.journal.writable(n),
      today = core.m.TODAY,
      hasPastMucus = n != null && n < today && !!(core.m.mucusAt && core.m.mucusAt(n)),
      hasRgContent = ok || jw || hasPastMucus;
    nt.readOnly = !jw;
    nt.setAttribute('aria-readonly', jw ? 'false' : 'true');
    if (!ok) {
      state.gateR = g.reason;
      state.$('#gh').textContent = core.i18n.t(GATE[g.reason][0]);
      state.$('#gs').textContent = core.i18n.t(GATE[g.reason][1]);
    }
    state.$('#gcode').textContent = core.i18n.t(ok ? (jw ? GC.edit : GC.daily) : GC[g.reason]);
    {
      const sk = ok ? 'edit' : g.reason;
      ['future', 'old', 'notperiod', 'edit'].forEach(k => dtl.classList.toggle('x-st-' + k, k === sk));
    }
    dtl.classList.toggle('x-no-per', !ok);
    const ntRd = PG.querySelector('#nt-rd');
    if (ntRd) ntRd.hidden = !ok && !jw;
    D = api.getDaily(n) || BLANK();
    if (!Array.isArray(D.mood_tags)) D.mood_tags = [];
    RF.v = D.flow_level;
    RP.v = D.pain_level || 5;
    RM.v = D.mood_level || RM.v || 5;
    RM.unset = D.mood_level == null;
    if (ok) {
      RF.cue();
      RM.cue();
      if (D.pain_present) RP.cue();
    }
    state.$('#pt').setAttribute('aria-pressed', D.pain_present);
    state.$('#pt').disabled = !ok;
    state.$('#pt').setAttribute('aria-disabled', ok ? 'false' : 'true');
    state.$('#pgx').classList.toggle('on', ok && D.pain_present);
    if (ok) renderTags(true);
    syncMucus(n);
    if (document.activeElement !== nt) nt.value = api.journal.get(n).note;
    noteN = api.journal.countNote(nt.value);
    wasFull = noteN >= NM;
    ntw.classList.toggle('near', noteN >= NM * 0.9);
    readouts();
    const svEl = state.$('#sv');
    if (svEl) {
      clearSvTimer();
      svEl.hidden = !ok && !jw;
      svEl.style.opacity = '';
      svEl.textContent = !ok
        ? jw
          ? ''
          : core.i18n.t(GATE[g.reason][1])
        : jw
          ? ''
          : core.errors.text('JOURNAL_READONLY');
    }
    const grow = ok && wasOk === false;
    state.$('#gate').classList.toggle('on', !ok);
    state.$('#rg').classList.toggle('on', hasRgContent);
    if (grow) slab();
    wasOk = ok;
    rulerA11y(ok);
    if (state.pOpen) state.gsize();
  }

  let detailSizedKey = '';
  function ensureDetailSized(force) {
    if (!state.pOpen) return;
    const key = state.SW + 'x' + state.SH + '@' + state.dpr;
    if (!force && detailSizedKey === key && RF.w > 0) {
      state.gsize();
      return;
    }
    RF.size();
    RP.size();
    RM.size();
    state.gsize();
    nsize();
    if (RF.w > 0 || state.SW > 0) detailSizedKey = key;
  }
  function invalidateDetailSize() {
    detailSizedKey = '';
  }
  function resetDetailScrub() {
    clearTimeout(saveT);
    saveT = 0;
    saveSnap = null;
    ntComp = false;
    mucusOpen = false;
    D = BLANK();
    legacyTags = [];
    state.sel = null;
    cfOpen = false;
    cfRun = null;
    cfBack = null;
    if (cf) {
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.modal === 'function' && !cf.hidden) {
        try {
          PIQMotion.modal(cf, cfi, false, { durClose: 0 });
        } catch (_) {}
      }
      cf.hidden = true;
      cf.setAttribute('aria-hidden', 'true');
    }
    document.body.classList.remove('cf-open');
    if (cfm) cfm.textContent = '';
    if (cft) cft.textContent = '';
    clearSvTimer();
    closeMucusInfo(1);
    closeCalOvPop(1);
    closeNtTip(1);
    closeDisruptPanel(1);
    cancelDpAnim();
    if (mucusTog) mucusTog.setAttribute('aria-pressed', 'false');
    if (mucusGx) mucusGx.classList.remove('on');
    if (mucusBox) {
      mucusBox.hidden = true;
      mucusBox.querySelectorAll('.mucus-seg').forEach(b => b.setAttribute('aria-pressed', 'false'));
    }
  }

  function rulerEditable(r, ed) {
    r.ro = !ed;
    r.cv.setAttribute('aria-disabled', ed ? 'false' : 'true');
    r.cv.tabIndex = ed ? 0 : -1;
  }
  function rulerA11y(ok) {
    rulerEditable(RF, ok);
    rulerEditable(RM, ok);
    rulerEditable(RP, ok && D.pain_present);
  }
  function slab() {
    const dp = state.$('#dp');
    dp.classList.remove('grow');
    void dp.offsetWidth;
    dp.classList.add('grow');
    const r = state.$('#rg').getBoundingClientRect(),
      x = r.left + r.width / 2,
      y = r.top + 34;
    state.wave(x, y);
    core.fx({ type: 'ring', x, y, dur: 1100 });
  }

  const PWK = [
      null,
      'cal.painW1',
      'cal.painW1',
      'cal.painW1',
      'cal.painW5',
      'cal.painW5',
      'cal.painW5',
      'cal.painW8',
      'cal.painW8',
      'cal.painW10',
      'cal.painW10'
    ],
    MWK = [
      null,
      'cal.moodW2',
      'cal.moodW2',
      'cal.moodW4',
      'cal.moodW4',
      'cal.moodW6',
      'cal.moodW6',
      'cal.moodW8',
      'cal.moodW8',
      'cal.moodW10',
      'cal.moodW10'
    ];

  function readouts() {
    const f = D.flow_level,
      mv = D.mood_level;
    state.$('#fv').textContent = core.i18n.t('cal.tier' + tierOf(f));
    state.$('#fc').textContent = core.i18n.t('cal.of10', { n: f });
    state.$('#pn').textContent = D.pain_present ? D.pain_level : '–';
    state.$('#pc').textContent = D.pain_present
      ? `/ 10 · ${core.i18n.t(PWK[D.pain_level])}`
      : core.i18n.t('cal.noPain');
    state.$('#mv').textContent = mv == null ? '—' : mv;
    state.$('#mc').textContent =
      mv == null ? core.i18n.t('cal.notSet') : `/ 10 · ${core.i18n.t(MWK[mv])}`;
    RF.cv.setAttribute('aria-valuenow', f);
    RF.cv.setAttribute('aria-valuetext', `${state.$('#fv').textContent}, ${state.$('#fc').textContent}`);
    const pv = D.pain_present ? D.pain_level || 5 : 5;
    RP.cv.setAttribute('aria-valuenow', pv);
    RP.cv.setAttribute(
      'aria-valuetext',
      D.pain_present ? `${state.$('#pn').textContent} ${state.$('#pc').textContent}` : core.i18n.t('cal.noPain')
    );
    RM.cv.setAttribute('aria-valuenow', mv == null ? 5 : mv);
    RM.cv.setAttribute(
      'aria-valuetext',
      mv == null ? core.i18n.t('cal.notSet') : `${state.$('#mv').textContent} ${state.$('#mc').textContent}`
    );
  }

  function flushPendingSave() {
    if (ntComp || !isAuthed()) return;
    if (!saveT && !saveSnap) return;
    clearTimeout(saveT);
    saveT = 0;
    const snap = saveSnap;
    saveSnap = null;
    if (snap && snap.n != null) {
      save(snap);
    }
  }

  async function save(target) {
    const isValid = captureGuard();
    const isOverride = !!(target && typeof target === 'object' && target.n != null);
    const n = isOverride ? target.n : state.sel;
    if (n == null || !isValid()) return;
    const rawNote = isOverride && typeof target.note === 'string' ? target.note : nt.value;
    const note = api.journal.truncate(rawNote),
      period = api.gate(n).ok;
    const dObj = isOverride && target.daily ? target.daily : D;
    let fail = '',
      skip = false,
      saved = false,
      dailyFailed = false;
    if (period) {
      if (dObj.mood_level == null) {
        skip = true;
        if (n === state.sel) say(core.i18n.t('cal.pickMood'));
      } else {
        const r = await api.putDaily(n, dObj);
        if (!isValid()) return;
        if (r && r.ok) {
          saved = true;
          if (n === state.sel) state.roll(state.$('#ds'), subOf(n, cycAt(n)), 0);
        } else {
          fail = r && r.code ? core.errors.text(r.code) : (r && r.message) || core.errors.text('INTERNAL_ERROR');
          dailyFailed = true;
        }
      }
    }
    let journalFailed = false;
    if (api.journal.writable(n) && note !== api.journal.get(n).note) {
      const jr = await api.journal.put(n, note);
      if (!isValid()) return;
      if (jr && jr.ok) saved = true;
      else {
        journalFailed = true;
        fail = fail || (jr && jr.code ? core.errors.text(jr.code) : (jr && jr.message) || core.errors.text('INTERNAL_ERROR'));
      }
    }
    if (!isValid() || n !== state.sel) return;
    if (dailyFailed && !journalFailed) det();
    if (fail) say(fail);
    else if (saved && !skip) {
      if (api.journal.writable(n)) {
        sayTransientSaved(
          core.i18n.has('journal.stSaved')
            ? core.i18n.t('journal.stSaved')
            : core.i18n.t('cal.savedNote')
        );
      } else {
        say(core.errors.text('JOURNAL_READONLY'));
      }
    }
  }

  async function doEdit(op) {
    const isValid = captureGuard();
    const n = state.sel,
      res = await core.edit(op, n);
    if (!isValid() || (res && res.stale)) return;
    if (!res.ok) {
      bsay(res.msg);
      return;
    }
    state.cutDay = res.kind == 'split' ? n : null;
    state.L3.forEach(L => state.grid.refresh(L));
    state.cutDay = null;
    echo(res);
    state.legend();
    state.unm();
    fill(1);
    bsay(res.merged.length ? core.i18n.t('cal.kJoined') : core.i18n.t(KMSG[res.kind]));
  }

  const kick = v => {
    if (!state.reduce) state.warpV += v;
  };
  function echo(res) {
    const c = state.L3[1].byN[res.n],
      pt = c ? ptOf(c) : [innerWidth / 2, innerHeight * 0.4],
      x = pt[0],
      y = pt[1],
      k = res.kind,
      mg = res.merged.length;
    state.wave(x, y);
    if (k == 'delete') {
      core.fx({ type: 'ring', x, y, dur: 1000 });
      core.fx({
        type: 'orb',
        from: { x, y },
        to: { x: state.SW * (0.2 + 0.6 * state.rnd(state.now, 1)), y: state.SH * 0.12 },
        dur: 1000
      });
      kick(700);
    } else if (k == 'split') {
      core.fx({ type: 'warp', x, y, dur: 900 });
      core.fx({ type: 'ring', x, y, dur: 1100 });
      kick(-500);
    } else if (mg) {
      core.fx({ type: 'warp', x, y, dur: 1100 });
      core.fx({ type: 'ring', x, y, dur: 1300 });
      core.fx({ type: 'bloom', x, y, dur: 900 });
      kick(-1300);
    } else if (/create|pull|extend/.test(k)) {
      core.fx({ type: 'bloom', x, y, dur: 900 });
      core.fx({ type: 'ring', x, y, dur: 1100 });
      kick(-800);
    } else {
      core.fx({ type: 'ring', x, y, dur: 1000 });
      kick(500);
    }
    state.buzz(k == 'delete' ? [8, 20, 8] : [10, 30, 10]);
  }

  state.$('#bs').onclick = () => doEdit('start');
  state.$('#be').onclick = () => doEdit('end');
  state.$('#bc').onclick = e => askDelete('clear', state.sel, e.currentTarget);
  state.$('#brm').onclick = e => askDelete('remove', state.sel, e.currentTarget);
  state.$('#pt').onclick = e => {
    if (!api.gate(state.sel).ok) return;
    D.pain_present = !D.pain_present;
    D.pain_level = D.pain_present ? RP.v || 5 : null;
    state.$('#pt').setAttribute('aria-pressed', D.pain_present);
    state.$('#pgx').classList.toggle('on', D.pain_present);
    rulerEditable(RP, api.gate(state.sel).ok && D.pain_present);
    if (D.pain_present) RP.cue();
    readouts();
    const r = e.currentTarget.getBoundingClientRect();
    state.wave(r.left + r.width / 2, r.top + r.height / 2);
    state.buzz(6);
    save();
  };

  const nt = state.$('#nt'),
    nc = state.$('#nc'),
    ntw = state.$('#ntw'),
    NM = api.journal.limit,
    NS = 72;
  function nsize() {
    const pw = Math.round(NS * state.dpr),
      perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
    if (perf) perf.resizeCanvas(nc, pw, pw);
    else if (nc.width !== pw || nc.height !== pw) {
      nc.width = pw;
      nc.height = pw;
    }
  }
  let ntComp = false;
  function syncNoteInput(e) {
    const composing = ntComp || !!(e && e.isComposing);
    if (!composing && api.journal.countNote(nt.value) > NM) {
      nt.value = api.journal.truncate(nt.value);
    }
    noteN = api.journal.countNote(nt.value);
    ntw.classList.toggle('near', noteN >= NM * 0.9);
    if (noteN >= NM && !wasFull) {
      wasFull = true;
      ntw.classList.remove('full');
      void ntw.offsetWidth;
      ntw.classList.add('full');
      const r = nc.getBoundingClientRect(),
        x = r.left + r.width / 2,
        y = r.top + r.height / 2;
      state.wave(x, y);
      core.fx({ type: 'ring', x, y, dur: 900 });
      state.buzz(12);
    } else if (noteN < NM) wasFull = false;
    clearTimeout(saveT);
    saveT = 0;
    if (composing) {
      saveSnap = null;
      return;
    }
    if (api.journal.writable(state.sel)) {
      const snap = {
        n: state.sel,
        note: nt.value,
        daily: D ? Object.assign({}, D) : null
      };
      saveSnap = snap;
      saveT = setTimeout(() => {
        saveT = 0;
        if (saveSnap === snap) saveSnap = null;
        save(snap);
      }, 450);
    }
  }
  nt.oninput = syncNoteInput;
  nt.addEventListener('focus', () => {
    if (state.cancelCalScrollGlide) state.cancelCalScrollGlide();
  });
  nt.addEventListener('blur', () => {
    if (!ntComp) flushPendingSave();
  });
  nt.addEventListener('compositionstart', () => {
    ntComp = true;
    clearTimeout(saveT);
    saveT = 0;
    saveSnap = null;
  });
  nt.addEventListener('compositionend', () => {
    ntComp = false;
    syncNoteInput();
  });

  function drawNote(t, dt) {
    const ntRd = PG.querySelector('#nt-rd');
    if (!state.$('#rg').classList.contains('on') || (ntRd && ntRd.hidden)) return;
    const c = nc.getContext('2d'),
      N = 30,
      fr = noteN / NM,
      lit = Math.floor(fr * N + 1e-6),
      cx = NS / 2,
      cy = NS / 2,
      T = state.reduce ? 0 : t;
    c.setTransform(state.dpr, 0, 0, state.dpr, 0, 0);
    c.clearRect(0, 0, NS, NS);
    c.lineCap = 'round';
    for (let i = 0; i < N; i++) {
      const a = -Math.PI / 2 + (i / N) * 6.2832,
        on = i < lit,
        hot = on && i >= N * 0.9,
        r1 = 19 + (hot ? Math.sin(T * 9 + i) * 0.8 : 0),
        r2 = on ? (hot ? 29 + 1.5 * Math.sin(T * 6 + i) : 26) : 23;
      c.strokeStyle = state.ik(on ? (hot ? 1 : 0.8) : 0.22);
      c.lineWidth = hot ? 1.6 : 1;
      c.beginPath();
      c.moveTo(cx + Math.cos(a) * r1, cy + Math.sin(a) * r1);
      c.lineTo(cx + Math.cos(a) * r2, cy + Math.sin(a) * r2);
      c.stroke();
    }
    if (fr >= 0.9 && !state.reduce && Math.random() < dt * (fr >= 1 ? 40 : 14)) {
      const a = Math.random() * 6.2832;
      nsp.push({
        x: cx + Math.cos(a) * 27,
        y: cy + Math.sin(a) * 27,
        vx: Math.cos(a) * (8 + 14 * Math.random()),
        vy: Math.sin(a) * (8 + 14 * Math.random()) - 6,
        t0: t
      });
    }
    nsp = nsp.filter(p => t - p.t0 < 1.4);
    for (const p of nsp) {
      const u = (t - p.t0) / 1.4;
      c.fillStyle = state.ik(0.9 * (1 - u));
      c.beginPath();
      c.arc(p.x + p.vx * u * 1.4, p.y + p.vy * u * 1.4, 1.3 * (1 - u) + 0.3, 0, 7);
      c.fill();
    }
    c.fillStyle = state.ik(0.85);
    c.font = core.canvasFont(700, 12, 'Inter,system-ui,sans-serif', { cjk: false });
    c.textAlign = 'center';
    c.textBaseline = 'middle';
    c.fillText(String(Math.max(0, NM - noteN)), cx, cy + 0.5);
  }

  state.$('#ql').onclick = () => {
    cancelQlTimer();
    state.dragging = false;
    state.tgt = 0;
    state.offV = 0;
    const today = core.m.TODAY;
    const openToday = () => {
      qlTimer = null;
      if (!core.isCur('cal')) return;
      if (state.view.y !== state.TDY || state.view.m !== state.TDM) return;
      if (state.pOpen && state.sel === today) {
        if (!document.body.classList.contains('piq-shell') && state.startCalScrollGlide) {
          state.startCalScrollGlide(computeDpScrollTarget(), 660, 'open');
        } else if (typeof PIQMotion !== 'undefined' && PIQMotion.revealIntoView) {
          PIQMotion.revealIntoView(state.$('#dpw'), { pad: 24, delay: 40 });
        }
        return;
      }
      selectDay(today);
    };
    if (state.view.y == state.TDY && state.view.m == state.TDM) {
      openToday();
    } else {
      state.grid.jump({ y: state.TDY, m: state.TDM });
      qlTimer = setTimeout(openToday, state.reduce ? 0 : 260);
    }
  };

  function Ruler(cv, cfg) {
    const r = {
      cv,
      c: cv.getContext('2d'),
      v: cfg.v0,
      nv: cfg.v0,
      vel: 0,
      hold: false,
      w: 0,
      h: 108,
      cfg,
      pad: cfg.pad || 16,
      unset: false,
      ro: false
    };
    r.X = u => r.pad + ((u - cfg.min) / (cfg.max - cfg.min)) * (r.w - 2 * r.pad);
    r.cue = () => {
      if (!r.cued) {
        r.cued = 1;
        r.cueT = -1;
      }
    };
    const set = e => {
      if (r.ro) return;
      const b = cv.getBoundingClientRect(),
        u = cfg.min + ((e.clientX - b.left - r.pad) / (r.w - 2 * r.pad)) * (cfg.max - cfg.min),
        v = state.clamp(Math.round(u), cfg.lo, cfg.max);
      if (v !== r.v || r.unset) {
        r.v = v;
        cfg.on(v);
        state.buzz(3);
      }
    };
    cv.addEventListener('keydown', e => {
      if (r.ro) return;
      const dir = { ArrowLeft: -1, ArrowDown: -1, ArrowRight: 1, ArrowUp: 1 }[e.key];
      let v;
      if (dir != null) v = r.v + dir;
      else if (e.key == 'Home') v = cfg.min;
      else if (e.key == 'End') v = cfg.max;
      else return;
      e.preventDefault();
      e.stopPropagation();
      v = state.clamp(v, cfg.lo, cfg.max);
      if (v !== r.v || r.unset) {
        r.v = v;
        r.unset = false;
        cfg.on(v);
        state.buzz(3);
      }
    });
    let st = null;
    cv.addEventListener('pointerdown', e => {
      if (r.ro) return;
      st = { x: e.clientX, y: e.clientY, id: e.pointerId, act: false };
    });
    cv.addEventListener('pointermove', e => {
      if (!st) return;
      if (!st.act) {
        const dx = Math.abs(e.clientX - st.x),
          dy = Math.abs(e.clientY - st.y);
        if (dx > 6 && dx > dy) {
          st.act = true;
          r.hold = true;
          try {
            cv.setPointerCapture(st.id);
          } catch (_) {}
          set(e);
        } else return;
      } else set(e);
    });
    cv.addEventListener('pointerup', e => {
      if (st && !st.act) set(e);
      st = null;
      r.hold = false;
    });
    cv.addEventListener('pointercancel', () => {
      st = null;
      r.hold = false;
    });
    r.size = () => {
      r.w = cv.clientWidth;
      if (!r.w) return;
      const pw = Math.round(r.w * state.dpr),
        ph = Math.round(r.h * state.dpr),
        perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
      if (perf) perf.resizeCanvas(cv, pw, ph);
      else if (cv.width !== pw || cv.height !== ph) {
        cv.width = pw;
        cv.height = ph;
      }
    };
    r.draw = (t, dt) => {
      if (!r.w) return;
      if (r.cueT === -1) r.cueT = t + 1.1;
      else if (r.cueT > 0 && t >= r.cueT) {
        r.cueT = 0;
        if (!state.reduce) r.nv += r.v > 5.5 ? -0.7 : 0.7;
      }
      const c = r.c,
        y0 = 62,
        sy = 22,
        up = cfg.up,
        rng = cfg.max - cfg.min,
        fr = state.clamp((r.nv - cfg.min) / rng),
        un = r.unset;
      r.vel += ((r.v - r.nv) * 420 - r.vel * 27) * dt;
      r.nv += r.vel * dt;
      if (state.reduce) {
        r.nv = r.v;
        r.vel = 0;
      }
      const nv = r.nv;
      c.setTransform(state.dpr, 0, 0, state.dpr, 0, 0);
      c.clearRect(0, 0, r.w, r.h);
      c.lineCap = 'round';
      c.strokeStyle = state.ik(0.3);
      c.lineWidth = 0.8;
      c.beginPath();
      c.moveTo(r.X(cfg.min), y0);
      c.lineTo(r.X(cfg.max), y0);
      c.stroke();
      if (!un) {
        c.strokeStyle = state.ik(1);
        c.lineWidth = 1.4;
        c.beginPath();
        c.moveTo(r.X(cfg.min), y0);
        c.lineTo(r.X(nv), y0);
        c.stroke();
      }
      const n = Math.round(rng / cfg.step);
      for (let i = 0; i <= n; i++) {
        const u = cfg.min + i * cfg.step,
          x = r.X(u),
          maj = Math.abs(u - Math.round(u)) < 1e-6,
          mid = !maj && Math.abs(u * 2 - Math.round(u * 2)) < 1e-6,
          g = state.gauss(u - nv, cfg.sig),
          ramp = up ? 0.5 + (0.9 * (u - cfg.min)) / rng : 1,
          h = (maj ? 18 : mid ? 11 : 6) * ramp + 11 * g * (un ? 0.3 : 1);
        c.strokeStyle = state.ik(
          ((u <= nv + 1e-6 && !un ? 0.95 : 0.3) + 0.3 * g) * (up && !un ? 0.55 + (0.45 * (u - cfg.min)) / rng : 1)
        );
        c.lineWidth = maj ? 1.5 : 0.8;
        c.beginPath();
        c.moveTo(x, y0);
        c.lineTo(x, y0 - h);
        c.stroke();
      }
      c.textBaseline = 'middle';
      for (let u = Math.ceil(cfg.min); u <= cfg.max; u++) {
        const lab = cfg.lab(u),
          on = u === r.v && !un,
          x = r.X(u);
        if (lab != null) {
          c.fillStyle = state.ik(on ? 1 : 0.5);
          c.font = core.canvasFont(on ? 800 : 700, 10.5, 'Inter,system-ui,sans-serif');
          c.textAlign = u == cfg.min ? 'left' : u == cfg.max ? 'right' : 'center';
          c.fillText(lab, x + (u == cfg.min ? -6 : u == cfg.max ? 6 : 0), y0 + 19);
        }
        if (cfg.num) {
          c.fillStyle = state.ik(on ? 0.95 : 0.24 + 0.4 * state.gauss(u - nv, 1.2));
          c.font = core.canvasFont(on ? 800 : 600, 9.5, 'Inter,system-ui,sans-serif', { cjk: false });
          c.textAlign = 'center';
          c.fillText(String(u), x, y0 + 35);
        }
      }
      const nx = r.X(nv),
        gr = c.createLinearGradient(0, sy - 10, 0, y0 + 8);
      gr.addColorStop(0, state.ik(0.2 * (un ? 0.4 : 1)));
      gr.addColorStop(0.4, state.ik(0.9 * (un ? 0.4 : 1)));
      gr.addColorStop(1, state.ik(0.2));
      c.strokeStyle = gr;
      c.lineWidth = 1;
      c.beginPath();
      c.moveTo(nx, sy);
      c.lineTo(nx, y0 + 8);
      c.stroke();
      const gR = 20 + (up ? 16 * fr : 0),
        gg = c.createRadialGradient(nx, sy, 0, nx, sy, gR);
      gg.addColorStop(0, state.ik((0.6 + (up ? 0.3 * fr : 0)) * (un ? 0.4 : 1)));
      gg.addColorStop(1, state.ik(0));
      c.fillStyle = gg;
      c.fillRect(nx - gR, sy - gR, gR * 2, gR * 2);
      const sr = 6.5 + (r.hold ? 2.5 : 0) + (up ? 3.5 * fr : 0);
      if (un) {
        c.strokeStyle = state.ik(0.8);
        c.lineWidth = 1;
        state.sp(c, nx, sy, sr, 0);
      } else {
        c.fillStyle = state.ik(1);
        state.sp(c, nx, sy, sr, 1);
      }
    };
    return r;
  }

  const FT = { 1: 'cal.tier1', 3: 'cal.tier2', 6: 'cal.tier3', 9: 'cal.tier4' },
    PT = { 1: 'cal.painW1', 5: 'cal.painW5', 8: 'cal.painW8', 10: 'cal.painW10' },
    MT = { 1: 'cal.moodW2', 10: 'cal.moodW10' };
  const RF = Ruler(state.$('#rf'), {
    min: 1,
    max: 10,
    lo: 1,
    step: 0.5,
    sig: 0.9,
    v0: 4,
    num: 1,
    lab: u => (FT[u] ? core.i18n.t(FT[u]) : null),
    on: v => {
      D.flow_level = v;
      readouts();
      save();
    }
  });
  const RP = Ruler(state.$('#rp'), {
    min: 1,
    max: 10,
    lo: 1,
    step: 0.5,
    sig: 0.9,
    v0: 5,
    num: 1,
    lab: u => (PT[u] ? core.i18n.t(PT[u]) : null),
    on: v => {
      D.pain_level = v;
      D.pain_present = true;
      readouts();
      save();
    }
  });
  const RM = Ruler(state.$('#rm'), {
    min: 1,
    max: 10,
    lo: 1,
    step: 0.5,
    sig: 0.9,
    v0: 5,
    num: 1,
    up: 1,
    pad: 26,
    lab: u => (MT[u] ? core.i18n.t(MT[u]) : null),
    on: v => {
      D.mood_level = v;
      RM.unset = false;
      readouts();
      save();
    }
  });

  function splitEb() {
    state.$$('#rg .rd>.eb').forEach(e => {
      const s = e.textContent,
        i = s.indexOf(' · ');
      if (i > 0) {
        const a = document.createElement('span'),
          b = document.createElement('span');
        a.className = 'x-hd';
        a.textContent = s.slice(0, i);
        b.className = 'x-sfx';
        b.textContent = s.slice(i);
        e.textContent = '';
        e.append(a, b);
      }
    });
  }
  splitEb();
  function retxt() {
    splitEb();
    if (state.pOpen && state.sel != null) fill(0);
    else renderTags(false);
  }
  return {
    fill,
    selectDay,
    closeP,
    cancelQlTimer,
    drawNote,
    nsize,
    ensureDetailSized,
    invalidateDetailSize,
    resetDetailScrub,
    RF,
    RP,
    RM,
    retxt
  };
};
