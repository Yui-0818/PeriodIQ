/* ===== bridge.js =====
 * Unified in-process JSON-RPC client for PeriodIQ v4.
 * Zero HTTP ports, zero browser storage, zero external links.
 * Supports Android window.PIQBridge.postMessage and Windows window.chrome.webview.postMessage.
 */
const PIQCore = (function () {
  'use strict';

  const DEFAULT_TIMEOUT_MS = 30000;
  let reqSeq = 0;
  const pending = new Map();
  const pendingTimers = new Map();
  const listeners = new Map();

  // One-shot capture & immediate deletion of host-injected bridge token (SEAM3-001).
  let bridgeToken = '';
  try {
    if (typeof window !== 'undefined' && window) {
      if (typeof window.__piqBridgeToken === 'string' && window.__piqBridgeToken) {
        bridgeToken = window.__piqBridgeToken;
      }
      try {
        delete window.__piqBridgeToken;
      } catch (_) {
        try {
          window.__piqBridgeToken = undefined;
        } catch (__) {}
      }
    }
  } catch (_) {}

  function makeLoadPrefix() {
    try {
      if (typeof crypto !== 'undefined' && crypto && typeof crypto.getRandomValues === 'function') {
        const bytes = new Uint8Array(4);
        crypto.getRandomValues(bytes);
        let hex = '';
        for (let i = 0; i < bytes.length; i++) {
          hex += bytes[i].toString(16).padStart(2, '0');
        }
        return hex;
      }
    } catch (_) {}
    return Math.floor(Math.random() * 0x100000000)
      .toString(16)
      .padStart(8, '0');
  }
  const loadPrefix = makeLoadPrefix();

  function getTransport() {
    try {
      if (window.PIQBridge && typeof window.PIQBridge.postMessage === 'function') {
        return {
          kind: 'android',
          post: function (jsonStr) {
            window.PIQBridge.postMessage(jsonStr);
          }
        };
      }
    } catch (_) {}
    try {
      if (
        window.chrome &&
        window.chrome.webview &&
        typeof window.chrome.webview.postMessage === 'function'
      ) {
        return {
          kind: 'windows',
          post: function (jsonStr) {
            window.chrome.webview.postMessage(jsonStr);
          }
        };
      }
    } catch (_) {}
    return null;
  }

  function bridgeError(code, message, field, details) {
    const err = { code: code, message: message };
    if (typeof field === 'string' && field) err.field = field;
    if (details !== undefined) err.details = details;
    return { ok: false, error: err };
  }

  function parseIncoming(raw) {
    if (typeof raw === 'string') {
      if (!raw) return null;
      return JSON.parse(raw);
    }
    if (raw && typeof raw === 'object' && !Array.isArray(raw)) {
      return raw;
    }
    return null;
  }

  function invoke(method, params, opts) {
    try {
      if (typeof method !== 'string' || !method.trim()) {
        return Promise.resolve(
          bridgeError('BAD_REQUEST', 'Method must be a non-empty string.', 'method')
        );
      }
      const safeParams = params === undefined || params === null ? {} : params;
      if (typeof safeParams !== 'object' || Array.isArray(safeParams)) {
        return Promise.resolve(
          bridgeError('BAD_REQUEST', 'Params must be a JSON object.', 'params')
        );
      }

      const transport = getTransport();
      if (!transport) {
        return Promise.resolve(
          bridgeError('BRIDGE_UNAVAILABLE', 'Native bridge unavailable.')
        );
      }

      const id = 'req_' + loadPrefix + '_' + (++reqSeq);
      const envelope = {
        id: id,
        method: method.trim(),
        params: safeParams
      };
      if (bridgeToken) {
        envelope.bridgeToken = bridgeToken;
      }

      let jsonStr;
      try {
        jsonStr = JSON.stringify(envelope);
      } catch (e) {
        return Promise.resolve(
          bridgeError(
            'BAD_REQUEST',
            e && e.message ? e.message : 'Unable to serialize request.'
          )
        );
      }

      const timeoutMs =
        opts &&
        typeof opts === 'object' &&
        typeof opts.timeoutMs === 'number' &&
        opts.timeoutMs >= 0 &&
        isFinite(opts.timeoutMs)
          ? opts.timeoutMs
          : DEFAULT_TIMEOUT_MS;

      return new Promise(function (resolve) {
        pending.set(id, resolve);
        if (timeoutMs > 0) {
          const timer = setTimeout(function () {
            pendingTimers.delete(id);
            const pendingResolve = pending.get(id);
            if (!pendingResolve) return;
            pending.delete(id);
            pendingResolve(
              bridgeError('BRIDGE_UNAVAILABLE', 'Native bridge request timed out.')
            );
          }, timeoutMs);
          pendingTimers.set(id, timer);
        }
        try {
          transport.post(jsonStr);
        } catch (e) {
          const timer = pendingTimers.get(id);
          if (timer !== undefined) {
            clearTimeout(timer);
            pendingTimers.delete(id);
          }
          pending.delete(id);
          resolve(
            bridgeError(
              'BRIDGE_UNAVAILABLE',
              e && e.message ? e.message : 'Native bridge postMessage failed.'
            )
          );
        }
      });
    } catch (e) {
      return Promise.resolve(
        bridgeError(
          'INTERNAL_ERROR',
          e && e.message ? e.message : 'Unexpected bridge invocation error.'
        )
      );
    }
  }

  function onEvent(eventName, fn) {
    if (typeof eventName !== 'string' || !eventName || typeof fn !== 'function') {
      return function () {};
    }
    let set = listeners.get(eventName);
    if (!set) {
      set = new Set();
      listeners.set(eventName, set);
    }
    set.add(fn);
    return function unsubscribe() {
      const cur = listeners.get(eventName);
      if (!cur) return;
      cur.delete(fn);
      if (cur.size === 0) listeners.delete(eventName);
    };
  }

  function __onNativeResponse(rawJson) {
    let msg;
    try {
      msg = parseIncoming(rawJson);
    } catch (_) {
      return;
    }
    if (!msg || typeof msg.id !== 'string' || !msg.id) return;
    const timer = pendingTimers.get(msg.id);
    if (timer !== undefined) {
      clearTimeout(timer);
      pendingTimers.delete(msg.id);
    }
    const resolve = pending.get(msg.id);
    if (!resolve) return;
    pending.delete(msg.id);
    if (msg.ok === true) {
      resolve({ ok: true, result: msg.result });
      return;
    }
    const err = msg.error && typeof msg.error === 'object' ? msg.error : {};
    resolve(
      bridgeError(
        typeof err.code === 'string' && err.code ? err.code : 'INTERNAL_ERROR',
        typeof err.message === 'string' && err.message ? err.message : 'Bridge request failed.',
        err.field,
        err.details
      )
    );
  }

  function __onNativeEvent(rawJson) {
    let msg;
    try {
      msg = parseIncoming(rawJson);
    } catch (_) {
      return;
    }
    if (!msg || typeof msg.event !== 'string' || !msg.event) return;
    const set = listeners.get(msg.event);
    if (!set || set.size === 0) return;
    const payload = msg.payload && typeof msg.payload === 'object' ? msg.payload : {};
    const snapshot = Array.from(set);
    for (let i = 0; i < snapshot.length; i++) {
      try {
        snapshot[i](payload);
      } catch (_) {
        // Isolate listener failures so critical handlers (e.g. vault:locked) never drop.
      }
    }
  }

  const client = {
    invoke: invoke,
    onEvent: onEvent,
    __onNativeResponse: __onNativeResponse,
    __onNativeEvent: __onNativeEvent,
    hasTransport: function () {
      return !!getTransport();
    }
  };

  if (typeof window !== 'undefined' && window) {
    window.PIQCore = client;
  }
  if (typeof globalThis !== 'undefined' && globalThis) {
    globalThis.PIQCore = client;
  }
  if (typeof core !== 'undefined' && core && typeof core === 'object') {
    core.bridge = client;
  }

  return client;
})();
