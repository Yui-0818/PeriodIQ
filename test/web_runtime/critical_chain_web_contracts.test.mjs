// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const WEB_ROOT = path.join(REPO_ROOT, 'web_frontend');

function readWeb(relPath) {
  return fs.readFileSync(path.join(WEB_ROOT, relPath), 'utf8');
}

function makeClassList(initial = []) {
  const set = new Set(initial);
  return {
    add: (...names) => names.forEach(n => n && set.add(n)),
    remove: (...names) => names.forEach(n => set.delete(n)),
    toggle: (name, force) => {
      if (force === undefined) {
        if (set.has(name)) {
          set.delete(name);
          return false;
        }
        set.add(name);
        return true;
      }
      if (force) set.add(name);
      else set.delete(name);
      return !!force;
    },
    contains: name => set.has(name),
    toArray: () => Array.from(set)
  };
}

function makeCanvasCtx() {
  const ops = [];
  const noop = () => {};
  return {
    ops,
    setTransform: noop,
    clearRect: (x, y, w, h) => ops.push(['clearRect', x, y, w, h]),
    fillRect: noop,
    beginPath: noop,
    closePath: noop,
    moveTo: noop,
    lineTo: noop,
    quadraticCurveTo: noop,
    arc: noop,
    ellipse: noop,
    fill: noop,
    stroke: noop,
    save: noop,
    restore: noop,
    clip: noop,
    setLineDash: noop,
    drawImage: noop,
    fillText: noop,
    createImageData: (w, h) => ({ data: new Uint8ClampedArray(w * h * 4), width: w, height: h }),
    putImageData: noop,
    createRadialGradient: () => ({ addColorStop: noop }),
    createLinearGradient: () => ({ addColorStop: noop }),
    createConicGradient: () => ({ addColorStop: noop })
  };
}

function makeElement(tagName = 'div', id = '', opts = {}) {
  const attrs = new Map();
  const listeners = new Map();
  const children = [];
  const styleMap = new Map();
  const ctx2d = tagName.toLowerCase() === 'canvas' ? makeCanvasCtx() : null;
  let _innerHTML = '';
  let _textContent = '';

  const el = {
    tagName: tagName.toUpperCase(),
    id,
    type: opts.type || '',
    value: opts.value || '',
    checked: !!opts.checked,
    disabled: false,
    readOnly: false,
    hidden: !!opts.hidden,
    inert: false,
    tabIndex: 0,
    width: opts.width || 300,
    height: opts.height || 150,
    clientWidth: opts.clientWidth || 300,
    clientHeight: opts.clientHeight || 150,
    offsetWidth: opts.offsetWidth || 300,
    offsetHeight: opts.offsetHeight || 150,
    scrollHeight: 80,
    scrollTop: 0,
    scrollY: 0,
    dataset: {},
    parentElement: null,
    parentNode: null,
    children,
    classList: makeClassList(opts.classes || []),
    style: {
      setProperty: (k, v) => styleMap.set(k, String(v)),
      getPropertyValue: k => styleMap.get(k) || '',
      removeProperty: k => styleMap.delete(k)
    },
    get className() {
      return el.classList.toArray().join(' ');
    },
    set className(val) {
      el.classList.toArray().forEach(c => el.classList.remove(c));
      String(val || '')
        .split(/\s+/)
        .filter(Boolean)
        .forEach(c => el.classList.add(c));
    },
    get textContent() {
      return _textContent;
    },
    set textContent(v) {
      _textContent = v == null ? '' : String(v);
      if (_textContent === '' && !opts.keepChildrenOnEmptyText) {
        children.length = 0;
      }
    },
    get innerHTML() {
      return _innerHTML;
    },
    set innerHTML(v) {
      _innerHTML = v == null ? '' : String(v);
      if (opts.onInnerHTML) opts.onInnerHTML(_innerHTML, el);
    },
    get firstChild() {
      return children[0] || null;
    },
    setAttribute: (k, v) => {
      attrs.set(k, String(v));
      if (k === 'id') el.id = String(v);
      if (k === 'type') el.type = String(v);
      if (k === 'inert') el.inert = true;
      if (k === 'class') el.className = String(v);
    },
    getAttribute: k => (attrs.has(k) ? attrs.get(k) : null),
    removeAttribute: k => {
      attrs.delete(k);
      if (k === 'inert') el.inert = false;
    },
    hasAttribute: k => attrs.has(k),
    append: (...nodes) => {
      nodes.forEach(n => {
        if (n && typeof n === 'object') {
          n.parentElement = el;
          n.parentNode = el;
          children.push(n);
        }
      });
    },
    appendChild: n => {
      el.append(n);
      return n;
    },
    insertBefore: (n, ref) => {
      n.parentElement = el;
      n.parentNode = el;
      const idx = children.indexOf(ref);
      if (idx >= 0) children.splice(idx, 0, n);
      else children.push(n);
      return n;
    },
    after: () => {},
    remove: () => {
      if (el.parentElement) {
        const i = el.parentElement.children.indexOf(el);
        if (i >= 0) el.parentElement.children.splice(i, 1);
      }
      el.parentElement = null;
      el.parentNode = null;
    },
    addEventListener: (ev, fn) => {
      if (!listeners.has(ev)) listeners.set(ev, []);
      listeners.get(ev).push(fn);
    },
    removeEventListener: (ev, fn) => {
      const list = listeners.get(ev);
      if (!list) return;
      const i = list.indexOf(fn);
      if (i >= 0) list.splice(i, 1);
    },
    dispatchEvent: ev => {
      const list = listeners.get(ev.type) || [];
      list.slice().forEach(fn => fn(ev));
      return true;
    },
    click: () => {
      if (typeof el.onclick === 'function') el.onclick({ currentTarget: el, target: el, preventDefault() {} });
      el.dispatchEvent({ type: 'click', currentTarget: el, target: el, preventDefault() {} });
    },
    focus: () => {},
    blur: () => {},
    contains: target => target === el || children.some(c => c && c.contains && c.contains(target)),
    closest: sel => (sel.startsWith('#') && el.id === sel.slice(1) ? el : sel.startsWith('.') && el.classList.contains(sel.slice(1)) ? el : null),
    getBoundingClientRect: () => ({ left: 0, top: 0, right: el.width, bottom: el.height, width: el.width, height: el.height }),
    getContext: () => ctx2d,
    ctx2d,
    querySelector: sel => opts.querySelector ? opts.querySelector(sel, el) : null,
    querySelectorAll: sel => opts.querySelectorAll ? opts.querySelectorAll(sel, el) : [],
    insertAdjacentHTML: () => {}
  };
  return el;
}

function createHarness(options = {}) {
  const byId = new Map();
  const timers = [];
  let nextTimerId = 1;
  const rafs = [];
  let nextRafId = 1;
  const winListeners = new Map();
  const docListeners = new Map();

  function getOrCreate(id, tag = 'div', opts = {}) {
    if (!byId.has(id)) {
      byId.set(id, makeElement(tag, id, opts));
    }
    return byId.get(id);
  }

  const rootEl = makeElement('html', '', { classes: ['piq-boot'] });
  rootEl.lang = options.initialLang || 'en';
  rootEl.dataset.theme = 'astral_night';
  const bodyEl = options.nullBody ? null : makeElement('body', '', { classes: options.shell ? ['piq-shell'] : [] });

  const documentObj = {
    documentElement: rootEl,
    body: bodyEl,
    readyState: 'complete',
    hidden: false,
    activeElement: bodyEl,
    createElement: tag => makeElement(tag),
    createDocumentFragment: () => makeElement('fragment'),
    getElementById: id => byId.get(id) || null,
    querySelector: sel => {
      if (typeof options.querySelector === 'function') {
        const hit = options.querySelector(sel, byId);
        if (hit !== undefined) return hit;
      }
      if (sel.startsWith('#') && /^#[A-Za-z0-9_-]+$/.test(sel)) {
        return byId.get(sel.slice(1)) || null;
      }
      if (sel === '#pg-auth.x-on') {
        const g = byId.get('pg-auth');
        return g && g.classList.contains('x-on') ? g : null;
      }
      if (sel === '#pg-journal.cur') {
        const p = byId.get('pg-journal');
        return p && p.classList.contains('cur') ? p : null;
      }
      if (sel === '#pg-cal.cur #cf:not([hidden])') {
        const p = byId.get('pg-cal');
        const cf = byId.get('cf');
        return p && p.classList.contains('cur') && cf && !cf.hidden ? cf : null;
      }
      if (sel === '#pg-cal.cur #dpw.open') {
        const p = byId.get('pg-cal');
        const dpw = byId.get('dpw');
        return p && p.classList.contains('cur') && dpw && dpw.classList.contains('open') ? dpw : null;
      }
      if (sel === '#pg-you.cur #dlg.on') {
        const p = byId.get('pg-you');
        const dlg = byId.get('dlg');
        return p && p.classList.contains('cur') && dlg && dlg.classList.contains('on') ? dlg : null;
      }
      if (sel === '#pg-you.cur .sat.open') {
        const p = byId.get('pg-you');
        const sat = byId.get('sat-0');
        return p && p.classList.contains('cur') && sat && sat.classList.contains('open') ? sat : null;
      }
      if (sel === '#pg-you #stage') return byId.get('you-stage') || null;
      if (sel === '.page.cur') {
        for (const id of ['pg-today', 'pg-cal', 'pg-hist', 'pg-ins', 'pg-you', 'pg-journal']) {
          const p = byId.get(id);
          if (p && p.classList.contains('cur')) return p;
        }
        return null;
      }
      return null;
    },
    querySelectorAll: sel => {
      if (typeof options.querySelectorAll === 'function') {
        const hit = options.querySelectorAll(sel, byId);
        if (hit !== undefined) return hit;
      }
      if (sel === '#app input, #app textarea, #pg-auth input, #pg-auth textarea') {
        const found = new Set();
        const walk = node => {
          if (!node) return;
          if (node.tagName === 'INPUT' || node.tagName === 'TEXTAREA') found.add(node);
          if (Array.isArray(node.children)) node.children.forEach(walk);
        };
        Array.from(byId.values()).forEach(walk);
        return Array.from(found);
      }
      if (sel === '#pg-you .sat') {
        const sat = byId.get('sat-0');
        return sat ? [sat] : [];
      }
      return [];
    },
    addEventListener: (ev, fn) => {
      if (!docListeners.has(ev)) docListeners.set(ev, []);
      docListeners.get(ev).push(fn);
    },
    dispatchEvent: ev => {
      (docListeners.get(ev.type) || []).slice().forEach(fn => fn(ev));
    }
  };

  const sandbox = {
    console,
    Math,
    Date,
    JSON,
    Object,
    Array,
    String,
    Number,
    Boolean,
    RegExp,
    Map,
    Set,
    WeakSet,
    Error,
    Promise,
    Uint8Array,
    Uint16Array,
    Uint8ClampedArray,
    Float32Array,
    Float64Array,
    Intl,
    URL,
    atob: s => Buffer.from(s, 'base64').toString('binary'),
    crypto: {
      getRandomValues: arr => crypto.randomFillSync(arr)
    },
    navigator: {
      userAgent: options.userAgent || 'Mozilla/5.0 PeriodIQTest',
      languages: options.languages || ['en'],
      language: (options.languages && options.languages[0]) || 'en'
    },
    performance: { now: () => 2000 },
    devicePixelRatio: 1,
    innerWidth: 400,
    innerHeight: 800,
    scrollY: 0,
    scrollTo: () => {},
    matchMedia: () => ({ matches: !!options.reducedMotion, addEventListener: () => {}, addListener: () => {} }),
    getComputedStyle: () => ({ getPropertyValue: k => (k === '--ink' ? '255,255,255' : k === '--bg' ? '0,0,0' : k === '--hl' ? '255,255,255' : '') }),
    setTimeout: (fn, ms) => {
      const id = nextTimerId++;
      timers.push({ id, fn, ms, cleared: false });
      return id;
    },
    clearTimeout: id => {
      const t = timers.find(x => x.id === id);
      if (t) t.cleared = true;
    },
    requestAnimationFrame: fn => {
      const id = nextRafId++;
      rafs.push({ id, fn, canceled: false });
      return id;
    },
    cancelAnimationFrame: id => {
      const r = rafs.find(x => x.id === id);
      if (r) r.canceled = true;
    },
    addEventListener: (ev, fn) => {
      if (!winListeners.has(ev)) winListeners.set(ev, []);
      winListeners.get(ev).push(fn);
    },
    removeEventListener: () => {},
    dispatchEvent: ev => {
      (winListeners.get(ev.type) || []).slice().forEach(fn => fn(ev));
    },
    MutationObserver: class {
      constructor(cb) {
        this.cb = cb;
      }
      observe() {}
      disconnect() {}
    },
    ResizeObserver: class {
      observe() {}
      disconnect() {}
    },
    IntersectionObserver: class {
      observe() {}
      disconnect() {}
    },
    document: documentObj,
    location: { origin: 'https://appassets.androidplatform.net' }
  };
  sandbox.window = sandbox;
  sandbox.globalThis = sandbox;
  if (options.initialBridgeToken) {
    sandbox.__piqBridgeToken = options.initialBridgeToken;
  }
  if (options.bridgePost) {
    sandbox.PIQBridge = { postMessage: options.bridgePost };
  }
  const ctx = vm.createContext(sandbox);

  function load(relPath) {
    vm.runInContext(readWeb(relPath), ctx, { filename: relPath });
  }

  function flushTimers(filterMs) {
    const due = timers.filter(t => !t.cleared && (filterMs === undefined || t.ms <= filterMs));
    due.forEach(t => {
      t.cleared = true;
      t.fn();
    });
  }

  function flushRafs() {
    const due = rafs.splice(0).filter(r => !r.canceled);
    due.forEach(r => r.fn(2016));
  }

  return {
    ctx,
    sandbox,
    document: documentObj,
    rootEl,
    bodyEl,
    byId,
    timers,
    rafs,
    getOrCreate,
    load,
    flushTimers,
    flushRafs,
    eval: code => vm.runInContext(code, ctx)
  };
}

function seedCoreDom(h) {
  h.getOrCreate('app');
  h.getOrCreate('dock');
  h.getOrCreate('fx', 'canvas');
  h.getOrCreate('pg-auth');
  h.getOrCreate('corrupt-banner', 'div', { hidden: true });
  h.getOrCreate('ppg-sheet', 'section', { hidden: true });
  h.getOrCreate('cf', 'div', { hidden: true });
  h.getOrCreate('dpw');
  h.getOrCreate('dlg');
  h.getOrCreate('ed');
  h.getOrCreate('ebtn', 'button');
  h.getOrCreate('you-stage');
  h.getOrCreate('sat-0');
  h.getOrCreate('jtoday');
  h.getOrCreate('jlist');
  h.getOrCreate('jmeta');
  for (const id of ['pg-today', 'pg-cal', 'pg-hist', 'pg-ins', 'pg-you', 'pg-journal']) {
    const page = h.getOrCreate(id, 'section', { classes: ['page'] });
    const pgi = makeElement('div', id + '-pgi', { classes: ['pgi'] });
    page.querySelector = sel => (sel === '.pgi' ? pgi : null);
  }
}

async function tickMicrotasks(n = 8) {
  for (let i = 0; i < n; i++) await Promise.resolve();
}

function loadCoreStack(h) {
  seedCoreDom(h);
  h.load('js/core/bridge.js');
  h.load('js/core/state.js');
  h.load('js/core/fx.js');
  h.load('js/core/motion.js');
  h.load('js/core/perf.js');
  h.load('js/core/edit.js');
  h.load('js/core/app.js');
  h.load('js/core.js');
  h.load('js/core/platform.js');
  h.load('js/i18n/zh-CN.js');
  h.load('js/i18n/en.js');
  h.load('js/i18n/es.js');
  h.load('js/core/i18n.js');
  h.load('js/core/i18n.apply.js');
  h.load('js/core/errors.js');
  h.load('js/core/transport.js');
  h.load('js/core/hydrate.js');
  h.load('js/core/api.auth.js');
  h.load('js/core/api.domain.js');
  h.load('js/core/api.surface.js');
}

// ---------------------------------------------------------------------------
// (i) Cold-boot locale resolution (RTD-001 / SEAM5-003)
// ---------------------------------------------------------------------------
test('Gate 2C (i): zh-CN and es cold boots resolve device system locale before first portal render', async () => {
  for (const [langs, expected] of [
    [['zh-CN', 'zh'], 'zh-CN'],
    [['es-ES', 'es'], 'es']
  ]) {
    const sent = [];
    const h = createHarness({
      languages: langs,
      bridgePost: raw => {
        const req = JSON.parse(raw);
        sent.push(req);
        let result = {};
        if (req.method === 'app.info') {
          result = { versionName: '0.0.1', platform: 'android', supportsCustomChrome: false };
        } else if (req.method === 'prefs.getUi') {
          // Simulate backend returning stale 'en' before bootstrap while localeCode is null.
          result = { themeId: 'astral_night', localeCode: null, resolvedLocale: 'en' };
        } else if (req.method === 'vault.bootstrap') {
          result = {
            vaultState: 'uninitialized',
            authed: false,
            bootstrapped: true,
            resolvedLocale: expected
          };
        }
        queueMicrotask(() =>
          h.sandbox.PIQCore.__onNativeResponse(JSON.stringify({ id: req.id, ok: true, result }))
        );
      }
    });
    loadCoreStack(h);
    h.eval(`
      const noop = () => ({ size(){}, setSY(){}, resetView(){}, refresh(){}, cacheInk(){} });
      const boot_today = noop, boot_cal = noop, boot_hist = noop, boot_ins = noop, boot_you = noop, boot_journal = noop;
    `);
    h.load('js/main.js');
    await tickMicrotasks(24);

    const prefsReq = sent.find(r => r.method === 'prefs.getUi');
    assert.ok(prefsReq, 'prefs.getUi must be called');
    assert.deepEqual(prefsReq.params.systemLocales, langs);
    assert.equal(h.rootEl.lang, expected);
    assert.equal(h.eval('core.i18n.locale()'), expected);
  }
});

// ---------------------------------------------------------------------------
// (ii) 2-user auth.js default migDeferCleanup === true (DBM-001/WCA-003),
//      emergencyWipe token gate (BRG-002), changePassphrase sync (SEAM4-003),
//      #corrupt-banner clearance (WCA-015), auth.css .x-err clearance (RTD-005)
// ---------------------------------------------------------------------------
test('Gate 2C (ii): auth.js defaults migDeferCleanup=true and enforces DBM-001/BRG-002/SEAM4-003/WCA-015/RTD-005', async () => {
  const sent = [];
  const h = createHarness({
    shell: true,
    bridgePost: raw => {
      const req = JSON.parse(raw);
      sent.push(req);
      let result = {};
      if (req.method === 'vault.changePassphrase') {
        result = { changed: true, noPassphraseEnabled: false };
      } else if (req.method === 'vault.enableNoPassphrase') {
        result = { enabled: true };
      } else if (req.method === 'vault.emergencyWipe') {
        result = { wiped: true, vaultState: 'uninitialized' };
      }
      queueMicrotask(() =>
        h.sandbox.PIQCore.__onNativeResponse(JSON.stringify({ id: req.id, ok: true, result }))
      );
    }
  });
  loadCoreStack(h);

  // Build minimal auth portal DOM nodes
  const pgAuth = h.byId.get('pg-auth');
  const formHost = h.getOrCreate('auth-form');
  const authWrap = h.getOrCreate('auth-wrap', 'div', { classes: ['auth-wrap'] });
  const authCard = h.getOrCreate('auth-card', 'div', { classes: ['auth-card'] });
  const authTitle = h.getOrCreate('auth-title', 'h1');
  const authSub = h.getOrCreate('auth-sub', 'p');
  const authMsg = h.getOrCreate('auth-msg', 'p');
  const asky = h.getOrCreate('asky', 'canvas');
  const corruptBanner = h.byId.get('corrupt-banner');
  let lastFormHtml = '';
  const keepCk = makeElement('input', 'x-mkeep', { type: 'checkbox' });
  formHost.innerHTML = '';
  Object.defineProperty(formHost, 'innerHTML', {
    get: () => lastFormHtml,
    set: v => {
      lastFormHtml = String(v || '');
      const m = /id="x-mkeep"[^>]*>/.exec(lastFormHtml);
      keepCk.checked = !!(m && /\bchecked\b/.test(m[0]));
    }
  });
  const mpWrap = makeElement('div', 'x-mp-wrap');
  const mpEl = makeElement('input', 'x-mp', { type: 'password' });
  const mpCv = makeElement('canvas', 'x-mp-cv');
  mpWrap.querySelector = sel => (sel === 'canvas' ? mpCv : null);
  mpWrap.append(mpEl);
  pgAuth.querySelector = sel => {
    const map = {
      '#asky': asky,
      '.auth-wrap': authWrap,
      '#auth-card': authCard,
      '#auth-title': authTitle,
      '#auth-sub': authSub,
      '#auth-form': formHost,
      '#auth-msg': authMsg,
      '#x-mkeep': keepCk,
      '#x-mig-list': makeElement('div', 'x-mig-list'),
      '#x-form': makeElement('form', 'x-form'),
      '#x-mp': mpEl,
      '#x-go': makeElement('button', 'x-go'),
      '.x-gl': makeElement('span', 'x-gl'),
      '#x-mskip': makeElement('button', 'x-mskip'),
      '.x-note': makeElement('span', 'x-note'),
      '.x-bl': makeElement('path'),
      '.x-bl2': makeElement('path'),
      '.x-hole': makeElement('circle'),
      '.x-orb': makeElement('path'),
      '.x-core': makeElement('path'),
      '.x-flare': makeElement('circle')
    };
    return map[sel] || null;
  };
  authWrap.insertBefore = (n, ref) => {
    if (!n.firstChild) n.append(makeElement('div', '', { classes: ['x-lens'] }));
    return n;
  };
  const origQ = h.document.querySelector;
  h.document.querySelector = sel => origQ(sel);
  h.byId.set('corrupt-banner', corruptBanner);

  // Seed 2 legacy candidates and unlocked status checks
  h.eval(`
    applyVaultStatus({
      vaultState: 'legacyMigrationRequired',
      legacyCandidates: [
        { id: 1, nickname: 'Alice', cycleCount: 3, journalCount: 1 },
        { id: 2, nickname: 'Bob', cycleCount: 4, journalCount: 2 }
      ]
    }, { silent: true });
  `);
  h.load('js/pages/auth.js');
  h.eval('boot_auth.ctl.setMode("legacyMigrationRequired");');
  assert.equal(keepCk.checked, false, '#x-mkeep must be UNCHECKED by default for 2-user migration');
  assert.ok(!/id="x-mkeep"[^>]*\bchecked\b/.test(lastFormHtml));

  // BRG-002 client gate: emergencyWipe rejects missing/wrong token with zero emergencyWipe RPCs
  const sentBefore = sent.filter(r => r.method === 'vault.emergencyWipe').length;
  const badWipe = await h.eval("core.api.auth.emergencyWipe('')");
  assert.equal(badWipe.ok, false);
  assert.equal(badWipe.code, 'UNAUTHORIZED');
  assert.equal(sent.filter(r => r.method === 'vault.emergencyWipe').length, sentBefore);

  const okWipe = await h.eval("core.api.auth.emergencyWipe('WIPE VAULT')");
  assert.equal(okWipe.ok, true);
  const wipeReq = sent.find(r => r.method === 'vault.emergencyWipe');
  assert.ok(wipeReq);
  assert.equal(wipeReq.params.confirmationToken, 'WIPE VAULT');

  // SEAM4-003: changePassphrase syncs noPassphraseEnabled from backend response
  h.eval("applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna', noPassphraseEnabled: true }, { silent: true });");
  const cpRes = await h.eval("core.api.auth.changePassphrase('old-pass', 'new-pass-123')");
  assert.equal(cpRes.ok, true);
  assert.equal(h.eval('core.api.auth.state().noPassphraseEnabled'), false);

  // WCA-015 & RTD-005 static style checks
  const authJs = readWeb('js/pages/auth.js');
  assert.ok(authJs.includes("var(--shell-h, 0px) + max(14px, var(--sai-top, 14px))"));
  const authCss = readWeb('css/auth.css');
  assert.match(authCss, /#pg-auth \.x-row\{[^}]*padding-bottom:\s*[6-9]\d*px|padding-bottom:\s*\d{2,}px/);
});

// ---------------------------------------------------------------------------
// (iii) LOCK_EPOCH drops late pre-lock RPC replies (BRG-003) & BRG-019
// ---------------------------------------------------------------------------
test('Gate 2C (iii): LOCK_EPOCH drops late pre-lock RPC replies and prevents inverted prediction windows', async () => {
  const deferred = [];
  const h = createHarness({
    bridgePost: raw => {
      const req = JSON.parse(raw);
      deferred.push(req);
    }
  });
  loadCoreStack(h);

  // Unlock synthetic Luna vault
  h.eval(`
    applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna', noPassphraseEnabled: true }, { silent: true });
    core.m.syncToday('2026-12-15');
  `);
  const todayN = h.eval('core.m.TODAY');
  const pJournal = h.eval(`core.api.journal.put(${todayN}, 'SECRET_AFTER_LOCK')`);
  const pDaily = h.eval(`core.api.putDaily(${todayN}, { flowLevel: 4, moodLevel: 6, painPresent: false })`);
  const pMucus = h.eval(`core.api.signals.upsertMucus('eggwhite', '2026-12-15')`);
  const pProfile = h.eval('core.api.auth.getProfile()');
  const pStatus = h.eval('core.api.auth.status()');
  const pNoPass = h.eval('core.api.auth.enableNoPassphrase("pw", { understoodLocalDiskExposure: true, acknowledgedPhrase: "I understand" })');

  // Lock before responses arrive
  h.sandbox.PIQCore.__onNativeEvent(JSON.stringify({ event: 'vault:locked', payload: { reason: 'auto_timeout' } }));

  // Now resolve all pre-lock in-flight responses with sensitive Luna payloads
  for (const req of deferred) {
    let result = {};
    if (req.method === 'journal.save') result = { journal: { recordDate: '2026-12-15', note: 'SECRET_AFTER_LOCK' } };
    if (req.method === 'daily.upsert') result = { record: { recordDate: '2026-12-15', flowLevel: 4, moodLevel: 6, painPresent: false } };
    if (req.method === 'signals.upsertMucus') result = { signal: { recordedDate: '2026-12-15', valueText: 'eggwhite' } };
    if (req.method === 'vault.getProfile') result = { nickname: 'Luna', birthday: '1995-05-01' };
    if (req.method === 'vault.status') result = { vaultState: 'unlocked', nickname: 'Luna', noPassphraseEnabled: true };
    if (req.method === 'vault.enableNoPassphrase') result = { enabled: true };
    h.sandbox.PIQCore.__onNativeResponse(JSON.stringify({ id: req.id, ok: true, result }));
  }
  await Promise.all([pJournal, pDaily, pMucus, pProfile, pStatus, pNoPass]);

  const st = h.eval('core.api.auth.state()');
  assert.equal(st.authed, false);
  assert.equal(h.eval('core.profile.name'), '');
  assert.equal(h.eval('Object.keys(core.m.DAILY).length'), 0);
  assert.equal(h.eval(`core.api.journal.get(${todayN}).note`), '');
  assert.equal(h.eval('Object.keys(core.m.SIGNALS.cervical_mucus).length'), 0);
  assert.equal(st.noPassphraseEnabled, false);

  // BRG-019: mergePredictionsFromSnapshot never creates inverted start > end window
  const merged = h.eval(`
    mergePredictionsFromSnapshot({
      ovulationEstimate: {
        available: true,
        predictedPeriodDays: 5,
        predictedPeriodWindows: [{ start: '2027-01-04', end: '2027-01-08' }]
      },
      currentFuturePrediction: { predictedDate: '2027-01-19' }
    }, core._data.un('2026-12-15'))
  `);
  const w = merged.predicted_period_windows[0];
  assert.ok(w.start <= w.end, `Expected start <= end, got ${w.start}..${w.end}`);
});

// ---------------------------------------------------------------------------
// (iv) 6-page lock scrub, #jtoday skeleton survival, 8 MiB cache scrub,
//      you.dialog runAfter epoch guard
// ---------------------------------------------------------------------------
test('Gate 2C (iv): lock scrub clears 6 pages + 8 MiB transfer caches + dialog secrets while preserving #jtoday .x-td', () => {
  const h = createHarness();
  loadCoreStack(h);

  // Verify #jtoday .x-td survives scrubOnLock while #jlist is cleared
  const jtoday = h.byId.get('jtoday');
  const xTd = makeElement('section', '', { classes: ['x-td'] });
  const xNt = makeElement('textarea', '', { classes: ['x-nt'], value: 'PRIVATE_NOTE' });
  xTd.append(xNt);
  jtoday.append(xTd);
  const jlist = h.byId.get('jlist');
  jlist.textContent = 'entry 1';

  const order = [];
  h.eval('core.registerLockScrub("boom", () => { throw new Error("isolated"); });');
  for (const name of ['today', 'cal', 'hist', 'ins', 'journal', 'you']) {
    h.eval(`core.registerLockScrub(${JSON.stringify(name)}, () => { __scrubs.push(${JSON.stringify(name)}); });`);
  }
  h.sandbox.__scrubs = order;
  h.sandbox.PIQCore.__onNativeEvent(JSON.stringify({ event: 'vault:locked', payload: { reason: 'manual' } }));
  assert.deepEqual(order, ['today', 'cal', 'hist', 'ins', 'journal', 'you']);
  assert.equal(jtoday.children.length, 1, '#jtoday .x-td skeleton must survive scrubOnLock');
  assert.equal(jtoday.children[0].classList.contains('x-td'), true);
  assert.equal(xNt.value, '');
  assert.equal(jlist.textContent, '');

  // Verify all 6 production page files + auth + you.transfer + you.dialog + ppg register lock scrubs
  for (const rel of [
    'js/core/ppg.js',
    'js/pages/auth.js',
    'js/pages/today.js',
    'js/pages/calendar.js',
    'js/pages/history.js',
    'js/pages/insights.js',
    'js/pages/journal.js',
    'js/pages/you.js',
    'js/pages/you.transfer.js',
    'js/pages/you.dialog.js'
  ]) {
    assert.ok(readWeb(rel).includes('registerLockScrub('), `${rel} must call registerLockScrub`);
  }

  // Exercise real you.transfer.js scrubTransferCaches()
  const tEls = new Map();
  const getT = sel => {
    if (!tEls.has(sel)) tEls.set(sel, makeElement(sel === '#air' ? 'canvas' : 'div', sel.slice(1)));
    return tEls.get(sel);
  };
  h.load('js/pages/you.transfer.js');
  const tState = {
    $: getT,
    $$: () => [],
    say: (sel, msg) => {
      getT(sel).textContent = msg;
    },
    pos: () => ({ x: 0, y: 0 }),
    wave: () => {},
    pulseAt: () => {},
    pl: (n, w) => `${n} ${w}`,
    esc: s => s,
    syncDB: () => {},
    stamp: () => {},
    reduce: true,
    now: 0,
    dpr: 1,
    ik: () => '#fff',
    sp: () => {},
    clamp: (x, a = 0, b = 1) => Math.min(b, Math.max(a, x))
  };
  h.sandbox.__tState = tState;
  const tra = h.eval('YouTransfer(core, {}, __tState)');
  const airCanvas = getT('#air');
  getT('#fline').textContent = 'backup.json';
  getT('#imano').textContent = 'anomaly';
  getT('#snap-cnt').textContent = '3 snapshots';
  tra.scrubTransferCaches();
  assert.equal(getT('#fline').textContent, '');
  assert.equal(getT('#imano').textContent, '');
  assert.equal(getT('#snap-cnt').textContent, '');
  assert.ok(airCanvas.ctx2d.ops.some(o => o[0] === 'clearRect'));

  // Exercise real you.dialog.js runAfter() LOCK_EPOCH check
  const dEls = new Map();
  const getD = sel => {
    if (!dEls.has(sel)) {
      const el = makeElement(sel === '#secc' || sel === '#dgc' ? 'canvas' : 'div', sel.slice(1));
      el.querySelector = () => makeElement('div');
      dEls.set(sel, el);
    }
    return dEls.get(sel);
  };
  h.load('js/pages/you.dialog.js');
  const dState = {
    $: getD,
    $$: () => [],
    stage: makeElement('div'),
    wave: () => {},
    pulseAt: () => {},
    rnd: () => 0.5,
    TAU: Math.PI * 2,
    reduce: true,
    now: 1,
    dpr: 1,
    ib: () => '#fff',
    sp: () => {},
    clamp: x => x,
    esc: s => s,
    ST: { reminder_days: 3 },
    settings: { dials: [], selDays: () => {} },
    transfer: { air: makeElement('canvas') }
  };
  h.sandbox.__dState = dState;
  h.eval("applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna' }, { silent: true });");
  const dlg = h.eval('YouDialog(core, {}, __dState)');
  let ranAfter = false;
  h.sandbox.__markAfter = () => {
    ranAfter = true;
  };
  dlg.showDlg({
    secret: true,
    onOk: () => ({ ok: true, after: () => h.sandbox.__markAfter() })
  });
  getD('#secin').value = 'MY_SECRET_PW';
  getD('#dok').click();
  // Lock immediately before runAfter timeout fires
  h.sandbox.PIQCore.__onNativeEvent(JSON.stringify({ event: 'vault:locked', payload: { reason: 'manual' } }));
  h.flushTimers();
  assert.equal(ranAfter, false, 'runAfter must not fire after lock');
  assert.equal(getD('#secin').value, '', 'secin.value must be cleared on lock/close');
});

// ---------------------------------------------------------------------------
// (v) Lock-screen hibernation (WCA-005 / WCA-006)
// ---------------------------------------------------------------------------
test('Gate 2C (v): lock screen halts page rAFs, stops 700ms prewarm timers, and closes tiltPort', () => {
  const h = createHarness();
  loadCoreStack(h);
  h.eval(`
    applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna' }, { silent: true });
    core.register([
      { id: 'today', factory: () => ({ size(){}, setSY(){}, resetView(){}, refresh(){}, cacheInk(){} }) },
      { id: 'cal', factory: () => ({ size(){}, setSY(){}, resetView(){}, refresh(){}, cacheInk(){} }) },
      { id: 'hist', factory: () => ({ size(){}, setSY(){}, resetView(){}, refresh(){}, cacheInk(){} }) },
      { id: 'ins', factory: () => ({ size(){}, setSY(){}, resetView(){}, refresh(){}, cacheInk(){} }) },
      { id: 'you', factory: () => ({ size(){}, setSY(){}, resetView(){}, refresh(){}, cacheInk(){} }) },
      { id: 'journal', factory: () => ({ size(){}, setSY(){}, resetView(){}, refresh(){}, cacheInk(){} }) }
    ]);
  `);

  let portClosed = false;
  const fakePort = {
    onmessage: null,
    start() {},
    close() {
      portClosed = true;
    }
  };
  h.sandbox.dispatchEvent({
    type: 'message',
    origin: 'https://appassets.androidplatform.net',
    data: 'piq:tilt-port',
    ports: [fakePort]
  });

  let rafRanAfterLock = false;
  h.eval('core.raf("today", () => { __rafRan(); });');
  h.sandbox.__rafRan = () => {
    rafRanAfterLock = true;
  };
  h.sandbox.PIQCore.__onNativeEvent(JSON.stringify({ event: 'vault:locked', payload: { reason: 'manual' } }));
  h.flushRafs();
  assert.equal(rafRanAfterLock, false, 'locked page rAF must not execute');
  assert.equal(portClosed, true, 'tiltPort must close on lock');

  // Verify zero active 700ms prewarm polling timers remain while locked
  const activePrewarm = h.timers.filter(t => !t.cleared && (t.ms === 700 || t.ms === 650 || t.ms === 400));
  assert.equal(activePrewarm.length, 0, 'zero prewarm timers may be armed while locked');
});

// ---------------------------------------------------------------------------
// (vi) bridge.js one-shot token delete, CSPRNG req_ prefix, 30s timeout, strict ok
// ---------------------------------------------------------------------------
test('Gate 2C (vi): bridge.js captures & deletes __piqBridgeToken, prefixes req_ IDs, defaults 30s timeout, and enforces strict msg.ok === true', async () => {
  const sent1 = [];
  const h1 = createHarness({
    initialBridgeToken: 'tok_abcdef123456',
    bridgePost: raw => sent1.push(JSON.parse(raw))
  });
  h1.load('js/core/bridge.js');
  assert.equal(typeof h1.sandbox.__piqBridgeToken, 'undefined');
  assert.equal('__piqBridgeToken' in h1.sandbox, false);

  const p = h1.sandbox.PIQCore.invoke('app.info', {});
  assert.equal(sent1.length, 1);
  assert.match(sent1[0].id, /^req_[0-9a-f]{8}_1$/);
  assert.equal(sent1[0].bridgeToken, 'tok_abcdef123456');
  assert.ok(h1.timers.some(t => !t.cleared && t.ms === 30000), 'default 30s timeout must be armed');

  // Truthy non-boolean msg.ok === "false" must NOT resolve as ok:true
  h1.sandbox.PIQCore.__onNativeResponse(JSON.stringify({ id: sent1[0].id, ok: 'false', result: 'spoof' }));
  const res = await p;
  assert.equal(res.ok, false);

  // Fresh reload produces distinct CSPRNG prefix
  const sent2 = [];
  const h2 = createHarness({ bridgePost: raw => sent2.push(JSON.parse(raw)) });
  h2.load('js/core/bridge.js');
  h2.sandbox.PIQCore.invoke('app.info', {});
  assert.match(sent2[0].id, /^req_[0-9a-f]{8}_1$/);
  assert.notEqual(sent1[0].id, sent2[0].id);
});

// ---------------------------------------------------------------------------
// (vii) ppg.js captureGen session isolation & wipe (PPG-011 / PPG-017)
// ---------------------------------------------------------------------------
test('Gate 2C (vii): ppg.js captureGen rejects stale start rejections and post-stop terminal events', async () => {
  const h = createHarness({ reducedMotion: true });
  loadCoreStack(h);
  const sheet = h.getOrCreate('ppg-sheet', 'section', { hidden: true });
  sheet.querySelector = () => makeElement('div');
  h.getOrCreate('ppg-finder', 'canvas');
  h.getOrCreate('ppg-fx', 'canvas');
  h.getOrCreate('ppg-val', 'b');
  h.getOrCreate('ppg-sub', 'span');
  h.getOrCreate('ppg-live', 'div');
  h.getOrCreate('ppg-state', 'span');
  const btnStart = h.getOrCreate('ppg-start', 'button');
  const btnStop = h.getOrCreate('ppg-stop', 'button', { hidden: true });
  h.getOrCreate('ppg-retry', 'button', { hidden: true });
  h.getOrCreate('ppg-done', 'button', { hidden: true });
  h.getOrCreate('ppg-close', 'button');
  h.getOrCreate('ppg-info-btn', 'button');
  h.getOrCreate('ppg-info-pop', 'div', { hidden: true });
  h.getOrCreate('ppg-ring-arc', 'circle');
  h.getOrCreate('ppg-ring-corona', 'circle');

  h.eval('core.platform.applyInfo({ platform: "android", supportsPpg: true });');
  h.load('js/core/ppg.js');

  const pendingStarts = [];
  h.sandbox.__pendingStarts = pendingStarts;
  h.eval(`
    core.api.ppg.start = () => new Promise(resolve => __pendingStarts.push(resolve));
    core.api.ppg.stop = () => Promise.resolve({ ok: true });
  `);

  h.eval('core.ppg.open();');
  btnStart.click(); // Start #1
  await tickMicrotasks(2);
  assert.equal(sheet.dataset.phase, 'requesting');
  btnStop.click(); // Stop #1
  await tickMicrotasks(2);
  btnStart.click(); // Start #2
  await tickMicrotasks(2);
  assert.equal(sheet.dataset.phase, 'requesting');

  // Reject stale Start #1 — must NOT flip Start #2 to error!
  pendingStarts[0]({ ok: false, message: 'stale-error' });
  await tickMicrotasks(4);
  assert.equal(sheet.dataset.phase, 'requesting');
  assert.equal(btnStop.hidden, false);

  // Stop #2 then send late ppg:result & ppg:error
  btnStop.click();
  await tickMicrotasks(2);
  assert.equal(sheet.dataset.phase, 'idle');
  h.sandbox.PIQCore.__onNativeEvent(JSON.stringify({ event: 'ppg:result', payload: { accepted: true, bpm: 72 } }));
  assert.equal(sheet.dataset.phase, 'idle');
  assert.notEqual(h.byId.get('ppg-val').textContent, '72');
  h.sandbox.PIQCore.__onNativeEvent(JSON.stringify({ event: 'ppg:error', payload: { code: 'PERMISSION_DENIED' } }));
  assert.equal(sheet.dataset.phase, 'idle');
});

// ---------------------------------------------------------------------------
// (viii) syncBackIntercept, shared M6 helpers, WCA-009, WCA-010, CSP, desktop.js
// ---------------------------------------------------------------------------
test('Gate 2C (viii): syncBackIntercept toggles false->true->false, shared helpers & CSP/WCA-009/WCA-010/WIN-020 hold', async () => {
  const backEvents = [];
  const h = createHarness({
    shell: true,
    languages: ['zh-CN'],
    initialLang: 'zh-CN',
    bridgePost: raw => {
      const req = JSON.parse(raw);
      if (req.method === 'window.setBackInterceptEnabled') {
        backEvents.push(req.params.enabled);
      }
      queueMicrotask(() =>
        h.sandbox.PIQCore.__onNativeResponse(JSON.stringify({ id: req.id, ok: true, result: { enabled: req.params.enabled } }))
      );
    }
  });
  loadCoreStack(h);

  // Initial idle root: false (already emitted by attach() during load)
  assert.equal(h.eval('core.syncBackIntercept()'), false);
  // Open Calendar day sheet -> true
  h.byId.get('pg-cal').classList.add('cur');
  h.byId.get('dpw').classList.add('open');
  assert.equal(h.eval('core.syncBackIntercept()'), true);
  // Duplicate call is edge-triggered (no redundant RPC)
  h.eval('core.syncBackIntercept()');
  // Lock resets to false
  h.sandbox.PIQCore.__onNativeEvent(JSON.stringify({ event: 'vault:locked', payload: { reason: 'manual' } }));
  assert.deepEqual(backEvents, [false, true, false]);

  // Shared M6 validIntervals helper pairs {len, per} accurately (SEAM4-001)
  h.eval(`
    core._data.applyHydrate({
      cycles: [
        { id: 1, s: 0, e: 4 },
        { id: 2, s: 28, e: 31 },
        { id: 3, s: 148, e: 154 },
        { id: 4, s: 176, e: 181 },
        { id: 5, s: 205, e: 207 }
      ],
      daily: [],
      journal: [],
      signals: []
    });
    core._data.recompute();
  `);
  const vi = JSON.parse(h.eval('JSON.stringify(core.stats().validIntervals.map(x => ({ len: x.len, per: x.per })))'));
  assert.deepEqual(vi, [
    { len: 28, per: 5 },
    { len: 28, per: 7 },
    { len: 29, per: 6 }
  ]);

  // Shared M6 canvasFont clamps desktop zh-CN 600 -> 400 and preserves CJK stack
  const zhFont = h.eval("core.canvasFont(600, 13, 'Inter,system-ui,sans-serif')");
  assert.match(zhFont, /^400 13px /);
  assert.ok(zhFont.includes('Microsoft YaHei UI'));
  const numFont = h.eval("core.canvasFont(800, 28, 'Inter,sans-serif', { cjk: false })");
  assert.equal(numFont, '800 28px Inter,sans-serif');

  // WCA-010: back-to-back setTheme calls skipTransition and catches AbortError
  let skipCount = 0;
  h.document.startViewTransition = cb => {
    cb();
    return {
      ready: Promise.reject(new Error('AbortError')),
      finished: Promise.reject(new Error('AbortError')),
      skipTransition: () => {
        skipCount++;
      }
    };
  };
  h.eval('core.setTheme("astral_day", 10, 10); core.setTheme("astral_night", 20, 20);');
  await tickMicrotasks(6);
  assert.equal(skipCount, 1);

  // WCA-009: deep link queued while locked navigates immediately on unlock
  const navCalls = [];
  h.sandbox.__navCalls = navCalls;
  h.eval(`
    const noop = () => ({ size(){}, setSY(){}, resetView(){}, refresh(){}, cacheInk(){} });
    const boot_today = noop, boot_cal = noop, boot_hist = noop, boot_ins = noop, boot_you = noop, boot_journal = noop;
    core.nav = idx => __navCalls.push(idx);
  `);
  h.load('js/main.js');
  assert.equal(h.eval('window.__piqNavigate("insights")'), 'pending');
  h.eval("applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna' }, { silent: true }); core.emit('auth', core.api.auth.state());");
  assert.deepEqual(navCalls, [3]);

  // SEAM3-001: index.html CSP has no frame-ancestors and zero inline scripts
  const html = readWeb('index.html');
  const cspMatch = /<meta[^>]+http-equiv="Content-Security-Policy"[^>]+content="([^"]+)"/i.exec(html);
  assert.ok(cspMatch, 'index.html must contain CSP meta tag');
  assert.ok(!/frame-ancestors/i.test(cspMatch[1]), 'meta CSP must NOT include frame-ancestors');
  assert.ok(!/<script(?![^>]*\bsrc=)[^>]*>/i.test(html), 'index.html must have zero inline scripts');

  // WIN-020: desktop.js does not throw when document.body is null
  const hNull = createHarness({ nullBody: true });
  assert.doesNotThrow(() => hNull.load('js/shell/desktop.js'));
});

// ---------------------------------------------------------------------------
// (ix) Insights lock->unlock regression: scrubLock empties #six .nd & resets
//      nodes[] while preserving [data-fc=horizon]/[data-fc=empty] skeletons
// ---------------------------------------------------------------------------
test('Gate 2C (ix): insights.js scrubLock removes #six .nd, preserves #x-forecast skeletons, and refreshes cleanly after unlock', () => {
  const insSrc = readWeb('js/pages/insights.js');
  // Static check: must remove nodes[] cleanly and must NOT run broad `#x-forecast [data-fc]` wipe
  assert.ok(insSrc.includes('while (nodes.length)'), 'scrubLock must empty nodes[]');
  assert.ok(!/querySelectorAll\(['"]#x-forecast \[data-fc\]['"]\)/.test(insSrc), 'scrubLock must not wipe container [data-fc] skeletons');

  // Behavioral check: boot real insights.chart.js + insights.js with faithful #six & #x-forecast DOM
  const h = createHarness({ reducedMotion: true });
  loadCoreStack(h);
  const pgIns = h.byId.get('pg-ins');

  // Lightweight scoped selector tree matching index.html #pg-ins
  const nodeMap = new Map();
  const reg = (sel, el) => {
    nodeMap.set(sel, el);
    return el;
  };
  const makeForecast = () => {
    const fc = makeElement('section', 'x-forecast');
    const mkLeaf = fcName => {
      const el = makeElement('b', '');
      el.setAttribute('data-fc', fcName);
      return el;
    };
    const modeEl = mkLeaf('mode');
    const nextDateEl = mkLeaf('next-date');
    const nextWinEl = mkLeaf('next-window');
    const confEl = mkLeaf('confidence');
    const confReasonEl = mkLeaf('confidence-reason');
    const scoredTopEl = mkLeaf('scored');
    const medEl = mkLeaf('median-error');
    const ledeEl = makeElement('p', '', { classes: ['lede'] });
    const rows = [1, 3, 5, 7].map(days => {
      const row = makeElement('li', '', { classes: ['x-fc-h'] });
      row.setAttribute('data-fc', 'horizon');
      row.dataset.days = String(days);
      const hitEl = mkLeaf('hit');
      const rScoredEl = mkLeaf('scored');
      const statusEl = mkLeaf('status');
      const dotsEl = mkLeaf('dots');
      row.append(hitEl, rScoredEl, statusEl, dotsEl);
      row.querySelector = s => {
        if (s === '[data-fc=hit]') return hitEl;
        if (s === '[data-fc=scored]') return rScoredEl;
        if (s === '[data-fc=status]') return statusEl;
        if (s === '[data-fc=dots]') return dotsEl;
        return null;
      };
      return row;
    });
    const emptyP = makeElement('p', '', { classes: ['x-fc-empty'], hidden: true });
    emptyP.setAttribute('data-fc', 'empty');
    const emptyB = makeElement('b', '');
    const emptyS = makeElement('span', '');
    emptyP.append(emptyB, emptyS);
    const leaves = [modeEl, nextDateEl, nextWinEl, confEl, confReasonEl, scoredTopEl, medEl];
    rows.forEach(r => leaves.push(...r.children));

    fc.append(ledeEl, ...leaves.slice(0, 7), ...rows, emptyP);
    fc.querySelector = s => {
      if (s === '.lede') return ledeEl;
      if (s === '[data-fc=empty]') return emptyP;
      return null;
    };
    fc.querySelectorAll = s => {
      if (s === '[data-fc=horizon]') return rows;
      if (s === '[data-fc=mode]') return [modeEl];
      if (s === '[data-fc=next-date]') return [nextDateEl];
      if (s === '[data-fc=next-window]') return [nextWinEl];
      if (s === '[data-fc=confidence]') return [confEl];
      if (s === '[data-fc=confidence-reason]') return [confReasonEl];
      if (s === '[data-fc=scored]') return [scoredTopEl, ...rows.map(r => r.children[1])];
      if (s === '[data-fc=median-error]') return [medEl];
      return [];
    };
    fc._rows = rows;
    fc._empty = emptyP;
    fc._leaves = leaves;
    return fc;
  };

  const sixBox = reg('#six', makeElement('div', 'six'));
  const p0 = reg('#p0', makeElement('path', 'p0'));
  const p1 = reg('#p1', makeElement('path', 'p1'));
  const hd = reg('#hd', makeElement('circle', 'hd'));
  p0.getTotalLength = () => 100;
  p1.getTotalLength = () => 100;
  p1.getPointAtLength = d => ({ x: 0, y: d });
  sixBox.querySelectorAll = s => (s === '.nd' ? sixBox.children.filter(c => c.classList.contains('nd')) : []);
  const fcSec = reg('#x-forecast', makeForecast());
  const orbitEl = reg('#orbit', makeElement('div', 'orbit'));
  const chartCv = reg('#chart', makeElement('canvas', 'chart'));
  const rhrCv = reg('#rhr-chart', makeElement('canvas', 'rhr-chart'));
  const rhrMiniCv = reg('#rhr-mini', makeElement('canvas', 'rhr-mini'));
  const hbCv = reg('#hb', makeElement('canvas', 'hb'));
  const hfCv = reg('#hf', makeElement('canvas', 'hf'));
  const skyCv = reg('#sky', makeElement('canvas', 'sky'));
  const cwEl = reg('#cw', makeElement('div', 'cw'));
  const capEl = reg('#cap', makeElement('div', 'cap'));
  const rhrSec = reg('#ins-rhr-sec', makeElement('div', 'ins-rhr-sec', { hidden: true }));
  const traceBtn = reg('#x-trace-btn', makeElement('button', 'x-trace-btn'));
  const traceBody = reg('#x-trace-body', makeElement('div', 'x-trace-body', { hidden: true }));
  const sixDummyIds = [
    '#big', '#capt', '#h1t', '#h1s', '#h1k', '#cet', '#cht', '#obs-lede',
    '#nxl', '#nxt', '#mkt', '#ntk', '#nl1', '#nl2', '#srct', '#t1', '#t2',
    '#tip', '#rhr-ht', '#rhr-strip', '#rhr-t1', '#rhr-t2', '#rhr-cap',
    '#rhr-tip', '#ins-v2-btn', '#ins-v2-notes', '#rhr-info-btn', '#rhr-info-pop',
    '#obs-sw', '#obs-tab-cyc', '#obs-tab-rhr', '#obs-ind', '#obs-beam', '#cap-fold',
    '#rhr-pulse-btn', '#ns'
  ];
  sixDummyIds.forEach(sel => reg(sel, makeElement('div', sel.slice(1))));
  // Patch querySelectorAll for compound #six/.nd & leaf [data-fc=...] scrub
  const makeCreatedNode = tag => {
    const el = makeElement(tag);
    const childMap = {
      '.k': makeElement('div'),
      '.gl': makeElement('div'),
      '.nt': makeElement('div'),
      '.st': makeElement('i'),
      '.num': makeElement('div'),
      '.num span': makeElement('span'),
      '.num small': makeElement('small')
    };
    el.querySelector = s => childMap[s] || null;
    el.querySelectorAll = () => [];
    return el;
  };
  h.document.createElement = tag => makeCreatedNode(tag);

  pgIns.querySelector = s => nodeMap.get(s) || null;
  pgIns.querySelectorAll = s => {
    if (s.includes('#x-forecast [data-fc=mode]')) return fcSec._leaves;
    if (s.includes('#big,')) {
      return ['#big', '#capt', '#h1t', '#h1s', '#h1k', '#cet', '#cht', '#cap', '#nxl', '#nxt', '#mkt', '#ntk', '#nl1', '#nl2', '#srct', '#rhr-ht', '#rhr-strip', '#rhr-t1', '#rhr-t2', '#rhr-cap', '#x-trace-body', '#ins-v2-notes']
        .map(k => nodeMap.get(k))
        .filter(Boolean);
    }
    if (s === '#chart, #rhr-chart') return [chartCv, rhrCv];
    if (s === '.rv') return [];
    return [];
  };
  // Prevent unrelated missing sub-node errors during size/draw inside mock
  orbitEl.clientWidth = 280;
  orbitEl.clientHeight = 280;
  cwEl.clientWidth = 320;
  cwEl.clientHeight = 220;
  skyCv.width = 400;
  skyCv.height = 800;
  hbCv.width = hfCv.width = 280;
  hbCv.height = hfCv.height = 280;
  chartCv.width = rhrCv.width = 320;
  chartCv.height = rhrCv.height = 220;
  rhrMiniCv.width = 80;
  rhrMiniCv.height = 24;
  capEl.textContent = '';
  rhrSec.hidden = true;
  traceBtn.hidden = false;
  traceBody.hidden = true;
  void p1;
  void hd;

  const seedLuna = `
    applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna' }, { silent: true });
    core._data.applyHydrate({
      cycles: [
        { id: 1, s: core._data.un('2026-09-01'), e: core._data.un('2026-09-05') },
        { id: 2, s: core._data.un('2026-09-29'), e: core._data.un('2026-10-03') },
        { id: 3, s: core._data.un('2026-10-27'), e: core._data.un('2026-10-31') },
        { id: 4, s: core._data.un('2026-11-24'), e: core._data.un('2026-11-28') }
      ],
      daily: [],
      journal: [],
      signals: [],
      predictions: {
        available: true,
        predicted_period_windows: [{ start: '2026-12-22', end: '2026-12-26' }]
      },
      snapshot: {
        asOfToday: '2026-12-15',
        currentFuturePrediction: { predictedDate: '2026-12-22', lowerDate: '2026-12-20', upperDate: '2026-12-24' },
        backtest: [{ predictedDate: '2026-11-24', actualDate: '2026-11-24', signedErrorDays: 0 }]
      }
    });
    core.m.syncToday('2026-12-15');
    core._data.recompute();
  `;
  h.eval(seedLuna);
  h.load('js/pages/insights.chart.js');
  h.load('js/pages/insights.js');
  h.sandbox.__pgIns = pgIns;
  h.eval('window.__insApi = boot_ins(core, __pgIns);');
  h.eval('window.__insApi.refresh();');
  assert.ok(sixBox.children.length > 0, 'Initial Insights render mounts #six .nd nodes');

  // Lock -> verify #six .nd completely removed & [data-fc=horizon]/[data-fc=empty] skeletons survive!
  h.sandbox.PIQCore.__onNativeEvent(JSON.stringify({ event: 'vault:locked', payload: { reason: 'manual' } }));
  assert.equal(sixBox.children.length, 0, '#six must have zero .nd PII nodes after lock');
  assert.equal(sixBox.dataset.stars, '0');
  assert.equal(fcSec._rows.length, 4, 'All 4 [data-fc=horizon] rows must survive lock');
  assert.equal(fcSec._rows[0].children.length, 4, '[data-fc=horizon] child skeleton must survive lock');
  assert.equal(fcSec._empty.children.length, 2, '[data-fc=empty] child skeleton must survive lock');
  assert.equal(fcSec._leaves[0].textContent, '', 'Leaf [data-fc=mode] must be scrubbed on lock');

  // Re-unlock -> refresh() MUST succeed cleanly without crashing and rebuild #six .nd + .st!
  h.eval(seedLuna);
  assert.doesNotThrow(() => h.eval('window.__insApi.refresh();'));
  assert.ok(sixBox.children.length > 0, 'Re-unlock refresh must rebuild #six .nd nodes cleanly');
  assert.ok(sixBox.children.every(nd => nd.querySelector('.st') !== null), 'Rebuilt .nd nodes must contain .st');
  assert.equal(fcSec._rows[0].querySelector('[data-fc=hit]').textContent, '1');
});

// ---------------------------------------------------------------------------
// (x) Module 6 behavioral & contract suite: SEAM2-008, WCB-003..012,
//     WCA-007/008/011/012/013, RTD-004, CRV-012, TRD-003, AND-004
// ---------------------------------------------------------------------------
test('Gate 2C (x): M6 rollover, SEAM2-008 shift, chart/ring guards, CJK tokens, CRV-012, TRD-003 & AND-004', async () => {
  // 1) SEAM2-008 behavioral: mergePredictionsFromSnapshot shifts pw[hit].end with pw[hit].start
  const h = createHarness({ reducedMotion: true });
  loadCoreStack(h);
  h.eval(`
    applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna' }, { silent: true });
    core.m.syncToday('2026-12-15');
  `);
  const mergedJson = h.eval(`JSON.stringify(mergePredictionsFromSnapshot({
    ovulationEstimate: {
      predictedPeriodDays: 5,
      predictedPeriodWindows: [{ start: '2026-12-20', end: '2026-12-25' }]
    },
    currentFuturePrediction: { predictedDate: '2026-12-28' }
  }, core._data.un('2026-12-15')))`);
  const merged = JSON.parse(mergedJson);
  assert.equal(merged.predicted_period_windows[0].start, '2026-12-28');
  assert.equal(merged.predicted_period_windows[0].end, '2027-01-02', 'SEAM2-008 must preserve 6-day window length without inverting');

  // Also check fallback to predictedPeriodDays when existing window is inverted/degenerate
  const mergedJson2 = h.eval(`JSON.stringify(mergePredictionsFromSnapshot({
    ovulationEstimate: {
      predictedPeriodDays: 4,
      predictedPeriodWindows: [{ start: '2026-12-25', end: '2026-12-20' }]
    },
    currentFuturePrediction: { predictedDate: '2026-12-28' }
  }, core._data.un('2026-12-15')))`);
  const merged2 = JSON.parse(mergedJson2);
  assert.equal(merged2.predicted_period_windows[0].start, '2026-12-28');
  assert.equal(merged2.predicted_period_windows[0].end, '2026-12-31', 'SEAM2-008 fallback length must come from predictedPeriodDays');

  // 2) WCB-003: app.js midnight/wake rollover re-hydrates when syncToday() === true while unlocked
  const appSrc = readWeb('js/core/app.js');
  assert.match(appSrc, /syncToday\(\)[\s\S]{0,600}if\s*\(\s*rolledOver\b[\s\S]{0,160}core\.api\.hydrate\(\)/, 'app.js must re-hydrate on midnight rollover');
  assert.ok(appSrc.includes('#pg-you.cur #lic-sheet:not([hidden])'), 'app.js must include #lic-sheet in back-intercept');

  // 3) WCB-003 / WCB-011 / RTD-004 / SEAM4-001: insights.js & history.js contracts
  const insSrc = readWeb('js/pages/insights.js');
  assert.ok(insSrc.includes('rawCpPred > today'), 'insights.js must reject past currentFuturePrediction dates');
  assert.ok(insSrc.includes('rawCpLo > today'), 'insights.js must reject past conformal window starts');
  assert.ok(insSrc.includes('c.ns > today'), 'insights.js must reject past cycleNow fallback dates');
  assert.ok(insSrc.includes('v.toFixed(1)'), 'insights.js must format median error with 1 decimal (preserving 0.5d)');
  assert.ok(insSrc.includes('Q.validIntervals'), 'insights.js must drive Hero ring from paired validIntervals');
  assert.ok(insSrc.includes("t('ins.confReasonZero')") && insSrc.includes("t('ins.confReasonOne')"), 'RTD-004 must handle complete < 2');
  assert.ok(!insSrc.includes('errors.push(starts[i] - pred)'), 'WCB-011 dead rolling-mean replay must be deleted');

  const histSrc = readWeb('js/pages/history.js');
  assert.ok(histSrc.includes('w.s > core.m.TODAY'), 'history.js must check w.s > core.m.TODAY');
  assert.ok(histSrc.includes('hydrateEntryDetail(oi)'), 'WCB-006 history.js must re-render expanded detail on lang switch');
  assert.ok(histSrc.includes('hist.closedOnNoLen'), 'history.js must guard missing len on closed first cycle');

  // 4) WCB-007 / WCB-008 / WCB-010: insights.chart.js LUT key, dup-X & roundRect guards
  const chartSrc = readWeb('js/pages/insights.chart.js');
  assert.ok(chartSrc.includes('dx > 0'), 'WCB-008 chart val() must guard duplicate-X divide-by-zero');
  assert.ok(chartSrc.includes('c.roundRect') && chartSrc.includes('c.rect('), 'WCB-010 must fall back when ctx.roundRect is missing');
  assert.ok(chartSrc.includes('core.canvasFont('), 'WCB-012 insights.chart.js must use core.canvasFont');
  assert.ok(insSrc.includes('rhrY1 < rhrY0 + 2'), 'WCB-008 insights.js must prevent inverted RHR axis');

  // 5) WCA-007 / WCA-008 / WCA-011 / WCA-012 / WCA-013
  const todaySrc = readWeb('js/pages/today.js');
  assert.ok(todaySrc.includes('barPct') && todaySrc.includes('Math.min(100'), 'WCA-011 today.js #k3 must clamp bar width <= 100%');
  const calGridSrc = readWeb('js/pages/calendar.grid.js');
  assert.ok(!calGridSrc.includes('#tdy'), 'WCA-012 dead #tdy binding must be removed from calendar.grid.js');
  const calDetSrc = readWeb('js/pages/calendar.detail.js');
  assert.ok(calDetSrc.includes('flushPendingSave'), 'WCA-007 calendar.detail.js must flush pending save on day switch');
  assert.ok(calDetSrc.includes('compositionstart'), 'WCA-013 calendar.detail.js must defer autosave during IME composition');
  const calSrc = readWeb('js/pages/calendar.js');
  assert.ok(calSrc.includes('closeOrbital') && calSrc.includes('cancel'), 'WCA-008 calendar.js must flush or cancel orb save cleanly');
  const jrnSrc = readWeb('js/pages/journal.js');
  assert.ok(jrnSrc.includes('compositionstart'), 'WCA-013 journal.js must defer autosave during IME composition');

  // 6) CRV-012 JS half + WCB-014 import summary + TRD-003 app.licenses viewer
  const ysSrc = readWeb('js/pages/you.settings.js');
  assert.ok(ysSrc.includes('Object.hasOwn(labels,'), 'CRV-012 you.settings.js must use Object.hasOwn');
  const trSrc = readWeb('js/pages/you.transfer.js');
  assert.ok(trSrc.includes('tra.importedWeight') && trSrc.includes('tra.importedSignals'), 'WCB-014 transfer summary must surface weights/signals');
  assert.ok(!trSrc.includes("['Format', 'File', 'Confirm']") && !trSrc.includes("['Format','File','Confirm']"), 'WCB-005 drawAir must localize step labels');

  const youSrc = readWeb('js/pages/you.js');
  assert.ok(youSrc.includes("invoke('app.licenses'"), 'TRD-003 you.js must call app.licenses RPC');
  assert.ok(youSrc.includes('closeLicenses()'), 'TRD-003 you.js must close & scrub #lic-sheet on lock/reset');
  const html = readWeb('index.html');
  assert.ok(html.includes('id="lic-btn"') && html.includes('id="lic-sheet"') && html.includes('id="lic-body"'), 'TRD-003 index.html must define Zone 05 licenses viewer');

  // 7) WCB-005 / WCB-012 / AND-004 CSS & Canvas font invariants across all 11 stylesheets & JS tree
  const baseCss = readWeb('css/base.css');
  for (const tok of ['--fw-med:', '--fw-semi:', '--fw-bold:', '--fw-heavy:', '--fw-num-heavy:']) {
    assert.ok(baseCss.includes(tok), `base.css must define ${tok}`);
  }
  assert.ok(baseCss.includes('body.piq-shell:lang(zh){--fw-med:400;--fw-semi:400;--fw-bold:700;--fw-heavy:700;font-weight:400}'), 'WCB-012 desktop zh clamp must override --fw-*');
  const cssDir = path.join(WEB_ROOT, 'css');
  for (const f of fs.readdirSync(cssDir).filter(n => n.endsWith('.css'))) {
    const css = readWeb(`css/${f}`);
    const stripped = (f === 'base.css' ? css.replace(/--fw-(?:med|semi|bold|heavy|num-heavy)\s*:\s*\d+/g, '') : css)
      .replace(/font-weight\s*:\s*100\s+900\b/g, '');
    for (const m of stripped.matchAll(/font-weight\s*:\s*(\d{3})\b/g)) {
      const w = Number(m[1]);
      assert.ok(!(w >= 500 && w <= 900 && w !== 700), `WCB-012 ${f} must not retain raw font-weight:${w}`);
    }
  }
  const calCss = readWeb('css/calendar.css');
  const histCss = readWeb('css/history.css');
  assert.ok(!/#pg-cal \.s \.r b\{[^}]*--fw-num-heavy/.test(calCss), 'WCB-012 #pg-cal .s .r b must use --fw-heavy');
  assert.ok(!/#pg-cal \.rh b\{[^}]*--fw-num-heavy/.test(calCss), 'WCB-012 #pg-cal .rh b must use --fw-heavy');
  assert.ok(!/#pg-hist \.mv b\{[^}]*--fw-num-heavy/.test(histCss), 'WCB-012 #pg-hist .mv b must use --fw-heavy');
  assert.ok(!/#pg-hist \.fv\{[^}]*--fw-num-heavy/.test(histCss), 'WCB-012 #pg-hist .fv must use --fw-heavy');

  const walkJs = dir => {
    const out = [];
    for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, ent.name);
      if (ent.isDirectory()) out.push(...walkJs(full));
      else if (ent.isFile() && ent.name.endsWith('.js')) out.push(full);
    }
    return out;
  };
  const jsRoot = path.join(WEB_ROOT, 'js');
  for (const full of walkJs(jsRoot)) {
    const rel = path.relative(WEB_ROOT, full).replace(/\\/g, '/');
    if (rel === 'js/core/state.js') continue;
    const src = fs.readFileSync(full, 'utf8');
    assert.ok(!/\.font\s*=\s*['"`]/.test(src), `WCB-012 ${rel} must not assign raw .font string literal (use core.canvasFont)`);
  }
  assert.ok(readWeb('js/pages/auth.js').includes('K.canvasFont(600, 13,'), 'WCB-012 auth.js must route placeholder canvas font through canvasFont');
  assert.ok(readWeb('js/pages/auth.js').includes("'&#39;'"), 'auth.js esc() must escape single quotes');
  assert.ok(readWeb('css/history.css').includes('content:attr(data-now-lbl)'), 'WCB-005 history.css must use attr(data-now-lbl)');
  assert.ok(readWeb('css/you.css').includes('content:attr(data-state-lbl)'), 'WCB-005 you.css must use attr(data-state-lbl)');
  assert.ok(readWeb('css/you.data.css').includes('content:attr(data-lbl)'), 'WCB-005 you.data.css must use attr(data-lbl)');
  for (const f of ['base.css', 'auth.css', 'calendar.css', 'journal.css', 'you.css']) {
    assert.ok(readWeb(`css/${f}`).includes('var(--piq-inset-ime,0px)') || readWeb(`css/${f}`).includes('var(--piq-inset-ime, 0px)'), `AND-004 ${f} must consume --piq-inset-ime`);
  }
  assert.ok(readWeb('css/you.css').includes('#pg-you .lic-sheet'), 'TRD-003 you.css must style #lic-sheet');
});

// ---------------------------------------------------------------------------
// (xi) Tilt port cold-boot / x-gated / lock recovery + piq:tilt-ack + mapping
// ---------------------------------------------------------------------------
test('Gate 2C (xi): tilt port recovers on unlock, accepts authed x-gated noPassphrase boot with piq:tilt-ack, and maps [-1,1] -> [0.04,0.96]', () => {
  const h = createHarness();
  loadCoreStack(h);
  const events = [];
  h.eval(`
    core.on('tilt', e => __onTilt(e));
    core.register([
      { id: 'today', factory: () => ({ size(){}, setSY(){}, resetView(){}, refresh(){}, cacheInk(){} }) }
    ]);
  `);
  h.sandbox.__onTilt = e => events.push({ x: e.x, y: e.y });

  // 1) Locked cold boot rejects port and emits no tilt.
  let lockedClosed = false;
  let lockedAcked = false;
  h.sandbox.dispatchEvent({
    type: 'message',
    origin: 'https://appassets.androidplatform.net',
    data: 'piq:tilt-port',
    ports: [{
      onmessage: null,
      start() {},
      postMessage() { lockedAcked = true; },
      close() { lockedClosed = true; }
    }]
  });
  assert.equal(lockedClosed, true, 'locked cold boot must close incoming tilt port');
  assert.equal(lockedAcked, false, 'locked cold boot must not ack tilt port');

  // 2) noPassphrase boot: authed=true while html.x-gated is still set -> port MUST be accepted & acked, samples suppressed while gated.
  h.eval(`
    document.documentElement.classList.add('x-gated');
    applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna' }, { silent: true });
  `);
  let gatedClosed = false;
  const acks = [];
  const gatedPort = {
    onmessage: null,
    start() {},
    postMessage(m) { acks.push(m); },
    close() { gatedClosed = true; }
  };
  h.sandbox.dispatchEvent({
    type: 'message',
    origin: 'https://appassets.androidplatform.net',
    data: 'piq:tilt-port',
    ports: [gatedPort]
  });
  assert.equal(gatedClosed, false, 'authed x-gated noPassphrase boot must accept tilt port');
  assert.deepEqual(acks, ['piq:tilt-ack'], 'accepted tilt port must reply piq:tilt-ack');

  // While x-gated is still set, tilt samples must be dropped.
  gatedPort.onmessage({ data: '1.0,-1.0' });
  assert.equal(events.length, 0, 'x-gated must suppress tilt emissions until gate clears');

  // Clear x-gated -> coordinate mapping [-1,1] -> [0.04,0.96] centered at (0.5,0.5).
  h.eval(`document.documentElement.classList.remove('x-gated');`);
  events.length = 0;
  gatedPort.onmessage({ data: '0,0' });
  gatedPort.onmessage({ data: '-1,-1' });
  gatedPort.onmessage({ data: '1,1' });
  assert.equal(events.length, 3, 'unlocked un-gated tilt samples must emit');
  assert.equal(Number(events[0].x.toFixed(2)), 0.5);
  assert.equal(Number(events[0].y.toFixed(2)), 0.5);
  assert.equal(Number(events[1].x.toFixed(2)), 0.04);
  assert.equal(Number(events[1].y.toFixed(2)), 0.04);
  assert.equal(Number(events[2].x.toFixed(2)), 0.96);
  assert.equal(Number(events[2].y.toFixed(2)), 0.96);

  // Lock closes port & resets to center; subsequent unlock accepts a fresh port cleanly.
  h.sandbox.PIQCore.__onNativeEvent(JSON.stringify({ event: 'vault:locked', payload: { reason: 'manual' } }));
  assert.equal(gatedClosed, true, 'vault:locked must close active tiltPort');
  const lastReset = events[events.length - 1];
  assert.equal(lastReset.x, 0.5);
  assert.equal(lastReset.y, 0.5);

  h.eval(`applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna' }, { silent: true });`);
  let reopenClosed = false;
  const reopenAcks = [];
  const reopenPort = {
    onmessage: null,
    start() {},
    postMessage(m) { reopenAcks.push(m); },
    close() { reopenClosed = true; }
  };
  h.sandbox.dispatchEvent({
    type: 'message',
    origin: 'https://appassets.androidplatform.net',
    data: 'piq:tilt-port',
    ports: [reopenPort]
  });
  assert.equal(reopenClosed, false, 're-unlock must accept a fresh tilt port');
  assert.deepEqual(reopenAcks, ['piq:tilt-ack']);
  reopenPort.onmessage({ data: '0,0' });
  assert.equal(Number(events[events.length - 1].x.toFixed(2)), 0.5);
});

// ---------------------------------------------------------------------------
// (xii) #lic-sheet animated dismissLicenses() idempotency & instant closeLicenses()
// ---------------------------------------------------------------------------
test('Gate 2C (xii): #lic-sheet wires PIQMotion.modal, idempotent dismissLicenses(), instant zero-arg closeLicenses(), and radial scrim without fullscreen blur', () => {
  const youSrc = readWeb('js/pages/you.js');
  const youCss = readWeb('css/you.css');

  assert.ok(youSrc.includes('PIQMotion.modal('), 'you.js must animate #lic-sheet with PIQMotion.modal()');
  const closeIdx = youSrc.indexOf('function closeLicenses()');
  const dismissIdx = youSrc.indexOf('function dismissLicenses()');
  assert.ok(closeIdx > -1 && dismissIdx > -1, 'you.js must define both zero-arg closeLicenses() and dismissLicenses()');
  const closeBody = youSrc.slice(closeIdx, dismissIdx);
  assert.ok(closeBody.includes('durClose: 0'), 'closeLicenses() must cancel/close synchronously via durClose: 0');
  const dismissBody = youSrc.slice(dismissIdx, youSrc.indexOf('function openLicenses()'));
  assert.ok(dismissBody.includes('if (!licOpen) return;'), 'dismissLicenses() must be idempotent when already closing/closed');
  assert.ok(dismissBody.includes('licReqTok++;'), 'dismissLicenses() must invalidate in-flight app.licenses responses');

  const licSheetMatch = /#pg-you\s+\.lic-sheet\s*\{([^}]*)\}/.exec(youCss);
  assert.ok(licSheetMatch, '#pg-you .lic-sheet rule must exist');
  assert.ok(!/backdrop-filter\s*:/.test(licSheetMatch[1]), '#lic-sheet backdrop must not apply fullscreen backdrop-filter blur');
  assert.ok(licSheetMatch[1].includes('radial-gradient'), '#lic-sheet backdrop must use cosmic radial-gradient scrim');
  assert.ok(licSheetMatch[1].includes('var(--sai-top)'), '#lic-sheet must use var(--sai-top) instead of raw env(safe-area-inset-*)');
});

// ---------------------------------------------------------------------------
// (xiii) History doc-space syncRects()/setSY(), o.first real dates & V4-I03 isolation
// ---------------------------------------------------------------------------
test('Gate 2C (xiii): history.js eliminates setSY phantom shift, keeps o.first real dates, and isolates ongoing cycles per V4-I03', () => {
  const h = createHarness();
  loadCoreStack(h);
  const histRows = h.eval(`
    CYC.length = 0;
    CYC.push(
      { id: 1, s: toN(2026, 3, 28), e: toN(2026, 4, 3), disruptorFlags: 0 },
      { id: 2, s: toN(2026, 4, 31), e: toN(2026, 5, 6), disruptorFlags: 0 }
    );
    recompute();
    hist().map(r => ({ first: r.first, dn: r.dn, eb: r.eb, per: r.per }));
  `);
  const origin = histRows.find(r => r.first);
  assert.ok(origin, 'oldest cycle must have first: true');
  assert.equal(origin.dn, '28', 'state.js must preserve real day-of-month on o.first');
  assert.ok(origin.eb.includes('28') && origin.eb.includes('·'), 'state.js must preserve full date & weekday on o.first');

  const histSrc = readWeb('js/pages/history.js');
  const setSyMatch = /setSY:\s*v\s*=>\s*\{([\s\S]*?)\n\s*\},/.exec(histSrc);
  assert.ok(setSyMatch, 'history.js must export setSY');
  assert.ok(!setSyMatch[1].includes('shiftRect'), 'setSY must not mutate cached rects with incremental dy = prev - v shift');
  assert.ok(!setSyMatch[1].includes('prev - v'), 'setSY must not compute phantom prev - v delta');
  assert.ok(histSrc.includes('cpDocRect(') && histSrc.includes('docTop - scrollY'), 'history.js must store docTop and derive viewport coords as docTop - scrollY');
  assert.ok(!histSrc.includes('o.first && !logged(o)'), 'history.js must not suppress o.first period days when !logged(o)');
  assert.ok(histSrc.includes('const closedDur = DUR.filter((_, idx) => !IS_ONG[idx]);'), 'history.js must exclude ongoing cycles from closed duration stats (V4-I03)');
  assert.ok(histSrc.includes('AVP = closedDur.length ?'), 'history.js must compute AVP strictly over displayed closed periods');

  // Verify boot_hist() executes multiple loop() frames with zero uncaught errors (e.g. undeclared isShell).
  const rafQueue = [];
  const mkCtx = () => new Proxy({}, {
    get: (_t, prop) => {
      if (prop === 'measureText') return () => ({ width: 24 });
      if (prop === 'createLinearGradient' || prop === 'createRadialGradient') return () => ({ addColorStop() {} });
      return () => {};
    }
  });
  const mkEl = (tag = 'div') => {
    const cls = new Set();
    const el = {
      tagName: tag.toUpperCase(),
      style: { setProperty() {}, removeProperty() {} },
      dataset: {},
      children: [],
      childNodes: [],
      classList: {
        add: (...k) => k.forEach(x => cls.add(x)),
        remove: (...k) => k.forEach(x => cls.delete(x)),
        toggle: (x, f) => (f === undefined ? (cls.has(x) ? (cls.delete(x), false) : (cls.add(x), true)) : (f ? cls.add(x) : cls.delete(x), !!f)),
        contains: x => cls.has(x)
      },
      append() {},
      appendChild(c) { return c; },
      remove() {},
      addEventListener() {},
      removeEventListener() {},
      setAttribute() {},
      removeAttribute() {},
      getBoundingClientRect: () => ({ left: 0, top: 0, right: 390, bottom: 200, width: 390, height: 200 }),
      querySelector: () => mkEl(),
      querySelectorAll: () => [],
      getContext: () => mkCtx(),
      closest: () => null,
      cloneNode: () => mkEl(),
      clientWidth: 390,
      clientHeight: 200,
      offsetWidth: 390,
      offsetHeight: 200,
      width: 390,
      height: 200,
      textContent: '',
      innerHTML: ''
    };
    return el;
  };
  h.ctx.PIQStarAtlas = { sync() {}, ik: (_ink, a) => `rgba(255,255,255,${a})`, drawGlow() {}, drawDotFast() {}, drawFlareFast() {} };
  h.ctx.boot_hist = undefined;
  h.load('js/pages/history.js');
  const histCore = {
    m: h.eval('core.m'),
    i18n: h.eval('core.i18n'),
    hist: h.eval('hist'),
    stats: () => ({}),
    dm: () => mkEl('svg'),
    dummy: () => mkEl(),
    isCur: () => true,
    raf: (_id, cb) => { rafQueue.push(cb); return rafQueue.length; },
    on() {},
    buzz() {},
    glassLight() {},
    glassLightPrime() {},
    canvasFont: (w, s, f) => `${w} ${s}px ${f}`,
    registerLockScrub() {}
  };
  const pgHist = mkEl('section');
  h.ctx.boot_hist(histCore, pgHist);
  assert.ok(rafQueue.length > 0, 'boot_hist must schedule initial rAF loop');
  for (let frame = 1; frame <= 2; frame++) {
    const cb = rafQueue.shift();
    assert.ok(typeof cb === 'function', `expected rAF callback for frame ${frame}`);
    cb(frame * 16.67);
  }
});

// ---------------------------------------------------------------------------
// (xiv) v4.1.4 M4/M5 Critical-Chain Runtime Contracts:
//       WUI-001, WUI-002/WUI-003/WSEC-002, WSEC-001/WSEC-003/WSEC-007,
//       WUI-005, VMW-003, CI-004, CI-010 (DEC-05)
// ---------------------------------------------------------------------------
test('Gate 2C (xiv): WUI-001 validIntervals v.end parity on <7d/>90d gaps & VMW-003 hist() mood/tags', () => {
  const h = createHarness({ reducedMotion: true });
  loadCoreStack(h);

  // WUI-001: <7d (4d) and >90d (120d) gaps interleaved with valid intervals (28d, 9d, 29d)
  h.eval(`
    applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna' }, { silent: true });
    core._data.applyHydrate({
      cycles: [
        { id: 1, s: core._data.un('2026-01-01'), e: core._data.un('2026-01-05') },
        { id: 2, s: core._data.un('2026-01-29'), e: core._data.un('2026-02-02') }, // +28d valid
        { id: 3, s: core._data.un('2026-02-02'), e: core._data.un('2026-02-04') }, // +4d (<7d invalid)
        { id: 4, s: core._data.un('2026-06-02'), e: core._data.un('2026-06-06') }, // +120d (>90d invalid)
        { id: 5, s: core._data.un('2026-06-11'), e: core._data.un('2026-06-15') }, // +9d valid
        { id: 6, s: core._data.un('2026-07-10'), e: core._data.un('2026-07-14') }  // +29d valid
      ],
      daily: [
        { id: 1, n: core._data.un('2026-07-10'), flow_level: 4, pain_present: false, mood_level: 6, mood_tags: ['calm', 'focused'] },
        { id: 2, n: core._data.un('2026-07-11'), flow_level: 5, pain_present: true, pain_level: 3, mood_level: 8, mood_tags: ['focused', 'rested'] }
      ],
      journal: [],
      signals: []
    });
    core.m.syncToday('2026-07-20');
    core._data.recompute();
  `);

  const vi = JSON.parse(h.eval('JSON.stringify(core.stats().validIntervals)'));
  assert.equal(vi.length, 3, 'Only intervals in [7..90] days belong in validIntervals');
  assert.deepEqual(
    vi.map(v => ({ len: v.len, endIso: h.eval(`core._data.iso(${v.end})`) })),
    [
      { len: 28, endIso: '2026-01-29' },
      { len: 9, endIso: '2026-06-11' },
      { len: 29, endIso: '2026-07-10' }
    ],
    'WUI-001: each validInterval.end must match its true closing cycle start date (no starts[k+1] index shift)'
  );

  // Verify insights.js builds state.CH directly from Q.validIntervals v.end (not starts[k + 1])
  const insSrc = readWeb('js/pages/insights.js');
  assert.ok(insSrc.includes('v.end - base'), 'WUI-001: insights.js must compute state.CH d from v.end - base');
  assert.ok(!/state\.CH\.push\(\{\s*d:\s*st\[k\s*\+\s*1\]/.test(insSrc), 'WUI-001: insights.js must not index starts[k + 1] for state.CH');

  // VMW-003: state.js hist() aggregates mood_level & mood_tags instead of hardcoding '' / []
  const latestHist = JSON.parse(h.eval('JSON.stringify(core.hist()[0])'));
  assert.equal(latestHist.mood, '7 / 10 · 6–8', 'VMW-003: hist() must aggregate mood_level mean and range');
  assert.deepEqual(latestHist.sym, ['calm', 'focused', 'rested'], 'VMW-003: hist() must aggregate deduplicated mood_tags');
});

test('Gate 2C (xv): WUI-002/WUI-003/WSEC-002 clearRoll deletes el._h and lock scrub wipes .cv/#cyc .mut/#cfm/#rhr-t1/#rhr-t2', () => {
  const h = createHarness({ reducedMotion: true });
  loadCoreStack(h);

  // Exercise core.clearRoll() directly (exposed on core after register)
  h.eval(`core.register([{ id: 'today', factory: () => ({ size(){}, setSY(){}, resetView(){}, refresh(){}, cacheInk(){} }) }]);`);
  const rollEl = makeElement('h1', 'ttl');
  rollEl.textContent = 'Day 12';
  rollEl._h = 'Day 12';
  h.sandbox.__rollEl = rollEl;
  h.eval('core.clearRoll(__rollEl);');
  assert.equal(rollEl.textContent, '', 'WUI-003: core.clearRoll must clear DOM text');
  assert.equal('_h' in rollEl, false, 'WUI-003: core.clearRoll must delete cached el._h so re-unlock repaints identical HTML');

  // Verify #rhr-t1/#rhr-t2 are cleared with clearRoll (deleting _h) on vault:locked in app.js
  const rhrT1 = h.getOrCreate('rhr-t1');
  const rhrT2 = h.getOrCreate('rhr-t2');
  rhrT1.textContent = '62 bpm';
  rhrT1._h = '62 bpm';
  rhrT2.textContent = '60 bpm';
  rhrT2._h = '60 bpm';
  const cfm = h.getOrCreate('cfm');
  cfm.textContent = 'Delete May 1 period?';
  h.sandbox.PIQCore.__onNativeEvent(JSON.stringify({ event: 'vault:locked', payload: { reason: 'manual' } }));
  assert.equal(rhrT1.textContent, '');
  assert.equal('_h' in rhrT1, false, 'WUI-003: #rhr-t1._h must be deleted on lock');
  assert.equal(rhrT2.textContent, '');
  assert.equal('_h' in rhrT2, false, 'WUI-003: #rhr-t2._h must be deleted on lock');
  assert.equal(cfm.textContent, '', 'WSEC-002: #cfm must be scrubbed on vault:locked');

  // Verify page-level lock scrubs across history.js, calendar.js, today.js, insights.js
  const histSrc = readWeb('js/pages/history.js');
  assert.ok(histSrc.includes("'.cv'") && histSrc.includes("'#cyc .mut'"), 'WUI-002: history.js scrubLock must wipe .cv and #cyc .mut');
  const calSrc = readWeb('js/pages/calendar.js');
  assert.ok(calSrc.includes('#cfm') && calSrc.includes('clearRoll'), 'WSEC-002/WUI-003: calendar.js scrubLock must clear #cfm and delete _h via clearRoll');
  const todaySrc = readWeb('js/pages/today.js');
  assert.ok(todaySrc.includes('clearRoll') || todaySrc.includes('delete el._h'), 'WUI-003: today.js scrubLock must delete el._h');
  const insSrc = readWeb('js/pages/insights.js');
  assert.ok(insSrc.includes('clearRoll') || insSrc.includes('delete el._h'), 'WUI-003: insights.js scrubLock must delete el._h');
});

test('Gate 2C (xvi): WSEC-001/WSEC-003/WSEC-007 LOCK_EPOCH drops post-lock edit & picker completions; CI-004 2-arg export', async () => {
  const sent = [];
  const h = createHarness({
    bridgePost: raw => sent.push(JSON.parse(raw))
  });
  loadCoreStack(h);
  h.eval(`
    applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna' }, { silent: true });
    core.m.syncToday('2026-12-15');
  `);

  // CI-004: saveExportFile & shareExportFile take strictly 2 args (no dead 3rd content arg)
  assert.equal(h.eval('core.api.backup.saveExportFile.length'), 2, 'CI-004: saveExportFile must take 2 parameters (format, suggestedFileName)');
  assert.equal(h.eval('core.api.backup.shareExportFile.length'), 2, 'CI-004: shareExportFile must take 2 parameters (format, suggestedFileName)');

  // WSEC-001 + WSEC-007: start interactive picker & edit.js applyBoundary, then lock mid-await
  const todayN = h.eval('core.m.TODAY');
  const pSave = h.eval("core.api.backup.saveExportFile('json', 'backup.json')");
  const pPick = h.eval("core.api.backup.pickBackupFile('json', 1048576)");
  const pEdit = h.eval(`core.edit('start', ${todayN})`);

  const saveReq = sent.find(r => r.method === 'backup.saveExportFile');
  const pickReq = sent.find(r => r.method === 'backup.pickBackupFile');
  const editReq = sent.find(r => r.method === 'cycles.applyBoundary');
  assert.ok(saveReq && pickReq && editReq, 'All 3 RPCs must be dispatched while unlocked');
  assert.deepEqual(Object.keys(saveReq.params).sort(), ['format', 'suggestedFileName'], 'CI-004: saveExportFile must not send dead content field');
  assert.ok(h.timers.some(t => !t.cleared && t.ms > 30000), 'WSEC-007: interactive OS picker RPCs must use extended timeout > 30s');

  // Lock vault while all 3 calls are in flight (bumping LOCK_EPOCH)
  h.sandbox.PIQCore.__onNativeEvent(JSON.stringify({ event: 'vault:locked', payload: { reason: 'manual' } }));

  // Resolve late native responses after lock
  h.sandbox.PIQCore.__onNativeResponse(JSON.stringify({ id: saveReq.id, ok: true, result: { saved: true, path: 'backup.json' } }));
  h.sandbox.PIQCore.__onNativeResponse(JSON.stringify({ id: pickReq.id, ok: true, result: { content: '{"secret":"leak"}' } }));
  h.sandbox.PIQCore.__onNativeResponse(JSON.stringify({ id: editReq.id, ok: true, result: { applied: true } }));

  const [resSave, resPick, resEdit] = await Promise.all([pSave, pPick, pEdit]);
  assert.equal(resSave.ok, false, 'WSEC-001: post-lock saveExportFile reply must be stale-dropped');
  assert.equal(resPick.ok, false, 'WSEC-001: post-lock pickBackupFile reply must be stale-dropped');
  assert.equal(resEdit.ok, false, 'WSEC-003: post-lock core.edit() must discard applyBoundary completion');
  assert.equal(resEdit.stale, true, 'WSEC-003: post-lock core.edit() must return stale: true');

  // WSEC-003: journal.js, calendar.detail.js, you.settings.js, you.js enforce captureAuthGuard()
  for (const rel of ['js/pages/journal.js', 'js/pages/calendar.detail.js', 'js/pages/you.settings.js', 'js/pages/you.js']) {
    assert.ok(readWeb(rel).includes('captureAuthGuard'), `WSEC-003: ${rel} must guard async post-await mutations with captureAuthGuard`);
  }
});

test('Gate 2C (xvii): WUI-005 0-complete #k3 omits projected ongoing len & CI-010 (DEC-05) isTrustedTiltOrigin rejects "null" while keeping ""', () => {
  // WUI-005: Verify today.js computes #k3 stats strictly from completed cycles (validLs), excluding ongoing projected len
  const todaySrc = readWeb('js/pages/today.js');
  assert.ok(
    todaySrc.includes('const validLs = rows.filter(r => !r[2] && r[1] >= 7 && r[1] <= 90).map(r => r[1])') &&
      todaySrc.includes('all = validLs'),
    'WUI-005: today.js #k3 must exclude ongoing projected row (!r[2]) from completed-cycle statistics'
  );
  assert.ok(
    todaySrc.includes("if (!all.length) {\n        $('#c3t').textContent = t('today.firstOpen');") ||
      /if\s*\(\s*!all\.length\s*\)\s*\{[\s\S]{0,80}today\.firstOpen/.test(todaySrc),
    'WUI-005: today.js #k3 must show today.firstOpen when 0 completed cycles exist'
  );

  // CI-010 / DEC-05: isTrustedTiltOrigin strictly rejects literal 'null' and allows '' (Android API 35 postWebMessage behavior)
  const h = createHarness();
  loadCoreStack(h);
  h.eval(`
    applyVaultStatus({ vaultState: 'unlocked', nickname: 'Luna' }, { silent: true });
    core.register([{ id: 'today', factory: () => ({ size(){}, setSY(){}, resetView(){}, refresh(){}, cacheInk(){} }) }]);
  `);

  // Poisoned origin === 'null' (sandboxed iframe / opaque origin string) MUST be ignored (zero ACK)
  let nullAcked = false;
  h.sandbox.dispatchEvent({
    type: 'message',
    origin: 'null',
    data: 'piq:tilt-port',
    ports: [{
      onmessage: null,
      start() {},
      postMessage() { nullAcked = true; },
      close() {}
    }]
  });
  assert.equal(nullAcked, false, 'CI-010: isTrustedTiltOrigin must strictly reject literal "null" origin');

  // Empty-string origin === '' (empirically observed on Android API 35 AVD postWebMessage per DEC-05) MUST be accepted
  const emptyAcks = [];
  h.sandbox.dispatchEvent({
    type: 'message',
    origin: '',
    data: 'piq:tilt-port',
    ports: [{
      onmessage: null,
      start() {},
      postMessage(m) { emptyAcks.push(m); },
      close() {}
    }]
  });
  assert.deepEqual(emptyAcks, ['piq:tilt-ack'], 'DEC-05: isTrustedTiltOrigin must keep "" allowed for Android postWebMessage');
});
