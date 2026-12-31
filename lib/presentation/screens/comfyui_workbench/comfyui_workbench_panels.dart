part of 'comfyui_workbench.dart';

extension _WorkbenchPanels on ComfyUIWorkbenchState {
  Widget _editor(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final catalog = _catalog;
    final texts = theme.textTheme;
    return Theme(
      data: theme.copyWith(
        textTheme: texts.copyWith(
          bodyLarge: texts.bodyLarge?.copyWith(fontSize: 14),
          bodyMedium: texts.bodyMedium?.copyWith(fontSize: 13),
          bodySmall: texts.bodySmall?.copyWith(fontSize: 11),
          titleSmall: texts.titleSmall?.copyWith(fontSize: 13),
          labelLarge: texts.labelLarge?.copyWith(fontSize: 12),
        ),
      ),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        color: (_dualPassEnabled && _activePass == 1)
            ? _pass2BgColor
            : WorkbenchTokens.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _dualPassControlsBar(context),
            _generationToolbar(),
            const Divider(height: 1),
            Expanded(
              child: _samplingEditor(
                ListView(
                  key: const PageStorageKey('workbench-editor'),
                  controller: _editorScroll,
                  padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
                  children: [
                    if (_hasSlot('positive') || _hasSlot('negative')) ...[
                      _promptEditor(),
                      if (_hasSlot('positive')) ...[
                        const SizedBox(height: 6),
                        _triggerWordsEditor(),
                      ],
                      const SizedBox(height: 8),
                    ],
                    _referenceEditor(),
                    const SizedBox(height: 10),
                    _dimensionsEditor(),
                    if (_imported case final template?)
                      _importedLoras(template)
                    else ...[
                      const Divider(height: 20),
                      Row(
                        children: [
                          Expanded(child: Text(l10n.wbLora)),
                          IconButton(
                            key: const ValueKey('workbench-add-lora'),
                            tooltip: l10n.wbAddLora,
                            onPressed: (catalog?.loras.isNotEmpty ?? false)
                                ? _addLora
                                : null,
                            icon: const Icon(Icons.add, size: 17),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                      ..._groupRows(
                        context,
                        _loras.indexed,
                        (index, lora) => _LoraRow(
                          key: ObjectKey(lora),
                          lora: lora,
                          previews: _loraPreviews,
                          target: _loraTargets
                              .where(
                                (target) => target.node == lora.workflowNode,
                              )
                              .firstOrNull,
                          available:
                              catalog == null ||
                              catalog.loras.contains(lora.name),
                          up: index == 0
                              ? null
                              : () => _moveLora(index, index - 1),
                          down: index == _loras.length - 1
                              ? null
                              : () => _moveLora(index, index + 1),
                          toggleActive: () {
                            final next = !lora.active;
                            _edit(() => lora.active = next);
                            unawaited(
                              _syncLoraTriggerWords(lora.name, active: next),
                            );
                          },
                          onChanged: (_) => _edit(() {}),
                          remove: () {
                            _edit(() => _loras.removeAt(index));
                            _disposeLora(lora);
                            unawaited(
                              _syncLoraTriggerWords(lora.name, active: false),
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
              child: Row(
                children: [
                  if (_imported == null)
                    IconButton(
                      key: const ValueKey('workbench-lora-shortcut'),
                      tooltip: l10n.wbAddLora,
                      onPressed: catalog == null ? null : _addLora,
                      icon: const Icon(Icons.extension_outlined, size: 17),
                      visualDensity: VisualDensity.compact,
                    ),
                  Expanded(child: _generationButton(workspace: false)),
                  const SizedBox(width: 6),
                  Expanded(child: _generationButton(workspace: true)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _generationButton({required bool workspace}) {
    final source = workspace ? '工作区' : '设置';
    final action = _active ? '入队 (${_generationQueue.length + 1})' : '生成';
    final queue = _active ? ' · 队列 ${_generationQueue.length + 1}' : '';
    return Tooltip(
      message: (workspace ? '使用右侧提示词工作区当前页的成稿生成' : '使用左侧生成设置中的提示词生成') + queue,
      child: FilledButton(
        key: ValueKey(
          workspace ? 'workbench-generate-workspace' : 'workbench-generate',
        ),
        onPressed: !_hasConnection
            ? null
            : workspace
            ? _generateFromWorkspace
            : _generate,
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          backgroundColor: workspace
              ? Theme.of(context).colorScheme.secondary
              : null,
          foregroundColor: workspace
              ? Theme.of(context).colorScheme.onSecondary
              : null,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _active
                    ? Icons.playlist_add
                    : workspace
                    ? Icons.edit_note_rounded
                    : Icons.tune_rounded,
                size: 17,
              ),
              const SizedBox(width: 4),
              Text('$source$action', maxLines: 1),
            ],
          ),
        ),
      ),
    );
  }

  Widget _generationToolbar() {
    final l10n = context.l10n;
    final template = _imported;
    final useDiffusion = template == null
        ? _usesDiffusionModels
        : _hasSlot('diffusion_model');
    final modelId = useDiffusion ? 'diffusion_model' : 'checkpoint';
    final modelWritable = _hasSlot(modelId);
    final modelName = useDiffusion ? _diffusionModel : _checkpoint;
    final modelChoices =
        _formSlot(modelId)?.choices ??
        (useDiffusion ? _catalog?.diffusionModels : _catalog?.checkpoints) ??
        const [];
    final secondary = <String>[
      if (template != null && useDiffusion && _hasSlot('checkpoint'))
        'checkpoint',
      if ((template != null || useDiffusion) && _hasSlot('text_encoder'))
        'text_encoder',
      if ((template != null || useDiffusion) && _hasSlot('vae')) 'vae',
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 7),
      child: Row(
        key: const ValueKey('workbench-generation-toolbar'),
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: 8,
        children: [
          Expanded(
            child: _CompactWorkbenchChoice(
              key: const ValueKey('workbench-model'),
              label: l10n.generation_model,
              value: modelWritable ? modelName : _fixedWorkflowModel(),
              entries: {
                if (modelWritable)
                  for (final name in modelChoices) name: name,
              },
              trailing: secondary.isNotEmpty
                  ? _compactIconButton(
                      key: const ValueKey('workbench-model-components'),
                      tooltip: l10n.wbModelComponents,
                      onPressed: () =>
                          unawaited(_editModelComponents(secondary)),
                      icon: const Icon(Icons.settings_outlined, size: 16),
                    )
                  : null,
              onChanged: (value) {
                _edit(() {
                  if (useDiffusion) {
                    _diffusionModel = value;
                  } else {
                    _checkpoint = value;
                  }
                });
              },
            ),
          ),
          Expanded(
            child: _CompactWorkbenchChoice(
              key: const ValueKey('workbench-workflow'),
              label: l10n.wbTemplate,
              value: _workflowSelection ?? '',
              entries: {
                for (final item in _workflows)
                  comfyUIWorkflowKey(item.template):
                      '${item.template.name} · v${item.template.version}',
                if (template != null)
                  comfyUIWorkflowKey(template):
                      '${template.name} · v${template.version}',
              },
              canEditEntry: (key) => _workflows.any(
                (item) => comfyUIWorkflowKey(item.template) == key,
              ),
              onRenameEntry: (key) => unawaited(_renameImportedWorkflow(key)),
              onDeleteEntry: (key) => unawaited(_deleteImportedWorkflow(key)),
              trailing: _compactIconButton(
                key: const ValueKey('workbench-import-workflow'),
                tooltip: _importing
                    ? l10n.wbWorkflowLoading
                    : l10n.wbWorkflowImport,
                onPressed: _importing ? null : _pickWorkflow,
                icon: _importing
                    ? const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add_circle_outline, size: 17),
              ),
              onChanged: _chooseWorkflow,
            ),
          ),
          Builder(
            builder: (anchor) => _compactIconButton(
              key: const ValueKey('workbench-workflow-recipes'),
              tooltip: l10n.lyWorkflowRecipes,
              onPressed: () => _workflowRecipes(anchor),
              icon: const Icon(Icons.bookmarks_outlined, size: 17),
            ),
          ),
        ],
      ),
    );
  }

  String _fixedWorkflowModel() {
    final template = _imported;
    if (template == null) return '';
    final names = <String>{};
    for (final node in _activeFormBranch(template).values) {
      final inputs = node['inputs'] as Map;
      for (final key in ['unet_name', 'ckpt_name']) {
        if (inputs[key] case final String value when value.isNotEmpty) {
          names.add(value);
        }
      }
    }
    return names.length == 1
        ? names.single
        : context.l10n.wbWorkflowKeepDefault;
  }

  Future<void> _editModelComponents(List<String> fields) async {
    final l10n = context.l10n;
    final identity = _workflowSelection;
    final values = {
      'checkpoint': _checkpoint,
      'text_encoder': _textEncoder,
      'vae': _vae,
    };
    final options = {
      'checkpoint': (l10n.wbCheckpoint, _catalog?.checkpoints),
      'text_encoder': (l10n.wbTextEncoder, _catalog?.textEncoders),
      'vae': (l10n.wbVae, _catalog?.vaes),
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(l10n.wbModelComponents),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final id in fields)
                  _WorkbenchChoice.list(
                    label: options[id]!.$1,
                    value: values[id]!,
                    choices: _formSlot(id)?.choices ?? options[id]!.$2,
                    onChanged: (value) => update(() => values[id] = value),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l10n.common_cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l10n.common_save),
            ),
          ],
        ),
      ),
    );
    if (!mounted || confirmed != true || identity != _workflowSelection) return;
    _edit(() {
      _checkpoint = values['checkpoint']!;
      _textEncoder = values['text_encoder']!;
      _vae = values['vae']!;
    });
  }

  Widget _taskBar(BuildContext context) {
    final l10n = context.l10n;
    final record = _record;
    if (record == null && !_active) return const SizedBox.shrink();
    final savedStatus = record?.status ?? ComfyUIGenerationStatus.preparing;
    final status =
        _active &&
            savedStatus == ComfyUIGenerationStatus.queued &&
            _progress?.status == ComfyUITaskStatus.running
        ? ComfyUIGenerationStatus.running
        : savedStatus;
    final node = _active ? _progress?.currentNodeId : null;
    final nodeData = record == null || node == null
        ? null
        : ComfyUITextToImage.templateFor(record.parameters).workflowJson[node];
    final nodeMeta = nodeData is Map ? nodeData['_meta'] : null;
    final nodeTitle = nodeMeta is Map ? nodeMeta['title'] : null;
    final nodeLabel =
        nodeTitle ??
        (nodeData is Map ? nodeData['class_type'] : null) ??
        (node == null ? null : '#$node');
    final resumable =
        !_active &&
        record?.promptId != null &&
        {
          ComfyUIGenerationStatus.stoppedTracking,
          ComfyUIGenerationStatus.submissionUnknown,
          ComfyUIGenerationStatus.trackingUnavailable,
          ComfyUIGenerationStatus.lost,
        }.contains(status);
    final fraction = (_progress?.totalSteps ?? 0) > 0
        ? _progress!.progressFraction.clamp(0.0, 1.0).toDouble()
        : null;
    final oldRunning =
        record?.capabilities.cancelById == false &&
        status == ComfyUIGenerationStatus.running;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_active) LinearProgressIndicator(value: fraction),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _statusLabel(l10n, status),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    if (nodeLabel != null || record != null)
                      Text(
                        nodeLabel?.toString() ?? record!.serverUrl,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                  ],
                ),
              ),
              if (_active && _progress != null && _progress!.totalSteps > 0)
                Text('${_progress!.currentStep} / ${_progress!.totalSteps}'),
              if (_active)
                TextButton(
                  onPressed: _cancelling ? null : _cancel,
                  child: Text(
                    oldRunning ? l10n.wbStopTracking : l10n.wbCancelTask,
                  ),
                ),
              if (resumable)
                TextButton(
                  onPressed: () => _observe(_generation.resume(record!.taskId)),
                  child: Text(l10n.wbResume),
                ),
            ],
          ),
          if (status == ComfyUIGenerationStatus.failed &&
              record?.detail != null)
            Text(record!.detail!, maxLines: 3, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }

  String _statusLabel(AppLocalizations l10n, ComfyUIGenerationStatus status) =>
      switch (status) {
        ComfyUIGenerationStatus.preparing ||
        ComfyUIGenerationStatus.submitting => l10n.wbSubmitting,
        ComfyUIGenerationStatus.queued => l10n.wbQueued,
        ComfyUIGenerationStatus.running => l10n.wbRunning,
        ComfyUIGenerationStatus.completed => l10n.wbCompleted,
        ComfyUIGenerationStatus.failed => l10n.wbFailed,
        ComfyUIGenerationStatus.cancelled => l10n.wbCancelled,
        ComfyUIGenerationStatus.submissionUnknown => l10n.wbUnknown,
        ComfyUIGenerationStatus.lost => l10n.wbLost,
        ComfyUIGenerationStatus.trackingUnavailable => l10n.wbUnavailable,
        ComfyUIGenerationStatus.stoppedTracking => l10n.wbStopped,
      };

  Widget _galleryPanel(BuildContext context) => _WorkbenchGallery(
    works: _works,
    favorites: _favorites,
    onFavorite: _toggleFavorite,
    onRestore: _restoreImage,
    onPreview: _openResult,
    comparisonForRecord: _compareActions,
    onSendToObfuscation: (record) =>
        unawaited(_sendToObfuscation(filePath: record.outputPath)),
    botSubmenuForRecord: _preferences.botBroadcastEnabled
        ? (record) => _botSubmenuAction(
            filePath: record.outputPath,
            promptText: record.parameters.effectivePositive,
          )
        : null,
    routeFilter: _galleryFilter,
    onUpdateRouteFilter: (next) => _edit(() => _galleryFilter = next),
    clearRouteFilter: () => _edit(() {
      _galleryFilter = null;
      _galleryPreviewTarget = null;
    }),
    previewPickTarget: _galleryPreviewTarget,
    loraFingerprints: _loraFingerprints,
    thumbCache: _thumbCache,
    requestedFolder: _requestedGalleryFolder,
    canRestore: _canRestoreWork,
    missingModels: _missingWorkModels,
    folders: _galleryFolders,
    scanning: _folderScanning,
    inaccessible: _inaccessibleFolders,
    addFolder: () => unawaited(_chooseGalleryFolder()),
    refreshFolders: () => unawaited(_scanGalleryFolders()),
    removeFolder: _removeGalleryFolder,
    setCollection: _setGalleryCollection,
    fingerprints: _loraFingerprints,
    onSaveLoraCombo: _saveLoraComboFromGallery,
    memory: _galleryMemory,
  );

  List<String> _missingWorkModels(ComfyUIWork work) {
    final catalog = _catalog;
    if (!_hasConnection || catalog == null) return const [];
    final params = work.record.parameters;
    final template = params.importedWorkflow;
    (String, String)? nodeInput(String slotId) {
      final slot = template?.parameterSlots
          .where((slot) => slot.id == slotId)
          .firstOrNull;
      final field = slot?.field;
      if (slot == null || field == null) return null;
      final node = work.branch[slot.nodeId];
      return node is Map && node['class_type'] is String
          ? (node['class_type'] as String, field)
          : null;
    }

    final absent = <String>{};
    for (final (id, name, choices) in [
      ('checkpoint', params.checkpoint, catalog.checkpoints),
      (
        'diffusion_model',
        params.anima?.diffusionModel,
        catalog.diffusionModels,
      ),
      ('text_encoder', params.anima?.textEncoder, catalog.textEncoders),
      ('vae', params.anima?.vae, catalog.vaes),
    ]) {
      if (name == null || name.trim().isEmpty) continue;
      if (template == null) {
        if (!choices.contains(name)) absent.add(name);
      } else if (nodeInput(id) case (final node, final field)) {
        final contract = catalog.inputDefinition(node, field);
        final allowed = extractChoiceListFromObjectInfoField(contract);
        if (allowed != null && !allowed.contains(name)) absent.add(name);
      }
    }
    if (template != null) {
      final bound = {
        for (final slot in template.parameterSlots) (slot.nodeId, slot.field),
      };
      const fields = {
        'CheckpointLoaderSimple': 'ckpt_name',
        'UNETLoader': 'unet_name',
        'CLIPLoader': 'clip_name',
        'VAELoader': 'vae_name',
      };
      for (final entry in work.branch.entries) {
        final node = entry.value;
        if (node is! Map || node['inputs'] is! Map) continue;
        final type = node['class_type'];
        final field = fields[type];
        if (type is! String ||
            field == null ||
            bound.contains((entry.key, field))) {
          continue;
        }
        final name = (node['inputs'] as Map)[field];
        if (name is! String || name.isEmpty || name == 'None') continue;
        final allowed = extractChoiceListFromObjectInfoField(
          catalog.inputDefinition(type, field),
        );
        if (allowed != null && !allowed.contains(name)) absent.add(name);
      }
    }
    return absent.toList();
  }
}

class _PanelHeader extends StatelessWidget {
  const _PanelHeader({required this.icon, required this.label, this.trailing});

  final IconData icon;
  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    child: Row(
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.titleSmall),
        ),
        if (trailing case final action?) action,
      ],
    ),
  );
}

class _WorkbenchError extends StatelessWidget {
  const _WorkbenchError({required this.message, required this.dismiss});

  final String message;
  final VoidCallback dismiss;

  @override
  Widget build(BuildContext context) => MaterialBanner(
    leading: const Icon(Icons.error_outline),
    content: Text(message),
    actions: [
      TextButton(onPressed: dismiss, child: Text(context.l10n.common_close)),
    ],
  );
}

Widget _compactIconButton({
  Key? key,
  required String tooltip,
  required Widget icon,
  required VoidCallback? onPressed,
}) => IconButton(
  key: key,
  tooltip: tooltip,
  icon: icon,
  onPressed: onPressed,
  style: IconButton.styleFrom(
    minimumSize: const Size.square(28),
    fixedSize: const Size.square(28),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  ),
);

enum _DropdownDirection { down, up }

class _CompactWorkbenchChoice extends StatelessWidget {
  const _CompactWorkbenchChoice({
    super.key,
    required this.label,
    required this.value,
    required this.entries,
    required this.onChanged,
    this.trailing,
    this.canEditEntry,
    this.onRenameEntry,
    this.onDeleteEntry,
  });

  final String label;
  final String value;
  final Map<String, String> entries;
  final ValueChanged<String> onChanged;
  final Widget? trailing;
  final bool Function(String key)? canEditEntry;
  final ValueChanged<String>? onRenameEntry;
  final ValueChanged<String>? onDeleteEntry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final options = {
      ...entries,
      if (value.isNotEmpty && !entries.containsKey(value)) value: value,
    };
    final vertical = const {
      'zh',
      'ja',
      'ko',
    }.contains(Localizations.localeOf(context).languageCode);
    final caption = Text(
      vertical ? label.split('').join('\n') : label,
      style: UiText.sans(
        10.5,
        weight: FontWeight.w500,
        color: WorkbenchTokens.muted,
      ),
      textAlign: TextAlign.center,
    );
    return Row(
      spacing: 4,
      children: [
        Tooltip(
          message: label,
          child: vertical
              ? caption
              : RotatedBox(
                  quarterTurns: 3,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 40),
                    child: FittedBox(fit: BoxFit.scaleDown, child: caption),
                  ),
                ),
        ),
        Expanded(
          child: _WorkbenchPopoverSelect(
            value: options.containsKey(value) ? value : null,
            entries: options,
            enabledKeys: entries.keys.toSet(),
            hint: l10n.wbPickModel,
            direction: _DropdownDirection.down,
            canEditEntry: canEditEntry,
            onRenameEntry: onRenameEntry,
            onDeleteEntry: onDeleteEntry,
            onChanged: entries.isEmpty ? null : onChanged,
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _WorkbenchChoice extends StatelessWidget {
  const _WorkbenchChoice({
    super.key,
    required this.label,
    required this.value,
    required this.entries,
    required this.onChanged,
    this.present = true,
    this.direction = _DropdownDirection.down,
  });

  factory _WorkbenchChoice.list({
    required String label,
    required String value,
    required List<String>? choices,
    required ValueChanged<String> onChanged,
    _DropdownDirection direction = _DropdownDirection.down,
  }) => _WorkbenchChoice(
    label: label,
    value: value,
    entries: {for (final option in choices ?? const <String>[]) option: option},
    onChanged: onChanged,
    present: choices == null || value.isEmpty || choices.contains(value),
    direction: direction,
  );

  final String label;
  final String value;
  final Map<String, String> entries;
  final ValueChanged<String> onChanged;
  final bool present;
  final _DropdownDirection direction;

  @override
  Widget build(BuildContext context) {
    final options = {
      ...entries,
      if (value.isNotEmpty && !entries.containsKey(value)) value: value,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Text(
              label,
              style: UiText.sans(
                11.5,
                weight: FontWeight.w500,
                color: WorkbenchTokens.muted,
              ),
            ),
          ),
          _WorkbenchPopoverSelect(
            value: options.containsKey(value) ? value : null,
            entries: options,
            enabledKeys: entries.keys.toSet(),
            hint: context.l10n.wbPickModel,
            direction: direction,
            borderColor: present
                ? WorkbenchTokens.border
                : WorkbenchTokens.danger,
            onChanged: entries.isEmpty ? null : onChanged,
          ),
          if (!present)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                context.l10n.wbNotAvailable,
                style: UiText.sans(11.5, color: WorkbenchTokens.danger),
              ),
            ),
        ],
      ),
    );
  }
}

class _WorkbenchPopoverSelect extends StatefulWidget {
  const _WorkbenchPopoverSelect({
    required this.value,
    required this.entries,
    required this.enabledKeys,
    required this.hint,
    required this.direction,
    this.borderColor = WorkbenchTokens.border,
    this.canEditEntry,
    this.onRenameEntry,
    this.onDeleteEntry,
    this.onChanged,
  });

  final String? value;
  final Map<String, String> entries;
  final Set<String> enabledKeys;
  final String hint;
  final _DropdownDirection direction;
  final Color borderColor;
  final bool Function(String key)? canEditEntry;
  final ValueChanged<String>? onRenameEntry;
  final ValueChanged<String>? onDeleteEntry;
  final ValueChanged<String>? onChanged;

  @override
  State<_WorkbenchPopoverSelect> createState() =>
      _WorkbenchPopoverSelectState();
}

class _WorkbenchPopoverSelectState extends State<_WorkbenchPopoverSelect> {
  final _link = LayerLink();
  OverlayEntry? _entry;

  @override
  void dispose() {
    _removeOverlay();
    super.dispose();
  }

  void _removeOverlay() {
    _entry?.remove();
    _entry = null;
  }

  void _toggle() {
    if (_entry != null) {
      setState(_removeOverlay);
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final triggerSize = box.size;
    final screen = MediaQuery.sizeOf(context);
    final offset = box.localToGlobal(Offset.zero);
    final openUp =
        widget.direction == _DropdownDirection.up ||
        (widget.direction == _DropdownDirection.down &&
            screen.height - (offset.dy + triggerSize.height) < 160 &&
            offset.dy > 200);
    final maxH =
        (openUp
                ? offset.dy - 12
                : screen.height - (offset.dy + triggerSize.height) - 12)
            .clamp(120.0, 320.0);
    final menuWidth = triggerSize.width.clamp(160.0, 420.0);
    final theme = Theme.of(context);
    final l10n = context.l10n;

    _entry = OverlayEntry(
      builder: (overlayContext) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => setState(_removeOverlay),
            ),
          ),
          CompositedTransformFollower(
            link: _link,
            showWhenUnlinked: false,
            targetAnchor: openUp ? Alignment.topLeft : Alignment.bottomLeft,
            followerAnchor: openUp ? Alignment.bottomLeft : Alignment.topLeft,
            offset: Offset(0, openUp ? -4 : 4),
            child: TapRegion(
              groupId: 'workbench-sampling-drawer',
              child: Material(
                color: Colors.transparent,
                child: Container(
                  width: menuWidth,
                  constraints: BoxConstraints(maxHeight: maxH),
                  decoration: BoxDecoration(
                    color: WorkbenchTokens.card,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: WorkbenchTokens.border),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x14111827),
                        blurRadius: 18,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: ListView(
                      padding: const EdgeInsets.all(4),
                      shrinkWrap: true,
                      children: [
                        for (final item in widget.entries.entries)
                          _buildItem(overlayContext, theme, l10n, item),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_entry!);
    setState(() {});
  }

  Widget _buildItem(
    BuildContext overlayContext,
    ThemeData theme,
    AppLocalizations l10n,
    MapEntry<String, String> item,
  ) {
    final enabled = widget.enabledKeys.contains(item.key);
    final selected = item.key == widget.value;
    final editable = widget.canEditEntry?.call(item.key) == true;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: !enabled
          ? null
          : () {
              _removeOverlay();
              setState(() {});
              widget.onChanged?.call(item.key);
            },
      child: Container(
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFEFF6FF) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                item.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: UiText.sans(
                  12.5,
                  weight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: !enabled
                      ? WorkbenchTokens.faint
                      : selected
                      ? WorkbenchTokens.accent
                      : WorkbenchTokens.ink,
                ),
              ),
            ),
            if (selected && !editable) ...[
              const SizedBox(width: 6),
              const Icon(Icons.check, size: 14, color: WorkbenchTokens.accent),
            ],
            if (editable) ...[
              const SizedBox(width: 4),
              IconButton(
                key: ValueKey('workbench-workflow-rename-${item.key}'),
                tooltip: l10n.wbRenameWorkflow,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 22,
                  height: 22,
                ),
                visualDensity: VisualDensity.compact,
                iconSize: 14,
                onPressed: () {
                  _removeOverlay();
                  setState(() {});
                  widget.onRenameEntry?.call(item.key);
                },
                icon: const Icon(Icons.edit_outlined, size: 14),
              ),
              IconButton(
                key: ValueKey('workbench-workflow-delete-${item.key}'),
                tooltip: l10n.wbDeleteWorkflow,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 22,
                  height: 22,
                ),
                visualDensity: VisualDensity.compact,
                iconSize: 14,
                onPressed: () {
                  _removeOverlay();
                  setState(() {});
                  widget.onDeleteEntry?.call(item.key);
                },
                icon: Icon(
                  Icons.delete_outline,
                  size: 14,
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentLabel = widget.value != null
        ? widget.entries[widget.value!]
        : null;
    final open = _entry != null;
    return CompositedTransformTarget(
      link: _link,
      child: Tooltip(
        message: currentLabel ?? widget.hint,
        child: InkWell(
          borderRadius: BorderRadius.circular(WorkbenchTokens.controlRadius),
          onTap: widget.onChanged == null ? null : _toggle,
          child: Container(
            height: 32,
            padding: const EdgeInsets.only(left: 10, right: 8),
            decoration: BoxDecoration(
              color: WorkbenchTokens.card,
              borderRadius: BorderRadius.circular(
                WorkbenchTokens.controlRadius,
              ),
              border: Border.all(
                color: open ? WorkbenchTokens.accent : widget.borderColor,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    currentLabel ?? widget.hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: UiText.sans(
                      12.5,
                      color: currentLabel != null
                          ? WorkbenchTokens.ink
                          : WorkbenchTokens.faint,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  widget.direction == _DropdownDirection.up
                      ? (open
                            ? Icons.keyboard_arrow_down
                            : Icons.keyboard_arrow_up)
                      : (open
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down),
                  size: 16,
                  color: WorkbenchTokens.muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NumericPair extends StatelessWidget {
  const _NumericPair({required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: first),
      const SizedBox(width: 8),
      Expanded(child: second),
    ],
  );
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.label,
    required this.controller,
    this.decimal = false,
    this.onChanged,
    this.errorText,
  });

  final String label;
  final String? errorText;
  final TextEditingController controller;
  final bool decimal;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => WorkbenchLabeledField(
    label: label,
    controller: controller,
    onChanged: onChanged,
    errorText: errorText,
    keyboardType: TextInputType.numberWithOptions(
      decimal: decimal,
      signed: decimal,
    ),
  );
}

class _WorkbenchLoraDraft {
  _WorkbenchLoraDraft(ComfyUILora lora)
    : name = lora.name,
      group = lora.group,
      workflowNode = lora.workflowNode,
      active = lora.active,
      linkWeights = lora.linkWeights,
      modelWeight = TextEditingController(text: lora.modelStrength.toString()),
      clipWeight = TextEditingController(text: lora.clipStrength.toString());

  final String name;
  String? workflowNode;
  LoraGroupStamp? group;
  bool active;
  bool linkWeights;
  final TextEditingController modelWeight;
  final TextEditingController clipWeight;

  void dispose() {
    modelWeight.dispose();
    clipWeight.dispose();
  }
}

class _LoraRow extends StatelessWidget {
  const _LoraRow({
    super.key,
    required this.lora,
    required this.previews,
    required this.target,
    required this.available,
    required this.up,
    required this.down,
    required this.remove,
    required this.onChanged,
    this.toggleActive,
  });

  final _WorkbenchLoraDraft lora;
  final ComfyUILoraPreviews? previews;
  final ComfyUIWorkflowLoraTarget? target;
  final bool available;
  final VoidCallback? up;
  final VoidCallback? down;
  final VoidCallback remove;
  final VoidCallback? toggleActive;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _LoraSelectableBox(
                  name: lora.name,
                  previews: previews,
                  active: lora.active,
                  onToggle: toggleActive,
                ),
              ),
              IconButton(
                tooltip: l10n.wbMoveUp,
                visualDensity: VisualDensity.compact,
                onPressed: up,
                icon: const Icon(Icons.arrow_upward, size: 18),
              ),
              IconButton(
                tooltip: l10n.wbMoveDown,
                visualDensity: VisualDensity.compact,
                onPressed: down,
                icon: const Icon(Icons.arrow_downward, size: 18),
              ),
              IconButton(
                tooltip: l10n.common_delete,
                visualDensity: VisualDensity.compact,
                onPressed: remove,
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
          if (!available)
            Text(
              l10n.wbNotAvailable,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (target case final target?)
            Text(
              '#${target.node} · ${target.type}',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          if (target?.modelOnly == true)
            _NumberField(
              label: l10n.wbModelWeight,
              controller: lora.modelWeight,
              decimal: true,
              onChanged: onChanged,
            )
          else
            _NumericPair(
              first: _NumberField(
                label: l10n.wbModelWeight,
                controller: lora.modelWeight,
                decimal: true,
                onChanged: onChanged,
              ),
              second: _NumberField(
                label: l10n.wbClipWeight,
                controller: lora.clipWeight,
                decimal: true,
                onChanged: onChanged,
              ),
            ),
        ],
      ),
    );
  }
}

class _EmptyImages extends StatelessWidget {
  const _EmptyImages({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 38, color: Theme.of(context).colorScheme.outline),
        const SizedBox(height: 10),
        Text(label, style: Theme.of(context).textTheme.bodyMedium),
      ],
    ),
  );
}
