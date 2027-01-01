// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final Directory repoRoot = Directory.current;

  String readRepoFile(String relPath) {
    final File f = File(
      '${repoRoot.path}${Platform.pathSeparator}${relPath.replaceAll('/', Platform.pathSeparator)}',
    );
    expect(f.existsSync(), isTrue, reason: 'Missing required file: $relPath');
    return f.readAsStringSync();
  }

  group('Web & Native Host Bridge Contracts', () {
    test('bridge.js attaches PIQCore to window and globalThis and bounds optional timeoutMs', () {
      final String src = readRepoFile('web_frontend/js/core/bridge.js');
      expect(src, contains('const PIQCore ='));
      expect(src, contains('window.PIQCore = client'));
      expect(src, contains('globalThis.PIQCore = client'));
      expect(src, contains('function invoke(method, params, opts)'));
      expect(src, contains('opts.timeoutMs'));
      expect(src, contains('clearTimeout('));
    });

    test('index.html piq-boot CSS hides #pg-auth until bootstrap completes', () {
      final String html = readRepoFile('web_frontend/index.html');
      expect(
        html,
        contains(
          'html.piq-boot #app,html.piq-boot #dock,html.piq-boot #pg-auth{visibility:hidden!important}',
        ),
      );
    });

    test('api.auth.js starts in booting state and clears bootstrapError on status/lock sync', () {
      final String src = readRepoFile('web_frontend/js/core/api.auth.js');
      expect(src, contains("vaultState: 'booting'"));
      expect(src, contains('bootstrapError: null'));
      expect(src, contains('AUTH.bootstrapError = null;'));
    });

    test('api.domain.js surfaces bootError instead of masking bootstrap failures as locked', () {
      final String src = readRepoFile('web_frontend/js/core/api.domain.js');
      expect(src, contains("AUTH.vaultState = 'bootError';"));
      expect(src, contains('AUTH.bootstrapError = { code: code, message: message };'));
      expect(src, contains('resetForRetry: function ()'));
      expect(src, contains("E.text('BRIDGE_UNAVAILABLE')"));
    });

    test('auth.js defers opening while booting and renders bootError retry portal', () {
      final String src = readRepoFile('web_frontend/js/pages/auth.js');
      expect(src, contains("let mode = 'booting';"));
      expect(src, contains("st.vaultState === 'booting'"));
      expect(src, contains('buildBootErrorForm'));
      expect(src, contains("'bootError'"));
      expect(src, contains('window.__piqRetryBoot'));
      expect(src, isNot(contains('aria-describedby="auth.msg"')));
    });

    test('main.js uses bounded BOOT_RPC_OPTS and exposes __piqRetryBoot', () {
      final String src = readRepoFile('web_frontend/js/main.js');
      expect(src, contains('BOOT_RPC_OPTS'));
      expect(src, contains('timeoutMs: 15000'));
      expect(src, contains('let starting = false;'));
      expect(src, contains('window.__piqRetryBoot'));
    });

    test('Android MainActivity.kt preserves reqId, rejects bad tokens safely, and logs diagnostics', () {
      final String src = readRepoFile(
        'android/app/src/main/kotlin/io/github/yui0818/periodiq/MainActivity.kt',
      );
      expect(src, contains('PendingRpc'));
      expect(src, contains('bridge_ready'));
      expect(src, contains('js_callback_dropped'));
      expect(src, contains('rejected_bridge_token'));
    });

    test('Windows webview2_window.cpp rejects bad tokens with UNAUTHORIZED and resolves globalThis.PIQCore', () {
      final String src = readRepoFile('windows/runner/webview2_window.cpp');
      expect(src, contains('UNAUTHORIZED'));
      expect(src, contains('globalThis.PIQCore'));
    });

    test('v4.1 api.domain.js wires all 10 new RPC methods and extended prefs/profile/cycles', () {
      final String src = readRepoFile('web_frontend/js/core/api.domain.js');
      for (final String method in const <String>[
        "'cycles.setDisruptors'",
        "'weights.list'",
        "'weights.upsert'",
        "'weights.delete'",
        "'signals.list'",
        "'signals.upsertMucus'",
        "'signals.reportTimezone'",
        "'signals.dismissTzPrompt'",
        "'ppg.start'",
        "'ppg.stop'",
      ]) {
        expect(src, contains(method), reason: 'Missing RPC client binding $method');
      }
      expect(src, contains('cervicalMucusEnabled'));
      expect(src, contains('ppgEnabled'));
      expect(src, contains('typicalCycleDays'));
      expect(src, contains('selfRegularity'));
      expect(src, contains('disruptorFlags'));
    });

    test('v4.1 ppg.js binds all 3 PPG events, supports visibility pause, and stays strict monochrome', () {
      final String ppgJs = readRepoFile('web_frontend/js/core/ppg.js');
      expect(ppgJs, contains("'ppg:sample'"));
      expect(ppgJs, contains("'ppg:result'"));
      expect(ppgJs, contains("'ppg:error'"));
      expect(ppgJs, contains('visibilitychange'));
      expect(ppgJs, contains('prefers-reduced-motion:reduce'));
      expect(ppgJs, contains('function scrub()'));

      final String baseCss = readRepoFile('web_frontend/css/base.css');
      final int ppgStart = baseCss.indexOf('#ppg-sheet');
      expect(ppgStart, greaterThanOrEqualTo(0));
      final String ppgCss = baseCss.substring(ppgStart);
      expect(RegExp(r'#[0-9a-fA-F]{3,8}\b').hasMatch(ppgCss), isFalse,
          reason: 'PPG CSS must use monochrome var(--ink/--bg/--hl) tokens only');
      expect(RegExp(r'\b(red|green|amber|orange|yellow|lime|emerald)\b', caseSensitive: false)
          .hasMatch(ppgCss), isFalse,
          reason: 'PPG CSS must not contain chromatic color keywords');
    });

    test('v4.1 app.js scrubOnLock synchronously scrubs PPG, TZ banner, mucus, disruptors, and S1', () {
      final String appJs = readRepoFile('web_frontend/js/core/app.js');
      expect(appJs, contains('core.ppg.scrub()'));
      expect(appJs, contains("getElementById('tz-banner')"));
      expect(appJs, contains("getElementById('ppg-trigger')"));
      expect(appJs, contains("getElementById('disrupt-box')"));
      expect(appJs, contains("getElementById('mucus-box')"));
      expect(appJs, contains("getElementById('ins-v2-notes')"));
      expect(appJs, contains("querySelectorAll('[data-s1-days], [data-s1-reg]')"));
    });

    test('v4.1 platform.js tracks supportsPpg and web_frontend stays free of height_cm/bmi/remote URLs', () {
      final String plat = readRepoFile('web_frontend/js/core/platform.js');
      expect(plat, contains('supportsPpg'));

      final String pubspecSrc = readRepoFile('pubspec.yaml');
      final Match? verMatch =
          RegExp(r'^version:\s*([^\s#]+)', multiLine: true).firstMatch(pubspecSrc);
      final String versionName =
          verMatch == null ? '' : verMatch.group(1)!.trim().split('+').first;
      expect(versionName, isNotEmpty);

      for (final String rel in const <String>[
        'web_frontend/index.html',
        'web_frontend/js/core/api.domain.js',
        'web_frontend/js/core/api.auth.js',
        'web_frontend/js/core/state.js',
        'web_frontend/js/core/hydrate.js',
        'web_frontend/js/core/ppg.js',
        'web_frontend/js/pages/you.js',
      ]) {
        final String content = readRepoFile(rel);
        expect(content.toLowerCase(), isNot(contains('height_cm')),
            reason: '$rel must not reference height_cm');
        expect(RegExp(r'\bbmi\b', caseSensitive: false).hasMatch(content), isFalse,
            reason: '$rel must not reference BMI');
        final String stripped = content.replaceAll('http://www.w3.org/2000/svg', '');
        expect(RegExp(r'https?://', caseSensitive: false).hasMatch(stripped), isFalse,
            reason: '$rel must not contain remote URLs');
        expect(content, isNot(contains(versionName)),
            reason: '$rel must not contain hardcoded literal version $versionName');
      }
    });

    test('v4.1 Round 1 fixes: requesting phase in ppg.js, hydrate on updateProfile, overdue CTA cycle start', () {
      final String ppgJs = readRepoFile('web_frontend/js/core/ppg.js');
      expect(ppgJs, contains("phase = 'requesting'"));
      expect(ppgJs, contains('r.data.started !== true'));

      final String apiDomain = readRepoFile('web_frontend/js/core/api.domain.js');
      final int updStart = apiDomain.indexOf('updateProfile: function');
      expect(updStart, greaterThanOrEqualTo(0));
      final int updEnd = apiDomain.indexOf('profile: function', updStart);
      expect(updEnd, greaterThan(updStart));
      final String updSlice = apiDomain.substring(updStart, updEnd);
      expect(updSlice, contains('A.hydrate()'));
      expect(updSlice, contains("core.commit('api')"));

      final String todayJs = readRepoFile('web_frontend/js/pages/today.js');
      expect(todayJs, contains('const c = curCycle(core.m);'));
      expect(todayJs, contains('core.warpToDate(c ? c.s : core.m.TODAY'));
    });

    test('v4.1 Polish Sprint contracts: Calendar workspace, Today-only mucus, orbital S1, Insights traceDiagnostics, clean You Zone 01/05', () {
      final String todayCss = readRepoFile('web_frontend/css/today.css');
      expect(todayCss, contains('grid-area:tz'));
      expect(todayCss, isNot(contains('.tz-banner{position:fixed')));

      final String html = readRepoFile('web_frontend/index.html');
      final int dtlIdx = html.indexOf('id="dtl"');
      final int rgIdx = html.indexOf('id="rg"');
      final int mucusIdx = html.indexOf('id="mucus-box"');
      expect(dtlIdx, greaterThan(0));
      expect(rgIdx, greaterThan(dtlIdx));
      expect(mucusIdx, greaterThan(rgIdx),
          reason: '#mucus-box sits inline inside Daily details (#dtl / #rg) with Today-only toggle');
      expect(html, contains('id="mucus-tog"'));
      expect(html, contains('id="mucus-info-btn"'));
      expect(html, contains('id="mucus-info-pop"'));

      // Persistent celestial orbital calibration instrument + Android-only #6 PPG switch in Calendar.
      final int calIdx = html.indexOf('id="pg-cal"');
      final int orbIdx = html.indexOf('id="orb-cal"');
      final int ppgRowIdx = html.indexOf('id="ppg-optin-row"');
      final int youIdx = html.indexOf('id="pg-you"');
      expect(orbIdx, greaterThan(calIdx));
      expect(orbIdx, lessThan(youIdx));
      expect(ppgRowIdx, greaterThan(orbIdx));
      expect(ppgRowIdx, lessThan(youIdx),
          reason: '#ppg-optin-row (#s-ppg) must live inside Calendar orbital calibration footer, not You Zone 01');

      // Removed from You Zone 01 & You edit profile.
      expect(html, isNot(contains('id="optin-sec"')));
      expect(html, isNot(contains('id="s-mucus"')));
      expect(html, isNot(contains('id="you-s1"')));

      // Zone 05 About includes on-device model privacy note.
      expect(html, contains('data-i18n="you.model"'));
      expect(html, contains('data-i18n="you.modelText"'));

      // Journal renamed to 日记本 in zh-CN.
      final String zh = readRepoFile('web_frontend/js/i18n/zh-CN.js');
      expect(zh, contains("'journal.title': '日记本'"));
      expect(zh, contains("'mucus.label': '生理观察'"));
      expect(zh, contains("'mucus.eggwhite': '清透拉丝'"));

      // Calendar detail enforces strict Today-only mucus writability.
      final String calDet = readRepoFile('web_frontend/js/pages/calendar.detail.js');
      expect(calDet, contains('state.sel !== core.m.TODAY'));
      expect(calDet, contains("mucusBox.classList.add('is-ro')"));

      // You.js strips +buildMetadata dynamically (zero hardcoded version literals).
      final String youJs = readRepoFile('web_frontend/js/pages/you.js');
      expect(youJs, contains("split('+')[0]"));

      // Insights renders traceDiagnostics telemetry & scrubs on lock.
      final String insJs = readRepoFile('web_frontend/js/pages/insights.js');
      expect(insJs, contains('traceDiagnostics'));
      expect(insJs, contains('scrubTraceDrawer'));

      final String appJs = readRepoFile('web_frontend/js/core/app.js');
      expect(appJs, contains('if (tg && !reduce)'));
      expect(appJs, contains('else inn.api.selectDay && inn.api.selectDay(opt.date);'));
      expect(appJs, contains("getElementById('orb-cal-panel')"));
      expect(appJs, contains("getElementById('mucus-info-pop')"));
      expect(appJs, contains("getElementById('x-trace-body')"));
    });

    test('v4.1 Monochrome Optical PPG Viewfinder (A1), Today Companion Star-Pill (A2), and Mobile Glass Perf Parity', () {
      final String html = readRepoFile('web_frontend/index.html');

      // A2: #ppg-trigger sits inside #comp-arc (#ppg-entry-wrap) after #sw and before .grid.
      final int todayIdx = html.indexOf('id="pg-today"');
      final int headerEndIdx = html.indexOf('</header>', todayIdx);
      final int swIdx = html.indexOf('id="sw"', todayIdx);
      final int compArcIdx = html.indexOf('id="comp-arc"', todayIdx);
      final int chipsIdx = html.indexOf('id="chips"', todayIdx);
      final int gridIdx = html.indexOf('<section class="grid">', todayIdx);
      final int ppgTriggerIdx = html.indexOf('id="ppg-trigger"');
      expect(todayIdx, greaterThan(0));
      expect(headerEndIdx, greaterThan(todayIdx));
      expect(compArcIdx, greaterThan(swIdx));
      expect(ppgTriggerIdx, greaterThan(headerEndIdx),
          reason: '#ppg-trigger must NOT live inside #pg-today header');
      expect(ppgTriggerIdx, greaterThan(chipsIdx),
          reason: '#ppg-trigger satellite micro-node must sit after #chips inside #comp-arc');
      expect(ppgTriggerIdx, lessThan(gridIdx),
          reason: '#ppg-trigger must sit before .grid');
      expect(html, contains('id="ppg-entry-wrap"'));

      // A1: #ppg-finder and #ppg-fx canvases live inside #ppg-sheet.
      final int sheetIdx = html.indexOf('id="ppg-sheet"');
      final int finderIdx = html.indexOf('id="ppg-finder"');
      final int fxIdx = html.indexOf('id="ppg-fx"');
      expect(sheetIdx, greaterThan(0));
      expect(finderIdx, greaterThan(sheetIdx));
      expect(fxIdx, greaterThan(sheetIdx));

      // ppg.js decodes lumaFrame, renders real wave, and synchronously wipes buffers & canvases on close/scrub.
      final String ppgJs = readRepoFile('web_frontend/js/core/ppg.js');
      expect(ppgJs, contains('lumaFrame'));
      expect(ppgJs, contains('decodeLumaFrame'));
      expect(ppgJs, contains('p.wave'));
      expect(ppgJs, contains('lumaImgData.data.fill(0)'));
      expect(ppgJs, contains('finderCtx.clearRect('));
      expect(ppgJs, contains('fxCtx.clearRect('));
      expect(ppgJs, contains('offCtx.clearRect('));
      expect(ppgJs, contains('wipeOpticalBuffers()'));

      // Mobile perf parity in base.css: .page.entering must NOT carry will-change:opacity,transform.
      final String baseCss = readRepoFile('web_frontend/css/base.css');
      expect(baseCss, isNot(contains('.page.entering{will-change:opacity,transform}')));
      expect(baseCss, contains('.page.entering{will-change:opacity}'));
      expect(baseCss, contains('.page.entering .pgi{will-change:transform'));
      expect(baseCss, contains('body:not(.piq-shell) .glass{isolation:isolate;box-shadow:'));

      // Strict monochrome gate on entire #ppg-sheet CSS section.
      final int ppgStart = baseCss.indexOf('#ppg-sheet');
      expect(ppgStart, greaterThanOrEqualTo(0));
      final String ppgCss = baseCss.substring(ppgStart);
      expect(RegExp(r'#[0-9a-fA-F]{3,8}\b').hasMatch(ppgCss), isFalse);
      expect(RegExp(r'\b(red|green|amber|orange|yellow|lime|emerald)\b', caseSensitive: false)
          .hasMatch(ppgCss), isFalse);
    });

    test('v4.1 PPG Visual Choreography: 心率观测 copy, 64x64 clarity, aligning/measuring stages, and graceful dismiss vs sync scrub', () {
      final String zh = readRepoFile('web_frontend/js/i18n/zh-CN.js');
      final String en = readRepoFile('web_frontend/js/i18n/en.js');
      final String es = readRepoFile('web_frontend/js/i18n/es.js');
      expect(zh, contains("'ppg.entryPill': '心率观测'"));
      expect(zh, contains("'ppg.title': '心率观测'"));
      expect(zh, contains("'optin.ppgTitle': '晨起心率观测'"));
      expect(zh, contains('18 秒'));
      expect(en, contains("'ppg.entryPill': 'Heart rate'"));
      expect(en, contains('~18 s'));
      expect(es, contains("'ppg.entryPill': 'Ritmo'"));
      expect(es, contains('~18 s'));

      final String html = readRepoFile('web_frontend/index.html');
      expect(html, contains('id="ppg-live"'));
      expect(html, contains('data-stage="idle"'));
      expect(html, contains('data-closing="false"'));
      expect(html, contains('class="ppg-orb-a"'));
      expect(html, contains('class="ppg-orb-b"'));
      expect(html, contains('class="sat-ico sat-heart"'));
      expect(html, isNot(contains('class="ppg-ret-corner"')));

      final String ppgJs = readRepoFile('web_frontend/js/core/ppg.js');
      expect(ppgJs, contains('const DEFAULT_SEC = 18;'));
      expect(ppgJs, contains('const APERTURE_SIZE = 168;'));
      expect(RegExp(r'const DISMISS_MS = (460|760);').hasMatch(ppgJs), isTrue,
          reason: 'DISMISS_MS should match calibrated dismiss duration (460 or 760)');
      expect(ppgJs, contains('ensureOffscreenBuffer(dim)'));
      expect(ppgJs, contains('lumaHist'));
      expect(ppgJs, contains("p.stage === 'aligning' || p.stage === 'measuring'"));
      expect(ppgJs, contains('p.liveBpm'));
      expect(ppgJs, contains('p.aeLocked'));
      expect(ppgJs, contains("sheet.dataset.closing = 'true'"));
      expect(ppgJs, contains('shutterT'));
      expect(ppgJs, contains('irisReveal'));
      expect(ppgJs, contains('dismiss,'));
      expect(ppgJs, contains('function scrub()'));

      final String baseCss = readRepoFile('web_frontend/css/base.css');
      expect(baseCss, contains('#ppg-sheet[data-stage="aligning"] .ppg-finder{opacity:1;filter:none;transform:scale(1)}'));
      expect(baseCss, contains('#ppg-sheet[data-stage="aligning"] .ppg-center{opacity:0;transform:scale(.86)}'));
      expect(baseCss, contains('#ppg-sheet[data-stage="measuring"] .ppg-finder{opacity:.28;filter:blur(6px)'));
      expect(baseCss, contains('#ppg-sheet[data-closing="true"]'));

      final String appJs = readRepoFile('web_frontend/js/core/app.js');
      final int topLayerIdx = appJs.indexOf('function topLayer()');
      expect(topLayerIdx, greaterThan(0));
      final String topLayerSlice = appJs.substring(topLayerIdx, topLayerIdx + 360);
      expect(topLayerSlice, contains('core.ppg.dismiss()'),
          reason: 'Hardware back must invoke graceful core.ppg.dismiss()');
      final int scrubIdx = appJs.indexOf('const scrubOnLock = function scrubOnLock');
      expect(scrubIdx, greaterThan(0));
      final int scrubEnd = appJs.indexOf("PIQCore.onEvent('vault:locked'", scrubIdx);
      expect(scrubEnd, greaterThan(scrubIdx));
      final String scrubSlice = appJs.substring(scrubIdx, scrubEnd);
      expect(scrubSlice, contains('core.ppg.scrub()'),
          reason: 'vault:locked scrubOnLock must keep synchronous core.ppg.scrub()');
    });

    test('v4.1 Insights Unified Observatory (#ins-obs-sec) & Bare Hairline Pulse (#ins-rhr-sec): on-demand visibility, monochrome chart, lock scrub, and CSS size gate', () {
      final String html = readRepoFile('web_frontend/index.html');
      final int insIdx = html.indexOf('id="pg-ins"');
      final int obsSecIdx = html.indexOf('id="ins-obs-sec"', insIdx);
      final int cwIdx = html.indexOf('id="cw"', obsSecIdx);
      final int rhrSecIdx = html.indexOf('id="ins-rhr-sec"', obsSecIdx);
      final int fcIdx = html.indexOf('id="x-forecast"', insIdx);
      expect(insIdx, greaterThan(0));
      expect(obsSecIdx, greaterThan(insIdx));
      expect(rhrSecIdx, greaterThan(cwIdx),
          reason: 'Bare hairline #ins-rhr-sec must sit directly below unified #cw inside #ins-obs-sec');
      expect(rhrSecIdx, lessThan(fcIdx),
          reason: '#ins-rhr-sec must sit before #x-forecast inside #pg-ins');
      expect(html, contains('id="obs-sw"'));
      expect(html, contains('id="ins-rhr-sec" class="rhr-band" hidden'));
      expect(html, contains('id="rhr-mini"'));
      expect(html, contains('id="rhr-chart"'));
      expect(html, contains('id="rhr-strip"'));
      expect(html, contains('id="rhr-tip"'));
      expect(html, contains('id="rhr-cap"'));
      expect(html, contains('id="rhr-info-btn"'));
      expect(html, contains('id="rhr-info-pop"'));
      expect(html, isNot(contains('id="rhr-sub"')));
      expect(html, isNot(contains('id="rhr-cw"')));

      // Editorial Restraint & Progressive Disclosure sweep contracts (DNA.md §II).
      final int rhrPopIdx = html.indexOf('id="rhr-info-pop"', rhrSecIdx);
      final int rhrStripIdx = html.indexOf('id="rhr-strip"', rhrSecIdx);
      expect(rhrPopIdx, greaterThan(rhrSecIdx));
      expect(rhrStripIdx, greaterThan(rhrPopIdx),
          reason: '#rhr-strip must live inside collapsible #rhr-info-pop');
      expect(rhrStripIdx, lessThan(fcIdx));
      expect(html, contains('id="rhr-cap" class="rl sr-only"'));

      // PPG optical sheet progressive disclosure (#ppg-info-btn / #ppg-info-pop).
      final int ppgSheetIdx = html.indexOf('id="ppg-sheet"');
      final int ppgInfoBtnIdx = html.indexOf('id="ppg-info-btn"', ppgSheetIdx);
      final int ppgInfoPopIdx = html.indexOf('id="ppg-info-pop"', ppgSheetIdx);
      final int ppgGuideIdx = html.indexOf('class="ppg-guide"', ppgSheetIdx);
      final int ppgDiscIdx = html.indexOf('class="ppg-disc"', ppgSheetIdx);
      final int ppgStageIdx = html.indexOf('class="ppg-stage"', ppgSheetIdx);
      expect(ppgInfoBtnIdx, greaterThan(ppgSheetIdx));
      expect(ppgInfoPopIdx, greaterThan(ppgInfoBtnIdx));
      expect(ppgGuideIdx, greaterThan(ppgInfoPopIdx));
      expect(ppgDiscIdx, greaterThan(ppgGuideIdx));
      expect(ppgDiscIdx, lessThan(ppgStageIdx),
          reason: 'PPG guide & disclaimer must be tucked inside #ppg-info-pop');

      // Calendar orbital PPG opt-in disclosure (#ppg-optin-info-btn / #ppg-optin-info-pop).
      expect(html, contains('id="ppg-optin-info-btn"'));
      expect(html, contains('id="ppg-optin-info-pop"'));

      // Insights #x-forecast multi-signal notes disclosure (#ins-v2-btn -> #ins-v2-notes).
      expect(html, contains('id="ins-v2-btn"'));

      // Today #k1 initial prior note tucked inside .src-pop.piq-callout.
      final int k1Idx = html.indexOf('id="k1"');
      final int k1PopIdx = html.indexOf('class="src-pop piq-callout"', k1Idx);
      final int k1PriorIdx = html.indexOf('id="k1-prior-note"', k1Idx);
      final int k2Idx = html.indexOf('id="k2"');
      expect(k1PopIdx, greaterThan(k1Idx));
      expect(k1PriorIdx, greaterThan(k1PopIdx),
          reason: '#k1-prior-note must sit inside #k1 .src-pop.piq-callout');
      expect(k1PriorIdx, lessThan(k2Idx));

      final String insJs = readRepoFile('web_frontend/js/pages/insights.js');
      expect(insJs, contains('SIGNALS.ppg_rhr'));
      expect(insJs, contains('bindRhr'));
      expect(insJs, contains('drawRhr'));
      expect(insJs, contains('resetRhr'));
      expect(insJs, contains('closeRhrPop'));
      expect(insJs, contains('closeV2Notes'));

      final String insChartJs = readRepoFile('web_frontend/js/pages/insights.chart.js');
      expect(insChartJs, contains('function drawRhr('));
      expect(insChartJs, contains('PIQStarAtlas.drawGlow'));
      expect(insChartJs, contains('PIQStarAtlas.drawFlare'));
      expect(insChartJs, contains('PIQStarAtlas.ik'));

      final String appJs = readRepoFile('web_frontend/js/core/app.js');
      final int scrubIdx = appJs.indexOf('const scrubOnLock = function scrubOnLock');
      final int scrubEnd = appJs.indexOf("PIQCore.onEvent('vault:locked'", scrubIdx);
      expect(scrubIdx, greaterThan(0));
      expect(scrubEnd, greaterThan(scrubIdx));
      final String scrubSlice = appJs.substring(scrubIdx, scrubEnd);
      expect(scrubSlice, contains("getElementById('ins-rhr-sec')"));
      expect(scrubSlice, contains("getElementById('rhr-info-pop')"));
      expect(scrubSlice, contains("getElementById('rhr-info-btn')"));
      expect(scrubSlice, contains("getElementById('ppg-optin-info-pop')"));
      expect(scrubSlice, contains("getElementById('ins-v2-btn')"));
      expect(scrubSlice, contains("getElementById('rhr-chart')"));
      expect(scrubSlice, contains('clearRect('));

      final File insCssFile = File(
        '${repoRoot.path}${Platform.pathSeparator}web_frontend${Platform.pathSeparator}css${Platform.pathSeparator}insights.css',
      );
      expect(insCssFile.existsSync(), isTrue);
      final int insCssBytes = insCssFile.lengthSync();
      expect(insCssBytes, lessThanOrEqualTo(64000),
          reason: 'web_frontend/css/insights.css ($insCssBytes B) must stay <= 64,000 B');
      final String insCss = insCssFile.readAsStringSync();
      expect(insCss, contains('.rhr-band'));
      expect(insCss, contains('.rhr-strip'));
      expect(insCss, contains('"hd hd" "hero six" "trend trend" "fc fc"'));
      expect(insCss, contains('body.piq-shell #pg-ins #x-forecast{display:grid;grid-area:fc;'));
      expect(RegExp(r'#[0-9a-fA-F]{3,8}\b').hasMatch(insCss), isFalse,
          reason: 'insights.css must stay strictly monochrome (no hex colors)');
    });

    test('v4.1 Aesthetic & Unhurried Motion Invariants: .piq-callout, symmetric curves, Companion Arc, and Calendar alignment', () {
      final String motionJs = readRepoFile('web_frontend/js/core/motion.js');
      expect(motionJs, contains('const MIN_OPEN_MS = 440;'));
      expect(motionJs, contains('const MIN_CLOSE_MS = 380;'));
      expect(motionJs, contains("cubic-bezier(.18,.92,.26,1)"));
      expect(motionJs, contains("cubic-bezier(.22,.72,.24,1)"));
      expect(motionJs, contains('measureClose'));
      expect(motionJs, contains('gapAware'));
      expect(motionJs, isNot(contains('.34,.08,.24,1')));

      for (final String rel in const <String>[
        'web_frontend/css/base.css',
        'web_frontend/css/today.css',
        'web_frontend/css/calendar.css',
        'web_frontend/css/insights.css',
        'web_frontend/css/you.css',
        'web_frontend/js/pages/history.js',
        'web_frontend/js/pages/you.js',
      ]) {
        expect(readRepoFile(rel), isNot(contains('.34,.08,.24,1')),
            reason: '$rel must use symmetric smooth close easing, not .34,.08,.24,1');
      }

      final String baseCss = readRepoFile('web_frontend/css/base.css');
      expect(baseCss, contains(':is(.piq-callout,.ppg-info-pop)'));

      final String html = readRepoFile('web_frontend/index.html');
      // Calendar: #tdy removed, #orb-cal lives inside #mh .mtop before #mt.
      expect(html, isNot(contains('id="tdy"')));
      final int mhIdx = html.indexOf('id="mh"');
      final int orbCalIdx = html.indexOf('id="orb-cal"', mhIdx);
      final int mtIdx = html.indexOf('id="mt"', mhIdx);
      expect(orbCalIdx, greaterThan(mhIdx));
      expect(orbCalIdx, lessThan(mtIdx),
          reason: '#orb-cal must live in upper .mtop before #mt');
      expect(html, contains('class="orb-notches"'));
      expect(html, isNot(contains('class="orb-stops"')));
      expect(html, contains('class="d-pill d-glyph"'));

      // Today Companion Arc & drift micro-node.
      expect(html, contains('id="comp-arc"'));
      expect(html, contains('id="today-log-btn"'));
      expect(html, contains('id="drift-trigger"'));

      // Merged Meridian Forecast (#ns inside .x-fc-stage inside #x-forecast) & unboxed #x-trace-body.
      final int fcIdx = html.indexOf('id="x-forecast"');
      final int fcStageIdx = html.indexOf('class="x-fc-stage glass"', fcIdx);
      final int nsIdx = html.indexOf('id="ns"', fcIdx);
      expect(nsIdx, greaterThan(fcStageIdx));
      expect(html, contains('id="x-trace-body" class="x-trace-body" hidden'));

      // All ⓘ callouts de-boxed via .piq-callout (zero card-inside-card .glass on callouts).
      for (final String boxedCallout in const <String>[
        'class="tz-banner glass"',
        'class="src-pop glass"',
        'class="orb-ppg-pop glass"',
        'class="mucus-pop glass"',
        'class="rhr-pop glass"',
        'class="ins-v2-notes glass"',
      ]) {
        expect(html, isNot(contains(boxedCallout)),
            reason: 'Callout must be de-boxed with .piq-callout, not $boxedCallout');
      }
    });

    test('v4.1 Final Polish, Edge-to-Edge, Deduplication & Zero-Loss 120Hz Fluency Guards', () {
      // Android Edge-to-Edge: MainActivity sets transparent system bars across all API levels (incl. API 35+).
      final String mainAct = readRepoFile(
        'android/app/src/main/kotlin/io/github/yui0818/periodiq/MainActivity.kt',
      );
      expect(mainAct, contains('WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS'));
      expect(mainAct, contains('window.statusBarColor = Color.TRANSPARENT'));
      expect(mainAct, contains('window.navigationBarColor = Color.TRANSPARENT'));
      expect(mainAct, contains('isStatusBarContrastEnforced = false'));
      expect(mainAct, contains('isNavigationBarContrastEnforced = false'));
      expect(mainAct, contains('ViewCompat.setOnApplyWindowInsetsListener(rootView)'));
      expect(mainAct, contains('ViewCompat.requestApplyInsets(rootView)'));

      // Today #sw cross-OEM alignment hardening + satellite wordmark + PPG star-wave & 18 time-beads.
      final String todayCss = readRepoFile('web_frontend/css/today.css');
      expect(todayCss, contains('grid-template-rows:minmax(0,1fr)'));
      expect(todayCss, contains('align-items:stretch'));
      expect(todayCss, contains('.sat-heart'));
      final String ppgJs = readRepoFile('web_frontend/js/core/ppg.js');
      expect(ppgJs, contains('const BEAD_COUNT = 18;'));
      expect(ppgJs, contains('emitSkyWave('));

      // Calendar logarithmic ephemeris calibration + Time-Cadence Star-Beat glyphs + no inner duplicate header.
      final String calJs = readRepoFile('web_frontend/js/pages/calendar.js');
      expect(calJs, contains('ORB_LOG_K = 7'));
      expect(calJs, contains('orbDaysToFrac'));
      expect(calJs, contains('orbFracToDays'));
      final String html = readRepoFile('web_frontend/index.html');
      expect(html, isNot(contains('class="orb-cal-hd"')));
      expect(html, contains('id="orb-arc-halo"'));
      expect(html, contains('<b data-fc="mode" hidden>Backtest</b>'));

      // Single-source deduplication & 120Hz fluency caches.
      final String insJs = readRepoFile('web_frontend/js/pages/insights.js');
      expect(insJs, isNot(contains("id: 'rhr'")));
      expect(insJs, contains("is-rhr-hide"));
      expect(insJs, contains('shiftAllRects'));
      final String insChartJs = readRepoFile('web_frontend/js/pages/insights.chart.js');
      expect(insChartJs, contains('ensureCycLut'));
      expect(insChartJs, contains('ensureRhrLut'));
      final String fxJs = readRepoFile('web_frontend/js/core/fx.js');
      expect(fxJs, contains('drawDotFast'));
      expect(fxJs, contains('drawFlareFast'));
      final String ringJs = readRepoFile('web_frontend/js/pages/today.ring.js');
      expect(ringJs, contains('PInto'));
      expect(ringJs, contains('ringPts'));
    });

    test('v4.1 Motion, Reflow & Editorial Copy Refinement (Pillars 1-5)', () {
      final String html = readRepoFile('web_frontend/index.html');
      final int cwIdx = html.indexOf('id="cw"');
      final int beamIdx = html.indexOf('id="obs-beam"', cwIdx);
      final int capFoldIdx = html.indexOf('id="cap-fold"', cwIdx);
      final int capIdx = html.indexOf('id="cap"', capFoldIdx);
      expect(cwIdx, greaterThan(0));
      expect(beamIdx, greaterThan(cwIdx));
      expect(capFoldIdx, greaterThan(beamIdx));
      expect(capIdx, greaterThan(capFoldIdx));
      expect(html, contains('id="tilt-info-btn"'));
      expect(html, contains('id="tilt-info-pop"'));
      expect(html, isNot(contains('data-i18n="cal.pickMood"')));
      for (final String pruned in const <String>[
        'data-i18n="you.advS"',
        'data-i18n="you.onDayS"',
        'data-i18n="you.overS"',
        'data-i18n="you.fillS"',
      ]) {
        expect(html, isNot(contains(pruned)));
      }
      expect(html, contains('data-i18n="you.remindNote"'));

      // Pillar 1: focal-plane lens + continuous grid reflow without display:none snap.
      final File insCssFile = File(
        '${repoRoot.path}${Platform.pathSeparator}web_frontend${Platform.pathSeparator}css${Platform.pathSeparator}insights.css',
      );
      expect(insCssFile.lengthSync(), lessThanOrEqualTo(64000));
      final String insCss = insCssFile.readAsStringSync();
      expect(insCss, contains('.obs-beam'));
      expect(insCss, contains('.obs-fold'));
      expect(insCss, contains('grid-template-rows:0fr'));
      expect(insCss, contains('#pg-ins #obs-lede:empty,#pg-ins #h1k:empty,#pg-ins #srct:empty,#pg-ins #x-forecast .lede{display:none}'));
      expect(RegExp(r'#cap\.is-rhr-hide\{[^}]*display:\s*none').hasMatch(insCss), isFalse);
      expect(RegExp(r'\.rhr-pulse-btn\{[^}]*display:\s*none').hasMatch(insCss), isFalse);
      final String insJs = readRepoFile('web_frontend/js/pages/insights.js');
      expect(insJs, contains('cw\$.dataset.lensDir'));
      expect(insJs, contains("capFold.classList.toggle('is-rhr-hide'"));
      expect(insJs, contains('swapHead('));

      // Pillar 2: Memory & Insights microcopy pruning.
      final String histCss = readRepoFile('web_frontend/css/history.css');
      expect(histCss, contains('#pg-hist .cyc .mut:empty{display:none}'));
      expect(insJs, contains("\$('#h1k').textContent = '';"));
      expect(insJs, contains("\$('#srct').textContent = '';"));

      // Pillar 3: tiered motion pacing above preserved floors.
      final String motionJs = readRepoFile('web_frontend/js/core/motion.js');
      expect(motionJs, contains('const MIN_OPEN_MS = 440;'));
      expect(motionJs, contains('const MIN_CLOSE_MS = 380;'));
      expect(motionJs, contains('const DEF_OPEN_POP_SHELL = 680;'));
      expect(motionJs, contains('const DEF_OPEN_CARD_MOB = 800;'));
      final String appJs = readRepoFile('web_frontend/js/core/app.js');
      expect(appJs, contains('mob ? 780 : 880'));
      expect(appJs, contains("getElementById('tilt-info-pop')"));
      expect(appJs, contains("getElementById('tilt-info-btn')"));

      // Pillar 4: continuous variable-font damping without expanding freeze.
      final String histJs = readRepoFile('web_frontend/js/pages/history.js');
      expect(histJs, contains('0.5 - 0.3 * oa[i]'));
      expect(histJs, contains('en._fCur'));
      expect(histJs, contains('1 - Math.exp(-dt * 3.2)'));
      expect(histJs, contains('1 - Math.exp(-dt * 5.2)'));
      expect(histJs, isNot(contains('if (!expanding && !entering)')));

      // Pillar 5: trilingual 体感星空视差 rename + disclosure wiring.
      final String zh = readRepoFile('web_frontend/js/i18n/zh-CN.js');
      final String en = readRepoFile('web_frontend/js/i18n/en.js');
      final String es = readRepoFile('web_frontend/js/i18n/es.js');
      expect(zh, contains("'you.tiltB': '体感星空视差'"));
      expect(en, contains("'you.tiltB': 'Motion sky parallax'"));
      expect(es, contains("'you.tiltB': 'Paralaje del cielo'"));
    });
  });
}
