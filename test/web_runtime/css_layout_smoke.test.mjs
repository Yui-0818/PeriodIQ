// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const WEB_ROOT = path.join(REPO_ROOT, 'web_frontend');

function findChromiumExecutable() {
  const explicit =
    process.env.PIQ_CHROMIUM_PATH ||
    process.env.PIQ_CHROMIUM_BIN ||
    process.env.CHROME_BIN ||
    process.env.EDGE_BIN;
  if (explicit) {
    return fs.existsSync(explicit) ? explicit : null;
  }

  const candidates =
    process.platform === 'win32'
      ? [
          path.join(process.env['ProgramFiles(x86)'] || '', 'Microsoft', 'Edge', 'Application', 'msedge.exe'),
          path.join(process.env.ProgramFiles || '', 'Microsoft', 'Edge', 'Application', 'msedge.exe'),
          path.join(process.env.ProgramFiles || '', 'Google', 'Chrome', 'Application', 'chrome.exe'),
          path.join(process.env['ProgramFiles(x86)'] || '', 'Google', 'Chrome', 'Application', 'chrome.exe'),
          path.join(process.env.LOCALAPPDATA || '', 'Google', 'Chrome', 'Application', 'chrome.exe')
        ]
      : process.platform === 'darwin'
        ? [
            '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
            '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
            '/Applications/Chromium.app/Contents/MacOS/Chromium'
          ]
        : ['/usr/bin/chromium', '/usr/bin/chromium-browser', '/usr/bin/google-chrome', '/usr/bin/microsoft-edge'];

  for (const c of candidates) {
    if (c && fs.existsSync(c)) return c;
  }
  return null;
}

function shouldFailOnMissingChromium() {
  const ci = String(process.env.CI || '').toLowerCase();
  if (ci === '1' || ci === 'true') return true;
  if (process.env.PIQ_REQUIRE_CHROMIUM === '1') return true;
  if (
    process.env.PIQ_CHROMIUM_PATH ||
    process.env.PIQ_CHROMIUM_BIN ||
    process.env.CHROME_BIN ||
    process.env.EDGE_BIN
  ) {
    return true;
  }
  return process.env.PIQ_ALLOW_MISSING_CHROMIUM !== '1';
}

function unescapeHtml(s) {
  return s
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'");
}

function readAllCss() {
  const cssDir = path.join(WEB_ROOT, 'css');
  const order = [
    'fonts.css',
    'base.css',
    'today.css',
    'calendar.css',
    'history.css',
    'insights.css',
    'you.css',
    'you.data.css',
    'journal.css',
    'auth.css',
    'shell.css'
  ];
  return order.map(f => `<style data-f="${f}">${fs.readFileSync(path.join(cssDir, f), 'utf8')}</style>`).join('\n');
}

function buildSmokeHtml(shell, theme, viewportW, lang = 'en') {
  const indexHtml = fs.readFileSync(path.join(WEB_ROOT, 'index.html'), 'utf8');
  const bodyMatch = indexHtml.match(/<body>([\s\S]*?)<!-- Load order:/);
  assert.ok(bodyMatch, 'Could not locate body markup in web_frontend/index.html');
  const styles = readAllCss();
  return `<!doctype html>
<html lang="${lang}" data-theme="${theme}">
<head><meta charset="utf-8">${styles}</head>
<body class="${shell ? 'piq-shell' : ''}">
${bodyMatch[1]}
<pre id="piq-smoke-out"></pre>
<script>
(() => {
  const read = sel => {
    const el = document.querySelector(sel);
    if (!el) return null;
    const cs = getComputedStyle(el);
    const r = el.getBoundingClientRect();
    return {
      display: cs.display,
      position: cs.position,
      width: parseFloat(cs.width) || 0,
      height: parseFloat(cs.height) || 0,
      rectW: r.width,
      rectH: r.height,
      rectRight: r.right,
      scrollW: el.scrollWidth || 0,
      clientW: el.clientWidth || 0,
      scrollH: el.scrollHeight || 0,
      clientH: el.clientHeight || 0,
      fontSize: parseFloat(cs.fontSize) || 0,
      fontWeight: cs.fontWeight,
      whiteSpace: cs.whiteSpace,
      backgroundColor: cs.backgroundColor,
      borderTopWidth: parseFloat(cs.borderTopWidth) || 0,
      fill: cs.fill,
      gridTemplateColumns: cs.gridTemplateColumns,
      boxSizing: cs.boxSizing
    };
  };

  const lang = document.documentElement.lang;
  if (lang === 'es') {
    const esMap = {
      'cal.lgPeriod': 'Período',
      'cal.lgPred': 'Previsto',
      'cal.lgOv': 'Ovulación',
      'cal.lgOvWin': 'Ventana ovulatoria',
      'cal.lgLc': 'Menos seguro',
      'cal.logToday': 'Registrar hoy'
    };
    for (const el of document.querySelectorAll('#pg-cal [data-i18n]')) {
      const k = el.getAttribute('data-i18n');
      if (k && Object.prototype.hasOwnProperty.call(esMap, k)) {
        el.textContent = esMap[k];
      }
    }
  } else if (lang === 'zh-CN') {
    const jh1 = document.querySelector('#pg-journal h1');
    if (jh1) jh1.textContent = '12月12日 · 星期六';
  }

  const out = { parsedSheets: {}, pages: {} };
  for (const st of document.querySelectorAll('style[data-f]')) {
    out.parsedSheets[st.dataset.f] = st.sheet ? st.sheet.cssRules.length : -1;
  }

  // Activate #pg-ins and seed a dynamic .nd button + high-DPR canvas backing size
  const activateOnly = id => {
    for (const p of document.querySelectorAll('.page')) p.classList.toggle('cur', p.id === id);
    const auth = document.getElementById('pg-auth');
    if (auth) auth.classList.toggle('x-on', id === 'pg-auth');
  };

  activateOnly('pg-ins');
  const six = document.getElementById('six');
  const nd = document.createElement('button');
  nd.type = 'button';
  nd.className = 'nd L lit';
  nd.innerHTML = '<i class="st"></i><div class="tx"><div class="num"><span>30-36</span><small>days</small></div></div>';
  six.appendChild(nd);
  const chart = document.getElementById('chart');
  chart.width = ${viewportW * 2};
  chart.height = 660;
  out.pages.ins = {
    sky: read('#pg-ins #sky'),
    header: read('#pg-ins header'),
    brandSmall: read('#pg-ins .brand small'),
    big: read('#pg-ins #big'),
    nd: read('#pg-ins .nd'),
    basePath: read('#pg-ins #p0'),
    cw: read('#pg-ins #cw'),
    chart: read('#pg-ins #chart'),
    viewportW: window.innerWidth
  };

  activateOnly('pg-today');
  out.pages.today = {
    sky: read('#pg-today #sky'),
    header: read('#pg-today header'),
    stage: read('#pg-today #stage')
  };

  activateOnly('pg-cal');
  const pgCal = document.getElementById('pg-cal');
  out.pages.cal = {
    sky: read('#pg-cal #sky'),
    header: read('#pg-cal header'),
    cal: read('#pg-cal #cal'),
    lgd: read('#pg-cal #lgd'),
    ql: read('#pg-cal #ql'),
    pgSW: pgCal ? pgCal.scrollWidth : 0,
    docSW: document.documentElement.scrollWidth
  };

  activateOnly('pg-hist');
  out.pages.hist = {
    sky: read('#pg-hist #sky'),
    header: read('#pg-hist header')
  };

  activateOnly('pg-you');
  out.pages.you = {
    sky: read('#pg-you #sky'),
    header: read('#pg-you header'),
    stage: read('#pg-you #stage')
  };

  activateOnly('pg-journal');
  out.pages.journal = {
    h1: read('#pg-journal h1')
  };

  activateOnly('pg-auth');
  out.pages.auth = {
    asky: read('#pg-auth #asky'),
    wrap: read('#pg-auth .auth-wrap')
  };

  document.getElementById('piq-smoke-out').textContent = JSON.stringify(out);
})();
</script>
</body></html>`;
}

function escapeAttr(s) {
  return s.replace(/&/g, '&amp;').replace(/"/g, '&quot;');
}

function runHeadlessCheck(bin, shell, theme, w, h, lang = 'en') {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'piq-css-smoke-'));
  try {
    const innerHtml = buildSmokeHtml(shell, theme, w, lang);
    // Host inside an exact w x h same-origin srcdoc iframe so narrow mobile viewports (e.g. 360x740)
    // render with true window.innerWidth === w even on Windows Edge where OS min-window-width > 360px.
    const hostHtml = `<!doctype html>
<html><head><meta charset="utf-8"><style>html,body{margin:0;padding:0;}</style></head>
<body>
<iframe id="piq-frame" style="border:0;display:block;width:${w}px;height:${h}px" srcdoc="${escapeAttr(innerHtml)}"></iframe>
<pre id="piq-smoke-out"></pre>
<script>
window.addEventListener('load', () => {
  const f = document.getElementById('piq-frame');
  const innerOut = f && f.contentDocument && f.contentDocument.getElementById('piq-smoke-out');
  document.getElementById('piq-smoke-out').textContent = innerOut ? innerOut.textContent : '';
});
</script>
</body></html>`;
    const htmlPath = path.join(tmpDir, `${shell ? 'desk' : 'mob'}_${theme}_${lang}.html`);
    fs.writeFileSync(htmlPath, hostHtml, 'utf8');
    const hostW = Math.max(w, 600);
    const hostH = Math.max(h, 800);
    const dom = execFileSync(
      bin,
      [
        '--headless=new',
        '--no-sandbox',
        '--disable-gpu',
        '--disable-dev-shm-usage',
        `--window-size=${hostW},${hostH}`,
        '--dump-dom',
        'file:///' + htmlPath.replace(/\\/g, '/')
      ],
      { encoding: 'utf8', maxBuffer: 20 * 1024 * 1024 }
    );
    const m = dom.match(/<pre id="piq-smoke-out">([\s\S]*?)<\/pre>/);
    assert.ok(m && m[1].trim().length > 0, 'Headless Chromium did not emit #piq-smoke-out');
    return JSON.parse(unescapeHtml(m[1]));
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

test('CSS layout smoke: flattened stylesheets parse & lay out Insights/Auth/Today/Cal/Hist/You/Journal in Chromium', t => {
  const bin = findChromiumExecutable();
  if (!bin) {
    if (shouldFailOnMissingChromium()) {
      assert.fail(
        'Chromium/Edge executable is required for CSS layout smoke (CI/strict mode forbids silent skip; set PIQ_CHROMIUM_PATH or PIQ_CHROMIUM_BIN).'
      );
    }
    t.skip('No local Edge/Chromium executable found (PIQ_ALLOW_MISSING_CHROMIUM=1 opt-out active).');
    return;
  }

  for (const cfg of [
    { name: 'mobile_dark_en', shell: false, theme: 'astral_night', w: 411, h: 914, lang: 'en' },
    { name: 'mobile_light_es_360', shell: false, theme: 'astral_day', w: 360, h: 740, lang: 'es' },
    { name: 'desktop_dark_zh', shell: true, theme: 'astral_night', w: 1280, h: 800, lang: 'zh-CN' }
  ]) {
    const res = runHeadlessCheck(bin, cfg.shell, cfg.theme, cfg.w, cfg.h, cfg.lang);

    // Every stylesheet must parse into real CSSOM rules (insights.css flat => >300 top-level rules).
    assert.ok(res.parsedSheets['insights.css'] >= 300, `${cfg.name}: insights.css rule count unexpectedly low (${res.parsedSheets['insights.css']})`);
    for (const [file, count] of Object.entries(res.parsedSheets)) {
      assert.ok(count > 0, `${cfg.name}: ${file} parsed ${count} rules`);
    }

    // Insights anti-regression layout invariants (Bug 2)
    const ins = res.pages.ins;
    assert.equal(ins.sky.position, 'fixed', `${cfg.name}: #pg-ins #sky must be fixed`);
    assert.equal(ins.header.display, 'flex', `${cfg.name}: #pg-ins header must be flex`);
    assert.ok(ins.header.height >= 50 && ins.header.height <= 70, `${cfg.name}: #pg-ins header height=${ins.header.height}`);
    assert.equal(ins.brandSmall.display, 'block', `${cfg.name}: #pg-ins .brand small must be block`);
    assert.equal(ins.big.position, 'absolute', `${cfg.name}: #pg-ins #big must be absolute`);
    assert.ok(ins.big.fontSize >= 150, `${cfg.name}: #pg-ins #big fontSize=${ins.big.fontSize} (must be giant numeral)`);
    assert.equal(ins.nd.backgroundColor, 'rgba(0, 0, 0, 0)', `${cfg.name}: #pg-ins .nd must be transparent, not UA button`);
    assert.equal(ins.nd.borderTopWidth, 0, `${cfg.name}: #pg-ins .nd must have 0 border`);
    assert.equal(ins.basePath.fill, 'none', `${cfg.name}: #pg-ins #p0 must have fill:none`);
    assert.equal(ins.cw.height, 330, `${cfg.name}: #pg-ins #cw must be 330px tall`);
    assert.equal(ins.chart.position, 'absolute', `${cfg.name}: #pg-ins #chart must be absolute`);
    assert.ok(ins.chart.width > 0 && ins.chart.width <= cfg.w, `${cfg.name}: #pg-ins #chart width=${ins.chart.width} overflows viewport ${cfg.w}`);

    // Parity invariants for sibling pages
    for (const p of ['today', 'cal', 'hist', 'you']) {
      assert.equal(res.pages[p].sky.position, 'fixed', `${cfg.name}: #pg-${p} #sky must be fixed`);
      assert.equal(res.pages[p].header.display, 'flex', `${cfg.name}: #pg-${p} header must be flex`);
    }
    assert.equal(res.pages.auth.asky.position, 'absolute', `${cfg.name}: #pg-auth #asky must be absolute`);

    // VMW-006 / VMA-008: 360x740 Spanish Calendar zero horizontal overflow + #ql single-line nowrap
    if (cfg.name === 'mobile_light_es_360') {
      const cal = res.pages.cal;
      assert.ok(cal.pgSW <= 360, `360x740 es Calendar overflowed horizontally: pgSW=${cal.pgSW} (> 360)`);
      assert.equal(cal.ql.whiteSpace, 'nowrap', '360x740 es Calendar #ql must have white-space: nowrap');
      assert.ok(cal.ql.rectH <= 54, `360x740 es Calendar #ql wrapped onto multiple lines: height=${cal.ql.rectH}`);
      assert.ok(cal.ql.rectRight <= 360.5, `360x740 es Calendar #ql clipped past right viewport edge: right=${cal.ql.rectRight}`);
    }

    // VMW-007: 1280x800 desktop zh-CN Journal h1 font-weight must be 400 (anti-hairline/synthetic-bold)
    if (cfg.name === 'desktop_dark_zh') {
      assert.equal(
        res.pages.journal.h1.fontWeight,
        '400',
        `desktop zh-CN body.piq-shell:lang(zh) #pg-journal h1 font-weight must be '400', got '${res.pages.journal.h1.fontWeight}'`
      );
    }
  }
});
