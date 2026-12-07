import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

/// Best-effort diagnostics, independent of plugins and the project database.
class LocalDiagnostics {
  LocalDiagnostics({this.maxBytes = 10 * 1024 * 1024}) : assert(maxBytes >= 128);

  static final instance = LocalDiagnostics();
  final int maxBytes;
  File? _file;

  static Directory defaultDirectory() {
    final env = Platform.environment;
    if (Platform.isWindows) {
      return Directory(
        path.join(
          env['LOCALAPPDATA'] ?? Directory.systemTemp.path,
          'PdmViewer',
          'logs',
        ),
      );
    }
    if (Platform.isMacOS) {
      return Directory(
        path.join(
          env['HOME'] ?? Directory.systemTemp.path,
          'Library',
          'Logs',
          'PdmViewer',
        ),
      );
    }
    return Directory(
      path.join(
        env['XDG_STATE_HOME'] ??
            path.join(
              env['HOME'] ?? Directory.systemTemp.path,
              '.local',
              'state',
            ),
        'PdmViewer',
        'logs',
      ),
    );
  }

  void initialize({Directory? directory}) {
    try {
      final root = directory ?? defaultDirectory();
      root.createSync(recursive: true);
      _file = File(path.join(root.path, 'app.log'));
      info(
        'session.start pid=$pid os=${Platform.operatingSystem} '
        'osVersion=${Platform.operatingSystemVersion} dart=${Platform.version}',
      );
    } catch (_) {
      // Logging must never prevent startup, including on read-only profiles.
    }
  }

  void info(String message) => _write('INFO', message);

  void error(String source, Object error, StackTrace stack) {
    // Error messages may contain connection strings, SQL or model content.
    // Keep the exception type and stack, not arbitrary exception payloads.
    _write('ERROR', '$source type=${error.runtimeType}\n$stack');
  }

  Future<T> step<T>(String name, Future<T> Function() action) async {
    final watch = Stopwatch()..start();
    info('$name.begin');
    final pending = Timer.periodic(const Duration(seconds: 5), (_) {
      info('$name.pending elapsedMs=${watch.elapsedMilliseconds}');
    });
    try {
      final value = await action();
      info('$name.end elapsedMs=${watch.elapsedMilliseconds}');
      return value;
    } catch (e, stack) {
      error('$name.failed elapsedMs=${watch.elapsedMilliseconds}', e, stack);
      rethrow;
    } finally {
      pending.cancel();
    }
  }

  void _write(String level, String message) {
    final file = _file;
    if (file == null) return;
    RandomAccessFile? lock;
    try {
      // Non-blocking across application instances: diagnostics must not hold up
      // startup or shutdown just because another process is rotating the log.
      lock = File('${file.path}.lock').openSync(mode: FileMode.append);
      lock.lockSync(FileLock.exclusive);
      final bounded = message.length > 24000
          ? '${message.substring(0, 24000)}\n[truncated]'
          : message;
      List<int> bytes = utf8.encode(
        '${DateTime.now().toIso8601String()} [$level] [pid=$pid] $bounded\n',
      );
      if (bytes.length > maxBytes) {
        final marker = utf8.encode('\n[truncated]\n');
        var end = maxBytes - marker.length;
        // Do not split a UTF-8 character at the size boundary.
        while (end > 0 && (bytes[end] & 0xc0) == 0x80) {
          end--;
        }
        bytes = [...bytes.sublist(0, end), ...marker];
      }
      if (file.existsSync() && file.lengthSync() + bytes.length > maxBytes) {
        final backup = File('${file.path}.1');
        if (backup.existsSync()) backup.deleteSync();
        file.renameSync(backup.path);
      }
      file.writeAsBytesSync(bytes, mode: FileMode.append);
    } catch (_) {
      // Disk errors must not recurse through the global error handlers.
    } finally {
      try {
        lock?.closeSync();
      } catch (_) {
        // Closing the handle also releases its file lock.
      }
    }
  }
}
