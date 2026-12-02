part of 'comfyui_workbench.dart';

extension _WorkbenchShell on ComfyUIWorkbenchState {
  Widget _navigation(bool expanded) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    Widget groupHeader(String label, {bool first = false}) {
      if (expanded) {
        return Padding(
          padding: EdgeInsets.fromLTRB(16, first ? 10 : 12, 12, 4),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        );
      }
      if (first) return const SizedBox(height: 10);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Container(
            width: 18,
            height: 1,
            color: colors.outlineVariant,
          ),
        ),
      );
    }

    return Container(
      key: const ValueKey('workbench-navigation'),
      width: expanded ? 176 : 48,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(right: BorderSide(color: colors.outlineVariant)),
      ),
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  groupHeader(l10n.wbNavGroupCreate, first: true),
                  _railAction(
                    key: const ValueKey('workbench-workspace-tab'),
                    expanded: expanded,
                    label: l10n.navShell_page_generation,
                    icon: Icons.auto_fix_high_outlined,
                    selected:
                        !_galleryOpen &&
                        !_settingsOpen &&
                        !_statisticsOpen &&
                        !_blocksOpen &&
                        !_loraCombosOpen &&
                        !_onlineOpen &&
                        !_obfuscationOpen,
                    onPressed: _switchToWorkspace,
                  ),
                  groupHeader(l10n.wbNavGroupGallery),
                  _railAction(
                    key: const ValueKey('workbench-gallery-tab'),
                    expanded: expanded,
                    label: l10n.wbGallery,
                    icon: Icons.photo_library_outlined,
                    selected: _galleryOpen && !_settingsOpen,
                    trailing: Text(
                      '${_works.items.length}',
                      key: const ValueKey('workbench-gallery-count'),
                      style: theme.textTheme.labelMedium,
                    ),
                    onPressed: () {
                      _edit(() {
                        _galleryOpen = true;
                        _settingsOpen = false;
                        _statisticsOpen = false;
                        _blocksOpen = false;
                        _loraCombosOpen = false;
                        _onlineOpen = false;
                        _obfuscationOpen = false;
                        _galleryFilter = null;
                      });
                      _openWorkFiles();
                    },
                  ),
                  _railAction(
                    key: const ValueKey('workbench-online-tab'),
                    expanded: expanded,
                    label: l10n.navShell_page_onlineGallery,
                    icon: Icons.public_outlined,
                    selected: _onlineOpen && !_settingsOpen,
                    onPressed: _openWorkbenchOnlineGallery,
                  ),
                  groupHeader(l10n.wbNavGroupAssets),
                  _railAction(
                    key: const ValueKey('workbench-blocks-tab'),
                    expanded: expanded,
                    label: l10n.wbPromptBlocks,
                    icon: Icons.dashboard_customize_outlined,
                    selected: _blocksOpen && !_settingsOpen,
                    onPressed: _openBlocksPage,
                  ),
                  _railAction(
                    key: const ValueKey('workbench-lora-combos-tab'),
                    expanded: expanded,
                    label: l10n.wbLoraCombos,
                    icon: Icons.layers_outlined,
                    selected: _loraCombosOpen && !_settingsOpen,
                    onPressed: _openLoraCombosPage,
                  ),
                  groupHeader(l10n.wbNavGroupTools),
                  _railAction(
                    key: const ValueKey('workbench-obfuscation-tab'),
                    expanded: expanded,
                    label: l10n.wbObfuscationNav,
                    icon: Icons.auto_awesome_mosaic_outlined,
                    selected: _obfuscationOpen && !_settingsOpen,
                    onPressed: () => _edit(() {
                      _obfuscationOpen = true;
                      _obfuscationVisited = true;
                      _galleryOpen = false;
                      _settingsOpen = false;
                      _statisticsOpen = false;
                      _blocksOpen = false;
                      _loraCombosOpen = false;
                      _onlineOpen = false;
                    }),
                  ),
                  _railAction(
                    key: const ValueKey('workbench-statistics-tab'),
                    expanded: expanded,
                    label: l10n.navShell_page_statistics,
                    icon: Icons.bar_chart_outlined,
                    selected: _statisticsOpen && !_settingsOpen,
                    onPressed: () {
                      _edit(() {
                        _statisticsOpen = true;
                        _galleryOpen = false;
                        _settingsOpen = false;
                        _blocksOpen = false;
                        _loraCombosOpen = false;
                        _onlineOpen = false;
                        _obfuscationOpen = false;
                      });
                      _openWorkFiles();
                    },
                  ),
                ],
              ),
            ),
          ),
          if (!_galleryOpen &&
              !_settingsOpen &&
              !_statisticsOpen &&
              !_blocksOpen &&
              !_loraCombosOpen &&
              !_onlineOpen &&
              !_obfuscationOpen &&
              !_loading)
            _railAction(
              key: const ValueKey('workbench-toggle-parameters'),
              expanded: expanded,
              label: l10n.wbParameters,
              icon: _editorOpen
                  ? Icons.view_sidebar
                  : Icons.view_sidebar_outlined,
              onPressed: () => _edit(() {
                _editorOpen = !_editorOpen;
                if (!_editorOpen) _agentOpen = false;
              }),
            ),
          _connectionEntry(expanded),
          _railAction(
            key: const ValueKey('workbench-toggle-navigation'),
            expanded: expanded,
            label: expanded ? l10n.navShell_collapse : l10n.navShell_expand,
            icon: expanded
                ? Icons.keyboard_double_arrow_left
                : Icons.keyboard_double_arrow_right,
            onPressed: () => _edit(() => _navigationExpanded = !expanded),
          ),
          _railAction(
            key: const ValueKey('workbench-settings'),
            expanded: expanded,
            label: l10n.navShell_page_settings,
            icon: Icons.settings_outlined,
            selected: _settingsOpen,
            onPressed: () => _openWorkbenchSettings(_settingsPage),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  void _switchToWorkspace() => _edit(() {
    _galleryOpen = false;
    _settingsOpen = false;
    _statisticsOpen = false;
    _blocksOpen = false;
    _loraCombosOpen = false;
    _onlineOpen = false;
    _obfuscationOpen = false;
  });

  Widget _railAction({
    required Key key,
    required bool expanded,
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
    bool selected = false,
    Widget? trailing,
  }) {
    final colors = Theme.of(context).colorScheme;
    final color = selected ? colors.primary : colors.onSurfaceVariant;
    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: expanded ? 8 : 3,
            vertical: 2,
          ),
          child: Tooltip(
            message: label,
            child: Semantics(
              selected: selected,
              child: TextButton(
                key: key,
                onPressed: onPressed,
                style: TextButton.styleFrom(
                  foregroundColor: color,
                  backgroundColor: selected
                      ? colors.primary.withValues(alpha: .10)
                      : null,
                  minimumSize: const Size.fromHeight(38),
                  padding: EdgeInsets.symmetric(horizontal: expanded ? 10 : 0),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: expanded
                    ? Row(
                        children: [
                          Icon(icon, size: 18),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ?trailing,
                        ],
                      )
                    : Icon(icon, size: 18),
              ),
            ),
          ),
        ),
        if (selected)
          Positioned(
            left: 0,
            top: 12,
            bottom: 12,
            child: Container(
              width: 2,
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(2),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _connectionEntry(bool expanded) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final probing = _loading || _connecting;
    final version = _catalog?.version;
    final String status;
    final Color dotColor;
    if (probing) {
      status = l10n.wbConnecting;
      dotColor = const Color(0xff737982);
    } else if (_hasConnection) {
      status = version == null
          ? l10n.wbConnected
          : '${l10n.wbConnected} · $version';
      dotColor = const Color(0xff188048);
    } else {
      status = l10n.wbDisconnected;
      dotColor = const Color(0xffba3732);
    }
    return MenuAnchor(
      controller: _connectionMenu,
      style: const MenuStyle(
        alignment: AlignmentDirectional.topEnd,
        padding: WidgetStatePropertyAll(EdgeInsets.zero),
      ),
      alignmentOffset: const Offset(8, 0),
      menuChildren: [
        SizedBox(
          key: const ValueKey('workbench-connection-popover'),
          width: 316,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: 10,
              children: [
                Text(
                  _connectionProbeFailed && !probing
                      ? l10n.wbConnectionFailed
                      : status,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                WorkbenchLabeledField(
                  fieldKey: const ValueKey('workbench-address'),
                  label: l10n.wbServer,
                  controller: _address,
                  keyboardType: TextInputType.url,
                  enabled: !probing,
                  onChanged: (_) => _edit(() {}),
                  onSubmitted: (_) => _connect(),
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: OutlinedButton(
                    key: const ValueKey('workbench-connect'),
                    onPressed: probing ? null : _connect,
                    child: Text(l10n.wbConnect),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
      builder: (context, menu, child) => Padding(
        padding: EdgeInsets.symmetric(
          horizontal: expanded ? 8 : 3,
          vertical: 2,
        ),
        child: Tooltip(
          key: _connectionTooltip,
          message: 'ComfyUI · $status',
          excludeFromSemantics: true,
          child: Semantics(
            label: 'ComfyUI · $status',
            expanded: menu.isOpen,
            child: TextButton(
              key: const ValueKey('workbench-connection-entry'),
              style: TextButton.styleFrom(
                foregroundColor: colors.onSurface,
                padding: EdgeInsets.symmetric(
                  horizontal: expanded ? 10 : 0,
                  vertical: 7,
                ),
                minimumSize: const Size.fromHeight(40),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              onFocusChange: (focused) {
                if (focused && !menu.isOpen) {
                  _connectionTooltip.currentState?.ensureTooltipVisible();
                } else {
                  Tooltip.dismissAllToolTips();
                }
              },
              onPressed: () {
                Tooltip.dismissAllToolTips();
                menu.isOpen ? menu.close() : menu.open();
              },
              child: ExcludeSemantics(
                child: Row(
                  mainAxisAlignment: expanded
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 13,
                      height: 13,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          DecoratedBox(
                            key: const ValueKey('workbench-connection-dot'),
                            decoration: BoxDecoration(
                              color: dotColor,
                              shape: BoxShape.circle,
                            ),
                            child: const SizedBox.square(dimension: 8),
                          ),
                          if (probing)
                            const SizedBox.expand(
                              child: CircularProgressIndicator(strokeWidth: 1),
                            ),
                        ],
                      ),
                    ),
                    if (expanded) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('ComfyUI', maxLines: 1),
                            Text(
                              _address.text.isEmpty ? status : _address.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _workspace(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final historyDocked = width >= 1040;
      final agentDocked = width >= 1160;
      final defaultEditor = !historyDocked
          ? 318.0
          : width >= 1500
          ? 390.0
          : 368.0;
      const minEditor = 264.0,
          minHistory = 156.0,
          minAgent = 274.0,
          minCanvas = 220.0;
      final maxEditor = min(
        640.0,
        max(
          minEditor,
          width -
              minCanvas -
              (historyDocked ? minHistory : 48) -
              (_agentOpen && agentDocked ? minAgent : 0),
        ),
      );
      final editorWidth = (_panelWidths['editor'] ?? defaultEditor).clamp(
        minEditor,
        maxEditor,
      );
      final editorBand = _editorOpen ? editorWidth : 0.0;
      final maxHistory = min(
        460.0,
        max(
          minHistory,
          width -
              editorBand -
              (historyDocked
                  ? minCanvas + (_agentOpen && agentDocked ? minAgent : 0)
                  : 0),
        ),
      );
      final historyWidth =
          (_panelWidths['history'] ??
                  (historyDocked ? (width >= 1500 ? 248.0 : 216.0) : 256.0))
              .clamp(minHistory, maxHistory);
      final historyBand = historyDocked ? historyWidth : 48.0;
      final maxAgent = min(
        840.0,
        max(
          minAgent,
          width - editorBand - (agentDocked ? minCanvas + historyBand : 0),
        ),
      );
      final agentWidth = (_panelWidths['agent'] ?? 320.0).clamp(
        minAgent,
        maxAgent,
      );
      final agentBand = _agentOpen && agentDocked ? agentWidth : 0.0;
      final agentOverlay = _agentOpen && !agentDocked;
      final historyOverlay = !historyDocked && _historyOpen;
      return CallbackShortcuts(
        bindings: {
          if (_agentOpen && !_galleryOpen)
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (_connectionMenu.isOpen) {
                _connectionMenu.close();
              } else {
                _setAgentOpen(false);
              }
            },
        },
        child: Stack(
          key: const ValueKey('workbench-generation-shell'),
          children: [
            Positioned(
              top: 0,
              bottom: 0,
              left: editorBand,
              right: historyBand + agentBand,
              child: ExcludeFocus(
                excluding: _galleryOpen || historyOverlay || agentOverlay,
                child: _resultView(context),
              ),
            ),
            Positioned(
              top: 0,
              bottom: 0,
              left: 0,
              width: editorWidth,
              child: Offstage(
                offstage: !_editorOpen,
                child: ExcludeFocus(
                  excluding: !_editorOpen || _galleryOpen,
                  child: _columnSurface(
                    key: const ValueKey('workbench-generation-settings'),
                    leftDivider: false,
                    child: _editor(context),
                  ),
                ),
              ),
            ),
            if (!historyDocked)
              Positioned(
                top: 0,
                bottom: 0,
                right: 0,
                width: historyBand,
                child: _columnSurface(
                  key: const ValueKey('workbench-history-rail'),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: IconButton(
                      key: const ValueKey('workbench-open-history'),
                      tooltip: context.l10n.gen_history,
                      icon: const Icon(Icons.history),
                      onPressed: () => _edit(() => _historyOpen = true),
                    ),
                  ),
                ),
              ),
            Positioned(
              top: 0,
              bottom: 0,
              right: agentBand,
              width: historyWidth,
              child: Offstage(
                offstage: !historyDocked && !historyOverlay,
                child: ExcludeFocus(
                  excluding:
                      _galleryOpen ||
                      agentOverlay ||
                      (!historyDocked && !historyOverlay),
                  child: _historyPanel(context, overlay: !historyDocked),
                ),
              ),
            ),
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: agentWidth,
              child: Offstage(
                offstage: !_agentOpen,
                child: ExcludeFocus(
                  excluding: !_agentOpen || _galleryOpen,
                  child: TickerMode(
                    enabled: _agentOpen && !_galleryOpen,
                    child: _columnSurface(
                      key: const ValueKey('workbench-agent-panel'),
                      overlay: !agentDocked,
                      child: KeyedSubtree(
                        key: _agentPanelDropKey,
                        child: _agentPanel(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_editorOpen && !agentOverlay && !historyOverlay)
              _resizeSeam(
                'editor',
                context.l10n.wbParameters,
                editorBand,
                editorWidth,
                (current, delta) =>
                    (current.clamp(minEditor, maxEditor) + delta).clamp(
                      minEditor,
                      maxEditor,
                    ),
              ),
            if ((historyDocked || historyOverlay) && !agentOverlay)
              _resizeSeam(
                'history',
                context.l10n.gen_history,
                width - agentBand - historyWidth,
                historyWidth,
                (current, delta) =>
                    (current.clamp(minHistory, maxHistory) - delta).clamp(
                      minHistory,
                      maxHistory,
                    ),
              ),
            if (_agentOpen)
              _resizeSeam(
                'agent',
                context.l10n.wbAgent,
                width - agentWidth,
                agentWidth,
                (current, delta) => (current.clamp(minAgent, maxAgent) - delta)
                    .clamp(minAgent, maxAgent),
              ),
          ],
        ),
      );
    },
  );

  Widget _resizeSeam(
    String id,
    String label,
    double position,
    double measuredWidth,
    double Function(double, double) resize,
  ) => Positioned(
    top: 0,
    bottom: 0,
    left: position - 6,
    width: 12,
    child: WorkbenchResizeSeam(
      key: ValueKey('workbench-resize-$id'),
      label: label,
      onDelta: (delta) => _edit(() {
        _panelWidths[id] = resize(_panelWidths[id] ?? measuredWidth, delta);
      }),
      onEnd: _savePanelWidths,
    ),
  );

  Widget _columnSurface({
    required Key key,
    required Widget child,
    bool overlay = false,
    bool leftDivider = true,
  }) {
    final colors = Theme.of(context).colorScheme;
    final border = BorderSide(color: colors.outlineVariant);
    return Material(
      key: key,
      color: colors.surface,
      elevation: 0,
      shape: Border(
        left: leftDivider ? border : BorderSide.none,
        right: leftDivider ? BorderSide.none : border,
      ),
      child: Padding(
        padding: leftDivider
            ? const EdgeInsets.only(left: 1)
            : const EdgeInsets.only(right: 1),
        child: child,
      ),
    );
  }

  Widget _historyPanel(BuildContext context, {required bool overlay}) {
    final l10n = context.l10n;
    final latest = _record;
    final records = [
      if (latest != null &&
          !_sessionHistory.any((item) => item.taskId == latest.taskId))
        latest,
      ..._sessionHistory,
    ];
    return _columnSurface(
      key: const ValueKey('workbench-history-panel'),
      overlay: overlay,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PanelHeader(
            icon: Icons.history,
            label: l10n.gen_history,
            trailing: overlay
                ? IconButton(
                    key: const ValueKey('workbench-hide-history'),
                    tooltip: l10n.navShell_collapse,
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () => _edit(() => _historyOpen = false),
                  )
                : null,
          ),
          const Divider(height: 1),
          Expanded(
            child: records.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        l10n.gen_historyEmpty,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  )
                : ListView.separated(
                    key: const PageStorageKey('workbench-generation-history'),
                    padding: const EdgeInsets.all(10),
                    itemCount: records.length,
                    separatorBuilder: (_, _) => const Divider(height: 14),
                    itemBuilder: (context, index) => _WorkbenchHistoryItem(
                      record: records[index],
                      status: _statusLabel(l10n, records[index].status),
                      selected: records[index].taskId == _selectedResultId,
                      onSelect: records[index].outputPath == null
                          ? null
                          : () => _edit(() {
                              _selectedResultId = records[index].taskId;
                              _canvasRecord = records[index];
                              if (overlay) _historyOpen = false;
                            }),
                      onSendToObfuscation: records[index].outputPath == null
                          ? null
                          : () => unawaited(
                              _sendToObfuscation(
                                filePath: records[index].outputPath,
                              ),
                            ),
                      onImportMetadata: _canRestoreWork(records[index])
                          ? () => _restoreImage(records[index])
                          : null,
                      onPlaceOnCanvas: records[index].outputPath == null
                          ? null
                          : () => _openResult(records[index]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _WorkbenchHistoryItem extends StatelessWidget {
  const _WorkbenchHistoryItem({
    required this.record,
    required this.status,
    required this.selected,
    required this.onSelect,
    this.onSendToObfuscation,
    this.onImportMetadata,
    this.onPlaceOnCanvas,
  });

  final ComfyUIGenerationRecord record;
  final String status;
  final bool selected;
  final VoidCallback? onSelect;
  final VoidCallback? onSendToObfuscation;
  final VoidCallback? onImportMetadata;
  final VoidCallback? onPlaceOnCanvas;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final material = MaterialLocalizations.of(context);
    final date = record.completedAt?.toLocal();
    final path = record.outputPath;
    final title = _resultTitle(record);
    final when = date == null
        ? null
        : '${material.formatCompactDate(date)} '
              '${material.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
    return Ink(
      key: ValueKey('workbench-history-${record.taskId}'),
      color: selected ? theme.colorScheme.primary.withValues(alpha: .07) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapDown: path == null
            ? null
            : (details) => unawaited(
                showWorkbenchImageContextMenu(
                  context,
                  globalPosition: details.globalPosition,
                  filePath: path,
                  promptText: record.parameters.effectivePositive,
                  onSendToObfuscation: onSendToObfuscation,
                  onImportMetadata: onImportMetadata,
                  onPlaceOnCanvas: onPlaceOnCanvas,
                ),
              ),
        child: InkWell(
          onTap: onSelect,
          child: Row(
          children: [
            SizedBox.square(
              dimension: 44,
              child: ColoredBox(
                color: _workbenchCanvasColor,
                child: path == null
                    ? Icon(
                        record.status == ComfyUIGenerationStatus.completed
                            ? Icons.broken_image_outlined
                            : Icons.history,
                        size: 18,
                      )
                    : Image.file(
                        File(path),
                        fit: BoxFit.contain,
                        cacheWidth: 96,
                        errorBuilder: (_, _, _) => Tooltip(
                          message: l10n.wbImageUnavailable,
                          child: const Icon(
                            Icons.broken_image_outlined,
                            size: 18,
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    when == null ? status : '$status · $when',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}
