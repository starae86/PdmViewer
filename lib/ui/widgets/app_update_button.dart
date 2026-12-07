import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/l10n/app_strings.dart';
import '../../data/services/app_update_service.dart';

Future<void> showAppUpdateDialog(
  BuildContext context, {
  AppUpdateService? service,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const LText('检查更新'),
    content: AppUpdateButton(service: service, checkOnOpen: true),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const LText('关闭'),
      ),
    ],
  ),
);

class AppUpdateButton extends StatefulWidget {
  const AppUpdateButton({super.key, this.service, this.checkOnOpen = false});

  final AppUpdateService? service;
  final bool checkOnOpen;

  @override
  State<AppUpdateButton> createState() => _AppUpdateButtonState();
}

class _AppUpdateButtonState extends State<AppUpdateButton> {
  late final AppUpdateService _service = widget.service ?? AppUpdateService();
  bool _checking = false;
  bool _checked = false;
  AppUpdateResult? _update;

  @override
  void initState() {
    super.initState();
    if (widget.checkOnOpen) _check();
  }

  @override
  void dispose() {
    _service.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    AppUpdateResult? update;
    try {
      final result = await _service.check();
      if (result.hasUpdate) update = result;
    } catch (_) {
      // This compact control reports only confirmed updates, not error details.
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _checked = true;
      _update = update;
    });
  }

  Future<void> _openUpdate() async {
    final update = _update;
    if (update == null) return;
    try {
      await launchUrl(update.releaseUrl, mode: LaunchMode.externalApplication);
    } catch (_) {
      // The About dialog also exposes the repository release links.
    }
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: _update != null
        ? '${context.tr('前往下载')} ${_update!.latestVersion}'
        : context.tr('检查更新'),
    child: TextButton(
      onPressed: _checking
          ? null
          : _update != null
          ? _openUpdate
          : _check,
      child: LText(
        _checking
            ? '检查中...'
            : _update != null
            ? '有更新'
            : _checked
            ? '无更新'
            : '检查更新',
      ),
    ),
  );
}
