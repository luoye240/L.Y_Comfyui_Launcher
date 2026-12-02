part of 'comfyui_workbench.dart';

class _PromptBlockEdit {
  const _PromptBlockEdit(this.controller, this.before, this.after, this.roleId);

  final WorkbenchPromptController controller;
  final TextEditingValue before, after;
  final String? roleId;
}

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
          undo.after.text == controller.text)
        _compactIconButton(
          key: const ValueKey('workbench-undo-block'),
          tooltip: l10n.wbBlockUndo,
          onPressed: () {
            _applyBlockValue(controller, undo.before, undo.roleId);
            _edit(() => _blockUndo = null);
          },
          icon: const Icon(Icons.undo, size: 16),
        ),
      _compactIconButton(
        key: ValueKey('workbench-blocks-${roleId ?? 'prompt'}'),
        tooltip: l10n.wbPromptBlocks,
        onPressed: () => _pickBlock(label, controller, roleId),
        icon: const Icon(Icons.dashboard_customize_outlined, size: 17),
      ),
    ];
  }

  Future<void> _pickBlock(
    String label,
    WorkbenchPromptController controller,
    String? roleId,
  ) async {
    final before = controller.value;
    final revision = _formDraftVersion;
    final block = await showDialog<ComfyUIPromptBlock>(
      context: context,
      builder: (_) =>
          _WorkbenchBlockLibrary(store: widget.store, target: label),
    );
    if (!mounted ||
        block == null ||
        revision != _formDraftVersion ||
        (roleId != null && !identical(_rolePrompts[roleId], controller)) ||
        controller.text != before.text) {
      return;
    }
    _insertBlocks(controller, before, roleId, [block]);
  }

  void _insertBlocks(
    WorkbenchPromptController controller,
    TextEditingValue before,
    String? roleId,
    List<ComfyUIPromptBlock> blocks,
  ) {
    final start = before.selection.isValid
        ? before.selection.start.clamp(0, before.text.length)
        : before.text.length;
    final end = before.selection.isValid
        ? before.selection.end.clamp(start, before.text.length)
        : before.text.length;
    final left = before.text.substring(0, start);
    final right = before.text.substring(end);
    String separator(String before, String after) {
      if (before.isEmpty ||
          after.isEmpty ||
          RegExp(r'\s$').hasMatch(before) ||
          RegExp(r'^[\s,，;；.!?。！？]').hasMatch(after)) {
        return '';
      }
      return RegExp(r'[,，;；.!?。！？]$').hasMatch(before) ? ' ' : ', ';
    }

    final markers = <String>[];
    final texts = <String>[];
    for (final block in blocks) {
      final text = identical(controller, _negative) && block.negative.isNotEmpty
          ? block.negative.join(', ')
          : block.text.isEmpty
          ? block.negative.join(', ')
          : block.text;
      if (text.isEmpty) continue;
      if (texts.isNotEmpty) markers.add(separator(texts.last, text));
      markers.add(controller.insertMarker(block.patch({'text': text})));
      texts.add(text);
    }
    if (texts.isEmpty) return;
    final inserted =
        '$left${separator(controller.expand(left), texts.first)}${markers.join()}';
    final after = TextEditingValue(
      text: '$inserted${separator(texts.last, controller.expand(right))}$right',
      selection: TextSelection.collapsed(offset: inserted.length),
    );
    _applyBlockValue(controller, after, roleId);
    _edit(
      () => _blockUndo = _PromptBlockEdit(controller, before, after, roleId),
    );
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

class _WorkbenchBlockLibrary extends StatefulWidget {
  const _WorkbenchBlockLibrary({required this.store, required this.target});

  final ComfyUIWorkbenchStore store;
  final String target;

  @override
  State<_WorkbenchBlockLibrary> createState() => _WorkbenchBlockLibraryState();
}

class _WorkbenchBlockLibraryState extends State<_WorkbenchBlockLibrary> {
  List<ComfyUIPromptBlock>? _blocks;
  ComfyUIBlockCategory? _category;
  String _query = '';
  bool _error = false, _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final blocks = await widget.store.loadPromptBlocks();
      if (mounted) setState(() => _blocks = blocks);
    } catch (_) {
      if (mounted) setState(() => _error = true);
    }
  }

  Future<void> _editBlock([ComfyUIPromptBlock? old]) async {
    final blocks = _blocks;
    if (blocks == null || _saving) return;
    final result = await showDialog<ComfyUIPromptBlock>(
      context: context,
      builder: (_) => _WorkbenchBlockEditor(old: old, category: _category),
    );
    if (!mounted || result == null) return;
    final next = [
      for (final block in blocks) block.id == result.id ? result : block,
      if (old == null) result,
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
              (_category == null || block.category == _category) &&
              (block.name.toLowerCase().contains(query) ||
                  block.text.toLowerCase().contains(query)),
        )
        .toList();
    return AlertDialog(
      title: Text(l10n.wbPromptBlocks),
      content: SizedBox(
        width: 480,
        height: 350,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Text('${l10n.wbBlockTarget} · ${widget.target}'),
            WorkbenchLabeledField(
              fieldKey: const ValueKey('workbench-block-search'),
              hintText: l10n.wbBlockSearch,
              prefixIcon: const Icon(Icons.search, size: 16),
              onChanged: (value) => setState(() => _query = value),
            ),
            DropdownButton<ComfyUIBlockCategory>(
              key: const ValueKey('workbench-block-filter'),
              isExpanded: true,
              value: _category,
              items: [
                DropdownMenuItem(child: Text(l10n.wbGalleryAll)),
                for (final category in ComfyUIBlockCategory.values)
                  DropdownMenuItem(
                    value: category,
                    child: Text(_blockCategoryLabel(l10n, category)),
                  ),
              ],
              onChanged: (value) => setState(() => _category = value),
            ),
            if (_error) Text(l10n.wbSettingsError),
            Expanded(
              child: _blocks == null && !_error
                  ? const Center(child: CircularProgressIndicator())
                  : visible.isEmpty
                  ? Center(child: Text(l10n.wbBlockEmpty))
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, index) {
                        final block = visible[index];
                        return ListTile(
                          key: ValueKey('workbench-block-${block.id}'),
                          title: Text(block.name),
                          subtitle: Text(
                            block.text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            tooltip: l10n.wbBlockEdit,
                            onPressed: _saving ? null : () => _editBlock(block),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                          onTap: _saving
                              ? null
                              : () => Navigator.pop(context, block),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.common_close),
        ),
        FilledButton.icon(
          key: const ValueKey('workbench-block-new'),
          onPressed: _blocks == null || _saving ? null : _editBlock,
          icon: const Icon(Icons.add, size: 17),
          label: Text(l10n.wbBlockNew),
        ),
      ],
    );
  }
}

class _WorkbenchBlockEditor extends StatefulWidget {
  const _WorkbenchBlockEditor({required this.old, required this.category});

  final ComfyUIPromptBlock? old;
  final ComfyUIBlockCategory? category;

  @override
  State<_WorkbenchBlockEditor> createState() => _WorkbenchBlockEditorState();
}

class _WorkbenchBlockEditorState extends State<_WorkbenchBlockEditor> {
  late String _name = widget.old?.name ?? '';
  late String _text = widget.old?.text ?? '';
  late ComfyUIBlockCategory _category =
      widget.old?.category ?? widget.category ?? ComfyUIBlockCategory.quality;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(widget.old == null ? l10n.wbBlockNew : l10n.wbBlockEdit),
      content: SizedBox(
        width: 430,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              WorkbenchLabeledField(
                fieldKey: const ValueKey('workbench-block-name'),
                initialValue: _name,
                autofocus: true,
                label: l10n.wbBlockName,
                onChanged: (value) => setState(() => _name = value),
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
              WorkbenchLabeledField(
                fieldKey: const ValueKey('workbench-block-text'),
                initialValue: _text,
                minLines: 3,
                maxLines: 7,
                label: l10n.wbBlockText,
                onChanged: (value) => setState(() => _text = value),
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
          onPressed: _name.trim().isEmpty || _text.trim().isEmpty
              ? null
              : () => Navigator.pop(
                  context,
                  widget.old?.patch({
                        'category': _category.name,
                        'name': _name.trim(),
                        'text': _text,
                        'atoms': null,
                        'updated': DateTime.now().toIso8601String(),
                      }) ??
                      ComfyUIPromptBlock(
                        id: widget.old?.id ?? const Uuid().v4(),
                        category: _category,
                        name: _name.trim(),
                        text: _text,
                      ),
                ),
          child: Text(l10n.common_save),
        ),
      ],
    );
  }
}
