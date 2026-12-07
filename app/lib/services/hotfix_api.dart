import 'dart:convert';
import 'dart:io';

import '../models/telemetry.dart';

class HotfixApiClient {
  HotfixApiClient({this.host = '127.0.0.1', this.port = 18787});

  static const serviceName = 'FA507NVPowerService';

  String host;
  int port;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri(scheme: 'http', host: host, port: port, path: path, queryParameters: query);

  Future<Map<String, dynamic>> _getJson(
    String path, {
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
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
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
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

  Future<void> startControlledTest({double durationS = 15.0}) async {
    await _postJson('/api/action/test', {'duration_s': durationS});
  }

  Future<PowerStatusSnapshot> setMockScenario(String scenario) async {
    final json = await _postJson('/api/mock/scenario', {'scenario': scenario});
    return PowerStatusSnapshot.fromJson(Map<String, dynamic>.from(json['status'] as Map));
  }

  Future<void> shutdownDaemon() async {
    await _postJson('/api/action/shutdown', {});
  }

  /// Locate bundled standalone `fa507nv_power_service.exe` (works inside single-EXE bundle & installed ProgramData).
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
      '$programData${sep}FA507NVPowerConsole${sep}fa507nv_power_service.exe',
    ];
    for (final p in candidates) {
      final f = File(p);
      if (f.existsSync()) return f;
    }
    return null;
  }

  /// Query Windows SCM directly via `sc.exe` (requires ZERO UAC and works even when service is stopped).
  Future<WindowsServiceInfo> queryWindowsServiceLocal() async {
    if (!Platform.isWindows) {
      return WindowsServiceInfo.unknown;
    }
    try {
      final q = await Process.run('sc.exe', ['query', serviceName]);
      if (q.exitCode != 0) {
        return const WindowsServiceInfo(
          serviceName: serviceName,
          displayName: 'FA507NV USB-C Power Service',
          installed: false,
          running: false,
          state: 'NotInstalled',
        );
      }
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
      final qc = await Process.run('sc.exe', ['qc', serviceName]);
      if (qc.exitCode == 0) {
        final qcText = qc.stdout.toString();
        final binMatch = RegExp(r'BINARY_PATH_NAME\s*:\s*(.+)').firstMatch(qcText);
        if (binMatch != null) binPath = binMatch.group(1)!.trim();
        final stMatch = RegExp(r'START_TYPE\s*:\s*\d+\s+(\S+)').firstMatch(qcText);
        if (stMatch != null) {
          final raw = stMatch.group(1)!.trim();
          startType = raw.contains('AUTO') ? 'Automatic' : (raw.contains('DEMAND') ? 'Manual' : raw);
        }
      }
      return WindowsServiceInfo(
        serviceName: serviceName,
        displayName: 'FA507NV USB-C Power Service',
        installed: true,
        running: state == 'Running',
        state: state,
        startType: startType,
        binPath: binPath,
      );
    } catch (_) {
      return WindowsServiceInfo.unknown;
    }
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
      return '未找到 fa507nv_power_service.exe（请确认使用完整单文件版或将其放在 service 目录）';
    }
    final psExe = exe.path.replaceAll("'", "''");
    final workDir = exe.parent.path.replaceAll("'", "''");
    final argStr = action == 'install' ? '$action --port $port' : action;
    final res = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "\$p = Start-Process -FilePath '$psExe' -ArgumentList '$argStr' -WorkingDirectory '$workDir' -Verb RunAs -WindowStyle Hidden -PassThru -Wait; exit \$p.ExitCode",
    ]);
    if (res.exitCode != 0) {
      final err = res.stderr.toString().trim();
      if (err.contains('canceled') || err.contains('取消')) {
        return '已取消 UAC 授权';
      }
      return '服务操作 $action 返回退出码 ${res.exitCode}（可查看 C:\\ProgramData\\FA507NVPowerConsole\\service.log）';
    }
    final labels = <String, String>{
      'install': '已安装并启动系统服务 $serviceName（开机自动运行，无需 UAC）',
      'uninstall': '已停止并卸载系统服务 $serviceName',
      'start': '已启动系统服务 $serviceName',
      'stop': '已停止系统服务 $serviceName（EC 已自动恢复原厂状态）',
      'restart': '已重启系统服务 $serviceName',
    };
    return labels[action] ?? '操作完成: $action';
  }

  /// Launch bundled service binary in unprivileged mock mode (zero UAC, zero Python).
  Future<String> launchMockService() async {
    if (!Platform.isWindows) {
      return '仅 Windows 支持一键启动模拟后端';
    }
    final exe = findServiceExe();
    if (exe == null) {
      return '未找到 fa507nv_power_service.exe';
    }
    await Process.start(
      exe.path,
      ['run', '--mode', 'mock', '--port', '$port'],
      workingDirectory: exe.parent.path,
      mode: ProcessStartMode.detached,
    );
    return '已启动内置模拟后端 (127.0.0.1:$port · 无需 UAC)';
  }
}
