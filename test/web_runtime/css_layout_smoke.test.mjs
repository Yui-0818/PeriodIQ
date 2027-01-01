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
  const fromEnv = process.env.PIQ_CHROMIUM_BIN || process.env.CHROME_BIN || process.env.EDGE_BIN;
  if (fromEnv && fs.existsSync(fromEnv)) return fromEnv;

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

function buildSmokeHtml(shell, theme, viewportW) {
  const indexHtml = fs.readFileSync(path.join(WEB_ROOT, 'index.html'), 'utf8');
  const bodyMatch = indexHtml.match(/<body>([\s\S]*?)<!-- Load order:/);
  assert.ok(bodyMatch, 'Could not locate body markup in web_frontend/index.html');
  const styles = readAllCss();
  return `<!doctype html>
<html lang="en" data-theme="${theme}">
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
    return {
      display: cs.display,
      position: cs.position,
      width: parseFloat(cs.width) || 0,
      height: parseFloat(cs.height) || 0,
      fontSize: parseFloat(cs.fontSize) || 0,
      backgroundColor: cs.backgroundColor,
      borderTopWidth: parseFloat(cs.borderTopWidth) || 0,
      fill: cs.fill,
      gridTemplateColumns: cs.gridTemplateColumns,
      boxSizing: cs.boxSizing
    };
  };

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
  out.pages.cal = {
    sky: read('#pg-cal #sky'),
    header: read('#pg-cal header'),
    cal: read('#pg-cal #cal')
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

function runHeadlessCheck(bin, shell, theme, w, h) {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'piq-css-smoke-'));
  try {
    const htmlPath = path.join(tmpDir, `${shell ? 'desk' : 'mob'}_${theme}.html`);
    fs.writeFileSync(htmlPath, buildSmokeHtml(shell, theme, w), 'utf8');
    const dom = execFileSync(
      bin,
      [
        '--headless=new',
        '--no-sandbox',
        '--disable-gpu',
        '--disable-dev-shm-usage',
        `--window-size=${w},${h}`,
        '--dump-dom',
        'file:///' + htmlPath.replace(/\\/g, '/')
      ],
      { encoding: 'utf8', maxBuffer: 20 * 1024 * 1024 }
    );
    const m = dom.match(/<pre id="piq-smoke-out">([\s\S]*?)<\/pre>/);
    assert.ok(m, 'Headless Chromium did not emit #piq-smoke-out');
    return JSON.parse(unescapeHtml(m[1]));
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

test('CSS layout smoke: flattened stylesheets parse & lay out Insights/Auth/Today/Cal/Hist/You in Chromium', t => {
  const bin = findChromiumExecutable();
  if (!bin) {
    t.skip('No local Edge/Chromium executable found (set PIQ_CHROMIUM_BIN to enable).');
    return;
  }

  for (const cfg of [
    { name: 'mobile_dark', shell: false, theme: 'astral_night', w: 411, h: 914 },
    { name: 'desktop_dark', shell: true, theme: 'astral_night', w: 1280, h: 800 }
  ]) {
    const res = runHeadlessCheck(bin, cfg.shell, cfg.theme, cfg.w, cfg.h);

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
  }
});
