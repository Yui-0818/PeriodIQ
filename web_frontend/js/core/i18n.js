/* ===== i18n.js =====
 * PeriodIQ v4 trilingual i18n runtime (zh-CN / en / es).
 * Zero browser storage, zero cookies.
 * Persists explicit locale choices via PIQCore.invoke('prefs.setUi', { localeCode }).
 */
(function () {
  'use strict';

  const I = (core.i18n = {});
  const SUPPORTED = ['zh-CN', 'en', 'es'];
  let _locale = null;

  function dictFor(code) {
    if (code === 'zh-CN') return typeof I18N_ZH_CN !== 'undefined' ? I18N_ZH_CN : null;
    if (code === 'en') return typeof I18N_EN !== 'undefined' ? I18N_EN : null;
    if (code === 'es') return typeof I18N_ES !== 'undefined' ? I18N_ES : null;
    return null;
  }

  function defaultLocale() {
    let langs = [];
    try {
      if (navigator.languages && navigator.languages.length) langs = navigator.languages;
      else if (navigator.language) langs = [navigator.language];
    } catch (_) {}
    for (let i = 0; i < langs.length; i++) {
      const l = String(langs[i] || '').toLowerCase();
      if (l.indexOf('zh') === 0) return 'zh-CN';
      if (l.indexOf('es') === 0) return 'es';
    }
    return 'en';
  }

  function bootLocale() {
    try {
      if (
        window.__piqBootPrefs &&
        typeof window.__piqBootPrefs.locale === 'string' &&
        SUPPORTED.indexOf(window.__piqBootPrefs.locale) >= 0
      ) {
        return window.__piqBootPrefs.locale;
      }
    } catch (_) {}
    try {
      if (typeof window.__piqLang === 'string' && SUPPORTED.indexOf(window.__piqLang) >= 0) {
        return window.__piqLang;
      }
    } catch (_) {}
    return null;
  }

  function hit(key) {
    const chain = [I.locale(), 'en', 'zh-CN'];
    for (let i = 0; i < chain.length; i++) {
      const d = dictFor(chain[i]);
      if (d && Object.prototype.hasOwnProperty.call(d, key)) return d[key];
    }
    return null;
  }

  function fill(s, vars) {
    if (!vars || typeof s !== 'string') return s;
    return s.replace(/\{([A-Za-z0-9_.-]+)\}/g, function (m, k) {
      return Object.prototype.hasOwnProperty.call(vars, k) ? String(vars[k]) : m;
    });
  }

  I.locale = function () {
    if (_locale && SUPPORTED.indexOf(_locale) >= 0) return _locale;
    const boot = bootLocale();
    if (boot) return boot;
    return defaultLocale();
  };

  I.setLocale = function (code, opts) {
    const valid = SUPPORTED.indexOf(code) >= 0;
    const final = valid ? code : defaultLocale();
    _locale = final;
    try {
      window.__piqLang = final;
    } catch (_) {}
    try {
      if (window.__piqBootPrefs && typeof window.__piqBootPrefs === 'object') {
        window.__piqBootPrefs.locale = final;
      }
    } catch (_) {}
    document.documentElement.lang = final;

    const shouldPersist = valid && (!opts || opts.persist !== false);
    if (
      shouldPersist &&
      typeof PIQCore !== 'undefined' &&
      PIQCore &&
      typeof PIQCore.invoke === 'function'
    ) {
      PIQCore.invoke('prefs.setUi', { localeCode: final });
    }

    core.emit('lang', { locale: final });
    return final;
  };

  // Non-persisting resolved system locale sync for cold boots (RTD-001 / SEAM5-003).
  I.syncResolvedLocale = function (code) {
    if (SUPPORTED.indexOf(code) < 0) return I.locale();
    _locale = code;
    try {
      window.__piqLang = code;
    } catch (_) {}
    try {
      if (typeof document !== 'undefined' && document.documentElement) {
        document.documentElement.lang = code;
      }
    } catch (_) {}
    if (typeof I.applyDom === 'function') {
      try {
        I.applyDom(document);
      } catch (_) {}
    }
    try {
      core.emit('lang', { locale: code });
    } catch (_) {}
    return code;
  };

  I.t = function (key, vars) {
    if (typeof key !== 'string') return key;
    const s = hit(key);
    return s === null ? key : fill(s, vars);
  };

  I.has = function (key) {
    if (typeof key !== 'string') return false;
    return hit(key) !== null;
  };

  I.errorText = function (code) {
    if (typeof code !== 'string' || !code) return null;
    const key = 'error.' + code;
    const s = I.t(key);
    return s === key ? null : s;
  };

  I.plural = function (n, base) {
    return base + '.' + new Intl.PluralRules(I.locale()).select(n);
  };

  I.date = function (dayNumber, opts) {
    return new Intl.DateTimeFormat(
      'en',
      Object.assign({ timeZone: 'UTC' }, opts || {})
    ).format(new Date(dayNumber * 864e5));
  };

  I.number = function (n, opts) {
    return new Intl.NumberFormat(I.locale(), opts).format(n);
  };

  I.SUPPORTED = SUPPORTED;
})();
