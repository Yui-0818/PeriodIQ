/* ===== insights.chart.js =====
 * Insights page unified single-glass observatory charts:
 * 1) Cycle length trend curve (#chart)
 * 2) 30-day monochrome Resting Heart Rate Fritsch-Carlson Hermite spline (#rhr-chart)
 * 3) Bare unboxed hairline RHR silhouette waveform (#rhr-mini, on-demand draw, 0 idle rAF)
 */
const InsightsChart = (core, PG, state) => {
  const gauss = (d, s) => Math.exp((-d * d) / (2 * s * s)),
    fin = Number.isFinite;
  const fmt = (d, o = { month: 'short', day: 'numeric' }) => core.i18n.date(state.B0 + d, o);

  const L = 46,
    RR = 20,
    T = 70,
    BM = 64,
    X = d => L + ((state.cw - L - RR) * d) / state.DOM,
    Y = v => T + (state.CHH - T - BM) * (1 - (v - state.Y0) / Math.max(1, state.Y1 - state.Y0)),
    YA = state.CHH - BM,
    dayOf = x => state.clamp(((x - L) / (state.cw - L - RR)) * state.DOM, 0, state.DOM);
  const val = d => {
    if (d <= state.CH[0].d) return state.CH[0].len;
    for (let i = 1; i < state.CH.length; i++) {
      if (d <= state.CH[i].d) {
        const a = state.CH[i - 1],
          b = state.CH[i],
          dx = b.d - a.d;
        if (!(dx > 0)) return a.len;
        const u = (d - a.d) / dx;
        return a.len + ((b.len - a.len) * (1 - Math.cos(u * Math.PI))) / 2;
      }
    }
    return state.CH[state.CH.length - 1].len;
  };
  const plw = (n, b) => core.i18n.t(core.i18n.plural(n, b), { n });
  const capText = p => {
    const A = state.AV,
      d = p.len - A,
      ad = Math.abs(d);
    const dev = fin(A)
      ? (d == 0
          ? core.i18n.t('ins.capExact', { av: A })
          : d > 0
            ? core.i18n.t('ins.capLonger', { ad, d: plw(ad, 'ui.dayW'), av: A })
            : core.i18n.t('ins.capShorter', { ad, d: plw(ad, 'ui.dayW'), av: A })
        ).replace(/^[\s—–-]+/, '')
      : '';
    const band = (
      p.len < state.T0 || p.len > state.T1
        ? core.i18n.t('ins.capOut', { a: state.T0, b: state.T1 })
        : core.i18n.t('ins.capIn', { a: state.T0, b: state.T1 })
    ).replace(/^[,，\s]+/, dev ? ' · ' : '');
    const out = dev + band;
    return out ? out.charAt(0).toUpperCase() + out.slice(1) : '';
  };

  let amp = 0,
    av = 0,
    snapT = -9,
    tv = 0,
    tipY = 12,
    blank = 0,
    tipW = 0,
    tipH = 0,
    tipDirty = true;
  const glowSp = document.createElement('canvas');
  glowSp.width = glowSp.height = 64;
  let gInk = '';
  const stampGlow = (c, x, y, r, a) => {
    if (a <= 0.002 || r <= 0.01) return;
    const k = state.ink || '255,255,255';
    if (gInk !== k) {
      gInk = k;
      const gx = glowSp.getContext('2d'),
        gr = gx.createRadialGradient(32, 32, 0, 32, 32, 32);
      gx.clearRect(0, 0, 64, 64);
      gr.addColorStop(0, `rgba(${k},1)`);
      gr.addColorStop(1, `rgba(${k},0)`);
      gx.fillStyle = gr;
      gx.fillRect(0, 0, 64, 64);
    }
    c.globalAlpha = state.clamp(a);
    c.drawImage(glowSp, x - r, y - r, r * 2, r * 2);
    c.globalAlpha = 1;
  };

  function selText(i, dir = 1) {
    const p = state.CH[i];
    if (!p) return;
    state.roll(state.$('#t1'), `${fmt(p.d)} · ${plw(p.len, 'ui.day')}`, dir);
    state.roll(
      state.$('#t2'),
      core.i18n.t('ins.capN', { n: p.n, t: state.NC }) + (fin(state.AV) ? core.i18n.t('ins.capAvg', { av: state.AV }) : ''),
      dir
    );
    state.roll(state.$('#cap'), capText(p), dir);
    tipDirty = true;
  }

  function setSel(i, emitWave = true) {
    if (!state.CH.length) return;
    const prev = state.selI;
    state.selI = state.clamp(i, 0, state.CH.length - 1);
    state.selActive = true;
    snapT = state.now;
    const p = state.CH[state.selI];
    if (emitWave && p && state.cw$) {
      const r = state.cw$.getBoundingClientRect();
      state.wave(r.left + X(p.d), r.top + Y(p.len));
      core.buzz(6);
    }
    selText(state.selI, state.selI >= prev ? 1 : -1);
  }

  function mv(e) {
    if (state.obsMode === 'rhr' || state.CH.length < 2) return;
    const r = state.cv.getBoundingClientRect(),
      x = state.clamp(e.clientX - r.left, L, state.cw - RR);
    state.ttx = x;
    state.hold = true;
    let b = 0,
      bd = 1e9;
    state.CH.forEach((p, i) => {
      const d = Math.abs(X(p.d) - x);
      if (d < bd) {
        bd = d;
        b = i;
      }
    });
    if (b != state.selI) setSel(b, true);
  }
  state.cv.addEventListener('pointerdown', mv);
  state.cv.addEventListener('pointermove', mv);
  ['pointerup', 'pointercancel'].forEach(k =>
    state.cv.addEventListener(k, e => {
      if (e.pointerType !== 'mouse') state.hold = false;
    })
  );
  state.cv.addEventListener('pointerleave', () => (state.hold = false));

  const KEY = { ArrowLeft: -1, ArrowDown: -1, ArrowRight: 1, ArrowUp: 1 };
  state.cv.addEventListener('keydown', e => {
    if (state.obsMode === 'rhr') return;
    const n = state.CH.length;
    if (n < 2) return;
    const k = e.key;
    let j = k in KEY ? state.selI + KEY[k] : k == 'Home' ? 0 : k == 'End' ? n - 1 : null;
    if (j === null) return;
    e.preventDefault();
    j = state.clamp(j, 0, n - 1);
    state.hold = false;
    if (j != state.selI) setSel(j, true);
  });

  let cycLut = null,
    cycLutLen = 0,
    cycLutKey = '';
  function ensureCycLut() {
    const ch = state.CH,
      w = Math.ceil(state.cw);
    if (ch.length < 2 || w < 2) return false;
    const ptsSig = ch.map(p => p.d + ':' + p.len).join(','),
      key = `${w}|${state.CHH}|${state.Y0}|${state.Y1}|${state.DOM}|${ch.length}|${ptsSig}`;
    if (cycLutKey === key && cycLut && cycLutLen > w) return true;
    if (!cycLut || cycLut.length <= w) cycLut = new Float32Array(w + 2);
    cycLutLen = w + 1;
    for (let x = 0; x <= w; x++) cycLut[x] = Y(val(dayOf(x)));
    cycLutKey = key;
    return true;
  }
  const cyBase = x => {
    const ix = x <= 0 ? 0 : x >= cycLutLen - 2 ? cycLutLen - 2 : x | 0;
    const f = x - ix;
    return cycLut[ix] + (cycLut[ix + 1] - cycLut[ix]) * (f < 0 ? 0 : f > 1 ? 1 : f);
  };

  function drawChart(t, dt) {
    if (state.CH.length < 2) {
      if (!blank) {
        const k = state.cx2;
        k.setTransform(1, 0, 0, 1, 0, 0);
        k.clearRect(0, 0, state.cv.width, state.cv.height);
        blank = 1;
      }
      return;
    }
    blank = 0;
    const c = state.cx2,
      rd = state.reduce,
      tm = rd ? 0 : t,
      hasLut = ensureCycLut();
    c.setTransform(state.dpr, 0, 0, state.dpr, 0, 0);
    c.clearRect(0, 0, state.cw, state.CHH);
    c.lineCap = 'round';
    const tgt = state.hold ? state.ttx : X(state.CH[state.selI].d);
    if (rd) {
      state.trx = tgt;
      amp = av = 0;
    } else {
      state.trx += (tgt - state.trx) * (1 - Math.exp(-dt * (state.hold ? 22 : 7)));
      av += ((state.hold ? 11 : 0) - amp) * 160 * dt - av * 12 * dt;
      amp += av * dt;
    }
    for (let i = 0; i < state.CH.length; i++) {
      const g = Math.max(i == state.selI ? 1 : 0, state.hold ? gauss(X(state.CH[i].d) - state.trx, 70) * 0.85 : 0);
      state.lit[i] += (Math.max(g, 0.1) - state.lit[i]) * (rd ? 1 : 1 - Math.exp(-dt * 9));
    }
    const dy = x => -amp * gauss(x - state.trx, 34) * (0.7 + 0.3 * Math.cos((x - state.trx) / 16 - tm * 9)),
      cy = x => (hasLut ? cyBase(x) : Y(val(dayOf(x)))) + dy(x);
    const y35 = Y(state.T1),
      y21 = Y(state.T0);
    c.fillStyle = state.ik(0.035);
    c.fillRect(L, y35, state.cw - L - RR, y21 - y35);
    c.lineWidth = 0.6;
    c.setLineDash([2, 4]);
    c.strokeStyle = state.ik(0.34);
    [y35, y21].forEach(y => {
      c.beginPath();
      c.moveTo(L, y);
      c.lineTo(state.cw - RR, y);
      c.stroke();
    });
    c.setLineDash([]);
    const hA = fin(state.AV),
      ya = hA ? Y(state.AV) : -99;
    c.font = core.canvasFont(600, 11, 'Inter,system-ui,sans-serif', { cjk: false });
    c.textAlign = 'right';
    c.textBaseline = 'middle';
    c.fillStyle = state.ik(0.5);
    if (Math.abs(y35 - ya) >= 14) c.fillText(state.T1, L - 10, y35);
    if (Math.abs(y21 - ya) >= 14) c.fillText(state.T0, L - 10, y21);
    if (hA) {
      c.font = core.canvasFont(800, 16, 'Inter,system-ui,sans-serif', { cjk: false });
      c.fillStyle = state.ik(0.95);
      c.fillText(state.AV, L - 10, ya);
    }
    c.font = core.canvasFont(600, 9.5, 'Inter,system-ui,sans-serif');
    c.textAlign = 'left';
    c.fillStyle = state.ik(0.4);
    try {
      c.letterSpacing = '1.4px';
    } catch (_) {}
    c.fillText(core.i18n.t('ins.typical'), L + 8, y35 + 13);
    try {
      c.letterSpacing = '0px';
    } catch (_) {}

    for (let d = 0; d <= state.DOM; d++) {
      const x = X(d),
        rec = state.RECD.includes(d),
        wk = d % 7 == 0,
        g = gauss(x - state.trx, 38) * (state.hold ? 1 : 0.5),
        h = (rec ? 16 : wk ? 9 : 4.5) + 8 * g;
      c.strokeStyle = state.ik((rec ? 0.7 : wk ? 0.4 : 0.22) + 0.5 * g);
      c.lineWidth = rec ? 1.2 : 0.7;
      c.beginPath();
      c.moveTo(x, YA + 6);
      c.lineTo(x, YA + 6 + h);
      c.stroke();
    }

    c.textBaseline = 'middle';
    c.font = core.canvasFont(700, 10.5, 'Inter,system-ui,sans-serif');
    const ly = YA + 36,
      todayLbl = core.i18n.t('ins.todayLbl'),
      tx = X(state.clamp(state.TD, 0, state.DOM)) + 4,
      tw = c.measureText(todayLbl).width,
      taken = [[tx - tw, tx]];
    c.textAlign = 'right';
    c.fillStyle = state.ik(0.55);
    c.fillText(todayLbl, tx, ly);
    c.textAlign = 'left';
    for (let i = state.RECD.length - 1; i >= 0; i--) {
      const d = state.RECD[i],
        s = fmt(d),
        w = c.measureText(s).width,
        x0 = i == 0 ? X(d) - 2 : X(d) - w / 2;
      if (x0 < 2 || x0 + w > state.cw - 2 || taken.some(q => x0 < q[1] + 4 && x0 + w > q[0] - 4)) continue;
      taken.push([x0, x0 + w]);
      c.fillStyle = state.ik(i == 0 ? 0.35 : 0.45 + 0.55 * (state.lit[i - 1] || 0));
      c.fillText(s, x0, ly);
    }

    const g1 = c.createLinearGradient(state.trx - 44, 0, state.trx + 44, 0);
    g1.addColorStop(0, state.ik(0));
    g1.addColorStop(0.5, state.ik(0.09 * (state.hold ? 1 : 0.45)));
    g1.addColorStop(1, state.ik(0));
    c.fillStyle = g1;
    c.fillRect(state.trx - 44, T - 26, 88, YA - T + 26);
    const g2 = c.createLinearGradient(0, T - 26, 0, YA);
    g2.addColorStop(0, state.ik(0));
    g2.addColorStop(0.35, state.ik(0.7));
    g2.addColorStop(1, state.ik(0.12));
    c.strokeStyle = g2;
    c.lineWidth = 1;
    c.beginPath();
    c.moveTo(state.trx, T - 26);
    c.lineTo(state.trx, YA);
    c.stroke();

    state.CH.forEach((p, i) => {
      const x = X(p.d);
      c.strokeStyle = state.ik(0.15 + 0.5 * state.lit[i]);
      c.lineWidth = 0.8;
      c.setLineDash([1, 3]);
      c.beginPath();
      c.moveTo(x, cy(x) + 8);
      c.lineTo(x, YA + 4);
      c.stroke();
      c.setLineDash([]);
    });

    const xa = X(state.CH[0].d) - 12,
      xl = X(state.CH[state.CH.length - 1].d),
      path = (a, b) => {
        c.beginPath();
        for (let x = a; x <= b; x += 3) {
          const y = cy(x);
          x == a ? c.moveTo(x, y) : c.lineTo(x, y);
        }
        c.lineTo(b, cy(b));
        c.stroke();
      };
    c.strokeStyle = state.ik(0.09);
    c.lineWidth = 7;
    path(xa, xl);
    c.strokeStyle = state.ik(0.95);
    c.lineWidth = 1.6;
    path(xa, xl);
    c.strokeStyle = state.ik(0.45);
    c.lineWidth = 1.1;
    c.setLineDash([2, 5]);
    path(xl, state.cw - RR);
    c.setLineDash([]);
    c.strokeStyle = state.ik(1);
    c.lineWidth = 2.8;
    path(state.clamp(state.trx - 42, xa, xl), state.clamp(state.trx + 42, xa, xl));
    for (let i = 0; i < 20; i++) {
      const u = (tm * 0.05 + i / 20) % 1,
        x = xa + (xl - xa) * u;
      c.fillStyle = state.ik(0.55 * (0.3 + gauss(x - state.trx, 60)));
      c.beginPath();
      c.arc(x, cy(x), 1.1 + gauss(x - state.trx, 50), 0, 7);
      c.fill();
    }

    state.CH.forEach((p, i) => {
      const x = X(p.d),
        y = cy(x),
        l = state.lit[i],
        fl = rd ? 0 : Math.exp(-(t - snapT) * 3.2) * (i == state.selI),
        r = 6 + 7 * l + 5 * fl;
      stampGlow(c, x, y, 34 * (0.4 + l), 0.55 * l + 0.12);
      c.strokeStyle = state.ik(0.5 + 0.5 * l);
      c.lineWidth = 0.9;
      c.beginPath();
      c.arc(x, y, r + 6, 0, 7);
      c.stroke();
      for (let k = 0; k < 8; k++) {
        const a = (k * Math.PI) / 4 + tm * 0.15,
          r1 = r + 9,
          r2 = r + 9 + (k % 2 ? 5 : 12) * l;
        c.strokeStyle = state.ik(0.6 * l);
        c.beginPath();
        c.moveTo(x + Math.cos(a) * r1, y + Math.sin(a) * r1);
        c.lineTo(x + Math.cos(a) * r2, y + Math.sin(a) * r2);
        c.stroke();
      }
      if (i == state.selI) {
        for (let j = 0; j < 3; j++) {
          const u = (tm * 0.6 + j / 3) % 1;
          c.strokeStyle = state.ik(0.5 * (1 - u) * l);
          c.beginPath();
          c.arc(x, y, r + 8 + 26 * u, 0, 7);
          c.stroke();
        }
      }
      c.fillStyle = state.ik(0.7 + 0.3 * l);
      state.sp(c, x, y, r, 1);
    });

    {
      const y = cy(state.trx);
      stampGlow(c, state.trx, y, 20, 0.6);
      c.fillStyle = state.ik(1);
      c.beginPath();
      c.arc(state.trx, y, 3.4, 0, 7);
      c.fill();
      if (state.hold) {
        c.font = core.canvasFont(700, 10.5, 'Inter,system-ui,sans-serif');
        const s = fmt(Math.round(dayOf(state.trx))),
          w = c.measureText(s).width + 18,
          bx = state.clamp(state.trx, L + w / 2, state.cw - RR - w / 2);
        c.textAlign = 'center';
        c.fillStyle = state.ik(1);
        c.beginPath();
        if (typeof c.roundRect === 'function') c.roundRect(bx - w / 2, state.CHH - 22, w, 18, 9);
        else c.rect(bx - w / 2, state.CHH - 22, w, 18);
        c.fill();
        const isDay = state.root.dataset.theme === 'astral_day' || state.root.dataset.theme === 'light';
        c.fillStyle = `rgb(${isDay ? '255,255,255' : '0,0,0'})`;
        c.fillText(s, bx, state.CHH - 13);
      }
    }

    const wasTipZero = !tipW;
    if (tipDirty || !tipW) {
      tipW = state.tip.offsetWidth;
      tipH = state.tip.offsetHeight;
      if (tipW) tipDirty = false;
    }
    const w = tipW,
      tt = state.clamp(X(state.CH[state.selI].d), w / 2 + 10, state.cw - w / 2 - 10);
    if (rd || (wasTipZero && w > 0)) {
      tv = 0;
      state.tipX = tt;
      tipY = state.hold ? 4 : 12;
    } else {
      tv += ((tt - state.tipX) * 220 - tv * 20) * dt;
      state.tipX += tv * dt;
      tipY += ((state.hold ? 4 : 12) - tipY) * (1 - Math.exp(-dt * 10));
    }
    state.tip.style.transform = `translate(${state.tipX - w / 2}px,${tipY}px) scaleX(${1 + Math.min(0.18, Math.abs(tv) / 2600)})`;
    state.tip.classList.remove('x-off');
    const sx = X(state.CH[state.selI].d);
    c.strokeStyle = state.ik(0.5);
    c.lineWidth = 0.8;
    c.setLineDash([1, 3]);
    c.beginPath();
    c.moveTo(state.tipX, tipY + tipH);
    c.lineTo(sx, cy(sx) - r2(state.selI));
    c.stroke();
    c.setLineDash([]);
  }
  const r2 = i => 20 + 7 * state.lit[i];

  // ---- Resting Heart Rate (PPG RHR) 30-day Astral Monochrome Curve ----
  const R = state.RHR,
    rhrCv = state.rhrCv,
    rhrCtx = state.rhrCtx,
    rhrTip = state.rhrTip;
  const RL = 44,
    RR2 = 24,
    RT = 66,
    RBM = 56,
    RX = n => RL + ((R.cw - RL - RR2) * (n - R.winStart)) / Math.max(1, R.winEnd - R.winStart),
    RY = v => RT + (R.H - RT - RBM) * (1 - (v - R.y0) / Math.max(1, R.y1 - R.y0)),
    rDayOf = x =>
      R.winStart + state.clamp((x - RL) / Math.max(1, R.cw - RL - RR2), 0, 1) * Math.max(1, R.winEnd - R.winStart);
  let rTangents = [],
    rhrLut = null,
    rhrLutLen = 0,
    rhrLutKey = '',
    rPtSet = new Set();
  function buildRhrSpline() {
    rhrLutKey = '';
    rPtSet.clear();
    const pts = R.pts,
      n = pts.length;
    for (let i = 0; i < n; i++) rPtSet.add(pts[i].n);
    rTangents = new Array(n).fill(0);
    if (n < 2) return;
    const h = new Array(n - 1),
      d = new Array(n - 1);
    for (let i = 0; i < n - 1; i++) {
      h[i] = Math.max(1e-6, pts[i + 1].n - pts[i].n);
      d[i] = (pts[i + 1].v - pts[i].v) / h[i];
    }
    rTangents[0] = d[0];
    rTangents[n - 1] = d[n - 2];
    for (let i = 1; i < n - 1; i++) {
      if (d[i - 1] * d[i] <= 0) {
        rTangents[i] = 0;
      } else {
        const w1 = 2 * h[i] + h[i - 1],
          w2 = h[i] + 2 * h[i - 1];
        rTangents[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i]);
      }
    }
    for (let i = 0; i < n - 1; i++) {
      if (Math.abs(d[i]) < 1e-9) {
        rTangents[i] = 0;
        rTangents[i + 1] = 0;
      } else {
        const a = rTangents[i] / d[i],
          b = rTangents[i + 1] / d[i],
          s2 = a * a + b * b;
        if (s2 > 9) {
          const tau = 3 / Math.sqrt(s2);
          rTangents[i] = tau * a * d[i];
          rTangents[i + 1] = tau * b * d[i];
        }
      }
    }
  }
  const rVal = d => {
    const pts = R.pts,
      n = pts.length;
    if (!n) return 0;
    if (n === 1 || d <= pts[0].n) return pts[0].v;
    if (d >= pts[n - 1].n) return pts[n - 1].v;
    if (rTangents.length !== n) buildRhrSpline();
    for (let i = 0; i < n - 1; i++) {
      if (d <= pts[i + 1].n) {
        const a = pts[i],
          b = pts[i + 1],
          h = Math.max(1e-6, b.n - a.n),
          u = (d - a.n) / h,
          u2 = u * u,
          u3 = u2 * u;
        return (
          (2 * u3 - 3 * u2 + 1) * a.v +
          (u3 - 2 * u2 + u) * h * rTangents[i] +
          (-2 * u3 + 3 * u2) * b.v +
          (u3 - u2) * h * rTangents[i + 1]
        );
      }
    }
    return pts[n - 1].v;
  };
  const fmtBpm = v => (Math.abs(v - Math.round(v)) < 0.05 ? String(Math.round(v)) : v.toFixed(1));
  const deltaLabel = (v, base) => {
    const d = fin(base) ? v - base : 0;
    if (Math.abs(d) < 0.15) return core.i18n.t('ins.rhrDeltaEq');
    const mag = Math.abs(d).toFixed(1);
    return d > 0 ? core.i18n.t('ins.rhrDeltaPos', { v: mag }) : core.i18n.t('ins.rhrDeltaNeg', { v: mag });
  };
  const sqiPct = sqi => (fin(sqi) ? Math.round(state.clamp(sqi <= 1 ? sqi * 100 : sqi, 0, 100)) : null);

  let rBlank = 1,
    rSnapT = -9,
    rAmp = 0,
    rAv = 0,
    rTv = 0,
    rTipY = 10,
    rTipW = 0,
    rTipH = 0,
    rTipDirty = true;

  function rhrSelText(i, dir = 1) {
    const p = R.pts[i];
    if (!p) return;
    const dStr = core.i18n.date(p.n, { month: 'short', day: 'numeric' }),
      vStr = fmtBpm(p.v),
      dl = deltaLabel(p.v, R.baseline),
      q = sqiPct(p.sqi);
    state.roll(state.$('#rhr-t1'), `${dStr} · ${vStr} bpm`, dir);
    state.roll(state.$('#rhr-t2'), q != null ? `${dl} · ${core.i18n.t('ins.rhrSqi', { q })}` : dl, dir);
    const capTxt =
      q != null
        ? core.i18n.t('ins.rhrCapSqi', { d: dStr, v: vStr, delta: dl, q })
        : core.i18n.t('ins.rhrCap', { d: dStr, v: vStr, delta: dl });
    state.roll(state.$('#rhr-cap'), capTxt, dir);
    rTipDirty = true;
  }

  function setRhrSel(i, emitWave = true) {
    const prev = R.selI;
    R.selI = i;
    rSnapT = state.now;
    const p = R.pts[i];
    if (emitWave && p && state.cw$) {
      const r = state.cw$.getBoundingClientRect();
      state.wave(r.left + RX(p.n), r.top + RY(p.v));
      core.buzz(4);
    }
    rhrSelText(i, i >= prev ? 1 : -1);
  }

  function rhrPick(e, fromDown) {
    if (state.obsMode !== 'rhr' || !R.pts.length || !R.cw || !rhrCv) return;
    if (!fromDown && e.pointerType !== 'mouse' && !R.hold) return;
    const r = rhrCv.getBoundingClientRect(),
      x = state.clamp(e.clientX - r.left, RL, R.cw - RR2);
    R.ttx = x;
    if (fromDown || e.pointerType === 'mouse') R.hold = true;
    let b = 0,
      bd = 1e9;
    for (let i = 0; i < R.pts.length; i++) {
      const d = Math.abs(RX(R.pts[i].n) - x);
      if (d < bd) {
        bd = d;
        b = i;
      }
    }
    if (b !== R.selI) setRhrSel(b, true);
    else if (fromDown) {
      rSnapT = state.now;
      const p = R.pts[b];
      if (p && state.cw$) {
        const cr = state.cw$.getBoundingClientRect();
        state.wave(cr.left + RX(p.n), cr.top + RY(p.v));
        core.buzz(4);
      }
    }
  }

  if (rhrCv && rhrCv.tagName === 'CANVAS') {
    rhrCv.addEventListener('pointerdown', e => rhrPick(e, true));
    rhrCv.addEventListener('pointermove', e => rhrPick(e, false));
    ['pointerup', 'pointercancel'].forEach(k =>
      rhrCv.addEventListener(k, e => {
        if (e.pointerType !== 'mouse') R.hold = false;
      })
    );
    rhrCv.addEventListener('pointerleave', () => (R.hold = false));
    rhrCv.addEventListener('keydown', e => {
      if (state.obsMode !== 'rhr') return;
      const n = R.pts.length;
      if (n < 1) return;
      const k = e.key;
      let j = k in KEY ? R.selI + KEY[k] : k === 'Home' ? 0 : k === 'End' ? n - 1 : null;
      if (j === null) return;
      e.preventDefault();
      j = state.clamp(j, 0, n - 1);
      R.hold = false;
      if (j !== R.selI) setRhrSel(j, true);
    });
  }

  function drawRhrMini() {
    const cv = state.rhrMiniCv,
      c = state.rhrMiniCtx;
    if (!cv || !c) return;
    const w = cv.clientWidth,
      h = cv.clientHeight || 42,
      dpr = state.dpr || 1;
    if (!w || !R.pts.length) {
      state.rhrMiniKey = '';
      c.setTransform(1, 0, 0, 1, 0, 0);
      c.clearRect(0, 0, cv.width, cv.height);
      return;
    }
    const pw = Math.round(w * dpr),
      ph = Math.round(h * dpr);
    if (cv.width !== pw || cv.height !== ph) {
      cv.width = pw;
      cv.height = ph;
    }
    const ink = state.ink || '255,255,255',
      ik = a => PIQStarAtlas.ik(ink, a),
      active = state.obsMode === 'rhr',
      padL = 6,
      padR = 10,
      padY = 8,
      pts = R.pts,
      spanD = Math.max(1, R.winEnd - R.winStart),
      mx = n => padL + ((w - padL - padR) * (n - R.winStart)) / spanD,
      my = v => padY + (h - padY * 2) * (1 - (v - R.y0) / Math.max(1, R.y1 - R.y0));

    state.rhrMiniKey = `${ink}|${state.obsMode}|${w}|${dpr}|${pts.length}|${R.baseline}`;

    c.setTransform(dpr, 0, 0, dpr, 0, 0);
    c.clearRect(0, 0, w, h);
    c.lineCap = 'round';
    c.lineJoin = 'round';

    // Hairline dashed baseline floating directly on the starfield
    if (fin(R.baseline)) {
      const yb = my(R.baseline);
      c.strokeStyle = ik(active ? 0.36 : 0.22);
      c.lineWidth = 0.75;
      c.setLineDash([2, 4]);
      c.beginPath();
      c.moveTo(padL, yb);
      c.lineTo(w - padR, yb);
      c.stroke();
      c.setLineDash([]);
    }

    if (pts.length >= 2) {
      const x0 = mx(pts[0].n),
        x1 = mx(pts[pts.length - 1].n),
        step = 1.5;
      const trace = () => {
        c.beginPath();
        c.moveTo(x0, my(pts[0].v));
        for (let x = x0 + step; x < x1; x += step) {
          const dn = R.winStart + ((x - padL) / Math.max(1, w - padL - padR)) * spanD;
          c.lineTo(x, my(rVal(dn)));
        }
        c.lineTo(x1, my(pts[pts.length - 1].v));
        c.stroke();
      };
      if (active) {
        c.strokeStyle = ik(0.14);
        c.lineWidth = 5;
        trace();
      }
      const g = c.createLinearGradient(x0, 0, x1, 0);
      g.addColorStop(0, ik(active ? 0.55 : 0.35));
      g.addColorStop(0.75, ik(active ? 0.94 : 0.72));
      g.addColorStop(1, ik(active ? 1 : 0.88));
      c.strokeStyle = g;
      c.lineWidth = active ? 1.65 : 1.2;
      trace();
    }

    // Luminous terminal star-spark on the latest observation
    const last = pts[pts.length - 1],
      lx = mx(last.n),
      ly = my(last.v);
    PIQStarAtlas.sync(ink);
    PIQStarAtlas.drawGlow(c, ink, lx, ly, active ? 11 : 8, active ? 0.65 : 0.42);
    PIQStarAtlas.drawFlare(c, ink, lx, ly, active ? 4.2 : 3.2, active ? 1 : 0.9);
  }

  function syncRhr() {
    rTipDirty = true;
    rTipW = 0;
    rTipH = 0;
    rTv = 0;
    rAmp = 0;
    rAv = 0;
    buildRhrSpline();
    if (!R.pts.length) {
      if (rhrTip) rhrTip.classList.add('x-off');
      drawRhrMini();
      return;
    }
    R.selI = state.clamp(R.selI, 0, R.pts.length - 1);
    R.lit = R.pts.map((_, i) => (i === R.selI ? 1 : 0));
    const sx = R.cw ? RX(R.pts[R.selI].n) : 0;
    R.trx = R.tipX = R.ttx = sx;
    rhrSelText(R.selI, 1);
    drawRhrMini();
  }

  function resetRhr(clearData) {
    R.hold = false;
    rTv = 0;
    rAmp = 0;
    rAv = 0;
    rTipDirty = true;
    if (clearData) {
      R.pts = [];
      R.lit = [];
      rTangents = [];
      R.selI = 0;
      if (rhrTip) rhrTip.classList.add('x-off');
      if (rhrCtx && rhrCv) {
        rhrCtx.setTransform(1, 0, 0, 1, 0, 0);
        rhrCtx.clearRect(0, 0, rhrCv.width, rhrCv.height);
      }
      if (state.rhrMiniCtx && state.rhrMiniCv) {
        state.rhrMiniCtx.setTransform(1, 0, 0, 1, 0, 0);
        state.rhrMiniCtx.clearRect(0, 0, state.rhrMiniCv.width, state.rhrMiniCv.height);
      }
      rBlank = 1;
    }
  }

  function ensureRhrLut() {
    const pts = R.pts,
      w = Math.ceil(R.cw);
    if (pts.length < 2 || w < 2) return false;
    const ptsSig = pts.map(p => p.n + ':' + p.v).join(','),
      key = `${w}|${R.H}|${R.y0}|${R.y1}|${R.winStart}|${R.winEnd}|${pts.length}|${ptsSig}`;
    if (rhrLutKey === key && rhrLut && rhrLutLen > w) return true;
    if (!rhrLut || rhrLut.length <= w) rhrLut = new Float32Array(w + 2);
    rhrLutLen = w + 1;
    for (let x = 0; x <= w; x++) rhrLut[x] = RY(rVal(rDayOf(x)));
    rhrLutKey = key;
    return true;
  }
  const rBaseY = x => {
    const ix = x <= 0 ? 0 : x >= rhrLutLen - 2 ? rhrLutLen - 2 : x | 0;
    const f = x - ix;
    return rhrLut[ix] + (rhrLut[ix + 1] - rhrLut[ix]) * (f < 0 ? 0 : f > 1 ? 1 : f);
  };

  function drawRhr(t, dt) {
    if (!rhrCtx || !rhrCv) return;
    const pts = R.pts;
    if (!pts.length || !R.cw) {
      if (!rBlank) {
        rhrCtx.setTransform(1, 0, 0, 1, 0, 0);
        rhrCtx.clearRect(0, 0, rhrCv.width, rhrCv.height);
        rBlank = 1;
      }
      if (rhrTip) rhrTip.classList.add('x-off');
      return;
    }
    rBlank = 0;
    const c = rhrCtx,
      ink = state.ink || '255,255,255',
      ik = a => PIQStarAtlas.ik(ink, a),
      rd = state.reduce,
      tm = rd ? 0 : t,
      RYA = R.H - RBM,
      sel = pts[R.selI] || pts[pts.length - 1],
      sx = RX(sel.n),
      sy = RY(sel.v);

    PIQStarAtlas.sync(ink);
    c.setTransform(state.dpr, 0, 0, state.dpr, 0, 0);
    c.clearRect(0, 0, R.cw, R.H);
    c.lineCap = 'round';

    const tgt = R.hold && pts.length > 1 ? state.clamp(R.ttx, RX(pts[0].n), RX(pts[pts.length - 1].n)) : sx;
    if (rd) {
      R.trx = tgt;
      rAmp = rAv = 0;
    } else {
      R.trx += (tgt - R.trx) * (1 - Math.exp(-dt * (R.hold ? 22 : 8)));
      rAv += ((R.hold ? 7.5 : 0) - rAmp) * 165 * dt - rAv * 13 * dt;
      rAmp += rAv * dt;
    }
    for (let i = 0; i < pts.length; i++) {
      const g = i === R.selI ? 1 : R.hold ? gauss(RX(pts[i].n) - R.trx, 54) * 0.72 : 0;
      R.lit[i] = (R.lit[i] || 0) + (Math.max(g, 0.08) - (R.lit[i] || 0)) * (rd ? 1 : 1 - Math.exp(-dt * 10));
    }

    // Horizontal dashed baseline + Y-axis labels
    const yBase = fin(R.baseline) ? RY(R.baseline) : RY(sel.v);
    c.strokeStyle = ik(0.36);
    c.lineWidth = 0.8;
    c.setLineDash([3, 4]);
    c.beginPath();
    c.moveTo(RL, yBase);
    c.lineTo(R.cw - RR2, yBase);
    c.stroke();
    c.setLineDash([]);

    const yTop = RY(R.y1),
      yBot = RY(R.y0);
    c.font = core.canvasFont(600, 10.5, 'Inter,system-ui,sans-serif', { cjk: false });
    c.textAlign = 'right';
    c.textBaseline = 'middle';
    c.fillStyle = ik(0.46);
    if (Math.abs(yTop - yBase) >= 14) c.fillText(String(Math.round(R.y1)), RL - 8, yTop);
    if (Math.abs(yBot - yBase) >= 14) c.fillText(String(Math.round(R.y0)), RL - 8, yBot);
    if (fin(R.baseline)) {
      c.font = core.canvasFont(800, 13.5, 'Inter,system-ui,sans-serif', { cjk: false });
      c.fillStyle = ik(0.94);
      c.fillText(fmtBpm(R.baseline), RL - 8, yBase);
      c.font = core.canvasFont(600, 9, 'Inter,system-ui,sans-serif');
      c.fillStyle = ik(0.42);
      const firstPt = pts[0],
        lastPt = pts[pts.length - 1],
        leftNear = firstPt && RX(firstPt.n) < RL + 52 && Math.abs(RY(firstPt.v) - (yBase - 8)) < 18,
        rightNear = lastPt && RX(lastPt.n) > R.cw - RR2 - 52 && Math.abs(RY(lastPt.v) - (yBase - 8)) < 18;
      if (!rightNear) {
        c.textAlign = 'right';
        c.fillText(core.i18n.t('ins.rhrBaseLbl'), R.cw - RR2 - 2, yBase - 8);
      } else if (!leftNear) {
        c.textAlign = 'left';
        c.fillText(core.i18n.t('ins.rhrBaseLbl'), RL + 6, yBase - 8);
      } else {
        c.textAlign = 'right';
        c.fillText(core.i18n.t('ins.rhrBaseLbl'), R.cw - RR2 - 2, yBase + 12);
      }
    }

    // X-axis daily ticks + cycle markers (period micro-dots, ovulation micro-star)
    for (let d = R.winStart; d <= R.winEnd; d++) {
      const x = RX(d),
        has = rPtSet.has(d),
        wk = (d - R.winStart) % 7 === 0,
        h = has ? 11 : wk ? 7 : 3.5;
      c.strokeStyle = ik(has ? 0.58 : wk ? 0.32 : 0.16);
      c.lineWidth = has ? 1.1 : 0.7;
      c.beginPath();
      c.moveTo(x, RYA + 5);
      c.lineTo(x, RYA + 5 + h);
      c.stroke();
    }
    const mY = RYA + 22;
    if (R.periodDays && R.periodDays.length) {
      for (let i = 0; i < R.periodDays.length; i++) {
        PIQStarAtlas.drawDot(c, ink, RX(R.periodDays[i]), mY, 2.2, 0.78);
      }
    }
    if (fin(R.ovDay)) {
      const ox = RX(R.ovDay);
      c.strokeStyle = ik(0.72);
      c.lineWidth = 0.9;
      c.beginPath();
      c.arc(ox, mY, 4.3, 0, Math.PI * 2);
      c.stroke();
      PIQStarAtlas.drawFlare(c, ink, ox, mY, 3.6, 0.92);
    }

    // X-axis date labels (collision-free)
    c.font = core.canvasFont(700, 10.5, 'Inter,system-ui,sans-serif');
    c.textBaseline = 'middle';
    const ly = RYA + 39,
      taken = [],
      putLbl = (dayN, align, a) => {
        const s =
            dayN === core.m.TODAY
              ? core.i18n.t('ins.todayLbl')
              : core.i18n.date(dayN, { month: 'short', day: 'numeric' }),
          w = c.measureText(s).width,
          xc = RX(dayN),
          x0 = align === 'right' ? Math.min(R.cw - 4 - w, xc - w + 4) : align === 'left' ? Math.max(4, xc - 2) : xc - w / 2;
        if (x0 < 2 || x0 + w > R.cw - 2 || taken.some(q => x0 < q[1] + 6 && x0 + w > q[0] - 6)) return;
        taken.push([x0, x0 + w]);
        c.textAlign = 'left';
        c.fillStyle = ik(a);
        c.fillText(s, x0, ly);
      };
    putLbl(R.winEnd, 'right', 0.58);
    putLbl(R.winStart, 'left', 0.44);
    if (pts.length > 1) putLbl(Math.round((R.winStart + R.winEnd) / 2), 'center', 0.38);

    // Fluid monotone cubic Hermite ribbon + feathered aura + drifting starlight motes
    const hasRLut = pts.length >= 2 && ensureRhrLut(),
      rDy = x => -rAmp * gauss(x - R.trx, 36) * (0.72 + 0.28 * Math.cos((x - R.trx) / 18 - tm * 7.5)),
      rCy = x => (hasRLut ? rBaseY(x) : RY(rVal(rDayOf(x)))) + rDy(x),
      selY = sy + rDy(sx);
    if (pts.length >= 2) {
      const x0 = RX(pts[0].n),
        x1 = RX(pts[pts.length - 1].n),
        spanX = Math.max(1, x1 - x0),
        step = 1.5;
      c.lineJoin = 'round';
      c.beginPath();
      c.moveTo(x0, RYA);
      for (let x = x0; x < x1; x += step) c.lineTo(x, rCy(x));
      c.lineTo(x1, rCy(x1));
      c.lineTo(x1, RYA);
      c.closePath();
      const fg = c.createLinearGradient(0, RT, 0, RYA);
      fg.addColorStop(0, ik(0.11));
      fg.addColorStop(0.68, ik(0.035));
      fg.addColorStop(1, ik(0));
      c.fillStyle = fg;
      c.fill();

      const traceRibbon = () => {
        c.beginPath();
        c.moveTo(x0, rCy(x0));
        for (let x = x0 + step; x < x1; x += step) c.lineTo(x, rCy(x));
        c.lineTo(x1, rCy(x1));
        c.stroke();
      };

      const fTr = state.clamp((R.trx - x0) / spanX, 0, 1),
        fLo = Math.max(0, fTr - 0.28),
        fHi = Math.min(1, fTr + 0.28);

      const haloG = c.createLinearGradient(x0, 0, x1, 0);
      haloG.addColorStop(0, ik(0.035));
      haloG.addColorStop(fLo, ik(0.055));
      haloG.addColorStop(fTr, ik(0.16));
      haloG.addColorStop(fHi, ik(0.055));
      haloG.addColorStop(1, ik(0.05));
      c.strokeStyle = haloG;
      c.lineWidth = 7.5;
      traceRibbon();

      const lineG = c.createLinearGradient(x0, 0, x1, 0);
      lineG.addColorStop(0, ik(0.56));
      lineG.addColorStop(fLo, ik(0.84));
      lineG.addColorStop(fTr, ik(1));
      lineG.addColorStop(fHi, ik(0.88));
      lineG.addColorStop(1, ik(0.92));
      c.strokeStyle = lineG;
      c.lineWidth = 1.75;
      traceRibbon();

      const crestG = c.createLinearGradient(R.trx - 58, 0, R.trx + 58, 0);
      crestG.addColorStop(0, ik(0));
      crestG.addColorStop(0.5, ik(0.88));
      crestG.addColorStop(1, ik(0));
      c.strokeStyle = crestG;
      c.lineWidth = 2.6;
      traceRibbon();

      if (!rd) {
        for (let i = 0; i < 14; i++) {
          const u = (tm * 0.048 + i / 14) % 1,
            mx = x0 + spanX * u,
            edgeFade = Math.sin(u * Math.PI),
            prox = gauss(mx - R.trx, 56);
          c.fillStyle = ik(edgeFade * (0.24 + 0.54 * prox));
          c.beginPath();
          c.arc(mx, rCy(mx), 0.95 + 1.05 * prox, 0, Math.PI * 2);
          c.fill();
        }
      }

      const isDay = state.root.dataset.theme === 'astral_day' || state.root.dataset.theme === 'light',
        bgRgb = isDay ? '255,255,255' : '0,0,0';
      for (let i = 0; i < pts.length; i++) {
        if (i === R.selI) continue;
        const p = pts[i],
          px = RX(p.n),
          py = rCy(px),
          lit = R.lit[i] || 0,
          pr = 1.8 + 0.9 * lit;
        c.fillStyle = `rgb(${bgRgb})`;
        c.beginPath();
        c.arc(px, py, pr + 0.4, 0, Math.PI * 2);
        c.fill();
        c.strokeStyle = ik(0.46 + 0.46 * lit);
        c.lineWidth = 1.1;
        c.beginPath();
        c.arc(px, py, pr, 0, Math.PI * 2);
        c.stroke();
        if (lit > 0.25) {
          c.fillStyle = ik(0.75 * lit);
          c.beginPath();
          c.arc(px, py, pr * 0.52, 0, Math.PI * 2);
          c.fill();
        }
      }
    }

    const dg = c.createLinearGradient(0, RT - 14, 0, RYA);
    dg.addColorStop(0, ik(0));
    dg.addColorStop(0.35, ik(0.55));
    dg.addColorStop(1, ik(0.14));
    c.strokeStyle = dg;
    c.lineWidth = 0.9;
    c.beginPath();
    c.moveTo(sx, RT - 14);
    c.lineTo(sx, RYA);
    c.stroke();

    const fl = rd ? 0 : Math.exp(-(t - rSnapT) * 3.4),
      orbR = (pts.length === 1 ? 8.5 : 7.2) + 3 * fl;
    PIQStarAtlas.drawGlow(c, ink, sx, selY, pts.length === 1 ? 32 : 24, 0.56);
    c.strokeStyle = ik(0.68);
    c.lineWidth = 0.9;
    c.beginPath();
    c.arc(sx, selY, orbR + 4.5, 0, Math.PI * 2);
    c.stroke();
    if (!rd) {
      for (let j = 0; j < 2; j++) {
        const u = (tm * 0.44 + j * 0.5) % 1;
        c.strokeStyle = ik(0.34 * (1 - u));
        c.beginPath();
        c.arc(sx, selY, orbR + 5 + 20 * u, 0, Math.PI * 2);
        c.stroke();
      }
    }
    PIQStarAtlas.drawFlare(c, ink, sx, selY, orbR, 0.98);

    if (rhrTip) {
      const wasRZero = !rTipW;
      if (rTipDirty || !rTipW) {
        rTipW = rhrTip.offsetWidth;
        rTipH = rhrTip.offsetHeight;
        if (rTipW) rTipDirty = false;
      }
      if (rTipW) {
        const tt = state.clamp(sx, rTipW / 2 + 10, R.cw - rTipW / 2 - 10);
        if (rd || wasRZero) {
          rTv = 0;
          R.tipX = tt;
          rTipY = R.hold ? 4 : 10;
        } else {
          rTv += ((tt - R.tipX) * 220 - rTv * 20) * dt;
          R.tipX += rTv * dt;
          rTipY += ((R.hold ? 4 : 10) - rTipY) * (1 - Math.exp(-dt * 10));
        }
        rhrTip.style.transform = `translate(${(R.tipX - rTipW / 2).toFixed(1)}px,${rTipY.toFixed(1)}px)`;
        rhrTip.classList.remove('x-off');
        if (selY - orbR - 8 > rTipY + rTipH) {
          c.strokeStyle = ik(0.45);
          c.lineWidth = 0.8;
          c.setLineDash([1, 3]);
          c.beginPath();
          c.moveTo(R.tipX, rTipY + rTipH);
          c.lineTo(sx, selY - orbR - 7);
          c.stroke();
          c.setLineDash([]);
        }
      }
    }
  }

  return { drawChart, selText, setSel, X, drawRhr, drawRhrMini, syncRhr, resetRhr, rhrSelText };
};
