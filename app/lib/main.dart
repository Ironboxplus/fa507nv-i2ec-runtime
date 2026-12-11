import 'dart:async';

import 'package:flutter/material.dart';

import 'models/telemetry.dart';
import 'pages/monitor_page.dart';
import 'pages/registers_page.dart';
import 'pages/service_page.dart';
import 'services/hotfix_api.dart';
import 'theme/app_theme.dart';
import 'widgets/k50_section.dart';

void main() {
  runApp(const Fa507nvPowerApp());
}

class Fa507nvPowerApp extends StatefulWidget {
  const Fa507nvPowerApp({
    super.key,
    this.enablePolling = true,
    this.initialPort = 18787,
  });

  final bool enablePolling;
  final int initialPort;

  @override
  State<Fa507nvPowerApp> createState() => _Fa507nvPowerAppState();
}

class _Fa507nvPowerAppState extends State<Fa507nvPowerApp> {
  ThemeMode _themeMode = ThemeMode.dark;

  @override
  Widget build(BuildContext context) {
    // Work around Flutter 3.50.x Windows AccessibilityBridge null-deref crash
    // (flutter/flutter#175041, flutter_windows.dll+0x3d0e6) triggered when
    // background UIA apps (IME/PowerToys/WeChat) probe a 2Hz-updating tree.
    return ExcludeSemantics(
      child: MaterialApp(
        title: 'FA507NV Power Console',
        debugShowCheckedModeBanner: false,
        themeMode: _themeMode,
        theme: AppTheme.build(Brightness.light),
        darkTheme: AppTheme.build(Brightness.dark),
        home: ConsoleShell(
          enablePolling: widget.enablePolling,
          initialPort: widget.initialPort,
          isDark: _themeMode == ThemeMode.dark,
          onToggleTheme: () {
            setState(() {
              _themeMode = _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
            });
          },
        ),
      ),
    );
  }
}

class ConsoleShell extends StatefulWidget {
  const ConsoleShell({
    super.key,
    required this.isDark,
    required this.onToggleTheme,
    this.enablePolling = true,
    this.initialPort = 18787,
  });

  final bool isDark;
  final VoidCallback onToggleTheme;
  final bool enablePolling;
  final int initialPort;

  @override
  State<ConsoleShell> createState() => _ConsoleShellState();
}

class _ConsoleShellState extends State<ConsoleShell> {
  late final HotfixApiClient _api;
  Timer? _timer;
  int _tab = 0;
  int _pollCount = 0;
  bool _connected = false;
  bool _busy = false;
  bool _loadingDiag = false;
  bool _pollingInFlight = false;
  PowerStatusSnapshot _snapshot = PowerStatusSnapshot.sampleCapturedQc();
  List<HistoryPoint> _history = PowerStatusSnapshot.sampleCapturedHistory();
  Map<String, dynamic>? _diagDump;
  WindowsServiceInfo _serviceInfo = WindowsServiceInfo.unknown;

  @override
  void initState() {
    super.initState();
    _api = HotfixApiClient(port: widget.initialPort);
    if (widget.enablePolling) {
      _refreshServiceInfo();
      _pollOnce(fetchServiceInfo: true);
      _timer = Timer.periodic(
        const Duration(milliseconds: 600),
        (_) {
          _pollCount++;
          _pollOnce(fetchServiceInfo: _pollCount % 10 == 0);
        },
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refreshServiceInfo() async {
    try {
      final info = _connected
          ? await _api.fetchServiceInfoRemote().catchError((_) => _api.queryWindowsServiceLocal())
          : await _api.queryWindowsServiceLocal();
      if (mounted) setState(() => _serviceInfo = info);
    } catch (_) {}
  }

  Future<void> _pollOnce({required bool fetchServiceInfo}) async {
    if (_pollingInFlight) return;
    _pollingInFlight = true;
    try {
      final wasConnected = _connected;
      final st = await _api.fetchStatus();
      final hist = await _api.fetchHistory(limit: 180);
      WindowsServiceInfo? svcInfo;
      if (!wasConnected || fetchServiceInfo) {
        svcInfo = await _api
            .fetchServiceInfoRemote()
            .catchError((_) => _api.queryWindowsServiceLocal());
      }
      if (!mounted) return;
      setState(() {
        _connected = true;
        _snapshot = st;
        _history = hist;
        if (svcInfo != null) _serviceInfo = svcInfo;
      });
    } catch (_) {
      if (!mounted) return;
      if (_connected) {
        setState(() => _connected = false);
      }
      if (fetchServiceInfo) {
        final local = await _api.queryWindowsServiceLocal();
        if (mounted) setState(() => _serviceInfo = local);
      }
    } finally {
      _pollingInFlight = false;
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _runAction(Future<void> Function() fn, {String? okMsg}) async {
    setState(() => _busy = true);
    try {
      await fn();
      if (okMsg != null) _toast(okMsg);
    } catch (e) {
      _toast('操作失败: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final s = _snapshot;

    final connColor = _connected ? (s.isMock ? p.cyan : p.emerald) : p.amber;
    final connText = _connected
        ? (s.isMock
            ? 'MOCK · 127.0.0.1:${_api.port}'
            : (s.runtimeKind == 'windows_service' ? 'SERVICE · PawnIO I2EC' : 'LIVE · PawnIO I2EC'))
        : '离线回放预览';

    return Scaffold(
      body: Row(
        children: [
          Container(
            width: 82,
            decoration: BoxDecoration(
              color: p.surface,
              border: Border(right: BorderSide(color: p.border, width: 1)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 16),
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: p.cyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.cyan.withValues(alpha: 0.45)),
                  ),
                  child: Icon(Icons.electric_bolt_rounded, color: p.cyan, size: 22),
                ),
                const SizedBox(height: 6),
                Text(
                  'FA507NV',
                  style: AppTheme.mono(context, size: 9.8, weight: FontWeight.w700, color: p.textSecondary),
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: NavigationRail(
                    selectedIndex: _tab,
                    labelType: NavigationRailLabelType.all,
                    minWidth: 80,
                    onDestinationSelected: (i) {
                      setState(() => _tab = i);
                      if (i == 1 && _connected && _diagDump == null) {
                        _refreshDiag();
                      }
                      if (i == 2) {
                        _refreshServiceInfo();
                      }
                    },
                    destinations: const [
                      NavigationRailDestination(
                        icon: Icon(Icons.monitor_heart_outlined),
                        selectedIcon: Icon(Icons.monitor_heart_rounded),
                        label: Text('实时'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.developer_board_outlined),
                        selectedIcon: Icon(Icons.developer_board_rounded),
                        label: Text('寄存器'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.miscellaneous_services_outlined),
                        selectedIcon: Icon(Icons.miscellaneous_services_rounded),
                        label: Text('服务'),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: widget.isDark ? '切换浅色主题' : '切换深色主题',
                  onPressed: widget.onToggleTheme,
                  icon: Icon(
                    widget.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                    size: 20,
                    color: p.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
          Expanded(
            child: Column(
              children: [
                Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: p.surface,
                    border: Border(bottom: BorderSide(color: p.border, width: 1)),
                  ),
                  child: Row(
                    children: [
                      Text(
                        'FA507NV USB-C Power Console',
                        style: TextStyle(fontSize: 13.8, fontWeight: FontWeight.w700, color: p.textPrimary),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'IT5570 · IT8857 · ISL9238C',
                        style: AppTheme.mono(context, size: 11.2, color: p.textMuted),
                      ),
                      const Spacer(),
                      StatusPill(label: connText, color: connColor, compact: true),
                      const SizedBox(width: 12),
                      Text(
                        s.timestamp,
                        style: AppTheme.mono(context, size: 11.2, color: p.textMuted),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: IndexedStack(
                    index: _tab,
                    children: [
                      MonitorPage(
                        snapshot: s,
                        history: _history,
                        serviceInfo: _serviceInfo,
                        connected: _connected,
                        busy: _busy,
                        onToggleEnabled: (en) => _runAction(
                          () async {
                            final st = await _api.updateConfig(enabled: en);
                            if (mounted) setState(() => _snapshot = st);
                          },
                          okMsg: en ? '热补丁已启用' : '热补丁已暂停并恢复原厂 EC 状态',
                        ),
                        onSelectProfile: (prof) => _runAction(
                          () async {
                            final st = await _api.updateConfig(profile: prof);
                            if (mounted) setState(() => _snapshot = st);
                          },
                          okMsg: '已切换档位: $prof',
                        ),
                        onApplyCustom: (ma, mv) => _runAction(
                          () async {
                            final st = await _api.updateConfig(
                              profile: 'custom',
                              targetMa: ma,
                              vindpmMv: mv,
                            );
                            if (mounted) setState(() => _snapshot = st);
                          },
                          okMsg: '已应用限流 $ma mA / VINDPM $mv mV',
                        ),
                        onEmergencyRevert: () => _runAction(
                          () async {
                            final st = await _api.emergencyRevert();
                            if (mounted) setState(() => _snapshot = st);
                          },
                          okMsg: '已执行一键安全回滚 (GPD0=0 / 512mA)',
                        ),
                        onResetCap: () => _runAction(
                          () async {
                            final st = await _api.resetLearnedCap();
                            if (mounted) setState(() => _snapshot = st);
                          },
                          okMsg: '已重置掉压上限记忆',
                        ),
                        onSelectMockScenario: (sc) => _runAction(() async {
                          final st = await _api.setMockScenario(sc);
                          if (mounted) setState(() => _snapshot = st);
                        }),
                        onServiceAction: _handleServiceAction,
                        onLaunchMock: _handleLaunchMock,
                      ),
                      RegistersPage(
                        snapshot: s,
                        diagDump: _diagDump,
                        connected: _connected,
                        loadingDiag: _loadingDiag,
                        onRefreshDiag: _refreshDiag,
                        onExportReport: () => _runAction(() async {
                          final path = await _api.exportReport();
                          _toast('诊断报告已保存: $path');
                        }),
                      ),
                      ServicePage(
                        snapshot: s,
                        serviceInfo: _serviceInfo,
                        connected: _connected,
                        busy: _busy,
                        port: _api.port,
                        onChangePort: (newPort) {
                          setState(() {
                            _api.port = newPort;
                            _connected = false;
                            _diagDump = null;
                          });
                          _pollOnce(fetchServiceInfo: true);
                          _toast('已切换端口为 $newPort');
                        },
                        onServiceAction: _handleServiceAction,
                        onRefreshService: _refreshServiceInfo,
                        onLaunchMock: _handleLaunchMock,
                        onShutdownDaemon: () => _runAction(
                          () async {
                            await _api.shutdownDaemon();
                            if (mounted) setState(() => _connected = false);
                          },
                          okMsg: '模拟后端已安全停止',
                        ),
                        onStartTest: (dur) => _runAction(
                          () => _api.startControlledTest(durationS: dur),
                          okMsg: '已开始 ${dur.round()} 秒受控对比测试',
                        ),
                      ),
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

  Future<void> _refreshDiag() async {
    setState(() => _loadingDiag = true);
    try {
      final dump = await _api.fetchDiag();
      if (mounted) setState(() => _diagDump = dump);
    } catch (e) {
      _toast('读取寄存器失败: $e');
    } finally {
      if (mounted) setState(() => _loadingDiag = false);
    }
  }

  Future<void> _handleServiceAction(String action) async {
    await _runAction(() async {
      final msg = await _api.manageWindowsService(action);
      _toast(msg);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await _refreshServiceInfo();
      await _pollOnce(fetchServiceInfo: true);
    });
  }

  Future<void> _handleLaunchMock() async {
    await _runAction(() async {
      final msg = await _api.launchMockService();
      _toast(msg);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await _pollOnce(fetchServiceInfo: true);
    });
  }
}
