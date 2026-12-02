part of 'comfyui_workbench.dart';

extension _WorkbenchLoraCombosRoute on ComfyUIWorkbenchState {
  void _openLoraCombosPage() {
    _edit(() {
      _loraCombosOpen = true;
      _blocksOpen = false;
      _onlineOpen = false;
      _obfuscationOpen = false;
      _galleryOpen = false;
      _statisticsOpen = false;
      _settingsOpen = false;
    });
  }

  Future<void> _saveLoraComboFromGallery(
    String name,
    List<ComfyUILora> loras,
  ) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || loras.isEmpty) return;
    try {
      final existing = await widget.store.loadLoraCombos();
      final now = DateTime.now();
      final combo = ComfyUILoraCombo(
        id: const Uuid().v4(),
        name: trimmed,
        loras: [
          for (final lora in loras)
            ComfyUILora(
              name: lora.name,
              modelStrength: lora.modelStrength,
              clipStrength: lora.clipStrength,
              active: lora.active,
            ),
        ],
        createdAt: now,
        updatedAt: now,
      );
      await widget.store.saveLoraCombos([...existing, combo]);
      if (!mounted || _shuttingDown) return;
      _loraCombosRevision++;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.wbLoraComboSaved)));
    } catch (_) {
      if (mounted && !_shuttingDown) {
        _edit(() => _error = context.l10n.wbSettingsError);
      }
    }
  }

  Future<bool> _applyLoraCombo(ComfyUILoraCombo combo) async {
    final l10n = context.l10n;
    final activeLoras = [
      for (final lora in combo.loras)
        if (lora.active && lora.name.trim().isNotEmpty) lora,
    ];
    if (activeLoras.isEmpty) return false;

    String? targetNode;
    if (_imported != null) {
      final targets = _loraTargets;
      if (targets.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(l10n.wbLoraEmpty)));
        }
        return false;
      }
      if (targets.length == 1) {
        targetNode = targets.single.node;
      } else {
        final branch = comfyUIOutputBranch(
          _imported!.workflowJson,
          _imported!.outputSlots.single.nodeId,
        );
        targetNode = await showDialog<String>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text(l10n.wbLoraComboTargetNode),
            children: [
              for (final target in targets)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, target.node),
                  child: Text(
                    comfyUIWorkflowNodeLabel(branch, target.node, target.type),
                  ),
                ),
            ],
          ),
        );
        if (!mounted || targetNode == null) return false;
      }
    }

    final existingForTarget = <String>{
      for (final draft in _loras)
        if (draft.workflowNode == targetNode)
          comfyUIWorkflowLoraIdentity(draft.name),
      if (_imported != null && targetNode != null)
        for (final group in _loraGraphGroups)
          if (group.node == targetNode)
            for (final item in group.entries)
              if (_workflowLoraEdits[item.key]?.removed != true)
                comfyUIWorkflowLoraIdentity(item.key.name),
    };

    final addedNames = <String>[];
    _edit(() {
      for (final lora in activeLoras) {
        final id = comfyUIWorkflowLoraIdentity(lora.name);
        if (id.isEmpty || !existingForTarget.add(id)) continue;
        final resolvedName = _resolveCatalogLoraName(lora.name);
        _loras.add(
          _WorkbenchLoraDraft(
            ComfyUILora(
              name: resolvedName,
              modelStrength: lora.modelStrength,
              clipStrength: lora.clipStrength,
              workflowNode: targetNode,
              active: true,
            ),
          ),
        );
        addedNames.add(resolvedName);
      }
      _loraCombosOpen = false;
      _editorOpen = true;
    });
    for (final name in addedNames) {
      unawaited(_syncLoraTriggerWords(name, active: true));
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.wbLoraComboApplied)));
    }
    return true;
  }

  String _resolveCatalogLoraName(String rawName) {
    final available = _catalog?.loras;
    if (available == null || available.isEmpty) return rawName;
    if (available.contains(rawName)) return rawName;
    final targetId = comfyUIWorkflowLoraIdentity(rawName);
    for (final candidate in available) {
      if (comfyUIWorkflowLoraIdentity(candidate) == targetId) return candidate;
    }
    final stem = comfyUIWorkflowLoraIdentity(targetId.split('/').last);
    final stemMatches = [
      for (final candidate in available)
        if (comfyUIWorkflowLoraIdentity(
              comfyUIWorkflowLoraIdentity(candidate).split('/').last,
            ) ==
            stem)
          candidate,
    ];
    return stemMatches.length == 1 ? stemMatches.single : rawName;
  }
}

enum _LoraComboScopeKind { all, recent, favorites, uncategorized, folder }

class _LoraComboScope {
  const _LoraComboScope._(this.kind, [this.id]);
  const _LoraComboScope.all() : this._(_LoraComboScopeKind.all);
  const _LoraComboScope.recent() : this._(_LoraComboScopeKind.recent);
  const _LoraComboScope.favorites() : this._(_LoraComboScopeKind.favorites);
  const _LoraComboScope.uncategorized()
    : this._(_LoraComboScopeKind.uncategorized);
  const _LoraComboScope.folder(String id)
    : this._(_LoraComboScopeKind.folder, id);

  final _LoraComboScopeKind kind;
  final String? id;
}

class _LoraComboFolder {
  const _LoraComboFolder({required this.id, required this.name});
  final String id;
  final String name;

  factory _LoraComboFolder.fromJson(Map json) => _LoraComboFolder(
    id: json['id'] as String,
    name: json['name'] as String,
  );

  Map<String, Object?> toJson() => {'id': id, 'name': name};
}

class _WorkbenchLoraCombosPage extends StatefulWidget {
  const _WorkbenchLoraCombosPage({
    required this.store,
    required this.revision,
    required this.availableLoras,
    required this.onApply,
  });

  final ComfyUIWorkbenchStore store;
  final int revision;
  final List<String> availableLoras;
  final Future<bool> Function(ComfyUILoraCombo combo) onApply;

  @override
  State<_WorkbenchLoraCombosPage> createState() =>
      _WorkbenchLoraCombosPageState();
}

class _WorkbenchLoraCombosPageState extends State<_WorkbenchLoraCombosPage> {
  final _searchController = TextEditingController();
  List<ComfyUILoraCombo> _combos = [];
  List<_LoraComboFolder> _folders = [];
  bool _loading = true;
  bool _sidebarOpen = true;
  bool _inspectorOpen = true;
  bool _descending = true;
  _LoraComboScope _scope = const _LoraComboScope.all();
  String _query = '';
  String? _selectedId;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _WorkbenchLoraCombosPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision != oldWidget.revision) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final combos = await widget.store.loadLoraCombos();
      final org = await widget.store.loadLoraComboOrganization();
      if (!mounted) return;
      setState(() {
        _combos = combos;
        _folders = [
          for (final item in (org['folders'] as List? ?? []).whereType<Map>())
            _LoraComboFolder.fromJson(item),
        ];
        if (_selectedId == null && combos.isNotEmpty) {
          _selectedId = combos.first.id;
        } else if (_selectedId != null &&
            !combos.any((combo) => combo.id == _selectedId)) {
          _selectedId = combos.firstOrNull?.id;
        }
      });
    } catch (_) {
      if (mounted) _showError(context.l10n.wbSettingsError);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showError(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _saveCombos(List<ComfyUILoraCombo> next) async {
    final previous = _combos;
    if (mounted) setState(() => _combos = next);
    try {
      await widget.store.saveLoraCombos(next);
    } catch (_) {
      if (mounted) {
        setState(() => _combos = previous);
        _showError(context.l10n.wbSettingsError);
      }
    }
  }

  Future<void> _saveFolders(List<_LoraComboFolder> next) async {
    final previous = _folders;
    if (mounted) setState(() => _folders = next);
    try {
      await widget.store.saveLoraComboOrganization({
        'folders': [for (final folder in next) folder.toJson()],
      });
    } catch (_) {
      if (mounted) {
        setState(() => _folders = previous);
        _showError(context.l10n.wbSettingsError);
      }
    }
  }

  List<ComfyUILoraCombo> _visible() {
    final needle = _query.trim().toLowerCase();
    final filtered = _combos.where((combo) {
      final matchesScope = switch (_scope.kind) {
        _LoraComboScopeKind.all => true,
        _LoraComboScopeKind.recent => combo.usedAt != null,
        _LoraComboScopeKind.favorites => combo.favorite,
        _LoraComboScopeKind.uncategorized => combo.folder == null,
        _LoraComboScopeKind.folder => combo.folder == _scope.id,
      };
      if (!matchesScope) return false;
      if (needle.isEmpty) return true;
      return combo.name.toLowerCase().contains(needle) ||
          combo.loras.any((lora) => lora.name.toLowerCase().contains(needle));
    }).toList();
    int timeOf(DateTime? d) => d?.millisecondsSinceEpoch ?? 0;
    filtered.sort((a, b) {
      final cmp = _scope.kind == _LoraComboScopeKind.recent
          ? timeOf(a.usedAt).compareTo(timeOf(b.usedAt))
          : timeOf(a.updatedAt ?? a.createdAt).compareTo(
              timeOf(b.updatedAt ?? b.createdAt),
            );
      return _descending ? -cmp : cmp;
    });
    return filtered;
  }

  Future<void> _applyCombo(ComfyUILoraCombo combo) async {
    final applied = await widget.onApply(combo);
    if (!applied || !mounted) return;
    final now = DateTime.now().toIso8601String();
    final updated = [
      for (final item in _combos)
        if (item.id == combo.id)
          item.patch({'used': now, 'uses': item.uses + 1})
        else
          item,
    ];
    await _saveCombos(updated);
  }

  Future<void> _promptCreateCombo() async {
    final l10n = context.l10n;
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.wbSaveLoraCombo),
        content: WorkbenchLabeledField(
          controller: controller,
          autofocus: true,
          label: l10n.wbLoraComboName,
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) Navigator.pop(context, value.trim());
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (value.isNotEmpty) Navigator.pop(context, value);
            },
            child: Text(l10n.common_save),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || name == null || name.isEmpty) return;
    final now = DateTime.now();
    final created = ComfyUILoraCombo(
      id: const Uuid().v4(),
      name: name,
      loras: const [],
      folder: _scope.kind == _LoraComboScopeKind.folder ? _scope.id : null,
      createdAt: now,
      updatedAt: now,
    );
    await _saveCombos([..._combos, created]);
    if (mounted) setState(() => _selectedId = created.id);
  }

  Future<void> _promptCreateFolder() async {
    final l10n = context.l10n;
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.blocks_newFolder),
        content: TextField(
          controller: controller,
          autofocus: true,
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) Navigator.pop(context, value.trim());
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (value.isNotEmpty) Navigator.pop(context, value);
            },
            child: Text(l10n.common_save),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || name == null || name.isEmpty) return;
    final folder = _LoraComboFolder(id: const Uuid().v4(), name: name);
    await _saveFolders([..._folders, folder]);
  }

  void _updateCombo(
    String id,
    ComfyUILoraCombo Function(ComfyUILoraCombo combo) transform,
  ) {
    unawaited(
      _saveCombos([
        for (final combo in _combos)
          if (combo.id == id)
            transform(combo).patch({'updated': DateTime.now().toIso8601String()})
          else
            combo,
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final visible = _visible();
    final selected =
        _combos.where((c) => c.id == _selectedId).firstOrNull ??
        visible.firstOrNull;
    return Material(
      key: const ValueKey('workbench-lora-combos-page'),
      color: _workbenchCanvasColor,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_sidebarOpen) ...[
            SizedBox(
              width: 224,
              child: ColoredBox(
                color: colors.surface,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 14, 10, 8),
                      child: Row(
                        children: [
                          Icon(
                            Icons.layers_outlined,
                            size: 18,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l10n.wbLoraCombos,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(8),
                        children: [
                          _navTile(
                            label: l10n.wbGalleryAll,
                            icon: Icons.apps_outlined,
                            count: _combos.length,
                            selected: _scope.kind == _LoraComboScopeKind.all,
                            onTap: () => setState(
                              () => _scope = const _LoraComboScope.all(),
                            ),
                          ),
                          _navTile(
                            label: l10n.blocks_recent,
                            icon: Icons.history,
                            count: _combos
                                .where((c) => c.usedAt != null)
                                .length,
                            selected:
                                _scope.kind == _LoraComboScopeKind.recent,
                            onTap: () => setState(
                              () => _scope = const _LoraComboScope.recent(),
                            ),
                          ),
                          _navTile(
                            label: l10n.blocks_favorites,
                            icon: Icons.star_outline,
                            count: _combos.where((c) => c.favorite).length,
                            selected:
                                _scope.kind == _LoraComboScopeKind.favorites,
                            onTap: () => setState(
                              () => _scope = const _LoraComboScope.favorites(),
                            ),
                          ),
                          _navTile(
                            label: l10n.blocks_uncategorized,
                            icon: Icons.inbox_outlined,
                            count: _combos.where((c) => c.folder == null).length,
                            selected:
                                _scope.kind == _LoraComboScopeKind.uncategorized,
                            onTap: () => setState(
                              () =>
                                  _scope = const _LoraComboScope.uncategorized(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    l10n.blocks_folders,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: l10n.blocks_newFolder,
                                  onPressed: _promptCreateFolder,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 24,
                                    height: 24,
                                  ),
                                  icon: const Icon(
                                    Icons.create_new_folder_outlined,
                                    size: 16,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          for (final folder in _folders)
                            _folderTile(folder),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const VerticalDivider(width: 1),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  color: colors.surface,
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Row(
                    spacing: 8,
                    children: [
                      IconButton(
                        tooltip: l10n.blocks_folders,
                        onPressed: () =>
                            setState(() => _sidebarOpen = !_sidebarOpen),
                        icon: Icon(
                          _sidebarOpen
                              ? Icons.menu_open
                              : Icons.menu,
                          size: 18,
                        ),
                      ),
                      Expanded(
                        child: SizedBox(
                          height: 36,
                          child: TextField(
                            controller: _searchController,
                            onChanged: (value) =>
                                setState(() => _query = value),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: l10n.wbSearchLora,
                              prefixIcon: const Icon(Icons.search, size: 17),
                              suffixIcon: _query.isEmpty
                                  ? null
                                  : IconButton(
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _query = '');
                                      },
                                      icon: const Icon(Icons.close, size: 15),
                                    ),
                              filled: true,
                              fillColor: colors.surfaceContainerLowest,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(
                                  color: colors.outlineVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.wbGallerySort,
                        onPressed: () =>
                            setState(() => _descending = !_descending),
                        icon: Icon(
                          _descending
                              ? Icons.arrow_downward
                              : Icons.arrow_upward,
                          size: 17,
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: _promptCreateCombo,
                        icon: const Icon(Icons.add, size: 16),
                        label: Text(l10n.common_add),
                      ),
                      IconButton(
                        tooltip: l10n.wbGalleryDetails,
                        isSelected: _inspectorOpen,
                        onPressed: () =>
                            setState(() => _inspectorOpen = !_inspectorOpen),
                        icon: const Icon(Icons.view_sidebar_outlined, size: 18),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : visible.isEmpty
                      ? _EmptyImages(
                          icon: Icons.layers_outlined,
                          label: l10n.wbNoLoraCombos,
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.all(14),
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 340,
                                mainAxisExtent: 204,
                                mainAxisSpacing: 12,
                                crossAxisSpacing: 12,
                              ),
                          itemCount: visible.length,
                          itemBuilder: (context, index) => _comboCard(
                            context,
                            visible[index],
                            selected: visible[index].id == selected?.id,
                          ),
                        ),
                ),
              ],
            ),
          ),
          if (_inspectorOpen) ...[
            const VerticalDivider(width: 1),
            SizedBox(
              width: 320,
              child: ColoredBox(
                color: colors.surface,
                child: selected == null
                    ? _EmptyImages(
                        icon: Icons.layers_outlined,
                        label: l10n.wbNoLoraCombos,
                      )
                    : _ComboInspector(
                        key: ValueKey(selected.id),
                        combo: selected,
                        folders: _folders,
                        availableLoras: widget.availableLoras,
                        onUpdate: (transform) =>
                            _updateCombo(selected.id, transform),
                        onApply: () => unawaited(_applyCombo(selected)),
                        onDelete: () async {
                          await _saveCombos(
                            _combos.where((c) => c.id != selected.id).toList(),
                          );
                          if (mounted) {
                            setState(() => _selectedId = _combos.firstOrNull?.id);
                          }
                        },
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _navTile({
    required String label,
    required IconData icon,
    required int count,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected
            ? colors.primary.withValues(alpha: .10)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: selected ? FontWeight.w600 : null,
                      color: selected ? colors.primary : null,
                    ),
                  ),
                ),
                Text(
                  '$count',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _folderTile(_LoraComboFolder folder) {
    final selected =
        _scope.kind == _LoraComboScopeKind.folder && _scope.id == folder.id;
    final count = _combos.where((c) => c.folder == folder.id).length;
    return Row(
      children: [
        Expanded(
          child: _navTile(
            label: folder.name,
            icon: Icons.folder_outlined,
            count: count,
            selected: selected,
            onTap: () =>
                setState(() => _scope = _LoraComboScope.folder(folder.id)),
          ),
        ),
        PopupMenuButton<String>(
          padding: EdgeInsets.zero,
          iconSize: 15,
          icon: const Icon(Icons.more_horiz, size: 15),
          onSelected: (action) async {
            if (action == 'delete') {
              await _saveCombos([
                for (final combo in _combos)
                  if (combo.folder == folder.id)
                    combo.patch({'folder': null})
                  else
                    combo,
              ]);
              await _saveFolders(
                _folders.where((f) => f.id != folder.id).toList(),
              );
              if (selected && mounted) {
                setState(() => _scope = const _LoraComboScope.all());
              }
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'delete',
              child: Text(context.l10n.common_delete),
            ),
          ],
        ),
      ],
    );
  }

  Widget _comboCard(
    BuildContext context,
    ComfyUILoraCombo combo, {
    required bool selected,
  }) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final previewLoras = combo.loras.take(4).toList();
    return WorkbenchCard(
      radius: WorkbenchTokens.cardRadius,
      borderColor: selected ? WorkbenchTokens.accent : WorkbenchTokens.border,
      borderWidth: selected ? 1.5 : 1,
      child: InkWell(
        borderRadius: BorderRadius.circular(WorkbenchTokens.cardRadius),
        onTap: () => setState(() => _selectedId = combo.id),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      combo.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 26,
                      height: 26,
                    ),
                    onPressed: () => _updateCombo(
                      combo.id,
                      (c) => c.patch({'favorite': !c.favorite}),
                    ),
                    icon: Icon(
                      combo.favorite ? Icons.star : Icons.star_border,
                      size: 17,
                      color: combo.favorite
                          ? const Color(0xffe6a23c)
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Expanded(
                child: combo.loras.isEmpty
                    ? Text(
                        l10n.wbLoraEmpty,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      )
                    : Wrap(
                        spacing: 5,
                        runSpacing: 5,
                        clipBehavior: Clip.hardEdge,
                        children: [
                          for (final lora in previewLoras)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surfaceContainerHighest
                                    .withValues(alpha: .55),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '${p.basenameWithoutExtension(lora.name)} · ${StatsFormat.trim(lora.modelStrength)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall,
                              ),
                            ),
                          if (combo.loras.length > previewLoras.length)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: colors.primary.withValues(alpha: .10),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '+${combo.loras.length - previewLoras.length}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    '${combo.loras.length} LoRA',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: OutlinedButton.icon(
                        onPressed: combo.loras.isEmpty
                            ? null
                            : () => unawaited(_applyCombo(combo)),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: const Icon(Icons.playlist_add, size: 15),
                        label: Text(
                          l10n.wbApplyLoraCombo,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComboInspector extends StatefulWidget {
  const _ComboInspector({
    super.key,
    required this.combo,
    required this.folders,
    required this.availableLoras,
    required this.onUpdate,
    required this.onApply,
    required this.onDelete,
  });

  final ComfyUILoraCombo combo;
  final List<_LoraComboFolder> folders;
  final List<String> availableLoras;
  final void Function(ComfyUILoraCombo Function(ComfyUILoraCombo) transform)
  onUpdate;
  final VoidCallback onApply;
  final VoidCallback onDelete;

  @override
  State<_ComboInspector> createState() => _ComboInspectorState();
}

class _ComboInspectorState extends State<_ComboInspector> {
  late final _name = TextEditingController(text: widget.combo.name);

  @override
  void didUpdateWidget(covariant _ComboInspector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.combo.name != _name.text &&
        widget.combo.id != oldWidget.combo.id) {
      _name.text = widget.combo.name;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final combo = widget.combo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: WorkbenchLabeledField(
                  controller: _name,
                  label: l10n.wbLoraComboName,
                  onSubmitted: (value) {
                    final next = value.trim();
                    if (next.isNotEmpty && next != combo.name) {
                      widget.onUpdate((c) => c.patch({'name': next}));
                    }
                  },
                  onEditingComplete: () {
                    final next = _name.text.trim();
                    if (next.isNotEmpty && next != combo.name) {
                      widget.onUpdate((c) => c.patch({'name': next}));
                    }
                  },
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: l10n.common_delete,
                onPressed: widget.onDelete,
                icon: const Icon(Icons.delete_outline, size: 18),
              ),
            ],
          ),
        ),
        if (widget.folders.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    l10n.blocks_folders,
                    style: UiText.sans(
                      11.5,
                      weight: FontWeight.w500,
                      color: WorkbenchTokens.muted,
                    ),
                  ),
                ),
                Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: WorkbenchTokens.card,
                    borderRadius: BorderRadius.circular(
                      WorkbenchTokens.controlRadius,
                    ),
                    border: Border.all(color: WorkbenchTokens.border),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String?>(
                      value: widget.folders.any((f) => f.id == combo.folder)
                          ? combo.folder
                          : null,
                      isDense: true,
                      isExpanded: true,
                      style: UiText.sans(12.5, color: WorkbenchTokens.ink),
                      items: [
                        DropdownMenuItem<String?>(
                          value: null,
                          child: Text(l10n.blocks_uncategorized),
                        ),
                        for (final folder in widget.folders)
                          DropdownMenuItem<String?>(
                            value: folder.id,
                            child: Text(folder.name),
                          ),
                      ],
                      onChanged: (value) =>
                          widget.onUpdate((c) => c.patch({'folder': value})),
                    ),
                  ),
                ),
              ],
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(10),
            children: [
              for (var i = 0; i < combo.loras.length; i++)
                _buildComboLoraRow(context, combo, i),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(10),
          child: FilledButton.icon(
            onPressed: combo.loras.isEmpty ? null : widget.onApply,
            icon: const Icon(Icons.playlist_add, size: 18),
            label: Text(l10n.wbApplyLoraCombo),
          ),
        ),
      ],
    );
  }

  Widget _buildComboLoraRow(
    BuildContext context,
    ComfyUILoraCombo combo,
    int index,
  ) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lora = combo.loras[index];

    void patchList(List<ComfyUILora> updated) => widget.onUpdate(
      (c) => c.patch({'loras': updated.map((e) => e.toJson()).toList()}),
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
      decoration: BoxDecoration(
        color: lora.active
            ? colors.primary.withValues(alpha: .06)
            : colors.surfaceContainerLowest,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        children: [
          Checkbox(
            value: lora.active,
            visualDensity: VisualDensity.compact,
            onChanged: (value) {
              final next = [...combo.loras];
              next[index] = ComfyUILora(
                name: lora.name,
                modelStrength: lora.modelStrength,
                clipStrength: lora.clipStrength,
                active: value ?? true,
              );
              patchList(next);
            },
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: lora.name,
                  child: Text(
                    p.basename(lora.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Text(
                  '${l10n.wbModelWeight} ${StatsFormat.trim(lora.modelStrength)} · ${l10n.wbClipWeight} ${StatsFormat.trim(lora.clipStrength)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.common_delete,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 24, height: 24),
            onPressed: () {
              final next = [...combo.loras]..removeAt(index);
              patchList(next);
            },
            icon: const Icon(Icons.close, size: 15),
          ),
        ],
      ),
    );
  }
}
