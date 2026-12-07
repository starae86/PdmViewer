import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdm_viewer/app/l10n/app_strings.dart';
import 'package:pdm_viewer/app/theme/app_theme.dart';
import 'package:pdm_viewer/data/services/app_update_service.dart';
import 'package:pdm_viewer/ui/widgets/app_about_dialog.dart';
import 'package:pdm_viewer/ui/widgets/app_update_button.dart';

class _FakeUpdates extends AppUpdateService {
  _FakeUpdates(this.action);
  Future<AppUpdateResult> Function() action;
  int calls = 0;
  int cancellations = 0;

  @override
  void cancel() {
    cancellations++;
    super.cancel();
  }

  @override
  Future<AppUpdateResult> check() {
    calls++;
    return action();
  }
}

void main() {
  final update = AppUpdateResult(
    currentVersion: '1.0.0',
    latestVersion: 'v1.1.0',
    releaseUrl: Uri.parse(
      'https://github.com/starae86/PdmViewer/releases/tag/v1.1.0',
    ),
    notes: 'Release notes',
  );

  Future<void> mount(
    WidgetTester tester,
    AppUpdateService service, {
    bool english = false,
    bool updateDialog = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(800, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        locale: Locale(english ? 'en' : 'zh'),
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const [
          AppStrings.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: AppTheme.build(
          brightness: english ? Brightness.dark : Brightness.light,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => updateDialog
                  ? showAppUpdateDialog(context, service: service)
                  : showAppAboutDialog(context, updateService: service),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('standalone update dialog checks immediately and can close', (
    tester,
  ) async {
    final pending = Completer<AppUpdateResult>();
    final service = _FakeUpdates(() => pending.future);
    await mount(tester, service, updateDialog: true);
    expect(service.calls, 1);
    expect(find.text('检查中...'), findsOneWidget);
    pending.complete(update);
    await tester.pumpAndSettle();
    expect(find.text('有更新'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'one update button in About checks and opens only confirmed updates',
    (tester) async {
      final pending = Completer<AppUpdateResult>();
      final service = _FakeUpdates(() => pending.future);
      String? opened;
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        opened = (call.arguments as Map)['url'] as String;
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await mount(tester, service, english: true);
      expect(service.calls, 0);
      expect(
        find.descendant(
          of: find.byType(AppUpdateButton),
          matching: find.byType(TextButton),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Check for Updates'));
      await tester.pump();
      expect(find.text('Checking...'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      pending.complete(update);
      await tester.pumpAndSettle();
      expect(find.text('Update Available'), findsOneWidget);
      expect(find.text('Release notes'), findsNothing);
      await tester.tap(find.text('Update Available'));
      await tester.pumpAndSettle();
      expect(opened, update.releaseUrl.toString());
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets('failures show no update and the same button can retry', (
    tester,
  ) async {
    final service = _FakeUpdates(
      () async => throw const AppUpdateException('无法连接 GitHub，请检查网络后重试。'),
    );
    await mount(tester, service);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('无更新'), findsOneWidget);
    expect(find.textContaining('无法连接'), findsNothing);
    service.action = () async => update;
    await tester.tap(find.text('无更新'));
    await tester.pumpAndSettle();
    expect(find.text('有更新'), findsOneWidget);
    expect(service.calls, 2);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('equal or older releases show no update', (tester) async {
    final service = _FakeUpdates(
      () async => AppUpdateResult(
        currentVersion: '1.1.0',
        latestVersion: 'v1.0.0',
        releaseUrl: update.releaseUrl,
        notes: '',
      ),
    );
    await mount(tester, service);
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.text('无更新'), findsOneWidget);
    expect(find.text('有更新'), findsNothing);
  });

  testWidgets('closing About during a check ignores late completion', (
    tester,
  ) async {
    final pending = Completer<AppUpdateResult>();
    final service = _FakeUpdates(() => pending.future);
    await mount(tester, service);
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    pending.complete(update);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(service.cancellations, 1);
    expect(tester.takeException(), isNull);
  });
}
