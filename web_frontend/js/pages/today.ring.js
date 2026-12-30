/* ===== today.ring.js =====
 * Today page starfield, 3D tilted star-orbit ring, and deterministic particle bands.
 * De-gendered (ovWin / ov), dynamic TODAY/CL reading, full native rAF rendering.
 */
const TodayRing = (core, PG, state) => {
  const sp = (c, x, y, r, f) => {
    c.beginPath();
    c.moveTo(x, y - r);
    c.quadraticCurveTo(x, y, x + r, y);
    c.quadraticCurveTo(x, y, x, y + r);
    c.quadraticCurveTo(x, y, x - r, y);
    c.quadraticCurveTo(x, y, x, y - r);
    f ? c.fill() : c.stroke();
  };
  const D = Math.PI / 180,
    eoo = u => 1 - Math.pow(1 - Math.min(1, Math.max(0, u)), 3);
  const S = Array.from({ length: 230 }, (_, i) => ({
    x: state.rnd(i, 1),
    y: state.rnd(i, 2),
    z: 0.15 + state.rnd(i, 3) * 0.85,
    p: state.rnd(i, 4) * 6.28,
    k: state.rnd(i, 5) > 0.93
  }));
  let qs = 1,
    ema = 0.0167,
    lastR = 0,
    predTxKey = '',
    predTxW = 0,
    selTxKey = '',
    selTxW = 0;
  const DUST_CAP = 420,
    dHead = new Int16Array(16),
    dNext = new Int16Array(DUST_CAP),
    dX = new Float32Array(DUST_CAP),
    dY = new Float32Array(DUST_CAP),
    dS = new Float32Array(DUST_CAP),
    ringPts = Array.from({ length: 72 }, () => [0, 0, 0, 0]),
    _q1 = [0, 0, 0, 0],
    _q2 = [0, 0, 0, 0],
    _q3 = [0, 0, 0, 0],
    _gObj = { R: 0, cx: 0, cy: 0, cT: 1, cR: 1, sR: 0, pts: ringPts };
  const nwEl = PG.querySelector('#nw');
  const stampGlow = (c, x, y, r, a) => {
    PIQStarAtlas.drawGlow(c, state.ink, x, y, r, a);
  };

  function drawSky(t) {
    const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null,
      trans = !!(perf && perf.isTransitioning()),
      expanding = !!(perf && perf.isExpanding && perf.isExpanding()),
      lightMode = trans || expanding,
      r = state.sr || state.stage.getBoundingClientRect(),
      cx = r.left + r.width / 2,
      cy = r.top + r.height / 2,
      sy = state.scrollY * 0.08,
      sdpr = state.skyDpr || state.dpr;
    const ik = a => PIQStarAtlas.ik(state.ink, a),
      nRips = lightMode ? 0 : state.rips.length;
    state.sc.setTransform(sdpr, 0, 0, sdpr, 0, 0);
    state.sc.clearRect(0, 0, state.SW, state.SH);
    state.sc.lineCap = 'round';
    PIQStarAtlas.sync(state.ink);
    for (let si = 0, sn = S.length; si < sn; si++) {
      const s = S[si],
        x = s.x * state.SW - (state.spx - 0.5) * 54 * s.z,
        y =
          (((s.y * state.SH - sy * s.z) % state.SH) + state.SH) % state.SH -
          (state.spy - 0.5) * 54 * s.z,
        tw = 0.55 + 0.45 * Math.sin(t * (0.6 + s.z) + s.p);
      let a = (0.2 + 0.7 * s.z) * tw * (0.8 + 0.2 * state.m),
        b = 0;
      if (lightMode) {
        const sz = s.k ? 1.4 + 1.5 * s.z * tw : 0.55 + s.z * 0.85;
        state.sc.fillStyle = ik(a);
        state.sc.fillRect(x - sz, y - sz, sz * 2, sz * 2);
        continue;
      }
      for (let wi = 0; wi < nRips; wi++) {
        const w = state.rips[wi],
          age = t - w.t;
        if (age < 0 || age >= 1.5) continue;
        const rad = age * 430,
          dx = x - w.x,
          dy = y - w.y;
        if (Math.abs(dx) > rad + 50 || Math.abs(dy) > rad + 50) continue;
        const f =
          Math.max(0, 1 - Math.abs(Math.hypot(dx, dy) - rad) / 50) *
          Math.max(0, 1 - age / 1.5);
        a += f * 0.9;
        b += f * 2;
      }
      if (state.warp > 0.02) {
        const dx = x - cx,
          dy = y - cy,
          L = Math.hypot(dx, dy) || 1,
          len = state.warp * (30 + 170 * s.z) * state.wdir;
        state.sc.strokeStyle = ik(a);
        state.sc.lineWidth = 0.6 + s.z;
        state.sc.beginPath();
        state.sc.moveTo(x, y);
        state.sc.lineTo(x + (dx / L) * len, y + (dy / L) * len);
        state.sc.stroke();
        continue;
      }
      if (s.k) PIQStarAtlas.drawFlareFast(state.sc, x, y, 2.5 + 4 * s.z * tw + b, a);
      else PIQStarAtlas.drawDotFast(state.sc, x, y, 0.4 + s.z * 1.1 + b * 0.5, a);
    }
    state.sc.globalAlpha = 1;
    if (!lightMode) {
      let rw = 0;
      for (let i = 0; i < state.rips.length; i++) {
        const w = state.rips[i],
          age = t - w.t;
        if (age >= 1.5) continue;
        state.rips[rw++] = w;
        if (age < 0) continue;
        state.sc.strokeStyle = ik(0.22 * (1 - age / 1.5));
        state.sc.lineWidth = 1;
        state.sc.beginPath();
        state.sc.arc(w.x, w.y, age * 430, 0, 7);
        state.sc.stroke();
      }
      state.rips.length = rw;
      let sw = 0;
      for (let i = 0; i < state.sparks.length; i++) {
        const p = state.sparks[i],
          age = t - p.t;
        if (age > 2.2) continue;
        state.sparks[sw++] = p;
        if (age < 0) continue;
        const u = age / 2.2;
        state.sc.fillStyle = ik(0.9 * (1 - u));
        state.sc.beginPath();
        state.sc.arc(p.x + p.vx * age, p.y + p.vy * age + 8 * age * age, 1.1 + 1.3 * (1 - u), 0, 7);
        state.sc.fill();
      }
      state.sparks.length = sw;
      const u = (t % 8) / 1.2;
      if (u < 1) {
        const mi = Math.floor(t / 8),
          ma = (152 + (state.rnd(mi, 31) - 0.5) * 14) * D,
          vx = Math.cos(ma),
          vy = Math.sin(ma),
          span = Math.min(state.SW * 0.84, Math.hypot(state.SW, state.SH) * 0.48),
          tail = Math.max(68, Math.min(132, span * 0.34)),
          x0 = state.SW * (0.84 + state.rnd(mi, 32) * 0.14),
          y0 = state.SH * (0.05 + state.rnd(mi, 33) * 0.11),
          eu = 1 - Math.pow(1 - u, 1.5),
          x = x0 + vx * span * eu,
          y = y0 + vy * span * eu,
          tx = x - vx * tail,
          ty = y - vy * tail,
          al = Math.sin(Math.PI * u) * 0.92,
          g = state.sc.createLinearGradient(x, y, tx, ty);
        g.addColorStop(0, ik(al));
        g.addColorStop(1, ik(0));
        state.sc.strokeStyle = g;
        state.sc.lineWidth = 1.2;
        state.sc.beginPath();
        state.sc.moveTo(x, y);
        state.sc.lineTo(tx, ty);
        state.sc.stroke();
        state.sc.fillStyle = ik(al);
        state.sc.beginPath();
        state.sc.arc(x, y, 1.35, 0, 7);
        state.sc.fill();
      }
    }
  }

  function drawRing(t, dt_) {
    ema += (dt_ - ema) * 0.04;
    qs = Math.max(0.85, Math.min(1, qs + (ema > 0.038 ? -0.004 : ema < 0.022 ? 0.002 : 0)));
    const DK = document.body.classList.contains('piq-shell'),
      ie = 1 - Math.pow(1 - Math.min(1, state.intro), 4),
      R = DK ? Math.max(110, Math.min(state.W * 0.355, state.H * 0.62)) : Math.min(state.W * 0.42, 175),
      K = Math.max(1, R / 164),
      ks = Math.pow(K, 0.62),
      kl = Math.pow(K, 0.4),
      cx = state.W / 2,
      cy = state.H / 2 - 6,
      mm = state.m,
      tilt = (70 - 9 * mm) * D + (state.spy - 0.5) * 0.24,
      roll_ = (-13 - 5 * mm) * D + (state.spx - 0.5) * 0.24,
      cT = Math.cos(tilt),
      sT = Math.sin(tilt),
      cR = Math.cos(roll_),
      sR = Math.sin(roll_),
      rs = (1 - 0.04 * mm) * (0.8 + 0.2 * ie);
    while (ringPts.length <= state.CL + 2) ringPts.push([0, 0, 0, 0]);
    _gObj.R = R * rs;
    _gObj.cx = cx;
    _gObj.cy = cy;
    _gObj.cT = cT;
    _gObj.cR = cR;
    _gObj.sR = sR;
    state.G = _gObj;
    if (DK && lastR !== Math.round(R)) {
      lastR = Math.round(R);
      state.stage.style.setProperty('--x-R', lastR + 'px');
    }
    const invR42 = 1 / (R * 4.2),
      invR = 1 / R,
      PInto = (a, k, out) => {
        const r = R * k * rs,
          y0 = r * Math.sin(a),
          z = y0 * sT,
          s = 1 / (1 - z * invR42),
          X = r * Math.cos(a) * s,
          Y = y0 * cT * s;
        out[0] = cx + X * cR - Y * sR;
        out[1] = cy + X * sR + Y * cR;
        out[2] = z * invR;
        out[3] = s;
        return out;
      };
    for (const c of [state.bc, state.fc]) {
      c.setTransform(state.dpr, 0, 0, state.dpr, 0, 0);
      c.clearRect(0, 0, state.W, state.H);
      c.lineCap = 'round';
      c.setLineDash([]);
    }
    const th = d => -Math.PI / 2 + ((d - 1) / state.CL) * 2 * Math.PI,
      cv = z => (z > 0 ? state.fc : state.bc),
      dep = z => 0.6 + (0.4 * (z + 1)) / 2,
      ik = a => PIQStarAtlas.ik(state.ink, a);
    const both = fn =>
      [
        [state.bc, 0],
        [state.fc, 1]
      ].forEach(([c, f]) => {
        c.save();
        c.translate(cx, cy);
        c.rotate(roll_);
        c.beginPath();
        c.rect(-state.W, f ? 0 : -state.H, 2 * state.W, state.H);
        c.clip();
        c.rotate(-roll_);
        c.translate(-cx, -cy);
        fn(c, f);
        c.restore();
      });
    const path = (c, k, a, b, n = 90) => {
      c.beginPath();
      for (let i = 0; i <= n; i++) {
        const q = PInto(a + ((b - a) * i) / n, k, _q1);
        i ? c.lineTo(q[0], q[1]) : c.moveTo(q[0], q[1]);
      }
      c.stroke();
    };
    const a0 = th(1),
      a1 = th(state.cur),
      a2 = th(state.CL + 1),
      cd = Math.round(state.cur);
    const SR = state.sr || state.stage.getBoundingClientRect(),
      nr = state.nr !== undefined ? state.nr : nwEl ? nwEl.getBoundingClientRect() : null,
      occ = [];
    if (nr && nr.width) {
      occ.push([
        nr.left - SR.left - 6,
        nr.top - SR.top + nr.height * 0.12,
        nr.right - SR.left + 6,
        nr.bottom - SR.top - nr.height * 0.12
      ]);
    }
    const hit = b => occ.some(o => b[0] < o[2] && b[2] > o[0] && b[1] < o[3] && b[3] > o[1]),
      fit = b => b[0] >= 4 && b[2] <= state.W - 4 && b[1] >= 4 && b[3] <= state.H - 4;
    if (DK) {
      const c = state.bc,
        br = 0.5 + 0.5 * Math.sin(t * 0.9);
      c.save();
      c.translate(cx, cy);
      c.rotate(roll_);
      c.scale(1, Math.max(0.25, cT));
      let g = c.createRadialGradient(0, 0, R * 0.3, 0, 0, R * 1.42);
      g.addColorStop(0, ik(0));
      g.addColorStop(0.35, ik(0.02 * ie));
      g.addColorStop(0.62, ik((0.08 + 0.03 * mm) * ie));
      g.addColorStop(0.75, ik(0.06 * ie));
      g.addColorStop(0.9, ik(0.02 * ie));
      g.addColorStop(1, ik(0));
      c.fillStyle = g;
      c.beginPath();
      c.arc(0, 0, R * 1.42, 0, 7);
      c.fill();
      c.restore();
      g = c.createRadialGradient(cx, cy, 0, cx, cy, R * (0.58 + 0.12 * mm));
      g.addColorStop(0, ik((0.2 + 0.06 * br) * ie));
      g.addColorStop(0.35, ik((0.07 + 0.02 * br) * ie));
      g.addColorStop(1, ik(0));
      c.fillStyle = g;
      c.fillRect(cx - R, cy - R, 2 * R, 2 * R);
    }
    both((c, f) => {
      const A = (f ? 1 : 0.6) * ie;
      c.lineWidth = 0.6;
      c.strokeStyle = ik(0.16 * A);
      path(c, 1.1, 0, 6.2832);
      c.setLineDash([1.5, 5]);
      c.strokeStyle = ik(0.3 * A);
      path(c, 0.72, 0, 6.2832);
      c.setLineDash([]);
      c.strokeStyle = ik(0.08 * A);
      path(c, 0.5, 0, 6.2832);
      if (DK) {
        c.strokeStyle = ik(0.05 * A);
        path(c, 0.9, 0, 6.2832);
        path(c, 0.3, 0, 6.2832);
      }
    });
    for (const [k, rad, al, lw, ds] of [
      ['period', 1.14, 0.9, 2.6, []],
      ['ovWin', 1.14, 0.8, 2, [7, 5]]
    ]) {
      const g = state.SG[k];
      if (g.lit < 0.004) continue;
      const w = state.fxS[k],
        p = Math.min(1, g.lit),
        sw = eoo(p),
        e0 = th(g.a - 0.5),
        e1 = e0 + (th(g.b + 0.5) - e0) * sw;
      both((c, f) => {
        const A = (f ? 1 : 0.6) * Math.min(1, al * w * Math.min(1, p * 1.6)) * ie;
        c.strokeStyle = ik(A);
        c.lineWidth = (DK && k == 'period' ? 1.5 : lw * kl) * (w > 1 ? 1.7 : 1) * (1 + 0.9 * g.kick);
        c.setLineDash(ds);
        c.lineDashOffset = w > 1 ? -t * 18 : k == 'ovWin' ? -t * 6 : 0;
        path(c, rad, e0, e1, 60);
        if (DK && k == 'period') {
          const n = Math.round((e1 - e0) * 28 * kl) + 14;
          for (let i = 0; i < n; i++) {
            const a = e0 + (e1 - e0) * state.rnd(i, 21),
              q = PInto(a + Math.sin(t * 0.5 + i) * 0.004, 1.095 + state.rnd(i, 22) * 0.09, _q1);
            c.fillStyle = ik(A * (0.3 + 0.55 * state.rnd(i, 23)));
            c.beginPath();
            c.arc(q[0], q[1], (0.5 + state.rnd(i, 24) * 1.1) * ks, 0, 7);
            c.fill();
          }
        }
        if (k == 'ovWin') {
          c.setLineDash([]);
          c.lineWidth = 0.7;
          path(c, 1.19, e0, e1, 60);
        }
        if (sw < 0.999 || g.kick > 0.05) {
          const q = PInto(e1, rad, _q1);
          c.setLineDash([]);
          stampGlow(c, q[0], q[1], 18, 0.9 * A * Math.max(0.4, 1 - sw * 0.5));
        }
        c.setLineDash([]);
      });
    }
    if (state.SG.lc.lit > 0.004) {
      const g = state.SG.lc,
        w = state.fxS.lc,
        p = Math.min(1, g.lit);
      both((c, f) => {
        c.lineWidth = 1.1 * (w > 1 ? 1.7 : 1) * (1 + 0.9 * g.kick);
        c.setLineDash([1, 3.5]);
        c.lineDashOffset = t * 5;
        for (const [a, b] of g.W) {
          const e0 = th(a - 0.5);
          c.strokeStyle = ik((f ? 1 : 0.6) * Math.min(1, 0.5 * w * p * (0.7 + 0.3 * Math.sin(t * 2.2 + a))) * ie);
          path(c, 1.075 + 0.012 * Math.sin(t * 1.3 + a), e0, e0 + (th(b + 0.5) - e0) * eoo(p), 40);
        }
        c.setLineDash([]);
      });
    }
    both((c, f) => {
      const e = (1 - 0.78 * mm) * ie,
        N = 64,
        spanA = a1 - a0;
      c.setLineDash([]);
      let qa = _q1,
        qb = _q2;
      PInto(a0, 1, qa);
      for (let i = 0; i < N; i++) {
        const u = i / N;
        PInto(a0 + spanA * (u + 1 / N), 1, qb);
        const visible = f ? qa[2] > -0.04 || qb[2] > -0.04 : qa[2] < 0.04 || qb[2] < 0.04;
        if (visible) {
          c.strokeStyle = ik(Math.pow(u, 1.7) * 0.95 * e * (f ? 1 : 0.65));
          c.lineWidth = (0.8 + 2.6 * u) * kl;
          c.beginPath();
          c.moveTo(qa[0], qa[1]);
          c.lineTo(qb[0], qb[1]);
          c.stroke();
        }
        const tmp = qa;
        qa = qb;
        qb = tmp;
      }
      c.strokeStyle = ik((0.22 + 0.6 * mm) * (f ? 1 : 0.65) * ie);
      c.lineWidth = 0.9 + 1.1 * mm;
      c.setLineDash([1.5, 5.5]);
      c.lineDashOffset = -t * 10 * (0.3 + mm);
      if (state.NEXT) path(c, 1, a1, a2, 80);
      c.setLineDash([]);
    });
    for (let i = 0; state.NEXT && i < 14; i++) {
      const u = (t * (0.05 + 0.1 * mm) + i / 14) % 1,
        q = PInto(a1 + (a2 - a1) * u, 1, _q1),
        c = cv(q[2]);
      c.fillStyle = ik((0.15 + 0.85 * mm) * (0.2 + 0.8 * u) * dep(q[2]));
      c.beginPath();
      c.arc(q[0], q[1], (1 + 1.6 * u) * q[3] * ks, 0, 7);
      c.fill();
    }
    state.dustP += dt_ * (state.reduce ? 0 : 0.05 + 0.07 * mm + state.warp * 0.9);
    dHead.fill(-1);
    const dn = Math.min(DUST_CAP, Math.round(150 * Math.max(1, Math.min(2.4, K * K * 0.8)) * qs));
    for (let i = 0; i < dn; i++) {
      const q = PInto(state.rnd(i, 7) * 6.2832 + state.dustP * (0.5 + state.rnd(i, 8)), 0.78 + state.rnd(i, 9) * 0.46, _q1),
        a = (0.12 + 0.4 * state.rnd(i, 3)) * dep(q[2]) * (0.8 + 0.4 * Math.sin(t * 2 + i)) * ie;
      if (a <= 0.01) continue;
      const b = (a >= 1 ? 7 : (a * 8) | 0) + (q[2] > 0 ? 8 : 0),
        s = (0.6 + state.rnd(i, 4) * 1) * q[3] * ks;
      dX[i] = q[0] - s / 2;
      dY[i] = q[1] - s / 2;
      dS[i] = s;
      dNext[i] = dHead[b];
      dHead[b] = i;
    }
    for (let b = 0; b < 16; b++) {
      let idx = dHead[b];
      if (idx < 0) continue;
      const c = b < 8 ? state.bc : state.fc;
      c.fillStyle = ik(((b & 7) + 0.5) / 8);
      c.beginPath();
      while (idx >= 0) {
        const s = dS[idx];
        c.rect(dX[idx], dY[idx], s, s);
        idx = dNext[idx];
      }
      c.fill();
    }
    const wkFont = core.canvasFont(700, DK ? 11.5 : 10.5, 'Inter,system-ui,sans-serif', { cjk: false });
    state.bc.font = state.fc.font = wkFont;
    state.bc.textAlign = state.fc.textAlign = 'center';
    state.bc.textBaseline = state.fc.textBaseline = 'middle';
    for (let d = 1; d <= state.CL; d++) {
      const wk = (d - 1) % 7 == 0,
        q1 = PInto(th(d), 1.2, _q1),
        q2 = PInto(th(d), wk ? 1.28 : 1.24, _q2),
        c = cv(q1[2]);
      c.strokeStyle = ik(0.38 * dep(q1[2]) * ie);
      c.lineWidth = wk ? 1 : 0.6;
      c.beginPath();
      c.moveTo(q1[0], q1[1]);
      c.lineTo(q2[0], q2[1]);
      c.stroke();
      if (wk && d > 1 && Math.abs(d - state.cur) > 2.6) {
        const q = PInto(th(d), 1.38, _q3);
        c.fillStyle = ik(0.55 * dep(q[2]) * ie);
        if (!DK || (q[0] > 18 && q[0] < state.W - 18)) c.fillText('D' + d, q[0], q[1]);
      }
    }
    const inW = (k, d) => {
      const g = state.SG[k];
      return k == 'lc' ? g.W.some(w => d >= w[0] && d <= w[1]) : d >= Math.round(g.a) && d <= Math.round(g.b);
    };
    for (let d = 1; d <= state.CL; d++) {
      const q = PInto(th(d), 1, ringPts[d]),
        c = cv(q[2]),
        on = d <= cd,
        vis = Math.max(0, Math.min(1, ie * (state.CL + 8) - d)),
        isPer = state.SG.period.lit > 0.01 && inW('period', d),
        isOv = state.SG.ov.lit > 0.01 && inW('ov', d),
        isOw = state.SG.ovWin.lit > 0.01 && inW('ovWin', d),
        isL = state.SG.lc.lit > 0.01 && inW('lc', d),
        key = isPer ? 'period' : isOv ? 'ov' : isOw ? 'ovWin' : isL ? 'lc' : null,
        w = key ? state.fxS[key] : 1,
        lit = key ? state.SG[key].lit : 1,
        A = Math.min(1, dep(q[2]) * Math.min(1, w) * (on ? 1 : 0.85)) * vis,
        s = q[3] * (w > 1 ? 1.3 : 1) * (0.4 + 0.6 * vis) * ks;
      c.fillStyle = ik(A);
      c.strokeStyle = ik(A);
      c.lineWidth = 1;
      if (isPer) {
        c.beginPath();
        c.arc(q[0], q[1], 3.6 * s * (0.5 + 0.5 * lit), 0, 7);
        on ? c.fill() : c.stroke();
      } else if (isOv || isOw) {
        const ov = isOv,
          r = (ov ? 9 : 5.4) * s * lit;
        if (on || ov) {
          stampGlow(c, q[0], q[1], r * 3.2 + 0.01, 0.5 * A * (1 + 0.3 * Math.sin(t * 3 + d)));
          c.fillStyle = ik(A);
        }
        sp(c, q[0], q[1], r, on);
        if (ov) {
          c.lineWidth = 0.8;
          c.beginPath();
          c.arc(q[0], q[1], r * 1.7, 0, 7);
          c.stroke();
          c.setLineDash([2, 3]);
          c.beginPath();
          c.arc(q[0], q[1], r * 2.3, 0, 7);
          c.stroke();
          c.setLineDash([]);
        }
      } else if (isL) {
        const dx = Math.sin(t * 0.9 + d) * 1.3,
          dy = Math.cos(t * 1.1 + d * 1.7) * 1.3,
          br = 0.55 + 0.45 * Math.sin(t * 2.1 + d);
        c.strokeStyle = ik(A * 0.75 * br * lit);
        c.beginPath();
        c.arc(q[0] + dx, q[1] + dy, 2 * s, 0, 7);
        c.stroke();
      } else {
        c.beginPath();
        c.arc(q[0], q[1], 2 * s, 0, 7);
        on ? c.fill() : c.stroke();
      }
    }
    if (state.NEXT) PInto(a2, 1, ringPts[state.CL + 1]);
    if (state.SG.pred.lit > 0.004) {
      const g = state.SG.pred,
        L = Math.min(1, g.lit),
        q = PInto(th(1), 1, _q1),
        c = state.bc,
        pr = (t * 0.45) % 1,
        dx = Math.sin(t * 0.8) * 1.4,
        dy = Math.cos(t * 0.65) * 1.2,
        br = 0.5 + 0.5 * Math.sin(t * 1.7);
      for (let j = 0; j < 3; j++) {
        const u = (pr + j / 3) % 1;
        c.strokeStyle = ik(mm * (1 - u) * 0.7 * dep(q[2]) * ie * L);
        c.lineWidth = 1;
        c.beginPath();
        c.arc(q[0] + dx, q[1] + dy, (5 + 26 * u) * ks, 0, 7);
        c.stroke();
      }
      c.strokeStyle = ik((0.25 + 0.5 * mm) * (0.75 + 0.25 * br) * ie * L * Math.min(1, state.fxS.pred));
      c.lineWidth = 1;
      c.setLineDash([2, 2.5]);
      c.beginPath();
      c.arc(q[0] + dx, q[1] + dy, (7.5 + 1.2 * br) * (1 + 0.6 * g.kick) * ks, 0, 7);
      c.stroke();
      c.setLineDash([]);
      c.lineWidth = 0.9;
      sp(c, q[0] + dx, q[1] + dy, (3.6 + 1.1 * br) * L * ks, 0);
      const tx =
          state.TODAY > state.CL
            ? core.i18n.t('today.ringDue')
            : core.i18n.t('today.ringNext', { d: state.dt(state.CL + 1, { month: 'short', day: 'numeric' }) }),
        fs = DK ? 12 : 11;
      const predFont = core.canvasFont(mm > 0.5 ? 800 : 700, fs, 'Inter,system-ui,sans-serif');
      c.font = predFont;
      c.textAlign = 'center';
      c.textBaseline = 'alphabetic';
      const pKey = predFont + '|' + tx;
      if (pKey !== predTxKey) {
        predTxKey = pKey;
        predTxW = c.measureText(tx).width;
      }
      const tw_ = predTxW,
        lx = Math.max(tw_ / 2 + 8, Math.min(state.W - tw_ / 2 - 8, q[0])),
        o = PInto(th(1), 1.3, _q2);
      let top = 1e9;
      for (let i = 0; i < 24; i++) top = Math.min(top, PInto(i * 0.2618, 1.3, _q3)[1]);
      const by = Math.max(fs + 8, Math.min(top - 10, (occ[0] ? occ[0][1] : cy) - 12));
      c.strokeStyle = ik((0.3 + 0.3 * mm) * ie * L);
      c.lineWidth = 0.6;
      c.setLineDash([2, 2.5]);
      c.beginPath();
      c.moveTo(lx, by + 5);
      c.lineTo(o[0], o[1]);
      c.stroke();
      c.setLineDash([]);
      c.fillStyle = ik((0.4 + 0.4 * mm) * ie * L);
      c.beginPath();
      c.arc(o[0], o[1], 1.3, 0, 7);
      c.fill();
      c.fillStyle = ik((0.45 + 0.5 * mm) * ie * L);
      c.fillText(tx, lx, by);
      occ.push([lx - tw_ / 2 - 3, by - fs, lx + tw_ / 2 + 3, by + 5]);
    }
    {
      const q = PInto(a1, 1, _q1),
        c = cv(q[2]),
        pl = 0.5 + 0.5 * Math.sin(t * 3);
      stampGlow(c, q[0], q[1], 28 * ks, (0.32 + 0.14 * pl + 0.35 * state.pulse) * ie);
      c.fillStyle = ik(ie);
      c.beginPath();
      c.arc(q[0], q[1], (4.6 + 2.4 * state.pulse) * ks, 0, 7);
      c.fill();
      const l1 = PInto(a1, 1.1, _q1),
        l2 = PInto(a1, 1.4, _q2),
        l3 = PInto(a1, 1.66, _q3),
        side = l2[0] > cx + 4 ? 1 : l2[0] < cx - 4 ? -1 : 0,
        fs = DK ? 12.5 : 11.5,
        tx = state.sel == state.TODAY ? core.i18n.t('today.todayMark') : state.dt(state.sel, { month: 'short', day: 'numeric' }),
        up = l2[1] > cy ? 11 : -4;
      if (!(state.NEXT && state.sel > state.CL)) {
        const selFont = core.canvasFont(800, fs, 'Inter,system-ui,sans-serif');
        c.font = selFont;
        c.textBaseline = 'alphabetic';
        const sKey = selFont + '|' + tx;
        if (sKey !== selTxKey) {
          selTxKey = sKey;
          selTxW = c.measureText(tx).width;
        }
        const w = selTxW,
          cs = [
            [l2, up],
            [l2, up > 0 ? -4 : 11],
            [l3, up],
            [l3, up > 0 ? -4 : 11],
            [l2, -18],
            [l3, -18]
          ].map(([p, o]) => {
            const x = p[0] + side * 4,
              y = p[1] + o,
              x0 = side > 0 ? x : side < 0 ? x - w : x - w / 2;
            return { p, x, y, b: [x0 - 3, y - fs, x0 + w + 3, y + 4] };
          }),
          pick = cs.find(k => fit(k.b) && !hit(k.b)) || cs[0];
        c.strokeStyle = ik(0.7 * ie);
        c.lineWidth = 0.8;
        c.beginPath();
        c.moveTo(l1[0], l1[1]);
        c.lineTo(pick.p[0], pick.p[1]);
        c.stroke();
        c.fillStyle = ik(ie);
        c.textAlign = side > 0 ? 'left' : side < 0 ? 'right' : 'center';
        c.fillText(tx, pick.x, pick.y);
      }
    }
  }
  return { drawSky, drawRing };
};
