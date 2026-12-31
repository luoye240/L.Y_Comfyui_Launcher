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
          child: Container(width: 18, height: 1, color: colors.outlineVariant),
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
                    selected: !_hasSecondaryPageOpen,
                    onPressed: _switchToWorkspace,
                  ),
                  _railAction(
                    key: const ValueKey('workbench-layout-tab'),
                    expanded: expanded,
                    label: '区域控制',
                    icon: Icons.grid_view_outlined,
                    selected: _layoutOpen && !_settingsOpen,
                    onPressed: () => _openPennaPage(() => _layoutOpen = true),
                  ),
                  _railAction(
                    key: const ValueKey('workbench-manga-tab'),
                    expanded: expanded,
                    label: '漫画分镜',
                    icon: Icons.auto_stories_outlined,
                    selected: _mangaOpen && !_settingsOpen,
                    onPressed: () => _openPennaPage(() => _mangaOpen = true),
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
                        _clearPrimaryPages();
                        _galleryOpen = true;
                        _galleryFilter = null;
                        _galleryPreviewTarget = null;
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
                    key: const ValueKey('workbench-characters-tab'),
                    expanded: expanded,
                    label: '角色库',
                    icon: Icons.face_outlined,
                    selected: _charactersOpen && !_settingsOpen,
                    onPressed: () =>
                        _openPennaPage(() => _charactersOpen = true),
                  ),
                  _railAction(
                    key: const ValueKey('workbench-poses-tab'),
                    expanded: expanded,
                    label: '姿势库',
                    icon: Icons.accessibility_new_outlined,
                    selected: _posesOpen && !_settingsOpen,
                    onPressed: () => _openPennaPage(() => _posesOpen = true),
                  ),
                  _railAction(
                    key: const ValueKey('workbench-archive-tab'),
                    expanded: expanded,
                    label: '档案库',
                    icon: Icons.inventory_2_outlined,
                    selected: _archiveOpen && !_settingsOpen,
                    onPressed: () => _openPennaPage(() => _archiveOpen = true),
                  ),
                  _railAction(
                    key: const ValueKey('workbench-notebook-tab'),
                    expanded: expanded,
                    label: '记事本',
                    icon: Icons.sticky_note_2_outlined,
                    selected: _notebookOpen && !_settingsOpen,
                    onPressed: () => _openPennaPage(() => _notebookOpen = true),
                  ),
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
                    label: 'LoRA',
                    icon: Icons.layers_outlined,
                    selected: _loraCombosOpen && !_settingsOpen,
                    onPressed: _openLoraCombosPage,
                  ),
                  groupHeader(l10n.wbNavGroupTools),
                  _railAction(
                    key: const ValueKey('workbench-local-tab'),
                    expanded: expanded,
                    label: '本地反推',
                    icon: Icons.psychology_alt_outlined,
                    selected: _localOpen && !_settingsOpen,
                    onPressed: () => _openPennaPage(() => _localOpen = true),
                  ),
                  _railAction(
                    key: const ValueKey('workbench-obfuscation-tab'),
                    expanded: expanded,
                    label: l10n.lyTools,
                    icon: Icons.auto_awesome_mosaic_outlined,
                    selected: _obfuscationOpen && !_settingsOpen,
                    onPressed: () => _edit(() {
                      _clearPrimaryPages();
                      _obfuscationOpen = true;
                      _obfuscationVisited = true;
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
                        _clearPrimaryPages();
                        _statisticsOpen = true;
                      });
                      _openWorkFiles();
                    },
                  ),
                ],
              ),
            ),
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

  void _switchToWorkspace() => _edit(() => _clearPrimaryPages());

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
      final agentDocked = width >= 660;
      const leftRailWidth = 44.0;
      const minEditor = 264.0, minAgent = 300.0, minCanvas = 240.0;
      final defaultEditor = width >= 1500
          ? 380.0
          : width >= 1100
          ? 348.0
          : 312.0;
      final defaultAgent = width >= 1480
          ? 430.0
          : width >= 1060
          ? 370.0
          : 310.0;
      final maxAgent = min(
        840.0,
        max(
          minAgent,
          width -
              (_leftDrawerOpen ? minEditor : leftRailWidth) -
              (agentDocked ? minCanvas : 0),
        ),
      );
      final agentWidth = (_panelWidths['agent'] ?? defaultAgent).clamp(
        minAgent,
        maxAgent,
      );
      final agentBand = _agentOpen && agentDocked ? agentWidth : 0.0;
      final agentOverlay = _agentOpen && !agentDocked;

      final maxEditor = min(
        600.0,
        max(minEditor, width - minCanvas - agentBand),
      );
      final editorWidth = (_panelWidths['editor'] ?? defaultEditor).clamp(
        minEditor,
        maxEditor,
      );
      final leftBand = _leftDrawerOpen ? editorWidth : leftRailWidth;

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
              left: leftBand,
              right: agentBand,
              child: ExcludeFocus(
                excluding: _galleryOpen || agentOverlay,
                child: _centerWorkspace(context),
              ),
            ),
            if (!_leftDrawerOpen)
              Positioned(
                top: 0,
                bottom: 0,
                left: 0,
                width: leftRailWidth,
                child: _leftRail(context),
              ),
            Positioned(
              top: 0,
              bottom: 0,
              left: 0,
              width: editorWidth,
              child: Offstage(
                offstage: !_leftDrawerOpen,
                child: ExcludeFocus(
                  excluding: !_leftDrawerOpen || _galleryOpen,
                  child: _columnSurface(
                    key: const ValueKey('workbench-generation-settings'),
                    leftDivider: false,
                    child: _leftDrawerContent(context),
                  ),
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
                        child: _pennaAgentPanel(context),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_leftDrawerOpen && !agentOverlay)
              _resizeSeam(
                'editor',
                context.l10n.wbParameters,
                leftBand,
                editorWidth,
                (current, delta) =>
                    (current.clamp(minEditor, maxEditor) + delta).clamp(
                      minEditor,
                      maxEditor,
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

  List<ComfyUIGenerationRecord> _sessionRecords() {
    final latest = _record;
    return [
      if (latest != null &&
          !_sessionHistory.any((item) => item.taskId == latest.taskId))
        latest,
      ..._sessionHistory,
    ];
  }

  Widget _leftRail(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final historyCount = _sessionRecords().length + _generationQueue.length;
    return Container(
      key: const ValueKey('workbench-left-rail'),
      decoration: BoxDecoration(
        color: WorkbenchTokens.card,
        border: Border(right: BorderSide(color: colors.outlineVariant)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 4),
          Tooltip(
            message: '展开生成与历史栏',
            child: IconButton(
              key: const ValueKey('workbench-expand-left-drawer'),
              icon: const Icon(Icons.chevron_right, size: 18),
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              padding: EdgeInsets.zero,
              onPressed: () => _toggleEditor(true),
            ),
          ),
          const Divider(height: 8),
          _LeftRailTabButton(
            key: const ValueKey('workbench-open-generation-tab'),
            icon: Icons.tune,
            label: l10n.wbParameters,
            onTap: () => _toggleEditor(true),
          ),
          const SizedBox(height: 6),
          _LeftRailTabButton(
            key: const ValueKey('workbench-open-history-tab'),
            icon: Icons.history,
            label: l10n.gen_history,
            badgeCount: historyCount,
            onTap: () => _edit(() {
              _editorOpen = false;
              _historyOpen = true;
            }),
          ),
        ],
      ),
    );
  }

  Widget _leftDrawerContent(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final historySelected = _historyOpen;
    final historyCount = _sessionRecords().length + _generationQueue.length;
    return Column(
      key: const ValueKey('workbench-left-drawer'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: WorkbenchTokens.card,
            border: Border(bottom: BorderSide(color: colors.outlineVariant)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: _DrawerTabChip(
                        key: const ValueKey('workbench-left-tab-generation'),
                        icon: Icons.tune,
                        label: l10n.wbParameters,
                        selected: !historySelected,
                        onTap: () => _toggleEditor(true),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: _DrawerTabChip(
                        key: const ValueKey('workbench-left-tab-history'),
                        icon: Icons.history,
                        label: historyCount > 0
                            ? '${l10n.gen_history} ($historyCount)'
                            : l10n.gen_history,
                        selected: historySelected,
                        onTap: () => _edit(() {
                          _editorOpen = false;
                          _historyOpen = true;
                        }),
                      ),
                    ),
                  ],
                ),
              ),
              Tooltip(
                message: l10n.navShell_collapse,
                child: IconButton(
                  key: const ValueKey('workbench-collapse-left-drawer'),
                  icon: const Icon(Icons.chevron_left, size: 18),
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () => _toggleEditor(false),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: historySelected ? 1 : 0,
            sizing: StackFit.expand,
            children: [
              _editor(context),
              _historyPanel(context, overlay: false),
            ],
          ),
        ),
      ],
    );
  }

  Widget _centerWorkspace(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final queueCount = _generationQueue.length + (_active ? 1 : 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('workbench-center-tabs'),
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: WorkbenchTokens.card,
            border: Border(bottom: BorderSide(color: colors.outlineVariant)),
          ),
          child: Row(
            children: [
              _DrawerTabChip(
                key: const ValueKey('workbench-center-tab-prompt'),
                icon: Icons.edit_note_outlined,
                label: '提示词工作区',
                selected: _centerTab == 0,
                onTap: () => _edit(() => _centerTab = 0),
              ),
              const SizedBox(width: 6),
              _DrawerTabChip(
                key: const ValueKey('workbench-center-tab-canvas'),
                icon: Icons.image_outlined,
                label: queueCount > 0 ? '画布预览 ($queueCount)' : '画布预览',
                selected: _centerTab == 1,
                onTap: () => _edit(() => _centerTab = 1),
              ),
              const Spacer(),
              if (!_agentOpen)
                TextButton.icon(
                  key: const ValueKey('workbench-reopen-agent'),
                  onPressed: () => _setAgentOpen(true),
                  icon: const Icon(Icons.auto_awesome_outlined, size: 15),
                  label: const Text('LY Agent'),
                ),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _centerTab,
            sizing: StackFit.expand,
            children: [_pennaPromptPane(context), _resultView(context)],
          ),
        ),
      ],
    );
  }

  Widget _pennaPromptPane(BuildContext context) {
    final vm = _penna.vm;
    final archive = _penna.archive;
    if (_penna.initialized && vm != null && archive != null) {
      return PromptPane(
        key: const ValueKey('workbench-penna-prompt-pane'),
        vm: vm,
        archive: archive,
        onDiscuss: _penna.discussSection,
      );
    }
    if (_penna.error case final err?) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text('工作台初始化失败：$err'),
        ),
      );
    }
    return const Center(
      child: Text(
        '正在加载提示词工作区…',
        style: TextStyle(fontSize: 12, color: WorkbenchTokens.muted),
      ),
    );
  }

  Widget _pennaAgentPanel(BuildContext context) {
    final vm = _penna.vm;
    final config = _penna.config;
    final runner = _penna.comfyRunner;
    if (_penna.initialized && vm != null && config != null && runner != null) {
      return Row(
        key: const ValueKey('workbench-penna-agent-row'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ChatPane(
              tour: 'studio',
              vm: vm,
              config: config,
              input: _penna.chatInput,
              inputFocus: _penna.chatInputFocus,
              onQuickAction: _penna.appendInput,
              onOpenSettings: () =>
                  _openPennaSettingsTab(_WorkbenchSettingsTab.llm),
              onOpenLayout: () => _openPennaPage(() => _layoutOpen = true),
              attach: _penna.chatAttach,
            ),
          ),
          RightBar(vm: vm, runner: runner, config: config),
        ],
      );
    }
    if (_penna.error case final err?) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text('Agent 初始化失败：$err'),
        ),
      );
    }
    return const Center(
      child: Text(
        '正在加载 LY Agent…',
        style: TextStyle(fontSize: 12, color: WorkbenchTokens.muted),
      ),
    );
  }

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
    final records = _sessionRecords();
    final queued = _generationQueue;
    final hasAny =
        records.isNotEmpty ||
        queued.isNotEmpty ||
        _compareAnchor != null ||
        _experiment.isNotEmpty;
    final liveStep = (_progress != null && _progress!.totalSteps > 0)
        ? '${_progress!.currentStep}/${_progress!.totalSteps}'
        : null;
    final rows = <Widget>[
      FilledButton.tonalIcon(
        icon: const Icon(Icons.science_outlined),
        label: Text(l10n.labTitle),
        onPressed: () =>
            _openLab(_compareCurrent ?? _compareAnchor ?? records.firstOrNull),
      ),
      if (_compareAnchor != null || _experiment.isNotEmpty)
        _comparisonShelf(context),
      for (final record in records) ...[
        () {
          final isLive = _active && _record?.taskId == record.taskId;
          final liveStatus = liveStep != null ? '进行中 · $liveStep' : '进行中';
          return _WorkbenchHistoryItem(
            record: record,
            comparison: _compareActions(record),
            status: isLive ? liveStatus : _statusLabel(l10n, record.status),
            isLive: isLive,
            livePreview: isLive ? _livePreview : null,
            selected: isLive
                ? _viewingLiveTask
                : (!_active || !_viewingLiveTask) &&
                      record.taskId == _selectedResultId,
            onSelect: isLive
                ? () => _edit(() {
                    _historyPair = null;
                    _viewingLiveTask = true;
                    _centerTab = 1;
                  })
                : record.outputPath == null
                ? null
                : () => _edit(() {
                    _historyPair = null;
                    _viewingLiveTask = false;
                    _selectedResultId = record.taskId;
                    _canvasRecord = record;
                    _centerTab = 1;
                  }),
            onSendToObfuscation: record.outputPath == null
                ? null
                : () => unawaited(
                    _sendToObfuscation(filePath: record.outputPath),
                  ),
            botSubmenu: _botSubmenuAction(
              filePath: record.outputPath,
              promptText: record.parameters.effectivePositive,
            ),
            onImportMetadata: _canRestoreWork(record)
                ? () => _restoreImage(record)
                : null,
            onPlaceOnCanvas: record.outputPath == null
                ? null
                : () => _openResult(record),
          );
        }(),
      ],
      for (final (qIndex, req) in queued.indexed)
        _WorkbenchQueuedHistoryItem(index: qIndex, request: req),
    ];
    return Container(
      key: const ValueKey('workbench-history-panel'),
      color: WorkbenchTokens.card,
      child: !hasAny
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
              itemCount: rows.length,
              separatorBuilder: (_, _) => const Divider(height: 14),
              itemBuilder: (context, index) => rows[index],
            ),
    );
  }
}

class _WorkbenchQueuedHistoryItem extends StatelessWidget {
  const _WorkbenchQueuedHistoryItem({
    required this.index,
    required this.request,
  });

  final int index;
  final _QueuedGenerationRequest request;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: ValueKey('workbench-history-queued-${request.id}'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: Container(
              width: 48,
              height: 48,
              color: const Color(0xFFF3F4F6),
              child: const Icon(
                Icons.schedule_outlined,
                size: 18,
                color: WorkbenchTokens.muted,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  request.summary.isNotEmpty ? request.summary : request.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
                Text(
                  '排队中 · #${index + 1} · ${request.label}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: WorkbenchTokens.muted,
                  ),
                ),
              ],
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
    this.isLive = false,
    this.livePreview,
    this.onSendToObfuscation,
    this.botSubmenu,
    this.onImportMetadata,
    this.comparison,
    this.onPlaceOnCanvas,
  });

  final ComfyUIGenerationRecord record;
  final String status;
  final bool selected;
  final VoidCallback? onSelect;
  final bool isLive;
  final Uint8List? livePreview;
  final VoidCallback? onSendToObfuscation;
  final WorkbenchBotSubmenuConfig? botSubmenu;
  final VoidCallback? onImportMetadata;
  final WorkbenchCompareActions? comparison;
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
    final durationLabel = switch (record.durationMs) {
      final int ms when ms > 0 =>
        ms >= 60000
            ? '${ms ~/ 60000}m ${((ms % 60000) / 1000).round().toString().padLeft(2, '0')}s'
            : '${(ms / 1000).toStringAsFixed(1)}s',
      _ => null,
    };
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
                  botSubmenu: botSubmenu,
                  onImportMetadata: onImportMetadata,
                  comparison: comparison,
                  onPlaceOnCanvas: onPlaceOnCanvas,
                ),
              ),
        child: InkWell(
          onTap: onSelect,
          child: Row(
            children: [
              SizedBox.square(
                dimension: 48,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: ColoredBox(
                        color: _workbenchCanvasColor,
                        child: isLive && livePreview != null
                            ? Image.memory(
                                livePreview!,
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                              )
                            : path == null
                            ? Icon(
                                isLive
                                    ? Icons.hourglass_top_outlined
                                    : record.status ==
                                          ComfyUIGenerationStatus.completed
                                    ? Icons.broken_image_outlined
                                    : Icons.history,
                                size: 18,
                                color: isLive ? WorkbenchTokens.accent : null,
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
                    if (comparison?.pinned == true ||
                        comparison?.grouped == true)
                      Positioned(
                        bottom: 2,
                        left: 2,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: WorkbenchTokens.accent,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            child: Text(
                              [
                                if (comparison?.pinned == true) 'A',
                                if (comparison?.grouped == true) '✓',
                              ].join(' '),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (durationLabel != null)
                      Positioned(
                        top: 2,
                        left: 2,
                        child: Container(
                          key: ValueKey(
                            'workbench-history-duration-${record.taskId}',
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xB8111827),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            durationLabel,
                            style: const TextStyle(
                              fontSize: 9,
                              height: 1.0,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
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
                        color: isLive
                            ? WorkbenchTokens.accent
                            : theme.colorScheme.onSurfaceVariant,
                        fontWeight: isLive ? FontWeight.w600 : null,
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

class _LeftRailTabButton extends StatelessWidget {
  const _LeftRailTabButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 34,
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(icon, size: 17, color: colors.onSurfaceVariant),
                  if (badgeCount > 0)
                    Positioned(
                      right: -6,
                      top: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 3,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: WorkbenchTokens.accent,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '$badgeCount',
                          style: const TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                            height: 1.0,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                label.length > 2 ? label.substring(0, 2) : label,
                style: UiText.sans(
                  9.5,
                  weight: FontWeight.w500,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DrawerTabChip extends StatelessWidget {
  const _DrawerTabChip({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? WorkbenchTokens.accent : WorkbenchTokens.muted;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? WorkbenchTokens.accent.withValues(alpha: .10)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Tooltip(
                message: label,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: UiText.sans(
                    12,
                    weight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected
                        ? WorkbenchTokens.accent
                        : WorkbenchTokens.ink,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
