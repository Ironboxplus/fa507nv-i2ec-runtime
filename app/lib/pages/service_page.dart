import 'package:flutter/material.dart';

import '../models/telemetry.dart';
import '../theme/app_theme.dart';
import '../widgets/k50_section.dart';

class ServicePage extends StatefulWidget {
  const ServicePage({
    super.key,
    required this.snapshot,
    required this.serviceInfo,
    required this.connected,
    required this.busy,
    required this.port,
    required this.onChangePort,
    required this.onServiceAction,
    required this.onRefreshService,
    required this.onLaunchMock,
    required this.onShutdownDaemon,
    required this.onStartTest,
  });

  final PowerStatusSnapshot snapshot;
  final WindowsServiceInfo serviceInfo;
  final bool connected;
  final bool busy;
  final int port;
  final ValueChanged<int> onChangePort;
  final ValueChanged<String> onServiceAction;
  final VoidCallback onRefreshService;
  final VoidCallback onLaunchMock;
  final VoidCallback onShutdownDaemon;
  final ValueChanged<double> onStartTest;

  @override
  State<ServicePage> createState() => _ServicePageState();
}

class _ServicePageState extends State<ServicePage> {
  late final TextEditingController _portCtrl;
  double _testDuration = 20;

  @override
  void initState() {
    super.initState();
    _portCtrl = TextEditingController(text: '${widget.port}');
  }

  @override
  void dispose() {
    _portCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final s = widget.snapshot;
    final svc = widget.serviceInfo;
    final ts = s.testState;

    final svcColor = svc.running
        ? p.emerald
        : (svc.installed ? p.amber : p.slate);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Windows 系统服务 · 受控测试 · 运行日志',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.textPrimary),
          ),
          const SizedBox(height: 2),
          Text(
            '独立原生服务 FA507NVPowerService（LocalSystem 开机自启、零 Python、内置签名 LpcIO.bin）· 仅监听 127.0.0.1',
            style: TextStyle(fontSize: 12, color: p.textMuted),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final svcCard = K50Section(
                title: 'Windows 系统服务管理',
                subtitle: '服务安装到 C:\\ProgramData\\FA507NVPowerConsole\\，移动或删除单文件 EXE 后仍持续运行',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StatusPill(label: svc.stateLabel, color: svcColor, compact: true),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: '刷新服务状态',
                      onPressed: widget.onRefreshService,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                    ),
                  ],
                ),
                children: [
                  ValueRow(label: '服务名称 (SCM)', value: svc.serviceName),
                  ValueRow(
                    label: '安装与运行状态',
                    value: '${svc.installed ? '已安装' : '未安装'} · ${svc.stateLabel}${svc.startType.isNotEmpty ? ' (${svc.startType})' : ''}',
                    valueColor: svcColor,
                  ),
                  ValueRow(
                    label: '服务路径',
                    value: svc.binPath.isNotEmpty ? svc.binPath : '${svc.installDir}\\fa507nv_power_service.exe',
                    showDivider: false,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: widget.busy ? null : () => widget.onServiceAction('install'),
                        icon: const Icon(Icons.install_desktop_rounded, size: 16),
                        label: Text(
                          svc.installed ? '更新并重启服务' : '一键安装并启动服务',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: (!widget.busy && svc.installed && !svc.running)
                            ? () => widget.onServiceAction('start')
                            : null,
                        icon: const Icon(Icons.play_arrow_rounded, size: 16),
                        label: const Text('启动', style: TextStyle(fontSize: 12)),
                      ),
                      OutlinedButton.icon(
                        onPressed: (!widget.busy && svc.installed && svc.running)
                            ? () => widget.onServiceAction('stop')
                            : null,
                        icon: const Icon(Icons.stop_rounded, size: 16),
                        label: const Text('停止', style: TextStyle(fontSize: 12)),
                      ),
                      OutlinedButton.icon(
                        onPressed: (!widget.busy && svc.installed)
                            ? () => widget.onServiceAction('restart')
                            : null,
                        icon: const Icon(Icons.restart_alt_rounded, size: 16),
                        label: const Text('重启', style: TextStyle(fontSize: 12)),
                      ),
                      OutlinedButton.icon(
                        onPressed: (!widget.busy && svc.installed)
                            ? () => widget.onServiceAction('uninstall')
                            : null,
                        style: OutlinedButton.styleFrom(foregroundColor: p.coral),
                        icon: const Icon(Icons.delete_outline_rounded, size: 16),
                        label: const Text('卸载服务', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ],
              );

              final connCard = K50Section(
                title: '客户端通信与模拟调试',
                trailing: StatusPill(
                  label: widget.connected
                      ? (s.isMock ? '已连接 (模拟)' : '已连接 (${s.runtimeKind == 'windows_service' ? '系统服务' : '控制台'})')
                      : '未连接',
                  color: widget.connected ? (s.isMock ? p.cyan : p.emerald) : p.amber,
                  compact: true,
                ),
                children: [
                  Row(
                    children: [
                      Text('回环端点', style: TextStyle(fontSize: 12.5, color: p.textSecondary)),
                      const SizedBox(width: 10),
                      Text('127.0.0.1 :', style: AppTheme.mono(context, size: 12.8, color: p.textMuted)),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 82,
                        child: TextField(
                          controller: _portCtrl,
                          keyboardType: TextInputType.number,
                          style: AppTheme.mono(context, size: 12.5),
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () {
                          final parsed = int.tryParse(_portCtrl.text.trim());
                          if (parsed != null && parsed >= 1024 && parsed <= 65535) {
                            widget.onChangePort(parsed);
                          }
                        },
                        child: const Text('应用', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ValueRow(label: '服务版本 / 运行时长', value: widget.connected ? 'v${s.version} · ${s.uptimeS.toStringAsFixed(0)}s' : '—'),
                  ValueRow(label: 'PawnIO 模块', value: widget.connected ? s.pawnioModule : '内置签名 LpcIO.bin'),
                  ValueRow(
                    label: '当前权限',
                    value: widget.connected ? (s.isAdmin ? 'SYSTEM / Admin' : '普通用户') : '—',
                    showDivider: false,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: widget.busy ? null : widget.onLaunchMock,
                        icon: const Icon(Icons.science_rounded, size: 16),
                        label: const Text('免 UAC 启动模拟后端', style: TextStyle(fontSize: 12)),
                      ),
                      if (widget.connected && s.isMock)
                        OutlinedButton.icon(
                          onPressed: widget.busy ? null : widget.onShutdownDaemon,
                          style: OutlinedButton.styleFrom(foregroundColor: p.coral),
                          icon: const Icon(Icons.power_settings_new_rounded, size: 16),
                          label: const Text('关闭模拟后端', style: TextStyle(fontSize: 12)),
                        ),
                    ],
                  ),
                ],
              );

              if (constraints.maxWidth < 900) {
                return Column(children: [svcCard, const SizedBox(height: 12), connCard]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 6, child: svcCard),
                  const SizedBox(width: 12),
                  Expanded(flex: 5, child: connCard),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          // Controlled Comparison Test
          K50Section(
            title: '一键受控对比测试（基线 → 爬坡 → 自动回滚）',
            subtitle: '先采 2 秒原厂基线，再按当前档位运行指定时长并保存 JSON 报告到 C:\\ProgramData\\FA507NVPowerConsole\\reports\\',
            trailing: StatusPill(
              label: ts.running ? '运行中: ${ts.phase}' : (ts.phase == 'done' ? '上次已完成' : '空闲'),
              color: ts.running ? p.cyan : (ts.phase == 'done' ? p.emerald : p.slate),
              compact: true,
            ),
            children: [
              Row(
                children: [
                  Text('测试时长', style: TextStyle(fontSize: 12.5, color: p.textSecondary)),
                  Expanded(
                    child: Slider(
                      value: _testDuration,
                      min: 5,
                      max: 60,
                      divisions: 11,
                      onChanged: ts.running ? null : (v) => setState(() => _testDuration = v),
                    ),
                  ),
                  SizedBox(
                    width: 56,
                    child: Text('${_testDuration.round()} s', style: AppTheme.mono(context, size: 12.8, weight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: widget.connected && !ts.running
                        ? () => widget.onStartTest(_testDuration)
                        : null,
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('开始对比测试', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              if (ts.running) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(value: ts.progress.clamp(0.0, 1.0)),
              ],
              if (ts.summary != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: p.surfaceElevated,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.border),
                  ),
                  child: SelectableText(
                    '结果: ${ts.summary}${ts.lastReport != null ? '\n报告: ${ts.lastReport}' : ''}',
                    style: AppTheme.mono(context, size: 11.8, color: p.emerald),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          // Hardware protocol reference matrix
          K50Section(
            title: 'FA507NV 协议支持矩阵（基于板图与实机验证）',
            children: const [
              ValueRow(label: '高功率固定 PD (≥45W, C→C)', value: '20V / 45–100W · 原生直通'),
              ValueRow(label: 'QC / 普通 5V (直连 A→C)', value: '5V / 最高 2.8A (~14W) · 已实机验证'),
              ValueRow(label: 'QC 9V / 12V (外置诱骗线)', value: '9V·12V / 18–24W · 硬件支持'),
              ValueRow(label: '低功率固定 PD (<45W, C→C)', value: '9V·12V·15V · 已解除 512mA 锁'),
              ValueRow(label: 'PPS (9–11V APDO, C→C)', value: '已绕过清零分支 · 待实机插头微调 0xCC', showDivider: false),
            ],
          ),
          const SizedBox(height: 14),
          // Event timeline
          K50Section(
            title: '服务事件日志（最近 ${s.events.length} 条）',
            children: [
              if (s.events.isEmpty)
                Text('暂无事件', style: TextStyle(fontSize: 12.5, color: p.textMuted))
              else
                Container(
                  constraints: const BoxConstraints(maxHeight: 260),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: p.surfaceElevated,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: p.border),
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: s.events.length,
                    itemBuilder: (context, idx) {
                      final evt = s.events[s.events.length - 1 - idx];
                      final c = p.forTone(evt.level);
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2.5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              evt.ts,
                              style: AppTheme.mono(context, size: 11.2, color: p.textMuted),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              width: 44,
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(vertical: 1),
                              decoration: BoxDecoration(
                                color: c.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                evt.level.toUpperCase(),
                                style: AppTheme.mono(context, size: 9.5, weight: FontWeight.w700, color: c),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: SelectableText(
                                evt.message,
                                style: AppTheme.mono(context, size: 11.4, color: p.textPrimary),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
