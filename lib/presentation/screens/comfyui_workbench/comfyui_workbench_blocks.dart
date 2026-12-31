part of 'comfyui_workbench.dart';

class _PromptBlockEdit {
  const _PromptBlockEdit(
    this.controller,
    this.before,
    this.after,
    this.beforeFrozen,
    this.beforeLeading,
    this.afterFrozenCount,
    this.roleId,
  );

  final WorkbenchPromptController controller;
  final TextEditingValue before, after;
  final List<ComfyUIPromptBlock> beforeFrozen;
  final int beforeLeading;
  final int afterFrozenCount;
  final String? roleId;
}

typedef _SummarizeBlockTitle =
    Future<String?> Function(String promptText, {required bool isNegative});

String _blockCategoryLabel(
  AppLocalizations l10n,
  ComfyUIBlockCategory category,
) => switch (category) {
  ComfyUIBlockCategory.quality => l10n.wbBlockQuality,
  ComfyUIBlockCategory.photography => l10n.wbBlockPhotography,
  ComfyUIBlockCategory.lighting => l10n.wbBlockLighting,
};

extension _WorkbenchBlocks on ComfyUIWorkbenchState {
  WorkbenchPromptController _rolePrompt(ComfyUIPromptRole role) => _rolePrompts
      .putIfAbsent(role.id, () => WorkbenchPromptController(text: role.text));

  void _resetRolePrompts() {
    final old = _rolePrompts.values.toList();
    _rolePrompts.clear();
    _blockUndo = null;
    _lastBlockTarget = null;
    _libraryTarget = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final controller in old) {
        controller.dispose();
      }
    });
  }

  List<Widget> _blockActions(
    String label,
    WorkbenchPromptController controller, {
    String? roleId,
  }) {
    final l10n = context.l10n;
    final undo = _blockUndo;
    return [
      if (undo != null &&
          identical(undo.controller, controller) &&
          undo.after.text == controller.text &&
          controller.frozenBlocks.length == undo.afterFrozenCount)
        _compactIconButton(
          key: const ValueKey('workbench-undo-block'),
          tooltip: l10n.wbBlockUndo,
          onPressed: () {
            controller.replaceFrozenBlocks(
              undo.beforeFrozen,
              leading: undo.beforeLeading,
            );
            _applyBlockValue(controller, undo.before, undo.roleId);
            _edit(() => _blockUndo = null);
          },
          icon: const Icon(Icons.undo, size: 16),
        ),
      Builder(
        builder: (buttonContext) => _compactIconButton(
          key: ValueKey('workbench-blocks-${roleId ?? 'prompt'}'),
          tooltip: l10n.wbPromptBlocks,
          onPressed: () => _pickBlock(buttonContext, label, controller, roleId),
          icon: const Icon(Icons.dashboard_customize_outlined, size: 17),
        ),
      ),
    ];
  }

  Future<void> _pickBlock(
    BuildContext anchorContext,
    String label,
    WorkbenchPromptController controller,
    String? roleId,
  ) async {
    final before = controller.value;
    final revision = _formDraftVersion;
    final navigator = Navigator.of(context, rootNavigator: true);
    final overlayBox =
        navigator.overlay?.context.findRenderObject() as RenderBox?;
    final buttonBox = anchorContext.findRenderObject() as RenderBox?;
    Rect? anchorRect;
    if (overlayBox != null && buttonBox != null && buttonBox.hasSize) {
      final topLeft = overlayBox.globalToLocal(
        buttonBox.localToGlobal(Offset.zero),
      );
      anchorRect = topLeft & buttonBox.size;
    }
    final block = await navigator.push<_BlockPick>(
      _AnchoredBlocksPopoverRoute(
        anchorRect: anchorRect,
        barrierLabelText: MaterialLocalizations.of(
          context,
        ).modalBarrierDismissLabel,
        builder: (_) => _WorkbenchBlockLibrary(
          store: widget.store,
          target: label,
          initialPolarity: identical(controller, _negative)
              ? ComfyUIBlockPolarity.negative
              : ComfyUIBlockPolarity.positive,
          initialCardSize: _preferences.promptBlockCardSize,
          onCardSizeChanged: (size) => _updateWorkbenchPreferences(
            (prefs) => prefs.copyWith(promptBlockCardSize: size),
          ),
          onSummarizeTitle: (text, {required isNegative}) =>
              _penna.summarizeBlockTitle(text, isNegative: isNegative),
        ),
      ),
    );
    if (!mounted ||
        block == null ||
        revision != _formDraftVersion ||
        (roleId != null && !identical(_rolePrompts[roleId], controller)) ||
        controller.text != before.text) {
      return;
    }
    _insertBlocks(controller, before, roleId, [
      block.block,
    ], trailing: block.trailing);
  }

  void _insertBlocks(
    WorkbenchPromptController controller,
    TextEditingValue before,
    String? roleId,
    List<ComfyUIPromptBlock> blocks, {
    bool trailing = false,
  }) {
    final beforeLeading = controller.leadingCount;
    final beforeFrozen = List<ComfyUIPromptBlock>.of(controller.frozenBlocks);
    var added = 0;
    final isNegController = identical(controller, _negative);
    for (final block in blocks) {
      final text = block.effectiveText.trim().isNotEmpty
          ? block.effectiveText
          : (isNegController && block.negative.isNotEmpty
                ? block.negative.join(', ')
                : block.effectiveText);
      if (text.trim().isEmpty) continue;
      controller.addFrozenBlock(
        block.patch({
          'text': text,
          if (isNegController) 'polarity': ComfyUIBlockPolarity.negative.name,
        }),
        trailing: trailing,
      );
      added++;
    }
    if (added == 0) return;
    if (roleId != null) {
      final index = _roles.indexWhere((item) => item.id == roleId);
      if (index >= 0) _updateRole(index, text: controller.expandedText);
    }
    _edit(
      () => _blockUndo = _PromptBlockEdit(
        controller,
        before,
        controller.value,
        beforeFrozen,
        beforeLeading,
        controller.frozenBlocks.length,
        roleId,
      ),
    );
  }

  void _changeFrozen(
    WorkbenchPromptController controller,
    VoidCallback change,
  ) {
    final before = controller.frozenBlocks;
    final leading = controller.leadingCount;
    final value = controller.value;
    _edit(() {
      change();
      _blockUndo = _PromptBlockEdit(
        controller,
        value,
        controller.value,
        before,
        leading,
        controller.frozenBlocks.length,
        null,
      );
    });
  }

  void _applyBlockValue(
    WorkbenchPromptController controller,
    TextEditingValue value,
    String? roleId,
  ) {
    controller.value = value;
    if (roleId == null) return;
    final index = _roles.indexWhere((item) => item.id == roleId);
    if (index >= 0) _updateRole(index, text: controller.expandedText);
  }
}

typedef _BlockPick = ({ComfyUIPromptBlock block, bool trailing});

class _AnchoredBlocksPopoverRoute extends PopupRoute<_BlockPick> {
  _AnchoredBlocksPopoverRoute({
    required this.anchorRect,
    required this.barrierLabelText,
    required this.builder,
  });

  final Rect? anchorRect;
  final String barrierLabelText;
  final WidgetBuilder builder;

  @override
  Color? get barrierColor => Colors.black.withValues(alpha: .08);

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => barrierLabelText;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: true,
        child: CustomSingleChildLayout(
          delegate: _AnchoredPopoverDelegate(anchorRect),
          child: Material(
            key: const ValueKey('workbench-blocks-popover'),
            color: WorkbenchTokens.card,
            surfaceTintColor: Colors.transparent,
            elevation: 10,
            shadowColor: Colors.black.withValues(alpha: .16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: WorkbenchTokens.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: builder(context),
          ),
        ),
      ),
    );
  }
}

class _AnchoredPopoverDelegate extends SingleChildLayoutDelegate {
  const _AnchoredPopoverDelegate(this.anchorRect);

  final Rect? anchorRect;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxW = (constraints.maxWidth - 24).clamp(320.0, 620.0);
    final maxH = (constraints.maxHeight - 24).clamp(300.0, 520.0);
    return BoxConstraints(
      minWidth: 320,
      maxWidth: maxW,
      minHeight: 300,
      maxHeight: maxH,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const pad = 12.0;
    final rect = anchorRect;
    if (rect == null) {
      return Offset(
        ((size.width - childSize.width) / 2).clamp(pad, double.infinity),
        ((size.height - childSize.height) / 2).clamp(pad, double.infinity),
      );
    }
    var x = rect.right + 10;
    if (x + childSize.width + pad > size.width) {
      x = rect.left;
    }
    x = x.clamp(
      pad,
      (size.width - childSize.width - pad).clamp(pad, double.infinity),
    );
    final y = rect.top.clamp(
      pad,
      (size.height - childSize.height - pad).clamp(pad, double.infinity),
    );
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(covariant _AnchoredPopoverDelegate oldDelegate) =>
      anchorRect != oldDelegate.anchorRect;
}

class _WorkbenchBlockLibrary extends StatefulWidget {
  const _WorkbenchBlockLibrary({
    required this.store,
    required this.target,
    required this.initialPolarity,
    required this.initialCardSize,
    required this.onCardSizeChanged,
    this.onSummarizeTitle,
  });

  final ComfyUIWorkbenchStore store;
  final String target;
  final ComfyUIBlockPolarity initialPolarity;
  final double initialCardSize;
  final ValueChanged<double> onCardSizeChanged;
  final _SummarizeBlockTitle? onSummarizeTitle;

  @override
  State<_WorkbenchBlockLibrary> createState() => _WorkbenchBlockLibraryState();
}

class _WorkbenchBlockLibraryState extends State<_WorkbenchBlockLibrary> {
  List<ComfyUIPromptBlock>? _blocks;
  late final _PickerFolders _folders;
  String? _folderScope;
  late ComfyUIBlockPolarity _polarity = widget.initialPolarity;
  late double _cardSize = widget.initialCardSize.clamp(112.0, 240.0);
  ComfyUIBlockCategory? _category;
  String _query = '';
  bool _error = false, _saving = false;
  bool _trailing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final blocks = await widget.store.loadPromptBlocks();
      final org = await widget.store.loadBlockOrganization();
      if (mounted) {
        setState(() {
          _folders = _PickerFolders(org, blocks: true);
          _blocks = blocks;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = true);
    }
  }

  Future<void> _editBlock([ComfyUIPromptBlock? old]) async {
    final blocks = _blocks;
    if (blocks == null || _saving) return;
    final result = await showDialog<ComfyUIPromptBlock>(
      context: context,
      builder: (_) => _WorkbenchBlockEditor(
        old: old,
        folders: _folders,
        initialFolder: old == null ? _folderScope : old.folder,
        category: _category,
        polarity: old?.polarity ?? _polarity,
        onSummarizeTitle: widget.onSummarizeTitle,
      ),
    );
    if (!mounted || result == null) return;
    final next = [
      for (final block in blocks) block.id == result.id ? result : block,
      if (old == null) result,
    ];
    setState(() {
      _saving = true;
      _error = false;
      _polarity = result.polarity;
      if (!_folders.matches(result.folder, _folderScope)) {
        _folderScope = result.folder ?? '';
      }
    });
    try {
      await widget.store.savePromptBlocks(next);
      if (mounted) setState(() => _blocks = next);
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteBlock(ComfyUIPromptBlock target) async {
    final blocks = _blocks;
    if (blocks == null || _saving) return;
    final next = [
      for (final block in blocks)
        if (block.id != target.id) block,
    ];
    setState(() {
      _saving = true;
      _error = false;
    });
    try {
      await widget.store.savePromptBlocks(next);
      if (mounted) setState(() => _blocks = next);
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final query = _query.trim().toLowerCase();
    final visible = (_blocks ?? const <ComfyUIPromptBlock>[])
        .where(
          (block) =>
              block.polarity == _polarity &&
              _folders.matches(block.folder, _folderScope) &&
              (_category == null || block.category == _category) &&
              (block.name.toLowerCase().contains(query) ||
                  block.effectiveText.toLowerCase().contains(query)),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            spacing: 8,
            children: [
              const Icon(
                Icons.dashboard_customize_outlined,
                size: 16,
                color: WorkbenchTokens.accent,
              ),
              Expanded(
                child: Text(
                  l10n.wbPromptBlocks,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: UiText.sans(
                    13,
                    weight: FontWeight.w600,
                    color: WorkbenchTokens.ink,
                  ),
                ),
              ),
              for (final tail in [false, true])
                Tooltip(
                  message: tail ? '添加到正文后' : '添加到正文前',
                  child: ChoiceChip(
                    key: ValueKey(
                      tail ? 'workbench-pick-tail' : 'workbench-pick-head',
                    ),
                    selected: tail == _trailing,
                    showCheckmark: false,
                    selectedColor: _blockTint(tail),
                    label: Text(
                      tail ? '↓ 后置' : '↑ 前置',
                      style: UiText.sans(12, color: _blockInk(tail)),
                    ),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: (_) => setState(() => _trailing = tail),
                  ),
                ),
              FilledButton.icon(
                key: const ValueKey('workbench-block-new'),
                onPressed: _blocks == null || _saving ? null : _editBlock,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.add, size: 15),
                label: Text(l10n.wbBlockNew, style: UiText.sans(12)),
              ),
              IconButton(
                tooltip: l10n.common_close,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close, size: 17),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: WorkbenchTokens.border),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Row(
                spacing: 8,
                children: [
                  UiSegmented<ComfyUIBlockPolarity>(
                    values: ComfyUIBlockPolarity.values,
                    selected: _polarity,
                    labelOf: (p) => p == ComfyUIBlockPolarity.negative
                        ? l10n.wbNegative
                        : l10n.wbPositive,
                    onChanged: (p) => setState(() => _polarity = p),
                  ),
                  if (_blocks != null && _folders.names.isNotEmpty)
                    Flexible(
                      child: _folderSelector(
                        id: 'block-folder-filter',
                        folders: _folders,
                        selected: _folderScope,
                        onChanged: (v) => setState(() => _folderScope = v),
                      ),
                    ),
                  Expanded(
                    child: WorkbenchLabeledField(
                      fieldKey: const ValueKey('workbench-block-search'),
                      hintText: l10n.wbBlockSearch,
                      prefixIcon: const Icon(Icons.search, size: 16),
                      onChanged: (value) => setState(() => _query = value),
                    ),
                  ),
                ],
              ),
              Row(
                spacing: 8,
                children: [
                  SizedBox(
                    width: 120,
                    child: DropdownButton<ComfyUIBlockCategory?>(
                      key: const ValueKey('workbench-block-filter'),
                      isExpanded: true,
                      isDense: true,
                      value: _category,
                      items: [
                        DropdownMenuItem(
                          value: null,
                          child: Text(
                            l10n.wbGalleryAll,
                            style: UiText.sans(12),
                          ),
                        ),
                        for (final category in ComfyUIBlockCategory.values)
                          DropdownMenuItem(
                            value: category,
                            child: Text(
                              _blockCategoryLabel(l10n, category),
                              style: UiText.sans(12),
                            ),
                          ),
                      ],
                      onChanged: (value) => setState(() => _category = value),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '大小',
                    style: UiText.sans(11.5, color: WorkbenchTokens.muted),
                  ),
                  SizedBox(
                    width: 110,
                    child: Slider(
                      key: const ValueKey('workbench-block-card-size'),
                      min: 112,
                      max: 240,
                      value: _cardSize,
                      onChanged: (v) => setState(() => _cardSize = v),
                      onChangeEnd: widget.onCardSizeChanged,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_error)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              l10n.wbSettingsError,
              style: UiText.sans(12, color: WorkbenchTokens.danger),
            ),
          ),
        Expanded(
          child: _blocks == null && !_error
              ? const Center(child: CircularProgressIndicator())
              : visible.isEmpty
              ? Center(
                  child: Text(
                    l10n.wbBlockEmpty,
                    style: UiText.sans(12.5, color: WorkbenchTokens.muted),
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: _cardSize,
                    mainAxisExtent: _cardSize * 0.94,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final block = visible[index];
                    return _PromptBlockCard(
                      key: ValueKey('workbench-block-${block.id}'),
                      block: block,
                      onTap: _saving
                          ? null
                          : () => Navigator.pop(context, (
                              block: block,
                              trailing: _trailing,
                            )),
                      onEdit: _saving ? null : () => _editBlock(block),
                      onDelete: _saving ? null : () => _deleteBlock(block),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _PromptBlockCard extends StatelessWidget {
  const _PromptBlockCard({
    super.key,
    required this.block,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final ComfyUIPromptBlock block;
  final VoidCallback? onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isNeg = block.isNegative;
    final borderColor = isNeg
        ? const Color(0xFFEF4444)
        : WorkbenchTokens.border;
    final previewPath = block.previewPath?.trim();
    final hasImage =
        previewPath != null &&
        previewPath.isNotEmpty &&
        File(previewPath).existsSync();
    return Tooltip(
      message: block.effectiveText,
      child: Material(
        key: ValueKey('workbench-block-surface-${block.id}'),
        color: isNeg ? const Color(0xFFFFFBFB) : WorkbenchTokens.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(color: borderColor, width: isNeg ? 1.8 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: hasImage
                        ? const Color(0xFFF3F4F6)
                        : const Color(0xFFFAFAFA),
                    border: Border(
                      bottom: BorderSide(
                        color: isNeg
                            ? const Color(0xFFFCA5A5)
                            : WorkbenchTokens.rowDivider,
                      ),
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (hasImage)
                        Image.file(
                          File(previewPath),
                          fit: BoxFit.cover,
                          cacheWidth: 360,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      Positioned(
                        left: 5,
                        top: 5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: isNeg
                                ? const Color(0xFFEF4444).withValues(alpha: .9)
                                : WorkbenchTokens.accent.withValues(alpha: .88),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            isNeg ? '负面' : '正面',
                            style: UiText.sans(
                              9.5,
                              weight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 3,
                        top: 3,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 2,
                          children: [
                            _CardMiniAction(
                              tooltip: l10n.wbBlockEdit,
                              icon: Icons.edit_outlined,
                              onTap: onEdit,
                            ),
                            _CardMiniAction(
                              tooltip: l10n.common_delete,
                              icon: Icons.close,
                              onTap: onDelete,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                child: Text(
                  block.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: UiText.sans(
                    12,
                    weight: FontWeight.w600,
                    color: isNeg
                        ? const Color(0xFF991B1B)
                        : WorkbenchTokens.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardMiniAction extends StatelessWidget {
  const _CardMiniAction({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: .42),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Icon(icon, size: 12, color: Colors.white),
        ),
      ),
    );
  }
}

class _WorkbenchBlockEditor extends StatefulWidget {
  final _PickerFolders folders;
  final String? initialFolder;
  const _WorkbenchBlockEditor({
    required this.folders,
    required this.initialFolder,
    required this.old,
    required this.category,
    required this.polarity,
    this.onSummarizeTitle,
  });

  final ComfyUIPromptBlock? old;
  final ComfyUIBlockCategory? category;
  final ComfyUIBlockPolarity polarity;
  final _SummarizeBlockTitle? onSummarizeTitle;

  @override
  State<_WorkbenchBlockEditor> createState() => _WorkbenchBlockEditorState();
}

class _WorkbenchBlockEditorState extends State<_WorkbenchBlockEditor> {
  late final TextEditingController _nameCtrl = TextEditingController(
    text: widget.old?.name ?? '',
  );
  late String _text = widget.old?.effectiveText ?? '';
  late ComfyUIBlockCategory _category =
      widget.old?.category ?? widget.category ?? ComfyUIBlockCategory.quality;
  late ComfyUIBlockPolarity _polarity = widget.old?.polarity ?? widget.polarity;
  late String? _folder = widget.initialFolder == ''
      ? null
      : widget.initialFolder;
  late String? _previewPath = widget.old?.previewPath;
  bool _aiAutoSummarize = true;
  bool _summarizing = false;
  String? _aiHint;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _summarize() async {
    final summarize = widget.onSummarizeTitle;
    if (_summarizing || summarize == null || _text.trim().isEmpty) return;
    setState(() {
      _summarizing = true;
      _aiHint = null;
    });
    String? result;
    try {
      result = await summarize(
        _text,
        isNegative: _polarity == ComfyUIBlockPolarity.negative,
      );
    } on FormatException catch (error) {
      if (mounted) {
        setState(() {
          _summarizing = false;
          _aiHint = error.message;
        });
      }
      return;
    }
    final title = result;
    if (!mounted) return;
    setState(() {
      _summarizing = false;
      if (title != null && title.isNotEmpty) {
        _nameCtrl.text = title;
      } else {
        _aiHint = '轻量化总结未返回（请检查 Agent 模型或网络），可直接填写名称';
      }
    });
  }

  Future<void> _pickPreviewImage() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      dialogTitle: '选择提示词积木预览图',
    );
    final path = picked?.files.singleOrNull?.path;
    if (path != null && path.trim().isNotEmpty && mounted) {
      setState(() => _previewPath = path.trim());
    }
  }

  Future<void> _save() async {
    if (_text.trim().isEmpty) return;
    if (_nameCtrl.text.trim().isEmpty &&
        _aiAutoSummarize &&
        widget.onSummarizeTitle != null) {
      await _summarize();
    }
    if (!mounted) return;
    var finalName = _nameCtrl.text.trim();
    if (finalName.isEmpty) {
      final cleaned = _text.trim().replaceAll(RegExp(r'\s+'), ' ');
      finalName = cleaned.length > 14
          ? '${cleaned.substring(0, 14)}…'
          : cleaned;
    }
    final isNeg = _polarity == ComfyUIBlockPolarity.negative;
    final saved =
        widget.old?.patch({
          'folder': _folder,
          'category': _category.name,
          'polarity': _polarity.name,
          'preview_path': _previewPath,
          'name': finalName,
          'text': _text,
          'negative': isNeg ? <String>[_text] : const <String>[],
          'atoms': null,
          'updated': DateTime.now().toIso8601String(),
        }) ??
        ComfyUIPromptBlock(
          id: const Uuid().v4(),
          folder: _folder,
          category: _category,
          polarity: _polarity,
          previewPath: _previewPath,
          name: finalName,
          text: _text,
          negative: isNeg ? [_text] : const [],
        );
    Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isNeg = _polarity == ComfyUIBlockPolarity.negative;
    final canSave =
        !_summarizing &&
        _text.trim().isNotEmpty &&
        (_nameCtrl.text.trim().isNotEmpty || _aiAutoSummarize);
    return AlertDialog(
      title: Text(widget.old == null ? l10n.wbBlockNew : l10n.wbBlockEdit),
      content: SizedBox(
        width: 450,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 6,
                children: [
                  Text(
                    '分类',
                    style: UiText.sans(12, color: WorkbenchTokens.muted),
                  ),
                  UiSegmented<ComfyUIBlockPolarity>(
                    values: ComfyUIBlockPolarity.values,
                    selected: _polarity,
                    labelOf: (p) => p == ComfyUIBlockPolarity.negative
                        ? l10n.wbNegative
                        : l10n.wbPositive,
                    onChanged: (p) => setState(() => _polarity = p),
                  ),
                ],
              ),
              if (widget.folders.names.isNotEmpty)
                Row(
                  children: [
                    Text(
                      '文件夹',
                      style: UiText.sans(12, color: WorkbenchTokens.muted),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _folderSelector(
                        id: 'block-editor-folder',
                        folders: widget.folders,
                        selected: _folder,
                        editing: true,
                        onChanged: (v) =>
                            setState(() => _folder = v == '' ? null : v),
                      ),
                    ),
                  ],
                ),
              Container(
                decoration: isNeg
                    ? BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: const Color(0xFFEF4444),
                          width: 1.5,
                        ),
                      )
                    : null,
                child: WorkbenchLabeledField(
                  fieldKey: const ValueKey('workbench-block-text'),
                  initialValue: _text,
                  minLines: 3,
                  maxLines: 6,
                  label: l10n.wbBlockText,
                  onChanged: (value) => setState(() => _text = value),
                ),
              ),
              if (widget.onSummarizeTitle != null)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    Checkbox(
                      key: const ValueKey('workbench-block-ai-summary-toggle'),
                      value: _aiAutoSummarize,
                      onChanged: (v) =>
                          setState(() => _aiAutoSummarize = v != false),
                    ),
                    GestureDetector(
                      onTap: () =>
                          setState(() => _aiAutoSummarize = !_aiAutoSummarize),
                      child: Text(
                        '保存时自动使用 AI 轻量化总结名称',
                        style: UiText.sans(11.5, color: WorkbenchTokens.ink),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('workbench-block-ai-summary-btn'),
                      onPressed: _summarizing || _text.trim().isEmpty
                          ? null
                          : _summarize,
                      icon: _summarizing
                          ? const SizedBox.square(
                              dimension: 13,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_awesome, size: 14),
                      label: Text(_summarizing ? '总结中…' : 'AI 轻量化总结'),
                    ),
                  ],
                ),
              if (_aiHint != null)
                Text(
                  _aiHint!,
                  style: UiText.sans(11, color: WorkbenchTokens.danger),
                ),
              TextField(
                key: const ValueKey('workbench-block-name'),
                controller: _nameCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: l10n.wbBlockName,
                  hintText: _aiAutoSummarize ? '可留空由 AI 自动命名，也可手动输入' : null,
                ),
              ),
              Row(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('workbench-block-pick-image'),
                    onPressed: _pickPreviewImage,
                    icon: const Icon(Icons.image_outlined, size: 15),
                    label: Text(_previewPath == null ? '选择预览图（可选）' : '更换预览图'),
                  ),
                  if (_previewPath != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.file(
                        File(_previewPath!),
                        width: 32,
                        height: 32,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _previewPath = null),
                      child: const Text('清除留空'),
                    ),
                  ],
                ],
              ),
              DropdownButton<ComfyUIBlockCategory>(
                key: const ValueKey('workbench-block-category'),
                isExpanded: true,
                value: _category,
                items: [
                  for (final category in ComfyUIBlockCategory.values)
                    DropdownMenuItem(
                      value: category,
                      child: Text(_blockCategoryLabel(l10n, category)),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _category = value);
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.common_cancel),
        ),
        FilledButton(
          key: const ValueKey('workbench-block-save'),
          onPressed: canSave ? () => unawaited(_save()) : null,
          child: Text(l10n.common_save),
        ),
      ],
    );
  }
}

// null 为全部，空字符串为未分类；文件夹关联始终使用管理页的 ID。
class _PickerFolders {
  _PickerFolders(Map org, {bool blocks = false}) {
    final rows = org[blocks ? 'groups' : 'folders'];
    if (rows is! List) return;
    for (final row in rows.whereType<Map>()) {
      final id = row['id'], name = row['name'];
      if (row['collection'] == true ||
          id is! String ||
          id.isEmpty ||
          name is! String) {
        continue;
      }
      names[id] = name;
      if (blocks && row['parent'] is String) {
        parents[id] = row['parent'] as String;
      }
    }
    for (final id in names.keys) {
      final path = <String>{};
      String? at = id;
      while (at != null && names.containsKey(at) && path.add(at)) {
        at = parents[at];
      }
      ancestors[id] = path;
      labels[id] = path
          .toList()
          .reversed
          .map((part) => names[part])
          .join(' / ');
    }
  }
  final names = <String, String>{},
      parents = <String, String>{},
      labels = <String, String>{};
  final ancestors = <String, Set<String>>{};
  bool matches(String? folder, String? scope) =>
      scope == null ||
      (scope.isEmpty
          ? !names.containsKey(folder)
          : ancestors[folder]?.contains(scope) == true);
}

Widget _folderSelector({
  required String id,
  required _PickerFolders folders,
  required String? selected,
  required ValueChanged<String?> onChanged,
  bool editing = false,
}) {
  final values = <String?, String>{
    if (!editing) null: '全部文件夹',
    '': '未分类',
    ...folders.labels,
  };
  final value = editing && !folders.names.containsKey(selected) ? '' : selected;
  return DropdownButtonHideUnderline(
    child: DropdownButton<String>(
      key: ValueKey(id),
      isDense: true,
      isExpanded: true,
      value: value ?? "@all",
      hint: const Text('全部文件夹', overflow: TextOverflow.ellipsis),
      menuMaxHeight: 360,
      items: [
        for (final entry in values.entries)
          DropdownMenuItem<String>(
            value: entry.key ?? '@all',
            child: Row(
              children: [
                Icon(
                  entry.key == null
                      ? Icons.folder_copy_outlined
                      : Icons.folder_outlined,
                  size: 16,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Tooltip(
                    message: entry.value,
                    child: Text(
                      entry.value,
                      style: UiText.sans(12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
      onChanged: (v) => onChanged(v == '@all' ? null : v),
    ),
  );
}
