import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as path;
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import 'app_storage_directory.dart';
import 'local_diagnostics.dart';
import 'app_update_service.dart';

class SavedWindowState {
  const SavedWindowState({
    this.normalSize = const Size(1300, 720),
    this.maximized = true,
    this.fullScreen = false,
  });

  static const minimumSize = Size(800, 500);
  final Size normalSize;
  final bool maximized;
  final bool fullScreen;

  factory SavedWindowState.fromJson(Map<String, dynamic> json) {
    final width = json['width'];
    final height = json['height'];
    if (width is! num ||
        height is! num ||
        !width.isFinite ||
        !height.isFinite ||
        width <= 0 ||
        height <= 0 ||
        json['maximized'] is! bool ||
        json['fullScreen'] is! bool) {
      return const SavedWindowState();
    }
    return SavedWindowState(
      normalSize: Size(width.toDouble(), height.toDouble()),
      maximized: json['maximized'] as bool,
      fullScreen: json['fullScreen'] as bool,
    ).fitTo(null);
  }

  SavedWindowState fitTo(Size? workArea) {
    final maxWidth = (workArea?.width ?? 16384)
        .clamp(minimumSize.width, 16384)
        .toDouble();
    final maxHeight = (workArea?.height ?? 16384)
        .clamp(minimumSize.height, 16384)
        .toDouble();
    return SavedWindowState(
      normalSize: Size(
        normalSize.width.clamp(minimumSize.width, maxWidth),
        normalSize.height.clamp(minimumSize.height, maxHeight),
      ),
      maximized: maximized,
      fullScreen: fullScreen,
    );
  }

  Map<String, Object> toJson() => {
    'width': normalSize.width,
    'height': normalSize.height,
    'maximized': maximized,
    'fullScreen': fullScreen,
  };
}

/// Tracks only real user window changes, never the transient startup geometry.
class WindowStateService with WindowListener {
  WindowStateService({
    String? storagePath,
    Future<Size?> Function()? readWorkArea,
    Future<Directory> Function()? resolveStorageDirectory,
    this.startupTimeout = const Duration(seconds: 2),
  }) : _storagePath = storagePath,
       _resolveStorageDirectory =
           resolveStorageDirectory ?? AppStorageDirectory.resolve,
       _readWorkArea = readWorkArea ?? _primaryWorkArea;

  final String? _storagePath;
  final Future<Size?> Function() _readWorkArea;
  final Future<Directory> Function() _resolveStorageDirectory;
  final Duration startupTimeout;
  File? _file;
  SavedWindowState _state = const SavedWindowState();
  SavedWindowState get state => _state;
  Timer? _saveTimer;
  Future<void>? _capture;
  bool _captureAgain = false;
  Future<void> _writes = Future.value();
  String? _queuedContents;
  bool _tracking = false;
  bool _closing = false;
  int _captureGeneration = 0;

  static Future<Size?> _primaryWorkArea() async {
    final display = await screenRetriever.getPrimaryDisplay();
    return display.visibleSize ?? display.size;
  }

  Future<void> initialize() async {
    _state = const SavedWindowState();
    _file = null;
    _queuedContents = null;
    try {
      final file = _storagePath == null
          ? File(
              path.join(
                (await _resolveStorageDirectory().timeout(startupTimeout)).path,
                'window.json',
              ),
            )
          : File(_storagePath);
      _file = file;
      final contents = await (() async {
        return await file.exists() ? await file.readAsString() : null;
      })().timeout(startupTimeout);
      if (contents != null) {
        final data = jsonDecode(contents);
        if (data is Map<String, dynamic>) {
          _state = SavedWindowState.fromJson(data);
          _queuedContents = jsonEncode(data);
        }
      }
    } catch (error, stack) {
      _state = const SavedWindowState();
      LocalDiagnostics.instance.error(
        'window.state.load.fallback',
        error,
        stack,
      );
    }
    try {
      _state = _state.fitTo(await _readWorkArea().timeout(startupTimeout));
    } catch (error, stack) {
      // Monitor discovery must not prevent the application from opening.
      LocalDiagnostics.instance.error('window.workArea.fallback', error, stack);
    }
  }

  Future<void> restoreWindowMode() async {
    try {
      if (_state.fullScreen) {
        await windowManager.setFullScreen(true).timeout(startupTimeout);
      } else if (_state.maximized) {
        await windowManager.maximize().timeout(startupTimeout);
      }
    } catch (error, stack) {
      LocalDiagnostics.instance.error(
        'window.mode.restore.fallback',
        error,
        stack,
      );
      final wasFullScreen = _state.fullScreen;
      _state = SavedWindowState(
        normalSize: _state.normalSize,
        maximized: false,
      );
      try {
        // Best effort only: a broken mode change must not block window.show.
        if (wasFullScreen) {
          await windowManager.setFullScreen(false).timeout(startupTimeout);
        }
        await windowManager.unmaximize().timeout(startupTimeout);
      } catch (error, stack) {
        LocalDiagnostics.instance.error(
          'window.mode.normal.fallback',
          error,
          stack,
        );
      }
    }
  }

  Future<void> startTracking() async {
    if (_tracking) return;
    _tracking = true;
    windowManager.addListener(this);
    await windowManager.setPreventClose(true);
  }

  void _scheduleSave() {
    if (!_tracking || _closing) return;
    _captureGeneration++;
    unawaited(_refreshSafely());
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 250), () {
      unawaited(_persistSafely());
    });
  }

  Future<void> _refreshSafely() async {
    try {
      await _refreshState();
    } catch (_) {
      // A failed native query must not break window interaction.
    }
  }

  Future<void> _persistSafely() async {
    try {
      await _capture;
      await _persistState();
    } catch (_) {
      // A temporary settings-write failure must not break window interaction.
    }
  }

  Future<void> _refreshState() {
    if (!_tracking) return Future.value();
    final running = _capture;
    if (running != null) {
      _captureAgain = true;
      return running;
    }
    late final Future<void> task;
    task =
        (() async {
          do {
            _captureAgain = false;
            await _readState();
          } while (_captureAgain && _tracking);
        })().whenComplete(() {
          if (identical(_capture, task)) _capture = null;
        });
    _capture = task;
    return task;
  }

  Future<void> _readState() async {
    if (!_tracking) return;
    final generation = _captureGeneration;
    if (await windowManager.isMinimized()) return;
    if (!_tracking || generation != _captureGeneration) return;
    final fullScreen = await windowManager.isFullScreen();
    if (!_tracking || generation != _captureGeneration) return;
    final maximized = await windowManager.isMaximized();
    if (!_tracking || generation != _captureGeneration) return;
    var normalSize = _state.normalSize;
    if (!fullScreen && !maximized) {
      final size = await windowManager.getSize();
      if (size.width.isFinite &&
          size.height.isFinite &&
          size.width > 0 &&
          size.height > 0) {
        normalSize = size;
      }
    }
    if (!_tracking || generation != _captureGeneration) return;
    _state = SavedWindowState(
      normalSize: normalSize,
      maximized: maximized,
      fullScreen: fullScreen,
    ).fitTo(null);
  }

  Future<void> captureAndSave() async {
    await _refreshState();
    if (_tracking) await _persistState();
  }

  Future<void> _persistState() async {
    final file = _file;
    if (file == null) return;
    final contents = jsonEncode(_state.toJson());
    if (contents == _queuedContents) {
      await _writes;
      return;
    }
    _queuedContents = contents;
    final write = _writes.then((_) async {
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(contents);
      await temporary.rename(file.path);
    });
    _writes = write.catchError((Object _) {
      if (_queuedContents == contents) _queuedContents = null;
    });
    await write;
  }

  @override
  void onWindowResize() => _scheduleSave();
  @override
  void onWindowResized() => _scheduleSave();
  @override
  void onWindowMaximize() => _scheduleSave();
  @override
  void onWindowUnmaximize() => _scheduleSave();
  @override
  void onWindowRestore() => _scheduleSave();
  @override
  void onWindowEnterFullScreen() => _scheduleSave();
  @override
  void onWindowLeaveFullScreen() => _scheduleSave();

  @override
  void onWindowClose() => unawaited(_saveAndClose());

  Future<void> _saveAndClose() async {
    if (!_tracking || _closing) return;
    _closing = true;
    LocalDiagnostics.instance.info('window.close.begin');
    AppUpdateService.cancelAll();
    _saveTimer?.cancel();
    try {
      await windowManager.hide().timeout(const Duration(milliseconds: 80));
    } catch (_) {
      // Still exit if the platform cannot hide the window.
    }
    var allowSave = true;
    try {
      await (() async {
        // Finish only an already-running capture; do not query native state here.
        await _capture;
        if (!allowSave || !_tracking) return;
        await _persistState();
      })().timeout(const Duration(milliseconds: 200));
    } catch (_) {
      // Always permit exit even when the settings directory is unwritable.
    } finally {
      allowSave = false;
      _captureGeneration++;
      _captureAgain = false;
    }
    LocalDiagnostics.instance.info('window.destroy.begin');
    await windowManager.destroy();
  }

  Future<void> dispose() async {
    final wasTracking = _tracking;
    _tracking = false;
    _captureGeneration++;
    _saveTimer?.cancel();
    windowManager.removeListener(this);
    await _writes;
    if (wasTracking) await windowManager.setPreventClose(false);
  }
}
