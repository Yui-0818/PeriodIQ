/* ===== core.js =====
 * Single namespace assembly point: binds ink/resize and exports const core.
 */
readInk();
addEventListener('resize', fxSize);
const core = {
  m,
  P,
  LOG,
  PRED,
  profile,
  hist,
  stats,
  cycleNow,
  commit,
  resetData,
  on,
  emit,
  register,
  raf,
  isCur,
  nav,
  wave,
  warpToDate,
  setTheme,
  buzz,
  dm: () => dmEl,
  dummy: () => document.createElement('div'),
  badge,
  fx: fxAdd,
  glassLight,
  glassLightPrime,
  glassLightReset,
  api,
  edit,
  _data,
  _providers: providers,
  _scrubOnLock: scrubOnLock,
  bridge: typeof PIQCore !== 'undefined' ? PIQCore : null
};
