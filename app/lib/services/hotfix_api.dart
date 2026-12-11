import 'dart:convert';
import 'dart:io';

import '../models/telemetry.dart';

class HotfixApiClient {
  HotfixApiClient({this.host = '127.0.0.1', this.port = 18787});

  static const serviceName = 'FA507NVPowerService';
  static const serviceCandidates = <String>[
    'FA507NVPowerService',
    'FA507NVPowerSvc',
  ];

  String host;
  int port;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri(scheme: 'http', host: host, port: port, path: path, queryParameters: query);

  HttpClient _createClient(Duration timeout) {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = (_) => 'DIRECT';
    return client;
  }

  Future<Map<String, dynamic>> _getJson(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final client = _createClient(timeout);
    try {
      final req = await client.getUrl(_uri(path, query)).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Unexpected non-object JSON response');
      }
      if (res.statusCode >= 400) {
        throw HttpException(decoded['error']?.toString() ?? 'HTTP ${res.statusCode}');
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final client = _createClient(const Duration(seconds: 2));
    try {
      final req = await client.postUrl(_uri(path)).timeout(timeout);
      final bytes = utf8.encode(jsonEncode(payload));
      req.headers.contentType = ContentType.json;
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Unexpected non-object JSON response');
      }
      if (res.statusCode >= 400) {
        throw HttpException(decoded['error']?.toString() ?? 'HTTP ${res.statusCode}');
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
  }

  Future<PowerStatusSnapshot> fetchStatus() async {
    final json = await _getJson('/api/status');
    return PowerStatusSnapshot.fromJson(json);
  }

  Future<List<HistoryPoint>> fetchHistory({int limit = 180}) async {
    final json = await _getJson('/api/history', query: {'limit': '$limit'});
    final list = (json['samples'] as List?) ?? const [];
    return list
        .whereType<Map>()
        .map((e) => HistoryPoint.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<Map<String, dynamic>> fetchDiag() =>
      _getJson('/api/diag', timeout: const Duration(seconds: 5));

  Future<WindowsServiceInfo> fetchServiceInfoRemote() async {
    final json = await _getJson('/api/service/info', timeout: const Duration(seconds: 3));
    return WindowsServiceInfo.fromJson(json);
  }

  Future<PowerStatusSnapshot> updateConfig({
    bool? enabled,
    String? profile,
    int? targetMa,
    int? vindpmMv,
    double? acokWaitS,
  }) async {
    final body = <String, dynamic>{};
    if (enabled != null) body['enabled'] = enabled;
    if (profile != null) body['profile'] = profile;
    if (targetMa != null) body['target_ma'] = targetMa;
    if (vindpmMv != null) body['vindpm_mv'] = vindpmMv;
    if (acokWaitS != null) body['acok_wait_s'] = acokWaitS;
    final json = await _postJson('/api/config', body);
    return PowerStatusSnapshot.fromJson(Map<String, dynamic>.from(json['status'] as Map));
  }

  Future<PowerStatusSnapshot> emergencyRevert() async {
    final json = await _postJson('/api/action/revert', {});
    return PowerStatusSnapshot.fromJson(Map<String, dynamic>.from(json['status'] as Map));
  }

  Future<PowerStatusSnapshot> resetLearnedCap() async {
    final json = await _postJson('/api/action/reset-cap', {});
    return PowerStatusSnapshot.fromJson(Map<String, dynamic>.from(json['status'] as Map));
  }

  Future<String> exportReport() async {
    final json = await _postJson('/api/action/export', {});
    return (json['path'] ?? json['filename'] ?? 'saved').toString();
  }

  Future<void> startControlledTest({double durationS = 20.0}) async {
    await _postJson('/api/action/test', {'duration_s': durationS});
  }

  Future<PowerStatusSnapshot> setMockScenario(String scenario) async {
    final json = await _postJson('/api/mock/scenario', {'scenario': scenario});
    return PowerStatusSnapshot.fromJson(Map<String, dynamic>.from(json['status'] as Map));
  }

  Future<void> shutdownDaemon() async {
    await _postJson('/api/action/shutdown', {});
  }

  /// Locate bundled standalone `fa507nv_power_service.exe` (works inside bundle & ProgramData).
  static File? findServiceExe() {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final cwd = Directory.current;
    final sep = Platform.pathSeparator;
    final programData = Platform.environment['ProgramData'] ?? r'C:\ProgramData';
    final candidates = <String>[
      '${exeDir.path}${sep}service${sep}fa507nv_power_service.exe',
      '${exeDir.path}${sep}fa507nv_power_service.exe',
      '${cwd.path}${sep}service${sep}fa507nv_power_service.exe',
      '${cwd.path}${sep}fa507nv_power_service.exe',
      '${cwd.parent.path}${sep}dist${sep}service${sep}fa507nv_power_service.exe',
      '$programData${sep}FA507NVPowerConsole${sep}fa507nv_power_service_v2.exe',
      '$programData${sep}FA507NVPowerConsole${sep}fa507nv_power_service.exe',
    ];
    for (final p in candidates) {
      final f = File(p);
      if (f.existsSync()) return f;
    }
    return null;
  }

  /// Query Windows SCM directly via `sc.exe` (ZERO UAC, probes both FA507NVPowerService & FA507NVPowerSvc).
  Future<WindowsServiceInfo> queryWindowsServiceLocal() async {
    if (!Platform.isWindows) {
      return WindowsServiceInfo.unknown;
    }
    WindowsServiceInfo? fallback;
    for (final candidate in serviceCandidates) {
      try {
        final q = await Process.run('sc.exe', ['query', candidate]);
        if (q.exitCode != 0) continue;
        final out = q.stdout.toString();
        var state = 'Stopped';
        if (out.contains('RUNNING') || out.contains('4  ')) {
          state = 'Running';
        } else if (out.contains('START_PENDING') || out.contains('2  ')) {
          state = 'StartPending';
        } else if (out.contains('STOP_PENDING') || out.contains('3  ')) {
          state = 'StopPending';
        }

        var binPath = '';
        var startType = '';
        final qc = await Process.run('sc.exe', ['qc', candidate]);
        if (qc.exitCode == 0) {
          final qcText = qc.stdout.toString();
          final binMatch = RegExp(r'BINARY_PATH_NAME\s*:\s*(.+)').firstMatch(qcText);
          if (binMatch != null) binPath = binMatch.group(1)!.trim();
          final stMatch = RegExp(r'START_TYPE\s*:\s*\d+\s+(\S+)').firstMatch(qcText);
          if (stMatch != null) {
            final raw = stMatch.group(1)!.trim();
            startType = raw.contains('AUTO')
                ? 'Automatic'
                : (raw.contains('DEMAND') ? 'Manual' : raw);
          }
        }
        final info = WindowsServiceInfo(
          serviceName: candidate,
          displayName: 'FA507NV USB-C Power Service',
          installed: true,
          running: state == 'Running',
          state: state,
          startType: startType,
          binPath: binPath,
        );
        if (info.running) return info;
        fallback ??= info;
      } catch (_) {}
    }
    if (fallback != null) return fallback;
    return const WindowsServiceInfo(
      serviceName: serviceName,
      displayName: 'FA507NV USB-C Power Service',
      installed: false,
      running: false,
      state: 'NotInstalled',
    );
  }

  /// Invoke `fa507nv_power_service.exe <action>` elevated via UAC and wait for completion.
  Future<String> manageWindowsService(String action) async {
    if (!Platform.isWindows) {
      return '仅 Windows 支持系统服务管理';
    }
    const allowed = {'install', 'uninstall', 'start', 'stop', 'restart'};
    if (!allowed.contains(action)) {
      throw ArgumentError('Unsupported service action: $action');
    }
    final exe = findServiceExe();
    if (exe == null) {
      throw StateError('未找到 fa507nv_power_service.exe，请确保与客户端在同一目录或重新下载发行包。');
    }

    final escapedExe = exe.path.replaceAll("'", "''");
    final args = action == 'install' ? "'install','--port','$port'" : "'$action'";
    final ps =
        "\$p = Start-Process -FilePath '$escapedExe' -ArgumentList @($args) -Verb RunAs -Wait -PassThru; exit \$p.ExitCode";

    final res = await Process.run(
      'powershell.exe',
      ['-NoProfile', '-WindowStyle', 'Hidden', '-Command', ps],
    );
    if (res.exitCode != 0) {
      final err = res.stderr.toString().trim();
      throw StateError(err.isEmpty ? '服务操作退出码 ${res.exitCode}（可能取消了 UAC 授权）' : err);
    }

    const labels = {
      'install': '已安装并启动 Windows 后台服务（开机自启）',
      'uninstall': '已卸载 Windows 后台服务',
      'start': '已启动 Windows 后台服务',
      'stop': '已停止 Windows 后台服务',
      'restart': '已重启 Windows 后台服务',
    };
    return labels[action]!;
  }
}
