import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/telemetry.dart';
import '../theme/app_theme.dart';
import 'k50_section.dart';

/// Live schematic diagram of the FA507NV USB-C charging path (DA0NJSMBAD0).
class PowerFlowCard extends StatefulWidget {
  const PowerFlowCard({super.key, required this.snapshot});

  final PowerStatusSnapshot snapshot;

  @override
  State<PowerFlowCard> createState() => _PowerFlowCardState();
}

class _PowerFlowCardState extends State<PowerFlowCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))
      ..repeat();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final s = widget.snapshot;
    final flowing = s.pdinActive && s.gpd0 && s.acok && !s.barrelAc;
    final fakeCharging = s.pdinActive && !s.gpd0 && !s.barrelAc;

    final portSubtitle = s.barrelAc
        ? '圆口供电'
        : s.pdinActive
            ? ((s.portB & 0x40) != 0 ? 'PD / PPS' : 'QC / 5V')
            : '未插入';
    final gateSubtitle = s.gpd0 ? 'GPD0=1 导通' : (fakeCharging ? 'GPD0=0 切断' : 'GPD0=0 待机');
    final icSubtitle = s.acok ? '${s.icStateLabel}\n${s.acl1Ma} mA' : 'ACOK=0\n无输入';
    final batSubtitle = '${s.netW >= 0 ? '+' : ''}${s.netW.toStringAsFixed(1)} W\n${(s.voltageMv / 1000.0).toStringAsFixed(2)} V';

    final nodes = <_FlowNode>[
      _FlowNode(
        title: 'CN_TPC2',
        chip: 'IT8857 · ${s.ec['port_b_hex'] ?? '0x00'}',
        status: portSubtitle,
        color: s.barrelAc ? p.cyan : (s.pdinActive ? p.emerald : p.slate),
        active: s.pdinActive || s.barrelAc,
      ),
      _FlowNode(
        title: 'PDIN# 检测',
        chip: 'PU5701 ≥4.73V',
        status: s.pdinActive ? 'VBUS 在位' : '无 VBUS',
        color: s.pdinActive ? (fakeCharging ? p.amber : p.emerald) : p.slate,
        active: s.pdinActive,
      ),
      _FlowNode(
        title: '输入开关',
        chip: 'PU5702 + PQ5701',
        status: gateSubtitle,
        color: s.gpd0 ? p.emerald : (fakeCharging ? p.coral : p.slate),
        active: s.gpd0,
      ),
      _FlowNode(
        title: 'ISL9238C',
        chip: 'VINDPM ${(s.vindpmMvApprox / 1000.0).toStringAsFixed(2)}V',
        status: icSubtitle,
        color: s.acok ? (s.icStateBits == 1 ? p.emerald : p.cyan) : p.slate,
        active: s.acok,
      ),
      _FlowNode(
        title: 'VSYS / 电池',
        chip: s.percent != null ? 'SOC ${s.percent}%' : '${s.remMah} mAh',
        status: batSubtitle,
        color: s.netW >= 0.5 ? p.emerald : (s.netW <= -25 ? p.coral : p.amber),
        active: true,
      ),
    ];

    final segActive = <bool>[
      s.pdinActive,
      s.pdinActive && s.gpd0,
      flowing,
      flowing || s.barrelAc,
    ];
    final segCut = <bool>[
      false,
      fakeCharging,
      s.gpd0 && !s.acok,
      false,
    ];

    return K50Section(
      title: '硬件供电链路（DA0NJSMBAD0）',
      subtitle: '实时映射 IT5570 GPIO 与 SMBus4 寄存器 · 所有 OVP / OCP / ROLE_RESULT# 防倒灌互锁保持开启',
      trailing: StatusPill(
        label: s.barrelAc
            ? '圆口接管'
            : flowing
                ? '通路导通 · 约 ${s.estInputW.toStringAsFixed(1)}W 上限'
                : (fakeCharging ? '开关前假充电' : '未导通'),
        color: s.barrelAc ? p.cyan : (flowing ? p.emerald : (fakeCharging ? p.coral : p.slate)),
        compact: true,
      ),
      child: SizedBox(
        height: 112,
        child: AnimatedBuilder(
          animation: _anim,
          builder: (context, _) {
            return LayoutBuilder(
              builder: (context, constraints) {
                return CustomPaint(
                  size: Size(constraints.maxWidth, 112),
                  painter: _PowerFlowPainter(
                    nodes: nodes,
                    segActive: segActive,
                    segCut: segCut,
                    phase: _anim.value,
                    palette: p,
                    textColor: p.textPrimary,
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _FlowNode {
  const _FlowNode({
    required this.title,
    required this.chip,
    required this.status,
    required this.color,
    required this.active,
  });

  final String title;
  final String chip;
  final String status;
  final Color color;
  final bool active;
}

class _PowerFlowPainter extends CustomPainter {
  _PowerFlowPainter({
    required this.nodes,
    required this.segActive,
    required this.segCut,
    required this.phase,
    required this.palette,
    required this.textColor,
  });

  final List<_FlowNode> nodes;
  final List<bool> segActive;
  final List<bool> segCut;
  final double phase;
  final AppPalette palette;
  final Color textColor;

  @override
  void paint(Canvas canvas, Size size) {
    final count = nodes.length;
    const gap = 28.0;
    final nodeW = math.max(96.0, (size.width - gap * (count - 1)) / count);
    final totalW = nodeW * count + gap * (count - 1);
    final startX = (size.width - totalW) / 2;
    const nodeH = 92.0;
    final topY = (size.height - nodeH) / 2;
    final midY = topY + nodeH / 2;

    // Connectors
    for (var i = 0; i < count - 1; i++) {
      final x1 = startX + (i + 1) * nodeW + i * gap;
      final x2 = x1 + gap;
      final isAct = segActive[i];
      final isCut = segCut[i];
      final lineColor = isAct
          ? palette.emerald
          : (isCut ? palette.coral : palette.border);

      final paint = Paint()
        ..color = lineColor.withValues(alpha: isAct ? 0.85 : 0.7)
        ..strokeWidth = isAct ? 2.6 : 1.8
        ..style = PaintingStyle.stroke;

      canvas.drawLine(Offset(x1, midY), Offset(x2, midY), paint);

      if (isAct) {
        final px = x1 + ((phase + i * 0.18) % 1.0) * (x2 - x1);
        canvas.drawCircle(
          Offset(px, midY),
          3.4,
          Paint()..color = palette.emerald,
        );
      } else if (isCut) {
        final cx = (x1 + x2) / 2;
        final xPaint = Paint()
          ..color = palette.coral
          ..strokeWidth = 2.0;
        canvas.drawLine(Offset(cx - 4.5, midY - 4.5), Offset(cx + 4.5, midY + 4.5), xPaint);
        canvas.drawLine(Offset(cx + 4.5, midY - 4.5), Offset(cx - 4.5, midY + 4.5), xPaint);
      } else {
        // Small chevron
        final cx = x2 - 4;
        final path = Path()
          ..moveTo(cx - 4, midY - 3.5)
          ..lineTo(cx, midY)
          ..lineTo(cx - 4, midY + 3.5);
        canvas.drawPath(path, paint);
      }
    }

    // Nodes
    for (var i = 0; i < count; i++) {
      final n = nodes[i];
      final x = startX + i * (nodeW + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, topY, nodeW, nodeH),
        const Radius.circular(11),
      );
      final bgPaint = Paint()
        ..color = n.active
            ? n.color.withValues(alpha: 0.10)
            : palette.surfaceElevated;
      final borderPaint = Paint()
        ..color = n.active ? n.color.withValues(alpha: 0.65) : palette.border
        ..strokeWidth = n.active ? 1.4 : 1.0
        ..style = PaintingStyle.stroke;

      canvas.drawRRect(rect, bgPaint);
      canvas.drawRRect(rect, borderPaint);

      // Top accent bar
      final bar = RRect.fromRectAndRadius(
        Rect.fromLTWH(x + 12, topY + 6, nodeW - 24, 3),
        const Radius.circular(2),
      );
      canvas.drawRRect(bar, Paint()..color = n.color.withValues(alpha: n.active ? 0.9 : 0.28));

      _drawText(
        canvas,
        n.title,
        Rect.fromLTWH(x + 6, topY + 15, nodeW - 12, 18),
        TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: textColor,
          fontFamilyFallback: AppTheme.uiFontFallback,
        ),
      );
      _drawText(
        canvas,
        n.chip,
        Rect.fromLTWH(x + 6, topY + 33, nodeW - 12, 15),
        TextStyle(
          fontSize: 10,
          color: palette.textMuted,
          fontFamily: 'Cascadia Mono',
          fontFamilyFallback: AppTheme.monoFontFallback,
        ),
      );
      _drawText(
        canvas,
        n.status,
        Rect.fromLTWH(x + 6, topY + 51, nodeW - 12, 34),
        TextStyle(
          fontSize: 10.8,
          height: 1.25,
          fontWeight: FontWeight.w600,
          color: n.active ? n.color : palette.textMuted,
          fontFamily: 'Cascadia Mono',
          fontFamilyFallback: AppTheme.monoFontFallback,
        ),
        maxLines: 2,
      );
    }
  }

  void _drawText(Canvas canvas, String text, Rect box, TextStyle style, {int maxLines = 1}) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: maxLines,
      ellipsis: '…',
    )..layout(maxWidth: box.width);
    tp.paint(canvas, Offset(box.left + (box.width - tp.width) / 2, box.top));
  }

  @override
  bool shouldRepaint(covariant _PowerFlowPainter old) => true;
}
