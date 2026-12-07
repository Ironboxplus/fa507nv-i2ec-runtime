import 'package:flutter/material.dart';

import '../models/telemetry.dart';
import '../theme/app_theme.dart';
import '../widgets/k50_section.dart';

class ServicePage extends StatefulWidget {
  const ServicePage({
    super.key,
    required this.snapshot,
    required this.connected,
    required this.port,
    required this.autostart,
    required this.onChangePort,
    required this.onLaunchLiveDaemon,
    required this.onLaunchMockDaemon,
    required this.onShutdownDaemon,
    required this.onStartTest,
    required this.onAutostartAction,
    required this.onRefreshAutostart,
  });

  final PowerStatusSnapshot snapshot;
  final bool connected;
  final int port;
  final AutostartInfo? autostart;
  final ValueChanged<int> onChangePort;
  final VoidCallback onLaunchLiveDaemon;
  final VoidCallback onLaunchMockDaemon;
  final VoidCallback onShutdownDaemon;
  final ValueChanged<double> onStartTest;
  final ValueChanged<String> onAutostartAction;
  final VoidCallback onRefreshAutostart;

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
    final ts = s.testState;
    final auto = widget.autostart;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '后台守护 · 受控测试 · 运行日志',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.textPrimary),
          ),
          const SizedBox(height: 2),
          Text(
            '仅绑定本机回环 127.0.0.1 · 免 UAC 开机自启基于 Windows 计划任务 (HighestAvailable)',
            style: TextStyle(fontSize: 12, color: p.textMuted),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final daemonCard = K50Section(
                title: '本地守护进程连接',
                trailing: StatusPill(
                  label: widget.connected
                      ? (s.isMock ? '已连接 (模拟)' : '已连接 (实时硬件)')
                      : '未连接',
                  color: widget.connected ? (s.isMock ? p.cyan : p.emerald) : p.amber,
                  compact: true,
                ),
                children: [
                  Row(
                    children: [
                      Text('回环地址', style: TextStyle(fontSize: 12.5, color: p.textSecondary)),
                      const SizedBox(width: 12),
                      Text('127.0.0.1 :', style: AppTheme.mono(context, size: 13, color: p.textMuted)),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 84,
                        child: TextField(
                          controller: _portCtrl,
                          keyboardType: TextInputType.number,
                          style: AppTheme.mono(context, size: 12.8),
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
                        child: const Text('应用端口', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ValueRow(label: '服务版本 / 运行时长', value: widget.connected ? 'v${s.version} · ${s.uptimeS.toStringAsFixed(0)}s' : '—'),
                  ValueRow(label: '当前权限', value: widget.connected ? (s.isAdmin ? 'Administrator' : '普通用户') : '—', showDivider: false),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: widget.onLaunchLiveDaemon,
                        icon: const Icon(Icons.admin_panel_settings_rounded, size: 16),
                        label: const Text('启动提权后端', style: TextStyle(fontSize: 12)),
                      ),
                      OutlinedButton.icon(
                        onPressed: widget.onLaunchMockDaemon,
                        icon: const Icon(Icons.science_rounded, size: 16),
                        label: const Text('启动模拟后端', style: TextStyle(fontSize: 12)),
                      ),
                      OutlinedButton.icon(
                        onPressed: widget.connected ? widget.onShutdownDaemon : null,
                        style: OutlinedButton.styleFrom(foregroundColor: p.coral),
                        icon: const Icon(Icons.power_settings_new_rounded, size: 16),
                        label: const Text('恢复并停止后端', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ],
              );

              final autoCard = K50Section(
                title: '免 UAC 开机自启（计划任务）',
                subtitle: '安装时仅弹 1 次 UAC，此后登录自动静默运行 pythonw 守护，打开本界面零弹窗',
                trailing: IconButton(
                  tooltip: '刷新状态',
                  onPressed: widget.connected ? widget.onRefreshAutostart : null,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                ),
                children: [
                  ValueRow(label: '任务名称', value: auto?.taskName ?? 'FA507NV_USB_C_Hotfix_Daemon'),
                  ValueRow(
                    label: '安装状态',
                    value: auto == null
                        ? '（连接后端后可查）'
                        : (auto.installed ? '已安装 · ${auto.state}' : '未安装'),
                    valueColor: auto?.installed == true ? p.emerald : p.textMuted,
                    showDivider: false,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => widget.onAutostartAction('install'),
                        icon: const Icon(Icons.install_desktop_rounded, size: 15),
                        label: const Text('安装并启动', style: TextStyle(fontSize: 12)),
                      ),
                      OutlinedButton(
                        onPressed: () => widget.onAutostartAction('start'),
                        child: const Text('立即运行', style: TextStyle(fontSize: 12)),
                      ),
                      OutlinedButton(
                        onPressed: () => widget.onAutostartAction('stop'),
                        child: const Text('结束任务', style: TextStyle(fontSize: 12)),
                      ),
                      OutlinedButton(
                        onPressed: () => widget.onAutostartAction('uninstall'),
                        style: OutlinedButton.styleFrom(foregroundColor: p.coral),
                        child: const Text('卸载任务', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ],
              );

              if (constraints.maxWidth < 880) {
                return Column(children: [daemonCard, const SizedBox(height: 12), autoCard]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: daemonCard),
                  const SizedBox(width: 12),
                  Expanded(child: autoCard),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          // Controlled Comparison Test
          K50Section(
            title: '一键受控对比测试（基线 → 爬坡 → 自动回滚）',
            subtitle: '先采 2 秒原厂基线，再按当前档位限流运行指定时长并保存 JSON 报告到 backend/reports/',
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
            title: '守护事件日志（最近 ${s.events.length} 条）',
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
