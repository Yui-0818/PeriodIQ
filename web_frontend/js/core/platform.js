/* ===== platform.js =====
 * Platform capability detection and cached app.info capabilities.
 * Reads app.info (versionName, platform, supportsCustomChrome, supportsTray,
 * supportsNativePicker, supportsNativeShare, supportsReminders, supportsTiltSensor).
 */
(function () {
  'use strict';

  const DEFAULT_INFO = {
    versionName: '',
    platform: '',
    supportsCustomChrome: false,
    supportsTray: false,
    supportsNativePicker: false,
    supportsNativeShare: false,
    supportsReminders: false,
    supportsTiltSensor: false,
    supportsPpg: false
  };

  let cachedInfo = Object.assign({}, DEFAULT_INFO);
  let loaded = false;

  const P = (core.platform = {});

  P.kind = function () {
    if (cachedInfo.platform === 'android') return 'android';
    if (cachedInfo.platform === 'windows') return 'win';
    if (document.documentElement.classList.contains('piq-android')) return 'android';
    try {
      if (window.PIQBridge && typeof window.PIQBridge.postMessage === 'function') return 'android';
    } catch (_) {}
    try {
      if (window.chrome && window.chrome.webview) return 'win';
    } catch (_) {}
    return 'web';
  };

  P.info = function () {
    return Object.assign({}, cachedInfo);
  };

  P.isLoaded = function () {
    return loaded;
  };

  P.has = function (capability) {
    return !!(capability && cachedInfo[capability]);
  };

  P.versionName = function () {
    return cachedInfo.versionName || '';
  };

  P.applyInfo = function (raw) {
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return P.info();
    cachedInfo = {
      versionName: typeof raw.versionName === 'string' ? raw.versionName : '',
      platform: typeof raw.platform === 'string' ? raw.platform : '',
      supportsCustomChrome: !!raw.supportsCustomChrome,
      supportsTray: !!raw.supportsTray,
      supportsNativePicker: !!raw.supportsNativePicker,
      supportsNativeShare: !!raw.supportsNativeShare,
      supportsReminders: !!raw.supportsReminders,
      supportsTiltSensor: !!raw.supportsTiltSensor,
      supportsPpg: !!raw.supportsPpg
    };
    loaded = true;
    if (core.api && typeof core.api === 'object') {
      core.api._version = cachedInfo.versionName;
    }
    return P.info();
  };

  P.refreshInfo = async function (opts) {
    if (typeof PIQCore === 'undefined' || !PIQCore || typeof PIQCore.invoke !== 'function') {
      return { ok: false, code: 'BRIDGE_UNAVAILABLE', data: P.info() };
    }
    const res = await PIQCore.invoke('app.info', {}, opts);
    if (res && res.ok && res.result) {
      return { ok: true, data: P.applyInfo(res.result) };
    }
    return {
      ok: false,
      code: res && res.error && res.error.code ? res.error.code : 'BRIDGE_UNAVAILABLE',
      data: P.info()
    };
  };

  P.hasNativeBridge = function () {
    try {
      if (window.PIQBridge && typeof window.PIQBridge.postMessage === 'function') return true;
    } catch (_) {}
    try {
      if (window.chrome && window.chrome.webview && typeof window.chrome.webview.postMessage === 'function') {
        return true;
      }
    } catch (_) {}
    return false;
  };

  P.hasExportBridge = function () {
    return !!cachedInfo.supportsNativePicker;
  };

  P.hasShellBridge = function () {
    try {
      return !!(window.chrome && window.chrome.webview && typeof window.chrome.webview.postMessage === 'function');
    } catch (_) {
      return false;
    }
  };

  P.windowControl = null;
  P.settingsBridge = null;
  P.exportBridge = null;
})();
