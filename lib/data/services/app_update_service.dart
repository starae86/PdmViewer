import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';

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

  static Future<String> _installedVersion() async =>
      (await PackageInfo.fromPlatform()).version;

  static Version parseVersion(String value) => Version.parse(
    value.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first,
  );

  Future<AppUpdateResult> check() async {
    late String current;
    try {
      current = await _readVersion().timeout(timeout);
      parseVersion(current);
    } catch (_) {
      throw const AppUpdateException('无法读取当前应用版本，请重启应用后重试。');
    }
    try {
      return await _attempt(endpoint, current, gitee: false);
    } catch (_) {
      final fallback = fallbackEndpoint;
      if (fallback == null) rethrow;
      return _attempt(fallback, current, gitee: true);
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
    try {
      return await _fetch(
        client,
        current,
        endpoint: endpoint,
        gitee: gitee,
      ).timeout(timeout);
    } on AppUpdateException {
      rethrow;
    } on TimeoutException {
      throw const AppUpdateException('检查更新超时，请检查网络后重试。');
    } on IOException {
      throw const AppUpdateException('无法连接 GitHub，请检查网络后重试。');
    } catch (_) {
      throw const AppUpdateException('无法解析更新信息，请前往发布页面查看。');
    } finally {
      client.close(force: true);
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
