import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdm_viewer/app/theme/app_theme.dart';
import 'package:pdm_viewer/domain/models/pdm_models.dart';
import 'package:pdm_viewer/domain/models/search_models.dart';
import 'package:pdm_viewer/ui/views/project_workspace_view.dart';

class _SavePicker extends FilePicker {
  _SavePicker(this.path);
  final String path;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async => path;
}

void main() {
  testWidgets('preview case controls preview, copy and full file export', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final temp = await tester.runAsync(
      () => Directory.systemTemp.createTemp('PdmViewerSqlCase'),
    );
    final file = File('${temp!.path}/export.sql');
    FilePicker.platform = FilePickerIO();
    final oldPicker = FilePicker.platform;
    FilePicker.platform = _SavePicker(file.path);
    addTearDown(() async {
      FilePicker.platform = oldPicker;
      await temp.delete(recursive: true);
    });
    String copied = '';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final targets = [
      for (var i = 0; i < 201; i++)
        SearchResultItem(
          id: '$i',
          projectId: 'p',
          projectName: 'Sample',
          title: 'Table$i',
          subtitle: 'Table$i',
          comment: 'Mixed Comment',
          sourcePdm: 'sample.pdm',
          sourceTableId: '$i',
          pdmFileId: 'f',
          matchedColumnIds: const [],
          tableName: 'Table$i',
          tableCode: 'Table$i',
        ),
    ];
    TableDetail detail(SearchResultItem result) => TableDetail(
      tableName: result.title,
      tableCode: result.tableCode!,
      comment: 'Mixed Comment',
      sourcePdm: 'sample.pdm',
      columns: const [
        TableDetailColumn(
          id: 'id',
          name: 'MyId',
          code: 'MyId',
          dataType: 'VARCHAR(20)',
          defaultValue: "'MiXeD'",
          isPrimaryKey: false,
          comment: 'Mixed Column',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showSqlPreviewDialog(
                context: context,
                targets: targets,
                loadDetail: (result) async => detail(result),
                loadDetails: (results) async => {
                  for (final result in results)
                    '${result.projectId}\u0000${result.pdmFileId}\u0000${result.sourceTableId}':
                        detail(result),
                },
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(copied, contains('CREATE TABLE TABLE200'));
    expect(copied, contains("DEFAULT 'MiXeD'"));
    await tester.tap(find.text('小写'));
    await tester.pumpAndSettle();
    final visibleSql = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((text) => text.textSpan?.toPlainText() ?? text.data ?? '')
        .join('\n');
    expect(visibleSql, contains('create table table0'));
    expect(visibleSql, isNot(contains('create table table200')));
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(copied, contains('create table table200'));
    expect(copied, isNot(contains('CREATE TABLE')));
    expect(copied, contains("default 'MiXeD'"));
    expect(copied, contains("'Mixed Comment'"));
    final lowerCopy = copied;
    copied = '';
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(copied, lowerCopy);
    await tester.runAsync(() async {
      await tester.tap(find.text('保存到文件'));
      for (var i = 0; i < 100; i++) {
        if (await file.exists() && await file.length() > 0) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    final saved = await tester.runAsync(() => file.readAsString());
    expect(saved, copied);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });
}
