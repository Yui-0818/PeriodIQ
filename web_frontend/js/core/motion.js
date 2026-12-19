/* ===== motion.js =====
 * Shared WAAPI disclosure, modal, and safe-band float-into-view primitives.
 * Interruptible animations with token guards and prefers-reduced-motion support.
 */
const PIQMotion = (() => {
  const EASE_OUT = 'cubic-bezier(.16,1,.3,1)';
  const EASE_IN = 'cubic-bezier(.4,0,.2,1)';
  const EASE_SPRING = 'cubic-bezier(.22,.61,.36,1)';
  const MOB_EASE_OPEN_LIGHT = 'cubic-bezier(.25,.85,.32,1)';
  const MOB_EASE_OPEN_CARD = 'cubic-bezier(.28,.84,.36,1)';
  const MOB_EASE_CLOSE = 'cubic-bezier(.34,.08,.24,1)';

  const reduced = () =>
    typeof reduce !== 'undefined'
      ? !!reduce
      : !!(
          typeof window !== 'undefined' &&
          window.matchMedia &&
          window.matchMedia('(prefers-reduced-motion:reduce)').matches
        );

  const readInset = name => {
    try {
      const v = parseFloat(
        getComputedStyle(document.documentElement).getPropertyValue(name)
      );
      return Number.isFinite(v) && v > 0 ? v : 0;
    } catch (_) {
      return 0;
    }
  };

  const runFloat = (el, opts) => {
    if (!el || !el.isConnected) return;
    const isShell = !!(document.body && document.body.classList.contains('piq-shell'));
    const saiTop = readInset('--sai-top');
    const saiBottom = readInset('--sai-bottom');
    const safeTop = Number.isFinite(opts.topInset)
      ? opts.topInset
      : Number.isFinite(opts.padTop)
        ? opts.padTop
        : isShell
          ? 60
          : 20 + saiTop;
    const safeBottom = Number.isFinite(opts.bottomInset)
      ? opts.bottomInset
      : Number.isFinite(opts.padBottom)
        ? opts.padBottom
        : isShell
          ? 28
          : Math.max(98, 84 + saiBottom);

    let sc = el.parentElement;
    while (sc && sc !== document.body && sc !== document.documentElement) {
      const cs = getComputedStyle(sc);
      if (
        (cs.overflowY === 'auto' || cs.overflowY === 'scroll') &&
        sc.scrollHeight > sc.clientHeight + 2
      ) {
        break;
      }
      sc = sc.parentElement;
    }
    if (sc === document.body || sc === document.documentElement) sc = null;

    const r = el.getBoundingClientRect();
    if (r.width === 0 && r.height === 0) return;

    const vh = window.innerHeight || document.documentElement.clientHeight || 0;
    let viewTop = safeTop;
    let viewBottom = vh - safeBottom;
    if (sc) {
      const sr = sc.getBoundingClientRect();
      viewTop = Math.max(sr.top + 12, safeTop);
      viewBottom = Math.min(sr.bottom - 12, vh - safeBottom);
      if (viewBottom <= viewTop + 24) {
        viewTop = sr.top;
        viewBottom = sr.bottom;
      }
    } else if (viewBottom <= viewTop + 24) {
      viewTop = 0;
      viewBottom = vh;
    }

    let delta = 0;
    if (opts.align === 'center') {
      delta = (r.top + r.bottom) / 2 - (viewTop + viewBottom) / 2;
    } else {
      const bandH = viewBottom - viewTop;
      if (r.height > bandH) {
        if (r.top < viewTop || r.bottom > viewBottom) {
          delta = r.top - viewTop;
        }
      } else if (r.top < viewTop) {
        delta = r.top - viewTop;
      } else if (r.bottom > viewBottom) {
        delta = r.bottom - viewBottom;
      }
    }

    if (Math.abs(delta) < 2) return;
    const behavior = reduced() ? 'auto' : 'smooth';
    if (sc) {
      if (typeof sc.scrollBy === 'function') sc.scrollBy({ top: delta, behavior });
      else sc.scrollTop += delta;
    } else if (typeof window.scrollBy === 'function') {
      window.scrollBy({ top: delta, behavior });
    } else {
      window.scrollTo(0, (window.scrollY || 0) + delta);
    }
  };

  const floatIntoView = (el, opts = {}) => {
    if (!el || !el.isConnected) return;
    const o = opts || {};
    if (el._piqFloatT) {
      clearTimeout(el._piqFloatT);
      el._piqFloatT = 0;
    }
    const delay = Number(o.delay) || 0;
    if (delay > 0) {
      el._piqFloatT = setTimeout(() => {
        el._piqFloatT = 0;
        if (el.isConnected) runFloat(el, o);
      }, delay);
      return;
    }
    runFloat(el, o);
  };

  const clearDiscStyles = el => {
    el.style.clipPath = '';
    el.style.opacity = '';
    el.style.transform = '';
  };

  const cancelAnim = anim => {
    if (!anim) return;
    try {
      anim.onfinish = null;
      anim.oncancel = null;
      anim.cancel();
    } catch (_) {}
  };

  const cancelAll = rec => {
    if (!rec) return;
    cancelAnim(rec.anim);
    rec.anim = null;
    cancelAnim(rec.clipAnim);
    rec.clipAnim = null;
    if (Array.isArray(rec.sibAnims)) {
      for (let i = 0; i < rec.sibAnims.length; i++) {
        cancelAnim(rec.sibAnims[i]);
      }
      rec.sibAnims.length = 0;
    }
    if (Array.isArray(rec.childAnims)) {
      for (let i = 0; i < rec.childAnims.length; i++) {
        cancelAnim(rec.childAnims[i]);
      }
      rec.childAnims.length = 0;
    }
  };

  let discTagSeq = 0;
  const discPerfTag = el => el._piqTag || (el._piqTag = 'disc:' + (el.id || 'el' + ++discTagSeq));

  const collectSibs = (siblings, el, clipParent) => {
    const out = [];
    if (!siblings) return out;
    for (const s of siblings) {
      if (s && s.isConnected && !s.hidden && s !== el && s !== clipParent) {
        out.push(s);
      }
    }
    return out;
  };

  const disclosure = (el, open, opts = {}) => {
    if (!el) return;
    const o = opts || {};
    const wantOpen = !!open;
    const isShell = !!(document.body && document.body.classList.contains('piq-shell'));
    if (o.trigger && typeof o.trigger.setAttribute === 'function') {
      o.trigger.setAttribute('aria-expanded', String(wantOpen));
    }

    const prev = el._piqDisc || {
      anim: null,
      clipAnim: null,
      sibAnims: [],
      childAnims: [],
      state: el.hidden ? 'closed' : 'open',
      token: 0,
      floatRaf: 0,
      tag: ''
    };
    const token = prev.token + 1;
    if (prev.floatRaf && typeof cancelAnimationFrame === 'function') {
      cancelAnimationFrame(prev.floatRaf);
    }

    if (wantOpen) {
      if (!el.hidden && !prev.anim && prev.state === 'open') {
        el.dataset.motionState = 'open';
        el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: prev.childAnims || [], state: 'open', token, floatRaf: 0, tag: '' };
        if (typeof o.onOpen === 'function') o.onOpen(el);
        if (o.autoFloat) floatIntoView(el, o.floatOpts);
        return;
      }

      const wasHidden = el.hidden;
      let p0 = 0;
      if (prev.anim) {
        try {
          const t = prev.anim.effect && prev.anim.effect.getComputedTiming();
          if (t && typeof t.progress === 'number' && isFinite(t.progress)) {
            p0 = prev.state === 'closing' ? 1 - t.progress : t.progress;
          }
        } catch (_) {}
        if (!Number.isFinite(p0)) p0 = 0;
        p0 = Math.max(0, Math.min(0.98, p0));
      }

      const sibCandidates = collectSibs(o.siblings, el, o.clipParent);
      const sibEntries = [];
      if (sibCandidates.length && (wasHidden || prev.anim)) {
        for (let i = 0; i < sibCandidates.length; i++) {
          const sib = sibCandidates[i];
          const sr = sib.getBoundingClientRect();
          if (sr.width > 0 || sr.height > 0) {
            sibEntries.push({ el: sib, prevTop: sr.top });
          }
        }
      }

      cancelAll(prev);
      clearDiscStyles(el);

      el.hidden = false;
      el.dataset.motionState = 'opening';
      if (typeof glassLightPrime === 'function' && el.classList && el.classList.contains('glass')) {
        glassLightPrime(el);
      }

      const tier = o.tier || (o.revealChildren ? 'card' : 'popover');
      const durOpen = isShell
        ? o.durOpen != null ? o.durOpen : 300
        : o.mobDurOpen != null ? o.mobDurOpen : tier === 'card' ? 460 : 360;
      if (reduced() || typeof el.animate !== 'function') {
        if (prev.tag && typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) {
          PIQPerf.endExpand(prev.tag);
        }
        el.dataset.motionState = 'open';
        el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: 'open', token, floatRaf: 0, tag: '' };
        if (typeof o.onOpen === 'function') o.onOpen(el);
        if (o.autoFloat) floatIntoView(el, o.floatOpts);
        return;
      }

      const dur = Math.max(120, Math.round(durOpen * (1 - p0 * 0.6)));
      const perfTag = discPerfTag(el);
      if (typeof PIQPerf !== 'undefined' && PIQPerf.beginExpand) {
        PIQPerf.beginExpand(perfTag, isShell ? durOpen + 40 : dur + 50);
      }

      // Single batched layout read after unhiding el
      const elRect = el.getBoundingClientRect();
      const cs = getComputedStyle(el);
      const br = cs.borderRadius || '0px';
      const H = elRect.height || el.scrollHeight || 0;
      const totalH = H + (parseFloat(cs.marginTop) || 0) + (parseFloat(cs.marginBottom) || 0);
      const clipParent = o.clipParent && !isShell && totalH > 1 ? o.clipParent : null;
      const pbr = clipParent ? getComputedStyle(clipParent).borderRadius || '28px' : '28px';
      const sibDeltas = [];
      for (let i = 0; i < sibEntries.length; i++) {
        const entry = sibEntries[i];
        const rawDy = entry.el.getBoundingClientRect().top - entry.prevTop;
        const dy = wasHidden ? rawDy * (1 - p0) : rawDy;
        if (Math.abs(dy) > 0.5) {
          sibDeltas.push({ el: entry.el, dy });
        }
      }

      const openEase = isShell ? EASE_OUT : tier === 'card' ? MOB_EASE_OPEN_CARD : MOB_EASE_OPEN_LIGHT;
      const travelY = tier === 'card' ? -12 : -10;
      const fromScale = tier === 'card' ? 0.98 : 0.975;
      const openKeyframes = isShell
        ? [
            {
              clipPath: 'inset(0 0 ' + ((1 - p0) * 100).toFixed(2) + '% 0 round ' + br + ')',
              opacity: p0,
              transform: 'translate3d(0,' + (-8 * (1 - p0)).toFixed(2) + 'px,0)'
            },
            {
              clipPath: 'inset(0 0 0% 0 round ' + br + ')',
              opacity: 1,
              transform: 'translate3d(0,0,0)'
            }
          ]
        : p0 < 0.02
          ? [
              {
                offset: 0,
                clipPath: 'inset(0 0 100% 0 round ' + br + ')',
                opacity: 0,
                transform: 'translate3d(0,' + travelY + 'px,0) scale(' + fromScale + ')'
              },
              { offset: 0.22, opacity: 0.45 },
              { offset: 0.72, opacity: 1 },
              {
                offset: 1,
                clipPath: 'inset(0 0 0% 0 round ' + br + ')',
                opacity: 1,
                transform: 'translate3d(0,0,0) scale(1)'
              }
            ]
          : [
              {
                clipPath: 'inset(0 0 ' + ((1 - p0) * 100).toFixed(2) + '% 0 round ' + br + ')',
                opacity: p0,
                transform:
                  'translate3d(0,' +
                  (travelY * (1 - p0)).toFixed(2) +
                  'px,0) scale(' +
                  (fromScale + (1 - fromScale) * p0).toFixed(4) +
                  ')'
              },
              {
                clipPath: 'inset(0 0 0% 0 round ' + br + ')',
                opacity: 1,
                transform: 'translate3d(0,0,0) scale(1)'
              }
            ];
      const anim = el.animate(openKeyframes, { duration: dur, easing: openEase, fill: 'both' });

      let clipAnim = null;
      if (clipParent && typeof clipParent.animate === 'function') {
        clipAnim = clipParent.animate(
          [
            { clipPath: 'inset(0 0 ' + Math.round(totalH * (1 - p0)) + 'px 0 round ' + pbr + ')' },
            { clipPath: 'inset(0 0 0px 0 round ' + pbr + ')' }
          ],
          { duration: dur, easing: openEase, fill: 'both' }
        );
      }

      const sibAnims = [];
      for (let i = 0; i < sibDeltas.length; i++) {
        const { el: sib, dy } = sibDeltas[i];
        if (typeof sib.animate !== 'function') continue;
        try {
          sibAnims.push(
            sib.animate(
              [{ translate: '0 ' + (-dy).toFixed(1) + 'px' }, { translate: '0 0px' }],
              { duration: dur, easing: openEase, fill: 'both' }
            )
          );
        } catch (_) {}
      }

      const childAnims = [];
      if (!isShell && o.revealChildren && p0 < 0.35) {
        const rawChildren =
          typeof o.revealChildren === 'string'
            ? el.querySelectorAll(o.revealChildren)
            : el.children;
        const visChildren = [];
        for (let i = 0; i < rawChildren.length && visChildren.length < 6; i++) {
          const ch = rawChildren[i];
          if (!ch || !ch.isConnected || ch.hidden) continue;
          if (
            typeof o.revealChildren !== 'string' &&
            ch.classList &&
            (ch.classList.contains('gl-sw') || ch.classList.contains('gl-rw'))
          ) {
            continue;
          }
          visChildren.push(ch);
        }
        for (let idx = 0; idx < visChildren.length; idx++) {
          const ch = visChildren[idx];
          if (typeof ch.animate !== 'function') continue;
          try {
            const ca = ch.animate(
              [
                { opacity: 0, transform: 'translate3d(0,10px,0)' },
                { opacity: 1, transform: 'translate3d(0,0,0)' }
              ],
              {
                duration: 340,
                delay: 65 + idx * 38,
                easing: MOB_EASE_OPEN_CARD,
                fill: 'backwards'
              }
            );
            ca.onfinish = () => {
              const k = childAnims.indexOf(ca);
              if (k !== -1) childAnims.splice(k, 1);
            };
            childAnims.push(ca);
          } catch (_) {}
        }
      }

      const rec = { anim, clipAnim, sibAnims, childAnims, state: 'opening', token, floatRaf: 0, tag: perfTag };
      el._piqDisc = rec;

      if (o.autoFloat && typeof requestAnimationFrame === 'function') {
        rec.floatRaf = requestAnimationFrame(() => {
          rec.floatRaf = 0;
          if (el._piqDisc && el._piqDisc.token === token) {
            floatIntoView(el, o.floatOpts);
          }
        });
      }

      anim.onfinish = () => {
        if (!el._piqDisc || el._piqDisc.token !== token) return;
        cancelAnim(rec.anim);
        rec.anim = null;
        cancelAnim(rec.clipAnim);
        rec.clipAnim = null;
        if (Array.isArray(rec.sibAnims)) {
          for (let i = 0; i < rec.sibAnims.length; i++) cancelAnim(rec.sibAnims[i]);
          rec.sibAnims.length = 0;
        }
        clearDiscStyles(el);
        el.dataset.motionState = 'open';
        el._piqDisc = {
          anim: null,
          clipAnim: null,
          sibAnims: [],
          childAnims: rec.childAnims,
          state: 'open',
          token,
          floatRaf: rec.floatRaf,
          tag: ''
        };
        if (typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) {
          PIQPerf.endExpand(perfTag);
        }
        if (typeof o.onOpen === 'function') o.onOpen(el);
      };
      return;
    }

    if (el.hidden && !prev.anim) {
      el.dataset.motionState = 'closed';
      el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: 'closed', token, floatRaf: 0, tag: '' };
      return;
    }

    let p0 = 1;
    if (prev.anim) {
      try {
        const t = prev.anim.effect && prev.anim.effect.getComputedTiming();
        if (t && typeof t.progress === 'number' && isFinite(t.progress)) {
          p0 = prev.state === 'opening' ? t.progress : 1 - t.progress;
        }
      } catch (_) {}
      if (!Number.isFinite(p0)) p0 = 1;
      p0 = Math.max(0.05, Math.min(1, p0));
    }
    cancelAll(prev);

    const elRect = el.getBoundingClientRect();
    const H = elRect.height;
    const cs = getComputedStyle(el);
    const br = cs.borderRadius || '0px';
    const totalH = H + (parseFloat(cs.marginTop) || 0) + (parseFloat(cs.marginBottom) || 0);
    const tier = o.tier || (o.revealChildren ? 'card' : 'popover');
    const durClose = isShell
      ? o.durClose != null ? o.durClose : 220
      : o.durClose != null && o.durClose <= 50
        ? o.durClose
        : o.mobDurClose != null ? o.mobDurClose : tier === 'card' ? 320 : 260;

    if (reduced() || typeof el.animate !== 'function' || H <= 0.5) {
      if (prev.tag && typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) {
        PIQPerf.endExpand(prev.tag);
      }
      el.hidden = true;
      clearDiscStyles(el);
      el.dataset.motionState = 'closed';
      el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: 'closed', token, floatRaf: 0, tag: '' };
      if (typeof o.onClose === 'function') o.onClose(el);
      return;
    }

    const dur = Math.max(!isShell && durClose <= 50 ? 1 : 100, Math.round(durClose * p0));
    const perfTag = discPerfTag(el);
    if (typeof PIQPerf !== 'undefined' && PIQPerf.beginExpand) {
      PIQPerf.beginExpand(perfTag, isShell ? durClose + 40 : dur + 50);
    }

    const clipParent = o.clipParent && !isShell && totalH > 1 ? o.clipParent : null;
    const pbr = clipParent ? getComputedStyle(clipParent).borderRadius || '28px' : '28px';
    const sibCandidates = collectSibs(o.siblings, el, o.clipParent);
    const sibVis = [];
    for (let i = 0; i < sibCandidates.length; i++) {
      const sib = sibCandidates[i];
      const sr = sib.getBoundingClientRect();
      if (sr.width > 0 || sr.height > 0) sibVis.push(sib);
    }

    el.dataset.motionState = 'closing';
    const closeEase = isShell ? EASE_IN : MOB_EASE_CLOSE;
    const travelY = tier === 'card' ? -12 : -10;
    const fromScale = tier === 'card' ? 0.98 : 0.975;
    const closeKeyframes = isShell
      ? [
          {
            clipPath: 'inset(0 0 ' + ((1 - p0) * 100).toFixed(2) + '% 0 round ' + br + ')',
            opacity: p0,
            transform: 'translate3d(0,' + (-8 * (1 - p0)).toFixed(2) + 'px,0)'
          },
          {
            clipPath: 'inset(0 0 100% 0 round ' + br + ')',
            opacity: 0,
            transform: 'translate3d(0,-6px,0)'
          }
        ]
      : [
          {
            clipPath: 'inset(0 0 ' + ((1 - p0) * 100).toFixed(2) + '% 0 round ' + br + ')',
            opacity: p0,
            transform:
              'translate3d(0,' +
              (travelY * (1 - p0)).toFixed(2) +
              'px,0) scale(' +
              (fromScale + (1 - fromScale) * p0).toFixed(4) +
              ')'
          },
          {
            clipPath: 'inset(0 0 100% 0 round ' + br + ')',
            opacity: 0,
            transform: 'translate3d(0,' + travelY + 'px,0) scale(' + fromScale + ')'
          }
        ];
    const anim = el.animate(closeKeyframes, { duration: dur, easing: closeEase, fill: 'both' });

    let clipAnim = null;
    if (clipParent && typeof clipParent.animate === 'function') {
      clipAnim = clipParent.animate(
        [
          { clipPath: 'inset(0 0 ' + Math.round(totalH * (1 - p0)) + 'px 0 round ' + pbr + ')' },
          { clipPath: 'inset(0 0 ' + Math.round(totalH) + 'px 0 round ' + pbr + ')' }
        ],
        { duration: dur, easing: closeEase, fill: 'both' }
      );
    }

    const sibAnims = [];
    if (totalH > 0.5) {
      const fromY = (-totalH * (1 - p0)).toFixed(1);
      const toY = (-totalH).toFixed(1);
      for (let i = 0; i < sibVis.length; i++) {
        const sib = sibVis[i];
        if (typeof sib.animate !== 'function') continue;
        try {
          sibAnims.push(
            sib.animate(
              [{ translate: '0 ' + fromY + 'px' }, { translate: '0 ' + toY + 'px' }],
              { duration: dur, easing: closeEase, fill: 'both' }
            )
          );
        } catch (_) {}
      }
    }

    const rec = { anim, clipAnim, sibAnims, childAnims: [], state: 'closing', token, floatRaf: 0, tag: perfTag };
    el._piqDisc = rec;
    anim.onfinish = () => {
      if (!el._piqDisc || el._piqDisc.token !== token) return;
      el.hidden = true;
      cancelAll(rec);
      clearDiscStyles(el);
      el.dataset.motionState = 'closed';
      el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: 'closed', token, floatRaf: 0, tag: '' };
      if (typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) {
        PIQPerf.endExpand(perfTag);
      }
      if (typeof o.onClose === 'function') o.onClose(el);
    };
  };

  const clearModalStyles = (backdrop, panel) => {
    backdrop.style.opacity = '';
    if (panel) {
      panel.style.opacity = '';
      panel.style.transform = '';
    }
  };

  const modal = (backdrop, panel, open, opts = {}) => {
    if (!backdrop) return;
    const o = opts || {};
    const wantOpen = !!open;
    const isShell = !!(document.body && document.body.classList.contains('piq-shell'));
    const prev = backdrop._piqModal || {
      animBg: null,
      animPanel: null,
      state: backdrop.hidden ? 'closed' : 'open',
      token: 0
    };
    const token = prev.token + 1;

    if (wantOpen) {
      if (!backdrop.hidden && !prev.animBg && !prev.animPanel && prev.state === 'open') {
        backdrop.dataset.motionState = 'open';
        backdrop._piqModal = { animBg: null, animPanel: null, state: 'open', token };
        if (typeof o.onOpen === 'function') o.onOpen(backdrop, panel);
        return;
      }

      const wasAnimating = !!(prev.animBg || prev.animPanel);
      let fromBgO = 0;
      let fromPanelO = 0;
      let fromPanelT = '';
      if (!backdrop.hidden && wasAnimating) {
        const bgO = parseFloat(getComputedStyle(backdrop).opacity);
        fromBgO = Number.isFinite(bgO) ? bgO : 0;
        if (panel) {
          const pO = parseFloat(getComputedStyle(panel).opacity);
          fromPanelO = Number.isFinite(pO) ? pO : 0;
          const pT = getComputedStyle(panel).transform;
          if (pT && pT !== 'none') fromPanelT = pT;
        }
      }
      cancelAnim(prev.animBg);
      cancelAnim(prev.animPanel);

      backdrop.hidden = false;
      backdrop.dataset.motionState = 'opening';
      clearModalStyles(backdrop, panel);

      const durOpen = o.durOpen != null ? o.durOpen : (isShell ? 320 : 360);
      if (reduced() || typeof backdrop.animate !== 'function') {
        backdrop.dataset.motionState = 'open';
        backdrop._piqModal = { animBg: null, animPanel: null, state: 'open', token };
        if (typeof o.onOpen === 'function') o.onOpen(backdrop, panel);
        return;
      }

      const bgDur = Math.min(isShell ? 240 : 280, durOpen);
      const easeOpen = isShell ? EASE_OUT : MOB_EASE_OPEN_LIGHT;
      const animBg = backdrop.animate(
        [{ opacity: fromBgO }, { opacity: 1 }],
        { duration: bgDur, easing: easeOpen, fill: 'both' }
      );
      const animPanel =
        panel && typeof panel.animate === 'function'
          ? panel.animate(
              [
                {
                  opacity: fromPanelO,
                  transform: fromPanelT || 'translate3d(0,14px,0) scale(.93)'
                },
                { opacity: 1, transform: 'translate3d(0,0,0) scale(1)' }
              ],
              { duration: durOpen, easing: easeOpen, fill: 'both' }
            )
          : null;

      backdrop._piqModal = { animBg, animPanel, state: 'opening', token };
      const mainAnim = !animPanel || bgDur > durOpen ? animBg : animPanel;
      mainAnim.onfinish = () => {
        if (!backdrop._piqModal || backdrop._piqModal.token !== token) return;
        cancelAnim(animBg);
        cancelAnim(animPanel);
        clearModalStyles(backdrop, panel);
        backdrop.dataset.motionState = 'open';
        backdrop._piqModal = { animBg: null, animPanel: null, state: 'open', token };
        if (typeof o.onOpen === 'function') o.onOpen(backdrop, panel);
      };
      return;
    }

    if (backdrop.hidden && !prev.animBg && !prev.animPanel) {
      backdrop.dataset.motionState = 'closed';
      backdrop._piqModal = { animBg: null, animPanel: null, state: 'closed', token };
      return;
    }

    const bgO = parseFloat(getComputedStyle(backdrop).opacity);
    const curBgO = Number.isFinite(bgO) ? bgO : 1;
    let curPanelO = 1;
    let curPanelT = '';
    if (panel) {
      const pO = parseFloat(getComputedStyle(panel).opacity);
      curPanelO = Number.isFinite(pO) ? pO : 1;
      const pT = getComputedStyle(panel).transform;
      if (pT && pT !== 'none') curPanelT = pT;
    }
    cancelAnim(prev.animBg);
    cancelAnim(prev.animPanel);

    const durClose = o.durClose != null ? o.durClose : (isShell ? 210 : 260);
    if (reduced() || typeof backdrop.animate !== 'function') {
      backdrop.hidden = true;
      clearModalStyles(backdrop, panel);
      backdrop.dataset.motionState = 'closed';
      backdrop._piqModal = { animBg: null, animPanel: null, state: 'closed', token };
      if (typeof o.onClose === 'function') o.onClose(backdrop, panel);
      return;
    }

    backdrop.dataset.motionState = 'closing';
    const easeClose = isShell ? EASE_IN : MOB_EASE_CLOSE;
    const animBg = backdrop.animate(
      [{ opacity: curBgO }, { opacity: 0 }],
      { duration: durClose, easing: easeClose, fill: 'both' }
    );
    const animPanel =
      panel && typeof panel.animate === 'function'
        ? panel.animate(
            [
              {
                opacity: curPanelO,
                transform: curPanelT || 'translate3d(0,0,0) scale(1)'
              },
              { opacity: 0, transform: 'translate3d(0,10px,0) scale(.95)' }
            ],
            { duration: durClose, easing: easeClose, fill: 'both' }
          )
        : null;

    backdrop._piqModal = { animBg, animPanel, state: 'closing', token };
    const mainAnim = animPanel || animBg;
    mainAnim.onfinish = () => {
      if (!backdrop._piqModal || backdrop._piqModal.token !== token) return;
      cancelAnim(animBg);
      cancelAnim(animPanel);
      backdrop.hidden = true;
      clearModalStyles(backdrop, panel);
      backdrop.dataset.motionState = 'closed';
      backdrop._piqModal = { animBg: null, animPanel: null, state: 'closed', token };
      if (typeof o.onClose === 'function') o.onClose(backdrop, panel);
    };
  };

  return {
    EASE_OUT,
    EASE_IN,
    EASE_SPRING,
    MOB_EASE_OPEN_LIGHT,
    MOB_EASE_OPEN_CARD,
    MOB_EASE_CLOSE,
    reduced,
    floatIntoView,
    disclosure,
    modal
  };
})();

if (typeof window !== 'undefined') window.PIQMotion = PIQMotion;
