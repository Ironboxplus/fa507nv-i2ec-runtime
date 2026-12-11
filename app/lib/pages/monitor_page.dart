import 'package:flutter/material.dart';

import '../models/telemetry.dart';
import '../theme/app_theme.dart';
import '../widgets/k50_section.dart';
import '../widgets/power_flow_card.dart';
import '../widgets/telemetry_chart.dart';

class MonitorPage extends StatefulWidget {
  const MonitorPage({
    super.key,
    required this.snapshot,
    required this.history,
    required this.serviceInfo,
    required this.connected,
    required this.busy,
    required this.onToggleEnabled,
    required this.onSelectProfile,
    required this.onApplyCustom,
    required this.onEmergencyRevert,
    required this.onResetCap,
    required this.onSelectMockScenario,
    required this.onServiceAction,
    required this.onLaunchMock,
  });

  final PowerStatusSnapshot snapshot;
  final List<HistoryPoint> history;
  final WindowsServiceInfo serviceInfo;
  final bool connected;
  final bool busy;
  final ValueChanged<bool> onToggleEnabled;
  final ValueChanged<String> onSelectProfile;
  final void Function(int targetMa, int vindpmMv) onApplyCustom;
  final VoidCallback onEmergencyRevert;
  final VoidCallback onResetCap;
  final ValueChanged<String> onSelectMockScenario;
  final ValueChanged<String> onServiceAction;
  final VoidCallback onLaunchMock;

  @override
  State<MonitorPage> createState() => _MonitorPageState();
}

class _MonitorPageState extends State<MonitorPage> {
  double _sliderMa = 1800;
  double _sliderVindpm = 4440;
  bool _dirty = false;
  int _lastSyncedMa = -1;
  int _lastSyncedV = -1;

  @override
  void initState() {
    super.initState();
    _syncFromSnapshot(force: true);
  }

  @override
  void didUpdateWidget(covariant MonitorPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncFromSnapshot(force: false);
  }

  void _syncFromSnapshot({required bool force}) {
    final cfg = widget.snapshot.config;
    if (force || (!_dirty && (cfg.targetMa != _lastSyncedMa || cfg.vindpmMv != _lastSyncedV))) {
      _sliderMa = cfg.targetMa.clamp(512, 4500).toDouble();
      _sliderVindpm = cfg.vindpmMv.clamp(4096, 18432).toDouble();
      _lastSyncedMa = cfg.targetMa;
      _lastSyncedV = cfg.vindpmMv;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final s = widget.snapshot;
    final toneColor = p.forTone(s.classification.tone);
    final controlsEnabled = widget.connected && !widget.busy;

    final netStr = '${s.netW >= 0 ? '+' : ''}${s.netW.toStringAsFixed(2)} W';
    final curStr = '${s.currentMa >= 0 ? '+' : ''}${s.currentMa} mA';
    final netColor = s.netW >= 0.5 ? p.emerald : (s.netW <= -25 ? p.coral : p.amber);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.connected) ...[
            _OfflineBanner(
              serviceInfo: widget.serviceInfo,
              busy: widget.busy,
              onServiceAction: widget.onServiceAction,
              onLaunchMock: widget.onLaunchMock,
            ),
            const SizedBox(height: 14),
          ],
          if (widget.connected && s.isMock) ...[
            _MockScenarioBar(
              current: s.mockScenario ?? 'qc_5v',
              onPick: widget.onSelectMockScenario,
            ),
            const SizedBox(height: 14),
          ],
          // Hero banner
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: toneColor.withValues(alpha: 0.55), width: 1.2),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  toneColor.withValues(alpha: 0.12),
                  p.surface,
                ],
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: toneColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: toneColor.withValues(alpha: 0.45)),
                  ),
                  child: Icon(
                    s.acok && s.gpd0
                        ? Icons.bolt_rounded
                        : (s.pdinActive && !s.gpd0
                            ? Icons.warning_amber_rounded
                            : Icons.battery_std_rounded),
                    color: toneColor,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            s.classification.label,
                            style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                          StatusPill(
                            label: s.config.enabled ? '热补丁已启用' : '已暂停（原厂行为）',
                            color: s.config.enabled ? p.emerald : p.slate,
                            compact: true,
                          ),
                          if (s.learnedCapMa != null)
                            StatusPill(
                              label: '掉压上限 ${s.learnedCapMa} mA',
                              color: p.amber,
                              compact: true,
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        s.classification.detail,
                        style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '热补丁开关',
                          style: TextStyle(fontSize: 12, color: p.textSecondary, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(width: 8),
                        Switch(
                          value: s.config.enabled,
                          onChanged: controlsEnabled ? widget.onToggleEnabled : null,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    TextButton.icon(
                      onPressed: controlsEnabled ? widget.onEmergencyRevert : null,
                      style: TextButton.styleFrom(
                        foregroundColor: p.coral,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.restore_rounded, size: 15),
                      label: const Text('一键恢复原厂', style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // 4 KPI Cards
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 760;
              final cards = [
                KpiCard(
                  title: '电池净功率（带符号）',
                  value: netStr,
                  subtext: '$curStr · ${s.netW >= 0 ? '净充电' : '净放电'}',
                  accent: netColor,
                  icon: Icons.speed_rounded,
                ),
                KpiCard(
                  title: '电池电压 / 剩余容量',
                  value: '${(s.voltageMv / 1000.0).toStringAsFixed(3)} V',
                  subtext: '${s.remMah}${s.fullMah != null ? ' / ${s.fullMah}' : ''} mAh${s.percent != null ? ' (${s.percent}%)' : ''}',
                  accent: p.cyan,
                  icon: Icons.battery_charging_full_rounded,
                ),
                KpiCard(
                  title: '输入限流 ACL1 (0x3F)',
                  value: '${s.acl1Ma} mA',
                  subtext: '目标 ${s.config.targetMa} mA · VINDPM ${s.vindpmMvApprox} mV',
                  accent: s.acok ? p.emerald : p.slate,
                  icon: Icons.tune_rounded,
                ),
                KpiCard(
                  title: 'ISL9238C 状态 / 充电电流',
                  value: s.icStateLabel,
                  subtext: '0x14 限流 ${s.chgCurMa} mA · ${s.acok ? 'ACOK=1' : 'ACOK=0'}',
                  accent: s.acok ? (s.icStateBits == 1 ? p.emerald : p.cyan) : p.coral,
                  icon: Icons.memory_rounded,
                ),
              ];
              if (narrow) {
                return Column(
                  children: [
                    Row(children: [Expanded(child: cards[0]), const SizedBox(width: 12), Expanded(child: cards[1])]),
                    const SizedBox(height: 12),
                    Row(children: [Expanded(child: cards[2]), const SizedBox(width: 12), Expanded(child: cards[3])]),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: cards[0]),
                  const SizedBox(width: 12),
                  Expanded(child: cards[1]),
                  const SizedBox(width: 12),
                  Expanded(child: cards[2]),
                  const SizedBox(width: 12),
                  Expanded(child: cards[3]),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          // Hardware power path diagram
          PowerFlowCard(snapshot: s),
          const SizedBox(height: 14),
          // Real-time oscilloscope chart
          TelemetryChartCard(samples: widget.history),
          const SizedBox(height: 14),
          // Profile & Live Limit Controls
          K50Section(
            title: '输入档位与实时限流调节',
            subtitle: '切换档位或点击应用时原地平滑爬坡（每步 256 mA 校验 ACOK），不会断开 GPD0',
            trailing: (s.learnedCapMa != null || s.tripped)
                ? OutlinedButton.icon(
                    onPressed: controlsEnabled ? widget.onResetCap : null,
                    icon: const Icon(Icons.refresh_rounded, size: 15),
                    label: Text(
                      s.learnedCapMa != null ? '重置上限 (${s.learnedCapMa}mA)' : '解除熔断重试',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  )
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final itemW = ((constraints.maxWidth - 50) / 6).clamp(155.0, 260.0);
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final prof in s.profiles)
                          SizedBox(
                            width: itemW,
                            child: _ProfileCard(
                              profile: prof,
                              selected: s.config.profile == prof.id,
                              enabled: controlsEnabled,
                              onTap: () {
                                setState(() => _dirty = false);
                                widget.onSelectProfile(prof.id);
                              },
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: p.surfaceElevated,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: p.border),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          SizedBox(
                            width: 128,
                            child: Text('自定义 ACL1 上限', style: TextStyle(fontSize: 12.2, color: p.textSecondary)),
                          ),
                          Expanded(
                            child: Slider(
                              value: _sliderMa,
                              min: 512,
                              max: 4500,
                              divisions: 62,
                              onChanged: controlsEnabled
                                  ? (v) => setState(() {
                                        _sliderMa = (v / 64).round() * 64.0;
                                        if (_sliderMa > 4500) _sliderMa = 4500;
                                        _dirty = true;
                                      })
                                  : null,
                            ),
                          ),
                          SizedBox(
                            width: 82,
                            child: Text(
                              '${_sliderMa.round()} mA',
                              textAlign: TextAlign.right,
                              style: AppTheme.mono(context, size: 12.5, weight: FontWeight.w700, color: p.cyan),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          SizedBox(
                            width: 128,
                            child: Text('VINDPM 掉压保护', style: TextStyle(fontSize: 12.2, color: p.textSecondary)),
                          ),
                          Expanded(
                            child: Slider(
                              value: _sliderVindpm.clamp(4096, 18432),
                              min: 4096,
                              max: 18432,
                              divisions: 42,
                              onChanged: controlsEnabled
                                  ? (v) => setState(() {
                                        _sliderVindpm = (v / 341.33).round() * 341.33;
                                        _sliderVindpm = _sliderVindpm.clamp(4096, 18432);
                                        _dirty = true;
                                      })
                                  : null,
                            ),
                          ),
                          SizedBox(
                            width: 82,
                            child: Text(
                              '${_sliderVindpm.round()} mV',
                              textAlign: TextAlign.right,
                              style: AppTheme.mono(context, size: 12.5, weight: FontWeight.w700, color: p.amber),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '硬上限 4500 mA（PR3049 20mΩ，低于原厂 100W 档 4648 mA）；VINDPM 建议设在标称电压下方 0.5–1.5V。',
                              style: TextStyle(fontSize: 11, color: p.textMuted),
                            ),
                          ),
                          const SizedBox(width: 12),
                          FilledButton.icon(
                            onPressed: controlsEnabled && _dirty
                                ? () {
                                    setState(() => _dirty = false);
                                    widget.onApplyCustom(_sliderMa.round(), _sliderVindpm.round());
                                  }
                                : null,
                            icon: const Icon(Icons.check_rounded, size: 16),
                            label: const Text('应用自定义限流', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // k50-cpfix style compact grouped telemetry rows
          LayoutBuilder(
            builder: (context, constraints) {
              final batCard = K50Section(
                title: '电池（EC ACPI RAM 直读）',
                children: [
                  ValueRow(label: '电池电压 MBVT', value: '${s.voltageMv} mV'),
                  ValueRow(
                    label: '带符号电流 MBCT',
                    value: curStr,
                    valueColor: netColor,
                  ),
                  ValueRow(
                    label: '净功率',
                    value: netStr,
                    valueColor: netColor,
                  ),
                  ValueRow(
                    label: '剩余 / 满充容量',
                    value: '${s.remMah} / ${s.fullMah ?? '—'} mAh',
                  ),
                  ValueRow(
                    label: 'Windows AC 在线',
                    value: s.osAcOnline == null ? '—' : (s.osAcOnline! ? '是' : '否 (NOAC)'),
                    showDivider: false,
                  ),
                ],
              );
              final chgCard = K50Section(
                title: '充芯片（ISL9238C · 0x12）',
                children: [
                  ValueRow(label: '芯片 ID (0xFE / 0xFF)', value: '${s.mfrId} / ${s.devId}'),
                  ValueRow(
                    label: 'ACOK (0x4D bit14)',
                    value: s.acok ? '1 · 有效' : '0 · 无输入',
                    valueColor: s.acok ? p.emerald : p.coral,
                  ),
                  ValueRow(label: '工作模式 / Info2', value: '${s.icStateLabel} (${s.info2Hex})'),
                  ValueRow(label: '输入限流 ACL1 / ACL2', value: '${s.acl1Ma} / ${s.acl2Ma ?? '—'} mA'),
                  ValueRow(
                    label: '充电限流 / MaxVsys',
                    value: '${s.chgCurMa} mA / ${s.maxVsysMv ?? '—'} mV',
                    showDivider: false,
                  ),
                ],
              );
              final ecCard = K50Section(
                title: 'EC & PD（IT5570 / IT8857）',
                children: [
                  ValueRow(
                    label: 'GPD0 受电开关 (0x1604)',
                    value: '${s.gpd0 ? 'ON' : 'OFF'} (${s.ec['r1604_hex'] ?? '—'})',
                    valueColor: s.gpd0 ? p.emerald : p.coral,
                  ),
                  ValueRow(
                    label: 'PDIN# 检压 (0x1605 bit5)',
                    value: '${s.pdinActive ? '有效 ≥4.73V' : '无'} (${s.ec['r1605_hex'] ?? '—'})',
                  ),
                  ValueRow(label: 'Port B (0x0794) / 0xB1', value: '${s.ec['port_b_hex'] ?? '—'} / ${s.it8857['0xb1'] ?? '—'}'),
                  ValueRow(label: 'EC 状态 / 活动预算', value: 'st=${s.ecState} · ${s.actW}W (${s.actMv}mV/${s.actMa}mA)'),
                  ValueRow(
                    label: 'NOAC (0x035E) / 0x03B7',
                    value: '${s.noacFlag ? '1 (慢充)' : '0'} / ${s.ec['flags_03b7_hex'] ?? '—'}',
                    showDivider: false,
                  ),
                ],
              );

              if (constraints.maxWidth < 900) {
                return Column(
                  children: [
                    batCard,
                    const SizedBox(height: 12),
                    chgCard,
                    const SizedBox(height: 12),
                    ecCard,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: batCard),
                  const SizedBox(width: 12),
                  Expanded(child: chgCard),
                  const SizedBox(width: 12),
                  Expanded(child: ecCard),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.profile,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final ProfileOption profile;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(11),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? p.cyan.withValues(alpha: 0.13) : p.surfaceElevated,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected ? p.cyan : p.border,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    profile.title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: selected ? p.cyan : p.textPrimary,
                    ),
                  ),
                ),
                Text(
                  '~${profile.estW.toStringAsFixed(0)}W',
                  style: AppTheme.mono(
                    context,
                    size: 11.2,
                    weight: FontWeight.w700,
                    color: selected ? p.cyan : p.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${profile.targetMa} mA · VINDPM ${(profile.vindpmMv / 1000.0).toStringAsFixed(2)}V',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.mono(context, size: 11, color: p.textSecondary),
            ),
            const SizedBox(height: 3),
            Text(
              profile.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.6, color: p.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({
    required this.serviceInfo,
    required this.busy,
    required this.onServiceAction,
    required this.onLaunchMock,
  });

  final WindowsServiceInfo serviceInfo;
  final bool busy;
  final ValueChanged<String> onServiceAction;
  final VoidCallback onLaunchMock;

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final isInstalled = serviceInfo.installed;
    final primaryAction = isInstalled ? 'start' : 'install';
    final primaryLabel = isInstalled ? '启动系统服务' : '一键安装并启动系统服务';
    final desc = isInstalled
        ? '系统服务 ${serviceInfo.serviceName} 当前状态：${serviceInfo.stateLabel}（未连接 127.0.0.1:18787）。点击启动即可实时接管，或先用模拟模式预览。'
        : '系统服务 ${serviceInfo.serviceName} 尚未安装。点右侧按钮仅需 1 次 UAC 即可安装为永久后台服务（开机自启、无需 Python、此后零弹窗）。';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: p.amber.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.amber.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.miscellaneous_services_rounded, color: p.amber, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              desc,
              style: TextStyle(fontSize: 12.2, color: p.textPrimary),
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton(
            onPressed: busy ? null : onLaunchMock,
            style: OutlinedButton.styleFrom(
              foregroundColor: p.textPrimary,
              side: BorderSide(color: p.border),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            child: const Text('模拟预览', style: TextStyle(fontSize: 11.8)),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: busy ? null : () => onServiceAction(primaryAction),
            style: FilledButton.styleFrom(
              backgroundColor: p.amber,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            ),
            icon: Icon(isInstalled ? Icons.play_arrow_rounded : Icons.install_desktop_rounded, size: 16),
            label: Text(primaryLabel, style: const TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

class _MockScenarioBar extends StatelessWidget {
  const _MockScenarioBar({required this.current, required this.onPick});

  final String current;
  final ValueChanged<String> onPick;

  static const _items = <(String, String)>[
    ('qc_5v', 'QC 5V'),
    ('qc_brownout', 'QC 掉压回退'),
    ('pps_11v', 'PPS 11V'),
    ('pd_low_20w', '20W 低功 PD'),
    ('pd_100w', '100W PD 直通'),
    ('barrel', '圆口电源'),
    ('battery', '纯电池'),
  ];

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: p.cyan.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.cyan.withValues(alpha: 0.35)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.science_rounded, size: 16, color: p.cyan),
              const SizedBox(width: 6),
              Text('模拟模式场景:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.cyan)),
            ],
          ),
          for (final (id, label) in _items)
            ChoiceChip(
              label: Text(label, style: const TextStyle(fontSize: 11.2)),
              selected: current == id,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => onPick(id),
            ),
        ],
      ),
    );
  }
}
