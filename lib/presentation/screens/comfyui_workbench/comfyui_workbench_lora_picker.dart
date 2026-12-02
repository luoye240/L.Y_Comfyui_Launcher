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
      }
      return refreshed.loras;
    } catch (_) {
      return catalog.loras;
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
        target.node: _workflowNodeDisplayLabel(branch, target.node, target.type),
    };
    await showDialog<void>(
      context: context,
      builder: (_) => _LoraPicker(
        files: catalog.loras,
        previews: _loraPreviews,
        targets: targets,
        targetLabels: targetLabels,
        initialTargetNode: initialTargetNode,
        memory: _loraPickerMemory,
        onRefresh: _refreshLoraCatalog,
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
    required this.onRefresh,
    this.targetLabels = const {},
    this.initialTargetNode,
  });

  final List<String> files;
  final ComfyUILoraPreviews? previews;
  final List<ComfyUIWorkflowLoraTarget> targets;
  final Map<String, String> targetLabels;
  final String? initialTargetNode;
  final Set<(String?, String)> selected;
  final _LoraPickerMemory memory;
  final Future<List<String>> Function() onRefresh;
  final bool Function(String, String?) onAdd;

  @override
  State<_LoraPicker> createState() => _LoraPickerState();
}

class _LoraPickerState extends State<_LoraPicker> {
  static const double _minWidth = 540;
  static const double _minHeight = 400;

  late List<String> _files = List.of(widget.files);
  late final _selected = {...widget.selected};
  late String? _target = widget.initialTargetNode != null &&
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
          entry.$1 == _target &&
          (!entry.$2.contains('/') && entry.$2 == stem),
    );
  }

  @override
  void initState() {
    super.initState();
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
  }

  void _toggleSort(bool latest) {
    if (_sortLatest == latest) return;
    widget.memory.sortLatest = latest;
    setState(() => _sortLatest = latest);
    _resetScroll();
  }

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
                onPressed: () => setState(() {
                  if (!_expanded.add(directory)) {
                    _expanded.remove(directory);
                    widget.memory.expanded.remove(directory);
                  } else {
                    widget.memory.expanded.add(directory);
                  }
                }),
                icon: Icon(open ? Icons.expand_more : Icons.chevron_right),
              ),
        onTap: () => _selectFolder(directory),
      );
      if (open) yield* _tree(folders, directory, depth + 1);
    }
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
          return (_folder == null || path.startsWith('$_folder/')) &&
              (path.toLowerCase().contains(_query) ||
                  (entry.value.displayName?.toLowerCase().contains(_query) ??
                      false));
        }).toList()..sort((a, b) {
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
        return Dialog(
          key: const ValueKey('workbench-lora-picker'),
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          clipBehavior: Clip.antiAlias,
          backgroundColor: WorkbenchTokens.card,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WorkbenchTokens.cardRadius),
            side: const BorderSide(color: WorkbenchTokens.border),
          ),
          child: SizedBox(
            key: const ValueKey('workbench-lora-picker-panel'),
            width: width,
            height: height,
            child: Stack(
              children: [
                Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 9, 7, 9),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              l10n.wbAddLora,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('workbench-lora-refresh'),
                            tooltip: l10n.wbRefreshLoras,
                            onPressed: _loading ? null : _refresh,
                            icon: const Icon(Icons.refresh, size: 19),
                          ),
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
                                              path: entry.key,
                                              preview: entry.value,
                                              previews: widget.previews,
                                              onAdd: _isSelectedPath(entry.key)
                                                  ? null
                                                  : () {
                                                      if (widget.onAdd(
                                                        entry.key,
                                                        _target,
                                                      )) {
                                                        setState(
                                                          () =>
                                                              _selected.add(key),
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
                        ],
                      ),
                    ),
                  ],
                ),
                // Draggable edge and corner resize handles.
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
            ),
          ),
        );
      },
    );
  }
}

class _LoraLibraryCard extends StatelessWidget {
  const _LoraLibraryCard({
    super.key,
    required this.path,
    required this.preview,
    required this.previews,
    required this.onAdd,
  });
  final String path;
  final ComfyUILoraPreview preview;
  final ComfyUILoraPreviews? previews;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return WorkbenchCard(
      radius: WorkbenchTokens.cardRadius,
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
                  _LoraCover(
                    previews: previews,
                    uri: preview.cover,
                    fit: BoxFit.cover,
                    decodeWidth: 320,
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
              onPressed: onAdd,
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              child: Text(onAdd == null ? l10n.wbLoraAdded : l10n.common_add),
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
