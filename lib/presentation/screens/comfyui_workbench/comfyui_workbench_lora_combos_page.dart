part of 'comfyui_workbench.dart';

extension _WorkbenchLoraCombosRoute on ComfyUIWorkbenchState {
  void _openLoraCombosPage() {
    _edit(() {
      _clearPrimaryPages();
      _loraCombosOpen = true;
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
      final activeLoras = [
        for (final lora in loras)
          if (lora.active && lora.name.trim().isNotEmpty) lora,
      ];
      if (activeLoras.isEmpty) return;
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
              sha256: _loraFingerprints.hashFor(lora.name, sha256: lora.sha256),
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

  Future<bool> _applyLoraCombo(
    ComfyUILoraCombo combo, {
    String? pickerNode,
    List<String>? added,
  }) async {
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
      if (added != null) {
        if (!targets.any((t) => t.node == pickerNode)) return false;
        targetNode = pickerNode;
      } else if (targets.length == 1) {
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

    final addedNames = added ?? <String>[];
    final groupId = const Uuid().v4();
    final colors = _loras.map((v) => v.group?.color).whereType<int>().toSet();
    final color =
        List.generate(
          _comboColors.length,
          (i) => i,
        ).where((i) => !colors.contains(i)).firstOrNull ??
        colors.length % _comboColors.length;
    _edit(() {
      for (final lora in activeLoras) {
        final resolvedName = _resolveCatalogLoraName(
          lora.name,
          sha256: lora.sha256,
        );
        final id = comfyUIWorkflowLoraIdentity(resolvedName);
        final stem = comfyUIWorkflowLoraIdentity(id.split('/').last);
        if (id.isEmpty ||
            existingForTarget.contains(stem) ||
            !existingForTarget.add(id)) {
          continue;
        }
        _loras.add(
          _WorkbenchLoraDraft(
            ComfyUILora(
              name: resolvedName,
              modelStrength: lora.modelStrength,
              clipStrength: lora.clipStrength,
              workflowNode: targetNode,
              group: LoraGroupStamp(
                groupId,
                combo.name,
                color,
                activeLoras.length,
                lora.modelStrength,
                lora.clipStrength,
              ),
              linkWeights:
                  lora.linkWeights && lora.modelStrength == lora.clipStrength,
              active: true,
              sha256:
                  _loraFingerprints.hashFor(
                    resolvedName,
                    sha256: lora.sha256,
                  ) ??
                  lora.sha256,
            ),
          ),
        );
        addedNames.add(resolvedName);
      }
      if (added == null) {
        _loraCombosOpen = false;
        _editorOpen = true;
      }
    });
    for (final name in addedNames) {
      unawaited(_syncLoraTriggerWords(name, active: true));
    }
    if (mounted && added == null) {
      final skipped = activeLoras.length - addedNames.length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            skipped == 0
                ? l10n.wbLoraComboApplied
                : '${l10n.wbLoraComboApplied} · ${l10n.lySkip} $skipped',
          ),
        ),
      );
    }
    return true;
  }

  String _resolveCatalogLoraName(String rawName, {String? sha256}) {
    final available = _catalog?.loras ?? const <String>[];
    return _loraFingerprints
        .resolve(rawName, sha256: sha256, availableNames: available)
        .name;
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

  factory _LoraComboFolder.fromJson(Map json) =>
      _LoraComboFolder(id: json['id'] as String, name: json['name'] as String);

  Map<String, Object?> toJson() => {'id': id, 'name': name};
}

enum _HubView { all, favorites, combos, lab, records, profiles, inbox }

class _WorkbenchLoraCombosPage extends StatefulWidget {
  const _WorkbenchLoraCombosPage({
    this.libraryBuilder,
    this.onKnowledgePolicy,
    required this.store,
    required this.revision,
    required this.availableLoras,
    required this.fingerprints,
    required this.onApply,
    required this.onOpenGallery,
    required this.onEffects,
    required this.works,
  });
  final Widget Function(_HubView)? libraryBuilder;
  final VoidCallback? onKnowledgePolicy;
  final ComfyUIWorks works;
  final Future<List<ComboEffect>?> Function(ComfyUILoraCombo) onEffects;

  final ComfyUIWorkbenchStore store;
  final int revision;
  final List<String> availableLoras;
  final ComfyUILoraFingerprintIndex fingerprints;
  final Future<bool> Function(ComfyUILoraCombo combo) onApply;
  final void Function(ComfyUILoraCombo combo) onOpenGallery;

  @override
  State<_WorkbenchLoraCombosPage> createState() =>
      _WorkbenchLoraCombosPageState();
}

class _WorkbenchLoraCombosPageState extends State<_WorkbenchLoraCombosPage> {
  final _searchController = TextEditingController();
  List<ComfyUILoraCombo> _combos = [];
  ComfyUIWorks? _indexed;
  Map<String, ComfyUIGenerationRecord> _history = {};
  ComfyUIGenerationRecord? _example(ComboEffect effect) {
    if (!identical(_indexed, widget.works)) {
      _indexed = widget.works;
      _history = {
        for (final item in widget.works.items)
          if (!item.isExternal) item.id: item.record,
      };
    }
    return _history[effect.task];
  }

  List<_LoraComboFolder> _folders = [];
  bool _loading = true;
  bool _sidebarOpen = true;
  bool _compactFolders = false;
  bool _inspectorOpen = true;
  bool _descending = true;
  _HubView _view = _HubView.all;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view =
        PageStorage.maybeOf(
              context,
            )?.readState(context, identifier: 'ly-hub-view')
            as _HubView? ??
        _HubView.all;
  }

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
    final scenes = context.l10n.effectScenes.split(',');
    final tags = context.l10n.labTags.split(',');
    bool matchesEffect(ComboEffect e) {
      final scene = e.scene;
      return (scene != null &&
              scene >= 0 &&
              scene < scenes.length &&
              scenes[scene].toLowerCase().contains(needle)) ||
          e.tags.any(
            (i) =>
                i >= 0 &&
                i < tags.length &&
                tags[i].toLowerCase().contains(needle),
          );
    }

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
          combo.description.toLowerCase().contains(needle) ||
          combo.effects.any(matchesEffect) ||
          combo.loras.any((lora) => lora.name.toLowerCase().contains(needle));
    }).toList();
    int timeOf(DateTime? d) => d?.millisecondsSinceEpoch ?? 0;
    filtered.sort((a, b) {
      final cmp = _scope.kind == _LoraComboScopeKind.recent
          ? timeOf(a.usedAt).compareTo(timeOf(b.usedAt))
          : timeOf(
              a.updatedAt ?? a.createdAt,
            ).compareTo(timeOf(b.updatedAt ?? b.createdAt));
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
            transform(
              combo,
            ).patch({'updated': DateTime.now().toIso8601String()})
          else
            combo,
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    if (widget.libraryBuilder == null) return _comboBody(context);
    final titles = [
      l.lyLoraList,
      l.wbGalleryFavorite,
      l.wbLoraCombos,
      l.lyHubLab,
      l.lyHubRecords,
      l.lyHubProfiles,
      l.lyHubInbox,
    ];
    return Material(
      color: _workbenchCanvasColor,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    key: const ValueKey('lora-library-tabs'),
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final v in _HubView.values)
                        WorkbenchPanelTab(
                          key: ValueKey('ly-hub-${v.name}'),
                          label: titles[v.index],
                          selected: v == _view,
                          onTap: () {
                            PageStorage.maybeOf(context)?.writeState(
                              context,
                              v,
                              identifier: 'ly-hub-view',
                            );
                            setState(() => _view = v);
                          },
                        ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: widget.onKnowledgePolicy,
                  tooltip: l.lyLoraPolicy,
                  icon: const Icon(Icons.policy_outlined),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _view == _HubView.combos
                ? _comboBody(context)
                : widget.libraryBuilder!(_view),
          ),
        ],
      ),
    );
  }

  Widget _comboBody(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 1190;
    final folders = compact ? _compactFolders : _sidebarOpen;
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
          if (folders) ...[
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
                            selected: _scope.kind == _LoraComboScopeKind.recent,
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
                            count: _combos
                                .where((c) => c.folder == null)
                                .length,
                            selected:
                                _scope.kind ==
                                _LoraComboScopeKind.uncategorized,
                            onTap: () => setState(
                              () => _scope =
                                  const _LoraComboScope.uncategorized(),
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
                          for (final folder in _folders) _folderTile(folder),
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
                        onPressed: () => setState(() {
                          if (compact) {
                            _compactFolders = !_compactFolders;
                          } else {
                            _sidebarOpen = !_sidebarOpen;
                          }
                        }),
                        icon: Icon(
                          folders ? Icons.menu_open : Icons.menu,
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
                        isSelected: _inspectorOpen && !(compact && folders),
                        onPressed: () => setState(() {
                          if (compact && folders) {
                            _compactFolders = false;
                            _inspectorOpen = true;
                          } else {
                            _inspectorOpen = !_inspectorOpen;
                          }
                        }),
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
                                mainAxisExtent: 368,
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
          if (_inspectorOpen && !(compact && folders)) ...[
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
                        fingerprints: widget.fingerprints,
                        onUpdate: (transform) =>
                            _updateCombo(selected.id, transform),
                        onApply: () => unawaited(_applyCombo(selected)),
                        onOpenGallery: () => widget.onOpenGallery(selected),
                        onEffects: () async {
                          final rows = await widget.onEffects(selected);
                          if (!mounted || rows == null) return;
                          _updateCombo(
                            selected.id,
                            (c) => c.patch({
                              'effects': [for (final row in rows) row.toJson()],
                            }),
                          );
                        },
                        onDelete: () async {
                          await _saveCombos(
                            _combos.where((c) => c.id != selected.id).toList(),
                          );
                          if (mounted) {
                            setState(
                              () => _selectedId = _combos.firstOrNull?.id,
                            );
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
    final previewLoras = combo.loras.take(3).toList();
    final examples = combo.effects
        .where(
          (e) =>
              e.star &&
              matchComboRecipe(
                    combo.activeLoras,
                    e.recipe,
                    widget.fingerprints,
                  ) !=
                  ComboMatch.unrelated,
        )
        .map(_example)
        .whereType<ComfyUIGenerationRecord>()
        .take(3)
        .toList();
    final previewPath = combo.previewPath?.trim();
    final hasPreview =
        previewPath != null &&
        previewPath.isNotEmpty &&
        File(previewPath).existsSync();
    return WorkbenchCard(
      key: ValueKey('lora-combo-card-${combo.id}'),
      radius: WorkbenchTokens.cardRadius,
      borderColor: selected ? WorkbenchTokens.accent : WorkbenchTokens.border,
      borderWidth: selected ? 1.5 : 1,
      child: InkWell(
        borderRadius: BorderRadius.circular(WorkbenchTokens.cardRadius),
        onTap: () => setState(() => _selectedId = combo.id),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 172,
              decoration: BoxDecoration(
                color: colors.surfaceContainerLowest,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(WorkbenchTokens.cardRadius - 1),
                ),
                border: const Border(
                  bottom: BorderSide(color: WorkbenchTokens.rowDivider),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: hasPreview
                  ? Image.file(
                      File(previewPath),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => Center(
                        child: Icon(
                          Icons.layers_outlined,
                          size: 24,
                          color: colors.onSurfaceVariant.withValues(alpha: .45),
                        ),
                      ),
                    )
                  : examples.isNotEmpty
                  ? Row(
                      children: [
                        for (final record in examples)
                          Expanded(
                            child: _workbenchResultImage(
                              context,
                              record,
                              cacheWidth: 320,
                            ),
                          ),
                      ],
                    )
                  : Center(
                      child: Icon(
                        Icons.image_outlined,
                        size: 24,
                        color: colors.onSurfaceVariant.withValues(alpha: .35),
                      ),
                    ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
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
                    const SizedBox(height: 5),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (combo.loras.isEmpty)
                            Text(
                              l10n.wbLoraEmpty,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            )
                          else
                            Wrap(
                              spacing: 5,
                              runSpacing: 4,
                              clipBehavior: Clip.hardEdge,
                              children: [
                                for (final lora in previewLoras)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: lora.active
                                          ? colors.surfaceContainerHighest
                                                .withValues(alpha: .55)
                                          : colors.surfaceContainerLowest,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      '${p.basenameWithoutExtension(widget.fingerprints.resolve(lora.name, sha256: lora.sha256, availableNames: widget.availableLoras).name)} · ${StatsFormat.trim(lora.modelStrength)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            decoration: lora.active
                                                ? null
                                                : TextDecoration.lineThrough,
                                            color: lora.active
                                                ? null
                                                : colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ),
                                if (combo.loras.length > previewLoras.length)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.primary.withValues(
                                        alpha: .10,
                                      ),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      '+${combo.loras.length - previewLoras.length}',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: colors.primary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                              ],
                            ),
                          if (combo.description.trim().isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Text(
                              combo.description.trim(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 11,
                                height: 1.35,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${combo.activeLoras.length}/${combo.loras.length} LoRA',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: OutlinedButton.icon(
                            onPressed: combo.loras.isEmpty
                                ? null
                                : () => unawaited(_applyCombo(combo)),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 28),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.playlist_add, size: 14),
                            label: Text(
                              l10n.wbApplyLoraCombo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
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
    required this.fingerprints,
    required this.onUpdate,
    required this.onApply,
    required this.onOpenGallery,
    required this.onEffects,
    required this.onDelete,
  });

  final ComfyUILoraCombo combo;
  final List<_LoraComboFolder> folders;
  final List<String> availableLoras;
  final ComfyUILoraFingerprintIndex fingerprints;
  final void Function(ComfyUILoraCombo Function(ComfyUILoraCombo) transform)
  onUpdate;
  final VoidCallback onApply;
  final VoidCallback onOpenGallery, onEffects;
  final VoidCallback onDelete;

  @override
  State<_ComboInspector> createState() => _ComboInspectorState();
}

class _ComboInspectorState extends State<_ComboInspector> {
  late final _name = TextEditingController(text: widget.combo.name);
  late final _description = TextEditingController(
    text: widget.combo.description,
  );

  @override
  void didUpdateWidget(covariant _ComboInspector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.combo.id != oldWidget.combo.id) {
      _name.text = widget.combo.name;
      _description.text = widget.combo.description;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _shareCombo() =>
      _showComboShareDialog(context, widget.combo, widget.fingerprints);

  Future<void> _pickPreviewImage() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      dialogTitle: '选择 LoRA 组合预览图',
    );
    final path = picked?.files.singleOrNull?.path?.trim();
    if (!mounted || path == null || path.isEmpty) return;
    widget.onUpdate((c) => c.patch({'preview_path': path}));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final combo = widget.combo;
    final previewPath = combo.previewPath?.trim();
    final hasPreview =
        previewPath != null &&
        previewPath.isNotEmpty &&
        File(previewPath).existsSync();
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
                key: const ValueKey('combo-share'),
                tooltip: '分享组合',
                onPressed: combo.loras.isEmpty ? null : _shareCombo,
                icon: const Icon(Icons.share_outlined, size: 18),
              ),
              IconButton(
                tooltip: l10n.common_delete,
                onPressed: widget.onDelete,
                icon: const Icon(Icons.delete_outline, size: 18),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Container(
                height: 210,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colors.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasPreview
                    ? Image.file(
                        File(previewPath),
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => Center(
                          child: Text(
                            '预览图加载失败',
                            style: theme.textTheme.labelSmall,
                          ),
                        ),
                      )
                    : Center(
                        child: Text(
                          '暂无预览图',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('combo-effects'),
                    onPressed: widget.onEffects,
                    icon: const Icon(
                      Icons.collections_bookmark_outlined,
                      size: 16,
                    ),
                    label: Text(
                      '${l10n.effectTitle} · ${combo.effects.length}',
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('combo-insp-match-gallery'),
                    onPressed: combo.activeLoras.isEmpty
                        ? null
                        : widget.onOpenGallery,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.photo_library_outlined, size: 14),
                    label: const Text('匹配图库'),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('combo-insp-pick-preview'),
                    onPressed: () => unawaited(_pickPreviewImage()),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.image_outlined, size: 14),
                    label: Text(hasPreview ? '更换预览图' : '选择预览图'),
                  ),
                  if (previewPath != null && previewPath.isNotEmpty)
                    TextButton(
                      key: const ValueKey('combo-insp-clear-preview'),
                      onPressed: () => widget.onUpdate(
                        (c) => c.patch({'preview_path': null}),
                      ),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('清除'),
                    ),
                ],
              ),
              WorkbenchLabeledField(
                fieldKey: const ValueKey('combo-insp-description'),
                controller: _description,
                label: '组合介绍',
                hintText: '填写适用模型、风格说明或注意事项…',
                minLines: 2,
                maxLines: 3,
                onChanged: (value) {
                  if (value != combo.description) {
                    widget.onUpdate((c) => c.patch({'description': value}));
                  }
                },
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
    final resolved = widget.fingerprints.resolve(
      lora.name,
      sha256: lora.sha256,
      availableNames: widget.availableLoras,
    );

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
                sha256: resolved.sha256 ?? lora.sha256,
              );
              patchList(next);
            },
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: resolved.relinked
                      ? '${resolved.name}\n（已通过指纹关联原名：${lora.name}）'
                      : resolved.name,
                  child: Text(
                    p.basename(resolved.name),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: resolved.relinked ? colors.primary : null,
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

Future<void> _showComboShareDialog(
  BuildContext context,
  ComfyUILoraCombo combo,
  ComfyUILoraFingerprintIndex fingerprints,
) async {
  final share = ComboShare(combo, fingerprints);
  var encoded = true;
  var status = '';
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final text = share.text(encoded: encoded);
        return AlertDialog(
          scrollable: true,
          title: Text(
            '分享组合 · ${combo.name}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          content: SizedBox(
            width: 720,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '共 ${share.rows.length} 个 LoRA · 每行一条 Query，包含文件名、SHA-256、模型和 CLIP 权重。',
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('标准 URL 编码'),
                  subtitle: Text(
                    encoded ? '适合程序解析，保留文件名中的特殊字符。' : '可读文本仅供查看，特殊字符可能影响解析。',
                  ),
                  value: encoded,
                  onChanged: (v) => update(() {
                    encoded = v;
                    status = '';
                  }),
                ),
                if (share.missing.isNotEmpty)
                  Text(
                    '第 ${share.missing.join('、')} 行缺少完整哈希，sha256 将留空。',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SelectableText(
                      text,
                      key: ValueKey(encoded),
                      style: const TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 13,
                        height: 1.8,
                      ),
                    ),
                  ),
                ),
                if (status.isNotEmpty) Text(status),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
            FilledButton.icon(
              key: const ValueKey('combo-share-copy'),
              icon: const Icon(Icons.copy, size: 17),
              label: Text('复制全部 ${share.rows.length} 行'),
              onPressed: () async {
                try {
                  await Clipboard.setData(ClipboardData(text: text));
                  if (context.mounted) update(() => status = '已复制到剪贴板');
                } catch (_) {
                  if (context.mounted) {
                    update(() => status = '复制失败，请选中文本手动复制');
                  }
                }
              },
            ),
          ],
        );
      },
    ),
  );
}
