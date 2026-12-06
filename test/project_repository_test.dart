import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:pdm_viewer/data/database/app_database.dart';
import 'package:pdm_viewer/data/repositories/project_repository.dart';
import 'package:pdm_viewer/data/repositories/search_repository.dart';
import 'package:pdm_viewer/domain/models/pdm_models.dart';
import 'package:pdm_viewer/domain/models/search_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'deleting files and projects compacts SQLite and preserves remaining data',
    () async {
      final temp = await Directory.systemTemp.createTemp('PdmViewerCompact');
      final database = await AppDatabase.open(
        databasePath: path.join(temp.path, 'state.db'),
      );
      addTearDown(() async {
        database.dispose();
        await temp.delete(recursive: true);
      });
      final repository = ProjectRepository(database);
      final project = await repository.createProject('Large');
      final keptProject = await repository.createProject('Keep');
      final keptFile = await repository.upsertProjectFile(
        projectId: keptProject.id,
        filePath: 'keep.pdm',
      );
      Future<String> addLargeFile(String name) async {
        final file = await repository.upsertProjectFile(
          projectId: project.id,
          filePath: name,
        );
        await repository.replaceProjectIndex(
          projectId: project.id,
          fileId: file.id,
          lastImportedHash: name,
          parsed: ParsedPdmFile(
            modelName: name,
            sourcePath: name,
            sourceName: name,
            tables: [
              for (var i = 0; i < 120; i++)
                ParsedPdmTable(
                  id: 'table-$i',
                  name: 'Table $i',
                  code: 'T$i',
                  comment: 'long comment ' * 500,
                  columns: [
                    ParsedPdmColumn(
                      id: 'column-$i',
                      name: 'ID',
                      code: 'ID',
                      dataType: 'INTEGER',
                      isPrimaryKey: false,
                      comment: 'column comment ' * 300,
                    ),
                  ],
                ),
            ],
          ),
        );
        database.select('PRAGMA wal_checkpoint(TRUNCATE)');
        return file.id;
      }

      final removedId = await addLargeFile('large.pdm');
      final beforeFileRemoval = await database.databaseFile.length();
      await repository.removeProjectFile(
        projectId: project.id,
        fileId: removedId,
      );
      expect(await database.databaseFile.length(), lessThan(beforeFileRemoval));
      expect(database.select('PRAGMA freelist_count').single.values.single, 0);
      expect(
        (await repository.getProjectFiles(keptProject.id)).single.id,
        keptFile.id,
      );
      expect((await repository.getWorkspaceStats(project.id)).tableCount, 0);

      await addLargeFile('second.pdm');
      final beforeProjectRemoval = await database.databaseFile.length();
      await repository.deleteProject(project.id);
      expect(
        await database.databaseFile.length(),
        lessThan(beforeProjectRemoval),
      );
      expect((await repository.getProjects()).single.id, keptProject.id);
      expect(
        database.select('PRAGMA integrity_check').single.values.single,
        'ok',
      );
      expect(database.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test('tree tables sort by code and stay scoped to their PDM', () async {
    final temp = await Directory.systemTemp.createTemp('PdmViewerTree');
    final database = await AppDatabase.open(
      databasePath: path.join(temp.path, 'state.db'),
    );
    addTearDown(() async {
      database.dispose();
      await temp.delete(recursive: true);
    });
    final repository = ProjectRepository(database);
    final project = await repository.createProject('Project');
    final file = await repository.upsertProjectFile(
      projectId: project.id,
      filePath: 'tables.pdm',
    );
    await repository.upsertProjectFile(
      projectId: project.id,
      filePath: 'empty.pdm',
    );
    await repository.replaceProjectIndex(
      projectId: project.id,
      fileId: file.id,
      lastImportedHash: 'one',
      parsed: const ParsedPdmFile(
        modelName: 'Tables',
        sourcePath: 'tables.pdm',
        sourceName: 'tables.pdm',
        tables: [
          ParsedPdmTable(
            id: '1',
            name: 'First',
            code: 'A',
            comment: 'Zulu',
            columns: [],
          ),
          ParsedPdmTable(
            id: '2',
            name: 'beta',
            code: 'B',
            comment: '',
            columns: [],
          ),
          ParsedPdmTable(
            id: '3',
            name: 'Last',
            code: 'C',
            comment: 'Alpha',
            columns: [],
          ),
        ],
      ),
    );
    final tables = await SearchRepository(
      database,
    ).browseTreeTables(projectId: project.id, pdmFileId: file.id);
    expect(tables.map((table) => table.displayTableLabel), [
      'Zulu',
      'beta',
      'Alpha',
    ]);
    final browse = await SearchRepository(
      database,
    ).browsePdmTables(projectId: project.id, pdmFileId: file.id);
    expect(identical(browse.treeTables, browse.codeTables), isTrue);
    expect(browse.codeTables.map((table) => table.tableCode), ['A', 'B', 'C']);
    expect(browse.treeTables.map((table) => table.tableCode), ['A', 'B', 'C']);
    final snapshot = await SearchRepository(
      database,
    ).browseWorkspaceTables(projectId: project.id);
    expect(snapshot.results, hasLength(3));
    expect(
      snapshot.files[file.id]!.codeTables.map((table) => table.tableCode),
      ['A', 'B', 'C'],
    );
    expect(
      snapshot.files[file.id]!.treeTables.map((table) => table.tableCode),
      ['A', 'B', 'C'],
    );
  });

  test('persists projects, file links, indexes, and scoped search', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'pdm_viewer_repo_test',
    );
    final database = await AppDatabase.open(
      databasePath: path.join(tempDir.path, 'state.json'),
    );
    addTearDown(() async {
      database.dispose();
      await tempDir.delete(recursive: true);
    });
    final projectRepository = ProjectRepository(database);
    final searchRepository = SearchRepository(database);

    final project = await projectRepository.createProject('API 管理');
    final projectFile = await projectRepository.upsertProjectFile(
      projectId: project.id,
      filePath: 'D:/demo/13API管理.pdm',
    );

    await projectRepository.replaceProjectIndex(
      projectId: project.id,
      fileId: projectFile.id,
      lastImportedHash: sha256
          .convert(utf8.encode('D:/demo/13API管理.pdm:index'))
          .toString(),
      parsed: const ParsedPdmFile(
        modelName: 'API 管理',
        sourcePath: 'D:/demo/13API管理.pdm',
        sourceName: '13API管理.pdm',
        tables: [
          ParsedPdmTable(
            id: 'table-1',
            name: '作业管理_作业目录表',
            code: 'FV_JOB_FOLDER',
            comment: '目录表',
            columns: [
              ParsedPdmColumn(
                id: 'column-1',
                name: '文件夹ID',
                code: 'ID',
                comment: '主键',
                dataType: 'VARCHAR2(32)',
                isPrimaryKey: true,
              ),
            ],
          ),
        ],
      ),
    );

    final reloadedProjects = await projectRepository.getProjects();
    expect(reloadedProjects, hasLength(1));

    final stats = await projectRepository.getWorkspaceStats(project.id);
    expect(stats.fileCount, 1);
    expect(stats.tableCount, 1);
    expect(stats.columnCount, 1);

    final reloadedFiles = await projectRepository.getProjectFiles(project.id);
    expect(reloadedFiles.single.lastImportedHash, isNotEmpty);

    final tableResults = await searchRepository.search(
      projectId: project.id,
      keyword: 'JOB',
      scope: SearchScope.table,
    );
    expect(tableResults, hasLength(1));
    expect(tableResults.first.tableCode, 'FV_JOB_FOLDER');

    final columnResults = await searchRepository.search(
      projectId: project.id,
      keyword: 'ID',
      scope: SearchScope.column,
    );
    expect(columnResults, hasLength(1));
    expect(columnResults.first.tableCode, 'FV_JOB_FOLDER');
    expect(columnResults.first.matchedColumnIds, ['column-1']);

    final detail = await searchRepository.getTableDetail(
      projectId: project.id,
      pdmFileId: projectFile.id,
      sourceTableId: 'table-1',
    );
    expect(detail, isNotNull);
    expect(detail!.columns, hasLength(1));

    final filteredBrowse = await searchRepository.browse(
      projectId: project.id,
      pdmFileId: projectFile.id,
    );
    expect(filteredBrowse, hasLength(1));

    final allProjectBrowse = await searchRepository.browse(projectId: null);
    expect(allProjectBrowse, hasLength(1));

    final emptySearchBrowse = await searchRepository.search(
      projectId: null,
      keyword: '',
      scope: SearchScope.table,
    );
    expect(emptySearchBrowse, hasLength(1));
  });
}
