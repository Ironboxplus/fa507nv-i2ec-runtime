import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/telemetry.dart';
import '../theme/app_theme.dart';

class DiagDrawer extends StatefulWidget {
  const DiagDrawer({
    super.key,
    required this.snapshot,
    required this.diagDump,
    required this.loading,
    required this.onClose,
    required this.onRefreshDiag,
    required this.onCopied,
  });

  final PowerStatusSnapshot snapshot;
  final Map<String, dynamic>? diagDump;
  final bool loading;
  final VoidCallback onClose;
  final VoidCallback onRefreshDiag;
  final VoidCallback onCopied;

  @override
  State<DiagDrawer> createState() => _DiagDrawerState();
}

class _DiagDrawerState extends State<DiagDrawer> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  static const _interlockMeta = <String, (String, String)>{
    'h2ram_signature': ('EC 固件签名匹配', 'H2RAM 9B'),
    'i2ec_rw': ('I2EC 读写通道就绪', '0x200D'),
    'isl9238c_id': ('充芯片型号校验通过', '0049 / 000C'),
    'it8857_present': ('PD 控制器在线', 'IT8857'),
    'no_barrel_ac': ('未接入圆口电源', '0x03BD bit0'),
    'not_sourcing_otg': ('非反向 OTG 供电', '防倒灌互锁'),
    'pdin_active': ('USB-C 接口有电', 'VBUS ≥ 4.73V'),
    'smbus4_lock_clean': ('SMBus4 总线锁已归还', '0x030E bit1'),
  };

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final s = widget.snapshot;
    final passed = s.interlocksPassedCount;
    final total = s.interlocksTotalCount;
    final allOk = passed == total;

    final rows = _collectRegisterRows();
    final filtered = _query.trim().isEmpty
        ? rows
        : rows.where((r) {
            final q = _query.trim().toLowerCase();
            return r.group.toLowerCase().contains(q) ||
                r.addr.toLowerCase().contains(q) ||
                r.value.toLowerCase().contains(q);
          }).toList();

    final drawerW = (MediaQuery.sizeOf(context).width * 0.92).clamp(320.0, 440.0);
    return Container(
      width: drawerW,
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(left: BorderSide(color: p.borderStrong)),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.border)),
            ),
            child: Row(
              children: [
                Text(
                  '硬件互锁与寄存器诊断',
                  style: AppTheme.ui(context, size: 15.5, weight: FontWeight.w700),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '重新读取寄存器',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.loading ? null : widget.onRefreshDiag,
                  icon: Icon(Icons.refresh_rounded, size: 18, color: p.ink2),
                ),
                IconButton(
                  tooltip: '关闭',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onClose,
                  icon: Icon(Icons.close_rounded, size: 19, color: p.ink2),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // 1. 8 Fail-Closed Interlocks
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Text(
                            '8 项安全互锁 (Fail-Closed)',
                            style: AppTheme.ui(context, size: 13.5, weight: FontWeight.w700),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: (allOk ? p.good : p.warn).withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: (allOk ? p.good : p.warn).withValues(alpha: 0.4)),
                            ),
                            child: Text(
                              '$passed/$total 通过',
                              style: AppTheme.mono(
                                context,
                                size: 10.8,
                                weight: FontWeight.w700,
                                color: allOk ? p.good : p.warn,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      LayoutBuilder(
                        builder: (context, c) {
                          final itemW = (c.maxWidth - 8) / 2;
                          return Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _interlockMeta.entries.map((entry) {
                              final ok = s.interlocks[entry.key] == true;
                              final col = ok ? p.good : p.critical;
                              return SizedBox(
                                width: itemW,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: col.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(color: col.withValues(alpha: 0.35)),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Icon(
                                        ok ? Icons.verified_user_outlined : Icons.gpp_bad_outlined,
                                        size: 15,
                                        color: col,
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              entry.value.$1,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppTheme.ui(
                                                context,
                                                size: 11.4,
                                                weight: FontWeight.w600,
                                                color: p.ink,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              entry.value.$2,
                                              style: AppTheme.mono(context, size: 10.2, color: p.inkMuted),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // 2. Register Snapshot
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '实机寄存器快照 (ISL9238C / EC XRAM)',
                              style: AppTheme.ui(context, size: 13.2, weight: FontWeight.w700),
                            ),
                          ),
                          OutlinedButton(
                            onPressed: () {
                              final payload = widget.diagDump ??
                                  {
                                    'ec': s.ec,
                                    'charger': s.charger,
                                    'it8857': s.it8857,
                                  };
                              Clipboard.setData(
                                ClipboardData(text: const JsonEncoder.withIndent('  ').convert(payload)),
                              );
                              widget.onCopied();
                            },
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              foregroundColor: p.ink,
                              side: BorderSide(color: p.borderStrong),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            child: const Text('复制 JSON', style: TextStyle(fontSize: 11.5)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _filterCtrl,
                        onChanged: (v) => setState(() => _query = v),
                        style: AppTheme.mono(context, size: 12),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '过滤寄存器地址，例如 0x3f / 0x4b / 0x4d...',
                          hintStyle: AppTheme.ui(context, size: 12, color: p.inkMuted),
                          filled: true,
                          fillColor: p.chromeBg,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: p.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: p.border),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (widget.loading)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      else if (filtered.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            '无匹配寄存器项',
                            style: AppTheme.ui(context, size: 12, color: p.inkMuted),
                          ),
                        )
                      else
                        ..._buildGroupedRows(context, filtered),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<_RegRow> _collectRegisterRows() {
    final rows = <_RegRow>[];
    final dump = widget.diagDump;
    if (dump != null) {
      final isl = dump['isl9238c'];
      if (isl is Map) {
        final keys = isl.keys.map((e) => e.toString()).toList()..sort();
        for (final k in keys) {
          final entry = isl[k];
          if (entry is Map) {
            final v = entry['val']?.toString() ?? 'NACK';
            final h = entry['hosta']?.toString() ?? '';
            rows.add(_RegRow('ISL9238C (0x12)', k, '$v  (HOSTA $h)'));
          }
        }
      }
      final it = dump['it8857'];
      if (it is Map) {
        final keys = it.keys.map((e) => e.toString()).toList()..sort();
        for (final k in keys) {
          final entry = it[k];
          if (entry is Map) {
            final v = entry['val']?.toString() ?? 'NACK';
            final h = entry['hosta']?.toString() ?? '';
            rows.add(_RegRow('IT8857 PD (0x98)', k, '$v  (HOSTA $h)'));
          }
        }
      }
      final xram = dump['ec_xram'];
      if (xram is Map) {
        final keys = xram.keys.map((e) => e.toString()).toList()..sort();
        for (final k in keys) {
          rows.add(_RegRow('IT5570 EC XRAM', k, xram[k]?.toString() ?? '—'));
        }
      }
      return rows;
    }

    // Fallback summary directly from live status snapshot before /api/diag finishes
    final chg = widget.snapshot.charger;
    final ec = widget.snapshot.ec;
    rows.addAll([
      _RegRow('ISL9238C (0x12)', '0x39 Control0', (chg['control0'] ?? '—').toString()),
      _RegRow('ISL9238C (0x12)', '0x3A Info1', (chg['info1'] ?? '—').toString()),
      _RegRow('ISL9238C (0x12)', '0x3F ACL1', '${chg['acl1_ma'] ?? '—'} mA'),
      _RegRow('ISL9238C (0x12)', '0x4B VINDPM', '${chg['vindpm'] ?? '—'} (~${chg['vindpm_mv_approx'] ?? '—'} mV)'),
      _RegRow('ISL9238C (0x12)', '0x4D Info2', (chg['info2'] ?? '—').toString()),
      _RegRow('IT8857 PD (0x98)', '0xB0 / 0xB1', '${widget.snapshot.it8857['0xb0'] ?? '—'} / ${widget.snapshot.it8857['0xb1'] ?? '—'}'),
      _RegRow('IT5570 EC XRAM', '0x1604 GPD', (ec['r1604_hex'] ?? '—').toString()),
      _RegRow('IT5570 EC XRAM', '0x1605 GPE', (ec['r1605_hex'] ?? '—').toString()),
      _RegRow('IT5570 EC XRAM', '0x160A GPJ', (ec['r160a_hex'] ?? '—').toString()),
      _RegRow('IT5570 EC XRAM', '0x03BD AC', (ec['r03bd_hex'] ?? '—').toString()),
      _RegRow('IT5570 EC XRAM', '0x0794 PortB', (ec['port_b_hex'] ?? '—').toString()),
    ]);
    return rows;
  }

  List<Widget> _buildGroupedRows(BuildContext context, List<_RegRow> rows) {
    final p = AppTheme.paletteOf(context);
    final widgets = <Widget>[];
    String? lastGroup;
    for (final r in rows) {
      if (r.group != lastGroup) {
        lastGroup = r.group;
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Text(
              r.group,
              style: AppTheme.mono(context, size: 10.8, weight: FontWeight.w700, color: p.inkMuted),
            ),
          ),
        );
      }
      widgets.add(
        Container(
          padding: const EdgeInsets.symmetric(vertical: 5),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.border.withValues(alpha: 0.45))),
          ),
          child: Row(
            children: [
              Text(r.addr, style: AppTheme.mono(context, size: 11.6, color: p.ink2)),
              const Spacer(),
              Text(r.value, style: AppTheme.mono(context, size: 11.6, weight: FontWeight.w600)),
            ],
          ),
        ),
      );
    }
    return widgets;
  }
}

class _RegRow {
  const _RegRow(this.group, this.addr, this.value);
  final String group;
  final String addr;
  final String value;
}
