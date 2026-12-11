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
      subtitle: '安全默认 · 普通 A→C / 未知 QC 头',
      nominalV: 5.0,
      targetMa: 1800,
      vindpmMv: 4440,
      estW: 9.0,
    ),
    ProfileOption(
      id: '5v-3a',
      title: '5V 3A 满载',
      subtitle: '优质 QC / 5V 3A 头 · 已实机验证',
      nominalV: 5.0,
      targetMa: 2800,
      vindpmMv: 4440,
      estW: 14.0,
    ),
    ProfileOption(
      id: '9v',
      title: '9V 诱骗',
      subtitle: '外置 QC 9V 诱骗线 / 低功率 9V',
      nominalV: 9.0,
      targetMa: 2000,
      vindpmMv: 8190,
      estW: 18.0,
    ),
    ProfileOption(
      id: '12v',
      title: '12V 诱骗',
      subtitle: '外置 QC 12V 诱骗线 / 12V 输入',
      nominalV: 12.0,
      targetMa: 2000,
      vindpmMv: 10920,
      estW: 24.0,
    ),
    ProfileOption(
      id: 'pps-20w',
      title: 'PPS 20W 稳态',
      subtitle: '20W / 限功率 4.5A PPS 头 · 零过流稳充',
      nominalV: 11.0,
      targetMa: 1792,
      vindpmMv: 7500,
      estW: 19.7,
    ),
    ProfileOption(
      id: 'pps-11v',
      title: 'PPS 11V 高功',
      subtitle: '33W+ 实标 PPS 头 · 开硬件 VINDPM',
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
  final double estInputW;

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
        estInputW: _asDouble(j['est_input_w'], 0),
      );
}

class DaemonEvent {
  const DaemonEvent({
    required this.ts,
    required this.level,
    required this.message,
  });

  final String ts;
  final String level;
  final String message;

  factory DaemonEvent.fromJson(Map<String, dynamic> j) => DaemonEvent(
        ts: (j['ts'] ?? '').toString(),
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
    this.tripped = false,
    this.tripReason = '',
    this.cooldownS = 0.0,
    this.hwVindpmEnabled = false,
    this.vindpmRelaxedMv = 0,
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
  final bool tripped;
  final String tripReason;
  final double cooldownS;
  final bool hwVindpmEnabled;
  final int vindpmRelaxedMv;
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

  bool get gpd0 => ec['gpd0'] == true;
  bool get pdinActive => ec['pdin_active'] == true;
  bool get pdIntHigh => ec['pd_int_high'] == true;
  bool get barrelAc => ec['barrel_ac'] == true;
  bool get noacFlag => ec['r035e_noac'] == true;
  int get ecState => _asInt(ec['state_05b7'], 0);
  int get negW => _asInt(ec['neg_w'], 0);
  int get actW => _asInt(ec['act_w'], 0);
  int get actMv => _asInt(ec['act_mv'], 0);
  int get actMa => _asInt(ec['act_ma'], 0);
  int get portB => _asInt(ec['port_b'], 0);

  bool get acok => charger['acok'] == true;
  int get icStateBits => _asInt(charger['state_bits'], 0);
  String get icStateLabel => (charger['state_label'] ?? '—').toString();
  int get acl1Ma => _asInt(charger['acl1_ma'], 0);
  int? get acl2Ma => charger['acl2_ma'] == null ? null : _asInt(charger['acl2_ma'], 0);
  int get chgCurMa => _asInt(charger['chg_cur_ma'], 0);
  int? get maxVsysMv => charger['max_vsys_mv'] == null ? null : _asInt(charger['max_vsys_mv'], 0);
  int? get acprochotMa => charger['acprochot_ma'] == null ? null : _asInt(charger['acprochot_ma'], 0);
  int get vindpmMvApprox => _asInt(charger['vindpm_mv_approx'], 4096);
  String get info1Hex => (charger['info1'] ?? '—').toString();
  String get info2Hex => (charger['info2'] ?? '—').toString();
  String get vindpmHex => (charger['vindpm'] ?? '—').toString();
  String get control0Hex => (charger['control0'] ?? '—').toString();
  bool get hwVindpmActive => charger['hw_vindpm_active'] == true;

  double get netW => _asDouble(battery['net_w'], 0.0);
  int get currentMa => _asInt(battery['current_ma'], 0);
  int get voltageMv => _asInt(battery['voltage_mv'], 0);
  int get remMah => _asInt(battery['rem_mah'], 0);
  int? get fullMah => battery['full_mah'] == null ? null : _asInt(battery['full_mah'], 0);
  int? get designMah => battery['design_mah'] == null ? null : _asInt(battery['design_mah'], 0);
  int? get percent => battery['percent'] == null ? null : _asInt(battery['percent'], 0);
  bool? get osAcOnline => battery['os_ac_online'] as bool?;

  bool get isMock => mode == 'mock';

  factory PowerStatusSnapshot.fromJson(Map<String, dynamic> j) {
    final ic = _asMap(j['isl9238c_id']);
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
      version: (j['version'] ?? '2.1.0').toString(),
      mode: (j['mode'] ?? 'live').toString(),
      runtimeKind: (j['runtime_kind'] ?? 'console').toString(),
      mockScenario: j['mock_scenario']?.toString(),
      isAdmin: j['is_admin'] == true,
      timestamp: (j['timestamp'] ?? '').toString(),
      uptimeS: _asDouble(j['uptime_s'], 0),
      action: (j['action'] ?? 'idle').toString(),
      error: j['error']?.toString(),
      mfrId: (ic['mfr'] ?? '—').toString(),
      devId: (ic['dev'] ?? '—').toString(),
      icIdOk: ic['ok'] == true,
      pawnioDll: (pawn['dll'] ?? '—').toString(),
      pawnioModule: (pawn['module'] ?? '—').toString(),
      config: HotfixConfig.fromJson(_asMap(j['config'])),
      activeInjected: ctrl['active_injected'] == true,
      appliedAcl1Ma: _asInt(ctrl['applied_acl1_ma'], 0),
      learnedCapMa: ctrl['learned_cap_ma'] == null ? null : _asInt(ctrl['learned_cap_ma'], 0),
      tripped: ctrl['tripped'] == true,
      tripReason: (ctrl['trip_reason'] ?? '').toString(),
      cooldownS: _asDouble(ctrl['cooldown_s'], 0.0),
      hwVindpmEnabled: ctrl['hw_vindpm_enabled'] == true,
      vindpmRelaxedMv: _asInt(ctrl['vindpm_relaxed_mv'], 0),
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

  /// Replay sample grounded in actual FA507NV.318 live QC 2800mA capture (`hotfix-qc-2800.json`).
  static PowerStatusSnapshot sampleCapturedQc() => PowerStatusSnapshot(
        version: '2.1.0',
        mode: 'replay',
        runtimeKind: 'offline_preview',
        mockScenario: 'captured_qc_2800ma',
        isAdmin: false,
        timestamp: '2026-12-07 20:59:04 (实机录屏回放)',
        uptimeS: 20.0,
        action: 'holding',
        error: null,
        mfrId: '0x0049',
        devId: '0x000c',
        icIdOk: true,
        pawnioDll: r'C:\Program Files\PawnIO\PawnIOLib.dll',
        pawnioModule: 'embedded:LpcIO.bin',
        config: const HotfixConfig(
          enabled: true,
          profile: '5v-3a',
          targetMa: 2800,
          vindpmMv: 4440,
          acokWaitS: 3.0,
        ),
        activeInjected: true,
        appliedAcl1Ma: 2800,
        learnedCapMa: null,
        estInputV: 5.0,
        estInputW: 14.0,
        classification: const ChargerClassification(
          code: 'patched_5v_qc',
          label: 'QC / 5V 升压供电中 · 2800 mA（离线预览）',
          detail: '基于 FA507NV.318 实机捕获样本展示；启动提权守护进程后立即切为实时硬件数据。',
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
          'port_b': 0x80,
          'port_b_hex': '0x80',
          'state_05b7': 2,
          'neg_w': 15,
          'act_w': 15,
          'act_mv': 5000,
          'act_ma': 1500,
          'flags_03b7': 0x06,
          'flags_03b7_hex': '0x06',
          'r035e_noac': true,
          'r035e_hex': '0x01',
          'r03bd_hex': '0x06',
          'r1604_hex': '0xbf',
          'r1605_hex': '0x9f',
          'r160a_hex': '0xff',
          'smbus4_paused': false,
        },
        charger: const {
          'info1': '0xc026',
          'info2': '0x4536',
          'acok': true,
          'state_bits': 1,
          'state_label': 'Boost 升压',
          'acl1_ma': 2800,
          'acl2_ma': 6080,
          'chg_cur_ma': 600,
          'max_vsys_mv': 16936,
          'acprochot_ma': 4736,
          'vindpm': '0x0d00',
          'vindpm_mv_approx': 4437,
        },
        it8857: const {'0xb0': '0x00', '0xb1': '0x01'},
        battery: const {
          'acin_flag': true,
          'current_ma': -2366,
          'rem_mah': 3525,
          'full_mah': 4630,
          'design_mah': 5845,
          'voltage_mv': 15470,
          'net_w': -36.60,
          'percent': 76,
          'os_ac_online': false,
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
        testState: const TestRunState(
          running: false,
          phase: 'done',
          progress: 1.0,
          summary: 'ACL1=2800mA · 净功率 -49.3W → -36.6W (+12.7W) · Vbat峰值 +234mV',
        ),
        events: const [
          DaemonEvent(ts: '20:58:45', level: 'info', message: 'inject_soft_start_15w'),
          DaemonEvent(ts: '20:58:46', level: 'ok', message: 'acok_ready_poll:5 (1.25s)'),
          DaemonEvent(ts: '20:58:50', level: 'ok', message: 'ramped:2800mA:vindpm=0x0d00'),
        ],
      );

  static List<HistoryPoint> sampleCapturedHistory() {
    const raw = <(String, double, int, int, int, bool)>[
      ('20:58:41', -49.15, -3238, 15180, 512, false),
      ('20:58:42', -49.29, -3238, 15221, 512, false),
      ('20:58:43', -49.67, -3243, 15316, 512, false),
      ('20:58:44', -49.37, -3224, 15312, 512, false),
      ('20:58:45', -49.16, -3211, 15310, 512, false),
      ('20:58:46', -48.61, -3184, 15266, 768, true),
      ('20:58:47', -48.78, -3180, 15340, 1024, true),
      ('20:58:48', -48.84, -3180, 15357, 1536, true),
      ('20:58:49', -48.24, -3145, 15394, 2048, true),
      ('20:58:50', -47.86, -3104, 15420, 2800, true),
      ('20:58:52', -45.91, -2967, 15474, 2800, true),
      ('20:58:53', -43.75, -2827, 15477, 2800, true),
      ('20:58:55', -42.88, -2773, 15465, 2800, true),
      ('20:58:56', -41.22, -2664, 15473, 2800, true),
      ('20:58:58', -40.46, -2613, 15484, 2800, true),
      ('20:58:59', -39.06, -2524, 15477, 2800, true),
      ('20:59:01', -37.86, -2442, 15502, 2800, true),
      ('20:59:02', -37.39, -2415, 15481, 2800, true),
      ('20:59:04', -36.60, -2366, 15470, 2800, true),
    ];
    return [
      for (var i = 0; i < raw.length; i++)
        HistoryPoint(
          t: i.toDouble(),
          ts: raw[i].$1,
          netW: raw[i].$2,
          currentMa: raw[i].$3,
          voltageMv: raw[i].$4,
          remMah: 3541 - i,
          percent: 76,
          acl1Ma: raw[i].$5,
          chgCurMa: raw[i].$6 ? 600 : 0,
          acok: raw[i].$6,
          gpd0: raw[i].$6,
          icState: raw[i].$6 ? 1 : 0,
          estInputW: raw[i].$6 ? raw[i].$5 * 5.0 / 1000.0 : 0.0,
        ),
    ];
  }
}

Map<String, dynamic> _asMap(dynamic v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return Map<String, dynamic>.from(v);
  return <String, dynamic>{};
}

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
