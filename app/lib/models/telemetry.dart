class ProfileOption {
  const ProfileOption({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.nominalV,
    required this.targetMa,
    required this.vindpmMv,
    required this.estW,
  });

  final String id;
  final String title;
  final String subtitle;
  final double nominalV;
  final int targetMa;
  final int vindpmMv;
  final double estW;

  factory ProfileOption.fromJson(Map<String, dynamic> j) => ProfileOption(
        id: (j['id'] ?? '5v').toString(),
        title: (j['title'] ?? '').toString(),
        subtitle: (j['subtitle'] ?? '').toString(),
        nominalV: _asDouble(j['nominal_v'], 5.0),
        targetMa: _asInt(j['target_ma'], 1800),
        vindpmMv: _asInt(j['vindpm_mv'], 4440),
        estW: _asDouble(j['est_w'], 9.0),
      );

  static const defaults = <ProfileOption>[
    ProfileOption(
      id: '5v',
      title: '5V 通用',
      subtitle: '普通 A→C / 未知头',
      nominalV: 5.0,
      targetMa: 1800,
      vindpmMv: 4440,
      estW: 9.0,
    ),
    ProfileOption(
      id: '5v-3a',
      title: '5V 3A 满载',
      subtitle: '优质 QC / 5V 3A 头',
      nominalV: 5.0,
      targetMa: 2800,
      vindpmMv: 4440,
      estW: 14.0,
    ),
    ProfileOption(
      id: '9v',
      title: '9V 诱骗',
      subtitle: 'QC 9V 诱骗线 / 低功 9V',
      nominalV: 9.0,
      targetMa: 2000,
      vindpmMv: 8190,
      estW: 18.0,
    ),
    ProfileOption(
      id: '12v',
      title: '12V 诱骗',
      subtitle: 'QC 12V 诱骗线 / 12V 输入',
      nominalV: 12.0,
      targetMa: 2000,
      vindpmMv: 10920,
      estW: 24.0,
    ),
    ProfileOption(
      id: 'pps-20w',
      title: 'PPS 20W 稳态',
      subtitle: '20W 限功 PPS 满载稳充',
      nominalV: 11.0,
      targetMa: 2048,
      vindpmMv: 9200,
      estW: 22.5,
    ),
    ProfileOption(
      id: 'pps-11v',
      title: 'PPS 11V 高功',
      subtitle: '33W+ 实标 PPS 头',
      nominalV: 11.0,
      targetMa: 3800,
      vindpmMv: 8500,
      estW: 41.8,
    ),
  ];
}

class HistoryPoint {
  const HistoryPoint({
    required this.t,
    required this.ts,
    required this.netW,
    required this.currentMa,
    required this.voltageMv,
    required this.remMah,
    required this.percent,
    required this.acl1Ma,
    required this.chgCurMa,
    required this.acok,
    required this.gpd0,
    required this.icState,
    required this.estInputW,
    this.estInputV = 0.0,
    this.vindpmMv = 0,
    this.vindpmActive = false,
    this.learnedCapMa,
    this.action = '',
  });

  final double t;
  final String ts;
  final double netW;
  final int currentMa;
  final int voltageMv;
  final int remMah;
  final int? percent;
  final int acl1Ma;
  final int chgCurMa;
  final bool acok;
  final bool gpd0;
  final int icState;
  final double estInputV;
  final double estInputW;
  final int vindpmMv;
  final bool vindpmActive;
  final int? learnedCapMa;
  final String action;

  factory HistoryPoint.fromJson(Map<String, dynamic> j) => HistoryPoint(
        t: _asDouble(j['t'], 0),
        ts: (j['ts'] ?? '').toString(),
        netW: _asDouble(j['net_w'], 0),
        currentMa: _asInt(j['current_ma'], 0),
        voltageMv: _asInt(j['voltage_mv'], 0),
        remMah: _asInt(j['rem_mah'], 0),
        percent: j['percent'] == null ? null : _asInt(j['percent'], 0),
        acl1Ma: _asInt(j['acl1_ma'], 0),
        chgCurMa: _asInt(j['chg_cur_ma'], 0),
        acok: j['acok'] == true,
        gpd0: j['gpd0'] == true,
        icState: _asInt(j['ic_state'], 0),
        estInputV: _asDouble(j['est_input_v'], 0),
        estInputW: _asDouble(j['est_input_w'], 0),
        vindpmMv: _asInt(j['vindpm_mv'], 0),
        vindpmActive: j['vindpm_active'] == true,
        learnedCapMa: j['learned_cap_ma'] == null ? null : _asInt(j['learned_cap_ma'], 0),
        action: (j['action'] ?? '').toString(),
      );
}

class DaemonEvent {
  const DaemonEvent({
    required this.ts,
    required this.level,
    required this.message,
    this.epoch = 0,
  });

  final String ts;
  final double epoch;
  final String level;
  final String message;

  factory DaemonEvent.fromJson(Map<String, dynamic> j) => DaemonEvent(
        ts: (j['ts'] ?? '').toString(),
        epoch: _asDouble(j['epoch'], 0),
        level: (j['level'] ?? 'info').toString(),
        message: (j['message'] ?? '').toString(),
      );
}

class ChargerClassification {
  const ChargerClassification({
    required this.code,
    required this.label,
    required this.detail,
    required this.tone,
  });

  final String code;
  final String label;
  final String detail;
  final String tone;

  factory ChargerClassification.fromJson(Map<String, dynamic> j) =>
      ChargerClassification(
        code: (j['code'] ?? 'unknown').toString(),
        label: (j['label'] ?? '未知状态').toString(),
        detail: (j['detail'] ?? '').toString(),
        tone: (j['tone'] ?? 'slate').toString(),
      );
}

class HotfixConfig {
  const HotfixConfig({
    required this.enabled,
    required this.profile,
    required this.targetMa,
    required this.vindpmMv,
    required this.acokWaitS,
  });

  final bool enabled;
  final String profile;
  final int targetMa;
  final int vindpmMv;
  final double acokWaitS;

  HotfixConfig copyWith({
    bool? enabled,
    String? profile,
    int? targetMa,
    int? vindpmMv,
    double? acokWaitS,
  }) =>
      HotfixConfig(
        enabled: enabled ?? this.enabled,
        profile: profile ?? this.profile,
        targetMa: targetMa ?? this.targetMa,
        vindpmMv: vindpmMv ?? this.vindpmMv,
        acokWaitS: acokWaitS ?? this.acokWaitS,
      );

  factory HotfixConfig.fromJson(Map<String, dynamic> j) => HotfixConfig(
        enabled: j['enabled'] == true,
        profile: (j['profile'] ?? '5v').toString(),
        targetMa: _asInt(j['target_ma'], 1800),
        vindpmMv: _asInt(j['vindpm_mv'], 4440),
        acokWaitS: _asDouble(j['acok_wait_s'], 3.0),
      );
}

class TestRunState {
  const TestRunState({
    required this.running,
    required this.phase,
    required this.progress,
    this.summary,
    this.lastReport,
    this.finished,
  });

  final bool running;
  final String phase;
  final double progress;
  final String? summary;
  final String? lastReport;
  final String? finished;

  factory TestRunState.fromJson(Map<String, dynamic> j) => TestRunState(
        running: j['running'] == true,
        phase: (j['phase'] ?? 'idle').toString(),
        progress: _asDouble(j['progress'], 0.0),
        summary: j['summary']?.toString(),
        lastReport: j['last_report']?.toString(),
        finished: j['finished']?.toString(),
      );
}

class WindowsServiceInfo {
  const WindowsServiceInfo({
    required this.serviceName,
    required this.displayName,
    required this.installed,
    required this.running,
    required this.state,
    this.startType = '',
    this.binPath = '',
    this.installDir = r'C:\ProgramData\FA507NVPowerConsole',
  });

  final String serviceName;
  final String displayName;
  final bool installed;
  final bool running;
  final String state;
  final String startType;
  final String binPath;
  final String installDir;

  static const unknown = WindowsServiceInfo(
    serviceName: 'FA507NVPowerService',
    displayName: 'FA507NV USB-C Power Service',
    installed: false,
    running: false,
    state: 'Unknown',
  );

  String get stateLabel {
    switch (state) {
      case 'Running':
        return '运行中';
      case 'Stopped':
        return '已停止';
      case 'StartPending':
        return '启动中';
      case 'StopPending':
        return '停止中';
      case 'NotInstalled':
        return '未安装';
      default:
        return state;
    }
  }

  factory WindowsServiceInfo.fromJson(Map<String, dynamic> j) => WindowsServiceInfo(
        serviceName: (j['service_name'] ?? j['task_name'] ?? 'FA507NVPowerService').toString(),
        displayName: (j['display_name'] ?? 'FA507NV USB-C Power Service').toString(),
        installed: j['installed'] == true,
        running: j['running'] == true || (j['state']?.toString() == 'Running'),
        state: (j['state'] ?? 'Unknown').toString(),
        startType: (j['start_type'] ?? '').toString(),
        binPath: (j['bin_path'] ?? '').toString(),
        installDir: (j['install_dir'] ?? r'C:\ProgramData\FA507NVPowerConsole').toString(),
      );
}

class PowerStatusSnapshot {
  const PowerStatusSnapshot({
    required this.version,
    required this.mode,
    required this.runtimeKind,
    required this.mockScenario,
    required this.isAdmin,
    required this.timestamp,
    required this.epoch,
    required this.uptimeS,
    required this.action,
    required this.error,
    required this.mfrId,
    required this.devId,
    required this.icIdOk,
    required this.pawnioDll,
    required this.pawnioModule,
    required this.config,
    required this.activeInjected,
    required this.appliedAcl1Ma,
    required this.learnedCapMa,
    this.pdReadMasked = false,
    this.tripped = false,
    this.tripReason = '',
    this.cooldownS = 0.0,
    this.hwVindpmEnabled = false,
    this.vindpmRelaxedMv = 0,
    this.vindpmAutoMv = 0,
    this.vbusFloorMv = 0,
    this.vindpmHoldVerified = false,
    this.it8857IntAcks = 0,
    this.faultCount120s = 0,
    this.estInputVSource = '',
    this.lastValidPdo = const {},
    required this.estInputV,
    required this.estInputW,
    required this.classification,
    required this.ec,
    required this.charger,
    required this.it8857,
    required this.battery,
    required this.interlocks,
    required this.profiles,
    required this.testState,
    required this.events,
  });

  final String version;
  final String mode;
  final String runtimeKind;
  final String? mockScenario;
  final bool isAdmin;
  final String timestamp;
  final double epoch;
  final double uptimeS;
  final String action;
  final String? error;
  final String mfrId;
  final String devId;
  final bool icIdOk;
  final String pawnioDll;
  final String pawnioModule;
  final HotfixConfig config;
  final bool activeInjected;
  final int appliedAcl1Ma;
  final int? learnedCapMa;
  final bool pdReadMasked;
  final bool tripped;
  final String tripReason;
  final double cooldownS;
  final bool hwVindpmEnabled;
  final int vindpmRelaxedMv;
  final int vindpmAutoMv;
  final int vbusFloorMv;
  final bool vindpmHoldVerified;
  final int it8857IntAcks;
  final int faultCount120s;
  final String estInputVSource;
  final Map<String, dynamic> lastValidPdo;
  final double estInputV;
  final double estInputW;
  final ChargerClassification classification;
  final Map<String, dynamic> ec;
  final Map<String, dynamic> charger;
  final Map<String, dynamic> it8857;
  final Map<String, dynamic> battery;
  final Map<String, bool> interlocks;
  final List<ProfileOption> profiles;
  final TestRunState testState;
  final List<DaemonEvent> events;

  bool get isMock => mode == 'mock';
  bool get isOfflinePreview => mode == 'replay';

  // Convenient typed telemetry accessors
  double get batNetW => _asDouble(battery['net_w'], 0.0);
  int get batCurrentMa => _asInt(battery['current_ma'], 0);
  int get batVoltageMv => _asInt(battery['voltage_mv'], 15800);
  int get batRemMah => _asInt(battery['rem_mah'], 0);
  int get batFullMah => _asInt(battery['full_mah'], 4636);
  int get batPercent {
    final p = battery['percent'];
    if (p != null) return _asInt(p, 0);
    if (batFullMah > 0) return ((batRemMah * 100) / batFullMah).round().clamp(0, 100);
    return 0;
  }

  int get chgAcl1Ma => _asInt(charger['acl1_ma'], 512);
  int get chgCurMa => _asInt(charger['chg_cur_ma'], 0);
  bool get chgAcok => charger['acok'] == true;
  bool get chgVindpmActive => charger['vindpm_active'] == true;
  bool get chgHwVindpmActive => charger['hw_vindpm_active'] == true;
  int get chgVindpmMvApprox => _asInt(charger['vindpm_mv_approx'], config.vindpmMv);
  String get chgStateLabel => (charger['state_label'] ?? '待机').toString();

  bool get ecGpd0 => ec['gpd0'] == true;
  bool get ecBarrelAc => ec['barrel_ac'] == true;
  bool get ecPdinActive => ec['pdin_active'] == true;
  int get ecPortB => _asInt(ec['port_b'], 0);
  bool get ecIsPd => (ecPortB & 0x40) != 0 || pdReadMasked;
  bool get ecIsOtg => (ecPortB & 0x08) != 0;
  int get ecActW => _asInt(ec['act_w'], 0);
  int get ecActMv => _asInt(ec['act_mv'], 0);
  int get ecActMa => _asInt(ec['act_ma'], 0);
  int get ecState05b7 => _asInt(ec['state_05b7'], 0);

  Map<String, dynamic> get activePdo {
    final livePdo = _asMap(ec['pdo']);
    if (livePdo['valid'] == true) return livePdo;
    if (lastValidPdo['valid'] == true) return lastValidPdo;
    return livePdo;
  }

  bool get pdoValid => activePdo['valid'] == true;
  int get pdoMaxMv => _asInt(activePdo['max_mv'], 0);
  int get pdoMinMv => _asInt(activePdo['min_mv'], 0);
  int get pdoMaxMa => _asInt(activePdo['max_ma'], 0);
  String get pdoType => (activePdo['type'] ?? 'none').toString();

  int get interlocksPassedCount => interlocks.values.where((v) => v).length;
  int get interlocksTotalCount => interlocks.isEmpty ? 8 : interlocks.length;

  factory PowerStatusSnapshot.fromJson(Map<String, dynamic> j) {
    final idMap = _asMap(j['isl9238c_id']);
    final pawn = _asMap(j['pawnio']);
    final ctrl = _asMap(j['controller']);
    final rawInterlocks = _asMap(j['interlocks']);
    final interlocks = <String, bool>{
      for (final e in rawInterlocks.entries) e.key: e.value == true,
    };
    final rawProfiles = (j['profiles'] as List?) ?? const [];
    final profiles = rawProfiles.isEmpty
        ? ProfileOption.defaults
        : rawProfiles
            .whereType<Map>()
            .map((e) => ProfileOption.fromJson(Map<String, dynamic>.from(e)))
            .toList();
    final rawEvents = (j['events'] as List?) ?? const [];
    return PowerStatusSnapshot(
      version: (j['version'] ?? '2.1.2').toString(),
      mode: (j['mode'] ?? 'live').toString(),
      runtimeKind: (j['runtime_kind'] ?? 'console').toString(),
      mockScenario: j['mock_scenario']?.toString(),
      isAdmin: j['is_admin'] == true,
      timestamp: (j['timestamp'] ?? '').toString(),
      epoch: _asDouble(j['epoch'], 0.0),
      uptimeS: _asDouble(j['uptime_s'], 0.0),
      action: (j['action'] ?? 'idle').toString(),
      error: j['error']?.toString(),
      mfrId: (idMap['mfr'] ?? '—').toString(),
      devId: (idMap['dev'] ?? '—').toString(),
      icIdOk: idMap['ok'] == true,
      pawnioDll: (pawn['dll'] ?? '').toString(),
      pawnioModule: (pawn['module'] ?? '').toString(),
      config: HotfixConfig.fromJson(_asMap(j['config'])),
      activeInjected: ctrl['active_injected'] == true,
      appliedAcl1Ma: _asInt(ctrl['applied_acl1_ma'], 0),
      learnedCapMa: ctrl['learned_cap_ma'] == null ? null : _asInt(ctrl['learned_cap_ma'], 0),
      pdReadMasked: ctrl['pd_read_masked'] == true,
      tripped: ctrl['tripped'] == true,
      tripReason: (ctrl['trip_reason'] ?? '').toString(),
      cooldownS: _asDouble(ctrl['cooldown_s'], 0.0),
      hwVindpmEnabled: ctrl['hw_vindpm_enabled'] == true,
      vindpmRelaxedMv: _asInt(ctrl['vindpm_relaxed_mv'], 0),
      vindpmAutoMv: _asInt(ctrl['vindpm_auto_mv'], 0),
      vbusFloorMv: _asInt(ctrl['vbus_floor_mv'], 0),
      vindpmHoldVerified: ctrl['vindpm_hold_verified'] == true,
      it8857IntAcks: _asInt(ctrl['it8857_int_acks'], 0),
      faultCount120s: _asInt(ctrl['fault_count_120s'], 0),
      estInputVSource: (ctrl['est_input_v_source'] ?? '').toString(),
      lastValidPdo: _asMap(ctrl['last_valid_pdo']),
      estInputV: _asDouble(ctrl['est_input_v'], 5.0),
      estInputW: _asDouble(ctrl['est_input_w'], 0.0),
      classification: ChargerClassification.fromJson(_asMap(j['classification'])),
      ec: _asMap(j['ec']),
      charger: _asMap(j['charger']),
      it8857: _asMap(j['it8857']),
      battery: _asMap(j['battery']),
      interlocks: interlocks,
      profiles: profiles,
      testState: TestRunState.fromJson(_asMap(j['test_state'])),
      events: rawEvents
          .whereType<Map>()
          .map((e) => DaemonEvent.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }

  /// Offline preview snapshot grounded in live FA507NV PPS 20W capture.
  static PowerStatusSnapshot sampleCapturedPps() => PowerStatusSnapshot(
        version: '2.1.2',
        mode: 'replay',
        runtimeKind: 'offline_preview',
        mockScenario: 'captured_pps_20w',
        isAdmin: false,
        timestamp: '2026-12-12 04:25:06 (实机捕获预览)',
        epoch: 1797020706.0,
        uptimeS: 858.6,
        action: 'holding',
        error: null,
        mfrId: '0x0049',
        devId: '0x000c',
        icIdOk: true,
        pawnioDll: r'C:\Program Files\PawnIO\PawnIOLib.dll',
        pawnioModule: 'embedded:LpcIO.bin',
        config: const HotfixConfig(
          enabled: true,
          profile: 'pps-20w',
          targetMa: 2048,
          vindpmMv: 9200,
          acokWaitS: 3.0,
        ),
        activeInjected: true,
        appliedAcl1Ma: 2048,
        learnedCapMa: null,
        pdReadMasked: true,
        hwVindpmEnabled: true,
        vindpmAutoMv: 0,
        vbusFloorMv: 9216,
        vindpmHoldVerified: true,
        it8857IntAcks: 86,
        estInputVSource: 'pps_inferred',
        estInputV: 10.6,
        estInputW: 21.7,
        classification: const ChargerClassification(
          code: 'patched_pps',
          label: 'PPS 合约已接管 · 2048 mA（离线预览）',
          detail: '当前为离线实机样本预览；启动系统服务后将自动切换为实时硬件遥测。',
          tone: 'emerald',
        ),
        ec: const {
          'sig_ok': true,
          'spctrl1': 0xC3,
          'spctrl1_hex': '0xc3',
          'gpd0': true,
          'pdin_active': true,
          'pd_int_high': true,
          'it8857_present': true,
          'barrel_ac': false,
          'chg_disabled': false,
          'port_b': 0xC0,
          'port_b_hex': '0xc0',
          'state_05b7': 2,
          'neg_w': 15,
          'act_w': 15,
          'act_mv': 5000,
          'act_ma': 1500,
          'r035e_noac': true,
          'r035e_hex': '0x01',
          'r03bd_hex': '0x06',
          'r1604_hex': '0xff',
          'r1605_hex': '0x9f',
          'r160a_hex': '0xfd',
          'smbus4_paused': false,
          'port_b_sink_connected': true,
          'hardware_safe_to_patch': true,
          'pdo': {
            'valid': true,
            'type': 'pps_apdo',
            'min_mv': 3300,
            'max_mv': 11000,
            'max_ma': 4500,
            'max_w': 49,
            'raw_hex': '0xc0dc215a',
          },
        },
        charger: const {
          'info1': '0xc026',
          'info2': '0x4536',
          'control0': '0x0060',
          'hw_vindpm_active': true,
          'acok': true,
          'state_bits': 1,
          'state_label': 'Boost 升压',
          'acl1_ma': 2048,
          'acl2_ma': 5372,
          'chg_cur_ma': 600,
          'max_vsys_mv': 16936,
          'acprochot_ma': 3456,
          'vindpm': '0x1b00',
          'vindpm_mv_approx': 9216,
          'vindpm_active': false,
        },
        it8857: const {'0xb0': '0x00', '0xb1': '0x03'},
        battery: const {
          'acin_flag': true,
          'os_ac_online': false,
          'current_ma': -898,
          'voltage_mv': 15920,
          'rem_mah': 4045,
          'full_mah': 4636,
          'design_mah': 5675,
          'percent': 87,
          'net_w': -14.3,
        },
        interlocks: const {
          'h2ram_signature': true,
          'i2ec_rw': true,
          'isl9238c_id': true,
          'it8857_present': true,
          'no_barrel_ac': true,
          'not_sourcing_otg': true,
          'pdin_active': true,
          'smbus4_lock_clean': true,
        },
        profiles: ProfileOption.defaults,
        testState: const TestRunState(running: false, phase: 'idle', progress: 0),
        events: const [
          DaemonEvent(
            ts: '04:23:20',
            epoch: 1797020600.0,
            level: 'ok',
            message: 'vindpm_hold_verified:vbus_ge_9216mV(probe_512mA_ok)',
          ),
          DaemonEvent(
            ts: '04:24:06',
            epoch: 1797020646.0,
            level: 'ok',
            message: 'ramped:2048mA:vindpm=0x1b00',
          ),
          DaemonEvent(
            ts: '04:24:48',
            epoch: 1797020688.0,
            level: 'info',
            message: '配置更新: 档位=pps-20w 目标=2048mA VINDPM=9200mV',
          ),
        ],
      );

  static List<HistoryPoint> sampleHistory() {
    const baseEpoch = 1797020586.0;
    const netWSeries = <double>[
      -15.6, -15.4, -15.2, -15.0, -14.9, -15.1, -14.8, -14.5, -14.3, -14.4,
      -14.2, -14.0, -13.8, -13.9, -14.1, -14.4, -14.6, -14.3, -14.2, -14.0,
      -13.7, -13.5, -13.2, -12.9, -12.7, -12.5, -12.8, -13.1, -13.5, -13.8,
      -14.0, -14.2, -14.3, -14.1, -14.3, -14.3,
    ];
    return List<HistoryPoint>.generate(netWSeries.length, (i) {
      final t = baseEpoch + i * 3.4;
      final totalSec = (4 * 3600 + 22 * 60 + 50) + (i * 3.4).round();
      final hh = (totalSec ~/ 3600) % 24;
      final mm = (totalSec % 3600) ~/ 60;
      final ss = totalSec % 60;
      final ts = '${hh.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}:${ss.toString().padLeft(2, '0')}';
      final w = netWSeries[i];
      final mv = 15950 - (i % 5) * 14 - (w < -14.8 ? 45 : 0);
      return HistoryPoint(
        t: t,
        ts: ts,
        netW: w,
        currentMa: ((w * 1000) / (mv / 1000.0)).round(),
        voltageMv: mv,
        remMah: 4045,
        percent: 87,
        acl1Ma: 2048,
        chgCurMa: 600,
        acok: true,
        gpd0: true,
        icState: 1,
        estInputV: 10.6,
        estInputW: 21.7,
        vindpmMv: 9216,
        vindpmActive: i >= 2 && i <= 5,
        action: 'holding',
      );
    });
  }
}

Map<String, dynamic> _asMap(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : const <String, dynamic>{};

int _asInt(dynamic v, int fallback) {
  if (v is int) return v;
  if (v is num) return v.round();
  return int.tryParse(v?.toString() ?? '') ?? fallback;
}

double _asDouble(dynamic v, double fallback) {
  if (v is double) return v;
  if (v is num) return v.toDouble();
  return double.tryParse(v?.toString() ?? '') ?? fallback;
}
