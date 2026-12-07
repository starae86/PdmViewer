import 'dart:io';

class LocalDirectoryService {
  LocalDirectoryService({
    String? platform,
    Future<void> Function(String, List<String>)? launch,
  }) : _platform = platform ?? Platform.operatingSystem,
       _launch = launch ?? _start;

  final String _platform;
  final Future<void> Function(String, List<String>) _launch;

  static Future<void> _start(String executable, List<String> arguments) async {
    await Process.start(executable, arguments, mode: ProcessStartMode.detached);
  }

  Future<String?> open(String directory, {bool create = false}) async {
    try {
      final folder = Directory(directory);
      if (create) await folder.create(recursive: true);
      if (!await folder.exists()) return '打开目录失败：$directory';
      final executable = switch (_platform) {
        'windows' => 'explorer.exe',
        'macos' => 'open',
        'linux' => 'xdg-open',
        _ => null,
      };
      if (executable == null) return '当前平台暂不支持直接打开目录：$directory';
      await _launch(executable, [folder.absolute.path]);
      return null;
    } catch (_) {
      return '打开目录失败：$directory';
    }
  }
}
