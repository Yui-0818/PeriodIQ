/* ===== hydrate.js =====
 * Loads unlocked vault state via BridgeDispatcher (cycles.list, daily.list, journal.list,
 * analysis.snapshot, vault.getProfile, prefs.getDevice) with HYDRATE_SEQ race protection.
 */
let HYDRATE_SEQ = 0;

if (core && core._data && typeof core._data.setHydrateSeqHook === 'function') {
  core._data.setHydrateSeqHook(function () {
    return ++HYDRATE_SEQ;
  });
}

const mapCycles = function mapCycles(rows) {
  const out = [];
  rows.forEach(function (x) {
    if (!x || typeof x !== 'object' || Array.isArray(x)) {
      throw new Error('cycles row is not an object');
    }
    const s = core._data.un(x.periodStart);
    if (s == null) return;
    const e = x.periodEnd == null ? null : core._data.un(x.periodEnd);
    const flags =
      typeof x.disruptorFlags === 'number' && isFinite(x.disruptorFlags)
        ? x.disruptorFlags | 0
        : typeof x.disruptor_flags === 'number' && isFinite(x.disruptor_flags)
          ? x.disruptor_flags | 0
          : 0;
    out.push({ id: x.id, s: s, e: e, note: x.note || '', disruptorFlags: flags });
  });
  return out;
};

const mapSignals = function mapSignals(rows) {
  const out = [];
  if (!Array.isArray(rows)) return out;
  rows.forEach(function (s) {
    if (!s || typeof s !== 'object' || Array.isArray(s)) return;
    const rd = typeof s.recordedDate === 'string' ? s.recordedDate : s.recorded_date;
    const n = core._data.un(rd);
    const st = typeof s.signalType === 'string' ? s.signalType : s.signal_type;
    if (n == null || !st) return;
    out.push({
      n: n,
      recordedDate: rd,
      signalType: st,
      valueNum:
        typeof s.valueNum === 'number' && isFinite(s.valueNum)
          ? s.valueNum
          : typeof s.value_num === 'number' && isFinite(s.value_num)
            ? s.value_num
            : null,
      valueText:
        typeof s.valueText === 'string'
          ? s.valueText
          : typeof s.value_text === 'string'
            ? s.value_text
            : null,
      sqi: typeof s.sqi === 'number' && isFinite(s.sqi) ? s.sqi : null,
      accepted: s.accepted !== false && s.accepted !== 0
    });
  });
  return out;
};

const mapDaily = function mapDaily(rows) {
  const out = [];
  rows.forEach(function (r) {
    if (!r || typeof r !== 'object' || Array.isArray(r)) {
      throw new Error('daily row is not an object');
    }
    const n = core._data.un(r.recordDate);
    if (n == null) return;
    out.push({
      n: n,
      id: r.recordDate,
      pain_present: !!r.painPresent,
      pain_level: r.painPresent && r.painLevel != null ? r.painLevel : null,
      flow_level: r.flowLevel,
      mood_level: r.moodLevel,
      mood_tags: Array.isArray(r.moodTags) ? r.moodTags.slice() : [],
      created_at: r.createdAtUtc == null ? null : r.createdAtUtc,
      updated_at: r.updatedAtUtc == null ? null : r.updatedAtUtc
    });
  });
  return out;
};

const mapJournal = function mapJournal(rows) {
  const out = [];
  rows.forEach(function (r) {
    if (!r || typeof r !== 'object' || Array.isArray(r)) {
      throw new Error('journal row is not an object');
    }
    const n = core._data.un(r.recordDate);
    if (n == null) return;
    out.push({
      n: n,
      id: r.recordDate,
      note: typeof r.note === 'string' ? r.note : '',
      codePointLength: typeof r.codePointLength === 'number' ? r.codePointLength : null,
      record_date: typeof r.recordDate === 'string' ? r.recordDate : core._data.iso(n)
    });
  });
  return out;
};

const journalMirror = function journalMirror(n, data) {
  if (!data || typeof data !== 'object' || Array.isArray(data)) return false;
  if (typeof data.note !== 'string' && data.note !== null) return false;
  const rd = typeof data.recordDate === 'string' ? data.recordDate : data.record_date;
  if (typeof rd !== 'string') return false;
  const day = core._data.un(rd);
  if (day == null) return false;
  if (typeof data.note === 'string') {
    core._data.journalPut(day, {
      id: rd,
      note: data.note,
      codePointLength: typeof data.codePointLength === 'number' ? data.codePointLength : null,
      record_date: rd
    });
  } else {
    core._data.journalPut(day, null);
  }
  return true;
};

const mergePredictionsFromSnapshot = function mergePredictionsFromSnapshot(snap, today) {
  if (!snap || typeof snap !== 'object' || Array.isArray(snap)) {
    throw new Error('analysis.snapshot is not an object');
  }
  const ov = snap.ovulationEstimate && typeof snap.ovulationEstimate === 'object' ? snap.ovulationEstimate : null;
  const curPred =
    snap.currentFuturePrediction && typeof snap.currentFuturePrediction === 'object'
      ? snap.currentFuturePrediction
      : null;

  const pw = [];
  if (ov && Array.isArray(ov.predictedPeriodWindows)) {
    ov.predictedPeriodWindows.forEach(function (w) {
      if (!w || typeof w !== 'object') return;
      if (core._data.un(w.start) == null || core._data.un(w.end) == null) return;
      pw.push({ start: w.start, end: w.end });
    });
  }

  const predicted = curPred && curPred.predictedDate != null ? core._data.un(curPred.predictedDate) : null;
  if (predicted != null && predicted > today) {
    let hit = -1;
    for (let i = 0; i < pw.length; i++) {
      if (core._data.un(pw[i].start) > today) {
        hit = i;
        break;
      }
    }
    if (hit >= 0) {
      const prevStart = core._data.un(pw[hit].start);
      const prevEnd = core._data.un(pw[hit].end);
      const fallbackLen =
        ov && typeof ov.predictedPeriodDays === 'number' && isFinite(ov.predictedPeriodDays) && ov.predictedPeriodDays > 0
          ? ov.predictedPeriodDays
          : 5;
      const shiftLen =
        prevStart != null && prevEnd != null && prevEnd >= prevStart ? prevEnd - prevStart + 1 : fallbackLen;
      pw[hit].start = core._data.iso(predicted);
      pw[hit].end = core._data.iso(predicted + Math.max(1, shiftLen) - 1);
    } else {
      const len =
        ov && typeof ov.predictedPeriodDays === 'number' && isFinite(ov.predictedPeriodDays) && ov.predictedPeriodDays > 0
          ? ov.predictedPeriodDays
          : 5;
      pw.push({ start: core._data.iso(predicted), end: core._data.iso(predicted + len - 1) });
    }
  }

  const lc = [];
  if (ov && Array.isArray(ov.phaseSpans)) {
    ov.phaseSpans.forEach(function (span) {
      if (!span || typeof span !== 'object' || !span.range) return;
      if (core._data.un(span.range.start) == null || core._data.un(span.range.end) == null) return;
      lc.push({
        start: span.range.start,
        end: span.range.end,
        phase: span.phase || null,
        basis: span.basis == null ? null : span.basis
      });
    });
  }

  const ow = ov && ov.ovulationWindow && typeof ov.ovulationWindow === 'object' ? ov.ovulationWindow : null;
  return {
    available: !!(ov && ov.available),
    ovulation_date: ow && ow.ovulationDay ? ow.ovulationDay : null,
    ovulation_window: ow
      ? {
          start: ow.windowStart,
          end: ow.windowEnd,
          ovulationDay: ow.ovulationDay,
          sigmaDays: ow.sigmaDays,
          confidence: ow.confidence
        }
      : null,
    less_certain_windows: lc,
    predicted_period_windows: pw
  };
};

const noteHydrate = function noteHydrate(msg) {
  A._hydrateNote = A._hydrateNote ? A._hydrateNote + '; ' + msg : msg;
};

const realHydrate = async function realHydrate() {
  try {
    const seq = ++HYDRATE_SEQ;
    const isSameEpoch =
      core._data && typeof core._data.captureEpoch === 'function'
        ? core._data.captureEpoch()
        : () => true;
    const isAuthed = () =>
      !!(
        typeof core !== 'undefined' &&
        core &&
        core.api &&
        core.api.auth &&
        typeof core.api.auth.state === 'function' &&
        core.api.auth.state().authed
      );
    A._hydrateNote = '';

    const locale = core.i18n && typeof core.i18n.locale === 'function' ? core.i18n.locale() : null;
    const results = await Promise.all([
      rpc('cycles.list', { order: 'asc' }),
      rpc('daily.list', {}),
      rpc('journal.list', {}),
      rpc('analysis.snapshot', locale ? { locale: locale } : {}),
      rpc('vault.getProfile', {}),
      rpc('prefs.getDevice', {}),
      rpc('signals.list', {})
    ]);

    const cy = results[0],
      dr = results[1],
      jr = results[2],
      an = results[3],
      pr = results[4],
      dp = results[5],
      sg = results[6];

    if (!cy || !cy.ok) return cy && !cy.ok ? cy : E.badResponse(cy ? cy.status : 0);
    if (!cy.data || !Array.isArray(cy.data.cycles)) return E.badResponse(cy.status);
    const cycles = mapCycles(cy.data.cycles);

    if (!dr || !dr.ok) return dr && !dr.ok ? dr : E.badResponse(dr ? dr.status : 0);
    if (!dr.data || !Array.isArray(dr.data.records)) return E.badResponse(dr.status);
    const daily = mapDaily(dr.data.records);

    let journal = [];
    if (!jr || !jr.ok) {
      noteHydrate('journal.list -> ' + (jr && jr.code ? jr.code : 'failed'));
    } else if (!jr.data || !Array.isArray(jr.data.journals)) {
      noteHydrate('journal.list -> invalid payload');
    } else {
      journal = mapJournal(jr.data.journals);
    }

    if (!an || !an.ok) return an && !an.ok ? an : E.badResponse(an ? an.status : 0);
    if (!an.data || typeof an.data !== 'object' || Array.isArray(an.data)) return E.badResponse(an.status);

    const asOfDay = an.data.asOfToday ? core._data.un(an.data.asOfToday) : null;
    const today = asOfDay != null ? asOfDay : core.m.TODAY;
    const predictions = mergePredictionsFromSnapshot(an.data, today);
    let signals = [];
    if (sg && sg.ok && sg.data && Array.isArray(sg.data.signals)) {
      signals = mapSignals(sg.data.signals);
    } else if (sg && !sg.ok) {
      noteHydrate('signals.list -> ' + (sg.code || 'failed'));
    }

    const snapshot = {
      asOfToday: an.data.asOfToday || null,
      currentFuturePrediction: an.data.currentFuturePrediction || null,
      predictions: Array.isArray(an.data.predictions) ? an.data.predictions : [],
      backtest: Array.isArray(an.data.backtest) ? an.data.backtest : null,
      evaluationReport: an.data.evaluationReport || null,
      ovulationEstimate: an.data.ovulationEstimate || null,
      trace: an.data.trace || null,
      traceDiagnostics:
        an.data.traceDiagnostics &&
        typeof an.data.traceDiagnostics === 'object' &&
        !Array.isArray(an.data.traceDiagnostics)
          ? an.data.traceDiagnostics
          : null,
      locale: an.data.locale || locale || 'en',
      modelVersion: typeof an.data.modelVersion === 'string' ? an.data.modelVersion : null,
      activeModalityMask:
        typeof an.data.activeModalityMask === 'number' ? an.data.activeModalityMask | 0 : 0,
      suggestDisruptorPrompt: !!an.data.suggestDisruptorPrompt,
      weightShiftWidened: !!an.data.weightShiftWidened,
      mucusNarrowed: !!an.data.mucusNarrowed,
      ppgShiftDetected: !!an.data.ppgShiftDetected,
      tzJumpPrompt:
        an.data.tzJumpPrompt && typeof an.data.tzJumpPrompt === 'object'
          ? Object.assign({}, an.data.tzJumpPrompt)
          : null
    };

    if (seq !== HYDRATE_SEQ || !isSameEpoch() || !isAuthed()) {
      return E.success(200, { stale: true });
    }

    if (an.data.asOfToday && core.m && typeof core.m.syncToday === 'function') {
      core.m.syncToday(an.data.asOfToday);
    }

    if (pr && pr.ok && pr.data && typeof pr.data === 'object') {
      if (typeof applyVaultProfile === 'function') {
        applyVaultProfile(pr.data, false);
      } else {
        core.profile.name = typeof pr.data.nickname === 'string' ? pr.data.nickname : '';
        core.profile.birthday = pr.data.birthday || null;
        core.profile.weightKg = pr.data.weightKg == null ? null : pr.data.weightKg;
      }
    } else {
      noteHydrate('vault.getProfile -> ' + (pr && pr.code ? pr.code : 'failed'));
    }

    if (dp && dp.ok && dp.data && typeof dp.data === 'object') {
      if (typeof applyDevicePrefs === 'function') {
        applyDevicePrefs(dp.data);
      }
    } else {
      noteHydrate('prefs.getDevice -> ' + (dp && dp.code ? dp.code : 'failed'));
    }

    core._data.applyHydrate({
      cycles: cycles,
      daily: daily,
      journal: journal,
      signals: signals,
      predictions: predictions,
      snapshot: snapshot
    });

    return E.success(200, { cycles: cycles.length, daily: daily.length });
  } catch (e) {
    return E.internal(e && e.message ? e.message : String(e));
  }
};
