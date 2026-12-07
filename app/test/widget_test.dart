import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fa507nv_charge_ui/main.dart';
import 'package:fa507nv_charge_ui/models/telemetry.dart';

void main() {
  testWidgets('Console renders all 3 tabs cleanly in offline replay mode', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const Fa507nvPowerApp(enablePolling: false));
    await tester.pump(const Duration(milliseconds: 100));

    // Monitor tab
    expect(find.text('FA507NV USB-C Power Console'), findsOneWidget);
    expect(find.text('离线回放预览'), findsOneWidget);
    expect(find.text('一键安装并启动系统服务'), findsWidgets);
    expect(find.textContaining('2800 mA'), findsWidgets);
    expect(find.text('硬件供电链路（DA0NJSMBAD0）'), findsOneWidget);
    expect(find.text('实时电池净功率 & 电压曲线'), findsOneWidget);

    // Switch to Registers tab
    await tester.tap(find.text('寄存器'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('硬件寄存器 & 安全互锁审计'), findsOneWidget);
    expect(find.text('9B H2RAM 固件签名'), findsOneWidget);

    // Switch to Service tab
    await tester.tap(find.text('服务'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Windows 系统服务 · 受控测试 · 运行日志'), findsOneWidget);
    expect(find.text('Windows 系统服务管理'), findsOneWidget);
    expect(find.text('FA507NVPowerService'), findsWidgets);
    expect(find.text('一键受控对比测试（基线 → 爬坡 → 自动回滚）'), findsOneWidget);

    // Toggle theme dark -> light
    await tester.tap(find.byTooltip('切换浅色主题'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byTooltip('切换深色主题'), findsOneWidget);
  });

  test('PowerStatusSnapshot and WindowsServiceInfo parse JSON payloads', () {
    final snap = PowerStatusSnapshot.fromJson({
      'version': '2.0.0',
      'mode': 'live',
      'runtime_kind': 'windows_service',
      'is_admin': true,
      'timestamp': '2026-12-07 20:59:04',
      'uptime_s': 42.5,
      'action': 'holding',
      'isl9238c_id': {'ok': true, 'mfr': '0x0049', 'dev': '0x000c'},
      'pawnio': {'dll': r'C:\Program Files\PawnIO\PawnIOLib.dll', 'module': 'embedded:LpcIO.bin'},
      'config': {
        'enabled': true,
        'profile': '5v-3a',
        'target_ma': 2800,
        'vindpm_mv': 4440,
        'acok_wait_s': 3.0,
      },
      'controller': {
        'active_injected': true,
        'applied_acl1_ma': 2800,
        'learned_cap_ma': 2560,
        'est_input_v': 5.0,
        'est_input_w': 14.0,
      },
      'classification': {
        'code': 'patched_5v_qc',
        'label': 'QC / 5V 升压供电中 · 2800 mA',
        'detail': 'active',
        'tone': 'emerald',
      },
      'ec': {'gpd0': true, 'pdin_active': true, 'state_05b7': 2, 'port_b': 0x80},
      'charger': {'acok': true, 'state_bits': 1, 'state_label': 'Boost 升压', 'acl1_ma': 2800, 'chg_cur_ma': 600},
      'it8857': {'0xb0': '0x00', '0xb1': '0x01'},
      'battery': {'net_w': -36.6, 'current_ma': -2366, 'voltage_mv': 15470, 'rem_mah': 3525, 'percent': 76},
      'interlocks': {'h2ram_signature': true, 'i2ec_rw': true},
      'events': [
        {'ts': '20:58:46', 'level': 'ok', 'message': 'acok_ready_poll:5'},
      ],
    });

    expect(snap.runtimeKind, 'windows_service');
    expect(snap.pawnioModule, 'embedded:LpcIO.bin');
    expect(snap.icIdOk, isTrue);
    expect(snap.acl1Ma, 2800);
    expect(snap.learnedCapMa, 2560);

    final svc = WindowsServiceInfo.fromJson({
      'service_name': 'FA507NVPowerService',
      'installed': true,
      'running': true,
      'state': 'Running',
      'start_type': 'Automatic',
    });
    expect(svc.installed, isTrue);
    expect(svc.running, isTrue);
    expect(svc.stateLabel, '运行中');
  });
}
