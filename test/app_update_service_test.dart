import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pdm_viewer/data/services/app_update_service.dart';

class _RecordingHttpOverrides extends HttpOverrides {
  SecurityContext? securityContext;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    securityContext = context;
    return super.createHttpClient(context);
  }
}

void main() {
  Map<String, Object?> release({String tag = 'v1.1.0'}) => {
    'tag_name': tag,
    'draft': false,
    'prerelease': false,
    'html_url': 'https://github.com/starae86/PdmViewer/releases/tag/$tag',
    'body': '修复问题\nRelease notes',
  };

  Future<Uri> serve(void Function(HttpRequest) handler) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(handler);
    addTearDown(() => server.close(force: true));
    return Uri.parse('http://127.0.0.1:${server.port}/latest');
  }

  test('cancelling an active request prevents provider fallback', () async {
    final started = Completer<void>();
    var fallbackCalls = 0;
    final primary = await serve((_) => started.complete());
    final fallback = await serve((request) {
      fallbackCalls++;
      request.response.close();
    });
    final service = AppUpdateService(
      endpoint: primary,
      fallbackEndpoint: fallback,
      readVersion: () async => '1.0.0',
    );
    final result = expectLater(
      service.check(),
      throwsA(isA<AppUpdateException>()),
    );
    await started.future;
    service.cancel();
    await result.timeout(const Duration(seconds: 2));
    expect(fallbackCalls, 0);
  });

  test(
    'application close cancels checks waiting for package version',
    () async {
      final version = Completer<String>();
      var calls = 0;
      final endpoint = await serve((request) {
        calls++;
        request.response.close();
      });
      final service = AppUpdateService(
        endpoint: endpoint,
        readVersion: () => version.future,
      );
      final result = expectLater(
        service.check(),
        throwsA(isA<AppUpdateException>()),
      );
      AppUpdateService.cancelAll();
      version.complete('1.0.0');
      await result;
      expect(calls, 0);
    },
  );

  test('semantic comparison ignores build metadata and supports v tags', () {
    for (final entry in [
      ('1.0.0', 'v1.0.0', false),
      ('1.0.0+99', 'v1.0.0+1', false),
      ('1.0.9', 'v1.0.10', true),
      ('1.9.0', 'v1.10.0', true),
      ('2.0.0', 'v1.9.9', false),
      ('1.0.0-beta.1', 'v1.0.0', true),
    ]) {
      final result = AppUpdateResult(
        currentVersion: entry.$1,
        latestVersion: entry.$2,
        releaseUrl: AppUpdateService.releasesUrl,
        notes: '',
      );
      expect(result.hasUpdate, entry.$3);
    }
  });

  test('reads GitHub release JSON and sends public API headers', () async {
    final endpoint = await serve((request) {
      expect(request.headers.value('User-Agent'), 'PdmViewer/1.0.0');
      expect(request.headers.value('X-GitHub-Api-Version'), '2022-11-28');
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(release()));
      request.response.close();
    });
    final result = await AppUpdateService(
      endpoint: endpoint,
      readVersion: () async => '1.0.0',
    ).check();
    expect(result.hasUpdate, isTrue);
    expect(result.notes, '修复问题\nRelease notes');
    expect(result.releaseUrl.host, 'github.com');
  });

  test('explicitly requires TLS 1.2 or later for update requests', () async {
    final endpoint = await serve((request) {
      request.response.write(jsonEncode(release()));
      request.response.close();
    });
    final overrides = _RecordingHttpOverrides();
    await HttpOverrides.runWithHttpOverrides(
      () => AppUpdateService(
        endpoint: endpoint,
        readVersion: () async => '1.0.0',
      ).check(),
      overrides,
    );
    expect(
      overrides.securityContext?.minimumTlsProtocolVersion,
      TlsProtocolVersion.tls1_2,
    );
  });

  test('does not follow update API redirects', () async {
    var redirectedCalls = 0;
    final destination = await serve((request) {
      redirectedCalls++;
      request.response.write(jsonEncode(release()));
      request.response.close();
    });
    final endpoint = await serve((request) {
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(HttpHeaders.locationHeader, destination);
      request.response.close();
    });
    await expectLater(
      AppUpdateService(
        endpoint: endpoint,
        readVersion: () async => '1.0.0',
      ).check(),
      throwsA(isA<AppUpdateException>()),
    );
    expect(redirectedCalls, 0);
  });

  test(
    'uses installed package version rather than a hard-coded constant',
    () async {
      PackageInfo.setMockInitialValues(
        appName: 'PdmViewer',
        packageName: 'pdm_viewer',
        version: '2.3.4',
        buildNumber: '9',
        buildSignature: '',
      );
      final endpoint = await serve((request) {
        request.response.write(jsonEncode(release(tag: 'v2.3.4')));
        request.response.close();
      });
      final result = await AppUpdateService(endpoint: endpoint).check();
      expect(result.currentVersion, '2.3.4');
      expect(result.hasUpdate, isFalse);
    },
  );

  for (final status in [404, 403, 429, 500]) {
    test(
      'reports HTTP $status without treating failure as up to date',
      () async {
        final endpoint = await serve((request) {
          request.response.statusCode = status;
          request.response.close();
        });
        await expectLater(
          AppUpdateService(
            endpoint: endpoint,
            readVersion: () async => '1.0.0',
          ).check(),
          throwsA(isA<AppUpdateException>()),
        );
      },
    );
  }

  test(
    'rejects malformed releases and unexpected download destinations',
    () async {
      final responses = [
        'not json',
        jsonEncode({...release(), 'tag_name': 'release-name'}),
        jsonEncode({...release(), 'prerelease': true}),
        jsonEncode({...release(), 'draft': true}),
        jsonEncode(release(tag: 'v2.0.0-beta.1')),
        jsonEncode({...release(), 'html_url': 'https://example.com/update'}),
        jsonEncode({
          ...release(),
          'html_url': 'http://github.com/starae86/PdmViewer/releases/tag/v2',
        }),
        jsonEncode({
          ...release(),
          'html_url': 'https://github.com/other/project/releases/tag/v2',
        }),
      ];
      var index = 0;
      final endpoint = await serve((request) {
        request.response.write(responses[index++]);
        request.response.close();
      });
      final service = AppUpdateService(
        endpoint: endpoint,
        readVersion: () async => '1.0.0',
      );
      for (var i = 0; i < responses.length; i++) {
        await expectLater(service.check(), throwsA(isA<AppUpdateException>()));
      }
    },
  );

  test('times out slow requests', () async {
    final endpoint = await serve((_) {});
    await expectLater(
      AppUpdateService(
        endpoint: endpoint,
        readVersion: () async => '1.0.0',
        timeout: const Duration(milliseconds: 60),
      ).check(),
      throwsA(
        isA<AppUpdateException>().having(
          (e) => e.message,
          'message',
          contains('超时'),
        ),
      ),
    );
  });

  test('reports package information failures', () async {
    await expectLater(
      AppUpdateService(
        readVersion: () async => throw StateError('unavailable'),
      ).check(),
      throwsA(
        isA<AppUpdateException>().having(
          (e) => e.message,
          'message',
          contains('当前应用版本'),
        ),
      ),
    );
  });

  test(
    'falls back to Gitee and accepts its missing draft/html_url fields',
    () async {
      var githubCalls = 0;
      var giteeCalls = 0;
      final primary = await serve((request) {
        githubCalls++;
        request.response.statusCode = 503;
        request.response.close();
      });
      final fallback = await serve((request) {
        giteeCalls++;
        expect(request.headers.value('Accept'), 'application/json');
        request.response.write(
          jsonEncode({
            'tag_name': 'v1.2.0',
            'prerelease': false,
            'body': 'Gitee release',
          }),
        );
        request.response.close();
      });
      final result = await AppUpdateService(
        endpoint: primary,
        fallbackEndpoint: fallback,
        readVersion: () async => '1.0.0',
      ).check();
      expect(result.hasUpdate, isTrue);
      expect(
        result.releaseUrl.toString(),
        'https://gitee.com/starae86/PdmViewer/releases/tag/v1.2.0',
      );
      expect(githubCalls, 1);
      expect(giteeCalls, 1);
    },
  );

  test('tries Gitee after GitHub times out', () async {
    final primary = await serve((_) {});
    final fallback = await serve((request) {
      request.response.write(
        jsonEncode({'tag_name': 'v1.0.0', 'prerelease': false}),
      );
      request.response.close();
    });
    final result = await AppUpdateService(
      endpoint: primary,
      fallbackEndpoint: fallback,
      readVersion: () async => '1.0.0',
      timeout: const Duration(milliseconds: 150),
    ).check();
    expect(result.hasUpdate, isFalse);
    expect(result.releaseUrl.host, 'gitee.com');
  });

  test('does not query Gitee when GitHub returns a valid release', () async {
    var fallbackCalls = 0;
    final primary = await serve((request) {
      request.response.write(jsonEncode(release(tag: 'v1.0.0')));
      request.response.close();
    });
    final fallback = await serve((request) {
      fallbackCalls++;
      request.response.close();
    });
    final result = await AppUpdateService(
      endpoint: primary,
      fallbackEndpoint: fallback,
      readVersion: () async => '1.0.0',
    ).check();
    expect(result.hasUpdate, isFalse);
    expect(fallbackCalls, 0);
  });

  test(
    'rejects untrusted Gitee links and reports failure if both providers fail',
    () async {
      final primary = await serve((request) {
        request.response.statusCode = 404;
        request.response.close();
      });
      final fallback = await serve((request) {
        request.response.write(
          jsonEncode({
            'tag_name': 'v2.0.0',
            'prerelease': false,
            'html_url': 'https://example.com/download',
          }),
        );
        request.response.close();
      });
      await expectLater(
        AppUpdateService(
          endpoint: primary,
          fallbackEndpoint: fallback,
          readVersion: () async => '1.0.0',
        ).check(),
        throwsA(isA<AppUpdateException>()),
      );
    },
  );
}
