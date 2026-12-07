import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdm_viewer/data/services/local_directory_service.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('PdmViewer folders '));
  tearDown(() => root.deleteSync(recursive: true));

  for (final entry in {
    'windows': 'explorer.exe',
    'macos': 'open',
    'linux': 'xdg-open',
  }.entries) {
    test('${entry.key} opens directory as a single argument', () async {
      String? executable;
      List<String>? arguments;
      final service = LocalDirectoryService(
        platform: entry.key,
        launch: (name, args) async {
          executable = name;
          arguments = args;
        },
      );
      expect(await service.open(root.path), isNull);
      expect(executable, entry.value);
      expect(arguments, [root.absolute.path]);
    });
  }

  test('creates missing log directory only when requested', () async {
    var calls = 0;
    final service = LocalDirectoryService(
      platform: 'windows',
      launch: (_, _) async {
        calls++;
      },
    );
    final logs = '${root.path}/logs';
    expect(await service.open(logs), contains('打开目录失败'));
    expect(calls, 0);
    expect(await service.open(logs, create: true), isNull);
    expect(Directory(logs).existsSync(), isTrue);
    expect(calls, 1);
  });

  test(
    'launch failures and unsupported systems return a user message',
    () async {
      final service = LocalDirectoryService(
        platform: 'windows',
        launch: (_, _) async {
          throw const ProcessException('explorer.exe', []);
        },
      );
      expect(await service.open(root.path), contains('打开目录失败'));
      expect(
        await LocalDirectoryService(platform: 'unknown').open(root.path),
        contains('暂不支持'),
      );
    },
  );
}
