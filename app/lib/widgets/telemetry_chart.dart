import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/telemetry.dart';
import '../theme/app_theme.dart';
import 'k50_section.dart';

/// Zero-dependency dual-axis real-time power & battery voltage chart with hover crosshair.
class TelemetryChartCard extends StatefulWidget {
  const TelemetryChartCard({
    super.key,
    required this.samples,
    this.showVoltage = true,
  });

  final List<HistoryPoint> samples;
  final bool showVoltage;

  @override
  State<TelemetryChartCard> createState() => _TelemetryChartCardState();
}

class _TelemetryChartCardState extends State<TelemetryChartCard> {
  int? _hoverIdx;
  bool _showVoltage = true;
  bool _showAcl1 = true;

  @override
  void initState() {
    super.initState();
    _showVoltage = widget.showVoltage;
  }

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final data = widget.samples;
    final hovered = (_hoverIdx != null && _hoverIdx! >= 0 && _hoverIdx! < data.length)
        ? data[_hoverIdx!]
        : (data.isNotEmpty ? data.last : null);

    return K50Section(
      title: '实时电池净功率 & 电压曲线',
      subtitle: '直接读取 EC RAM (0x0346 MBCT / 0x034A MBVT) · 正数=净充电，负数=净放电',
      trailing: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _LegendToggle(
            label: '净功率 (W)',
            color: hovered != null && hovered.netW >= 0 ? p.emerald : p.coral,
            active: true,
            onTap: null,
          ),
          _LegendToggle(
            label: '电压 (V)',
            color: p.cyan,
            active: _showVoltage,
            onTap: () => setState(() => _showVoltage = !_showVoltage),
          ),
          _LegendToggle(
            label: 'ACL1 限流',
            color: p.amber,
            active: _showAcl1,
            onTap: () => setState(() => _showAcl1 = !_showAcl1),
          ),
        ],
      ),
      child: Column(
        children: [
          if (hovered != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    Text(
                      _hoverIdx != null ? '悬停 ${hovered.ts}' : '最新 ${hovered.ts}',
                      style: AppTheme.mono(context, size: 11.5, color: p.textMuted),
                    ),
                    Text(
                      '净功率 ${hovered.netW >= 0 ? '+' : ''}${hovered.netW.toStringAsFixed(2)} W (${hovered.currentMa >= 0 ? '+' : ''}${hovered.currentMa} mA)',
                      style: AppTheme.mono(
                        context,
                        size: 11.8,
                        weight: FontWeight.w600,
                        color: hovered.netW >= 0 ? p.emerald : p.coral,
                      ),
                    ),
                    Text(
                      'Vbat ${hovered.voltageMv} mV',
                      style: AppTheme.mono(context, size: 11.8, color: p.cyan),
                    ),
                    Text(
                      'ACL1 ${hovered.acl1Ma} mA${hovered.acok ? ' · ACOK' : ''}',
                      style: AppTheme.mono(context, size: 11.8, color: p.amber),
                    ),
                  ],
                ),
              ),
            ),
          SizedBox(
            height: 210,
            width: double.infinity,
            child: data.length < 2
                ? Center(
                    child: Text(
                      '正在收集实时采样点…',
                      style: TextStyle(fontSize: 12.5, color: p.textMuted),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      const padL = 52.0;
                      const padR = 50.0;
                      final plotW = math.max(1.0, constraints.maxWidth - padL - padR);
                      return MouseRegion(
                        onExit: (_) => setState(() => _hoverIdx = null),
                        onHover: (evt) {
                          final rel = (evt.localPosition.dx - padL).clamp(0.0, plotW);
                          final idx = ((rel / plotW) * (data.length - 1)).round();
                          if (idx != _hoverIdx) setState(() => _hoverIdx = idx);
                        },
                        child: CustomPaint(
                          size: Size(constraints.maxWidth, 210),
                          painter: _ChartPainter(
                            samples: data,
                            hoverIdx: _hoverIdx,
                            showVoltage: _showVoltage,
                            showAcl1: _showAcl1,
                            palette: p,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _LegendToggle extends StatelessWidget {
  const _LegendToggle({
    required this.label,
    required this.color,
    required this.active,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
        decoration: BoxDecoration(
          color: active ? color.withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? color.withValues(alpha: 0.45) : p.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 3,
              decoration: BoxDecoration(
                color: active ? color : p.textMuted,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: active ? p.textPrimary : p.textMuted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.samples,
    required this.hoverIdx,
    required this.showVoltage,
    required this.showAcl1,
    required this.palette,
  });

  final List<HistoryPoint> samples;
  final int? hoverIdx;
  final bool showVoltage;
  final bool showAcl1;
  final AppPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    const padL = 52.0;
    const padR = 50.0;
    const padT = 12.0;
    const padB = 24.0;
    final rect = Rect.fromLTWH(padL, padT, size.width - padL - padR, size.height - padT - padB);
    if (rect.width <= 10 || rect.height <= 10) return;

    // Power range (always includes 0 if close, with neat padding)
    var minW = samples.map((s) => s.netW).reduce(math.min);
    var maxW = samples.map((s) => s.netW).reduce(math.max);
    if ((maxW - minW).abs() < 6) {
      minW -= 4;
      maxW += 4;
    } else {
      final span = maxW - minW;
      minW -= span * 0.15;
      maxW += span * 0.15;
    }
    if (minW < 0 && maxW < 2 && minW > -25) maxW = 4;
    if (maxW > 0 && minW > -2 && maxW < 25) minW = -4;

    // Voltage range
    var minV = samples.map((s) => s.voltageMv.toDouble()).reduce(math.min);
    var maxV = samples.map((s) => s.voltageMv.toDouble()).reduce(math.max);
    if (maxV - minV < 180) {
      final mid = (minV + maxV) / 2;
      minV = mid - 100;
      maxV = mid + 100;
    } else {
      final span = maxV - minV;
      minV -= span * 0.16;
      maxV += span * 0.16;
    }

    double xOf(int i) => rect.left + (i / (samples.length - 1)) * rect.width;
    double yOfW(double w) => rect.bottom - ((w - minW) / (maxW - minW)) * rect.height;
    double yOfV(double mv) => rect.bottom - ((mv - minV) / (maxV - minV)) * rect.height;
    double yOfA(int ma) => rect.bottom - (ma.clamp(0, 5000) / 5000.0) * (rect.height * 0.35);

    // Subtle background & grid
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(8)),
      Paint()..color = palette.surfaceElevated.withValues(alpha: 0.55),
    );
    final gridPaint = Paint()
      ..color = palette.border.withValues(alpha: 0.55)
      ..strokeWidth = 0.8;

    const rows = 4;
    for (var r = 0; r <= rows; r++) {
      final frac = r / rows;
      final y = rect.top + frac * rect.height;
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), gridPaint);

      final wVal = maxW - frac * (maxW - minW);
      _label(
        canvas,
        '${wVal >= 0 ? '+' : ''}${wVal.toStringAsFixed(0)}W',
        Offset(2, y - 7),
        padL - 8,
        TextAlign.right,
        palette.textMuted,
      );
      if (showVoltage) {
        final vVal = (maxV - frac * (maxV - minV)) / 1000.0;
        _label(
          canvas,
          '${vVal.toStringAsFixed(2)}V',
          Offset(rect.right + 6, y - 7),
          padR - 8,
          TextAlign.left,
          palette.cyan.withValues(alpha: 0.8),
        );
      }
    }

    // 0 W reference line if visible
    if (minW < 0 && maxW > 0) {
      final y0 = yOfW(0);
      canvas.drawLine(
        Offset(rect.left, y0),
        Offset(rect.right, y0),
        Paint()
          ..color = palette.textSecondary.withValues(alpha: 0.45)
          ..strokeWidth = 1.2,
      );
    }

    canvas.save();
    canvas.clipRect(rect);

    // ACL1 step trace at bottom band
    if (showAcl1) {
      final stepPath = Path();
      final fillPath = Path();
      for (var i = 0; i < samples.length; i++) {
        final x = xOf(i);
        final y = yOfA(samples[i].acok ? samples[i].acl1Ma : 0);
        if (i == 0) {
          stepPath.moveTo(x, y);
          fillPath.moveTo(x, rect.bottom);
          fillPath.lineTo(x, y);
        } else {
          final prevY = yOfA(samples[i - 1].acok ? samples[i - 1].acl1Ma : 0);
          stepPath.lineTo(x, prevY);
          stepPath.lineTo(x, y);
          fillPath.lineTo(x, prevY);
          fillPath.lineTo(x, y);
        }
      }
      fillPath.lineTo(rect.right, rect.bottom);
      fillPath.close();
      canvas.drawPath(fillPath, Paint()..color = palette.amber.withValues(alpha: 0.08));
      canvas.drawPath(
        stepPath,
        Paint()
          ..color = palette.amber.withValues(alpha: 0.6)
          ..strokeWidth = 1.3
          ..style = PaintingStyle.stroke,
      );
    }

    // Voltage trace
    if (showVoltage) {
      final vPath = Path();
      for (var i = 0; i < samples.length; i++) {
        final pt = Offset(xOf(i), yOfV(samples[i].voltageMv.toDouble()));
        if (i == 0) {
          vPath.moveTo(pt.dx, pt.dy);
        } else {
          vPath.lineTo(pt.dx, pt.dy);
        }
      }
      canvas.drawPath(
        vPath,
        Paint()
          ..color = palette.cyan.withValues(alpha: 0.82)
          ..strokeWidth = 1.6
          ..style = PaintingStyle.stroke,
      );
    }

    // Net power curve & soft fill
    final lastW = samples.last.netW;
    final pColor = lastW >= 0 ? palette.emerald : palette.coral;
    final pPath = Path();
    final pArea = Path();
    final baseY = (minW < 0 && maxW > 0) ? yOfW(0) : rect.bottom;
    for (var i = 0; i < samples.length; i++) {
      final pt = Offset(xOf(i), yOfW(samples[i].netW));
      if (i == 0) {
        pPath.moveTo(pt.dx, pt.dy);
        pArea.moveTo(pt.dx, baseY);
        pArea.lineTo(pt.dx, pt.dy);
      } else {
        pPath.lineTo(pt.dx, pt.dy);
        pArea.lineTo(pt.dx, pt.dy);
      }
    }
    pArea.lineTo(xOf(samples.length - 1), baseY);
    pArea.close();

    canvas.drawPath(
      pArea,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            pColor.withValues(alpha: 0.24),
            pColor.withValues(alpha: 0.02),
          ],
        ).createShader(rect),
    );
    canvas.drawPath(
      pPath,
      Paint()
        ..color = pColor
        ..strokeWidth = 2.3
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke,
    );

    // Hover crosshair
    if (hoverIdx != null && hoverIdx! >= 0 && hoverIdx! < samples.length) {
      final s = samples[hoverIdx!];
      final hx = xOf(hoverIdx!);
      canvas.drawLine(
        Offset(hx, rect.top),
        Offset(hx, rect.bottom),
        Paint()
          ..color = palette.textSecondary.withValues(alpha: 0.5)
          ..strokeWidth = 1.0,
      );
      canvas.drawCircle(Offset(hx, yOfW(s.netW)), 4.5, Paint()..color = pColor);
      if (showVoltage) {
        canvas.drawCircle(
          Offset(hx, yOfV(s.voltageMv.toDouble())),
          3.6,
          Paint()..color = palette.cyan,
        );
      }
    }
    canvas.restore();

    // Bottom time ticks
    final tickIndices = <int>{0, samples.length ~/ 2, samples.length - 1}.toList()..sort();
    for (final idx in tickIndices) {
      final tx = xOf(idx);
      final align = idx == 0
          ? TextAlign.left
          : (idx == samples.length - 1 ? TextAlign.right : TextAlign.center);
      final left = idx == 0
          ? tx
          : (idx == samples.length - 1 ? tx - 68 : tx - 34);
      _label(canvas, samples[idx].ts, Offset(left, rect.bottom + 6), 68, align, palette.textMuted);
    }
  }

  void _label(Canvas canvas, String text, Offset pos, double width, TextAlign align, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 10,
          color: color,
          fontFamily: 'Cascadia Mono',
          fontFamilyFallback: AppTheme.monoFontFallback,
        ),
      ),
      textAlign: align,
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(minWidth: width, maxWidth: width);
    tp.paint(canvas, pos);
  }

  @override
  bool shouldRepaint(covariant _ChartPainter old) => true;
}
