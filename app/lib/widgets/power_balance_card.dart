import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/power_physics.dart';

class PowerBalanceCard extends StatefulWidget {
  const PowerBalanceCard({
    super.key,
    required this.eval,
    required this.isReview,
  });

  final PowerEvaluation eval;
  final bool isReview;

  @override
  State<PowerBalanceCard> createState() => _PowerBalanceCardState();
}

class _PowerBalanceCardState extends State<PowerBalanceCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flowCtrl;

  @override
  void initState() {
    super.initState();
    _flowCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant PowerBalanceCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    final shouldAnimate = !widget.isReview && widget.eval.adapterKind != 'none';
    if (shouldAnimate && !_flowCtrl.isAnimating) {
      _flowCtrl.repeat();
    } else if (!shouldAnimate && _flowCtrl.isAnimating) {
      _flowCtrl.stop();
    }
  }

  @override
  void dispose() {
    _flowCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final ev = widget.eval;
    final badgeColor = p.forTone(ev.rightBadgeTone);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '实时功率平衡',
                style: AppTheme.ui(context, size: 14, weight: FontWeight.w700),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: badgeColor.withValues(alpha: 0.35)),
                ),
                child: Text(
                  ev.rightBadgeText,
                  style: AppTheme.mono(
                    context,
                    size: 11.2,
                    weight: FontWeight.w700,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          AspectRatio(
            aspectRatio: 560 / 228,
            child: AnimatedBuilder(
              animation: _flowCtrl,
              builder: (context, _) {
                return CustomPaint(
                  painter: _PowerBalancePainter(
                    eval: ev,
                    palette: p,
                    phase: _flowCtrl.value,
                    isDark: Theme.of(context).brightness == Brightness.dark,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          // coconutBattery-inspired battery capacity bar
          Row(
            children: [
              Expanded(
                flex: 42,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    height: 16,
                    color: p.surface3,
                    child: Stack(
                      children: [
                        FractionallySizedBox(
                          widthFactor: (ev.batteryPercent / 100.0).clamp(0.02, 1.0),
                          child: Container(
                            decoration: BoxDecoration(
                              color: ev.batteryPercent <= 15 ? p.critical : p.battery,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ),
                        Center(
                          child: Text(
                            '${ev.batteryPercent}%',
                            style: AppTheme.mono(
                              context,
                              size: 10.5,
                              weight: FontWeight.w700,
                              color: ev.batteryPercent >= 40 ? Colors.white : p.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                flex: 58,
                child: Text(
                  '${ev.batteryRemMah} / ${ev.batteryFullMah} mAh  ·  '
                  '${(ev.batteryVoltageMv / 1000.0).toStringAsFixed(2)} V  ·  '
                  '充电限流 ${(ev.chgCurMa / 1000.0).toStringAsFixed(2)} A',
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.mono(context, size: 11.2, color: p.ink2),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PowerBalancePainter extends CustomPainter {
  _PowerBalancePainter({
    required this.eval,
    required this.palette,
    required this.phase,
    required this.isDark,
  });

  final PowerEvaluation eval;
  final AppPalette palette;
  final double phase;
  final bool isDark;

  static const double _vw = 560.0;
  static const double _vh = 228.0;

  double _ribbonW(double watts) {
    if (watts <= 0.1) return 2.2;
    return (3.2 + watts * 0.42).clamp(4.0, 20.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / _vw;
    final sy = size.height / _vh;
    final scale = math.min(sx, sy);
    final dx = (size.width - _vw * scale) / 2;
    final dy = (size.height - _vh * scale) / 2;

    canvas.save();
    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    final inW = eval.adapterRawW;
    final sysW = eval.systemLoadW;
    final batAbsW = eval.batteryNetW.abs();

    final inActive = eval.pathActive && inW > 0.3;
    final inCut = eval.flowMode == 'cut' || (!eval.pathActive && eval.adapterKind != 'none');
    final batCharging = eval.flowMode == 'charging';
    final batDischarging = eval.flowMode == 'assist' ||
        eval.flowMode == 'battery_only' ||
        eval.flowMode == 'cut';

    final inPath = Path()
      ..moveTo(134, 114)
      ..cubicTo(166, 114, 186, 114, 216, 114);
    final sysPath = Path()
      ..moveTo(344, 96)
      ..cubicTo(378, 96, 392, 58, 428, 58);
    final batPath = Path()
      ..moveTo(344, 132)
      ..cubicTo(378, 132, 392, 170, 428, 170);

    // 1. Input link
    final inColor = inCut
        ? palette.critical
        : (eval.adapterKind == 'barrel' ? palette.chip : palette.charger);
    if (inActive) {
      _drawRibbon(canvas, inPath, _ribbonW(inW), inColor, forward: true);
    } else {
      _drawDashedPath(
        canvas,
        inPath,
        Paint()
          ..color = (inCut ? palette.critical : palette.borderStrong).withValues(alpha: 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
        dash: 5,
        gap: 5,
      );
      if (inCut) {
        // Red X cut indicator on input path
        const cx = 175.0;
        const cy = 114.0;
        canvas.drawCircle(
          const Offset(cx, cy),
          11,
          Paint()..color = palette.surface,
        );
        canvas.drawCircle(
          const Offset(cx, cy),
          11,
          Paint()
            ..color = palette.critical
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );
        final xp = Paint()
          ..color = palette.critical
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(const Offset(cx - 4, cy - 4), const Offset(cx + 4, cy + 4), xp);
        canvas.drawLine(const Offset(cx + 4, cy - 4), const Offset(cx - 4, cy + 4), xp);
      }
    }

    // 2. System load link (always flows right into laptop)
    _drawRibbon(canvas, sysPath, _ribbonW(sysW), palette.chip, forward: true);

    // 3. Battery link (charging flows right -> battery; assisting flows left <- battery)
    final batColor = eval.flowMode == 'cut'
        ? palette.critical
        : (eval.flowMode == 'passthrough' ? palette.borderStrong : palette.battery);
    if (eval.flowMode == 'passthrough') {
      _drawDashedPath(
        canvas,
        batPath,
        Paint()
          ..color = palette.borderStrong.withValues(alpha: 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
        dash: 5,
        gap: 5,
      );
    } else if (batCharging || batDischarging) {
      _drawRibbon(
        canvas,
        batPath,
        _ribbonW(batAbsW),
        batColor,
        forward: batCharging,
      );
    }

    // 4. Flow pill badges along ribbons
    final vPrefix = eval.vbusExact ? '' : '~';
    if (inActive) {
      _drawFlowPill(canvas, 175, 146, '→ $vPrefix${inW.toStringAsFixed(1)}W', inColor);
    }
    _drawFlowPill(canvas, 384, 54, '→ ${sysW.toStringAsFixed(1)}W', palette.chip);
    if (batCharging) {
      _drawFlowPill(canvas, 384, 176, '→ 充 ${batAbsW.toStringAsFixed(1)}W', palette.battery);
    } else if (batDischarging && batAbsW > 0.2) {
      _drawFlowPill(canvas, 384, 176, '← 补 ${batAbsW.toStringAsFixed(1)}W', batColor);
    } else if (eval.flowMode == 'passthrough') {
      _drawFlowPill(canvas, 384, 176, '旁路休眠', palette.inkMuted);
    }

    // 5. Three nodes
    // Left: USB-C Source
    final srcBorder = inCut
        ? palette.critical
        : (eval.adapterKind == 'none' ? palette.borderStrong : inColor);
    final srcBig = eval.adapterKind == 'none'
        ? '未插入'
        : (inActive ? '$vPrefix${inW.toStringAsFixed(1)} W' : '0.0 W');
    final srcSub = eval.adapterKind == 'none'
        ? '无外部输入'
        : (inActive
            ? '${(eval.actualInputMa / 1000.0).toStringAsFixed(2)} A · $vPrefix${eval.vbusActualV.toStringAsFixed(1)} V'
            : '口压 ${eval.vbusActualV.toStringAsFixed(1)} V · 未取电');
    _drawNodeBox(
      canvas,
      const Rect.fromLTWH(10, 62, 124, 104),
      borderColor: srcBorder,
      tintColor: srcBorder,
      title: eval.sourceTitle,
      bigValue: srcBig,
      bigColor: eval.adapterKind == 'none' ? palette.inkMuted : (inCut ? palette.ink2 : inColor),
      sub1: srcSub,
      sub2: eval.sourceSubtitle,
    );

    // Center: ISL9238C Power Control IC
    final chipBorder = inCut ? palette.critical : palette.chip;
    final chipLine2 = eval.adapterKind == 'barrel'
        ? '热补丁自动休眠'
        : (eval.adapterKind == 'none'
            ? '低开销待命中'
            : '限流 ${(eval.effectiveAcl1Ma / 1000.0).toStringAsFixed(2)}A · 底线 ${(eval.effectiveVindpmMv / 1000.0).toStringAsFixed(2)}V');
    final chipLine3 = eval.pathActive
        ? '输入开关导通'
        : (eval.adapterKind == 'none' ? '等待接入 USB-C' : 'USB-C 开关断开');
    _drawNodeBox(
      canvas,
      const Rect.fromLTWH(216, 66, 128, 96),
      borderColor: chipBorder,
      tintColor: chipBorder,
      title: '电源控制芯片',
      bigValue: eval.icModeLabel,
      bigSize: 14.5,
      bigColor: inCut ? palette.critical : palette.ink,
      sub1: chipLine2,
      sub2: chipLine3,
    );

    // Top-right: Laptop System Load
    final sysSub = eval.pathActive && eval.deliveredW > 0.3
        ? '电源已分担 ${eval.deliveredW.toStringAsFixed(1)} W'
        : '系统实时负载';
    _drawNodeBox(
      canvas,
      const Rect.fromLTWH(428, 16, 122, 84),
      borderColor: palette.chip,
      tintColor: palette.chip,
      title: '笔记本整机',
      bigValue: '~${sysW.toStringAsFixed(1)} W',
      bigSize: 17.5,
      bigColor: palette.ink,
      sub1: sysSub,
      sub2: null,
    );

    // Bottom-right: Battery
    final batTitle = '电池 · ${eval.batteryPercent}%';
    final batSub = '${formatSignedA(eval.batteryCurrentMa)} · ${(eval.batteryVoltageMv / 1000.0).toStringAsFixed(2)} V';
    _drawNodeBox(
      canvas,
      const Rect.fromLTWH(428, 126, 122, 86),
      borderColor: palette.battery,
      tintColor: palette.battery,
      title: batTitle,
      bigValue: formatSignedW(eval.batteryNetW),
      bigSize: 17.5,
      bigColor: palette.battery,
      sub1: batSub,
      sub2: null,
    );

    // 6. Bottleneck clamp callout pill (above input link or chip)
    if (eval.clampTag != null && eval.clampTag!.isNotEmpty) {
      final tag = eval.clampTag!;
      final cx = eval.clampWhere == 'chip' ? 280.0 : 175.0;
      final stemY2 = eval.clampWhere == 'chip' ? 66.0 : 102.0;
      final fill = eval.tone == 'critical'
          ? palette.critical
          : (eval.tone == 'warn' ? palette.warn : palette.good);
      final fg = eval.tone == 'warn' ? const Color(0xFF111317) : Colors.white;
      final pillW = math.max(94.0, tag.length * 10.2 + 24.0);
      final px = (cx - pillW / 2).clamp(8.0, _vw - pillW - 8.0);
      const py = 12.0;

      canvas.drawLine(
        Offset(cx, py + 22),
        Offset(cx, stemY2),
        Paint()
          ..color = fill
          ..strokeWidth = 1.8,
      );
      final rr = RRect.fromRectAndRadius(
        Rect.fromLTWH(px, py, pillW, 22),
        const Radius.circular(11),
      );
      canvas.drawRRect(rr, Paint()..color = fill);
      _drawText(
        canvas,
        tag,
        Offset(px + pillW / 2, py + 11),
        fontSize: 10.6,
        weight: FontWeight.w700,
        color: fg,
        center: true,
      );
    }

    canvas.restore();
  }

  void _drawRibbon(
    Canvas canvas,
    Path path,
    double width,
    Color color, {
    required bool forward,
  }) {
    // Soft translucent base ribbon
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: isDark ? 0.24 : 0.20)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round,
    );
    // Animated core flow dashes
    const dash = 10.0;
    const gap = 12.0;
    final period = dash + gap;
    final offset = forward ? phase * period : (1.0 - phase) * period;
    _drawDashedPath(
      canvas,
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(2.6, width * 0.44)
        ..strokeCap = StrokeCap.round,
      dash: dash,
      gap: gap,
      phaseOffset: offset,
    );
  }

  void _drawDashedPath(
    Canvas canvas,
    Path path,
    Paint paint, {
    required double dash,
    required double gap,
    double phaseOffset = 0,
  }) {
    final period = dash + gap;
    for (final metric in path.computeMetrics()) {
      double d = (phaseOffset % period) - period;
      while (d < metric.length) {
        final start = d.clamp(0.0, metric.length);
        final end = (d + dash).clamp(0.0, metric.length);
        if (end > start + 0.5) {
          canvas.drawPath(metric.extractPath(start, end), paint);
        }
        d += period;
      }
    }
  }

  void _drawFlowPill(Canvas canvas, double cx, double cy, String text, Color color) {
    final tp = _layoutText(
      text,
      fontSize: 10.0,
      weight: FontWeight.w700,
      color: color,
      mono: true,
    );
    final w = tp.width + 14;
    const h = 19.0;
    final rect = Rect.fromCenter(center: Offset(cx, cy), width: w, height: h);
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(9.5));
    canvas.drawRRect(rr, Paint()..color = palette.surface);
    canvas.drawRRect(
      rr,
      Paint()
        ..color = color.withValues(alpha: 0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
    tp.paint(canvas, Offset(cx - tp.width / 2, cy - tp.height / 2));
  }

  void _drawNodeBox(
    Canvas canvas,
    Rect rect, {
    required Color borderColor,
    required Color tintColor,
    required String title,
    required String bigValue,
    double bigSize = 18.5,
    required Color bigColor,
    required String sub1,
    required String? sub2,
  }) {
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(13));
    canvas.drawRRect(
      rr,
      Paint()..color = Color.alphaBlend(tintColor.withValues(alpha: isDark ? 0.08 : 0.06), palette.surface2),
    );
    canvas.drawRRect(
      rr,
      Paint()
        ..color = borderColor.withValues(alpha: 0.78)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    final cx = rect.center.dx;
    _drawText(
      canvas,
      title,
      Offset(cx, rect.top + 16),
      fontSize: 10.8,
      weight: FontWeight.w600,
      color: palette.ink2,
      center: true,
    );
    _drawText(
      canvas,
      bigValue,
      Offset(cx, rect.top + (sub2 == null ? 42 : 41)),
      fontSize: bigSize,
      weight: FontWeight.w700,
      color: bigColor,
      mono: true,
      center: true,
    );
    _drawText(
      canvas,
      sub1,
      Offset(cx, rect.top + (sub2 == null ? 67 : 67)),
      fontSize: 9.8,
      weight: FontWeight.w500,
      color: palette.ink2,
      mono: true,
      center: true,
    );
    if (sub2 != null) {
      _drawText(
        canvas,
        sub2,
        Offset(cx, rect.top + 86),
        fontSize: 9.2,
        weight: FontWeight.w400,
        color: palette.inkMuted,
        center: true,
      );
    }
  }

  TextPainter _layoutText(
    String text, {
    required double fontSize,
    required FontWeight weight,
    required Color color,
    bool mono = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: mono ? 'Cascadia Mono' : 'Segoe UI',
          fontFamilyFallback: mono ? AppTheme.monoFontFallback : AppTheme.uiFontFallback,
          fontSize: fontSize,
          fontWeight: weight,
          color: color,
          fontFeatures: mono ? const [FontFeature.tabularFigures()] : null,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    return tp;
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset pos, {
    required double fontSize,
    required FontWeight weight,
    required Color color,
    bool mono = false,
    bool center = false,
  }) {
    final tp = _layoutText(text, fontSize: fontSize, weight: weight, color: color, mono: mono);
    final offset = center ? Offset(pos.dx - tp.width / 2, pos.dy - tp.height / 2) : pos;
    tp.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _PowerBalancePainter old) =>
      old.phase != phase || old.eval != eval || old.isDark != isDark;
}
