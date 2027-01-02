/* ===== state.js =====
 * Global in-memory state and date/cycle derivations: CYC/DAILY/JOURNAL/PRED/P/LOG/profile/SNAPSHOT,
 * dynamic TODAY with syncToday, V4-I03 invariants, de-gendered ovulation_window/ovWin,
 * and synchronous clearAllSensitiveState().
 */
const root = document.documentElement,
  mqReduce =
    typeof matchMedia === 'function' ? matchMedia('(prefers-reduced-motion:reduce)') : null,
  _reduceHooks = [],
  onReduceChange = fn => {
    if (typeof fn === 'function') _reduceHooks.push(fn);
  },
  clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)),
  rnd = (i, k = 1) => {
    const x = Math.sin(i * 127.1 + k * 311.7) * 43758.5453;
    return x - Math.floor(x);
  },
  buzz = p => {
    try {
      navigator.userActivation &&
        navigator.userActivation.hasBeenActive &&
        navigator.vibrate &&
        navigator.vibrate(p);
    } catch (_) {}
  };

let reduce = !!(mqReduce && mqReduce.matches);
const _handleReduceChange = e => {
  const next = !!(e && e.matches);
  if (next === reduce) return;
  reduce = next;
  for (let i = 0; i < _reduceHooks.length; i++) {
    try {
      _reduceHooks[i](next);
    } catch (_) {}
  }
};
if (mqReduce) {
  if (typeof mqReduce.addEventListener === 'function') {
    mqReduce.addEventListener('change', _handleReduceChange);
  } else if (typeof mqReduce.addListener === 'function') {
    mqReduce.addListener(_handleReduceChange);
  }
}

// ================= one cycle model for the whole app (whole days, UTC) =================
const DAY = 864e5,
  toN = (y, mo, d) => Math.floor(Date.UTC(y, mo, d) / DAY),
  dOf = n => new Date(n * DAY),
  fmt = (n, o) => dOf(n).toLocaleDateString('en', Object.assign({ timeZone: 'UTC' }, o)),
  wallTodayN = () => {
    const d = new Date();
    return toN(d.getFullYear(), d.getMonth(), d.getDate());
  },
  MN = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'
  ],
  FL = ['', 'Spotting', 'Light', 'Medium', 'Heavy'],
  PW = [
    'None', 'Mild', 'Mild', 'Mild', 'Moderate', 'Moderate',
    'Moderate', 'Strong', 'Strong', 'Severe', 'Severe'
  ];

let todayN = wallTodayN();

// ---- cycle INTERVALS are the only local truth: {id,s,e|null}. e=null means "ongoing" (covers through TODAY).
// ---- Ovulation, ovulation window, less-certain days and predicted periods are NEVER computed by the UI:
//      they come from core.api.predictions() / analysis.snapshot.
const iso = n => dOf(n).toISOString().slice(0, 10),
  un = s => {
    const a = String(s || '').split('-').map(Number);
    return a.length == 3 && a.every(Number.isFinite) ? toN(a[0], a[1] - 1, a[2]) : null;
  },
  tierOf = v => (v <= 2 ? 1 : v <= 4 ? 2 : v <= 7 ? 3 : 4),
  lvOf = [0, 1, 3, 6, 9],
  endOf = c => (c.e == null ? todayN : c.e);

const CYC = [],
  DAILY = {},
  JOURNAL = {},
  SIGNALS = { tz_offset_min: {}, cervical_mucus: {}, ppg_rhr: {} },
  // Reserved for future UI consumption; currently unhydrated and synchronously cleared on lock (BRG-012).
  WEIGHT_LOGS = [],
  PRED = [],
  P = new Set(),
  LOG = {},
  profile = {
    name: '',
    birthday: null,
    weightKg: null,
    typicalCycleDays: null,
    selfRegularity: null
  };
let uid = 1,
  duid = 1,
  juid = 1,
  psig = '';

const cycAt = n => CYC.find(c => n >= c.s && n <= endOf(c)) || null,
  days = () => {
    const s = new Set();
    CYC.forEach(c => {
      for (let d = c.s; d <= endOf(c); d++) s.add(d);
    });
    return s;
  },
  sigOf = () => [...P].sort((a, b) => a - b).join();

const m = {
  DAY,
  toN,
  dOf,
  fmt,
  MN,
  FL,
  PW,
  P,
  LOG,
  M: {},
  CYC,
  DAILY,
  SIGNALS,
  WEIGHT_LOGS,
  v2Meta: {
    modelVersion: null,
    activeModalityMask: 0,
    suggestDisruptorPrompt: false,
    weightShiftWidened: false,
    mucusNarrowed: false,
    ppgShiftDetected: false,
    tzJumpPrompt: null
  },
  mucusAt: n => {
    const rec = SIGNALS.cervical_mucus[n];
    return rec && typeof rec.valueText === 'string' ? rec.valueText : null;
  },
  endOf,
  cycAt,
  tierOf,
  lvOf,
  seg: { ov: null, ovWin: null, lc: [], pred: [] }
};
Object.defineProperty(m, 'TODAY', {
  get: () => todayN,
  enumerable: true
});

// ================= data-layer internal bridge (not page API) =================
const api = {},
  providers = {},
  recomputeHooks = [],
  lockScrubHooks = new Map();
let resetHook = null,
  hydrateSeqHook = null,
  lockEpoch = 0;

const getLockEpoch = () => lockEpoch;
const bumpLockEpoch = () => ++lockEpoch;
const captureEpoch = () => {
  const epoch = lockEpoch;
  return () => epoch === lockEpoch;
};
const captureAuthGuard = () => {
  const epoch = lockEpoch;
  return () =>
    epoch === lockEpoch &&
    !!(
      typeof core !== 'undefined' &&
      core &&
      core.api &&
      core.api.auth &&
      typeof core.api.auth.state === 'function' &&
      core.api.auth.state().authed
    );
};
const registerLockScrub = (id, fn) => {
  if (typeof id === 'string' && id && typeof fn === 'function') {
    lockScrubHooks.set(id, fn);
  }
};
const runLockScrubs = reason => {
  lockScrubHooks.forEach(fn => {
    try {
      fn(reason);
    } catch (_) {}
  });
};

const CJK_FALLBACK_STACK =
  "'Microsoft YaHei UI','PingFang SC','Noto Sans CJK SC',system-ui,sans-serif";
// Shared Canvas font helper (M5/M6): clamps synthetic bold for desktop zh-CN while keeping CJK fallbacks.
const canvasFont = function canvasFont(weight, sizePx, family, opts) {
  const o = opts || {};
  const isShell =
    typeof document !== 'undefined' &&
    document.body &&
    document.body.classList &&
    document.body.classList.contains('piq-shell');
  const lang =
    typeof document !== 'undefined' && document.documentElement && document.documentElement.lang
      ? document.documentElement.lang
      : '';
  const isZh = lang.toLowerCase().indexOf('zh') === 0;
  let w = Number(weight) || 400;
  if (isShell && isZh && o.cjk !== false) {
    w = w >= 700 ? 700 : 400;
  }
  const sz =
    typeof sizePx === 'number' && isFinite(sizePx) ? sizePx + 'px' : String(sizePx || '12px');
  if (o.cjk === false) {
    return w + ' ' + sz + ' ' + (family || 'Inter,sans-serif');
  }
  const fam = family
    ? family.indexOf('Microsoft YaHei UI') >= 0
      ? family
      : family.indexOf('system-ui') >= 0
        ? family.replace('system-ui', CJK_FALLBACK_STACK.replace(',system-ui,sans-serif', ',system-ui'))
        : family + ',' + CJK_FALLBACK_STACK
    : 'Inter,' + CJK_FALLBACK_STACK;
  return w + ' ' + sz + ' ' + fam;
};

const nowStamp = () => new Date().toISOString().slice(0, 19).replace('T', ' ');
const nextCycleId = () => uid++,
  nextDailyId = () => duid++;

const parse = function parse(p) {
  const S = { ov: null, ovWin: null, lc: [], pred: [] };
  if (!p) return S;
  S.ov = un(p.ovulation_date || p.ovulationDay);
  const ow = p.ovulation_window || p.ovulationWindow;
  const owStart = ow ? un(ow.start || ow.windowStart) : null;
  const owEnd = ow ? un(ow.end || ow.windowEnd) : null;
  if (owStart != null && owEnd != null) {
    const owOv = un(ow.ovulationDay || ow.ovulation_date);
    S.ovWin = {
      s: owStart,
      e: owEnd,
      ov: owOv != null ? owOv : S.ov,
      sigmaDays: typeof ow.sigmaDays === 'number' && isFinite(ow.sigmaDays) ? ow.sigmaDays : null,
      confidence: typeof ow.confidence === 'number' && isFinite(ow.confidence) ? ow.confidence : null
    };
  }
  // less-certain windows keep the service's phase/basis (missing -> null); predicted periods only need {s,e}
  const wins = (a, o, meta) =>
    (a || []).forEach(w => {
      const ws = w && (w.start || (w.range && w.range.start));
      const we = w && (w.end || (w.range && w.range.end));
      if (w && un(ws) != null && un(we) != null) {
        o.push(
          meta
            ? {
                s: un(ws),
                e: un(we),
                phase: w.phase || null,
                basis: w.basis == null ? null : w.basis
              }
            : { s: un(ws), e: un(we) }
        );
      }
    });
  wins(p.less_certain_windows || p.lessCertainWindows, S.lc, 1);
  wins(p.predicted_period_windows || p.predictedPeriodWindows, S.pred);
  return S;
};

// ---- hydrate: the ONE loading entry for the real data layer.
let HP = null,
  SNAPSHOT = null;

const applyHydrate = function applyHydrate(h) {
  const c = (h && h.cycles) || [],
    d = (h && h.daily) || [],
    j = (h && h.journal) || [],
    sigs = (h && h.signals) || [],
    wlogs = (h && h.weightLogs) || [];
  CYC.length = 0;
  c.slice()
    .sort((a, b) => a.s - b.s || (a.id || 0) - (b.id || 0))
    .forEach(x =>
      CYC.push({
        id: x.id,
        s: x.s,
        e: x.e == null ? null : x.e,
        note: x.note || '',
        disruptorFlags:
          typeof x.disruptorFlags === 'number' && isFinite(x.disruptorFlags)
            ? x.disruptorFlags | 0
            : 0
      })
    );
  for (const k in DAILY) delete DAILY[k];
  d.forEach(r => {
    if (r.n == null) return;
    DAILY[r.n] = {
      id: r.id,
      created_at: r.created_at == null ? null : r.created_at,
      updated_at: r.updated_at == null ? null : r.updated_at,
      pain_present: !!r.pain_present,
      pain_level: r.pain_present && r.pain_level != null ? r.pain_level : null,
      flow_level: r.flow_level,
      mood_level: r.mood_level,
      mood_tags: Array.isArray(r.mood_tags) ? r.mood_tags : [],
      mood_note: ''
    };
  });
  for (const k in JOURNAL) delete JOURNAL[k];
  j.forEach(r => {
    if (!r) return;
    const n = r.n == null ? un(r.record_date) : r.n;
    if (n == null) return;
    JOURNAL[n] = {
      id: r.id == null ? null : r.id,
      note: typeof r.note === 'string' ? r.note : '',
      created_at: r.created_at == null ? null : r.created_at,
      updated_at: r.updated_at == null ? null : r.updated_at,
      record_date: typeof r.record_date === 'string' ? r.record_date : iso(n)
    };
  });
  for (const st of ['tz_offset_min', 'cervical_mucus', 'ppg_rhr']) {
    for (const k in SIGNALS[st]) delete SIGNALS[st][k];
  }
  sigs.forEach(r => {
    if (!r || !r.signalType || !SIGNALS[r.signalType]) return;
    const n = r.n == null ? un(r.recordedDate) : r.n;
    if (n == null) return;
    SIGNALS[r.signalType][n] = {
      n,
      recordedDate: r.recordedDate || iso(n),
      signalType: r.signalType,
      valueNum: typeof r.valueNum === 'number' && isFinite(r.valueNum) ? r.valueNum : null,
      valueText: typeof r.valueText === 'string' ? r.valueText : null,
      sqi: typeof r.sqi === 'number' && isFinite(r.sqi) ? r.sqi : null,
      accepted: r.accepted !== false
    };
  });
  WEIGHT_LOGS.length = 0;
  wlogs.forEach(w => {
    if (!w || typeof w !== 'object') return;
    WEIGHT_LOGS.push(Object.assign({}, w));
  });
  HP = (h && h.predictions) || null;
  SNAPSHOT = (h && h.snapshot) || null;
  if (SNAPSHOT && typeof SNAPSHOT === 'object') {
    const td = SNAPSHOT.traceDiagnostics;
    SNAPSHOT.traceDiagnostics = td && typeof td === 'object' && !Array.isArray(td) ? td : null;
  }
  m.v2Meta = {
    modelVersion: SNAPSHOT && typeof SNAPSHOT.modelVersion === 'string' ? SNAPSHOT.modelVersion : null,
    activeModalityMask:
      SNAPSHOT && typeof SNAPSHOT.activeModalityMask === 'number' ? SNAPSHOT.activeModalityMask | 0 : 0,
    suggestDisruptorPrompt: !!(SNAPSHOT && SNAPSHOT.suggestDisruptorPrompt),
    weightShiftWidened: !!(SNAPSHOT && SNAPSHOT.weightShiftWidened),
    mucusNarrowed: !!(SNAPSHOT && SNAPSHOT.mucusNarrowed),
    ppgShiftDetected: !!(SNAPSHOT && SNAPSHOT.ppgShiftDetected),
    tzJumpPrompt:
      SNAPSHOT && SNAPSHOT.tzJumpPrompt && typeof SNAPSHOT.tzJumpPrompt === 'object'
        ? Object.assign({}, SNAPSHOT.tzJumpPrompt)
        : null
  };
  uid = c.reduce((mx, x) => Math.max(mx, (x.id || 0) + 1), 1);
  duid = d.reduce((mx, x) => Math.max(mx, (Number(x.id) || 0) + 1), 1);
  juid = j.reduce((mx, x) => {
    const v = x && x.id;
    const id =
      typeof v === 'number' || (typeof v === 'string' && v.trim() !== '') ? Number(v) : NaN;
    return Number.isFinite(id) ? Math.max(mx, id + 1) : mx;
  }, 1);
};

// ---- journal store accessors (JOURNAL stays private; the api modules only call these, never the map).
const journalGet = function journalGet(n) {
  const r = JOURNAL[n];
  return r ? Object.assign({}, r) : null;
};
const journalRange = function journalRange(from, to) {
  if (from == null || to == null || from > to) return [];
  const out = [];
  Object.keys(JOURNAL)
    .map(Number)
    .filter(n => n >= from && n <= to)
    .sort((a, b) => a - b)
    .forEach(n => out.push(Object.assign({ n }, JOURNAL[n])));
  return out;
};
const journalPut = function journalPut(n, row) {
  if (row == null) {
    delete JOURNAL[n];
    return;
  }
  JOURNAL[n] = {
    id: row.id == null ? null : row.id,
    note: typeof row.note === 'string' ? row.note : '',
    created_at: row.created_at == null ? null : row.created_at,
    updated_at: row.updated_at == null ? null : row.updated_at,
    record_date: typeof row.record_date === 'string' ? row.record_date : iso(n)
  };
};
const nextJournalId = () => juid++;

const recompute = function recompute() {
  CYC.sort((a, b) => a.s - b.s);
  P.clear();
  for (const k in LOG) delete LOG[k];
  for (const c of CYC) {
    for (let d = c.s; d <= endOf(c); d++) {
      P.add(d);
      const g = DAILY[d];
      LOG[d] = g
        ? { flow: tierOf(g.flow_level), pain: g.pain_present && g.pain_level ? g.pain_level : 0 }
        : { flow: 2, pain: 1 };
    }
  }
  const starts = CYC.map(c => c.s),
    runs = CYC.map(c => endOf(c) - c.s + 1),
    closedRuns = CYC.filter(c => c.e != null).map(c => c.e - c.s + 1);
  let avg = 28;
  if (starts.length > 1) {
    const iv = starts.slice(1).map((s, i) => s - starts[i]).filter(x => x >= 7 && x <= 90);
    if (iv.length) avg = clamp(Math.round(iv.reduce((a, b) => a + b, 0) / iv.length), 21, 45);
  }
  const plen = closedRuns.length
      ? Math.max(3, Math.round(closedRuns.reduce((a, b) => a + b, 0) / closedRuns.length)) || 6
      : Math.max(3, Math.round(runs.reduce((a, b) => a + b, 0) / Math.max(1, runs.length))) || 6,
    S = (m.seg = parse(typeof api.predictions === 'function' ? api.predictions() : HP)),
    all = [...starts];
  const nw = S.pred.find(w => w.s > todayN);
  if (nw) all.push(nw.s);
  const rng = w => {
      const a = [];
      for (let d = w.s; d <= w.e; d++) a.push(d);
      return a;
    },
    pred = new Set(S.pred.flatMap(rng)),
    ov = new Set(S.ov == null ? [] : [S.ov]),
    ovWin = new Set(S.ovWin ? rng(S.ovWin).filter(d => d !== S.ov) : []),
    cyc = [];
  if (S.ov != null) {
    const c = [...CYC].reverse().find(q => q.s < S.ov);
    if (c) {
      const pe = endOf(c);
      if (S.ov > pe + 1) cyc.push({ s: c.s, pe, ov: S.ov });
    }
  }
  m.M = {
    starts,
    all,
    avg,
    plen,
    last: starts.length ? starts[starts.length - 1] : todayN - 14,
    pred,
    ov,
    ovWin,
    cyc,
    runs,
    closedRuns
  };
  psig = sigOf();
  for (const fn of recomputeHooks) fn();
};

const adopt = function adopt() {
  if (sigOf() === psig) return;
  const ds = [...P].sort((a, b) => a - b);
  CYC.length = 0;
  let s = null,
    pv = null;
  ds.forEach(d => {
    if (pv == null || d != pv + 1) {
      if (s != null) CYC.push({ id: nextCycleId(), s, e: pv, note: '' });
      s = d;
    }
    pv = d;
  });
  if (s != null) CYC.push({ id: nextCycleId(), s, e: pv, note: '' });
  ds.forEach(d => {
    const g = LOG[d];
    if (g && !DAILY[d]) {
      DAILY[d] = {
        id: nextDailyId(),
        created_at: nowStamp(),
        updated_at: nowStamp(),
        pain_present: g.pain > 0,
        pain_level: g.pain > 0 ? g.pain : null,
        flow_level: lvOf[clamp(g.flow || 2, 1, 4)],
        mood_level: 5,
        mood_tags: [],
        mood_note: ''
      };
    }
  });
};

m.typeOf = n =>
  P.has(n)
    ? 'period'
    : m.M.pred.has(n)
      ? 'pred'
      : m.M.ov.has(n)
        ? 'ov'
        : m.M.ovWin.has(n)
          ? 'ovWin'
          : null;
m.softOf = n => m.seg.lc.some(w => n >= w.s && n <= w.e);
m.info = n => {
  let cs = null,
    ns = null;
  for (const s of m.M.all) {
    if (s <= n) cs = s;
    else {
      ns = s;
      break;
    }
  }
  return { cs, ns, cd: cs == null ? null : n - cs + 1, until: ns == null ? null : ns - n };
};
m.runIdx = (n, set) => {
  let k = 1;
  while (set.has(n - k)) k++;
  return k;
};
m.syncToday = function syncToday(asOfIso) {
  const parsed = asOfIso ? un(asOfIso) : null;
  const next = parsed != null ? parsed : wallTodayN();
  if (next === todayN) return false;
  todayN = next;
  recompute();
  return true;
};

// the cycle we are inside right now. Fields that the service did not provide are null (never filled in locally).
const cycleNow = () => {
  const S = m.seg,
    c = CYC.filter(q => q.s <= todayN).pop();
  if (!c) {
    return {
      cs: null,
      ns: null,
      cd: null,
      until: null,
      len: null,
      per: null,
      ov: null,
      os: null,
      oe: null
    };
  }
  const cs = c.s,
    pw = S.pred.find(w => w.s > todayN),
    ns = pw ? pw.s : null;
  return {
    cs,
    ns,
    cd: todayN - cs + 1,
    until: ns == null ? null : ns - todayN,
    len: ns == null ? null : ns - cs,
    per: endOf(c) - cs + 1,
    ov: S.ov == null ? null : S.ov - cs + 1,
    os: S.ovWin ? S.ovWin.s - cs + 1 : null,
    oe: S.ovWin ? S.ovWin.e - cs + 1 : null
  };
};

// records, newest first, for History.
// V4-I03: ongoing cycle (c.e == null) MUST have per: null (never 0 or elapsed run days); daily flow/pain logs still included.
const hist = () => {
  const st = m.M.starts,
    out = [];
  for (let i = st.length - 1; i >= 0; i--) {
    const c = CYC[i],
      s = c.s,
      ongoing = c.e == null,
      run = endOf(c) - s + 1,
      fl = [],
      pn = [],
      md = [],
      symSet = new Set();
    for (let k = 0; k < run; k++) {
      const g = DAILY[s + k];
      fl.push(g ? tierOf(g.flow_level) : null);
      pn.push(g ? (g.pain_present && g.pain_level ? g.pain_level : 0) : null);
      if (g) {
        if (typeof g.mood_level === 'number' && Number.isFinite(g.mood_level) && g.mood_level >= 1 && g.mood_level <= 10) {
          md.push(g.mood_level);
        }
        if (Array.isArray(g.mood_tags)) {
          for (let j = 0; j < g.mood_tags.length; j++) {
            const tag = typeof g.mood_tags[j] === 'string' ? g.mood_tags[j].trim() : '';
            if (tag) symSet.add(tag);
          }
        }
      }
    }
    const pk = pn.filter(v => v != null);
    let moodStr = '';
    if (md.length) {
      const mn = Math.min(...md);
      const mx = Math.max(...md);
      const avg = Math.round((md.reduce((a, b) => a + b, 0) / md.length) * 10) / 10;
      const avgFmt = Number.isInteger(avg) ? String(avg) : avg.toFixed(1);
      moodStr = mn === mx ? avgFmt + ' / 10' : avgFmt + ' / 10 · ' + mn + '–' + mx;
    }
    out.push({
      id: c.id,
      s,
      per: ongoing ? null : run,
      fl,
      pain: pk.length ? Math.max(0, ...pk) : null,
      mood: moodStr,
      sym: Array.from(symSet),
      disruptorFlags: c.disruptorFlags | 0,
      first: i == 0
    });
  }
  const ns = m.info(todayN).ns;
  out.forEach((o, i) => {
    const rawLen = i > 0 ? out[i - 1].s - o.s : null;
    o.len = rawLen != null && rawLen >= 7 && rawLen <= 90 ? rawLen : null;
    o.segLen =
      i == 0
        ? Math.max(1, (ns || o.s + m.M.avg) - o.s)
        : Math.max(1, out[i - 1].s - o.s);
    o.dn = String(dOf(o.s).getUTCDate());
    o.eb =
      fmt(o.s, { month: 'short', day: 'numeric', year: 'numeric' }) +
      ' · ' +
      fmt(o.s, { weekday: 'short' });
  });
  return out;
};

// numbers for Insights: valid cycle intervals strictly 7 <= iv <= 90 (V4-I03);
// abn counts intervals outside the clinical reference band (<21 || >35) matching insights.js T0/T1.
const stats = () => {
  const st = m.M.starts,
    rawIv = st.slice(1).map((s, i) => s - st[i]),
    iv = rawIv.filter(x => x >= 7 && x <= 90),
    validIntervals = [];
  for (let i = 1; i < CYC.length; i++) {
    const len = CYC[i].s - CYC[i - 1].s;
    if (len >= 7 && len <= 90) {
      const prev = CYC[i - 1];
      validIntervals.push({
        len,
        per: prev.e == null ? null : prev.e - prev.s + 1,
        start: prev.s,
        end: CYC[i].s
      });
    }
  }
  const n = iv.length,
    closedRuns = m.M.closedRuns || [],
    avg = n ? Math.round(iv.reduce((a, b) => a + b, 0) / n) : null,
    avgPer = closedRuns.length
      ? Math.round(closedRuns.reduce((a, b) => a + b, 0) / closedRuns.length)
      : null;
  return {
    total: st.length,
    complete: n,
    iv,
    validIntervals,
    avg,
    avgPer,
    shortest: n ? Math.min(...iv) : null,
    longest: n ? Math.max(...iv) : null,
    abn: rawIv.filter(x => x < 21 || x > 35).length,
    first: st[0],
    last: st[st.length - 1],
    starts: st
  };
};

const clearAllSensitiveState = function clearAllSensitiveState() {
  CYC.length = 0;
  for (const k in DAILY) delete DAILY[k];
  for (const k in JOURNAL) delete JOURNAL[k];
  for (const st of ['tz_offset_min', 'cervical_mucus', 'ppg_rhr']) {
    for (const k in SIGNALS[st]) delete SIGNALS[st][k];
  }
  WEIGHT_LOGS.length = 0;
  PRED.length = 0;
  P.clear();
  for (const k in LOG) delete LOG[k];
  HP = null;
  if (SNAPSHOT && typeof SNAPSHOT === 'object') {
    SNAPSHOT.traceDiagnostics = null;
    SNAPSHOT.trace = null;
  }
  SNAPSHOT = null;
  m.v2Meta = {
    modelVersion: null,
    activeModalityMask: 0,
    suggestDisruptorPrompt: false,
    weightShiftWidened: false,
    mucusNarrowed: false,
    ppgShiftDetected: false,
    tzJumpPrompt: null
  };
  profile.name = '';
  profile.birthday = null;
  profile.weightKg = null;
  profile.typicalCycleDays = null;
  profile.selfRegularity = null;
  uid = 1;
  duid = 1;
  juid = 1;
  psig = '';
  recompute();
};

const _data = {
  recompute,
  nowStamp,
  iso,
  un,
  rnd,
  clamp,
  nextCycleId,
  nextDailyId,
  nextJournalId,
  applyHydrate,
  journalGet,
  journalRange,
  journalPut,
  predictions: () => HP,
  snapshot: () => SNAPSHOT,
  clearAllSensitiveState,
  resetIds() {
    uid = 1;
    duid = 1;
    juid = 1;
  },
  resetDailyIds() {
    duid = 1;
  },
  onRecompute(fn) {
    recomputeHooks.push(fn);
  },
  setResetHook(fn) {
    resetHook = fn;
  },
  setHydrateSeqHook(fn) {
    hydrateSeqHook = fn;
  },
  bumpHydrateSeq() {
    return hydrateSeqHook ? hydrateSeqHook() : 0;
  },
  getLockEpoch,
  bumpLockEpoch,
  captureEpoch,
  captureAuthGuard,
  registerLockScrub,
  runLockScrubs,
  onReduceChange,
  canvasFont
};
