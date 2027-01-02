/* ===== api.domain.js =====
 * Full BridgeDispatcher domain bindings: vault.* (18), cycles.* (5), daily.* (4),
 * analysis.* (2), backup.* (8), prefs.* (5), window.* (6), app.* (1).
 */
const REAL_SETTINGS = {
  reminder_master: false,
  reminder_advance: false,
  reminder_on_day: false,
  reminder_overdue: false,
  reminder_days: 3,
  reminder_trio_hour: 9,
  reminder_fill_hour: 21,
  reminder_daily_fill: false
};

const DEFAULT_DEVICE_PREFS = {
  tiltParallaxEnabled: true,
  windowCloseAction: 'exit',
  cervicalMucusEnabled: false,
  ppgEnabled: false,
  lastTzOffsetMin: null,
  dismissedTzPromptCycleStart: null,
  reminders: {
    enabled: false,
    advanceEnabled: false,
    advanceDays: 3,
    onDayEnabled: false,
    overdueEnabled: false,
    dailyFillEnabled: false,
    cycleNotifyHour: 9,
    dailyFillHour: 21
  }
};

function cloneDeviceDefaults() {
  return {
    tiltParallaxEnabled: DEFAULT_DEVICE_PREFS.tiltParallaxEnabled,
    windowCloseAction: DEFAULT_DEVICE_PREFS.windowCloseAction,
    cervicalMucusEnabled: DEFAULT_DEVICE_PREFS.cervicalMucusEnabled,
    ppgEnabled: DEFAULT_DEVICE_PREFS.ppgEnabled,
    lastTzOffsetMin: DEFAULT_DEVICE_PREFS.lastTzOffsetMin,
    dismissedTzPromptCycleStart: DEFAULT_DEVICE_PREFS.dismissedTzPromptCycleStart,
    reminders: Object.assign({}, DEFAULT_DEVICE_PREFS.reminders)
  };
}

function deviceToLegacySettings(dp) {
  const r = dp && dp.reminders && typeof dp.reminders === 'object' ? dp.reminders : {};
  return {
    reminder_master: !!r.enabled,
    reminder_advance: !!r.advanceEnabled,
    reminder_on_day: !!r.onDayEnabled,
    reminder_overdue: !!r.overdueEnabled,
    reminder_days: typeof r.advanceDays === 'number' ? r.advanceDays : 3,
    reminder_trio_hour: typeof r.cycleNotifyHour === 'number' ? r.cycleNotifyHour : 9,
    reminder_fill_hour: typeof r.dailyFillHour === 'number' ? r.dailyFillHour : 21,
    reminder_daily_fill: !!r.dailyFillEnabled
  };
}

function applyDevicePrefs(dp) {
  if (!dp || typeof dp !== 'object') return cloneDeviceDefaults();
  const r = dp.reminders && typeof dp.reminders === 'object' ? dp.reminders : {};
  const next = {
    tiltParallaxEnabled:
      typeof dp.tiltParallaxEnabled === 'boolean'
        ? dp.tiltParallaxEnabled
        : A._devicePrefs.tiltParallaxEnabled,
    windowCloseAction:
      dp.windowCloseAction === 'tray' || dp.windowCloseAction === 'exit'
        ? dp.windowCloseAction
        : A._devicePrefs.windowCloseAction,
    cervicalMucusEnabled:
      typeof dp.cervicalMucusEnabled === 'boolean'
        ? dp.cervicalMucusEnabled
        : !!A._devicePrefs.cervicalMucusEnabled,
    ppgEnabled:
      typeof dp.ppgEnabled === 'boolean' ? dp.ppgEnabled : !!A._devicePrefs.ppgEnabled,
    lastTzOffsetMin:
      typeof dp.lastTzOffsetMin === 'number' && isFinite(dp.lastTzOffsetMin)
        ? Math.round(dp.lastTzOffsetMin)
        : dp.lastTzOffsetMin === null
          ? null
          : A._devicePrefs.lastTzOffsetMin,
    dismissedTzPromptCycleStart:
      typeof dp.dismissedTzPromptCycleStart === 'string'
        ? dp.dismissedTzPromptCycleStart
        : dp.dismissedTzPromptCycleStart === null
          ? null
          : A._devicePrefs.dismissedTzPromptCycleStart,
    reminders: {
      enabled: typeof r.enabled === 'boolean' ? r.enabled : A._devicePrefs.reminders.enabled,
      advanceEnabled:
        typeof r.advanceEnabled === 'boolean'
          ? r.advanceEnabled
          : A._devicePrefs.reminders.advanceEnabled,
      advanceDays:
        typeof r.advanceDays === 'number' ? r.advanceDays : A._devicePrefs.reminders.advanceDays,
      onDayEnabled:
        typeof r.onDayEnabled === 'boolean'
          ? r.onDayEnabled
          : A._devicePrefs.reminders.onDayEnabled,
      overdueEnabled:
        typeof r.overdueEnabled === 'boolean'
          ? r.overdueEnabled
          : A._devicePrefs.reminders.overdueEnabled,
      dailyFillEnabled:
        typeof r.dailyFillEnabled === 'boolean'
          ? r.dailyFillEnabled
          : A._devicePrefs.reminders.dailyFillEnabled,
      cycleNotifyHour:
        typeof r.cycleNotifyHour === 'number'
          ? r.cycleNotifyHour
          : A._devicePrefs.reminders.cycleNotifyHour,
      dailyFillHour:
        typeof r.dailyFillHour === 'number'
          ? r.dailyFillHour
          : A._devicePrefs.reminders.dailyFillHour
    }
  };
  A._devicePrefs = next;
  A._settings = deviceToLegacySettings(next);
  return next;
}

function legacyPatchToDevice(patch) {
  const p = patch && typeof patch === 'object' ? patch : {};
  const out = {};
  if (typeof p.tiltParallaxEnabled === 'boolean') out.tiltParallaxEnabled = p.tiltParallaxEnabled;
  if (p.windowCloseAction === 'exit' || p.windowCloseAction === 'tray') {
    out.windowCloseAction = p.windowCloseAction;
  }
  if (typeof p.cervicalMucusEnabled === 'boolean') {
    out.cervicalMucusEnabled = p.cervicalMucusEnabled;
  }
  if (typeof p.ppgEnabled === 'boolean') {
    out.ppgEnabled = p.ppgEnabled;
  }
  if (typeof p.lastTzOffsetMin === 'number' && isFinite(p.lastTzOffsetMin)) {
    out.lastTzOffsetMin = Math.round(p.lastTzOffsetMin);
  }
  if (typeof p.dismissedTzPromptCycleStart === 'string' || p.dismissedTzPromptCycleStart === null) {
    out.dismissedTzPromptCycleStart = p.dismissedTzPromptCycleStart;
  }
  const rem = p.reminders && typeof p.reminders === 'object' ? Object.assign({}, p.reminders) : {};
  if (Object.prototype.hasOwnProperty.call(p, 'reminder_master')) rem.enabled = !!p.reminder_master;
  if (Object.prototype.hasOwnProperty.call(p, 'reminder_advance')) {
    rem.advanceEnabled = !!p.reminder_advance;
  }
  if (Object.prototype.hasOwnProperty.call(p, 'reminder_on_day')) {
    rem.onDayEnabled = !!p.reminder_on_day;
  }
  if (Object.prototype.hasOwnProperty.call(p, 'reminder_overdue')) {
    rem.overdueEnabled = !!p.reminder_overdue;
  }
  if (Object.prototype.hasOwnProperty.call(p, 'reminder_daily_fill')) {
    rem.dailyFillEnabled = !!p.reminder_daily_fill;
  }
  if (Object.prototype.hasOwnProperty.call(p, 'reminder_days')) {
    rem.advanceDays = p.reminder_days;
  }
  if (Object.prototype.hasOwnProperty.call(p, 'reminder_trio_hour')) {
    rem.cycleNotifyHour = p.reminder_trio_hour;
  }
  if (Object.prototype.hasOwnProperty.call(p, 'reminder_fill_hour')) {
    rem.dailyFillHour = p.reminder_fill_hour;
  }
  if (Object.keys(rem).length > 0) out.reminders = rem;
  return out;
}

const dailyBody = function dailyBody(body) {
  const b = body && typeof body === 'object' ? body : {};
  const painPresent = b.painPresent !== undefined ? !!b.painPresent : !!b.pain_present;
  const painLevel = painPresent ? (b.painLevel !== undefined ? b.painLevel : b.pain_level) : null;
  const flowLevel = b.flowLevel !== undefined ? b.flowLevel : b.flow_level;
  const moodLevel = b.moodLevel !== undefined ? b.moodLevel : b.mood_level;
  const moodTags = Array.isArray(b.moodTags)
    ? b.moodTags
    : Array.isArray(b.mood_tags)
      ? b.mood_tags
      : [];
  return {
    painPresent: painPresent,
    painLevel: painLevel,
    flowLevel: flowLevel,
    moodLevel: moodLevel,
    moodTags: moodTags
  };
};

const installReal = function installReal() {
  const capAuth = () =>
    core._data && typeof core._data.captureAuthGuard === 'function'
      ? core._data.captureAuthGuard()
      : () => !!AUTH.authed;
  const capEpoch = () =>
    core._data && typeof core._data.captureEpoch === 'function'
      ? core._data.captureEpoch()
      : () => true;
  const staleDrop = () =>
    E.fromBridge({ code: 'UNAUTHORIZED', message: 'Request superseded by lock.' });

  A._devicePrefs = cloneDeviceDefaults();
  A._settings = Object.assign({}, REAL_SETTINGS);
  A._resetSettings = function () {
    A._devicePrefs = cloneDeviceDefaults();
    A._settings = Object.assign({}, REAL_SETTINGS);
  };

  A.predictions = function () {
    return core._data.predictions() || emptyPredictions();
  };
  A.snapshot = function () {
    return core._data.snapshot();
  };
  A.getDaily = function (n) {
    const g = core.m.DAILY[n];
    return g ? Object.assign({}, g) : null;
  };
  A.validateDaily = function () {
    return E.notWired('Daily detail validation');
  };
  A.gate = function (n) {
    if (n > core.m.TODAY) {
      return {
        ok: false,
        status: 422,
        code: 'VALIDATION_ERROR',
        reason: 'future',
        message: E.text('VALIDATION_ERROR')
      };
    }
    if (n < core.m.TODAY - 1) {
      return {
        ok: false,
        status: 400,
        code: 'DAILY_WINDOW',
        reason: 'old',
        message: E.text('DAILY_WINDOW')
      };
    }
    if (!A.isPeriodDay(n)) {
      return {
        ok: false,
        status: 400,
        code: 'NOT_PERIOD_DAY',
        reason: 'notperiod',
        message: E.text('NOT_PERIOD_DAY')
      };
    }
    return { ok: true };
  };

  // ---- cycles.* (5)
  A.cycles = {
    list: function () {
      return core.m.CYC.slice()
        .sort(function (a, b) {
          return b.s - a.s;
        })
        .map(function (c) {
          return {
            id: c.id,
            period_start: core._data.iso(c.s),
            period_end: c.e == null ? null : core._data.iso(c.e),
            period_days: c.e == null ? null : c.e - c.s + 1,
            disruptorFlags: c.disruptorFlags | 0
          };
        });
    },
    fetchList: function (order) {
      return rpc('cycles.list', order ? { order: order } : {});
    },
    add: function (body) {
      const b = body && typeof body === 'object' ? body : {};
      const params = {
        periodStart: b.periodStart !== undefined ? b.periodStart : b.period_start,
        periodEnd: b.periodEnd !== undefined ? b.periodEnd : b.period_end
      };
      if (b.note !== undefined) params.note = b.note;
      if (typeof b.disruptorFlags === 'number' && isFinite(b.disruptorFlags)) {
        params.disruptorFlags = b.disruptorFlags | 0;
      }
      return rpc('cycles.add', params);
    },
    create: function (body) {
      return A.cycles.add(body);
    },
    update: function (id, body) {
      const b = body && typeof body === 'object' ? body : {};
      const params = {
        id: id,
        periodStart: b.periodStart !== undefined ? b.periodStart : b.period_start,
        periodEnd: b.periodEnd !== undefined ? b.periodEnd : b.period_end
      };
      if (b.note !== undefined) params.note = b.note;
      if (typeof b.disruptorFlags === 'number' && isFinite(b.disruptorFlags)) {
        params.disruptorFlags = b.disruptorFlags | 0;
      }
      return rpc('cycles.update', params);
    },
    setDisruptors: function (id, disruptorFlags) {
      const ok = capAuth();
      return rpc('cycles.setDisruptors', {
        id: id,
        disruptorFlags: Number(disruptorFlags) | 0
      }).then(function (r) {
        if (!ok()) return staleDrop();
        if (!r || !r.ok) return r;
        return A.hydrate().then(
          function () {
            if (!ok()) return staleDrop();
            core.commit('api');
            return r;
          },
          function () {
            if (!ok()) return staleDrop();
            core.commit('api');
            return r;
          }
        );
      });
    },
    delete: function (id) {
      return rpc('cycles.delete', { id: id });
    },
    remove: function (id) {
      return A.cycles.delete(id);
    },
    applyBoundary: function (op, dayIso) {
      return rpc('cycles.applyBoundary', { op: op, day: dayIso });
    }
  };

  // ---- daily.* (4)
  A.daily = {
    list: function (from, to) {
      const params = {};
      if (from) params.from = from;
      if (to) params.to = to;
      return rpc('daily.list', params);
    },
    get: function (recordDate) {
      return rpc('daily.get', { recordDate: recordDate });
    },
    upsert: function (payload) {
      return rpc('daily.upsert', payload);
    },
    delete: function (recordDate) {
      return rpc('daily.delete', { recordDate: recordDate });
    }
  };

  A.putDaily = function (n, body) {
    return safe(function () {
      const date = core._data.iso(n);
      if (!date) return E.fromBridge({ code: 'VALIDATION_ERROR', message: 'Invalid date.' });
      const ok = capAuth();
      const payload = Object.assign({ recordDate: date }, dailyBody(body));
      return rpc('daily.upsert', payload).then(function (r) {
        if (!ok()) return staleDrop();
        if (!r || !r.ok) return r;
        const rec = r.data && r.data.record;
        try {
          if (rec && typeof rec.recordDate === 'string' && typeof rec.flowLevel === 'number') {
            const d = core._data.un(rec.recordDate);
            if (d != null) {
              core.m.DAILY[d] = {
                id: rec.recordDate,
                created_at: rec.createdAtUtc == null ? null : rec.createdAtUtc,
                updated_at: rec.updatedAtUtc == null ? null : rec.updatedAtUtc,
                pain_present: !!rec.painPresent,
                pain_level: rec.painPresent && rec.painLevel != null ? rec.painLevel : null,
                flow_level: rec.flowLevel,
                mood_level: rec.moodLevel,
                mood_tags: Array.isArray(rec.moodTags) ? rec.moodTags.slice() : [],
                mood_note: ''
              };
              core.commit('cal');
            }
          }
        } catch (_) {}
        return r;
      });
    });
  };

  // ---- weights.* (3) — relative weight delta only
  A.weights = {
    list: function (from, to) {
      const params = {};
      if (from) params.from = from;
      if (to) params.to = to;
      return rpc('weights.list', params);
    },
    upsert: function (weightKg, recordedDate) {
      const params = { weightKg: Number(weightKg) };
      if (typeof recordedDate === 'string' && recordedDate) params.recordedDate = recordedDate;
      return rpc('weights.upsert', params);
    },
    delete: function (recordedDate) {
      return rpc('weights.delete', { recordedDate: recordedDate });
    }
  };

  // ---- signals.* (4) — TZ offset minutes, opt-in mucus, PPG RHR
  A.signals = {
    list: function (signalType, from, to) {
      const params = {};
      if (signalType) params.signalType = signalType;
      if (from) params.from = from;
      if (to) params.to = to;
      return rpc('signals.list', params);
    },
    upsertMucus: function (tier, recordedDate) {
      const ok = capAuth();
      const params = { tier: tier == null ? null : tier };
      if (typeof recordedDate === 'string' && recordedDate) params.recordedDate = recordedDate;
      return rpc('signals.upsertMucus', params).then(function (r) {
        if (!ok()) return staleDrop();
        if (!r || !r.ok) return r;
        const rd =
          (r.data && r.data.signal && r.data.signal.recordedDate) ||
          (typeof recordedDate === 'string' && recordedDate) ||
          core._data.iso(core.m.TODAY);
        const n = core._data.un(rd);
        if (n != null && core.m && core.m.SIGNALS && core.m.SIGNALS.cervical_mucus) {
          if (r.data && r.data.deleted) {
            delete core.m.SIGNALS.cervical_mucus[n];
          } else if (r.data && r.data.signal) {
            core.m.SIGNALS.cervical_mucus[n] = {
              n: n,
              recordedDate: rd,
              signalType: 'cervical_mucus',
              valueNum: null,
              valueText: r.data.signal.valueText || tier,
              sqi: null,
              accepted: true
            };
          }
        }
        return A.hydrate().then(
          function () {
            if (!ok()) return staleDrop();
            core.commit('api');
            return r;
          },
          function () {
            if (!ok()) return staleDrop();
            core.commit('api');
            return r;
          }
        );
      });
    },
    reportTimezone: function (utcOffsetMinutes) {
      const off =
        typeof utcOffsetMinutes === 'number' && isFinite(utcOffsetMinutes)
          ? Math.round(utcOffsetMinutes)
          : -new Date().getTimezoneOffset();
      return rpc('signals.reportTimezone', { utcOffsetMinutes: off });
    },
    dismissTzPrompt: function (cycleStartToken) {
      const ok = capAuth();
      return rpc('signals.dismissTzPrompt', {
        cycleStartToken: typeof cycleStartToken === 'string' ? cycleStartToken : ''
      }).then(function (r) {
        if (!ok()) return staleDrop();
        if (r && r.ok && core.m && core.m.v2Meta) {
          core.m.v2Meta.tzJumpPrompt = null;
        }
        return r;
      });
    }
  };

  // ---- ppg.* (2) — opt-in Android-only camera PPG session
  A.ppg = {
    start: function (durationSec) {
      const d =
        typeof durationSec === 'number' && isFinite(durationSec)
          ? Math.max(15, Math.min(30, Math.round(durationSec)))
          : 25;
      return rpc('ppg.start', { durationSec: d });
    },
    stop: function () {
      return rpc('ppg.stop', {});
    }
  };

  // ---- analysis.* (2)
  A.analysis = {
    snapshot: function (locale) {
      return rpc('analysis.snapshot', locale ? { locale: locale } : {});
    },
    trace: function (locale) {
      return rpc('analysis.trace', locale ? { locale: locale } : {});
    }
  };

  // ---- backup.* (8)
  function finishBackupImport(r, ok) {
    if (ok && !ok()) return staleDrop();
    if (!r || !r.ok) return r;
    return A.hydrate().then(
      function (h) {
        if (ok && !ok()) return staleDrop();
        if (!h || !h.ok) A._hydrateNote = 'hydrate after import failed: ' + (h ? h.code : 'unknown');
        core.commit('api');
        return r;
      },
      function (e) {
        if (ok && !ok()) return staleDrop();
        A._hydrateNote = 'hydrate after import failed: ' + (e && e.message ? e.message : String(e));
        core.commit('api');
        return r;
      }
    );
  }

  // Interactive OS file picker/save/share dialogs may stay open > 30s;
  // paired strictly with capAuth() / LOCK_EPOCH guards (WSEC-001 + WSEC-007).
  const INTERACTIVE_PICKER_TIMEOUT_MS = 600000;

  A.backup = {
    exportJson: function () {
      const ok = capAuth();
      return rpc('backup.exportJson', {}).then(function (r) {
        return ok() ? r : staleDrop();
      });
    },
    exportCsv: function () {
      const ok = capAuth();
      return rpc('backup.exportCsv', {}).then(function (r) {
        return ok() ? r : staleDrop();
      });
    },
    importJson: function (rawJson, allowAnomalies) {
      const ok = capAuth();
      return rpc('backup.importJson', {
        rawJson: rawJson,
        allowAnomalies: !!allowAnomalies
      }).then(function (r) {
        return finishBackupImport(r, ok);
      });
    },
    importCsv: function (rawCsv, allowAnomalies) {
      const ok = capAuth();
      return rpc('backup.importCsv', {
        rawCsv: rawCsv,
        allowAnomalies: !!allowAnomalies
      }).then(function (r) {
        return finishBackupImport(r, ok);
      });
    },
    listSnapshots: function () {
      const ok = capAuth();
      return rpc('backup.listSnapshots', {}).then(function (r) {
        return ok() ? r : staleDrop();
      });
    },
    saveExportFile: function (format, suggestedFileName) {
      const ok = capAuth();
      return rpc(
        'backup.saveExportFile',
        { format: format, suggestedFileName: suggestedFileName },
        { timeoutMs: INTERACTIVE_PICKER_TIMEOUT_MS }
      ).then(function (r) {
        return ok() ? r : staleDrop();
      });
    },
    shareExportFile: function (format, suggestedFileName) {
      const ok = capAuth();
      return rpc(
        'backup.shareExportFile',
        { format: format, suggestedFileName: suggestedFileName },
        { timeoutMs: INTERACTIVE_PICKER_TIMEOUT_MS }
      ).then(function (r) {
        return ok() ? r : staleDrop();
      });
    },
    pickBackupFile: function (format, maxBytes) {
      const ok = capAuth();
      const params = { format: format };
      if (typeof maxBytes === 'number' && isFinite(maxBytes)) params.maxBytes = maxBytes;
      return rpc('backup.pickBackupFile', params, {
        timeoutMs: INTERACTIVE_PICKER_TIMEOUT_MS
      }).then(function (r) {
        return ok() ? r : staleDrop();
      });
    }
  };

  A.export = function () {
    return A.backup.exportJson().then(function (r) {
      if (!r || !r.ok) return r;
      const content = r.data && r.data.content;
      if (typeof content === 'string') {
        try {
          return E.success(200, JSON.parse(content));
        } catch (_) {
          return E.badResponse(0);
        }
      }
      return r;
    });
  };

  A.import = function (payload, opts) {
    return safe(function () {
      const allow = !!(opts && (opts.allowAnomalies || opts.allow_anomalies));
      if (typeof payload === 'string') {
        return A.backup.importJson(payload, allow);
      }
      if (payload && typeof payload === 'object' && !Array.isArray(payload)) {
        return A.backup.importJson(JSON.stringify(payload), allow);
      }
      return E.invalidImport('The file is not a PeriodIQ backup.');
    });
  };

  // ---- prefs.* (5) & legacy settings bridge
  A.prefs = {
    getUi: function (paramsOrOpts, maybeOpts) {
      if (
        paramsOrOpts &&
        typeof paramsOrOpts === 'object' &&
        Array.isArray(paramsOrOpts.systemLocales)
      ) {
        return rpc(
          'prefs.getUi',
          { systemLocales: paramsOrOpts.systemLocales },
          maybeOpts
        );
      }
      return rpc('prefs.getUi', {}, paramsOrOpts);
    },
    setUi: function (patch) {
      return rpc('prefs.setUi', patch || {});
    },
    setSystemLocales: function (locales) {
      return rpc('prefs.setSystemLocales', { locales: Array.isArray(locales) ? locales : [] });
    },
    getDevice: function () {
      const ok = capAuth();
      return rpc('prefs.getDevice', {}).then(function (r) {
        if (!ok()) return staleDrop();
        if (r && r.ok && r.data) applyDevicePrefs(r.data);
        return r;
      });
    },
    setDevice: function (patch) {
      const ok = capAuth();
      return rpc('prefs.setDevice', patch || {}).then(function (r) {
        if (!ok()) return staleDrop();
        if (r && r.ok && r.data) applyDevicePrefs(r.data);
        return r;
      });
    }
  };

  A.devicePrefs = function () {
    return Object.assign({}, A._devicePrefs, {
      reminders: Object.assign({}, A._devicePrefs.reminders)
    });
  };

  A.settings = function (patch) {
    if (patch === undefined) {
      return E.success(200, Object.assign({}, A._settings));
    }
    return safe(function () {
      const body = legacyPatchToDevice(patch);
      return A.prefs.setDevice(body).then(function (r) {
        if (!r || !r.ok) return r;
        const out = {
          ok: true,
          status: 200,
          data: Object.assign({}, A._settings),
          devicePrefs: A.devicePrefs()
        };
        if (r.data && Object.prototype.hasOwnProperty.call(r.data, 'reminderPermissionGranted')) {
          out.reminderPermissionGranted = r.data.reminderPermissionGranted;
        }
        return out;
      });
    });
  };

  // ---- window.* (6)
  A.window = {
    minimize: function () {
      return rpc('window.minimize', {});
    },
    toggleMaximize: function () {
      return rpc('window.toggleMaximize', {});
    },
    isMaximized: function () {
      return rpc('window.isMaximized', {});
    },
    startDragging: function () {
      return rpc('window.startDragging', {});
    },
    close: function () {
      return rpc('window.close', {});
    },
    setDarkAppearance: function (isDark) {
      return rpc('window.setDarkAppearance', { isDark: !!isDark });
    },
    setBackInterceptEnabled: function (enabled) {
      return rpc('window.setBackInterceptEnabled', { enabled: !!enabled });
    }
  };

  // ---- app.* (1)
  A.app = {
    info: function () {
      if (core.platform && typeof core.platform.refreshInfo === 'function') {
        return core.platform.refreshInfo();
      }
      return rpc('app.info', {});
    }
  };

  // ---- vault.* (18)
  function authState() {
    return {
      authed: !!AUTH.authed,
      vaultState: AUTH.vaultState,
      noPassphraseEnabled: !!AUTH.noPassphraseEnabled,
      bootstrapped: !!AUTH.bootstrapped,
      lockedByAutoTimeout: !!AUTH.lockedByAutoTimeout,
      bootstrapError: AUTH.bootstrapError ? Object.assign({}, AUTH.bootstrapError) : null,
      nickname: AUTH.nickname || '',
      pendingCorruptionNotice: AUTH.pendingCorruptionNotice,
      legacyCandidates: AUTH.legacyCandidates ? AUTH.legacyCandidates.slice() : [],
      user: AUTH.user ? Object.assign({}, AUTH.user) : null
    };
  }

  function completeUnlock(r, epochOk) {
    const out = { ok: true, status: 200, data: r.data };
    return Promise.resolve()
      .then(function () {
        if (epochOk && !epochOk()) return { ok: false, stale: true };
        return A.hydrate();
      })
      .then(
        function (h) {
          if (epochOk && !epochOk()) return staleDrop();
          if (!h || !h.ok || (h.data && h.data.stale)) {
            out.stale = true;
            A._hydrateNote =
              h && h.ok
                ? 'hydrate after unlock superseded'
                : 'hydrate after unlock failed: ' + (h && h.code ? h.code : 'unknown');
          }
          if (AUTH.authed) {
            core.commit('api');
            core.emit('auth', authState());
          }
          return out;
        },
        function (e) {
          if (epochOk && !epochOk()) return staleDrop();
          out.stale = true;
          A._hydrateNote =
            'hydrate after unlock failed: ' + (e && e.message ? e.message : String(e));
          if (AUTH.authed) {
            core.commit('api');
            core.emit('auth', authState());
          }
          return out;
        }
      );
  }

  A.auth = {
    state: authState,
    status: function () {
      const ok = capEpoch();
      return rpc('vault.status', {}).then(function (r) {
        if (!ok()) return staleDrop();
        if (r && r.ok && r.data) applyVaultStatus(r.data, { silent: BOOTSTRAP });
        return r;
      });
    },
    bootstrap: async function (systemLocales, opts) {
      BOOTSTRAP = true;
      const ok = capEpoch();
      try {
        const params =
          Array.isArray(systemLocales) && systemLocales.length
            ? { systemLocales: systemLocales }
            : {};
        const r = await rpc('vault.bootstrap', params, opts);
        if (!ok()) return staleDrop();
        if (!r || !r.ok || !r.data) {
          try {
            core._data.clearAllSensitiveState();
          } catch (_) {}
          const code = (r && r.code) || 'BRIDGE_UNAVAILABLE';
          const message = (r && r.message) || E.text('BRIDGE_UNAVAILABLE');
          AUTH.authed = false;
          AUTH.bootstrapped = false;
          AUTH.vaultState = 'bootError';
          AUTH.bootstrapError = { code: code, message: message };
          return {
            ok: false,
            status: (r && r.status) || 503,
            code: code,
            message: message
          };
        }
        applyVaultStatus(r.data, { silent: true });
        return E.success(200, Object.assign({}, r.data, { authed: !!AUTH.authed }));
      } catch (e) {
        if (!ok()) return staleDrop();
        try {
          core._data.clearAllSensitiveState();
        } catch (_) {}
        const code = 'BRIDGE_UNAVAILABLE';
        const message = (e && e.message) || E.text('BRIDGE_UNAVAILABLE');
        AUTH.authed = false;
        AUTH.bootstrapped = false;
        AUTH.vaultState = 'bootError';
        AUTH.bootstrapError = { code: code, message: message };
        return {
          ok: false,
          status: 503,
          code: code,
          message: message
        };
      } finally {
        BOOTSTRAP = false;
      }
    },
    resetForRetry: function () {
      AUTH.authed = false;
      AUTH.bootstrapped = false;
      AUTH.vaultState = 'booting';
      AUTH.bootstrapError = null;
    },
    setup: function (nickname, passphrase, prior) {
      const ok = capEpoch();
      const params = { nickname: nickname, passphrase: passphrase };
      if (prior && typeof prior === 'object') {
        if (typeof prior.typicalCycleDays === 'number' && isFinite(prior.typicalCycleDays)) {
          params.typicalCycleDays = prior.typicalCycleDays;
        }
        if (
          prior.selfRegularity === 'regular' ||
          prior.selfRegularity === 'moderate' ||
          prior.selfRegularity === 'irregular'
        ) {
          params.selfRegularity = prior.selfRegularity;
        }
      }
      return rpc('vault.setup', params).then(function (r) {
        if (!ok()) return staleDrop();
        if (!r || !r.ok) return r;
        applyVaultStatus(r.data, { alwaysProfile: true });
        return completeUnlock(r, ok);
      });
    },
    unlock: function (passphrase) {
      const ok = capEpoch();
      return rpc('vault.unlock', { passphrase: passphrase }).then(function (r) {
        if (!ok()) return staleDrop();
        if (!r || !r.ok) return r;
        applyVaultStatus(r.data, { alwaysProfile: true });
        return completeUnlock(r, ok);
      });
    },
    lock: function () {
      return rpc('vault.lock', {}).then(function (r) {
        if (r && r.ok && AUTH.authed) {
          if (typeof core._scrubOnLock === 'function') core._scrubOnLock('manual');
          else signOut({ reason: 'manual' });
        }
        return r;
      });
    },
    emergencyWipe: function (confirmationToken) {
      if (typeof confirmationToken !== 'string' || confirmationToken !== 'WIPE VAULT') {
        return Promise.resolve(
          E.fromBridge({
            code: 'UNAUTHORIZED',
            message: 'Confirmation token required for emergency wipe.',
            field: 'confirmationToken'
          })
        );
      }
      return rpc('vault.emergencyWipe', {
        confirm: true,
        confirmSteps: 5,
        confirmationToken: confirmationToken
      }).then(function (r) {
        if (r && r.ok) {
          if (typeof core._scrubOnLock === 'function') core._scrubOnLock('wipe');
          else signOut({ reason: 'wipe' });
        }
        return r;
      });
    },
    legacyCandidates: function () {
      return rpc('vault.legacyCandidates', {});
    },
    migrateLegacy: function (userId, passphrase, cleanupPolicy) {
      const ok = capEpoch();
      const params = { userId: userId, passphrase: passphrase };
      if (cleanupPolicy) params.cleanupPolicy = cleanupPolicy;
      return rpc('vault.migrateLegacy', params).then(function (r) {
        if (!ok()) return staleDrop();
        if (!r || !r.ok) return r;
        if (r.data && r.data.status) applyVaultStatus(r.data.status, { alwaysProfile: true });
        return completeUnlock(r, ok);
      });
    },
    skipLegacyMigration: function () {
      const ok = capEpoch();
      return rpc('vault.skipLegacyMigration', {}).then(function (r) {
        if (!ok()) return staleDrop();
        if (r && r.ok && r.data) {
          applyVaultStatus(r.data, { silent: false });
          core.emit('auth', authState());
        }
        return r;
      });
    },
    onAppPaused: function () {
      return rpc('vault.onAppPaused', {});
    },
    onAppResumed: function () {
      const ok = capEpoch();
      return rpc('vault.onAppResumed', {}).then(function (r) {
        if (r && r.ok && r.data && r.data.locked === true && ok() && AUTH.authed) {
          if (typeof core._scrubOnLock === 'function') {
            core._scrubOnLock(r.data.lockedByAutoTimeout ? 'auto_timeout' : 'manual');
          } else {
            signOut({ reason: r.data.lockedByAutoTimeout ? 'auto_timeout' : 'manual' });
          }
        }
        return r;
      });
    },
    getProfile: function () {
      const ok = capAuth();
      return rpc('vault.getProfile', {}).then(function (r) {
        if (!ok()) return staleDrop();
        if (r && r.ok && r.data) applyVaultProfile(r.data, false);
        return r;
      });
    },
    updateProfile: function (patch) {
      const ok = capAuth();
      return rpc('vault.updateProfile', patch || {}).then(function (r) {
        if (!ok() || !r || !r.ok) return !ok() ? staleDrop() : r;
        if (r.data) applyVaultProfile(r.data, true);
        return A.hydrate().then(
          function () {
            if (!ok()) return staleDrop();
            core.commit('api');
            return r;
          },
          function () {
            if (!ok()) return staleDrop();
            core.commit('api');
            return r;
          }
        );
      });
    },
    profile: function (patch) {
      return A.auth.updateProfile(patch);
    },
    changePassphrase: function (currentPassphrase, newPassphrase) {
      const ok = capAuth();
      return rpc('vault.changePassphrase', {
        currentPassphrase: currentPassphrase,
        newPassphrase: newPassphrase
      }).then(function (r) {
        if (!ok()) return staleDrop();
        if (r && r.ok && r.data && typeof r.data.noPassphraseEnabled === 'boolean') {
          AUTH.noPassphraseEnabled = r.data.noPassphraseEnabled;
        }
        return r;
      });
    },
    enableNoPassphrase: function (currentPassphrase, riskAck) {
      const ok = capAuth();
      return rpc('vault.enableNoPassphrase', {
        currentPassphrase: currentPassphrase,
        riskAck: riskAck
      }).then(function (r) {
        if (!ok()) return staleDrop();
        if (r && r.ok) AUTH.noPassphraseEnabled = true;
        return r;
      });
    },
    disableNoPassphrase: function () {
      const ok = capAuth();
      return rpc('vault.disableNoPassphrase', {}).then(function (r) {
        if (!ok()) return staleDrop();
        if (r && r.ok) AUTH.noPassphraseEnabled = false;
        return r;
      });
    },
    wipeAll: function (currentPassphrase) {
      return rpc('vault.wipeAll', { currentPassphrase: currentPassphrase }).then(function (r) {
        if (r && r.ok) {
          if (typeof core._scrubOnLock === 'function') core._scrubOnLock('wipe');
          else signOut({ reason: 'wipe' });
        }
        return r;
      });
    },
    ackCorruptionNotice: function () {
      const ok = capAuth();
      return rpc('vault.ackCorruptionNotice', {}).then(function (r) {
        if (!ok()) return staleDrop();
        if (r && r.ok) AUTH.pendingCorruptionNotice = null;
        return r;
      });
    }
  };

  A.hydrate = realHydrate;
};
