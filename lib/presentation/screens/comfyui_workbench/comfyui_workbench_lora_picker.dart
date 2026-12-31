part of 'comfyui_workbench.dart';

class _LoraPickerMemory {
  String? folder;
  final Set<String> expanded = {};
  double scrollOffset = 0;
  bool sortLatest = false;
  double width = 820;
  double height = 610;
}

extension _WorkbenchLoraPicker on ComfyUIWorkbenchState {
  List<ComfyUIWorkflowLoraTarget> get _loraTargets {
    final template = _imported;
    if (!identical(template, _loraGraphTemplate)) {
      _loraGraphTemplate = template;
      final branch = template == null
          ? <String, dynamic>{}
          : comfyUIOutputBranch(
              template.workflowJson,
              template.outputSlots.single.nodeId,
            );
      _loraGraphGroups = comfyUIWorkflowLoraGroups(branch);
      _loraGraphTargets = comfyUIWorkflowLoraTargets(branch);
    }
    return _loraGraphTargets;
  }

  Future<List<String>> _refreshLoraCatalog() async {
    final catalog = _catalog;
    if (catalog == null) return const [];
    _loraPreviews?.invalidate();
    try {
      final refreshed = await catalog.refreshLoras();
      if (mounted && _catalog?.url == catalog.url) {
        _edit(() => _catalog = refreshed);
        unawaited(_syncLoraFingerprints());
      }
      return refreshed.loras;
    } catch (_) {
      return catalog.loras;
    }
  }

  Widget _buildLoraLibraryBrowser(_HubView view) {
    final catalog = _catalog;
    if (catalog == null) return Center(child: Text(context.l10n.wbLoraEmpty));
    final template = _imported;
    final targets = _loraTargets;
    return _LoraPicker(
      embedded: true,
      revision: _knowledgeRevision,
      view: view,
      onWorks: _hubWorks,
      onReview: _reviewLab,
      profiles: (items, found) => _knowledge.searchIndex(
        items.keys,
        (name) => knowledgeHash(items[name]?.sha256) ?? _knowledgeHash(name),
        localProfile: found,
      ),
      files: catalog.loras,
      previews: _loraPreviews,
      targets: targets,
      selected: {
        for (final lora in _loras)
          (lora.workflowNode, comfyUIWorkflowLoraIdentity(lora.name)),
        for (final group in _loraGraphGroups)
          for (final item in group.entries)
            if (_workflowLoraEdits[item.key]?.removed != true)
              (group.node, comfyUIWorkflowLoraIdentity(item.key.name)),
      },
      canAdd: template == null || targets.isNotEmpty,
      onAdd: (name, node) {
        if (!mounted ||
            !identical(template, _imported) ||
            _catalog?.url != catalog.url ||
            (!catalog.loras.contains(name) &&
                !targets.any((t) => t.manager && t.node == node)))
          return false;
        _edit(
          () => _loras.add(
            _WorkbenchLoraDraft(ComfyUILora(name: name, workflowNode: node)),
          ),
        );
        unawaited(_syncLoraTriggerWords(name, active: true));
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.lyHubAdded)));
        return true;
      },
      memory: _loraPickerMemory,
      favorites: _preferences.loraFavoriteIds.toSet(),
      onToggleFavorite: _toggleLoraFavorite,
      onMemoryChanged: _persistLoraPickerMemory,
      onRefresh: _refreshLoraCatalog,
      onKnowledge: _openKnowledge,
    );
  }

  Future<void> _hubWorks(String name, bool lab) async {
    final l = context.l10n;
    final id = comfyUIWorkflowLoraIdentity(name);
    final list = <ComfyUIGenerationRecord>[];
    for (final work in _works.items) {
      final r = work.record;
      if (work.isExternal ||
          r.outputPath == null ||
          r.status != ComfyUIGenerationStatus.completed)
        continue;
      if (lab) {
        if (r.missingParameters.isEmpty &&
            WorkbenchComparison(r, r, _loraFingerprints).labSlots.any(
              (s) => comfyUIWorkflowLoraIdentity(s.lora.name) == id,
            ))
          list.add(r);
      } else {
        final active = r.parameters.importedWorkflow == null
            ? r.parameters.loras
            : work.branch.values.whereType<Map>().expand(
                extractComfyUINodeLoras,
              );
        if (active.any(
          (e) => e.active && comfyUIWorkflowLoraIdentity(e.name) == id,
        ))
          list.add(r);
      }
    }
    final chosen = await showDialog<ComfyUIGenerationRecord>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(lab ? l.lyHubChoose : l.lyHubWorks),
        content: SizedBox(
          width: 960,
          height: 560,
          child: list.isEmpty
              ? Center(child: Text(l.lyHubNoWork))
              : GridView.builder(
                  itemCount: list.length,
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 280,
                    mainAxisExtent: 280,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
                  itemBuilder: (_, i) => InkWell(
                    onTap: () => Navigator.pop(d, list[i]),
                    child: WorkbenchCard(
                      child: Column(
                        children: [
                          Expanded(
                            child: _workbenchResultImage(
                              d,
                              list[i],
                              cacheWidth: 550,
                            ),
                          ),
                          Text('Seed ${list[i].parameters.seed}'),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: Text(l.common_close),
          ),
        ],
      ),
    );
    if (chosen != null && mounted) {
      if (lab) {
        await _openLab(chosen, focus: name);
      } else {
        await _hubZoom(context, chosen);
      }
    }
  }

  Future<void> _editLibraryKnowledgePolicy() async {
    try {
      final p = await _knowledge.permissionPreview();
      if (!mounted) return;
      final l = context.l10n;
      var online = p['online'] == true,
          shared = p['shared'] == true,
          legacy = false;
      final apply = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, change) => AlertDialog(
            title: Text(l.lyLoraPolicy),
            content: SizedBox(
              width: 490,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.lyLoraPolicyHelp),
                    SwitchListTile(
                      title: Text(l.kbOnline),
                      value: online,
                      onChanged: (v) => change(() => online = v),
                    ),
                    SwitchListTile(
                      title: Text(l.kbShare),
                      value: shared,
                      onChanged: (v) => change(() => shared = v),
                    ),
                    Text(
                      '${l.lyLoraCounts}: ${p['inherited']} / ${p['overrides']} / ${p['restricted']}',
                    ),
                    if ((p['legacy'] as int) > 0)
                      CheckboxListTile(
                        value: legacy,
                        title: Text('${l.lyLoraLegacy} (${p['legacy']})'),
                        onChanged: (v) => change(() => legacy = v == true),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l.common_cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l.common_confirm),
              ),
            ],
          ),
        ),
      );
      if (apply == true)
        await _knowledge.setPermissionDefaults(
          online,
          shared,
          adoptLegacy: legacy,
        );
    } catch (_) {
      if (mounted) _edit(() => _error = context.l10n.wbSettingsError);
    }
  }

  Future<void> _addLora({String? initialTargetNode}) async {
    final catalog = _catalog;
    if (catalog == null) return;
    final targets = _loraTargets;
    final template = _imported;
    if (template != null && targets.isEmpty) return;
    final branch = template == null
        ? const <String, dynamic>{}
        : comfyUIOutputBranch(
            template.workflowJson,
            template.outputSlots.single.nodeId,
          );
    final targetLabels = {
      for (final target in targets)
        target.node: _workflowNodeDisplayLabel(
          branch,
          target.node,
          target.type,
        ),
    };
    late final historyPaths = {
      for (final work in _works.items)
        if (!work.isExternal) work.id: work.record.outputPath,
    };
    await showDialog<void>(
      context: context,
      builder: (_) => _LoraPicker(
        files: catalog.loras,
        previews: _loraPreviews,
        targets: targets,
        targetLabels: targetLabels,
        initialTargetNode: initialTargetNode,
        loadCombos: () async => (
          combos: await widget.store.loadLoraCombos(),
          folders: _PickerFolders(
            await widget.store.loadLoraComboOrganization(),
          ),
        ),
        comboExample: (combo) {
          for (final e in combo.effects) {
            if (e.star &&
                matchComboRecipe(
                      combo.activeLoras,
                      e.recipe,
                      _loraFingerprints,
                    ) !=
                    ComboMatch.unrelated) {
              final path = historyPaths[e.task];
              if (path != null && path.trim().isNotEmpty) return path;
            }
          }
          return null;
        },
        resolveCombo: (lora) =>
            _resolveCatalogLoraName(lora.name, sha256: lora.sha256),
        appendCombo: (combo, node) async {
          final added = <String>[];
          if (mounted &&
              identical(_imported, template) &&
              _catalog?.url == catalog.url) {
            await _applyLoraCombo(combo, pickerNode: node, added: added);
          }
          return added;
        },
        memory: _loraPickerMemory,
        favorites: _preferences.loraFavoriteIds.toSet(),
        onToggleFavorite: _toggleLoraFavorite,
        onMemoryChanged: _persistLoraPickerMemory,
        onRefresh: _refreshLoraCatalog,
        onKnowledge: _openKnowledge,
        revision: _knowledgeRevision,
        profiles: (items, found) => _knowledge.searchIndex(
          items.keys,
          (name) => knowledgeHash(items[name]?.sha256) ?? _knowledgeHash(name),
          localProfile: found,
        ),
        selected: {
          for (final lora in _loras)
            (lora.workflowNode, comfyUIWorkflowLoraIdentity(lora.name)),
          for (final group in _loraGraphGroups)
            for (final item in group.entries)
              if (_workflowLoraEdits[item.key]?.removed != true)
                (group.node, comfyUIWorkflowLoraIdentity(item.key.name)),
        },
        onAdd: (name, node) {
          if (!mounted ||
              !identical(_imported, template) ||
              _catalog?.url != catalog.url) {
            return false;
          }
          _edit(
            () => _loras.add(
              _WorkbenchLoraDraft(ComfyUILora(name: name, workflowNode: node)),
            ),
          );
          unawaited(_syncLoraTriggerWords(name, active: true));
          return true;
        },
      ),
    );
  }

  String _workflowNodeDisplayLabel(
    Map<String, dynamic> branch,
    String nodeId,
    String type,
  ) {
    final title = comfyUIWorkflowNodeTitle(branch, nodeId);
    return title != null && title != type
        ? '#$nodeId · $title ($type)'
        : '#$nodeId · $type';
  }
}

class _LoraPicker extends StatefulWidget {
  const _LoraPicker({
    required this.files,
    required this.previews,
    required this.targets,
    required this.selected,
    required this.onAdd,
    required this.memory,
    required this.favorites,
    required this.onToggleFavorite,
    required this.onMemoryChanged,
    required this.onRefresh,
    required this.revision,
    required this.onKnowledge,
    this.embedded = false,
    this.view = _HubView.all,
    this.onWorks,
    this.onReview,
    required this.profiles,
    this.canAdd = true,
    this.targetLabels = const {},
    this.initialTargetNode,
    this.loadCombos,
    this.comboExample,
    this.appendCombo,
    this.resolveCombo,
  });

  final bool embedded, canAdd;
  final _HubView view;
  final Future<void> Function(String, bool)? onWorks;
  final Future<void> Function(Map)? onReview;
  final Future<Map<String, String>> Function(
    Map<String, ComfyUILoraPreview>,
    void Function(String, KnowledgeData),
  )
  profiles;
  final List<String> files;
  final ComfyUILoraPreviews? previews;
  final List<ComfyUIWorkflowLoraTarget> targets;
  final Map<String, String> targetLabels;
  final String? initialTargetNode;
  final Future<_ComboPickerData> Function()? loadCombos;
  final String? Function(ComfyUILoraCombo)? comboExample;
  final Future<List<String>> Function(ComfyUILoraCombo, String?)? appendCombo;
  final String Function(ComfyUILora)? resolveCombo;
  final Set<(String?, String)> selected;
  final _LoraPickerMemory memory;
  final Set<String> favorites;
  final ValueChanged<String> onToggleFavorite;
  final VoidCallback onMemoryChanged;
  final Future<List<String>> Function() onRefresh;
  final Future<void> Function(String, ComfyUILoraPreview) onKnowledge;
  final ValueNotifier<int> revision;
  final bool Function(String, String?) onAdd;

  @override
  State<_LoraPicker> createState() => _LoraPickerState();
}

class _LoraPickerState extends State<_LoraPicker> {
  static const double _minWidth = 540;
  static const double _minHeight = 400;

  late List<String> _files = List.of(widget.files);
  late final _selected = {...widget.selected};
  late final Set<String> _favorites = {...widget.favorites};
  late String? _target =
      widget.initialTargetNode != null &&
          widget.targets.any((t) => t.node == widget.initialTargetNode)
      ? widget.initialTargetNode
      : widget.targets.firstOrNull?.node;
  late Map<String, ComfyUILoraPreview> _items = {
    for (final name in widget.files)
      name:
          widget.previews?.cachedPreview(name) ??
          const ComfyUILoraPreview(null, null),
  };
  late final Set<String> _expanded = {...widget.memory.expanded};
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: widget.memory.scrollOffset,
  );
  String _query = '';
  Map<String, String> _knowledgeText = const {};
  Map<String, KnowledgeData> _profiles = {};
  String? _focusPath;
  @override
  void didUpdateWidget(_LoraPicker old) {
    super.didUpdateWidget(old);
    if (!widget.embedded) return;
    if (widget.view != old.view) {
      _folder = null;
      _focusPath = null;
      _archivedOnly = false;
      _resetScroll();
    }
    if (!identical(widget.files, old.files) ||
        widget.previews != old.previews) {
      _files = List.of(widget.files);
      unawaited(_load());
    }
    if (!widget.targets.any((t) => t.node == _target))
      _target = widget.targets.firstOrNull?.node;
    _selected
      ..clear()
      ..addAll(widget.selected);
  }

  bool _archivedOnly = false;

  String _resolved(ComfyUILora lora) => widget.resolveCombo!(lora);
  Future<void> _appendChecked(List<ComfyUILoraCombo> selected) async {
    if (_addingCombos) return;
    setState(() => _addingCombos = true);
    final node = _target;
    try {
      for (final combo in selected) {
        final names = await widget.appendCombo!(combo, node);
        if (!mounted) return;
        for (final name in names) {
          _selected.add((node, comfyUIWorkflowLoraIdentity(name)));
        }
        _checkedCombos.remove(combo.id);
      }
    } finally {
      if (mounted) setState(() => _addingCombos = false);
    }
  }

  Widget _comboList(BuildContext context) {
    final l = context.l10n;
    return FutureBuilder<_ComboPickerData>(
      future: _combos,
      builder: (context, snapshot) {
        if (snapshot.hasError) return Center(child: Text(l.common_error));
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final (:combos, :folders) = snapshot.data!;
        if (combos.isEmpty) return Center(child: Text(l.wbLoraEmpty));
        final selected = combos
            .where((c) => _checkedCombos.contains(c.id))
            .toList();
        final unique = <String>{};
        int skipped = 0;
        for (final combo in selected) {
          for (final member in combo.activeLoras) {
            final name = _resolved(member);
            if (_isSelectedPath(name) ||
                !unique.add(comfyUIWorkflowLoraIdentity(name))) {
              skipped++;
            }
          }
        }
        final visible = combos
            .where(
              (c) =>
                  folders.matches(c.folder, _comboFolder) &&
                  [
                    c.name,
                    ...c.loras.map((e) => e.name),
                  ].any((v) => v.toLowerCase().contains(_comboQuery)),
            )
            .toList();
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          child: Column(
            children: [
              Row(
                children: [
                  if (folders.names.isNotEmpty) ...[
                    Flexible(
                      child: _folderSelector(
                        id: 'combo-folder-filter',
                        folders: folders,
                        selected: _comboFolder,
                        onChanged: (v) => setState(() => _comboFolder = v),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: TextFormField(
                      initialValue: _comboQuery,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: l.wbLoraComboName,
                        isDense: true,
                      ),
                      onChanged: (v) =>
                          setState(() => _comboQuery = v.trim().toLowerCase()),
                    ),
                  ),
                  if (widget.targets.isNotEmpty) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _target,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: l.wbLoraComboTargetNode,
                          isDense: true,
                        ),
                        items: [
                          for (final t in widget.targets)
                            DropdownMenuItem(
                              value: t.node,
                              child: Text(
                                widget.targetLabels[t.node] ?? t.node,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: _addingCombos
                            ? null
                            : (n) => setState(() {
                                _target = n;
                                _checkedCombos.clear();
                              }),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: GridView.builder(
                  key: const ValueKey('picker-combo-grid'),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 196,
                    mainAxisExtent: 221,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (context, i) {
                    final combo = visible[i];
                    final active = combo.activeLoras;
                    final skip = active
                        .where((m) => _isSelectedPath(_resolved(m)))
                        .length;
                    final checked = _checkedCombos.contains(combo.id);
                    return _ComboPickerCard(
                      key: ValueKey('picker-combo-${combo.id}'),
                      combo: combo,
                      checked: checked,
                      skipped: skip,
                      example: widget.comboExample,
                      toggle:
                          _addingCombos || (!checked && skip == active.length)
                          ? null
                          : () => setState(() {
                              if (checked) {
                                _checkedCombos.remove(combo.id);
                              } else {
                                _checkedCombos.add(combo.id);
                              }
                            }),
                    );
                  },
                ),
              ),
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${l.wbLoraCombos}  ${selected.length}     ·     ${l.lySkip}  $skipped',
                    ),
                  ),
                  FilledButton(
                    key: const ValueKey('picker-apply-combos'),
                    onPressed: unique.isEmpty || _addingCombos
                        ? null
                        : () => _appendChecked(selected),
                    child: Text('${l.common_add}  ${unique.length} LoRA'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  bool _comboView = false;
  bool _addingCombos = false;
  String? _comboFolder;
  String _comboQuery = '';
  final _checkedCombos = <String>{};
  late final _combos = widget.loadCombos!();

  int _knowledgeRequest = 0;
  void _refreshKnowledge() => unawaited(_indexKnowledge());
  Future<void> _indexKnowledge() async {
    final request = ++_knowledgeRequest;
    final items = _items;
    try {
      final found = <String, KnowledgeData>{};
      final result = await widget.profiles(
        items,
        (key, value) => found[key] = value,
      );
      if (mounted && request == _knowledgeRequest && identical(items, _items)) {
        setState(() {
          _knowledgeText = result;
          _profiles = found;
        });
      }
    } on Object {
      if (mounted && request == _knowledgeRequest && identical(items, _items)) {
        setState(() {
          _knowledgeText = const {};
          _profiles = {};
        });
      }
    }
  }

  late String? _folder = widget.memory.folder;
  late bool _sortLatest = widget.memory.sortLatest;
  late double _dialogWidth = widget.memory.width;
  late double _dialogHeight = widget.memory.height;
  bool _loading = true;

  bool _isSelectedPath(String candidatePath) {
    final fullId = comfyUIWorkflowLoraIdentity(candidatePath);
    if (_selected.contains((_target, fullId))) return true;
    final stem = comfyUIWorkflowLoraIdentity(fullId.split('/').last);
    if (stem.isEmpty) return false;
    return _selected.any(
      (entry) =>
          entry.$1 == _target && (!entry.$2.contains('/') && entry.$2 == stem),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.revision.addListener(_refreshKnowledge);
    _scroll.addListener(_rememberScroll);
    unawaited(_load());
  }

  void _rememberScroll() {
    if (_scroll.hasClients) {
      widget.memory.scrollOffset = _scroll.offset;
    }
  }

  Future<void> _load({bool restoreScroll = true}) async {
    final targetOffset = widget.memory.scrollOffset;
    final items = await widget.previews?.library(
      _files,
      includeManagerEntries: widget.targets.any((target) => target.manager),
    );
    if (!mounted) return;
    setState(() {
      if (items != null) _items = items;
      _loading = false;
    });
    unawaited(_indexKnowledge());
    if (restoreScroll && targetOffset > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        final clamped = targetOffset.clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        );
        _scroll.jumpTo(clamped);
      });
    }
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() => _loading = true);
    final nextFiles = await widget.onRefresh();
    if (!mounted) return;
    _files = nextFiles.isNotEmpty ? nextFiles : _files;
    await _load(restoreScroll: false);
  }

  @override
  void dispose() {
    if (_scroll.hasClients) {
      widget.memory.scrollOffset = _scroll.offset;
    }
    widget.revision.removeListener(_refreshKnowledge);
    _scroll.removeListener(_rememberScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _resetScroll() {
    widget.memory.scrollOffset = 0;
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _selectFolder(String? folder) {
    widget.memory.folder = folder;
    setState(() => _folder = folder);
    _resetScroll();
    widget.onMemoryChanged();
  }

  void _toggleSort(bool latest) {
    if (_sortLatest == latest) return;
    widget.memory.sortLatest = latest;
    setState(() => _sortLatest = latest);
    _resetScroll();
    widget.onMemoryChanged();
  }

  void _toggleFavorite(String path) {
    final id = comfyUIWorkflowLoraIdentity(path);
    setState(() {
      if (!_favorites.add(id)) _favorites.remove(id);
    });
    widget.onToggleFavorite(path);
  }

  bool _isFavorite(String path) =>
      _favorites.contains(comfyUIWorkflowLoraIdentity(path));

  void _resizeBy({
    double dx = 0,
    double dy = 0,
    required double maxWidth,
    required double maxHeight,
  }) {
    final nextW = (_dialogWidth + dx)
        .clamp(min(_minWidth, maxWidth), maxWidth)
        .toDouble();
    final nextH = (_dialogHeight + dy)
        .clamp(min(_minHeight, maxHeight), maxHeight)
        .toDouble();
    if (nextW == _dialogWidth && nextH == _dialogHeight) return;
    widget.memory.width = nextW;
    widget.memory.height = nextH;
    setState(() {
      _dialogWidth = nextW;
      _dialogHeight = nextH;
    });
    widget.onMemoryChanged();
  }

  Iterable<Widget> _tree(
    Map<String, Set<String>> folders,
    String parent,
    int depth,
  ) sync* {
    final l10n = context.l10n;
    final children = folders[parent]?.toList() ?? [];
    children.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    for (final directory in children) {
      final open = _expanded.contains(directory);
      yield ListTile(
        key: ValueKey('workbench-lora-folder-$directory'),
        selected: directory == _folder,
        leading: const Icon(Icons.folder_outlined, size: 17),
        title: Text(
          directory.split('/').last,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        dense: true,
        minTileHeight: 34,
        minLeadingWidth: 17,
        contentPadding: EdgeInsetsDirectional.only(
          start: 10 + min(depth, 5) * 10.0,
          end: 3,
        ),
        trailing: !folders.containsKey(directory)
            ? null
            : IconButton(
                key: ValueKey('workbench-lora-expand-$directory'),
                tooltip: open ? l10n.navShell_collapse : l10n.navShell_expand,
                visualDensity: VisualDensity.compact,
                iconSize: 16,
                onPressed: () {
                  setState(() {
                    if (!_expanded.add(directory)) {
                      _expanded.remove(directory);
                      widget.memory.expanded.remove(directory);
                    } else {
                      widget.memory.expanded.add(directory);
                    }
                  });
                  widget.onMemoryChanged();
                },
                icon: Icon(open ? Icons.expand_more : Icons.chevron_right),
              ),
        onTap: () => _selectFolder(directory),
      );
      if (open) yield* _tree(folders, directory, depth + 1);
    }
  }

  Widget _inspector(
    MapEntry<String, ComfyUILoraPreview> e,
    StateSetter? update,
  ) {
    final l = context.l10n, name = e.key, p = e.value;
    final data = _profiles[name];
    final rows = (data?['experiments'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    Widget field(String label, String key, [String? fallback]) {
      final raw = data?[key]?.toString().trim();
      final value = raw == null || raw.isEmpty ? fallback : raw;
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: UiText.sans(12, color: WorkbenchTokens.muted)),
            SelectableText(value == null || value.isEmpty ? '—' : value),
          ],
        ),
      );
    }

    return ListView(
      key: ValueKey('ly-profile-$name'),
      padding: const EdgeInsets.all(14),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                p.displayName ?? name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: UiText.sans(15, weight: FontWeight.w600),
              ),
            ),
            if (update != null)
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
          ],
        ),
        SizedBox(
          height: 178,
          child: _LoraCover(
            previews: widget.previews,
            uri: p.cover,
            fit: BoxFit.contain,
            decodeWidth: 540,
          ),
        ),
        SelectableText(
          name,
          style: UiText.sans(12, color: WorkbenchTokens.muted),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            FilledButton(
              onPressed: !widget.canAdd || _isSelectedPath(name)
                  ? null
                  : () {
                      if (widget.onAdd(name, _target)) {
                        setState(
                          () => _selected.add((
                            _target,
                            comfyUIWorkflowLoraIdentity(name),
                          )),
                        );
                        update?.call(() {});
                      }
                    },
              child: Text(l.refs_addShort),
            ),
            OutlinedButton(
              onPressed: () => widget.onWorks!(name, true),
              child: Text(l.lyHubLab),
            ),
            OutlinedButton(
              onPressed: () => widget.onWorks!(name, false),
              child: Text(l.lyHubWorks),
            ),
            OutlinedButton(
              onPressed: () async {
                await widget.onKnowledge(name, p);
                if (mounted) await _indexKnowledge();
                if (mounted && update != null) update(() {});
              },
              child: Text(l.kbTitle),
            ),
          ],
        ),
        const Divider(height: 24),
        Text(
          data == null
              ? l.lyHubNoProfile
              : rows.isEmpty
              ? l.lyHubUntested
              : '${l.lyHubTested} · ${rows.length}',
          style: UiText.sans(13, weight: FontWeight.w600),
        ),
        if (knowledgeIntroduction(data).isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(l.lyIntro, style: UiText.sans(13, weight: FontWeight.w600)),
          Text(
            knowledgeIntroduction(data),
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
          ),
          if (data?['introduction'] == null &&
              knowledgeSummary(data).isNotEmpty)
            Text(l.kbAI, style: UiText.sans(11, color: WorkbenchTokens.muted)),
        ],
        for (final row in rows)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              row['text'].toString(),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => widget.onReview!(row),
          ),
        field(l.kbAuthor, 'author'),
        field(l.kbBase, 'base', p.baseModel),
        field(l.kbWeight, 'weight'),
        field(l.wbLoraTriggerWords, 'triggers', p.triggerWords.join(', ')),
        field(l.kbObserved, 'observations'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final folders = <String, Set<String>>{};
    for (final name in _items.keys) {
      var parent = '';
      for (final part in comfyUILoraPath(name).split('/')..removeLast()) {
        final directory = parent.isEmpty ? part : '$parent/$part';
        folders.putIfAbsent(parent, () => {}).add(directory);
        parent = directory;
      }
    }
    if (_folder != null &&
        !folders.values.any((children) => children.contains(_folder))) {
      _folder = null;
      widget.memory.folder = null;
    }
    final matches =
        _items.entries.where((entry) {
          final path = comfyUILoraPath(entry.key);
          final profile = _profiles[entry.key];
          final show = switch (widget.view) {
            _HubView.favorites => _isFavorite(entry.key),
            _HubView.records =>
              (profile?['experiments'] as List?)?.isNotEmpty == true,
            _HubView.profiles => profile != null,
            _HubView.inbox => profile == null,
            _ => true,
          };
          return show &&
              (!_archivedOnly || knowledgeArchived(profile)) &&
              (_folder == null || path.startsWith('$_folder/')) &&
              (path.toLowerCase().contains(_query) ||
                  (_knowledgeText[entry.key]?.contains(_query) ?? false) ||
                  (entry.value.displayName?.toLowerCase().contains(_query) ??
                      false));
        }).toList()..sort((a, b) {
          final favA = _isFavorite(a.key);
          final favB = _isFavorite(b.key);
          if (favA != favB) return favA ? -1 : 1;
          if (_sortLatest) {
            final timeCmp = (b.value.updatedAt ?? -1).compareTo(
              a.value.updatedAt ?? -1,
            );
            if (timeCmp != 0) return timeCmp;
          }
          return comfyUILoraPath(
            a.key,
          ).toLowerCase().compareTo(comfyUILoraPath(b.key).toLowerCase());
        });

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = max(320.0, constraints.maxWidth - 40);
        final maxH = max(280.0, constraints.maxHeight - 40);
        final width = _dialogWidth.clamp(min(_minWidth, maxW), maxW).toDouble();
        final height = _dialogHeight
            .clamp(min(_minHeight, maxH), maxH)
            .toDouble();
        const edge = 7.0;
        final wide = widget.embedded && constraints.maxWidth >= 950;
        final current =
            matches.where((e) => e.key == _focusPath).firstOrNull ??
            matches.firstOrNull;
        final body = SizedBox(
          key: const ValueKey('workbench-lora-picker-panel'),
          width: widget.embedded ? constraints.maxWidth : width,
          height: widget.embedded ? constraints.maxHeight : height,
          child: Stack(
            children: [
              Column(
                children: [
                  if (!widget.embedded && widget.loadCombos != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 12, 6),
                      child: Row(
                        children: [
                          WorkbenchPanelTab(
                            key: const ValueKey('picker-single'),
                            label: l10n.lySingle,
                            selected: !_comboView,
                            onTap: () => setState(() => _comboView = false),
                          ),
                          WorkbenchPanelTab(
                            key: const ValueKey('picker-combos'),
                            label: l10n.wbLoraCombos,
                            selected: _comboView,
                            onTap: () => setState(() => _comboView = true),
                          ),
                          const Spacer(),
                          if (_comboView)
                            IconButton(
                              tooltip: l10n.common_close,
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.close),
                            ),
                        ],
                      ),
                    ),
                  if (_comboView)
                    Expanded(child: _comboList(context))
                  else ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 9, 7, 9),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.embedded
                                  ? '${l10n.lyLoraList}  ·  ${matches.length}'
                                  : l10n.wbAddLora,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          FilterChip(
                            key: const ValueKey('lora-archived-filter'),
                            label: Text(
                              '${l10n.lyArchived} · ${_profiles.values.where(knowledgeArchived).length}',
                            ),
                            selected: _archivedOnly,
                            onSelected: (v) {
                              setState(() => _archivedOnly = v);
                              _resetScroll();
                            },
                          ),
                          IconButton(
                            key: const ValueKey('workbench-lora-refresh'),
                            tooltip: l10n.wbRefreshLoras,
                            onPressed: _loading ? null : _refresh,
                            icon: const Icon(Icons.refresh, size: 19),
                          ),
                          if (!widget.embedded)
                            IconButton(
                              tooltip: l10n.common_close,
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.close, size: 19),
                            ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: 170,
                            child: Material(
                              color: theme.colorScheme.surfaceContainerLow,
                              child: ListView(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                children: [
                                  ListTile(
                                    key: const ValueKey(
                                      'workbench-lora-folders-all',
                                    ),
                                    dense: true,
                                    selected: _folder == null,
                                    minTileHeight: 34,
                                    leading: const Icon(
                                      Icons.folder_copy_outlined,
                                      size: 17,
                                    ),
                                    title: Text(l10n.wbLoraAllFolders),
                                    onTap: () => _selectFolder(null),
                                  ),
                                  ..._tree(folders, '', 0),
                                ],
                              ),
                            ),
                          ),
                          const VerticalDivider(width: 1),
                          Expanded(
                            child: Column(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    10,
                                    12,
                                    8,
                                  ),
                                  child: Column(
                                    spacing: 7,
                                    children: [
                                      Row(
                                        spacing: 8,
                                        children: [
                                          Expanded(
                                            child: TextField(
                                              autofocus: true,
                                              key: const ValueKey(
                                                'workbench-lora-search',
                                              ),
                                              decoration: InputDecoration(
                                                hintText: l10n.wbSearchLora,
                                                prefixIcon: const Icon(
                                                  Icons.search,
                                                  size: 17,
                                                ),
                                                isDense: true,
                                              ),
                                              onChanged: (value) {
                                                setState(
                                                  () => _query = value
                                                      .trim()
                                                      .toLowerCase(),
                                                );
                                                _resetScroll();
                                              },
                                            ),
                                          ),
                                          UiSegmented<bool>(
                                            key: const ValueKey(
                                              'workbench-lora-sort',
                                            ),
                                            values: const [false, true],
                                            selected: _sortLatest,
                                            labelOf: (latest) => latest
                                                ? l10n.wbLoraSortLatest
                                                : l10n.wbLoraSortDefault,
                                            onChanged: _toggleSort,
                                          ),
                                        ],
                                      ),
                                      if (widget.targets.length > 1)
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                bottom: 4,
                                              ),
                                              child: Text(
                                                l10n.wbLoraTarget,
                                                style: UiText.sans(
                                                  11.5,
                                                  weight: FontWeight.w500,
                                                  color: WorkbenchTokens.muted,
                                                ),
                                              ),
                                            ),
                                            Container(
                                              height: 32,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: WorkbenchTokens.card,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      WorkbenchTokens
                                                          .controlRadius,
                                                    ),
                                                border: Border.all(
                                                  color: WorkbenchTokens.border,
                                                ),
                                              ),
                                              child: DropdownButtonFormField<String>(
                                                key: const ValueKey(
                                                  'workbench-lora-target',
                                                ),
                                                initialValue: _target,
                                                isDense: true,
                                                isExpanded: true,
                                                decoration:
                                                    const InputDecoration(
                                                      border: InputBorder.none,
                                                      enabledBorder:
                                                          InputBorder.none,
                                                      focusedBorder:
                                                          InputBorder.none,
                                                      filled: false,
                                                      contentPadding:
                                                          EdgeInsets.zero,
                                                    ),
                                                style: UiText.sans(
                                                  12.5,
                                                  color: WorkbenchTokens.ink,
                                                ),
                                                items: [
                                                  for (final target
                                                      in widget.targets)
                                                    DropdownMenuItem(
                                                      value: target.node,
                                                      child: Text(
                                                        widget.targetLabels[target
                                                                .node] ??
                                                            '#${target.node} · ${target.type}',
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                    ),
                                                ],
                                                onChanged: (value) => setState(
                                                  () => _target = value,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                    ],
                                  ),
                                ),
                                if (_loading)
                                  const LinearProgressIndicator(minHeight: 2),
                                Expanded(
                                  child: matches.isEmpty
                                      ? Center(child: Text(l10n.wbNoMatches))
                                      : GridView.builder(
                                          controller: _scroll,
                                          padding: const EdgeInsets.fromLTRB(
                                            12,
                                            4,
                                            12,
                                            12,
                                          ),
                                          gridDelegate:
                                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                                maxCrossAxisExtent: 185,
                                                mainAxisExtent: 193,
                                                mainAxisSpacing: 9,
                                                crossAxisSpacing: 9,
                                              ),
                                          itemCount: matches.length,
                                          itemBuilder: (context, index) {
                                            final entry = matches[index];
                                            final key = (
                                              _target,
                                              comfyUIWorkflowLoraIdentity(
                                                entry.key,
                                              ),
                                            );
                                            return _LoraLibraryCard(
                                              key: ValueKey(entry.key),
                                              archived: knowledgeArchived(
                                                _profiles[entry.key],
                                              ),
                                              cached:
                                                  _profiles[entry
                                                      .key]?['public'] !=
                                                  null,
                                              browse: widget.embedded,
                                              lab: widget.view == _HubView.lab,
                                              focused:
                                                  wide &&
                                                  current?.key == entry.key,
                                              inspect: widget.embedded
                                                  ? () {
                                                      if (widget.view ==
                                                          _HubView.lab) {
                                                        unawaited(
                                                          widget.onWorks!(
                                                            entry.key,
                                                            true,
                                                          ),
                                                        );
                                                        return;
                                                      }
                                                      setState(
                                                        () => _focusPath =
                                                            entry.key,
                                                      );
                                                      if (!wide)
                                                        showDialog<void>(
                                                          context: context,
                                                          builder: (d) => Dialog(
                                                            child: SizedBox(
                                                              width: 420,
                                                              height: 640,
                                                              child: StatefulBuilder(
                                                                builder:
                                                                    (
                                                                      ctx,
                                                                      update,
                                                                    ) => _inspector(
                                                                      entry,
                                                                      update,
                                                                    ),
                                                              ),
                                                            ),
                                                          ),
                                                        );
                                                    }
                                                  : null,
                                              path: entry.key,
                                              preview: entry.value,
                                              onKnowledge: () async {
                                                await widget.onKnowledge(
                                                  entry.key,
                                                  entry.value,
                                                );
                                                if (mounted)
                                                  await _indexKnowledge();
                                              },
                                              previews: widget.previews,
                                              favorite: _isFavorite(entry.key),
                                              onToggleFavorite: () =>
                                                  _toggleFavorite(entry.key),
                                              onAdd: _isSelectedPath(entry.key)
                                                  ? null
                                                  : () {
                                                      if (widget.onAdd(
                                                        entry.key,
                                                        _target,
                                                      )) {
                                                        setState(
                                                          () => _selected.add(
                                                            key,
                                                          ),
                                                        );
                                                      }
                                                    },
                                            );
                                          },
                                        ),
                                ),
                              ],
                            ),
                          ),
                          if (wide && current != null) ...[
                            const VerticalDivider(width: 1),
                            SizedBox(
                              width: 288,
                              child: _inspector(current, null),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              // Draggable edge and corner resize handles.
              if (!widget.embedded) ...[
                Positioned(
                  left: 0,
                  top: edge,
                  bottom: edge,
                  width: edge,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeLeftRight,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (d) => _resizeBy(
                        dx: -d.delta.dx * 2,
                        maxWidth: maxW,
                        maxHeight: maxH,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                Positioned(
                  right: 0,
                  top: edge,
                  bottom: edge,
                  width: edge,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeLeftRight,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (d) => _resizeBy(
                        dx: d.delta.dx * 2,
                        maxWidth: maxW,
                        maxHeight: maxH,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                Positioned(
                  left: edge,
                  right: edge,
                  top: 0,
                  height: edge,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeUpDown,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (d) => _resizeBy(
                        dy: -d.delta.dy * 2,
                        maxWidth: maxW,
                        maxHeight: maxH,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                Positioned(
                  left: edge,
                  right: edge,
                  bottom: 0,
                  height: edge,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeUpDown,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (d) => _resizeBy(
                        dy: d.delta.dy * 2,
                        maxWidth: maxW,
                        maxHeight: maxH,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  width: edge * 2,
                  height: edge * 2,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeUpLeftDownRight,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (d) => _resizeBy(
                        dx: d.delta.dx * 2,
                        dy: d.delta.dy * 2,
                        maxWidth: maxW,
                        maxHeight: maxH,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  bottom: 0,
                  width: edge * 2,
                  height: edge * 2,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeUpRightDownLeft,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (d) => _resizeBy(
                        dx: -d.delta.dx * 2,
                        dy: d.delta.dy * 2,
                        maxWidth: maxW,
                        maxHeight: maxH,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
        if (widget.embedded)
          return Material(color: WorkbenchTokens.card, child: body);
        return Dialog(
          key: const ValueKey('workbench-lora-picker'),
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 20,
          ),
          clipBehavior: Clip.antiAlias,
          backgroundColor: WorkbenchTokens.card,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WorkbenchTokens.cardRadius),
            side: const BorderSide(color: WorkbenchTokens.border),
          ),
          child: body,
        );
      },
    );
  }
}

class _ComboPickerCard extends StatelessWidget {
  const _ComboPickerCard({
    super.key,
    required this.combo,
    required this.checked,
    required this.skipped,
    required this.toggle,
    required this.example,
  });
  final ComfyUILoraCombo combo;
  final bool checked;
  final int skipped;
  final VoidCallback? toggle;
  final String? Function(ComfyUILoraCombo)? example;

  Widget _cover() {
    const empty = Center(
      child: Icon(
        Icons.layers_outlined,
        color: WorkbenchTokens.muted,
        size: 36,
      ),
    );
    Widget thumbnail(String path, Widget Function() fallback) => Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: 400,
      errorBuilder: (_, _, _) => fallback(),
    );
    final cover = combo.previewPath?.trim();
    Widget sample() {
      final path = example?.call(combo);
      return path == null || path == cover
          ? empty
          : thumbnail(path, () => empty);
    }

    return cover == null || cover.isEmpty ? sample() : thumbnail(cover, sample);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final disabled = toggle == null && !checked;
    final radius = BorderRadius.circular(10);
    return Semantics(
      button: true,
      selected: checked,
      enabled: toggle != null,
      child: Opacity(
        opacity: disabled ? 0.55 : 1,
        child: Material(
          color: checked
              ? WorkbenchTokens.accent.withValues(alpha: .07)
              : WorkbenchTokens.card,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: checked ? WorkbenchTokens.accent : WorkbenchTokens.border,
              width: checked ? 2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: toggle,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(
                        color: WorkbenchTokens.canvas,
                        child: _cover(),
                      ),
                      Positioned(
                        top: 9,
                        right: 9,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: checked
                                ? WorkbenchTokens.accent
                                : Colors.black38,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                          child: SizedBox.square(
                            dimension: 20,
                            child: checked
                                ? const Icon(
                                    Icons.check,
                                    color: Colors.white,
                                    size: 15,
                                  )
                                : null,
                          ),
                        ),
                      ),
                      if (skipped > 0)
                        Positioned(
                          bottom: 7,
                          left: 7,
                          right: 7,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(5),
                                color: Colors.black54,
                              ),
                              child: Text(
                                skipped == combo.activeLoras.length
                                    ? l.wbLoraAdded
                                    : '${l.lySkip} $skipped',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 52,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Tooltip(
                        message: combo.name,
                        child: Text(
                          combo.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: checked
                                ? WorkbenchTokens.accent
                                : WorkbenchTokens.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LoraLibraryCard extends StatelessWidget {
  const _LoraLibraryCard({
    super.key,
    required this.archived,
    required this.cached,
    this.browse = false,
    this.lab = false,
    this.inspect,
    this.focused = false,
    required this.path,
    required this.preview,
    required this.previews,
    required this.favorite,
    required this.onKnowledge,
    required this.onToggleFavorite,
    required this.onAdd,
  });
  final bool archived, cached;
  final bool browse, focused, lab;
  final VoidCallback? inspect;
  final String path;
  final ComfyUILoraPreview preview;
  final ComfyUILoraPreviews? previews;
  final bool favorite;
  final VoidCallback onKnowledge;
  final VoidCallback onToggleFavorite;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return WorkbenchCard(
      radius: WorkbenchTokens.cardRadius,
      borderColor: focused
          ? WorkbenchTokens.accent
          : favorite
          ? const Color(0xFFF59E0B)
          : WorkbenchTokens.border,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _LoraHover(
              previews: previews,
              uri: preview.cover,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    onTap: inspect,
                    child: _LoraCover(
                      previews: previews,
                      uri: preview.cover,
                      fit: BoxFit.cover,
                      decodeWidth: 320,
                    ),
                  ),
                  PositionedDirectional(
                    start: 5,
                    top: 5,
                    child: InkWell(
                      key: ValueKey('workbench-lora-fav-$path'),
                      borderRadius: BorderRadius.circular(5),
                      onTap: onToggleFavorite,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: favorite
                              ? const Color(0xFFF59E0B)
                              : Colors.black.withValues(alpha: .52),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: favorite
                                ? const Color(0xFFFCD34D)
                                : Colors.white.withValues(alpha: .4),
                          ),
                        ),
                        child: Icon(
                          favorite ? Icons.star : Icons.star_border,
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    end: 5,
                    bottom: 5,
                    child: Material(
                      color: archived
                          ? WorkbenchTokens.accent
                          : Colors.black.withValues(alpha: .64),
                      borderRadius: BorderRadius.circular(6),
                      child: IconButton(
                        key: ValueKey('lora-knowledge-$path'),
                        tooltip: archived
                            ? '${l10n.kbTitle} · ${l10n.lyArchived}'
                            : cached
                            ? '${l10n.kbTitle} · ${l10n.lyCached}'
                            : l10n.kbTitle,
                        onPressed: onKnowledge,
                        icon: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            const Icon(
                              Icons.menu_book_outlined,
                              color: Colors.white,
                              size: 18,
                            ),
                            if (archived)
                              Positioned(
                                right: -9,
                                top: -9,
                                child: DecoratedBox(
                                  key: ValueKey('lora-archived-$path'),
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.check_circle,
                                    color: WorkbenchTokens.accent,
                                    size: 15,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    end: 5,
                    top: 5,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 102),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surface.withValues(alpha: .94),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 3,
                          ),
                          child: Text(
                            preview.baseModel ?? l10n.wbLoraUnmarked,
                            style: theme.textTheme.labelSmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(7, 5, 7, 3),
            child: Tooltip(
              message: path,
              child: Text(
                preview.displayName ?? comfyUILoraPath(path).split('/').last,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(7, 0, 7, 5),
            child: OutlinedButton(
              key: ValueKey('workbench-lora-add-$path'),
              onPressed: browse ? inspect : onAdd,
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              child: Text(
                browse
                    ? lab
                          ? l10n.lyHubLab
                          : l10n.lyHubInspect
                    : onAdd == null
                    ? l10n.wbLoraAdded
                    : l10n.common_add,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DraftLoraName extends StatefulWidget {
  const _DraftLoraName({
    required this.name,
    required this.previews,
    this.suppress = false,
    this.active = true,
    this.showText = true,
  });
  final String name;
  final ComfyUILoraPreviews? previews;
  final bool suppress;
  final bool active;
  final bool showText;

  @override
  State<_DraftLoraName> createState() => _DraftLoraNameState();
}

class _DraftLoraNameState extends State<_DraftLoraName> {
  late var _preview = widget.previews?.load([widget.name]);

  @override
  void didUpdateWidget(covariant _DraftLoraName oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.previews != oldWidget.previews ||
        widget.name != oldWidget.name) {
      _preview = widget.previews?.load([widget.name]);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _preview,
    builder: (context, data) => _WorkflowLoraName(
      name: widget.name,
      previews: widget.previews,
      uri: data.data?[widget.name]?.cover,
      suppress: widget.suppress,
      active: widget.active,
      showText: widget.showText,
    ),
  );
}

class _LoraCover extends StatelessWidget {
  const _LoraCover({
    required this.previews,
    required this.uri,
    required this.fit,
    required this.decodeWidth,
  });
  final ComfyUILoraPreviews? previews;
  final Uri? uri;
  final BoxFit fit;
  final int decodeWidth;

  @override
  Widget build(BuildContext context) {
    const empty = Center(child: Icon(Icons.image_outlined, size: 17));
    if (uri == null || previews == null) return empty;
    return FutureBuilder(
      future: previews!.coverBytes(uri!),
      builder: (context, data) => data.hasData
          ? Image.memory(
              data.data!,
              fit: fit,
              cacheWidth: decodeWidth,
              errorBuilder: (_, _, _) => empty,
            )
          : empty,
    );
  }
}

class _LoraHover extends StatefulWidget {
  const _LoraHover({
    required this.previews,
    required this.uri,
    required this.child,
    this.suppress = false,
  });
  final ComfyUILoraPreviews? previews;
  final Uri? uri;
  final Widget child;
  final bool suppress;

  @override
  State<_LoraHover> createState() => _LoraHoverState();
}

class _LoraHoverState extends State<_LoraHover> {
  final _portal = OverlayPortalController();
  final _anchor = GlobalKey();

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: (context) {
      final anchor = _anchor.currentContext?.findRenderObject();
      if (widget.suppress ||
          widget.uri == null ||
          anchor is! RenderBox ||
          !anchor.attached ||
          !anchor.hasSize) {
        return const SizedBox.shrink();
      }
      final window = MediaQuery.sizeOf(context);
      final scale = min(1.0, min(window.width / 2560, window.height / 1440));
      final width = 420 * scale;
      final height = 700 * scale;
      final bounds = anchor.localToGlobal(Offset.zero) & anchor.size;
      final x = bounds.right + width + 16 <= window.width
          ? bounds.right + 8
          : bounds.left - width - 8;
      final y = bounds.center.dy - height / 2;
      return Positioned(
        left: x.clamp(8.0, max(8.0, window.width - width - 8)),
        top: y.clamp(8.0, max(8.0, window.height - height - 8)),
        width: width,
        height: height,
        child: IgnorePointer(
          child: Material(
            key: const ValueKey('workbench-lora-hover'),
            elevation: 5,
            clipBehavior: Clip.antiAlias,
            borderRadius: BorderRadius.circular(6),
            child: _LoraCover(
              previews: widget.previews,
              uri: widget.uri,
              fit: BoxFit.contain,
              decodeWidth: max(
                1,
                (width * MediaQuery.devicePixelRatioOf(context)).round(),
              ),
            ),
          ),
        ),
      );
    },
    child: MouseRegion(
      key: _anchor,
      onEnter: (_) {
        if (!widget.suppress && widget.uri != null) _portal.show();
      },
      onExit: (_) {
        if (_portal.isShowing) _portal.hide();
      },
      child: widget.child,
    ),
  );
}

typedef _ComboPickerData = ({
  List<ComfyUILoraCombo> combos,
  _PickerFolders folders,
});
