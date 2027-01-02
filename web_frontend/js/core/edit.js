/* ===== edit.js =====
 * Authoritative boundary editing: delegates ('start','end','clear','remove') directly
 * to core.api.cycles.applyBoundary(op, dayIso) -> hydrate -> single core.commit('cal').
 */
const FUTURE_EDIT = () => core.i18n.t('cal.futEdit');
const editNoop = (op, n, msg) => ({
  ok: false,
  op,
  n,
  msg,
  added: [],
  removed: [],
  merged: []
});

const EDIT_KIND_MAP = {
  create: 'create',
  pullStart: 'pull-start',
  trimHead: 'trim-head',
  close: 'close',
  trimTail: 'trim-tail',
  extend: 'extend',
  split: 'split',
  delete: 'delete'
};

const editSig = () =>
  CYC.map(c => [c.id, c.s, c.e, c.note || ''].join(':')).sort().join('|');

const editNote = msg => {
  api._hydrateNote = api._hydrateNote ? api._hydrateNote + '; ' + msg : msg;
};

const editApplied = h => !!(h && h.ok && !(h.data && h.data.stale));

const editHydrate = async function editHydrate() {
  try {
    return await api.hydrate();
  } catch (e) {
    return {
      ok: false,
      status: 0,
      code: 'INTERNAL_ERROR',
      message: e && e.message ? e.message : String(e)
    };
  }
};

const editStale = (op, n) => ({
  ok: false,
  stale: true,
  op,
  n,
  msg: '',
  added: [],
  removed: [],
  merged: []
});

const edit = async function edit(op, n) {
  if (op !== 'start' && op !== 'end' && op !== 'clear' && op !== 'remove') {
    return editNoop(op, n, core.i18n.t('cal.unknownOp'));
  }
  if (typeof n !== 'number' || !Number.isInteger(n)) {
    return editNoop(op, n, core.i18n.t('cal.editRejected'));
  }
  if (n > m.TODAY) {
    return editNoop(op, n, FUTURE_EDIT());
  }
  const dayIso = iso(n);
  if (!dayIso) {
    return editNoop(op, n, core.i18n.t('cal.editRejected'));
  }

  const ok =
    typeof captureAuthGuard === 'function'
      ? captureAuthGuard()
      : typeof core !== 'undefined' && core._data && typeof core._data.captureAuthGuard === 'function'
        ? core._data.captureAuthGuard()
        : () => true;
  const before = days();
  let res;
  try {
    res = await api.cycles.applyBoundary(op, dayIso);
  } catch (_) {
    return ok() ? editNoop(op, n, core.i18n.t('cal.editRejected')) : editStale(op, n);
  }
  if (!ok()) {
    return editStale(op, n);
  }

  if (!res || !res.ok) {
    return editNoop(
      op,
      n,
      res && res.message ? res.message : core.i18n.t('cal.editRejected')
    );
  }

  const data = res.data;
  if (!data || !data.applied) {
    const noopMsg =
      (data && data.noopKey && core.i18n.t(data.noopKey)) ||
      (data && data.noopErrorCode && core.errors.text(data.noopErrorCode)) ||
      core.i18n.t('cal.editRejected');
    return editNoop(op, n, noopMsg);
  }

  const h = await editHydrate();
  if (!ok()) {
    return editStale(op, n);
  }
  let stale = false;
  if (!editApplied(h)) {
    stale = true;
    editNote(
      h && h.ok
        ? 'edit hydrate superseded; local state may be stale'
        : 'edit hydrate after write failed: ' + (h && h.code ? h.code : 'unknown')
    );
  }

  commit('cal');
  const after = days();
  const out = {
    ok: true,
    op,
    kind: EDIT_KIND_MAP[data.kind] || data.kind || 'create',
    n,
    merged: [],
    added: [...after].filter(d => !before.has(d)).sort((a, b) => a - b),
    removed: [...before].filter(d => !after.has(d)).sort((a, b) => a - b),
    msg: ''
  };
  if (stale) out.stale = true;
  return out;
};
