// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import '../../domain/vault/vault_models.dart';

/// Canonical dictionary keys for PeriodIQ v4 M3.
abstract final class I18nKeys {
  // ---- lang (E-layer self-names & short header labels)
  static const String langZhCn = 'lang.zh-CN';
  static const String langEn = 'lang.en';
  static const String langEs = 'lang.es';
  static const String langShortZh = 'lang.short.zh-CN';
  static const String langShortEn = 'lang.short.en';
  static const String langShortEs = 'lang.short.es';

  // ---- dock (T-layer functional navigation labels)
  static const String dockToday = 'dock.today';
  static const String dockCal = 'dock.cal';
  static const String dockHist = 'dock.hist';
  static const String dockIns = 'dock.ins';
  static const String dockYou = 'dock.you';

  // ---- shell (page tags are E-layer; window chrome is T-layer)
  static const String shellAccess = 'shell.access';
  static const String shellPageToday = 'shell.pageToday';
  static const String shellPageCal = 'shell.pageCal';
  static const String shellPageHist = 'shell.pageHist';
  static const String shellPageIns = 'shell.pageIns';
  static const String shellPageYou = 'shell.pageYou';
  static const String shellPageJournal = 'shell.pageJournal';
  static const String shellMinimize = 'shell.minimize';
  static const String shellMaximize = 'shell.maximize';
  static const String shellRestore = 'shell.restore';
  static const String shellClose = 'shell.close';
  static const String shellThemeToggleAria = 'shell.themeToggleAria';

  // ---- ui common + CLDR plural pairs
  static const String uiToday = 'ui.today';
  static const String uiConfirm = 'ui.confirm';
  static const String uiCancel = 'ui.cancel';
  static const String uiClose = 'ui.close';
  static const String uiBack = 'ui.back';
  static const String uiRetry = 'ui.retry';
  static const String uiSave = 'ui.save';
  static const String uiEdit = 'ui.edit';
  static const String uiDelete = 'ui.delete';
  static const String uiDone = 'ui.done';
  static const String uiContinue = 'ui.continue';
  static const String uiNone = 'ui.none';
  static const String uiDaysUnit = 'ui.daysUnit';
  static const String uiCorruptionBannerTitle = 'ui.corruptionBannerTitle';
  static const String uiCorruptionBannerBody = 'ui.corruptionBannerBody';
  static const String uiCorruptionBannerDismiss = 'ui.corruptionBannerDismiss';
  static const String uiOf = 'ui.of';
  static const String uiDayBase = 'ui.day';
  static const String uiDayOne = 'ui.day.one';
  static const String uiDayOther = 'ui.day.other';
  static const String uiDayWBase = 'ui.dayW';
  static const String uiDayWOne = 'ui.dayW.one';
  static const String uiDayWOther = 'ui.dayW.other';
  static const String uiCycleBase = 'ui.cycle';
  static const String uiCycleOne = 'ui.cycle.one';
  static const String uiCycleOther = 'ui.cycle.other';
  static const String uiCycleWBase = 'ui.cycleW';
  static const String uiCycleWOne = 'ui.cycleW.one';
  static const String uiCycleWOther = 'ui.cycleW.other';
  static const String uiRecordBase = 'ui.record';
  static const String uiRecordOne = 'ui.record.one';
  static const String uiRecordOther = 'ui.record.other';
  static const String uiRecordWBase = 'ui.recordW';
  static const String uiRecordWOne = 'ui.recordW.one';
  static const String uiRecordWOther = 'ui.recordW.other';

  // ---- error (covers 100% of DomainErrorCode.values)
  static const String errorWrongPassphrase = 'error.wrongPassphrase';
  static const String errorInvalidPassphrase = 'error.invalidPassphrase';
  static const String errorRiskAckRequired = 'error.riskAckRequired';
  static const String errorVaultLocked = 'error.vaultLocked';
  static const String errorVaultAlreadyInitialized =
      'error.vaultAlreadyInitialized';
  static const String errorJournalReadonly = 'error.journalReadonly';
  static const String errorDailyWindow = 'error.dailyWindow';
  static const String errorNotPeriodDay = 'error.notPeriodDay';
  static const String errorInvalidDaily = 'error.invalidDaily';
  static const String errorImportTooLarge = 'error.importTooLarge';
  static const String errorEmptyImport = 'error.emptyImport';
  static const String errorInvalidImport = 'error.invalidImport';
  static const String errorDataAnomaly = 'error.dataAnomaly';
  static const String errorValidationError = 'error.validationError';
  static const String errorCorruptionRecovered = 'error.corruptionRecovered';
  static const String errorLegacyMigrationFailed =
      'error.legacyMigrationFailed';

  /// Maps every [DomainErrorCode] to its localized error key.
  static String errorKeyFor(DomainErrorCode code) => switch (code) {
        DomainErrorCode.wrongPassphrase => errorWrongPassphrase,
        DomainErrorCode.invalidPassphrase => errorInvalidPassphrase,
        DomainErrorCode.riskAckRequired => errorRiskAckRequired,
        DomainErrorCode.vaultLocked => errorVaultLocked,
        DomainErrorCode.vaultAlreadyInitialized => errorVaultAlreadyInitialized,
        DomainErrorCode.journalReadonly => errorJournalReadonly,
        DomainErrorCode.dailyWindow => errorDailyWindow,
        DomainErrorCode.notPeriodDay => errorNotPeriodDay,
        DomainErrorCode.invalidDaily => errorInvalidDaily,
        DomainErrorCode.importTooLarge => errorImportTooLarge,
        DomainErrorCode.emptyImport => errorEmptyImport,
        DomainErrorCode.invalidImport => errorInvalidImport,
        DomainErrorCode.dataAnomaly => errorDataAnomaly,
        DomainErrorCode.validationError => errorValidationError,
        DomainErrorCode.corruptionRecovered => errorCorruptionRecovered,
        DomainErrorCode.legacyMigrationFailed => errorLegacyMigrationFailed,
      };

  // ---- E-layer shared calendar / today / history markers
  static const String authSky = 'auth.sky';
  static const String todayMark = 'today.todayMark';
  static const String calDow0 = 'cal.dow0';
  static const String calDow1 = 'cal.dow1';
  static const String calDow2 = 'cal.dow2';
  static const String calDow3 = 'cal.dow3';
  static const String calDow4 = 'cal.dow4';
  static const String calDow5 = 'cal.dow5';
  static const String calDow6 = 'cal.dow6';
  static const String histBrand = 'hist.brand';
  static const String histWhereBegins = 'hist.whereBegins';

  // ---- vault (single-user setup, unlock, 300s auto-lock, corruption, change, wipe)
  static const String vaultSetupTitle = 'vault.setupTitle';
  static const String vaultSetupSub = 'vault.setupSub';
  static const String vaultUnlockTitle = 'vault.unlockTitle';
  static const String vaultUnlockSub = 'vault.unlockSub';
  static const String vaultNicknameLabel = 'vault.nicknameLabel';
  static const String vaultNicknameHint = 'vault.nicknameHint';
  static const String vaultPassphraseLabel = 'vault.passphraseLabel';
  static const String vaultPassphraseConfirmLabel =
      'vault.passphraseConfirmLabel';
  static const String vaultPassphrasePlaceholder =
      'vault.passphrasePlaceholder';
  static const String vaultPassphraseConfirmPlaceholder =
      'vault.passphraseConfirmPlaceholder';
  static const String vaultPassphraseShow = 'vault.passphraseShow';
  static const String vaultPassphraseHide = 'vault.passphraseHide';
  static const String vaultUnlockAction = 'vault.unlockAction';
  static const String vaultCreateAction = 'vault.createAction';
  static const String vaultUnlocking = 'vault.unlocking';
  static const String vaultAutoLockNotice = 'vault.autoLockNotice';
  static const String vaultPassphraseMismatch = 'vault.passphraseMismatch';
  static const String vaultCorruptionTitle = 'vault.corruptionTitle';
  static const String vaultCorruptionBody = 'vault.corruptionBody';
  static const String vaultCorruptionDismiss = 'vault.corruptionDismiss';
  static const String vaultChangePassTitle = 'vault.changePassTitle';
  static const String vaultCurrentPassLabel = 'vault.currentPassLabel';
  static const String vaultNewPassLabel = 'vault.newPassLabel';
  static const String vaultChangePassConfirm = 'vault.changePassConfirm';
  static const String vaultChangePassSuccess = 'vault.changePassSuccess';
  static const String vaultLockNow = 'vault.lockNow';
  static const String vaultEmergencyWipeEntry = 'vault.emergencyWipeEntry';
  static const String vaultEmergencyWipeTitle = 'vault.emergencyWipeTitle';
  static const String vaultEmergencyWipeWarn = 'vault.emergencyWipeWarn';
  static const String vaultWipeCheck1 = 'vault.wipeCheck1';
  static const String vaultWipeCheck2 = 'vault.wipeCheck2';
  static const String vaultWipeCheck3 = 'vault.wipeCheck3';
  static const String vaultWipeCheck4 = 'vault.wipeCheck4';
  static const String vaultWipeHoldToReset = 'vault.wipeHoldToReset';
  static const String vaultWipeStepProgress = 'vault.wipeStepProgress';
  static const String vaultWipeAllAction = 'vault.wipeAllAction';
  static const String vaultWipeAllConfirm = 'vault.wipeAllConfirm';

  // ---- migrate (v3 single/multi-user migration & legacy cleanup)
  static const String migrateTitle = 'migrate.title';
  static const String migrateSingleSub = 'migrate.singleSub';
  static const String migrateMultiSub = 'migrate.multiSub';
  static const String migrateCandidateSummary = 'migrate.candidateSummary';
  static const String migrateJournalCountBase = 'migrate.journalCount';
  static const String migrateJournalCountOne = 'migrate.journalCount.one';
  static const String migrateJournalCountOther = 'migrate.journalCount.other';
  static const String migratePassphraseLabel = 'migrate.passphraseLabel';
  static const String migrateDeleteLegacyToggle =
      'migrate.deleteLegacyToggle';
  static const String migrateKeepLegacyHint = 'migrate.keepLegacyHint';
  static const String migrateStartAction = 'migrate.startAction';
  static const String migrateMigrating = 'migrate.migrating';
  static const String migrateStartFresh = 'migrate.startFresh';

  // ---- noPass (two-step deliberate friction risk panel)
  static const String noPassTitle = 'noPass.title';
  static const String noPassSubtitle = 'noPass.subtitle';
  static const String noPassStatusOn = 'noPass.statusOn';
  static const String noPassStatusOff = 'noPass.statusOff';
  static const String noPassStep1Title = 'noPass.step1Title';
  static const String noPassStep1Body = 'noPass.step1Body';
  static const String noPassRiskPhrase = 'noPass.riskPhrase';
  static const String noPassPasteBlockedHint = 'noPass.pasteBlockedHint';
  static const String noPassStep2Title = 'noPass.step2Title';
  static const String noPassEnableAction = 'noPass.enableAction';
  static const String noPassDisableAction = 'noPass.disableAction';
  static const String noPassDisabledToast = 'noPass.disabledToast';

  // ---- ovulation (de-gendered terms)
  static const String ovulationWindow = 'ovulation.window';
  static const String ovulationDay = 'ovulation.day';
  static const String ovulationWindowSummary = 'ovulation.windowSummary';

  // ---- you (E-layer zones/stamps + M3-A & M3-B controls)
  static const String youZone1 = 'you.zone1';
  static const String youZone2 = 'you.zone2';
  static const String youZone3 = 'you.zone3';
  static const String youZone4 = 'you.zone4';
  static const String youZone5 = 'you.zone5';
  static const String youNoName = 'you.noname';
  static const String youNone = 'you.none';
  static const String youSince = 'you.since';
  static const String youAppearance = 'you.appearance';
  static const String youThemeDark = 'you.themeDark';
  static const String youThemeLight = 'you.themeLight';
  static const String youThemeSystem = 'you.themeSystem';
  static const String youLanguage = 'you.language';
  static const String youSecurity = 'you.security';
  static const String youZoneProfile = 'you.zoneProfile';
  static const String youZoneVault = 'you.zoneVault';
  static const String youZoneData = 'you.zoneData';
  static const String youZoneAppearance = 'you.zoneAppearance';
  static const String youZoneAbout = 'you.zoneAbout';
  static const String youNicknameLabel = 'you.nicknameLabel';
  static const String youBirthdayLabel = 'you.birthdayLabel';
  static const String youWeightLabel = 'you.weightLabel';
  static const String youWeightUnit = 'you.weightUnit';
  static const String youProfileSaved = 'you.profileSaved';
  static const String youOptionalHint = 'you.optionalHint';
  static const String youClearField = 'you.clearField';
  static const String youExportTitle = 'you.exportTitle';
  static const String youExportJson = 'you.exportJson';
  static const String youExportCsv = 'you.exportCsv';
  static const String youExportSaved = 'you.exportSaved';
  static const String youExportSuccess = 'you.exportSuccess';
  static const String youImportTitle = 'you.importTitle';
  static const String youImportJson = 'you.importJson';
  static const String youImportCsv = 'you.importCsv';
  static const String youImportPickFile = 'you.importPickFile';
  static const String youImportLimitHint = 'you.importLimitHint';
  static const String youImportTooLarge = 'you.importTooLarge';
  static const String youImportSummary = 'you.importSummary';
  static const String youImportConfirmTitle = 'you.importConfirmTitle';
  static const String youImportConfirmBody = 'you.importConfirmBody';
  static const String youImportOverwriteAction = 'you.importOverwriteAction';
  static const String youAnomalyTitle = 'you.anomalyTitle';
  static const String youAnomalySub = 'you.anomalySub';
  static const String youAnomalyConfirmCheck = 'you.anomalyConfirmCheck';
  static const String youAnomalyProceed = 'you.anomalyProceed';
  static const String youSnapshotsTitle = 'you.snapshotsTitle';
  static const String youSnapshotsCount = 'you.snapshotsCount';
  static const String youSnapshotsNote = 'you.snapshotsNote';
  static const String youWipeZoneTitle = 'you.wipeZoneTitle';
  static const String youWipeHoldLabel = 'you.wipeHoldLabel';
  static const String youWipeHoldDone = 'you.wipeHoldDone';
  static const String youWipePassStep = 'you.wipePassStep';
  static const String youThemeRegistryHint = 'you.themeRegistryHint';
  static const String youVersionLabel = 'you.versionLabel';
  static const String youVersionUnavailable = 'you.versionUnavailable';
  static const String youOfflineManifestoTitle = 'you.offlineManifestoTitle';
  static const String youOfflineManifestoBody = 'you.offlineManifestoBody';
  static const String youLicenseTitle = 'you.licenseTitle';
  static const String youLicenseBody = 'you.licenseBody';
  static const String youDisclaimerTitle = 'you.disclaimerTitle';
  static const String youDisclaimerBody = 'you.disclaimerBody';

  // ---- today (M3-B)
  static const String todayModeDay = 'today.modeDay';
  static const String todayModeUntil = 'today.modeUntil';
  static const String todayCycleDay = 'today.cycleDay';
  static const String todayPeriodDay = 'today.periodDay';
  static const String todayOngoing = 'today.ongoing';
  static const String todayRecorded = 'today.recorded';
  static const String todayExpectedToday = 'today.expectedToday';
  static const String todayTomorrow = 'today.tomorrow';
  static const String todayInDays = 'today.inDays';
  static const String todayNoPred = 'today.noPred';
  static const String todayNoPredSub = 'today.noPredSub';
  static const String todayWinEst = 'today.winEst';
  static const String todayEstWin = 'today.estWin';
  static const String todayNextEst = 'today.nextEst';
  static const String todayNextEstSub = 'today.nextEstSub';
  static const String todayQuietTitle = 'today.quietTitle';
  static const String todayQuietSub = 'today.quietSub';
  static const String todayReturnToday = 'today.returnToday';
  static const String todayTapHint = 'today.tapHint';
  static const String todayOvWindow = 'today.ovWindow';
  static const String todayOvDay = 'today.ovDay';
  static const String todayOvCardTitle = 'today.ovCardTitle';
  static const String todayOvCardWindow = 'today.ovCardWindow';
  static const String todayOvCardPeak = 'today.ovCardPeak';
  static const String todayOvCardConfidence = 'today.ovCardConfidence';
  static const String todayOvCardNote = 'today.ovCardNote';
  static const String todayCard1Title = 'today.card1Title';
  static const String todayCard1DueToday = 'today.card1DueToday';
  static const String todayCard1DaysAwayBase = 'today.card1DaysAway';
  static const String todayCard1DaysAwayOne = 'today.card1DaysAway.one';
  static const String todayCard1DaysAwayOther = 'today.card1DaysAway.other';
  static const String todayCard1Src = 'today.card1Src';
  static const String todayCard2OpensInBase = 'today.card2OpensIn';
  static const String todayCard2OpensInOne = 'today.card2OpensIn.one';
  static const String todayCard2OpensInOther = 'today.card2OpensIn.other';
  static const String todayCard2OpenToday = 'today.card2OpenToday';
  static const String todayCard2PeakToday = 'today.card2PeakToday';
  static const String todayCard2ClosesToday = 'today.card2ClosesToday';
  static const String todayCard2ClosesTmr = 'today.card2ClosesTmr';
  static const String todayCard2Closed = 'today.card2Closed';
  static const String todayCard2OvWord = 'today.card2OvWord';
  static const String todayCard2Src = 'today.card2Src';
  static const String todayCard3FirstOpen = 'today.card3FirstOpen';
  static const String todayCard3FirstOpenSub = 'today.card3FirstOpenSub';
  static const String todayCard3Steady = 'today.card3Steady';
  static const String todayCard3Vary = 'today.card3Vary';
  static const String todayCard3AvgLine = 'today.card3AvgLine';
  static const String todayCard3Src = 'today.card3Src';
  static const String todayLogStart = 'today.logStart';
  static const String todayLogEnd = 'today.logEnd';
  static const String todayLogDateLabel = 'today.logDateLabel';
  static const String todayLogConfirmStart = 'today.logConfirmStart';
  static const String todayLogConfirmEnd = 'today.logConfirmEnd';
  static const String todayLogSaved = 'today.logSaved';

  // ---- cal (M3-B)
  static const String calPrevMonth = 'cal.prevMonth';
  static const String calNextMonth = 'cal.nextMonth';
  static const String calJumpToday = 'cal.jumpToday';
  static const String calLegendPeriod = 'cal.legendPeriod';
  static const String calLegendPredicted = 'cal.legendPredicted';
  static const String calLegendOvulation = 'cal.legendOvulation';
  static const String calPeriodDayN = 'cal.periodDayN';
  static const String calPredDayN = 'cal.predDayN';
  static const String calOvWindowDay = 'cal.ovWindowDay';
  static const String calOvPeakDay = 'cal.ovPeakDay';
  static const String calQuietDay = 'cal.quietDay';
  static const String calCycleDayN = 'cal.cycleDayN';
  static const String calUntilNextBase = 'cal.untilNext';
  static const String calUntilNextOne = 'cal.untilNext.one';
  static const String calUntilNextOther = 'cal.untilNext.other';
  static const String calMarkStart = 'cal.markStart';
  static const String calMarkEnd = 'cal.markEnd';
  static const String calClearDay = 'cal.clearDay';
  static const String calRemoveCycle = 'cal.removeCycle';
  static const String calPeriodRange = 'cal.periodRange';
  static const String calOngoing = 'cal.ongoing';
  static const String calNoPeriodDay = 'cal.noPeriodDay';
  static const String calFutureReadonly = 'cal.futureReadonly';
  static const String calDailySection = 'cal.dailySection';
  static const String calFlowLabel = 'cal.flowLabel';
  static const String calFlowTier1 = 'cal.flowTier1';
  static const String calFlowTier2 = 'cal.flowTier2';
  static const String calFlowTier3 = 'cal.flowTier3';
  static const String calFlowTier4 = 'cal.flowTier4';
  static const String calPainLabel = 'cal.painLabel';
  static const String calPainPresent = 'cal.painPresent';
  static const String calNoPain = 'cal.noPain';
  static const String calPainMild = 'cal.painMild';
  static const String calPainModerate = 'cal.painModerate';
  static const String calPainSevere = 'cal.painSevere';
  static const String calMoodLabel = 'cal.moodLabel';
  static const String calMoodLow = 'cal.moodLow';
  static const String calMoodCalm = 'cal.moodCalm';
  static const String calMoodBright = 'cal.moodBright';
  static const String calTagsLabel = 'cal.tagsLabel';
  static const String calTagsLimit = 'cal.tagsLimit';
  static const String calGateFuture = 'cal.gateFuture';
  static const String calGateOld = 'cal.gateOld';
  static const String calGateNotPeriod = 'cal.gateNotPeriod';
  static const String calDailySaved = 'cal.dailySaved';
  static const String calPickMoodHint = 'cal.pickMoodHint';
  static const String calTagCalm = 'cal.tag.calm';
  static const String calTagHappy = 'cal.tag.happy';
  static const String calTagEnergetic = 'cal.tag.energetic';
  static const String calTagSteady = 'cal.tag.steady';
  static const String calTagIrritable = 'cal.tag.irritable';
  static const String calTagAnxious = 'cal.tag.anxious';
  static const String calTagSad = 'cal.tag.sad';
  static const String calTagSensitive = 'cal.tag.sensitive';
  static const String calTagCramps = 'cal.tag.cramps';
  static const String calTagHeadache = 'cal.tag.headache';
  static const String calTagBloating = 'cal.tag.bloating';
  static const String calTagBackAche = 'cal.tag.back_ache';
  static const String calTagTenderBreasts = 'cal.tag.tender_breasts';
  static const String calTagFatigue = 'cal.tag.fatigue';
  static const String calTagNausea = 'cal.tag.nausea';
  static const String calTagCravings = 'cal.tag.cravings';
  static const String calTagAcne = 'cal.tag.acne';
  static const String calTagInsomnia = 'cal.tag.insomnia';
  static const String calJournalLabel = 'cal.journalLabel';
  static const String calJournalLocalOnly = 'cal.journalLocalOnly';
  static const String calJournalPlaceholder = 'cal.journalPlaceholder';
  static const String calJournalReadonlyPast = 'cal.journalReadonlyPast';
  static const String calJournalFutureDisabled = 'cal.journalFutureDisabled';
  static const String calJournalOpenStream = 'cal.journalOpenStream';
  static const String calJournalSaving = 'cal.journalSaving';
  static const String calJournalSaved = 'cal.journalSaved';
  static const String calBoundarySection = 'cal.boundarySection';
  static const String calBoundaryHint = 'cal.boundaryHint';
  static const String calQStill = 'cal.qStill';
  static const String calQInside = 'cal.qInside';
  static const String calQStartToday = 'cal.qStartToday';
  static const String calQWas = 'cal.qWas';
  static const String calGcEdit = 'cal.gcEdit';
  static const String calGcFuture = 'cal.gcFuture';
  static const String calGcOld = 'cal.gcOld';
  static const String calGcNone = 'cal.gcNone';
  static const String calGateFutureTitle = 'cal.gateFutureTitle';
  static const String calGateOldTitle = 'cal.gateOldTitle';
  static const String calGateQuietTitle = 'cal.gateQuietTitle';
  static const String calStatCd = 'cal.statCd';
  static const String calStatUntil = 'cal.statUntil';
  static const String calStatPeriodDay = 'cal.statPeriodDay';
  static const String calStatPredDay = 'cal.statPredDay';
  static const String calStatPeak = 'cal.statPeak';
  static const String calStatWindow = 'cal.statWindow';
  static const String calStatQuiet = 'cal.statQuiet';
  static const String calSubOngoing = 'cal.subOngoing';
  static const String calSubLogged = 'cal.subLogged';
  static const String calSubPredEst = 'cal.subPredEst';
  static const String calSubFlow = 'cal.subFlow';
  static const String calSubPain = 'cal.subPain';
  static const String calFeedbackStart = 'cal.feedbackStart';
  static const String calFeedbackEnd = 'cal.feedbackEnd';
  static const String calFeedbackClear = 'cal.feedbackClear';
  static const String calFeedbackRemove = 'cal.feedbackRemove';

  /// Maps a controlled `DailyRecordGate.allowedMoodTagIds` identifier to its
  /// localized dictionary key (`cal.tag.<id>`).
  static String moodTagKey(String id) => 'cal.tag.$id';

  // ---- mem (M3-B)
  static const String memTitle = 'mem.title';
  static const String memSubtitle = 'mem.subtitle';
  static const String memEmptyTitle = 'mem.emptyTitle';
  static const String memEmptySub = 'mem.emptySub';
  static const String memAddCycle = 'mem.addCycle';
  static const String memEditCycle = 'mem.editCycle';
  static const String memDeleteCycle = 'mem.deleteCycle';
  static const String memDeleteConfirm = 'mem.deleteConfirm';
  static const String memStartDate = 'mem.startDate';
  static const String memEndDate = 'mem.endDate';
  static const String memOngoingToggle = 'mem.ongoingToggle';
  static const String memNoteLabel = 'mem.noteLabel';
  static const String memNotePlaceholder = 'mem.notePlaceholder';
  static const String memInProgress = 'mem.inProgress';
  static const String memDayN = 'mem.dayN';
  static const String memCycleDays = 'mem.cycleDays';
  static const String memPeriodDays = 'mem.periodDays';
  static const String memAnomalousMark = 'mem.anomalousMark';
  static const String memAnomalousDeviation = 'mem.anomalousDeviation';
  static const String memCompareTitle = 'mem.compareTitle';
  static const String memCompareEmpty = 'mem.compareEmpty';
  static const String memAvgTag = 'mem.avgTag';
  static const String memOpenJournal = 'mem.openJournal';
  static const String memNoDailyData = 'mem.noDailyData';

  // ---- jrn (M3-B)
  static const String jrnTodayTitle = 'jrn.todayTitle';
  static const String jrnPastTitle = 'jrn.pastTitle';
  static const String jrnEmptyPast = 'jrn.emptyPast';
  static const String jrnLocalOnlyBanner = 'jrn.localOnlyBanner';
  static const String jrnCharCount = 'jrn.charCount';
  static const String jrnRelYesterday = 'jrn.relYesterday';
  static const String jrnRelDaysAgo = 'jrn.relDaysAgo';
  static const String jrnStEmpty = 'jrn.stEmpty';
  static const String jrnStSaving = 'jrn.stSaving';
  static const String jrnStSaved = 'jrn.stSaved';
  static const String jrnStError = 'jrn.stError';
  static const String jrnBack = 'jrn.back';

  // ---- ins (M3-B)
  static const String insAvgLabel = 'ins.avgLabel';
  static const String insEmptyTitle = 'ins.emptyTitle';
  static const String insEmptySub = 'ins.emptySub';
  static const String insNeedTwoCycles = 'ins.needTwoCycles';
  static const String insRegularSteady = 'ins.regularSteady';
  static const String insRegularVary = 'ins.regularVary';
  static const String insRegularWide = 'ins.regularWide';
  static const String insStatTotal = 'ins.statTotal';
  static const String insStatComplete = 'ins.statComplete';
  static const String insStatShortest = 'ins.statShortest';
  static const String insStatLongest = 'ins.statLongest';
  static const String insStatAvgPeriod = 'ins.statAvgPeriod';
  static const String insStatAnomalous = 'ins.statAnomalous';
  static const String insTypicalBand = 'ins.typicalBand';
  static const String insDragHint = 'ins.dragHint';
  static const String insCyclePointCap = 'ins.cyclePointCap';
  static const String insEvalTitle = 'ins.evalTitle';
  static const String insEvalEmpty = 'ins.evalEmpty';
  static const String insEvalSampleCount = 'ins.evalSampleCount';
  static const String insEvalMae = 'ins.evalMae';
  static const String insEvalCoverage = 'ins.evalCoverage';
  static const String insEvalHitRates = 'ins.evalHitRates';
  static const String insEvalTrend = 'ins.evalTrend';
  static const String insTrendImproving = 'ins.trendImproving';
  static const String insTrendStable = 'ins.trendStable';
  static const String insTrendDegrading = 'ins.trendDegrading';
  static const String insTraceToggle = 'ins.traceToggle';
  static const String insTraceStageCold = 'ins.traceStageCold';
  static const String insTraceStageBayes = 'ins.traceStageBayes';
  static const String insTraceStep1Name = 'ins.traceStep1Name';
  static const String insTraceStep2Name = 'ins.traceStep2Name';
  static const String insTraceStep3Name = 'ins.traceStep3Name';
  static const String insTraceStep4Name = 'ins.traceStep4Name';
  static const String insTraceStep5Name = 'ins.traceStep5Name';
  static const String insTraceStep6Name = 'ins.traceStep6Name';
  static const String insTraceStep1Desc = 'ins.traceStep1Desc';
  static const String insTraceStep2Desc = 'ins.traceStep2Desc';
  static const String insTraceStep3Desc = 'ins.traceStep3Desc';
  static const String insTraceStep4Desc = 'ins.traceStep4Desc';
  static const String insTraceStep5Desc = 'ins.traceStep5Desc';
  static const String insTraceStep6Desc = 'ins.traceStep6Desc';

  // ---- you native controls (M4)
  static const String youNativeSection = 'you.nativeSection';
  static const String youReminderTitle = 'you.reminderTitle';
  static const String youReminderSub = 'you.reminderSub';
  static const String youReminderPermDenied = 'you.reminderPermDenied';
  static const String youReminderAdvance = 'you.reminderAdvance';
  static const String youReminderAdvanceDays = 'you.reminderAdvanceDays';
  static const String youReminderOnDay = 'you.reminderOnDay';
  static const String youReminderOverdue = 'you.reminderOverdue';
  static const String youReminderDailyFill = 'you.reminderDailyFill';
  static const String youReminderCycleHour = 'you.reminderCycleHour';
  static const String youReminderDailyHour = 'you.reminderDailyHour';
  static const String youTiltTitle = 'you.tiltTitle';
  static const String youTiltSub = 'you.tiltSub';
  static const String youCloseActionTitle = 'you.closeActionTitle';
  static const String youCloseExit = 'you.closeExit';
  static const String youCloseTray = 'you.closeTray';
  static const String youStateOn = 'you.stateOn';
  static const String youStateOff = 'you.stateOff';

  // ---- multi-signal progressive disclosure (S1, #1, #3, #4, #5, #6)
  static const String s1Title = 's1.title';
  static const String s1DaysLabel = 's1.daysLabel';
  static const String s1RegLabel = 's1.regLabel';
  static const String s1RegRegular = 's1.regRegular';
  static const String s1RegModerate = 's1.regModerate';
  static const String s1RegIrregular = 's1.regIrregular';
  static const String s1Skip = 's1.skip';
  static const String s1PriorNote = 's1.priorNote';

  static const String disruptToggle = 'disrupt.toggle';
  static const String disruptIllness = 'disrupt.illness';
  static const String disruptHormonal = 'disrupt.hormonal';
  static const String disruptTravel = 'disrupt.travel';
  static const String disruptStress = 'disrupt.stress';
  static const String disruptMedication = 'disrupt.medication';
  static const String disruptOverdueCta = 'disrupt.overdueCta';
  static const String disruptInsNote = 'disrupt.insNote';

  static const String weightShiftNote = 'weight.shiftNote';

  static const String tzBannerText = 'tz.bannerText';
  static const String tzMarkAction = 'tz.markAction';
  static const String tzDismissAction = 'tz.dismissAction';

  static const String optinSection = 'optin.section';
  static const String optinMucusTitle = 'optin.mucusTitle';
  static const String optinMucusSub = 'optin.mucusSub';
  static const String optinPpgTitle = 'optin.ppgTitle';
  static const String optinPpgSub = 'optin.ppgSub';

  static const String mucusLabel = 'mucus.label';
  static const String mucusDry = 'mucus.dry';
  static const String mucusSticky = 'mucus.sticky';
  static const String mucusEggwhite = 'mucus.eggwhite';
  static const String mucusInsNote = 'mucus.insNote';

  static const String ppgTitle = 'ppg.title';
  static const String ppgGuide = 'ppg.guide';
  static const String ppgStart = 'ppg.start';
  static const String ppgStop = 'ppg.stop';
  static const String ppgRetry = 'ppg.retry';
  static const String ppgDone = 'ppg.done';
  static const String ppgStatePoor = 'ppg.statePoor';
  static const String ppgStateStabilizing = 'ppg.stateStabilizing';
  static const String ppgStateGood = 'ppg.stateGood';
  static const String ppgResultAccepted = 'ppg.resultAccepted';
  static const String ppgResultRejected = 'ppg.resultRejected';
  static const String ppgPermDenied = 'ppg.permDenied';
  static const String ppgThermalCutoff = 'ppg.thermalCutoff';
  static const String ppgDisclaimer = 'ppg.disclaimer';

  // ---- trace v2 stage labels
  static const String insTraceStageV2 = 'ins.traceStageV2';
  static const String insTraceStageHybrid = 'ins.traceStageHybrid';
  static const String insTraceStageFallback = 'ins.traceStageFallback';
  static const String insTraceV2Step1Name = 'ins.traceV2Step1Name';
  static const String insTraceV2Step1Desc = 'ins.traceV2Step1Desc';
  static const String insTraceV2Step2Name = 'ins.traceV2Step2Name';
  static const String insTraceV2Step2Desc = 'ins.traceV2Step2Desc';
  static const String insTraceV2Step3Name = 'ins.traceV2Step3Name';
  static const String insTraceV2Step3Desc = 'ins.traceV2Step3Desc';
  static const String insTraceCpStable = 'ins.traceCpStable';
  static const String insTraceCpMonitoring = 'ins.traceCpMonitoring';
  static const String insTraceCpSoftReset = 'ins.traceCpSoftReset';
  static const String insTraceRegimeL12 = 'ins.traceRegimeL12';
  static const String insTraceRegimeHybrid = 'ins.traceRegimeHybrid';
  static const String insTraceRegimeFallback = 'ins.traceRegimeFallback';
  static const String insTraceSignalsNone = 'ins.traceSignalsNone';
  static const String insTraceSigS1 = 'ins.traceSigS1';
  static const String insTraceSigDisrupt = 'ins.traceSigDisrupt';
  static const String insTraceSigWeight = 'ins.traceSigWeight';
  static const String insTraceSigTz = 'ins.traceSigTz';
  static const String insTraceSigMucus = 'ins.traceSigMucus';
  static const String insTraceSigPpg = 'ins.traceSigPpg';
}
