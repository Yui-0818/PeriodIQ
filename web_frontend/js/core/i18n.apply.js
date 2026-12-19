/* ===== i18n.apply.js =====
 * Declarative DOM i18n applier for data-i18n, data-i18n-html, and data-i18n-attr.
 * Syncs <html lang> and reapplies on every 'lang' event.
 */
(function () {
  'use strict';

  const I = core.i18n;

  function applyAttr(el, spec) {
    const pairs = String(spec).split(';');
    for (let i = 0; i < pairs.length; i++) {
      const pair = pairs[i].trim();
      if (!pair) continue;
      const cut = pair.indexOf(':');
      if (cut < 1) continue;
      const attr = pair.slice(0, cut).trim();
      const key = pair.slice(cut + 1).trim();
      if (!attr || !key || !I.has(key)) continue;
      el.setAttribute(attr, I.t(key));
    }
  }

  I.applyDom = function (scope) {
    let root;
    try {
      root = scope && scope.querySelectorAll ? scope : document;
    } catch (_) {
      root = document;
    }
    let els;
    try {
      els = root.querySelectorAll('[data-i18n]');
    } catch (_) {
      return;
    }
    for (let i = 0; i < els.length; i++) {
      const key = els[i].getAttribute('data-i18n');
      if (key && I.has(key)) els[i].textContent = I.t(key);
    }
    try {
      els = root.querySelectorAll('[data-i18n-html]');
    } catch (_) {
      return;
    }
    for (let i = 0; i < els.length; i++) {
      const hkey = els[i].getAttribute('data-i18n-html');
      if (hkey && I.has(hkey)) els[i].innerHTML = I.t(hkey);
    }
    try {
      els = root.querySelectorAll('[data-i18n-attr]');
    } catch (_) {
      return;
    }
    for (let i = 0; i < els.length; i++) {
      const spec = els[i].getAttribute('data-i18n-attr');
      if (spec) applyAttr(els[i], spec);
    }
  };

  function syncHtmlLang() {
    try {
      document.documentElement.lang = I.locale();
    } catch (_) {}
  }

  function boot() {
    syncHtmlLang();
    I.applyDom(document);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot, { once: true });
  } else {
    boot();
  }

  try {
    core.on('lang', function () {
      syncHtmlLang();
      I.applyDom(document);
    });
  } catch (_) {}
})();
