import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdm_viewer/app/state/app_controller.dart';
import 'package:pdm_viewer/app/theme/app_theme.dart';
import 'package:pdm_viewer/data/database/app_database.dart';
import 'package:pdm_viewer/data/repositories/data_source_repository.dart';
import 'package:pdm_viewer/data/repositories/driver_repository.dart';
import 'package:pdm_viewer/data/repositories/project_repository.dart';
import 'package:pdm_viewer/data/repositories/reverse_task_preset_repository.dart';
import 'package:pdm_viewer/data/repositories/runtime_settings_repository.dart';
import 'package:pdm_viewer/data/repositories/search_repository.dart';
import 'package:pdm_viewer/data/services/java_runtime_resolver.dart';
import 'package:pdm_viewer/data/services/jdbc_reverse_service.dart';
import 'package:pdm_viewer/data/services/pdm_parser_service.dart';
import 'package:pdm_viewer/data/services/pdm_writer_service.dart';
import 'package:pdm_viewer/domain/models/pdm_models.dart';
import 'package:pdm_viewer/domain/models/search_models.dart';
import 'package:pdm_viewer/ui/views/project_list_view.dart';
import 'package:pdm_viewer/ui/widgets/project_tree_icons.dart';

void main() {
  testWidgets(
    'PDM expands sorted tables, opens details, collapses and refreshes',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(440, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      late AppController controller;
      late AppController Function() makeController;
      late ProjectRepository repository;
      late _CountingSearchRepository searches;
      late String projectId;
      late String fileId;
      ParsedPdmFile parsed(String comment) => ParsedPdmFile(
        modelName: 'Sample',
        sourcePath: 'sample.pdm',
        sourceName: 'sample.pdm',
        tables: [
          ParsedPdmTable(
            id: 'z',
            name: 'First',
            code: 'A',
            comment: 'Zulu',
            columns: const [],
          ),
          ParsedPdmTable(
            id: 'b',
            name: 'Beta',
            code: 'B',
            comment: '',
            columns: const [],
          ),
          ParsedPdmTable(
            id: 'a',
            name: 'Last',
            code: comment == 'Changed' ? 'Z_NEW' : 'Z',
            comment: comment,
            columns: const [],
          ),
        ],
      );
      await tester.runAsync(() async {
        final temp = await Directory.systemTemp.createTemp('PdmViewerTreeUI');
        final database = await AppDatabase.open(
          databasePath: '${temp.path}/state.db',
        );
        repository = ProjectRepository(database);
        final project = await repository.createProject('Sample Project');
        projectId = project.id;
        final file = await repository.upsertProjectFile(
          projectId: project.id,
          filePath: 'sample.pdm',
        );
        fileId = file.id;
        await repository.replaceProjectIndex(
          projectId: project.id,
          fileId: file.id,
          parsed: parsed('Alpha'),
          lastImportedHash: 'one',
        );
        await repository.upsertProjectFile(
          projectId: project.id,
          filePath: 'zzz-empty.pdm',
        );
        final other = await repository.createProject('Z Other Project');
        final otherFile = await repository.upsertProjectFile(
          projectId: other.id,
          filePath: 'other.pdm',
        );
        await repository.replaceProjectIndex(
          projectId: other.id,
          fileId: otherFile.id,
          parsed: ParsedPdmFile(
            modelName: 'Other',
            sourcePath: 'other.pdm',
            sourceName: 'other.pdm',
            tables: parsed('Other').tables,
          ),
          lastImportedHash: 'other',
        );
        final resolver = JavaRuntimeResolver();
        searches = _CountingSearchRepository(database);
        makeController = () => AppController(
          projectRepository: repository,
          searchRepository: searches,
          parserService: PdmParserService(),
          driverRepository: DriverRepository(database),
          dataSourceRepository: DataSourceRepository(database),
          reverseTaskPresetRepository: ReverseTaskPresetRepository(database),
          runtimeSettingsRepository: RuntimeSettingsRepository(database),
          javaRuntimeResolver: resolver,
          jdbcReverseService: JdbcReverseService(
            workspaceDirectory: database.rootDirectory,
            javaRuntimeResolver: resolver,
          ),
          pdmWriterService: PdmWriterService(),
        );
        controller = makeController();
        await controller.initialize();
        addTearDown(() async {
          controller.dispose();
          database.dispose();
          await temp.delete(recursive: true);
        });
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(),
          home: Scaffold(
            body: AnimatedBuilder(
              animation: controller,
              builder: (context, _) => ProjectListView(controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.expandedProjectIds, isEmpty);
      expect(controller.searchTarget, SearchTarget.allProjects);
      expect(controller.results, hasLength(6));
      expect(find.text('sample.pdm'), findsNothing);
      final rootRow = find
          .ancestor(of: find.text('项目'), matching: find.byType(InkWell))
          .first;
      expect(
        find.descendant(
          of: rootRow,
          matching: find.byIcon(Icons.arrow_drop_down),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: rootRow, matching: find.byIcon(Icons.arrow_right)),
        findsNothing,
      );
      expect(find.byTooltip('收缩全部'), findsNothing);
      expect(find.byTooltip('收起全部'), findsOneWidget);
      final rootFolder = find.descendant(
        of: rootRow,
        matching: find.byType(ProjectFolderIcon),
      );
      expect(tester.getTopLeft(rootFolder).dx, closeTo(9, 0.1));
      final rootPosition = tester.getCenter(find.text('项目'));
      final rootGesture = await tester.createGesture();
      await tester.runAsync(() async {
        await rootGesture.down(
          rootPosition,
          timeStamp: const Duration(seconds: 1),
        );
        await rootGesture.up(timeStamp: const Duration(milliseconds: 1010));
      });
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(() async {
        await rootGesture.down(
          rootPosition,
          timeStamp: const Duration(milliseconds: 1100),
        );
        await rootGesture.up(timeStamp: const Duration(milliseconds: 1110));
        for (var i = 0; i < 100 && controller.isSearching; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Sample Project'), findsOneWidget);
      expect(find.text('Z Other Project'), findsOneWidget);
      expect(controller.expandedProjectIds, isEmpty);
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == '展开全部',
            ),
          )
          .onPressed!();
      await tester.pumpAndSettle();
      expect(controller.expandedProjectIds, hasLength(2));
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == '收起全部',
            ),
          )
          .onPressed!();
      await tester.pumpAndSettle();
      expect(controller.expandedProjectIds, isEmpty);
      expect(find.text('Sample Project'), findsOneWidget);
      expect(find.text('Z Other Project'), findsOneWidget);
      expect(find.text('sample.pdm'), findsNothing);
      await tester.runAsync(() async {
        await controller.selectProject(
          controller.projects.firstWhere((project) => project.id == projectId),
        );
      });
      controller.toggleProjectExpansion(projectId);
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsNothing);
      expect(find.byType(PowerDesignerPdmIcon), findsNWidgets(2));
      final pdmImage = tester.widget<Image>(
        find.descendant(
          of: find.byType(PowerDesignerPdmIcon).first,
          matching: find.byType(Image),
        ),
      );
      expect(
        (pdmImage.image as AssetImage).assetName,
        'assets/logo-powerdesigner.png',
      );
      final projectRow = find
          .ancestor(
            of: find.text('Sample Project'),
            matching: find.byType(InkWell),
          )
          .first;
      final projectArrow = find
          .descendant(of: projectRow, matching: find.byType(IconButton))
          .first;
      expect(
        tester
            .getTopLeft(
              find.descendant(
                of: projectRow,
                matching: find.byType(ProjectFolderIcon),
              ),
            )
            .dx,
        closeTo(33, 0.1),
      );
      expect(
        tester.getTopLeft(find.byType(PowerDesignerPdmIcon).first).dx,
        closeTo(45, 0.1),
      );
      final homeVersion = controller.workspaceHomeActivationVersion;
      await tester.tap(projectArrow);
      await tester.pumpAndSettle();
      expect(find.text('sample.pdm'), findsNothing);
      expect(controller.workspaceHomeActivationVersion, homeVersion);
      await tester.tap(projectArrow);
      await tester.pumpAndSettle();
      expect(find.text('sample.pdm'), findsOneWidget);
      expect(
        tester
            .widgetList<ProjectFolderIcon>(find.byType(ProjectFolderIcon))
            .any((icon) => icon.expanded),
        isTrue,
      );
      expect(controller.results, hasLength(3));
      expect(
        controller
            .readyPdmTables(projectId: projectId, pdmFileId: fileId)
            ?.codeTables,
        hasLength(3),
      );
      expect(
        controller.results.every((result) => result.projectId == projectId),
        isTrue,
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('zzz-empty.pdm'));
      });
      // The tree query runs outside the widget-test clock.
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if (!controller.isSearching) break;
      }
      await tester.pumpAndSettle();
      expect(controller.results, isEmpty);
      expect(find.text('没有表'), findsNothing);
      await tester.runAsync(() async {
        await tester.tap(find.text('Sample Project'));
        for (var i = 0; i < 100 && controller.isSearching; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(controller.results, hasLength(3));
      expect(controller.selectedPdmFileId, isNull);
      await tester.runAsync(() async {
        await tester.tap(find.text('Sample Project'));
      });
      await tester.pumpAndSettle();
      Future<void> waitFor(String name) async {
        for (var i = 0; i < 100 && find.text(name).evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.text(name), findsOneWidget);
      }

      var pointerTime = 1000;
      Future<void> doubleClick(Finder node) async {
        final position = tester.getCenter(node);
        final gesture = await tester.createGesture();
        await tester.runAsync(() async {
          await gesture.down(
            position,
            timeStamp: Duration(milliseconds: pointerTime),
          );
          await gesture.up(timeStamp: Duration(milliseconds: pointerTime + 10));
        });
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() async {
          await gesture.down(
            position,
            timeStamp: Duration(milliseconds: pointerTime + 100),
          );
          await gesture.up(
            timeStamp: Duration(milliseconds: pointerTime + 110),
          );
          for (var i = 0; i < 100 && controller.isSearching; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        pointerTime += 1000;
        await tester.pump();
      }

      await doubleClick(find.text('Sample Project'));
      await tester.pumpAndSettle();
      expect(find.text('sample.pdm'), findsNothing);
      await doubleClick(find.text('Sample Project'));
      await tester.pumpAndSettle();
      expect(find.text('sample.pdm'), findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(find.text('sample.pdm'));
      });
      await tester.pump();
      expect(find.text('Z'), findsNothing);
      await doubleClick(find.text('sample.pdm'));
      expect(find.text('正在加载表...'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Z'), findsOneWidget);
      expect(searches.treeLoads, 0);
      await waitFor('Z');
      final tableRow = find.byKey(
        ValueKey(
          'tree-table-${controller.readyPdmTables(projectId: projectId, pdmFileId: fileId)!.codeTables.first.id}',
        ),
      );
      final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await hover.addPointer(location: Offset.zero);
      await hover.moveTo(tester.getCenter(tableRow));
      await tester.pumpAndSettle();
      final previewButton = find.descendant(
        of: tableRow,
        matching: find.byTooltip('预览 SQL'),
      );
      expect(previewButton, findsOneWidget);
      final actionsOpacity = tester.widget<Opacity>(
        find.ancestor(of: previewButton, matching: find.byType(Opacity)).first,
      );
      expect(actionsOpacity.opacity, 1);
      await tester.tap(tableRow, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(PopupMenuItem<String>, '预览 SQL'),
        findsOneWidget,
      );
      expect(controller.openTableTabs, isEmpty);
      await tester.tapAt(const Offset(430, 590));
      await tester.pumpAndSettle();
      await hover.removePointer();
      expect(
        tester.getTopLeft(find.byType(ProjectTableIcon).first).dx,
        closeTo(57, 0.1),
      );
      controller.collapseAllProjectNodes();
      await tester.pumpAndSettle();
      expect(find.text('sample.pdm'), findsNothing);
      expect(find.text('Sample Project'), findsOneWidget);
      controller.toggleProjectExpansion(projectId);
      await tester.pumpAndSettle();
      expect(find.text('Z'), findsNothing);
      await doubleClick(find.text('sample.pdm'));
      await waitFor('Z');
      expect(
        tester.getTopLeft(find.text('A')).dy,
        lessThan(tester.getTopLeft(find.text('B')).dy),
      );
      expect(
        tester.getTopLeft(find.text('B')).dy,
        lessThan(tester.getTopLeft(find.text('Z')).dy),
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Z'));
      });
      await tester.pumpAndSettle();
      expect(controller.openTableTabs, hasLength(1));
      expect(controller.activeTableTab?.tableCode, 'Z');
      final queriesBeforeCollapse = searches.treeLoads;
      await tester.runAsync(() async {
        await tester.tap(find.text('sample.pdm'));
      });
      await tester.pumpAndSettle();
      expect(find.text('Z'), findsOneWidget);
      await doubleClick(find.text('sample.pdm'));
      await tester.pumpAndSettle();
      expect(find.text('Z'), findsNothing);
      expect(controller.openTableTabs, hasLength(1));
      expect(searches.treeLoads, queriesBeforeCollapse);
      final rightTable = (await controller.loadTreeTables(
        projectId: projectId,
        pdmFileId: fileId,
      )).firstWhere((table) => table.tableCode == 'Z');
      final otherProject = controller.projects.firstWhere(
        (project) => project.id != projectId,
      );
      controller.toggleProjectExpansion(otherProject.id);
      await tester.pumpAndSettle();
      final emptyRow = find
          .ancestor(
            of: find.text('zzz-empty.pdm'),
            matching: find.byType(InkWell),
          )
          .first;
      await tester.tap(
        find.descendant(of: emptyRow, matching: find.byType(IconButton)).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('没有表'), findsOneWidget);
      expect(controller.isProjectExpanded(projectId), isTrue);
      controller.toggleProjectExpansion(projectId);
      expect(controller.isProjectExpanded(projectId), isFalse);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ListView>(find.byType(ListView))
            .childrenDelegate
            .estimatedChildCount,
        3,
      );
      expect(find.text('sample.pdm').hitTestable(), findsNothing);
      await tester.runAsync(() => controller.selectResult(rightTable));
      await tester.pumpAndSettle();
      expect(controller.isProjectExpanded(projectId), isTrue);
      expect(controller.expandedProjectIds, {projectId});
      expect(find.text('没有表'), findsNothing);
      expect(find.text('other.pdm').hitTestable(), findsNothing);
      expect(find.text('sample.pdm'), findsOneWidget);
      expect(find.text('Z'), findsOneWidget);
      expect(find.byType(ProjectTableIcon), findsNWidgets(3));
      await doubleClick(find.text('sample.pdm'));
      await tester.pumpAndSettle();
      expect(find.text('Z'), findsNothing);
      await tester.runAsync(
        () => controller.selectTableTab(controller.activeTableTabId!),
      );
      await tester.pumpAndSettle();
      expect(find.text('Z'), findsOneWidget);
      await doubleClick(find.text('sample.pdm'));
      await tester.pumpAndSettle();
      expect(find.text('Z'), findsNothing);
      final load = controller.loadTreeTables(
        projectId: projectId,
        pdmFileId: fileId,
      );
      expect(
        identical(
          load,
          controller.loadTreeTables(projectId: projectId, pdmFileId: fileId),
        ),
        isTrue,
      );
      expect(searches.treeLoads, queriesBeforeCollapse);
      await tester.runAsync(() async {
        await repository.replaceProjectIndex(
          projectId: projectId,
          fileId: fileId,
          parsed: parsed('Changed'),
          lastImportedHash: 'two',
        );
        await controller.selectProject(controller.selectedProject!);
      });
      await tester.pumpAndSettle();
      await doubleClick(find.text('sample.pdm'));
      await waitFor('Z_NEW');
      expect(find.text('Alpha'), findsNothing);
      await tester.runAsync(() async {
        await repository.replaceProjectIndex(
          projectId: projectId,
          fileId: fileId,
          lastImportedHash: 'large',
          parsed: ParsedPdmFile(
            modelName: 'Large',
            sourcePath: 'sample.pdm',
            sourceName: 'sample.pdm',
            tables: [
              for (var i = 0; i < 1000; i++)
                ParsedPdmTable(
                  id: '$i',
                  name: 'Table ${i.toString().padLeft(4, '0')}',
                  code: 'T$i',
                  comment: '',
                  columns: const [],
                ),
            ],
          ),
        );
        await controller.selectProject(controller.selectedProject!);
      });
      await tester.pump();
      await waitFor('T0');
      expect(find.byType(ProjectTableIcon).evaluate().length, lessThan(30));
      final list = tester.widget<ListView>(find.byType(ListView));
      list.controller!.jumpTo(list.controller!.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('T999'), findsOneWidget);
      final firstTable = controller
          .readyPdmTables(projectId: projectId, pdmFileId: fileId)!
          .treeTables
          .first;
      await tester.runAsync(() => controller.selectResult(firstTable));
      await tester.pumpAndSettle();
      expect(find.text('T0'), findsOneWidget);
      expect(list.controller!.offset, lessThan(100));
      await tester.runAsync(() async {
        final file = (await repository.getProjectFiles(
          projectId,
        )).firstWhere((file) => file.id == fileId);
        await controller.removePdmFile(projectId, file);
      });
      await tester.pumpAndSettle();
      expect(find.text('sample.pdm'), findsNothing);
      expect(controller.openTableTabs, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await repository.deleteProject(
          controller.projects
              .firstWhere((project) => project.id != projectId)
              .id,
        );
        final single = makeController();
        try {
          await single.initialize();
          await single.checkForChangedPdmFilesOnStartup();
          expect(single.projects, hasLength(1));
          expect(single.selectedProject!.id, projectId);
          expect(single.searchTarget, SearchTarget.currentProject);
          expect(single.expandedProjectIds, {projectId});
        } finally {
          single.dispose();
        }
      });
    },
  );
}

class _CountingSearchRepository extends SearchRepository {
  _CountingSearchRepository(super.database);

  int treeLoads = 0;

  @override
  Future<PdmTableBrowse> browsePdmTables({
    required String projectId,
    required String pdmFileId,
  }) {
    treeLoads++;
    return super.browsePdmTables(projectId: projectId, pdmFileId: pdmFileId);
  }
}
