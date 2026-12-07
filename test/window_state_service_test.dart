import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdm_viewer/data/services/window_state_service.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('window_manager');
  late Directory temp;
  late File file;
  late WindowStateService service;
  var maximized = false;
  var fullScreen = false;
  var minimized = false;
  var prevented = false;
  var size = const Size(1111, 666);
  var boundsReads = 0;
  var maximizeCalls = 0;
  var fullScreenCalls = 0;
  var destroyCalls = 0;
  var hidden = false;
  var nativeReads = 0;
  Future<bool>? minimizedResponse;
  Future<void>? maximizeResponse;
  var failMaximize = false;
  var failFullScreen = false;
  var failRecovery = false;
  var unmaximizeCalls = 0;
  late Completer<void> destroyed;
  Future<void> Function()? beforeDestroy;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('PdmViewerWindowState');
    file = File('${temp.path}/window.json');
    maximized = fullScreen = minimized = prevented = false;
    size = const Size(1111, 666);
    boundsReads = maximizeCalls = fullScreenCalls = destroyCalls = 0;
    hidden = false;
    nativeReads = 0;
    minimizedResponse = null;
    maximizeResponse = null;
    failMaximize = failFullScreen = failRecovery = false;
    unmaximizeCalls = 0;
    destroyed = Completer<void>();
    beforeDestroy = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      switch (call.method) {
        case 'isMaximized':
          nativeReads++;
          return maximized;
        case 'isFullScreen':
          nativeReads++;
          return fullScreen;
        case 'isMinimized':
          nativeReads++;
          return minimizedResponse == null
              ? minimized
              : await minimizedResponse!;
        case 'getBounds':
          nativeReads++;
          boundsReads++;
          return {
            'x': 0.0,
            'y': 0.0,
            'width': size.width,
            'height': size.height,
          };
        case 'maximize':
          maximizeCalls++;
          if (failMaximize) throw PlatformException(code: 'maximize_failed');
          await maximizeResponse;
          maximized = true;
          return null;
        case 'unmaximize':
          unmaximizeCalls++;
          if (failRecovery) throw PlatformException(code: 'restore_failed');
          maximized = false;
          return null;
        case 'setFullScreen':
          fullScreenCalls++;
          if (failFullScreen &&
              (call.arguments as Map)['isFullScreen'] == true) {
            throw PlatformException(code: 'fullscreen_failed');
          }
          fullScreen = (call.arguments as Map)['isFullScreen'] as bool;
          return null;
        case 'setPreventClose':
          prevented = (call.arguments as Map)['isPreventClose'] as bool;
          return null;
        case 'hide':
          hidden = true;
          return null;
        case 'destroy':
          await beforeDestroy?.call();
          destroyCalls++;
          if (!destroyed.isCompleted) destroyed.complete();
          return null;
      }
      return null;
    });
    service = WindowStateService(
      storagePath: file.path,
      readWorkArea: () async => const Size(1920, 1080),
    );
    await service.initialize();
  });
  tearDown(() async {
    await service.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await temp.delete(recursive: true);
  });

  test(
    'first launch maximizes and startup changes are not persisted',
    () async {
      expect(service.state.maximized, isTrue);
      expect(service.state.fullScreen, isFalse);
      service.onWindowResized();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await file.exists(), isFalse);
      await service.restoreWindowMode();
      expect(maximizeCalls, 1);
      expect(boundsReads, 0);
    },
  );

  test(
    'directory permission failure uses defaults and disables saving',
    () async {
      await service.dispose();
      service = WindowStateService(
        resolveStorageDirectory: () async =>
            throw const FileSystemException('denied'),
        readWorkArea: () async => const Size(1920, 1080),
      );
      await service.initialize();
      expect(service.state.maximized, isTrue);
      await service.startTracking();
      await service.captureAndSave();
      expect(await file.exists(), isFalse);
    },
  );

  test(
    'stalled directory resolution times out and late completion is ignored',
    () async {
      await service.dispose();
      final directory = Completer<Directory>();
      service = WindowStateService(
        resolveStorageDirectory: () => directory.future,
        readWorkArea: () async => null,
        startupTimeout: const Duration(milliseconds: 20),
      );
      await service.initialize().timeout(const Duration(seconds: 1));
      directory.complete(temp);
      await Future<void>.delayed(Duration.zero);
      await service.startTracking();
      await service.captureAndSave();
      expect(await file.exists(), isFalse);
    },
  );

  test('maximize and normal-mode failures cannot block startup', () async {
    failMaximize = failRecovery = true;
    await service.restoreWindowMode();
    expect(service.state.maximized, isFalse);
    expect(service.state.fullScreen, isFalse);
    expect(unmaximizeCalls, 1);
  });

  test('a pending maximize has a bounded wait', () async {
    await service.dispose();
    service = WindowStateService(
      storagePath: file.path,
      readWorkArea: () async => null,
      startupTimeout: const Duration(milliseconds: 20),
    );
    await service.initialize();
    final pending = Completer<void>();
    maximizeResponse = pending.future;
    await service.restoreWindowMode().timeout(const Duration(seconds: 1));
    expect(service.state.maximized, isFalse);
    expect(unmaximizeCalls, 1);
    pending.complete();
    await Future<void>.delayed(Duration.zero);
  });

  test(
    'fullscreen failure attempts ordinary window mode without throwing',
    () async {
      await service.dispose();
      await file.writeAsString(
        jsonEncode(const SavedWindowState(fullScreen: true).toJson()),
      );
      service = WindowStateService(
        storagePath: file.path,
        readWorkArea: () async => null,
      );
      await service.initialize();
      failFullScreen = true;
      await service.restoreWindowMode();
      expect(service.state.fullScreen, isFalse);
      expect(fullScreenCalls, 2);
      expect(unmaximizeCalls, 1);
    },
  );

  test('persists normal size and restores it on the next launch', () async {
    await service.startTracking();
    expect(prevented, isTrue);
    await service.captureAndSave();
    expect(service.state.normalSize, size);
    expect(service.state.maximized, isFalse);
    await service.dispose();
    service = WindowStateService(
      storagePath: file.path,
      readWorkArea: () async => const Size(1920, 1080),
    );
    await service.initialize();
    expect(service.state.normalSize, const Size(1111, 666));
    expect(service.state.maximized, isFalse);
    await service.restoreWindowMode();
    expect(maximizeCalls, 0);
  });

  test(
    'maximized and full-screen captures retain normal restore dimensions',
    () async {
      await service.startTracking();
      await service.captureAndSave();
      final normal = service.state.normalSize;
      maximized = true;
      size = const Size(1920, 1080);
      await service.captureAndSave();
      expect(service.state.normalSize, normal);
      expect(service.state.maximized, isTrue);
      maximized = false;
      fullScreen = true;
      await service.captureAndSave();
      expect(service.state.normalSize, normal);
      expect(service.state.fullScreen, isTrue);
      fullScreen = false;
      await service.restoreWindowMode();
      expect(fullScreen, isTrue);
      expect(fullScreenCalls, 1);
    },
  );

  test('minimized windows do not overwrite remembered state', () async {
    await service.startTracking();
    await service.captureAndSave();
    final saved = await file.readAsString();
    minimized = true;
    size = Size.zero;
    await service.captureAndSave();
    expect(await file.readAsString(), saved);
  });

  test('resize events are debounced', () async {
    await service.startTracking();
    for (var i = 0; i < 15; i++) {
      service.onWindowResize();
    }
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(boundsReads, 1);
    expect((jsonDecode(await file.readAsString()) as Map)['width'], 1111);
  });

  test('close flushes the latest size before destroying the window', () async {
    await service.startTracking();
    size = const Size(1234, 777);
    service.onWindowResize();
    beforeDestroy = () async {
      expect(hidden, isTrue);
      final saved = jsonDecode(await file.readAsString()) as Map;
      expect(saved['width'], 1234);
      expect(saved['height'], 777);
    };
    service.onWindowClose();
    service.onWindowClose();
    for (var i = 0; i < 100 && destroyCalls == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(destroyCalls, 1);
  });

  test(
    'closing an unchanged window hides immediately and makes no native queries',
    () async {
      await service.startTracking();
      await service.captureAndSave();
      final reads = nativeReads;
      service.onWindowClose();
      await destroyed.future.timeout(const Duration(seconds: 1));
      expect(hidden, isTrue);
      expect(nativeReads, reads);
      expect(destroyCalls, 1);
    },
  );

  test('a stalled native capture cannot hold exit for two seconds', () async {
    await service.startTracking();
    await service.captureAndSave();
    final blocked = Completer<bool>();
    minimizedResponse = blocked.future;
    service.onWindowResize();
    service.onWindowClose();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(hidden, isTrue);
    await destroyed.future.timeout(const Duration(seconds: 1));
    expect(destroyCalls, 1);
    blocked.complete(false);
    await service.dispose();
  });

  test('write errors never prevent exit', () async {
    await service.dispose();
    await File('${temp.path}/blocked').writeAsString('file, not directory');
    service = WindowStateService(
      storagePath: '${temp.path}/blocked/window.json',
      readWorkArea: () async => null,
    );
    await service.initialize();
    await service.startTracking();
    service.onWindowClose();
    for (var i = 0; i < 100 && destroyCalls == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(destroyCalls, 1);
  });

  test(
    'corrupt settings use defaults; oversized dimensions fit the work area',
    () async {
      await service.dispose();
      await file.writeAsString('{invalid json');
      service = WindowStateService(
        storagePath: file.path,
        readWorkArea: () async => const Size(1366, 728),
      );
      await service.initialize();
      expect(service.state.maximized, isTrue);
      await service.dispose();
      await file.writeAsString(
        jsonEncode(
          const SavedWindowState(
            normalSize: Size(3000, 2000),
            maximized: false,
          ).toJson(),
        ),
      );
      service = WindowStateService(
        storagePath: file.path,
        readWorkArea: () async => const Size(1366, 728),
      );
      await service.initialize();
      expect(service.state.normalSize, const Size(1366, 728));
      expect(service.state.maximized, isFalse);
      expect(
        const SavedWindowState(
          normalSize: Size(400, 300),
        ).fitTo(null).normalSize,
        SavedWindowState.minimumSize,
      );
    },
  );
}
