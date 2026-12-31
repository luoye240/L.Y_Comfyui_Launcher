part of 'comfyui_workbench.dart';

typedef _WorkbenchBlockTarget = ({
  WorkbenchPromptController controller,
  TextEditingValue before,
  String? role,
  int revision,
});

extension _WorkbenchBlocksPageRoute on ComfyUIWorkbenchState {
  void _rememberBlockTarget(
    WorkbenchPromptController controller, {
    String? role,
  }) {
    if (!_blocksOpen) _lastBlockTarget = (controller: controller, role: role);
  }

  _WorkbenchBlockTarget _captureBlockTarget(
    WorkbenchPromptController controller,
    String? role,
  ) => (
    controller: controller,
    before: controller.value,
    role: role,
    revision: _formDraftVersion,
  );

  bool _validBlockTarget(_WorkbenchBlockTarget target) =>
      target.revision == _formDraftVersion &&
      (target.role != null
          ? identical(_rolePrompts[target.role], target.controller)
          : _hasSlot(
              identical(target.controller, _negative) ? 'negative' : 'positive',
            )) &&
      target.before.text == target.controller.text;

  void _openBlocksPage() {
    final last = _lastBlockTarget;
    _edit(() {
      _libraryTarget = last == null
          ? null
          : _captureBlockTarget(last.controller, last.role);
      _clearPrimaryPages();
      _blocksOpen = true;
    });
  }

  Future<bool> _insertFromLibrary(List<ComfyUIPromptBlock> blocks) async {
    final l10n = context.l10n;
    var target = _libraryTarget;
    if (target == null || !_validBlockTarget(target)) {
      final options = <(String, _WorkbenchBlockTarget)>[
        if (_hasSlot('positive'))
          (l10n.wbPositive, _captureBlockTarget(_positive, null)),
        if (_hasSlot('negative'))
          (l10n.wbNegative, _captureBlockTarget(_negative, null)),
        for (final (index, role) in _roles.indexed)
          (
            role.name.trim().isEmpty
                ? '${l10n.wbRoleName} ${index + 1}'
                : role.name,
            _captureBlockTarget(_rolePrompt(role), role.id),
          ),
      ];
      if (options.isEmpty) return false;
      target = await showDialog<_WorkbenchBlockTarget>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(l10n.wbBlockInsertTarget),
          children: [
            for (final (label, option) in options)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, option),
                child: Text(label),
              ),
          ],
        ),
      );
    }
    if (!mounted || target == null || !_validBlockTarget(target)) return false;
    final selected = target;
    _insertBlocks(selected.controller, selected.before, selected.role, blocks);
    _edit(() {
      _blocksOpen = false;
      _editorOpen = true;
      _lastBlockTarget = (controller: selected.controller, role: selected.role);
      if (selected.role == null) {
        _negativeTab = identical(selected.controller, _negative);
      }
    });
    return true;
  }
}

class _WorkbenchBlockGroup {
  const _WorkbenchBlockGroup({
    required this.id,
    required this.name,
    this.parent,
    this.expanded = true,
    this.collection = false,
    this.members = const {},
  });
  final String id, name;
  final String? parent;
  final bool expanded, collection;
  final Set<String> members;

  factory _WorkbenchBlockGroup.fromJson(Map json) => _WorkbenchBlockGroup(
    id: json['id'] as String,
    name: json['name'] as String,
    parent: json['parent'] as String?,
    expanded: json['expanded'] != false,
    collection: json['collection'] == true,
    members: (json['members'] as List? ?? []).whereType<String>().toSet(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'parent': parent,
    'expanded': expanded,
    'collection': collection,
    'members': members.toList(),
  };

  _WorkbenchBlockGroup patch(Map<String, Object?> changes) =>
      _WorkbenchBlockGroup.fromJson({...toJson(), ...changes});
}

class _WorkbenchBlocksPage extends StatefulWidget {
  const _WorkbenchBlocksPage({
    required this.store,
    required this.insert,
    required this.revision,
    required this.onOpenGallery,
    this.onSummarizeTitle,
  });
  final ComfyUIWorkbenchStore store;
  final Future<bool> Function(List<ComfyUIPromptBlock>) insert;
  final int revision;
  final void Function(ComfyUIPromptBlock block) onOpenGallery;
  final Future<String?> Function(String promptText, {required bool isNegative})?
  onSummarizeTitle;

  @override
  State<_WorkbenchBlocksPage> createState() => _WorkbenchBlocksPageState();
}

class _WorkbenchBlocksPageState extends State<_WorkbenchBlocksPage> {
  List<ComfyUIPromptBlock> _blocks = [];
  List<_WorkbenchBlockGroup> _groups = [];
  final _tags = <String, int>{};
  bool _loading = true,
      _sidebar = true,
      _inspector = true,
      _groupByFolder = false,
      _inserting = false;
  String _query = '';
  String? _selected;
  BlocksScope _scope = const BlocksScope.all();
  BlocksSort _sort = BlocksSort.updated;
  BlocksView _view = BlocksView.masonry;
  bool _descending = true;
  double _size = .5;
  Set<BlocksQuick> _quick = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _WorkbenchBlocksPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision != oldWidget.revision) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    try {
      final blocks = await widget.store.loadPromptBlocks();
      final data = await widget.store.loadBlockOrganization();
      if (!mounted) return;
      setState(() {
        _blocks = blocks;
        _groups = (data['groups'] as List? ?? [])
            .whereType<Map>()
            .map(_WorkbenchBlockGroup.fromJson)
            .toList();
        _tags.addAll((data['tags'] as Map? ?? {}).cast<String, int>());
      });
    } catch (_) {
      if (mounted) _failure(context.l10n.wbSettingsError);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _failure(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _saveBlocks(List<ComfyUIPromptBlock> next) async {
    final previous = _blocks;
    if (mounted) setState(() => _blocks = next);
    try {
      await widget.store.savePromptBlocks(next);
    } catch (_) {
      if (mounted) {
        if (identical(_blocks, next)) setState(() => _blocks = previous);
        _failure(context.l10n.wbSettingsError);
      }
    }
  }

  void _update(
    Iterable<String> ids,
    ComfyUIPromptBlock Function(ComfyUIPromptBlock) update,
  ) {
    final selected = ids.toSet();
    unawaited(
      _saveBlocks([
        for (final block in _blocks)
          if (selected.contains(block.id)) update(block) else block,
      ]),
    );
  }

  void _organize(VoidCallback change) {
    setState(change);
    unawaited(_writeOrganization());
  }

  Future<void> _writeOrganization() async {
    try {
      await widget.store.saveBlockOrganization({
        'groups': _groups.map((group) => group.toJson()).toList(),
        'tags': Map.of(_tags),
      });
    } catch (_) {
      if (mounted) _failure(context.l10n.wbSettingsError);
    }
  }

  _WorkbenchBlockGroup? _group(String? id) =>
      _groups.where((group) => group.id == id).firstOrNull;

  bool _within(String? id, String root) {
    final visited = <String>{};
    while (id != null && visited.add(id)) {
      if (id == root) return true;
      id = _group(id)?.parent;
    }
    return false;
  }

  Iterable<(_WorkbenchBlockGroup, int)> _tree(
    bool collections, [
    String? parent,
    int depth = 0,
  ]) sync* {
    for (final group in _groups.where(
      (group) => group.collection == collections && group.parent == parent,
    )) {
      yield (group, depth);
      yield* _tree(collections, group.id, depth + 1);
    }
  }

  Future<String?> _createGroup(
    String name,
    String? parent, {
    required bool collection,
  }) async {
    final id = const Uuid().v4();
    _organize(() {
      _groups.add(
        _WorkbenchBlockGroup(
          id: id,
          name: name,
          parent: parent,
          collection: collection,
        ),
      );
    });
    return id;
  }

  void _patchGroup(String id, Map<String, Object?> changes) => _organize(() {
    _groups = [
      for (final group in _groups)
        group.id == id ? group.patch(changes) : group,
    ];
  });

  void _dropGroup(String id) {
    final dropped = _group(id);
    if (dropped == null) return;
    if (!dropped.collection) {
      _update(
        _blocks.where((block) => block.folder == id).map((block) => block.id),
        (block) => block.patch({'folder': dropped.parent}),
      );
    }
    _organize(() {
      _groups = [
        for (final group in _groups)
          if (group.id != id)
            group.parent == id
                ? group.patch({'parent': dropped.parent})
                : group,
      ];
      if (_scope.id == id) _scope = const BlocksScope.all();
    });
  }

  void _moveBeside(String id, String sibling, {required bool after}) {
    final group = _group(id), next = _group(sibling);
    if (id == sibling ||
        group == null ||
        next == null ||
        next.parent != null && _within(next.parent, id)) {
      return;
    }
    _organize(() {
      _groups.remove(group);
      _groups.insert(
        _groups.indexOf(next) + (after ? 1 : 0),
        group.patch({'parent': next.parent}),
      );
    });
  }

  void _changeTag(String old, String? name, int? color) {
    final current = _allTags()[old];
    _organize(() {
      _tags.remove(old);
      if (name != null && (color ?? current) != null) {
        _tags[name] = (color ?? current)!;
      }
      if (_scope == BlocksScope.tag(old)) {
        _scope = name == null ? const BlocksScope.all() : BlocksScope.tag(name);
      }
    });
    _update(
      _blocks
          .where((block) => block.tags.containsKey(old))
          .map((block) => block.id),
      (block) {
        final tags = Map.of(block.tags);
        final previous = tags.remove(old)!;
        if (name != null) tags[name] = color ?? previous;
        return block.patch({'tags': tags});
      },
    );
  }

  Map<String, int> _allTags() => {
    ..._tags,
    for (final block in _blocks) ...block.tags,
  };

  Future<void> _commitDraft(BlockDraft draft, {String? id}) async {
    final previous = _blocks.where((block) => block.id == id).firstOrNull;
    final now = DateTime.now().toIso8601String();
    final source =
        previous ??
        ComfyUIPromptBlock(
          id: const Uuid().v4(),
          category: ComfyUIBlockCategory.quality,
          name: '',
          text: '',
        );
    final rawContent =
        (draft.text ?? draft.atoms?.join(', ') ?? draft.negativeAtoms.join(', '))
            .trim();
    final previewPath = draft.clearThumb
        ? null
        : (draft.thumb?.pickToken ?? draft.thumb?.path ?? previous?.previewPath);
    final updated = source.patch({
      'name': draft.title.trim(),
      'text': rawContent,
      'polarity': draft.isNegative
          ? ComfyUIBlockPolarity.negative.name
          : ComfyUIBlockPolarity.positive.name,
      'atoms': null,
      'negative': draft.isNegative && rawContent.isNotEmpty
          ? <String>[rawContent]
          : const <String>[],
      'preview_path': previewPath,
      'color': draft.color.toARGB32(),
      'icon': draft.icon,
      'look': draft.look.name,
      'folder': draft.folderId,
      'tags': {for (final tag in draft.tags) tag.name: tag.color.toARGB32()},
      'created': source.createdAt?.toIso8601String() ?? now,
      'updated': now,
    });
    if (updated.name.isEmpty || updated.effectiveText.trim().isEmpty) {
      return;
    }
    await _saveBlocks([
      for (final block in _blocks) block.id == updated.id ? updated : block,
      if (previous == null) updated,
    ]);
    if (mounted) setState(() => _selected = updated.id);
  }

  List<ComfyUIPromptBlock> _visible() {
    final needle = _query.trim().toLowerCase();
    final items = _blocks.where((block) {
      final inScope = switch (_scope.kind) {
        BlocksScopeKind.all => true,
        BlocksScopeKind.recent => block.usedAt != null,
        BlocksScopeKind.favorites => block.favorite,
        BlocksScopeKind.uncategorized => block.folder == null,
        BlocksScopeKind.collection =>
          _group(_scope.id)?.members.contains(block.id) == true,
        BlocksScopeKind.folder => _within(block.folder, _scope.id!),
        BlocksScopeKind.tag => block.tags.containsKey(_scope.id),
      };
      final matchesPolarity = _quick.contains(BlocksQuick.positive)
          ? !block.isNegative
          : _quick.contains(BlocksQuick.negative)
          ? block.isNegative
          : true;
      return inScope &&
          matchesPolarity &&
          (needle.isEmpty ||
              [
                block.name,
                block.effectiveText,
                ...block.tags.keys,
              ].any((item) => item.toLowerCase().contains(needle)));
    }).toList();
    int timestamp(DateTime? value) => value?.millisecondsSinceEpoch ?? 0;
    if (_scope.kind == BlocksScopeKind.recent) {
      items.sort((a, b) => timestamp(b.usedAt).compareTo(timestamp(a.usedAt)));
    } else if (_sort != BlocksSort.custom || _descending) {
      items.sort((a, b) {
        final order = switch (_sort) {
          BlocksSort.custom => _blocks.indexOf(a).compareTo(_blocks.indexOf(b)),
          BlocksSort.updated => timestamp(
            a.updatedAt,
          ).compareTo(timestamp(b.updatedAt)),
          BlocksSort.title => a.name.toLowerCase().compareTo(
            b.name.toLowerCase(),
          ),
          BlocksSort.color => (a.color ?? 0).compareTo(b.color ?? 0),
          BlocksSort.icon => (a.icon ?? '').compareTo(b.icon ?? ''),
        };
        return _descending ? -order : order;
      });
    }
    return items;
  }

  BlockData _viewBlock(ComfyUIPromptBlock block) {
    final fallback = DateTime.fromMillisecondsSinceEpoch(0);
    final rawContent = block.effectiveText;
    final previewPath = block.previewPath?.trim();
    final thumb =
        previewPath != null &&
            previewPath.isNotEmpty &&
            File(previewPath).existsSync()
        ? BlockThumb(FileImage(File(previewPath)), path: previewPath)
        : null;
    return BlockData(
      id: block.id,
      title: block.name,
      color: Color(
        block.isNegative
            ? 0xFFEF4444
            : (block.color ?? blockPalette[block.category.index].toARGB32()),
      ),
      icon: block.icon,
      look:
          BlockAppearance.values
              .where((style) => style.name == block.look)
              .firstOrNull ??
          BlockAppearance.classic,
      atoms: const [],
      rawText: rawContent,
      negativeAtoms: const [],
      thumb: thumb,
      isNegative: block.isNegative,
      tags: [
        for (final entry in block.tags.entries)
          BlockTag(entry.key, Color(entry.value)),
      ],
      folderId: block.folder,
      folderName: _group(block.folder)?.name,
      useCount: block.uses,
      favorite: block.favorite,
      createdAt: block.createdAt?.toLocal() ?? fallback,
      updatedAt: block.updatedAt?.toLocal() ?? fallback,
    );
  }

  Future<BlockThumbPick?> _pickPreviewFile() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      dialogTitle: '选择提示词积木预览图',
    );
    final path = picked?.files.singleOrNull?.path?.trim();
    if (path == null || path.isEmpty) return null;
    return BlockThumbPick(FileImage(File(path)), path);
  }

  Future<void> _insert(List<String> ids) async {
    if (_inserting) return;
    final blocks = [
      for (final id in ids) ..._blocks.where((block) => block.id == id),
    ];
    if (blocks.isEmpty) return;
    _inserting = true;
    try {
      if (await widget.insert(blocks)) {
        _update(
          ids,
          (block) => block.patch({
            'used': DateTime.now().toIso8601String(),
            'uses': block.uses + 1,
          }),
        );
      }
    } finally {
      _inserting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    var visible = _visible();
    List<BlocksGroup>? groups;
    if (_groupByFolder) {
      final grouped = <String?, List<ComfyUIPromptBlock>>{};
      for (final block in visible) {
        grouped.putIfAbsent(block.folder, () => []).add(block);
      }
      visible = [];
      groups = [];
      for (final entry in grouped.entries) {
        groups.add(
          BlocksGroup(
            folderId: entry.key,
            path: _group(entry.key)?.name ?? context.l10n.blocks_uncategorized,
            start: visible.length,
            count: entry.value.length,
          ),
        );
        visible.addAll(entry.value);
      }
    }
    return BlocksLibraryPage(
      key: const ValueKey('workbench-blocks-page'),
      data: BlocksLibraryViewData(
        workbench: true,
        now: DateTime.now(),
        loading: _loading,
        blocks: visible.map(_viewBlock).toList(),
        counts: BlocksCounts(
          all: _blocks.length,
          recent: _blocks.where((block) => block.usedAt != null).length,
          favorites: _blocks.where((block) => block.favorite).length,
          uncategorized: _blocks.where((block) => block.folder == null).length,
        ),
        folders: [
          for (final (group, depth) in _tree(false))
            BlocksFolder(
              id: group.id,
              name: group.name,
              count: _blocks
                  .where((block) => _within(block.folder, group.id))
                  .length,
              parentId: group.parent,
              depth: depth,
              expanded: group.expanded,
              hasChildren: _groups.any((child) => child.parent == group.id),
            ),
        ],
        collections: [
          for (final (group, depth) in _tree(true))
            BlocksCollection(
              id: group.id,
              name: group.name,
              count: group.members.length,
              parentId: group.parent,
              depth: depth,
            ),
        ],
        tags: [
          for (final entry in _allTags().entries)
            BlocksTagInfo(
              BlockTag(entry.key, Color(entry.value)),
              _blocks
                  .where((block) => block.tags.containsKey(entry.key))
                  .length,
            ),
        ],
        scope: _scope,
        query: _query,
        view: _view,
        sort: _sort,
        descending: _descending,
        quick: _quick,
        cardSize: _size,
        selectedId: _selected,
        sidebarOpen: _sidebar,
        inspectorOpen: _inspector,
        groupByFolder: _groupByFolder,
        groups: groups,
      ),
      actions: _actions(),
    );
  }

  BlocksLibraryActions _actions() => BlocksLibraryActions(
    onScopeChanged: (scope) => setState(() {
      _scope = scope;
      _query = '';
    }),
    onQueryChanged: (query) => setState(() => _query = query),
    onSortChanged: (sort, {required descending}) => setState(() {
      _sort = sort;
      _descending = descending;
    }),
    onViewChanged: (view) => setState(() => _view = view),
    onGroupByFolderChanged: (group) => setState(() => _groupByFolder = group),
    onQuickChanged: (quick) => setState(() => _quick = quick),
    onCardSizeChanged: (size) => setState(() => _size = size),
    onSidebarChanged: (open) => setState(() => _sidebar = open),
    onInspectorChanged: (open) => setState(() => _inspector = open),
    onSelect: (id) => setState(() => _selected = id),
    onInsert: _insert,
    onSetFavorite: (ids, favorite) =>
        _update(ids, (block) => block.patch({'favorite': favorite})),
    onDuplicate: (id) {
      final block = _blocks.where((block) => block.id == id).firstOrNull;
      if (block != null) {
        final now = DateTime.now().toIso8601String();
        unawaited(
          _saveBlocks([
            ..._blocks,
            block.patch({
              'id': const Uuid().v4(),
              'created': now,
              'updated': now,
              'used': null,
              'uses': 0,
            }),
          ]),
        );
      }
    },
    onCopyText: (id) {
      final block = _blocks.where((block) => block.id == id).firstOrNull;
      if (block != null) {
        unawaited(
          Clipboard.setData(
            ClipboardData(text: block.effectiveText),
          ),
        );
      }
    },
    onCreate: (draft) => _commitDraft(draft),
    onSave: (id, draft) => _commitDraft(draft, id: id),
    onUpdate: (id, patch) => _update(
      [id],
      (block) => block.patch({
        if (patch.title case final title?) 'name': title,
        if (patch.color case final color?) 'color': color.toARGB32(),
        if (patch.clearIcon || patch.icon != null) 'icon': patch.icon,
        if (patch.look case final look?) 'look': look.name,
        if (patch.toRoot || patch.folderId != null) 'folder': patch.folderId,
        if (patch.tags case final tags?)
          'tags': {for (final tag in tags) tag.name: tag.color.toARGB32()},
        'updated': DateTime.now().toIso8601String(),
      }),
    ),
    onBatchStyle: (ids, {color, icon, look}) => _update(
      ids,
      (block) => block.patch({
        if (color != null) 'color': color.toARGB32(),
        if (icon != null) 'icon': icon,
        if (look != null) 'look': look.name,
      }),
    ),
    onDelete: (ids) {
      unawaited(
        _saveBlocks(_blocks.where((block) => !ids.contains(block.id)).toList()),
      );
      _organize(
        () => _groups = [
          for (final group in _groups)
            group.patch({
              'members': group.members.difference(ids.toSet()).toList(),
            }),
        ],
      );
    },
    onDropToFolder: (ids, folder, mode) {
      if (mode == BlocksDropMode.move) {
        _update(ids, (block) => block.patch({'folder': folder}));
      } else {
        final now = DateTime.now().toIso8601String();
        unawaited(
          _saveBlocks([
            ..._blocks,
            for (final block in _blocks)
              if (ids.contains(block.id))
                block.patch({
                  'id': const Uuid().v4(),
                  'folder': folder,
                  'created': now,
                  'updated': now,
                }),
          ]),
        );
      }
    },
    onDropToCollection: (ids, collection, mode) {
      final group = _group(collection);
      if (group == null) return;
      _organize(() {
        _groups = [
          for (final current in _groups)
            if (current.id == collection)
              current.patch({
                'members': {...group.members, ...ids}.toList(),
              })
            else if (mode == BlocksDropMode.move && current.id == _scope.id)
              current.patch({
                'members': current.members.difference(ids.toSet()).toList(),
              })
            else
              current,
        ];
      });
    },
    onRemoveFromCollection: (ids, collection) {
      final group = _group(collection);
      if (group != null) {
        _patchGroup(collection, {
          'members': group.members.difference(ids.toSet()).toList(),
        });
      }
    },
    onReorder: (id, before) {
      final list = _blocks.toList();
      final block = list.where((item) => item.id == id).firstOrNull;
      if (block == null || id == before) return;
      list.remove(block);
      final index = list.indexWhere((item) => item.id == before);
      list.insert(index < 0 ? list.length : index, block);
      unawaited(_saveBlocks(list));
    },
    onAddTag: (ids, tag) => _update(
      ids,
      (block) => block.patch({
        'tags': {...block.tags, tag.name: tag.color.toARGB32()},
      }),
    ),
    onRemoveTag: (ids, tag) => _update(
      ids,
      (block) => block.patch({'tags': Map.of(block.tags)..remove(tag)}),
    ),
    onCreateFolder: (name, {parentId}) =>
        _createGroup(name, parentId, collection: false),
    onRenameFolder: (id, name) => _patchGroup(id, {'name': name}),
    onDeleteFolder: _dropGroup,
    onToggleFolder: (id, expanded) => _patchGroup(id, {'expanded': expanded}),
    onMoveFolder: (id, parent) {
      if (parent == null || !_within(parent, id)) {
        _patchGroup(id, {'parent': parent});
      }
    },
    onReorderFolder: (id, delta) {
      final group = _group(id);
      if (group == null) return;
      final siblings = _groups
          .where((item) => !item.collection && item.parent == group.parent)
          .toList();
      final next = siblings.indexOf(group) + delta;
      if (next >= 0 && next < siblings.length) {
        _moveBeside(id, siblings[next].id, after: delta > 0);
      }
    },
    onInsertFolderBeside: _moveBeside,
    onCreateCollection: (name, {parentId, isFolder = false}) =>
        _createGroup(name, parentId, collection: true),
    onRenameCollection: (id, name) => _patchGroup(id, {'name': name}),
    onDeleteCollection: _dropGroup,
    onRenameTag: (name, next) => _changeTag(name, next, null),
    onSetTagColor: (name, color) => _changeTag(name, name, color.toARGB32()),
    onDeleteTag: (name) => _changeTag(name, null, null),
    onAddToPalette: (_) {},
    onExport: (_) {},
    onApplyParams: (_) {},
    onPickThumbnail: _pickPreviewFile,
    onPickBlockThumbnail: (id) async {
      final picked = await _pickPreviewFile();
      if (!mounted || picked == null) return;
      _update(
        [id],
        (block) => block.patch({
          'preview_path': picked.token,
          'updated': DateTime.now().toIso8601String(),
        }),
      );
    },
    onClearBlockThumbnail: (id) => _update(
      [id],
      (block) => block.patch({
        'preview_path': null,
        'updated': DateTime.now().toIso8601String(),
      }),
    ),
    onOpenGallery: (id) {
      final block = _blocks.where((item) => item.id == id).firstOrNull;
      if (block != null) widget.onOpenGallery(block);
    },
    onSummarizeTitle: widget.onSummarizeTitle,
    onCaptureParams: () async => null,
    onImportTxt: () {},
    onImportFolder: () {},
    onImportCuration: () {},
    onExportBackup: () {},
    onImportBackup: () {},
  );
}
