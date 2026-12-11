import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/power_physics.dart';

class VxIWorkspaceCard extends StatefulWidget {
  const VxIWorkspaceCard({
    super.key,
    required this.eval,
    required this.isReview,
    required this.interactive,
    required this.onPreviewChanged,
    required this.onCommitAcl1,
    required this.onCommitVindpm,
    required this.onTapAcl1Handle,
    required this.onTapVindpmHandle,
  });

  final PowerEvaluation eval;
  final bool isReview;
  final bool interactive;
  final void Function(int? previewTargetMa, int? previewVindpmMv) onPreviewChanged;
  final void Function(int targetMa) onCommitAcl1;
  final void Function(int vindpmMv) onCommitVindpm;
  final VoidCallback onTapAcl1Handle;
  final VoidCallback onTapVindpmHandle;

  @override
  State<VxIWorkspaceCard> createState() => _VxIWorkspaceCardState();
}

class _VxIWorkspaceCardState extends State<VxIWorkspaceCard> {
  final GlobalKey _plotKey = GlobalKey();
  String? _dragging; // 'acl1' | 'vindpm'
  int? _dragStartMa;
  int? _dragMa;
  int? _dragStartMv;
  int? _dragMv;

  static const double _padL = 42;
  static const double _padR = 16;
  static const double _padT = 18;
  static const double _padB = 34;
  static const double _iMax = 4.5;

  _VxIGeom _geomFor(Size size, PowerEvaluation ev) {
    final vMin = 3.5;
    final maxInterest = math.max(
      12.5,
      math.max(ev.vbusOpenV + 1.8, ev.userVindpmMv / 1000.0 + 1.5),
    );
    final vMax = math.min(21.5, maxInterest.ceilToDouble());
    return _VxIGeom(
      size: size,
      l: _padL,
      r: size.width - _padR,
      t: _padT,
      b: size.height - _padB,
      iMax: _iMax,
      vMin: vMin,
      vMax: vMax,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final ev = widget.eval;
    final canDrag = widget.interactive &&
        !widget.isReview &&
        ev.adapterKind != 'none' &&
        ev.adapterKind != 'barrel';

    final footerColor = ev.vxiFooterTone == 'critical'
        ? p.critical
        : (ev.vxiFooterTone == 'warn' ? p.warn : p.chip);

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
                '压降与掉压保护工作区',
                style: AppTheme.ui(context, size: 14, weight: FontWeight.w700),
              ),
              const Spacer(),
              _legendDot(context, p.charger, '实际工作点'),
              const SizedBox(width: 10),
              _legendBox(context, ev.vindpmChoked ? p.critical : p.warn, '触底限流区'),
            ],
          ),
          const SizedBox(height: 8),
          AspectRatio(
            aspectRatio: 460 / 208,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(constraints.maxWidth, constraints.maxHeight);
                final g = _geomFor(size, ev);

                final aclX = g.xOf((_dragMa ?? ev.targetAcl1Ma) / 1000.0);
                final aclY = g.t + 2;
                final vinX = g.r - 2;
                final vinY = g.yOf((_dragMv ?? ev.userVindpmMv) / 1000.0);

                return Stack(
                  key: _plotKey,
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _VxIPainter(
                          eval: ev,
                          geom: g,
                          palette: p,
                          dragging: _dragging,
                          isReview: widget.isReview,
                          isDark: Theme.of(context).brightness == Brightness.dark,
                        ),
                      ),
                    ),
                    // Top handle: Target ACL1 (tap = popover, horizontal drag = live adjust & commit)
                    if (canDrag)
                      Positioned(
                        left: aclX - 18,
                        top: aclY - 18,
                        width: 36,
                        height: 36,
                        child: MouseRegion(
                          cursor: _dragging == 'acl1'
                              ? SystemMouseCursors.grabbing
                              : SystemMouseCursors.grab,
                          child: GestureDetector(
                            key: const Key('vxi_handle_acl1'),
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.onTapAcl1Handle,
                            onHorizontalDragStart: (_) {
                              setState(() {
                                _dragging = 'acl1';
                                _dragStartMa = ev.targetAcl1Ma;
                                _dragMa = ev.targetAcl1Ma;
                              });
                              widget.onPreviewChanged(_dragMa, null);
                            },
                            onHorizontalDragUpdate: (d) {
                              final box = _plotKey.currentContext?.findRenderObject() as RenderBox?;
                              if (box == null) return;
                              final local = box.globalToLocal(d.globalPosition);
                              final a = g.aAt(local.dx);
                              final encoded = encodeAcl1Ma(a * 1000).clamp(kMinAcl1Ma, kHardMaxMa);
                              if (encoded != _dragMa) {
                                setState(() => _dragMa = encoded);
                                widget.onPreviewChanged(encoded, null);
                              }
                            },
                            onHorizontalDragEnd: (_) {
                              final commit = _dragMa;
                              final start = _dragStartMa;
                              setState(() {
                                _dragging = null;
                                _dragStartMa = null;
                                _dragMa = null;
                              });
                              widget.onPreviewChanged(null, null);
                              if (commit != null && commit != start) {
                                widget.onCommitAcl1(commit);
                              }
                            },
                            onHorizontalDragCancel: () {
                              setState(() {
                                _dragging = null;
                                _dragStartMa = null;
                                _dragMa = null;
                              });
                              widget.onPreviewChanged(null, null);
                            },
                          ),
                        ),
                      ),
                    // Right handle: VINDPM floor (tap = popover, vertical drag = live adjust & commit)
                    if (canDrag)
                      Positioned(
                        left: vinX - 18,
                        top: vinY - 18,
                        width: 36,
                        height: 36,
                        child: MouseRegion(
                          cursor: _dragging == 'vindpm'
                              ? SystemMouseCursors.grabbing
                              : SystemMouseCursors.grab,
                          child: GestureDetector(
                            key: const Key('vxi_handle_vindpm'),
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.onTapVindpmHandle,
                            onVerticalDragStart: (_) {
                              setState(() {
                                _dragging = 'vindpm';
                                _dragStartMv = ev.userVindpmMv;
                                _dragMv = ev.userVindpmMv;
                              });
                              widget.onPreviewChanged(null, _dragMv);
                            },
                            onVerticalDragUpdate: (d) {
                              final box = _plotKey.currentContext?.findRenderObject() as RenderBox?;
                              if (box == null) return;
                              final local = box.globalToLocal(d.globalPosition);
                              final v = g.vAt(local.dy);
                              final stepped = approxVindpmMv(v * 1000).clamp(kMinVindpmMv, kMaxVindpmMv);
                              if (stepped != _dragMv) {
                                setState(() => _dragMv = stepped);
                                widget.onPreviewChanged(null, stepped);
                              }
                            },
                            onVerticalDragEnd: (_) {
                              final commit = _dragMv;
                              final start = _dragStartMv;
                              setState(() {
                                _dragging = null;
                                _dragStartMv = null;
                                _dragMv = null;
                              });
                              widget.onPreviewChanged(null, null);
                              if (commit != null && commit != start) {
                                widget.onCommitVindpm(commit);
                              }
                            },
                            onVerticalDragCancel: () {
                              setState(() {
                                _dragging = null;
                                _dragStartMv = null;
                                _dragMv = null;
                              });
                              widget.onPreviewChanged(null, null);
                            },
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              color: footerColor.withValues(alpha: ev.vxiFooterTone == 'info' ? 0.08 : 0.13),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: footerColor.withValues(alpha: ev.vxiFooterTone == 'info' ? 0.22 : 0.45),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  ev.vxiFooterTone == 'critical'
                      ? Icons.cancel_outlined
                      : (ev.vxiFooterTone == 'warn'
                          ? Icons.warning_amber_rounded
                          : Icons.info_outline_rounded),
                  size: 15,
                  color: footerColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    ev.vxiFooterText,
                    style: AppTheme.ui(
                      context,
                      size: 11.6,
                      color: ev.vxiFooterTone == 'info' ? p.ink2 : footerColor,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _legendDot(BuildContext context, Color color, String label) {
    final p = AppTheme.paletteOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: AppTheme.ui(context, size: 11, color: p.inkMuted)),
      ],
    );
  }

  Widget _legendBox(BuildContext context, Color color, String label) {
    final p = AppTheme.paletteOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.28),
            borderRadius: BorderRadius.circular(2),
            border: Border.all(color: color, width: 1),
          ),
        ),
        const SizedBox(width: 4),
        Text(label, style: AppTheme.ui(context, size: 11, color: p.inkMuted)),
      ],
    );
  }
}

class _VxIGeom {
  const _VxIGeom({
    required this.size,
    required this.l,
    required this.r,
    required this.t,
    required this.b,
    required this.iMax,
    required this.vMin,
    required this.vMax,
  });

  final Size size;
  final double l;
  final double r;
  final double t;
  final double b;
  final double iMax;
  final double vMin;
  final double vMax;

  double xOf(double a) => l + (a.clamp(0.0, iMax) / iMax) * (r - l);
  double yOf(double v) => t + ((vMax - v.clamp(vMin, vMax)) / (vMax - vMin)) * (b - t);

  double aAt(double px) => (((px - l) / (r - l)) * iMax).clamp(0.512, iMax);
  double vAt(double py) => (vMax - ((py - t) / (b - t)) * (vMax - vMin)).clamp(4.096, vMax - 0.4);
}

class _VxIPainter extends CustomPainter {
  _VxIPainter({
    required this.eval,
    required this.geom,
    required this.palette,
    required this.dragging,
    required this.isReview,
    required this.isDark,
  });

  final PowerEvaluation eval;
  final _VxIGeom geom;
  final AppPalette palette;
  final String? dragging;
  final bool isReview;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final g = geom;
    final plotRect = Rect.fromLTRB(g.l, g.t, g.r, g.b);

    // Subtle plot background
    canvas.drawRRect(
      RRect.fromRectAndRadius(plotRect, const Radius.circular(6)),
      Paint()..color = palette.surface2.withValues(alpha: isDark ? 0.55 : 0.75),
    );

    // Grid lines (Y: voltages, X: 0..4A)
    final gridPaint = Paint()
      ..color = palette.border.withValues(alpha: 0.65)
      ..strokeWidth = 0.8;

    final yTicks = g.vMax <= 14.0
        ? const [5.0, 7.5, 9.0, 11.0, 13.0]
        : const [5.0, 9.0, 12.0, 16.0, 20.0];
    for (final v in yTicks) {
      if (v < g.vMin || v > g.vMax) continue;
      final y = g.yOf(v);
      canvas.drawLine(Offset(g.l, y), Offset(g.r, y), gridPaint);
      final label = v == v.roundToDouble() ? '${v.toInt()}V' : v.toStringAsFixed(1);
      _drawText(
        canvas,
        label,
        Offset(g.l - 6, y),
        size: 10,
        color: palette.inkMuted,
        mono: true,
        alignRight: true,
      );
    }

    for (int a = 0; a <= 4; a++) {
      final x = g.xOf(a.toDouble());
      canvas.drawLine(Offset(x, g.t), Offset(x, g.b), gridPaint);
      _drawText(
        canvas,
        a == 4 ? '4 A' : '$a',
        Offset(x, g.b + 10),
        size: 10,
        color: palette.inkMuted,
        mono: true,
        center: true,
      );
    }

    _drawText(
      canvas,
      '输入电流 (A) · 轻点手柄精调 / 拖拽直调',
      Offset(g.r, g.b + 24),
      size: 9.6,
      color: palette.inkMuted,
      alignRight: true,
    );

    if (eval.adapterKind == 'none') {
      _drawText(
        canvas,
        '未接入 USB-C 电源，接入后自动绘制压降曲线与 VINDPM 保护区',
        plotRect.center,
        size: 12,
        color: palette.inkMuted,
        center: true,
      );
      return;
    }

    // 1. Hatched VINDPM clamping zone below effective VINDPM
    final effVinV = eval.effectiveVindpmMv / 1000.0;
    final userVinV = eval.userVindpmMv / 1000.0;
    final yEffVin = g.yOf(effVinV);
    final yUserVin = g.yOf(userVinV);
    final zoneColor = eval.vindpmChoked ? palette.critical : palette.warn;
    final zoneRect = Rect.fromLTRB(g.l, yEffVin, g.r, g.b);

    canvas.save();
    canvas.clipRect(zoneRect);
    canvas.drawRect(zoneRect, Paint()..color = zoneColor.withValues(alpha: isDark ? 0.14 : 0.11));
    final hatchPaint = Paint()
      ..color = zoneColor.withValues(alpha: isDark ? 0.25 : 0.22)
      ..strokeWidth = 1.0;
    const step = 9.0;
    for (double x = zoneRect.left - zoneRect.height; x < zoneRect.right + zoneRect.height; x += step) {
      canvas.drawLine(
        Offset(x, zoneRect.bottom),
        Offset(x + zoneRect.height, zoneRect.top),
        hatchPaint,
      );
    }
    canvas.restore();

    // Zone caption near bottom-left
    if (g.b - yEffVin >= 18) {
      _drawText(
        canvas,
        '触底限流区（电压落入此区会被硬件压低电流）',
        Offset(g.l + 8, g.b - 10),
        size: 9.6,
        weight: FontWeight.w600,
        color: zoneColor,
      );
    }

    // 2. Adapter load droop curve
    final curvePath = Path();
    const steps = 48;
    for (int k = 0; k <= steps; k++) {
      final a = (k / steps) * g.iMax;
      final v = adapterVbusAt(a, v0: eval.vbusOpenV, rPathOhm: eval.rPathOhm, ratedW: eval.ratedW);
      final pt = Offset(g.xOf(a), g.yOf(v));
      if (k == 0) {
        curvePath.moveTo(pt.dx, pt.dy);
      } else {
        curvePath.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      curvePath,
      Paint()
        ..color = palette.charger
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );

    // Curve label near top-left
    final curveLabelY = (g.yOf(eval.vbusOpenV) - 12).clamp(g.t + 10, g.b - 30);
    _drawText(
      canvas,
      '空载 ${eval.vbusOpenV.toStringAsFixed(1)} V · 带载压降曲线',
      Offset(g.l + 8, curveLabelY),
      size: 10.2,
      weight: FontWeight.w600,
      color: palette.charger,
    );

    // 3. Optional PDO 90% vertical line & Learned OCP cap line
    if (eval.pdoCapMa != null && eval.pdoCapMa! < kHardMaxMa) {
      final xPdo = g.xOf(eval.pdoCapMa! / 1000.0);
      _drawDashedLine(
        canvas,
        Offset(xPdo, g.t),
        Offset(xPdo, g.b),
        palette.chip.withValues(alpha: 0.7),
        1.2,
      );
      _drawText(
        canvas,
        '协议 90% (${(eval.pdoCapMa! / 1000.0).toStringAsFixed(2)}A)',
        Offset(xPdo - 4, g.b - 24),
        size: 9.2,
        color: palette.chip,
        mono: true,
        alignRight: true,
      );
    }

    if (eval.learnedCapMa != null) {
      final xCap = g.xOf(eval.learnedCapMa! / 1000.0);
      canvas.drawLine(
        Offset(xCap, g.t),
        Offset(xCap, g.b),
        Paint()
          ..color = palette.warn
          ..strokeWidth = 1.6,
      );
      _drawPillTag(
        canvas,
        Offset((xCap - 42).clamp(g.l + 4, g.r - 110), g.t + 4),
        '过流记忆 ${(eval.learnedCapMa! / 1000.0).toStringAsFixed(2)}A',
        fill: palette.warn,
        fg: const Color(0xFF111317),
      );
    }

    // 4. Target ACL1 vertical dashed line + top handle + label pill
    final xAcl = g.xOf(eval.targetAcl1Ma / 1000.0);
    _drawDashedLine(
      canvas,
      Offset(xAcl, g.t),
      Offset(xAcl, g.b),
      palette.ink.withValues(alpha: isReview ? 0.35 : 0.72),
      1.3,
    );

    // 5. Effective VINDPM line (solid green if auto-stepped down, else dashed amber/red)
    if (eval.autoStepdownActive) {
      // User VINDPM dashed line
      _drawDashedLine(canvas, Offset(g.l, yUserVin), Offset(g.r, yUserVin), palette.warn, 1.5);
      // Effective auto-stepped solid green line
      canvas.drawLine(
        Offset(g.l, yEffVin),
        Offset(g.r, yEffVin),
        Paint()
          ..color = palette.good
          ..strokeWidth = 1.8,
      );
      _drawPillTag(
        canvas,
        Offset(g.l + 6, (yEffVin - 24).clamp(g.t + 22, g.b - 26)),
        '芯片自动降档 → ${effVinV.toStringAsFixed(2)} V',
        fill: palette.surface,
        border: palette.good,
        fg: palette.good,
      );
    } else {
      _drawDashedLine(
        canvas,
        Offset(g.l, yUserVin),
        Offset(g.r, yUserVin),
        zoneColor,
        1.7,
      );
    }

    // User VINDPM pill above right side of VINDPM line
    final vinPillText = 'VINDPM 底线 ${userVinV.toStringAsFixed(2)} V';
    _drawPillTag(
      canvas,
      Offset(g.r - 134, (yUserVin - 24).clamp(g.t + 22, g.b - 28)),
      vinPillText,
      fill: palette.surface,
      border: zoneColor,
      fg: palette.ink,
    );

    // Target ACL1 pill near top handle
    final aclPillText = '目标限流 ${(eval.targetAcl1Ma / 1000.0).toStringAsFixed(2)} A';
    final aclPillX = (xAcl + 12 < g.r - 118) ? xAcl + 12 : (xAcl - 122).clamp(g.l + 4, g.r - 118);
    _drawPillTag(
      canvas,
      Offset(aclPillX, g.t - 6),
      aclPillText,
      fill: palette.surface,
      border: palette.ink.withValues(alpha: 0.65),
      fg: palette.ink,
    );

    // 6. Live operating point dot + badge
    if (eval.pathActive) {
      final opX = g.xOf(eval.actualInputMa / 1000.0);
      final opY = g.yOf(eval.vbusActualV);
      final opColor = eval.vindpmChoked ? palette.critical : palette.charger;

      if (eval.vindpmChoked) {
        // Show red pullback line from target ACL1 to choked current
        canvas.drawLine(
          Offset(xAcl, opY),
          Offset(opX + 7, opY),
          Paint()
            ..color = palette.critical
            ..strokeWidth = 2.0,
        );
      }

      canvas.drawCircle(Offset(opX, opY), 6.2, Paint()..color = palette.surface);
      canvas.drawCircle(Offset(opX, opY), 4.6, Paint()..color = opColor);

      final opText = eval.vindpmChoked
          ? '被压至 ${(eval.actualInputMa / 1000.0).toStringAsFixed(2)}A · ${eval.adapterRawW.toStringAsFixed(1)}W'
          : '${(eval.actualInputMa / 1000.0).toStringAsFixed(2)} A · ${eval.vbusExact ? "" : "~"}${eval.vbusActualV.toStringAsFixed(1)} V';
      final badgeX = (opX + 10 < g.r - 120) ? opX + 10 : (opX - 124).clamp(g.l + 6, g.r - 120);
      final badgeY = (opY - 24).clamp(g.t + 18, g.b - 26);
      _drawPillTag(
        canvas,
        Offset(badgeX, badgeY),
        opText,
        fill: eval.vindpmChoked ? palette.critical : palette.surface,
        border: eval.vindpmChoked ? palette.critical : palette.charger,
        fg: eval.vindpmChoked ? Colors.white : palette.ink,
      );
    }

    // 7. Interactive circular handles (hidden in review mode)
    if (!isReview && eval.adapterKind != 'barrel') {
      _drawHandle(canvas, Offset(xAcl, g.t + 2), palette.ink, active: dragging == 'acl1');
      _drawHandle(canvas, Offset(g.r - 2, yUserVin), zoneColor, active: dragging == 'vindpm');
    }
  }

  void _drawHandle(Canvas canvas, Offset center, Color color, {required bool active}) {
    if (active) {
      canvas.drawCircle(center, 11.5, Paint()..color = color.withValues(alpha: 0.25));
    }
    canvas.drawCircle(center, active ? 7.2 : 5.8, Paint()..color = palette.surface);
    canvas.drawCircle(
      center,
      active ? 7.2 : 5.8,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );
  }

  void _drawDashedLine(Canvas canvas, Offset p1, Offset p2, Color color, double width) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = width;
    final total = (p2 - p1).distance;
    if (total <= 0) return;
    final dir = (p2 - p1) / total;
    double d = 0;
    while (d < total) {
      final end = math.min(total, d + 4.5);
      canvas.drawLine(p1 + dir * d, p1 + dir * end, paint);
      d += 8.0;
    }
  }

  void _drawPillTag(
    Canvas canvas,
    Offset topLeft,
    String text, {
    required Color fill,
    Color? border,
    required Color fg,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'Cascadia Mono',
          fontFamilyFallback: AppTheme.monoFontFallback,
          fontSize: 9.8,
          fontWeight: FontWeight.w700,
          color: fg,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final rect = Rect.fromLTWH(topLeft.dx, topLeft.dy, tp.width + 12, 19);
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(9.5));
    canvas.drawRRect(rr, Paint()..color = fill);
    if (border != null) {
      canvas.drawRRect(
        rr,
        Paint()
          ..color = border
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1,
      );
    }
    tp.paint(canvas, Offset(rect.left + 6, rect.top + (19 - tp.height) / 2));
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset pos, {
    required double size,
    FontWeight weight = FontWeight.w500,
    required Color color,
    bool mono = false,
    bool center = false,
    bool alignRight = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: mono ? 'Cascadia Mono' : 'Segoe UI',
          fontFamilyFallback: mono ? AppTheme.monoFontFallback : AppTheme.uiFontFallback,
          fontSize: size,
          fontWeight: weight,
          color: color,
          fontFeatures: mono ? const [FontFeature.tabularFigures()] : null,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    double dx = pos.dx;
    if (center) {
      dx -= tp.width / 2;
    } else if (alignRight) {
      dx -= tp.width;
    }
    tp.paint(canvas, Offset(dx, pos.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _VxIPainter old) =>
      old.eval != eval || old.dragging != dragging || old.isReview != isReview || old.isDark != isDark;
}
