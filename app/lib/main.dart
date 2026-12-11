import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/telemetry.dart';
import 'services/hotfix_api.dart';
import 'theme/app_theme.dart';
import 'utils/power_physics.dart';
import 'widgets/causal_timeline_card.dart';
import 'widgets/controls_panel.dart';
import 'widgets/diag_drawer.dart';
import 'widgets/power_balance_card.dart';
import 'widgets/service_drawer.dart';
import 'widgets/vxi_workspace_card.dart';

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
        title: 'FA507NV 电源控制台',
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

class _UndoToastState {
  const _UndoToastState({
    required this.message,
    this.undoConfig,
  });

  final String message;
  final HotfixConfig? undoConfig;
}

class ConsoleShell extends StatefulWidget {
  const ConsoleShell({
    super.key,
    required this.enablePolling,
    required this.initialPort,
    required this.isDark,
    required this.onToggleTheme,
  });

  final bool enablePolling;
  final int initialPort;
  final bool isDark;
  final VoidCallback onToggleTheme;

  @override
  State<ConsoleShell> createState() => _ConsoleShellState();
}

class _ConsoleShellState extends State<ConsoleShell> {
  late final HotfixApiClient _api;

  bool _connected = false;
  bool _busy = false;
  bool _pollingInFlight = false;
  bool _diagLoading = false;
  int _pollCount = 0;

  PowerStatusSnapshot _snapshot = PowerStatusSnapshot.sampleCapturedPps();
  List<HistoryPoint> _history = PowerStatusSnapshot.sampleHistory();
  Map<String, dynamic>? _diagDump;
  WindowsServiceInfo _serviceInfo = WindowsServiceInfo.unknown;

  // Interactive preview overrides during V×I handle drag
  int? _previewTargetMa;
  int? _previewVindpmMv;

  // Explicit Review Mode state (freezes timeline window & syncs Power Balance + V×I)
  int? _reviewIndex;
  String? _selectedEventId;
  String? _reviewEventDetail;
  List<HistoryPoint>? _frozenHistory;

  // Right overlay drawer: null | 'service' | 'diag'
  String? _openDrawer;

  // Bottom undo toast bar
  _UndoToastState? _undoToast;
  Timer? _toastTimer;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _api = HotfixApiClient(port: widget.initialPort);
    if (widget.enablePolling) {
      _refreshServiceInfo();
      _pollOnce(fetchServiceInfo: true);
      _pollTimer = Timer.periodic(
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
    _pollTimer?.cancel();
    _toastTimer?.cancel();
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

  Future<void> _refreshDiag() async {
    if (!_connected) return;
    setState(() => _diagLoading = true);
    try {
      final dump = await _api.fetchDiag();
      if (mounted) setState(() => _diagDump = dump);
    } catch (e) {
      _showToast('读取寄存器快照失败: $e');
    } finally {
      if (mounted) setState(() => _diagLoading = false);
    }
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

  void _showToast(String message, {HotfixConfig? undoConfig}) {
    if (!mounted) return;
    _toastTimer?.cancel();
    setState(() {
      _undoToast = _UndoToastState(message: message, undoConfig: undoConfig);
    });
    _toastTimer = Timer(const Duration(seconds: 7), () {
      if (mounted) setState(() => _undoToast = null);
    });
  }

  void _enterReviewAt(int index, {TimelineEventChip? event}) {
    final baseList = _frozenHistory ?? _history;
    if (baseList.isEmpty) return;
    final clamped = index.clamp(0, baseList.length - 1);
    setState(() {
      _frozenHistory ??= List<HistoryPoint>.from(_history);
      _reviewIndex = clamped;
      _selectedEventId = event?.id;
      _reviewEventDetail = event != null ? '${event.label} · ${event.detail}' : null;
    });
  }

  void _exitReview() {
    setState(() {
      _reviewIndex = null;
      _selectedEventId = null;
      _reviewEventDetail = null;
      _frozenHistory = null;
    });
  }

  Future<void> _commitConfigChange({
    required String label,
    bool? enabled,
    String? profile,
    int? targetMa,
    int? vindpmMv,
    double? acokWaitS,
    bool allowUndo = true,
  }) async {
    final prev = _snapshot.config;
    if (!_connected) {
      // Offline preview mode updates local preview config smoothly for demonstration
      final nextCfg = prev.copyWith(
        enabled: enabled,
        profile: profile,
        targetMa: targetMa,
        vindpmMv: vindpmMv,
        acokWaitS: acokWaitS,
      );
      setState(() {
        _snapshot = PowerStatusSnapshot(
          version: _snapshot.version,
          mode: _snapshot.mode,
          runtimeKind: _snapshot.runtimeKind,
          mockScenario: _snapshot.mockScenario,
          isAdmin: _snapshot.isAdmin,
          timestamp: _snapshot.timestamp,
          epoch: _snapshot.epoch,
          uptimeS: _snapshot.uptimeS,
          action: _snapshot.action,
          error: _snapshot.error,
          mfrId: _snapshot.mfrId,
          devId: _snapshot.devId,
          icIdOk: _snapshot.icIdOk,
          pawnioDll: _snapshot.pawnioDll,
          pawnioModule: _snapshot.pawnioModule,
          config: nextCfg,
          activeInjected: nextCfg.enabled,
          appliedAcl1Ma: nextCfg.targetMa,
          learnedCapMa: _snapshot.learnedCapMa,
          pdReadMasked: _snapshot.pdReadMasked,
          tripped: _snapshot.tripped,
          tripReason: _snapshot.tripReason,
          cooldownS: _snapshot.cooldownS,
          hwVindpmEnabled: _snapshot.hwVindpmEnabled,
          vindpmRelaxedMv: _snapshot.vindpmRelaxedMv,
          vindpmAutoMv: 0,
          vbusFloorMv: _snapshot.vbusFloorMv,
          vindpmHoldVerified: _snapshot.vindpmHoldVerified,
          it8857IntAcks: _snapshot.it8857IntAcks,
          faultCount120s: _snapshot.faultCount120s,
          estInputVSource: _snapshot.estInputVSource,
          lastValidPdo: _snapshot.lastValidPdo,
          estInputV: _snapshot.estInputV,
          estInputW: _snapshot.estInputW,
          classification: _snapshot.classification,
          ec: _snapshot.ec,
          charger: {
            ..._snapshot.charger,
            'acl1_ma': nextCfg.targetMa,
            'vindpm_mv_approx': approxVindpmMv(nextCfg.vindpmMv),
          },
          it8857: _snapshot.it8857,
          battery: _snapshot.battery,
          interlocks: _snapshot.interlocks,
          profiles: _snapshot.profiles,
          testState: _snapshot.testState,
          events: _snapshot.events,
        );
      });
      _showToast('$label（离线预览）', undoConfig: allowUndo ? prev : null);
      return;
    }

    setState(() => _busy = true);
    try {
      final st = await _api.updateConfig(
        enabled: enabled,
        profile: profile,
        targetMa: targetMa,
        vindpmMv: vindpmMv,
        acokWaitS: acokWaitS,
      );
      if (!mounted) return;
      setState(() => _snapshot = st);
      _showToast(label, undoConfig: allowUndo ? prev : null);
    } catch (e) {
      _showToast('应用配置失败: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undoLastChange() async {
    final undo = _undoToast?.undoConfig;
    if (undo == null) return;
    setState(() => _undoToast = null);
    await _commitConfigChange(
      label: '已撤销至之前设定',
      enabled: undo.enabled,
      profile: undo.profile,
      targetMa: undo.targetMa,
      vindpmMv: undo.vindpmMv,
      acokWaitS: undo.acokWaitS,
      allowUndo: false,
    );
  }

  Future<void> _openAcl1Dialog(PowerEvaluation eval) async {
    final res = await showDialog<double>(
      context: context,
      builder: (_) => PrecisionAdjustDialog(
        title: '目标输入电流上限 (ACL1)',
        subtitle: '控制芯片向充电头索取的最大电流，256 mA/步递增校验稳定。',
        timing: '立即平滑爬坡 (~1–2 秒)',
        initialValue: eval.targetAcl1Ma.toDouble(),
        min: kMinAcl1Ma.toDouble(),
        max: kHardMaxMa.toDouble(),
        step: 64.0,
        formatValue: (v) => '${(v / 1000.0).toStringAsFixed(2)} A',
        snapValue: (v) => encodeAcl1Ma(v).toDouble(),
      ),
    );
    if (!mounted || res == null) return;
    final nextMa = encodeAcl1Ma(res);
    if (nextMa != _snapshot.config.targetMa) {
      await _commitConfigChange(
        label: '目标限流 → ${(nextMa / 1000.0).toStringAsFixed(2)} A · 立即平滑爬坡',
        profile: 'custom',
        targetMa: nextMa,
      );
    }
  }

  Future<void> _openVindpmDialog(PowerEvaluation eval) async {
    final res = await showDialog<double>(
      context: context,
      builder: (_) => PrecisionAdjustDialog(
        title: '掉压保护底线 (VINDPM)',
        subtitle: '口电压跌到此线时硬件收窄电流防掉电',
        timing: '立即写入芯片',
        initialValue: eval.userVindpmMv.toDouble(),
        min: kMinVindpmMv.toDouble(),
        max: kMaxVindpmMv.toDouble(),
        step: kVindpmStepMv,
        formatValue: (v) => '${(v / 1000.0).toStringAsFixed(2)} V',
        snapValue: (v) => approxVindpmMv(v).toDouble(),
      ),
    );
    if (!mounted || res == null) return;
    final nextMv = approxVindpmMv(res);
    if (nextMv != approxVindpmMv(_snapshot.config.vindpmMv)) {
      await _commitConfigChange(
        label: '掉压保护底线 → ${(nextMv / 1000.0).toStringAsFixed(2)} V · 立即写入芯片',
        profile: 'custom',
        vindpmMv: nextMv,
      );
    }
  }

  Future<void> _confirmAndRevert() async {
    final p = AppTheme.paletteOf(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.borderStrong),
        ),
        title: Text('确认恢复原厂 EC？', style: AppTheme.ui(ctx, size: 16, weight: FontWeight.w700)),
        content: Text(
          '将立即断开当前 USB-C 热补丁注入，还原 0.51 A 默认输入限流并关闭硬件 VINDPM 覆盖。如需恢复供电，重新打开右上角“热补丁”开关即可。',
          style: AppTheme.ui(ctx, size: 13, color: p.ink2, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消', style: TextStyle(color: p.ink2)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: p.critical, foregroundColor: Colors.white),
            child: const Text('确认恢复原厂'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    if (!_connected) {
      await _commitConfigChange(label: '已暂停热补丁（离线预览）', enabled: false, allowUndo: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final st = await _api.emergencyRevert();
      if (mounted) {
        setState(() => _snapshot = st);
        _showToast('已恢复原厂 EC 状态并暂停热补丁');
      }
    } catch (e) {
      _showToast('恢复原厂失败: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleResetCap() async {
    if (!_connected) {
      _showToast('离线预览模式下无活动熔断记录');
      return;
    }
    setState(() => _busy = true);
    try {
      final st = await _api.resetLearnedCap();
      if (mounted) {
        setState(() => _snapshot = st);
        _showToast('已清除过流记忆与熔断状态');
      }
    } catch (e) {
      _showToast('清除失败: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleServiceAction(String action) async {
    setState(() => _busy = true);
    try {
      final msg = await _api.manageWindowsService(action);
      await _refreshServiceInfo();
      await _pollOnce(fetchServiceInfo: true);
      if (mounted) _showToast(msg);
    } catch (e) {
      if (mounted) _showToast('服务操作失败: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleStartTest(double durationS) async {
    setState(() => _busy = true);
    try {
      await _api.startControlledTest(durationS: durationS);
      if (mounted) _showToast('已启动 ${durationS.toInt()} 秒 A/B 对比测试');
    } catch (e) {
      if (mounted) _showToast('启动对比测试失败: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleExportReport() async {
    setState(() => _busy = true);
    try {
      final path = await _api.exportReport();
      if (mounted) _showToast('已导出诊断报告: $path');
    } catch (e) {
      if (mounted) _showToast('导出报告失败: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggleDrawer(String name) {
    final next = _openDrawer == name ? null : name;
    setState(() => _openDrawer = next);
    if (next == 'service') {
      _refreshServiceInfo();
    } else if (next == 'diag') {
      _refreshDiag();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    final s = _snapshot;
    final shownHistory = _frozenHistory ?? _history;
    final isReview = _reviewIndex != null && shownHistory.isNotEmpty;
    final reviewSample = isReview
        ? shownHistory[_reviewIndex!.clamp(0, shownHistory.length - 1)]
        : null;

    final eval = evaluateSnapshot(
      s,
      reviewSample: reviewSample,
      previewTargetMa: isReview ? null : _previewTargetMa,
      previewVindpmMv: isReview ? null : _previewVindpmMv,
    );
    final eventChips = buildEventChips(s.events, shownHistory);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_openDrawer != null) {
            setState(() => _openDrawer = null);
          } else if (isReview) {
            _exitReview();
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: p.bg,
          body: Stack(
            children: [
              Column(
                children: [
                  _buildTopBar(context, s),
                  if (isReview && reviewSample != null)
                    _buildReviewBanner(context, shownHistory, reviewSample),
                  if (!_connected) _buildOfflineStrip(context),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final isNarrow = constraints.maxWidth < 960;
                        return SingleChildScrollView(
                          padding: EdgeInsets.fromLTRB(
                            isNarrow ? 12 : 20,
                            14,
                            isNarrow ? 12 : 20,
                            72,
                          ),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1320),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _buildHeadline(context, eval, isReview: isReview),
                                  const SizedBox(height: 14),
                                  // Main Diagrams 1 & 2: Power Balance + V×I Workspace
                                  if (isNarrow) ...[
                                    PowerBalanceCard(eval: eval, isReview: isReview),
                                    const SizedBox(height: 14),
                                    VxIWorkspaceCard(
                                      eval: eval,
                                      isReview: isReview,
                                      interactive: !_busy,
                                      onPreviewChanged: (ma, mv) => setState(() {
                                        _previewTargetMa = ma;
                                        _previewVindpmMv = mv;
                                      }),
                                      onCommitAcl1: (ma) => _commitConfigChange(
                                        label: '目标限流 → ${(ma / 1000.0).toStringAsFixed(2)} A · 立即平滑爬坡',
                                        profile: 'custom',
                                        targetMa: ma,
                                      ),
                                      onCommitVindpm: (mv) => _commitConfigChange(
                                        label: '掉压保护底线 → ${(mv / 1000.0).toStringAsFixed(2)} V · 立即写入芯片',
                                        profile: 'custom',
                                        vindpmMv: mv,
                                      ),
                                      onTapAcl1Handle: () => _openAcl1Dialog(eval),
                                      onTapVindpmHandle: () => _openVindpmDialog(eval),
                                    ),
                                  ] else
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          flex: 54,
                                          child: PowerBalanceCard(eval: eval, isReview: isReview),
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          flex: 46,
                                          child: VxIWorkspaceCard(
                                            eval: eval,
                                            isReview: isReview,
                                            interactive: !_busy,
                                            onPreviewChanged: (ma, mv) => setState(() {
                                              _previewTargetMa = ma;
                                              _previewVindpmMv = mv;
                                            }),
                                            onCommitAcl1: (ma) => _commitConfigChange(
                                              label: '目标限流 → ${(ma / 1000.0).toStringAsFixed(2)} A · 立即平滑爬坡',
                                              profile: 'custom',
                                              targetMa: ma,
                                            ),
                                            onCommitVindpm: (mv) => _commitConfigChange(
                                              label: '掉压保护底线 → ${(mv / 1000.0).toStringAsFixed(2)} V · 立即写入芯片',
                                              profile: 'custom',
                                              vindpmMv: mv,
                                            ),
                                            onTapAcl1Handle: () => _openAcl1Dialog(eval),
                                            onTapVindpmHandle: () => _openVindpmDialog(eval),
                                          ),
                                        ),
                                      ],
                                    ),
                                  const SizedBox(height: 14),
                                  // Main Diagram 3: Causal Timeline + Review Scrubber
                                  CausalTimelineCard(
                                    samples: shownHistory,
                                    events: eventChips,
                                    eval: eval,
                                    reviewIndex: _reviewIndex,
                                    selectedEventId: _selectedEventId,
                                    onSelectSampleIndex: (idx) => _enterReviewAt(idx),
                                    onSelectEvent: (ev) => _enterReviewAt(ev.sampleIndex, event: ev),
                                    onGoLive: _exitReview,
                                  ),
                                  const SizedBox(height: 14),
                                  // Grouped Off-Plot Controls
                                  ControlsPanel(
                                    snapshot: s,
                                    eval: eval,
                                    busy: _busy,
                                    isNarrow: isNarrow,
                                    onSelectProfile: (prof) => _commitConfigChange(
                                      label: '已切换至 ${prof.title}（${(prof.targetMa / 1000.0).toStringAsFixed(2)} A / ${(prof.vindpmMv / 1000.0).toStringAsFixed(1)} V）',
                                      profile: prof.id,
                                      targetMa: prof.targetMa,
                                      vindpmMv: prof.vindpmMv,
                                    ),
                                    onAdjustAcl1: (ma) => _commitConfigChange(
                                      label: '目标限流 → ${(ma / 1000.0).toStringAsFixed(2)} A · 立即平滑爬坡',
                                      profile: 'custom',
                                      targetMa: ma,
                                    ),
                                    onAdjustVindpm: (mv) => _commitConfigChange(
                                      label: '掉压保护底线 → ${(mv / 1000.0).toStringAsFixed(2)} V · 立即写入芯片',
                                      profile: 'custom',
                                      vindpmMv: mv,
                                    ),
                                    onTapAcl1Value: () => _openAcl1Dialog(eval),
                                    onTapVindpmValue: () => _openVindpmDialog(eval),
                                    onResetCap: _handleResetCap,
                                    onAdjustAcokWait: (sec) => _commitConfigChange(
                                      label: '导通去抖等待 → ${sec.toStringAsFixed(1)} s · 下次插拔生效',
                                      acokWaitS: sec,
                                    ),
                                    onRequestRevert: _confirmAndRevert,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),

              // Floating bottom undo toast pill
              if (_undoToast != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 18,
                  child: Center(
                    child: Material(
                      color: Colors.transparent,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        decoration: BoxDecoration(
                          color: widget.isDark ? const Color(0xFFEEF2F8) : const Color(0xFF171B22),
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.35),
                              blurRadius: 18,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _undoToast!.message,
                              style: TextStyle(
                                color: widget.isDark ? const Color(0xFF111827) : Colors.white,
                                fontSize: 12.6,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (_undoToast!.undoConfig != null) ...[
                              const SizedBox(width: 12),
                              InkWell(
                                onTap: _undoLastChange,
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: p.chip.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '撤销',
                                    style: TextStyle(
                                      color: p.chip,
                                      fontSize: 12.2,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              // Right slide-over drawer + dimmed backdrop
              if (_openDrawer != null) ...[
                Positioned.fill(
                  child: GestureDetector(
                    onTap: () => setState(() => _openDrawer = null),
                    child: Container(color: Colors.black.withValues(alpha: 0.45)),
                  ),
                ),
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  child: _openDrawer == 'service'
                      ? ServiceDrawer(
                          snapshot: s,
                          serviceInfo: _serviceInfo,
                          connected: _connected,
                          port: _api.port,
                          busy: _busy,
                          onClose: () => setState(() => _openDrawer = null),
                          onServiceAction: _handleServiceAction,
                          onStartTest: _handleStartTest,
                          onExportReport: _handleExportReport,
                          onRefreshServiceInfo: _refreshServiceInfo,
                        )
                      : DiagDrawer(
                          snapshot: s,
                          diagDump: _diagDump,
                          loading: _diagLoading,
                          onClose: () => setState(() => _openDrawer = null),
                          onRefreshDiag: _refreshDiag,
                          onCopied: () => _showToast('已复制寄存器快照 JSON'),
                        ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, PowerStatusSnapshot s) {
    final p = AppTheme.paletteOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final showSubtitle = width >= 880;
    final svcColor = _connected ? p.good : (_serviceInfo.installed ? p.warn : p.critical);
    final svcLabel = _connected
        ? (s.isMock ? '模拟服务运行中' : '服务运行中')
        : (_serviceInfo.installed ? '服务未启动' : '服务未连接');

    final passed = s.interlocksPassedCount;
    final total = s.interlocksTotalCount;
    final lockOk = passed == total;

    return Container(
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: p.chip.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: p.chip.withValues(alpha: 0.4)),
            ),
            child: Icon(Icons.electric_bolt_rounded, color: p.chip, size: 18),
          ),
          const SizedBox(width: 10),
          Text(
            'FA507NV 电源控制台',
            style: AppTheme.ui(context, size: 14.5, weight: FontWeight.w700),
          ),
          if (showSubtitle) ...[
            const SizedBox(width: 10),
            Text(
              'USB-C 供电管理与压降保护',
              style: AppTheme.ui(context, size: 12, color: p.inkMuted),
            ),
          ],
          const Spacer(),
          // Pill 1: Windows Service & A/B Test Drawer
          _topPill(
            context,
            key: const Key('top_pill_service'),
            active: _openDrawer == 'service',
            onTap: () => _toggleDrawer('service'),
            leading: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: svcColor, shape: BoxShape.circle),
            ),
            label: svcLabel,
          ),
          const SizedBox(width: 8),
          // Pill 2: Safety Interlocks & Registers Drawer
          _topPill(
            context,
            key: const Key('top_pill_diag'),
            active: _openDrawer == 'diag',
            onTap: () => _toggleDrawer('diag'),
            leading: Icon(
              lockOk ? Icons.verified_user_outlined : Icons.gpp_maybe_outlined,
              size: 14,
              color: lockOk ? p.ink2 : p.warn,
            ),
            label: '互锁 $passed/$total',
          ),
          const SizedBox(width: 6),
          IconButton(
            key: const Key('btn_toggle_theme'),
            tooltip: widget.isDark ? '切换浅色主题' : '切换深色主题',
            visualDensity: VisualDensity.compact,
            onPressed: widget.onToggleTheme,
            icon: Icon(
              widget.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              size: 18,
              color: p.ink2,
            ),
          ),
          const SizedBox(width: 6),
          Text('热补丁', style: AppTheme.ui(context, size: 12.5, weight: FontWeight.w600, color: p.ink2)),
          const SizedBox(width: 6),
          Switch(
            value: s.config.enabled,
            activeTrackColor: p.good,
            activeThumbColor: Colors.white,
            onChanged: _busy
                ? null
                : (v) => _commitConfigChange(
                      label: v ? '已开启 USB-C 热补丁 · 立即生效' : '已暂停 USB-C 热补丁 · 恢复原厂监听',
                      enabled: v,
                    ),
          ),
        ],
      ),
    );
  }

  Widget _topPill(
    BuildContext context, {
    Key? key,
    required bool active,
    required VoidCallback onTap,
    required Widget leading,
    required String label,
  }) {
    final p = AppTheme.paletteOf(context);
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: active ? p.chip.withValues(alpha: 0.16) : p.surface2,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? p.chip : p.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            leading,
            const SizedBox(width: 6),
            Text(
              label,
              style: AppTheme.ui(
                context,
                size: 12,
                weight: FontWeight.w600,
                color: active ? p.chip : p.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReviewBanner(
    BuildContext context,
    List<HistoryPoint> history,
    HistoryPoint sample,
  ) {
    final p = AppTheme.paletteOf(context);
    final secAgo = math.max(0.0, history.last.t - sample.t);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
      decoration: BoxDecoration(
        color: p.chip.withValues(alpha: 0.14),
        border: Border(bottom: BorderSide(color: p.chip.withValues(alpha: 0.35))),
      ),
      child: Row(
        children: [
          Icon(Icons.history_rounded, size: 16, color: p.chip),
          const SizedBox(width: 8),
          Text(
            '正在看 ${agoLabel(secAgo)} (${sample.ts})',
            style: AppTheme.mono(context, size: 12.2, weight: FontWeight.w700, color: p.ink),
          ),
          if (_reviewEventDetail != null) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _reviewEventDetail!,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.ui(context, size: 12, color: p.ink2),
              ),
            ),
          ] else
            const Spacer(),
          const SizedBox(width: 12),
          FilledButton(
            onPressed: _exitReview,
            style: FilledButton.styleFrom(
              backgroundColor: p.chip,
              foregroundColor: Colors.white,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('回到实时', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget _buildOfflineStrip(BuildContext context) {
    final p = AppTheme.paletteOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      decoration: BoxDecoration(
        color: p.warn.withValues(alpha: 0.12),
        border: Border(bottom: BorderSide(color: p.warn.withValues(alpha: 0.32))),
      ),
      child: Row(
        children: [
          Icon(Icons.portable_wifi_off_rounded, size: 16, color: p.warn),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '当前处于离线样本预览（未连接到 127.0.0.1:${_api.port} 后台服务）',
              overflow: TextOverflow.ellipsis,
              style: AppTheme.ui(context, size: 12, weight: FontWeight.w600, color: p.ink),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: _busy ? null : () => _pollOnce(fetchServiceInfo: true),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: p.ink,
              side: BorderSide(color: p.borderStrong),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('立即重连', style: TextStyle(fontSize: 11.8)),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _busy
                ? null
                : () => _handleServiceAction(_serviceInfo.installed ? 'start' : 'install'),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              backgroundColor: p.chip,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: Text(
              _serviceInfo.installed ? '启动系统服务' : '一键安装并启动系统服务',
              style: const TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeadline(
    BuildContext context,
    PowerEvaluation ev, {
    required bool isReview,
  }) {
    final p = AppTheme.paletteOf(context);
    final toneColor = p.forTone(ev.tone);
    final icon = ev.tone == 'critical'
        ? Icons.cancel_outlined
        : (ev.tone == 'warn'
            ? Icons.warning_amber_rounded
            : (ev.tone == 'good' ? Icons.check_circle_outline_rounded : Icons.battery_std_rounded));
    final vPrefix = ev.vbusExact ? '' : '~';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: toneColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: toneColor.withValues(alpha: 0.35)),
          ),
          child: Icon(icon, size: 19, color: toneColor),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isReview ? '回看时刻 · ${ev.headline}' : ev.headline,
                style: AppTheme.ui(context, size: 15.5, weight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _readoutChip(
                    context,
                    p.charger,
                    '输入 ${(ev.actualInputMa / 1000.0).toStringAsFixed(2)} A · '
                    '$vPrefix${ev.vbusActualV.toStringAsFixed(1)} V '
                    '(${ev.adapterRawW.toStringAsFixed(1)} W)',
                  ),
                  _readoutChip(
                    context,
                    p.chip,
                    '整机 ~${ev.systemLoadW.toStringAsFixed(1)} W',
                  ),
                  _readoutChip(
                    context,
                    p.battery,
                    '电池 ${formatSignedA(ev.batteryCurrentMa)} '
                    '(${formatSignedW(ev.batteryNetW)}) · '
                    '${(ev.batteryVoltageMv / 1000.0).toStringAsFixed(2)} V · '
                    '${ev.batteryPercent}%',
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _readoutChip(BuildContext context, Color dotColor, String text) {
    final p = AppTheme.paletteOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(text, style: AppTheme.mono(context, size: 11.6, color: p.ink2)),
      ],
    );
  }
}
