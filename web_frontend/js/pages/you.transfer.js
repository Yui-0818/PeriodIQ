/* ===== you.transfer.js =====
 * You page Zone 03 Data & Portability: native SAF/Win32 save & pick (backup.*),
 * Android native Share (#sh-json/#sh-csv), JSON/CSV validation, G1-G5 anomalies,
 * encrypted snapshot counter (#snap-cnt), and gravitational #air canvas.
 */
const YouTransfer = (core, PG, state) => {
  const t = (k, v) => core.i18n.t(k, v);
  const authGuard = () =>
    core._data && typeof core._data.captureAuthGuard === 'function'
      ? core._data.captureAuthGuard()
      : () => !!(core.api && core.api.auth && core.api.auth.state().authed);

  const dl = (name, txt, type) => {
    try {
      const a = document.createElement('a');
      a.href = URL.createObjectURL(new Blob([txt], { type }));
      a.download = name;
      document.body.append(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 4000);
    } catch (_) {}
  };

  function csvOut(d) {
    const rows = [CSVH],
      D = {};
    (d.daily_records || []).forEach(r => {
      const n = core._data.un(r.record_date);
      if (n != null) D[n] = r;
    });
    (d.cycles || []).forEach(c => {
      const s = core._data.un(c.period_start);
      if (s == null) return;
      const e = c.period_end == null ? null : core._data.un(c.period_end),
        last = e == null ? core.m.TODAY : e;
      for (let n = s; n <= last; n++) {
        const g = D[n];
        rows.push(
          [
            core._data.iso(n),
            n === s ? '1' : '0',
            e != null && n === e ? '1' : '0',
            g ? (g.pain_present ? '1' : '0') : '',
            g && g.pain_present && g.pain_level != null ? g.pain_level : '',
            g && g.flow_level != null ? g.flow_level : '',
            g && g.mood_level != null ? g.mood_level : ''
          ].join(',')
        );
      }
    });
    return '\uFEFF' + rows.join('\r\n');
  }

  let exportTimer = 0;
  function runExport(kind, btn) {
    const bar = state.$('#exr'),
      p = state.pos(btn);
    bar.classList.remove('x-go');
    void bar.offsetWidth;
    bar.classList.add('x-go');
    state.say('#exs', t('tra.packing'));
    clearTimeout(exportTimer);
    const ok = authGuard();
    exportTimer = setTimeout(async () => {
      exportTimer = 0;
      if (!ok()) return;
      const cycCount = core.m.CYC.length;
      const dailyCount = Object.keys(core.m.DAILY).length;
      const suggested = kind === 'json' ? 'periodiq-backup.json' : 'periodiq-cycles.csv';
      const useNative =
        core.platform && (core.platform.has('supportsNativePicker') || core.platform.hasNativeBridge());
      if (useNative) {
        const r = await core.api.backup.saveExportFile(kind, suggested);
        if (!ok()) return;
        if (!r || !r.ok) {
          state.say('#exs', (r && r.message) || core.errors.text('FILE_IO_FAILED'));
          return;
        }
        const status = r.data && r.data.status;
        if (status === 'cancelled') {
          state.say('#exs', '');
          return;
        }
        if (kind === 'json') {
          state.say(
            '#exs',
            t('tra.savedJson', { c: state.pl(cycCount, 'cycle'), d: state.pl(dailyCount, 'daily record') })
          );
        } else {
          state.say('#exs', t('tra.savedCsv', { c: state.pl(cycCount, 'cycle') }));
        }
      } else {
        const r = await core.api.export();
        if (!ok()) return;
        if (!r.ok) {
          state.say('#exs', r.message);
          return;
        }
        const d = r.data;
        if (kind === 'json') {
          dl(suggested, JSON.stringify(d, null, 2), 'application/json');
          state.say(
            '#exs',
            t('tra.savedJson', {
              c: state.pl((d.cycles || []).length, 'cycle'),
              d: state.pl((d.daily_records || []).length, 'daily record')
            })
          );
        } else {
          dl(suggested, csvOut(d), 'text/csv;charset=utf-8');
          state.say('#exs', t('tra.savedCsv', { c: state.pl((d.cycles || []).length, 'cycle') }));
        }
      }
      if (!ok()) return;
      core.fx({ type: 'orb', from: { x: p.x, y: p.y }, to: { x: innerWidth * 0.86, y: 64 }, dur: 1100 });
      state.wave(p.x, p.y);
      state.pulseAt(p.x, p.y, 0.8);
    }, 650);
  }

  async function runShare(kind, btn) {
    const ok = authGuard();
    const p = state.pos(btn);
    const suggested = kind === 'json' ? 'periodiq-backup.json' : 'periodiq-cycles.csv';
    state.say('#exs', t('tra.packing'));
    const r = await core.api.backup.shareExportFile(kind, suggested);
    if (!ok()) return;
    if (!r || !r.ok) {
      state.say('#exs', (r && r.message) || core.errors.text('FILE_IO_FAILED'));
      return;
    }
    const status = r.data && r.data.status;
    if (status === 'cancelled') {
      state.say('#exs', '');
      return;
    }
    const cycCount = core.m.CYC.length;
    const dailyCount = Object.keys(core.m.DAILY).length;
    state.say(
      '#exs',
      kind === 'json'
        ? t('tra.savedJson', { c: state.pl(cycCount, 'cycle'), d: state.pl(dailyCount, 'daily record') })
        : t('tra.savedCsv', { c: state.pl(cycCount, 'cycle') })
    );
    state.wave(p.x, p.y);
    state.pulseAt(p.x, p.y, 0.8);
    core.buzz(8);
  }

  state.$('#ex-json').onclick = e => runExport('json', e.currentTarget);
  state.$('#ex-csv').onclick = e => runExport('csv', e.currentTarget);

  const shJson = state.$('#sh-json'),
    shCsv = state.$('#sh-csv'),
    snapCntEl = state.$('#snap-cnt');

  function syncCapabilities() {
    const canShare = !!(core.platform && core.platform.has('supportsNativeShare'));
    if (shJson) shJson.hidden = !canShare;
    if (shCsv) shCsv.hidden = !canShare;
  }

  if (shJson) shJson.onclick = e => runShare('json', e.currentTarget);
  if (shCsv) shCsv.onclick = e => runShare('csv', e.currentTarget);

  let snapCount = null;
  function paintSnapCount() {
    if (!snapCntEl) return;
    if (snapCount == null) {
      snapCntEl.textContent = '';
      return;
    }
    snapCntEl.textContent = t('you.snapshotsCount', { n: snapCount });
  }

  async function refreshSnapshots() {
    try {
      if (!core.api.auth.state().authed) return;
      const ok = authGuard();
      const r = await core.api.backup.listSnapshots();
      if (!ok()) return;
      if (r && r.ok && r.data && Array.isArray(r.data.snapshots)) {
        snapCount = r.data.snapshots.length;
        paintSnapCount();
      }
    } catch (_) {}
  }

  // ---------- CSV & JSON parser + validation
  let imK = 'json',
    imTxt = '',
    imName = '',
    imSz = 0,
    imSt = 0,
    airP = 0;
  const CSVH = 'record_date,period_start,period_end,pain_present,pain_level,flow_level,mood_level',
    csvCell = v => String(v == null ? '' : v).trim().replace(/^"(.*)"$/, '$1');

  function csvDate(v) {
    const m = /^(\d{4})[/-](\d{1,2})[/-](\d{1,2})$/.exec(v);
    if (!m) return null;
    const n = core.m.toN(+m[1], +m[2] - 1, +m[3]),
      t_ = `${m[1]}-${m[2].padStart(2, '0')}-${m[3].padStart(2, '0')}`;
    return Number.isFinite(n) && core._data.iso(n) === t_ ? t_ : null;
  }
  function csvBit(v, label, ln) {
    if (v === '1') return 1;
    if (v === '0') return 0;
    throw new Error(t('tra.eBit', { ln, label }));
  }
  function csvLevel(v, label, ln) {
    if (v === '') return null;
    if (!/^\d+$/.test(v) || +v < 1 || +v > 10) throw new Error(t('tra.eLevel', { ln, label }));
    return +v;
  }
  function csvCycles(rows) {
    rows.sort((a, b) => a.n - b.n);
    const cycles = [],
      daily = [],
      iso = core._data.iso;
    let cur = null,
      prev = null;
    for (const r of rows) {
      if (prev != null && r.n === prev) throw new Error(t('tra.eDup', { ln: r.line, d: iso(r.n) }));
      if (cur == null) {
        if (r.ps !== 1) throw new Error(t('tra.eNoStart', { ln: r.line, d: iso(r.n) }));
        cur = r.n;
      } else {
        if (r.ps === 1) throw new Error(t('tra.eEarly', { ln: r.line, d: iso(cur) }));
        if (r.n !== prev + 1) throw new Error(t('tra.eGap', { ln: r.line, d: iso(r.n), p: iso(prev) }));
      }
      if (r.daily) daily.push(r.daily);
      if (r.pe === 1) {
        cycles.push({ period_start: iso(cur), period_end: iso(r.n) });
        cur = null;
      }
      prev = r.n;
    }
    if (cur != null) cycles.push({ period_start: iso(cur), period_end: null });
    if (!cycles.length) throw new Error(t('tra.eNoRows'));
    return { cycles, daily };
  }

  function parseCsv(txt) {
    const lines = txt.replace(/^\uFEFF/, '').split(/\r?\n/),
      cells = l => l.trim().split(',').map(csvCell);
    let h = -1;
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].trim()) {
        h = i;
        break;
      }
    }
    if (h < 0) throw new Error(t('tra.eEmpty'));
    const hc = cells(lines[h]);
    if (hc.some(c => c.toLowerCase() === 'record_date')) {
      const col = {};
      hc.forEach((c, i) => {
        const k = c.toLowerCase();
        if (k && !(k in col)) col[k] = i;
      });
      for (const k of ['record_date', 'period_start', 'period_end']) {
        if (!(k in col)) throw new Error(t('tra.eHeader', { ln: h + 1 }));
      }
      const rows = [];
      for (let i = h + 1; i < lines.length; i++) {
        if (!lines[i].trim()) continue;
        const c = cells(lines[i]),
          ln = i + 1,
          date = csvDate(c[col.record_date] || '');
        if (!date) throw new Error(t('tra.eDate', { ln, v: c[col.record_date] || '(empty)' }));
        const ps = csvBit(c[col.period_start] || '', 'period_start', ln),
          pe = csvBit(c[col.period_end] || '', 'period_end', ln),
          ppr = col.pain_present == null ? '' : c[col.pain_present] || '',
          pp = ppr === '' ? null : csvBit(ppr, 'pain_present', ln),
          plv = csvLevel(col.pain_level == null ? '' : c[col.pain_level] || '', 'pain_level', ln),
          fw = csvLevel(col.flow_level == null ? '' : c[col.flow_level] || '', 'flow_level', ln),
          mdv = csvLevel(col.mood_level == null ? '' : c[col.mood_level] || '', 'mood_level', ln);
        if (pp === 1 && plv == null) throw new Error(t('tra.ePain1', { ln }));
        if (pp === 0 && plv != null) throw new Error(t('tra.ePain0', { ln }));
        const pain = pp == null ? (plv == null ? 0 : 1) : pp;
        rows.push({
          n: core._data.un(date),
          ps,
          pe,
          line: ln,
          daily:
            fw != null && mdv != null
              ? { record_date: date, pain_present: pain, pain_level: pain ? plv : null, flow_level: fw, mood_level: mdv }
              : null
        });
      }
      return csvCycles(rows);
    }
    if (hc.length >= 6 && csvDate(hc[0] || '')) throw new Error(t('tra.eSeven', { ln: h + 1 }));
    const out = [];
    for (let i = h; i < lines.length; i++) {
      if (!lines[i].trim()) continue;
      const c = cells(lines[i]),
        ln = i + 1,
        s = csvDate(c[0] || '');
      if (!s) {
        if (i === h) continue;
        throw new Error(t('tra.eStart', { ln, v: c[0] || '(empty)' }));
      }
      const raw = c[1] || '',
        e = raw ? csvDate(raw) : null;
      if (raw && !e) throw new Error(t('tra.eEnd', { ln, v: raw }));
      out.push({ period_start: s, period_end: e });
    }
    if (!out.length) throw new Error(t('tra.eNoStarts'));
    return { cycles: out, daily: [] };
  }

  let csvCache = { txt: null, rows: null, daily: null, err: null },
    jsCache = { txt: null, doc: null, err: null };
  function scrubTransferCaches() {
    clearTimeout(exportTimer);
    exportTimer = 0;
    csvCache = { txt: null, rows: null, daily: null, err: null };
    jsCache = { txt: null, doc: null, err: null };
    lastAnom = [];
    imTxt = '';
    imName = '';
    imSz = 0;
    imSt = 0;
    snapCount = null;
    const fi = state.$('#fi');
    if (fi) fi.value = '';
    const fl = state.$('#fline');
    if (fl) fl.textContent = '';
    const ano = state.$('#imano');
    if (ano) ano.textContent = '';
    const exs = state.$('#exs');
    if (exs) exs.textContent = '';
    const ims = state.$('#ims');
    if (ims) ims.textContent = '';
    ['#e1', '#e2', '#e3'].forEach(sel => {
      const el = state.$(sel);
      if (el) el.textContent = '';
    });
    if (snapCntEl) snapCntEl.textContent = '';
    if (typeof air !== 'undefined' && air && typeof airx !== 'undefined' && airx) {
      airx.setTransform(1, 0, 0, 1, 0, 0);
      airx.clearRect(0, 0, air.width, air.height);
    }
  }
  const csvParse = txt => {
    if (csvCache.txt === txt) return csvCache;
    let rows = null,
      daily = null,
      err = null;
    try {
      const p = parseCsv(txt);
      rows = p.cycles;
      daily = p.daily;
    } catch (e) {
      err = e && e.message ? e.message : t('tra.eCsvRead');
    }
    return (csvCache = { txt, rows, daily, err });
  };
  const jsonParse = txt => {
    if (jsCache.txt === txt) return jsCache;
    let doc = null,
      err = null;
    try {
      const j = JSON.parse(txt);
      if (!j || typeof j !== 'object' || Array.isArray(j)) err = t('tra.eNotBackup');
      else {
        for (const k of ['cycles', 'predictions', 'daily_records']) {
          if (k in j && !Array.isArray(j[k])) err = t('tra.eNotList', { k });
        }
      }
      if (!err) doc = j;
    } catch (_) {
      err = t('tra.eNotJson');
    }
    return (jsCache = { txt, doc, err });
  };
  const readFile = () => {
    if (imK === 'csv') {
      const c = csvParse(imTxt);
      return c.err ? { err: c.err } : { cycles: c.rows, daily: c.daily };
    }
    const j = jsonParse(imTxt);
    if (j.err) return { err: j.err };
    const d = j.doc;
    return {
      doc: d,
      cycles: Array.isArray(d.cycles) ? d.cycles : [],
      daily: Array.isArray(d.daily_records) ? d.daily_records : []
    };
  };

  function fileLine() {
    let txt = t('you.noFile');
    if (imName) {
      const f = readFile(),
        sz = imSz < 1024 ? imSz + ' B' : (imSz / 1024).toFixed(1) + ' KB';
      txt = f.err
        ? t('tra.unreadable', { name: imName, sz, fmt: imK.toUpperCase() })
        : t('tra.fileStats', {
            name: imName,
            sz,
            c: state.pl(f.cycles.length, 'cycle'),
            d: state.pl(f.daily.length, 'daily record')
          });
    }
    state.$('#fline').textContent = txt;
    state.$('#imp-ok').setAttribute('aria-disabled', !imName);
  }

  function imStep(n) {
    imSt = n;
    state.$('#imp').dataset.st = n;
    ['#ip0', '#ip1', '#ip2'].forEach((s, i) => state.$(s).classList.toggle('on', i === n));
    state.$('#ipa').classList.remove('on');
  }

  state.$('#imp-go').onclick = () => {
    imStep(1);
    state.$('#ipr').classList.remove('on');
    state.say('#ims', '');
    const p = state.pos(state.$('#imp-go'));
    state.wave(p.x, p.y);
    core.buzz(6);
  };

  state.$$('.fmt').forEach(b => {
    b.onclick = () => {
      imK = b.dataset.fmt;
      imTxt = '';
      imName = '';
      state.$('#fi').accept = imK === 'json' ? '.json,application/json' : '*/*';
      state.$('#imp-file').textContent = t('tra.chooseFmt', { fmt: imK.toUpperCase() });
      fileLine();
      imStep(2);
      const p = state.pos(b);
      state.wave(p.x, p.y);
      state.pulseAt(p.x, p.y, 0.6);
      core.buzz(6);
    };
  });

  state.$('#imp-x1').onclick = () => {
    scrubTransferCaches();
    imStep(0);
  };
  state.$('#imp-back').onclick = () => {
    scrubTransferCaches();
    imStep(1);
  };
  state.$('#imp-x2').onclick = () => {
    scrubTransferCaches();
    state.$('#ipa').classList.remove('on');
  };

  state.$('#imp-file').onclick = async () => {
    if (core.platform && core.platform.has('supportsNativePicker')) {
      const ok = authGuard();
      const r = await core.api.backup.pickBackupFile(imK, core.api.importBytes);
      if (!ok()) return;
      if (!r || !r.ok) {
        state.say('#ims', (r && r.message) || t('tra.readFail'));
        return;
      }
      const d = r.data || {};
      if (d.status === 'cancelled') return;
      if (d.status === 'tooLarge') {
        fileLine();
        state.say('#ims', core.errors.text('IMPORT_TOO_LARGE'));
        return;
      }
      if (d.status !== 'ok' || typeof d.content !== 'string') {
        state.say('#ims', t('tra.readFail'));
        return;
      }
      imTxt = d.content;
      imName = d.fileName || (imK === 'json' ? 'backup.json' : 'cycles.csv');
      imSz =
        typeof d.sizeBytes === 'number'
          ? d.sizeBytes
          : typeof TextEncoder === 'function'
            ? new TextEncoder().encode(imTxt).length
            : imTxt.length;
      fileLine();
      state.$('#ipa').classList.remove('on');
      state.say('#ims', '');
      const p = state.pos(state.$('#imp-ok'));
      state.wave(p.x, p.y);
      core.buzz(6);
      return;
    }
    state.$('#fi').click();
  };

  state.$('#fi').onchange = e => {
    const f = e.target.files[0];
    e.target.value = '';
    if (!f) return;
    imName = '';
    imTxt = '';
    if (imK === 'csv' && !/\.(csv|txt)$/i.test(f.name)) {
      fileLine();
      state.say('#ims', t('tra.chooseCsv'));
      return;
    }
    if (f.size > core.api.importBytes) {
      fileLine();
      state.say('#ims', core.errors.text('IMPORT_TOO_LARGE'));
      return;
    }
    const ok = authGuard();
    const rd = new FileReader();
    rd.onload = () => {
      if (!ok()) return;
      imTxt = String(rd.result || '');
      imName = f.name;
      imSz = f.size;
      fileLine();
      state.$('#ipa').classList.remove('on');
      state.say('#ims', '');
      const p = state.pos(state.$('#imp-ok'));
      state.wave(p.x, p.y);
      core.buzz(6);
    };
    rd.onerror = () => {
      if (!ok()) return;
      state.say('#ims', t('tra.readFail'));
    };
    rd.readAsText(f);
  };

  state.$('#imp-ok').onclick = e => {
    if (!imName) {
      state.say('#ims', t('tra.chooseFirst'));
      if (state.$('#imp-ok').animate) {
        state.$('#imp-ok').animate(
          [{ transform: 'translateX(0)' }, { transform: 'translateX(-6px)' }, { transform: 'translateX(6px)' }, { transform: 'translateX(0)' }],
          { duration: 260 }
        );
      }
      return;
    }
    askOverwrite(e.currentTarget, false);
  };
  state.$('#imp-any').onclick = e => askOverwrite(e.currentTarget, true);

  function askOverwrite(el, anom) {
    const f = readFile();
    if (f.err) {
      state.say('#ims', f.err);
      return;
    }
    const mine = core.m.CYC.length,
      mineD = Object.keys(core.m.DAILY).length,
      text = t('tra.overText', {
        mine: `${state.pl(mine, 'cycle')} · ${state.pl(mineD, 'daily record')}`,
        file: `${state.pl(f.cycles.length, 'cycle')} · ${state.pl(f.daily.length, 'daily record')}`,
        nodaily: f.daily.length ? '' : t('tra.overNoDaily'),
        anom: anom ? t('tra.overAnom') : ''
      });
    state.dialog.showDlg({
      origin: state.pos(el),
      step: t('tra.overStep', { fmt: imK.toUpperCase() }),
      title: t('tra.overTitle'),
      text,
      ok: t('tra.overOk'),
      no: t('ui.cancel'),
      K: { step: null, title: 'tra.overTitle', text: null, ok: 'tra.overOk', no: 'ui.cancel' },
      onOk: () => ({ ok: true, after: () => doImport(anom) })
    });
  }

  function anomalyText(a) {
    if (!a) return t('tra.anomGeneric');
    const loc = core.i18n.locale();
    if (loc === 'zh-CN' && typeof a.message === 'string' && a.message) return a.message;
    const es = a.messageEs || a.message_es;
    if (loc === 'es' && typeof es === 'string' && es) return es;
    const en = a.messageEn || a.message_en;
    if (loc === 'en' && typeof en === 'string' && en) return en;
    const num = Number(a.value),
      v = a.value == null ? '' : String(a.value);
    if (a.code === 'G1' || a.code === 'G3' || a.code === 'G4' || a.code === 'G5') {
      return t(core.i18n.plural(Number.isFinite(num) ? num : 2, 'tra.anom' + a.code), { v });
    }
    if (a.code === 'G2') return t('tra.anomG2');
    return t('tra.anomGeneric');
  }

  let lastAnom = [];
  function paintAnomalies() {
    const an = lastAnom;
    if (!an.length) return;
    state.$('#imano').innerHTML =
      an
        .slice(0, 3)
        .map(a => `<div>${state.esc(anomalyText(a))}</div>`)
        .join('') + (an.length > 3 ? `<div>${t('tra.andMore', { n: an.length - 3 })}</div>` : '');
  }

  function revealImportResult() {
    const imp = state.$('#imp'),
      sc = imp && imp.closest('.sc'),
      ipr = state.$('#ipr'),
      ims = state.$('#ims');
    if (!sc || !ims) return;
    let done = false;
    const go = () => {
      if (done) return;
      done = true;
      const r = ims.getBoundingClientRect(),
        s = sc.getBoundingClientRect(),
        over = Math.ceil(r.bottom - s.bottom) + 14;
      if (over > 0) sc.scrollBy({ top: over, behavior: state.reduce ? 'auto' : 'smooth' });
    };
    if (ipr) ipr.addEventListener('transitionend', go, { once: true });
    setTimeout(go, state.reduce ? 80 : 1400);
  }

  async function doImport(allow) {
    const f = readFile();
    if (f.err) {
      state.say('#ims', f.err);
      return;
    }
    const ok = authGuard();
    const r =
      imK === 'csv'
        ? await core.api.backup.importCsv(imTxt, !!allow)
        : await core.api.backup.importJson(imTxt, !!allow);
    if (!ok()) return;
    if (r && r.ok) {
      const d = r.data || {};
      const cycN = d.cyclesCount != null ? d.cyclesCount : d.imported_cycles || 0;
      const predN = d.predictionsCount != null ? d.predictionsCount : d.imported_predictions || 0;
      const dailyN = d.dailyRecordsCount != null ? d.dailyRecordsCount : d.imported_daily_records || 0;
      const weightN = d.weightLogsCount != null ? d.weightLogsCount : d.imported_weight_logs || 0;
      const sigN = d.cycleSignalsCount != null ? d.cycleSignalsCount : d.imported_cycle_signals || 0;
      lastAnom = [];
      csvCache = { txt: null, rows: null, daily: null, err: null };
      jsCache = { txt: null, doc: null, err: null };
      state.syncDB();
      state.stamp();
      imName = '';
      imTxt = '';
      imSz = 0;
      fileLine();
      imStep(0);
      state.$('#ipr').classList.add('on');
      countUp('#e1', cycN);
      countUp('#e2', predN);
      countUp('#e3', dailyN);
      const baseSummary = t('tra.imported', {
        c: state.pl(cycN, 'cycle'),
        p: state.pl(predN, 'prediction'),
        d: state.pl(dailyN, 'daily record')
      });
      const extraParts = [];
      if (weightN > 0) extraParts.push(t('tra.importedWeight', { n: weightN }));
      if (sigN > 0) extraParts.push(t('tra.importedSignals', { n: sigN }));
      state.say('#ims', extraParts.length ? `${baseSummary} · ${extraParts.join(' · ')}` : baseSummary);
      state.wipeT = state.now;
      state.wave(innerWidth / 2, innerHeight * 0.4);
      core.fx({ type: 'bloom', x: innerWidth / 2, y: innerHeight * 0.4, dur: 1100 });
      core.buzz([10, 30, 10]);
      revealImportResult();
      refreshSnapshots();
      return;
    }
    if (r && r.code === 'DATA_ANOMALY') {
      lastAnom = Array.isArray(r.anomalies) ? r.anomalies : [];
      paintAnomalies();
      state.$('#ipa').classList.add('on');
      state.say('#ims', r.message);
      return;
    }
    state.say('#ims', (r && r.message) || core.errors.text('INVALID_IMPORT'));
  }

  function countUp(sel, to) {
    const el = state.$(sel);
    const ok = authGuard();
    if (!ok()) return;
    el.parentNode.classList.toggle('x-nil', !to);
    if (state.reduce) {
      el.textContent = to;
      return;
    }
    const t0 = state.now;
    (function f(ts) {
      if (!ok()) return;
      const u = state.clamp((ts / 1000 - t0) / 0.9);
      el.textContent = Math.round(to * (1 - Math.pow(1 - u, 3)));
      if (u < 1) state.requestAnimationFrame(f);
    })(state.now * 1000);
  }

  // ---------- Data panel init & language sync
  try {
    state.$('#ex-csv span').textContent = t('you.exCsvS');
    state.$('.fmt[data-fmt=csv] small').textContent = t('you.fmtCsvS');
    state.$('#ip0 .hint').textContent = t('tra.ip0Hint');
    ['#ex-json', '#ex-csv'].forEach(q => {
      const b = state.$(q);
      b.addEventListener('click', () => {
        b.classList.add('x-run');
        setTimeout(() => b.classList.remove('x-run'), 1500);
      });
    });
    function syncLangTra() {
      if (imSt === 2) state.$('#imp-file').textContent = t('tra.chooseFmt', { fmt: imK.toUpperCase() });
      const imanoEl = state.$('#imano');
      if (imanoEl) imanoEl.dataset.lbl = t('tra.unusualTitle');
      const echoEl = state.$('#echo');
      if (echoEl) echoEl.dataset.lbl = t('tra.importedTitle');
      fileLine();
      paintSnapCount();
      if (state.$('#ipa').classList.contains('on')) paintAnomalies();
    }
    syncLangTra();
    core.on('lang', syncLangTra);
  } catch (_) {}

  syncCapabilities();
  refreshSnapshots();
  core.on('model', () => {
    syncCapabilities();
    refreshSnapshots();
  });

  // ---------- import lens (canvas #air)
  const air = state.$('#air'),
    airx = air.getContext('2d'),
    iprE = state.$('#ipr'),
    ipaE = state.$('#ipa');
  let airA = 0.9,
    airAn = 0,
    airC = 0,
    airF = 9,
    airOk = false;

  function drawAir(t_, dt) {
    const w = air.clientWidth,
      h = air.clientHeight;
    if (!w || !h) return;
    const c = airx,
      rd = state.reduce;
    dt = Math.min(dt || 0, 0.1);
    const W = Math.round(w * state.dpr),
      H = Math.round(h * state.dpr);
    if (Math.abs(air.width - W) > 1 || Math.abs(air.height - H) > 1) {
      air.width = W;
      air.height = H;
    }
    airP += (Math.min(imSt, 2) - airP) * (1 - Math.exp(-dt * (rd ? 60 : 5)));
    airAn += ((ipaE.classList.contains('on') ? 1 : 0) - airAn) * (1 - Math.exp(-dt * (rd ? 60 : 6)));
    const ok = iprE.classList.contains('on');
    if (ok && !airOk) airF = rd ? 9 : 0;
    airOk = ok;
    if (!rd) {
      airC += dt;
      airF += dt;
    }
    const T = airC,
      cx = w / 2,
      cy = h * 0.46,
      R = [0.43, 0.29, 0.16].map(k => k * w),
      Y = 0.34,
      s = Math.min(airP, 2),
      i0 = Math.min(s | 0, 1),
      rx = R[i0] + (R[i0 + 1] - R[i0]) * (s - i0),
      e = s / 2;
    if (!rd) airA += dt * 0.8 * Math.pow(R[0] / rx, 1.4);
    const wob = a => 1 + 0.2 * airAn * Math.sin(3 * a + T * 2.4),
      px = cx + rx * wob(airA) * Math.cos(airA),
      py = cy + rx * Y * wob(airA) * Math.sin(airA),
      dot = (x, y, a, r) => {
        c.fillStyle = state.ik(a);
        c.beginPath();
        c.arc(x, y, r, 0, 7);
        c.fill();
      },
      body = k => {
        for (let n = 14; n > 0; n--) {
          const a = airA - n * 0.07,
            f = 1 - n / 15,
            q = wob(a);
          dot(cx + rx * q * Math.cos(a), cy + rx * Y * q * Math.sin(a), 0.5 * f * f * k, 0.5 + 1.5 * f);
        }
        c.fillStyle = state.ik(0.95 * k);
        state.sp(c, px, py, 4.4 + (rd ? 0 : 0.8 * Math.sin(T * 6)), 1);
      };
    c.setTransform(state.dpr, 0, 0, state.dpr, 0, 0);
    c.clearRect(0, 0, w, h);
    c.lineCap = 'round';
    c.lineWidth = 1;
    R.forEach((r, i) => {
      c.setLineDash([2, 5]);
      c.strokeStyle = state.ik(0.14 + 0.42 * (1 - state.clamp(Math.abs(s - i))));
      c.beginPath();
      c.ellipse(cx, cy, r, r * Y, 0, 0, 7);
      c.stroke();
    });
    if (airAn > 0.02) {
      c.strokeStyle = state.ik(0.5 * airAn);
      c.setLineDash([1, 4]);
      c.beginPath();
      c.ellipse(cx + 5 * Math.sin(T * 1.7), cy, rx * 1.06, rx * Y * 1.18, 0.1 * Math.sin(T * 1.3), 0, 7);
      c.stroke();
    }
    c.setLineDash([]);
    const isZh = (core.i18n.locale() || '').indexOf('zh') === 0;
    c.font = core.canvasFont(700, isZh ? 9 : 8, 'Inter,system-ui,sans-serif');
    c.textAlign = 'center';
    c.textBaseline = 'alphabetic';
    [t('tra.stepFormat'), t('tra.stepFile'), t('tra.stepConfirm')].forEach((l, i) => {
      c.fillStyle = state.ik(0.3 + 0.6 * (1 - state.clamp(Math.abs(s - i))));
      const lbl = isZh ? l : l.toUpperCase().split('').join(String.fromCharCode(8202));
      c.fillText(lbl, cx, cy + R[i] * Y + 9);
    });
    const front = Math.sin(airA) >= 0;
    if (!front) body(0.5);
    const g = c.createRadialGradient(cx, cy, 0, cx, cy, 36);
    g.addColorStop(0, state.ik(0.34 + 0.3 * e));
    g.addColorStop(1, state.ik(0));
    c.fillStyle = g;
    c.beginPath();
    c.arc(cx, cy, 36, 0, 7);
    c.fill();
    c.strokeStyle = state.ik(0.2 + 0.55 * e);
    for (let k = 0; k < 2; k++) {
      c.beginPath();
      c.arc(cx, cy, 15 + 3 * e, T * 0.5 + k * Math.PI, T * 0.5 + k * Math.PI + 1.3);
      c.stroke();
    }
    c.fillStyle = state.ik(0.95);
    state.sp(c, cx, cy, 5 + 3.5 * e + (rd ? 0 : 0.6 * Math.sin(T * 2.4)), 1);
    if (front) body(1);
    if (airF < 1.8) {
      const u = airF / 1.8;
      c.lineWidth = 1.5;
      c.strokeStyle = state.ik(0.8 * (1 - u) * (1 - u));
      c.beginPath();
      c.arc(cx, cy, 10 + w * 0.46 * (1 - Math.pow(1 - u, 3)), 0, 7);
      c.stroke();
    }
  }

  if (typeof core.registerLockScrub === 'function') {
    core.registerLockScrub('you.transfer', scrubTransferCaches);
  }

  return { drawAir, air, refreshSnapshots, scrubTransferCaches };
};
