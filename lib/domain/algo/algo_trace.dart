// Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
// Licensed under the PolyForm Noncommercial License 1.0.0.
// Commercial use is prohibited without separate written authorization.
// See LICENSE and COMMERCIAL.md in the repository root.

import 'dart:math' as math;

import 'package:periodiq/core/calendar_date.dart';
import 'package:periodiq/core/py_math.dart';
import 'package:periodiq/domain/algo/algo_config.dart';
import 'package:periodiq/domain/algo/algo_stats.dart';
import 'package:periodiq/domain/algo/prediction_result.dart';

/// Pure-Dart 1:1 port of `AlgoTrace.kt` / `app/algo/trace.py`.
abstract final class AlgoTrace {
  static double _r(double value, int digits) => PyMath.roundTo(value, digits);

  static PredictionTrace predictionTrace({
    required CalendarDate lastPeriodStart,
    required List<double> cycleLengths,
    double? prevEma,
  }) {
    final core = AlgoStats.predictCore(cycleLengths, prevEma);
    final n = core.n;
    final steps = <PredictionTraceStep>[];
    final intervalNEffApplied = core.intervalNEffApplied;
    final irr = core.shrinkIrregularity;
    final irrExtraApplied = intervalNEffApplied && irr > 0.0;

    // Step 1: 加权平均
    final recentCycles = _takeLast(core.legalCycles, core.window);
    final recentWeights = _takeLast(core.robustWeights, core.window);
    final wPartsBuffer = StringBuffer();
    for (var i = 0; i < recentCycles.length; i++) {
      if (i > 0) wPartsBuffer.write(', ');
      wPartsBuffer.write(
        '${PyMath.generalFormat(recentCycles[i])}×${PyMath.fixedFormat(recentWeights[i], 2)}',
      );
    }
    final wParts = wPartsBuffer.toString();
    steps.add(
      PredictionTraceStep(
        step: 1,
        name: '加权平均',
        value: NumericTraceStepValue(_r(core.wMean, 2)),
        formula:
            'weighted_mean(cycles, N=${core.window}, decay=${AlgoConfig.weightDecay}, robust_weights)',
        description:
            '最近${core.window}次周期加权平均，异常值按偏离程度降权而非丢弃${wParts.isNotEmpty ? '（$wParts）' : ''}',
      ),
    );

    // Step 2: EMA更新
    final String desc2 = switch (n) {
      0 =>
        'EMA学习率${AlgoConfig.emaAlpha}；无合法周期（n=0），EMA 保持 ${_r(core.newEma, 2)} 不更新',
      1 =>
        'EMA学习率${AlgoConfig.emaAlpha}；冷启动种子 prev 取先验均值 ${AlgoConfig.priorMean}（n=1 时忽略传入的 prev_ema）',
      _ => 'EMA学习率${AlgoConfig.emaAlpha}',
    };
    steps.add(
      PredictionTraceStep(
        step: 2,
        name: 'EMA更新',
        value: NumericTraceStepValue(_r(core.newEma, 2)),
        formula:
            'ema_update(prev=${_r(core.emaPrev, 2)}, new=${core.latestCycle ?? 'None'}, alpha=${AlgoConfig.emaAlpha})',
        description: desc2,
      ),
    );

    // Step 3: 融合预测
    final String desc3;
    final String formula3;
    switch (n) {
      case 0:
        desc3 = '尚无有效周期（只有锚点记录），使用先验默认值28天';
        formula3 = '先验均值 ${AlgoConfig.priorMean}（冷启动，无周期数据）';
      case 1:
        desc3 = '仅有1个有效周期，直接使用该周期长度';
        formula3 =
            '最近周期长度 ${PyMath.generalFormat(core.latestCycle!)}（冷启动，1个有效周期）';
      case 2:
        desc3 = '加权平均与EMA的加权融合（冷启动 n=2，本值即为最终预测）';
        formula3 =
            '(1-${AlgoConfig.emaFusionWeight})*${_r(core.wMean, 2)} + '
            '${AlgoConfig.emaFusionWeight}*${_r(core.newEma, 2)}';
      default:
        desc3 =
            '加权平均与EMA的加权融合 —— **仅供审计**：n≥${AlgoConfig.coldStartThreshold} 时最终预测由下一步'
            '直接对历史周期求共轭后验，不使用本值';
        formula3 =
            '(1-${AlgoConfig.emaFusionWeight})*${_r(core.wMean, 2)} + '
            '${AlgoConfig.emaFusionWeight}*${_r(core.newEma, 2)}（未进入最终预测）';
    }
    steps.add(
      PredictionTraceStep(
        step: 3,
        name: '融合预测',
        value: NumericTraceStepValue(_r(core.fused, 2)),
        formula: formula3,
        description: desc3,
      ),
    );

    // Step 4: 贝叶斯调整
    if (n == 0 || n >= AlgoConfig.coldStartThreshold) {
      final auditTail =
          '（本步直接对全部 $n 个合法周期求后验，不消费上一步的融合值 ${_r(core.fused, 2)}；'
          '后验权重＝鲁棒降权×时间衰减 ${AlgoConfig.weightDecay}，'
          '后验有效样本量 ${_r(core.posteriorNEff, 2)}；'
          '审计用先验权重 ${_r(core.priorWeight * 100.0, 1)}%'
          '——本档离散度未达附加收缩阈值，该权重只作审计、不进入点预测）';
      final String desc4;
      final String formula4;
      if (!core.bayesApplied) {
        desc4 = '无周期数据，后验退化为先验均值（与实际预测一致）';
        formula4 =
            '无合法周期 → 不执行共轭后验与附加收缩，直接取先验均值 ${AlgoConfig.priorMean}';
      } else if (irr <= 0.0) {
        desc4 =
            '共轭后验均值即为最终预测周期：窗口离散度低于规律阈值 '
            '${AlgoConfig.adaptiveShrinkRegularStd} 天，不附加先验收缩$auditTail';
        formula4 =
            'normal_conjugate_posterior(mu_0=${AlgoConfig.priorMean}, '
            'sigma_0=${AlgoConfig.priorStd}, obs=全部合法周期($n个), '
            'w=robust_weights×decay^Δ(${AlgoConfig.weightDecay}), '
            'n_eff=${_r(core.posteriorNEff, 2)})';
      } else {
        desc4 =
            '周期离散度较高（加权 std=${_r(core.std, 2)} 天），'
            '按离散度比例附加先验收缩 ${_r(irr * core.priorWeight * 100.0, 1)}%：'
            '后验 ${_r(core.muPost, 2)} → 最终 ${_r(core.predictedCycle, 2)}';
        formula4 =
            'normal_conjugate_posterior(mu_0=${AlgoConfig.priorMean}, '
            'sigma_0=${AlgoConfig.priorStd}, obs=全部合法周期($n个), '
            'w=robust_weights×decay^Δ(${AlgoConfig.weightDecay}), '
            'n_eff=${_r(core.posteriorNEff, 2)})'
            ' + ${_r(irr, 2)}·pw·(${AlgoConfig.priorMean} − mu_post)';
      }
      steps.add(
        PredictionTraceStep(
          step: 4,
          name: '贝叶斯调整',
          value: NumericTraceStepValue(_r(core.predictedCycle, 2)),
          formula: formula4,
          description: desc4,
        ),
      );
    }

    // Step 5: 预测区间
    const intervalExtra = AlgoConfig.intervalIrregularExtra;
    final double nEffFactor;
    final String multFormula;
    final String desc5Extra;
    if (intervalNEffApplied) {
      nEffFactor = _r(math.sqrt(1.0 + 1.0 / core.nEff), 3);
      if (irrExtraApplied) {
        multFormula =
            '${AlgoConfig.intervalStdMult}+$intervalExtra·irr(${_r(irr, 2)})=${_r(core.intervalMultApplied, 3)}';
        desc5Extra =
            '；含小样本不确定性展宽 √(1+1/n_eff)（F4 校准）与不规律附加展宽（irr=${_r(irr, 2)}）';
      } else {
        multFormula = '${AlgoConfig.intervalStdMult}（irr=0，无附加展宽）';
        desc5Extra = '；含小样本不确定性展宽 √(1+1/n_eff)（F4 校准）';
      }
    } else {
      nEffFactor = 1.0;
      final reason = n <= 1
          ? '冷启动，有效周期不足 2 个'
          : '极端降权，n_eff=${_r(core.nEff, 2)}<1';
      multFormula = '${AlgoConfig.intervalStdMult}（未叠加展宽修正：$reason）';
      desc5Extra = '；未叠加展宽修正（区间 = std·INTERVAL_STD_MULT：$reason）';
    }
    final droppedSuffix = core.droppedIllegal > 0
        ? '；${core.droppedIllegal} 个非法周期（<${AlgoConfig.minCycleDays}或>${AlgoConfig.maxCycleDays}天）已剔除'
        : '';
    steps.add(
      PredictionTraceStep(
        step: 5,
        name: '预测区间',
        value: TextTraceStepValue(
          '${_r(core.predictedCycle, 1)} ± ${_r(core.intervalDays, 1)} 天',
        ),
        formula: 'std=${_r(core.std, 2)}, mult=$multFormula, n_eff修正=$nEffFactor',
        description:
            '标准差${_r(core.std, 2)}（加权，含降权样本），区间半宽${_r(core.intervalDays, 1)}天$desc5Extra$droppedSuffix',
      ),
    );

    // Step 6: 置信度
    final String confFormula = switch (n) {
      0 => '冷启动置信度 ${AlgoConfig.confidenceCold1}（无有效周期，按 1 条记录档）',
      1 => '冷启动置信度 ${AlgoConfig.confidenceCold2}（1 个有效周期，按 2 条记录档）',
      _ =>
        'clamp(1.0 - ${_r(core.std, 2)}/${AlgoConfig.confidenceStdScale}, '
            '${AlgoConfig.confidenceMin}, ${AlgoConfig.confidenceMax})',
    };
    steps.add(
      PredictionTraceStep(
        step: 6,
        name: '置信度',
        value: NumericTraceStepValue(_r(core.confidence, 3)),
        formula: confFormula,
        description: '标准差越小置信度越高',
      ),
    );

    return PredictionTrace(
      steps: List<PredictionTraceStep>.unmodifiable(steps),
      finalPrediction: PredictionTraceSummary(
        predictedCycleLength: _r(core.predictedCycle, 2),
        confidence: _r(core.confidence, 3),
        std: _r(core.std, 2),
        interval: _r(core.intervalDays, 1),
      ),
      algorithmStage: core.stage,
      bayesApplied: core.bayesApplied,
      n: core.n,
      modelVersion: core.modelVersion,
    );
  }

  static List<double> _takeLast(List<double> list, int count) {
    if (count <= 0 || list.isEmpty) {
      return const <double>[];
    }
    if (count >= list.length) {
      return list;
    }
    return list.sublist(list.length - count);
  }
}
