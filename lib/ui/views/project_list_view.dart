import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import '../../app/l10n/app_strings.dart';

import '../../app/state/app_controller.dart';
import '../../app/theme/app_theme.dart';
import '../widgets/chrome_surface.dart';
import '../widgets/project_tree_icons.dart';
import '../widgets/user_guide.dart';
import '../../domain/models/project.dart';
import '../../domain/models/search_models.dart';
import 'project_workspace_view.dart';

class ProjectListView extends StatelessWidget {
  const ProjectListView({
    super.key,
    required this.controller,
    this.suppressHover = false,
  });

  final AppController controller;
  final bool suppressHover;

  @override
  Widget build(BuildContext context) {
    return ChromeSurface(
      child: Column(
        children: [
          _ProjectTreeRootNode(
            selected: controller.searchTarget == SearchTarget.allProjects,
            onSelect: controller.selectProjectRoot,
            suppressHover: suppressHover,
            onExpandAll: controller.expandAllProjectNodes,
            onCollapseAll: controller.collapseAllProjectNodes,
            onLocateActivePdm: () => _locateActivePdm(context),
            onCreateProject: () => _createProject(context),
          ),
          Expanded(
            child: _ProjectTreeBody(
              controller: controller,
              suppressHover: suppressHover,
              onCreateProject: () => _createProject(context),
              onEditProject: (project) => _showProjectDialog(
                context,
                title: '修改项目名称',
                initialValue: project.name,
                onSubmit: (value) =>
                    controller.renameProject(project.id, value),
              ),
              onDeleteProject: (project) =>
                  _confirmDeleteProject(context, project),
              onImportPdm: (project) => _importPdm(context, project),
              onPreviewProject: (project) =>
                  _previewProjectSql(context, project),
              onProjectSecondaryTapDown: (project, globalPosition) =>
                  _showProjectContextMenu(context, project, globalPosition),
              onDeletePdm: (project, file) =>
                  _confirmDeletePdm(context, project, file),
              onPreviewPdm: (project, file) =>
                  _previewPdmSql(context, project, file),
              onPdmSecondaryTapDown: (project, file, globalPosition) =>
                  _showPdmContextMenu(context, project, file, globalPosition),
              onOpenPdmFolder: (file) => _openPdmFolder(context, file),
              onPreviewTable: (table) => _previewTableSql(context, table),
              onTableSecondaryTapDown: (table, position) =>
                  _showTableContextMenu(context, table, position),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _createProject(BuildContext context) async {
    final guide = UserGuideScope.maybeOf(context);
    final before = controller.projects.length;
    Future<void> create() => _showProjectDialog(
      context,
      title: '新建项目',
      onSubmit: controller.createProject,
    );
    if (guide == null) {
      await create();
    } else {
      await guide.performAction(
        UserGuideTarget.createProject,
        create,
        shouldAdvance: () => controller.projects.length > before,
      );
    }
  }

  Future<void> _locateActivePdm(BuildContext context) async {
    final fileId = await controller.locateActiveTablePdm();
    if (fileId == null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: LText('当前没有已打开的表详情。')));
    }
  }

  Future<void> _showProjectDialog(
    BuildContext context, {
    required String title,
    String initialValue = '',
    required Future<String?> Function(String value) onSubmit,
  }) async {
    final inputController = TextEditingController(text: initialValue);
    final messenger = ScaffoldMessenger.of(context);
    Future<String?>? pendingSubmit;

    Future<void> submit(BuildContext dialogContext) async {
      final value = inputController.text.trim();
      if (value.isEmpty) {
        messenger.showSnackBar(const SnackBar(content: LText('项目名称不能为空。')));
        return;
      }

      Navigator.of(dialogContext).pop();
      pendingSubmit = onSubmit(value);
      final error = await pendingSubmit;
      if (error != null && context.mounted) {
        messenger.showSnackBar(SnackBar(content: LText(error)));
      }
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: LText(title),
          content: TextField(
            controller: inputController,
            autofocus: true,
            decoration: InputDecoration(
              hintText: context.tr('项目名称'),
              isDense: true,
            ),
            onSubmitted: (_) => submit(dialogContext),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const LText('取消'),
            ),
            FilledButton(
              onPressed: () => submit(dialogContext),
              child: const LText('保存'),
            ),
          ],
        );
      },
    );
    await pendingSubmit;
  }

  Future<void> _confirmDeleteProject(
    BuildContext context,
    ProjectRecord project,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) {
            return AlertDialog(
              title: const LText('删除项目'),
              content: LText('确认删除项目“${project.name}”吗？其关联的 PDM 和索引会一并清理。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const LText('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const LText('删除'),
                ),
              ],
            );
          },
        ) ??
        false;

    if (!confirmed) {
      return;
    }

    final error = await controller.deleteProject(project.id);
    if (error != null && context.mounted) {
      messenger.showSnackBar(SnackBar(content: LText(error)));
    }
  }

  Future<void> _confirmDeletePdm(
    BuildContext context,
    ProjectRecord project,
    ProjectPdmFileRecord file,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) {
            return AlertDialog(
              title: const LText('删除 PDM'),
              content: LText(
                '确认将“${file.displayName}”从项目“${project.name}”中移除吗？',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const LText('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const LText('移除'),
                ),
              ],
            );
          },
        ) ??
        false;

    if (!confirmed) {
      return;
    }

    final error = await controller.removePdmFile(project.id, file);
    if (error != null && context.mounted) {
      messenger.showSnackBar(SnackBar(content: LText(error)));
    }
  }

  Future<void> _importPdm(BuildContext context, ProjectRecord project) async {
    final guide = UserGuideScope.maybeOf(context);
    final before = controller.projectFilesFor(project.id).length;
    Future<void> importFiles() async {
      final message = await controller.importPdmFilesForProject(
        project.id,
        dialogTitle: context.tr('选择一个或多个 PDM 文件'),
      );
      if (message != null && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: LText(message)));
      }
    }

    if (guide == null) {
      await importFiles();
    } else {
      await guide.performAction(
        UserGuideTarget.importPdm,
        importFiles,
        shouldAdvance: () =>
            controller.projectFilesFor(project.id).length > before,
      );
    }
  }

  Future<void> _openPdmFolder(
    BuildContext context,
    ProjectPdmFileRecord file,
  ) async {
    final message = await controller.openPdmFolder(file.path);
    if (message != null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: LText(message)));
    }
  }

  Future<void> _previewProjectSql(
    BuildContext context,
    ProjectRecord project,
  ) async {
    final targets = await controller.loadPreviewTargetsForProject(project.id);
    if (!context.mounted || targets.isEmpty) {
      return;
    }
    await showSqlPreviewDialog(
      context: context,
      targets: targets,
      loadDetail: controller.loadTableDetailForResult,
      loadDetails: controller.loadTableDetailsForResults,
      suggestedFileName: buildPreviewSuggestedFileNameForProject(project.name),
    );
  }

  Future<void> _previewPdmSql(
    BuildContext context,
    ProjectRecord project,
    ProjectPdmFileRecord file,
  ) async {
    final targets = await controller.loadPreviewTargetsForPdmFile(
      projectId: project.id,
      pdmFileId: file.id,
    );
    if (!context.mounted || targets.isEmpty) {
      return;
    }
    await showSqlPreviewDialog(
      context: context,
      targets: targets,
      loadDetail: controller.loadTableDetailForResult,
      loadDetails: controller.loadTableDetailsForResults,
      suggestedFileName: buildPreviewSuggestedFileNameForPdm(file.displayName),
    );
  }

  Future<void> _previewTableSql(BuildContext context, SearchResultItem table) =>
      showSqlPreviewDialog(
        context: context,
        targets: [table],
        loadDetail: controller.loadTableDetailForResult,
        loadDetails: controller.loadTableDetailsForResults,
        suggestedFileName: buildPreviewSuggestedFileNameForResults([table]),
      );

  Future<void> _showTableContextMenu(
    BuildContext context,
    SearchResultItem table,
    Offset position,
  ) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(position.dx, position.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: const [
        PopupMenuItem(value: 'previewSql', height: 36, child: LText('预览 SQL')),
      ],
    );
    if (action == 'previewSql' && context.mounted) {
      await _previewTableSql(context, table);
    }
  }

  Future<void> _showProjectContextMenu(
    BuildContext context,
    ProjectRecord project,
    Offset globalPosition,
  ) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: const [
        PopupMenuItem<String>(
          value: 'importPdm',
          height: 36,
          child: LText('新增 PDM'),
        ),
        PopupMenuItem<String>(
          value: 'renameProject',
          height: 36,
          child: LText('修改项目'),
        ),
        PopupMenuItem<String>(
          value: 'previewSql',
          height: 36,
          child: LText('预览 SQL'),
        ),
        PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'deleteProject',
          height: 36,
          child: LText('删除项目'),
        ),
      ],
    );
    if (!context.mounted) {
      return;
    }
    switch (action) {
      case 'importPdm':
        await _importPdm(context, project);
      case 'renameProject':
        await _showProjectDialog(
          context,
          title: '修改项目名称',
          initialValue: project.name,
          onSubmit: (value) => controller.renameProject(project.id, value),
        );
      case 'previewSql':
        await _previewProjectSql(context, project);
      case 'deleteProject':
        await _confirmDeleteProject(context, project);
    }
  }

  Future<void> _showPdmContextMenu(
    BuildContext context,
    ProjectRecord project,
    ProjectPdmFileRecord file,
    Offset globalPosition,
  ) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: const [
        PopupMenuItem<String>(
          value: 'openFolder',
          height: 36,
          child: LText('打开所在文件夹'),
        ),
        PopupMenuItem<String>(
          value: 'previewSql',
          height: 36,
          child: LText('预览 SQL'),
        ),
        PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'deletePdm',
          height: 36,
          child: LText('删除 PDM'),
        ),
      ],
    );
    if (!context.mounted) {
      return;
    }
    switch (action) {
      case 'openFolder':
        await _openPdmFolder(context, file);
      case 'previewSql':
        await _previewPdmSql(context, project, file);
      case 'deletePdm':
        await _confirmDeletePdm(context, project, file);
    }
  }
}

class _ProjectTreeBody extends StatefulWidget {
  const _ProjectTreeBody({
    required this.controller,
    required this.suppressHover,
    required this.onCreateProject,
    required this.onEditProject,
    required this.onDeleteProject,
    required this.onImportPdm,
    required this.onPreviewProject,
    required this.onProjectSecondaryTapDown,
    required this.onDeletePdm,
    required this.onPreviewPdm,
    required this.onPdmSecondaryTapDown,
    required this.onOpenPdmFolder,
    required this.onPreviewTable,
    required this.onTableSecondaryTapDown,
  });

  final AppController controller;
  final bool suppressHover;
  final VoidCallback onCreateProject;
  final ValueChanged<ProjectRecord> onEditProject;
  final ValueChanged<ProjectRecord> onDeleteProject;
  final ValueChanged<ProjectRecord> onImportPdm;
  final ValueChanged<ProjectRecord> onPreviewProject;
  final void Function(ProjectRecord project, Offset globalPosition)
  onProjectSecondaryTapDown;
  final void Function(ProjectRecord project, ProjectPdmFileRecord file)
  onDeletePdm;
  final void Function(ProjectRecord project, ProjectPdmFileRecord file)
  onPreviewPdm;
  final void Function(
    ProjectRecord project,
    ProjectPdmFileRecord file,
    Offset globalPosition,
  )
  onPdmSecondaryTapDown;
  final ValueChanged<ProjectPdmFileRecord> onOpenPdmFolder;
  final ValueChanged<SearchResultItem> onPreviewTable;
  final void Function(SearchResultItem table, Offset position)
  onTableSecondaryTapDown;

  @override
  State<_ProjectTreeBody> createState() => _ProjectTreeBodyState();
}

class _ProjectTreeBodyState extends State<_ProjectTreeBody> {
  static const double _rowHeight = 30;
  final ScrollController _scrollController = ScrollController();
  String? _lastGuideStep;
  final Set<String> _expandedPdmIds = {};
  final Map<String, _PdmTreeData> _pdmTables = {};
  int _lastLocationVersion = 0;
  int _lastRevealVersion = 0;
  int _lastCollapseVersion = 0;
  String? _pendingRevealFileId;
  String? _pendingRevealTableId;
  bool _entriesDirty = true;
  List<ProjectRecord>? _lastProjects;
  Set<String> _lastExpandedProjects = {};
  Map<String, List<ProjectPdmFileRecord>> _lastProjectFiles = {};
  List<_TreeEntry> _visibleEntries = const [];

  List<_TreeEntry> _entriesFor(AppController controller) {
    final expanded = controller.expandedProjectIds;
    final unchanged =
        identical(_lastProjects, controller.projects) &&
        setEquals(expanded, _lastExpandedProjects) &&
        controller.projects.every(
          (project) => identical(
            _lastProjectFiles[project.id],
            controller.projectFilesFor(project.id),
          ),
        );
    if (!_entriesDirty && unchanged) return _visibleEntries;
    _entriesDirty = false;
    _lastProjects = controller.projects;
    _lastExpandedProjects = expanded;
    _lastProjectFiles = {
      for (final p in controller.projects)
        p.id: controller.projectFilesFor(p.id),
    };
    final entries = <_TreeEntry>[];
    final validFileIds = <String>{};
    for (final project in controller.projects) {
      entries.add(_TreeEntry(project));
      final files = controller.projectFilesFor(project.id);
      validFileIds.addAll(files.map((file) => file.id));
      if (!expanded.contains(project.id)) continue;
      for (final file in files) {
        entries.add(_TreeEntry(project, file: file));
        if (!_expandedPdmIds.contains(file.id)) continue;
        final data = _tablesFor(file);
        if (data.tables?.isNotEmpty == true) {
          for (final table in data.tables!) {
            entries.add(_TreeEntry(project, file: file, table: table));
          }
        } else if (data.tables != null || data.failed || data.showLoading) {
          entries.add(_TreeEntry(project, file: file, status: data));
        }
      }
    }
    _pdmTables.removeWhere((id, data) {
      if (validFileIds.contains(id)) return false;
      data.loadingTimer?.cancel();
      return true;
    });
    _expandedPdmIds.removeWhere((id) => !validFileIds.contains(id));
    return _visibleEntries = entries;
  }

  _PdmTreeData _tablesFor(ProjectPdmFileRecord file) {
    final revision =
        '${file.lastImportedHash}:${file.lastImportedAt}:${file.importError}';
    final existing = _pdmTables[file.id];
    if (existing != null && existing.revision == revision) return existing;
    existing?.loadingTimer?.cancel();
    final data = _PdmTreeData(revision);
    _pdmTables[file.id] = data;
    final ready = widget.controller.readyPdmTables(
      projectId: file.projectId,
      pdmFileId: file.id,
    );
    if (ready != null) {
      data.tables = ready.treeTables;
      return data;
    }
    data.loadingTimer = Timer(const Duration(milliseconds: 160), () {
      if (!mounted ||
          !identical(_pdmTables[file.id], data) ||
          data.tables != null ||
          data.failed) {
        return;
      }
      setState(() {
        data.showLoading = true;
        _entriesDirty = true;
      });
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        final tables = await widget.controller.loadTreeTables(
          projectId: file.projectId,
          pdmFileId: file.id,
        );
        if (!mounted || !identical(_pdmTables[file.id], data)) return;
        setState(() {
          data.tables = tables;
          _entriesDirty = true;
        });
      } catch (_) {
        if (!mounted || !identical(_pdmTables[file.id], data)) return;
        setState(() {
          data.failed = true;
          _entriesDirty = true;
        });
      } finally {
        data.loadingTimer?.cancel();
      }
    });
    return data;
  }

  void _togglePdm(ProjectPdmFileRecord file) {
    setState(() {
      _entriesDirty = true;
      if (!_expandedPdmIds.remove(file.id)) {
        _expandedPdmIds.add(file.id);
      }
    });
  }

  @override
  void dispose() {
    for (final data in _pdmTables.values) {
      data.loadingTimer?.cancel();
    }
    _scrollController.dispose();
    super.dispose();
  }

  void _scheduleLocationIfNeeded(List<_TreeEntry> entries) {
    if (_pendingRevealFileId != null) {
      final index = entries.indexWhere(
        (entry) =>
            entry.file?.id == _pendingRevealFileId &&
            entry.table?.sourceTableId == _pendingRevealTableId,
      );
      if (index >= 0) {
        _pendingRevealFileId = null;
        _pendingRevealTableId = null;
        _scrollToNode(index);
      }
    }
    final version = widget.controller.treeLocationVersion;
    if (version == _lastLocationVersion) {
      return;
    }
    _lastLocationVersion = version;
    final fileId = widget.controller.selectedPdmFileId;
    if (fileId == null) {
      return;
    }
    final index = entries.indexWhere((entry) => entry.file?.id == fileId);
    if (index >= 0) _scrollToNode(index);
  }

  void _scrollToNode(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          (index * _rowHeight -
                  _scrollController.position.viewportDimension / 2)
              .clamp(0.0, _scrollController.position.maxScrollExtent),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final guide = UserGuideScope.maybeOf(context);
    final guideStep = guide?.active == true
        ? '${guide!.session}:${guide.step}'
        : null;
    if (guideStep != _lastGuideStep) {
      _lastGuideStep = guideStep;
      if (guide?.active == true && guide!.target == UserGuideTarget.importPdm) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scrollController.hasClients) {
            _scrollController.jumpTo(0);
          }
        });
      }
    }
    final controller = widget.controller;
    if (_lastCollapseVersion != controller.treeCollapseVersion) {
      _lastCollapseVersion = controller.treeCollapseVersion;
      _lastRevealVersion = controller.treeRevealVersion;
      _expandedPdmIds.clear();
      _pendingRevealFileId = null;
      _pendingRevealTableId = null;
      _entriesDirty = true;
    }
    if (_lastRevealVersion != controller.treeRevealVersion) {
      _lastRevealVersion = controller.treeRevealVersion;
      final tab = controller.activeTableTab;
      if (tab != null) {
        _expandedPdmIds
          ..clear()
          ..add(tab.pdmFileId);
        _pendingRevealFileId = tab.pdmFileId;
        _pendingRevealTableId = tab.sourceTableId;
        _entriesDirty = true;
      }
    }
    if (controller.projects.isEmpty) {
      return _SidebarEmptyState(onCreate: widget.onCreateProject);
    }

    final selectedProjectId = controller.selectedProject?.id;
    final entries = _entriesFor(controller);
    _scheduleLocationIfNeeded(entries);
    return ListView.builder(
      controller: _scrollController,
      itemExtent: _rowHeight,
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final project = entry.project;
        final file = entry.file;
        final table = entry.table;
        final status = entry.status;
        if (status != null) {
          return Padding(
            padding: const EdgeInsets.only(left: 52, right: 8),
            child: Row(
              children: [
                if (!status.failed && status.tables == null) ...[
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: LText(
                    status.failed
                        ? '加载表列表失败'
                        : status.tables == null
                        ? '正在加载表...'
                        : '没有表',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (status.failed)
                  _TreeActionButton(
                    icon: Icons.refresh,
                    tooltip: context.tr('重试'),
                    onPressed: () => setState(() {
                      _pdmTables.remove(file!.id);
                      _entriesDirty = true;
                    }),
                  ),
              ],
            ),
          );
        }
        if (table != null) {
          return _ProjectTreeNodeRow(
            key: ValueKey('tree-table-${table.id}'),
            indentLevel: 3,
            suppressHover: widget.suppressHover,
            leadingIcon: Icons.table_chart_outlined,
            isTable: true,
            title: (table.tableCode ?? '').trim().isNotEmpty
                ? table.tableCode!.trim()
                : table.displayTableLabel,
            selected:
                controller.activeTableTab?.projectId == table.projectId &&
                controller.activeTableTab?.pdmFileId == table.pdmFileId &&
                controller.activeTableTab?.sourceTableId == table.sourceTableId,
            onTap: () => controller.selectResult(table),
            onSecondaryTapDown: (position) =>
                widget.onTableSecondaryTapDown(table, position),
            actions: [
              _TreeActionButton(
                icon: Icons.code_outlined,
                tooltip: context.tr('预览 SQL'),
                onPressed: () => widget.onPreviewTable(table),
              ),
            ],
          );
        }
        if (file != null) {
          return _ProjectTreeNodeRow(
            key: ValueKey('tree-pdm-${file.id}'),
            indentLevel: 2,
            suppressHover: widget.suppressHover,
            leadingIcon: file.hasError
                ? Icons.error_outline
                : Icons.description_outlined,
            title: file.displayName,
            isPdmFile: !file.hasError,
            selected: controller.selectedPdmFileId == file.id,
            titleColor: file.hasError
                ? AppTheme.warningForeground(context)
                : null,
            onTap: () => controller.selectProjectFile(project, file.id),
            onDoubleTap: () => _togglePdm(file),
            isExpandable: true,
            isExpanded: _expandedPdmIds.contains(file.id),
            onToggleExpanded: () => _togglePdm(file),
            onSecondaryTapDown: (position) =>
                widget.onPdmSecondaryTapDown(project, file, position),
            actions: [
              _TreeActionButton(
                icon: Icons.code_outlined,
                tooltip: context.tr('预览 SQL'),
                onPressed: () => widget.onPreviewPdm(project, file),
              ),
              _TreeActionButton(
                icon: Icons.folder_open_outlined,
                tooltip: context.tr('打开所在文件夹'),
                onPressed: () => widget.onOpenPdmFolder(file),
              ),
              _TreeActionButton(
                icon: Icons.close,
                tooltip: context.tr('删除 PDM'),
                onPressed: () => widget.onDeletePdm(project, file),
              ),
            ],
          );
        }
        final firstProject = project.id == controller.projects.first.id;
        final projectSelected =
            selectedProjectId == project.id &&
            controller.searchTarget == SearchTarget.currentProject &&
            controller.selectedPdmFileId == null;
        final expanded = controller.isProjectExpanded(project.id);
        final importButton = _TreeActionButton(
          icon: Icons.add,
          tooltip: context.tr('新增 PDM'),
          onPressed: () => widget.onImportPdm(project),
        );

        return _ProjectTreeNodeRow(
          key: ValueKey('tree-project-${project.id}'),
          indentLevel: 1,
          forceActions:
              firstProject &&
              guide?.active == true &&
              guide!.target == UserGuideTarget.importPdm,
          suppressHover: widget.suppressHover,
          leadingIcon: expanded ? Icons.folder_open : Icons.folder_outlined,
          title: project.name,
          selected: projectSelected,
          onTap: () => controller.selectProject(project),
          onDoubleTap: () => controller.toggleProjectExpansion(project.id),
          onSecondaryTapDown: (globalPosition) =>
              widget.onProjectSecondaryTapDown(project, globalPosition),
          actions: [
            if (firstProject)
              UserGuideAnchor(
                target: UserGuideTarget.importPdm,
                child: importButton,
              )
            else
              importButton,
            _TreeActionButton(
              icon: Icons.code_outlined,
              tooltip: context.tr('预览 SQL'),
              onPressed: () => widget.onPreviewProject(project),
            ),
            _TreeActionButton(
              icon: Icons.edit_outlined,
              tooltip: context.tr('修改项目名称'),
              onPressed: () => widget.onEditProject(project),
            ),
            _TreeActionButton(
              icon: Icons.close,
              tooltip: context.tr('删除项目'),
              onPressed: () => widget.onDeleteProject(project),
            ),
          ],
          isExpandable: true,
          isExpanded: expanded,
          onToggleExpanded: () => controller.toggleProjectExpansion(project.id),
        );
      },
    );
  }
}

class _PdmTreeData {
  _PdmTreeData(this.revision);

  final String revision;
  List<SearchResultItem>? tables;
  bool failed = false;
  bool showLoading = false;
  Timer? loadingTimer;
}

class _TreeEntry {
  const _TreeEntry(this.project, {this.file, this.table, this.status});

  final ProjectRecord project;
  final ProjectPdmFileRecord? file;
  final SearchResultItem? table;
  final _PdmTreeData? status;
}

class _ProjectTreeRootNode extends StatelessWidget {
  const _ProjectTreeRootNode({
    required this.selected,
    required this.onSelect,
    required this.suppressHover,
    required this.onExpandAll,
    required this.onCollapseAll,
    required this.onLocateActivePdm,
    required this.onCreateProject,
  });

  final bool selected;
  final VoidCallback onSelect;
  final bool suppressHover;
  final VoidCallback onExpandAll;
  final VoidCallback onCollapseAll;
  final VoidCallback onLocateActivePdm;
  final VoidCallback onCreateProject;

  @override
  Widget build(BuildContext context) {
    final guide = UserGuideScope.maybeOf(context);
    return _ProjectTreeNodeRow(
      indentLevel: 0,
      forceActions:
          guide?.active == true &&
          guide!.target == UserGuideTarget.createProject,
      suppressHover: suppressHover,
      leadingIcon: Icons.folder_open,
      title: context.tr('项目'),
      selected: selected,
      onTap: onSelect,
      actions: [
        UserGuideAnchor(
          target: UserGuideTarget.createProject,
          child: _TreeActionButton(
            icon: Icons.add,
            tooltip: context.tr('新增'),
            onPressed: onCreateProject,
          ),
        ),
        _TreeActionButton(
          icon: Icons.my_location_outlined,
          tooltip: context.tr('定位当前表所在 PDM'),
          onPressed: onLocateActivePdm,
        ),
        _TreeActionButton(
          icon: Icons.unfold_more,
          tooltip: context.tr('展开全部'),
          onPressed: onExpandAll,
        ),
        _TreeActionButton(
          icon: Icons.unfold_less,
          tooltip: context.tr('收起全部'),
          onPressed: onCollapseAll,
        ),
      ],
      isExpanded: true,
    );
  }
}

class _ProjectTreeNodeRow extends StatefulWidget {
  const _ProjectTreeNodeRow({
    super.key,
    required this.indentLevel,
    required this.suppressHover,
    required this.leadingIcon,
    required this.title,
    required this.selected,
    required this.onTap,
    this.onDoubleTap,
    this.onSecondaryTapDown,
    this.titleColor,
    this.actions = const [],
    this.isExpandable = false,
    this.isExpanded = false,
    this.onToggleExpanded,
    this.forceActions = false,
    this.isPdmFile = false,
    this.isTable = false,
  });

  final int indentLevel;
  final bool suppressHover;
  final IconData leadingIcon;
  final String title;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onDoubleTap;
  final ValueChanged<Offset>? onSecondaryTapDown;
  final Color? titleColor;
  final List<Widget> actions;
  final bool isExpandable;
  final bool isExpanded;
  final VoidCallback? onToggleExpanded;
  final bool forceActions;
  final bool isPdmFile;
  final bool isTable;

  @override
  State<_ProjectTreeNodeRow> createState() => _ProjectTreeNodeRowState();
}

class _ProjectTreeNodeRowState extends State<_ProjectTreeNodeRow> {
  bool _hovered = false;
  Duration? _lastTapTime;
  Offset? _lastTapPosition;
  Duration _pointerDownTime = Duration.zero;
  Offset _pointerDownPosition = Offset.zero;

  void _handleTap() {
    final last = _lastTapTime;
    final elapsed = last == null ? null : _pointerDownTime - last;
    if (widget.onDoubleTap != null &&
        elapsed != null &&
        elapsed >= kDoubleTapMinTime &&
        elapsed <= kDoubleTapTimeout &&
        (_pointerDownPosition - _lastTapPosition!).distance <= kDoubleTapSlop) {
      _lastTapTime = null;
      widget.onDoubleTap!();
      return;
    }
    _lastTapTime = _pointerDownTime;
    _lastTapPosition = _pointerDownPosition;
    // Native double-tap recognition delays onTap; selection must be immediate.
    widget.onTap();
  }

  @override
  void didUpdateWidget(covariant _ProjectTreeNodeRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.suppressHover && _hovered) {
      _hovered = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final horizontalInset = widget.indentLevel == 0
        ? 6.0
        : widget.indentLevel * 12.0;
    final isHovered = _hovered && !widget.suppressHover;
    final fillColor = widget.selected
        ? AppTheme.treeSelectionFill(context)
        : (isHovered
              ? AppTheme.treeNodeHoverFill(context)
              : AppTheme.treeNodeFill(context));
    final iconColor = widget.selected
        ? AppTheme.treeSelectionForeground(context)
        : AppTheme.treeNodeIcon(context);
    final titleColor = widget.selected
        ? AppTheme.treeSelectionForeground(context)
        : widget.titleColor;

    final showActions = isHovered || widget.forceActions;

    return MouseRegion(
      onEnter: widget.suppressHover
          ? null
          : (_) => setState(() => _hovered = true),
      onExit: widget.suppressHover
          ? null
          : (_) => setState(() => _hovered = false),
      child: Listener(
        onPointerDown: (event) {
          if (event.buttons != kPrimaryMouseButton) {
            _lastTapTime = null;
            return;
          }
          _pointerDownTime = event.timeStamp;
          _pointerDownPosition = event.position;
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: InkWell(
            onTap: _handleTap,
            onSecondaryTapDown: widget.onSecondaryTapDown == null
                ? null
                : (details) =>
                      widget.onSecondaryTapDown!(details.globalPosition),
            borderRadius: AppTheme.controlRadiusOf(context),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: AppTheme.controlRadiusOf(context),
                color: fillColor,
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(horizontalInset, 3, 4, 3),
                child: Row(
                  children: [
                    if (widget.indentLevel > 0)
                      SizedBox(
                        width: 18,
                        height: 24,
                        child: widget.isExpandable
                            ? IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 18,
                                  height: 24,
                                ),
                                tooltip: context.tr(
                                  widget.isExpanded ? '收起' : '展开',
                                ),
                                onPressed: () {
                                  _lastTapTime = null;
                                  widget.onToggleExpanded?.call();
                                },
                                icon: Icon(
                                  widget.isExpanded
                                      ? Icons.arrow_drop_down
                                      : Icons.arrow_right,
                                  size: 18,
                                  color: iconColor,
                                ),
                              )
                            : null,
                      ),
                    if (widget.isPdmFile)
                      const PowerDesignerPdmIcon()
                    else if (widget.isTable)
                      ProjectTableIcon(color: iconColor)
                    else if (widget.leadingIcon == Icons.folder_open ||
                        widget.leadingIcon == Icons.folder_outlined)
                      ProjectFolderIcon(
                        expanded: widget.isExpanded,
                        color: iconColor,
                      )
                    else
                      Icon(widget.leadingIcon, size: 18, color: iconColor),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: widget.selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: titleColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IgnorePointer(
                      ignoring: !showActions,
                      child: Opacity(
                        opacity: showActions ? 1 : 0,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [...widget.actions],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TreeActionButton extends StatelessWidget {
  const _TreeActionButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      visualDensity: const VisualDensity(horizontal: -3, vertical: -3),
      constraints: const BoxConstraints.tightFor(width: 24, height: 24),
      padding: const EdgeInsets.all(1),
      splashRadius: 16,
      onPressed: onPressed,
      tooltip: context.tr(tooltip),
      icon: Icon(icon, size: 16),
    );
  }
}

class _SidebarEmptyState extends StatelessWidget {
  const _SidebarEmptyState({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.folder_open_rounded,
              size: 44,
              color: AppTheme.primaryOf(context),
            ),
            const SizedBox(height: 12),
            LText('还没有项目', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            LText(
              '点击上方根节点右侧的新增按钮，先创建项目，再为项目添加多个 PDM 文件。',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.add),
              label: const LText('创建第一个项目'),
            ),
          ],
        ),
      ),
    );
  }
}
