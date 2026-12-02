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

  bool _handleTimelineScrollNotification(
    ScrollNotification notification,
    double viewport,
  ) {
    if (notification is ScrollEndNotification) {
      _scrollSettleTimer?.cancel();
      _rapidScrollBurstCount = 0;
      if (_fastScrolling && mounted) {
        // Defer exit to microtask so setState doesn't clash mid-layout.
        scheduleMicrotask(() {
          if (mounted && _fastScrolling) {
            // ignore: invalid_use_of_protected_member
            setState(() => _fastScrolling = false);
          }
        });
      }
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      final nowUs = DateTime.now().microsecondsSinceEpoch;
      final offset = notification.metrics.pixels;
      final elapsedUs = nowUs - _lastScrollAtUs;
      final delta = (offset - _lastScrollOffset).abs();
      _lastScrollOffset = offset;
      _lastScrollAtUs = nowUs;
      // Only defer tile decoding during sustained rapid scrollbar scrubbing
      // so single wheel ticks or programmatic jumpTo calls render immediately.
      if (elapsedUs > 0 && elapsedUs < 45000 && delta > viewport * 1.1) {
        _rapidScrollBurstCount++;
        if (_rapidScrollBurstCount >= 2) {
          if (!_fastScrolling && mounted) {
            scheduleMicrotask(() {
              if (mounted && !_fastScrolling) {
                // ignore: invalid_use_of_protected_member
                setState(() => _fastScrolling = true);
              }
            });
          }
          _scrollSettleTimer?.cancel();
          _scrollSettleTimer = Timer(const Duration(milliseconds: 90), () {
            _rapidScrollBurstCount = 0;
            if (mounted && _fastScrolling) {
              // ignore: invalid_use_of_protected_member
              setState(() => _fastScrolling = false);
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
        final window = GalleryTimelineWindow();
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
                    child: ListenableBuilder(
                      listenable: _scroll,
                      builder: (context, _) {
                        final offset = _scroll.hasClients ? _scroll.offset : 0.0;
                        window.reset(offset, viewport);
                        final indices = layout.indicesIn(
                          window.top,
                          window.bottom,
                        );
                        final first = layout.sectionIndexAt(window.top);
                        final last = layout.sectionIndexAt(window.bottom);
                        return Stack(
                          children: [
                            if (_group != GalleryGroupMode.none)
                              for (var i = first; i <= last; i++)
                                Positioned(
                                  top: layout.sections[i].headerTop,
                                  left: galleryTimelineLeftPadding,
                                  right: gutter,
                                  height: layout.headerHeight,
                                  child: header(layout.sections[i]),
                                ),
                            for (final i in indices)
                              Positioned.fromRect(
                                key: ValueKey(works[i].id),
                                rect: layout.tiles[i],
                                child: RepaintBoundary(
                                  child: _tile(
                                    works[i],
                                    sideDetails,
                                    decodeWidth: decodeWidth,
                                    deferImage: _fastScrolling,
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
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
                ),
              ),
          ],
        );
      },
    );
  }
}
