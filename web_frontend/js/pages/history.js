/* ===== history.js =====
 * Memory page: calibrated time-ruler ledger, cycle cards, and rhythm waveform.
 * Respects V4-I03 (ongoing cycle per == null displays hist.inProgress, daily flow/pain still shown),
 * de-gendered labels, dynamic core.m.TODAY reading, 120Hz rAF rendering.
 */
function boot_hist(core, PG) {
  const PGID = 'hist';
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
  const mq = matchMedia('(prefers-reduced-motion:reduce)');
  let reduce = mq.matches;
  mq.addEventListener &&
    mq.addEventListener('change', e => {
      reduce = e.matches;
    });
  const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)),
    fin = v => typeof v == 'number' && isFinite(v),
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
    },
    nf = n => String(+n.toFixed(1)),
    esc = s => String(s).replace(/[&<>"]/g, c => '&#' + c.charCodeAt(0) + ';'),
    scr = y => scrollBy({ top: y, behavior: reduce ? 'auto' : 'smooth' });
  const t = (k, v) => core.i18n.t(k, v),
    plw = (n, b) => core.i18n.t(core.i18n.plural(n, b), { n }),
    dfmt = (n, o) => core.i18n.date(n, o),
    days = n => dfmt(n, { month: 'short', day: 'numeric' });
  const isMob =
    /Android|iPhone|iPad|iPod|Mobile/i.test(navigator.userAgent) ||
    !document.body.classList.contains('piq-shell');
  let ink = '255,255,255',
    bg = '0,0,0',
    dpr = 1,
    skyDpr = 1,
    SW = 0,
    SH = 0,
    now = 0,
    px = 0.5,
    py = 0.4,
    spx = 0.5,
    spy = 0.4,
    lastMove = -9,
    sv = 0,
    lsy = 0,
    waves = [],
    intro = 0,
    openI = -1,
    oa = [],
    dm = null,
    pulse = null,
    sd = 0,
    con = 0;
  let ibSolid = 'rgba(0,0,0,1)',
    lastDTag = '',
    lastDTagW = 0;
  const stampGlow = (c, x, y, r, a) => {
    PIQStarAtlas.drawGlow(c, ink, x, y, r, a);
  };
  const cacheInk = () => {
      const cs = getComputedStyle(root);
      ink = cs.getPropertyValue('--ink').trim() || '255,255,255';
      bg = cs.getPropertyValue('--bg').trim() || '0,0,0';
      ibSolid = `rgba(${bg},1)`;
      PIQStarAtlas.sync(ink);
    },
    ik = a => PIQStarAtlas.ik(ink, a),
    wave = (x, y) => reduce || waves.push({ x, y, t: now });
  dm = core.dm();
  addEventListener('pointermove', e => {
    px = e.clientX / innerWidth;
    py = e.clientY / innerHeight;
    lastMove = now;
  });

  const FL = core.m.FL || [],
    fn = v => (FL[v] ? t('cal.tier' + v) : t('hist.level', { n: v })),
    PX = 7,
    MAXC = 5;
  let R = [],
    segs = [],
    ens = [],
    enGps = [],
    hds = [],
    glass = [],
    glassMap = new Map(),
    cycGp = null,
    dataRev = 0,
    TD = 0,
    AVP = NaN,
    NC = 0,
    PMAX = 5,
    OPEN = false,
    PRED = false,
    NEXT_PRED = null,
    CAP = t('hist.rhythmNoRec'),
    PN = [],
    FM = [];
  const DUR = [],
    LAB = [],
    RIX = [],
    FLS = [],
    PAINS = [],
    COV = [];
  const main = $('#main'),
    topEl = $('#top'),
    cyc = $('#cyc');
  const io = new IntersectionObserver(es => es.forEach(e => e.isIntersecting && e.target.classList.add('in')), {
    threshold: 0.2
  });
  io.observe(cyc);
  io.observe(topEl);

  const flv = o =>
      Array.from({ length: Math.max(o.per || 0, (o.fl || []).length) }, (_, k) =>
        fin((o.fl || [])[k]) ? o.fl[k] : null
      ),
    logged = o => (o.fl || []).some(fin) || fin(o.pain),
    isOngoing = o => o.per == null;

  const lab = (o, s) => {
    if (s == 0 && (OPEN || isOngoing(o))) {
      return `<span>${t('hist.dayN', { n: TD + 1 })}${
        PRED && TD < o.segLen ? t('hist.ofSeg', { n: o.segLen }) : ''
      }</span>`;
    }
    const n = fin(o.len) ? o.len : null,
      e = s ? R[s - 1].s : n != null ? o.s + n : null,
      a = o.first ? dfmt(o.s, { month: 'short' }) : days(o.s);
    const rangeSpan = COV[s] * PX >= 120 && e != null ? `<span>${a} → ${days(e)}</span>` : '';
    const lenSpan = n != null ? `<span>${t('hist.nDayCycle', { n })}</span>` : '';
    return `${rangeSpan}${lenSpan}`;
  };

  const seg = s => {
    const o = R[s],
      top = s == 0 && (OPEN || isOngoing(o)),
      fs = flv(o).some(v => v != null),
      ongoing = isOngoing(o),
      prLabel = ongoing ? t('hist.inProgress') : PN[s] ? plw(PN[s], 'hist.periodN') : '';
    return `<div class="sg" data-s="${s}" style="height:${COV[s] * PX}px">${
      top && PRED && NEXT_PRED
        ? `<span class="nx">${t('hist.nextPeriod')} · ${days(NEXT_PRED.s)}</span>`
        : ''
    }${
      top
        ? `<div class="td" style="bottom:${Math.max(32, Math.min((TD + 0.5) * PX - 9, COV[s] * PX - 56)).toFixed(
            1
          )}px">${t('ui.today')}<small>${t('hist.todaySub', { d: days(core.m.TODAY), n: TD + 1 })}</small></div>`
        : ''
    }${
      prLabel
        ? `<div class="pr"><span>${prLabel}</span><span>${fs ? t('hist.flowDay') : t('hist.flowNone')}</span></div>`
        : ''
    }${
      (o.disruptorFlags | 0) > 0
        ? `<i class="d-flag-dot" role="img" aria-label="${esc(t('disrupt.toggle'))}" title="${esc(t('disrupt.insNote'))}"></i>`
        : ''
    }<div class="cy${top ? ' d' : ''}"></div><div class="cl">${lab(o, s)}</div></div>`;
  };

  const mv = (n, base, lk) =>
    `<span class="ms"><span class="mv"><b>${n}</b> ${plw(n, base)}</span><span class="ml">${t(lk)}</span></span>`;
  const mvText = (txt, lk) =>
    `<span class="ms"><span class="mv"><b>${esc(txt)}</b></span><span class="ml">${t(lk)}</span></span>`;

  const ent = (o, i) => {
    const ongoing = isOngoing(o);
    const ms =
      [
        ongoing ? mvText(t('hist.inProgress'), 'hist.wPeriod') : PN[i] ? mv(PN[i], 'ui.dayW', 'hist.wPeriod') : '',
        i == 0 && (OPEN || ongoing)
          ? mv(TD + 1, 'ui.dayW', 'hist.wSoFar')
          : fin(o.len)
            ? mv(o.len, 'ui.dayW', 'hist.wCycLen')
            : ''
      ].join('') || mv(1, 'ui.recordW', 'hist.wLogged');
    return `<article class="en" data-i="${i}"><button class="hd" aria-expanded="false" aria-controls="d${i}"><span class="eb" data-now-lbl="${esc(' · ' + t('hist.nowTag'))}">${esc(
      o.eb
    )}</span><span class="dn" role="img" aria-label="${esc(o.eb)}">${[...String(o.dn)]
      .map((c, j) => `<i style="--k:${j}">${esc(c)}</i>`)
      .join('')}</span>
<span class="row">${ms}<span class="pl"></span></span><span class="ul"></span></button>
<div class="dt" id="d${i}"><div class="gp glass"><div class="gi"></div></div></div></article>`;
  };

  function entDetailHtml(o, i) {
    const ongoing = isOngoing(o),
      F = PN[i] || ongoing || logged(o) ? flv(o) : [],
      lg = F.filter(v => v != null),
      mx = lg.length ? Math.max(...lg) : null,
      pk = F.map((v, k) => (mx != null && v == mx ? k + 1 : 0)).filter(Boolean),
      LV = Math.min(10, FM[i]),
      rng = pk.length > 1 ? (pk[pk.length - 1] - pk[0] == pk.length - 1 ? pk[0] + '–' + pk[pk.length - 1] : pk.join(', ')) : pk[0],
      nil = s => `<div class="mut x-nil">${s}</div>`,
      n = fin(o.len) ? o.len : null,
      end = i ? R[i - 1].s : OPEN || ongoing || n == null ? null : o.s + n;
    let k = 0;
    const ln = h => `<div class="ln" style="--k:${k++}">${h}</div>`;
    const bars = F.length
      ? `<div class="bars" role="img" aria-label="${esc(
          t('hist.barsAria', {
            list: F.map((v, j) => `${t('hist.barDay', { n: j + 1 })} ${v == null ? t('hist.barNone') : fn(v)}`).join(', ')
          })
        )}" style="--n:${F.length}">${F.map(
          (v, j) =>
            `<div class="b${v == null ? ' x-gap' : ''}${pk.includes(j + 1) ? ' x-pk' : ''}" style="--k:${j}"><i${
              v == null ? '' : ` style="height:${Math.max(2, (v / LV) * 44) | 0}px"`
            }></i><small>${j + 1}</small></div>`
        ).join('')}</div>`
      : '';
    const head = o.first
        ? ln(
            `<div class="eb">${t('hist.firstRec')}</div><div class="md">${t('hist.whereBegins')}</div><div class="mut">${
              end == null
                ? t('hist.stillOpen')
                : n != null
                  ? t('hist.closedOn', { d: days(end), n: plw(n, 'ui.day') })
                  : t('hist.closedOnNoLen', { d: days(end) })
            }</div>`
          )
        : '',
      fb = ln(
        mx == null
          ? `<div class="eb">${t('hist.flow')}</div>${nil(t('hist.notRecorded'))}${bars}`
          : `<div class="eb">${t('hist.peakOn', { rng })}${
              lg.length < F.length ? t('hist.daysLogged', { a: lg.length, b: F.length }) : ''
            }</div><span class="fv">${esc(fn(mx))}</span><span class="dr">${Array.from(
              { length: LV },
              (_, j) => `<i${j < mx ? ' class="f"' : ''}></i>`
            ).join('')}</span>${bars}`
      ),
      pn = fin(o.pain) ? clamp(Math.round(o.pain), 0, 10) : null,
      pb = ln(
        `<div class="eb">${t('hist.painLvl')}</div>${
          pn == null
            ? nil(t('hist.notRecorded'))
            : `<div class="pn"><b>${pn}</b><small> / 10</small></div><div class="t10">${Array.from(
                { length: 10 },
                (_, j) => `<i style="--k:${j}"${j < pn ? ' class="f"' : ''}></i>`
              ).join('')}</div>`
        }`
      ),
      mb = ln(`<div class="eb">${t('hist.mood')}</div>${o.mood ? `<div class="md">${esc(o.mood)}</div>` : nil(t('hist.notRecorded'))}`),
      sy = ln(
        `<div class="eb">${t('hist.symptoms')}</div>${
          (o.sym || []).length
            ? `<div class="sy">${o.sym
                .map((w, j) => {
                  const lbl = core.i18n.has('mood.tag.' + w) ? t('mood.tag.' + w) : w;
                  return `${j ? '<i>·</i>' : ''}<span class="w" style="--k:${j}">${esc(lbl)}</span>`;
                })
                .join('')}</div>`
            : nil(t('hist.noneLogged'))
        }${
          (o.disruptorFlags | 0) > 0
            ? `<div class="d-flag-note">${esc(
                [
                  [1, 'disrupt.illness'],
                  [2, 'disrupt.hormonal'],
                  [4, 'disrupt.travel'],
                  [8, 'disrupt.stress'],
                  [16, 'disrupt.medication']
                ]
                  .filter(pair => ((o.disruptorFlags | 0) & pair[0]) !== 0)
                  .map(pair => t(pair[1]))
                  .join(' · ')
              )}</div>`
            : ''
        }`
      );
    return `${head}${fb}${pb}${mb}${sy}`;
  }

  function hydrateEntryDetail(i) {
    const en = ens[i];
    if (!en || en._hyd === dataRev || !R[i]) return;
    const gi = en.querySelector('.gi');
    if (gi) gi.innerHTML = entDetailHtml(R[i], i);
    en._hyd = dataRev;
  }

  const emptyHTML = () =>
    `<div class="x-empty"><div class="eb">${t('hist.eb1')}</div><b>0</b><h2>${t('hist.eh2')}</h2><p>${t('hist.ep')}</p></div>`;

  function buildList() {
    const prev = new Set(R.map(o => o.s));
    R = core.hist() || [];
    R.forEach(o => {
      o.eb = o.first
        ? dfmt(o.s, { month: 'short', year: 'numeric' })
        : dfmt(o.s, { month: 'short', day: 'numeric', year: 'numeric' }) + ' · ' + dfmt(o.s, { weekday: 'short' });
      o.dn = o.first ? dfmt(o.s, { month: 'short' }) : String(core.m.dOf(o.s).getUTCDate());
    });
    if (!R.length) {
      segs = [];
      ens = [];
      hds = [];
      glass = [];
      oa = [];
      NC = 0;
      PMAX = 5;
      AVP = NaN;
      CAP = t('hist.rhythmNoRec');
      DUR.length = LAB.length = RIX.length = FLS.length = PAINS.length = 0;
      openI = -1;
      $('#list').innerHTML = emptyHTML();
      io.observe(PG.querySelector('.x-empty'));
      $('.cv').textContent = CAP;
      $('#hsubt').textContent = t('hist.sub0');
      $('#cs').setAttribute('aria-label', CAP);
      cycUI();
      return prev;
    }
    const st = core.stats() || {},
      sg = core.m.seg;
    OPEN = R[0].len == null;
    TD = Math.max(0, core.m.TODAY - R[0].s);
    NEXT_PRED = OPEN && sg && Array.isArray(sg.pred) ? sg.pred.find(w => w.s > core.m.TODAY) || null : null;
    PRED = !!NEXT_PRED;
    COV.length = 0;
    R.forEach((o, i) =>
      COV.push(
        Math.max(
          1,
          Math.round(
            i == 0 && OPEN
              ? PRED
                ? Math.max(o.segLen, TD + 1)
                : TD + 1
              : fin(o.segLen) && o.segLen > 0
                ? o.segLen
                : fin(o.len)
                  ? o.len
                  : 1
          )
        )
      )
    );
    PN = R.map(o => (o.per == null ? 0 : o.first && !logged(o) ? 0 : Math.max(0, Math.round(o.per) || 0)));
    FM = R.map(o => Math.max(4, ...(o.fl || []).filter(fin)));
    const DAILY = core.m.DAILY || {},
      LVOF = core.m.lvOf || [0, 1, 3, 6, 9];
    DUR.length = LAB.length = RIX.length = FLS.length = PAINS.length = 0;
    R.forEach((o, i) => {
      const dur = o.per != null ? PN[i] : (o.fl || []).length;
      if (dur > 0 && DUR.length < MAXC) {
        const fl = [],
          pa = [];
        for (let k = 0; k < dur; k++) {
          const g = DAILY[o.s + k];
          fl.push(
            g && fin(g.flow_level)
              ? clamp(g.flow_level, 1, 10)
              : fin((o.fl || [])[k])
                ? clamp(LVOF[o.fl[k]] || o.fl[k] * 2.2, 1, 10)
                : null
          );
          pa.push(
            g && g.pain_present ? (fin(g.pain_level) && g.pain_level > 0 ? clamp(g.pain_level, 1, 10) : 1) : 0
          );
        }
        DUR.push(dur);
        LAB.push(days(o.s));
        RIX.push(i);
        FLS.push(fl);
        PAINS.push(pa);
      }
    });
    NC = DUR.length;
    PMAX = NC ? Math.max(5, ...DUR) : 5;
    const closedDur = DUR.filter((_, idx) => R[RIX[idx]] && R[RIX[idx]].per != null);
    AVP = fin(st.avgPer) && st.avgPer > 0 ? st.avgPer : closedDur.length ? closedDur.reduce((a, b) => a + b, 0) / closedDur.length : NaN;
    oa = R.map(() => 0);
    $('#list').innerHTML = R.map((o, i) => seg(i) + ent(o, i)).join('');
    segs = $$('.sg');
    ens = $$('.en');
    enGps = ens.map(e => e.querySelector('.gp'));
    segs.forEach((e, s) => e.style.setProperty('--x-r', s * 2 + 1));
    ens.forEach((e, s) => e.style.setProperty('--x-r', s * 2 + 1));
    hds = $$('.hd');
    glass = $$('.glass');
    cycGp = PG.querySelector('#cyp .gp');
    dataRev++;
    hds.forEach((h, i) => (h.onclick = () => { hydrateEntryDetail(i); toggle(i); }));
    ens.forEach(e => io.observe(e));
    const mn = NC ? Math.min(...DUR) : 0,
      mx = NC ? Math.max(...DUR) : 0;
    CAP = NC
      ? t('hist.rhythmCap', {
          p: plw(NC, 'hist.wPeriodCnt'),
          r: mn == mx ? plw(mn, 'ui.day') + (NC > 1 ? t('hist.each') : '') : t('hist.daysRange', { a: mn, b: mx })
        })
      : t('hist.rhythmNoRec');
    $('.cv').textContent = CAP;
    $('#cs').setAttribute(
      'aria-label',
      NC ? t('hist.rhythmAria', { n: NC, list: DUR.map((n, r) => `${LAB[r]}, ${plw(n, 'ui.day')}`).join('; ') }) : CAP
    );
    const since = dfmt(R[R.length - 1].s, { month: 'long', year: 'numeric' });
    $('#hsubt').textContent = t('hist.sub', { r: plw(R.length, 'ui.record'), d: since });
    cycUI();
    return prev;
  }

  const sampleBezier = (x1, y1, x2, y2, u) => {
    if (u <= 0) return 0;
    if (u >= 1) return 1;
    const ax = 3 * x1 - 3 * x2 + 1,
      bx = 3 * x2 - 6 * x1,
      cx = 3 * x1,
      ay = 3 * y1 - 3 * y2 + 1,
      by = 3 * y2 - 6 * y1,
      cy = 3 * y1;
    let s = u;
    for (let k = 0; k < 5; k++) {
      const x = ((ax * s + bx) * s + cx) * s - u,
        dx = (3 * ax * s + 2 * bx) * s + cx;
      if (Math.abs(x) < 1e-5 || Math.abs(dx) < 1e-6) break;
      s = clamp(s - x / dx, 0, 1);
    }
    return ((ay * s + by) * s + cy) * s;
  };

  const histFlip = {
    active: false,
    fromIdx: -1,
    dy: 0,
    segDy: [],
    enDy: [],
    startTs: 0,
    startSY: 0,
    dur: 760,
    closing: false,
    anims: [],
    token: 0,
    scrollT: 0
  };

  function cancelHistFlip(finalizeClose = true) {
    histFlip.token++;
    if (histFlip.scrollT) {
      clearTimeout(histFlip.scrollT);
      histFlip.scrollT = 0;
    }
    if (finalizeClose && histFlip.closing && histFlip.fromIdx >= 0 && ens[histFlip.fromIdx]) {
      ens[histFlip.fromIdx].classList.remove('open');
    }
    for (let k = 0; k < histFlip.anims.length; k++) {
      const a = histFlip.anims[k];
      if (!a) continue;
      try {
        a.onfinish = null;
        a.oncancel = null;
        a.cancel();
      } catch (_) {}
    }
    histFlip.anims.length = 0;
    histFlip.segDy.length = 0;
    histFlip.enDy.length = 0;
    histFlip.active = false;
    histFlip.closing = false;
    histFlip.fromIdx = -1;
  }

  function flipMetrics() {
    if (!histFlip.active) return null;
    const u = clamp((performance.now() - histFlip.startTs) / histFlip.dur, 0, 1);
    const e = histFlip.closing ? sampleBezier(0.22, 0.72, 0.24, 1, u) : sampleBezier(0.18, 0.92, 0.26, 1, u);
    const syOff = -(scrollY - histFlip.startSY);
    return { e, syOff };
  }
  const segFlipY = (fm, s) => {
    if (!fm) return 0;
    if (histFlip.closing) return fm.syOff + (s > histFlip.fromIdx ? histFlip.dy * fm.e : 0);
    return fm.syOff - (histFlip.segDy[s] || 0) * (1 - fm.e);
  };
  const enFlipY = (fm, i) => {
    if (!fm) return 0;
    if (histFlip.closing) return fm.syOff + (i > histFlip.fromIdx ? histFlip.dy * fm.e : 0);
    return fm.syOff - (histFlip.enDy[i] || 0) * (1 - fm.e);
  };

  function toggle(i) {
    if (document.body.classList.contains('piq-shell')) {
      const open = openI != i;
      openI = open ? i : -1;
      rectDirty = true;
      rectUntil = now + (reduce ? 0.05 : 1.35);
      ens.forEach((e, k) => {
        const on = open && k == i;
        e.classList.toggle('open', on);
        hds[k].setAttribute('aria-expanded', on);
        segs[k].classList.toggle('flow', on && (PN[k] > 0 || isOngoing(R[k])));
      });
      const r = ens[i].getBoundingClientRect(),
        mr = main.getBoundingClientRect();
      wave(mr.left + 26, r.top + 8);
      core.buzz(open ? 12 : 6);
      if (open) {
        setTimeout(() => {
          const b = ens[i].getBoundingClientRect().bottom;
          if (b > innerHeight - 120) scr(b - innerHeight + 140);
        }, reduce ? 0 : 960);
      }
      return;
    }

    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
    const prevIdx = openI;
    const open = prevIdx !== i;
    cancelHistFlip(true);

    if (reduce || typeof Element.prototype.animate !== 'function') {
      openI = open ? i : -1;
      ens.forEach((e, k) => {
        const on = open && k == i;
        e.classList.toggle('open', on);
        hds[k].setAttribute('aria-expanded', on);
        segs[k].classList.toggle('flow', on && (PN[k] > 0 || isOngoing(R[k])));
      });
      syncRects();
      const r = enRects[i] || ens[i].getBoundingClientRect(),
        mr = mainRect || main.getBoundingClientRect();
      wave(mr.left + 26, r.top + 8);
      core.buzz(open ? 12 : 6);
      if (open && r.bottom > innerHeight - 120) scr(r.bottom - innerHeight + 140);
      if (perf && perf.endExpand) perf.endExpand('hist-en');
      return;
    }

    const tok = ++histFlip.token;
    if (open) {
      const oldSegTop = new Array(segs.length);
      const oldEnTop = new Array(ens.length);
      for (let k = 0; k < segs.length; k++) {
        const r = segs[k].getBoundingClientRect();
        if (r.bottom > -200 && r.top < SH + 600) oldSegTop[k] = r.top;
      }
      for (let k = 0; k < ens.length; k++) {
        const r = ens[k].getBoundingClientRect();
        if (r.bottom > -200 && r.top < SH + 600) oldEnTop[k] = r.top;
      }
      const oldCycR = cyc ? cyc.getBoundingClientRect() : null;
      const oldCycTop = oldCycR && oldCycR.bottom > -200 && oldCycR.top < SH + 600 ? oldCycR.top : null;

      if (core.glassLightPrime && enGps[i]) core.glassLightPrime(enGps[i]);
      if (perf && perf.beginExpand) perf.beginExpand('hist-en', 820);

      openI = i;
      ens.forEach((e, k) => {
        const on = k === i;
        e.classList.toggle('open', on);
        hds[k].setAttribute('aria-expanded', on);
        segs[k].classList.toggle('flow', on && (PN[k] > 0 || isOngoing(R[k])));
      });

      syncRects();
      const newCycR = cyc ? cyc.getBoundingClientRect() : null;
      rectDirty = false;
      rectUntil = 0;

      const EASE_OUT = 'cubic-bezier(.18,.92,.26,1)';
      const dur = 760;
      const segDy = new Array(segs.length).fill(0);
      const enDy = new Array(ens.length).fill(0);
      const anims = [];

      for (let k = 0; k < segs.length; k++) {
        const nr = segRects[k];
        if (oldSegTop[k] == null || !nr) continue;
        const dy = nr.top - oldSegTop[k];
        if (Math.abs(dy) > 0.5) {
          segDy[k] = dy;
          anims.push(
            segs[k].animate(
              [{ translate: '0 ' + (-dy).toFixed(1) + 'px' }, { translate: '0 0px' }],
              { duration: dur, easing: EASE_OUT, fill: 'both' }
            )
          );
        }
      }
      for (let k = 0; k < ens.length; k++) {
        const nr = enRects[k];
        if (oldEnTop[k] == null || !nr) continue;
        const dy = nr.top - oldEnTop[k];
        if (Math.abs(dy) > 0.5) {
          enDy[k] = dy;
          anims.push(
            ens[k].animate(
              [{ translate: '0 ' + (-dy).toFixed(1) + 'px' }, { translate: '0 0px' }],
              { duration: dur, easing: EASE_OUT, fill: 'both' }
            )
          );
        }
      }
      if (cyc && oldCycTop != null && newCycR) {
        const dy = newCycR.top - oldCycTop;
        if (Math.abs(dy) > 0.5) {
          anims.push(
            cyc.animate(
              [{ translate: '0 ' + (-dy).toFixed(1) + 'px' }, { translate: '0 0px' }],
              { duration: dur, easing: EASE_OUT, fill: 'both' }
            )
          );
        }
      }

      let mainAnim = null;
      if (enGps[i]) {
        const gpBr = getComputedStyle(enGps[i]).borderRadius || '28px';
        mainAnim = enGps[i].animate(
          [
            {
              offset: 0,
              clipPath: 'inset(0 0 100% 0 round ' + gpBr + ')',
              opacity: 0,
              transform: 'translate3d(0,-10px,0) scale(.978)'
            },
            { offset: 0.24, opacity: 0.48 },
            { offset: 0.72, opacity: 1 },
            {
              offset: 1,
              clipPath: 'inset(0 0 0% 0 round ' + gpBr + ')',
              opacity: 1,
              transform: 'translate3d(0,0,0) scale(1)'
            }
          ],
          { duration: dur, easing: EASE_OUT, fill: 'both' }
        );
        anims.push(mainAnim);
      } else if (anims.length) {
        mainAnim = anims[0];
      }

      histFlip.active = true;
      histFlip.closing = false;
      histFlip.fromIdx = i;
      histFlip.dy = enDy[i + 1] || 0;
      histFlip.segDy = segDy;
      histFlip.enDy = enDy;
      histFlip.startTs = performance.now();
      histFlip.startSY = scrollY;
      histFlip.dur = dur;
      histFlip.anims = anims;

      const mr = mainRect || main.getBoundingClientRect();
      const er = enRects[i];
      if (er) wave(mr.left + 26, er.top + 8);
      core.buzz(12);

      histFlip.scrollT = setTimeout(() => {
        histFlip.scrollT = 0;
        if (tok !== histFlip.token || openI !== i) return;
        const b = ens[i].getBoundingClientRect().bottom;
        if (b > innerHeight - 120) scr(b - innerHeight + 140);
      }, 240);

      const finishOpen = () => {
        if (tok !== histFlip.token) return;
        cancelHistFlip(false);
        syncRects();
        if (perf && perf.endExpand) perf.endExpand('hist-en');
      };
      if (mainAnim) mainAnim.onfinish = finishOpen;
      else finishOpen();
      return;
    }

    syncRects();
    const dtEl = ens[i].querySelector('.dt');
    const dtH = dtEl ? dtEl.getBoundingClientRect().height : 0;
    const gpH = enGps[i] ? enGps[i].getBoundingClientRect().height : 0;
    const dtCs = dtEl ? getComputedStyle(dtEl) : null;
    const dtMt = dtCs ? parseFloat(dtCs.marginTop) || 0 : 0;
    const dtMb = dtCs ? parseFloat(dtCs.marginBottom) || 0 : 0;
    const closeDy = (dtH > 0 ? dtH : gpH) + dtMt + dtMb;

    openI = -1;
    hds[i].setAttribute('aria-expanded', 'false');
    segs[i].classList.remove('flow');
    if (perf && perf.clearOcclusion) perf.clearOcclusion('hist');

    if (closeDy <= 0.5 || !core.isCur(PGID)) {
      ens[i].classList.remove('open');
      syncRects();
      core.buzz(6);
      if (perf && perf.endExpand) perf.endExpand('hist-en');
      return;
    }

    if (perf && perf.beginExpand) perf.beginExpand('hist-en', 700);
    rectDirty = false;
    rectUntil = 0;

    const EASE_IN = 'cubic-bezier(.22,.72,.24,1)';
    const dur = 640;
    const anims = [];

    let mainAnim = null;
    if (enGps[i]) {
      const gpBr = getComputedStyle(enGps[i]).borderRadius || '28px';
      mainAnim = enGps[i].animate(
        [
          { offset: 0, clipPath: 'inset(0 0 0% 0 round ' + gpBr + ')', opacity: 1, transform: 'translate3d(0,0,0) scale(1)' },
          { offset: 0.62, opacity: 0.14 },
          { offset: 1, clipPath: 'inset(0 0 100% 0 round ' + gpBr + ')', opacity: 0, transform: 'translate3d(0,-8px,0) scale(.98)' }
        ],
        { duration: dur, easing: EASE_IN, fill: 'both' }
      );
      anims.push(mainAnim);
    }

    const sibEnd = SH + 600 + closeDy;
    for (let k = i + 1; k < segs.length; k++) {
      const r = segRects[k];
      if (r && r.bottom > -200 && r.top < sibEnd) {
        anims.push(
          segs[k].animate(
            [{ translate: '0 0px' }, { translate: '0 ' + (-closeDy).toFixed(1) + 'px' }],
            { duration: dur, easing: EASE_IN, fill: 'both' }
          )
        );
      }
    }
    for (let k = i + 1; k < ens.length; k++) {
      const r = enRects[k];
      if (r && r.bottom > -200 && r.top < sibEnd) {
        anims.push(
          ens[k].animate(
            [{ translate: '0 0px' }, { translate: '0 ' + (-closeDy).toFixed(1) + 'px' }],
            { duration: dur, easing: EASE_IN, fill: 'both' }
          )
        );
      }
    }
    if (cyc) {
      const cr = cyc.getBoundingClientRect();
      if (cr.bottom > -200 && cr.top < sibEnd) {
        anims.push(
          cyc.animate(
            [{ translate: '0 0px' }, { translate: '0 ' + (-closeDy).toFixed(1) + 'px' }],
            { duration: dur, easing: EASE_IN, fill: 'both' }
          )
        );
      }
    }
    if (!mainAnim && anims.length) mainAnim = anims[0];

    histFlip.active = true;
    histFlip.closing = true;
    histFlip.fromIdx = i;
    histFlip.dy = -closeDy;
    histFlip.startTs = performance.now();
    histFlip.startSY = scrollY;
    histFlip.dur = dur;
    histFlip.anims = anims;

    const mr = mainRect || main.getBoundingClientRect();
    const er = enRects[i];
    if (er) wave(mr.left + 26, er.top + 8);
    core.buzz(6);

    const finishClose = () => {
      if (tok !== histFlip.token) return;
      ens[i].classList.remove('open');
      cancelHistFlip(false);
      syncRects();
      if (perf && perf.endExpand) perf.endExpand('hist-en');
    };
    if (mainAnim) mainAnim.onfinish = finishClose;
    else finishClose();
  }

  const sky = $('#sky'),
    sc = sky.getContext('2d'),
    S = Array.from({ length: 230 }, (_, i) => ({
      x: rnd(i, 1),
      y: rnd(i, 2),
      z: 0.15 + rnd(i, 3) * 0.85,
      p: rnd(i, 4) * 6.28,
      k: rnd(i, 5) > 0.93
    }));
  let rectDirty = true,
    rectUntil = 0,
    lastRectSync = -9,
    mainRect = null,
    segRects = [],
    enRects = [],
    glassRects = [],
    ciRect = null,
    csRect = null;
  const pgi = PG.querySelector('.pgi');
  let pgiOx = 0,
    pgiOy = 0;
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
    const need = is3d ? 16 : 6;
    const iSy = is3d ? 5 : 3,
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
  function prepareEnter() {
    syncRects();
    rectDirty = false;
    rectUntil = 0;
    if (pgi) {
      const r = pgi.getBoundingClientRect();
      const to = getComputedStyle(pgi).transformOrigin || '';
      const spIdx = to.indexOf(' ');
      const ox = spIdx >= 0 ? parseFloat(to.slice(0, spIdx)) : parseFloat(to);
      const oy = spIdx >= 0 ? parseFloat(to.slice(spIdx + 1)) : NaN;
      pgiOx = r.left + (isFinite(ox) ? ox : 0);
      pgiOy = r.top + (isFinite(oy) ? oy : 0);
    } else {
      pgiOx = 0;
      pgiOy = 0;
    }
  }
  const cpRect = r =>
      r ? { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height } : null,
    shiftRect = (r, dy) => {
      if (r) {
        r.top += dy;
        r.bottom += dy;
      }
    };
  function syncHistOcclusion() {
    if (typeof PIQPerf === 'undefined') return;
    const occEl = openI >= 0 ? enGps[openI] : cOpen ? cycGp : null,
      or = occEl ? glassMap.get(occEl) : null;
    if (or && or.width > 16 && or.height > 16) PIQPerf.setOcclusion('hist', or.left, or.top, or.right, or.bottom);
    else PIQPerf.clearOcclusion('hist');
  }
  function syncRects() {
    mainRect = cpRect(main.getBoundingClientRect());
    segRects = segs.map(el => cpRect(el.getBoundingClientRect()));
    enRects = ens.map(el => cpRect(el.getBoundingClientRect()));
    glassMap.clear();
    glassRects = glass.map(el => {
      const r = cpRect(el.getBoundingClientRect());
      glassMap.set(el, r);
      return { el, r };
    });
    ciRect = cpRect(ci.getBoundingClientRect());
    csRect = cpRect(cs.getBoundingClientRect());
    syncHistOcclusion();
    lastRectSync = now;
    rectDirty = false;
  }
  $('#list').addEventListener('transitionend', e => {
    if (e.target && (e.target.classList.contains('dt') || e.target.classList.contains('gp'))) {
      rectDirty = true;
      rectUntil = 0;
    }
  });
  const size = () => {
    dpr = Math.min(devicePixelRatio || 1, 2);
    skyDpr = isMob ? 1 : dpr;
    SW = innerWidth;
    SH = innerHeight;
    const sw = Math.round(SW * skyDpr),
      sh = Math.round(SH * skyDpr);
    if (typeof PIQPerf !== 'undefined' && PIQPerf.resizeCanvas) PIQPerf.resizeCanvas(sky, sw, sh);
    else if (sky.width !== sw || sky.height !== sh) {
      sky.width = sw;
      sky.height = sh;
    }
    sizeC();
    rectDirty = true;
  };

  function drawSky(t) {
    sc.setTransform(skyDpr, 0, 0, skyDpr, 0, 0);
    sc.clearRect(0, 0, SW, SH);
    sc.lineCap = 'round';
    const sl = reduce ? 0 : clamp(Math.abs(sv) * 0.04, 0, 80),
      tw = reduce ? 0 : t,
      sy = reduce ? 0 : scrollY,
      perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null,
      trans = !!(perf && ((perf.isTransitioning && perf.isTransitioning()) || (perf.isExpanding && perf.isExpanding()))),
      occ = !trans && perf ? perf.getOcclusion('hist') : null,
      nWaves = trans ? 0 : waves.length;
    PIQStarAtlas.sync(ink);
    for (let si = 0; si < S.length; si++) {
      const s = S[si];
      const x = s.x * SW - (spx - 0.5) * 26 * s.z,
        y = (((s.y * SH - sy * (0.05 + 0.22 * s.z)) % SH) + SH) % SH - (spy - 0.5) * 26 * s.z;
      let a = (0.2 + 0.7 * s.z) * (0.55 + 0.45 * Math.sin(tw * (0.6 + s.z) + s.p)),
        b = 0;
      if (trans || (occ && perf.isOccluded(occ, x, y, 6))) {
        const sz = s.k ? 2.2 + 1.8 * s.z : 0.8 + s.z * 1.4;
        sc.fillStyle = ik(a * 0.85);
        sc.fillRect(x - sz * 0.5, y - sz * 0.5, sz, sz);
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
        sc.lineTo(x, y + Math.sign(sv) * l);
        sc.stroke();
      } else if (s.k) {
        PIQStarAtlas.drawFlareFast(sc, x, y, 2.4 + 3.6 * s.z + b, a);
      } else {
        PIQStarAtlas.drawDotFast(sc, x, y, 0.4 + s.z * 1.1 + b * 0.5, a);
      }
    }
    sc.globalAlpha = 1;
    if (!trans) {
      for (let wi = 0; wi < waves.length; wi++) {
        const w = waves[wi],
          age = t - w.t;
        sc.strokeStyle = ik(0.22 * (1 - age / 1.5));
        sc.lineWidth = 1;
        sc.beginPath();
        sc.arc(w.x, w.y, age * 430, 0, 7);
        sc.stroke();
      }
    }
    let wWrite = 0;
    for (let wi = 0; wi < waves.length; wi++) {
      if (t - waves[wi].t < 1.5) waves[wWrite++] = waves[wi];
    }
    waves.length = wWrite;
  }

  function drawRuler(t, enterM) {
    if (!segs.length || !mainRect || !segRects.length || !segRects[0] || !enRects.length || !enRects[enRects.length - 1]) return;
    if (document.body.classList.contains('piq-shell') && innerWidth >= 720) return;
    if (enterM) {
      sc.save();
      sc.translate(pgiOx + enterM.tx, pgiOy + enterM.ty);
      sc.scale(enterM.sx, enterM.sy);
      sc.translate(-pgiOx, -pgiOy);
    }
    try {
      const fm = flipMetrics(),
      X0 = Math.round(mainRect.left + 26),
      fy = SH * 0.42,
      H = PX,
      snap = v => Math.round(v * skyDpr) / skyDpr + 0.5 / skyDpr;
    const a = segRects[0].top + segFlipY(fm, 0),
      e3 = enRects[enRects.length - 1].top + enFlipY(fm, enRects.length - 1) + 8,
      g = sc.createLinearGradient(0, a, 0, e3);
    g.addColorStop(0, ik(0.05));
    g.addColorStop(0.15, ik(0.3));
    g.addColorStop(0.85, ik(0.3));
    g.addColorStop(1, ik(0.05));
    sc.strokeStyle = g;
    sc.lineWidth = 0.8;
    sc.beginPath();
    sc.moveTo(snap(X0), Math.max(a, -10));
    sc.lineTo(snap(X0), Math.min(e3, SH + 10));
    sc.stroke();
    const bm = sc.createLinearGradient(X0 - 12, 0, X0 + 170, 0);
    bm.addColorStop(0, ik(0.45));
    bm.addColorStop(1, ik(0));
    sc.fillStyle = bm;
    sc.fillRect(X0 - 12, snap(fy), 182, 1);
    sc.font = core.canvasFont(600, 9.5, 'Inter,system-ui,sans-serif');
    sc.textBaseline = 'middle';
    sc.textAlign = 'left';
    segs.forEach((el, s) => {
      const r = segRects[s];
      if (!r) return;
      const sOff = segFlipY(fm, s),
        rTop = r.top + sOff,
        rBottom = r.bottom + sOff;
      if (rBottom < -20 || rTop > SH + 20) return;
      const o = R[s],
        F = o.fl || [],
        SLs = COV[s],
        pSpan = isOngoing(o) ? F.length : PN[s];
      for (let j = 0; j < SLs; j++) {
        const y0 = rBottom - (j + 0.5) * H;
        if (y0 < -14 || y0 > SH + 14) continue;
        const e = clamp(intro * 2.4 - j / SLs - s * 0.1),
          gs = gauss(y0 - fy, 120),
          future = s == 0 && OPEN && j > TD,
          per = j < pSpan,
          wk = j % 7 == 0 && j > 0,
          fv = per && fin(F[j]),
          gap = per && !fv;
        let pb = 0;
        if (pulse && pulse.s == s) pb = gauss(j - (t - pulse.t) * 20, 2.2);
        if (con > 0.02) pb = Math.max(pb, con * gauss(j - (sd - 1), 1));
        let len = per ? 20 + (fv ? (oa[s] * F[j]) / FM[s] * 34 : 0) : wk ? 14 : 8;
        len = (len + 11 * gs + 17 * pb) * e;
        const y = snap(y0);
        if (future) {
          sc.fillStyle = ik(0.25 * e + 0.3 * gs);
          sc.fillRect(X0 + 2, y, 3, 1);
          continue;
        }
        sc.strokeStyle = ik(((per ? (gap ? 0.45 : 0.8) : wk ? 0.4 : 0.22) + 0.55 * Math.max(gs, pb) + 0.2 * oa[s] * per) * e);
        sc.lineWidth = per ? 1.8 : 0.8;
        if (gap) sc.setLineDash([2, 3]);
        sc.beginPath();
        sc.moveTo(X0, y);
        sc.lineTo(X0 + len, y);
        sc.stroke();
        if (gap) sc.setLineDash([]);
        if (wk && !o.first && e > 0.9) {
          sc.fillStyle = ik(0.34 + 0.6 * gs);
          sc.fillText(days(o.s + j), X0 + len + 7, y);
        }
        if (s == 0 && OPEN && j == TD) {
          const p = reduce ? 0.5 : 0.5 + 0.5 * Math.sin(t * 2.6);
          stampGlow(sc, X0, y, 34, 0.7);
          sc.fillStyle = ik(1);
          sp(sc, X0, y, 8 + 2 * p, 1);
          sc.strokeStyle = ik(0.5);
          sc.lineWidth = 0.8;
          sc.beginPath();
          sc.arc(X0, y, 13 + 3 * p, 0, 7);
          sc.stroke();
        }
      }
    });
    ens.forEach((en, i) => {
      const er = enRects[i];
      if (!er) return;
      const y = er.top + enFlipY(fm, i) + 8;
      if (y < -40 || y > SH + 40) return;
      const gs = gauss(y + 80 - fy, 160),
        o = oa[i],
        r = 5 + 4 * gs + 5 * o;
      stampGlow(sc, X0, y, 26 + 22 * o, 0.45 * gs + 0.4 * o + 0.1);
      sc.fillStyle = ik(0.55 + 0.45 * Math.max(gs, o));
      sp(sc, X0, y, r, 1);
        if (o > 0.02) {
          sc.strokeStyle = ik(0.6 * o);
          sc.lineWidth = 0.9;
          sc.beginPath();
          sc.arc(X0, y, r + 7 + 4 * o, 0, 7);
          sc.stroke();
        }
      });
    } finally {
      if (enterM) sc.restore();
    }
  }

  const ch = $('.ch'),
    ci = $('#ci'),
    cs = $('#cs'),
    cyp = $('#cyp'),
    cic = ci.getContext('2d'),
    csc = cs.getContext('2d'),
    PITCH = 46,
    RY = r => 62 + r * PITCH;
  let cOpen = 0,
    coa = 0,
    sdT = 1,
    hold = false,
    curD = -1,
    iin = 0,
    CW = 0,
    CHH = 138,
    BB = 92,
    CX0 = 46,
    dg = null;
  const home = () => (fin(AVP) ? clamp(Math.round(AVP), 1, PMAX) : 1);
  const rhythmNote = d => {
    const act = [];
    for (let r = 0; r < NC; r++) if (d <= DUR[r]) act.push(r);
    if (!act.length) return t('hist.rhythmFlowNone');
    const fls = act.map(r => FLS[r][d - 1]).filter(fin),
      flAvg = fls.length ? nf(fls.reduce((a, b) => a + b, 0) / fls.length) : null,
      pnCnt = act.filter(r => PAINS[r][d - 1] > 0).length,
      out = [];
    if (NC > 1) out.push(t('hist.rhythmActive', { a: act.length, b: NC }));
    out.push(flAvg != null ? t('hist.rhythmFlowAvg', { fl: flAvg }) : t('hist.rhythmFlowNone'));
    out.push(pnCnt > 0 ? t('hist.rhythmPain', { a: pnCnt, b: act.length }) : t('hist.rhythmNoPain'));
    return out.join(' · ');
  };

  function sizeC() {
    const w = cs.clientWidth;
    if (w > 0) CW = w;
    BB = NC ? RY(NC - 1) + 28 : 92;
    CHH = BB + 46;
    cs.style.height = CHH + 'px';
    const cwPx = Math.round(CW * dpr),
      chPx = Math.round(CHH * dpr),
      ciPx = Math.round(56 * dpr);
    if (typeof PIQPerf !== 'undefined' && PIQPerf.resizeCanvas) {
      PIQPerf.resizeCanvas(cs, cwPx, chPx);
      PIQPerf.resizeCanvas(ci, ciPx, ciPx);
    } else {
      if (cs.width !== cwPx || cs.height !== chPx) {
        cs.width = cwPx;
        cs.height = chPx;
      }
      if (ci.width !== ciPx || ci.height !== ciPx) {
        ci.width = ciPx;
        ci.height = ciPx;
      }
    }
    csc.font = core.canvasFont(700, 11, 'Inter,system-ui,sans-serif');
    CX0 = clamp(Math.ceil(Math.max(0, ...LAB.map(l => csc.measureText(l + ' ›').width))) + 10, 46, 76);
  }

  function setD(d) {
    if (d == curD) return;
    curD = d;
    $('#cd').textContent = NC ? t('hist.rhythmDay', { n: d }) : t('hist.dayNone');
    $('#cp').textContent = NC ? rhythmNote(d) : t('hist.rhythmNoRec');
    if (hold && fin(AVP) && d == Math.round(AVP)) core.buzz(8);
  }

  function cycUI() {
    dataRev++;
    $('.cyc .mut').textContent = NC ? '' : t('hist.rhythmNone');
    curD = -1;
    sdT = home();
    sizeC();
    setD(sdT);
  }

  let cycAnim = null,
    cycTok = 0,
    cycScrollT = 0;

  function cancelCycAnim() {
    if (!cycAnim) return;
    try {
      cycAnim.onfinish = null;
      cycAnim.oncancel = null;
      cycAnim.cancel();
    } catch (_) {}
    cycAnim = null;
  }

  function setCyc(on) {
    if (document.body.classList.contains('piq-shell')) {
      cOpen = on ? 1 : 0;
      rectDirty = true;
      rectUntil = now + (reduce ? 0.05 : 1.35);
      cyc.classList.toggle('open', on);
      ch.setAttribute('aria-expanded', on);
      if (on) {
        sd = 0;
        sdT = home();
        hold = false;
        sizeC();
        requestAnimationFrame(() => cOpen && sizeC());
        const r = ci.getBoundingClientRect();
        wave(r.left + 28, r.top + 28);
        core.buzz(10);
        setTimeout(() => {
          if (!cOpen) return;
          sizeC();
          const b = cyc.getBoundingClientRect().bottom;
          if (b > SH - 120) scr(b - SH + 140);
        }, reduce ? 0 : 960);
      }
      return;
    }

    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
    const wantOpen = !!on;
    const tok = ++cycTok;
    clearTimeout(cycScrollT);
    cycScrollT = 0;
    cancelCycAnim();

    cOpen = wantOpen ? 1 : 0;
    ch.setAttribute('aria-expanded', wantOpen);

    if (wantOpen) {
      if (core.glassLightPrime && cycGp) core.glassLightPrime(cycGp);
      if (perf && perf.beginExpand) perf.beginExpand('hist-cyc', 820);
      cyc.classList.add('open');
      sd = 0;
      sdT = home();
      hold = false;
      sizeC();
      syncRects();
      rectDirty = false;
      rectUntil = 0;
      const r = ciRect || ci.getBoundingClientRect();
      wave(r.left + 28, r.top + 28);
      core.buzz(10);
      cycScrollT = setTimeout(() => {
        cycScrollT = 0;
        if (tok !== cycTok || !cOpen) return;
        const b = cyc.getBoundingClientRect().bottom;
        if (b > SH - 120) scr(b - SH + 140);
      }, reduce ? 0 : 240);
      if (!reduce && cycGp && typeof cycGp.animate === 'function') {
        const cycBr = getComputedStyle(cycGp).borderRadius || '28px';
        cycAnim = cycGp.animate(
          [
            {
              offset: 0,
              clipPath: 'inset(0 0 100% 0 round ' + cycBr + ')',
              opacity: 0,
              transform: 'translate3d(0,-10px,0) scale(.978)'
            },
            { offset: 0.24, opacity: 0.48 },
            { offset: 0.72, opacity: 1 },
            {
              offset: 1,
              clipPath: 'inset(0 0 0% 0 round ' + cycBr + ')',
              opacity: 1,
              transform: 'translate3d(0,0,0) scale(1)'
            }
          ],
          { duration: 760, easing: 'cubic-bezier(.18,.92,.26,1)', fill: 'both' }
        );
        cycAnim.onfinish = () => {
          if (tok !== cycTok) return;
          cancelCycAnim();
          syncRects();
          if (perf && perf.endExpand) perf.endExpand('hist-cyc');
        };
      } else if (perf && perf.endExpand) {
        perf.endExpand('hist-cyc');
      }
    } else {
      if (perf && perf.clearOcclusion) perf.clearOcclusion('hist');
      if (cyc.classList.contains('open') && !reduce && cycGp && typeof cycGp.animate === 'function' && core.isCur(PGID)) {
        if (perf && perf.beginExpand) perf.beginExpand('hist-cyc', 700);
        const cycBr = getComputedStyle(cycGp).borderRadius || '28px';
        cycAnim = cycGp.animate(
          [
            { offset: 0, clipPath: 'inset(0 0 0% 0 round ' + cycBr + ')', opacity: 1, transform: 'translate3d(0,0,0) scale(1)' },
            { offset: 0.62, opacity: 0.14 },
            { offset: 1, clipPath: 'inset(0 0 100% 0 round ' + cycBr + ')', opacity: 0, transform: 'translate3d(0,-8px,0) scale(.98)' }
          ],
          { duration: 640, easing: 'cubic-bezier(.22,.72,.24,1)', fill: 'both' }
        );
        cycAnim.onfinish = () => {
          if (tok !== cycTok) return;
          cyc.classList.remove('open');
          cancelCycAnim();
          syncRects();
          if (perf && perf.endExpand) perf.endExpand('hist-cyc');
        };
      } else {
        cyc.classList.remove('open');
        syncRects();
        if (perf && perf.endExpand) perf.endExpand('hist-cyc');
      }
    }
  }
  ch.onclick = () => setCyc(!cOpen);
  if (cyp && cyp.addEventListener) {
    cyp.addEventListener('transitionend', e => {
      if (e.target === cyp) {
        if (cOpen) sizeC();
        rectDirty = true;
        rectUntil = 0;
      }
    });
  }
  if ('ResizeObserver' in window) {
    let _crz = 0;
    new ResizeObserver(() => {
      const w = cs.clientWidth;
      if (w > 0 && Math.abs(w - CW) > 0.5) {
        clearTimeout(_crz);
        _crz = setTimeout(sizeC, 30);
      }
    }).observe(cs);
  }

  function goto(i) {
    setCyc(false);
    const r = ens[i].getBoundingClientRect();
    scr(r.top - SH * 0.3);
    pulse = { s: i, t: now + 0.6 };
    setTimeout(() => {
      if (openI != i) toggle(i);
    }, reduce ? 0 : 880);
  }

  const cday = e => {
    const r = cs.getBoundingClientRect(),
      w = r.width || CW,
      p = (w - CX0 - 10) / PMAX;
    return p > 0 ? clamp(Math.round((e.clientX - r.left - CX0) / p + 0.5), 1, PMAX) : 1;
  };
  cs.tabIndex = 0;
  cs.addEventListener('pointerdown', e => {
    if (!NC) return;
    const r = cs.getBoundingClientRect(),
      x = e.clientX - r.left,
      y = e.clientY - r.top,
      l = Math.round((y - RY(0)) / PITCH);
    dg = { x: e.clientX, y: e.clientY, lab: x < CX0 && l >= 0 && l < NC && Math.abs(y - RY(l)) <= PITCH / 2 ? l : -1 };
    if (dg.lab < 0) {
      hold = true;
      sdT = cday(e);
      try {
        cs.setPointerCapture(e.pointerId);
      } catch (_) {}
    }
  });
  cs.addEventListener('pointermove', e => {
    if (hold) sdT = cday(e);
  });
  ['pointerup', 'pointercancel'].forEach(k =>
    cs.addEventListener(k, e => {
      hold = false;
      if (k == 'pointerup' && dg && dg.lab >= 0 && Math.hypot(e.clientX - dg.x, e.clientY - dg.y) < 8) goto(RIX[dg.lab]);
      dg = null;
    })
  );
  cs.addEventListener('keydown', e => {
    const k = e.key,
      s = { ArrowLeft: -1, ArrowDown: -1, ArrowRight: 1, ArrowUp: 1 }[k];
    if (!NC || (!s && k != 'Home' && k != 'End')) return;
    e.preventDefault();
    sdT = k == 'Home' ? 1 : k == 'End' ? PMAX : clamp(Math.round(sdT) + s, 1, PMAX);
  });

  function drawIcon(t) {
    const c = cic,
      Dm = PMAX,
      b = reduce ? Dm : ((t * 0.48) % 1.45) * Dm,
      X = d => 4 + ((d - 0.5) * 46) / Dm;
    c.setTransform(dpr, 0, 0, dpr, 0, 0);
    c.clearRect(0, 0, 56, 56);
    c.lineCap = 'round';
    if (!NC) {
      c.strokeStyle = ik(0.35 * iin);
      c.lineWidth = 1;
      c.setLineDash([2, 3]);
      c.beginPath();
      c.moveTo(4, 28);
      c.lineTo(44, 28);
      c.stroke();
      c.setLineDash([]);
      c.strokeStyle = ik(0.7 * iin);
      sp(c, 49, 28, 5, 0);
      return;
    }
    for (let r = 0; r < NC; r++) {
      const y = ((r + 1) * 56) / (NC + 1),
        D = DUR[r],
        dim = openI >= 0 && openI != RIX[r] ? 0.5 : 1;
      for (let d = 1; d <= D; d++) {
        if (d / Dm > iin * 1.25) break;
        const fv = FLS[r][d - 1],
          g = gauss(d - b, 1.8),
          h = (fin(fv) ? 4 + (fv / 10) * 7 : 3.5) + 3 * g;
        c.strokeStyle = ik(((d <= b ? 0.88 : 0.32) + 0.14 * g) * dim);
        c.lineWidth = Math.min(1.6, (46 / Dm) * 0.52);
        c.beginPath();
        c.moveTo(X(d), y - h / 2);
        c.lineTo(X(d), y + h / 2);
        c.stroke();
      }
      if (D / Dm <= iin * 1.25) {
        c.fillStyle = ik(0.9 * dim * Math.min(1, iin * 1.4));
        sp(c, X(D) + 1.5, y, 2.8 + 1.2 * gauss(D - b, 1.8), 1);
      }
    }
  }

  const csCache = document.createElement('canvas'),
    csCacheCtx = csCache.getContext('2d');
  let csCacheKey = '';

  function buildChartCache() {
    const w = CW,
      Dm = PMAX,
      p = (w - CX0 - 10) / Dm,
      X = d => CX0 + (d - 0.5) * p,
      bb = BB,
      plotTop = 34,
      mn = NC ? Math.min(...DUR) : 0,
      mx = NC ? Math.max(...DUR) : 0,
      cwPx = Math.max(1, Math.round(w * dpr)),
      chPx = Math.max(1, Math.round(CHH * dpr));
    if (typeof PIQPerf !== 'undefined' && PIQPerf.resizeCanvas) PIQPerf.resizeCanvas(csCache, cwPx, chPx);
    else if (csCache.width !== cwPx || csCache.height !== chPx) {
      csCache.width = cwPx;
      csCache.height = chPx;
    }
    const c = csCacheCtx;
    c.setTransform(dpr, 0, 0, dpr, 0, 0);
    c.clearRect(0, 0, w, CHH);
    c.lineCap = 'round';
    c.textBaseline = 'middle';
    c.font = core.canvasFont(600, 9.5, 'Inter,system-ui,sans-serif');
    if (!NC) {
      c.strokeStyle = ik(0.3);
      c.lineWidth = 1;
      c.setLineDash([2, 4]);
      c.beginPath();
      c.moveTo(CX0, 46);
      c.lineTo(w - 8, 46);
      c.stroke();
      c.setLineDash([]);
      c.textAlign = 'left';
      c.fillStyle = ik(0.45);
      try {
        c.letterSpacing = '1.2px';
      } catch (_) {}
      c.fillText(t('hist.rhythmNone'), CX0, 66);
      try {
        c.letterSpacing = '0px';
      } catch (_) {}
      return;
    }
    if (NC > 1 && mn != mx) {
      c.fillStyle = ik(0.035);
      c.fillRect(X(mn) - p / 2, plotTop, X(mx) - X(mn) + p, bb - plotTop);
    }
    if (fin(AVP) && AVP >= 0.5 && AVP <= Dm + 0.5) {
      const ax = X(clamp(AVP, 1, Dm)),
        avgText = t('hist.rhythmAvgTag', { n: nf(AVP) });
      c.strokeStyle = ik(0.3);
      c.lineWidth = 0.8;
      c.setLineDash([2, 4]);
      c.beginPath();
      c.moveTo(ax, 32);
      c.lineTo(ax, bb);
      c.stroke();
      c.setLineDash([]);
      c.textAlign = 'center';
      c.font = core.canvasFont(700, 9.5, 'Inter,system-ui,sans-serif');
      const aw = c.measureText(avgText).width,
        avgX = clamp(ax, CX0 + aw / 2 + 4, w - aw / 2 - 4);
      c.fillStyle = ik(0.62);
      c.fillText(avgText, avgX, 25);
    }
    for (let r = 0; r < NC; r++) {
      const y = RY(r),
        D = DUR[r],
        sel = openI == RIX[r],
        dim = openI >= 0 && !sel ? 0.55 : 1,
        flArr = FLS[r].filter(fin),
        pkFl = flArr.length ? Math.max(...flArr) : -1;
      c.textAlign = 'left';
      c.font = core.canvasFont(700, 11, 'Inter,system-ui,sans-serif');
      c.fillStyle = ik((sel ? 1 : 0.6) * dim);
      c.fillText(LAB[r] + ' ›', 2, y);
      for (let d = 1; d <= Dm; d++) {
        const x = X(d);
        if (d > D) {
          c.fillStyle = ik(0.16 * dim);
          c.beginPath();
          c.arc(x, y, 1.4, 0, 7);
          c.fill();
          continue;
        }
        const fv = FLS[r][d - 1],
          hasFl = fin(fv),
          pv = PAINS[r][d - 1] || 0,
          isPk = hasFl && fv == pkFl,
          pw = Math.min(hasFl ? 6 : 3, p * 0.46);
        let barTop = y - 7;
        if (hasFl) {
          const h = 8 + ((fv - 1) / 9) * 22;
          barTop = y - h / 2;
          c.strokeStyle = ik((isPk ? 0.32 : 0.24) * dim);
          c.lineWidth = pw;
          c.beginPath();
          c.moveTo(x, y - (h - pw) / 2);
          c.lineTo(x, y + (h - pw) / 2);
          c.stroke();
        } else {
          c.save();
          c.setLineDash([2, 3]);
          c.strokeStyle = ik(0.18 * dim);
          c.lineWidth = Math.min(1.6, p * 0.28);
          c.beginPath();
          c.moveTo(x, y - 7);
          c.lineTo(x, y + 7);
          c.stroke();
          c.restore();
        }
        if (pv > 0) {
          c.fillStyle = c.strokeStyle = ik(0.34 * dim);
          c.lineWidth = 1;
          sp(c, x, barTop - 5, pv >= 5 ? 3.2 : 2.6, pv >= 4 ? 1 : 0);
        }
        if (d == D) {
          const ex = x + pw / 2 + 4.5;
          c.fillStyle = ik(0.36 * dim);
          sp(c, ex, y, 2.2, 1);
        }
      }
    }
    c.strokeStyle = ik(0.14);
    c.lineWidth = 0.8;
    c.beginPath();
    c.moveTo(CX0, bb);
    c.lineTo(w - 8, bb);
    c.stroke();
    c.textAlign = 'right';
    c.font = core.canvasFont(600, 9, 'Inter,system-ui,sans-serif');
    c.fillStyle = ik(0.42);
    try {
      c.letterSpacing = '1.2px';
    } catch (_) {}
    c.fillText(CAP.toUpperCase(), w - 8, bb + 34);
    try {
      c.letterSpacing = '0px';
    } catch (_) {}
  }

  function drawChart() {
    const c = csc,
      w = CW,
      Dm = PMAX,
      p = (w - CX0 - 10) / Dm,
      X = d => CX0 + (d - 0.5) * p,
      bb = BB,
      plotTop = 34,
      activeDay = clamp(Math.round(sd), 1, Dm),
      axCol = X(activeDay),
      bx = X(clamp(sd, 0.5, Dm + 0.5)),
      key = `${CW}|${CHH}|${dpr}|${ink}|${dataRev}|${openI}`;
    if (key !== csCacheKey) {
      csCacheKey = key;
      buildChartCache();
    }
    c.setTransform(dpr, 0, 0, dpr, 0, 0);
    c.clearRect(0, 0, w, CHH);
    c.lineCap = 'round';
    c.globalAlpha = clamp(coa * 1.5);
    c.textBaseline = 'middle';
    c.drawImage(csCache, 0, 0, w, CHH);
    if (!NC) {
      c.globalAlpha = 1;
      return;
    }

    // Optical column highlight band behind active selected day
    const colW = clamp(p * 0.78, 10, 32),
      colX = axCol - colW / 2,
      colG = c.createLinearGradient(0, plotTop, 0, bb);
    colG.addColorStop(0, ik(0.02));
    colG.addColorStop(0.5, ik(0.095 + 0.055 * con));
    colG.addColorStop(1, ik(0.03));
    c.fillStyle = colG;
    c.beginPath();
    if (typeof c.roundRect === 'function') c.roundRect(colX, plotTop, colW, bb - plotTop, 6);
    else c.rect(colX, plotTop, colW, bb - plotTop);
    c.fill();
    c.strokeStyle = ik(0.14 + 0.08 * con);
    c.lineWidth = 0.75;
    c.stroke();

    // Smooth optical cursor glow + reticle line
    const mid = (plotTop + bb) / 2;
    c.save();
    c.translate(bx, mid);
    c.scale(26, (bb - plotTop) / 2);
    const gr = c.createRadialGradient(0, 0, 0, 0, 0, 1);
    gr.addColorStop(0, ik(0.14 + 0.1 * con));
    gr.addColorStop(1, ik(0));
    c.fillStyle = gr;
    c.fillRect(-1, -1, 2, 2);
    c.restore();
    const g2 = c.createLinearGradient(0, 19, 0, bb);
    g2.addColorStop(0, ik(0.25));
    g2.addColorStop(0.35, ik(0.85));
    g2.addColorStop(1, ik(0.35));
    c.strokeStyle = g2;
    c.lineWidth = 1;
    c.beginPath();
    c.moveTo(bx, 19);
    c.lineTo(bx, bb);
    c.stroke();

    // Dynamic active-column full-brightness overlay across rows
    for (let r = 0; r < NC; r++) {
      const y = RY(r),
        D = DUR[r],
        sel = openI == RIX[r],
        dim = openI >= 0 && !sel ? 0.55 : 1;
      if (activeDay > D) {
        c.fillStyle = ik(0.85 * dim);
        c.beginPath();
        c.arc(axCol, y, 2.4, 0, 7);
        c.fill();
        c.strokeStyle = ik(0.45 * dim);
        c.lineWidth = 0.8;
        c.beginPath();
        c.arc(axCol, y, 4.8, 0, 7);
        c.stroke();
        continue;
      }
      const fv = FLS[r][activeDay - 1],
        hasFl = fin(fv),
        pv = PAINS[r][activeDay - 1] || 0,
        pw = Math.min(hasFl ? 6 : 3, p * 0.46);
      let barTop = y - 9;
      if (hasFl) {
        const h = 12 + ((fv - 1) / 9) * 22;
        barTop = y - h / 2;
        stampGlow(c, axCol, y, pw * 2.6, 0.34 * dim);
        c.strokeStyle = ik(dim);
        c.lineWidth = Math.min(7, pw + 0.6);
        c.beginPath();
        c.moveTo(axCol, y - (h - pw) / 2);
        c.lineTo(axCol, y + (h - pw) / 2);
        c.stroke();
      } else {
        stampGlow(c, axCol, y, 10, 0.22 * dim);
        c.save();
        c.setLineDash([2, 3]);
        c.strokeStyle = ik(dim);
        c.lineWidth = Math.min(2.4, Math.max(1.6, p * 0.32));
        c.beginPath();
        c.moveTo(axCol, y - 9);
        c.lineTo(axCol, y + 9);
        c.stroke();
        c.restore();
      }
      if (pv > 0) {
        c.fillStyle = c.strokeStyle = ik(dim);
        c.lineWidth = 1;
        sp(c, axCol, barTop - 5, (pv >= 5 ? 3.2 : 2.6) + 0.9, pv >= 4 ? 1 : 0);
      }
      if (activeDay == D) {
        const ex = axCol + pw / 2 + 4.5;
        c.fillStyle = ik(0.95 * dim);
        sp(c, ex, y, 3, 1);
      }
    }

    // Luminous top & bottom diamond/star anchors on active column
    c.fillStyle = ik(1);
    sp(c, axCol, plotTop, 3.4, 1);
    sp(c, axCol, bb, 3.4, 1);

    // Lane 1 (y = 10): Active D{n} pill badge (ALWAYS visible, never hidden)
    const dTag = 'D' + activeDay;
    c.font = core.canvasFont(800, 10, 'Inter,system-ui,sans-serif', { cjk: false });
    if (dTag !== lastDTag) {
      lastDTag = dTag;
      lastDTagW = c.measureText(dTag).width;
    }
    const bw = lastDTagW,
      pillW = Math.max(24, bw + 12),
      pillH = 16,
      dx = clamp(bx, CX0 + pillW / 2 + 2, w - pillW / 2 - 2);
    c.fillStyle = ik(0.95);
    c.beginPath();
    if (typeof c.roundRect === 'function') c.roundRect(dx - pillW / 2, 10 - pillH / 2, pillW, pillH, 8);
    else c.rect(dx - pillW / 2, 10 - pillH / 2, pillW, pillH);
    c.fill();
    c.textAlign = 'center';
    c.fillStyle = ibSolid;
    c.fillText(dTag, dx, 10.5);

    // Explicit bottom day-number axis (1..PMAX)
    const step = Dm <= 10 && p >= 16 ? 1 : p >= 20 ? 1 : p >= 12 ? 2 : Math.max(2, Math.ceil(18 / Math.max(p, 1)));
    c.textAlign = 'center';
    for (let d = 1; d <= Dm; d++) {
      const x = X(d),
        isAct = d === activeDay;
      c.strokeStyle = ik(isAct ? 0.95 : 0.22);
      c.lineWidth = isAct ? 1.4 : 0.8;
      c.beginPath();
      c.moveTo(x, bb);
      c.lineTo(x, bb + (isAct ? 5 : 3));
      c.stroke();
      const showLbl = isAct || ((d === 1 || d === Dm || d % step === 0) && Math.abs(x - axCol) >= 14);
      if (showLbl) {
        c.font = core.canvasFont(isAct ? 800 : 600, isAct ? 10.5 : 9.5, 'Inter,system-ui,sans-serif', { cjk: false });
        c.fillStyle = ik(isAct ? 1 : 0.36);
        c.fillText(String(d), x, bb + 15);
      }
    }
    c.globalAlpha = 1;
  }

  function drawCyc(t, dt) {
    coa += (cOpen - coa) * (1 - Math.exp(-dt * 3.4));
    iin += ((cyc.classList.contains('in') ? 1 : 0) - iin) * (1 - Math.exp(-dt * 1.1));
    con += ((hold ? 1 : 0) - con) * (1 - Math.exp(-dt * 10));
    sd = reduce ? sdT : sd + (sdT - sd) * (1 - Math.exp(-dt * (hold ? 18 : 3.2)));
    if (cOpen) setD(clamp(Math.round(sd), 1, PMAX));
    if (pulse && t - pulse.t > 3.5) pulse = null;
    const vis = r => !!r && r.bottom > 0 && r.top < SH;
    if (vis(ciRect)) drawIcon(t);
    if (coa < 0.01 || !vis(csRect) || !CW) return;
    if (cs.clientWidth > 0 && Math.abs(cs.clientWidth - CW) > 0.5) sizeC();
    drawChart();
  }

  let last = 0;
  function loop(ts) {
    const entering =
      PG.classList.contains('entering') &&
      typeof PIQPerf !== 'undefined' &&
      !!(PIQPerf.isTransitioning && PIQPerf.isTransitioning());
    let enterM = null;
    if (entering && pgi) {
      enterM = parseEnterMatrix(getComputedStyle(pgi).transform);
    }
    const t = ts / 1000,
      dt = Math.min(0.05, t - last || 0.016);
    last = t;
    now = t;
    intro = reduce ? 3 : intro + dt * 0.8;
    if (!entering && !histFlip.active && (rectDirty || (now < rectUntil && now - lastRectSync >= 0.11))) syncRects();
    const sy = scrollY;
    sv += ((sy - lsy) / dt - sv) * 0.15;
    lsy = sy;
    if (t - lastMove > 2.5 && !reduce) {
      px = 0.5 + 0.3 * Math.sin(t * 0.35);
      py = 0.4 + 0.25 * Math.cos(t * 0.27);
    }
    spx += (px - spx) * 0.08;
    spy += (py - spy) * 0.08;
    const gx = spx * SW,
      gy = spy * SH;
    if (!entering) {
      for (let i = 0; i < glassRects.length; i++) {
        const { el, r } = glassRects[i];
        if (r.width < 2 || r.height < 2) continue;
        if (r.bottom < 0 || r.top > SH) continue;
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
        const dmS = (30 + 12 * Math.min(1, Math.abs(sv) / 900) + 8 * oa.reduce((m, v) => Math.max(m, v), 0)).toFixed(1);
        if (dm._sc !== dmS) {
          dm._sc = dmS;
          dm.setAttribute('scale', dmS);
        }
      }
    }
    const h = clamp(sy / 320),
      tTr = reduce ? 'none' : `translate3d(0,${(sy * 0.38).toFixed(1)}px,0) scale(${(1 - 0.14 * h).toFixed(3)})`,
      tOp = (1 - 1.1 * h).toFixed(3),
      tFl = h > 0.02 && !reduce && !isMob ? `blur(${(h * 9).toFixed(1)}px)` : '';
    if (topEl._tr !== tTr) {
      topEl._tr = tTr;
      topEl.style.transform = tTr;
    }
    if (topEl._op !== tOp) {
      topEl._op = tOp;
      topEl.style.opacity = tOp;
    }
    if (topEl._fl !== tFl) {
      topEl._fl = tFl;
      topEl.style.filter = tFl;
    }
    const fy = SH * 0.42,
      fm = flipMetrics(),
      oaK = 1 - Math.exp(-dt * 3.2),
      fK = reduce ? 1 : 1 - Math.exp(-dt * 5.2);
    ens.forEach((en, i) => {
      oa[i] += ((openI == i ? 1 : 0) - oa[i]) * oaK;
      const r = enRects[i];
      if (!r) return;
      const rTop = r.top + enFlipY(fm, i),
        rBottom = r.bottom + enFlipY(fm, i);
      if (rBottom < -200 || rTop > SH + 300) return;
      const u = (rTop + r.height * (0.5 - 0.3 * oa[i]) - fy) / (SH * 0.55),
        a = Math.abs(u),
        m = Math.min(a, 1.3);
      let s, o, bl, ty;
      if (u > 0) {
        s = 1 - 0.14 * m;
        o = 1 - 0.62 * m;
        bl = 4.5 * m;
        ty = 0;
      } else {
        s = 1 + 0.08 * a;
        o = 1 - 0.85 * Math.pow(Math.min(a, 1.1), 1.3);
        bl = 3 * a;
        ty = -34 * a;
      }
      if (reduce || isMob) bl = 0;
      if (reduce) ty = 0;
      if (oa[i] > 0.01) o = Math.max(o, 0.9 * oa[i]);
      if (openI == i) bl = 0;
      const rawF = Math.max(gauss(u, 0.5), oa[i]),
        hd = hds[i],
        hTr = `translate3d(0,${ty.toFixed(1)}px,0) scale(${s.toFixed(3)})`,
        hOp = clamp(o).toFixed(3),
        hFl = bl > 0.3 ? `blur(${bl.toFixed(1)}px)` : '';
      if (en._fCur == null) en._fCur = rawF;
      else en._fCur += (rawF - en._fCur) * fK;
      if (!entering && (en._fNum == null || Math.abs(en._fCur - en._fNum) >= 0.006)) {
        en._fNum = en._fCur;
        en.style.setProperty('--f', en._fCur.toFixed(3));
      }
      if (hd._tr !== hTr) {
        hd._tr = hTr;
        hd.style.transform = hTr;
      }
      if (hd._op !== hOp) {
        hd._op = hOp;
        hd.style.opacity = hOp;
      }
      if (hd._fl !== hFl) {
        hd._fl = hFl;
        hd.style.filter = hFl;
      }
    });
    drawSky(t);
    drawRuler(t, enterM);
    drawCyc(t, dt);
    requestAnimationFrame(loop);
  }

  cacheInk();
  buildList();
  size();
  requestAnimationFrame(loop);

  core.on('model', e => {
    if (e && e.src === 'api' && core.isCur(PGID)) {
      cancelHistFlip(false);
      buildList();
      openI = -1;
      oa.fill(0);
      rectDirty = true;
    }
  });
  core.on('lang', () => {
    cancelHistFlip(false);
    const oi = openI;
    buildList();
    rectDirty = true;
    if (oi >= 0 && ens[oi]) {
      openI = oi;
      hydrateEntryDetail(oi);
      ens[oi].classList.add('open');
      hds[oi] && hds[oi].setAttribute('aria-expanded', 'true');
      segs[oi] && segs[oi].classList.add('flow');
    }
  });
  core.on('tilt', e => {
    if (!e || !core.isCur(PGID) || openI >= 0 || cOpen) return;
    px = clamp(e.x, 0.04, 0.96);
    py = clamp(e.y, 0.04, 0.96);
    lastMove = now;
  });

  function resetView() {
    cancelHistFlip(true);
    cycTok++;
    clearTimeout(cycScrollT);
    cycScrollT = 0;
    cancelCycAnim();
    ens.forEach((e, k) => {
      e._fCur = undefined;
      e._fNum = undefined;
      if (openI >= 0) {
        e.classList.remove('open');
        hds[k] && hds[k].setAttribute('aria-expanded', 'false');
        segs[k] && segs[k].classList.remove('flow');
      }
    });
    if (openI >= 0) {
      openI = -1;
      oa.fill(0);
    }
    if (cOpen) {
      cOpen = 0;
      coa = 0;
      cyc.classList.remove('open');
      ch.setAttribute('aria-expanded', 'false');
    }
    scrollY = 0;
    lsy = 0;
    sv = 0;
    topEl.style.transform = '';
    topEl.style.opacity = '';
    topEl.style.filter = '';
    topEl._tr = '';
    topEl._op = '';
    topEl._fl = '';
    rectDirty = true;
    rectUntil = 0;
    if (typeof PIQPerf !== 'undefined') {
      PIQPerf.clearOcclusion('hist');
      if (PIQPerf.endExpand) {
        PIQPerf.endExpand('hist-en');
        PIQPerf.endExpand('hist-cyc');
      }
    }
  }

  function scrubLock() {
    cancelHistFlip(true);
    cancelCycAnim();
    cycTok++;
    clearTimeout(cycScrollT);
    cycScrollT = 0;
    R = [];
    PN = [];
    FM = [];
    segs = [];
    ens = [];
    enGps = [];
    hds = [];
    glass = [];
    glassMap.clear();
    DUR.length = LAB.length = RIX.length = FLS.length = PAINS.length = COV.length = 0;
    openI = -1;
    oa.fill(0);
    cOpen = 0;
    coa = 0;
    ['#list', '#hsubt', '#cd', '#cp'].forEach(sel => {
      const el = PG.querySelector(sel);
      if (el) el.textContent = '';
    });
    if (cs) cs.removeAttribute('aria-label');
    [sky, ci, cs, csCache].forEach(c => {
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
    core.registerLockScrub('hist', scrubLock);
  }

  return {
    size,
    cacheInk,
    setSY: v => {
      const prev = scrollY;
      scrollY = v;
      if (!rectDirty && !histFlip.active && mainRect) {
        const dy = prev - v;
        if (dy) {
          shiftRect(mainRect, dy);
          for (let i = 0; i < segRects.length; i++) shiftRect(segRects[i], dy);
          for (let i = 0; i < enRects.length; i++) shiftRect(enRects[i], dy);
          for (let i = 0; i < glassRects.length; i++) shiftRect(glassRects[i].r, dy);
          shiftRect(ciRect, dy);
          shiftRect(csRect, dy);
          syncHistOcclusion();
        }
      } else {
        rectDirty = true;
      }
    },
    wave,
    resetView,
    prepareEnter,
    refresh: () => {
      cancelHistFlip(false);
      const prev = buildList();
      openI = -1;
      oa.fill(0);
      rectDirty = true;
      const n = R.findIndex(o => !prev.has(o.s));
      if (n >= 0) {
        pulse = { s: n, t: now + 0.35 };
        wave(innerWidth / 2, innerHeight * 0.4);
        core.buzz(10);
      }
    }
  };
}
