import 'package:flutter/material.dart';

import '../models/telemetry.dart';
import '../theme/app_theme.dart';
import '../utils/power_physics.dart';

class ControlsPanel extends StatelessWidget {
  const ControlsPanel({
    super.key,
    required this.snapshot,
    required this.eval,
    required this.busy,
    required this.isNarrow,
    required this.onSelectProfile,
    required this.onAdjustAcl1,
    required this.onAdjustVindpm,
    required this.onTapAcl1Value,
    required this.onTapVindpmValue,
    required this.onResetCap,
    required this.onAdjustAcokWait,
    required this.onRequestRevert,
  });

  final PowerStatusSnapshot snapshot;
  final PowerEvaluation eval;
  final bool busy;
  final bool isNarrow;
  final ValueChanged<ProfileOption> onSelectProfile;
  final ValueChanged<int> onAdjustAcl1;
  final ValueChanged<int> onAdjustVindpm;
  final VoidCallback onTapAcl1Value;
  final VoidCallback onTapVindpmValue;
  final VoidCallback onResetCap;
  final ValueChanged<double> onAdjustAcokWait;
  final VoidCallback onRequestRevert;

  @override
  Widget build(BuildContext context) {
    final left = _buildInputCard(context);
    final right = _buildProtectionCard(context);

    if (isNarrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          left,
          const SizedBox(height: 14),
          right,
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 56, child: left),
        const SizedBox(width: 14),
        Expanded(flex: 44, child: right),
      ],
    );
  }

  Widget _buildInputCard(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final cfg = snapshot.config;
    final profiles = snapshot.profiles;
    final curMa = eval.targetAcl1Ma;
    final curVinMv = eval.userVindpmMv;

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
                '输入档位与限流设定',
                style: AppTheme.ui(context, size: 14, weight: FontWeight.w700),
              ),
              const Spacer(),
              _metaPill(context, Icons.schedule_rounded, '改动立即生效 · 支持撤销', p.ink2),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 480 ? 3 : 2;
              const spacing = 8.0;
              final tileW = (constraints.maxWidth - spacing * (cols - 1)) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: profiles.map((prof) {
                  final selected = cfg.profile == prof.id;
                  return SizedBox(
                    width: tileW,
                    child: InkWell(
                      onTap: busy ? null : () => onSelectProfile(prof),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        decoration: BoxDecoration(
                          color: selected ? p.charger.withValues(alpha: 0.14) : p.surface2,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selected ? p.charger : p.border,
                            width: selected ? 1.4 : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    prof.title,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.ui(
                                      context,
                                      size: 12.5,
                                      weight: FontWeight.w700,
                                      color: p.ink,
                                    ),
                                  ),
                                ),
                                Text(
                                  '~${prof.estW.round()}W',
                                  style: AppTheme.mono(
                                    context,
                                    size: 10.8,
                                    weight: FontWeight.w700,
                                    color: selected ? p.charger : p.inkMuted,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${(prof.targetMa / 1000.0).toStringAsFixed(2)} A · 底线 ${(prof.vindpmMv / 1000.0).toStringAsFixed(1)} V',
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.mono(context, size: 10.6, color: p.ink2),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              prof.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.ui(context, size: 10.5, color: p.inkMuted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 14),
          Divider(height: 1, color: p.border),
          const SizedBox(height: 12),
          // Mirrored ACL1 Stepper
          _buildStepperRow(
            context,
            title: '目标输入电流上限 (ACL1)',
            timing: '立即平滑爬坡 (~1–2 秒)',
            subtitle: '控制芯片向充电头索取的最大电流，256 mA/步递增校验稳定。',
            valueText: '${(curMa / 1000.0).toStringAsFixed(2)} A',
            onMinus: busy || curMa <= kMinAcl1Ma
                ? null
                : () => onAdjustAcl1(encodeAcl1Ma(curMa - 64).clamp(kMinAcl1Ma, kHardMaxMa)),
            onPlus: busy || curMa >= kHardMaxMa
                ? null
                : () => onAdjustAcl1(encodeAcl1Ma(curMa + 64).clamp(kMinAcl1Ma, kHardMaxMa)),
            onTapValue: busy ? null : onTapAcl1Value,
          ),
          const SizedBox(height: 12),
          // Mirrored VINDPM Stepper
          _buildStepperRow(
            context,
            title: '掉压保护底线 (VINDPM)',
            timing: '立即写入芯片',
            extraBadge: eval.autoStepdownActive
                ? _inlineTag(
                    context,
                    '芯片已自降至 ${(eval.effectiveVindpmMv / 1000.0).toStringAsFixed(2)} V',
                    p.warn,
                  )
                : (eval.vindpmHoldVerified
                    ? _inlineTag(context, '轻载探测已确认稳压', p.good)
                    : null),
            subtitle: '口电压跌到此线时硬件自动限流防掉电；设在空载电压下方 1–2.5 V 最佳。',
            valueText: '${(curVinMv / 1000.0).toStringAsFixed(2)} V',
            onMinus: busy || curVinMv <= kMinVindpmMv + 100
                ? null
                : () => onAdjustVindpm(approxVindpmMv(curVinMv - kVindpmStepMv).clamp(kMinVindpmMv, kMaxVindpmMv)),
            onPlus: busy || curVinMv >= kMaxVindpmMv - 100
                ? null
                : () => onAdjustVindpm(approxVindpmMv(curVinMv + kVindpmStepMv).clamp(kMinVindpmMv, kMaxVindpmMv)),
            onTapValue: busy ? null : onTapVindpmValue,
          ),
        ],
      ),
    );
  }

  Widget _buildProtectionCard(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final cfg = snapshot.config;
    final hasFaultState = snapshot.tripped || snapshot.learnedCapMa != null;
    final statusColor = snapshot.tripped
        ? p.critical
        : (snapshot.learnedCapMa != null ? p.warn : p.ink2);
    final statusText = snapshot.tripped
        ? '已熔断'
        : (snapshot.learnedCapMa != null ? '已退让' : (cfg.enabled ? '守护中' : '已暂停'));

    final capDesc = snapshot.tripped
        ? '2 分钟内连续触发保护（${snapshot.tripReason.isEmpty ? "过流" : snapshot.tripReason}），清除后重新爬坡尝试。'
        : (snapshot.learnedCapMa != null
            ? '已记住安全上限 ${(snapshot.learnedCapMa! / 1000.0).toStringAsFixed(2)} A（拔线 30 秒后自动遗忘）。'
            : '当前无过流退让限制，拔线 30 秒会自动清空学习记忆。');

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
                '保护机制与安全回退',
                style: AppTheme.ui(context, size: 14, weight: FontWeight.w700),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: statusColor.withValues(alpha: 0.35)),
                ),
                child: Text(
                  statusText,
                  style: AppTheme.mono(context, size: 11, weight: FontWeight.w700, color: statusColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // 1. OCP memory / circuit breaker reset
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('过流记忆与熔断器', style: AppTheme.ui(context, size: 13, weight: FontWeight.w700)),
                        _timingBadge(context, '立即生效'),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(capDesc, style: AppTheme.ui(context, size: 11.8, color: p.ink2, height: 1.4)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: busy ? null : onResetCap,
                style: OutlinedButton.styleFrom(
                  backgroundColor: snapshot.tripped
                      ? p.critical
                      : (hasFaultState ? p.warn : p.surface2),
                  foregroundColor: snapshot.tripped
                      ? Colors.white
                      : (hasFaultState ? const Color(0xFF111317) : p.ink),
                  side: BorderSide(
                    color: snapshot.tripped
                        ? p.critical
                        : (hasFaultState ? p.warn : p.borderStrong),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
                child: Text(
                  snapshot.tripped ? '解除熔断重试' : '清除上限记忆',
                  style: const TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(height: 1, color: p.border),
          const SizedBox(height: 14),
          // 2. ACOK debounce wait stepper
          _buildStepperRow(
            context,
            title: '导通去抖等待时长',
            timing: '下次插拔生效',
            subtitle: '开启输入开关后芯片稳压确认约需 1.25 秒，此处设置最长等待上限。',
            valueText: '${cfg.acokWaitS.toStringAsFixed(1)} s',
            onMinus: busy || cfg.acokWaitS <= 1.0
                ? null
                : () => onAdjustAcokWait(((cfg.acokWaitS - 0.5) * 10).round() / 10.0),
            onPlus: busy || cfg.acokWaitS >= 8.0
                ? null
                : () => onAdjustAcokWait(((cfg.acokWaitS + 0.5) * 10).round() / 10.0),
            onTapValue: null,
          ),
          const SizedBox(height: 14),
          Divider(height: 1, color: p.border),
          const SizedBox(height: 14),
          // 3. Emergency Revert to stock EC
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('紧急恢复原厂 EC', style: AppTheme.ui(context, size: 13, weight: FontWeight.w700)),
                        _timingBadge(context, '立即断开并暂停'),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '立即关断补丁注入并还原 0.51 A 默认限流，避免任何异常持续干预。',
                      style: AppTheme.ui(context, size: 11.8, color: p.ink2, height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: busy ? null : onRequestRevert,
                style: OutlinedButton.styleFrom(
                  backgroundColor: p.critical.withValues(alpha: 0.12),
                  foregroundColor: p.critical,
                  side: BorderSide(color: p.critical.withValues(alpha: 0.5)),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
                child: const Text(
                  '恢复原厂',
                  style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStepperRow(
    BuildContext context, {
    required String title,
    required String timing,
    Widget? extraBadge,
    required String subtitle,
    required String valueText,
    required VoidCallback? onMinus,
    required VoidCallback? onPlus,
    required VoidCallback? onTapValue,
  }) {
    final p = AppTheme.paletteOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(title, style: AppTheme.ui(context, size: 13, weight: FontWeight.w700)),
                  _timingBadge(context, timing),
                  if (extraBadge != null) extraBadge,
                ],
              ),
              const SizedBox(height: 3),
              Text(subtitle, style: AppTheme.ui(context, size: 11.5, color: p.ink2, height: 1.38)),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _stepBtn(context, '−', onMinus),
            const SizedBox(width: 6),
            InkWell(
              onTap: onTapValue,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: 78,
                padding: const EdgeInsets.symmetric(vertical: 7),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: p.borderStrong),
                ),
                child: Text(
                  valueText,
                  style: AppTheme.mono(context, size: 12.5, weight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 6),
            _stepBtn(context, '+', onPlus),
          ],
        ),
      ],
    );
  }

  Widget _stepBtn(BuildContext context, String label, VoidCallback? onTap) {
    final p = AppTheme.paletteOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 32,
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: p.border),
        ),
        child: Text(
          label,
          style: AppTheme.mono(
            context,
            size: 14,
            weight: FontWeight.w700,
            color: onTap == null ? p.inkMuted.withValues(alpha: 0.4) : p.ink,
          ),
        ),
      ),
    );
  }

  Widget _timingBadge(BuildContext context, String text) {
    final p = AppTheme.paletteOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: p.surface3,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.schedule_rounded, size: 11, color: p.inkMuted),
          const SizedBox(width: 3),
          Text(text, style: AppTheme.ui(context, size: 10.6, color: p.ink2)),
        ],
      ),
    );
  }

  Widget _metaPill(BuildContext context, IconData icon, String text, Color color) {
    final p = AppTheme.paletteOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: p.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(text, style: AppTheme.ui(context, size: 11, color: color)),
        ],
      ),
    );
  }

  Widget _inlineTag(BuildContext context, String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        text,
        style: AppTheme.mono(context, size: 10.4, weight: FontWeight.w700, color: color),
      ),
    );
  }
}

/// Precision fine-tune dialog opened when tapping a V×I handle or value readout.
class PrecisionAdjustDialog extends StatefulWidget {
  const PrecisionAdjustDialog({
    super.key,
    required this.title,
    required this.subtitle,
    required this.timing,
    required this.initialValue,
    required this.min,
    required this.max,
    required this.step,
    required this.formatValue,
    required this.snapValue,
  });

  final String title;
  final String subtitle;
  final String timing;
  final double initialValue;
  final double min;
  final double max;
  final double step;
  final String Function(double) formatValue;
  final double Function(double) snapValue;

  @override
  State<PrecisionAdjustDialog> createState() => _PrecisionAdjustDialogState();
}

class _PrecisionAdjustDialogState extends State<PrecisionAdjustDialog> {
  late double _val;

  @override
  void initState() {
    super.initState();
    _val = widget.snapValue(widget.initialValue).clamp(widget.min, widget.max);
  }

  void _stepBy(int dir) {
    setState(() {
      _val = widget.snapValue((_val + dir * widget.step).clamp(widget.min, widget.max));
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    return Dialog(
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: p.borderStrong),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: AppTheme.ui(context, size: 15, weight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, size: 18, color: p.ink2),
                  ),
                ],
              ),
              Text(
                widget.subtitle,
                style: AppTheme.ui(context, size: 12, color: p.ink2),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _circleBtn(context, '−', _val <= widget.min ? null : () => _stepBy(-1)),
                  Text(
                    widget.formatValue(_val),
                    style: AppTheme.mono(context, size: 22, weight: FontWeight.w700),
                  ),
                  _circleBtn(context, '+', _val >= widget.max ? null : () => _stepBy(1)),
                ],
              ),
              const SizedBox(height: 10),
              Slider(
                value: _val.clamp(widget.min, widget.max),
                min: widget.min,
                max: widget.max,
                onChanged: (v) => setState(() => _val = widget.snapValue(v)),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(Icons.schedule_rounded, size: 13, color: p.inkMuted),
                  const SizedBox(width: 5),
                  Text(widget.timing, style: AppTheme.ui(context, size: 11.5, color: p.ink2)),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('取消', style: TextStyle(color: p.ink2)),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(_val),
                    style: FilledButton.styleFrom(
                      backgroundColor: p.chip,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Text('确定'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _circleBtn(BuildContext context, String label, VoidCallback? onTap) {
    final p = AppTheme.paletteOf(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: 34,
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: p.surface2,
          shape: BoxShape.circle,
          border: Border.all(color: p.borderStrong),
        ),
        child: Text(
          label,
          style: AppTheme.mono(
            context,
            size: 16,
            weight: FontWeight.w700,
            color: onTap == null ? p.inkMuted.withValues(alpha: 0.4) : p.ink,
          ),
        ),
      ),
    );
  }
}
