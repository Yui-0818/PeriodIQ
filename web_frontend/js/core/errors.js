/* ===== errors.js =====
 * PeriodIQ v4 error adapter: 1:1 mapping for all 22 BridgeErrorCode values plus BRIDGE_UNAVAILABLE.
 * core.i18n.errorText takes priority when loaded; ERROR_TEXT provides the English fallback.
 */
(function () {
  'use strict';

  const ERROR_TEXT = {
    BAD_REQUEST: 'The request payload is invalid. Please try again.',
    UNAUTHORIZED: 'Your vault is locked. Unlock it to continue.',
    METHOD_NOT_FOUND: 'This action is unavailable in the current kernel.',
    INTERNAL_ERROR: 'An internal error occurred in the local vault kernel.',
    FILE_IO_FAILED: 'Could not read or write the selected file.',
    PERMISSION_DENIED: 'Permission was denied on this device.',
    WRONG_PASSPHRASE: 'Incorrect passphrase. Please try again.',
    INVALID_PASSPHRASE: 'Use 6 to 128 characters, not all the same.',
    RISK_ACK_REQUIRED: 'Type the full risk acknowledgement phrase before enabling no-passphrase view.',
    VAULT_LOCKED: 'Your vault is locked. Unlock it to continue.',
    VAULT_ALREADY_INITIALIZED: 'A local vault is already initialized on this device.',
    JOURNAL_READONLY: 'Past dates are read-only and their journal entries cannot be edited.',
    DAILY_WINDOW: 'Daily details can only be recorded for today or yesterday.',
    NOT_PERIOD_DAY: 'This day is not inside a period, so daily details cannot be added.',
    INVALID_DAILY: 'Daily details are out of valid range. Check the values and try again.',
    IMPORT_TOO_LARGE: 'This backup exceeds the 8 MiB import limit on this device.',
    EMPTY_IMPORT: 'This file contains no cycle records and cannot be imported.',
    INVALID_IMPORT: 'This file is not a valid PeriodIQ backup.',
    DATA_ANOMALY: 'Unusual records were detected in the file. Nothing was written.',
    VALIDATION_ERROR: 'The entered values are invalid. Please check and try again.',
    CORRUPTION_RECOVERED: 'A corrupted storage file was quarantined and recovered automatically.',
    LEGACY_MIGRATION_FAILED: 'Legacy data migration verification failed. Your original file is untouched.',
    BRIDGE_UNAVAILABLE: 'The local native bridge is unavailable right now.'
  };

  const CODES = Object.freeze(Object.keys(ERROR_TEXT));
  const GENERIC = ERROR_TEXT.INTERNAL_ERROR;

  function text(code) {
    try {
      if (core.i18n && typeof core.i18n.errorText === 'function') {
        const localized = core.i18n.errorText(code);
        if (localized) return localized;
      }
    } catch (_) {}
    return typeof code === 'string' && Object.prototype.hasOwnProperty.call(ERROR_TEXT, code)
      ? ERROR_TEXT[code]
      : GENERIC;
  }

  function known(code) {
    if (typeof code !== 'string' || !code) return false;
    try {
      if (core.i18n && typeof core.i18n.errorText === 'function' && core.i18n.errorText(code)) {
        return true;
      }
    } catch (_) {}
    return Object.prototype.hasOwnProperty.call(ERROR_TEXT, code);
  }

  function statusForCode(code) {
    switch (code) {
      case 'UNAUTHORIZED':
      case 'VAULT_LOCKED':
      case 'WRONG_PASSPHRASE':
        return 401;
      case 'PERMISSION_DENIED':
        return 403;
      case 'METHOD_NOT_FOUND':
        return 404;
      case 'VALIDATION_ERROR':
      case 'INVALID_PASSPHRASE':
      case 'INVALID_DAILY':
        return 422;
      case 'INTERNAL_ERROR':
      case 'FILE_IO_FAILED':
      case 'CORRUPTION_RECOVERED':
      case 'LEGACY_MIGRATION_FAILED':
        return 500;
      case 'BRIDGE_UNAVAILABLE':
        return 503;
      default:
        return 400;
    }
  }

  function success(status, data) {
    return { ok: true, status: status || 200, data: data };
  }

  function fromBridge(errObj) {
    const err = errObj && typeof errObj === 'object' ? errObj : {};
    const code = typeof err.code === 'string' && err.code ? err.code : 'INTERNAL_ERROR';
    const detail = typeof err.message === 'string' && err.message ? err.message : '';
    const message = known(code) ? text(code) : text('INTERNAL_ERROR');
    const out = {
      ok: false,
      status: statusForCode(code),
      code: code,
      message: message
    };
    if (detail) out.detail = detail;
    if (typeof err.field === 'string' && err.field) out.field = err.field;
    if (code === 'DATA_ANOMALY' || Array.isArray(err.details)) {
      out.anomalies = Array.isArray(err.details) ? err.details : [];
    }
    return out;
  }

  function bridgeUnavailable() {
    return {
      ok: false,
      status: 503,
      code: 'BRIDGE_UNAVAILABLE',
      message: text('BRIDGE_UNAVAILABLE')
    };
  }

  function badResponse(status) {
    return {
      ok: false,
      status: status || 400,
      code: 'BAD_REQUEST',
      message: text('BAD_REQUEST')
    };
  }

  function notWired(what) {
    const out = {
      ok: false,
      status: 404,
      code: 'METHOD_NOT_FOUND',
      message: text('METHOD_NOT_FOUND')
    };
    if (typeof what === 'string' && what) out.detail = what;
    return out;
  }

  function invalidImport(message) {
    const out = {
      ok: false,
      status: 400,
      code: 'INVALID_IMPORT',
      message: text('INVALID_IMPORT')
    };
    if (typeof message === 'string' && message) out.detail = message;
    return out;
  }

  function internal(message) {
    const out = {
      ok: false,
      status: 500,
      code: 'INTERNAL_ERROR',
      message: text('INTERNAL_ERROR')
    };
    if (typeof message === 'string' && message) out.detail = message;
    return out;
  }

  core.errors = {
    CODES: CODES,
    text: text,
    known: known,
    success: success,
    fromBridge: fromBridge,
    bridgeUnavailable: bridgeUnavailable,
    badResponse: badResponse,
    notWired: notWired,
    invalidImport: invalidImport,
    internal: internal
  };
})();
