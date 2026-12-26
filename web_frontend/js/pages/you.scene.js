/* ===== you.scene.js =====
 * You page starfield, gravitational lensing, tethers & avatar sigil renderer.
 */
const YouScene = (core, PG, state) => {
  const ik = a => PIQStarAtlas.ik(state.ink, a);
  function drawAv(t, dt) {
    const c = state.avx,
      S = 104;
    c.setTransform(state.avc.width / S, 0, 0, state.avc.width / S, 0, 0);
    c.clearRect(0, 0, S, S);
    state.avForm = Math.min(1, state.avForm + dt * (state.reduce ? 9 : 0.9));
    const f = 1 - Math.pow(1 - state.avForm, 3),
      cx = 52,
      cy = 52,
      R = 36,
      pts = [];
    for (let i = 0; i < 9; i++) {
      const a = (i / 9 + 0.3 * state.rnd(i, state.avSeed + 3)) * 6.2832 + t * 0.05,
        r = 0.3 + 0.7 * state.rnd(i, state.avSeed + 7),
        a0 = state.rnd(i, 91) * 6.2832,
        fx = cx + Math.cos(a) * r * R,
        fy = cy + Math.sin(a) * r * R,
        sx = cx + Math.cos(a0) * 52 * 1.5,
        sy = cy + Math.sin(a0) * 52 * 1.5;
      pts.push([state.lerp(sx, fx, f), state.lerp(sy, fy, f), state.rnd(i, state.avSeed + 11)]);
    }
    c.strokeStyle = ik(0.5 * f);
    c.lineWidth = 0.8;
    c.beginPath();
    pts.forEach((p, i) => {
      i ? c.lineTo(p[0], p[1]) : c.moveTo(p[0], p[1]);
    });
    c.stroke();
    c.beginPath();
    [
      [0, 4],
      [2, 6],
      [1, 7]
    ].forEach(([a, b]) => {
      c.moveTo(pts[a][0], pts[a][1]);
      c.lineTo(pts[b][0], pts[b][1]);
    });
    c.globalAlpha = 0.4 * f;
    c.stroke();
    c.globalAlpha = 1;
    pts.forEach((p, i) => {
      const tw = 0.6 + 0.4 * Math.sin(t * 2 + i * 1.7);
      if (p[2] > 0.62) PIQStarAtlas.drawFlare(c, state.ink, p[0], p[1], 4 + 3 * p[2], tw);
      else PIQStarAtlas.drawDot(c, state.ink, p[0], p[1], 1.4 + p[2] * 1.6, tw);
    });
    c.strokeStyle = ik(0.18);
    c.lineWidth = 0.7;
    c.setLineDash([1, 3]);
    c.beginPath();
    c.arc(cx, cy, 47, 0, 7);
    c.stroke();
    c.setLineDash([]);
  }

  // ---------- sky: stars bend around every mass
  const sky = state.$('#sky'),
    sc = sky.getContext('2d'),
    S = Array.from({ length: 230 }, (_, i) => ({
      x: state.rnd(i, 1),
      y: state.rnd(i, 2),
      z: 0.15 + state.rnd(i, 3) * 0.85,
      p: state.rnd(i, 4) * 6.28,
      k: state.rnd(i, 5) > 0.93
    }));
  const LK = [];
  function LKB() {
    S.forEach((a, i) =>
      S.forEach((b, j) => {
        if (j > i && a.z > 0.5 && b.z > 0.5 && Math.hypot(a.x - b.x, (a.y - b.y) * 1.9) < 0.1 && LK.length < 46) {
          LK.push([a, b]);
        }
      })
    );
  }
  const nebSp = document.createElement('canvas'),
    corSp = document.createElement('canvas');
  nebSp.width = nebSp.height = corSp.width = corSp.height = 128;
  let spInk = '';
  function syncSprites() {
    if (spInk === state.ink) return;
    spInk = state.ink;
    let c = nebSp.getContext('2d'),
      g = c.createRadialGradient(64, 64, 0, 64, 64, 64);
    c.clearRect(0, 0, 128, 128);
    g.addColorStop(0, `rgba(${spInk},1)`);
    g.addColorStop(1, `rgba(${spInk},0)`);
    c.fillStyle = g;
    c.fillRect(0, 0, 128, 128);
    c = corSp.getContext('2d');
    g = c.createRadialGradient(64, 64, 11.3, 64, 64, 64);
    c.clearRect(0, 0, 128, 128);
    g.addColorStop(0, `rgba(${spInk},1)`);
    g.addColorStop(1, `rgba(${spInk},0)`);
    c.fillStyle = g;
    c.fillRect(0, 0, 128, 128);
  }

  const MS = Array.from({ length: 6 }, () => ({ x: 0, y: 0, r: 0 }));

  function drawSky(t) {
    PIQStarAtlas.sync(state.ink);
    syncSprites();
    const sr = state.sr || state.stage.getBoundingClientRect();
    MS[0].x = sr.left + state.avCX;
    MS[0].y = sr.top + state.avCY;
    MS[0].r = (state.avS / 2) * 1.1;
    for (let i = 0; i < 5; i++) {
      const s = state.sats[i];
      MS[i + 1].x = sr.left + s.cx;
      MS[i + 1].y = sr.top + s.cy;
      MS[i + 1].r = Math.min(s.w, s.h) / 2;
    }
    const sdpr = state.skyDpr || state.dpr;
    sc.setTransform(sdpr, 0, 0, sdpr, 0, 0);
    sc.clearRect(0, 0, state.SW, state.SH);
    sc.lineCap = 'round';
    const ic = MS[0],
      lt = state.root.dataset.theme === 'astral_day' || state.root.dataset.theme === 'light',
      lb = lt ? 1.3 : 1,
      fo = 1 - state.pm,
      perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null,
      trans = !!(perf && perf.isTransitioning()),
      expanding = !!(state.isMob && perf && perf.isExpanding && perf.isExpanding()),
      occ = perf ? perf.getOcclusion('you') : null;
    for (let n = 0; n < 3; n++) {
      const nx = state.SW * (0.2 + 0.3 * n) + Math.sin(t * 0.05 + n * 2) * 40 - (state.spx - 0.5) * 85,
        ny = state.SH * (0.22 + 0.28 * n) - state.scrollY * 0.06 + Math.cos(t * 0.04 + n) * 30 - (state.spy - 0.4) * 55,
        nr = state.SW * (0.75 + 0.1 * n);
      sc.globalAlpha = 0.075 + 0.025 * n;
      sc.drawImage(nebSp, nx - nr, ny - nr, nr * 2, nr * 2);
    }
    {
      const avRatio = state.clamp(state.avS / 104, 0.2, 1.35),
        cR = state.avS * (1.7 + 0.25 * Math.sin(t * 0.7)) * avRatio;
      sc.globalAlpha = state.clamp(0.34 * (state.isMob ? 0.48 + 0.52 * fo : 0.35 + 0.65 * fo) * avRatio);
      sc.drawImage(corSp, ic.x - cR, ic.y - cR, cR * 2, cR * 2);
      sc.globalAlpha = 1;
      if (fo > 0.01) {
        sc.lineWidth = 0.8;
        sc.strokeStyle = ik(0.3 * fo);
        sc.beginPath();
        for (let k = 0; k < 12; k++) {
          const a = k * 0.5236 + t * 0.05,
            r1 = state.avS * 0.62,
            r2 = state.avS * (0.95 + 0.55 * (0.5 + 0.5 * Math.sin(t * 0.8 + k * 1.9))) * (0.5 + 0.5 * fo),
            ca = Math.cos(a),
            sa = Math.sin(a);
          sc.moveTo(ic.x + ca * r1, ic.y + sa * r1);
          sc.lineTo(ic.x + ca * r2, ic.y + sa * r2);
        }
        sc.stroke();
      }
    }
    const nWaves = trans || expanding ? 0 : state.waves.length;
    for (let si = 0; si < S.length; si++) {
      const s = S[si];
      let x = s.x * state.SW - (state.spx - 0.5) * 48 * s.z,
        y = (((s.y * state.SH - state.scrollY * (0.04 + 0.2 * s.z)) % state.SH) + state.SH) % state.SH - (state.spy - 0.5) * 48 * s.z,
        a = (0.2 + 0.7 * s.z) * (0.55 + 0.45 * Math.sin(t * (0.6 + s.z) + s.p)) * lb,
        b = 0;
      if (trans || expanding || (occ && perf.isOccluded(occ, x, y, 6))) {
        if (state.imp > 0) {
          x = state.lerp(x, ic.x, state.imp * s.z * 0.9);
          y = state.lerp(y, ic.y, state.imp * s.z * 0.9);
        }
        s.X = x;
        s.Y = y;
        const sz = (s.k ? 2.2 + 1.8 * s.z : 0.7 + s.z * 1.2) * (lt ? 1.25 : 1);
        sc.fillStyle = ik(a * 0.85);
        sc.fillRect(x - sz * 0.5, y - sz * 0.5, sz, sz);
        continue;
      }
      for (let mi = 0; mi < 6; mi++) {
        const m = MS[mi],
          dx = x - m.x,
          dy = y - m.y,
          R = m.r,
          rLim = R * 3.4;
        if (Math.abs(dx) < rLim && Math.abs(dy) < rLim) {
          const d2 = dx * dx + dy * dy;
          if (d2 < rLim * rLim) {
            const d = Math.sqrt(d2) + 1,
              o = Math.min(R * 0.95, (R * R * 0.55) / d);
            x += (dx / d) * o;
            y += (dy / d) * o;
            a += 0.5 * state.gauss(d - R * 1.12, R * 0.22);
          }
        }
      }
      for (let wi = 0; wi < nWaves; wi++) {
        const w = state.waves[wi],
          age = t - w.t;
        if (age < 0 || age >= 1.5) continue;
        const rad = age * 430,
          dx = x - w.x,
          dy = y - w.y;
        if (Math.abs(dx) > rad + 50 || Math.abs(dy) > rad + 50) continue;
        const d = Math.hypot(dx, dy) + 1,
          f = Math.max(0, 1 - Math.abs(d - rad) / 50) * Math.max(0, 1 - age / 1.5);
        x += (dx / d) * 16 * f;
        y += (dy / d) * 16 * f;
        a += f * 0.9;
        b += f * 2;
      }
      if (state.imp > 0) {
        x = state.lerp(x, ic.x, state.imp * s.z * 0.9);
        y = state.lerp(y, ic.y, state.imp * s.z * 0.9);
      }
      s.X = x;
      s.Y = y;
      if (s.k) PIQStarAtlas.drawFlare(sc, state.ink, x, y, (2.4 + 3.6 * s.z) * (lt ? 1.3 : 1) + b, a);
      else PIQStarAtlas.drawDot(sc, state.ink, x, y, (0.4 + s.z * 1.1) * (lt ? 1.35 : 1) + b * 0.5, a);
    }
    sc.globalAlpha = 1;
    if (!trans && !expanding) {
      sc.lineWidth = 0.6;
      for (let li = 0; li < LK.length; li++) {
        const a = LK[li][0],
          b = LK[li][1];
        if (occ && perf.isOccluded(occ, a.X, a.Y, 6) && perf.isOccluded(occ, b.X, b.Y, 6)) continue;
        sc.strokeStyle = ik(0.15 * lb * (0.6 + 0.4 * Math.sin(t * 0.8 + a.p)));
        sc.beginPath();
        sc.moveTo(a.X, a.Y);
        sc.lineTo(b.X, b.Y);
        sc.stroke();
      }
      for (let wi = 0; wi < state.waves.length; wi++) {
        const w = state.waves[wi],
          age = t - w.t;
        sc.strokeStyle = ik(0.22 * (1 - age / 1.5));
        sc.lineWidth = 1;
        sc.beginPath();
        sc.arc(w.x, w.y, age * 430, 0, 7);
        sc.stroke();
      }
    }
    let wWrite = 0;
    for (let wi = 0; wi < state.waves.length; wi++) {
      if (t - state.waves[wi].t < 1.5) state.waves[wWrite++] = state.waves[wi];
    }
    state.waves.length = wWrite;
    state.sats.forEach((s, i) => {
      if (s.m > 0.6) return;
      const x = sr.left + s.cx,
        y = sr.top + s.cy,
        rx = s.w / 2,
        ry = s.h / 2,
        k = (1 - s.m) * (1 - s.e),
        a0 = t * (0.25 + 0.05 * i) + s.ph;
      if (k < 0.02) return;
      sc.strokeStyle = ik(0.34 * k);
      sc.lineWidth = 0.8;
      sc.beginPath();
      sc.ellipse(x, y, rx * 1.14, ry * 1.14, 0, a0, a0 + 1.1);
      sc.stroke();
      sc.beginPath();
      sc.ellipse(x, y, rx * 1.14, ry * 1.14, 0, a0 + Math.PI, a0 + Math.PI + 0.6);
      sc.stroke();
      const ga = t * (0.6 + 0.13 * i) + s.ph;
      for (let q = 0; q < 7; q++) {
        const aa = ga - q * 0.07;
        sc.fillStyle = ik((0.95 - q * 0.13) * k);
        sc.beginPath();
        sc.arc(x + Math.cos(aa) * rx * 1.04, y + Math.sin(aa) * ry * 1.04, 2.3 - q * 0.22, 0, 7);
        sc.fill();
      }
    });
    // tethers: hairlines of gravity from the profile to each body
    const al = (1 - state.pm) * 0.46 * state.clamp(state.intro - 0.3);
    if (al > 0.01) {
      sc.lineWidth = 0.8;
      sc.setLineDash([1.5, 5]);
      sc.lineDashOffset = -t * 14;
      state.sats.forEach((s, i) => {
        const x = sr.left + s.cx,
          y = sr.top + s.cy,
          mx = (ic.x + x) / 2,
          my = (ic.y + y) / 2,
          dx = x - ic.x,
          dy = y - ic.y,
          L = Math.hypot(dx, dy) || 1,
          bow = 18 * Math.sin(t * 0.6 + i * 1.3);
        sc.strokeStyle = ik(al);
        sc.beginPath();
        sc.moveTo(ic.x, ic.y);
        sc.quadraticCurveTo(mx - (dy / L) * bow, my + (dx / L) * bow, x, y);
        sc.stroke();
        sc.fillStyle = ik(al * 2.4);
        const qx = mx - (dy / L) * bow,
          qy = my + (dx / L) * bow;
        for (let k = 0; k < 3; k++) {
          const u = (t * 0.2 + i * 0.27 + k / 3) % 1,
            v = 1 - u;
          sc.beginPath();
          sc.arc(v * v * ic.x + 2 * v * u * qx + u * u * x, v * v * ic.y + 2 * v * u * qy + u * u * y, 1.6, 0, 7);
          sc.fill();
        }
      });
      sc.setLineDash([]);
    }
  }

  state.sky = sky;
  return { drawSky, drawAv, LKB };
};
