part of 'comfyui_workbench.dart';

extension _WorkbenchWofGallery on _WorkbenchGalleryState {
  static bool _sameWorkOrder(List<ComfyUIWork> a, List<ComfyUIWork> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i]) && a[i].id != b[i].id) return false;
    }
    return true;
  }

  ({
    List<GalleryTimelineEntry> entries,
    GalleryTimelineLayout layout,
  }) _resolveTimelineLayout(
    List<ComfyUIWork> works,
    double width,
    double gutter,
  ) {
    final cached = _cachedLayout;
    if (cached != null &&
        _layoutView == _view &&
        _layoutGroup == _group &&
        _layoutWidth == width &&
        _layoutThumbnail == _thumbnail &&
        _layoutGutter == gutter &&
        _sameWorkOrder(_layoutWorks, works)) {
      return (entries: _layoutEntries, layout: cached);
    }
    final entries = [
      for (final work in works)
        GalleryTimelineEntry(
          path: work.record.outputPath ?? work.id,
          modifiedAt: work.day,
          width: work.resolution?.width,
          height: work.resolution?.height,
          size: work.file?.bytes,
        ),
    ];
    final layout = computeGalleryTimelineLayout(
      entries: entries,
      viewMode: _view,
      groupMode: _group,
      width: width,
      tileSize: _thumbnail,
      rightPadding: gutter,
    );
    _layoutWorks = works;
    _layoutEntries = entries;
    _layoutView = _view;
    _layoutGroup = _group;
    _layoutWidth = width;
    _layoutThumbnail = _thumbnail;
    _layoutGutter = gutter;
    _cachedLayout = layout;
    return (entries: entries, layout: layout);
  }

  void _setScrubberDragging(bool dragging) {
    _scrubberDragging = dragging;
    _scrollSettleTimer?.cancel();
    if (dragging) {
      _rapidScrollBurstCount = 0;
      _fastScrolling.value = true;
      return;
    }
    _scrollSettleTimer = Timer(const Duration(milliseconds: 120), () {
      _rapidScrollBurstCount = 0;
      if (mounted && !_scrubberDragging) {
        _fastScrolling.value = false;
      }
    });
  }

  bool _handleTimelineScrollNotification(
    ScrollNotification notification,
    double viewport,
  ) {
    if (_scrubberDragging) return false;
    if (notification is ScrollEndNotification) {
      _scrollSettleTimer?.cancel();
      _rapidScrollBurstCount = 0;
      _fastScrolling.value = false;
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      final nowUs = DateTime.now().microsecondsSinceEpoch;
      final offset = notification.metrics.pixels;
      final elapsedUs = nowUs - _lastScrollAtUs;
      final delta = (offset - _lastScrollOffset).abs();
      _lastScrollOffset = offset;
      _lastScrollAtUs = nowUs;
      final fastBurst = elapsedUs > 0 && elapsedUs < 80000 && delta > 85;
      if (fastBurst) {
        _rapidScrollBurstCount++;
        if (_rapidScrollBurstCount >= 2 || delta > viewport * 0.45) {
          _fastScrolling.value = true;
          _scrollSettleTimer?.cancel();
          _scrollSettleTimer = Timer(const Duration(milliseconds: 120), () {
            _rapidScrollBurstCount = 0;
            if (mounted && !_scrubberDragging) {
              _fastScrolling.value = false;
            }
          });
        }
      } else {
        _rapidScrollBurstCount = 0;
      }
    }
    return false;
  }

  Widget _timeline(List<ComfyUIWork> works, bool sideDetails) {
    final decodeWidth = (_thumbnail * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(160, 360);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final viewport = constraints.maxHeight;
        final showScrubber = width >= 340;
        final gutter = showScrubber ? galleryTimelineRightPadding : 12.0;
        final resolved = _resolveTimelineLayout(works, width, gutter);
        final entries = resolved.entries;
        final layout = resolved.layout;
        if (layout.isEmpty) return const SizedBox.shrink();
        Widget header(GalleryTimelineSection section, {bool sticky = false}) {
          final day = section.date!;
          final ids = _multi
              ? {for (var i = section.start; i < section.end; i++) works[i].id}
              : const <String>{};
          final selectedCount = ids.where(_selection.contains).length;
          return GalleryTimelineGroupHeader(
            key: ValueKey(
              sticky ? null : 'workbench-gallery-day-${comfyUIWorkDayKey(day)}',
            ),
            section: section,
            groupMode: _group,
            opaque: sticky,
            selectedCount: selectedCount,
            onToggle: _multi
                ? () => _selectTimelineGroup(ids, selectedCount)
                : null,
          );
        }

        return Stack(
          children: [
            Positioned.fill(
              child: NotificationListener<ScrollNotification>(
                onNotification: (n) =>
                    _handleTimelineScrollNotification(n, viewport),
                child: SingleChildScrollView(
                  key: const PageStorageKey('workbench-gallery-scroll'),
                  controller: _scroll,
                  child: SizedBox(
                    width: width,
                    height: layout.extent,
                    child: _BufferedTimelineViewport(
                      scroll: _scroll,
                      layout: layout,
                      viewport: viewport,
                      gutter: gutter,
                      groupMode: _group,
                      works: works,
                      headerBuilder: header,
                      tileBuilder: (i) => _tile(
                        works[i],
                        sideDetails,
                        decodeWidth: decodeWidth,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_group != GalleryGroupMode.none)
              Positioned(
                top: 0,
                left: galleryTimelineLeftPadding,
                right: gutter,
                height: layout.headerHeight,
                child: GalleryTimelineStickyHeader(
                  layout: layout,
                  scrollController: _scroll,
                  headerBuilder: (section) => header(section, sticky: true),
                ),
              ),
            if (showScrubber)
              Positioned(
                top: 0,
                right: 0,
                bottom: 0,
                width: gutter,
                child: GalleryTimelineScrubber(
                  layout: layout,
                  entries: entries,
                  groupMode: _group,
                  scrollController: _scroll,
                  onDraggingChanged: _setScrubberDragging,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _BufferedTimelineViewport extends StatefulWidget {
  const _BufferedTimelineViewport({
    required this.scroll,
    required this.layout,
    required this.viewport,
    required this.gutter,
    required this.groupMode,
    required this.works,
    required this.headerBuilder,
    required this.tileBuilder,
  });

  final ScrollController scroll;
  final GalleryTimelineLayout layout;
  final double viewport, gutter;
  final GalleryGroupMode groupMode;
  final List<ComfyUIWork> works;
  final Widget Function(GalleryTimelineSection section) headerBuilder;
  final Widget Function(int index) tileBuilder;

  @override
  State<_BufferedTimelineViewport> createState() =>
      _BufferedTimelineViewportState();
}

class _BufferedTimelineViewportState extends State<_BufferedTimelineViewport> {
  final GalleryTimelineWindow _window = GalleryTimelineWindow();

  @override
  void initState() {
    super.initState();
    _recomputeWindow(force: true);
    widget.scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant _BufferedTimelineViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.scroll, widget.scroll)) {
      oldWidget.scroll.removeListener(_onScroll);
      widget.scroll.addListener(_onScroll);
    }
    if (!identical(oldWidget.layout, widget.layout) ||
        oldWidget.viewport != widget.viewport ||
        oldWidget.groupMode != widget.groupMode) {
      _recomputeWindow(force: true);
    }
  }

  @override
  void dispose() {
    widget.scroll.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    if (_recomputeWindow(force: false) && mounted) {
      setState(() {});
    }
  }

  bool _recomputeWindow({required bool force}) {
    final offset = widget.scroll.hasClients ? widget.scroll.offset : 0.0;
    final viewport = widget.viewport;
    if (!force && !_window.needsUpdate(offset, viewport)) {
      return false;
    }
    _window.reset(offset, viewport);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final indices = widget.layout.indicesIn(_window.top, _window.bottom);
    final first = widget.layout.sectionIndexAt(_window.top);
    final last = widget.layout.sectionIndexAt(_window.bottom);
    return Stack(
      children: [
        if (widget.groupMode != GalleryGroupMode.none)
          for (var i = first; i <= last; i++)
            Positioned(
              top: widget.layout.sections[i].headerTop,
              left: galleryTimelineLeftPadding,
              right: widget.gutter,
              height: widget.layout.headerHeight,
              child: widget.headerBuilder(widget.layout.sections[i]),
            ),
        for (final i in indices)
          Positioned.fromRect(
            key: ValueKey(widget.works[i].id),
            rect: widget.layout.tiles[i],
            child: RepaintBoundary(child: widget.tileBuilder(i)),
          ),
      ],
    );
  }
}
