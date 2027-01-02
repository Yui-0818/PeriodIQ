/* ===== desktop.js =====
 * Desktop custom window chrome bridge via PIQCore.invoke('window.*') and
 * PIQCore.onEvent('window:maximizedChanged', ({ isMaximized }) => ...).
 */
(function () {
  'use strict';

  const TITLE = {
    'pg-today': 'shell.pageToday',
    'pg-cal': 'shell.pageCal',
    'pg-hist': 'shell.pageHist',
    'pg-ins': 'shell.pageIns',
    'pg-you': 'shell.pageYou',
    'pg-journal': 'shell.pageJournal'
  };

  const MAX_SVG =
    '<svg viewBox="0 0 24 24" focusable="false"><rect x="6.5" y="6.5" width="11" height="11" rx="1.2"/></svg>';
  const RESTORE_SVG =
    '<svg viewBox="0 0 24 24" focusable="false"><path d="M8.5 8.5V6.5a1 1 0 0 1 1-1h8a1 1 0 0 1 1 1v8a1 1 0 0 1-1 1h-2M6.5 8.5h8a1 1 0 0 1 1 1v8a1 1 0 0 1-1 1h-8a1 1 0 0 1-1-1v-8a1 1 0 0 1 1-1z"/></svg>';

  let ready = false,
    bar = null,
    authEl = null,
    moApp = null,
    moAuth = null,
    maximized = false;

  function invokeWindow(method, params) {
    if (typeof PIQCore === 'undefined' || !PIQCore || typeof PIQCore.invoke !== 'function') {
      return Promise.resolve({ ok: false });
    }
    return PIQCore.invoke(method, params || {});
  }

  function tKey(key, fallback) {
    try {
      if (typeof core !== 'undefined' && core.i18n && typeof core.i18n.t === 'function') {
        const s = core.i18n.t(key);
        if (s && s !== key) return s;
      }
    } catch (_) {}
    return fallback;
  }

  function title() {
    if (!bar) return;
    let label = '';
    if (document.querySelector('#pg-auth.x-on')) {
      label = tKey('shell.access', 'Access');
    } else {
      const cur = document.querySelector('.page.entering') || document.querySelector('.page.cur');
      label = cur && TITLE[cur.id] ? tKey(TITLE[cur.id], 'PeriodIQ') : 'PeriodIQ';
    }
    const p = bar.querySelector('#titlebar-page');
    if (p && p.textContent !== label) p.textContent = label;
  }

  function syncMaxBtn(isMax) {
    maximized = !!isMax;
    if (!bar) return;
    const btn = bar.querySelector('[data-win="toggle"]');
    if (!btn) return;
    const key = maximized ? 'shell.restore' : 'shell.maximize';
    const label = tKey(key, maximized ? 'Restore' : 'Maximize');
    btn.setAttribute('data-i18n-attr', 'aria-label:' + key + ';title:' + key);
    btn.setAttribute('aria-label', label);
    btn.setAttribute('title', label);
    btn.innerHTML = maximized ? RESTORE_SVG : MAX_SVG;
  }

  function html() {
    bar.innerHTML =
      '<div class="titlebar-drag" data-win-drag>' +
      '<span class="titlebar-mark" aria-hidden="true"><svg viewBox="0 0 24 24" focusable="false"><path d="M12 2.5 14.2 9.8 21.5 12l-7.3 2.2L12 21.5 9.8 14.2 2.5 12l7.3-2.2Z" fill="currentColor"/></svg></span>' +
      '<b class="titlebar-product">PeriodIQ</b>' +
      '<span class="titlebar-sep" aria-hidden="true"></span>' +
      '<span class="titlebar-page" id="titlebar-page">Today</span>' +
      '</div>' +
      '<div class="titlebar-actions">' +
      '<button class="titlebar-btn" type="button" data-win="minimize" data-i18n-attr="aria-label:shell.minimize;title:shell.minimize" aria-label="Minimize" title="Minimize"><svg viewBox="0 0 24 24" focusable="false"><path d="M6 12h12"/></svg></button>' +
      '<button class="titlebar-btn" type="button" data-win="toggle" data-i18n-attr="aria-label:shell.maximize;title:shell.maximize" aria-label="Maximize" title="Maximize">' +
      MAX_SVG +
      '</button>' +
      '<button class="titlebar-btn titlebar-close" type="button" data-win="close" data-i18n-attr="aria-label:shell.close;title:shell.close" aria-label="Close" title="Close"><svg viewBox="0 0 24 24" focusable="false"><path d="M7 7l10 10M17 7 7 17"/></svg></button>' +
      '</div>';
    try {
      if (typeof core !== 'undefined' && core.i18n) core.i18n.applyDom(bar);
    } catch (_) {}
  }

  function bind() {
    const drag = bar.querySelector('.titlebar-drag');
    if (drag) {
      drag.addEventListener('mousedown', function (e) {
        if (e.button !== 0 || e.detail >= 2 || (e.target.closest && e.target.closest('button'))) return;
        e.preventDefault();
        try {
          window.getSelection().removeAllRanges();
        } catch (_) {}
        invokeWindow('window.startDragging');
      });
      drag.addEventListener('dblclick', function (e) {
        if (e.target.closest && e.target.closest('button')) return;
        e.preventDefault();
        invokeWindow('window.toggleMaximize').then(function (r) {
          if (r && r.ok && r.result && typeof r.result.isMaximized === 'boolean') {
            syncMaxBtn(r.result.isMaximized);
          }
        });
      });
    }
    bar.addEventListener('click', function (e) {
      const b = e.target.closest && e.target.closest('[data-win]');
      if (!b) return;
      const k = b.getAttribute('data-win');
      if (k === 'minimize') {
        invokeWindow('window.minimize');
      } else if (k === 'toggle') {
        invokeWindow('window.toggleMaximize').then(function (r) {
          if (r && r.ok && r.result && typeof r.result.isMaximized === 'boolean') {
            syncMaxBtn(r.result.isMaximized);
          }
        });
      } else if (k === 'close') {
        invokeWindow('window.close');
      }
    });
  }

  function enable() {
    if (ready || !document.body.classList.contains('piq-shell')) return;
    bar = document.getElementById('app-titlebar');
    if (!bar) return;
    ready = true;
    if (!bar.children.length) html();
    bar.setAttribute('aria-hidden', 'false');
    bind();

    const app = document.getElementById('app');
    if (app) {
      moApp = new MutationObserver(title);
      const pageNodes = app.querySelectorAll(':scope > .page');
      if (pageNodes.length) {
        for (let i = 0; i < pageNodes.length; i++) {
          moApp.observe(pageNodes[i], { attributes: true, attributeFilter: ['class'] });
        }
      } else {
        moApp.observe(app, { attributes: true, attributeFilter: ['class'] });
      }
    }
    authEl = document.getElementById('pg-auth');
    if (authEl) {
      moAuth = new MutationObserver(title);
      moAuth.observe(authEl, { attributes: true, attributeFilter: ['class'] });
    }

    if (typeof PIQCore !== 'undefined' && PIQCore && typeof PIQCore.onEvent === 'function') {
      PIQCore.onEvent('window:maximizedChanged', function (payload) {
        if (payload && typeof payload.isMaximized === 'boolean') {
          syncMaxBtn(payload.isMaximized);
        }
      });
    }

    invokeWindow('window.isMaximized').then(function (r) {
      if (r && r.ok && r.result && typeof r.result.isMaximized === 'boolean') {
        syncMaxBtn(r.result.isMaximized);
      }
    });

    try {
      if (typeof core !== 'undefined' && core.on) {
        core.on('lang', function () {
          try {
            core.i18n.applyDom(bar);
          } catch (_) {}
          title();
          syncMaxBtn(maximized);
        });
      }
    } catch (_) {}

    title();
  }

  function check() {
    if (document.body && document.body.classList.contains('piq-shell')) enable();
  }

  function startWatch() {
    check();
    new MutationObserver(check).observe(document.documentElement, {
      attributes: true,
      attributeFilter: ['class']
    });
    if (document.body) {
      new MutationObserver(check).observe(document.body, {
        attributes: true,
        attributeFilter: ['class']
      });
    }
  }

  if (document.body) {
    startWatch();
  } else {
    document.addEventListener('DOMContentLoaded', startWatch, { once: true });
  }
})();
