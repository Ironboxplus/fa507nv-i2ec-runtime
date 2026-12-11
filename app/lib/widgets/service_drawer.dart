import 'package:flutter/material.dart';

import '../models/telemetry.dart';
import '../theme/app_theme.dart';

class ServiceDrawer extends StatefulWidget {
  const ServiceDrawer({
    super.key,
    required this.snapshot,
    required this.serviceInfo,
    required this.connected,
    required this.port,
    required this.busy,
    required this.onClose,
    required this.onServiceAction,
    required this.onStartTest,
    required this.onExportReport,
    required this.onRefreshServiceInfo,
  });

  final PowerStatusSnapshot snapshot;
  final WindowsServiceInfo serviceInfo;
  final bool connected;
  final int port;
  final bool busy;
  final VoidCallback onClose;
  final ValueChanged<String> onServiceAction;
  final ValueChanged<double> onStartTest;
  final VoidCallback onExportReport;
  final VoidCallback onRefreshServiceInfo;

  @override
  State<ServiceDrawer> createState() => _ServiceDrawerState();
}

class _ServiceDrawerState extends State<ServiceDrawer> {
  double _testDurationS = 20.0;

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final svc = widget.serviceInfo;
    final test = widget.snapshot.testState;
    final events = widget.snapshot.events.reversed.toList();

    final stateColor = svc.running
        ? p.good
        : (svc.installed ? p.warn : p.critical);
    final stateBadge = svc.running
        ? (svc.startType == 'Automatic' ? '运行中 · 开机自启' : '运行中')
        : (svc.installed ? svc.stateLabel : '未安装');

    final drawerW = (MediaQuery.sizeOf(context).width * 0.92).clamp(320.0, 440.0);
    return Container(
      width: drawerW,
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(left: BorderSide(color: p.borderStrong)),
      ),
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.border)),
            ),
            child: Row(
              children: [
                Text(
                  '后台服务与对比测试',
                  style: AppTheme.ui(context, size: 15.5, weight: FontWeight.w700),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '刷新服务状态',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onRefreshServiceInfo,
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
                // 1. Windows Service Card
                _sectionCard(
                  context,
                  title: 'Windows 系统服务',
                  badgeText: stateBadge,
                  badgeColor: stateColor,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _kvRow(context, '服务名', svc.serviceName),
                      _kvRow(context, '本地端点', '127.0.0.1:${widget.port}'),
                      _kvRow(
                        context,
                        '服务版本',
                        widget.connected
                            ? 'v${widget.snapshot.version} · PawnIO I2EC'
                            : '未连接（离线预览）',
                      ),
                      _kvRow(
                        context,
                        '安装目录',
                        svc.installDir.isEmpty ? r'C:\ProgramData\FA507NVPowerConsole\' : svc.installDir,
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (!svc.installed)
                            FilledButton(
                              onPressed: widget.busy ? null : () => widget.onServiceAction('install'),
                              style: FilledButton.styleFrom(
                                backgroundColor: p.chip,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              child: const Text('一键安装并启动服务'),
                            )
                          else ...[
                            FilledButton(
                              onPressed: widget.busy
                                  ? null
                                  : () => widget.onServiceAction(svc.running ? 'restart' : 'start'),
                              style: FilledButton.styleFrom(
                                backgroundColor: p.chip,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              child: Text(svc.running ? '重启服务' : '启动服务'),
                            ),
                            OutlinedButton(
                              onPressed: widget.busy ? null : () => widget.onServiceAction('install'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: p.ink,
                                side: BorderSide(color: p.borderStrong),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              child: const Text('更新并重装服务'),
                            ),
                            if (svc.running)
                              OutlinedButton(
                                onPressed: widget.busy ? null : () => widget.onServiceAction('stop'),
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: p.critical.withValues(alpha: 0.12),
                                  foregroundColor: p.critical,
                                  side: BorderSide(color: p.critical.withValues(alpha: 0.45)),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                child: const Text('停止服务'),
                              ),
                          ],
                          if (widget.connected)
                            OutlinedButton.icon(
                              onPressed: widget.busy ? null : widget.onExportReport,
                              icon: const Icon(Icons.description_outlined, size: 15),
                              label: const Text('导出诊断报告'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: p.ink2,
                                side: BorderSide(color: p.border),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // 2. A/B Controlled Test Card
                _sectionCard(
                  context,
                  title: '一键受控对比测试 (A/B 验证)',
                  badgeText: test.running ? '运行中 (${(test.progress * 100).round()}%)' : '空闲',
                  badgeColor: test.running ? p.chip : p.inkMuted,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '先采集 2 秒原厂未干预基线，再平滑爬坡到当前档位保持并自动回滚，输出净功率改善报告。',
                        style: AppTheme.ui(context, size: 12, color: p.ink2, height: 1.45),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          ...[15.0, 20.0, 30.0].map((sec) {
                            final active = _testDurationS == sec;
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: InkWell(
                                onTap: test.running ? null : () => setState(() => _testDurationS = sec),
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: active ? p.chip : p.surface2,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: active ? p.chip : p.border),
                                  ),
                                  child: Text(
                                    '${sec.toInt()} 秒',
                                    style: AppTheme.mono(
                                      context,
                                      size: 11.5,
                                      weight: FontWeight.w700,
                                      color: active ? Colors.white : p.ink2,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                          const Spacer(),
                          FilledButton(
                            onPressed: (!widget.connected || widget.busy || test.running)
                                ? null
                                : () => widget.onStartTest(_testDurationS),
                            style: FilledButton.styleFrom(
                              backgroundColor: p.chip,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            child: const Text('开始对比测试'),
                          ),
                        ],
                      ),
                      if (test.running) ...[
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: test.progress.clamp(0.0, 1.0),
                            minHeight: 6,
                            backgroundColor: p.surface3,
                            color: p.chip,
                          ),
                        ),
                      ],
                      if (test.summary != null && test.summary!.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: p.surface2,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: p.border),
                          ),
                          child: Text(
                            test.summary!,
                            style: AppTheme.mono(context, size: 11.2, color: p.good, height: 1.4),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // 3. Recent service events log
                _sectionCard(
                  context,
                  title: '最近服务事件日志',
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: p.chromeBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: p.border),
                    ),
                    child: events.isEmpty
                        ? Text(
                            '暂无事件记录',
                            style: AppTheme.mono(context, size: 11.2, color: p.inkMuted),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: events.take(24).map((e) {
                              final c = e.level == 'error'
                                  ? p.critical
                                  : (e.level == 'warn'
                                      ? p.warn
                                      : (e.level == 'ok' ? p.good : p.ink2));
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2.5),
                                child: Text(
                                  '${e.ts}  ${e.message}',
                                  style: AppTheme.mono(context, size: 11.0, color: c, height: 1.35),
                                ),
                              );
                            }).toList(),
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

  Widget _sectionCard(
    BuildContext context, {
    required String title,
    String? badgeText,
    Color? badgeColor,
    required Widget child,
  }) {
    final p = AppTheme.paletteOf(context);
    return Container(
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
              Text(title, style: AppTheme.ui(context, size: 13.5, weight: FontWeight.w700)),
              const Spacer(),
              if (badgeText != null && badgeColor != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: badgeColor.withValues(alpha: 0.35)),
                  ),
                  child: Text(
                    badgeText,
                    style: AppTheme.mono(context, size: 10.6, weight: FontWeight.w700, color: badgeColor),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  Widget _kvRow(BuildContext context, String k, String v) {
    final p = AppTheme.paletteOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.border.withValues(alpha: 0.55))),
      ),
      child: Row(
        children: [
          Text(k, style: AppTheme.ui(context, size: 12, color: p.ink2)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              v,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.mono(context, size: 11.8, weight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
