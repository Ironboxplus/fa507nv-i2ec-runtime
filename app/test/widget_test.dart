import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fa507nv_charge_ui/main.dart';
import 'package:fa507nv_charge_ui/models/telemetry.dart';

void main() {
  testWidgets('Redesigned single-page console renders core visualizations and drawers', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const Fa507nvPowerApp(enablePolling: false));
    await tester.pump(const Duration(milliseconds: 100));

    // Top bar & single-page architecture (no legacy NavigationRail)
    expect(find.text('FA507NV 电源控制台'), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('实时功率平衡'), findsOneWidget);
    expect(find.text('压降与掉压保护工作区'), findsOneWidget);
    expect(find.text('输入档位与限流设定'), findsOneWidget);
    expect(find.text('保护机制与安全回退'), findsOneWidget);
    expect(find.text('一键安装并启动系统服务'), findsWidgets);

    // Open Service Drawer via top pill
    await tester.tap(find.byKey(const Key('top_pill_service')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('后台服务与对比测试'), findsOneWidget);
    expect(find.text('一键受控对比测试 (A/B 验证)'), findsOneWidget);

    // Switch to Diag Drawer via top pill (close first, then open diag)
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('top_pill_diag')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('硬件互锁与寄存器诊断'), findsOneWidget);
    expect(find.text('8 项安全互锁 (Fail-Closed)'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump(const Duration(milliseconds: 100));

    // Enter & exit Review Mode via event chip
    expect(find.text('实时跟随最新'), findsOneWidget);
    await tester.tap(find.text('确认高电压底线稳压'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('回看模式 · 已冻结'), findsOneWidget);
    expect(find.text('回到实时'), findsOneWidget);
    await tester.tap(find.text('回到实时'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('实时跟随最新'), findsOneWidget);

    // Tap VINDPM handle -> opens precision adjustment dialog
    await tester.tap(find.byKey(const Key('vxi_handle_vindpm')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('掉压保护底线 (VINDPM)'), findsWidgets);
    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Drag ACL1 handle horizontally -> must commit new value (not snap back!) and show undo toast
    await tester.drag(find.byKey(const Key('vxi_handle_acl1')), const Offset(80, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('撤销'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pump(const Duration(milliseconds: 100));

    // Drag VINDPM handle vertically -> must also commit and show undo toast
    await tester.drag(find.byKey(const Key('vxi_handle_vindpm')), const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('撤销'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pump(const Duration(milliseconds: 100));

    // Toggle theme (dark -> light) cleanly
    await tester.tap(find.byKey(const Key('btn_toggle_theme')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('实时功率平衡'), findsOneWidget);
  });

  testWidgets('Compact narrow 760px layout stacks cleanly without overflow', (tester) async {
    tester.view.physicalSize = const Size(760, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const Fa507nvPowerApp(enablePolling: false));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('实时功率平衡'), findsOneWidget);
    expect(find.text('压降与掉压保护工作区'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('PowerStatusSnapshot and HistoryPoint parse v2.1.2 fields cleanly', () {
    final snap = PowerStatusSnapshot.fromJson({
      'version': '2.1.2',
      'mode': 'live',
      'runtime_kind': 'windows_service',
      'is_admin': true,
      'timestamp': '2026-12-12 05:00:00',
      'epoch': 1797022800.0,
      'uptime_s': 42.5,
      'action': 'holding',
      'isl9238c_id': {'mfr': '0x0049', 'dev': '0x000c', 'ok': true},
      'pawnio': {'dll': 'PawnIOLib.dll', 'module': 'embedded:LpcIO.bin'},
      'config': {
        'enabled': true,
        'profile': 'pps-20w',
        'target_ma': 2048,
        'vindpm_mv': 9200,
        'acok_wait_s': 3.0,
      },
      'controller': {
        'active_injected': true,
        'pd_read_masked': true,
        'hw_vindpm_enabled': true,
        'applied_acl1_ma': 2048,
        'learned_cap_ma': null,
        'vindpm_auto_mv': 0,
        'vbus_floor_mv': 9216,
        'vindpm_hold_verified': true,
        'it8857_int_acks': 12,
        'est_input_v': 11.0,
        'est_input_v_source': 'pps_inferred',
        'est_input_w': 22.5,
      },
      'classification': {
        'code': 'patched_pps',
        'label': 'PPS 合约已接管 · 2048 mA',
        'detail': 'ok',
        'tone': 'emerald',
      },
      'ec': {'gpd0': true, 'pdin_active': true, 'port_b': 0xC0},
      'charger': {'acl1_ma': 2048, 'acok': true, 'vindpm_mv_approx': 9216, 'vindpm_active': false},
      'battery': {'net_w': -12.0, 'current_ma': -750, 'voltage_mv': 15900, 'percent': 84},
      'interlocks': {'h2ram_signature': true, 'i2ec_rw': true},
      'test_state': {'running': false, 'phase': 'idle', 'progress': 0.0},
      'events': const [],
    });

    expect(snap.version, '2.1.2');
    expect(snap.vindpmHoldVerified, isTrue);
    expect(snap.vbusFloorMv, 9216);
    expect(snap.estInputVSource, 'pps_inferred');
    expect(snap.estInputW, 22.5);
    expect(snap.it8857IntAcks, 12);

    final pt = HistoryPoint.fromJson({
      't': 1797022800.0,
      'ts': '05:00:00',
      'net_w': -12.0,
      'current_ma': -750,
      'voltage_mv': 15900,
      'rem_mah': 3900,
      'percent': 84,
      'acl1_ma': 2048,
      'chg_cur_ma': 600,
      'acok': true,
      'gpd0': true,
      'ic_state': 1,
      'est_input_v': 11.0,
      'est_input_w': 22.5,
      'vindpm_mv': 9216,
      'vindpm_active': true,
      'learned_cap_ma': 1920,
      'action': 'holding',
    });
    expect(pt.vindpmMv, 9216);
    expect(pt.vindpmActive, isTrue);
    expect(pt.learnedCapMa, 1920);
    expect(pt.estInputV, 11.0);
  });
}
