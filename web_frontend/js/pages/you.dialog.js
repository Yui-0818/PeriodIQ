/* ===== you.dialog.js =====
 * You page event-horizon dialog: star-chain passphrase entry, hold-to-erase,
 * two-step confirmation, and dual-step risk acknowledgement phrase input.
 */
const YouDialog = (core, PG, state) => {
  const dlg = state.$('#dlg'),
    dgi = dlg.querySelector('.dgi'),
    dh = state.$('#dh'),
    dpx = state.$('#dmsg'),
    dstep = state.$('#dstep'),
    dano = state.$('#dano'),
    sec = state.$('#sec'),
    secin = state.$('#secin'),
    secc = state.$('#secc'),
    secx = secc.getContext('2d'),
    derr = state.$('#derr'),
    hb = state.$('#hold'),
    dok = state.$('#dok'),
    dno = state.$('#dno'),
    dgc = state.$('#dgc'),
    dgx = dgc.getContext('2d'),
    demo = state.$('#demo');

  state.dS = null;
  let dO = { x: 0.5, y: 0.5 },
    SKs = [],
    ghosts = [],
    secErr = -9,
    secGo = -9,
    secW = 300,
    dgW = 394,
    dgH = 660;
  let riskBox = null,
    riskIn = null,
    riskCk = null;

  const DP = Array.from({ length: 72 }, (_, i) => ({
    a: state.rnd(i, 1) * state.TAU,
    r: 30 + state.rnd(i, 2) * 330,
    w: (0.2 + state.rnd(i, 3) * 0.6) * (i % 2 ? 1 : -1),
    z: state.rnd(i, 4)
  }));
  const TT = (v, key, tvars) => (key ? core.i18n.t(key, tvars) : v == null ? '' : v);

  function clearRiskBox() {
    if (riskIn) riskIn.value = '';
    if (riskBox && riskBox.parentElement) riskBox.remove();
    riskBox = null;
    riskIn = null;
    riskCk = null;
  }

  function renderRiskBox(o) {
    clearRiskBox();
    if (!o || !o.riskPhrase) return;
    riskBox = document.createElement('div');
    riskBox.className = 'risk-box';
    riskBox.style.display = 'grid';
    riskBox.style.gap = '10px';
    riskBox.style.margin = '12px 0';
    riskBox.style.textAlign = 'left';

    const phraseEl = document.createElement('div');
    phraseEl.className = 'risk-phrase';
    phraseEl.textContent = o.riskPhrase;
    phraseEl.addEventListener('copy', e => e.preventDefault());

    riskIn = document.createElement('input');
    riskIn.className = 'risk-in';
    riskIn.type = 'text';
    riskIn.autocomplete = 'off';
    riskIn.autocapitalize = 'off';
    riskIn.spellcheck = false;
    riskIn.placeholder = TT(o.riskPh, o.K && o.K.riskPh) || '';
    const blockPaste = e => {
      e.preventDefault();
      derr.textContent = core.i18n.t('noPass.pasteBlocked');
      secErr = state.now;
    };
    riskIn.addEventListener('paste', blockPaste);
    riskIn.addEventListener('drop', blockPaste);
    riskIn.addEventListener('beforeinput', e => {
      if (e.inputType === 'insertFromPaste' || e.inputType === 'insertFromDrop') {
        blockPaste(e);
      }
    });
    riskIn.addEventListener('input', () => {
      derr.textContent = '';
    });
    riskIn.addEventListener('keydown', e => {
      if (e.key === 'Enter') {
        e.preventDefault();
        submit();
      }
    });

    const lbl = document.createElement('label');
    lbl.className = 'risk-ck';
    riskCk = document.createElement('input');
    riskCk.type = 'checkbox';
    riskCk.addEventListener('change', () => {
      derr.textContent = '';
    });
    const span = document.createElement('span');
    span.textContent = TT(o.riskCheck, o.K && o.K.riskCheck);
    lbl.append(riskCk, span);

    riskBox.append(phraseEl, riskIn, lbl);
    dano.after(riskBox);
  }

  function dlgTexts(o) {
    const K = o.K || {};
    dstep.textContent = TT(o.step, K.step);
    dh.textContent = TT(o.title, K.title);
    dpx.textContent = TT(o.text, K.text, K.tvars);
    dok.textContent = TT(o.ok, K.ok) || core.i18n.t('ui.confirm');
    dno.textContent = TT(o.no, K.no) || core.i18n.t('ui.cancel');
    demo.textContent = '';
  }

  function repaintDlg() {
    if (!state.dS) return;
    dlgTexts(state.dS);
    if (state.dS.riskPhrase) {
      const K = state.dS.K || {};
      const nextPhrase = TT(state.dS.riskPhrase, K.riskPhrase);
      state.dS.riskPhrase = nextPhrase;
      if (riskBox) {
        const p = riskBox.querySelector('.risk-phrase');
        if (p) p.textContent = nextPhrase;
        if (riskIn) riskIn.placeholder = TT(state.dS.riskPh, K.riskPh) || '';
        const sp = riskBox.querySelector('.risk-ck span');
        if (sp) sp.textContent = TT(state.dS.riskCheck, K.riskCheck);
      }
    }
  }

  function paintDlg(o) {
    dlgTexts(o);
    dano.innerHTML = (o.anomalies || []).map(a => `<div>${state.esc(a)}</div>`).join('');
    renderRiskBox(o);
    sec.classList.toggle('on', !!o.secret);
    derr.textContent = '';
    hb.hidden = !o.hold;
    dok.hidden = !!o.hold;
    dno.hidden = false;
    secin.value = '';
    SKs.length = 0;
    ghosts.length = 0;
    state.hp = 0;
    hb.style.setProperty('--p', 0);
  }

  function showDlg(o, swap) {
    swap = swap ?? dlg.classList.contains('on');
    const prev = state.dS;
    state.dS = o;
    o.held = false;
    o.busy = false;
    o.opener = o.opener || (prev && prev.opener) || (o.origin && o.origin.el);
    if (!o.origin) o.origin = prev && prev.origin;
    if (swap) {
      if (state.reduce || !dgi.animate) {
        paintDlg(o);
      } else {
        dgi.animate(
          [
            { opacity: 1, filter: 'blur(0)' },
            { opacity: 0, filter: 'blur(10px)' }
          ],
          { duration: 200 }
        ).onfinish = () => {
          if (state.dS !== o) return;
          paintDlg(o);
          dgi.animate(
            [
              { opacity: 0, filter: 'blur(10px)' },
              { opacity: 1, filter: 'blur(0)' }
            ],
            { duration: 520, easing: 'cubic-bezier(.2,.9,.1,1)' }
          );
          focusDlg();
        };
      }
    } else {
      paintDlg(o);
      const sr = state.stage.getBoundingClientRect(),
        og = o.origin || { x: sr.left + state.W / 2, y: sr.top + 300 };
      dO = { x: og.x - sr.left, y: og.y - sr.top };
      dlg.style.setProperty('--cx', dO.x + 'px');
      dlg.style.setProperty('--cy', dO.y + 'px');
      dgH = state.stage.clientHeight;
      fitCv();
      state.$$('.sat,#pf').forEach(e => (e.inert = true));
      dlg.inert = false;
      dlg.setAttribute('aria-hidden', 'false');
      dlg.classList.add('on');
      state.wave(og.x, og.y);
      state.pulseAt(og.x, og.y, 1);
      core.buzz(12);
      setTimeout(focusDlg, state.reduce ? 0 : 620);
    }
    if (swap && state.reduce) focusDlg();
  }

  function focusDlg() {
    if (!state.dS) return;
    try {
      (state.dS.secret ? secin : riskIn ? riskIn : state.dS.hold ? hb : dok).focus({ preventScroll: true });
    } catch (_) {}
  }

  function closeDlg(fromScrub) {
    if (!state.dS) return;
    const prev = state.dS;
    const op = prev.opener;
    state.dS = null;
    state.holding = false;
    state.hp = 0;
    secin.value = '';
    SKs.length = 0;
    ghosts.length = 0;
    if (secx && secc) {
      secx.setTransform(1, 0, 0, 1, 0, 0);
      secx.clearRect(0, 0, secc.width, secc.height);
    }
    clearRiskBox();
    dlg.classList.remove('on');
    dlg.inert = true;
    dlg.setAttribute('aria-hidden', 'true');
    state.$$('.sat,#pf').forEach(e => (e.inert = false));
    if (prev && typeof prev.onScrub === 'function') {
      try {
        prev.onScrub();
      } catch (_) {}
    }
    if (!fromScrub) {
      try {
        op && op.focus && op.focus({ preventScroll: true });
      } catch (_) {}
    }
  }

  function runAfter(o, r) {
    if (!r || typeof r.after !== 'function') return;
    const isValid =
      core._data && typeof core._data.captureAuthGuard === 'function'
        ? core._data.captureAuthGuard()
        : () => !!(core.api && core.api.auth && core.api.auth.state().authed);
    setTimeout(function () {
      if (!isValid()) return;
      try {
        r.after(o);
      } catch (_) {}
    }, state.reduce ? 0 : o.secret ? 260 : 300);
  }

  function failDlg(o, r) {
    o.busy = false;
    if (state.dS !== o) return;
    secin.value = '';
    SKs.length = 0;
    ghosts.length = 0;
    const msg = r && r.message ? r.message : core.errors.text('INTERNAL_ERROR');
    secErr = state.now;
    derr.textContent = msg;
    if (derr.animate && !state.reduce) {
      derr.animate(
        [
          { opacity: 0, filter: 'blur(6px)' },
          { opacity: 1, filter: 'blur(0)' }
        ],
        { duration: 420 }
      );
    }
    SKs.forEach(s => {
      s.vx += (state.rnd(s.i, 9) - 0.5) * 900;
      s.vy += (state.rnd(s.i, 8) - 0.5) * 600;
    });
    const sr = state.stage.getBoundingClientRect();
    state.wave(sr.left + state.W / 2, sr.top + dO.y);
    state.pulseAt(sr.left + state.W / 2, sr.top + dO.y, -0.8);
    core.buzz([30, 50, 30]);
    const retry = r && r.then;
    if (typeof retry === 'function') {
      setTimeout(function () {
        if (state.dS === o) retry();
      }, 1100);
    }
  }

  function finishDlg(o, r) {
    if (!r || typeof r !== 'object') r = { ok: false, message: core.errors.text('INTERNAL_ERROR') };
    if (!r.ok) {
      failDlg(o, r);
      return;
    }
    if (state.dS === o) {
      if (r.next) {
        showDlg(r.next(), true);
        return;
      }
      o.busy = true;
      secGo = state.now;
      if (o.secret) {
        const p = dO;
        state.wave(state.stage.getBoundingClientRect().left + p.x, state.stage.getBoundingClientRect().top + p.y);
      }
      core.buzz([8, 24, 8]);
      if (!r.keepOpen) {
        setTimeout(function () {
          if (state.dS === o) closeDlg();
        }, state.reduce ? 0 : o.secret ? 700 : 250);
      }
    }
    runAfter(o, r);
  }

  function submit() {
    const o = state.dS;
    if (!o || o.busy || o.hold) return;
    let arg = null;
    if (o.secret) arg = secin.value;
    else if (o.riskPhrase) {
      arg = {
        phrase: riskIn ? riskIn.value : '',
        checked: !!(riskCk && riskCk.checked)
      };
    }
    let r;
    try {
      r = o.onOk(arg);
    } catch (_) {
      failDlg(o, { ok: false, message: core.errors.text('INTERNAL_ERROR') });
      return;
    }
    const isThenable = r && typeof r.then === 'function' && typeof r.ok === 'undefined';
    if (isThenable) {
      o.busy = true;
      Promise.resolve(r).then(
        function (v) {
          finishDlg(o, v);
        },
        function () {
          finishDlg(o, { ok: false, message: core.errors.text('INTERNAL_ERROR') });
        }
      );
      return;
    }
    finishDlg(o, r);
  }

  dok.onclick = submit;
  dno.onclick = () => {
    const o = state.dS;
    closeDlg();
    o && o.onNo && o.onNo();
  };

  secin.oninput = () => {
    const n = Array.from(secin.value || '').length;
    derr.textContent = '';
    while (SKs.length < n) {
      SKs.push({
        i: SKs.length + state.rnd(state.now * 9, 3) * 100,
        x: Math.min(secW - 30, 26 + SKs.length * 22),
        y: 56,
        vx: (state.rnd(SKs.length, 5) - 0.5) * 140,
        vy: -90 - state.rnd(SKs.length, 6) * 90,
        ph: state.rnd(SKs.length + state.now, 1) * state.TAU
      });
    }
    while (SKs.length > n) {
      const s = SKs.pop();
      ghosts.push({ x: s.x, y: s.y, vx: s.vx + (state.rnd(n, 2) - 0.5) * 80, vy: 60, t0: state.now });
    }
  };
  secin.onkeydown = e => {
    if (e.key === 'Enter') {
      e.preventDefault();
      submit();
    }
  };

  function drawSec(t, dt) {
    const w = secW,
      h = 76,
      c = secx,
      n = SKs.length,
      pad = 26,
      step = n > 1 ? Math.min(24, (w - 2 * pad - 16) / (n - 1)) : 0,
      T = state.reduce ? 0 : t,
      ok = state.now - secGo < 0.7,
      er = state.now - secErr < 0.9;
    c.setTransform(state.dpr, 0, 0, state.dpr, 0, 0);
    c.clearRect(0, 0, w, h);
    c.lineCap = 'round';
    c.strokeStyle = state.ib(0.4);
    c.lineWidth = 0.8;
    c.setLineDash([1, 4]);
    c.beginPath();
    c.moveTo(pad, h - 14);
    c.lineTo(w - pad, h - 14);
    c.stroke();
    c.setLineDash([]);
    SKs.forEach((s, i) => {
      const tx = ok ? w / 2 : pad + 8 + i * step,
        ty = ok ? h / 2 : h / 2 - 4 + Math.sin(T * 0.9 + s.ph) * (er ? 9 : 5);
      s.vx += ((tx - s.x) * (ok ? 60 : 120) - s.vx * (ok ? 7 : 12)) * dt;
      s.vy += ((ty - s.y) * 120 - s.vy * 12) * dt;
      s.x += s.vx * dt;
      s.y += s.vy * dt;
    });
    c.strokeStyle = state.ib(0.4);
    c.lineWidth = 0.8;
    c.beginPath();
    SKs.forEach((s, i) => (i ? c.lineTo(s.x, s.y) : c.moveTo(s.x, s.y)));
    c.stroke();
    SKs.forEach((s, i) => {
      const tw = 0.65 + 0.35 * Math.sin(T * 2 + i * 1.7);
      c.fillStyle = state.ib(tw);
      if (state.rnd(i, 7) > 0.55) state.sp(c, s.x, s.y, 4.5 + state.rnd(i, 3) * 2.5, 1);
      else {
        c.beginPath();
        c.arc(s.x, s.y, 2 + state.rnd(i, 4) * 1.4, 0, 7);
        c.fill();
      }
    });
    ghosts = ghosts.filter(g => state.now - g.t0 < 1);
    for (const g of ghosts) {
      const a = state.now - g.t0;
      g.vy += 260 * dt;
      g.x += g.vx * dt;
      g.y += g.vy * dt;
      c.fillStyle = state.ib(1 - a);
      c.beginPath();
      c.arc(g.x, g.y, 1.6, 0, 7);
      c.fill();
    }
    const cxp = n ? pad + 8 + (n - 1) * step + 16 : pad + 8,
      pu = 0.5 + 0.5 * Math.sin(T * 3);
    if (!ok) {
      c.strokeStyle = state.ib(0.5 + 0.4 * pu);
      c.lineWidth = 1.2;
      c.beginPath();
      c.moveTo(cxp, h / 2 - 12);
      c.lineTo(cxp, h / 2 + 4);
      c.stroke();
    }
    if (!n) {
      c.fillStyle = state.ib(0.45);
      c.font = core.canvasFont(600, 13, 'Inter,system-ui,sans-serif');
      c.textAlign = 'left';
      c.textBaseline = 'middle';
      c.fillText(core.i18n.t('you.typePw'), cxp + 10, h / 2 - 4);
    }
    if (er) {
      const u = (state.now - secErr) / 0.9;
      c.strokeStyle = state.ib(0.6 * (1 - u));
      c.lineWidth = 1.2;
      c.beginPath();
      c.arc(w / 2, h / 2, 10 + u * w * 0.5, 0, 7);
      c.stroke();
    }
    if (ok) {
      const u = (state.now - secGo) / 0.7;
      c.strokeStyle = state.ib(0.9 * (1 - u));
      c.lineWidth = 1.4;
      c.beginPath();
      c.arc(w / 2, h / 2, 4 + u * 60, 0, 7);
      c.stroke();
      const g = c.createRadialGradient(w / 2, h / 2, 0, w / 2, h / 2, 26);
      g.addColorStop(0, state.ib(0.9 * (1 - u)));
      g.addColorStop(1, state.ib(0));
      c.fillStyle = g;
      c.fillRect(w / 2 - 26, h / 2 - 26, 52, 52);
    }
  }

  function drawDlg(t, dt) {
    const w = dgW,
      h = dgH,
      c = dgx,
      ox = dO.x,
      oy = dO.y,
      pull = state.dS && state.dS.hold ? state.hp : 0,
      T = state.reduce ? 0 : t;
    c.setTransform(state.dpr, 0, 0, state.dpr, 0, 0);
    c.clearRect(0, 0, w, h);
    c.lineCap = 'round';
    for (let k = 0; k < 3; k++) {
      const r = (70 + k * 46) * (1 - 0.55 * pull) * (1 + 0.04 * Math.sin(T * 1.1 + k * 2));
      c.strokeStyle = state.ib(0.22 - 0.05 * k + 0.25 * pull);
      c.lineWidth = 0.8;
      c.setLineDash(k ? [2, 6] : []);
      c.beginPath();
      c.arc(ox, oy, r, 0, 7);
      c.stroke();
    }
    c.setLineDash([]);
    for (const p of DP) {
      if (!state.reduce) {
        p.r -= dt * (5 + pull * 150) * (0.3 + p.z);
        p.a += p.w * dt * (1 + pull * 5) * (60 / Math.max(14, p.r)) * 0.5;
        if (p.r < 6) {
          p.r = 240 + state.rnd(p.a * 50, 3) * 160;
          p.a = state.rnd(p.a * 40, 5) * state.TAU;
        }
      }
      const x = ox + Math.cos(p.a) * p.r,
        y = oy + Math.sin(p.a) * p.r * 0.82;
      c.fillStyle = state.ib((0.15 + 0.55 * p.z) * state.clamp(p.r / 50) * (0.5 + 0.5 * pull));
      c.beginPath();
      c.arc(x, y, 0.6 + p.z * 1.3, 0, 7);
      c.fill();
    }
    if (pull > 0.02) {
      const g = c.createRadialGradient(ox, oy, 0, ox, oy, 60 + 80 * pull);
      g.addColorStop(0, state.ib(0.55 * pull));
      g.addColorStop(1, state.ib(0));
      c.fillStyle = g;
      c.fillRect(ox - 140, oy - 140, 280, 280);
    }
  }

  function fitCv() {
    state.settings.dials.forEach(d => d.size());
    const aw = state.transfer.air.clientWidth || 300;
    const ah = state.transfer.air.clientHeight || 58;
    state.transfer.air.width = Math.round(aw * state.dpr);
    state.transfer.air.height = Math.round(ah * state.dpr);
    secW = sec.clientWidth || 300;
    secc.width = Math.round(secW * state.dpr);
    secc.height = Math.round(76 * state.dpr);
    dgW = state.stage.clientWidth || 394;
    dgH = state.stage.clientHeight || 660;
    dgc.width = Math.round(dgW * state.dpr);
    dgc.height = Math.round(dgH * state.dpr);
    state.settings.selDays(state.ST.reminder_days, false);
  }

  function scrubLock() {
    closeDlg(true);
    secin.value = '';
    SKs.length = 0;
    ghosts.length = 0;
    clearRiskBox();
    derr.textContent = '';
    dano.textContent = '';
    dpx.textContent = '';
    if (secx && secc) {
      secx.setTransform(1, 0, 0, 1, 0, 0);
      secx.clearRect(0, 0, secc.width, secc.height);
    }
    if (dgx && dgc) {
      dgx.setTransform(1, 0, 0, 1, 0, 0);
      dgx.clearRect(0, 0, dgc.width, dgc.height);
    }
  }
  if (typeof core.registerLockScrub === 'function') {
    core.registerLockScrub('you.dialog', scrubLock);
  }

  state.hb = hb;
  return { showDlg, closeDlg, repaintDlg, drawDlg, drawSec, fitCv, dstep, dh, dpx, sec, demo, dok, dno, derr };
};
