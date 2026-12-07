import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdm_viewer/data/services/local_diagnostics.dart';

void main() {
  late Directory directory;
  setUp(() {
    directory = Directory.systemTemp.createTempSync('PdmViewerDiagnostics');
  });
  tearDown(() => directory.deleteSync(recursive: true));

  String contents() => directory
      .listSync()
      .whereType<File>()
      .where((file) => file.path.endsWith('.log'))
      .map((file) => file.readAsStringSync())
      .join();

  test(
    'writes timestamped stages and stack without exception payload',
    () async {
      final log = LocalDiagnostics()..initialize(directory: directory);
      expect(await log.step('database.open', () async => 42), 42);
      log.error(
        'dart.unhandled',
        StateError('password=secret SQL SELECT private'),
        StackTrace.fromString('diagnostic stack'),
      );
      final text = contents();
      expect(text, contains('session.start'));
      expect(text, contains('database.open.begin'));
      expect(text, contains('database.open.end elapsedMs='));
      expect(text, contains('type=StateError'));
      expect(text, contains('diagnostic stack'));
      expect(text, isNot(contains('secret')));
      expect(text, isNot(contains('SELECT private')));
      expect(text, matches(RegExp(r'\d{4}-\d{2}-\d{2}T')));
    },
  );

  testWidgets('pending startup operations remain visible in the log', (
    tester,
  ) async {
    final log = LocalDiagnostics()..initialize(directory: directory);
    final pending = Completer<void>();
    final task = log.step('window.ready', () => pending.future);
    await tester.pump(const Duration(seconds: 5));
    expect(contents(), contains('window.ready.pending elapsedMs='));
    pending.complete();
    await task;
    expect(contents(), contains('window.ready.end elapsedMs='));
  });

  test('logs and rethrows stage errors', () async {
    final log = LocalDiagnostics()..initialize(directory: directory);
    await expectLater(
      log.step<void>('window.show', () async {
        throw StateError('private');
      }),
      throwsStateError,
    );
    expect(contents(), contains('window.show.failed elapsedMs='));
    expect(contents(), isNot(contains('window.show.end')));
  });

  test('rotates before reaching the limit and keeps one bounded backup', () {
    final log = LocalDiagnostics(maxBytes: 1024)
      ..initialize(directory: directory);
    for (var i = 0; i < 20; i++) {
      log.info('entry-$i ${'x' * 300}');
    }
    expect(contents(), contains('entry-19'));
    expect(
      directory.listSync().whereType<File>().where(
        (file) => file.path.endsWith('.log.1'),
      ),
      hasLength(1),
    );
    for (final file in directory.listSync().whereType<File>()) {
      expect(file.lengthSync(), lessThanOrEqualTo(1024));
    }
  });

  test('repeated launches append to the same app.log', () {
    LocalDiagnostics()
      ..initialize(directory: directory)
      ..info('first-launch');
    LocalDiagnostics()
      ..initialize(directory: directory)
      ..info('second-launch');
    final file = File('${directory.path}/app.log');
    expect(file.readAsStringSync(), contains('first-launch'));
    expect(file.readAsStringSync(), contains('second-launch'));
    expect(file.readAsStringSync(), contains('[pid='));
    expect(
      directory.listSync().whereType<File>().where(
        (f) => f.path.endsWith('.log'),
      ),
      hasLength(1),
    );
  });

  test('oversized unicode entries remain valid UTF-8 and fit the limit', () {
    final log = LocalDiagnostics(maxBytes: 1024)
      ..initialize(directory: directory);
    log.info('中文测试😀' * 10000);
    final file = File('${directory.path}/app.log');
    expect(file.lengthSync(), lessThanOrEqualTo(1024));
    expect(file.readAsStringSync(), contains('[truncated]'));
    expect(file.readAsStringSync(), isNot(contains('\uFFFD')));
  });

  test('unwritable log directory cannot interrupt application work', () async {
    final blocked = File('${directory.path}/not-a-directory')
      ..writeAsStringSync('x');
    final log = LocalDiagnostics()
      ..initialize(directory: Directory(blocked.path));
    expect(() => log.info('test'), returnsNormally);
    expect(await log.step('still.works', () async => true), isTrue);
  });
}
