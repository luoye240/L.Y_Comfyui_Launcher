part of 'comfyui_workbench.dart';

class _ObfuscationItem {
  _ObfuscationItem({
    required this.name,
    required this.inputBytes,
    this.sourcePath,
  });

  final String name;
  final Uint8List inputBytes;
  final String? sourcePath;
  ComfyUIObfuscatedImage? output;
  String? error;
  bool processing = true;
}

class _WorkbenchObfuscationPage extends StatefulWidget {
  const _WorkbenchObfuscationPage({
    super.key,
    this.active = true,
    this.takePendingInputs,
    this.botSubmenuForBytes,
  });

  final bool active;
  final List<({String name, Uint8List bytes, String? path})> Function()?
  takePendingInputs;
  final WorkbenchBotSubmenuConfig? Function(Uint8List bytes)?
  botSubmenuForBytes;

  @override
  State<_WorkbenchObfuscationPage> createState() =>
      _WorkbenchObfuscationPageState();
}

enum _ToolPage { original, lens, mask, prism }

class _WorkbenchObfuscationPageState extends State<_WorkbenchObfuscationPage> {
  final _pageFocus = FocusNode(debugLabel: 'workbench-obfuscation-focus');
  final _items = <_ObfuscationItem>[];
  int _selected = 0;
  ComfyUIObfuscationMode _mode = ComfyUIObfuscationMode.auto;
  _ToolPage _tool = _ToolPage.original;
  final _loaded = <_ToolPage>{};
  void _selectTool(_ToolPage page) => setState(() {
    _tool = page;
    _loaded.add(page);
  });
  bool _dragOver = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      consumePendingInputs();
      if (widget.active) _pageFocus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant _WorkbenchObfuscationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        consumePendingInputs();
        _pageFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _pageFocus.dispose();
    super.dispose();
  }

  void consumePendingInputs() {
    final pending = widget.takePendingInputs?.call() ?? const [];
    if (pending.isNotEmpty) {
      if (_tool != _ToolPage.original) _selectTool(_ToolPage.original);
      unawaited(_addInputs(pending));
    }
  }

  void pasteFromClipboardShortcut() {
    if (widget.active && _tool == _ToolPage.original) {
      unawaited(_pasteFromClipboard());
    }
  }

  _ObfuscationItem? get _current =>
      _items.isEmpty ? null : _items[_selected.clamp(0, _items.length - 1)];

  Future<void> _addInputs(
    List<({String name, Uint8List bytes, String? path})> inputs,
  ) async {
    if (inputs.isEmpty) return;
    final added = [
      for (final input in inputs)
        _ObfuscationItem(
          name: input.name,
          inputBytes: input.bytes,
          sourcePath: input.path,
        ),
    ];
    final startIndex = _items.length;
    setState(() {
      _items.addAll(added);
      _selected = startIndex;
    });
    final gen = _generation;
    for (final item in added) {
      await _processItem(item, gen);
    }
  }

  Future<void> _processItem(_ObfuscationItem item, int gen) async {
    try {
      final result = await processComfyUIObfuscatedImage(
        item.inputBytes,
        mode: _mode,
      );
      if (!mounted || gen != _generation) return;
      setState(() {
        item.output = result;
        item.error = null;
        item.processing = false;
      });
    } catch (error) {
      if (!mounted || gen != _generation) return;
      setState(() {
        item.output = null;
        item.error = error.toString();
        item.processing = false;
      });
    }
  }

  Future<void> _changeMode(ComfyUIObfuscationMode next) async {
    if (_mode == next) return;
    final gen = ++_generation;
    setState(() {
      _mode = next;
      for (final item in _items) {
        item.processing = true;
        item.error = null;
      }
    });
    for (final item in _items.toList()) {
      await _processItem(item, gen);
    }
  }

  Future<void> _pickFiles() async {
    final l10n = context.l10n;
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: l10n.wbObfuscationPickFiles,
      type: FileType.image,
      allowMultiple: true,
    );
    if (!mounted || picked == null) return;
    final inputs = <({String name, Uint8List bytes, String? path})>[];
    for (final file in picked.files) {
      final path = file.path;
      Uint8List? bytes = file.bytes;
      if (bytes == null && path != null) {
        bytes = await File(path).readAsBytes();
      }
      if (bytes != null) {
        inputs.add((name: file.name, bytes: bytes, path: path));
      }
    }
    if (!mounted) return;
    await _addInputs(inputs);
  }

  Future<void> _pasteFromClipboard() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.clipboard_unsupportedPlatform)),
      );
      return;
    }
    try {
      final reader = await clipboard.read();
      final inputs = <({String name, Uint8List bytes, String? path})>[];
      for (final item in reader.items) {
        final data = await DroppedFileReader.read(
          item,
          allowVibeFiles: false,
          allowRemoteImages: false,
          logTag: 'WorkbenchObfuscationPaste',
        );
        if (data != null && data.bytes.isNotEmpty) {
          inputs.add((
            name: data.fileName,
            bytes: data.bytes,
            path: data.sourcePath,
          ));
        }
      }
      if (!mounted) return;
      if (inputs.isEmpty) {
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.wbObfuscationEmptyClipboard)),
        );
        return;
      }
      await _addInputs(inputs);
    } catch (_) {
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.wbObfuscationEmptyClipboard)),
      );
    }
  }

  Future<void> _handleDrop(PerformDropEvent event) async {
    setState(() => _dragOver = false);
    final futures = <Future<DroppedFileData?>>[];
    for (final item in event.session.items) {
      final reader = item.dataReader;
      if (reader == null) continue;
      futures.add(
        DroppedFileReader.read(
          reader,
          allowVibeFiles: false,
          allowRemoteImages: true,
          logTag: 'WorkbenchObfuscationDrop',
        ),
      );
    }
    final dropped = await Future.wait(futures);
    if (!mounted) return;
    final inputs = [
      for (final data in dropped)
        if (data != null && data.bytes.isNotEmpty)
          (name: data.fileName, bytes: data.bytes, path: data.sourcePath),
    ];
    await _addInputs(inputs);
  }

  Future<void> _copyResult(_ObfuscationItem item) async {
    final output = item.output;
    if (output == null) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await writeImageBytesToClipboardAsPng(output.pngBytes);
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.wbObfuscationCopied)),
      );
    } catch (error) {
      messenger?.showSnackBar(
        SnackBar(content: Text('${l10n.wbCopyImageFailed}: $error')),
      );
    }
  }

  Future<void> _saveCurrent(_ObfuscationItem item) async {
    final output = item.output;
    if (output == null) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final stem = p.basenameWithoutExtension(item.name);
    final suffix = output.action == ComfyUIObfuscationAction.deobfuscated
        ? '_deobf'
        : '_obf';
    final path = await FilePicker.platform.saveFile(
      dialogTitle: l10n.wbObfuscationSaveResult,
      fileName: '$stem$suffix.png',
      type: FileType.custom,
      allowedExtensions: const ['png'],
    );
    if (path == null) return;
    final outPath = path.toLowerCase().endsWith('.png') ? path : '$path.png';
    await File(outPath).writeAsBytes(output.pngBytes);
    if (!mounted) return;
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.wbObfuscationSaved(1))),
    );
  }

  Future<void> _saveAll() async {
    final ready = [
      for (final item in _items)
        if (item.output != null) item,
    ];
    if (ready.isEmpty) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final folder = await FilePicker.platform.getDirectoryPath(
      dialogTitle: l10n.wbObfuscationSaveAll,
    );
    if (folder == null) return;
    var count = 0;
    for (final item in ready) {
      final output = item.output!;
      final stem = p.basenameWithoutExtension(item.name);
      final suffix = output.action == ComfyUIObfuscationAction.deobfuscated
          ? '_deobf'
          : '_obf';
      var candidate = p.join(folder, '$stem$suffix.png');
      var seq = 2;
      while (File(candidate).existsSync()) {
        candidate = p.join(folder, '$stem${suffix}_$seq.png');
        seq++;
      }
      await File(candidate).writeAsBytes(output.pngBytes);
      count++;
    }
    if (!mounted) return;
    messenger?.showSnackBar(
      SnackBar(content: Text(l10n.wbObfuscationSaved(count))),
    );
  }

  void _clear() {
    ++_generation;
    setState(() {
      _items.clear();
      _selected = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Material(
      color: WorkbenchTokens.canvas,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 6,
                children: [
                  for (final (page, key, title) in [
                    (
                      _ToolPage.original,
                      'tools-obfuscation',
                      l.wbObfuscationTitle,
                    ),
                    (_ToolPage.lens, 'tools-lens', 'LoRA Lens'),
                    (_ToolPage.mask, 'tools-mask', '图层打码台'),
                    (_ToolPage.prism, 'tools-prism', l.lyPrism),
                  ])
                    WorkbenchPanelTab(
                      key: ValueKey(key),
                      label: title,
                      selected: _tool == page,
                      onTap: () => _selectTool(page),
                    ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final page in [_ToolPage.lens, _ToolPage.mask])
                  if (_loaded.contains(page))
                    Offstage(
                      key: ValueKey(page),
                      offstage: _tool != page || !widget.active,
                      child: TickerMode(
                        enabled: _tool == page && widget.active,
                        child: _OfflineHtmlTool(mask: page == _ToolPage.mask),
                      ),
                    ),
                if (_tool == _ToolPage.original || _tool == _ToolPage.prism)
                  _tool == _ToolPage.prism
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.layers_outlined,
                                size: 30,
                                color: WorkbenchTokens.muted,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                l.lyPrism,
                                style: UiText.sans(16, weight: FontWeight.w600),
                              ),
                              Text(
                                l.lyReserved,
                                style: UiText.sans(
                                  13,
                                  color: WorkbenchTokens.muted,
                                ),
                              ),
                            ],
                          ),
                        )
                      : _obfuscationBody(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _obfuscationBody(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final current = _current;
    final hasOutput = current?.output != null;
    final readyCount = _items.where((e) => e.output != null).length;

    final body = Column(
      key: const ValueKey('workbench-obfuscation-page'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkbenchPageHeader(
          eyebrow: 'Tools / Obfuscation',
          title: l10n.wbObfuscationTitle,
          backgroundColor: WorkbenchTokens.card,
          showBorder: true,
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          trailing: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              UiSegmented<ComfyUIObfuscationMode>(
                key: const ValueKey('workbench-obfuscation-mode'),
                values: ComfyUIObfuscationMode.values,
                selected: _mode,
                labelOf: (mode) => switch (mode) {
                  ComfyUIObfuscationMode.auto => l10n.wbObfuscationModeAuto,
                  ComfyUIObfuscationMode.deobfuscate =>
                    l10n.wbObfuscationModeDeobfuscate,
                  ComfyUIObfuscationMode.obfuscate =>
                    l10n.wbObfuscationModeObfuscate,
                },
                onChanged: (mode) => unawaited(_changeMode(mode)),
              ),
              OutlinedButton.icon(
                key: const ValueKey('workbench-obfuscation-pick'),
                onPressed: _pickFiles,
                icon: const Icon(Icons.folder_open_outlined, size: 15),
                label: Text(l10n.wbObfuscationPickFiles),
              ),
              OutlinedButton.icon(
                key: const ValueKey('workbench-obfuscation-paste'),
                onPressed: _pasteFromClipboard,
                icon: const Icon(Icons.content_paste_outlined, size: 15),
                label: Text(l10n.wbObfuscationPaste),
              ),
              FilledButton.icon(
                key: const ValueKey('workbench-obfuscation-copy'),
                onPressed: hasOutput ? () => _copyResult(current!) : null,
                icon: const Icon(Icons.copy_outlined, size: 15),
                label: Text(l10n.wbObfuscationCopyResult),
              ),
              OutlinedButton.icon(
                key: const ValueKey('workbench-obfuscation-save'),
                onPressed: hasOutput ? () => _saveCurrent(current!) : null,
                icon: const Icon(Icons.download_outlined, size: 15),
                label: Text(l10n.wbObfuscationSaveResult),
              ),
              if (_items.length > 1)
                OutlinedButton.icon(
                  onPressed: readyCount > 0 ? _saveAll : null,
                  icon: const Icon(Icons.save_alt_outlined, size: 15),
                  label: Text('${l10n.wbObfuscationSaveAll} ($readyCount)'),
                ),
              if (_items.isNotEmpty)
                IconButton(
                  tooltip: l10n.common_clear,
                  onPressed: _clear,
                  icon: const Icon(Icons.delete_outline, size: 18),
                ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            color: _dragOver
                ? scheme.primary.withValues(alpha: .06)
                : _workbenchCanvasColor,
            padding: const EdgeInsets.all(16),
            child: current == null
                ? _buildEmptyDropzone(context)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Expanded(
                              child: _ObfuscationPreviewCard(
                                title: l10n.wbObfuscationOriginal,
                                subtitle: current.name,
                                bytes: current.inputBytes,
                                botSubmenu: widget.botSubmenuForBytes?.call(
                                  current.inputBytes,
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: _ObfuscationPreviewCard(
                                title: l10n.wbObfuscationResult,
                                subtitle: switch (current.output?.action) {
                                  ComfyUIObfuscationAction.deobfuscated =>
                                    l10n.wbObfuscationActionDeobfuscated,
                                  ComfyUIObfuscationAction.obfuscated =>
                                    l10n.wbObfuscationActionObfuscated,
                                  null =>
                                    current.processing
                                        ? l10n.wbObfuscationProcessing
                                        : current.error ?? '',
                                },
                                badgeColor: switch (current.output?.action) {
                                  ComfyUIObfuscationAction.deobfuscated =>
                                    const Color(0xFF15803D),
                                  ComfyUIObfuscationAction.obfuscated =>
                                    scheme.primary,
                                  null => null,
                                },
                                bytes: current.output?.pngBytes,
                                loading: current.processing,
                                error: current.error,
                                onDoubleTapCopy: current.output != null
                                    ? () => _copyResult(current)
                                    : null,
                                botSubmenu: current.output != null
                                    ? widget.botSubmenuForBytes?.call(
                                        current.output!.pngBytes,
                                      )
                                    : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_items.length > 1) ...[
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 76,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _items.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 8),
                            itemBuilder: (context, index) {
                              final item = _items[index];
                              final selected = index == _selected;
                              return InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => setState(() => _selected = index),
                                child: Container(
                                  width: 76,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: selected
                                          ? scheme.primary
                                          : scheme.outlineVariant,
                                      width: selected ? 2 : 1,
                                    ),
                                    color: scheme.surface,
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Image.memory(
                                        item.output?.pngBytes ??
                                            item.inputBytes,
                                        fit: BoxFit.cover,
                                        cacheWidth: 160,
                                      ),
                                      if (item.processing)
                                        const ColoredBox(
                                          color: Colors.black26,
                                          child: Center(
                                            child: SizedBox.square(
                                              dimension: 18,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );

    final withPaste = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): () =>
            unawaited(_pasteFromClipboard()),
        const SingleActivator(LogicalKeyboardKey.keyC, control: true): () {
          if (current?.output != null) unawaited(_copyResult(current!));
        },
      },
      child: Focus(
        focusNode: _pageFocus,
        autofocus: widget.active,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) {
            if (!_pageFocus.hasFocus) _pageFocus.requestFocus();
          },
          child: body,
        ),
      ),
    );

    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      return withPaste;
    }

    return DropRegion(
      formats: Formats.standardFormats,
      onDropOver: (event) {
        if (event.session.allowedOperations.contains(DropOperation.copy)) {
          if (!_dragOver) setState(() => _dragOver = true);
          return DropOperation.copy;
        }
        return DropOperation.none;
      },
      onDropLeave: (_) {
        if (_dragOver) setState(() => _dragOver = false);
      },
      onPerformDrop: _handleDrop,
      child: withPaste,
    );
  }

  Widget _buildEmptyDropzone(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _pickFiles,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 320),
          width: double.infinity,
          height: double.infinity,
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: _dragOver
                ? scheme.primary.withValues(alpha: .08)
                : scheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _dragOver ? scheme.primary : scheme.outlineVariant,
              width: _dragOver ? 2 : 1.5,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.add_photo_alternate_outlined,
                size: 48,
                color: _dragOver ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(height: 14),
              Text(
                l10n.wbObfuscationDropHint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: _pickFiles,
                    icon: const Icon(Icons.folder_open_outlined, size: 17),
                    label: Text(l10n.wbObfuscationPickFiles),
                  ),
                  OutlinedButton.icon(
                    onPressed: _pasteFromClipboard,
                    icon: const Icon(Icons.content_paste_outlined, size: 17),
                    label: Text(l10n.wbObfuscationPaste),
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

class _ObfuscationPreviewCard extends StatelessWidget {
  const _ObfuscationPreviewCard({
    required this.title,
    required this.subtitle,
    this.badgeColor,
    this.bytes,
    this.loading = false,
    this.error,
    this.onDoubleTapCopy,
    this.botSubmenu,
  });

  final String title;
  final String subtitle;
  final Color? badgeColor;
  final Uint8List? bytes;
  final bool loading;
  final String? error;
  final VoidCallback? onDoubleTapCopy;
  final WorkbenchBotSubmenuConfig? botSubmenu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: WorkbenchTokens.card,
        borderRadius: BorderRadius.circular(WorkbenchTokens.cardRadius),
        border: Border.all(color: WorkbenchTokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Row(
              children: [
                Text(title, style: theme.textTheme.titleSmall),
                const SizedBox(width: 8),
                if (subtitle.isNotEmpty)
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: (badgeColor ?? scheme.onSurfaceVariant)
                              .withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: badgeColor ?? scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        error!,
                        style: TextStyle(color: scheme.error),
                      ),
                    ),
                  )
                : bytes == null
                ? const SizedBox.shrink()
                : GestureDetector(
                    onDoubleTap: onDoubleTapCopy,
                    onSecondaryTapDown: (details) => unawaited(
                      showWorkbenchImageContextMenu(
                        context,
                        globalPosition: details.globalPosition,
                        memoryBytes: bytes,
                        botSubmenu: botSubmenu,
                      ),
                    ),
                    child: InteractiveViewer(
                      minScale: 0.5,
                      maxScale: 6.0,
                      child: Center(
                        child: Image.memory(bytes!, fit: BoxFit.contain),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
