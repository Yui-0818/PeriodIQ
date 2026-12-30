/* ===== api.auth.js =====
 * Single-user encrypted vault state machine & all 18 vault.* RPC bindings.
 */
const AUTH = {
  authed: false,
  vaultState: 'booting',
  noPassphraseEnabled: false,
  bootstrapped: false,
  lockedByAutoTimeout: false,
  bootstrapError: null,
  nickname: '',
  pendingCorruptionNotice: null,
  legacyCandidates: [],
  user: null
};

let BOOTSTRAP = false;

const applyVaultProfile = function applyVaultProfile(p, alwaysProfile) {
  if (!p || typeof p !== 'object') return;
  const next = typeof p.nickname === 'string' ? p.nickname : '';
  const nextBday = p.birthday || null;
  const nextWeight = p.weightKg == null ? null : p.weightKg;
  const nextTypical =
    typeof p.typicalCycleDays === 'number' && isFinite(p.typicalCycleDays)
      ? p.typicalCycleDays
      : null;
  const nextReg =
    p.selfRegularity === 'regular' ||
    p.selfRegularity === 'moderate' ||
    p.selfRegularity === 'irregular'
      ? p.selfRegularity
      : null;
  const changed =
    core.profile.name !== next ||
    core.profile.birthday !== nextBday ||
    core.profile.weightKg !== nextWeight ||
    core.profile.typicalCycleDays !== nextTypical ||
    core.profile.selfRegularity !== nextReg;
  core.profile.name = next;
  core.profile.birthday = nextBday;
  core.profile.weightKg = nextWeight;
  core.profile.typicalCycleDays = nextTypical;
  core.profile.selfRegularity = nextReg;
  AUTH.nickname = next;
  AUTH.user = {
    nickname: next,
    birthday: core.profile.birthday,
    weightKg: core.profile.weightKg,
    typicalCycleDays: core.profile.typicalCycleDays,
    selfRegularity: core.profile.selfRegularity,
    createdAtUtc: p.createdAtUtc || null
  };
  if (alwaysProfile || changed) core.emit('profile');
};

const applyVaultStatus = function applyVaultStatus(status, opts) {
  if (!status || typeof status !== 'object') return;
  const opt = opts || {};
  const unlocked = status.vaultState === 'unlocked';
  const nextNick = unlocked && typeof status.nickname === 'string' ? status.nickname : '';
  const nickChanged = core.profile.name !== nextNick;

  AUTH.vaultState = typeof status.vaultState === 'string' ? status.vaultState : 'locked';
  AUTH.authed = unlocked;
  AUTH.noPassphraseEnabled = !!status.noPassphraseEnabled;
  AUTH.bootstrapped = !!status.bootstrapped;
  AUTH.lockedByAutoTimeout = !!status.lockedByAutoTimeout;
  AUTH.bootstrapError = null;
  AUTH.nickname = nextNick;
  AUTH.pendingCorruptionNotice =
    unlocked && typeof status.pendingCorruptionNotice === 'string'
      ? status.pendingCorruptionNotice
      : null;
  AUTH.legacyCandidates =
    AUTH.vaultState === 'legacyMigrationRequired' && Array.isArray(status.legacyCandidates)
      ? status.legacyCandidates.slice()
      : [];

  if (unlocked) {
    AUTH.user = {
      nickname: nextNick,
      birthday: core.profile.birthday || null,
      weightKg: core.profile.weightKg == null ? null : core.profile.weightKg,
      typicalCycleDays:
        core.profile.typicalCycleDays == null ? null : core.profile.typicalCycleDays,
      selfRegularity: core.profile.selfRegularity || null
    };
    core.profile.name = nextNick;
  } else {
    AUTH.user = null;
    core.profile.name = '';
    core.profile.birthday = null;
    core.profile.weightKg = null;
    core.profile.typicalCycleDays = null;
    core.profile.selfRegularity = null;
  }

  if (!opt.silent && (opt.alwaysProfile || nickChanged)) {
    core.emit('profile');
  }
};

A._syncLockedState = function syncLockedState(reason) {
  const lockReason = typeof reason === 'string' && reason ? reason : 'manual';
  AUTH.authed = false;
  AUTH.vaultState = lockReason === 'wipe' ? 'uninitialized' : 'locked';
  AUTH.noPassphraseEnabled = false;
  AUTH.lockedByAutoTimeout = lockReason === 'auto_timeout';
  AUTH.bootstrapError = null;
  AUTH.nickname = '';
  AUTH.pendingCorruptionNotice = null;
  AUTH.legacyCandidates = [];
  AUTH.user = null;
};

const signOut = function signOut(opts) {
  const opt = opts || {};
  const hadName = !!core.profile.name;
  if (core._data && typeof core._data.bumpLockEpoch === 'function') {
    core._data.bumpLockEpoch();
  }
  HYDRATE_SEQ++;
  A._hydrateNote = '';
  A._syncLockedState(opt.reason || 'manual');
  if (typeof A._resetSettings === 'function') A._resetSettings();
  try {
    core._data.clearAllSensitiveState();
  } catch (_) {}
  if (!opt.silent) {
    core.commit('api');
    if (hadName) core.emit('profile');
    core.emit('auth', A.auth.state());
  }
  return true;
};
