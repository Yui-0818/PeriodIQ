/* ===== app.js =====
 * Event bus & commit, lazy page boot/pause, dock/tab navigation, multi-theme switch,
 * visibilitychange lifecycle sync, and synchronous 1-frame scrubOnLock on vault:locked.
 */
// ================= tiny event bus + commit =================
const pages = [],
  byId = {};
let cur = 0,
  trans = null;
const ev = {};
const on = (n, f) => (ev[n] || (ev[n] = [])).push(f),
  emit = (n, a) => {
    const list = ev[n];
    if (!list || !list.length) return;
    const snap = list.slice();
    for (let i = 0; i < snap.length; i++) {
      try {
        snap[i](a);
      } catch (_) {}
    }
  };
const dock = document.getElementById('dock'),
  tabs = dock ? [...dock.querySelectorAll('.tb')] : [],
  pill = dock ? dock.querySelector('.pill') : null;
const badge = (i, v) =>
  tabs[i] && (v ? tabs[i].setAttribute('data-new', '') : tabs[i].removeAttribute('data-new'));

const commit = function commit(src) {
  if (src !== 'cal' && src !== 'today' && src !== 'api') adopt();
  recompute();
  pages.forEach((p, i) => {
    if (p.id !== src) {
      p.dirty = true;
      if (i !== cur && p.id !== 'you' && p.id !== 'cal') badge(i, true);
    }
  });
  emit('model', { src });
};

const resetData = function resetData() {
  if (resetHook) resetHook();
  for (const k in JOURNAL) delete JOURNAL[k];
  juid = 1;
  profile.name = '';
  profile.birthday = null;
  profile.weightKg = null;
  recompute();
  pages.forEach(p => {
    if (p.id !== 'you') p.dirty = true;
  });
  [0, 2, 3].forEach(i => badge(i, true));
  emit('profile');
};

const clearRoll = function clearRoll(el) {
  if (!el) return;
  try {
    if (el.children) {
      Array.from(el.children).forEach(ch => {
        if (typeof ch.getAnimations === 'function') {
          ch.getAnimations().forEach(a => {
            a.onfinish = null;
            a.cancel();
          });
        }
      });
    }
    if (typeof el.getAnimations === 'function') {
      el.getAnimations().forEach(a => {
        a.onfinish = null;
        a.cancel();
      });
    }
  } catch (_) {}
  el.textContent = '';
  delete el._h;
};
if (typeof _data !== 'undefined' && _data && !_data.clearRoll) {
  _data.clearRoll = clearRoll;
}
if (typeof core !== 'undefined' && core && !core.clearRoll) {
  core.clearRoll = clearRoll;
}

// ================= synchronous 1-frame vault:locked scrub =================
const scrubOnLock = function scrubOnLock(reason) {
  if (typeof core !== 'undefined' && core && !core.clearRoll) {
    core.clearRoll = clearRoll;
  }
  const lockReason = typeof reason === 'string' && reason ? reason : 'manual';
  // 1) Bump LOCK_EPOCH and HYDRATE_SEQ so any in-flight RPC/hydrate cannot resurrect state after lock.
  try {
    if (typeof core !== 'undefined' && core._data && core._data.bumpLockEpoch) {
      core._data.bumpLockEpoch();
    } else if (typeof bumpLockEpoch === 'function') {
      bumpLockEpoch();
    }
    if (typeof core !== 'undefined' && core._data && core._data.bumpHydrateSeq) {
      core._data.bumpHydrateSeq();
    } else if (_data && _data.bumpHydrateSeq) {
      _data.bumpHydrateSeq();
    }
  } catch (_) {}

  // 2) Wipe all sensitive in-memory cycle/daily/journal/prediction/profile state.
  try {
    if (typeof core !== 'undefined' && core._data && core._data.clearAllSensitiveState) {
      core._data.clearAllSensitiveState();
    } else {
      clearAllSensitiveState();
    }
  } catch (_) {}

  // 3) Reset A._settings, hydrate note, and auth state synchronously.
  try {
    if (typeof core !== 'undefined' && core.api) {
      core.api._hydrateNote = '';
      if (typeof core.api._resetSettings === 'function') core.api._resetSettings();
      if (typeof core.api._syncLockedState === 'function') core.api._syncLockedState(lockReason);
    }
  } catch (_) {}

  // 4) True lock-screen hibernation (V4-D12): pause rAFs, stop fx/prewarm, close tiltPort, cancel readRaf.
  try {
    if (typeof cancelPrewarm === 'function') cancelPrewarm();
    if (typeof fxStop === 'function') fxStop();
    if (typeof closeTiltPort === 'function') closeTiltPort();
    if (typeof PIQPerf !== 'undefined' && typeof PIQPerf.cancelPendingReads === 'function') {
      PIQPerf.cancelPendingReads();
    }
    if (trans) {
      try {
        trans.finish();
      } catch (_) {}
    }
    pages.forEach(p => {
      if (p && p.booted) setRun(p, false);
    });
  } catch (_) {}

  // 5) Close all open sheets, dialogs, PPG capture overlay, and import overlays synchronously.
  try {
    if (typeof core !== 'undefined' && core.ppg && typeof core.ppg.scrub === 'function') {
      core.ppg.scrub();
    }
    const tzBanner = document.getElementById('tz-banner');
    if (tzBanner) tzBanner.hidden = true;
    const tzRow = document.getElementById('tz-row');
    if (tzRow) tzRow.hidden = true;
    const overdueRow = document.getElementById('overdue-row');
    if (overdueRow) overdueRow.hidden = true;
    const driftBtn = document.getElementById('drift-trigger');
    if (driftBtn) {
      driftBtn.hidden = true;
      driftBtn.setAttribute('aria-expanded', 'false');
    }
    const todayLogBtn = document.getElementById('today-log-btn');
    if (todayLogBtn) todayLogBtn.dataset.logged = 'false';
    const todayLogNum = document.getElementById('today-log-num');
    if (todayLogNum) todayLogNum.textContent = '';
    const ppgWrap = document.getElementById('ppg-entry-wrap');
    if (ppgWrap) ppgWrap.hidden = true;
    const ppgBtn = document.getElementById('ppg-trigger');
    if (ppgBtn) {
      ppgBtn.hidden = true;
      ppgBtn.dataset.measured = 'false';
    }
    const ppgBpmNum = document.getElementById('ppg-bpm-num');
    if (ppgBpmNum) {
      ppgBpmNum.hidden = true;
      ppgBpmNum.textContent = '';
    }
    const k1Overdue = document.getElementById('k1-overdue-cta');
    if (k1Overdue) k1Overdue.hidden = true;
    const k1Prior = document.getElementById('k1-prior-note');
    if (k1Prior) k1Prior.hidden = true;
    const dBox = document.getElementById('disrupt-box');
    if (dBox) dBox.hidden = true;
    const dPanel = document.getElementById('disrupt-panel');
    if (dPanel) dPanel.hidden = true;
    const dToggle = document.getElementById('disrupt-toggle');
    if (dToggle) dToggle.setAttribute('aria-expanded', 'false');
    document.querySelectorAll('.d-pill').forEach(el => el.setAttribute('aria-pressed', 'false'));
    const mBox = document.getElementById('mucus-box');
    if (mBox) mBox.hidden = true;
    const mTog = document.getElementById('mucus-tog');
    if (mTog) mTog.setAttribute('aria-pressed', 'false');
    const mGx = document.getElementById('mucus-gx');
    if (mGx) mGx.classList.remove('on');
    const mPop = document.getElementById('mucus-info-pop');
    if (mPop) mPop.hidden = true;
    const mBtn = document.getElementById('mucus-info-btn');
    if (mBtn) mBtn.setAttribute('aria-expanded', 'false');
    const orbPanel = document.getElementById('orb-cal-panel');
    if (orbPanel) orbPanel.hidden = true;
    const orbBtn = document.getElementById('orb-cal-btn');
    if (orbBtn) {
      orbBtn.setAttribute('aria-expanded', 'false');
      orbBtn.classList.remove('is-set');
    }
    const ppgOptPop = document.getElementById('ppg-optin-info-pop');
    if (ppgOptPop) ppgOptPop.hidden = true;
    const ppgOptBtn = document.getElementById('ppg-optin-info-btn');
    if (ppgOptBtn) ppgOptBtn.setAttribute('aria-expanded', 'false');
    const tiltPop = document.getElementById('tilt-info-pop');
    if (tiltPop) tiltPop.hidden = true;
    const tiltBtn = document.getElementById('tilt-info-btn');
    if (tiltBtn) tiltBtn.setAttribute('aria-expanded', 'false');
    const trBtn = document.getElementById('x-trace-btn');
    if (trBtn) trBtn.setAttribute('aria-expanded', 'false');
    const trBody = document.getElementById('x-trace-body');
    if (trBody) {
      trBody.hidden = true;
      trBody.textContent = '';
    }
    document.querySelectorAll('.mucus-seg').forEach(el => el.setAttribute('aria-pressed', 'false'));
    document.querySelectorAll('[data-s1-days], [data-s1-reg]').forEach(el => el.setAttribute('aria-pressed', 'false'));
    const insNotesBtn = document.getElementById('ins-v2-btn');
    if (insNotesBtn) {
      insNotesBtn.hidden = true;
      insNotesBtn.setAttribute('aria-expanded', 'false');
    }
    const insNotes = document.getElementById('ins-v2-notes');
    if (insNotes) {
      insNotes.hidden = true;
      insNotes.textContent = '';
    }
    const rhrSec = document.getElementById('ins-rhr-sec');
    if (rhrSec) rhrSec.hidden = true;
    const rhrPop = document.getElementById('rhr-info-pop');
    if (rhrPop) rhrPop.hidden = true;
    const rhrInfoBtn = document.getElementById('rhr-info-btn');
    if (rhrInfoBtn) rhrInfoBtn.setAttribute('aria-expanded', 'false');
    ['rhr-ht', 'rhr-strip', 'rhr-t1', 'rhr-t2', 'rhr-cap'].forEach(id => {
      const el = document.getElementById(id);
      if (el) clearRoll(el);
    });
    const rhrTip = document.getElementById('rhr-tip');
    if (rhrTip) rhrTip.classList.add('x-off');
    const rhrCv = document.getElementById('rhr-chart');
    if (rhrCv && rhrCv.getContext) {
      const rc = rhrCv.getContext('2d');
      if (rc) {
        rc.setTransform(1, 0, 0, 1, 0, 0);
        rc.clearRect(0, 0, rhrCv.width, rhrCv.height);
      }
    }
    const dpw = document.getElementById('dpw');
    if (dpw) dpw.classList.remove('open', 'dp-closing');
    const cf = document.getElementById('cf');
    if (cf) {
      cf.hidden = true;
      cf.setAttribute('aria-hidden', 'true');
    }
    const ed = document.getElementById('ed');
    if (ed) ed.classList.remove('open');
    document.querySelectorAll('#pg-you .sat.open, #pg-you .sat.closing').forEach(sat => {
      sat.classList.remove('open', 'closing');
      const face = sat.querySelector('.face');
      const bd = sat.querySelector('.bd');
      if (face) {
        face.inert = false;
        face.setAttribute('aria-expanded', 'false');
      }
      if (bd) {
        bd.inert = true;
        bd.style.transform = '';
      }
    });
    const youStage = document.querySelector('#pg-you #stage');
    if (youStage) youStage.classList.remove('has-open', 'ed-on', 'morphing');
    const dlg = document.getElementById('dlg');
    if (dlg) {
      dlg.classList.remove('on');
      dlg.inert = true;
      dlg.setAttribute('aria-hidden', 'true');
    }
    document.querySelectorAll('#pg-you .sat, #pg-you #pf').forEach(el => {
      el.inert = false;
    });
    const imp = document.getElementById('imp');
    if (imp) {
      imp.dataset.st = '0';
      const ip0 = document.getElementById('ip0');
      if (ip0) ip0.classList.add('on');
      ['ip1', 'ip2', 'ipa', 'ipr'].forEach(id => {
        const el = document.getElementById(id);
        if (el) el.classList.remove('on');
      });
    }
    if (typeof core !== 'undefined' && core._data && typeof core._data.runLockScrubs === 'function') {
      core._data.runLockScrubs(lockReason);
    } else if (typeof runLockScrubs === 'function') {
      runLockScrubs(lockReason);
    }
    pages.forEach(p => {
      if (p && p.booted && p.api && typeof p.api.resetView === 'function') {
        try {
          p.api.resetView();
        } catch (_) {}
      }
      if (p && p.booted) setRun(p, false);
    });
  } catch (_) {}

  // 6) Clear all input/textarea values & sensitive DOM nodes synchronously (preserve #jtoday skeleton, WCA-001).
  try {
    document
      .querySelectorAll('#app input, #app textarea, #pg-auth input, #pg-auth textarea')
      .forEach(el => {
        if (el.type === 'checkbox' || el.type === 'radio') el.checked = false;
        else el.value = '';
      });
    ['dmsg', 'dano', 'derr', 'imano', 'fline', 'ims', 'exs', 'jlist', 'jmeta', 'cfm'].forEach(
      id => {
        const el = document.getElementById(id);
        if (el) el.textContent = '';
      }
    );
  } catch (_) {}

  // 7) Make #app inert + aria-hidden='true' and show #pg-auth immediately.
  try {
    root.classList.add('x-gated');
    const appEl = document.getElementById('app');
    if (appEl) {
      appEl.setAttribute('inert', '');
      appEl.setAttribute('aria-hidden', 'true');
    }
    const pgAuth = document.getElementById('pg-auth');
    if (pgAuth) {
      pgAuth.removeAttribute('inert');
      pgAuth.setAttribute('aria-hidden', 'false');
      pgAuth.classList.remove('x-out');
      pgAuth.classList.add('x-on');
    }
  } catch (_) {}

  // 8) Reset Android predictive-back intercept to false on idle lock screen (RTD-006).
  try {
    if (typeof syncBackIntercept === 'function') syncBackIntercept();
  } catch (_) {}

  // 9) Mark pages dirty, clear dock badges, and emit auth ONLY (skip commit('api') / emit('profile')
  //    so scrubbed active page DOM/canvases are NOT immediately repainted while locked — WSEC-006).
  try {
    pages.forEach(p => {
      if (p) p.dirty = true;
    });
    for (let i = 0; i < tabs.length; i++) badge(i, false);
  } catch (_) {}
  try {
    const authSnapshot =
      typeof core !== 'undefined' && core.api && core.api.auth && core.api.auth.state
        ? core.api.auth.state()
        : {
            authed: false,
            vaultState: lockReason === 'wipe' ? 'uninitialized' : 'locked',
            lockedByAutoTimeout: lockReason === 'auto_timeout'
          };
    emit('auth', authSnapshot);
  } catch (_) {}
};

if (typeof PIQCore !== 'undefined' && PIQCore && typeof PIQCore.onEvent === 'function') {
  PIQCore.onEvent('vault:locked', payload => {
    scrubOnLock(payload && payload.reason);
  });
}

// ================= pages: lazy boot, run/pause, scrolling, staggered prewarm =================
let pwTm = 0,
  pwIdle = 0,
  lastNavAt = 0,
  lastW = innerWidth,
  imeHost = false,
  imeFocus = false,
  imeNative = false;
const syncIme = () =>
  document.body.classList.toggle('piq-ime', imeNative ? imeHost : imeHost || imeFocus);
const isProtectedPassphraseInput = el =>
  !!el &&
  ((typeof el.closest === 'function' && !!el.closest('#pg-auth')) ||
    el.id === 'secin' ||
    (el.tagName === 'INPUT' && String(el.type || '').toLowerCase() === 'password'));
window.__piqIme = onFlag => {
  const was = imeHost;
  imeNative = true;
  imeHost = !!onFlag;
  if (was && !imeHost) {
    imeFocus = false;
    const ae = document.activeElement;
    if (isTxt(ae) && !isProtectedPassphraseInput(ae)) {
      try {
        ae.blur();
      } catch (_) {}
    }
    requestAnimationFrame(() =>
      requestAnimationFrame(() => {
        const maxY = Math.max(0, document.documentElement.scrollHeight - innerHeight);
        if (window.scrollY > maxY) window.scrollTo(0, maxY);
      })
    );
  }
  syncIme();
};
const isTxt = el =>
  !!el &&
  (el.tagName === 'TEXTAREA' ||
    el.isContentEditable ||
    (el.tagName === 'INPUT' &&
      !/^(button|checkbox|radio|submit|reset|file|range|color|image|hidden)$/i.test(el.type)));
document.addEventListener('focusin', e => {
  if (isTxt(e.target)) {
    imeFocus = true;
    syncIme();
  }
});
document.addEventListener('focusout', () =>
  setTimeout(() => {
    imeFocus = isTxt(document.activeElement);
    syncIme();
  }, 60)
);

const isLockedOrHidden = () => {
  if (document.hidden || root.classList.contains('x-gated')) return true;
  const g = document.getElementById('pg-auth');
  if (g && g.classList.contains('x-on')) return true;
  if (
    typeof core !== 'undefined' &&
    core.api &&
    core.api.auth &&
    typeof core.api.auth.state === 'function'
  ) {
    return !core.api.auth.state().authed;
  }
  return false;
};
const canPrewarm = () => {
  if (isLockedOrHidden() || trans || document.documentElement.classList.contains('piq-boot')) {
    return false;
  }
  return performance.now() - lastNavAt >= 1050;
};
const cancelPrewarm = () => {
  clearTimeout(pwTm);
  pwTm = 0;
  if (pwIdle && typeof window.cancelIdleCallback === 'function') {
    window.cancelIdleCallback(pwIdle);
  }
  pwIdle = 0;
};
const schedulePrewarm = (delay = 650) => {
  cancelPrewarm();
  if (isLockedOrHidden() || !pages.some(p => !p.booted)) return;
  pwTm = setTimeout(() => {
    pwTm = 0;
    if (isLockedOrHidden()) return;
    const idle = window.requestIdleCallback
      ? cb => {
          pwIdle = requestIdleCallback(cb, { timeout: 600 });
        }
      : cb => {
          pwTm = setTimeout(cb, 32);
        };
    const step = () => {
      pwIdle = 0;
      if (isLockedOrHidden()) return;
      if (!canPrewarm()) {
        if (!document.documentElement.classList.contains('piq-boot') && pages.some(p => !p.booted)) {
          schedulePrewarm(700);
        }
        return;
      }
      const p = pages.find(q => !q.booted);
      if (!p) return;
      const prev = {
        disp: p.el.style.display,
        vis: p.el.style.position,
        pe: p.el.style.pointerEvents,
        z: p.el.style.zIndex,
        v: p.el.style.visibility
      };
      p.el.style.visibility = 'hidden';
      p.el.style.position = 'fixed';
      p.el.style.inset = '0';
      p.el.style.pointerEvents = 'none';
      p.el.style.zIndex = '-1';
      p.el.style.display = 'block';
      try {
        boot(p);
        p.api && p.api.size && p.api.size();
        p._sw = innerWidth;
        p._sh = innerHeight;
        p._visSized = p.el.offsetWidth > 0 && p.el.offsetHeight > 0;
      } finally {
        setRun(p, false);
        p.el.style.display = prev.disp;
        p.el.style.visibility = prev.v;
        p.el.style.position = prev.vis;
        p.el.style.inset = '';
        p.el.style.pointerEvents = prev.pe;
        p.el.style.zIndex = prev.z;
      }
      if (pages.some(q => !q.booted)) pwTm = setTimeout(() => idle(step), 320);
    };
    idle(step);
  }, delay);
};

let lastSyncedReducedMotion = null;
const syncReducedMotionToHost = (force = false) => {
  if (
    typeof core === 'undefined' ||
    !core.api ||
    !core.api.auth ||
    typeof core.api.auth.state !== 'function' ||
    !core.api.auth.state().authed
  ) {
    return;
  }
  if (!core.api.prefs || typeof core.api.prefs.setDevice !== 'function') return;
  const val = !!reduce;
  if (!force && lastSyncedReducedMotion === val) return;
  lastSyncedReducedMotion = val;
  try {
    const p = core.api.prefs.setDevice({ reducedMotion: val });
    if (p && typeof p.catch === 'function') p.catch(() => {});
  } catch (_) {}
};
if (typeof onReduceChange === 'function') {
  onReduceChange(next => {
    emit('reduce', !!next);
    if (next) emit('tilt', { x: 0.5, y: 0.5 });
    syncReducedMotionToHost(true);
  });
}

on('auth', a => {
  if (a && a.authed) {
    syncReducedMotionToHost(true);
    const p = pages[cur];
    if (p && p.booted) {
      setRun(p, true);
      if (p.api) {
        try {
          if (typeof p.api.size === 'function') p.api.size();
          if (typeof p.api.refresh === 'function') {
            p.dirty = false;
            p.api.refresh();
          }
        } catch (_) {}
      }
    }
    tiltRetryCount = 0;
    requestTiltPortSync();
    const ok =
      typeof core !== 'undefined' && core._data && typeof core._data.captureAuthGuard === 'function'
        ? core._data.captureAuthGuard()
        : () => !isLockedOrHidden();
    if (
      typeof core !== 'undefined' &&
      core.api &&
      core.api.signals &&
      typeof core.api.signals.reportTimezone === 'function'
    ) {
      core.api.signals
        .reportTimezone(-new Date().getTimezoneOffset())
        .then(res => {
          if (!ok()) return;
          if (res && res.ok && res.data && res.data.promptPending) {
            core.api.hydrate().then(
              () => {
                if (ok()) commit('api');
              },
              () => {}
            );
          }
        })
        .catch(() => {});
    }
    schedulePrewarm(400);
  } else {
    lastSyncedReducedMotion = null;
    cancelPrewarm();
    closeTiltPort();
    emit('tilt', { x: 0.5, y: 0.5 });
    pages.forEach(p => {
      if (p && p.booted) setRun(p, false);
    });
  }
  syncBackIntercept();
});
on('model', () => {
  if (!isLockedOrHidden()) schedulePrewarm(400);
});
window.__piqTilt = function (x, y) {
  if (reduce || document.hidden || trans || isLockedOrHidden()) return;
  if (!Number.isFinite(x) || !Number.isFinite(y)) return;
  const nx = clamp(0.5 + x * 0.46, 0.04, 0.96);
  const ny = clamp(0.5 + y * 0.46, 0.04, 0.96);
  emit('tilt', { x: nx, y: ny });
};
window.__piqInsets = function () {
  const p = pages[cur];
  if (p && p.booted && p.api && p.api.size && !trans) {
    p.api.size();
    p._sw = innerWidth;
    p._sh = innerHeight;
    p._visSized = p.el.offsetWidth > 0 && p.el.offsetHeight > 0;
  }
  pages.forEach((pg, idx) => {
    if (idx !== cur && pg) pg._visSized = false;
  });
};
const MAX_TILT_RETRIES = 6;
const TILT_RETRY_BACKOFF_MS = [1800, 2200, 3000, 4200, 6000, 8000];
let tiltPort = null,
  tiltPortAcked = false,
  tiltRetryTimer = 0,
  tiltRetryCount = 0;
function clearTiltRetry() {
  if (tiltRetryTimer) {
    clearTimeout(tiltRetryTimer);
    tiltRetryTimer = 0;
  }
}
function scheduleTiltRetry(delayMs) {
  if (
    tiltRetryTimer ||
    document.hidden ||
    isLockedOrHidden() ||
    (tiltPort && tiltPortAcked) ||
    tiltRetryCount >= MAX_TILT_RETRIES
  ) {
    return;
  }
  const base = TILT_RETRY_BACKOFF_MS[tiltRetryCount] || TILT_RETRY_BACKOFF_MS[TILT_RETRY_BACKOFF_MS.length - 1];
  const wait = typeof delayMs === 'number' && Number.isFinite(delayMs) ? Math.max(delayMs, base) : base;
  tiltRetryCount++;
  tiltRetryTimer = setTimeout(() => {
    tiltRetryTimer = 0;
    requestTiltPortSync();
  }, wait);
}
function requestTiltPortSync() {
  if ((tiltPort && tiltPortAcked) || document.hidden || isLockedOrHidden()) return;
  const r = document.documentElement;
  if (!r || !r.classList.contains('piq-android')) return;
  const authed =
    typeof core !== 'undefined' &&
    core.api &&
    core.api.auth &&
    typeof core.api.auth.state === 'function'
      ? !!core.api.auth.state().authed
      : false;
  if (!authed) return;
  const ok =
    typeof core !== 'undefined' && core._data && typeof core._data.captureAuthGuard === 'function'
      ? core._data.captureAuthGuard()
      : () => !isLockedOrHidden();
  if (typeof PIQCore !== 'undefined' && typeof PIQCore.invoke === 'function') {
    Promise.resolve(PIQCore.invoke('window.syncTiltPort', {}))
      .then(res => {
        if (!ok() || document.hidden || isLockedOrHidden()) return;
        const st = res && res.ok && res.result;
        if (st && st.enabled && !st.ready && !st.fallback && !tiltPortAcked) {
          scheduleTiltRetry();
        }
      })
      .catch(() => {});
  }
}
function closeTiltPort() {
  clearTiltRetry();
  tiltPortAcked = false;
  if (tiltPort) {
    try {
      tiltPort.onmessage = null;
      tiltPort.close();
    } catch (_) {}
    tiltPort = null;
  }
}
window.__piqTiltReset = function () {
  tiltRetryCount = 0;
  closeTiltPort();
};
const isTrustedTiltOrigin = o => {
  if (typeof o !== 'string') return false;
  if (o === '') return true;
  if (o === 'null') return false;
  if (window.location.origin !== 'null' && o === window.location.origin) return true;
  try {
    const u = new URL(o);
    return u.protocol === 'https:' && u.hostname === 'appassets.androidplatform.net';
  } catch (_) {
    return false;
  }
};
window.addEventListener('message', e => {
  if (!e || e.data !== 'piq:tilt-port' || !e.ports || !e.ports[0]) return;
  if (!isTrustedTiltOrigin(e.origin)) return;
  closeTiltPort();
  const authAuthed =
    typeof core !== 'undefined' &&
    core.api &&
    core.api.auth &&
    typeof core.api.auth.state === 'function'
      ? !!core.api.auth.state().authed
      : false;
  if (document.hidden || !authAuthed) {
    try {
      e.ports[0].close();
    } catch (_) {}
    return;
  }
  tiltPort = e.ports[0];
  tiltPort.onmessage = msg => {
    const raw = msg && msg.data;
    if (typeof raw !== 'string') return;
    const sep = raw.indexOf(',');
    if (sep <= 0 || sep >= raw.length - 1) return;
    const x = Number(raw.slice(0, sep));
    const y = Number(raw.slice(sep + 1));
    if (Number.isFinite(x) && Number.isFinite(y)) window.__piqTilt(x, y);
  };
  if (typeof tiltPort.start === 'function') tiltPort.start();
  if (typeof tiltPort.postMessage === 'function') {
    try {
      tiltPort.postMessage('piq:tilt-ack');
      tiltPortAcked = true;
      tiltRetryCount = 0;
      clearTiltRetry();
    } catch (_) {
      closeTiltPort();
      scheduleTiltRetry();
    }
  }
});

const register = function register(defs) {
  if (typeof core !== 'undefined' && !core.clearRoll) {
    core.clearRoll = clearRoll;
  }
  if (typeof core !== 'undefined' && !core.state) {
    Object.defineProperty(core, 'state', {
      configurable: true,
      get: () => ({
        get reduce() {
          return reduce;
        }
      })
    });
  }
  defs.forEach(d => {
    const el = document.getElementById('pg-' + d.id),
      p = {
        id: d.id,
        el,
        pgi: el.querySelector('.pgi'),
        factory: d.factory,
        scroll: 0,
        run: false,
        pend: [],
        booted: false,
        dirty: false,
        _needsReset: false,
        api: null,
        _visSized: false,
        _sw: 0,
        _sh: 0
      };
    pages.push(p);
    byId[d.id] = p;
  });
  pages[0].el.classList.add('cur');
  boot(pages[0]);
  pages[0]._needsReset = true;
  pages[0]._sw = innerWidth;
  pages[0]._sh = innerHeight;
  pages[0]._visSized = pages[0].el.offsetWidth > 0 && pages[0].el.offsetHeight > 0;
  tabs.forEach((b, i) =>
    b.addEventListener('click', () => {
      const r = b.getBoundingClientRect();
      nav(i, { origin: { x: r.left + r.width / 2, y: r.top + r.height / 2 } });
    })
  );
  addEventListener(
    'scroll',
    () => {
      const p = pages[cur];
      if (p && p.api && !trans) p.api.setSY(window.scrollY);
    },
    { passive: true }
  );
  addEventListener('resize', () => {
    if ((imeHost || imeFocus) && innerWidth === lastW) return;
    lastW = innerWidth;
    pages.forEach(p => {
      p._visSized = false;
      p._sw = 0;
      p._sh = 0;
    });
    const p = pages[cur];
    if (p && p.api && p.api.size) {
      p.api.size();
      p._sw = innerWidth;
      p._sh = innerHeight;
      p._visSized = p.el.offsetWidth > 0 && p.el.offsetHeight > 0;
    }
  });
  schedulePrewarm(400);
};

const boot = function boot(p) {
  p.run = true;
  p.api = p.factory(core, p.el);
  p.booted = true;
};
const runFrame = (p, f) =>
    requestAnimationFrame(ts => {
      if (p.run && !document.hidden) {
        if (typeof PIQPerf !== 'undefined') {
          PIQPerf.tick(ts);
          if (p === pages[cur]) PIQPerf.markNavFirstFrame();
        }
        f(ts);
      } else {
        p.pend.push(f);
      }
    }),
  raf = (id, f) => {
    const p = byId[id];
    if (!p) return;
    if (p.run && !document.hidden) runFrame(p, f);
    else p.pend.push(f);
  },
  setRun = (p, onFlag) => {
    p.run = onFlag;
    if (onFlag && !document.hidden && p.pend.length) {
      const q = p.pend.splice(0);
      q.forEach(f => runFrame(p, f));
    }
  },
  isCur = id => pages[cur] && pages[cur].id === id;

let resumeSeq = 0;
document.addEventListener('visibilitychange', () => {
  const p = pages[cur];
  if (document.hidden) {
    resumeSeq++;
    cancelPrewarm();
    closeTiltPort();
    if (trans) trans.finish();
    if (p && p.booted) setRun(p, false);
    if (typeof PIQPerf !== 'undefined') {
      PIQPerf.setTransitioning(false);
      PIQPerf.resetClock();
    }
    if (typeof PIQCore !== 'undefined') PIQCore.invoke('vault.onAppPaused');
  } else {
    const rSeq = ++resumeSeq;
    const epochOk =
      typeof core !== 'undefined' && core._data && typeof core._data.captureEpoch === 'function'
        ? core._data.captureEpoch()
        : () => true;
    const hasNativeTransport =
      typeof PIQCore !== 'undefined' &&
      PIQCore &&
      typeof PIQCore.invoke === 'function' &&
      (typeof PIQCore.hasTransport === 'function' ? !!PIQCore.hasTransport() : true);
    const finishResume = () => {
      if (rSeq !== resumeSeq || !epochOk() || document.hidden || isLockedOrHidden()) return;
      const curPage = pages[cur];
      if (curPage && curPage.booted) setRun(curPage, true);
      const rolledOver = !!(m && typeof m.syncToday === 'function' && m.syncToday());
      if (rolledOver) commit('api');
      tiltRetryCount = 0;
      requestTiltPortSync();
      schedulePrewarm(400);
      const ok =
        typeof core !== 'undefined' && core._data && typeof core._data.captureAuthGuard === 'function'
          ? core._data.captureAuthGuard()
          : () => !isLockedOrHidden();
      if (rolledOver && typeof core !== 'undefined' && core.api && typeof core.api.hydrate === 'function') {
        core.api.hydrate().then(
          () => {
            if (rSeq === resumeSeq && ok()) commit('api');
          },
          () => {}
        );
      }
      if (
        typeof core !== 'undefined' &&
        core.api &&
        core.api.signals &&
        typeof core.api.signals.reportTimezone === 'function'
      ) {
        core.api.signals
          .reportTimezone(-new Date().getTimezoneOffset())
          .then(res => {
            if (rSeq !== resumeSeq || !ok()) return;
            if (res && res.ok && res.data && res.data.promptPending) {
              core.api.hydrate().then(
                () => {
                  if (rSeq === resumeSeq && ok()) commit('api');
                },
                () => {}
              );
            }
          })
          .catch(() => {});
      }
    };
    if (
      typeof core !== 'undefined' &&
      core.api &&
      core.api.auth &&
      typeof core.api.auth.onAppResumed === 'function'
    ) {
      Promise.resolve(core.api.auth.onAppResumed()).then(
        res => {
          if (rSeq !== resumeSeq || !epochOk()) return;
          if (!res || !res.ok) {
            if (!hasNativeTransport) finishResume();
            return;
          }
          if (res.data && res.data.locked) return;
          finishResume();
        },
        () => {
          if (rSeq !== resumeSeq || !epochOk()) return;
          if (!hasNativeTransport) finishResume();
        }
      );
    } else if (typeof PIQCore !== 'undefined' && typeof PIQCore.invoke === 'function') {
      Promise.resolve(PIQCore.invoke('vault.onAppResumed')).then(
        res => {
          if (rSeq !== resumeSeq || !epochOk()) return;
          if (!res || !res.ok) {
            if (!hasNativeTransport) finishResume();
            return;
          }
          if (res.result && res.result.locked) {
            if (
              typeof core !== 'undefined' &&
              core.api &&
              core.api.auth &&
              core.api.auth.state().authed
            ) {
              scrubOnLock(res.result.lockedByAutoTimeout ? 'auto_timeout' : 'manual');
            }
            return;
          }
          finishResume();
        },
        () => {
          if (rSeq !== resumeSeq || !epochOk()) return;
          if (!hasNativeTransport) finishResume();
        }
      );
    } else {
      finishResume();
    }
  }
});

const setDock = function setDock(to) {
  if (!dock) return;
  dock.style.setProperty('--i', to);
  tabs.forEach((b, i) =>
    i === to ? b.setAttribute('aria-current', 'page') : b.removeAttribute('aria-current')
  );
  if (pill) {
    pill.classList.remove('mv');
    if (!reduce) requestAnimationFrame(() => pill.classList.add('mv'));
  }
};

// ================= the transition: a liquid bloom from the touched point, the old world recedes =================
const nav = function nav(to, opt = {}) {
  if (trans) trans.finish();
  if (to === cur) {
    window.scrollTo({ top: 0, behavior: reduce ? 'auto' : 'smooth' });
    const p =
      opt.origin ||
      (tabs[to]
        ? (() => {
            const r = tabs[to].getBoundingClientRect();
            return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
          })()
        : null);
    if (p) {
      fxAdd({ type: 'ring', x: p.x, y: p.y, dur: 960 });
      fxAdd({ type: 'bloom', x: p.x, y: p.y, dur: 760 });
      wave(p.x, p.y);
    }
    buzz(5);
    return;
  }
  if (typeof PIQPerf !== 'undefined') {
    PIQPerf.markNavStart();
    PIQPerf.setTransitioning(true);
  }
  lastNavAt = performance.now();
  cancelPrewarm();
  if (isTxt(document.activeElement)) {
    try {
      document.activeElement.blur();
    } catch (_) {}
  }
  const out = pages[cur],
    inn = pages[to],
    mob = !document.body.classList.contains('piq-shell'),
    o =
      opt.origin ||
      (() => {
        if (!tabs[to]) return { x: innerWidth / 2, y: innerHeight / 2 };
        const r = tabs[to].getBoundingClientRect();
        return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
      })();
  out.scroll = window.scrollY;
  inn.scroll = 0;
  setRun(out, false);
  try {
    out.api.setSY(out.scroll);
    out.pgi.style.transform = `translate3d(0,${-out.scroll}px,0)`;
    out.el.classList.remove('cur');
    out.el.classList.add('leaving');
    inn.el.classList.add('entering');
    inn.pgi.style.transform = '';
    if (mob && !reduce) inn.el.style.opacity = '0';
    if (!inn.booted) {
      boot(inn);
      inn._visSized = false;
    } else setRun(inn, true);
    if (opt.date == null && inn._needsReset && inn.api && inn.api.resetView) {
      inn.api.resetView();
      inn._needsReset = false;
    }
    if (!inn._visSized || inn._sw !== innerWidth || inn._sh !== innerHeight) {
      inn.api.size();
      if (inn.el.offsetWidth > 0 && inn.el.offsetHeight > 0) {
        inn._visSized = true;
        inn._sw = innerWidth;
        inn._sh = innerHeight;
      }
    }
    inn.api.setSY(0);
    if (inn.dirty) {
      inn.dirty = false;
      inn.api.refresh();
    }
  } catch (err) {
    out.pgi.style.transform = '';
    out.el.classList.remove('leaving');
    out.el.classList.add('cur');
    inn.el.classList.remove('entering');
    inn.el.style.opacity = '';
    setRun(out, true);
    document.body.classList.remove('busy');
    if (typeof PIQPerf !== 'undefined') PIQPerf.setTransitioning(false);
    trans = null;
    throw err;
  }
  let tg = null;
  if (opt.date != null && inn.api.focusDate) {
    inn.api.focusDate(opt.date);
    tg = inn.api.cellCenter && inn.api.cellCenter(opt.date);
  }
  cur = to;
  setDock(to);
  badge(to, false);
  document.body.classList.add('busy');
  const D = reduce ? 1 : mob ? 780 : 880,
    S1 = -inn.scroll,
    S0 = -out.scroll;
  let done = false,
    anims = [],
    tm = 0;
  const finish = () => {
    if (done) return;
    done = true;
    clearTimeout(tm);
    anims.forEach(a => {
      try {
        a.onfinish = null;
        a.cancel();
      } catch (_) {}
    });
    setRun(out, false);
    out.pgi.style.transform = '';
    out.el.classList.remove('leaving');
    out.scroll = 0;
    inn.el.classList.remove('entering');
    inn.el.classList.add('cur');
    inn.el.style.opacity = '';
    inn.pgi.style.transform = '';
    inn._needsReset = true;
    window.scrollTo(0, inn.scroll);
    if (inn.api && inn.api.afterEnter) inn.api.afterEnter();
    setRun(inn, true);
    inn.api.setSY(window.scrollY);
    document.body.classList.remove('busy');
    if (typeof PIQPerf !== 'undefined') PIQPerf.setTransitioning(false);
    trans = null;
    lastNavAt = performance.now();
    setTimeout(() => {
      if (!isCur(out.id) && out._needsReset && out.api && out.api.resetView) {
        out.api.resetView();
        out._needsReset = false;
      }
    }, 220);
    if (typeof syncBackIntercept === 'function') syncBackIntercept();
    if (!isLockedOrHidden() && pages.some(p => !p.booted)) schedulePrewarm(900);
  };
  trans = { finish };
  tm = setTimeout(finish, D + 100);
  if (inn.api && inn.api.prepareEnter) inn.api.prepareEnter();
  const startAnims = () => {
    if (done) return;
    if (mob) {
      const E_IN = 'cubic-bezier(.16,.84,.28,1)',
        E_OUT = 'cubic-bezier(.22,.72,.24,1)';
      anims = [
        inn.el.animate([{ opacity: 0 }, { opacity: 1 }], {
          duration: D,
          easing: E_IN,
          fill: 'both'
        }),
        inn.pgi.animate(
          [
            { transform: `translate3d(6%,${S1}px,0) scale(1.03)` },
            { transform: `translate3d(0,${S1}px,0) scale(1)` }
          ],
          { duration: D, easing: E_IN, fill: 'both' }
        ),
        out.pgi.animate(
          [
            { transform: `translate3d(0,${S0}px,0) scale(1)`, opacity: 1 },
            { transform: `translate3d(-6%,${S0}px,0) scale(.97)`, opacity: 0 }
          ],
          { duration: reduce ? 1 : 620, easing: E_OUT, fill: 'both' }
        )
      ];
      anims[0].onfinish = finish;
      inn.el.style.opacity = '';
      fxAdd({ type: 'warp', x: o.x, y: o.y, dur: 960 });
      fxAdd({ type: 'ring', x: o.x, y: o.y, dur: 1080 });
      fxAdd({ type: 'bloom', x: o.x, y: o.y, dur: 880 });
      if (opt.date != null) {
        if (tg && !reduce)
          fxAdd({
            type: 'orb',
            from: o,
            to: tg,
            dur: 920,
            done: () => {
              inn.api.selectDay && inn.api.selectDay(opt.date);
              fxAdd({ type: 'ring', x: tg.x, y: tg.y, dur: 880 });
              wave(tg.x, tg.y);
            }
          });
        else inn.api.selectDay && inn.api.selectDay(opt.date);
      }
    } else {
      const EASE = 'cubic-bezier(.16,.84,.28,1)';
      anims = [
        inn.el.animate([{ opacity: 0 }, { opacity: 1 }], {
          duration: D * 0.72,
          easing: EASE,
          fill: 'both'
        }),
        inn.pgi.animate(
          [
            { transform: `translate3d(4.5%,${S1}px,0) scale(1.035)`, opacity: 0 },
            { transform: `translate3d(0,${S1}px,0) scale(1)`, opacity: 1 }
          ],
          { duration: D * 0.9, easing: EASE, fill: 'both' }
        ),
        out.pgi.animate(
          [
            { transform: `translate3d(0,${S0}px,0) scale(1)`, opacity: 1 },
            { transform: `translate3d(-6%,${S0}px,0) scale(.96)`, opacity: 0 }
          ],
          { duration: D * 0.74, easing: 'cubic-bezier(.22,.72,.24,1)', fill: 'both' }
        )
      ];
      anims[1].onfinish = finish;
      fxAdd({ type: 'warp', x: o.x, y: o.y, dur: 960 });
      fxAdd({ type: 'ring', x: o.x, y: o.y, dur: 1080 });
      fxAdd({ type: 'bloom', x: o.x, y: o.y, dur: 880 });
      if (opt.date != null) {
        if (tg && !reduce)
          fxAdd({
            type: 'orb',
            from: o,
            to: tg,
            dur: 920,
            done: () => {
              inn.api.selectDay && inn.api.selectDay(opt.date);
              fxAdd({ type: 'ring', x: tg.x, y: tg.y, dur: 860 });
              wave(tg.x, tg.y);
            }
          });
        else inn.api.selectDay && inn.api.selectDay(opt.date);
      }
    }
    wave(o.x, o.y);
    buzz(8);
  };
  try {
    startAnims();
  } catch (_) {
    finish();
  }
};

const wave = (x, y) =>
  pages.forEach(p => p.booted && p.api && p.api.wave && p.api.wave(x, y));

// shared element: a day star on Today becomes that day on Calendar
const warpToDate = (n, origin) => nav(1, { origin, date: n });

// ================= theme: one switch for the whole universe =================
function resolveThemeToken(themeOrDark) {
  if (typeof themeOrDark === 'boolean') {
    return themeOrDark ? 'astral_night' : 'astral_day';
  }
  if (typeof themeOrDark === 'string') {
    const t = themeOrDark.trim();
    if (t === 'dark' || t === 'astral_night') return 'astral_night';
    if (t === 'light' || t === 'astral_day') return 'astral_day';
    if (/^[a-z0-9_-]{1,32}$/.test(t)) return t;
  }
  return 'astral_night';
}

let activeVt = null;
const setTheme = function setTheme(themeOrDark, x, y) {
  const t = resolveThemeToken(themeOrDark);
  const isDark =
    typeof themeOrDark === 'boolean' ? themeOrDark : t !== 'astral_day';
  if (typeof PIQCore !== 'undefined') {
    PIQCore.invoke('window.setDarkAppearance', { isDark });
  }
  if (root.dataset.theme === t) return;
  const cx = typeof x === 'number' && isFinite(x) ? x : innerWidth / 2;
  const cy = typeof y === 'number' && isFinite(y) ? y : innerHeight / 2;
  const mob = !document.body.classList.contains('piq-shell');
  const ap = () => {
    root.dataset.theme = t;
    readInk();
    pages.forEach(p => p.booted && p.api.cacheInk && p.api.cacheInk());
    emit('theme', { theme: t, isDark });
  };
  fxAdd({ type: 'ring', x: cx, y: cy, dur: mob ? 1050 : 1500 });
  fxAdd({ type: 'warp', x: cx, y: cy, dur: mob ? 860 : 1100 });
  wave(cx, cy);
  if (!document.startViewTransition || reduce) {
    ap();
    return;
  }
  if (activeVt && typeof activeVt.skipTransition === 'function') {
    try {
      activeVt.skipTransition();
    } catch (_) {}
    activeVt = null;
  }
  const R =
      Math.hypot(Math.max(cx, innerWidth - cx), Math.max(cy, innerHeight - cy)) + 60,
    vt = document.startViewTransition(ap);
  activeVt = vt;
  if (vt && vt.ready && typeof vt.ready.then === 'function') {
    vt.ready
      .then(() => {
        if (activeVt !== vt) return;
        root.animate(
          { clipPath: [`circle(0px at ${cx}px ${cy}px)`, `circle(${R}px at ${cx}px ${cy}px)`] },
          {
            duration: mob ? 920 : 1250,
            easing: 'cubic-bezier(.2,.8,.15,1)',
            pseudoElement: '::view-transition-new(root)'
          }
        );
      })
      .catch(() => {});
  }
  if (vt && vt.finished && typeof vt.finished.then === 'function') {
    vt.finished
      .catch(() => {})
      .then(() => {
        if (activeVt === vt) activeVt = null;
      });
  }
};

// ================= hardware back: edge-triggered predictive-back sync + close topmost layer =================
let lastBackIntercept = null;
function hasBackInterceptLayer() {
  if (
    typeof core !== 'undefined' &&
    core.ppg &&
    typeof core.ppg.isOpen === 'function' &&
    core.ppg.isOpen()
  ) {
    return true;
  }
  const gate = document.getElementById('pg-auth');
  if (gate && gate.classList.contains('x-on')) {
    if (
      typeof boot_auth === 'function' &&
      boot_auth.ctl &&
      typeof boot_auth.ctl.hasBackLayer === 'function'
    ) {
      return !!boot_auth.ctl.hasBackLayer();
    }
    return false;
  }
  if (document.querySelector('#pg-you.cur #dlg.on')) return true;
  if (document.querySelector('#pg-you.cur #lic-sheet:not([hidden])')) return true;
  if (document.querySelector('#pg-cal.cur #cf:not([hidden])')) return true;
  if (document.querySelector('#pg-journal.cur')) return true;
  if (document.querySelector('#pg-cal.cur #dpw.open')) return true;
  if (document.querySelector('#pg-you.cur .sat.open')) return true;
  const ebtn = document.getElementById('ebtn');
  const ed = document.getElementById('ed');
  const youStage = document.querySelector('#pg-you #stage');
  return !!(
    ebtn &&
    (ebtn.getAttribute('aria-expanded') === 'true' ||
      (ed && ed.classList.contains('open')) ||
      (youStage && youStage.classList.contains('ed-on')))
  );
}
function syncBackIntercept(force) {
  let next = false;
  try {
    next = !!hasBackInterceptLayer();
  } catch (_) {
    next = false;
  }
  if (!force && next === lastBackIntercept) return next;
  lastBackIntercept = next;
  try {
    if (
      typeof core !== 'undefined' &&
      core.api &&
      core.api.window &&
      typeof core.api.window.setBackInterceptEnabled === 'function'
    ) {
      core.api.window.setBackInterceptEnabled(next);
    } else if (typeof PIQCore !== 'undefined' && typeof PIQCore.invoke === 'function') {
      PIQCore.invoke('window.setBackInterceptEnabled', { enabled: next });
    }
  } catch (_) {}
  return next;
}

(function () {
  const click = el => {
    if (!el) return false;
    el.click();
    return true;
  };
  function topLayer() {
    // -1) Full-screen PPG capture sheet (smooth graceful close on user hardware back)
    if (typeof core !== 'undefined' && core.ppg && typeof core.ppg.isOpen === 'function' && core.ppg.isOpen()) {
      if (typeof core.ppg.dismiss === 'function') core.ppg.dismiss();
      else core.ppg.close();
      return true;
    }
    // 0) Auth portal sub-layers (migration, emergency wipe, etc.)
    const gate = document.getElementById('pg-auth');
    if (gate && gate.classList.contains('x-on')) {
      if (typeof boot_auth === 'function' && boot_auth.ctl && typeof boot_auth.ctl.handleBack === 'function') {
        return !!boot_auth.ctl.handleBack();
      }
      return false;
    }
    // 1) event-horizon dialog (no-passphrase / change passphrase / wipe vault / import overwrite)
    const dlg = document.querySelector('#pg-you.cur #dlg.on');
    if (dlg) return click(document.getElementById('dno'));
    // 1b) Zone 05 read-only open-source notices sheet
    const lic = document.querySelector('#pg-you.cur #lic-sheet:not([hidden])');
    if (lic) return click(document.getElementById('lic-close'));
    // 2) Calendar period-delete confirmation (Cancel keeps the data)
    const cf = document.querySelector('#pg-cal.cur #cf:not([hidden])');
    if (cf) return click(document.getElementById('cfno'));
    // 3) Journal is the sixth page: back returns to Calendar (same as its #jback button)
    if (document.querySelector('#pg-journal.cur')) return click(document.getElementById('jback'));
    // 4) Calendar day sheet
    if (document.querySelector('#pg-cal.cur #dpw.open')) return click(document.getElementById('dx'));
    // 5) You zone sheets (Appearance / Notifications / Data / Privacy / About)
    const zone = document.querySelector('#pg-you.cur .sat.open');
    if (zone) {
      const imp = document.getElementById('imp'),
        ipa = document.getElementById('ipa');
      if (imp && ipa && ipa.classList.contains('on')) return click(document.getElementById('imp-x2'));
      if (imp && imp.dataset.st === '2') return click(document.getElementById('imp-back'));
      if (imp && imp.dataset.st === '1') return click(document.getElementById('imp-x1'));
      return click(zone.querySelector('.bh .x'));
    }
    // 6) Edit Profile panel
    const ebtn = document.getElementById('ebtn');
    const ed = document.getElementById('ed');
    const youStage = document.querySelector('#pg-you #stage');
    if (
      ebtn &&
      (ebtn.getAttribute('aria-expanded') === 'true' ||
        (ed && ed.classList.contains('open')) ||
        (youStage && youStage.classList.contains('ed-on')))
    ) {
      return click(ebtn);
    }
    return false;
  }
  window.__piqHandleBack = function () {
    try {
      const handled = topLayer();
      syncBackIntercept();
      return handled;
    } catch (_) {
      return false;
    }
  };
  if (typeof MutationObserver === 'function') {
    const backMo = new MutationObserver(() => syncBackIntercept());
    const watch = el => {
      if (el) {
        backMo.observe(el, {
          attributes: true,
          attributeFilter: ['class', 'hidden', 'aria-expanded', 'data-open']
        });
      }
    };
    const attach = () => {
      [
        'pg-auth',
        'pg-journal',
        'pg-cal',
        'pg-you',
        'dlg',
        'lic-sheet',
        'cf',
        'dpw',
        'ed',
        'ebtn',
        'ppg-sheet'
      ].forEach(id => watch(document.getElementById(id)));
      watch(document.querySelector('#pg-you #stage'));
      document.querySelectorAll('#pg-you .sat').forEach(watch);
      syncBackIntercept(true);
    };
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', attach, { once: true });
    } else {
      attach();
    }
  }
})();

document.addEventListener('piq-system-theme', e => {
  const d = !!(e.detail && e.detail.dark);
  window.__piqSystemDark = d;
  if (window.__piqThemeMode === 'system') {
    setTheme(d ? 'astral_night' : 'astral_day', innerWidth / 2, innerHeight / 2);
  }
});
