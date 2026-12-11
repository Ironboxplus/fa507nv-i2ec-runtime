import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/telemetry.dart';
import '../theme/app_theme.dart';
import '../widgets/k50_section.dart';

class RegistersPage extends StatelessWidget {
  const RegistersPage({
    super.key,
    required this.snapshot,
    required this.diagDump,
    required this.connected,
    required this.loadingDiag,
    required this.onRefreshDiag,
    required this.onExportReport,
  });

  final PowerStatusSnapshot snapshot;
  final Map<String, dynamic>? diagDump;
  final bool connected;
  final bool loadingDiag;
  final VoidCallback onRefreshDiag;
  final VoidCallback onExportReport;

  static const _interlockLabels = <(String, String)>[
    ('h2ram_signature', '9B H2RAM 固件签名'),
    ('i2ec_rw', 'SPCTRL1 I2EC RW'),
    ('isl9238c_id', 'ISL9238C ID (0049/000C)'),
    ('it8857_present', 'IT8857 在线 (0x0308)'),
    ('no_barrel_ac', '无圆口电源 (0x03BD bit0)'),
    ('not_sourcing_otg', '非 OTG 反向供电'),
    ('pdin_active', 'PDIN# VBUS ≥ 4.73V'),
    ('smbus4_lock_clean', 'SMBus4 锁已归还 (0x030E)'),
  ];

  static const _islNames = <String, String>{
    '0x14': 'ChargeCurrentLimit (1mA/LSB @10mΩ)',
    '0x15': 'MaxSystemVoltage (mV)',
    '0x37': 'Control5 / Option',
    '0x38': 'T1 / T2 Timing',
    '0x39': 'Control0 (bit2=0 开硬件 VINDPM)',
    '0x3a': 'Information1 (Active Loops)',
    '0x3b': 'AdapterCurrentLimit2 (1mA/LSB @20mΩ)',
    '0x3c': 'Control1 (Turbo / Freq)',
    '0x3d': 'Control2 (Debounce t_ADP_DEB)',
    '0x3e': 'MinSystemVoltage',
    '0x3f': 'AdapterCurrentLimit1 (1mA/LSB @20mΩ)',
    '0x47': 'ACProchot Threshold',
    '0x48': 'DCProchot Threshold',
    '0x4b': 'InputVoltage VINDPM (~341mV/step)',
    '0x4c': 'Control3 (Watchdog 175s)',
    '0x4d': 'Information2 (bit14=ACOK, bits[7:5]=State)',
    '0x4e': 'Control4',
  };

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final s = snapshot;
    final islMap = (diagDump?['isl9238c'] as Map?)?.cast<String, dynamic>() ?? const {};
    final gpioMap = (diagDump?['gpios'] as Map?)?.cast<String, dynamic>() ?? const {};

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Action bar
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '硬件寄存器 & 安全互锁审计',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Depth-2 I2EC (SIO 0x2E/0x2F) · SMBus Ch4 (0x1CA0) · 读写均自动暂停并还原 0x030E bit1',
                      style: TextStyle(fontSize: 12, color: p.textMuted),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  final data = diagDump ?? {
                    'ec': s.ec,
                    'charger': s.charger,
                    'it8857': s.it8857,
                    'battery': s.battery,
                    'interlocks': s.interlocks,
                  };
                  Clipboard.setData(ClipboardData(text: const JsonEncoder.withIndent('  ').convert(data)));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已复制 JSON 寄存器快照到剪贴板')),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 15),
                label: const Text('复制 JSON', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: connected ? onExportReport : null,
                icon: const Icon(Icons.save_alt_rounded, size: 15),
                label: const Text('导出报告', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: connected && !loadingDiag ? onRefreshDiag : null,
                icon: loadingDiag
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('抓取全量寄存器', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // 8 Safety interlocks
          K50Section(
            title: '安全互锁检查（Fail-Closed）',
            subtitle: '任意硬件安全条件不满足时立即拒绝注入或自动回滚',
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (key, label) in _interlockLabels)
                  _InterlockBadge(
                    label: label,
                    ok: s.interlocks[key] == true,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // EC XRAM + IT8857 side by side
          LayoutBuilder(
            builder: (context, constraints) {
              final ecCard = K50Section(
                title: 'IT5570 EC XRAM 核心变量',
                subtitle: '实时 2Hz 采样（低 4K DLM）',
                children: [
                  ValueRow(label: '0x200D · SPCTRL1 (I2EC 权限)', value: '${s.ec['spctrl1_hex'] ?? '—'} (RW)'),
                  ValueRow(label: '0x1604 · GPD (bit0=SNK_PD_EN)', value: '${s.ec['r1604_hex'] ?? '—'} · GPD0=${s.gpd0 ? 1 : 0}', valueColor: s.gpd0 ? p.emerald : p.coral),
                  ValueRow(label: '0x1605 · GPE (bit5=PDIN# 低有效)', value: '${s.ec['r1605_hex'] ?? '—'} · ${s.pdinActive ? 'ACTIVE' : 'OFF'}'),
                  ValueRow(label: '0x160A · GPJ (bit1=PD_INT#)', value: '${s.ec['r160a_hex'] ?? '—'} · ${s.pdIntHigh ? 'HIGH(稳态)' : 'LOW(中断)'}'),
                  ValueRow(label: '0x0794 · Port B 状态', value: '${s.ec['port_b_hex'] ?? '—'} · ${(s.portB & 0x40) != 0 ? 'PD合约' : ((s.portB & 0x80) != 0 ? '非PD连接' : '断开')}'),
                  ValueRow(label: '0x05B7 · PD 状态机', value: '${s.ecState} (0=关, 2=导通)'),
                  ValueRow(label: '0x05BF / 0x05B1 · 协商/生效瓦数', value: '${s.negW} W / ${s.actW} W'),
                  ValueRow(label: '0x03B7 · 充电器配置标志', value: '${s.ec['flags_03b7_hex'] ?? '—'} (bit2=锁定0x3F)'),
                  ValueRow(label: '0x03BD · 电源源标志 (bit0=圆口)', value: '${s.ec['r03bd_hex'] ?? '—'} · ${s.barrelAc ? '圆口在线' : '无圆口'}'),
                  ValueRow(label: '0x035E · NOAC 慢充标志', value: '${s.ec['r035e_hex'] ?? '—'}', showDivider: false),
                ],
              );
              final pdCard = K50Section(
                title: 'IT8857FN/DX (SMBus4 · 0x98) 与 GPIO 快照',
                subtitle: diagDump != null ? '抓取时间: ${diagDump!['timestamp']}' : '点击右上角“抓取全量寄存器”读取 0x1600..0x160D',
                children: [
                  ValueRow(label: 'IT8857 0xB0 (Port A)', value: '${s.it8857['0xb0'] ?? '—'}'),
                  ValueRow(label: 'IT8857 0xB1 (Port B)', value: '${s.it8857['0xb1'] ?? '—'}', hint: 'bit0=连接, bit1=PD合约, bit2=CC极性, bit4=Source'),
                  if (gpioMap.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        'GPIO 全量表尚未抓取（仅在点击刷新时读取一次，降低总线占用）。',
                        style: TextStyle(fontSize: 12, color: p.textMuted),
                      ),
                    )
                  else ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final e in gpioMap.entries)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                            decoration: BoxDecoration(
                              color: p.surfaceElevated,
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(color: p.border),
                            ),
                            child: Text(
                              '${e.key}: ${e.value}',
                              style: AppTheme.mono(context, size: 11.2),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              );

              if (constraints.maxWidth < 880) {
                return Column(children: [ecCard, const SizedBox(height: 12), pdCard]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: ecCard),
                  const SizedBox(width: 12),
                  Expanded(child: pdCard),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          // ISL9238C full register table
          K50Section(
            title: 'ISL9238C 升降压充芯片寄存器表（SMBus4 · 0x12）',
            subtitle: 'MfrID=${s.mfrId} (Renesas/Intersil) · DevID=${s.devId} (ISL9238C)',
            children: [
              if (islMap.isEmpty) ...[
                ValueRow(label: '0x14 · ChargeCurrentLimit', value: '${s.chgCurMa} mA'),
                ValueRow(label: '0x15 · MaxSystemVoltage', value: '${s.maxVsysMv ?? '—'} mV'),
                ValueRow(
                  label: '0x39 · Control0 (HW VINDPM)',
                  value: '${s.control0Hex} (${s.hwVindpmActive ? '已开启' : '关闭'})',
                ),
                ValueRow(label: '0x3A · Information1', value: s.info1Hex),
                ValueRow(label: '0x3B · AdapterCurrentLimit2', value: '${s.acl2Ma ?? '—'} mA'),
                ValueRow(label: '0x3F · AdapterCurrentLimit1', value: '${s.acl1Ma} mA'),
                ValueRow(label: '0x47 · ACProchot', value: '${s.acprochotMa ?? '—'} mA'),
                ValueRow(label: '0x4B · InputVoltage (VINDPM)', value: '${s.vindpmHex} (~${s.vindpmMvApprox} mV)'),
                ValueRow(label: '0x4D · Information2', value: '${s.info2Hex} (ACOK=${s.acok ? 1 : 0}, st=${s.icStateBits})', showDivider: false),
              ] else ...[
                for (var i = 0; i < islMap.entries.length; i++)
                  Builder(builder: (context) {
                    final e = islMap.entries.elementAt(i);
                    final info = (e.value as Map?) ?? const {};
                    final val = info['val']?.toString() ?? 'ERR';
                    final hosta = info['hosta']?.toString() ?? '—';
                    final desc = _islNames[e.key] ?? '';
                    return ValueRow(
                      label: '${e.key} · $desc',
                      value: '$val  (HOSTA=$hosta)',
                      valueColor: hosta == '0x02' ? p.textPrimary : p.coral,
                      showDivider: i < islMap.length - 1,
                    );
                  }),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _InterlockBadge extends StatelessWidget {
  const _InterlockBadge({required this.label, required this.ok});

  final String label;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final c = ok ? p.emerald : p.amber;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.withValues(alpha: 0.42)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(ok ? Icons.check_circle_rounded : Icons.info_outline_rounded, size: 15, color: c),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textPrimary),
          ),
        ],
      ),
    );
  }
}
