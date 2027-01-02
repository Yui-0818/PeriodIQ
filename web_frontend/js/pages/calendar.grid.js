/* ===== calendar.grid.js =====
 * Calendar page month grid: 3-layer mount, refresh, constellation stress waves,
 * glass lens, layout, and swipe month navigation.
 * De-gendered (ovWin / ov), dynamic core.m.TODAY reading.
 */
const CalendarGrid = (core, PG, state) => {
  const { toN, typeOf, softOf, cycAt } = core.m;
  const back = t => {
    const c = 1.70158;
    return 1 + (c + 1) * Math.pow(t - 1, 3) + c * Math.pow(t - 1, 2);
  };
  const fxc = document.createElement('canvas'),
    ef = fxc.getContext('2d');
  const FIRED = new Set(),
    ptC = (c, L) => {
      const r = state.calRect || state.cal.getBoundingClientRect();
      return [r.left + 18 + c.x + L.x, r.top + c.y];
    };
  const MG = { RY: 17.9, RT: 21, RO: 19, LN: 15 };
  const RH = 56,
    CH = 336;
  const mIdx = v => v.y * 12 + v.m,
    shift = (v, d) => {
      const i = mIdx(v) + d;
      return { y: Math.floor(i / 12), m: ((i % 12) + 12) % 12 };
    },
    canGo = d => {
      const b = state.TDY * 12 + state.TDM,
        i = mIdx(shift(state.view, d));
      return i >= b - 18 && i <= b + 18;
    };

  function createSlotLayer() {
    const el = document.createElement('div');
    el.className = 'mo';
    el.innerHTML = '<canvas></canvas><i class="ln glass"></i><div class="cells"></div>';
    const cv = el.firstChild,
      ln = el.querySelector('.ln'),
      cellsEl = el.lastChild,
      slots = [];
    const frag = document.createDocumentFragment();
    for (let idx = 0; idx < 42; idx++) {
      const b = document.createElement('button');
      b.type = 'button';
      b.className = 'c';
      b.onclick = () => {
        if (state.suppress || b._n == null) return;
        state.detail.selectDay(b._n);
      };
      frag.append(b);
      slots.push(b);
    }
    cellsEl.append(frag);
    return {
      v: { y: 0, m: 0 },
      el,
      cv,
      c: cv.getContext('2d'),
      ln,
      slots,
      cells: [],
      byN: {},
      x: 0,
      lx: 0,
      ly: 0,
      lvx: 0,
      lvy: 0,
      ls: 0,
      _cw: 0
    };
  }

  function build(v, reuse) {
    const L = reuse || createSlotLayer();
    L.v = v;
    L.cells = [];
    L.byN = {};
    L.x = 0;
    L.lx = 0;
    L.ly = 0;
    L.lvx = 0;
    L.lvy = 0;
    L.ls = 0;
    const dow = new Date(Date.UTC(v.y, v.m, 1)).getUTCDay(),
      dim = new Date(Date.UTC(v.y, v.m + 1, 0)).getUTCDate(),
      rows = Math.ceil((dow + dim) / 7);
    if (L._rows !== rows) {
      L._rows = rows;
      L.el.style.setProperty('--x-r', rows);
    }
    for (let idx = 0; idx < 42; idx++) {
      const b = L.slots[idx];
      const d = idx - dow + 1;
      if (d >= 1 && d <= dim) {
        const col = idx % 7,
          row = (idx / 7) | 0,
          n = toN(v.y, v.m, d);
        b._n = n;
        if (b._d !== d) {
          b._d = d;
          b.textContent = d;
        }
        b.dataset.n = n;
        if (b._empty) {
          b._empty = false;
          b.className = 'c';
          b.disabled = false;
          b.removeAttribute('aria-hidden');
          b.tabIndex = 0;
        }
        const c = {
          n,
          d,
          col,
          row,
          el: b,
          type: undefined,
          sf: undefined,
          t0: 0,
          inv: false,
          p: 0,
          x: (col + 0.5) * state.cw,
          y: row * RH + RH / 2,
          delay: 0.05 * col + 0.07 * row
        };
        L.cells.push(c);
        L.byN[n] = c;
      } else {
        b._n = null;
        if (!b._empty) {
          b._empty = true;
          b.className = 'c c-pad';
          b.textContent = '';
          b._d = 0;
          b.removeAttribute('data-n');
          b.removeAttribute('aria-label');
          b.disabled = true;
          b.setAttribute('aria-hidden', 'true');
          b.tabIndex = -1;
        }
      }
    }
    if (!L.el.parentNode) state.cal.append(L.el);
    sizeLayer(L);
    refresh(L, true);
    return L;
  }

  function sizeLayer(L) {
    const lDpr = state.gridDpr || state.dpr;
    const pw = Math.round(state.cw * 7 * lDpr),
      ph = Math.round(CH * lDpr);
    if (pw > 0 && ph > 0) {
      const perf = typeof PIQPerf !== 'undefined' ? PIQPerf : null;
      if (perf) {
        perf.resizeCanvas(L.cv, pw, ph);
        perf.resizeCanvas(fxc, pw, ph);
      } else {
        if (L.cv.width !== pw || L.cv.height !== ph) {
          L.cv.width = pw;
          L.cv.height = ph;
        }
        if (fxc.width !== pw || fxc.height !== ph) {
          fxc.width = pw;
          fxc.height = ph;
        }
      }
    }
    if (L._cw !== state.cw) {
      L._cw = state.cw;
      for (let i = 0; i < L.cells.length; i++) {
        const c = L.cells[i];
        c.x = (c.col + 0.5) * state.cw;
        c.y = c.row * RH + RH / 2;
      }
    }
  }

  const AW = { period: 'cal.aPeriod', pred: 'cal.aPred', ov: 'cal.aOv', ovWin: 'cal.aOvWin' };
  let batch = 0;
  function refresh(L, first, forceLabels) {
    const today = core.m.TODAY,
      loc = core.i18n.locale();
    let monthLbl;
    try {
      monthLbl = new Intl.DateTimeFormat(loc, { month: 'long', timeZone: 'UTC' }).format(
        core.m.dOf(toN(L.v.y, L.v.m, 1))
      );
    } catch (_) {
      monthLbl = core.i18n.date(toN(L.v.y, L.v.m, 1), { month: 'long' });
    }
    const needLabelLoc = forceLabels || L._lblLoc !== loc;
    L._lblLoc = loc;
    batch = 0;
    for (let i = 0; i < L.cells.length; i++) {
      const c = L.cells[i];
      const ty = typeOf(c.n) || '',
        sf = softOf(c.n) ? 1 : 0,
        isTd = c.n == today,
        isPast = c.n < today;
      const changed = ty !== c.type || sf !== c.sf;
      if (changed) {
        if (c.type !== undefined && !first && !state.reduce) {
          const dl = 0.055 * Math.min(batch++, 16);
          c.t0 = state.now + dl;
          if (c.type && !ty) {
            c.gh = { t0: state.now + dl, kind: c.type == 'period' ? (c.n === state.cutDay ? 'cut' : 'out') : 'fade' };
          }
          if (Math.abs(L.x) < state.W * 0.5) state.wave(...ptC(c, L), dl);
        }
        c.type = ty;
        c.sf = sf;
      }
      if (c._td !== isTd) {
        c._td = isTd;
        c.el.classList.toggle('td', isTd);
      }
      if (c._past !== isPast) {
        c._past = isPast;
        c.el.classList.toggle('past', isPast);
      }
      const lblKey = `${c.d}|${isTd ? 1 : 0}|${ty}|${sf}`;
      if (needLabelLoc || c._lblKey !== lblKey) {
        c._lblKey = lblKey;
        const dayText = loc === 'zh-CN' ? `${monthLbl}${c.d}日` : `${monthLbl} ${c.d}`;
        c.el.setAttribute(
          'aria-label',
          dayText +
            (isTd ? core.i18n.t('cal.aToday') : '') +
            (AW[ty] ? core.i18n.t(AW[ty]) : sf ? core.i18n.t('cal.aSoft') : '')
        );
      }
    }
  }

  function drawLayer(L, t) {
    const today = core.m.TODAY;
    const c = L.c,
      A = 1.65 * state.clamp(1 - Math.abs(L.x) / state.W),
      sh = L.x * 0.12,
      R = 17,
      lDpr = state.gridDpr || state.dpr;
    c.setTransform(lDpr, 0, 0, lDpr, 0, 0);
    c.clearRect(0, 0, state.cw * 7, CH);
    c.lineCap = 'round';
    c.save();
    c.translate(sh, 0);
    let fxUsed = false;
    let efReady = false;
    const prepEf = () => {
      if (efReady) return;
      efReady = true;
      ef.setTransform(lDpr, 0, 0, lDpr, 0, 0);
      ef.clearRect(0, 0, state.cw * 7, CH);
      ef.save();
      ef.translate(sh, 0);
      ef.lineCap = 'round';
    };

    for (const k of L.cells) {
      const pop = k.t0 > 0 ? back(state.clamp((t - k.t0) / 0.85)) : 1;
      k.p = state.clamp((A - k.delay) / 0.5) * pop;
    }
    for (const k of L.cells) {
      const nx = L.byN[k.n + 1];
      if (!nx || !k.type || k.type != nx.type || k.row != nx.row || (k.type != 'period' && k.type != 'pred')) continue;
      const pl = state.clamp(Math.min(k.p, nx.p));
      if (pl <= 0.01) continue;
      c.strokeStyle = state.ik(k.type == 'period' ? 0.85 : 0.55);
      c.lineWidth = 1;
      c.setLineDash(k.type == 'pred' ? [3, 4] : []);
      let ax, ay, bx, by;
      if (k.row == nx.row) {
        ax = k.x + R + 3;
        ay = k.y;
        bx = nx.x - R - 3;
        by = nx.y;
      } else {
        ax = k.x + state.cw * 0.32;
        ay = k.y + R + 1;
        bx = nx.x - state.cw * 0.32;
        by = nx.y - R - 1;
      }
      c.beginPath();
      c.moveTo(ax, ay);
      c.lineTo(state.lerp(ax, bx, pl), state.lerp(ay, by, pl));
      c.stroke();
      c.setLineDash([]);
    }

    const n0 = L.cells[0].n,
      n1 = L.cells[L.cells.length - 1].n,
      T = 7.8,
      TR = 5.2,
      PL = [];
    for (const cy of core.m.M.cyc) {
      if (cy.ov < n0 - 1 || cy.pe > n1 + 1) continue;
      const o = (cy.s % 5) * 0.7,
        ph = (t + o) % T,
        run = ph < TR && !state.reduce,
        u = run ? state.eio(ph / TR) : 1;
      PL.push({
        cy,
        run,
        u,
        dp: cy.pe + u * (cy.ov - cy.pe),
        age: state.reduce ? 99 : ph - TR,
        key: cy.s + ':' + Math.floor((t + o) / T)
      });
    }

    for (const k of L.cells) {
      const p = k.p,
        x = k.x,
        y = k.y,
        inv = (k.type == 'period' && p > 0.55) || !!(k.gh && k.gh.kind != 'fade' && t > k.gh.t0 && (t - k.gh.t0) / 1.15 < 0.45);
      if (inv !== k.inv) {
        k.inv = inv;
        k.el.classList.toggle('inv', inv);
      }
      if (p > 0.01) {
        if (k.type == 'period') {
          c.fillStyle = state.ik(1);
          c.beginPath();
          c.arc(x, y, R * p, 0, 7);
          c.fill();
          if (k.n == today) {
            const cc = cycAt(k.n);
            if (cc && cc.e == null) {
              c.strokeStyle = state.ik(0.7);
              c.lineWidth = 1;
              c.setLineDash([2, 3]);
              c.lineDashOffset = -t * 8;
              c.beginPath();
              c.arc(x, y, (MG.RO + 0.4 * Math.sin(t * 2)) * p, 0, 7);
              c.stroke();
              c.setLineDash([]);
            }
          }
        } else if (k.type == 'pred') {
          const br = 0.5 + 0.5 * Math.sin(t * 1.6 + k.n * 0.9),
            dx = Math.sin(t * 0.7 + k.n * 1.7) * 0.7,
            dy = Math.cos(t * 0.6 + k.n * 2.3) * 0.7;
          c.strokeStyle = state.ik(0.5 + 0.25 * br);
          c.lineWidth = 1;
          c.setLineDash([3, 3.68]);
          c.lineDashOffset = -t * 3;
          c.beginPath();
          c.arc(x + dx, y + dy, R * p, 0, 7);
          c.stroke();
          c.setLineDash([]);
        } else if (k.type == 'ov') {
          const q = PL.find(z => z.cy.ov == k.n),
            pop = q && !q.run && q.age < 2.6 ? Math.exp(-q.age * 3) : 0,
            ant = q && q.run ? Math.pow(q.u, 3) : 0,
            gl = 0.5 + 0.5 * Math.sin(t * 2.4),
            gR = 24 * p * (1 + 0.35 * pop + 0.2 * ant),
            g = c.createRadialGradient(x, y, Math.min(10, gR * 0.4), x, y, gR);
          g.addColorStop(0, state.ik(0));
          g.addColorStop(0.24, state.ik(0.3 + 0.12 * gl + 0.3 * ant + 0.32 * pop));
          g.addColorStop(1, state.ik(0));
          c.fillStyle = g;
          c.fillRect(x - 40, y - 40, 80, 80);
          c.strokeStyle = state.ik(0.95);
          c.lineWidth = 1.1 + 0.8 * pop;
          state.sp(c, x, y, (13.5 + 1.5 * gl) * p * (1 + 0.22 * pop), 0);
          c.lineWidth = 0.8;
          for (let qi = 0; qi < 4; qi++) {
            const a = (qi * Math.PI) / 2 + Math.PI / 4 + t * 0.3,
              r1 = 14 * p,
              r2 = (17.5 + 3 * gl) * p * (1 + 0.18 * pop);
            c.beginPath();
            c.moveTo(x + Math.cos(a) * r1, y + Math.sin(a) * r1);
            c.lineTo(x + Math.cos(a) * r2, y + Math.sin(a) * r2);
            c.stroke();
          }
        } else if (k.type == 'ovWin') {
          let bo = 0;
          for (const q of PL) if (q.run) bo = Math.max(bo, state.gauss(k.n - q.dp, 0.85));
          const hw = (6.5 + 2.5 * bo) * p;
          c.strokeStyle = state.ik(0.8 + 0.2 * bo);
          c.lineWidth = 1.4 + 1.1 * bo;
          c.beginPath();
          c.moveTo(x - hw, y + MG.LN);
          c.lineTo(x + hw, y + MG.LN);
          c.stroke();
          c.fillStyle = state.ik(0.8 + 0.2 * bo);
          [-1, 1].forEach(o => {
            c.beginPath();
            c.arc(x + o * hw, y + MG.LN, 1.3 + 0.7 * bo, 0, 7);
            c.fill();
          });
        }
        if (k.sf && !k.type) {
          const br = 0.5 + 0.5 * Math.sin(t * 1.9 + k.n);
          c.fillStyle = state.ik((0.2 + 0.22 * br) * p);
          for (let qi = 0; qi < 3; qi++) {
            const a = t * 0.45 + qi * 2.1 + k.n,
              r = 15.2 + 1.4 * qi + Math.sin(t + qi) * 0.6;
            c.beginPath();
            c.arc(x + Math.cos(a) * r, y + Math.sin(a) * r, 1.1, 0, 7);
            c.fill();
          }
        }
      }
      if (k.gh) {
        const a = (t - k.gh.t0) / 1.15;
        if (a >= 1) k.gh = null;
        else if (a >= 0) {
          const e = 1 - Math.pow(1 - a, 3),
            kd = k.gh.kind;
          if (!k.gh.sp) {
            k.gh.sp = 1;
            if (kd != 'fade' && Math.abs(L.x) < state.W * 0.5) {
              const pt = ptC(k, L);
              dust(pt[0], pt[1], kd == 'cut' ? 4 : 5);
            }
          }
          if (kd != 'fade') {
            c.fillStyle = state.ik(0.95 * (1 - e));
            c.beginPath();
            c.arc(x, y, R * (1 - e), 0, 7);
            c.fill();
          }
          c.strokeStyle = state.ik(0.8 * (1 - a));
          c.lineWidth = 1.3 * (1 - a) + 0.4;
          c.beginPath();
          c.arc(x, y, R * (kd == 'fade' ? 1 + 0.6 * e : 0.25 + 1.5 * e), 0, 7);
          c.stroke();
          if (kd == 'cut') {
            c.lineWidth = 1.2;
            c.strokeStyle = state.ik(0.9 * (1 - a));
            c.beginPath();
            c.moveTo(x - 9 - 9 * e, y + 9 + 9 * e);
            c.lineTo(x + 9 + 9 * e, y - 9 - 9 * e);
            c.stroke();
          }
          if (kd == 'out') {
            c.lineWidth = 0.8;
            c.strokeStyle = state.ik(0.7 * (1 - a));
            for (let qi = 0; qi < 8; qi++) {
              const an = (qi * Math.PI) / 4,
                r1 = R * (1 - e) + 3,
                r2 = r1 + 10 * (1 - e);
              c.beginPath();
              c.moveTo(x + Math.cos(an) * r1, y + Math.sin(an) * r1);
              c.lineTo(x + Math.cos(an) * r2, y + Math.sin(an) * r2);
              c.stroke();
            }
          }
        }
      }
      if (k.n == today) {
        c.strokeStyle = state.ik(0.95);
        c.lineWidth = 1;
        c.beginPath();
        c.arc(x, y, MG.RT, 0, 7);
        c.stroke();
        const a = t * 1.3;
        c.fillStyle = state.ik(1);
        c.beginPath();
        c.arc(x + Math.cos(a) * MG.RT, y + Math.sin(a) * MG.RT, 1.8, 0, 7);
        c.fill();
      }
    }

    const at = dd => {
      const i = Math.floor(dd + 1e-9),
        f = dd - i,
        a = L.byN[i],
        b = L.byN[i + 1];
      let x,
        y,
        al = 1;
      if (a && b) {
        if (a.row == b.row) {
          x = state.lerp(a.x, b.x, f);
          y = a.y;
        } else if (f < 0.5) {
          x = a.x + state.cw * 0.7 * f * 2;
          y = a.y;
          al = 1 - f * 2;
        } else {
          x = b.x - state.cw * 0.7 * (1 - (f - 0.5) * 2);
          y = b.y;
          al = (f - 0.5) * 2;
        }
      } else if (a) {
        x = a.x + f * state.cw;
        y = a.y;
        al = 1 - f;
      } else if (b) {
        x = b.x - (1 - f) * state.cw;
        y = b.y;
        al = f;
      } else return null;
      return { x, y: y + MG.LN, al: state.clamp(al) };
    };

    for (const w of core.m.seg.lc) {
      if (w.phase == 'follicular') {
        for (let n = w.s; n <= w.e; n++) {
          const k = L.byN[n];
          if (!k || k.type) continue;
          c.fillStyle = state.ik(0.28 * state.clamp(k.p));
          c.beginPath();
          c.arc(k.x, k.y + MG.LN, 1.1, 0, 7);
          c.fill();
        }
      }
    }

    for (const q of PL) {
      const cy = q.cy;
      const lift = dd => {
        const z = state.clamp(dd - (cy.ov - 1));
        return z * z * (3 - 2 * z);
      };
      if (q.run) {
        const fi = state.clamp(q.u / 0.05),
          h = at(q.dp);
        if (h) {
          for (let j = 10; j >= 1; j--) {
            const dd = q.dp - j * 0.14;
            if (dd < cy.pe) continue;
            const z = at(dd);
            if (!z) continue;
            c.fillStyle = state.ik((1 - j / 11) * z.al * 0.85 * fi);
            c.beginPath();
            c.arc(z.x, z.y - MG.LN * lift(dd), 3.8 * (1 - j / 13), 0, 7);
            c.fill();
          }
          const hy = h.y - MG.LN * lift(q.dp),
            g = c.createRadialGradient(h.x, hy, 0, h.x, hy, 22);
          g.addColorStop(0, state.ik(0.8 * h.al * fi));
          g.addColorStop(0.35, state.ik(0.22 * h.al * fi));
          g.addColorStop(1, state.ik(0));
          c.fillStyle = g;
          c.fillRect(h.x - 22, hy - 22, 44, 44);
          c.fillStyle = state.ik(h.al * fi);
          c.beginPath();
          c.arc(h.x, hy, 4.3, 0, 7);
          c.fill();
          c.strokeStyle = state.ik(0.55 * h.al * fi);
          c.lineWidth = 0.8;
          c.beginPath();
          c.arc(h.x, hy, 7.5 + 1.5 * Math.sin(t * 9), 0, 7);
          c.stroke();
        }
      } else if (q.age < 2.6) {
        const k = L.byN[cy.ov];
        if (!k) continue;
        const age = q.age,
          a = state.clamp(age / 2.4),
          e = 1 - Math.pow(1 - a, 3),
          x = k.x,
          y = k.y;
        if (age < 0.5 && Math.abs(L.x) < state.W * 0.4 && !FIRED.has(q.key)) {
          FIRED.add(q.key);
          if (FIRED.size > 40) FIRED.clear();
          state.wave(...ptC(k, L));
        }
        prepEf();
        const R2 = 26 + 42 * e,
          g = ef.createRadialGradient(x, y, Math.min(14, R2 * 0.54), x, y, R2);
        g.addColorStop(0, state.ik(0));
        g.addColorStop(0.2, state.ik(0.62 * (1 - a)));
        g.addColorStop(1, state.ik(0));
        ef.fillStyle = g;
        ef.fillRect(x - R2, y - R2, R2 * 2, R2 * 2);
        fxUsed = true;
        for (let j = 0; j < 3; j++) {
          const aj = state.clamp((age - j * 0.24) / 1.5);
          if (aj <= 0 || aj >= 1) continue;
          ef.strokeStyle = state.ik(0.75 * (1 - aj));
          ef.lineWidth = 1.3 * (1 - aj) + 0.4;
          ef.beginPath();
          ef.arc(x, y, 20 + 48 * (1 - Math.pow(1 - aj, 3)), 0, 7);
          ef.stroke();
        }
        for (let m = 0; m < 16; m++) {
          const ang = (m * Math.PI) / 8 + age * 0.35,
            lg = m % 2 == 0,
            r1 = 20 + (lg ? 34 : 24) * e,
            r2 = r1 + (lg ? 14 : 9) * (1 - a);
          ef.strokeStyle = state.ik((1 - a) * (lg ? 0.95 : 0.6));
          ef.lineWidth = lg ? 1.3 : 0.8;
          ef.beginPath();
          ef.moveTo(x + Math.cos(ang) * r1, y + Math.sin(ang) * r1);
          ef.lineTo(x + Math.cos(ang) * r2, y + Math.sin(ang) * r2);
          ef.stroke();
        }
      }
    }
    c.restore();
    if (efReady) ef.restore();
    if (fxUsed) {
      ef.setTransform(lDpr, 0, 0, lDpr, 0, 0);
      ef.globalCompositeOperation = 'destination-in';
      const F = 22;
      let fg = ef.createLinearGradient(0, 0, 0, F);
      fg.addColorStop(0, 'rgba(0,0,0,0)');
      fg.addColorStop(1, 'rgba(0,0,0,1)');
      ef.fillStyle = fg;
      ef.fillRect(0, 0, state.cw * 7, CH);
      fg = ef.createLinearGradient(0, CH - F, 0, CH);
      fg.addColorStop(0, 'rgba(0,0,0,1)');
      fg.addColorStop(1, 'rgba(0,0,0,0)');
      ef.fillStyle = fg;
      ef.fillRect(0, 0, state.cw * 7, CH);
      fg = ef.createLinearGradient(0, 0, F, 0);
      fg.addColorStop(0, 'rgba(0,0,0,0)');
      fg.addColorStop(1, 'rgba(0,0,0,1)');
      ef.fillStyle = fg;
      ef.fillRect(0, 0, state.cw * 7, CH);
      fg = ef.createLinearGradient(state.cw * 7 - F, 0, state.cw * 7, 0);
      fg.addColorStop(0, 'rgba(0,0,0,1)');
      fg.addColorStop(1, 'rgba(0,0,0,0)');
      ef.fillStyle = fg;
      ef.fillRect(0, 0, state.cw * 7, CH);
      ef.globalCompositeOperation = 'source-over';
      c.drawImage(fxc, 0, 0, state.cw * 7, CH);
    }
  }

  function lens(L, dt) {
    const k = state.sel != null && L.byN[state.sel],
      on = k && state.pOpen && !state.dragging && Math.abs(L.x) < state.W * 0.5;
    if (k && L.ls < 0.03) {
      L.lx = k.x;
      L.ly = k.y;
      L.lvx = L.lvy = 0;
    }
    if (k) {
      L.lvx += ((k.x - L.lx) * 260 - L.lvx * 22) * dt;
      L.lvy += ((k.y - L.ly) * 260 - L.lvy * 22) * dt;
      L.lx += L.lvx * dt;
      L.ly += L.lvy * dt;
    }
    L.ls += ((on ? 1 : 0) - L.ls) * (1 - Math.exp(-dt * (on ? 11 : 14)));
    const sx = 1 + state.clamp(Math.hypot(L.lvx, L.lvy) / 1500, 0, 0.22),
      s = Math.max(0, L.ls),
      ang = Math.atan2(L.lvy, L.lvx) * 57.3;
    const onLn = s > 0.02;
    if (L._ln !== onLn) {
      L._ln = onLn;
      L.ln.style.display = onLn ? '' : 'none';
      L.ln.style.visibility = onLn ? 'visible' : 'hidden';
    }
    if (onLn) {
      L.ln.style.transform = `translate3d(${(L.lx - 23).toFixed(1)}px,${(L.ly - 23).toFixed(
        1
      )}px,0) rotate(${ang.toFixed(0)}deg) scale(${(s * sx).toFixed(3)},${(s / sx).toFixed(3)}) rotate(${(-ang).toFixed(
        0
      )}deg)`;
    }
  }

  function ensureW() {
    if (state.W > 0) return true;
    const w = state.cal.clientWidth || state.cal.getBoundingClientRect().width;
    if (w > 0) {
      state.W = w;
      state.cw = (w - 36) / 7;
      state.L3.forEach(sizeLayer);
      return true;
    }
    return false;
  }

  function layout() {
    ensureW();
    const v = Math.abs(state.offV),
      flt = v > 260 ? `blur(${state.clamp((v - 260) * 0.0016, 0, 2.2).toFixed(2)}px)` : '',
      idle = !state.dragging && Math.abs(state.off) < 0.5 && Math.abs(state.offV) < 0.5 && Math.abs(state.tgt) < 0.5;
    state.L3.forEach((L, i) => {
      L.x = state.off + (i - 1) * state.W;
      const vis = idle ? (i === 1 ? 'visible' : 'hidden') : 'visible';
      if (L._vis !== vis) {
        L._vis = vis;
        L.el.style.visibility = vis;
      }
      const tx = idle && i === 1 && Math.abs(L.x) < 0.5 ? '' : `translate3d(${L.x.toFixed(1)}px,0,0)`;
      if (L._tx !== tx) {
        L._tx = tx;
        L.el.style.transform = tx;
      }
      if (L._flt !== flt) {
        L._flt = flt;
        L.el.style.filter = flt;
      }
    });
  }

  function setMonthTitle(dir) {
    const mname = core.i18n.date(toN(state.view.y, state.view.m, 1), { month: 'long' });
    state.roll(state.$('#mt'), `${mname} <small>${state.view.y}</small>`, dir);
    state.$('#pv').disabled = !canGo(-1);
    state.$('#nx').disabled = !canGo(1);
    state.$('#pv').style.opacity = canGo(-1) ? 1 : 0.35;
    state.$('#nx').style.opacity = canGo(1) ? 1 : 0.35;
    state.unm();
  }

  function mount() {
    ensureW();
    const prev = state.L3.slice();
    state.L3 = [
      build(shift(state.view, -1), prev[0]),
      build(state.view, prev[1]),
      build(shift(state.view, 1), prev[2])
    ];
    layout();
  }

  function commit(dir) {
    ensureW();
    state.view = shift(state.view, dir);
    if (dir > 0) {
      const reused = state.L3[0];
      state.L3 = [state.L3[1], state.L3[2], build(shift(state.view, 1), reused)];
    } else {
      const reused = state.L3[2];
      state.L3 = [build(shift(state.view, -1), reused), state.L3[0], state.L3[1]];
    }
    state.off = 0;
    state.offV = 0;
    state.tgt = 0;
    layout();
    setMonthTitle(dir);
    const r = state.calRect || state.cal.getBoundingClientRect();
    state.wave(innerWidth / 2, r.top + CH / 2);
    state.buzz(7);
  }

  function go(dir) {
    ensureW();
    state.detail && state.detail.cancelQlTimer && state.detail.cancelQlTimer();
    if (!canGo(dir)) {
      state.offV = -dir * -300;
      return;
    }
    state.tgt = -dir * state.W;
  }

  function jump(v) {
    ensureW();
    state.detail && state.detail.cancelQlTimer && state.detail.cancelQlTimer();
    state.dragging = false;
    state.offV = 0;
    state.tgt = 0;
    const d = mIdx(v) - mIdx(state.view);
    if (!d) {
      layout();
      return;
    }
    const old0 = state.L3[0],
      old1 = state.L3[1],
      old2 = state.L3[2];
    state.view = v;
    if (d === 1) {
      state.L3 = [old1, old2, build(shift(state.view, 1), old0)];
      state.off = state.W;
    } else if (d === -1) {
      state.L3 = [build(shift(state.view, -1), old2), old0, old1];
      state.off = -state.W;
    } else {
      if (old1 && old1.el) old1.el.remove();
      state.L3 = [
        build(shift(state.view, -1), old0),
        build(state.view),
        build(shift(state.view, 1), old2)
      ];
      state.off = state.reduce ? 0 : d > 0 ? state.W : -state.W;
    }
    layout();
    setMonthTitle(d > 0 ? 1 : -1);
  }

  state.$('#pv').onclick = () => go(-1);
  state.$('#nx').onclick = () => go(1);
  state.addEventListener('keydown', e => {
    if (/^(TEXTAREA|INPUT)$/.test(e.target.tagName)) return;
    if (e.key == 'ArrowLeft') go(-1);
    if (e.key == 'ArrowRight') go(1);
    if (e.key == 'Escape') state.detail.closeP();
  });

  const dust = (x, y, n = 5) => {
    if (state.reduce) return;
    for (let i = 0; i < n; i++) {
      state.motes.push({
        x,
        y,
        t0: state.now + 0.1 + state.rnd(i, 7) * 0.35,
        dur: 1.3 + state.rnd(i, 8) * 0.9,
        ti: Math.floor(state.rnd(i + state.now * 7, 9) * state.S.length) % state.S.length,
        cx: (state.rnd(i, 3) - 0.5) * 90
      });
    }
  };

  return { mount, commit, go, jump, setMonthTitle, sizeLayer, refresh, drawLayer, lens, layout, canGo };
};
