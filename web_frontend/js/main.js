/* ===== main.js =====
 * Application entrypoint: registers pages, bootstraps app.info -> prefs.getUi ->
 * vault.bootstrap -> optional hydrate -> startupCommit -> authEvent -> finishStartup.
 * Zero browser storage; deep-link target stays purely in memory.
 */
core.register([
  { id: 'today', factory: boot_today },
  { id: 'cal', factory: boot_cal },
  { id: 'hist', factory: boot_hist },
  { id: 'ins', factory: boot_ins },
  { id: 'you', factory: boot_you },
  { id: 'journal', factory: boot_journal }
]);

function startupCommit() {
  core.commit('api');
}

function authEvent() {
  try {
    core.emit('auth', core.api.auth.state());
  } catch (_) {}
}

// ================= host deep link (notification -> Calendar) =================
const PIQ_NAV_PAGES = { today: 0, calendar: 1, history: 2, insights: 3, you: 4, journal: 5 };
const PIQ_NAV_IDS = ['today', 'cal', 'hist', 'ins', 'you', 'journal'];
let pendingNavTarget = '';

function piqNavIndex(target) {
  return Object.prototype.hasOwnProperty.call(PIQ_NAV_PAGES, target)
    ? PIQ_NAV_PAGES[target]
    : -1;
}

function piqNavAuthed() {
  try {
    const s = core.api.auth.state();
    return !!(s && s.authed);
  } catch (_) {
    return false;
  }
}

function piqNavApply(target) {
  const idx = piqNavIndex(target);
  if (idx < 0) return false;
  if (core.isCur(PIQ_NAV_IDS[idx])) return true;
  try {
    core.nav(idx);
  } catch (_) {
    return false;
  }
  return true;
}

window.__piqNavigate = function (target) {
  try {
    if (piqNavIndex(target) < 0) return '0';
    if (!piqNavAuthed()) {
      pendingNavTarget = target;
      return 'pending';
    }
    return piqNavApply(target) ? '1' : '0';
  } catch (_) {
    return '0';
  }
};

function piqConsumeNav() {
  if (!piqNavAuthed() || !pendingNavTarget) return;
  const target = pendingNavTarget;
  if (piqNavApply(target)) pendingNavTarget = '';
}

function finishStartup() {
  try {
    piqConsumeNav();
  } catch (_) {}
  try {
    document.documentElement.classList.remove('piq-boot');
  } catch (_) {}
}

// Consume any deep link queued while locked immediately after unlock (WCA-009).
try {
  core.on('auth', function (a) {
    if (a && a.authed) piqConsumeNav();
  });
} catch (_) {}

function resolveBootTheme(themeId) {
  if (themeId === 'astral_day' || themeId === 'light') return 'astral_day';
  if (themeId === 'system') {
    const sys =
      typeof window.__piqSystemDark === 'boolean'
        ? window.__piqSystemDark
        : window.matchMedia
          ? window.matchMedia('(prefers-color-scheme:dark)').matches
          : true;
    return sys ? 'astral_night' : 'astral_day';
  }
  return 'astral_night';
}

function applyUiPrefs(ui) {
  if (!ui || typeof ui !== 'object') return;
  const rawTheme =
    typeof ui.themeId === 'string' && ui.themeId
      ? ui.themeId
      : typeof ui.themeMode === 'string'
        ? ui.themeMode
        : 'astral_night';
  const normalizedMode =
    rawTheme === 'dark' ? 'astral_night' : rawTheme === 'light' ? 'astral_day' : rawTheme;
  window.__piqThemeMode = normalizedMode;
  const resolvedTheme = resolveBootTheme(normalizedMode);
  document.documentElement.setAttribute('data-theme', resolvedTheme);
  if (typeof core.api.window === 'object' && core.api.window.setDarkAppearance) {
    core.api.window.setDarkAppearance(resolvedTheme !== 'astral_day');
  }

  const locale =
    typeof ui.resolvedLocale === 'string' && ui.resolvedLocale
      ? ui.resolvedLocale
      : typeof ui.localeCode === 'string' && ui.localeCode
        ? ui.localeCode
        : '';
  if (locale) {
    if (core.i18n && typeof core.i18n.syncResolvedLocale === 'function') {
      core.i18n.syncResolvedLocale(locale);
    } else {
      window.__piqLang = locale;
      document.documentElement.lang = locale;
      if (core.i18n && typeof core.i18n.applyDom === 'function') {
        try {
          core.i18n.applyDom(document);
          core.emit('lang', { locale: locale });
        } catch (_) {}
      }
    }
  }
}

function collectSystemLocales() {
  try {
    if (navigator.languages && navigator.languages.length) {
      return Array.from(navigator.languages).filter(Boolean);
    }
    if (navigator.language) return [navigator.language];
  } catch (_) {}
  return ['en'];
}

const BOOT_RPC_OPTS = { timeoutMs: 15000 };
let starting = false;

async function start() {
  if (starting) return;
  starting = true;
  try {
    // 1) Load app.info capabilities and configure shell class flags.
    try {
      const infoRes = await core.platform.refreshInfo(BOOT_RPC_OPTS);
      if (infoRes && infoRes.ok && infoRes.data) {
        if (infoRes.data.supportsCustomChrome) {
          document.body.classList.add('piq-shell');
        }
        if (infoRes.data.platform === 'android') {
          document.documentElement.classList.add('piq-android');
        }
      }
    } catch (_) {}

    // 2) Apply pre-unlock UI prefs with system locales (RTD-001 / SEAM5-003).
    const sysLocales = collectSystemLocales();
    let hasExplicitLocale = false;
    try {
      const uiRes = await core.api.prefs.getUi({ systemLocales: sysLocales }, BOOT_RPC_OPTS);
      if (uiRes && uiRes.ok && uiRes.data) {
        hasExplicitLocale =
          typeof uiRes.data.localeCode === 'string' && uiRes.data.localeCode.length > 0;
        applyUiPrefs(uiRes.data);
      } else if (window.__piqBootPrefs && typeof window.__piqBootPrefs === 'object') {
        hasExplicitLocale =
          typeof window.__piqBootPrefs.locale === 'string' &&
          window.__piqBootPrefs.locale.length > 0;
        applyUiPrefs(window.__piqBootPrefs);
      }
    } catch (_) {
      if (window.__piqBootPrefs && typeof window.__piqBootPrefs === 'object') {
        hasExplicitLocale =
          typeof window.__piqBootPrefs.locale === 'string' &&
          window.__piqBootPrefs.locale.length > 0;
        applyUiPrefs(window.__piqBootPrefs);
      }
    }

    // 3) Bootstrap single-user local vault; sync resolvedLocale if no explicit user override exists.
    const bootRes = await core.api.auth.bootstrap(sysLocales, BOOT_RPC_OPTS);
    if (
      !hasExplicitLocale &&
      bootRes &&
      bootRes.ok &&
      bootRes.data &&
      typeof bootRes.data.resolvedLocale === 'string' &&
      bootRes.data.resolvedLocale &&
      document.documentElement.lang !== bootRes.data.resolvedLocale
    ) {
      if (core.i18n && typeof core.i18n.syncResolvedLocale === 'function') {
        core.i18n.syncResolvedLocale(bootRes.data.resolvedLocale);
      } else {
        window.__piqLang = bootRes.data.resolvedLocale;
        document.documentElement.lang = bootRes.data.resolvedLocale;
      }
    }
    const authed = !!(bootRes && bootRes.ok && bootRes.data && bootRes.data.authed);
    if (authed) {
      try {
        await core.api.hydrate();
      } catch (_) {}
    }
  } catch (_) {
    // Always settle startup even if bridge startup encountered an error.
  } finally {
    starting = false;
    startupCommit();
    authEvent();
    finishStartup();
  }
}

window.__piqRetryBoot = async function () {
  if (starting) return;
  try {
    document.documentElement.classList.add('piq-boot');
  } catch (_) {}
  try {
    if (core.api && core.api.auth && typeof core.api.auth.resetForRetry === 'function') {
      core.api.auth.resetForRetry();
    }
  } catch (_) {}
  await start();
};

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', start, { once: true });
} else {
  start();
}
