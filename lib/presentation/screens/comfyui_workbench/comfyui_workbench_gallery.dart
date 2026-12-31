part of 'comfyui_workbench.dart';

const _unknownWorkbenchModel = '\u0000';

String _workModelLabel(AppLocalizations l10n, String model) =>
    model.isEmpty ? l10n.wbUnknownModel : model;

String _workSourceLabel(
  AppLocalizations l10n,
  ComfyUIGenerationSource source,
) => switch (source) {
  ComfyUIGenerationSource.agent => l10n.wbAgent,
  ComfyUIGenerationSource.manual => l10n.wbManualSource,
  ComfyUIGenerationSource.external => l10n.wbImportedImages,
};

String _workResolutionLabel(ComfyUIResolution size) =>
    '${size.width} × ${size.height}';

class _WorkbenchGalleryMemory {
  String search = '';
  final Set<String> expandedFolders = {};
  double scrollOffset = 0;
  String template = '', lora = '', date = '', model = '', source = '';
  String? selected, folder, collection;
  ComfyUIModelFamily? family;
  DateTimeRange? range;
  GalleryViewMode view = GalleryViewMode.justified;
  _GalleryOrder order = _GalleryOrder.newest;
  GalleryGroupMode group = GalleryGroupMode.day;
  bool showDetails = true, multi = false, favoritesOnly = false;
  final Set<String> selection = {};
  double thumbnail = 154;
}

typedef WorkbenchPreviewPickTarget = ({
  String label,
  Future<void> Function(String imagePath) onPick,
  VoidCallback onBack,
});

class _WorkbenchGallery extends StatefulWidget {
  const _WorkbenchGallery({
    required this.works,
    required this.favorites,
    required this.onFavorite,
    required this.onRestore,
    required this.onPreview,
    required this.comparisonForRecord,
    required this.onSendToObfuscation,
    this.botSubmenuForRecord,
    required this.routeFilter,
    this.onUpdateRouteFilter,
    required this.clearRouteFilter,
    this.previewPickTarget,
    this.loraFingerprints,
    this.thumbCache,
    required this.requestedFolder,
    required this.canRestore,
    required this.missingModels,
    required this.folders,
    required this.scanning,
    required this.inaccessible,
    required this.addFolder,
    required this.refreshFolders,
    required this.removeFolder,
    required this.setCollection,
    required this.onSaveLoraCombo,
    required this.fingerprints,
    required this.memory,
  });

  final ComfyUIWorks works;
  final Set<String> favorites;
  final ValueChanged<String> onFavorite;
  final ValueChanged<ComfyUIGenerationRecord> onRestore,
      onPreview,
      onSendToObfuscation;
  final WorkbenchCompareActions? Function(
    ComfyUIGenerationRecord record, {VoidCallback? beforeOpen}
  ) comparisonForRecord;
  final WorkbenchBotSubmenuConfig? Function(ComfyUIGenerationRecord record)?
  botSubmenuForRecord;
  final ComfyUIWorkFilter? routeFilter;
  final ValueChanged<ComfyUIWorkFilter>? onUpdateRouteFilter;
  final VoidCallback clearRouteFilter;
  final WorkbenchPreviewPickTarget? previewPickTarget;
  final ComfyUILoraFingerprintIndex? loraFingerprints;
  final ComfyUIGalleryThumbCache? thumbCache;
  final (int, String)? requestedFolder;
  final bool Function(ComfyUIGenerationRecord) canRestore;
  final List<String> Function(ComfyUIWork) missingModels;
  final ComfyUIGalleryFolders folders;
  final bool scanning;
  final int inaccessible;
  final VoidCallback addFolder, refreshFolders;
  final ValueChanged<String> removeFolder;
  final void Function(String, Set<String>, {Set<String> remove}) setCollection;
  final Future<void> Function(String name, List<ComfyUILora> loras)
  onSaveLoraCombo;
  final ComfyUILoraFingerprintIndex fingerprints;
  final _WorkbenchGalleryMemory memory;

  @override
  State<_WorkbenchGallery> createState() => _WorkbenchGalleryState();
}

enum _GalleryOrder { newest, oldest }

class _WorkbenchGalleryState extends State<_WorkbenchGallery> {
  late final TextEditingController _search = TextEditingController(
    text: widget.memory.search,
  );
  final _searchFocus = FocusNode();
  late final Set<String> _expandedFolders = {...widget.memory.expandedFolders};
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: widget.routeFilter != null
        ? 0
        : widget.memory.scrollOffset,
  );
  late String _template = widget.memory.template,
      _lora = widget.memory.lora,
      _date = widget.memory.date,
      _model = widget.memory.model,
      _source = widget.memory.source;
  late String? _selected = widget.routeFilter?.task ?? widget.memory.selected;
  late String? _folder = widget.memory.folder,
      _collection = widget.memory.collection;
  late ComfyUIModelFamily? _family = widget.memory.family;
  late DateTimeRange? _range = widget.memory.range;
  late GalleryViewMode _view = widget.memory.view;
  late _GalleryOrder _order = widget.memory.order;
  late GalleryGroupMode _group = widget.memory.group;
  late bool _showDetails = widget.memory.showDetails,
      _multi = widget.memory.multi;
  late final Set<String> _selection = {...widget.memory.selection};
  late double _thumbnail = widget.memory.thumbnail;
  late bool _favoritesOnly = widget.memory.favoritesOnly;

  // Cached timeline layout and scroll-velocity tracking.
  List<ComfyUIWork> _layoutWorks = const [];
  List<GalleryTimelineEntry> _layoutEntries = const [];
  GalleryViewMode? _layoutView;
  GalleryGroupMode? _layoutGroup;
  double? _layoutWidth, _layoutThumbnail, _layoutGutter;
  GalleryTimelineLayout? _cachedLayout;
  final ValueNotifier<bool> _fastScrolling = ValueNotifier<bool>(false);
  bool _scrubberDragging = false;
  double _lastScrollOffset = 0;
  int _lastScrollAtUs = 0;
  int _rapidScrollBurstCount = 0;
  Timer? _scrollSettleTimer;

  // Memoized facets and matching lists so hover/scroll/selection rebuilds are O(1).
  List<ComfyUIWork>? _facetWorks;
  String? _facetLocale;
  Map<String, DateTime> _cachedDays = const {};
  Map<String, String> _cachedDateLabels = const {};
  Map<String, String> _cachedModelLabels = const {};
  Map<String, String> _cachedTemplateLabels = const {};
  Map<String, String> _cachedSourceLabels = const {};
  Map<String, String> _cachedLoraLabels = const {};
  int _cachedFavoritesCount = 0;
  List<ComfyUIWork>? _favCountWorks;
  Set<String>? _favCountFavorites;
  List<ComfyUIWork>? _matchesWorks;
  Set<String>? _matchesFavorites;
  ComfyUILoraFingerprintIndex? _matchesFingerprints;
  ComfyUIWorkFilter? _matchesQuery;
  _GalleryOrder? _matchesOrder;
  List<ComfyUIWork> _cachedMatches = const [];

  @override
  void initState() {
    super.initState();
    unawaited(widget.thumbCache?.ensureInitialized() ?? Future.value());
    if (widget.requestedFolder case final requested?) {
      _resetFolderFilters(requested.$2);
    }
    _search.addListener(_syncMemoryFields);
    _scroll.addListener(_onGalleryScroll);
  }

  void _onGalleryScroll() {
    if (_scroll.hasClients) {
      widget.memory.scrollOffset = _scroll.offset;
    }
  }

  void _syncMemoryFields() {
    final memory = widget.memory;
    memory.search = _search.text;
    memory.expandedFolders
      ..clear()
      ..addAll(_expandedFolders);
    if (_scroll.hasClients) {
      memory.scrollOffset = _scroll.offset;
    }
    memory.template = _template;
    memory.lora = _lora;
    memory.date = _date;
    memory.model = _model;
    memory.source = _source;
    memory.selected = _selected;
    memory.folder = _folder;
    memory.collection = _collection;
    memory.family = _family;
    memory.range = _range;
    memory.view = _view;
    memory.order = _order;
    memory.group = _group;
    memory.showDetails = _showDetails;
    memory.multi = _multi;
    memory.selection
      ..clear()
      ..addAll(_selection);
    memory.thumbnail = _thumbnail;
    memory.favoritesOnly = _favoritesOnly;
  }

  @override
  void didUpdateWidget(covariant _WorkbenchGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.requestedFolder case final requested?
        when requested != oldWidget.requestedFolder) {
      _resetFolderFilters(requested.$2);
    }
    if (oldWidget.routeFilter != widget.routeFilter &&
        widget.routeFilter != null) {
      _selected = widget.routeFilter!.task;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    _syncMemoryFields();
  }

  @override
  void dispose() {
    _scrollSettleTimer?.cancel();
    _fastScrolling.dispose();
    _syncMemoryFields();
    _search.removeListener(_syncMemoryFields);
    _scroll.removeListener(_onGalleryScroll);
    _search.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dates = MaterialLocalizations.of(context);
    final theme = Theme.of(context);
    final all = widget.works.items;
    _ensureFacetCache(all, l10n, dates);
    final days = _cachedDays;
    final route = widget.routeFilter;
    final pickTarget = route != null ? widget.previewPickTarget : null;
    final day = days[_date];
    final query =
        route ??
        ComfyUIWorkFilter(
          query: _search.text,
          favorites: _favoritesOnly,
          family: _family,
          folder: _folder,
          ids: _collection == null
              ? null
              : widget.folders.collections[_collection] ?? const {},
          template: _template.isEmpty ? null : _template,
          lora: _lora.isEmpty ? null : _lora,
          model: _model.isEmpty
              ? null
              : _model == _unknownWorkbenchModel
              ? ''
              : _model,
          source: ComfyUIGenerationSource.values
              .where((value) => value.name == _source)
              .firstOrNull,
          start: _range?.start ?? day,
          end: _range != null
              ? ComfyUIWorkStatistics.adjacentDay(_range!.end, 1)
              : day == null
              ? null
              : ComfyUIWorkStatistics.adjacentDay(day, 1),
        );
    final matches = _resolveMatches(query);
    final selected = matches.where((work) => work.id == _selected).firstOrNull;
    final favorites = _resolveFavoritesCount(all);
    final scope = _scope(all.length, favorites);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _searchFocus.requestFocus,
      },
      child: LayoutBuilder(
        key: const ValueKey('workbench-local-gallery'),
        builder: (context, size) {
          final wide = size.maxWidth >= 1000;
          final sideDetails = size.maxWidth >= 690 && _showDetails;
          final detailsWidth = wide ? 336.0 : 244.0;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide) ...[
                SizedBox(
                  width: 165,
                  child: Material(
                    color: theme.colorScheme.surfaceContainerLowest,
                    child: Column(
                      children: [
                        _PanelHeader(
                          icon: Icons.photo_library_outlined,
                          label: l10n.wbGallery,
                          trailing: _compactIconButton(
                            tooltip: l10n.wbAddGalleryFolder,
                            icon: const Icon(
                              Icons.create_new_folder_outlined,
                              size: 17,
                            ),
                            onPressed: widget.addFolder,
                          ),
                        ),
                        Expanded(
                          child: ListView(
                            padding: const EdgeInsets.symmetric(horizontal: 7),
                            children: [
                              GallerySidebarSectionHeader(
                                label: l10n.localGallery_sectionLibrary,
                              ),
                              ..._scope(all.length, favorites, sidebar: true),
                              ..._sourceEntries(all),
                            ],
                          ),
                        ),
                        _indexStatus(),
                      ],
                    ),
                  ),
                ),
                _gallerySeam(context),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!wide && route == null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 5, 8, 0),
                        child: Wrap(
                          spacing: 6,
                          children: [...scope, _compactSources(all)],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: WorkbenchCard(
                        radius: 12,
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 8,
                          children: [
                            Row(
                              children: [
                                Text(
                                  StatsFormat.count(matches.length),
                                  key: const ValueKey(
                                    'workbench-gallery-match-count',
                                  ),
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: WorkbenchTokens.ink,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: route == null
                                      ? SizedBox(
                                          height: 32,
                                          child: TextField(
                                            key: const ValueKey(
                                              'workbench-gallery-search',
                                            ),
                                            controller: _search,
                                            focusNode: _searchFocus,
                                            style: const TextStyle(fontSize: 12.5),
                                            decoration: InputDecoration(
                                              isDense: true,
                                              filled: true,
                                              fillColor:
                                                  WorkbenchTokens.canvas,
                                              contentPadding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 7,
                                                  ),
                                              border: OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(7),
                                                borderSide: const BorderSide(
                                                  color: WorkbenchTokens.border,
                                                ),
                                              ),
                                              enabledBorder: OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(7),
                                                borderSide: const BorderSide(
                                                  color: WorkbenchTokens.border,
                                                ),
                                              ),
                                              focusedBorder: OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(7),
                                                borderSide: const BorderSide(
                                                  color: WorkbenchTokens.accent,
                                                ),
                                              ),
                                              prefixIcon: const Icon(
                                                Icons.search,
                                                size: 16,
                                                color:
                                                    WorkbenchTokens.muted,
                                              ),
                                              prefixIconConstraints:
                                                  const BoxConstraints(
                                                    minWidth: 32,
                                                    minHeight: 32,
                                                  ),
                                              hintText: l10n.wbGallerySearch,
                                              hintStyle: const TextStyle(
                                                fontSize: 12,
                                                color:
                                                    WorkbenchTokens.muted,
                                              ),
                                              suffixIcon: _search.text.isEmpty
                                                  ? null
                                                  : IconButton(
                                                      tooltip:
                                                          l10n.common_clear,
                                                      onPressed: () => setState(
                                                        _search.clear,
                                                      ),
                                                      icon: const Icon(
                                                        Icons.close,
                                                        size: 15,
                                                      ),
                                                    ),
                                            ),
                                            onChanged: (_) => setState(() {}),
                                          ),
                                        )
                                      : Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            InputChip(
                                              label: Text(
                                                _routeLabel(route),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              onDeleted: widget.clearRouteFilter,
                                            ),
                                            if (route.loraComboLoras != null &&
                                                widget.onUpdateRouteFilter !=
                                                    null)
                                              ChoiceChip(
                                                key: const ValueKey(
                                                  'workbench-gallery-combo-exact-toggle',
                                                ),
                                                label: Text(
                                                  route.loraComboExactMatch
                                                      ? '精确匹配启用 LoRA'
                                                      : '包含该组合即可',
                                                ),
                                                selected:
                                                    route.loraComboExactMatch,
                                                onSelected: (_) =>
                                                    widget.onUpdateRouteFilter!(
                                                      route.copyWith(
                                                        loraComboExactMatch: !route
                                                            .loraComboExactMatch,
                                                      ),
                                                    ),
                                              ),
                                          ],
                                        ),
                                ),
                                if (wide) ..._viewControls(),
                                Tooltip(
                                  message: l10n.wbThumbnailSize,
                                  child: SizedBox(
                                    width: wide ? 112 : 80,
                                    child: Slider(
                                      key: const ValueKey(
                                        'workbench-gallery-thumbnail-size',
                                      ),
                                      min: 104,
                                      max: 246,
                                      value: _thumbnail,
                                      semanticFormatterCallback: (value) =>
                                          '${value.round()} px',
                                      onChanged: (value) =>
                                          setState(() => _thumbnail = value),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (!wide)
                              Wrap(spacing: 3, children: _viewControls()),
                            if (pickTarget case final pick?) ...[
                              const Divider(
                                height: 1,
                                thickness: 1,
                                color: WorkbenchTokens.rowDivider,
                              ),
                              Container(
                                key: const ValueKey(
                                  'workbench-gallery-preview-pick-banner',
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .primary
                                      .withValues(alpha: .08),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  spacing: 8,
                                  children: [
                                    Icon(
                                      Icons.photo_filter_outlined,
                                      size: 16,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary,
                                    ),
                                    Expanded(
                                      child: Text(
                                        '点击任意图片上的「设为预览图」可设为《${pick.label}》封面',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: UiText.sans(
                                          12,
                                          weight: FontWeight.w600,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .primary,
                                        ),
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      key: const ValueKey(
                                        'workbench-gallery-preview-pick-back',
                                      ),
                                      onPressed: pick.onBack,
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(0, 28),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      icon: const Icon(
                                        Icons.arrow_back,
                                        size: 14,
                                      ),
                                      label: const Text('返回'),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (route == null && all.isNotEmpty) ...[
                              const Divider(
                                height: 1,
                                thickness: 1,
                                color: WorkbenchTokens.rowDivider,
                              ),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  ..._familyFilters(),
                                  _compactIconButton(
                                    tooltip: l10n.wbGalleryDateRange,
                                    onPressed: () => _chooseDateRange(all),
                                    icon: const Icon(
                                      Icons.date_range_outlined,
                                      size: 16,
                                    ),
                                  ),
                                  if (_range != null)
                                    InputChip(
                                      label: Text(
                                        '${dates.formatCompactDate(_range!.start)} – ${dates.formatCompactDate(_range!.end)}',
                                      ),
                                      onDeleted: () =>
                                          setState(() => _range = null),
                                    ),
                                _filter(
                                  'date',
                                  l10n.wbGalleryDate,
                                  _date,
                                  _cachedDateLabels,
                                  (value) {
                                    _date = value;
                                    _range = null;
                                  },
                                ),
                                _filter(
                                  'model',
                                  l10n.generation_model,
                                  _model,
                                  _cachedModelLabels,
                                  (value) => _model = value,
                                ),
                                _filter(
                                  'template',
                                  l10n.wbTemplate,
                                  _template,
                                  _cachedTemplateLabels,
                                  (value) => _template = value,
                                ),
                                _filter(
                                  'source',
                                  l10n.wbWorkSource,
                                  _source,
                                  _cachedSourceLabels,
                                  (value) => _source = value,
                                ),
                                if (_lora.isNotEmpty || _cachedLoraLabels.isNotEmpty)
                                  _filter(
                                    'lora',
                                    l10n.wbGalleryLora,
                                    _lora,
                                    _cachedLoraLabels,
                                    (value) => _lora = value,
                                  ),
                                ],
                              ),
                            ],
                            if (_multi && _selection.isNotEmpty)
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: OutlinedButton.icon(
                                  onPressed: () =>
                                      _assignCollection(Set.of(_selection)),
                                  icon: const Icon(
                                    Icons.folder_copy_outlined,
                                    size: 16,
                                  ),
                                  label: Text(
                                    '${l10n.wbGalleryCollections} · ${_selection.length}',
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: matches.isEmpty
                          ? _EmptyImages(
                              icon: Icons.photo_library_outlined,
                              label: all.isEmpty
                                  ? l10n.wbNoImages
                                  : l10n.wbNoMatches,
                            )
                          : _timeline(matches, sideDetails),
                    ),
                  ],
                ),
              ),
              if (sideDetails) ...[
                _gallerySeam(context),
                SizedBox(
                  width: detailsWidth,
                  child: ColoredBox(
                    color: theme.colorScheme.surfaceContainerLowest,
                    child: _details(selected),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _gallerySeam(BuildContext context) => const VerticalDivider(width: 1);

  List<Widget> _viewControls() {
    final l10n = context.l10n;
    Widget toggle(
      String id,
      String label,
      IconData icon,
      bool active,
      VoidCallback action,
    ) => IconButton(
      key: ValueKey('workbench-gallery-$id'),
      tooltip: label,
      isSelected: active,
      icon: Icon(icon, size: 17),
      style: IconButton.styleFrom(
        minimumSize: const Size.square(30),
        fixedSize: const Size.square(30),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: active
            ? Theme.of(context).colorScheme.surfaceContainerHighest
            : null,
      ),
      onPressed: action,
    );
    return [
      PopupMenuButton<_GalleryOrder>(
        tooltip: l10n.wbGallerySort,
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.swap_vert, size: 18),
        initialValue: _order,
        onSelected: (order) => setState(() => _order = order),
        itemBuilder: (_) => [
          PopupMenuItem(
            value: _GalleryOrder.newest,
            child: Text(l10n.wbGalleryNewest),
          ),
          PopupMenuItem(
            value: _GalleryOrder.oldest,
            child: Text(l10n.wbGalleryOldest),
          ),
        ],
      ),
      GalleryViewModeSegment(
        value: _view,
        onChanged: (mode) => setState(() => _view = mode),
      ),
      PopupMenuButton<GalleryGroupMode>(
        tooltip: l10n.wbGalleryGroup,
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.calendar_view_month_outlined, size: 17),
        initialValue: _group,
        onSelected: (group) => setState(() => _group = group),
        itemBuilder: (_) => [
          PopupMenuItem(
            value: GalleryGroupMode.day,
            child: Text(l10n.wbGalleryByDay),
          ),
          PopupMenuItem(
            value: GalleryGroupMode.month,
            child: Text(l10n.wbGalleryByMonth),
          ),
          PopupMenuItem(
            value: GalleryGroupMode.none,
            child: Text(l10n.wbGalleryUngrouped),
          ),
        ],
      ),
      toggle(
        'multi',
        l10n.wbGalleryMultiSelect,
        Icons.check_box_outlined,
        _multi,
        () {
          setState(() {
            _multi = !_multi;
            if (!_multi) _selection.clear();
          });
        },
      ),
      IconButton(
        key: const ValueKey('workbench-gallery-toolbar-refresh'),
        tooltip: l10n.wbGalleryRefresh,
        onPressed: widget.scanning ? null : widget.refreshFolders,
        style: IconButton.styleFrom(
          minimumSize: const Size.square(30),
          fixedSize: const Size.square(30),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: widget.scanning
            ? const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 1.8),
              )
            : const Icon(Icons.refresh, size: 17),
      ),
      toggle(
        'toggle-details',
        l10n.wbGalleryDetails,
        Icons.view_sidebar_outlined,
        _showDetails,
        () => setState(() => _showDetails = !_showDetails),
      ),
    ];
  }

  List<Widget> _familyFilters() => [
    for (final family in [
      null,
      ComfyUIModelFamily.anima,
      ComfyUIModelFamily.moss,
      ComfyUIModelFamily.krea,
    ])
      InkWell(
        key: ValueKey('workbench-gallery-family-${family?.name ?? 'all'}'),
        borderRadius: BorderRadius.circular(7),
        onTap: () => setState(() {
          _family = family;
          _model = '';
        }),
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _family == family
                ? const Color(0xFFEFF6FF)
                : WorkbenchTokens.card,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: _family == family
                  ? const Color(0xFFBFDBFE)
                  : WorkbenchTokens.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                family?.label ?? context.l10n.wbGalleryAll,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: _family == family
                      ? FontWeight.w600
                      : FontWeight.w500,
                  color: _family == family
                      ? WorkbenchTokens.accent
                      : WorkbenchTokens.muted,
                ),
              ),
            ],
          ),
        ),
      ),
  ];

  Future<void> _chooseDateRange(List<ComfyUIWork> works) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final days = works.map((work) => work.day).toList()..sort();
    final first = days.firstOrNull ?? today;
    final chosen = await showDialog<DateRangeSelectionState>(
      context: context,
      builder: (_) => GalleryDateRangePicker(
        initialStart: _range?.start,
        initialEnd: _range?.end,
        firstDate: first.isBefore(today) ? first : today,
      ),
    );
    if (mounted && chosen != null) {
      setState(() {
        _date = '';
        _range = switch ((chosen.start, chosen.end)) {
          (final start?, final end?) => DateTimeRange(start: start, end: end),
          _ => null,
        };
      });
    }
  }

  void _selectTimelineGroup(Set<String> ids, int selectedCount) {
    setState(() {
      if (selectedCount == ids.length) {
        _selection.removeAll(ids);
      } else {
        _selection.addAll(ids);
      }
    });
  }

  void _scopeTo({String? folder, String? collection, bool favorites = false}) {
    widget.clearRouteFilter();
    setState(() {
      if (folder != null) {
        _resetFolderFilters(folder);
      } else {
        _favoritesOnly = favorites;
        _folder = null;
        _collection = collection;
      }
    });
  }

  void _resetFolderFilters(String folder) {
    _folder = folder;
    _favoritesOnly = false;
    _collection = null;
    _family = null;
    _range = null;
    _template = _lora = _date = _model = _source = '';
    _selected = null;
    _selection.clear();
    _search.clear();
  }

  List<Widget> _sourceEntries(List<ComfyUIWork> works) {
    final l10n = context.l10n;
    Widget heading(String label, String tooltip, VoidCallback action) =>
        GallerySidebarSectionHeader(
          label: label,
          addTooltip: tooltip,
          onAdd: action,
        );
    Widget item(
      String title,
      int count,
      IconData icon,
      bool active,
      VoidCallback tap, {
      Widget? trailing,
      bool nested = false,
      bool hasChildren = false,
      bool expanded = false,
      VoidCallback? onExpand,
    }) => GalleryCategoryItem(
      icon: icon,
      label: title,
      count: count,
      isSelected: active && widget.routeFilter == null,
      depth: nested ? 1 : 0,
      hasChildren: hasChildren,
      isExpanded: expanded,
      onExpand: onExpand,
      onTap: tap,
      trailing: trailing,
    );
    return [
      heading(
        l10n.wbGalleryCollections,
        l10n.wbGalleryNewCollection,
        () => _assignCollection(const {}),
      ),
      for (final entry in widget.folders.collections.entries)
        item(
          entry.key,
          works.where((work) => entry.value.contains(work.id)).length,
          Icons.folder_special_outlined,
          _collection == entry.key,
          () => _scopeTo(collection: entry.key),
        ),
      heading(l10n.wbGalleryFolders, l10n.wbAddGalleryFolder, widget.addFolder),
      for (final root in widget.folders.roots) ...[
        item(
          p.basename(root).isEmpty ? root : p.basename(root),
          works
              .where(
                (work) => comfyUIFolderContains(root, work.record.outputPath),
              )
              .length,
          Icons.folder_open_outlined,
          _folder == root,
          () {
            setState(() {
              if (!_expandedFolders.add(root)) _expandedFolders.remove(root);
            });
            _scopeTo(folder: root);
          },
          hasChildren: _subfolders(root, works).isNotEmpty,
          expanded: _expandedFolders.contains(root),
          onExpand: () => setState(() {
            if (!_expandedFolders.add(root)) _expandedFolders.remove(root);
          }),
          trailing: _compactIconButton(
            tooltip: l10n.wbRemoveGalleryFolder,
            icon: const Icon(Icons.remove_circle_outline, size: 15),
            onPressed: () {
              if (_folder == root ||
                  (_folder != null && comfyUIFolderContains(root, _folder))) {
                _scopeTo();
              }
              widget.removeFolder(root);
            },
          ),
        ),
        if (_expandedFolders.contains(root))
          for (final child in _subfolders(root, works))
            item(
              p.basename(child),
              works
                  .where(
                    (work) =>
                        comfyUIFolderContains(child, work.record.outputPath),
                  )
                  .length,
              Icons.folder_outlined,
              _folder == child,
              () => _scopeTo(folder: child),

              nested: true,
            ),
      ],
    ];
  }

  List<String> _subfolders(String root, List<ComfyUIWork> works) {
    final folders = <String>{};
    for (final work in works) {
      final path = work.record.outputPath;
      if (!comfyUIFolderContains(root, path)) continue;
      final parts = p.split(p.relative(path!, from: root));
      if (parts.length > 1) folders.add(p.join(root, parts.first));
    }
    return folders.toList()..sort();
  }

  Widget _compactSources(List<ComfyUIWork> works) => MenuAnchor(
    menuChildren: [
      MenuItemButton(
        onPressed: widget.addFolder,
        child: Text(context.l10n.wbAddGalleryFolder),
      ),
      SizedBox(
        width: 180,
        height: min(
          330.0,
          100.0 +
              48 *
                  (widget.folders.roots.length +
                      widget.folders.collections.length),
        ),
        child: ListView(children: _sourceEntries(works)),
      ),
      MenuItemButton(
        onPressed: widget.scanning ? null : widget.refreshFolders,
        child: Text(context.l10n.wbGalleryRefresh),
      ),
    ],
    builder: (_, controller, _) => TextButton.icon(
      onPressed: () =>
          controller.isOpen ? controller.close() : controller.open(),
      icon: const Icon(Icons.folder_outlined, size: 16),
      label: Text(context.l10n.wbGalleryFolders),
    ),
  );

  Widget _indexStatus() {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      child: Row(
        children: [
          if (widget.scanning)
            const Padding(
              padding: EdgeInsets.only(right: 5),
              child: SizedBox.square(
                dimension: 12,
                child: CircularProgressIndicator(strokeWidth: 1.5),
              ),
            ),
          Expanded(
            child: Text(
              widget.scanning
                  ? l10n.wbGalleryIndexing
                  : widget.inaccessible > 0
                  ? l10n.wbGalleryFolderError
                  : l10n.wbGalleryIndexed,
              maxLines: 2,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
          _compactIconButton(
            tooltip: l10n.wbGalleryRefresh,
            icon: const Icon(Icons.refresh, size: 16),
            onPressed: widget.scanning ? null : widget.refreshFolders,
          ),
        ],
      ),
    );
  }

  VoidCallback? _shareWorkLoras(ComfyUIWork work) {
    if (work.detailedLoras.isEmpty) return null;
    return () => unawaited(_showComboShareDialog(
      context,
      ComfyUILoraCombo(id: work.id, name: '图片 LoRA 组合', loras: work.detailedLoras),
      widget.fingerprints,
    ));
  }

  Future<void> _saveWorkLoraCombo(ComfyUIWork work) async {
    final loras = work.detailedLoras;
    if (loras.isEmpty) return;
    final l10n = context.l10n;
    final defaultName = loras
        .take(2)
        .map((lora) => p.basenameWithoutExtension(lora.name))
        .join(' + ');
    final controller = TextEditingController(text: defaultName);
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
    await widget.onSaveLoraCombo(name, loras);
  }

  Future<void> _assignCollection(Set<String> ids, {bool toggle = false}) async {
    final l10n = context.l10n;
    if (ids.isNotEmpty && widget.folders.collections.isNotEmpty) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(l10n.wbGalleryCollections),
          children: [
            for (final entry in widget.folders.collections.entries)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, entry.key),
                child: Row(
                  children: [
                    Icon(
                      ids.every(entry.value.contains)
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      size: 17,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(entry.key, overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, ''),
              child: Text(l10n.wbGalleryNewCollection),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      if (choice.isNotEmpty) {
        final remove =
            toggle &&
            ids.length == 1 &&
            widget.folders.collections[choice]?.contains(ids.single) == true;
        widget.setCollection(
          choice,
          remove ? const {} : ids,
          remove: remove ? ids : const {},
        );
        return;
      }
    }
    var name = '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.wbGalleryNewCollection),
        content: TextField(
          autofocus: true,
          onChanged: (value) => name = value,
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, name.trim()),
            child: Text(l10n.common_save),
          ),
        ],
      ),
    );
    if (mounted && result != null && result.isNotEmpty) {
      widget.setCollection(result, ids);
    }
  }

  List<Widget> _scope(int total, int favorites, {bool sidebar = false}) {
    final l10n = context.l10n;
    Widget button(
      String id,
      bool selected,
      String label,
      IconData icon,
      int count,
      VoidCallback onTap,
    ) => sidebar
        ? GalleryCategoryItem(
            key: ValueKey('workbench-gallery-$id'),
            icon: icon,
            label: label,
            count: count,
            isSelected: selected,
            showChevronSlot: false,
            onTap: onTap,
          )
        : TextButton.icon(
            key: ValueKey('workbench-gallery-$id'),
            style: TextButton.styleFrom(
              alignment: AlignmentDirectional.centerStart,
              backgroundColor: selected
                  ? Theme.of(context).colorScheme.primaryContainer
                  : null,
              minimumSize: const Size(142, 35),
            ),
            onPressed: onTap,
            icon: Icon(icon, size: 17),
            label: Text('$label · ${StatsFormat.count(count)}'),
          );
    void select(bool favorites) {
      _scopeTo(favorites: favorites);
    }

    final route = widget.routeFilter;
    return [
      button(
        'all',
        route == null &&
            !_favoritesOnly &&
            _folder == null &&
            _collection == null,
        l10n.wbAllWorks,
        Icons.collections_outlined,
        total,
        () => select(false),
      ),
      button(
        'favorites',
        route == null && _favoritesOnly,
        l10n.wbGalleryFavorites,
        Icons.star_border,
        favorites,
        () => select(!_favoritesOnly || route != null),
      ),
    ];
  }

  Widget _filter(
    String id,
    String label,
    String value,
    Map<String, String> options,
    ValueChanged<String> update,
  ) {
    final entries = {'': context.l10n.wbGalleryAll, ...options};
    final current = entries[value] ?? context.l10n.wbGalleryAll;
    return PopupMenuButton<String>(
      key: ValueKey('workbench-gallery-$id'),
      tooltip: '$label：$current',
      color: WorkbenchTokens.card,
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: WorkbenchTokens.border),
      ),
      onSelected: (next) => setState(() => update(next)),
      itemBuilder: (_) => [
        for (final entry in entries.entries)
          PopupMenuItem<String>(
            value: entry.key,
            height: 32,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    entry.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: UiText.sans(
                      12,
                      weight: entry.key == value
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: entry.key == value
                          ? WorkbenchTokens.accent
                          : WorkbenchTokens.ink,
                    ),
                  ),
                ),
                if (entry.key == value)
                  const Icon(
                    Icons.check,
                    size: 14,
                    color: WorkbenchTokens.accent,
                  ),
              ],
            ),
          ),
      ],
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: value.isNotEmpty
              ? const Color(0xFFEFF6FF)
              : WorkbenchTokens.card,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: value.isNotEmpty
                ? const Color(0xFFBFDBFE)
                : WorkbenchTokens.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            Text(
              label,
              style: UiText.sans(11.5, color: WorkbenchTokens.faint),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 96),
              child: Text(
                current,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: UiText.sans(
                  12,
                  weight: value.isNotEmpty ? FontWeight.w600 : FontWeight.w500,
                  color: value.isNotEmpty
                      ? WorkbenchTokens.accent
                      : WorkbenchTokens.ink,
                ),
              ),
            ),
            const Icon(
              Icons.keyboard_arrow_down,
              size: 14,
              color: WorkbenchTokens.muted,
            ),
          ],
        ),
      ),
    );
  }

  String _routeLabel(ComfyUIWorkFilter route) {
    final l10n = context.l10n;
    final dates = MaterialLocalizations.of(context);
    if (route.task != null) return l10n.wbAgentLocatedResult;
    if (route.promptBlockName != null) {
      return '积木：${route.promptBlockName}';
    }
    if (route.loraComboName != null) {
      return 'LoRA 组合：${route.loraComboName}';
    }
    if (route.family case final family?) return family.label;
    if (route.model case final model?) return _workModelLabel(l10n, model);
    if (route.resolution case final size?) return _workResolutionLabel(size);
    if (route.source case final source?) return _workSourceLabel(l10n, source);
    if (route.favorites) return l10n.wbGalleryFavorites;
    if (route.start case final start?) {
      final first = dates.formatMediumDate(start);
      final end = route.end;
      if (end == null) return first;
      final last = ComfyUIWorkStatistics.adjacentDay(end, -1);
      return last == start ? first : '$first – ${dates.formatMediumDate(last)}';
    }
    return l10n.wbAllWorks;
  }

  Widget _tile(
    ComfyUIWork work,
    bool sideDetails, {
    int decodeWidth = 280,
  }) {
    final l10n = context.l10n;
    final record = work.record;
    final colors = Theme.of(context).colorScheme;
    final id = work.id;
    final active = _selected == id || _selection.contains(id);
    void select() {
      if (_multi) {
        setState(() {
          if (!_selection.add(id)) _selection.remove(id);
        });
        return;
      }
      setState(() => _selected = id);
      if (!sideDetails) {
        unawaited(
          showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (context) => FractionallySizedBox(
              heightFactor: .8,
              child: _details(work, close: () => Navigator.pop(context)),
            ),
          ),
        );
      }
    }

    return Material(
      key: ValueKey('workbench-gallery-$id'),
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: active ? colors.primary : colors.outlineVariant,
          width: active ? 2 : .5,
        ),
        borderRadius: BorderRadius.circular(6),
      ),
      clipBehavior: Clip.antiAlias,
      child: _GalleryHoverActions(
        image: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): () =>
                _viewImage(work),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onSecondaryTapDown: record.outputPath == null
                ? null
                : (details) => unawaited(
                    showWorkbenchImageContextMenu(
                      context,
                      globalPosition: details.globalPosition,
                      filePath: record.outputPath,
                      onShareLoras: _shareWorkLoras(work),
                      comparison: widget.comparisonForRecord(record),
                      promptText: record.parameters.effectivePositive,
                      onSendToObfuscation: () =>
                          widget.onSendToObfuscation(record),
                      botSubmenu: widget.botSubmenuForRecord?.call(record),
                      onImportMetadata: widget.canRestore(record)
                          ? () => widget.onRestore(record)
                          : null,
                      onPlaceOnCanvas: () => widget.onPreview(record),
                    ),
                  ),
            child: InkWell(
              key: ValueKey('workbench-gallery-select-$id'),
              onTap: select,
              onDoubleTap: () => _viewImage(work),
              child: _GalleryWorkThumbnail(
                record: record,
                thumbCache: widget.thumbCache,
                decodeWidth: decodeWidth,
                fastScrolling: _fastScrolling,
                knownMissing: _isMissing(work),
                fit: _view == GalleryViewMode.grid
                    ? BoxFit.cover
                    : BoxFit.contain,
              ),
            ),
          ),
        ),
        selected: _multi ? _selection.contains(id) : null,
        actionsBuilder: (_) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if ((widget.routeFilter != null ? widget.previewPickTarget : null)
                case final pick?
                when record.outputPath != null &&
                    record.outputPath!.trim().isNotEmpty)
              _quickAction(
                'pick-preview-$id',
                '设为预览图',
                Icons.add_photo_alternate_outlined,
                () => unawaited(pick.onPick(record.outputPath!.trim())),
              ),
            _favorite(work),
            _quickAction(
              'collect-$id',
              l10n.wbGalleryCollections,
              Icons.folder_copy_outlined,
              () => _assignCollection({id}, toggle: true),
            ),
            _quickAction(
              'restore-$id',
              l10n.wbRestore,
              Icons.history,
              widget.canRestore(record)
                  ? () => widget.onRestore(record)
                  : null,
            ),
            if (!work.isExternal)
              _quickAction(
                'workspace-$id',
                l10n.wbOpenInWorkspace,
                Icons.open_in_new,
                () => widget.onPreview(record),
              ),
          ],
        ),
      ),
    );
  }

  Widget _favorite(ComfyUIWork work, {bool details = false}) {
    final l10n = context.l10n;
    final favorite = widget.favorites.contains(work.id);
    return IconButton(
      key: ValueKey(
        'workbench-gallery-${details ? 'details-' : ''}favorite-${work.id}',
      ),
      tooltip: favorite ? l10n.wbGalleryUnfavorite : l10n.wbGalleryFavorite,
      isSelected: favorite,
      selectedIcon: const Icon(Icons.star),
      icon: const Icon(Icons.star_border),
      iconSize: 16,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(28),
        fixedSize: const Size.square(28),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: () => widget.onFavorite(work.id),
    );
  }

  Widget _quickAction(
    String id,
    String label,
    IconData icon,
    VoidCallback? action,
  ) => _compactIconButton(
    key: ValueKey('workbench-gallery-$id'),
    tooltip: label,
    onPressed: action,
    icon: Icon(icon, size: 16),
  );

  bool _isMissing(ComfyUIWork work) =>
      widget.works.filesInspected && work.file == null;

  String _templateLabel(AppLocalizations l10n, ComfyUIWork work) {
    final record = work.record;
    final name =
        record.parameters.importedWorkflow?.name ??
        (record.templateId == ComfyUITextToImage.template.id
            ? l10n.wbCheckpoint
            : record.templateId == ComfyUITextToImage.animaTemplate.id
            ? l10n.wbDiffusionModels
            : record.templateId);
    return '$name · v${record.templateVersion}';
  }

  Widget _details(ComfyUIWork? work, {VoidCallback? close}) {
    final l10n = context.l10n;
    final dates = MaterialLocalizations.of(context);
    final theme = Theme.of(context);
    final record = work?.record;
    final params = record?.parameters;
    final canRestore = record != null && widget.canRestore(record);
    Widget facts(String label, String value) =>
        GalleryInfoTable(rows: [(label, value, false)]);
    Widget prompt(String label, String text) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: WorkbenchCard(
        radius: 10,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 7, 6, 7),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: UiText.sans(
                        12,
                        weight: FontWeight.w600,
                        color: WorkbenchTokens.ink,
                      ),
                    ),
                  ),
                  _compactIconButton(
                    tooltip: l10n.common_copy,
                    icon: const Icon(
                      Icons.copy_outlined,
                      size: 14,
                      color: WorkbenchTokens.muted,
                    ),
                    onPressed: () =>
                        unawaited(Clipboard.setData(ClipboardData(text: text))),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: WorkbenchTokens.rowDivider),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: SelectableText(
                text,
                style: UiText.sans(
                  12.5,
                  color: WorkbenchTokens.ink,
                  height: 1.55,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    String loraLabel(String name) {
      final lora =
          work?.detailedLoras.where((lora) => lora.name == name).firstOrNull ??
          params?.loras.where((lora) => lora.name == name).firstOrNull;
      return lora == null
          ? p.basename(name)
          : '${p.basename(name)} · ${StatsFormat.trim(lora.modelStrength)}';
    }

    final sampling = <(String, String)>[
      if (work != null && params != null) ...[
        if (work.hasParameter('seed')) (l10n.wbFixedSeed, '${params.seed}'),
        if (work.hasParameter('sampler'))
          (l10n.generation_sampler, StatsFormat.sampler(params.sampler)),
        if (work.hasParameter('steps')) (l10n.wbSteps, '${params.steps}'),
        if (work.hasParameter('cfg'))
          (l10n.wbCfg, StatsFormat.trim(params.cfg)),
        if (work.hasParameter('scheduler'))
          (l10n.wbScheduler, params.scheduler),
      ],
    ];
    return Column(
      key: const ValueKey('workbench-gallery-details'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PanelHeader(
          icon: Icons.info_outline,
          label: l10n.wbGalleryDetails,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (work != null) ...[
                _favorite(work, details: true),
                _compactIconButton(
                  tooltip: l10n.wbGalleryCollections,
                  icon: const Icon(Icons.folder_copy_outlined, size: 17),
                  onPressed: () => _assignCollection({work.id}, toggle: true),
                ),
              ],
              if (close != null)
                _compactIconButton(
                  tooltip: l10n.common_close,
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: close,
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        if (work == null || record == null || params == null)
          Expanded(
            child: _EmptyImages(
              icon: Icons.photo_outlined,
              label: l10n.wbSelectWork,
            ),
          )
        else ...[
          Expanded(
            child: ListView(
              key: ValueKey('workbench-gallery-details-${work.id}'),
              padding: const EdgeInsets.all(13),
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    height: 196,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onSecondaryTapDown: record.outputPath == null
                          ? null
                          : (details) => unawaited(
                              showWorkbenchImageContextMenu(
                                context,
                                globalPosition: details.globalPosition,
                                filePath: record.outputPath,
                                onShareLoras: _shareWorkLoras(work),
                                comparison: widget.comparisonForRecord(
                                  record, beforeOpen: close,
                                ),
                                promptText: record.parameters.effectivePositive,
                                onSendToObfuscation: () =>
                                    widget.onSendToObfuscation(record),
                                botSubmenu: widget.botSubmenuForRecord?.call(
                                  record,
                                ),
                                onImportMetadata: canRestore
                                    ? () {
                                        close?.call();
                                        widget.onRestore(record);
                                      }
                                    : null,
                                onPlaceOnCanvas: () {
                                  close?.call();
                                  widget.onPreview(record);
                                },
                              ),
                            ),
                      child: InkWell(
                        onTap: () => _viewImage(work),
                        child: ColoredBox(
                          color: const Color(0xffedefF2),
                          child: _workbenchResultImage(
                            context,
                            record,
                            cacheWidth: 640,
                            knownMissing: _isMissing(work),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 11),
                if (record.outputPath case final path?) ...[
                  Text(
                    p.basename(path),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  if (work.isExternal)
                    Tooltip(
                      message: p.dirname(path),
                      child: Text(
                        p.dirname(path),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 8),
                if (work.family.label.isNotEmpty)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: WorkbenchTokens.controlBg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: WorkbenchTokens.border),
                      ),
                      child: Text(
                        work.family.label,
                        style: UiText.sans(
                          11.5,
                          weight: FontWeight.w500,
                          color: WorkbenchTokens.ink,
                        ),
                      ),
                    ),
                  ),
                if (work.resolution case final size?)
                  facts(l10n.stats_aspectTitle, _workResolutionLabel(size)),
                if (work.file case final file?)
                  facts(
                    l10n.wbGalleryFileSize,
                    file.bytes < 1024 * 1024
                        ? '${StatsFormat.trim(file.bytes / 1024)} KB'
                        : StatsFormat.bytesText(file.bytes),
                  ),
                if ((work.file?.modifiedAt?.toLocal() ?? work.localTime)
                    case final time?)
                  facts(
                    work.isExternal
                        ? l10n.wbGalleryModified
                        : l10n.wbGalleryDate,
                    '${dates.formatMediumDate(work.isExternal ? time : work.day)} · ${StatsFormat.time(time)}',
                  ),
                if (work.isExternal &&
                    work.file?.modifiedAt != null &&
                    !DateUtils.isSameDay(
                      work.day,
                      work.file!.modifiedAt!.toLocal(),
                    ))
                  facts(l10n.wbGalleryDate, dates.formatMediumDate(work.day)),
                facts(l10n.generation_model, _workModelLabel(l10n, work.model)),
                if (!work.isExternal)
                  facts(l10n.wbTemplate, _templateLabel(l10n, work)),
                facts(
                  l10n.wbWorkSource,
                  record.detail?.isNotEmpty == true && work.isExternal
                      ? record.detail!
                      : _workSourceLabel(l10n, record.source),
                ),
                if (record.historyDateEstimated)
                  Text(l10n.wbArchivedDate, style: theme.textTheme.bodySmall),
                if (!canRestore && !work.isExternal)
                  Text(
                    l10n.wbRestoreSnapshotUnavailable,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                if (!work.isExternal && widget.missingModels(work).isNotEmpty)
                  facts(
                    l10n.wbMissingWorkModels,
                    widget.missingModels(work).join('\n'),
                  ),
                if (sampling.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(l10n.wbParameters, style: theme.textTheme.labelLarge),
                  const SizedBox(height: 6),
                  GalleryParameterGrid(
                    items: [
                      for (final (label, value) in sampling)
                        (
                          label,
                          value,
                          () => unawaited(
                            Clipboard.setData(ClipboardData(text: value)),
                          ),
                        ),
                    ],
                    style: const TextStyle(
                      fontFamily: 'Geist Mono',
                      fontSize: 12,
                    ),
                  ),
                ],
                if (work.loras.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.wbLora,
                          style: theme.textTheme.labelLarge,
                        ),
                      ),
                      _compactIconButton(
                        key: const ValueKey('workbench-gallery-share-lora-combo'),
                        tooltip: '分享 LoRA 组合',
                        icon: const Icon(Icons.share_outlined, size: 16),
                        onPressed: _shareWorkLoras(work)!,
                      ),
                      _compactIconButton(
                        key: const ValueKey(
                          'workbench-gallery-save-lora-combo',
                        ),
                        tooltip: l10n.wbSaveLoraCombo,
                        icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                        onPressed: () => unawaited(_saveWorkLoraCombo(work)),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final name in work.loras)
                        Tooltip(
                          message: name,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: WorkbenchTokens.controlBg,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: WorkbenchTokens.border),
                            ),
                            child: Text(
                              loraLabel(name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: UiText.sans(
                                11.5,
                                color: WorkbenchTokens.ink,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (params.effectivePositive.isNotEmpty)
                  prompt(l10n.wbPositive, params.effectivePositive),
                if (params.negative.isNotEmpty)
                  prompt(l10n.wbNegative, params.negative),
                if (work.isExternal &&
                    sampling.isEmpty &&
                    params.positive.isEmpty &&
                    work.model.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      l10n.wbGalleryNoMetadata,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 6,
              children: [
                if ((widget.routeFilter != null ? widget.previewPickTarget : null)
                    case final pick?
                    when record.outputPath != null &&
                        record.outputPath!.trim().isNotEmpty)
                  OutlinedButton.icon(
                    key: ValueKey('workbench-gallery-details-pick-preview-${work.id}'),
                    onPressed: () =>
                        unawaited(pick.onPick(record.outputPath!.trim())),
                    icon: const Icon(
                      Icons.add_photo_alternate_outlined,
                      size: 15,
                    ),
                    label: const Text('设为预览图'),
                  ),
                if (work.isExternal)
                  TextButton.icon(
                    onPressed: () => _viewImage(work),
                    icon: const Icon(Icons.open_in_full, size: 15),
                    label: Text(l10n.wbAgentOpenImage),
                  )
                else
                  TextButton.icon(
                    onPressed: () {
                      close?.call();
                      widget.onPreview(record);
                    },
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: Text(l10n.wbOpenInWorkspace),
                  ),
                FilledButton(
                  key: const ValueKey('workbench-gallery-details-restore'),
                  onPressed: canRestore
                      ? () {
                          close?.call();
                          widget.onRestore(record);
                        }
                      : null,
                  child: Text(l10n.wbRestore),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  void _viewImage(ComfyUIWork work) {
    final path = work.record.outputPath;
    final params = work.record.parameters;
    final initialAspect = params.width > 0 && params.height > 0
        ? params.width / params.height
        : 1.0;
    unawaited(
      showDialog<void>(
        context: context,
        barrierColor: const Color(0xAD111827),
        builder: (dialogContext) => _BoundedAspectLightbox(
          key: const ValueKey('workbench-gallery-image-viewer'),
          initialAspect: initialAspect,
          filePath: path,
          onSecondaryTapDown: path == null
              ? null
              : (details) => unawaited(
                  showWorkbenchImageContextMenu(
                    dialogContext,
                    globalPosition: details.globalPosition,
                    filePath: path,
                    onShareLoras: _shareWorkLoras(work),
                    comparison: widget.comparisonForRecord(
                      work.record, beforeOpen: () => Navigator.pop(dialogContext),
                    ),
                    promptText: params.effectivePositive,
                    onSendToObfuscation: () {
                      Navigator.pop(dialogContext);
                      widget.onSendToObfuscation(work.record);
                    },
                    botSubmenu: widget.botSubmenuForRecord?.call(work.record),
                    onImportMetadata: widget.canRestore(work.record)
                        ? () {
                            Navigator.pop(dialogContext);
                            widget.onRestore(work.record);
                          }
                        : null,
                    onPlaceOnCanvas: () {
                      Navigator.pop(dialogContext);
                      widget.onPreview(work.record);
                    },
                  ),
                ),
          child: _workbenchResultImage(
            dialogContext,
            work.record,
            knownMissing: _isMissing(work),
          ),
        ),
      ),
    );
  }

  void _ensureFacetCache(
    List<ComfyUIWork> all,
    AppLocalizations l10n,
    MaterialLocalizations dates,
  ) {
    if (identical(_facetWorks, all) && _facetLocale == l10n.localeName) return;
    final days = <String, DateTime>{};
    final dateLabels = <String, String>{};
    final modelLabels = <String, String>{};
    final templateLabels = <String, String>{};
    final sourceLabels = <String, String>{};
    final loraLabels = <String, String>{};
    for (final work in all) {
      final dayKey = work.dayKey;
      if (!days.containsKey(dayKey)) {
        days[dayKey] = work.day;
        dateLabels[dayKey] = dates.formatMediumDate(work.day);
      }
      final modelKey = work.model.isEmpty ? _unknownWorkbenchModel : work.model;
      modelLabels.putIfAbsent(
        modelKey,
        () => _workModelLabel(l10n, work.model),
      );
      if (!work.isExternal) {
        templateLabels.putIfAbsent(
          work.template,
          () => _templateLabel(l10n, work),
        );
      }
      final source = work.record.source;
      sourceLabels.putIfAbsent(
        source.name,
        () => _workSourceLabel(l10n, source),
      );
      for (final lora in work.loras) {
        loraLabels.putIfAbsent(lora, () => lora);
      }
    }
    _facetWorks = all;
    _facetLocale = l10n.localeName;
    _cachedDays = days;
    _cachedDateLabels = dateLabels;
    _cachedModelLabels = modelLabels;
    _cachedTemplateLabels = templateLabels;
    _cachedSourceLabels = sourceLabels;
    _cachedLoraLabels = loraLabels;
  }

  int _resolveFavoritesCount(List<ComfyUIWork> all) {
    if (identical(_favCountWorks, all) &&
        setEquals(_favCountFavorites, widget.favorites)) {
      return _cachedFavoritesCount;
    }
    var count = 0;
    for (final work in all) {
      if (widget.favorites.contains(work.id)) count++;
    }
    _favCountWorks = all;
    _favCountFavorites = Set.of(widget.favorites);
    _cachedFavoritesCount = count;
    return count;
  }

  List<ComfyUIWork> _resolveMatches(ComfyUIWorkFilter query) {
    if (identical(_matchesWorks, widget.works.items) &&
        setEquals(_matchesFavorites, widget.favorites) &&
        identical(_matchesFingerprints, widget.loraFingerprints) &&
        _sameWorkFilter(_matchesQuery, query) &&
        _matchesOrder == _order) {
      return _cachedMatches;
    }
    final next = widget.works
        .matching(
          query,
          widget.favorites,
          loraFingerprints: widget.loraFingerprints,
        )
        .toList();
    if (_order == _GalleryOrder.oldest) {
      next.sort(
        (a, b) => (a.localTime?.millisecondsSinceEpoch ?? 0).compareTo(
          b.localTime?.millisecondsSinceEpoch ?? 0,
        ),
      );
    }
    _matchesWorks = widget.works.items;
    _matchesFavorites = Set.of(widget.favorites);
    _matchesFingerprints = widget.loraFingerprints;
    _matchesQuery = query;
    _matchesOrder = _order;
    _cachedMatches = next;
    return next;
  }

  static bool _sameWorkFilter(ComfyUIWorkFilter? a, ComfyUIWorkFilter? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    return a.task == b.task &&
        a.model == b.model &&
        a.family == b.family &&
        a.folder == b.folder &&
        setEquals(a.ids, b.ids) &&
        a.template == b.template &&
        a.lora == b.lora &&
        a.loraComboId == b.loraComboId &&
        a.loraComboName == b.loraComboName &&
        listEquals(a.loraComboLoras, b.loraComboLoras) &&
        a.loraComboExactMatch == b.loraComboExactMatch &&
        a.promptBlockId == b.promptBlockId &&
        a.promptBlockName == b.promptBlockName &&
        a.promptBlockText == b.promptBlockText &&
        a.promptBlockIsNegative == b.promptBlockIsNegative &&
        a.source == b.source &&
        a.start == b.start &&
        a.end == b.end &&
        a.resolution == b.resolution &&
        a.favorites == b.favorites &&
        a.query == b.query;
  }
}

class _BoundedAspectLightbox extends StatefulWidget {
  const _BoundedAspectLightbox({
    super.key,
    required this.initialAspect,
    required this.filePath,
    required this.child,
    this.onSecondaryTapDown,
  });

  final double initialAspect;
  final String? filePath;
  final Widget child;
  final GestureTapDownCallback? onSecondaryTapDown;

  @override
  State<_BoundedAspectLightbox> createState() => _BoundedAspectLightboxState();
}

class _BoundedAspectLightboxState extends State<_BoundedAspectLightbox> {
  late double _aspect = widget.initialAspect > 0 ? widget.initialAspect : 1.0;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  @override
  void initState() {
    super.initState();
    final path = widget.filePath;
    if (path != null && path.isNotEmpty) {
      final provider = FileImage(File(path));
      final stream = provider.resolve(const ImageConfiguration());
      _stream = stream;
      _listener = ImageStreamListener((info, _) {
        if (!mounted || info.image.height <= 0) return;
        final resolved = info.image.width / info.image.height;
        if ((resolved - _aspect).abs() > 0.01) {
          setState(() => _aspect = resolved);
        }
      }, onError: (_, _) {});
      stream.addListener(_listener!);
    }
  }

  @override
  void dispose() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final maxW = (screen.width * 0.78).clamp(240.0, 1200.0);
    final maxH = (screen.height * 0.82).clamp(240.0, 960.0);
    final double frameW;
    final double frameH;
    if (maxW / maxH > _aspect) {
      frameH = maxH;
      frameW = (maxH * _aspect).clamp(200.0, maxW);
    } else {
      frameW = maxW;
      frameH = (maxW / _aspect).clamp(200.0, maxH);
    }
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: Center(
        child: Container(
          width: frameW,
          height: frameH,
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x55000000),
                blurRadius: 28,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onSecondaryTapDown: widget.onSecondaryTapDown,
                  child: InteractiveViewer(
                    clipBehavior: Clip.hardEdge,
                    minScale: 1,
                    maxScale: 8,
                    boundaryMargin: EdgeInsets.zero,
                    child: SizedBox(
                      width: frameW,
                      height: frameH,
                      child: widget.child,
                    ),
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Material(
                    color: const Color(0x88111827),
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => Navigator.pop(context),
                      child: const SizedBox(
                        width: 30,
                        height: 30,
                        child: Icon(
                          Icons.close,
                          size: 16,
                          color: Colors.white,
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

class _GalleryWorkThumbnail extends StatefulWidget {
  const _GalleryWorkThumbnail({
    required this.record,
    required this.thumbCache,
    required this.decodeWidth,
    required this.fastScrolling,
    required this.knownMissing,
    required this.fit,
  });

  final ComfyUIGenerationRecord record;
  final ComfyUIGalleryThumbCache? thumbCache;
  final int decodeWidth;
  final ValueListenable<bool> fastScrolling;
  final bool knownMissing;
  final BoxFit fit;

  @override
  State<_GalleryWorkThumbnail> createState() => _GalleryWorkThumbnailState();
}

class _GalleryWorkThumbnailState extends State<_GalleryWorkThumbnail> {
  String? _resolvedPath;
  bool _loading = false;
  bool _loadFailed = false;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    widget.fastScrolling.addListener(_onFastScrollingChanged);
    _scheduleLoad();
  }

  @override
  void didUpdateWidget(covariant _GalleryWorkThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.fastScrolling, widget.fastScrolling)) {
      oldWidget.fastScrolling.removeListener(_onFastScrollingChanged);
      widget.fastScrolling.addListener(_onFastScrollingChanged);
    }
    if (oldWidget.record.outputPath != widget.record.outputPath ||
        oldWidget.knownMissing != widget.knownMissing ||
        oldWidget.thumbCache != widget.thumbCache) {
      _loadToken++;
      _resolvedPath = null;
      _loadFailed = false;
      _loading = false;
      _scheduleLoad();
    }
  }

  @override
  void dispose() {
    _loadToken++;
    widget.fastScrolling.removeListener(_onFastScrollingChanged);
    super.dispose();
  }

  void _onFastScrollingChanged() {
    if (!widget.fastScrolling.value &&
        _resolvedPath == null &&
        !_loadFailed &&
        !_loading) {
      _scheduleLoad();
    }
  }

  void _scheduleLoad() {
    if (_loading || _loadFailed || widget.knownMissing) return;
    final cache = widget.thumbCache;
    final path = widget.record.outputPath;
    if (cache == null || !cache.enabled || path == null || path.isEmpty) return;
    final hit = cache.fastCachedPath(path);
    if (hit != null) {
      _resolvedPath = hit;
      return;
    }
    if (widget.fastScrolling.value) return;
    final token = ++_loadToken;
    _loading = true;
    unawaited(_load(cache, path, token));
  }

  Future<void> _load(
    ComfyUIGalleryThumbCache cache,
    String path,
    int token,
  ) async {
    try {
      final result = await cache.resolve(
        path,
        maxDimension: widget.decodeWidth.clamp(240, 360),
        isStillActive: () =>
            mounted &&
            token == _loadToken &&
            widget.record.outputPath == path &&
            !widget.fastScrolling.value,
      );
      if (!mounted || token != _loadToken || widget.record.outputPath != path) {
        return;
      }
      if (result != null) {
        setState(() => _resolvedPath = result);
      } else if (!widget.fastScrolling.value) {
        setState(() => _loadFailed = true);
      }
    } finally {
      if (token == _loadToken) {
        _loading = false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.record.outputPath;
    if (widget.knownMissing || path == null || path.isEmpty) {
      return ColoredBox(
        color: _workbenchCanvasColor,
        child: _workbenchResultImage(
          context,
          widget.record,
          cacheWidth: widget.decodeWidth,
          filterQuality: FilterQuality.low,
          knownMissing: widget.knownMissing,
          fit: widget.fit,
        ),
      );
    }

    final cache = widget.thumbCache;
    if (cache == null || !cache.enabled) {
      return ColoredBox(
        color: _workbenchCanvasColor,
        child: _workbenchResultImage(
          context,
          widget.record,
          cacheWidth: widget.decodeWidth,
          filterQuality: FilterQuality.low,
          knownMissing: widget.knownMissing,
          fit: widget.fit,
        ),
      );
    }

    final thumbPath = _resolvedPath ?? cache.fastCachedPath(path);
    if (thumbPath != null) {
      return ColoredBox(
        color: _workbenchCanvasColor,
        child: Image.file(
          File(thumbPath),
          fit: widget.fit,
          filterQuality: FilterQuality.low,
          errorBuilder: (context, error, stack) => _workbenchResultImage(
            context,
            widget.record,
            cacheWidth: widget.decodeWidth,
            filterQuality: FilterQuality.low,
            knownMissing: widget.knownMissing,
            fit: widget.fit,
          ),
        ),
      );
    }

    if (_loadFailed && !widget.fastScrolling.value) {
      return ColoredBox(
        color: _workbenchCanvasColor,
        child: _workbenchResultImage(
          context,
          widget.record,
          cacheWidth: widget.decodeWidth,
          filterQuality: FilterQuality.low,
          knownMissing: widget.knownMissing,
          fit: widget.fit,
        ),
      );
    }

    // Keep lightweight placeholder while scrolling or awaiting single native
    // thumbnail decode so multi-MB PNGs are never double-decoded.
    return const ColoredBox(color: _workbenchCanvasColor);
  }
}

class _GalleryHoverActions extends StatefulWidget {
  const _GalleryHoverActions({
    required this.image,
    required this.actionsBuilder,
    this.selected,
  });

  final Widget image;
  final WidgetBuilder actionsBuilder;
  final bool? selected;

  @override
  State<_GalleryHoverActions> createState() => _GalleryHoverActionsState();
}

class _GalleryHoverActionsState extends State<_GalleryHoverActions> {
  bool _hovered = false, _focused = false;

  @override
  Widget build(BuildContext context) {
    final show = _hovered || _focused;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Focus(
        canRequestFocus: false,
        onFocusChange: (focus) => setState(() => _focused = focus),
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.image,
            if (show)
              Positioned(
                left: 4,
                right: 4,
                bottom: 4,
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Material(
                    color: Theme.of(
                      context,
                    ).colorScheme.surface.withValues(alpha: .94),
                    elevation: 2,
                    borderRadius: BorderRadius.circular(7),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: widget.actionsBuilder(context),
                    ),
                  ),
                ),
              ),
            if (widget.selected case final selected?)
              Positioned(
                left: 5,
                top: 5,
                child: IgnorePointer(
                  child: Icon(
                    selected ? Icons.check_box : Icons.check_box_outline_blank,
                    color: selected
                        ? Theme.of(context).colorScheme.primary
                        : Colors.white,
                    shadows: const [Shadow(blurRadius: 4)],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
