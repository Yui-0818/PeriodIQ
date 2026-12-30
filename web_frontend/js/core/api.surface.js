/* ===== api.surface.js =====
 * Shared api surface (journal 1000-code-point API, moodTags 18-tag vocabulary,
 * isPeriodDay, importBytes 8 MiB gate) and real kernel initialization.
 */
const MOOD_TAGS = {
  mood: ['calm', 'happy', 'energetic', 'steady', 'irritable', 'anxious', 'sad', 'sensitive'],
  body: [
    'cramps',
    'headache',
    'bloating',
    'back_ache',
    'tender_breasts',
    'fatigue',
    'nausea',
    'cravings',
    'acne',
    'insomnia'
  ]
};
const MOOD_TAG_ID_MAX_CHARS = 24;

const emptyPredictions = function emptyPredictions() {
  return {
    available: false,
    ovulation_date: null,
    ovulation_window: null,
    less_certain_windows: [],
    predicted_period_windows: []
  };
};

A._mode = 'real';
A._version = '';
A._hydrateNote = '';

A.journal = {
  limit: 1000,
  get: function (n) {
    const r = core._data.journalGet(n);
    return { id: r && r.id != null ? r.id : null, note: r ? r.note : '', has: !!r };
  },
  range: function (fromN, toN) {
    return core._data
      .journalRange(fromN, toN)
      .map(function (r) {
        return {
          n: r.n,
          id: r.id == null ? null : r.id,
          note: typeof r.note === 'string' ? r.note : ''
        };
      })
      .sort(function (a, b) {
        return b.n - a.n;
      });
  },
  countNote: function (t) {
    return typeof t === 'string' ? Array.from(t).length : 0;
  },
  truncate: function (t) {
    return typeof t === 'string' ? Array.from(t).slice(0, A.journal.limit).join('') : '';
  },
  writable: function (n) {
    return n === core.m.TODAY;
  },
  list: function (from, to) {
    const params = {};
    if (from) params.from = from;
    if (to) params.to = to;
    return rpc('journal.list', params);
  },
  fetchGet: function (recordDate) {
    return rpc('journal.get', { recordDate: recordDate });
  },
  put: function (n, note) {
    return safe(function () {
      if (typeof n !== 'number' || !Number.isInteger(n)) {
        return E.fromBridge({ code: 'VALIDATION_ERROR', message: 'Invalid date.' });
      }
      let date = null;
      try {
        date = core._data.iso(n);
      } catch (_) {
        date = null;
      }
      if (!date) {
        return E.fromBridge({ code: 'VALIDATION_ERROR', message: 'Invalid date.' });
      }
      const text = note == null ? '' : String(note);
      const ok =
        core._data && typeof core._data.captureAuthGuard === 'function'
          ? core._data.captureAuthGuard()
          : () => true;
      return rpc('journal.save', { recordDate: date, note: text }).then(function (r) {
        if (!ok()) {
          return E.fromBridge({ code: 'UNAUTHORIZED', message: 'Request superseded by lock.' });
        }
        if (!r || !r.ok) return r;
        const payload = r.data || {};
        const jRow = payload.journal
          ? payload.journal
          : { recordDate: date, note: null };
        if (!journalMirror(n, jRow)) return E.badResponse(r.status);
        core.commit('api');
        return r;
      });
    });
  }
};

A.moodTags = {
  limit: 8,
  list: function () {
    return { mood: MOOD_TAGS.mood.slice(), body: MOOD_TAGS.body.slice() };
  },
  validate: function (ids) {
    const fail = function () {
      return { ok: false, message: E.text('VALIDATION_ERROR') };
    };
    if (!Array.isArray(ids)) return fail();
    if (ids.length > A.moodTags.limit) return fail();
    const seen = Object.create(null);
    for (let i = 0; i < ids.length; i++) {
      const id = ids[i];
      if (typeof id !== 'string') return fail();
      if (Array.from(id).length > MOOD_TAG_ID_MAX_CHARS) return fail();
      if (MOOD_TAGS.mood.indexOf(id) < 0 && MOOD_TAGS.body.indexOf(id) < 0) return fail();
      if (seen[id]) return fail();
      seen[id] = 1;
    }
    return { ok: true };
  }
};

A.isPeriodDay = function (n) {
  return n != null && !!core.m.cycAt(n);
};

A.importBytes = 8 * 1024 * 1024;

installReal();
core._data.recompute();
