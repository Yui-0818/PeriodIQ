// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:convert';
import 'dart:math' as math;

import 'package:periodiq/core/special_math.dart';
import 'package:periodiq/domain/algo/adaptive_v2/cusum_hawkins.dart';
import 'package:periodiq/domain/algo/adaptive_v2/log_nig_welford.dart';
import 'package:periodiq/domain/algo/adaptive_v2/skiptrack_fw.dart';

/// Minimal persisted state for `statistical_adaptive_v2` (Conflict #2).
///
/// Named `AdaptiveModelState` (`schemaVersion = 2`) to never collide with
/// PeriodIQ's frozen v1 `StatisticalModelState`.
/// Holds 28 scalar fields + ring buffer capped at 12 log cycle lengths (< 1 KB JSON).
final class AdaptiveModelState {
  static const int recentBufferMax = 12;
  static const double lutealMuInit = 12.4;
  static const double lutealKappaInit = 0.50;
  static const double lutealAlphaInit = 2.5;
  static const double lutealBetaInit = 8.64; // 1.5 * 2.4^2
  static const double lutealDecay = 0.90;
  static const double lutealMinDays = 6.0;
  static const double lutealMaxDays = 20.0;

  // Metadata & sync (3)
  final int schemaVersion;
  final int? ageBucketUsed;
  final String? lastProcessedStartIso;
  // Log-NIG prior anchors (4)
  final double mu0;
  final double kappa0;
  final double alpha0;
  final double beta0;
  // Discounted robust Welford sufficient stats (5)
  final double w1;
  final double w2;
  final double xBar;
  final double m2;
  final int validCount;
  // SkipTrack Beta adherence posterior (2)
  final double skipAlpha;
  final double skipBeta;
  // Hawkins self-starting CUSUM state (9)
  final int cpN;
  final double cpXbar;
  final double cpM2;
  final double cpSPos;
  final double cpSNeg;
  final double cpSVar;
  final int cpCooldown;
  final int cpResetCount;
  final int cpState;
  // Hot-pluggable luteal-phase NIG sub-state (5)
  final double lutealMu;
  final double lutealKappa;
  final double lutealAlpha;
  final double lutealBeta;
  final int lutealAnchoredCount;
  // Ring buffer (<= 12)
  final List<double> recentLogCycles;

  AdaptiveModelState({
    this.schemaVersion = 2,
    this.ageBucketUsed,
    this.lastProcessedStartIso,
    this.mu0 = 3.367295829986474,
    this.kappa0 = 0.5036420395421436,
    this.alpha0 = 2.5,
    this.beta0 = 0.01815,
    this.w1 = 0.0,
    this.w2 = 0.0,
    this.xBar = 3.367295829986474,
    this.m2 = 0.0,
    this.validCount = 0,
    this.skipAlpha = SkipTrackFw.skipAlphaInit,
    this.skipBeta = SkipTrackFw.skipBetaInit,
    this.cpN = 0,
    this.cpXbar = 3.367295829986474,
    this.cpM2 = 0.0,
    this.cpSPos = 0.0,
    this.cpSNeg = 0.0,
    this.cpSVar = 0.0,
    this.cpCooldown = 0,
    this.cpResetCount = 0,
    this.cpState = 0,
    this.lutealMu = lutealMuInit,
    this.lutealKappa = lutealKappaInit,
    this.lutealAlpha = lutealAlphaInit,
    this.lutealBeta = lutealBetaInit,
    this.lutealAnchoredCount = 0,
    List<double> recentLogCycles = const <double>[],
  }) : recentLogCycles = List<double>.unmodifiable(recentLogCycles) {
    if (schemaVersion != 2) {
      throw ArgumentError.value(
        schemaVersion,
        'schemaVersion',
        'AdaptiveModelState requires schemaVersion == 2',
      );
    }
    if (this.recentLogCycles.length > recentBufferMax) {
      throw ArgumentError.value(
        this.recentLogCycles.length,
        'recentLogCycles.length',
        'Exceeds max buffer length $recentBufferMax',
      );
    }
  }

  factory AdaptiveModelState.initial({
    double? age,
    bool interpolatePrior = true,
  }) {
    final prior = LogNigWelford.lookupAgePrior(
      age,
      interpolate: interpolatePrior,
    );
    final ageBucket = (age == null || !age.isFinite) ? null : age.floor();
    return AdaptiveModelState(
      schemaVersion: 2,
      ageBucketUsed: ageBucket,
      mu0: prior.mu0,
      kappa0: prior.kappa0,
      alpha0: prior.alpha0,
      beta0: prior.beta0,
      xBar: prior.mu0,
      cpXbar: prior.mu0,
    );
  }

  LogNigPosterior get posterior => LogNigWelford.computePosterior(
        mu0: mu0,
        kappa0: kappa0,
        alpha0: alpha0,
        beta0: beta0,
        w1: w1,
        w2: w2,
        xBar: xBar,
        m2: m2,
      );

  double get muN => posterior.muN;
  double get kappaN => posterior.kappaN;
  double get alphaN => posterior.alphaN;
  double get betaN => posterior.betaN;
  double get sScale => posterior.sScale;
  double get predictiveLogSd => posterior.sPred;
  double get sigmaPost => posterior.sigmaPost;
  double get nKish => posterior.nKish;
  double get nEff => posterior.nKish;
  double get mlHermiteGate =>
      SpecialMath.hermiteSmoothstep(nKish, low: 2.0, high: 7.0);

  double get lutealExpectedSd =>
      math.sqrt(lutealBeta / math.max(lutealAlpha - 1.0, 0.5));

  double get lutealPredictiveSd {
    final k = math.max(lutealKappa, 1e-12);
    final aDenom = math.max(lutealAlpha - 1.0, 0.5);
    return math.sqrt(lutealBeta * (k + 1.0) / (aDenom * k));
  }

  List<double> skipPriorProbs({bool activeMidCycleLog = false}) =>
      SkipTrackFw.skipPriorProbs(
        skipAlpha,
        skipBeta,
        activeMidCycleLog: activeMidCycleLog,
      );

  ChangepointState get changepointStateEnum =>
      ChangepointState.fromCode(cpState);

  AdaptiveModelState copyWith({
    String? lastProcessedStartIso,
    bool keepLastProcessedStartIso = true,
    double? w1,
    double? w2,
    double? xBar,
    double? m2,
    int? validCount,
    double? skipAlpha,
    double? skipBeta,
    int? cpN,
    double? cpXbar,
    double? cpM2,
    double? cpSPos,
    double? cpSNeg,
    double? cpSVar,
    int? cpCooldown,
    int? cpResetCount,
    int? cpState,
    double? lutealMu,
    double? lutealKappa,
    double? lutealAlpha,
    double? lutealBeta,
    int? lutealAnchoredCount,
    List<double>? recentLogCycles,
  }) =>
      AdaptiveModelState(
        schemaVersion: schemaVersion,
        ageBucketUsed: ageBucketUsed,
        lastProcessedStartIso: lastProcessedStartIso ??
            (keepLastProcessedStartIso ? this.lastProcessedStartIso : null),
        mu0: mu0,
        kappa0: kappa0,
        alpha0: alpha0,
        beta0: beta0,
        w1: w1 ?? this.w1,
        w2: w2 ?? this.w2,
        xBar: xBar ?? this.xBar,
        m2: m2 ?? this.m2,
        validCount: validCount ?? this.validCount,
        skipAlpha: skipAlpha ?? this.skipAlpha,
        skipBeta: skipBeta ?? this.skipBeta,
        cpN: cpN ?? this.cpN,
        cpXbar: cpXbar ?? this.cpXbar,
        cpM2: cpM2 ?? this.cpM2,
        cpSPos: cpSPos ?? this.cpSPos,
        cpSNeg: cpSNeg ?? this.cpSNeg,
        cpSVar: cpSVar ?? this.cpSVar,
        cpCooldown: cpCooldown ?? this.cpCooldown,
        cpResetCount: cpResetCount ?? this.cpResetCount,
        cpState: cpState ?? this.cpState,
        lutealMu: lutealMu ?? this.lutealMu,
        lutealKappa: lutealKappa ?? this.lutealKappa,
        lutealAlpha: lutealAlpha ?? this.lutealAlpha,
        lutealBeta: lutealBeta ?? this.lutealBeta,
        lutealAnchoredCount: lutealAnchoredCount ?? this.lutealAnchoredCount,
        recentLogCycles: recentLogCycles ?? this.recentLogCycles,
      );

  Map<String, Object?> toJsonMap() => <String, Object?>{
        'v': schemaVersion,
        'ab': ageBucketUsed,
        'lp': lastProcessedStartIso,
        'mu0': mu0,
        'k0': kappa0,
        'a0': alpha0,
        'b0': beta0,
        'w1': w1,
        'w2': w2,
        'xb': xBar,
        'm2': m2,
        'vc': validCount,
        'sa': skipAlpha,
        'sb': skipBeta,
        'cn': cpN,
        'cx': cpXbar,
        'cm': cpM2,
        'cp': cpSPos,
        'cg': cpSNeg,
        'cv': cpSVar,
        'cc': cpCooldown,
        'cr': cpResetCount,
        'cs': cpState,
        'lm': lutealMu,
        'lk': lutealKappa,
        'la': lutealAlpha,
        'lb': lutealBeta,
        'lc': lutealAnchoredCount,
        'rl': List<double>.of(recentLogCycles),
      };

  /// Deterministic compact JSON guaranteed `< 1 KB` even at full 12-cycle buffer.
  String toJson() => jsonEncode(toJsonMap());

  factory AdaptiveModelState.fromJson(String payload) {
    final d = jsonDecode(payload) as Map<String, Object?>;
    final rlRaw = d['rl'] as List<Object?>;
    return AdaptiveModelState(
      schemaVersion: (d['v'] as num).toInt(),
      ageBucketUsed: (d['ab'] as num?)?.toInt(),
      lastProcessedStartIso: d['lp'] as String?,
      mu0: (d['mu0'] as num).toDouble(),
      kappa0: (d['k0'] as num).toDouble(),
      alpha0: (d['a0'] as num).toDouble(),
      beta0: (d['b0'] as num).toDouble(),
      w1: (d['w1'] as num).toDouble(),
      w2: (d['w2'] as num).toDouble(),
      xBar: (d['xb'] as num).toDouble(),
      m2: (d['m2'] as num).toDouble(),
      validCount: (d['vc'] as num).toInt(),
      skipAlpha: (d['sa'] as num).toDouble(),
      skipBeta: (d['sb'] as num).toDouble(),
      cpN: (d['cn'] as num).toInt(),
      cpXbar: (d['cx'] as num).toDouble(),
      cpM2: (d['cm'] as num).toDouble(),
      cpSPos: (d['cp'] as num).toDouble(),
      cpSNeg: (d['cg'] as num).toDouble(),
      cpSVar: (d['cv'] as num).toDouble(),
      cpCooldown: (d['cc'] as num).toInt(),
      cpResetCount: (d['cr'] as num).toInt(),
      cpState: (d['cs'] as num).toInt(),
      lutealMu: (d['lm'] as num).toDouble(),
      lutealKappa: (d['lk'] as num).toDouble(),
      lutealAlpha: (d['la'] as num).toDouble(),
      lutealBeta: (d['lb'] as num).toDouble(),
      lutealAnchoredCount: (d['lc'] as num).toInt(),
      recentLogCycles:
          rlRaw.map((Object? v) => (v as num).toDouble()).toList(growable: false),
    );
  }
}
