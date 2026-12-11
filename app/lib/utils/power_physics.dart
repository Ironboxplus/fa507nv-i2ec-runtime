import 'dart:math' as math;

import '../models/telemetry.dart';

const int kHardMaxMa = 4500;
const int kMinAcl1Ma = 512;
const int kMinVindpmMv = 4096;
const int kMaxVindpmMv = 18432;
const double kVindpmStepMv = 341.33;

int encodeAcl1Ma(num ma) {
  final clamped = ma.round().clamp(256, kHardMaxMa);
  return clamped & 0x1FFC;
}

int encodeVindpmSteps(num mv) {
  final steps = (mv / kVindpmStepMv).round();
  return steps.clamp(12, 54);
}

int approxVindpmMv(num mv) => (encodeVindpmSteps(mv) * kVindpmStepMv).round();

String formatSignedW(double w) {
  if (w.abs() < 0.05) return '0.0 W';
  return w > 0 ? '+${w.toStringAsFixed(1)} W' : '−${w.abs().toStringAsFixed(1)} W';
}

String formatSignedA(int ma) {
  final a = ma / 1000.0;
  if (a.abs() < 0.005) return '0.00 A';
  return a > 0 ? '+${a.toStringAsFixed(2)} A' : '−${a.abs().toStringAsFixed(2)} A';
}

String agoLabel(num sec) {
  final s = math.max(0, sec.round());
  if (s == 0) return '现在';
  if (s < 60) return '$s 秒前';
  final m = s ~/ 60;
  final r = s % 60;
  return r == 0 ? '$m 分钟前' : '$m 分 $r 秒前';
}

double adapterVbusAt(double iA, {required double v0, required double rPathOhm, required double ratedW}) {
  if (v0 <= 0.1) return 0.0;
  final i = math.max(0.0, iA);
  var v = v0 - i * rPathOhm;
  if (ratedW > 0 && i > 0.25) {
    final pLimitV = ratedW / i;
    if (pLimitV < v) v = pLimitV;
  }
  return math.max(3.6, v);
}

class TimelineEventChip {
  const TimelineEventChip({
    required this.id,
    required this.ts,
    required this.label,
    required this.detail,
    required this.severity, // 'critical' | 'warn' | 'info'
    required this.sampleIndex,
    required this.secAgo,
  });

  final String id;
  final String ts;
  final String label;
  final String detail;
  final String severity;
  final int sampleIndex;
  final double secAgo;
}

class PowerEvaluation {
  const PowerEvaluation({
    required this.tone,
    required this.headline,
    required this.flowMode,
    required this.adapterKind,
    required this.adapterRawW,
    required this.deliveredW,
    required this.systemLoadW,
    required this.batteryNetW,
    required this.batteryCurrentMa,
    required this.batteryVoltageMv,
    required this.batteryPercent,
    required this.batteryRemMah,
    required this.batteryFullMah,
    required this.chgCurMa,
    required this.vbusOpenV,
    required this.vbusActualV,
    required this.rPathOhm,
    required this.ratedW,
    required this.vbusExact,
    required this.actualInputMa,
    required this.effectiveAcl1Ma,
    required this.targetAcl1Ma,
    required this.pdoCapMa,
    required this.learnedCapMa,
    required this.userVindpmMv,
    required this.effectiveVindpmMv,
    required this.autoStepdownActive,
    required this.vindpmActivelyClamping,
    required this.vindpmChoked,
    required this.vindpmHoldVerified,
    required this.pathActive,
    required this.icModeLabel,
    required this.sourceTitle,
    required this.sourceSubtitle,
    required this.clampTag,
    required this.clampWhere,
    required this.rightBadgeText,
    required this.rightBadgeTone,
    required this.vxiFooterText,
    required this.vxiFooterTone,
  });

  final String tone; // 'good' | 'warn' | 'critical' | 'neutral'
  final String headline;
  final String flowMode; // 'assist' | 'charging' | 'passthrough' | 'battery_only' | 'cut' | 'barrel'
  final String adapterKind; // 'pps' | 'qc' | 'pd_low' | 'pd_high' | 'barrel' | 'none'
  final double adapterRawW;
  final double deliveredW;
  final double systemLoadW;
  final double batteryNetW;
  final int batteryCurrentMa;
  final int batteryVoltageMv;
  final int batteryPercent;
  final int batteryRemMah;
  final int batteryFullMah;
  final int chgCurMa;
  final double vbusOpenV;
  final double vbusActualV;
  final double rPathOhm;
  final double ratedW;
  final bool vbusExact;
  final int actualInputMa;
  final int effectiveAcl1Ma;
  final int targetAcl1Ma;
  final int? pdoCapMa;
  final int? learnedCapMa;
  final int userVindpmMv;
  final int effectiveVindpmMv;
  final bool autoStepdownActive;
  final bool vindpmActivelyClamping;
  final bool vindpmChoked;
  final bool vindpmHoldVerified;
  final bool pathActive;
  final String icModeLabel;
  final String sourceTitle;
  final String sourceSubtitle;
  final String? clampTag;
  final String clampWhere; // 'input' | 'chip' | 'battery'
  final String rightBadgeText;
  final String rightBadgeTone;
  final String vxiFooterText;
  final String vxiFooterTone; // 'info' | 'warn' | 'critical'
}

PowerEvaluation evaluateSnapshot(
  PowerStatusSnapshot s, {
  HistoryPoint? reviewSample,
  int? previewTargetMa,
  int? previewVindpmMv,
}) {
  final isReview = reviewSample != null;
  final isPreview = previewTargetMa != null || previewVindpmMv != null;

  final batNetW = isReview ? reviewSample.netW : s.batNetW;
  final batCurMa = isReview ? reviewSample.currentMa : s.batCurrentMa;
  final batVoltMv = isReview ? reviewSample.voltageMv : s.batVoltageMv;
  final batRemMah = isReview ? reviewSample.remMah : s.batRemMah;
  final batFullMah = s.batFullMah > 0 ? s.batFullMah : 4636;
  final batPct = isReview ? (reviewSample.percent ?? s.batPercent) : s.batPercent;
  final chgCurMa = isReview ? reviewSample.chgCurMa : s.chgCurMa;

  final gpd0 = isReview ? reviewSample.gpd0 : s.ecGpd0;
  final acok = isReview ? reviewSample.acok : s.chgAcok;
  final pathActive = gpd0 && acok && !s.tripped;

  // Determine adapter kind & physical droop parameters
  String adapterKind = 'qc';
  if (s.ecBarrelAc) {
    adapterKind = 'barrel';
  } else if (!s.ecPdinActive) {
    adapterKind = 'none';
  } else if (s.ecState05b7 == 2 && s.ecActW >= 45 && !s.activeInjected) {
    adapterKind = 'pd_high';
  } else if (!s.activeInjected && s.ecState05b7 == 2 && s.ecActW > 0 && s.ecActW < 45) {
    adapterKind = 'pd_low';
  } else if (s.ecIsPd) {
    adapterKind = 'pps';
  }

  final targetEncoded = encodeAcl1Ma(previewTargetMa ?? s.config.targetMa);
  final userVinMv = approxVindpmMv(previewVindpmMv ?? s.config.vindpmMv);
  final int liveVindpmMv = isReview
      ? (reviewSample.vindpmMv > 0 ? reviewSample.vindpmMv : s.chgVindpmMvApprox)
      : (isPreview ? userVinMv : s.chgVindpmMvApprox);

  final autoStepdown = !isPreview &&
      s.vindpmAutoMv > 0 &&
      approxVindpmMv(s.vindpmAutoMv) < userVinMv;

  final effVinMv = isPreview
      ? userVinMv
      : (liveVindpmMv >= kMinVindpmMv ? liveVindpmMv : userVinMv);

  int? pdoCapMa;
  if (s.pdoValid && s.pdoMaxMa >= 500) {
    pdoCapMa = (s.pdoMaxMa * 0.90).floor() & ~3;
  } else if (adapterKind == 'pd_low' && s.ecActMa >= 1000) {
    pdoCapMa = (s.ecActMa * 0.90).floor() & ~3;
  }
  final learnedCapMa = isReview ? reviewSample.learnedCapMa : s.learnedCapMa;

  // Determine open-circuit voltage & cable droop curve for the V×I workspace
  double vbusOpenV;
  double rPathOhm;
  double ratedW;
  bool vbusExact = false;

  if (adapterKind == 'barrel') {
    vbusOpenV = 20.0;
    rPathOhm = 0.08;
    ratedW = 240.0;
    vbusExact = true;
  } else if (adapterKind == 'none') {
    vbusOpenV = 0.0;
    rPathOhm = 0.0;
    ratedW = 0.0;
  } else if (adapterKind == 'pd_high') {
    vbusOpenV = s.ecActMv >= 4500 ? s.ecActMv / 1000.0 : 20.0;
    rPathOhm = 0.14;
    ratedW = s.ecActW > 0 ? s.ecActW.toDouble() : 100.0;
    vbusExact = true;
  } else if (adapterKind == 'pd_low') {
    vbusOpenV = s.ecActMv >= 4500 ? s.ecActMv / 1000.0 : 9.0;
    rPathOhm = 0.28;
    ratedW = s.ecActW > 0 ? s.ecActW.toDouble() : 18.0;
    vbusExact = true;
  } else if (adapterKind == 'pps') {
    final estV = isReview && reviewSample.estInputV >= 4.5
        ? reviewSample.estInputV
        : s.estInputV;
    if (s.pdoValid && s.pdoMaxMv >= 4500) {
      vbusOpenV = s.pdoMaxMv / 1000.0;
    } else if (s.vindpmAutoMv > 0 && s.vindpmAutoMv <= 4500) {
      vbusOpenV = 5.1;
    } else if (estV >= 8.5) {
      vbusOpenV = math.max(10.8, estV);
    } else if (s.config.vindpmMv >= 7000) {
      vbusOpenV = 10.9;
    } else {
      vbusOpenV = math.max(5.1, estV);
    }
    rPathOhm = vbusOpenV >= 8.5 ? 0.52 : 0.25;
    ratedW = (s.config.profile == 'pps-11v') ? 45.0 : 22.5;
  } else {
    // QC / 5V / 9V / 12V decoy
    final estV = isReview && reviewSample.estInputV >= 4.5
        ? reviewSample.estInputV
        : s.estInputV;
    vbusOpenV = estV >= 11.0
        ? 12.1
        : (estV >= 8.0 ? 9.1 : 5.12);
    rPathOhm = 0.22;
    ratedW = 0.0;
  }

  // Compute live / preview effective ACL1 & VINDPM clamping
  int effAcl1 = isReview
      ? reviewSample.acl1Ma
      : (isPreview ? targetEncoded : s.chgAcl1Ma);
  if (isPreview) {
    if (pdoCapMa != null && pdoCapMa < effAcl1) effAcl1 = pdoCapMa;
    if (learnedCapMa != null && learnedCapMa < effAcl1) effAcl1 = learnedCapMa;
  }

  var actualInputMa = pathActive ? effAcl1 : 0;
  var vbusActualV = adapterKind == 'none'
      ? 0.0
      : (pathActive
          ? adapterVbusAt(actualInputMa / 1000.0, v0: vbusOpenV, rPathOhm: rPathOhm, ratedW: ratedW)
          : vbusOpenV);

  var vindpmClamping = !isPreview
      ? (isReview
          ? reviewSample.vindpmActive
          : (s.chgVindpmActive || s.estInputVSource == 'vindpm_clamped'))
      : false;
  var vindpmChoked = false;

  if (pathActive && (s.hwVindpmEnabled || isPreview) && adapterKind != 'barrel' && adapterKind != 'pd_high') {
    final vinV = effVinMv / 1000.0;
    if (isPreview) {
      if (vbusOpenV <= vinV + 0.02) {
        actualInputMa = 64;
        vbusActualV = vbusOpenV;
        vindpmClamping = true;
        vindpmChoked = true;
      } else if (vbusActualV < vinV) {
        double lo = 0.064;
        double hi = effAcl1 / 1000.0;
        for (int k = 0; k < 22; k++) {
          final mid = (lo + hi) / 2.0;
          if (adapterVbusAt(mid, v0: vbusOpenV, rPathOhm: rPathOhm, ratedW: ratedW) >= vinV) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        actualInputMa = (lo * 1000).round();
        vbusActualV = vinV;
        vindpmClamping = true;
        vindpmChoked = actualInputMa < (effAcl1 * 0.45).round();
      }
    } else if (vindpmClamping) {
      vbusActualV = vinV;
      // Solve where the droop curve hits vinV to estimate clamped current visually
      if (vbusOpenV <= vinV + 0.02) {
        actualInputMa = math.min(effAcl1, 128);
        vindpmChoked = true;
      } else {
        double lo = 0.064;
        double hi = effAcl1 / 1000.0;
        for (int k = 0; k < 20; k++) {
          final mid = (lo + hi) / 2.0;
          if (adapterVbusAt(mid, v0: vbusOpenV, rPathOhm: rPathOhm, ratedW: ratedW) >= vinV) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        actualInputMa = math.min(effAcl1, (lo * 1000).round());
        vindpmChoked = !s.vindpmHoldVerified && actualInputMa < (effAcl1 * 0.45).round();
      }
    } else {
      // Use backend estInputV when consistent and not clamped
      final beV = isReview && reviewSample.estInputV >= 4.5
          ? reviewSample.estInputV
          : s.estInputV;
      if (beV >= 4.5 && adapterKind != 'barrel') {
        final droopV = adapterVbusAt(actualInputMa / 1000.0, v0: vbusOpenV, rPathOhm: rPathOhm, ratedW: ratedW);
        vbusActualV = math.min(beV, math.max(droopV, effVinMv / 1000.0));
      }
    }
  }

  final double adapterRawW;
  if (adapterKind == 'barrel') {
    adapterRawW = math.max(20.0, batNetW + 30.0);
  } else if (pathActive) {
    adapterRawW = (actualInputMa / 1000.0) * vbusActualV;
  } else {
    adapterRawW = 0.0;
  }

  final eff = vbusActualV <= 5.5 ? 0.89 : 0.93;
  final deliveredW = adapterKind == 'barrel' ? adapterRawW * 0.95 : adapterRawW * eff;

  // Reconstruct laptop system load cleanly from real battery net power + delivered input
  double displayBatNetW = batNetW;
  int displayBatCurMa = batCurMa;
  if (isPreview) {
    // Keep underlying laptop system load constant while dragging sliders to show live impact!
    final baseDelivered = (s.ecGpd0 && s.chgAcok)
        ? (s.chgAcl1Ma / 1000.0) *
            adapterVbusAt(s.chgAcl1Ma / 1000.0, v0: vbusOpenV, rPathOhm: rPathOhm, ratedW: ratedW) *
            eff
        : 0.0;
    final baselineLoad = math.max(6.0, baseDelivered - s.batNetW);
    displayBatNetW = deliveredW - baselineLoad;
    if (displayBatNetW > 0) {
      final maxChgW = (chgCurMa / 1000.0) * (batVoltMv / 1000.0);
      if (maxChgW > 0 && displayBatNetW > maxChgW) {
        displayBatNetW = maxChgW;
      }
    }
    displayBatCurMa = batVoltMv > 0 ? ((displayBatNetW * 1000.0) / (batVoltMv / 1000.0)).round() : 0;
  }

  final systemLoadW = math.max(4.0, deliveredW - displayBatNetW);

  // Determine flowMode, headline, tone, clampTag, and V×I footer
  String flowMode;
  String tone = 'good';
  String headline;
  String? clampTag;
  String clampWhere = 'input';
  String rightBadgeText;
  String rightBadgeTone;
  String vxiFooterText = '电压底线高于带载曲线就会把输入压死；留出 1–2.5 V 余量既防掉电又不扼流。轻点手柄精调，拖拽圆钮直接调整。';
  String vxiFooterTone = 'info';

  if (adapterKind == 'barrel') {
    flowMode = 'barrel';
    tone = 'good';
    headline = '原装圆口电源直通供电，USB-C 热补丁自动让权休眠';
    rightBadgeText = '原装圆口供电';
    rightBadgeTone = 'chip';
  } else if (adapterKind == 'none') {
    flowMode = 'battery_only';
    tone = 'neutral';
    headline = '纯电池运行中，整机消耗 ${systemLoadW.toStringAsFixed(1)} W（未接入 USB-C）';
    rightBadgeText = '未接 USB-C';
    rightBadgeTone = 'neutral';
  } else if (s.tripped && !isReview) {
    flowMode = 'cut';
    tone = 'critical';
    headline = '连续过流已自动熔断，已停止取电保护充电头';
    clampTag = '过流已熔断';
    clampWhere = 'chip';
    rightBadgeText = 'USB-C 通路断开';
    rightBadgeTone = 'critical';
    vxiFooterText = '2 分钟内连续触发保护（${s.tripReason.isEmpty ? "过流" : s.tripReason}），请点下方“解除熔断重试”或换低功率档。';
    vxiFooterTone = 'warn';
  } else if (!pathActive) {
    flowMode = 'cut';
    tone = 'critical';
    headline = s.config.enabled
        ? '检测到 USB-C 口压但通路尚未导通，正在等待稳压确认'
        : '热补丁已暂停，EC 已切断低功率 USB-C 输入（当前纯耗电池）';
    clampTag = s.config.enabled ? '等待导通' : 'EC 已切断';
    clampWhere = 'input';
    rightBadgeText = 'USB-C 通路断开';
    rightBadgeTone = 'critical';
  } else if (vindpmChoked) {
    flowMode = displayBatNetW >= 0.4 ? 'charging' : 'assist';
    tone = 'critical';
    headline = '掉压底线过高（${(effVinMv / 1000.0).toStringAsFixed(2)} V），输入已被芯片扼死在 ${adapterRawW.toStringAsFixed(1)} W';
    clampTag = '底线过高扼流';
    clampWhere = 'input';
    rightBadgeText = '电源已分担约 ${deliveredW.toStringAsFixed(1)} W';
    rightBadgeTone = 'critical';
    final recV = math.max(4.4, vbusOpenV - 2.0);
    vxiFooterText = '底线 ${(effVinMv / 1000.0).toStringAsFixed(2)} V 高于充电头空载/带载电压（${vbusOpenV.toStringAsFixed(1)} V），芯片 VINDPM 已把输入压死在 ${adapterRawW.toStringAsFixed(1)} W；将底线降至 ${recV.toStringAsFixed(1)} V 以下即可恢复。';
    vxiFooterTone = 'critical';
  } else if (displayBatNetW.abs() < 0.4 && batPct >= 95) {
    flowMode = 'passthrough';
    tone = 'good';
    headline = '电量已满，USB-C 正在直通整机（约 ${adapterRawW.toStringAsFixed(1)} W）';
    rightBadgeText = '满电直通中';
    rightBadgeTone = 'good';
  } else if (displayBatNetW >= 0.4) {
    flowMode = 'charging';
    if (learnedCapMa != null && learnedCapMa < targetEncoded) {
      tone = 'warn';
      headline = '已记住充电头过流上限，自动限制在 ${(learnedCapMa / 1000.0).toStringAsFixed(2)} A 稳充';
      clampTag = '过流记忆 ${(learnedCapMa / 1000.0).toStringAsFixed(2)}A';
      clampWhere = 'chip';
    } else if (s.vindpmHoldVerified && vindpmClamping) {
      tone = 'good';
      headline = '硬件底线稳压在 ${(effVinMv / 1000.0).toStringAsFixed(2)} V，正在净充电 ${formatSignedW(displayBatNetW)}';
      clampTag = '稳压 ${(effVinMv / 1000.0).toStringAsFixed(1)}V';
      clampWhere = 'input';
    } else {
      tone = 'good';
      headline = 'USB-C 稳态净充电 ${formatSignedW(displayBatNetW)}（输入约 ${adapterRawW.toStringAsFixed(1)} W）';
    }
    rightBadgeText = '净充电 ${formatSignedW(displayBatNetW)}';
    rightBadgeTone = 'good';
  } else {
    // Weak charger / assist mode: adapter helps carry system load while battery covers the rest
    flowMode = 'assist';
    if (autoStepdown) {
      tone = 'warn';
      headline = 'USB-C 辅助供电约 ${adapterRawW.toStringAsFixed(1)} W（底线自降 ${(effVinMv / 1000.0).toStringAsFixed(2)} V 防扼流），整机耗电更高';
      clampTag = '底线自降 ${(effVinMv / 1000.0).toStringAsFixed(1)}V';
      clampWhere = 'input';
    } else if (learnedCapMa != null && learnedCapMa < targetEncoded) {
      tone = 'warn';
      headline = '已按过流上限 ${(learnedCapMa / 1000.0).toStringAsFixed(2)} A 辅助供电约 ${adapterRawW.toStringAsFixed(1)} W，电池补充 ${displayBatNetW.abs().toStringAsFixed(1)} W';
      clampTag = '过流记忆 ${(learnedCapMa / 1000.0).toStringAsFixed(2)}A';
      clampWhere = 'chip';
    } else if (s.vindpmHoldVerified && vindpmClamping) {
      tone = 'good';
      headline = '硬件底线稳压在 ${(effVinMv / 1000.0).toStringAsFixed(2)} V（约 ${adapterRawW.toStringAsFixed(1)} W），已为电池分担约 ${deliveredW.toStringAsFixed(1)} W';
      clampTag = '稳压 ${(effVinMv / 1000.0).toStringAsFixed(1)}V';
      clampWhere = 'input';
      vxiFooterText = '轻载 0.51 A 探测已确认空载口压 ≥ ${(effVinMv / 1000.0).toStringAsFixed(2)} V，芯片正按最优压降点稳压输出，未触发降档。';
    } else if (vindpmClamping) {
      tone = 'warn';
      headline = '输入电压触及底线 ${(effVinMv / 1000.0).toStringAsFixed(2)} V，当前辅助供电约 ${adapterRawW.toStringAsFixed(1)} W';
      clampTag = '触底稳压 ${(effVinMv / 1000.0).toStringAsFixed(1)}V';
      clampWhere = 'input';
    } else {
      tone = 'warn';
      headline = 'USB-C 辅助供电约 ${adapterRawW.toStringAsFixed(1)} W，整机耗电更高（电池补充 ${displayBatNetW.abs().toStringAsFixed(1)} W）';
    }
    rightBadgeText = '电源已分担约 ${deliveredW.toStringAsFixed(1)} W';
    rightBadgeTone = 'warn';
  }

  final sourceTitle = adapterKind == 'barrel'
      ? '圆口电源'
      : (adapterKind == 'none' ? 'USB-C 口' : 'USB-C 电源');

  final sourceSubtitle = switch (adapterKind) {
    'barrel' => '原装 DC 适配器',
    'none' => '无外部输入',
    'pd_high' => '高功 PD · 原生直通',
    'pd_low' => '固定 PD · 已提流',
    'pps' => s.tripped
        ? 'PPS · 已熔断'
        : (learnedCapMa != null ? 'PPS · 过流退让稳态' : 'PPS APDO · 带载压降'),
    _ => 'QC / 5V · 升压输入',
  };

  final icModeLabel = !pathActive
      ? (adapterKind == 'none'
          ? '低开销待命'
          : (adapterKind == 'barrel' ? '原厂直通' : '输入开关断开'))
      : s.chgStateLabel;

  return PowerEvaluation(
    tone: tone,
    headline: headline,
    flowMode: flowMode,
    adapterKind: adapterKind,
    adapterRawW: adapterRawW,
    deliveredW: deliveredW,
    systemLoadW: systemLoadW,
    batteryNetW: displayBatNetW,
    batteryCurrentMa: displayBatCurMa,
    batteryVoltageMv: batVoltMv,
    batteryPercent: batPct,
    batteryRemMah: batRemMah,
    batteryFullMah: batFullMah,
    chgCurMa: chgCurMa,
    vbusOpenV: vbusOpenV,
    vbusActualV: vbusActualV,
    rPathOhm: rPathOhm,
    ratedW: ratedW,
    vbusExact: vbusExact,
    actualInputMa: actualInputMa,
    effectiveAcl1Ma: effAcl1,
    targetAcl1Ma: targetEncoded,
    pdoCapMa: pdoCapMa,
    learnedCapMa: learnedCapMa,
    userVindpmMv: userVinMv,
    effectiveVindpmMv: effVinMv,
    autoStepdownActive: autoStepdown,
    vindpmActivelyClamping: vindpmClamping,
    vindpmChoked: vindpmChoked,
    vindpmHoldVerified: s.vindpmHoldVerified && !isPreview,
    pathActive: pathActive,
    icModeLabel: icModeLabel,
    sourceTitle: sourceTitle,
    sourceSubtitle: sourceSubtitle,
    clampTag: clampTag,
    clampWhere: clampWhere,
    rightBadgeText: rightBadgeText,
    rightBadgeTone: rightBadgeTone,
    vxiFooterText: vxiFooterText,
    vxiFooterTone: vxiFooterTone,
  );
}

List<TimelineEventChip> buildEventChips(
  List<DaemonEvent> events,
  List<HistoryPoint> history,
) {
  if (history.isEmpty || events.isEmpty) return const [];
  final latestT = history.last.t;
  final earliestT = history.first.t;

  final chips = <TimelineEventChip>[];
  for (int idx = events.length - 1; idx >= 0 && chips.length < 5; idx--) {
    final e = events[idx];
    final msg = e.message;
    String? label;
    String? detail;
    String sev = 'info';

    if (msg.contains('fault_tripped')) {
      label = '连续过流 · 触发熔断保护';
      detail = msg;
      sev = 'critical';
    } else if (msg.contains('ocp_hiccup_backoff') || msg.contains('brownout')) {
      label = '触发充电头过流退让';
      detail = msg;
      sev = 'warn';
    } else if (msg.contains('vindpm_auto_stepdown')) {
      final m = RegExp(r'(\d+)mV->(\d+)mV').firstMatch(msg);
      if (m != null) {
        final fromV = (int.parse(m.group(1)!) / 1000.0).toStringAsFixed(1);
        final toV = (int.parse(m.group(2)!) / 1000.0).toStringAsFixed(1);
        label = '底线自动降档 $fromV → $toV V';
      } else {
        label = '底线自动降档防扼流';
      }
      detail = '轻载探测确认母线电压下降，芯片已自动放宽保护底线防止输入窒息。';
      sev = 'warn';
    } else if (msg.contains('vindpm_hold_verified')) {
      label = '确认高电压底线稳压';
      detail = '轻载 0.51 A 探测确认空载口压充足，保持最优高电压底线未降档。';
      sev = 'info';
    } else if (msg.startsWith('ramped:') || msg.startsWith('set_acl1:')) {
      final m = RegExp(r'(\d+)mA').firstMatch(msg);
      final aText = m != null ? '${(int.parse(m.group(1)!) / 1000.0).toStringAsFixed(2)} A' : '';
      label = '稳态限流设定 $aText'.trim();
      detail = msg;
      sev = 'info';
    } else if (msg.contains('revert')) {
      label = '回退至原厂安全状态';
      detail = msg;
      sev = 'warn';
    } else if (msg.contains('配置更新')) {
      final m = RegExp(r'目标=(\d+)mA').firstMatch(msg);
      final aText = m != null ? ' ${(int.parse(m.group(1)!) / 1000.0).toStringAsFixed(2)} A' : '';
      label = '手动调整配置$aText';
      detail = msg;
      sev = 'info';
    } else {
      continue;
    }

    // Match timestamp/epoch to nearest sample in current history window
    int bestIdx = history.length - 1;
    double bestDist = double.infinity;
    if (e.epoch > 0) {
      if (e.epoch < earliestT - 15) continue; // Outside current chart window
      for (int i = 0; i < history.length; i++) {
        final d = (history[i].t - e.epoch).abs();
        if (d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }
    } else {
      final matchIdx = history.lastIndexWhere((p) => p.ts == e.ts);
      if (matchIdx >= 0) bestIdx = matchIdx;
    }

    final secAgo = math.max(0.0, latestT - history[bestIdx].t);
    chips.add(TimelineEventChip(
      id: '${e.ts}_$idx',
      ts: e.ts,
      label: label,
      detail: detail,
      severity: sev,
      sampleIndex: bestIdx,
      secAgo: secAgo,
    ));
  }
  return chips.reversed.toList();
}
