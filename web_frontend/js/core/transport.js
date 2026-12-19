/* ===== transport.js =====
 * Pure in-process PIQCore JSON-RPC transport for PeriodIQ v4.
 * Zero browser storage, zero remote URLs, zero mock providers.
 */
const A = core.api;
const E = core.errors;

const safe = function safe(fn) {
  try {
    return Promise.resolve(fn());
  } catch (e) {
    return Promise.resolve(E.internal(e && e.message ? e.message : String(e)));
  }
};

const rpc = function rpc(method, params, opts) {
  return safe(function () {
    if (typeof PIQCore === 'undefined' || !PIQCore || typeof PIQCore.invoke !== 'function') {
      return E.bridgeUnavailable();
    }
    return PIQCore.invoke(method, params || {}, opts).then(function (res) {
      if (!res || typeof res !== 'object') return E.badResponse(0);
      if (res.ok) return E.success(200, res.result);
      return E.fromBridge(res.error);
    });
  });
};

A._mode = 'real';
A._transport = function () {
  if (typeof PIQCore !== 'undefined' && PIQCore && typeof PIQCore.hasTransport === 'function') {
    return PIQCore.hasTransport() ? 'bridge' : 'bridge-unavailable';
  }
  return 'bridge-unavailable';
};
