/* ===== journal.js =====
 * Journal page (#pg-journal): chronological spine, today-only writable editor
 * with 1,000-code-point cap (Array.from via api.journal), dynamic core.m.TODAY
 * refresh, and localized 18 controlled mood/body tags (mood.tag.<id>).
 */
function boot_journal(core, PG) {
  'use strict';
  const api = core.api,
    J = api.journal,
    M = core.m;
  const $ = s => PG.querySelector(s);
  const bk = $('#jback'),
    meta = $('#jmeta'),
    tdw = $('#jtoday'),
    lst = $('#jlist'),
    emp = $('#jempty'),
    cv = $('#jsky'),
    h1 = $('h1');
  if (!bk || !meta || !tdw || !lst || !emp || !cv) {
    return { size() {}, setSY() {}, resetView() {}, refresh() {} };
  }

  const h = (t, c, x) => {
    const e = document.createElement(t);
    if (c) e.className = c;
    if (x != null) e.textContent = x;
    return e;
  };
  const clamp = (x, a, b) => Math.min(b, Math.max(a, x));
  const rnd = (i, k) => {
    const x = Math.sin(i * 127.1 + k * 311.7) * 43758.5453;
    return x - Math.floor(x);
  };
  const iso = n => M.dOf(n).toISOString().slice(0, 10);
  const pt = (e, el) => {
    let x = e.clientX,
      y = e.clientY;
    if (!x && !y) {
      const r = el.getBoundingClientRect();
      x = r.left + r.width / 2;
      y = r.top + r.height / 2;
    }
    return { x, y };
  };
  const mq = matchMedia('(prefers-reduced-motion:reduce)');
  let reduce = mq.matches,
    on = false;
  const t = (k, v) => core.i18n.t(k, v),
    dfmt = (n, o) => core.i18n.date(n, o);
  const isAuthed = () =>
    !(core.api && core.api.auth && typeof core.api.auth.state === 'function' && !core.api.auth.state().authed);
  const captureGuard = () =>
    core._data && typeof core._data.captureAuthGuard === 'function'
      ? core._data.captureAuthGuard()
      : isAuthed;
  let langDirty = false;
  const MWK = [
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
  ];

  const td = h('section', 'x-td');
  td.setAttribute('aria-label', t('ui.today'));
  td.dataset.st = 'empty';
  td.innerHTML =
    '<i class="x-nd x-now" aria-hidden="true"></i>' +
    '<div class="x-th"><span class="x-dn"></span><span class="x-dl"><b data-i18n="ui.today">Today</b><small></small></span></div>' +
    '<div class="x-pane glass"><textarea class="x-nt" rows="4" data-i18n-attr="placeholder:journal.ph;aria-label:journal.noteAria" placeholder="What stayed with you today?" aria-label="Today’s note" autocomplete="off" autocapitalize="sentences" spellcheck="true"></textarea>' +
    '<div class="x-ft"><span class="x-st" role="status"></span><button class="x-rt" type="button" hidden data-i18n="ui.retry">Retry</button><span class="x-ct" aria-hidden="true"></span></div></div>';
  tdw.textContent = '';
  tdw.append(td);
  try {
    core.i18n.applyDom(td);
  } catch (_) {}
  emp.textContent = t('journal.empty');
  const nowNd = td.querySelector('.x-now'),
    pane = td.querySelector('.x-pane'),
    nt = td.querySelector('.x-nt'),
    stEl = td.querySelector('.x-st'),
    rt = td.querySelector('.x-rt'),
    ct = td.querySelector('.x-ct'),
    dnEl = td.querySelector('.x-dn'),
    dlSubEl = td.querySelector('.x-dl small');

  function syncTodayHeader(today) {
    dnEl.textContent = dfmt(today, { day: 'numeric' });
    dlSubEl.textContent = dfmt(today, { weekday: 'long' }) + ' · ' + dfmt(today, { month: 'short', year: 'numeric' });
  }
  syncTodayHeader(M.TODAY);

  let lastToday = M.TODAY,
    st = 'empty',
    base = '',
    prev = '',
    timer = 0,
    busy = false,
    again = false,
    comp = false,
    full = false;
  const LINE = () => ({ empty: t('journal.stEmpty'), saved: t('journal.stSaved'), saving: t('journal.stSaving') });
  const dirty = () => {
    const s = J.truncate(nt.value);
    return s !== base && (s.trim() !== '' || base.trim() !== '');
  };
  function mark(s, m) {
    st = s;
    td.dataset.st = s;
    rt.hidden = s !== 'error';
    const txt = s === 'error' ? m || t('journal.stFail') : LINE()[s];
    if (stEl.textContent !== txt) stEl.textContent = txt;
  }
  const settle = () => mark(base.trim() ? 'saved' : 'empty');
  let fitLen = 0;
  function fit() {
    if (!nt.offsetParent) return;
    const len = nt.value.length;
    const prevH = nt.style.height;
    const curH = nt.clientHeight;
    if (prevH && len >= fitLen && curH > 0) {
      fitLen = len;
      const sh = nt.scrollHeight;
      if (sh > curH) nt.style.height = sh + 'px';
      return;
    }
    fitLen = len;
    const lockH = td.offsetHeight;
    if (lockH > 0) td.style.minHeight = lockH + 'px';
    nt.style.height = 'auto';
    const h = nt.scrollHeight;
    nt.style.height = h > 0 ? h + 'px' : prevH;
    if (lockH > 0) td.style.minHeight = '';
  }
  function count() {
    const L = J.limit,
      n = J.countNote(nt.value);
    ct.textContent = n + ' / ' + L;
    td.style.setProperty('--f', (n / L).toFixed(3));
    td.classList.toggle('x-near', n >= L * 0.9);
    const hit = n >= L && !full;
    full = n >= L;
    if (hit) {
      td.classList.remove('x-full');
      void td.offsetWidth;
      td.classList.add('x-full');
    }
    return hit;
  }
  function cap() {
    const L = J.limit,
      v = nt.value;
    if (J.countNote(v) <= L) {
      prev = v;
      return;
    }
    const a = Array.from(prev),
      b = Array.from(v);
    let p = 0,
      s = 0;
    while (p < a.length && p < b.length && a[p] === b[p]) p++;
    while (s < a.length - p && s < b.length - p && a[a.length - 1 - s] === b[b.length - 1 - s]) s++;
    const head = b.slice(0, p),
      mid = b.slice(p, b.length - s),
      tail = b.slice(b.length - s);
    const keep = head.concat(mid.slice(0, Math.max(0, L - head.length - tail.length)));
    nt.value = J.truncate(keep.concat(tail).join(''));
    const c = keep.join('').length; // UTF-16 caret offset for DOM setSelectionRange
    nt.setSelectionRange(c, c);
    prev = nt.value;
  }
  function onInput(e) {
    const composing = comp || !!(e && e.isComposing);
    if (!composing) cap();
    fit();
    if (count()) burst(ct, 1);
    charge = Math.min(1, charge + 0.22);
    clearTimeout(timer);
    timer = 0;
    if (composing) return;
    if (!dirty()) {
      if (!busy) settle();
      return;
    }
    mark('saving');
    timer = setTimeout(run, 450);
  }
  async function run() {
    clearTimeout(timer);
    timer = 0;
    const isValid = captureGuard();
    if (!isValid()) return;
    if (busy) {
      again = true;
      return;
    }
    const today = M.TODAY;
    if (!J.writable(today)) return;
    if (!dirty()) {
      settle();
      return;
    }
    const text = J.truncate(nt.value);
    busy = true;
    mark('saving');
    let r;
    try {
      r = await J.put(today, text);
    } catch (_) {
      r = null;
    }
    if (!isValid()) {
      busy = false;
      again = false;
      return;
    }
    busy = false;
    if (r && r.ok) {
      base = text;
      if (again) {
        again = false;
        run();
        return;
      }
      if (timer) return;
      settle();
      render();
      burst(nowNd, text.trim() ? 1 : -1);
    } else {
      again = false;
      mark('error', r && r.code ? core.errors.text(r.code) : r && r.message);
    }
  }
  function flush() {
    clearTimeout(timer);
    timer = 0;
    if (!isAuthed()) return;
    if (dirty()) run();
  }
  nt.addEventListener('input', onInput);
  nt.addEventListener('compositionstart', () => {
    comp = true;
    clearTimeout(timer);
    timer = 0;
  });
  nt.addEventListener('compositionend', () => {
    comp = false;
    onInput();
  });
  nt.addEventListener('blur', flush);
  rt.addEventListener('click', () => run());

  function syncToday() {
    const today = M.TODAY;
    if (today !== lastToday) {
      clearTimeout(timer);
      timer = 0;
      again = false;
      lastToday = today;
      syncTodayHeader(today);
      const recNew = J.get(today);
      nt.value = recNew.note;
      base = recNew.note;
      prev = nt.value;
      fit();
      settle();
      count();
      return recNew.note.trim() !== '';
    }
    const rec = J.get(today);
    if (!busy && !timer && st !== 'error' && document.activeElement !== nt) {
      if (nt.value !== rec.note) nt.value = rec.note;
      base = rec.note;
      prev = nt.value;
    }
    if (document.activeElement !== nt) fit();
    if (!busy && !timer && st !== 'error' && !dirty()) settle();
    count();
    return rec.note.trim() !== '';
  }

  const MON = n => dfmt(n, { month: 'long', year: 'numeric' });
  const rel = d =>
    d === 1
      ? t('journal.relYest')
      : d > 1
        ? t('journal.relAgo', { n: d })
        : d === -1
          ? t('journal.relTmr')
          : t('journal.relAhead', { n: -d });
  const tagLabel = id => {
    const k = 'mood.tag.' + id;
    return core.i18n.has(k) ? t(k) : id.replace(/_/g, ' ');
  };
  function past() {
    const today = M.TODAY;
    return J.range(today - 36525, today + 36525)
      .filter(r => r.n !== today && r.note.trim() !== '')
      .map(r => {
        const pd = api.isPeriodDay(r.n);
        return { n: r.n, note: r.note, pd, g: pd ? api.getDaily(r.n) : null };
      });
  }
  function detail(g) {
    const kv = [];
    if (g.flow_level != null) kv.push([t('journal.kvFlow'), t('cal.tier' + M.tierOf(g.flow_level)), g.flow_level + '/10']);
    if (g.pain_present && g.pain_level != null) {
      kv.push([t('journal.kvPain'), t(PWK[g.pain_level] || 'cal.painW1'), g.pain_level + '/10']);
    } else if (!g.pain_present) {
      kv.push([t('journal.kvPain'), t('journal.kvNone'), '']);
    }
    if (g.mood_level != null) kv.push([t('journal.kvMood'), t(MWK[g.mood_level] || 'cal.moodW6'), g.mood_level + '/10']);
    const tg = Array.isArray(g.mood_tags) ? g.mood_tags.filter(x => typeof x === 'string' && x) : [];
    if (!kv.length && !tg.length) return null;
    const d = h('div', 'x-dt');
    if (kv.length) {
      const row = h('div', 'x-kr');
      kv.forEach(k => {
        const s = h('span', 'x-kv');
        s.append(h('small', '', k[0]), h('b', '', k[1]));
        if (k[2]) s.append(h('span', '', k[2]));
        row.append(s);
      });
      d.append(row);
    }
    if (tg.length) {
      const u = h('ul', 'x-tg');
      tg.forEach(id => u.append(h('li', '', tagLabel(id))));
      d.append(u);
    }
    return d;
  }
  function entry(r, pn, i) {
    const today = M.TODAY;
    const n = r.n,
      e = h('article', 'x-en' + (r.pd ? ' x-pd' : ''));
    e.style.setProperty('--g', clamp(Math.abs(pn - n), 1, 12));
    e.style.setProperty('--m', Math.sqrt(clamp(J.countNote(r.note) / J.limit, 0, 1)).toFixed(2));
    e.style.setProperty('--i', Math.min(i, 12));
    const nd = h('i', 'x-nd');
    nd.setAttribute('aria-hidden', 'true');
    const elT = h('time', 'x-eh');
    elT.dateTime = iso(n);
    const em = h('span', 'x-em'),
      c = r.pd ? M.cycAt(n) : null;
    em.append(
      h('b', '', dfmt(n, { weekday: 'long' })),
      h('small', '', rel(today - n) + (c ? ' · ' + t('journal.periodDay', { n: n - c.s + 1 }) : ''))
    );
    elT.append(h('span', 'x-ed', dfmt(n, { day: 'numeric' })), em);
    e.append(nd, elT, h('p', 'x-tx', r.note));
    if (r.pd && r.g) {
      const d = detail(r.g);
      if (d) e.append(d);
    }
    return e;
  }
  let sig = null;
  function build(rows) {
    const today = M.TODAY;
    const f = document.createDocumentFragment();
    let pn = today,
      pm = MON(today);
    rows.forEach((r, i) => {
      const mk = MON(r.n);
      if (mk !== pm) {
        const m = h('h2', 'x-mo');
        m.append(h('span', '', mk));
        f.append(m);
        pm = mk;
      }
      f.append(entry(r, pn, i));
      pn = r.n;
    });
    lst.textContent = '';
    lst.append(f);
  }
  function render() {
    if (langDirty) {
      langDirty = false;
      try {
        core.i18n.applyDom(td);
      } catch (_) {}
      emp.textContent = t('journal.empty');
      td.setAttribute('aria-label', t('ui.today'));
      sig = null;
    }
    const today = M.TODAY;
    syncTodayHeader(today);
    const has = syncToday(),
      rows = past();
    const s =
      today +
      '\u0000' +
      rows
        .map(
          r =>
            r.n +
            '\u0001' +
            r.note +
            '\u0001' +
            (r.g ? [r.g.flow_level, r.g.pain_present, r.g.pain_level, r.g.mood_level, (r.g.mood_tags || []).join()].join() : '') +
            (r.pd ? 'p' : '')
        )
        .join('\u0002');
    if (s !== sig) {
      sig = s;
      build(rows);
    }
    const total = rows.length + (has ? 1 : 0);
    meta.textContent = total ? t(core.i18n.plural(total, 'journal.metaDays'), { n: total }) : t('journal.metaNone');
    emp.hidden = total > 0;
  }

  let W = 0,
    H = 0,
    D = 1,
    ctx = null,
    stars = [],
    waves = [],
    sy = 0,
    sy0 = 0,
    raf = 0,
    last = 0,
    lt = 0,
    fr = 0,
    charge = 0,
    ink = '255,255,255',
    paneRect = null,
    wasEntering = false,
    jpx = 0.5,
    jpy = 0.4,
    jspx = 0.5,
    jspy = 0.4,
    jLastMove = -9;
  const ik = a => 'rgba(' + ink + ',' + a + ')';
  const readInk = () => {
    const v = getComputedStyle(PG).getPropertyValue('--ink').trim();
    if (v) ink = v;
  };
  function seed() {
    const n = clamp(Math.round((W * H) / 4600), 56, 140);
    stars = [];
    for (let i = 0; i < n; i++) {
      stars.push({
        u: rnd(i, 1),
        v: rnd(i, 2),
        z: 0.15 + 0.85 * rnd(i, 3) * rnd(i, 3),
        p: rnd(i, 4) * 6.283,
        s: 0.5 + rnd(i, 5) * 1.5
      });
    }
  }
  function paint(t, dt) {
    if (!ctx) return;
    const c = ctx,
      still = reduce,
      n = stars.length;
    c.setTransform(D, 0, 0, D, 0, 0);
    c.clearRect(0, 0, W, H);
    if (!still) {
      waves = waves.filter(w => t - w.t < 2.2);
      charge = Math.max(0, charge - dt * 0.7);
    }
    for (let i = 0; i < n; i++) {
      const s = stars[i];
      let x = s.u * W,
        y = still ? s.v * H : (((s.v * H - sy * 0.14 * s.z) % H) + H) % H,
        b = 1;
      if (!still) {
        for (const w of waves) {
          const a = Math.max(0, t - w.t),
            dx = x - w.x,
            dy = y - w.y,
            d = Math.hypot(dx, dy) || 1,
            u = (d - a * 360) / 64,
            k = Math.exp(-u * u - a * 1.5) * w.k;
          x += (dx / d) * 20 * k;
          y += (dy / d) * 20 * k;
          b += 1.3 * Math.abs(k);
        }
        b += 0.6 * charge;
      }
      const tw = still ? 0.8 : 0.72 + 0.28 * Math.sin(t * s.s + s.p),
        al = Math.min(0.92, (0.16 + 0.5 * s.z) * tw * b);
      c.fillStyle = ik(al.toFixed(2));
      c.beginPath();
      c.arc(x, y, 0.45 + s.z * 0.85 + (b > 1.5 ? 0.35 : 0), 0, 6.2832);
      c.fill();
    }
    if (!still) {
      for (const w of waves) {
        const a = Math.max(0, t - w.t);
        c.strokeStyle = ik((0.14 * Math.exp(-a * 1.5)).toFixed(3));
        c.lineWidth = 1;
        c.beginPath();
        c.arc(w.x, w.y, a * 360, 0, 6.2832);
        c.stroke();
      }
    }
  }
  function tick(ts) {
    raf = 0;
    if (!on || document.hidden) return;
    const t = ts / 1000,
      iv = Math.min(0.05, lt ? t - lt : 0.016);
    lt = t;
    fr++;
    if (fr % 45 === 0) readInk();
    const isEnt = entering();
    if (wasEntering && !isEnt && pane) {
      paneRect = cpRect(pane.getBoundingClientRect());
    }
    wasEntering = isEnt;
    paint(t, Math.min(0.1, last ? t - last : 0.016));
    last = t;
    sy0 = sy;
    if (!reduce && t - jLastMove > 2.5) {
      jpx = 0.5 + 0.3 * Math.sin(t * 0.35);
      jpy = 0.4 + 0.25 * Math.cos(t * 0.27);
    }
    const pEase = 1 - Math.exp(-iv * 9.5);
    jspx += (jpx - jspx) * pEase;
    jspy += (jpy - jspy) * pEase;
    if (!isEnt && paneRect && paneRect.bottom > 0 && paneRect.top < H && typeof core.glassLight === 'function') {
      const gx = jspx * W,
        gy = jspy * H;
      core.glassLight(
        pane,
        gx - paneRect.left,
        gy - paneRect.top,
        Math.atan2(gy - paneRect.top - paneRect.height / 2, gx - paneRect.left - paneRect.width / 2) * 57.2958 + 90,
        paneRect.width,
        paneRect.height
      );
    }
    raf = requestAnimationFrame(tick);
  }
  function start() {
    if (!on) return;
    if (reduce) {
      paint(0, 0);
      return;
    }
    if (!raf) {
      last = lt = 0;
      raf = requestAnimationFrame(tick);
    }
  }
  function stop() {
    if (raf) cancelAnimationFrame(raf);
    raf = 0;
  }
  function wave(x, y, k) {
    if (reduce || !on) return;
    waves.push({ x, y, t: performance.now() / 1000, k: k || 1 });
    if (waves.length > 4) waves.shift();
    start();
  }
  function pulse(oy) {
    if (reduce) return;
    PG.querySelectorAll('.x-nd').forEach(el => {
      const r = el.getBoundingClientRect();
      if (r.bottom < -60 || r.top > innerHeight + 60) return;
      el.animate(
        [
          { transform: 'scale(1)' },
          { transform: 'scale(1.9)', offset: 0.28 },
          { transform: 'scale(.86)', offset: 0.6 },
          { transform: 'scale(1)' }
        ],
        {
          duration: 760,
          delay: Math.min(Math.abs(r.top + r.height / 2 - oy) * 0.9, 700),
          easing: 'cubic-bezier(.2,.9,.1,1)'
        }
      );
    });
  }
  function burst(el, k) {
    if (reduce) return;
    const r = el.getBoundingClientRect(),
      x = r.left + r.width / 2,
      y = r.top + r.height / 2;
    wave(x, y, k);
    pulse(y);
    if (k > 0 && typeof core.fx === 'function') core.fx({ type: 'ring', x, y, dur: 1000 });
  }

  const act = () => PG.classList.contains('cur') || PG.classList.contains('entering');
  const entering = () =>
    PG.classList.contains('entering') ||
    !!(typeof PIQPerf !== 'undefined' && PIQPerf.isTransitioning && PIQPerf.isTransitioning());
  const cpRect = r =>
    r ? { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height } : null;
  function size() {
    W = innerWidth;
    H = innerHeight;
    D = Math.min(devicePixelRatio || 1, 2);
    cv.width = Math.round(W * D);
    cv.height = Math.round(H * D);
    ctx = ctx || cv.getContext('2d');
    seed();
    readInk();
    fit();
    const isEnt = entering();
    wasEntering = isEnt;
    paneRect = isEnt ? null : cpRect(pane.getBoundingClientRect());
    if (on) paint(performance.now() / 1000, 0);
  }
  function afterEnter() {
    wasEntering = false;
    paneRect = on && pane ? cpRect(pane.getBoundingClientRect()) : null;
  }
  function enter() {
    on = true;
    if (scrollY) scrollTo(0, 0);
    render();
    size();
    PG.classList.remove('x-go');
    void PG.offsetWidth;
    PG.classList.add('x-go');
    start();
    wave(W / 2, H * 0.22, 1);
    try {
      h1.setAttribute('tabindex', '-1');
      h1.focus({ preventScroll: true });
    } catch (_) {}
  }
  function leave() {
    flush();
    on = false;
    stop();
  }
  const tog = () => {
    const a = act();
    if (a === on) return;
    if (a) enter();
    else leave();
  };
  new MutationObserver(tog).observe(PG, { attributes: true, attributeFilter: ['class'] });
  let rz = 0;
  addEventListener('resize', () => {
    clearTimeout(rz);
    rz = setTimeout(() => {
      if (on) size();
    }, 120);
  });
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      flush();
      stop();
    } else if (on) start();
  });
  addEventListener('pagehide', flush);
  if (mq.addEventListener) {
    mq.addEventListener('change', () => {
      reduce = mq.matches;
      waves = [];
      if (on) {
        stop();
        start();
      }
    });
  }

  bk.addEventListener('click', e => {
    flush();
    const o = pt(e, bk);
    if (!reduce && typeof core.fx === 'function') core.fx({ type: 'ring', x: o.x, y: o.y, dur: 900 });
    core.nav(1, { origin: o });
  });
  PG.addEventListener(
    'pointerdown',
    e => {
      if (e.target.closest && !e.target.closest('.x-nt')) {
        wave(e.clientX, e.clientY, 1);
        pulse(e.clientY);
      }
    },
    { passive: true }
  );
  let lp = null;
  const lit = () => {
    const e = lp;
    lp = null;
    if (!e) return;
    const r = (paneRect = cpRect(pane.getBoundingClientRect()));
    jpx = clamp(e.clientX / (W || innerWidth || 1), 0.04, 0.96);
    jpy = clamp(e.clientY / (H || innerHeight || 1), 0.04, 0.96);
    jLastMove = performance.now() / 1000;
    if (typeof core.glassLight === 'function') {
      core.glassLight(
        pane,
        e.clientX - r.left,
        e.clientY - r.top,
        Math.atan2(e.clientY - r.top - r.height / 2, e.clientX - r.left - r.width / 2) * 57.2958 + 90,
        r.width,
        r.height
      );
    }
  };
  const aim = e => {
    if (!lp) requestAnimationFrame(lit);
    lp = e;
  };
  PG.addEventListener('pointermove', aim, { passive: true });
  PG.addEventListener('pointerdown', aim, { passive: true });
  try {
    core.on('tilt', e => {
      if (!e || !core.isCur('journal')) return;
      jpx = clamp(e.x, 0.04, 0.96);
      jpy = clamp(e.y, 0.04, 0.96);
      jLastMove = performance.now() / 1000;
    });
    core.on('reduce', r => {
      reduce = !!r;
      if (reduce) {
        jpx = 0.5;
        jpy = 0.5;
      }
    });
  } catch (_) {}

  render();
  tog();
  try {
    core.on('model', e => {
      if (!isAuthed()) return;
      if (e && e.src === 'api' && on) render();
    });
    core.on('lang', () => {
      if (!isAuthed()) {
        langDirty = true;
        return;
      }
      core.i18n.applyDom(td);
      emp.textContent = t('journal.empty');
      td.setAttribute('aria-label', t('ui.today'));
      syncTodayHeader(M.TODAY);
      sig = null;
      settle();
      render();
    });
  } catch (_) {}

  function scrubLock() {
    clearTimeout(timer);
    timer = 0;
    comp = false;
    busy = false;
    again = false;
    stop();
    waves.length = 0;
    charge = 0;
    paneRect = null;
    st = 'empty';
    base = '';
    prev = '';
    sig = null;
    full = false;
    nt.value = '';
    td.dataset.st = 'empty';
    stEl.textContent = '';
    rt.hidden = true;
    ct.textContent = '';
    dnEl.textContent = '';
    dlSubEl.textContent = '';
    meta.textContent = '';
    lst.textContent = '';
    emp.hidden = true;
    if (ctx && cv) {
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.clearRect(0, 0, cv.width, cv.height);
    }
  }
  if (typeof core.registerLockScrub === 'function') {
    core.registerLockScrub('journal', scrubLock);
  }

  return {
    size,
    afterEnter,
    setSY(y) {
      const v = +y;
      if (isFinite(v)) {
        const dy = sy - v;
        sy = v;
        if (paneRect) {
          paneRect.top += dy;
          paneRect.bottom += dy;
        } else if (!entering() && pane) {
          paneRect = cpRect(pane.getBoundingClientRect());
        }
      }
    },
    resetView() {
      sy = 0;
      sy0 = 0;
      wasEntering = false;
      paneRect = null;
    },
    refresh: render
  };
}

(function () {
  'use strict';
  var done = new WeakSet();
  function bind() {
    var b = document.getElementById('jrn');
    if (!b) return false;
    if (done.has(b)) return true;
    done.add(b);
    b.addEventListener('click', function (e) {
      if (typeof core === 'undefined' || !core || typeof core.nav !== 'function') return;
      var x = e.clientX,
        y = e.clientY;
      if (!x && !y) {
        var r = b.getBoundingClientRect();
        x = r.left + r.width / 2;
        y = r.top + r.height / 2;
      }
      if (typeof core.fx === 'function' && !matchMedia('(prefers-reduced-motion:reduce)').matches) {
        core.fx({ type: 'ring', x: x, y: y, dur: 900 });
      }
      core.nav(5, { origin: { x: x, y: y } });
    });
    return true;
  }
  if (!bind() && document.readyState === 'loading') document.addEventListener('DOMContentLoaded', bind, { once: true });
})();
