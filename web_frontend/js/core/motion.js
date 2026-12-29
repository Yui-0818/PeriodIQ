/* ===== motion.js =====
 * Shared WAAPI disclosure, modal, and safe-band float-into-view primitives.
 * Unhurried symmetric easing, gap-aware sibling sync (zero final-frame snap),
 * optional grid-row coupled disclosure mode, token guards, and
 * prefers-reduced-motion support.
 */
const PIQMotion = (() => {
  const EASE_OUT = 'cubic-bezier(.18,.92,.26,1)';
  const EASE_IN = 'cubic-bezier(.22,.72,.24,1)';
  const EASE_SPRING = 'cubic-bezier(.22,.61,.36,1)';
  const MOB_EASE_OPEN_LIGHT = 'cubic-bezier(.18,.92,.26,1)';
  const MOB_EASE_OPEN_CARD = 'cubic-bezier(.18,.92,.26,1)';
  const MOB_EASE_CLOSE = 'cubic-bezier(.22,.72,.24,1)';

  // Unhurried timing floors (instant close <= 50ms always preserved).
  const MIN_OPEN_MS = 440;
  const MIN_CLOSE_MS = 380;
  const DEF_OPEN_POP_SHELL = 680;
  const DEF_OPEN_POP_MOB = 700;
  const DEF_OPEN_CARD_SHELL = 780;
  const DEF_OPEN_CARD_MOB = 800;
  const DEF_CLOSE_POP_SHELL = 580;
  const DEF_CLOSE_POP_MOB = 600;
  const DEF_CLOSE_CARD_SHELL = 640;
  const DEF_CLOSE_CARD_MOB = 660;

  const clampOpenDur = (raw, fallback) => {
    const v = raw != null ? Number(raw) : NaN;
    if (!Number.isFinite(v)) return fallback;
    if (v <= 50) return v;
    return Math.max(MIN_OPEN_MS, Math.max(fallback, Math.round(v)));
  };

  const clampCloseDur = (raw, fallback) => {
    const v = raw != null ? Number(raw) : NaN;
    if (!Number.isFinite(v)) return fallback;
    if (v <= 50) return v;
    return Math.max(MIN_CLOSE_MS, Math.max(fallback, Math.round(v)));
  };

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
    el.style.gridTemplateRows = '';
    el.style.transition = '';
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
    if (rec.gridTimer) {
      clearTimeout(rec.gridTimer);
      rec.gridTimer = 0;
    }
    if (rec.gridCleanup) {
      try {
        rec.gridCleanup();
      } catch (_) {}
      rec.gridCleanup = null;
    }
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
      if (s && s.isConnected && !s.hidden && s !== el && s !== clipParent && out.indexOf(s) === -1) {
        out.push(s);
      }
    }
    return out;
  };

  /* Compute effective flex/grid row-gap contributed by `el` when it hides.
   * Returns 0 if parent is not column-flex/grid, has no rowGap, has no other
   * visible in-flow sibling, or if `el` shares its grid row band side-by-side.
   */
  const computeEffectiveRowGap = (el, elRect) => {
    const p = el && el.parentElement;
    if (!p || !elRect) return 0;
    const pcs = getComputedStyle(p);
    const disp = pcs.display || '';
    const isColFlex =
      disp.indexOf('flex') !== -1 &&
      (pcs.flexDirection === 'column' || pcs.flexDirection === 'column-reverse');
    const isGrid = disp.indexOf('grid') !== -1;
    if (!isColFlex && !isGrid) return 0;
    const rg = parseFloat(pcs.rowGap);
    if (!Number.isFinite(rg) || rg <= 0) return 0;
    const kids = p.children;
    let hasOther = false;
    for (let i = 0; i < kids.length; i++) {
      const k = kids[i];
      if (!k || k === el || k.hidden) continue;
      const kcs = getComputedStyle(k);
      if (kcs.position === 'absolute' || kcs.position === 'fixed' || kcs.display === 'none') continue;
      const kr = k.getBoundingClientRect();
      if (kr.width <= 0 && kr.height <= 0) continue;
      hasOther = true;
      if (isGrid && p.clientWidth > 0 && elRect.width < p.clientWidth * 0.72) {
        if (kr.bottom > elRect.top + 2 && kr.top < elRect.bottom - 2) return 0;
      }
    }
    return hasOther ? rg : 0;
  };

  /* Helper to format clip-path inset with a tiny side/top overhang so hairline
   * left borders and star-node terminals (e.g. .piq-callout::before) are never
   * sliced mid-animation.
   */
  const buildClipInset = (bottomVal, br, clipEdge) => {
    const pad = clipEdge ? '-1px' : '-4px';
    return 'inset(' + pad + ' ' + pad + ' ' + bottomVal + ' ' + pad + ' round ' + br + ')';
  };

  /* Optional grid/height-coupled disclosure (smooth CSS grid-template-rows 0fr <-> 1fr).
   * Eliminates clipParent bottom-border slicing completely for nested panels.
   */
  const runGridDisclosure = (el, wantOpen, o, prev, token, isShell) => {
    const tier = o.tier || (o.revealChildren ? 'card' : 'popover');
    const defOpen = isShell
      ? tier === 'card' ? DEF_OPEN_CARD_SHELL : DEF_OPEN_POP_SHELL
      : tier === 'card' ? DEF_OPEN_CARD_MOB : DEF_OPEN_POP_MOB;
    const defClose = isShell
      ? tier === 'card' ? DEF_CLOSE_CARD_SHELL : DEF_CLOSE_POP_SHELL
      : tier === 'card' ? DEF_CLOSE_CARD_MOB : DEF_CLOSE_POP_MOB;
    const durOpen = clampOpenDur(isShell ? o.durOpen : (o.mobDurOpen != null ? o.mobDurOpen : o.durOpen), defOpen);
    const durClose = clampCloseDur(
      o.durClose != null && o.durClose <= 50
        ? o.durClose
        : isShell ? o.durClose : (o.mobDurClose != null ? o.mobDurClose : o.durClose),
      defClose
    );
    const ease = wantOpen ? EASE_OUT : EASE_IN;
    const dur = wantOpen ? durOpen : durClose;
    const inner = el.firstElementChild || null;

    if (wantOpen && !el.hidden && !prev.gridTimer && prev.state === 'open') {
      el.dataset.motionState = 'open';
      el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: 'open', token, floatRaf: 0, tag: '', gridTimer: 0, gridCleanup: null };
      if (typeof o.onOpen === 'function') o.onOpen(el);
      if (o.autoFloat) floatIntoView(el, o.floatOpts);
      return;
    }

    cancelAll(prev);
    if (reduced() || dur <= 50) {
      if (prev.tag && typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) {
        PIQPerf.endExpand(prev.tag);
      }
      el.hidden = !wantOpen;
      clearDiscStyles(el);
      if (inner) {
        inner.style.opacity = '';
        inner.style.transform = '';
        inner.style.transition = '';
      }
      el.dataset.motionState = wantOpen ? 'open' : 'closed';
      el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: wantOpen ? 'open' : 'closed', token, floatRaf: 0, tag: '', gridTimer: 0, gridCleanup: null };
      if (wantOpen) {
        if (typeof o.onOpen === 'function') o.onOpen(el);
        if (o.autoFloat) floatIntoView(el, o.floatOpts);
      } else if (typeof o.onClose === 'function') {
        o.onClose(el);
      }
      return;
    }

    const perfTag = discPerfTag(el);
    if (typeof PIQPerf !== 'undefined' && PIQPerf.beginExpand) {
      PIQPerf.beginExpand(perfTag, dur + 60);
    }

    if (wantOpen) {
      el.hidden = false;
      el.dataset.motionState = 'opening';
      el.style.gridTemplateRows = '0fr';
      el.style.opacity = '0';
      if (inner) {
        inner.style.opacity = '0';
        inner.style.transform = 'translate3d(0,-6px,0)';
      }
      void el.offsetHeight;
      el.style.transition =
        'grid-template-rows ' + dur + 'ms ' + ease + ', opacity ' + Math.round(dur * 0.78) + 'ms ' + ease;
      el.style.gridTemplateRows = '1fr';
      el.style.opacity = '1';
      if (inner) {
        inner.style.transition =
          'opacity ' + Math.round(dur * 0.78) + 'ms ' + ease + ' 40ms, transform ' + dur + 'ms ' + ease + ' 20ms';
        inner.style.opacity = '1';
        inner.style.transform = 'translate3d(0,0,0)';
      }
    } else {
      if (el.hidden && !prev.gridTimer) {
        el.dataset.motionState = 'closed';
        el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: 'closed', token, floatRaf: 0, tag: '', gridTimer: 0, gridCleanup: null };
        if (typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) PIQPerf.endExpand(perfTag);
        return;
      }
      el.dataset.motionState = 'closing';
      el.style.gridTemplateRows = '1fr';
      el.style.opacity = '1';
      void el.offsetHeight;
      el.style.transition =
        'grid-template-rows ' + dur + 'ms ' + ease + ', opacity ' + Math.round(dur * 0.65) + 'ms ' + ease;
      el.style.gridTemplateRows = '0fr';
      el.style.opacity = '0';
      if (inner) {
        inner.style.transition =
          'opacity ' + Math.round(dur * 0.55) + 'ms ' + ease + ', transform ' + Math.round(dur * 0.72) + 'ms ' + ease;
        inner.style.opacity = '0';
        inner.style.transform = 'translate3d(0,-5px,0)';
      }
    }

    const done = () => {
      if (!el._piqDisc || el._piqDisc.token !== token) return;
      const rec = el._piqDisc;
      if (rec.gridTimer) {
        clearTimeout(rec.gridTimer);
        rec.gridTimer = 0;
      }
      if (rec.gridCleanup) {
        rec.gridCleanup();
        rec.gridCleanup = null;
      }
      if (!wantOpen) el.hidden = true;
      clearDiscStyles(el);
      if (inner) {
        inner.style.opacity = '';
        inner.style.transform = '';
        inner.style.transition = '';
      }
      el.dataset.motionState = wantOpen ? 'open' : 'closed';
      el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: wantOpen ? 'open' : 'closed', token, floatRaf: 0, tag: '', gridTimer: 0, gridCleanup: null };
      if (typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) {
        PIQPerf.endExpand(perfTag);
      }
      if (wantOpen) {
        if (typeof o.onOpen === 'function') o.onOpen(el);
      } else if (typeof o.onClose === 'function') {
        o.onClose(el);
      }
    };

    const onEnd = e => {
      if (e.target === el && e.propertyName === 'grid-template-rows') done();
    };
    el.addEventListener('transitionend', onEnd);
    const gridCleanup = () => el.removeEventListener('transitionend', onEnd);
    const gridTimer = setTimeout(done, dur + 80);
    const rec = {
      anim: null,
      clipAnim: null,
      sibAnims: [],
      childAnims: [],
      state: wantOpen ? 'opening' : 'closing',
      token,
      floatRaf: 0,
      tag: perfTag,
      gridTimer,
      gridCleanup
    };
    el._piqDisc = rec;

    if (wantOpen && o.autoFloat && typeof requestAnimationFrame === 'function') {
      rec.floatRaf = requestAnimationFrame(() => {
        rec.floatRaf = 0;
        if (el._piqDisc && el._piqDisc.token === token) {
          floatIntoView(el, o.floatOpts);
        }
      });
    }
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
      tag: '',
      gridTimer: 0,
      gridCleanup: null
    };
    const token = prev.token + 1;
    if (prev.floatRaf && typeof cancelAnimationFrame === 'function') {
      cancelAnimationFrame(prev.floatRaf);
    }

    if (o.mode === 'grid' || (el.classList && el.classList.contains('piq-disc-grid'))) {
      runGridDisclosure(el, wantOpen, o, prev, token, isShell);
      return;
    }

    if (wantOpen) {
      if (!el.hidden && !prev.anim && prev.state === 'open') {
        el.dataset.motionState = 'open';
        el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: prev.childAnims || [], state: 'open', token, floatRaf: 0, tag: '', gridTimer: 0, gridCleanup: null };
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

      const clipParent = o.clipParent && !isShell ? o.clipParent : null;
      const sibCandidates = collectSibs(o.siblings, el, clipParent);

      // Cancel running WAAPI transforms BEFORE measuring true rest positions
      cancelAll(prev);
      clearDiscStyles(el);

      const syBefore = window.scrollY || 0;
      const beforeClipRect = clipParent && wasHidden ? clipParent.getBoundingClientRect() : null;
      const sibEntries = [];
      if (sibCandidates.length && wasHidden) {
        for (let i = 0; i < sibCandidates.length; i++) {
          const sib = sibCandidates[i];
          const sr = sib.getBoundingClientRect();
          if (sr.width > 0 || sr.height > 0) {
            sibEntries.push({ el: sib, prevTop: sr.top });
          }
        }
      }

      el.hidden = false;
      el.dataset.motionState = 'opening';
      if (typeof glassLightPrime === 'function' && el.classList && el.classList.contains('glass')) {
        glassLightPrime(el);
      }

      const tier = o.tier || (o.revealChildren ? 'card' : 'popover');
      const defOpen = isShell
        ? tier === 'card' ? DEF_OPEN_CARD_SHELL : DEF_OPEN_POP_SHELL
        : tier === 'card' ? DEF_OPEN_CARD_MOB : DEF_OPEN_POP_MOB;
      const durOpen = clampOpenDur(isShell ? o.durOpen : (o.mobDurOpen != null ? o.mobDurOpen : o.durOpen), defOpen);

      if (reduced() || typeof el.animate !== 'function') {
        if (prev.tag && typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) {
          PIQPerf.endExpand(prev.tag);
        }
        el.dataset.motionState = 'open';
        el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: 'open', token, floatRaf: 0, tag: '', gridTimer: 0, gridCleanup: null };
        if (typeof o.onOpen === 'function') o.onOpen(el);
        if (o.autoFloat) floatIntoView(el, o.floatOpts);
        return;
      }

      const dur = Math.max(300, Math.round(durOpen * (1 - p0 * 0.55)));
      const perfTag = discPerfTag(el);
      if (typeof PIQPerf !== 'undefined' && PIQPerf.beginExpand) {
        PIQPerf.beginExpand(perfTag, dur + 60);
      }

      // Single batched layout read after unhiding el
      const elRect = el.getBoundingClientRect();
      const cs = getComputedStyle(el);
      const br = cs.borderRadius || '0px';
      const H = elRect.height || el.scrollHeight || 0;
      const mt = parseFloat(cs.marginTop) || 0;
      const mb = parseFloat(cs.marginBottom) || 0;
      const rowGap = o.gap != null
        ? (Number.isFinite(Number(o.gap)) ? Number(o.gap) : 0)
        : (o.gapAware === false ? 0 : computeEffectiveRowGap(el, elRect));
      const totalH = H + mt + mb + rowGap;

      let clipHDelta = totalH;
      let clipTopDelta = 0;
      const activeClipParent = clipParent && totalH > 0.5 ? clipParent : null;
      const pbr = activeClipParent ? getComputedStyle(activeClipParent).borderRadius || '28px' : '28px';
      const syDeltaOpen = (window.scrollY || 0) - syBefore;

      if (activeClipParent) {
        const afterClipRect = activeClipParent.getBoundingClientRect();
        if (beforeClipRect) {
          clipHDelta = Math.max(0, afterClipRect.height - beforeClipRect.height);
          clipTopDelta = (beforeClipRect.top - afterClipRect.top) - syDeltaOpen;
        }
      }

      // If interrupted mid-close when el was already visible, measure closed deltas cleanly
      const sibDeltas = [];
      if (wasHidden) {
        for (let i = 0; i < sibEntries.length; i++) {
          const entry = sibEntries[i];
          const rawDy = (entry.el.getBoundingClientRect().top - entry.prevTop) + syDeltaOpen;
          const localDy = activeClipParent && activeClipParent.contains(entry.el)
            ? rawDy + clipTopDelta
            : rawDy;
          const dy = localDy * (1 - p0);
          if (Math.abs(dy) > 0.25) {
            sibDeltas.push({ el: entry.el, dy });
          }
        }
      } else if (sibCandidates.length || activeClipParent) {
        const syB = window.scrollY || 0;
        const openClipRect = activeClipParent ? activeClipParent.getBoundingClientRect() : null;
        const openSibTops = sibCandidates.map(s => s.getBoundingClientRect().top);
        let closedClipRect = null;
        let closedSibTops = null;
        if (o.measureClose !== false) {
          try {
            el.hidden = true;
            if (activeClipParent) closedClipRect = activeClipParent.getBoundingClientRect();
            closedSibTops = sibCandidates.map(s => s.getBoundingClientRect().top);
          } finally {
            el.hidden = false;
          }
        }
        const syD = (window.scrollY || 0) - syB;
        if (activeClipParent && openClipRect && closedClipRect) {
          clipHDelta = Math.max(0, openClipRect.height - closedClipRect.height);
          clipTopDelta = (closedClipRect.top - openClipRect.top) + syD;
        }
        for (let i = 0; i < sibCandidates.length; i++) {
          const sib = sibCandidates[i];
          if (!closedSibTops) break;
          const rawDy = (openSibTops[i] - closedSibTops[i]) - syD;
          const localDy = activeClipParent && activeClipParent.contains(sib)
            ? rawDy + clipTopDelta
            : rawDy;
          const dy = localDy * (1 - p0);
          if (Math.abs(dy) > 0.25) {
            sibDeltas.push({ el: sib, dy });
          }
        }
      }

      const openEase = isShell ? EASE_OUT : tier === 'card' ? MOB_EASE_OPEN_CARD : MOB_EASE_OPEN_LIGHT;
      const travelY = tier === 'card' ? -10 : -8;
      const fromScale = tier === 'card' ? 0.985 : 0.98;
      const openKeyframes = isShell
        ? [
            {
              clipPath: buildClipInset(((1 - p0) * 100).toFixed(2) + '%', br, false),
              opacity: p0,
              transform: 'translate3d(0,' + (-6 * (1 - p0)).toFixed(2) + 'px,0)'
            },
            {
              clipPath: buildClipInset('0%', br, false),
              opacity: 1,
              transform: 'translate3d(0,0,0)'
            }
          ]
        : p0 < 0.02
          ? [
              {
                offset: 0,
                clipPath: buildClipInset('100%', br, false),
                opacity: 0,
                transform: 'translate3d(0,' + travelY + 'px,0) scale(' + fromScale + ')'
              },
              { offset: 0.24, opacity: 0.48 },
              { offset: 0.72, opacity: 1 },
              {
                offset: 1,
                clipPath: buildClipInset('0%', br, false),
                opacity: 1,
                transform: 'translate3d(0,0,0) scale(1)'
              }
            ]
          : [
              {
                clipPath: buildClipInset(((1 - p0) * 100).toFixed(2) + '%', br, false),
                opacity: p0,
                transform:
                  'translate3d(0,' +
                  (travelY * (1 - p0)).toFixed(2) +
                  'px,0) scale(' +
                  (fromScale + (1 - fromScale) * p0).toFixed(4) +
                  ')'
              },
              {
                clipPath: buildClipInset('0%', br, false),
                opacity: 1,
                transform: 'translate3d(0,0,0) scale(1)'
              }
            ];
      const anim = el.animate(openKeyframes, { duration: dur, easing: openEase, fill: 'both' });

      let clipAnim = null;
      if (activeClipParent && typeof activeClipParent.animate === 'function' && clipHDelta > 0.5) {
        const fromB = (clipHDelta * (1 - p0)).toFixed(2) + 'px';
        const fromFrame = { clipPath: buildClipInset(fromB, pbr, true) };
        const toFrame = { clipPath: buildClipInset('0px', pbr, true) };
        if (Math.abs(clipTopDelta) > 0.25) {
          fromFrame.translate = '0 ' + (clipTopDelta * (1 - p0)).toFixed(2) + 'px';
          toFrame.translate = '0 0px';
        }
        clipAnim = activeClipParent.animate([fromFrame, toFrame], { duration: dur, easing: openEase, fill: 'both' });
      }

      const sibAnims = [];
      for (let i = 0; i < sibDeltas.length; i++) {
        const { el: sib, dy } = sibDeltas[i];
        if (typeof sib.animate !== 'function') continue;
        try {
          sibAnims.push(
            sib.animate(
              [{ translate: '0 ' + (-dy).toFixed(2) + 'px' }, { translate: '0 0px' }],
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
                { opacity: 0, transform: 'translate3d(0,8px,0)' },
                { opacity: 1, transform: 'translate3d(0,0,0)' }
              ],
              {
                duration: 640,
                delay: 100 + idx * 60,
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

      const rec = { anim, clipAnim, sibAnims, childAnims, state: 'opening', token, floatRaf: 0, tag: perfTag, gridTimer: 0, gridCleanup: null };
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
          tag: '',
          gridTimer: 0,
          gridCleanup: null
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
      el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: 'closed', token, floatRaf: 0, tag: '', gridTimer: 0, gridCleanup: null };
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
    clearDiscStyles(el);

    const elRect = el.getBoundingClientRect();
    const H = elRect.height;
    const cs = getComputedStyle(el);
    const br = cs.borderRadius || '0px';
    const mt = parseFloat(cs.marginTop) || 0;
    const mb = parseFloat(cs.marginBottom) || 0;
    const rowGap = o.gap != null
      ? (Number.isFinite(Number(o.gap)) ? Number(o.gap) : 0)
      : (o.gapAware === false ? 0 : computeEffectiveRowGap(el, elRect));
    const totalH = H + mt + mb + rowGap;

    const tier = o.tier || (o.revealChildren ? 'card' : 'popover');
    const defClose = isShell
      ? tier === 'card' ? DEF_CLOSE_CARD_SHELL : DEF_CLOSE_POP_SHELL
      : tier === 'card' ? DEF_CLOSE_CARD_MOB : DEF_CLOSE_POP_MOB;
    const durClose = clampCloseDur(
      o.durClose != null && o.durClose <= 50
        ? o.durClose
        : isShell ? o.durClose : (o.mobDurClose != null ? o.mobDurClose : o.durClose),
      defClose
    );

    if (reduced() || typeof el.animate !== 'function' || H <= 0.5 || durClose <= 50) {
      if (prev.tag && typeof PIQPerf !== 'undefined' && PIQPerf.endExpand) {
        PIQPerf.endExpand(prev.tag);
      }
      el.hidden = true;
      clearDiscStyles(el);
      el.dataset.motionState = 'closed';
      el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: 'closed', token, floatRaf: 0, tag: '', gridTimer: 0, gridCleanup: null };
      if (typeof o.onClose === 'function') o.onClose(el);
      return;
    }

    const dur = Math.max(240, Math.round(durClose * p0));
    const perfTag = discPerfTag(el);
    if (typeof PIQPerf !== 'undefined' && PIQPerf.beginExpand) {
      PIQPerf.beginExpand(perfTag, dur + 60);
    }

    const clipParent = o.clipParent && !isShell && totalH > 0.5 ? o.clipParent : null;
    const pbr = clipParent ? getComputedStyle(clipParent).borderRadius || '28px' : '28px';
    const sibCandidates = collectSibs(o.siblings, el, clipParent);
    const sibVis = [];
    for (let i = 0; i < sibCandidates.length; i++) {
      const sib = sibCandidates[i];
      const sr = sib.getBoundingClientRect();
      if (sr.width > 0 || sr.height > 0) sibVis.push(sib);
    }

    // Exact gap-, margin-, CSS-order-, and centered-modal-aware close delta measurement
    // (single synchronous hidden toggle before paint — zero final-frame sibling teleport)
    let clipHDelta = totalH;
    let clipTopDelta = 0;
    const sibCloseDeltas = [];
    if ((sibVis.length || clipParent) && o.measureClose !== false) {
      const syB = window.scrollY || 0;
      const beforeClipRect = clipParent ? clipParent.getBoundingClientRect() : null;
      const beforeSibTops = sibVis.map(s => s.getBoundingClientRect().top);
      let afterClipRect = null;
      let afterSibTops = null;
      try {
        el.hidden = true;
        if (clipParent) afterClipRect = clipParent.getBoundingClientRect();
        if (sibVis.length) afterSibTops = sibVis.map(s => s.getBoundingClientRect().top);
      } finally {
        el.hidden = false;
      }
      const syD = (window.scrollY || 0) - syB;
      if (clipParent && beforeClipRect && afterClipRect) {
        clipHDelta = Math.max(0, beforeClipRect.height - afterClipRect.height);
        clipTopDelta = (afterClipRect.top - beforeClipRect.top) + syD;
      }
      if (afterSibTops) {
        for (let i = 0; i < sibVis.length; i++) {
          const sib = sibVis[i];
          const rawDy = (afterSibTops[i] - beforeSibTops[i]) + syD;
          const localDy = clipParent && clipParent.contains(sib)
            ? rawDy - clipTopDelta
            : rawDy;
          sibCloseDeltas.push({ el: sib, dy: localDy });
        }
      }
    } else if (sibVis.length && totalH > 0.5) {
      for (let i = 0; i < sibVis.length; i++) {
        sibCloseDeltas.push({ el: sibVis[i], dy: -totalH });
      }
    }

    el.dataset.motionState = 'closing';
    const closeEase = isShell ? EASE_IN : MOB_EASE_CLOSE;
    const travelY = tier === 'card' ? -10 : -8;
    const fromScale = tier === 'card' ? 0.985 : 0.98;
    const closeKeyframes = isShell
      ? [
          {
            offset: 0,
            clipPath: buildClipInset(((1 - p0) * 100).toFixed(2) + '%', br, false),
            opacity: p0,
            transform: 'translate3d(0,' + (-6 * (1 - p0)).toFixed(2) + 'px,0)'
          },
          { offset: 0.62, opacity: p0 * 0.14 },
          {
            offset: 1,
            clipPath: buildClipInset('100%', br, false),
            opacity: 0,
            transform: 'translate3d(0,-6px,0)'
          }
        ]
      : [
          {
            offset: 0,
            clipPath: buildClipInset(((1 - p0) * 100).toFixed(2) + '%', br, false),
            opacity: p0,
            transform:
              'translate3d(0,' +
              (travelY * (1 - p0)).toFixed(2) +
              'px,0) scale(' +
              (fromScale + (1 - fromScale) * p0).toFixed(4) +
              ')'
          },
          { offset: 0.62, opacity: p0 * 0.12 },
          {
            offset: 1,
            clipPath: buildClipInset('100%', br, false),
            opacity: 0,
            transform: 'translate3d(0,' + travelY + 'px,0) scale(' + fromScale + ')'
          }
        ];
    const anim = el.animate(closeKeyframes, { duration: dur, easing: closeEase, fill: 'both' });

    let clipAnim = null;
    if (clipParent && typeof clipParent.animate === 'function' && clipHDelta > 0.5) {
      const fromB = (clipHDelta * (1 - p0)).toFixed(2) + 'px';
      const toB = clipHDelta.toFixed(2) + 'px';
      const fromFrame = { clipPath: buildClipInset(fromB, pbr, true) };
      const toFrame = { clipPath: buildClipInset(toB, pbr, true) };
      if (Math.abs(clipTopDelta) > 0.25) {
        fromFrame.translate = '0 ' + (clipTopDelta * (1 - p0)).toFixed(2) + 'px';
        toFrame.translate = '0 ' + clipTopDelta.toFixed(2) + 'px';
      }
      clipAnim = clipParent.animate([fromFrame, toFrame], { duration: dur, easing: closeEase, fill: 'both' });
    }

    const sibAnims = [];
    for (let i = 0; i < sibCloseDeltas.length; i++) {
      const { el: sib, dy } = sibCloseDeltas[i];
      if (Math.abs(dy) <= 0.25 || typeof sib.animate !== 'function') continue;
      const fromY = (dy * (1 - p0)).toFixed(2);
      const toY = dy.toFixed(2);
      try {
        sibAnims.push(
          sib.animate(
            [{ translate: '0 ' + fromY + 'px' }, { translate: '0 ' + toY + 'px' }],
            { duration: dur, easing: closeEase, fill: 'both' }
          )
        );
      } catch (_) {}
    }

    // Soft child dissolve ahead of container closing edge to avoid abrupt clipping
    const childAnims = [];
    if (o.revealChildren || tier === 'card') {
      const rawChildren =
        typeof o.revealChildren === 'string'
          ? el.querySelectorAll(o.revealChildren)
          : el.children;
      const childDur = Math.max(180, Math.round(dur * 0.58));
      for (let i = 0; i < rawChildren.length && childAnims.length < 6; i++) {
        const ch = rawChildren[i];
        if (!ch || !ch.isConnected || ch.hidden || typeof ch.animate !== 'function') continue;
        if (
          typeof o.revealChildren !== 'string' &&
          ch.classList &&
          (ch.classList.contains('gl-sw') || ch.classList.contains('gl-rw'))
        ) {
          continue;
        }
        try {
          childAnims.push(
            ch.animate(
              [
                { opacity: 1, transform: 'translate3d(0,0,0)' },
                { opacity: 0, transform: 'translate3d(0,-4px,0)' }
              ],
              { duration: childDur, easing: closeEase, fill: 'both' }
            )
          );
        } catch (_) {}
      }
    }

    const rec = { anim, clipAnim, sibAnims, childAnims, state: 'closing', token, floatRaf: 0, tag: perfTag, gridTimer: 0, gridCleanup: null };
    el._piqDisc = rec;
    anim.onfinish = () => {
      if (!el._piqDisc || el._piqDisc.token !== token) return;
      el.hidden = true;
      cancelAll(rec);
      clearDiscStyles(el);
      el.dataset.motionState = 'closed';
      el._piqDisc = { anim: null, clipAnim: null, sibAnims: [], childAnims: [], state: 'closed', token, floatRaf: 0, tag: '', gridTimer: 0, gridCleanup: null };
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

      const durOpen = clampOpenDur(o.durOpen, isShell ? 680 : 720);
      if (reduced() || typeof backdrop.animate !== 'function') {
        backdrop.dataset.motionState = 'open';
        backdrop._piqModal = { animBg: null, animPanel: null, state: 'open', token };
        if (typeof o.onOpen === 'function') o.onOpen(backdrop, panel);
        return;
      }

      const bgDur = Math.min(isShell ? 560 : 600, durOpen);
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
                  transform: fromPanelT || 'translate3d(0,14px,0) scale(.94)'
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

    const durClose = clampCloseDur(o.durClose, isShell ? 580 : 600);
    if (reduced() || typeof backdrop.animate !== 'function' || durClose <= 50) {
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
              { opacity: 0, transform: 'translate3d(0,10px,0) scale(.96)' }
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
    MIN_OPEN_MS,
    MIN_CLOSE_MS,
    reduced,
    floatIntoView,
    disclosure,
    modal
  };
})();

if (typeof window !== 'undefined') window.PIQMotion = PIQMotion;
