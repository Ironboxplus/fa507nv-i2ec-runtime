import 'dart:convert';
import 'dart:io';

import '../models/telemetry.dart';

class HotfixApiClient {
  HotfixApiClient({this.host = '127.0.0.1', this.port = 18787});

  String host;
  int port;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri(scheme: 'http', host: host, port: port, path: path, queryParameters: query);

  Future<Map<String, dynamic>> _getJson(String path, {Map<String, String>? query, Duration timeout = const Duration(seconds: 2)}) async {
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

  Future<AutostartInfo> fetchAutostart() async {
    final json = await _getJson('/api/service/autostart', timeout: const Duration(seconds: 4));
    return AutostartInfo.fromJson(json);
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

  /// Locate sibling `backend/` or repo `src/` Python helper scripts relative to executable or CWD.
  static File? findBackendScript(String filename) {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final cwd = Directory.current;
    final candidates = <Directory>[
      Directory('${exeDir.path}${Platform.pathSeparator}backend'),
      exeDir,
      Directory('${exeDir.parent.path}${Platform.pathSeparator}src'),
      Directory('${cwd.path}${Platform.pathSeparator}backend'),
      Directory('${cwd.path}${Platform.pathSeparator}src'),
      Directory('${cwd.parent.path}${Platform.pathSeparator}src'),
      Directory('${cwd.parent.path}${Platform.pathSeparator}backend'),
    ];
    for (final dir in candidates) {
      final f = File('${dir.path}${Platform.pathSeparator}$filename');
      if (f.existsSync()) return f;
    }
    return null;
  }

  /// Launch `hotfix_service.py` (elevated via UAC for live mode, normal windowless for mock mode).
  Future<String> launchLocalDaemon({required bool mock}) async {
    if (!Platform.isWindows) {
      return '仅 Windows 支持一键启动本地守护进程';
    }
    final script = findBackendScript('hotfix_service.py');
    if (script == null) {
      return '未找到 backend/hotfix_service.py，请将它放在程序同级 backend 目录';
    }
    if (mock) {
      await Process.start(
        'python',
        [script.path, '--mode', 'mock', '--port', '$port'],
        workingDirectory: script.parent.path,
        mode: ProcessStartMode.detached,
      );
      return '已启动模拟守护进程 (127.0.0.1:$port)';
    }
    final psScript = script.path.replaceAll("'", "''");
    final workDir = script.parent.path.replaceAll("'", "''");
    await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "Start-Process -FilePath 'pythonw' -ArgumentList '\"$psScript\" --mode live --no-elevate --port $port' -WorkingDirectory '$workDir' -Verb RunAs -WindowStyle Hidden",
    ]);
    return '已请求 UAC 启动提权守护进程，请点击允许';
  }

  /// Run `install_autostart.py <action>` elevated via UAC.
  Future<String> runAutostartHelper(String action) async {
    if (!Platform.isWindows) {
      return '仅 Windows 支持计划任务自启';
    }
    const allowed = {'install', 'uninstall', 'start', 'stop'};
    if (!allowed.contains(action)) {
      throw ArgumentError('Unsupported action: $action');
    }
    final script = findBackendScript('install_autostart.py');
    if (script == null) {
      return '未找到 backend/install_autostart.py';
    }
    final psScript = script.path.replaceAll("'", "''");
    final workDir = script.parent.path.replaceAll("'", "''");
    await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "Start-Process -FilePath 'python' -ArgumentList '\"$psScript\" $action --port $port --no-pause' -WorkingDirectory '$workDir' -Verb RunAs -WindowStyle Hidden",
    ]);
    return '已请求执行计划任务操作: $action';
  }
}
