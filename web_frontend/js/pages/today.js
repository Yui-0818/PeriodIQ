/* ===== today.js =====
 * Today page assembly & 120Hz rAF loop.
 * De-gendered (ovWin / ov), dynamic core.m.TODAY reading, .info-btn/.src-pop disclosure.
 */
function boot_today(core, PG) {
  const PGID = 'today';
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

  const mqReduce = matchMedia('(prefers-reduced-motion:reduce)');
  let reduce = mqReduce.matches;
  const rnd = (i, k = 1) => {
      const x = Math.sin(i * 127.1 + k * 311.7) * 43758.5453;
      return x - Math.floor(x);
    };
  const t = (k, v) => core.i18n.t(k, v),
    plw = (n, b) => core.i18n.t(core.i18n.plural(n, b), { n }),
    dt = (d, o) => core.i18n.date(CS + d - 1, o || { weekday: 'short', month: 'short', day: 'numeric' });
  const nb = s => `<span class="x-nb">${s}</span>`,
    plain = h => String(h).replace(/<[^>]*>/g, ''),
    curCycle = T => T.CYC.filter(q => q.s <= T.TODAY).pop() || null,
    nextWin = T => {
      const c = curCycle(T);
      return T.seg.pred.find(w => w.s >= T.TODAY && (!c || w.s > c.s)) || null;
    },
    overWin = T => {
      const c = curCycle(T);
      if (!c) return null;
      return T.seg.pred.find(w => w.s < T.TODAY && w.s > c.s) || null;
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
  let PER = 5,
    CS = 0,
    HAS = false,
    ONG = false,
    NW = null,
    first = true,
    pCS = null,
    pCL = null,
    tt = 0;
  let mode = 0,
    v = 0,
    focus = null,
    px = 0.5,
    py = 0.35,
    lastMove = -9,
    idleMix = 0,
    last = 0,
    _mc = '',
    _mo = '',
    _sq = '';
  const state = {
    TODAY: 14,
    CL: 28,
    NEXT: false,
    DUE: false,
    rips: [],
    sparks: [],
    m: 0,
    sel: 14,
    cur: 14,
    warp: 0,
    wdir: 1,
    pulse: 0,
    intro: 0,
    spx: 0.5,
    spy: 0.35,
    dustP: 0,
    ink: '255,255,255',
    G: {},
    dpr: 1,
    skyDpr: 1,
    W: 0,
    H: 0,
    SW: 0,
    SH: 0,
    scrollY: 0
  };
  const KEYS = ['period', 'ovWin', 'ov', 'pred', 'lc'],
    CD = {
      period: ['today.segPeriod', 'm0'],
      ovWin: ['today.segOvWin', 'm2'],
      ov: ['today.segOv', 'm4'],
      pred: ['today.segPred', 'm3'],
      lc: ['today.segLc', 'm1']
    },
    SG = {},
    fxS = {},
    fxq = [],
    cw = $('#chips');
  KEYS.forEach(k => {
    SG[k] = { on: false, lit: 0, kick: 0, a: 1, b: 1, ta: 1, tb: 1, W: [] };
    fxS[k] = 1;
  });
  const cacheInk = () => (state.ink = getComputedStyle(root).getPropertyValue('--ink').trim());

  function roll(el, html, dir = 1) {
    if (el._h === html) return;
    el._h = html;
    const now = performance.now(),
      had = el.children.length > 0,
      n = document.createElement('span');
    n.className = 'r';
    n.innerHTML = html;
    n._t = now;
    [...el.children].forEach(o => {
      if (o.classList.contains('out') || reduce) {
        o.remove();
        return;
      }
      const young = now - (o._t || 0) < 260;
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
        du = isMob ? (young ? 220 : 520) : young ? 180 : 680;
      o.animate(
        isMob
          ? [
              { transform: 'none', opacity: 1 },
              { transform: `translate3d(0,${-dir * 26}%,0) scale(.96)`, opacity: 0 }
            ]
          : [
              { transform: 'none', opacity: 1, filter: 'blur(0)' },
              { transform: `translateY(${-dir * 38}%) scale(.9)`, opacity: 0, filter: 'blur(9px)' }
            ],
        { duration: du, easing: 'cubic-bezier(.5,0,.2,1)', fill: 'forwards' }
      ).onfinish = kill;
      setTimeout(kill, du + 120);
    });
    el.append(n);
    if (had && !reduce) {
      n.animate(
        isMob
          ? [
              { transform: `translate3d(0,${dir * 26}%,0) scale(1.04)`, opacity: 0 },
              { transform: 'none', opacity: 1 }
            ]
          : [
              { transform: `translateY(${dir * 38}%) scale(1.1)`, opacity: 0, filter: 'blur(12px)' },
              { transform: 'none', opacity: 1, filter: 'blur(0)' }
            ],
        { duration: isMob ? 780 : 1000, easing: isMob ? 'cubic-bezier(.22,.61,.36,1)' : 'cubic-bezier(.2,.9,.1,1)' }
      );
    }
  }

  const fmtR = (s, e) => {
      const a = core.m.dOf(s),
        b = core.m.dOf(e);
      if (a.getUTCFullYear() !== b.getUTCFullYear()) {
        return (
          core.i18n.date(s, { month: 'short', day: 'numeric', year: 'numeric' }) +
          '–' +
          core.i18n.date(e, { month: 'short', day: 'numeric', year: 'numeric' })
        );
      }
      if (a.getUTCMonth() !== b.getUTCMonth()) {
        return (
          core.i18n.date(s, { month: 'short', day: 'numeric' }) +
          '–' +
          core.i18n.date(e, { month: 'short', day: 'numeric' })
        );
      }
      return (
        core.i18n.date(s, { month: 'short', day: 'numeric' }) +
        (e > s ? '–' + core.i18n.date(e, { day: 'numeric' }) : '')
      );
    },
    inT = (k, d) => {
      const g = SG[k];
      return g.on && (k == 'lc' ? g.W.some(w => d >= w[0] && d <= w[1]) : d >= g.ta && d <= g.tb);
    };

  function info() {
    const d = state.sel,
      n = state.CL + 1 - d,
      pre = d == state.TODAY ? '' : nb(dt(d)) + ' · ',
      pw = NW,
      win = pw ? nb(fmtR(pw.s, pw.e)) : '',
      due = pw && state.DUE ? nb(core.i18n.date(pw.s, { month: 'short', day: 'numeric' })) : '';
    if (mode) {
      if (!state.NEXT) {
        if (state.DUE) return [t('today.expectedLate', { d: due }), t('today.noPredSub')];
        return [t('today.noPred'), t('today.noPredSub')];
      }
      return [
        n < 1
          ? d == state.TODAY
            ? t('today.expectedToday')
            : t('today.predStart')
          : n == 1
            ? t('today.tomorrow')
            : t('today.inDays', { n }),
        t('today.winEst', { w: win })
      ];
    }
    if (!HAS) return [t('today.quiet'), t('today.quietSub')];
    if (state.DUE && d == state.TODAY) return [t('today.expectedLate', { d: due }), pre + t('today.quietSub')];
    if (state.NEXT && d > state.CL) {
      return [d == state.TODAY ? t('today.expectedToday') : t('today.predStart'), pre + t('today.winEst', { w: win })];
    }
    if (inT('period', d)) {
      return [t('today.periodDay', { n: d }), pre + (d == state.TODAY && ONG ? t('today.ongoing') : t('today.recorded'))];
    }
    if (inT('ov', d)) return [d == state.TODAY ? t('today.peakToday') : t('today.peak'), pre + t('today.ovDay')];
    if (inT('ovWin', d)) {
      const o = SG.ov.on ? SG.ov.ta : null,
        l = SG.ovWin.tb - d;
      return [
        d == state.TODAY ? t('today.ovWinOpenToday') : t('today.ovWinOpen'),
        pre + (o && o > d ? plw(o - d, 'today.ovIn') : l ? plw(l, 'today.closesIn') : t('today.lastDay'))
      ];
    }
    if (inT('lc', d)) return [t('today.lcDays'), pre + t('today.lcSub')];
    return [
      t('today.cycleDay', { n: d }),
      pre +
        (state.NEXT
          ? t('today.nextEst', { d: nb(fmtR(pw.s, pw.s)) })
          : state.DUE
            ? t('today.expectedLate', { d: due })
            : t('today.noPredAvail'))
    ];
  }

  function aria(ti, s) {
    const q = mode ? (state.NEXT ? state.CL + 1 - state.sel : '—') : state.sel,
      tp = $('#tap');
    tp.setAttribute(
      'aria-label',
      t('today.ariaShow', {
        t: plain(ti),
        s: plain(s),
        mode: mode ? t('today.ariaUntil') : t('today.ariaDay'),
        q
      })
    );
    [tp, $('#sw')].forEach(b => b.setAttribute('aria-pressed', mode ? 'true' : 'false'));
    stage.setAttribute('role', 'group');
    stage.setAttribute(
      'aria-label',
      t('today.ringAria', {
        n: state.CL,
        next: state.NEXT ? ', ' + t('today.nextEst', { d: fmtR(NW.s, NW.s) }) : '',
        d: state.sel
      })
    );
    $('#home').setAttribute('aria-label', t('today.homeAria', { d: state.TODAY }));
  }

  function render(dir = 1) {
    const [ti, s] = info();
    roll($('#ttl'), ti, dir);
    roll($('#sub'), s, dir);
    roll($('#nw'), String(mode ? (state.NEXT ? state.CL + 1 - state.sel : '—') : state.sel), dir);
    const on = state.sel != state.TODAY,
      hm = $('#home');
    hm.classList.toggle('on', on);
    hm.tabIndex = on ? 0 : -1;
    if (on) hm.removeAttribute('aria-hidden');
    else hm.setAttribute('aria-hidden', 'true');
    aria(ti, s);
    rectDirty = true;
  }

  function ticks() {
    $$('#tk .t:not(.z)').forEach((el, i) => {
      el.style.transitionDelay = (mode ? i * 24 : (13 - i) * 14) + 'ms';
      el.classList.toggle('on', !!mode);
    });
  }

  function toggle() {
    mode ^= 1;
    if (!reduce) {
      state.warp = 1;
      state.wdir = mode ? 1 : -1;
    }
    state.pulse = 1;
    const kickKey = mode ? 'pred' : 'period';
    if (SG[kickKey] && SG[kickKey].on) SG[kickKey].kick = Math.max(SG[kickKey].kick, 0.75);
    const b = $('#tap').getBoundingClientRect();
    ripple(b.left + b.width / 2, b.top + b.height / 2);
    render(mode ? 1 : -1);
    ticks();
    core.buzz(10);
  }
  $('#tap').onclick = toggle;
  $('#sw').onclick = toggle;
  $('#tap').onpointerdown = e => e.stopPropagation();
  $('#home').onclick = () => {
    state.sel = state.TODAY;
    render(-1);
  };

  const cardSiblings = card => {
    if (!card) return [];
    if (card.id === 'k1') return [PG.querySelector('#k2'), PG.querySelector('#k3')].filter(Boolean);
    if (card.id === 'k2') return [PG.querySelector('#k3')].filter(Boolean);
    return [];
  };

  function closeInfoPops(exceptCard, durClose = 580) {
    const isShell = document.body.classList.contains('piq-shell');
    $$('.card').forEach(card => {
      if (card === exceptCard) return;
      const btn = card.querySelector('.info-btn'),
        pop = card.querySelector('.src-pop');
      if (!pop) return;
      const isOpen = !pop.hidden || (btn && btn.getAttribute('aria-expanded') === 'true');
      if (!isOpen) {
        if (btn) btn.setAttribute('aria-expanded', 'false');
        return;
      }
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(pop, false, {
          trigger: btn,
          tier: 'popover',
          durClose,
          siblings: cardSiblings(card),
          clipParent: !isShell && card.classList.contains('glass') ? card : null,
          onClose: () => {
            rectDirty = true;
          }
        });
      } else {
        if (btn) btn.setAttribute('aria-expanded', 'false');
        pop.hidden = true;
      }
      rectDirty = true;
    });
  }

  $$('.info-btn').forEach(btn => {
    btn.addEventListener('click', e => {
      e.stopPropagation();
      const card = btn.closest('.card'),
        pop = card && card.querySelector('.src-pop');
      if (!pop) return;
      const isShell = document.body.classList.contains('piq-shell');
      const nextOpen = pop.hidden || btn.getAttribute('aria-expanded') !== 'true';
      closeInfoPops(card);
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(pop, nextOpen, {
          trigger: btn,
          tier: 'popover',
          durOpen: 680,
          durClose: 580,
          siblings: cardSiblings(card),
          clipParent: !isShell && card && card.classList.contains('glass') ? card : null,
          onOpen: () => {
            rectDirty = true;
          },
          onClose: () => {
            rectDirty = true;
          }
        });
      } else {
        pop.hidden = !nextOpen;
        btn.setAttribute('aria-expanded', nextOpen ? 'true' : 'false');
      }
      rectDirty = true;
    });
  });

  function closeOvDet(durClose = 640) {
    const k2 = PG.querySelector('#k2'),
      k3 = PG.querySelector('#k3'),
      ovDet = PG.querySelector('#k2-ov'),
      isShell = document.body.classList.contains('piq-shell');
    if (!ovDet) return;
    const isOpen = !ovDet.hidden || (k2 && k2.getAttribute('aria-expanded') === 'true');
    if (!isOpen) {
      if (k2 && k2.classList.contains('ov-expandable')) k2.setAttribute('aria-expanded', 'false');
      return;
    }
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(ovDet, false, {
        trigger: k2 && k2.classList.contains('ov-expandable') ? k2 : undefined,
        tier: 'card',
        revealChildren: true,
        durClose,
        siblings: k3 ? [k3] : [],
        clipParent: !isShell ? k2 : null,
        onClose: () => {
          rectDirty = true;
        }
      });
    } else {
      ovDet.hidden = true;
      if (k2 && k2.classList.contains('ov-expandable')) k2.setAttribute('aria-expanded', 'false');
    }
    rectDirty = true;
  }

  const compArcEl = PG.querySelector('#comp-arc'),
    arcCursorEl = PG.querySelector('#arc-cursor'),
    k1Card = PG.querySelector('#k1'),
    k2Card = PG.querySelector('#k2'),
    k3Card = PG.querySelector('#k3'),
    k2OvDet = PG.querySelector('#k2-ov'),
    gridBox = PG.querySelector('.grid');
  if (gridBox) {
    gridBox.addEventListener('scroll', () => {
      rectDirty = true;
    }, { passive: true });
  }

  function cardForPhase(k) {
    if (k === 'pred') return k1Card;
    if (k === 'ovWin' || k === 'ov') return k2Card;
    if (k === 'period' || k === 'lc') return k3Card;
    return null;
  }

  function syncArcFocusVisuals() {
    const nodes = [...cw.querySelectorAll('.arc-node:not(.gone)')];
    nodes.forEach(n => n.setAttribute('aria-pressed', focus === n.dataset.k ? 'true' : 'false'));
    cw.classList.toggle('has-focus', focus != null);
    if (compArcEl) compArcEl.classList.toggle('is-active', focus != null);
    const linked = cardForPhase(focus);
    [k1Card, k2Card, k3Card].forEach(c => {
      if (c) c.classList.toggle('is-linked', !!linked && c === linked);
    });
    if (!arcCursorEl) return;
    const active = focus != null ? nodes.find(n => n.dataset.k === focus) : null;
    if (!active) {
      arcCursorEl.classList.remove('on');
      return;
    }
    const dot = active.querySelector('.arc-dot') || active;
    const cwRect = cw.getBoundingClientRect();
    const dotRect = dot.getBoundingClientRect();
    if (cwRect.width <= 0 || dotRect.width <= 0) {
      arcCursorEl.classList.remove('on');
      return;
    }
    const cx = dotRect.left - cwRect.left + dotRect.width / 2;
    const cy = dotRect.bottom - cwRect.top + 3;
    arcCursorEl.style.setProperty('--cx', cx.toFixed(1) + 'px');
    arcCursorEl.style.setProperty('--cy', cy.toFixed(1) + 'px');
    arcCursorEl.classList.add('on');
  }

  function setPhaseFocus(k, originEl, forceState) {
    const valid = k != null && SG[k] && SG[k].on;
    const next = !valid ? null : forceState === true ? k : forceState === false ? (focus === k ? null : focus) : (focus === k ? null : k);
    focus = next;
    state.pulse = 1;
    if (valid) SG[k].kick = Math.max(SG[k].kick, 0.85);
    if (originEl && typeof originEl.getBoundingClientRect === 'function') {
      const r = originEl.getBoundingClientRect();
      ripple(r.left + r.width / 2, r.top + r.height / 2);
    }
    syncArcFocusVisuals();
    core.buzz(6);
  }

  if (k1Card) {
    k1Card.addEventListener('click', e => {
      if (e.target && e.target.closest && e.target.closest('.info-btn, .src-pop, button, a')) return;
      const targetKey = SG.pred && SG.pred.on ? 'pred' : (SG.period && SG.period.on ? 'period' : null);
      if (targetKey) setPhaseFocus(targetKey, k1Card);
      else {
        state.pulse = 1;
        const r = k1Card.getBoundingClientRect();
        ripple(r.left + r.width / 2, r.top + r.height / 2);
        core.buzz(5);
      }
    });
  }
  if (k3Card) {
    k3Card.addEventListener('click', e => {
      if (e.target && e.target.closest && e.target.closest('.info-btn, .src-pop, button, a')) return;
      const targetKey = SG.period && SG.period.on ? 'period' : (SG.lc && SG.lc.on ? 'lc' : null);
      if (targetKey) setPhaseFocus(targetKey, k3Card);
      else {
        state.pulse = 1;
        const r = k3Card.getBoundingClientRect();
        ripple(r.left + r.width / 2, r.top + r.height / 2);
        core.buzz(5);
      }
    });
  }

  if (k2Card && k2OvDet) {
    const toggleOvDet = () => {
      if (!k2Card.classList.contains('ov-expandable')) return;
      const isShell = document.body.classList.contains('piq-shell');
      const k3 = PG.querySelector('#k3');
      const nextOpen = k2OvDet.hidden || k2Card.getAttribute('aria-expanded') !== 'true';
      const ovKey = SG.ovWin && SG.ovWin.on ? 'ovWin' : (SG.ov && SG.ov.on ? 'ov' : null);
      if (ovKey) {
        if (SG.ov && SG.ov.on) SG.ov.kick = Math.max(SG.ov.kick, 0.85);
        setPhaseFocus(ovKey, k2Card, nextOpen);
      } else {
        state.pulse = 1;
        const r = k2Card.getBoundingClientRect();
        ripple(r.left + r.width / 2, r.top + r.height / 2);
      }
      if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
        PIQMotion.disclosure(k2OvDet, nextOpen, {
          trigger: k2Card,
          tier: 'card',
          revealChildren: true,
          durOpen: 780,
          durClose: 640,
          autoFloat: true,
          floatOpts: { align: 'nearest' },
          siblings: k3 ? [k3] : [],
          clipParent: !isShell ? k2Card : null,
          onOpen: () => {
            rectDirty = true;
          },
          onClose: () => {
            rectDirty = true;
          }
        });
      } else {
        k2OvDet.hidden = !nextOpen;
        k2Card.setAttribute('aria-expanded', nextOpen ? 'true' : 'false');
      }
      rectDirty = true;
    };
    k2Card.addEventListener('click', e => {
      if (!k2Card.classList.contains('ov-expandable')) return;
      if (e.target && e.target.closest && e.target.closest('.info-btn, .src-pop, .ov-det, button, a')) return;
      toggleOvDet();
    });
    k2Card.addEventListener('keydown', e => {
      if (e.target !== k2Card || !k2Card.classList.contains('ov-expandable')) return;
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        toggleOvDet();
      }
    });
  }

  function chipSync() {
    rectDirty = true;
    const want = KEYS.filter(k => SG[k].on),
      have = [...cw.querySelectorAll('.arc-node:not(.gone)')],
      was = new Map(have.map(b => [b.dataset.k, b.getBoundingClientRect().left])),
      Tm = reduce ? 1 : 840,
      EZ = 'cubic-bezier(.16,1,.3,1)';
    if (focus != null && !want.includes(focus)) focus = null;
    have.forEach(b => {
      if (want.includes(b.dataset.k)) return;
      b.classList.add('gone');
      b.style.left = b.offsetLeft + 'px';
      b.style.top = b.offsetTop + 'px';
      b.setAttribute('aria-hidden', 'true');
      b.tabIndex = -1;
      b.animate(
        isMob
          ? [
              { opacity: 1, transform: 'translate3d(0,0,0) scale(1)' },
              { opacity: 0, transform: 'translate3d(0,4px,0) scale(.84)' }
            ]
          : [
              { opacity: 1, transform: 'none', filter: 'blur(0)' },
              { opacity: 0, transform: 'scale(.6)', filter: 'blur(7px)' }
            ],
        { duration: reduce ? 1 : 600, easing: 'cubic-bezier(.22,.72,.24,1)', fill: 'forwards' }
      ).onfinish = () => b.remove();
      setTimeout(() => b.remove(), 780);
    });
    const fresh = [];
    want.forEach((k, idx) => {
      let b = cw.querySelector(`.arc-node[data-k="${k}"]:not(.gone)`);
      if (!b) {
        b = document.createElement('button');
        b.type = 'button';
        b.className = 'chip arc-node';
        b.dataset.k = k;
        b.innerHTML = `<span class="arc-dot" aria-hidden="true"><i class="mk ${CD[k][1]}"></i></span><span class="arc-lbl">${t(CD[k][0])}</span>`;
        b.onclick = () => {
          setPhaseFocus(k, b);
        };
        fresh.push(b);
      } else {
        const lbl = b.querySelector('.arc-lbl');
        if (lbl && lbl.textContent !== t(CD[k][0])) lbl.textContent = t(CD[k][0]);
      }
      const u = want.length <= 1 ? 0 : (idx / (want.length - 1)) * 2 - 1;
      const arcY = Math.round((1 - u * u) * 10);
      b.style.setProperty('--arc-y', arcY + 'px');
      cw.append(b);
    });
    syncArcFocusVisuals();
    if (reduce) return;
    have.forEach(b => {
      if (b.classList.contains('gone')) return;
      const dx = was.get(b.dataset.k) - b.getBoundingClientRect().left;
      if (Math.abs(dx) > 0.5) b.animate([{ translate: `${dx}px 0` }, { translate: '0 0' }], { duration: Tm, easing: EZ });
    });
    fresh.forEach(b =>
      b.animate(
        isMob
          ? [
              { opacity: 0, transform: 'translate3d(0,8px,0) scale(.88)' },
              { opacity: 1, transform: 'translate3d(0,0,0) scale(1)' }
            ]
          : [
              { opacity: 0, translate: '0 8px', scale: '0.82', filter: 'blur(5px)' },
              { opacity: 1, translate: '0 0', scale: '1', filter: 'blur(0)' }
            ],
        { duration: Tm, easing: EZ }
      )
    );
  }

  const ripple = (x, y) => reduce || state.rips.push({ x, y, t: tt });
  function fire(e) {
    const g = SG[e.k],
      r = stage.getBoundingClientRect(),
      [a, b] = e.k == 'lc' ? g.W[0] || [1, 1] : [Math.round(g.ta), Math.round(g.tb)],
      q = state.G.pts && (state.G.pts[Math.round((a + b) / 2)] || state.G.pts[1]);
    if (!q) return;
    const x = r.left + q[0],
      y = r.top + q[1];
    ripple(x, y);
    core.fx({ type: 'ring', x, y, dur: e.re ? 800 : 1200 });
    if (e.on && !e.re) core.fx({ type: 'bloom', x, y, dur: 900 });
    if (!e.on && !reduce) {
      for (let d = a; d <= b; d++) {
        const p = state.G.pts[d];
        if (!p) continue;
        for (let j = 0; j < 3; j++) {
          state.sparks.push({
            x: r.left + p[0],
            y: r.top + p[1],
            vx: (rnd(d * 3 + j, 1) - 0.5) * 30,
            vy: -14 - rnd(d * 3 + j, 2) * 34,
            t: tt
          });
        }
      }
    }
  }

  const io = new IntersectionObserver(es => es.forEach(e => e.isIntersecting && e.target.classList.add('in')), {
    threshold: 0.15
  });
  $$('.card').forEach(c => io.observe(c));
  addEventListener('pointermove', e => {
    px = e.clientX / innerWidth;
    py = e.clientY / innerHeight;
    lastMove = last;
  });

  let drag = false;
  const stage = $('#stage');
  function scrub(e) {
    const r = stage.getBoundingClientRect(),
      dx = e.clientX - r.left - state.G.cx,
      dy = e.clientY - r.top - state.G.cy,
      x = dx * state.G.cR + dy * state.G.sR,
      y = (-dx * state.G.sR + dy * state.G.cR) / state.G.cT,
      rr = Math.hypot(x, y) / state.G.R;
    if (!drag) {
      if (rr < 0.5 || rr > 1.55) return;
      drag = true;
      stage.setPointerCapture(e.pointerId);
    }
    let d = Math.round((((Math.atan2(y, x) + Math.PI / 2) / (2 * Math.PI) + 1) % 1) * state.CL + 1);
    if (d > state.CL) d = 1;
    if (d != state.sel) {
      state.sel = d;
      render(1);
      core.buzz(4);
    }
  }
  let tp = null;
  stage.onpointerdown = e => {
    tp = { x: e.clientX, y: e.clientY, t: performance.now(), mv: false };
    scrub(e);
  };
  stage.onpointermove = e => {
    if (tp && Math.hypot(e.clientX - tp.x, e.clientY - tp.y) > 9) tp.mv = true;
    drag && scrub(e);
  };
  stage.onpointerup = () => {
    const was = drag;
    drag = false;
    if (tp && was && !tp.mv && performance.now() - tp.t < 450) warpDay(state.sel);
    tp = null;
  };
  stage.onpointercancel = () => {
    drag = false;
    tp = null;
  };
  function warpDay(d) {
    const r = stage.getBoundingClientRect(),
      q = state.G.pts && state.G.pts[d];
    state.pulse = 1;
    core.warpToDate(CS + d - 1, {
      x: q ? r.left + q[0] : r.left + r.width / 2,
      y: q ? r.top + q[1] : r.top + r.height / 2
    });
  }

  const nwEl = $('#nw'),
    uEls = $$('[data-u]'),
    dEls = $$('[data-d]');
  const cpRect = r =>
      r ? { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height } : null,
    shiftRect = (r, dy) => {
      if (r) {
        r.top += dy;
        r.bottom += dy;
      }
    };
  let rectDirty = true,
    glassRects = [];
  const sky = $('#sky'),
    sc = sky.getContext('2d'),
    B = $('#back'),
    F = $('#front'),
    bc = B.getContext('2d'),
    fc = F.getContext('2d');
  state.stage = stage;
  state.sc = sc;
  state.bc = bc;
  state.fc = fc;
  state.SG = SG;
  state.fxS = fxS;
  state.reduce = reduce;
  if (mqReduce.addEventListener) {
    mqReduce.addEventListener('change', e => {
      reduce = e.matches;
      state.reduce = reduce;
    });
  }
  state.rnd = rnd;
  state.dt = dt;
  state.sr = null;
  state.nr = null;
  const ring = TodayRing(core, PG, state);

  function size() {
    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
    state.dpr = Math.min(devicePixelRatio || 1, 2);
    state.skyDpr = isMob ? 1 : state.dpr;
    state.SW = innerWidth;
    state.SH = innerHeight;
    const sw = Math.round(state.SW * state.skyDpr),
      sh = Math.round(state.SH * state.skyDpr);
    if (perf) perf.resizeCanvas(sky, sw, sh);
    else if (sky.width !== sw || sky.height !== sh) {
      sky.width = sw;
      sky.height = sh;
    }
    const inTrans = PG.classList.contains('entering') || !!(perf && perf.isTransitioning && perf.isTransitioning());
    if (inTrans) {
      state.W = stage.offsetWidth || state.W || state.SW;
      state.H = stage.offsetHeight || state.H || 340;
    } else {
      const r = stage.getBoundingClientRect();
      state.sr = cpRect(r);
      state.W = r.width;
      state.H = r.height;
    }
    const bw = Math.round(state.W * state.dpr),
      bh = Math.round(state.H * state.dpr);
    for (const c of [B, F]) {
      if (perf) perf.resizeCanvas(c, bw, bh);
      else if (c.width !== bw || c.height !== bh) {
        c.width = bw;
        c.height = bh;
      }
    }
    rectDirty = true;
    syncArcFocusVisuals();
  }

  function loop(ts) {
    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
    const inTrans = PG.classList.contains('entering') || !!(perf && perf.isTransitioning && perf.isTransitioning());
    const t = ts / 1000;
    const dt_ = Math.min(0.05, t - last || 0.016);
    last = t;
    if (rectDirty && !inTrans) {
      state.sr = cpRect(stage.getBoundingClientRect());
      state.nr = cpRect(nwEl.getBoundingClientRect());
      glassRects = $$('.glass').map(el => ({ el, r: cpRect(el.getBoundingClientRect()) }));
      rectDirty = false;
    }
    if (reduce) {
      state.m = mode;
      v = 0;
    } else {
      v += ((mode - state.m) * 130 - v * 14) * dt_;
      state.m += v * dt_;
    }
    state.warp = Math.max(0, state.warp - dt_ * 1.7);
    state.pulse = Math.max(0, state.pulse - dt_ * 1.4);
    state.intro = reduce ? 1 : state.intro + dt_ * 0.55;
    if (!isMob) {
      if (t - lastMove > 2.5 && !reduce) {
        px = 0.5 + 0.3 * Math.sin(t * 0.35);
        py = 0.4 + 0.25 * Math.cos(t * 0.27);
      }
      const pEase = 1 - Math.exp(-dt_ * 9.5);
      state.spx += (px - state.spx) * pEase;
      state.spy += (py - state.spy) * pEase;
    } else if (reduce) {
      idleMix = 0;
      state.spx = 0.5;
      state.spy = 0.5;
    } else {
      idleMix = t - lastMove > 3.2 ? Math.min(1, idleMix + dt_ / 2.4) : Math.max(0, idleMix - dt_ / 0.45);
      const wIdle = idleMix * idleMix * (3 - 2 * idleMix);
      const ix = 0.5 + 0.22 * Math.sin(t * 0.35),
        iy = 0.5 + 0.18 * Math.cos(t * 0.27);
      const tx = px + (ix - px) * wIdle,
        ty = py + (iy - py) * wIdle;
      const pEase = 1 - Math.exp(-dt_ * 9.0);
      const maxStep = 2.4 * dt_;
      state.spx += Math.max(-maxStep, Math.min(maxStep, (tx - state.spx) * pEase));
      state.spy += Math.max(-maxStep, Math.min(maxStep, (ty - state.spy) * pEase));
    }
    state.cur += (state.sel - state.cur) * (1 - Math.exp(-dt_ * 10));
    for (const k of KEYS) fxS[k] += ((focus == null ? 1 : k == focus ? 1.6 : 0.28) - fxS[k]) * (1 - Math.exp(-dt_ * 8));
    tt = t;
    for (const k of KEYS) {
      const g = SG[k],
        tgt = g.on ? 1 : 0;
      g.lit = reduce ? tgt : g.lit + (tgt - g.lit) * (1 - Math.exp(-dt_ * (g.on ? 3.6 : 2.8)));
      g.kick = Math.max(0, g.kick - dt_ * 1.1);
      const e = 1 - Math.exp(-dt_ * (reduce ? 60 : 7));
      g.a += (g.ta - g.a) * e;
      g.b += (g.tb - g.b) * e;
    }
    for (let i = fxq.length - 1; i >= 0; i--) {
      fxq[i].w -= dt_;
      if (fxq[i].w <= 0) fire(fxq.splice(i, 1)[0]);
    }
    const mc = Math.min(1, Math.max(0, state.m)),
      mcS = mc.toFixed(3),
      moS = state.m.toFixed(3),
      sqS = (1 + Math.min(0.4, Math.abs(v) * 0.1)).toFixed(3);
    if (_mc !== mcS) {
      _mc = mcS;
      PG.style.setProperty('--m', mcS);
      const ikS = (1 - mc).toFixed(3);
      uEls.forEach(e => e.style.setProperty('--k', mcS));
      dEls.forEach(e => e.style.setProperty('--k', ikS));
    }
    if (_mo !== moS) {
      _mo = moS;
      PG.style.setProperty('--mo', moS);
    }
    if (_sq !== sqS) {
      _sq = sqS;
      PG.style.setProperty('--sq', sqS);
    }
    const gx = state.spx * state.SW,
      gy = state.spy * state.SH;
    if (!inTrans) {
      for (let i = 0; i < glassRects.length; i++) {
        const { el, r } = glassRects[i];
        if (r.width < 2 || r.height < 2 || r.bottom < 0 || r.top > state.SH) continue;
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
        const dmS = (30 + 14 * mc + 16 * state.warp).toFixed(1);
        if (dm._sc !== dmS) {
          dm._sc = dmS;
          dm.setAttribute('scale', dmS);
        }
      }
    }
    ring.drawSky(t);
    if (!state.sr || (state.sr.bottom >= -40 && state.sr.top <= state.SH + 40)) {
      ring.drawRing(t, dt_);
    }
    requestAnimationFrame(loop);
  }

  let dm = core.dm();
  cacheInk();
  size();
  bindModel();
  state.sel = state.cur = state.TODAY;
  const waitReal = core.api._mode === 'real';
  if (!waitReal) {
    render();
    bindCards();
  }
  hsub();
  ticks();
  core.on('profile', () => {
    if (!isAuthed()) return;
    hsub();
  });
  core.on('model', e => {
    if (!isAuthed()) return;
    if (e && e.src === 'api' && core.isCur(PGID)) {
      bindModel();
      state.sel = state.TODAY;
      render(1);
      bindCards();
      hsub();
      ticks();
    }
  });
  requestAnimationFrame(loop);
  document.fonts && document.fonts.ready.then(size);

  function bindModel() {
    const T = core.m,
      S = T.seg,
      c = T.CYC.filter(q => q.s <= T.TODAY).pop() || null,
      pw = nextWin(T),
      ow = pw ? null : overWin(T),
      dw = pw || ow;
    HAS = !!c;
    CS = c ? c.s : T.TODAY;
    state.TODAY = T.TODAY - CS + 1;
    PER = c ? T.endOf(c) - CS + 1 : 0;
    ONG = !!c && c.e == null;
    NW = dw;
    state.NEXT = !!pw && HAS;
    state.DUE = !!ow && HAS;
    state.CL = state.NEXT ? pw.s - CS : Math.max(28, state.TODAY);
    if (!first && (pCS !== CS || pCL !== state.CL)) state.intro = Math.min(state.intro, 0.3);
    pCS = CS;
    pCL = state.CL;
    const clip = (s, e) => {
        const a = Math.max(1, s - CS + 1),
          b = Math.min(state.CL, e - CS + 1);
        return a <= b ? [a, b] : null;
      },
      nx = {
        period: HAS ? [1, PER] : null,
        ovWin: HAS && S.ovWin ? clip(S.ovWin.s, S.ovWin.e) : null,
        ov: HAS && S.ov != null ? clip(S.ov, S.ov) : null,
        pred: state.NEXT ? [state.CL + 1, state.CL + 1] : null,
        lc: HAS ? S.lc.map(w => clip(w.s, w.e)).filter(Boolean) : []
      };
    KEYS.forEach(k => {
      const g = SG[k],
        geo = nx[k],
        isOn = k == 'lc' ? geo.length > 0 : !!geo,
        was = g.on;
      if (k == 'lc') {
        if (isOn) g.W = geo;
      } else if (isOn) {
        if (!was) {
          g.a = g.ta = geo[0];
          g.b = g.tb = geo[1];
        } else if (g.ta !== geo[0] || g.tb !== geo[1]) {
          g.kick = 1;
          if (!first) fxq.push({ k, on: true, re: true, w: 0.35 });
        }
        g.ta = geo[0];
        g.tb = geo[1];
      }
      g.on = isOn;
      if (first) g.lit = isOn ? 1 : 0;
      else if (isOn !== was) {
        g.kick = 1;
        fxq.push({ k, on: isOn, w: 0.38 });
      }
    });
    first = false;
    chipSync();
  }

  function isTodayLogged() {
    const tn = core.m.TODAY;
    if (core.m.P && core.m.P.has(tn)) return true;
    if (core.m.DAILY && core.m.DAILY[tn]) return true;
    if (core.m.mucusAt && core.m.mucusAt(tn)) return true;
    if (core.api && core.api.journal && typeof core.api.journal.get === 'function') {
      const jr = core.api.journal.get(tn);
      if (jr && jr.note && jr.note.trim().length > 0) return true;
    }
    return false;
  }

  function todayRhrReading() {
    const map = core.m.SIGNALS && core.m.SIGNALS.ppg_rhr;
    if (!map) return null;
    const rec = map[core.m.TODAY];
    if (rec && rec.accepted !== false && typeof rec.valueNum === 'number' && isFinite(rec.valueNum)) {
      return Math.round(rec.valueNum);
    }
    return null;
  }

  function syncSatelliteNodes() {
    const logBtn = PG.querySelector('#today-log-btn');
    const logNum = PG.querySelector('#today-log-num');
    const logged = isTodayLogged();
    if (logBtn) {
      logBtn.dataset.logged = logged ? 'true' : 'false';
      logBtn.setAttribute('aria-label', logged ? t('today.loggedToday') : t('cal.logToday'));
    }
    if (logNum) {
      logNum.textContent = logged ? t('today.loggedToday') : t('cal.logToday');
    }
    const ppgWrap = PG.querySelector('#ppg-entry-wrap');
    const ppgBtn = PG.querySelector('#ppg-trigger');
    const ppgNum = PG.querySelector('#ppg-bpm-num');
    const canPpg =
      !!(core.platform && core.platform.has('supportsPpg')) &&
      !!(core.api.devicePrefs && core.api.devicePrefs().ppgEnabled);
    let changed = false;
    if (ppgWrap && ppgWrap.hidden !== !canPpg) {
      ppgWrap.hidden = !canPpg;
      changed = true;
    }
    if (ppgBtn && ppgBtn.hidden !== !canPpg) {
      ppgBtn.hidden = !canPpg;
      changed = true;
    }
    if (ppgBtn && canPpg) {
      const bpm = todayRhrReading();
      ppgBtn.dataset.measured = bpm != null ? 'true' : 'false';
      if (ppgNum) {
        ppgNum.hidden = false;
        ppgNum.textContent = bpm != null ? t('ppg.entryShort', { bpm }) : t('ppg.entryPill');
      }
      ppgBtn.setAttribute('aria-label', bpm != null ? `${t('ppg.title')} · ${bpm} bpm` : t('ppg.title'));
    } else if (ppgNum) {
      ppgNum.hidden = true;
      ppgNum.textContent = '';
    }
    const driftLbl = PG.querySelector('#drift-lbl');
    if (driftLbl) driftLbl.textContent = t('today.driftShort');
    if (changed) rectDirty = true;
  }

  function closeDriftBar(durClose = 580) {
    const driftBtn = PG.querySelector('#drift-trigger');
    const tzBanner = PG.querySelector('#tz-banner');
    if (!tzBanner) return;
    const isOpen = !tzBanner.hidden || (driftBtn && driftBtn.getAttribute('aria-expanded') === 'true');
    if (!isOpen) {
      if (driftBtn) driftBtn.setAttribute('aria-expanded', 'false');
      return;
    }
    if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
      PIQMotion.disclosure(tzBanner, false, {
        trigger: driftBtn,
        tier: 'popover',
        durClose,
        siblings: [PG.querySelector('.grid')].filter(Boolean),
        onClose: () => {
          rectDirty = true;
        }
      });
    } else {
      tzBanner.hidden = true;
      if (driftBtn) driftBtn.setAttribute('aria-expanded', 'false');
    }
    rectDirty = true;
  }

  function hsub() {
    const tn = core.m.TODAY,
      w = core.i18n.date(tn, { weekday: 'short' }),
      md = core.i18n.date(tn, { day: 'numeric', month: 'short' });
    $('#hsub').textContent = w + ', ' + md + (core.profile.name ? ' · ' + core.profile.name : '');
    syncSatelliteNodes();
  }

  function bindV2TodayChrome() {
    const logBtn = PG.querySelector('#today-log-btn');
    if (logBtn && !logBtn._v2Bound) {
      logBtn._v2Bound = true;
      logBtn.onclick = () => {
        const r = logBtn.getBoundingClientRect();
        const cx = r.left + r.width / 2;
        const cy = r.top + r.height / 2;
        core.buzz(8);
        state.pulse = 1;
        ripple(cx, cy);
        core.fx({ type: 'ring', x: cx, y: cy, dur: 900 });
        core.fx({ type: 'bloom', x: cx, y: cy, dur: 680 });
        core.warpToDate(core.m.TODAY, { x: cx, y: cy });
      };
    }
    const ppgBtn = PG.querySelector('#ppg-trigger');
    if (ppgBtn && !ppgBtn._v2Bound) {
      ppgBtn._v2Bound = true;
      ppgBtn.onclick = () => {
        const r = ppgBtn.getBoundingClientRect();
        const cx = r.left + r.width / 2;
        const cy = r.top + r.height / 2;
        core.buzz(8);
        state.pulse = 1;
        ripple(cx, cy);
        core.fx({ type: 'ring', x: cx, y: cy, dur: 900 });
        core.fx({ type: 'bloom', x: cx, y: cy, dur: 680 });
        if (core.ppg && typeof core.ppg.open === 'function') {
          core.ppg.open({ x: cx, y: cy });
        }
      };
    }
    const driftBtn = PG.querySelector('#drift-trigger'),
      tzBanner = PG.querySelector('#tz-banner'),
      tzMark = PG.querySelector('#tz-mark'),
      tzDismiss = PG.querySelector('#tz-dismiss');
    if (driftBtn && tzBanner && !driftBtn._v2Bound) {
      driftBtn._v2Bound = true;
      driftBtn.onclick = () => {
        const nextOpen = tzBanner.hidden || driftBtn.getAttribute('aria-expanded') !== 'true';
        const r = driftBtn.getBoundingClientRect();
        ripple(r.left + r.width / 2, r.top + r.height / 2);
        state.pulse = 1;
        core.buzz(6);
        if (typeof PIQMotion !== 'undefined' && typeof PIQMotion.disclosure === 'function') {
          PIQMotion.disclosure(tzBanner, nextOpen, {
            trigger: driftBtn,
            tier: 'popover',
            durOpen: 680,
            durClose: 580,
            siblings: [PG.querySelector('.grid')].filter(Boolean),
            onOpen: () => {
              rectDirty = true;
            },
            onClose: () => {
              rectDirty = true;
            }
          });
        } else {
          tzBanner.hidden = !nextOpen;
          driftBtn.setAttribute('aria-expanded', nextOpen ? 'true' : 'false');
        }
        rectDirty = true;
      };
    }
    if (tzMark && !tzMark._v2Bound) {
      tzMark._v2Bound = true;
      tzMark.onclick = async () => {
        const r = tzMark.getBoundingClientRect();
        ripple(r.left + r.width / 2, r.top + r.height / 2);
        const meta = core.m.v2Meta || {};
        const prompt = meta.tzJumpPrompt;
        const curC = core.m.CYC.filter(q => q.s <= core.m.TODAY).pop() || null;
        if (curC && core.api.cycles && typeof core.api.cycles.setDisruptors === 'function') {
          await core.api.cycles.setDisruptors(curC.id, (curC.disruptorFlags | 0) | 4);
        }
        if (prompt && prompt.cycleStartToken && core.api.signals && core.api.signals.dismissTzPrompt) {
          await core.api.signals.dismissTzPrompt(prompt.cycleStartToken);
        }
        closeDriftBar(580);
        core.buzz(8);
      };
    }
    if (tzDismiss && !tzDismiss._v2Bound) {
      tzDismiss._v2Bound = true;
      tzDismiss.onclick = async () => {
        const r = tzDismiss.getBoundingClientRect();
        ripple(r.left + r.width / 2, r.top + r.height / 2);
        const meta = core.m.v2Meta || {};
        const prompt = meta.tzJumpPrompt;
        if (prompt && prompt.cycleStartToken && core.api.signals && core.api.signals.dismissTzPrompt) {
          await core.api.signals.dismissTzPrompt(prompt.cycleStartToken);
        }
        closeDriftBar(580);
        core.buzz(5);
      };
    }
    const k1Overdue = PG.querySelector('#k1-overdue-cta');
    if (k1Overdue && !k1Overdue._v2Bound) {
      k1Overdue._v2Bound = true;
      k1Overdue.onclick = e => {
        const r = e.currentTarget.getBoundingClientRect();
        const cx = r.left + r.width / 2;
        const cy = r.top + r.height / 2;
        ripple(cx, cy);
        const c = curCycle(core.m);
        core.warpToDate(c ? c.s : core.m.TODAY, { x: cx, y: cy });
      };
    }
  }
  bindV2TodayChrome();

  function syncV2TodayBanners() {
    const meta = core.m.v2Meta || {};
    const hasTz = !!meta.tzJumpPrompt;
    const hasOverdue = !!meta.suggestDisruptorPrompt;
    const hasDrift = hasTz || hasOverdue;
    const driftBtn = PG.querySelector('#drift-trigger');
    const tzRow = PG.querySelector('#tz-row');
    const overdueRow = PG.querySelector('#overdue-row');
    const k1Overdue = PG.querySelector('#k1-overdue-cta');
    if (tzRow) tzRow.hidden = !hasTz;
    if (overdueRow) overdueRow.hidden = !hasOverdue;
    if (k1Overdue) k1Overdue.hidden = !hasOverdue;
    if (driftBtn) driftBtn.hidden = !hasDrift;
    if (!hasDrift) closeDriftBar(1);
    const k1Prior = PG.querySelector('#k1-prior-note');
    if (k1Prior) {
      const hasPrior =
        core.profile.typicalCycleDays != null || core.profile.selfRegularity != null;
      const st = core.stats ? core.stats() : { complete: 0 };
      k1Prior.hidden = !(hasPrior && (st.complete || 0) < 2);
    }
    syncSatelliteNodes();
  }

  function bindCards() {
    rectDirty = true;
    const T = core.m,
      S = T.seg,
      tn = T.TODAY,
      md = { month: 'short', day: 'numeric' },
      pw = nextWin(T),
      ow = pw ? null : overWin(T),
      dw = pw || ow,
      f = S.ovWin,
      o = S.ov,
      setCard = (el, on) => {
        clearTimeout(el._z);
        el.classList.toggle('off', !on);
        on ? el.removeAttribute('inert') : el.setAttribute('inert', '');
        if (on) el.style.display = '';
        else if (!el._s || reduce) el.style.display = 'none';
        else el._z = setTimeout(() => (el.style.display = 'none'), 1000);
        el._s = 1;
      };
    setCard($('#k1'), !!dw);
    $('#k1').classList.toggle('x-now', !!dw && dw.s <= tn);
    if (dw) {
      const u = dw.s - tn,
        nT = Math.max(1, u),
        late = -u,
        due = u < 1,
        lbl =
          late > 0
            ? t('today.expectedLate', { d: core.i18n.date(dw.s, md) })
            : due
              ? t('today.expectedToday')
              : plw(u, 'today.untilNext');
      $('#c1t').innerHTML =
        late > 0
          ? t('today.expectedLate', { d: nb(core.i18n.date(dw.s, md)) })
          : due
            ? t('today.expectedToday')
            : t('today.card1', { d: nb(core.i18n.date(dw.s, { weekday: 'long', month: 'short', day: 'numeric' })) });
      $('#c1s').innerHTML =
        late > 0
          ? t(core.i18n.plural(late, 'today.pastDue'), { r: nb(fmtR(dw.s, dw.e)), n: late })
          : t('today.estWin', { w: nb(fmtR(dw.s, dw.e)) }) +
            ' · ' +
            (due ? t('today.dueToday') : plw(u, 'today.daysAway'));
      $('#c1e').textContent = core.i18n.date(dw.s, md);
      $('#tk').innerHTML =
        late > 0
          ? '<i class="t z"></i>'
          : Array.from({ length: nT }, (_, i) => `<i class="t${i == nT - 1 ? ' z' : ''}"></i>`).join('');
      $('#tk').setAttribute('role', 'img');
      $('#tk').setAttribute('aria-label', lbl);
    }
    setCard($('#k2'), !!f);
    if (f) {
      const n = f.e - f.s + 1,
        ttl =
          tn < f.s
            ? plw(f.s - tn, 'today.ovWinOpensIn')
            : tn > f.e
              ? t('today.ovWinClosed')
              : o != null && tn == o
                ? t('today.peakToday')
                : tn == f.e
                  ? t('today.ovWinClosesToday')
                  : tn == f.e - 1
                    ? t('today.ovWinClosesTmr')
                    : t('today.ovWinOpenToday');
      $('#c2t').textContent = ttl;
      $('#c2s').innerHTML =
        nb(fmtR(f.s, f.e)) + (o != null ? ' · ' + t('today.ovWord', { d: nb(core.i18n.date(o, md)) }) : '');
      $('#fw').setAttribute('role', 'group');
      $('#fw').setAttribute('aria-label', ttl + '. ' + $('#c2s').textContent);
      $('#fw').style.setProperty('--n', n);
      $('#fw').innerHTML = Array.from({ length: n }, (_, i) => {
        const d = f.s + i,
          cl = (d == tn ? 'ov' : d < tn ? 'pa' : 'fu') + (d == o ? ' ovd' : '');
        return `<div class="${cl}"><small>${core.i18n.date(d, { weekday: 'narrow' })}</small><i>${core.m
          .dOf(d)
          .getUTCDate()}</i></div>`;
      }).join('');
    }
    const k2El = PG.querySelector('#k2'),
      ovDetEl = PG.querySelector('#k2-ov'),
      OW = S.ovWin && typeof S.ovWin === 'object' ? S.ovWin : null,
      hasOvDet = !!(SG.ovWin && SG.ovWin.on && f && OW);
    if (k2El && ovDetEl) {
      if (hasOvDet) {
        const OV = OW.ov != null ? OW.ov : o;
        $('#k2-ov-span').textContent = fmtR(OW.s, OW.e);
        $('#k2-ov-peak').textContent = OV != null ? fmtR(OV, OV) : '—';
        $('#k2-ov-sigma').textContent =
          typeof OW.sigmaDays === 'number' && isFinite(OW.sigmaDays)
            ? t('today.ovSigmaVal', { n: OW.sigmaDays.toFixed(1) })
            : '—';
        $('#k2-ov-conf').textContent =
          typeof OW.confidence === 'number' && isFinite(OW.confidence)
            ? t('today.ovConfPct', { n: Math.round(OW.confidence * 100) })
            : '—';
        const noteEl = PG.querySelector('#k2-ov-note');
        if (noteEl) noteEl.textContent = t('today.ovStatNote');
        k2El.classList.add('ov-expandable');
        k2El.tabIndex = 0;
        k2El.setAttribute('aria-controls', 'k2-ov');
        const ovOpen = !ovDetEl.hidden && ovDetEl.dataset.motionState !== 'closing';
        k2El.setAttribute('aria-expanded', ovOpen ? 'true' : 'false');
      } else {
        k2El.classList.remove('ov-expandable');
        k2El.removeAttribute('tabindex');
        k2El.removeAttribute('aria-controls');
        k2El.removeAttribute('aria-expanded');
        closeOvDet(core.isCur(PGID) ? 220 : 1);
      }
    }
    const st = T.M.starts,
      c = T.CYC.filter(q => q.s <= tn).pop() || null;
    setCard($('#k3'), !!c);
    if (c) {
      const cd = tn - c.s + 1,
        len = pw ? pw.s - c.s : null,
        rows = [];
      for (let k = 1; k < st.length; k++) rows.push([st[k - 1], st[k] - st[k - 1], 0]);
      rows.splice(0, Math.max(0, rows.length - 6));
      rows.push([c.s, len == null ? cd : len, 1]);
      const validLs = rows.filter(r => !r[2] && r[1] >= 7 && r[1] <= 90).map(r => r[1]),
        all = validLs,
        barPct = v => Math.min(100, Math.max(0, (v / 35) * 100)).toFixed(1) + '%';
      let av = 28;
      if (!all.length) {
        $('#c3t').textContent = t('today.firstOpen');
        $('#c3s').textContent = t('today.firstOpenSub');
      } else {
        const mn = Math.min(...all),
          mx = Math.max(...all);
        av = Math.round(all.reduce((a, b) => a + b, 0) / all.length);
        $('#c3t').textContent = mx - mn <= 2 ? t('today.steady', { n: av }) : t('today.vary', { a: mn, b: mx });
        $('#c3s').textContent = t('today.avgLine', { n: av });
      }
      $('#hist').setAttribute('role', 'group');
      $('#hist').setAttribute('aria-label', $('#c3t').textContent + '. ' + $('#c3s').textContent);
      $('#hist').style.setProperty('--avg', all.length ? barPct(av) : '-10%');
      $('#hist').innerHTML = rows
        .map(
          ([s, n, cu], i) =>
            `<div class="row" style="--i:${i}"><span>${core.i18n.date(s, md)}</span><div class="trk"><div class="bar">${
              cu ? (pw ? `<u style="width:${barPct(n)}"></u>` : '') + `<i style="width:${barPct(cd)}"></i>` : `<i style="width:${barPct(n)}"></i>`
            }</div></div><b>${n}${cu ? (pw ? '*' : '+') : ''}</b></div>`
        )
        .join('');
    }
    syncV2TodayBanners();
  }

  core.on('lang', () => {
    if (!isAuthed()) return;
    render(0);
    bindCards();
    hsub();
    ticks();
    chipSync();
  });
  core.on('tilt', e => {
    if (!e || !core.isCur(PGID)) return;
    px = Math.max(0.02, Math.min(0.98, 0.5 + (e.x - 0.5) * 1.45));
    py = Math.max(0.02, Math.min(0.98, 0.5 + (e.y - 0.5) * 1.45));
    lastMove = last;
  });
  core.on('reduce', r => {
    reduce = !!r;
    state.reduce = reduce;
    if (reduce) {
      idleMix = 0;
      px = 0.5;
      py = 0.5;
    }
  });

  function resetView() {
    const authed = isAuthed();
    const need = mode !== 0 || state.sel !== state.TODAY || focus != null;
    mode = 0;
    state.m = 0;
    v = 0;
    focus = null;
    closeInfoPops(null, authed && core.isCur(PGID) ? 580 : 1);
    closeOvDet(authed && core.isCur(PGID) ? 640 : 1);
    closeDriftBar(authed && core.isCur(PGID) ? 580 : 1);
    syncArcFocusVisuals();
    state.sel = state.cur = state.TODAY;
    if (authed) {
      if (need && $('#ttl')._h != null) {
        render(0);
        ticks();
      } else ticks();
    }
    state.scrollY = 0;
    rectDirty = true;
  }

  function scrubLock() {
    fxq.length = 0;
    mode = 0;
    state.m = 0;
    v = 0;
    focus = null;
    KEYS.forEach(k => {
      SG[k].on = false;
      SG[k].lit = 0;
      SG[k].W = [];
    });
    if (cw) {
      cw.querySelectorAll('.arc-node').forEach(b => {
        try {
          if (typeof b.getAnimations === 'function') {
            b.getAnimations().forEach(a => {
              a.onfinish = null;
              a.cancel();
            });
          }
        } catch (_) {}
        b.remove();
      });
    }
    ['#ttl', '#sub', '#hsub', '#nw', '#c1t', '#c1s', '#c1e', '#c2t', '#c2s', '#c3t', '#c3s', '#hist', '#fw', '#tk', '#k2-ov-span', '#k2-ov-peak', '#k2-ov-sigma', '#k2-ov-conf'].forEach(sel => {
      const el = PG.querySelector(sel);
      if (el) wipeRoll(el);
    });
    ['#home', '#tk', '#fw', '#hist', '#today-log-btn', '#ppg-trigger'].forEach(sel => {
      const el = PG.querySelector(sel);
      if (el) el.removeAttribute('aria-label');
    });
    [sky, B, F].forEach(c => {
      if (c && c.getContext) {
        const g = c.getContext('2d');
        if (g) {
          g.setTransform(1, 0, 0, 1, 0, 0);
          g.clearRect(0, 0, c.width, c.height);
        }
      }
    });
    resetView();
  }
  if (typeof core.registerLockScrub === 'function') {
    core.registerLockScrub('today', scrubLock);
  }

  return {
    size,
    afterEnter: () => {
      rectDirty = true;
      if (!PG.classList.contains('entering')) {
        state.sr = cpRect(stage.getBoundingClientRect());
        state.nr = cpRect(nwEl.getBoundingClientRect());
        glassRects = $$('.glass').map(el => ({ el, r: cpRect(el.getBoundingClientRect()) }));
        rectDirty = false;
      }
    },
    cacheInk,
    setSY: val => {
      const prev = state.scrollY;
      state.scrollY = val;
      if (!rectDirty && state.sr) {
        const dy = prev - val;
        if (dy) {
          shiftRect(state.sr, dy);
          shiftRect(state.nr, dy);
          for (let i = 0; i < glassRects.length; i++) shiftRect(glassRects[i].r, dy);
        }
      } else {
        rectDirty = true;
      }
    },
    wave: (x, y) => {
      const hasXY = typeof x === 'number' && isFinite(x) && typeof y === 'number' && isFinite(y);
      if (core.ppg && typeof core.ppg.isOpen === 'function' && core.ppg.isOpen()) {
        if (hasXY) ripple(x, y);
        state.pulse = Math.max(state.pulse, 0.35);
        return;
      }
      if (hasXY) ripple(x, y);
      state.warp = Math.max(state.warp, 0.7);
      state.pulse = 1;
    },
    resetView,
    refresh: () => {
      bindModel();
      state.sel = state.TODAY;
      render(1);
      bindCards();
      hsub();
      ticks();
      chipSync();
      state.pulse = 1;
      state.warp = 0.6;
      state.wdir = 1;
      rectDirty = true;
    }
  };
}
