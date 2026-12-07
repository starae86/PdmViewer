import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app/app.dart';
import 'app/state/app_controller.dart';
import 'app/state/theme_controller.dart';
import 'data/database/app_database.dart';
import 'data/repositories/data_source_repository.dart';
import 'data/repositories/driver_repository.dart';
import 'data/repositories/project_repository.dart';
import 'data/repositories/reverse_task_preset_repository.dart';
import 'data/repositories/runtime_settings_repository.dart';
import 'data/repositories/search_repository.dart';
import 'data/services/java_runtime_resolver.dart';
import 'data/services/jdbc_reverse_service.dart';
import 'data/services/pdm_parser_service.dart';
import 'data/services/pdm_writer_service.dart';
import 'data/services/window_state_service.dart';
import 'data/services/local_diagnostics.dart';

void main() {
  final log = LocalDiagnostics.instance;
  log.initialize();
  runZonedGuarded(() async {
    await _startApplication();
  }, (error, stack) => log.error('dart.unhandled', error, stack));
}

Future<void> _startApplication() async {
  final log = LocalDiagnostics.instance;
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final previousFlutterHandler = FlutterError.onError;
  FlutterError.onError = (details) {
    log.error(
      'flutter.framework',
      details.exception,
      details.stack ?? StackTrace.current,
    );
    if (previousFlutterHandler != null) {
      previousFlutterHandler(details);
    } else {
      FlutterError.presentError(details);
    }
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    log.error('platform.unhandled', error, stack);
    return true;
  };
  log.info('flutter.binding.ready');
  unawaited(_recordAppVersion());
  await log.step('window.initialize', windowManager.ensureInitialized);
  final themeController = ThemeController();
  await log.step('theme.initialize', themeController.initialize);
  final windowState = WindowStateService();
  await log.step('window.state.initialize', windowState.initialize);
  log.info(
    'window.state width=${windowState.state.normalSize.width} '
    'height=${windowState.state.normalSize.height} '
    'maximized=${windowState.state.maximized} fullscreen=${windowState.state.fullScreen}',
  );
  final windowOptions = WindowOptions(
    size: windowState.state.normalSize,
    minimumSize: SavedWindowState.minimumSize,
    center: true,
    backgroundColor: themeController.resolvedBackgroundColor,
    titleBarStyle: Platform.isMacOS ? null : TitleBarStyle.hidden,
  );
  if (Platform.isMacOS) {
    await log.step(
      'window.ready',
      () => windowManager.waitUntilReadyToShow(windowOptions),
    );
    await log.step(
      'macos.prepare',
      () => const MethodChannel('pdm_viewer/startup').invokeMethod<void>(
        'prepare',
        themeController.resolvedBackgroundColor.toARGB32(),
      ),
    );
    await log.step('window.mode.restore', windowState.restoreWindowMode);
  }

  final startup = _loadController();
  final controller = Platform.isMacOS ? null : await startup;
  log.info('flutter.runApp.begin');
  runApp(
    PdmReaderApp(
      controller: controller,
      startup: Platform.isMacOS ? startup : null,
      themeController: themeController,
    ),
  );
  binding.waitUntilFirstFrameRasterized.then((_) {
    log.info('flutter.firstFrame.rasterized');
  });
  if (Platform.isMacOS) {
    binding.waitUntilFirstFrameRasterized.then((_) async {
      await log.step(
        'macos.firstFrameReady',
        () => const MethodChannel(
          'pdm_viewer/startup',
        ).invokeMethod<void>('firstFrameReady'),
      );
      await log.step('window.tracking.start', windowState.startTracking);
      log.info('startup.complete');
    });
  } else {
    binding.addPostFrameCallback((_) async {
      log.info('flutter.firstFrame.built');
      await log.step(
        'window.ready',
        () => windowManager.waitUntilReadyToShow(windowOptions),
      );
      await log.step('window.mode.restore', windowState.restoreWindowMode);
      await log.step('window.show', windowManager.show);
      await log.step('window.focus', windowManager.focus);
      await log.step('window.tracking.start', windowState.startTracking);
      log.info('startup.complete');
    });
  }
}

Future<void> _recordAppVersion() async {
  final log = LocalDiagnostics.instance;
  try {
    final info = await PackageInfo.fromPlatform().timeout(
      const Duration(seconds: 2),
    );
    log.info('app.version=${info.version}+${info.buildNumber}');
  } catch (error, stack) {
    log.error('app.version.unavailable', error, stack);
  }
}

Future<AppController> _loadController() async {
  final log = LocalDiagnostics.instance;
  final database = await log.step('database.open', () => AppDatabase.open());
  final projectRepository = ProjectRepository(database);
  final searchRepository = SearchRepository(database);
  final parserService = PdmParserService();
  final driverRepository = DriverRepository(database);
  final dataSourceRepository = DataSourceRepository(database);
  final reverseTaskPresetRepository = ReverseTaskPresetRepository(database);
  final runtimeSettingsRepository = RuntimeSettingsRepository(database);
  final javaRuntimeResolver = JavaRuntimeResolver();
  final jdbcReverseService = JdbcReverseService(
    workspaceDirectory: database.rootDirectory,
    javaRuntimeResolver: javaRuntimeResolver,
  );
  final pdmWriterService = PdmWriterService();

  final controller = AppController(
    projectRepository: projectRepository,
    searchRepository: searchRepository,
    parserService: parserService,
    driverRepository: driverRepository,
    dataSourceRepository: dataSourceRepository,
    reverseTaskPresetRepository: reverseTaskPresetRepository,
    runtimeSettingsRepository: runtimeSettingsRepository,
    javaRuntimeResolver: javaRuntimeResolver,
    jdbcReverseService: jdbcReverseService,
    pdmWriterService: pdmWriterService,
  );
  await log.step('controller.initialize', controller.initialize);
  return controller;
}
