/* ===== boot.js =====
 * Externalized cold-start boot theme & locale initializer (CSP script-src 'self').
 * Reads host-injected window.__piqBootPrefs synchronously before first paint (zero browser storage).
 */
(function () {
  try {
    var p = window.__piqBootPrefs || {};
    var m = p.themeId || window.__piqThemeMode || 'astral_night';
    if (m === 'dark') m = 'astral_night';
    if (m === 'light') m = 'astral_day';
    var sys =
      typeof p.systemDark === 'boolean'
        ? p.systemDark
        : typeof window.__piqSystemDark === 'boolean'
          ? window.__piqSystemDark
          : window.matchMedia
            ? window.matchMedia('(prefers-color-scheme:dark)').matches
            : true;
    var dark = m === 'astral_night' || (m === 'system' && sys);
    document.documentElement.setAttribute('data-theme', dark ? 'astral_night' : 'astral_day');
    var l = p.locale || window.__piqLang || '';
    var OK = ['zh-CN', 'en', 'es'];
    if (OK.indexOf(l) < 0) {
      l = '';
      var ls = [];
      try {
        ls =
          navigator.languages && navigator.languages.length
            ? navigator.languages
            : [navigator.language || ''];
      } catch (_) {}
      for (var i = 0; i < ls.length; i++) {
        var s = String(ls[i] || '').toLowerCase();
        if (s.indexOf('zh') === 0) {
          l = 'zh-CN';
          break;
        }
        if (s.indexOf('es') === 0) {
          l = 'es';
          break;
        }
      }
    }
    document.documentElement.lang = l || 'en';
  } catch (_) {}
})();
