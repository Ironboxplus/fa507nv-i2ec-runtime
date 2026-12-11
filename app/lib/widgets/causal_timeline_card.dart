import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/telemetry.dart';
import '../theme/app_theme.dart';
import '../utils/power_physics.dart';

class CausalTimelineCard extends StatelessWidget {
  const CausalTimelineCard({
    super.key,
    required this.samples,
    required this.events,
    required this.eval,
    required this.reviewIndex,
    required this.selectedEventId,
    required this.onSelectSampleIndex,
    required this.onSelectEvent,
    required this.onGoLive,
  });

  final List<HistoryPoint> samples;
  final List<TimelineEventChip> events;
  final PowerEvaluation eval;
  final int? reviewIndex;
  final String? selectedEventId;
  final ValueChanged<int> onSelectSampleIndex;
  final ValueChanged<TimelineEventChip> onSelectEvent;
  final VoidCallback onGoLive;

  bool get _isReview => reviewIndex != null && samples.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final spanS = samples.length >= 2
        ? math.max(10.0, samples.last.t - samples.first.t)
        : 120.0;
    final spanTitle = spanS >= 90
        ? '最近 ${(spanS / 60).round()} 分钟趋势与事件'
        : '最近 ${spanS.round()} 秒趋势与事件';

    final curIdx = _isReview
        ? reviewIndex!.clamp(0, samples.length - 1)
        : (samples.isEmpty ? 0 : samples.length - 1);
    final shownSample = samples.isNotEmpty ? samples[curIdx] : null;
    final statusColor = _isReview ? p.warn : p.good;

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
                spanTitle,
                style: AppTheme.ui(context, size: 14, weight: FontWeight.w700),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: statusColor.withValues(alpha: 0.35)),
                ),
                child: Text(
                  _isReview ? '回看模式 · 已冻结' : '实时跟随最新',
                  style: AppTheme.mono(
                    context,
                    size: 11,
                    weight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          if (events.isNotEmpty) ...[
            const SizedBox(height: 10),
            // Wrap prevents right-edge clipping on narrow 760px windows
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: events.map((ev) {
                final selected = _isReview && selectedEventId == ev.id;
                final c = ev.severity == 'critical'
                    ? p.critical
                    : (ev.severity == 'warn' ? p.warn : p.chip);
                return InkWell(
                  onTap: () => selected ? onGoLive() : onSelectEvent(ev),
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: selected ? c.withValues(alpha: 0.18) : p.surface2,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: selected ? c : p.border,
                        width: selected ? 1.3 : 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          ev.severity == 'critical'
                              ? Icons.cancel_outlined
                              : (ev.severity == 'warn'
                                  ? Icons.warning_amber_rounded
                                  : Icons.info_outline_rounded),
                          size: 13.5,
                          color: c,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          ev.ts,
                          style: AppTheme.mono(context, size: 11, color: p.inkMuted),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          ev.label,
                          style: AppTheme.ui(
                            context,
                            size: 11.8,
                            weight: selected ? FontWeight.w700 : FontWeight.w500,
                            color: selected ? p.ink : p.ink2,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            height: 205,
            child: samples.length < 2
                ? Center(
                    child: Text(
                      '正在采样历史遥测数据...',
                      style: AppTheme.ui(context, size: 12.5, color: p.inkMuted),
                    ),
                  )
                : CustomPaint(
                    painter: _TimelinePainter(
                      samples: samples,
                      events: events,
                      eval: eval,
                      shownSample: shownSample,
                      reviewIndex: _isReview ? curIdx : null,
                      palette: p,
                      isDark: Theme.of(context).brightness == Brightness.dark,
                    ),
                  ),
          ),
          if (samples.length >= 2) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Text(
                  agoLabel(spanS),
                  style: AppTheme.mono(context, size: 11, color: p.inkMuted),
                ),
                Expanded(
                  child: Slider(
                    value: curIdx.toDouble(),
                    min: 0,
                    max: (samples.length - 1).toDouble(),
                    onChanged: (v) {
                      final idx = v.round().clamp(0, samples.length - 1);
                      if (idx >= samples.length - 1) {
                        onGoLive();
                      } else {
                        onSelectSampleIndex(idx);
                      }
                    },
                  ),
                ),
                InkWell(
                  onTap: _isReview ? onGoLive : null,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      '现在',
                      style: AppTheme.mono(
                        context,
                        size: 11,
                        weight: FontWeight.w700,
                        color: _isReview ? p.inkMuted : p.chip,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    required this.samples,
    required this.events,
    required this.eval,
    required this.shownSample,
    required this.reviewIndex,
    required this.palette,
    required this.isDark,
  });

  final List<HistoryPoint> samples;
  final List<TimelineEventChip> events;
  final PowerEvaluation eval;
  final HistoryPoint? shownSample;
  final int? reviewIndex;
  final AppPalette palette;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    const l = 48.0;
    final r = size.width - 14;
    if (r <= l + 20) return;

    final latestT = samples.last.t;
    final spanS = math.max(10.0, latestT - samples.first.t);
    double xOfT(double t) {
      final secAgo = (latestT - t).clamp(0.0, spanS);
      return r - (secAgo / spanS) * (r - l);
    }

    // 1. Top state strip (y: 4..13)
    final stripClip = RRect.fromRectAndRadius(
      Rect.fromLTRB(l, 4, r, 13),
      const Radius.circular(4.5),
    );
    canvas.save();
    canvas.clipRRect(stripClip);
    for (int i = 0; i < samples.length; i++) {
      final pt = samples[i];
      final x0 = xOfT(pt.t);
      final x1 = i + 1 < samples.length ? xOfT(samples[i + 1].t) : r;
      final Color col;
      if (!pt.gpd0 || !pt.acok) {
        col = palette.critical;
      } else if (pt.vindpmActive || pt.learnedCapMa != null) {
        col = palette.warn;
      } else {
        col = palette.battery;
      }
      canvas.drawRect(
        Rect.fromLTRB(x0, 4, math.max(x0 + 1.5, x1), 13),
        Paint()..color = col.withValues(alpha: 0.88),
      );
    }
    canvas.restore();

    // Event dots below strip
    for (final ev in events) {
      final idx = ev.sampleIndex.clamp(0, samples.length - 1);
      final x = xOfT(samples[idx].t);
      final c = ev.severity == 'critical'
          ? palette.critical
          : (ev.severity == 'warn' ? palette.warn : palette.chip);
      canvas.drawCircle(Offset(x, 19), 3.4, Paint()..color = c);
    }

    // Track 1: Battery Net W & ACL1 (y: 44..112)
    const pTop = 44.0;
    const pBot = 112.0;
    double pMin = -5.0;
    double pMax = 5.0;
    for (final s in samples) {
      if (s.netW < pMin) pMin = s.netW;
      if (s.netW > pMax) pMax = s.netW;
    }
    final pPad = math.max(4.0, (pMax - pMin) * 0.14);
    pMin = ((pMin - pPad) / 5.0).floor() * 5.0;
    pMax = ((pMax + pPad) / 5.0).ceil() * 5.0;
    double yOfW(double w) => pTop + ((pMax - w) / (pMax - pMin)) * (pBot - pTop);
    double yOfA(int ma) => pBot - (ma.clamp(0, 4500) / 4500.0) * (pBot - pTop) * 0.84;
    final y0W = yOfW(0);

    // Track 2: Battery Voltage (y: 138..184)
    const vTop = 138.0;
    const vBot = 184.0;
    double vMin = samples.first.voltageMv.toDouble();
    double vMax = samples.first.voltageMv.toDouble();
    for (final s in samples) {
      if (s.voltageMv < vMin) vMin = s.voltageMv.toDouble();
      if (s.voltageMv > vMax) vMax = s.voltageMv.toDouble();
    }
    vMin -= 70;
    vMax += 70;
    if (vMax - vMin < 240) {
      final mid = (vMin + vMax) / 2;
      vMin = mid - 120;
      vMax = mid + 120;
    }
    double yOfV(int mv) => vTop + ((vMax - mv) / (vMax - vMin)) * (vBot - vTop);

    // Track backgrounds
    final bgPaint = Paint()..color = palette.surface2.withValues(alpha: isDark ? 0.55 : 0.75);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(l, pTop, r, pBot), const Radius.circular(5)), bgPaint);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(l, vTop, r, vBot), const Radius.circular(5)), bgPaint);

    // Track 1 header readouts
    final curNetW = reviewIndex != null && shownSample != null ? shownSample!.netW : eval.batteryNetW;
    final curBatMa = reviewIndex != null && shownSample != null ? shownSample!.currentMa : eval.batteryCurrentMa;
    final curAcl1 = reviewIndex != null && shownSample != null ? shownSample!.acl1Ma : eval.effectiveAcl1Ma;
    final curVbat = reviewIndex != null && shownSample != null ? shownSample!.voltageMv : eval.batteryVoltageMv;
    final curVin = reviewIndex != null && shownSample != null && shownSample!.vindpmMv > 0
        ? shownSample!.vindpmMv
        : eval.effectiveVindpmMv;

    _drawTrackHeader(
      canvas,
      Offset(l, 33),
      [
        TextSpan(text: '电池净功率  ', style: _ts(11, palette.ink2, FontWeight.w600)),
        TextSpan(
          text: '${formatSignedW(curNetW)} (${formatSignedA(curBatMa)})',
          style: _ts(11.2, palette.battery, FontWeight.w700, mono: true),
        ),
        TextSpan(text: '   ·   输入限流  ', style: _ts(11, palette.ink2, FontWeight.w600)),
        TextSpan(
          text: '${(curAcl1 / 1000.0).toStringAsFixed(2)} A',
          style: _ts(11.2, palette.charger, FontWeight.w700, mono: true),
        ),
      ],
    );

    _drawTrackHeader(
      canvas,
      Offset(l, 127),
      [
        TextSpan(text: '电池电压  ', style: _ts(11, palette.ink2, FontWeight.w600)),
        TextSpan(
          text: '${(curVbat / 1000.0).toStringAsFixed(2)} V',
          style: _ts(11.2, palette.chip, FontWeight.w700, mono: true),
        ),
        TextSpan(text: '   ·   生效保护底线  ', style: _ts(11, palette.ink2, FontWeight.w600)),
        TextSpan(
          text: '${(curVin / 1000.0).toStringAsFixed(2)} V',
          style: _ts(11.2, palette.warn, FontWeight.w700, mono: true),
        ),
      ],
    );

    // Y axis labels
    _drawLabel(canvas, '+${pMax.toInt()}W', Offset(l - 6, pTop + 4), palette.inkMuted, right: true);
    _drawLabel(canvas, '0W', Offset(l - 6, y0W), palette.ink2, right: true);
    _drawLabel(canvas, '${pMin.toInt()}W', Offset(l - 6, pBot - 4), palette.inkMuted, right: true);
    _drawLabel(canvas, '${(vMax / 1000).toStringAsFixed(2)}V', Offset(l - 6, vTop + 4), palette.inkMuted, right: true);
    _drawLabel(canvas, '${(vMin / 1000).toStringAsFixed(2)}V', Offset(l - 6, vBot - 4), palette.inkMuted, right: true);

    // 0W reference line
    canvas.drawLine(
      Offset(l, y0W),
      Offset(r, y0W),
      Paint()
        ..color = palette.borderStrong.withValues(alpha: 0.7)
        ..strokeWidth = 0.9,
    );

    // Build paths
    final pLine = Path();
    final pArea = Path();
    final aLine = Path();
    final vLine = Path();

    for (int i = 0; i < samples.length; i++) {
      final s = samples[i];
      final x = xOfT(s.t);
      final yw = yOfW(s.netW);
      final ya = yOfA(s.acok ? s.acl1Ma : 0);
      final yv = yOfV(s.voltageMv);
      if (i == 0) {
        pLine.moveTo(x, yw);
        pArea.moveTo(x, y0W);
        pArea.lineTo(x, yw);
        aLine.moveTo(x, ya);
        vLine.moveTo(x, yv);
      } else {
        final prevYa = yOfA(samples[i - 1].acok ? samples[i - 1].acl1Ma : 0);
        pLine.lineTo(x, yw);
        pArea.lineTo(x, yw);
        aLine.lineTo(x, prevYa);
        aLine.lineTo(x, ya);
        vLine.lineTo(x, yv);
      }
      if (i == samples.length - 1) {
        pArea.lineTo(x, y0W);
        pArea.close();
      }
    }

    // Split-0W area fill
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(l, pTop, r, y0W));
    canvas.drawPath(pArea, Paint()..color = palette.good.withValues(alpha: 0.16));
    canvas.restore();

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(l, y0W, r, pBot));
    canvas.drawPath(pArea, Paint()..color = palette.battery.withValues(alpha: 0.14));
    canvas.restore();

    // Orange dashed ACL1 step line
    for (final metric in aLine.computeMetrics()) {
      double d = 0;
      while (d < metric.length) {
        canvas.drawPath(
          metric.extractPath(d, math.min(metric.length, d + 4)),
          Paint()
            ..color = palette.charger.withValues(alpha: 0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
        d += 7;
      }
    }

    // Battery net power & voltage lines
    canvas.drawPath(
      pLine,
      Paint()
        ..color = palette.battery
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      vLine,
      Paint()
        ..color = palette.chip
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round,
    );

    // Time ticks (4 intervals, always ending at "现在", hiding ticks close to review cursor)
    final double cursorX = reviewIndex != null && shownSample != null ? xOfT(shownSample!.t) : -9999;
    for (int k = 0; k <= 4; k++) {
      final secAgo = (spanS * (1.0 - k / 4.0)).round();
      final x = l + (k / 4.0) * (r - l);
      final gridP = Paint()
        ..color = palette.border.withValues(alpha: 0.45)
        ..strokeWidth = 0.7;
      canvas.drawLine(Offset(x, pTop), Offset(x, pBot), gridP);
      canvas.drawLine(Offset(x, vTop), Offset(x, vBot), gridP);

      if ((x - cursorX).abs() < 52) continue;
      final label = k == 4
          ? '现在'
          : (secAgo < 60
              ? '−$secAgo s'
              : (secAgo % 60 == 0
                  ? '−${secAgo ~/ 60} 分'
                  : '−${secAgo ~/ 60}:${(secAgo % 60).toString().padLeft(2, '0')}'));
      _drawLabel(
        canvas,
        label,
        Offset(x, vBot + 12),
        k == 4 && reviewIndex == null ? palette.chip : palette.inkMuted,
        bold: k == 4 && reviewIndex == null,
        center: k > 0 && k < 4,
        right: k == 4,
      );
    }

    // Review cursor
    if (reviewIndex != null && shownSample != null) {
      final cx = cursorX;
      final cyW = yOfW(shownSample!.netW);
      final cyV = yOfV(shownSample!.voltageMv);
      canvas.drawLine(
        Offset(cx, 4),
        Offset(cx, vBot),
        Paint()
          ..color = palette.ink
          ..strokeWidth = 1.4,
      );
      canvas.drawCircle(Offset(cx, cyW), 4.6, Paint()..color = palette.surface);
      canvas.drawCircle(Offset(cx, cyW), 3.3, Paint()..color = palette.battery);
      canvas.drawCircle(Offset(cx, cyV), 4.6, Paint()..color = palette.surface);
      canvas.drawCircle(Offset(cx, cyV), 3.3, Paint()..color = palette.chip);

      final secAgo = math.max(0, (latestT - shownSample!.t).round());
      final tag = '−$secAgo s';
      final pillX = (cx - 24).clamp(l, r - 48);
      final rr = RRect.fromRectAndRadius(
        Rect.fromLTWH(pillX, vBot + 3, 48, 16),
        const Radius.circular(8),
      );
      canvas.drawRRect(rr, Paint()..color = palette.ink);
      _drawLabel(canvas, tag, Offset(pillX + 24, vBot + 11), palette.bg, bold: true, center: true);
    }
  }

  TextStyle _ts(double size, Color color, FontWeight weight, {bool mono = false}) => TextStyle(
        fontFamily: mono ? 'Cascadia Mono' : 'Segoe UI',
        fontFamilyFallback: mono ? AppTheme.monoFontFallback : AppTheme.uiFontFallback,
        fontSize: size,
        fontWeight: weight,
        color: color,
        fontFeatures: mono ? const [FontFeature.tabularFigures()] : null,
      );

  void _drawTrackHeader(Canvas canvas, Offset pos, List<TextSpan> spans) {
    final tp = TextPainter(
      text: TextSpan(children: spans),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(pos.dx, pos.dy - tp.height / 2));
  }

  void _drawLabel(
    Canvas canvas,
    String text,
    Offset pos,
    Color color, {
    bool bold = false,
    bool center = false,
    bool right = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: _ts(9.8, color, bold ? FontWeight.w700 : FontWeight.w500, mono: true),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    double dx = pos.dx;
    if (center) {
      dx -= tp.width / 2;
    } else if (right) {
      dx -= tp.width;
    }
    tp.paint(canvas, Offset(dx, pos.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _TimelinePainter old) =>
      old.samples != samples ||
      old.reviewIndex != reviewIndex ||
      old.eval != eval ||
      old.isDark != isDark;
}
