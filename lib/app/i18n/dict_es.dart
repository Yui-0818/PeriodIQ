// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import '../../domain/vault/vault_models.dart';
import 'i18n_keys.dart';

/// Spanish (`es`) dictionary for PeriodIQ v4 M3.
const Map<String, String> dictEs = <String, String>{
  // ---- lang (E-layer self-names & short header labels)
  I18nKeys.langZhCn: '简体中文',
  I18nKeys.langEn: 'English',
  I18nKeys.langEs: 'Español',
  I18nKeys.langShortZh: '简',
  I18nKeys.langShortEn: 'EN',
  I18nKeys.langShortEs: 'ES',

  // ---- dock (T-layer)
  I18nKeys.dockToday: 'Hoy',
  I18nKeys.dockCal: 'Calendario',
  I18nKeys.dockHist: 'Memoria',
  I18nKeys.dockIns: 'Análisis',
  I18nKeys.dockYou: 'Tú',

  // ---- shell
  I18nKeys.shellAccess: 'Access',
  I18nKeys.shellPageToday: 'Today',
  I18nKeys.shellPageCal: 'Calendar',
  I18nKeys.shellPageHist: 'Memory',
  I18nKeys.shellPageIns: 'Insights',
  I18nKeys.shellPageYou: 'You',
  I18nKeys.shellPageJournal: 'Journal',
  I18nKeys.shellMinimize: 'Minimizar',
  I18nKeys.shellMaximize: 'Maximizar',
  I18nKeys.shellRestore: 'Restaurar',
  I18nKeys.shellClose: 'Cerrar',
  I18nKeys.shellThemeToggleAria: 'Cambiar apariencia',

  // ---- ui
  I18nKeys.uiToday: 'Hoy',
  I18nKeys.uiConfirm: 'Confirmar',
  I18nKeys.uiCancel: 'Cancelar',
  I18nKeys.uiClose: 'Cerrar',
  I18nKeys.uiBack: 'Volver',
  I18nKeys.uiRetry: 'Reintentar',
  I18nKeys.uiSave: 'Guardar',
  I18nKeys.uiEdit: 'Editar',
  I18nKeys.uiDelete: 'Eliminar',
  I18nKeys.uiDone: 'Hecho',
  I18nKeys.uiContinue: 'Continuar',
  I18nKeys.uiNone: 'Ninguno',
  I18nKeys.uiDaysUnit: 'días',
  I18nKeys.uiCorruptionBannerTitle: 'Recuperado tras un daño de almacenamiento',
  I18nKeys.uiCorruptionBannerBody:
      'Se aisló una copia dañada de la base de datos y se reconstruyó una bóveda limpia.',
  I18nKeys.uiCorruptionBannerDismiss: 'Entendido',
  I18nKeys.uiOf: 'de',
  I18nKeys.uiDayOne: '{n} día',
  I18nKeys.uiDayOther: '{n} días',
  I18nKeys.uiDayWOne: 'día',
  I18nKeys.uiDayWOther: 'días',
  I18nKeys.uiCycleOne: '{n} ciclo',
  I18nKeys.uiCycleOther: '{n} ciclos',
  I18nKeys.uiCycleWOne: 'ciclo',
  I18nKeys.uiCycleWOther: 'ciclos',
  I18nKeys.uiRecordOne: '{n} registro',
  I18nKeys.uiRecordOther: '{n} registros',
  I18nKeys.uiRecordWOne: 'registro',
  I18nKeys.uiRecordWOther: 'registros',

  // ---- error
  I18nKeys.errorWrongPassphrase: 'Frase de acceso incorrecta. Inténtalo de nuevo.',
  I18nKeys.errorInvalidPassphrase:
      'Usa entre 6 y 128 caracteres, sin repetir uno solo.',
  I18nKeys.errorRiskAckRequired:
      'Escribe la frase completa de confirmación de riesgo antes de activar el acceso sin frase.',
  I18nKeys.errorVaultLocked: 'La bóveda está bloqueada. Desbloquéala para continuar.',
  I18nKeys.errorVaultAlreadyInitialized:
      'Ya existe una bóveda local inicializada en este dispositivo.',
  I18nKeys.errorJournalReadonly:
      'Las fechas pasadas son de solo lectura y sus entradas de diario no se pueden editar.',
  I18nKeys.errorDailyWindow:
      'Los detalles diarios solo pueden registrarse para hoy o ayer.',
  I18nKeys.errorNotPeriodDay:
      'Este día no pertenece a un período y no admite detalles diarios.',
  I18nKeys.errorInvalidDaily:
      'Los detalles diarios están fuera de rango. Revísalos e inténtalo de nuevo.',
  I18nKeys.errorImportTooLarge:
      'Esta copia supera el límite de importación de 8 MiB en este dispositivo.',
  I18nKeys.errorEmptyImport:
      'Este archivo no contiene registros de ciclo y no se puede importar.',
  I18nKeys.errorInvalidImport:
      'Este archivo no es una copia de seguridad válida de PeriodIQ.',
  I18nKeys.errorDataAnomaly:
      'Se detectaron registros inusuales en el archivo. No se escribió nada.',
  I18nKeys.errorValidationError:
      'Los valores introducidos no son válidos. Revísalos e inténtalo de nuevo.',
  I18nKeys.errorCorruptionRecovered:
      'Se aisló un archivo dañado y se recuperó automáticamente.',
  I18nKeys.errorLegacyMigrationFailed:
      'Falló la verificación de la migración anterior. Tu archivo original sigue intacto.',

  // ---- E-layer shared calendar / today / history
  I18nKeys.authSky: 'Your sky',
  I18nKeys.todayMark: 'Today',
  I18nKeys.calDow0: 'S',
  I18nKeys.calDow1: 'M',
  I18nKeys.calDow2: 'T',
  I18nKeys.calDow3: 'W',
  I18nKeys.calDow4: 'T',
  I18nKeys.calDow5: 'F',
  I18nKeys.calDow6: 'S',
  I18nKeys.histBrand: 'Memory',
  I18nKeys.histWhereBegins: 'Where the sky begins.',

  // ---- vault
  I18nKeys.vaultSetupTitle: 'Comienzo',
  I18nKeys.vaultSetupSub: 'Define una clave que sea solo tuya',
  I18nKeys.vaultUnlockTitle: 'Anotar hoy',
  I18nKeys.vaultUnlockSub: 'Ingresa tu clave para abrir el cielo',
  I18nKeys.vaultNicknameLabel: 'Apodo',
  I18nKeys.vaultNicknameHint: 'Opcional · solo en este dispositivo',
  I18nKeys.vaultPassphraseLabel: 'Clave',
  I18nKeys.vaultPassphraseConfirmLabel: 'Confirmar clave',
  I18nKeys.vaultPassphrasePlaceholder: 'Escribe tu clave',
  I18nKeys.vaultPassphraseConfirmPlaceholder: 'Confirma tu clave',
  I18nKeys.vaultPassphraseShow: 'Mostrar',
  I18nKeys.vaultPassphraseHide: 'Ocultar',
  I18nKeys.vaultUnlockAction: 'Abrir',
  I18nKeys.vaultCreateAction: 'Crear bóveda',
  I18nKeys.vaultUnlocking: 'Abriendo…',
  I18nKeys.vaultAutoLockNotice:
      'Bloqueado automáticamente tras 5 minutos (300 s) fuera',
  I18nKeys.vaultPassphraseMismatch: 'Las frases de acceso no coinciden.',
  I18nKeys.vaultCorruptionTitle: 'Recuperado tras un daño de almacenamiento',
  I18nKeys.vaultCorruptionBody:
      'Se aisló un archivo de base de datos dañado para mantener segura tu bóveda.',
  I18nKeys.vaultCorruptionDismiss: 'Entendido',
  I18nKeys.vaultChangePassTitle: 'Cambiar frase de acceso',
  I18nKeys.vaultCurrentPassLabel: 'Frase de acceso actual',
  I18nKeys.vaultNewPassLabel: 'Nueva frase de acceso',
  I18nKeys.vaultChangePassConfirm: 'Actualizar frase de acceso',
  I18nKeys.vaultChangePassSuccess: 'Frase de acceso actualizada.',
  I18nKeys.vaultLockNow: 'Bloquear ahora',
  I18nKeys.vaultEmergencyWipeEntry: '¿Olvidaste la frase de acceso?',
  I18nKeys.vaultEmergencyWipeTitle: 'Restablecimiento de emergencia',
  I18nKeys.vaultEmergencyWipeWarn:
      'No existe puerta trasera de recuperación. Esto destruye permanentemente tu bóveda cifrada, claves, copias y diario.',
  I18nKeys.vaultWipeCheck1:
      'Entiendo que la frase de acceso no se puede recuperar',
  I18nKeys.vaultWipeCheck2:
      'Entiendo que todos los registros de ciclo se borrarán para siempre',
  I18nKeys.vaultWipeCheck3:
      'Entiendo que el diario privado y las copias se borrarán para siempre',
  I18nKeys.vaultWipeCheck4:
      'Confirmo que los datos locales no podrán recuperarse después',
  I18nKeys.vaultWipeHoldToReset:
      'Mantén pulsado para borrar y reiniciar la bóveda',
  I18nKeys.vaultWipeStepProgress: '{a} de {b} confirmaciones marcadas',
  I18nKeys.vaultWipeAllAction: 'Borrar todos los datos',
  I18nKeys.vaultWipeAllConfirm: 'Verificar frase y borrar',

  // ---- migrate
  I18nKeys.migrateTitle: 'Migrar datos anteriores',
  I18nKeys.migrateSingleSub:
      'Se encontraron datos locales anteriores. Introduce tu frase previa para sellarlos en la bóveda cifrada.',
  I18nKeys.migrateMultiSub:
      'Se encontraron varios perfiles anteriores. Elige un perfil para migrar; los demás seguirán intactos salvo que elijas limpiarlos.',
  I18nKeys.migrateCandidateSummary: '{name} · {cycles} · {journals}',
  I18nKeys.migrateJournalCountOne: '{n} entrada de diario',
  I18nKeys.migrateJournalCountOther: '{n} entradas de diario',
  I18nKeys.migratePassphraseLabel: 'Frase de acceso anterior',
  I18nKeys.migrateDeleteLegacyToggle:
      'Sobrescribir con ceros y eliminar la base antigua sin cifrar tras verificar',
  I18nKeys.migrateKeepLegacyHint:
      'Déjalo desmarcado para conservar el archivo anterior intacto para los demás perfiles.',
  I18nKeys.migrateStartAction: 'Verificar y migrar',
  I18nKeys.migrateMigrating: 'Verificando y sellando la bóveda cifrada…',
  I18nKeys.migrateStartFresh: 'Omitir migración y empezar desde cero',

  // ---- noPass
  I18nKeys.noPassTitle: 'Acceso sin frase',
  I18nKeys.noPassSubtitle:
      'Resguarda la clave de tu bóveda en el almacén seguro del sistema para abrir sin frase.',
  I18nKeys.noPassStatusOn:
      'Activado · DEK resguardada en el almacén seguro del sistema',
  I18nKeys.noPassStatusOff:
      'Desactivado · bloquea al iniciar y tras 300 s en segundo plano',
  I18nKeys.noPassStep1Title: 'Paso 1 · Confirmación de riesgo',
  I18nKeys.noPassStep1Body:
      'Cualquiera que acceda a tu usuario del sistema desbloqueado podrá leer tus ciclos y diario. Escribe exactamente la frase siguiente (pegar desactivado):',
  I18nKeys.noPassRiskPhrase: NoPassphraseRiskAck.esConfirmationPhrase,
  I18nKeys.noPassPasteBlockedHint:
      'Pegar está desactivado aquí; escribe la frase manualmente.',
  I18nKeys.noPassStep2Title: 'Paso 2 · Verificar frase actual',
  I18nKeys.noPassEnableAction: 'Confirmar y activar',
  I18nKeys.noPassDisableAction: 'Desactivar y destruir clave resguardada',
  I18nKeys.noPassDisabledToast:
      'Acceso sin frase desactivado y clave resguardada destruida.',

  // ---- ovulation
  I18nKeys.ovulationWindow: 'Ventana ovulatoria',
  I18nKeys.ovulationDay: 'Día de ovulación',
  I18nKeys.ovulationWindowSummary:
      'Intervalo estadístico de ovulación estimado a partir de tus ciclos registrados.',

  // ---- you
  I18nKeys.youZone1: 'Zone 01',
  I18nKeys.youZone2: 'Zone 02',
  I18nKeys.youZone3: 'Zone 03',
  I18nKeys.youZone4: 'Zone 04',
  I18nKeys.youZone5: 'Zone 05',
  I18nKeys.youNoName: 'No nickname',
  I18nKeys.youNone: 'Nothing recorded yet',
  I18nKeys.youSince: 'Recording since {d}',
  I18nKeys.youAppearance: 'Apariencia',
  I18nKeys.youThemeDark: 'Noche',
  I18nKeys.youThemeLight: 'Día',
  I18nKeys.youThemeSystem: 'Sistema',
  I18nKeys.youLanguage: 'Idioma',
  I18nKeys.youSecurity: 'Seguridad y privacidad',
  I18nKeys.youM3bPreviewNote: 'Los lienzos de observación llegan en M3-B',
  I18nKeys.youZoneProfile: 'Perfil',
  I18nKeys.youZoneVault: 'Bóveda',
  I18nKeys.youZoneData: 'Datos y respaldo',
  I18nKeys.youZoneAppearance: 'Apariencia',
  I18nKeys.youZoneAbout: 'Acerca de',
  I18nKeys.youNicknameLabel: 'Apodo',
  I18nKeys.youBirthdayLabel: 'Fecha de nacimiento',
  I18nKeys.youWeightLabel: 'Peso',
  I18nKeys.youWeightUnit: 'kg',
  I18nKeys.youProfileSaved: 'Perfil guardado',
  I18nKeys.youOptionalHint: 'Opcional · solo local',
  I18nKeys.youClearField: 'Limpiar',
  I18nKeys.youExportTitle: 'Exportar respaldo',
  I18nKeys.youExportJson: 'Exportar respaldo JSON',
  I18nKeys.youExportCsv: 'Exportar ciclos CSV',
  I18nKeys.youExportSaved: 'Guardado en {path}',
  I18nKeys.youExportSuccess: 'Exportado (sin diario privado)',
  I18nKeys.youImportTitle: 'Importar y sobrescribir',
  I18nKeys.youImportJson: 'Importar JSON',
  I18nKeys.youImportCsv: 'Importar CSV',
  I18nKeys.youImportPickFile: 'Elegir archivo',
  I18nKeys.youImportLimitHint:
      'Máximo 8 MiB · crea copia cifrada previa',
  I18nKeys.youImportTooLarge: 'El archivo supera el límite de 8 MiB',
  I18nKeys.youImportSafPending:
      'El selector de archivos de Android llega en M4',
  I18nKeys.youImportSummary:
      'Importados {c} ciclos · {p} predicciones · {d} registros diarios',
  I18nKeys.youImportConfirmTitle: '¿Sobrescribir los datos locales?',
  I18nKeys.youImportConfirmBody:
      'Esto reemplaza ciclos, predicciones y registros diarios (tu diario privado queda intacto) tras guardar una copia cifrada.',
  I18nKeys.youImportOverwriteAction: 'Sobrescribir e importar',
  I18nKeys.youAnomalyTitle: 'Registros inusuales detectados',
  I18nKeys.youAnomalySub:
      'Estas entradas salen de los rangos habituales (G1–G5). Revísalas antes de continuar:',
  I18nKeys.youAnomalyConfirmCheck:
      'He revisado estas anomalías y deseo continuar',
  I18nKeys.youAnomalyProceed: 'Continuar de todos modos',
  I18nKeys.youSnapshotsTitle: 'Copias cifradas',
  I18nKeys.youSnapshotsCount: '{n} / 15 copias cifradas',
  I18nKeys.youSnapshotsNote:
      'Cifradas con tu DEK (AES-256-GCM) antes de cada importación, hasta 15 copias; el diario privado nunca se modifica.',
  I18nKeys.youWipeZoneTitle: 'Borrado total',
  I18nKeys.youWipeHoldLabel: 'Mantén 1.4 s para activar borrado',
  I18nKeys.youWipeHoldDone: 'Activado · verifica tu frase',
  I18nKeys.youWipePassStep:
      'Introduce tu frase actual para borrar todo permanentemente',
  I18nKeys.youThemeRegistryHint: 'Tema activo · Ranura multitema lista',
  I18nKeys.youVersionLabel: 'Versión',
  I18nKeys.youVersionUnavailable: 'No disponible',
  I18nKeys.youOfflineManifestoTitle: 'Manifiesto sin conexión',
  I18nKeys.youOfflineManifestoBody:
      'Sin permiso de red, sin nube y sin telemetría. Todos tus datos permanecen cifrados localmente con SQLCipher v4.',
  I18nKeys.youLicenseTitle: 'Licencia',
  I18nKeys.youLicenseBody: 'PolyForm Noncommercial 1.0.0',
  I18nKeys.youDisclaimerTitle: 'Aviso estadístico',
  I18nKeys.youDisclaimerBody:
      'PeriodIQ es un reloj estadístico local basado en tus registros previos. No constituye consejo ni diagnóstico médico.',

  // ---- today
  I18nKeys.todayModeDay: 'Día del ciclo',
  I18nKeys.todayModeUntil: 'Hasta el período',
  I18nKeys.todayCycleDay: 'Día {n} del ciclo',
  I18nKeys.todayPeriodDay: 'Período, día {n}',
  I18nKeys.todayOngoing: 'En curso · guardado aquí',
  I18nKeys.todayRecorded: 'Guardado aquí',
  I18nKeys.todayExpectedToday: 'Período previsto para hoy',
  I18nKeys.todayTomorrow: 'El período llega mañana',
  I18nKeys.todayInDays: 'Período en {n} días',
  I18nKeys.todayNoPred: 'Sin estimación aún',
  I18nKeys.todayNoPredSub:
      'Registra un inicio de período para estimar la próxima ventana',
  I18nKeys.todayWinEst: 'Ventana estimada {w} · puede variar',
  I18nKeys.todayEstWin: 'Ventana estimada {w}',
  I18nKeys.todayNextEst: 'Próximo · {d}',
  I18nKeys.todayNextEstSub: 'Próximo período estimado el {d}',
  I18nKeys.todayQuietTitle: 'Tu cielo está en calma',
  I18nKeys.todayQuietSub:
      'Marca el inicio de un período para iniciar la órbita',
  I18nKeys.todayReturnToday: 'Volver a hoy',
  I18nKeys.todayTapHint:
      'Desliza o toca una estrella del anillo para explorar cualquier día',
  I18nKeys.todayOvWindow: 'Ventana de ovulación',
  I18nKeys.todayOvDay: 'Día de ovulación',
  I18nKeys.todayOvCardTitle: 'Estimación de ovulación',
  I18nKeys.todayOvCardWindow: 'Ventana estadística {w}',
  I18nKeys.todayOvCardPeak: 'Pico estimado {d}',
  I18nKeys.todayOvCardConfidence: 'Confianza {p}%',
  I18nKeys.todayOvCardNote:
      'Intervalo estadístico calculado a partir de tus ciclos registrados y su variación habitual.',
  I18nKeys.todayCard1Title: 'El próximo período llega el {d}',
  I18nKeys.todayCard1DueToday: 'llega hoy',
  I18nKeys.todayCard1DaysAwayOne: 'falta {n} día',
  I18nKeys.todayCard1DaysAwayOther: 'faltan {n} días',
  I18nKeys.todayCard1Src:
      'Una marca = un día · ventana estimada del modelo local',
  I18nKeys.todayCard2OpensInOne: 'La ventana de ovulación inicia en {n} día',
  I18nKeys.todayCard2OpensInOther: 'La ventana de ovulación inicia en {n} días',
  I18nKeys.todayCard2OpenToday: 'La ventana de ovulación está abierta',
  I18nKeys.todayCard2PeakToday: 'Día estimado de ovulación hoy',
  I18nKeys.todayCard2ClosesToday: 'La ventana de ovulación cierra hoy',
  I18nKeys.todayCard2ClosesTmr: 'La ventana de ovulación cierra mañana',
  I18nKeys.todayCard2Closed: 'La ventana de ovulación ha cerrado',
  I18nKeys.todayCard2OvWord: 'ovulación {d}',
  I18nKeys.todayCard2Src:
      'Lleno = pasado · discontinuo = por venir · anillo = ovulación',
  I18nKeys.todayCard3FirstOpen: 'Tu primer ciclo sigue abierto',
  I18nKeys.todayCard3FirstOpenSub:
      'Una barra = un ciclo · aparecerán más a medida que registres',
  I18nKeys.todayCard3Steady: 'Tus ciclos se mantienen cerca de {n} días',
  I18nKeys.todayCard3Vary: 'Tus ciclos van de {a} a {b} días',
  I18nKeys.todayCard3AvgLine:
      'Una barra = un ciclo · línea discontinua = promedio de {n} días',
  I18nKeys.todayCard3Src:
      'Fecha de inicio · duración en días · * estimado · + aún abierto',
  I18nKeys.todayLogStart: 'Registrar inicio',
  I18nKeys.todayLogEnd: 'Registrar fin',
  I18nKeys.todayLogDateLabel: 'Fecha',
  I18nKeys.todayLogConfirmStart: 'Confirmar inicio',
  I18nKeys.todayLogConfirmEnd: 'Confirmar fin',
  I18nKeys.todayLogSaved: 'Guardado en el dispositivo',

  // ---- cal
  I18nKeys.calPrevMonth: 'Mes anterior',
  I18nKeys.calNextMonth: 'Mes siguiente',
  I18nKeys.calJumpToday: 'Ir a hoy',
  I18nKeys.calLegendPeriod: 'Período',
  I18nKeys.calLegendPredicted: 'Previsto',
  I18nKeys.calLegendOvulation: 'Ovulación',
  I18nKeys.calPeriodDayN: 'Período · Día {n}',
  I18nKeys.calPredDayN: 'Previsto · Día {n}',
  I18nKeys.calOvWindowDay: 'Ventana de ovulación',
  I18nKeys.calOvPeakDay: 'Día estimado de ovulación',
  I18nKeys.calQuietDay: 'Día en calma',
  I18nKeys.calCycleDayN: 'Día {n} del ciclo',
  I18nKeys.calUntilNextOne: 'Falta {n} día',
  I18nKeys.calUntilNextOther: 'Faltan {n} días',
  I18nKeys.calMarkStart: 'Marcar inicio',
  I18nKeys.calMarkEnd: 'Marcar fin',
  I18nKeys.calClearDay: 'Despejar día',
  I18nKeys.calRemoveCycle: 'Eliminar período',
  I18nKeys.calPeriodRange: '{a} – {e}',
  I18nKeys.calOngoing: 'En curso',
  I18nKeys.calNoPeriodDay: 'Sin período registrado este día',
  I18nKeys.calFutureReadonly: 'Las fechas futuras aún no se pueden registrar',
  I18nKeys.calDailySection: 'Detalles diarios',
  I18nKeys.calFlowLabel: 'Flujo · 1–10',
  I18nKeys.calFlowTier1: 'Mínimo',
  I18nKeys.calFlowTier2: 'Ligero',
  I18nKeys.calFlowTier3: 'Medio',
  I18nKeys.calFlowTier4: 'Abundante',
  I18nKeys.calPainLabel: 'Dolor',
  I18nKeys.calPainPresent: 'Con dolor',
  I18nKeys.calNoPain: 'Sin dolor',
  I18nKeys.calPainMild: 'Leve',
  I18nKeys.calPainModerate: 'Moderado',
  I18nKeys.calPainSevere: 'Intenso',
  I18nKeys.calMoodLabel: 'Ánimo · 1–10',
  I18nKeys.calMoodLow: 'Bajo',
  I18nKeys.calMoodCalm: 'Estable',
  I18nKeys.calMoodBright: 'Luminoso',
  I18nKeys.calTagsLabel: 'Etiquetas',
  I18nKeys.calTagsLimit: 'Hasta 8 etiquetas',
  I18nKeys.calGateFuture:
      'Fecha futura · los detalles se abren cuando llegue el día',
  I18nKeys.calGateOld: 'Día pasado · solo hoy y ayer se pueden editar',
  I18nKeys.calGateNotPeriod:
      'Fuera de período · marca un período para registrar detalles',
  I18nKeys.calDailySaved: 'Detalles diarios guardados',
  I18nKeys.calPickMoodHint: 'Ajusta el ánimo para guardar los detalles',
  I18nKeys.calTagCalm: 'Calma',
  I18nKeys.calTagHappy: 'Alegre',
  I18nKeys.calTagEnergetic: 'Con energía',
  I18nKeys.calTagSteady: 'Estable',
  I18nKeys.calTagIrritable: 'Irritable',
  I18nKeys.calTagAnxious: 'Ansiedad',
  I18nKeys.calTagSad: 'Tristeza',
  I18nKeys.calTagSensitive: 'Sensible',
  I18nKeys.calTagCramps: 'Cólicos',
  I18nKeys.calTagHeadache: 'Dolor de cabeza',
  I18nKeys.calTagBloating: 'Hinchazón',
  I18nKeys.calTagBackAche: 'Dolor lumbar',
  I18nKeys.calTagTenderBreasts: 'Sensibilidad',
  I18nKeys.calTagFatigue: 'Fatiga',
  I18nKeys.calTagNausea: 'Náuseas',
  I18nKeys.calTagCravings: 'Antojos',
  I18nKeys.calTagAcne: 'Acné',
  I18nKeys.calTagInsomnia: 'Insomnio',
  I18nKeys.calJournalLabel: 'Diario privado de hoy',
  I18nKeys.calJournalLocalOnly: 'Solo local · Nunca se exporta',
  I18nKeys.calJournalPlaceholder: 'Unas líneas para hoy…',
  I18nKeys.calJournalReadonlyPast: 'Las entradas pasadas son de solo lectura',
  I18nKeys.calJournalFutureDisabled:
      'Las fechas futuras no admiten diario',
  I18nKeys.calJournalOpenStream: 'Abrir diario',
  I18nKeys.calJournalSaving: 'Guardando en local…',
  I18nKeys.calJournalSaved: 'Guardado en el dispositivo',
  I18nKeys.calBoundarySection: 'Límite del período',
  I18nKeys.calBoundaryHint: 'Marca inicio / fin',
  I18nKeys.calQStill: '¿Sigues en tu período hoy?',
  I18nKeys.calQInside: 'Este día está dentro de un período',
  I18nKeys.calQStartToday: '¿Comenzó un período hoy?',
  I18nKeys.calQWas: '¿Hubo período este día?',
  I18nKeys.calGcEdit: 'Editable ahora',
  I18nKeys.calGcFuture: 'Aún no llega',
  I18nKeys.calGcOld: 'Historia sellada',
  I18nKeys.calGcNone: 'Sin período aquí',
  I18nKeys.calGateFutureTitle: 'Luz aún en camino',
  I18nKeys.calGateOldTitle: 'Escrito en el cielo',
  I18nKeys.calGateQuietTitle: 'Un cielo en calma',
  I18nKeys.calStatCd: 'Día del ciclo',
  I18nKeys.calStatUntil: 'Hasta el próximo',
  I18nKeys.calStatPeriodDay: 'Día de período · registrado',
  I18nKeys.calStatPredDay: 'Período previsto',
  I18nKeys.calStatPeak: 'Pico',
  I18nKeys.calStatWindow: 'Ventana',
  I18nKeys.calStatQuiet: 'Calma',
  I18nKeys.calSubOngoing: 'En curso · guardado aquí',
  I18nKeys.calSubLogged: 'Guardado en este dispositivo',
  I18nKeys.calSubPredEst: 'Estimación · puede variar',
  I18nKeys.calSubFlow: 'Flujo {f}/10 · {p} · ánimo {m}/10',
  I18nKeys.calSubPain: 'dolor {p}/10',
  I18nKeys.calFeedbackStart: 'Una nueva órbita comienza aquí.',
  I18nKeys.calFeedbackEnd: 'El período se cerró aquí.',
  I18nKeys.calFeedbackClear: 'Día despejado de la órbita.',
  I18nKeys.calFeedbackRemove: 'Período eliminado del mapa.',

  // ---- mem
  I18nKeys.memTitle: 'Archivo de ciclos',
  I18nKeys.memSubtitle: '{r} · Desde {d}',
  I18nKeys.memEmptyTitle: 'Aún sin registros',
  I18nKeys.memEmptySub: 'Registra o añade un ciclo para iniciar tu línea temporal.',
  I18nKeys.memAddCycle: 'Añadir ciclo',
  I18nKeys.memEditCycle: 'Editar ciclo',
  I18nKeys.memDeleteCycle: 'Eliminar ciclo',
  I18nKeys.memDeleteConfirm:
      '¿Eliminar este registro de ciclo de forma permanente? No se puede deshacer.',
  I18nKeys.memStartDate: 'Fecha de inicio',
  I18nKeys.memEndDate: 'Fecha de fin',
  I18nKeys.memOngoingToggle: 'Sigue en curso',
  I18nKeys.memNoteLabel: 'Nota del ciclo',
  I18nKeys.memNotePlaceholder: 'Nota opcional…',
  I18nKeys.memInProgress: 'En curso',
  I18nKeys.memDayN: 'Día {n}',
  I18nKeys.memCycleDays: 'Ciclo de {n} días',
  I18nKeys.memPeriodDays: '{n} d período',
  I18nKeys.memAnomalousMark:
      'Intervalo atípico (<7 d o >90 d, excluido de la media)',
  I18nKeys.memAnomalousDeviation:
      'Desviación de ritmo (lejos de tu ciclo mediano reciente)',
  I18nKeys.memCompareTitle: 'Comparación de ciclos',
  I18nKeys.memCompareEmpty: 'Cierra al menos un ciclo para comparar',
  I18nKeys.memAvgTag: 'Prom. {n}',
  I18nKeys.memOpenJournal: 'Abrir diario',
  I18nKeys.memNoDailyData: 'Sin detalles diarios',

  // ---- jrn
  I18nKeys.jrnTodayTitle: 'Diario de hoy',
  I18nKeys.jrnPastTitle: 'Entradas anteriores',
  I18nKeys.jrnEmptyPast:
      'Aún no hay entradas. Escribe hoy arriba para guardarla en este dispositivo.',
  I18nKeys.jrnLocalOnlyBanner:
      'Aislado en local · Solo editable hoy · Nunca se exporta en JSON/CSV',
  I18nKeys.jrnCharCount: '{n} / 1000',
  I18nKeys.jrnRelYesterday: 'Ayer',
  I18nKeys.jrnRelDaysAgo: 'Hace {n} d',
  I18nKeys.jrnStEmpty: 'Nada escrito aún',
  I18nKeys.jrnStSaving: 'Guardando…',
  I18nKeys.jrnStSaved: 'Guardado en local',
  I18nKeys.jrnStError: 'Error al guardar. Reintentar',
  I18nKeys.jrnBack: 'Volver',

  // ---- ins
  I18nKeys.insAvgLabel: 'Ciclo promedio',
  I18nKeys.insEmptyTitle: 'Esperando tu primera órbita',
  I18nKeys.insEmptySub:
      'Registra dos inicios de período para ver tendencias y estimaciones.',
  I18nKeys.insNeedTwoCycles: 'Cierra un ciclo más para trazar la tendencia',
  I18nKeys.insRegularSteady: 'Ritmo muy estable',
  I18nKeys.insRegularVary: 'Variación suave',
  I18nKeys.insRegularWide: 'Variación amplia',
  I18nKeys.insStatTotal: 'Registros totales',
  I18nKeys.insStatComplete: 'Ciclos completos',
  I18nKeys.insStatShortest: 'Más corto',
  I18nKeys.insStatLongest: 'Más largo',
  I18nKeys.insStatAvgPeriod: 'Período medio',
  I18nKeys.insStatAnomalous: 'Atípicos',
  I18nKeys.insTypicalBand: '21–35 d habitual',
  I18nKeys.insDragHint: 'Desliza para inspeccionar cada ciclo',
  I18nKeys.insCyclePointCap: 'Ciclo {n} · {d} · {len} d',
  I18nKeys.insEvalTitle: 'Evaluación retrospectiva',
  I18nKeys.insEvalEmpty: 'Se evaluará cuando comience el ciclo previsto.',
  I18nKeys.insEvalSampleCount: '{n} evaluadas',
  I18nKeys.insEvalMae: 'MAE',
  I18nKeys.insEvalCoverage: 'Cobertura',
  I18nKeys.insEvalHitRates: 'Tasa de acierto',
  I18nKeys.insEvalTrend: 'Tendencia',
  I18nKeys.insTrendImproving: 'Mejorando',
  I18nKeys.insTrendStable: 'Estable',
  I18nKeys.insTrendDegrading: 'En aumento',
  I18nKeys.insTraceToggle: 'Traza del cálculo',
  I18nKeys.insTraceStageCold: 'Fase inicial',
  I18nKeys.insTraceStageBayes: 'Fase bayesiana adaptativa',
  I18nKeys.insTraceStep1Name: 'Media ponderada',
  I18nKeys.insTraceStep2Name: 'Actualización EMA',
  I18nKeys.insTraceStep3Name: 'Estimación combinada',
  I18nKeys.insTraceStep4Name: 'Ajuste bayesiano',
  I18nKeys.insTraceStep5Name: 'Intervalo previsto',
  I18nKeys.insTraceStep6Name: 'Confianza',
  I18nKeys.insTraceStep1Desc:
      'Media ponderada robusta de los últimos {w} ciclos: {val} d',
  I18nKeys.insTraceStep2Desc: 'Media móvil exponencial (n = {n}): {val} d',
  I18nKeys.insTraceStep3Desc:
      'Combinación de media ponderada y EMA: {val} d',
  I18nKeys.insTraceStep4Desc:
      'Posterior conjugada: {val} d (peso previo {pw}%)',
  I18nKeys.insTraceStep5Desc:
      'Desviación {std} d · semiancho ±{half} d ({val})',
  I18nKeys.insTraceStep6Desc: 'Índice de confianza por estabilidad: {conf}%',

  // ---- you native controls (M4)
  I18nKeys.youNativeSection: 'Dispositivo y avisos locales',
  I18nKeys.youReminderTitle: 'Avisos sin conexión',
  I18nKeys.youReminderSub: 'Solo local · Avisos discretos y neutros',
  I18nKeys.youReminderPermDenied:
      'Permiso de notificaciones denegado; avisos desactivados',
  I18nKeys.youReminderAdvance: 'Aviso anticipado',
  I18nKeys.youReminderAdvanceDays: '{n} d antes',
  I18nKeys.youReminderOnDay: 'El día previsto',
  I18nKeys.youReminderOverdue: 'Seguimiento sin registro',
  I18nKeys.youReminderDailyFill: 'Recordatorio diario breve',
  I18nKeys.youReminderCycleHour: 'Hora del aviso',
  I18nKeys.youReminderDailyHour: 'Hora del diario',
  I18nKeys.youTiltTitle: 'Paralaje por inclinación',
  I18nKeys.youTiltSub: 'Sensor sin permisos · Reposo en segundo plano',
  I18nKeys.youCloseActionTitle: 'Al cerrar la ventana',
  I18nKeys.youCloseExit: 'Salir',
  I18nKeys.youCloseTray: 'Minimizar a la bandeja',
  I18nKeys.youStateOn: 'Sí',
  I18nKeys.youStateOff: 'No',

  // ---- multi-signal progressive disclosure
  I18nKeys.s1Title: 'Referencia inicial',
  I18nKeys.s1DaysLabel: '¿Duración habitual del ciclo (días)?',
  I18nKeys.s1RegLabel: '¿Qué tan regular suele ser?',
  I18nKeys.s1RegRegular: 'Regular',
  I18nKeys.s1RegModerate: 'Moderado',
  I18nKeys.s1RegIrregular: 'Variable',
  I18nKeys.s1Skip: 'Omitir',
  I18nKeys.s1PriorNote:
      'Basado en la referencia inicial; se calibra al registrar',

  I18nKeys.disruptToggle: '¿Algo inusual en este ciclo?',
  I18nKeys.disruptIllness: 'Enfermedad o fiebre',
  I18nKeys.disruptHormonal: 'Medicación hormonal',
  I18nKeys.disruptTravel: 'Viaje o cambio horario',
  I18nKeys.disruptStress: 'Estrés intenso',
  I18nKeys.disruptMedication: 'Medicación',
  I18nKeys.disruptOverdueCta: 'Marcar factor inusual',
  I18nKeys.disruptInsNote:
      'Marcado como inusual para no sesgar las estimaciones habituales',

  I18nKeys.weightShiftNote:
      'Cambio corporal reciente notable; ventana ampliada con cautela',

  I18nKeys.tzBannerText:
      'Cambio de huso horario detectado. ¿Marcar este ciclo como viaje?',
  I18nKeys.tzMarkAction: 'Marcar',
  I18nKeys.tzDismissAction: 'Ignorar',

  I18nKeys.optinSection: 'Registros opcionales',
  I18nKeys.optinMucusTitle: 'Observación natural diaria',
  I18nKeys.optinMucusSub: 'Desactivado por defecto · Cifrado local',
  I18nKeys.optinPpgTitle: 'Medición PPG matinal',
  I18nKeys.optinPpgSub: 'Desactivado por defecto · Cámara solo al medir',

  I18nKeys.mucusLabel: 'Observación',
  I18nKeys.mucusDry: 'Seco',
  I18nKeys.mucusSticky: 'Pegajoso',
  I18nKeys.mucusEggwhite: 'Elástico',
  I18nKeys.mucusInsNote:
      'Ventana ajustada según observaciones naturales recientes',

  I18nKeys.ppgTitle: 'Control de pulso matinal',
  I18nKeys.ppgGuide: 'Cubre suavemente la cámara y el flash, quédate quieto 20–30 s',
  I18nKeys.ppgStart: 'Iniciar',
  I18nKeys.ppgStop: 'Detener',
  I18nKeys.ppgRetry: 'Reintentar',
  I18nKeys.ppgDone: 'Listo',
  I18nKeys.ppgStatePoor: 'Señal débil; cubre la lente con calma',
  I18nKeys.ppgStateStabilizing: 'Estabilizando señal…',
  I18nKeys.ppgStateGood: 'Señal estable',
  I18nKeys.ppgResultAccepted: 'Guardado en tu tendencia: {bpm} bpm',
  I18nKeys.ppgResultRejected:
      'Señal inestable; excluida del cálculo base. Inténtalo más tarde',
  I18nKeys.ppgPermDenied: 'Permiso de cámara denegado; medición omitida',
  I18nKeys.ppgThermalCutoff: 'Límite de seguridad alcanzado; flash apagado',
  I18nKeys.ppgDisclaimer: 'Solo referencia personal, sin uso médico',

  I18nKeys.insTraceStageV2: 'Multiseñal de doble régimen',
  I18nKeys.insTraceStageHybrid: 'Calibración híbrida residual',
  I18nKeys.insTraceStageFallback: 'Respaldo estadístico seguro',
  I18nKeys.insTraceV2Step1Name: 'Posterior Log-NIG y deriva',
  I18nKeys.insTraceV2Step1Desc:
      'Media posterior {mu} d · Kish n_eff {nEff} · SkipTrack normal {pNorm}% · CUSUM {cp}',
  I18nKeys.insTraceV2Step2Name: 'Fusión multiseñal',
  I18nKeys.insTraceV2Step2Desc:
      'Régimen {regime} · señales activas {signals} · estimación {val} d',
  I18nKeys.insTraceV2Step3Name: 'Intervalo conforme CQR-r 80%',
  I18nKeys.insTraceV2Step3Desc:
      'Rango conforme 80% {lo}–{hi} d · ancho {width} d · desv. {std} d',
  I18nKeys.insTraceCpStable: 'estable',
  I18nKeys.insTraceCpMonitoring: 'en vigilancia',
  I18nKeys.insTraceCpSoftReset: 'reinicio suave',
  I18nKeys.insTraceRegimeL12: 'Capa bayesiana 1+2',
  I18nKeys.insTraceRegimeHybrid: 'ML híbrido maduro',
  I18nKeys.insTraceRegimeFallback: 'Respaldo seguro',
  I18nKeys.insTraceSignalsNone: 'solo base de ciclos',
};
