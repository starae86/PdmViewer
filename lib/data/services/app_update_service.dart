import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';
import 'local_diagnostics.dart';

class AppUpdateResult {
  const AppUpdateResult({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseUrl,
    required this.notes,
  });

  final String currentVersion;
  final String latestVersion;
  final Uri releaseUrl;
  final String notes;

  bool get hasUpdate =>
      AppUpdateService.parseVersion(latestVersion) >
      AppUpdateService.parseVersion(currentVersion);
}

class AppUpdateException implements Exception {
  const AppUpdateException(this.message);

  final String message;
}

class AppUpdateService {
  AppUpdateService({
    Uri? endpoint,
    Uri? fallbackEndpoint,
    Future<String> Function()? readVersion,
    this.timeout = const Duration(seconds: 8),
  }) : endpoint =
           endpoint ??
           Uri.parse(
             'https://api.github.com/repos/starae86/PdmViewer/releases/latest',
           ),
       fallbackEndpoint =
           fallbackEndpoint ??
           (endpoint == null
               ? Uri.parse(
                   'https://gitee.com/api/v5/repos/starae86/PdmViewer/releases/latest',
                 )
               : null),
       _readVersion = readVersion ?? _installedVersion;

  static final releasesUrl = Uri.parse(
    'https://github.com/starae86/PdmViewer/releases',
  );
  final Uri endpoint;
  final Uri? fallbackEndpoint;
  final Future<String> Function() _readVersion;
  final Duration timeout;
  static final Set<AppUpdateService> _running = {};
  final Set<HttpClient> _clients = {};
  int _generation = 0;

  void cancel() {
    _generation++;
    for (final client in _clients.toList()) {
      client.close(force: true);
    }
    _clients.clear();
    LocalDiagnostics.instance.info('update.cancel');
  }

  static void cancelAll() {
    LocalDiagnostics.instance.info(
      'update.cancelAll active=${_running.length}',
    );
    for (final service in _running.toList()) {
      service.cancel();
    }
  }

  void _checkActive(int generation) {
    if (generation != _generation) throw const AppUpdateException('检查更新已取消。');
  }

  static Future<String> _installedVersion() async =>
      (await PackageInfo.fromPlatform()).version;

  static Version parseVersion(String value) => Version.parse(
    value.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first,
  );

  Future<AppUpdateResult> check() async {
    final generation = _generation;
    _running.add(this);
    try {
      return await _check(generation);
    } finally {
      _running.remove(this);
    }
  }

  Future<AppUpdateResult> _check(int generation) async {
    late String current;
    try {
      current = await _readVersion().timeout(timeout);
      parseVersion(current);
    } catch (_) {
      throw const AppUpdateException('无法读取当前应用版本，请重启应用后重试。');
    }
    _checkActive(generation);
    try {
      final result = await _attempt(endpoint, current, gitee: false);
      _checkActive(generation);
      return result;
    } catch (_) {
      _checkActive(generation);
      final fallback = fallbackEndpoint;
      if (fallback == null) rethrow;
      final result = await _attempt(fallback, current, gitee: true);
      _checkActive(generation);
      return result;
    }
  }

  Future<AppUpdateResult> _attempt(
    Uri endpoint,
    String current, {
    required bool gitee,
  }) async {
    final securityContext = SecurityContext(withTrustedRoots: true)
      ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_2;
    final client = HttpClient(context: securityContext)
      ..connectionTimeout = timeout;
    _clients.add(client);
    final watch = Stopwatch()..start();
    LocalDiagnostics.instance.info(
      'update.request.begin host=${endpoint.host} minTls=1.2',
    );
    try {
      return await _fetch(
        client,
        current,
        endpoint: endpoint,
        gitee: gitee,
      ).timeout(timeout);
    } catch (error, stack) {
      final code = switch (error) {
        TlsException e => e.osError?.errorCode,
        SocketException e => e.osError?.errorCode,
        _ => null,
      };
      LocalDiagnostics.instance.error(
        'update.request.failed host=${endpoint.host} osCode=$code',
        error,
        stack,
      );
      if (error is AppUpdateException) rethrow;
      if (error is TimeoutException) {
        throw const AppUpdateException('检查更新超时，请检查网络后重试。');
      }
      if (error is IOException) {
        throw const AppUpdateException('无法连接 GitHub，请检查网络后重试。');
      }
      throw const AppUpdateException('无法解析更新信息，请前往发布页面查看。');
    } finally {
      client.close(force: true);
      _clients.remove(client);
      LocalDiagnostics.instance.info(
        'update.request.closed host=${endpoint.host} elapsedMs=${watch.elapsedMilliseconds}',
      );
    }
  }

  Future<AppUpdateResult> _fetch(
    HttpClient client,
    String current, {
    required Uri endpoint,
    required bool gitee,
  }) async {
    final request = await client.getUrl(endpoint);
    // A redirected API request must not silently leave the configured endpoint.
    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader, 'PdmViewer/$current');
    request.headers.set(
      HttpHeaders.acceptHeader,
      gitee ? 'application/json' : 'application/vnd.github+json',
    );
    if (!gitee) request.headers.set('X-GitHub-Api-Version', '2022-11-28');
    final response = await request.close();
    LocalDiagnostics.instance.info(
      'update.response host=${endpoint.host} status=${response.statusCode}',
    );
    if (response.statusCode == 404) {
      throw const AppUpdateException('未找到正式发布版本，请前往发布页面查看。');
    }
    if (response.statusCode == 403 || response.statusCode == 429) {
      throw const AppUpdateException('GitHub 请求受限，请稍后重试或前往发布页面查看。');
    }
    if (response.statusCode != 200) {
      throw const AppUpdateException('GitHub 更新服务暂不可用，请稍后重试。');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 1024 * 1024) {
        throw const AppUpdateException('无法解析更新信息，请前往发布页面查看。');
      }
      bytes.add(chunk);
    }
    final data = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (data is! Map<String, dynamic> ||
        (gitee
            ? data['draft'] == true || data['prerelease'] == true
            : data['draft'] != false || data['prerelease'] != false)) {
      throw const AppUpdateException('无法解析更新信息，请前往发布页面查看。');
    }
    final tag = data['tag_name'];
    final url = data['html_url'];
    final notes = data['body'];
    if (tag is! String ||
        (!gitee && url is! String) ||
        (url != null && url is! String) ||
        (notes != null && notes is! String)) {
      throw const AppUpdateException('无法解析更新信息，请前往发布页面查看。');
    }
    final version = parseVersion(tag);
    if (version.isPreRelease) {
      throw const AppUpdateException('未找到正式发布版本，请前往发布页面查看。');
    }
    final releaseUrl = Uri.parse(
      gitee && (url == null || (url as String).isEmpty)
          ? 'https://gitee.com/starae86/PdmViewer/releases/tag/${Uri.encodeComponent(tag)}'
          : url as String,
    );
    if (releaseUrl.scheme != 'https' ||
        releaseUrl.host != (gitee ? 'gitee.com' : 'github.com') ||
        releaseUrl.userInfo.isNotEmpty ||
        releaseUrl.hasPort ||
        !releaseUrl.path.toLowerCase().startsWith(
          '/starae86/pdmviewer/releases/',
        )) {
      throw const AppUpdateException('无法解析更新信息，请前往发布页面查看。');
    }
    final text = (notes as String? ?? '').trim();
    return AppUpdateResult(
      currentVersion: current,
      latestVersion: tag,
      releaseUrl: releaseUrl,
      notes: text.length > 12000 ? '${text.substring(0, 12000)}\n…' : text,
    );
  }
}
