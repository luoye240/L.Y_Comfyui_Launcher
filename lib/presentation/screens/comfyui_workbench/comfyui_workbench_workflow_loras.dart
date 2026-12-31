part of 'comfyui_workbench.dart';

extension _WorkbenchWorkflowLoras on ComfyUIWorkbenchState {
  String? get _workflowLoraDraftKey =>
      _presetId == null ? _workflowSelection : 'preset:$_presetId';

  Future<void> _persistWorkflowLoraDraft() async {
    try {
      await widget.store.saveWorkflowLoraDraft(
        _workflowLoraDraftKey,
        _imported == null ? const [] : _workflowLoraEdits.values,
      );
    } catch (_) {
      if (mounted && !_shuttingDown) {
        _edit(() => _error = context.l10n.wbSettingsError);
      }
    }
  }

  void _updateWorkflowLoraEdit(
    WorkflowTemplate template,
    ComfyUIWorkflowLora item, {
    double? model,
    double? clip,
    bool? active,
    bool? removed,
    bool? linkWeights,
  }) {
    final previous = _workflowLoraEdits[item.key];
    final nextModel = model == item.model ? null : (model ?? previous?.model);
    final nextClip = clip == null
        ? previous?.clip
        : (clip == item.clip ? null : clip);
    final nextActive = active == null
        ? previous?.active
        : (active == item.active ? null : active);
    final nextRemoved = removed ?? previous?.removed ?? false;
    final nextLinkWeights = linkWeights == null
        ? previous?.linkWeights
        : (linkWeights ? null : false);
    final next = ComfyUIWorkflowLoraEdit(
      templateId: template.id,
      version: template.version,
      key: item.key,
      model: nextModel,
      clip: nextClip,
      active: nextActive,
      removed: nextRemoved,
      linkWeights: nextLinkWeights,
    );
    _edit(() {
      if (next.isEmpty) {
        _workflowLoraEdits.remove(item.key);
      } else {
        _workflowLoraEdits[item.key] = next;
      }
    });
  }

  Widget _importedLoras(WorkflowTemplate template) {
    final activeBranchNodes = _activeFormBranch(template).keys.toSet();
    final targets = _loraTargets;
    return _ImportedLoraSection(
      key: ValueKey(comfyUIWorkflowKey(template)),
      template: template,
      previews: _loraPreviews,
      targets: targets,
      activeBranchNodes: activeBranchNodes,
      draftLoras: _loras,
      onAdd: _hasConnection && targets.isNotEmpty
          ? (nodeId) => unawaited(_addLora(initialTargetNode: nodeId))
          : null,
      edits: _workflowLoraEdits,
      onWeight: (item, clip, value) {
        _updateWorkflowLoraEdit(
          template,
          item,
          model: clip ? null : value,
          clip: clip ? value : null,
        );
      },
      onToggleLink: (item, model) {
        final currentlyLinked =
            _workflowLoraEdits[item.key]?.linkWeights ?? true;
        final nextLinked = !currentlyLinked;
        _updateWorkflowLoraEdit(
          template,
          item,
          clip: nextLinked ? model : null,
          linkWeights: nextLinked,
        );
        unawaited(_persistWorkflowLoraDraft());
      },
      onToggleActive: (item) {
        final current = _workflowLoraEdits[item.key]?.active ?? item.active;
        final next = !current;
        _updateWorkflowLoraEdit(template, item, active: next);
        unawaited(_persistWorkflowLoraDraft());
        unawaited(_syncLoraTriggerWords(item.key.name, active: next));
      },
      onRemove: (item) {
        _updateWorkflowLoraEdit(template, item, removed: true);
        unawaited(_persistWorkflowLoraDraft());
        unawaited(_syncLoraTriggerWords(item.key.name, active: false));
      },
      onToggleDraftActive: (index) {
        final lora = _loras[index];
        final next = !lora.active;
        _edit(() => lora.active = next);
        unawaited(_syncLoraTriggerWords(lora.name, active: next));
      },
      onToggleDraftLink: (index) {
        final lora = _loras[index];
        final nextLinked = !lora.linkWeights;
        _edit(() {
          lora.linkWeights = nextLinked;
          if (nextLinked) {
            final model = double.tryParse(lora.modelWeight.text.trim());
            if (model != null && model.isFinite) {
              lora.clipWeight.text = model.toStringAsFixed(2);
            }
          }
        });
        unawaited(_persistWorkflowLoraDraft());
      },
      onDraftWeight: (index, clip, value) {
        final lora = _loras[index];
        final controller = clip ? lora.clipWeight : lora.modelWeight;
        final text = value.toStringAsFixed(2);
        if (controller.text != text) {
          controller.text = text;
          _edit(() {});
        }
      },
      onRemoveDraft: (index) {
        final removed = _loras[index];
        _edit(() => _loras.removeAt(index));
        _disposeLora(removed);
        unawaited(_syncLoraTriggerWords(removed.name, active: false));
      },
      onDropLora:
          ({
            ComfyUIWorkflowLora? nativeItem,
            int? draftIndex,
            required String targetNode,
            int? insertBeforeDraftIndex,
            ComfyUIWorkflowLoraKey? insertBeforeNativeKey,
          }) => _handleDropLora(
            template,
            nativeItem: nativeItem,
            draftIndex: draftIndex,
            targetNode: targetNode,
            insertBeforeDraftIndex: insertBeforeDraftIndex,
            insertBeforeNativeKey: insertBeforeNativeKey,
          ),
      onCommit: () => unawaited(_persistWorkflowLoraDraft()),
    );
  }

  void _handleDropLora(
    WorkflowTemplate template, {
    ComfyUIWorkflowLora? nativeItem,
    int? draftIndex,
    required String targetNode,
    int? insertBeforeDraftIndex,
    ComfyUIWorkflowLoraKey? insertBeforeNativeKey,
  }) {
    if (nativeItem == null && draftIndex == null) return;
    if (nativeItem != null && nativeItem.locked) return;
    if (nativeItem != null && insertBeforeNativeKey == nativeItem.key) return;
    if (draftIndex != null && insertBeforeDraftIndex == draftIndex) return;

    var movingDraftIndex = draftIndex;
    var insertDraftAt = insertBeforeDraftIndex;
    final promotedNativeKeys = <ComfyUIWorkflowLoraKey>[];
    final promotedDrafts = <_WorkbenchLoraDraft>[];
    var insertedIndex = -1;

    _edit(() {
      if (insertBeforeNativeKey != null) {
        final targetGroup = _loraGraphGroups
            .where((g) => g.node == targetNode)
            .firstOrNull;
        if (targetGroup != null) {
          var reachedAnchor = false;
          for (final entry in targetGroup.entries) {
            if (_workflowLoraEdits[entry.key]?.removed == true) continue;
            if (entry.key == insertBeforeNativeKey) reachedAnchor = true;
            if (!reachedAnchor || entry.locked) continue;
            if (nativeItem != null && entry.key == nativeItem.key) continue;
            final edit = _workflowLoraEdits[entry.key];
            final model = edit?.model ?? entry.model;
            final clip = edit?.clip ?? entry.clip ?? model;
            final active = edit?.active ?? entry.active;
            promotedNativeKeys.add(entry.key);
            promotedDrafts.add(
              _WorkbenchLoraDraft(
                ComfyUILora(
                  name: entry.key.name,
                  modelStrength: model,
                  clipStrength: clip,
                  workflowNode: targetNode,
                  active: active,
                  linkWeights: edit?.linkWeights ?? true,
                ),
              ),
            );
            _workflowLoraEdits[entry.key] = ComfyUIWorkflowLoraEdit(
              templateId: template.id,
              version: template.version,
              key: entry.key,
              model: edit?.model,
              clip: edit?.clip,
              active: edit?.active,
              removed: true,
            );
          }
        }
      }

      if (promotedDrafts.isNotEmpty) {
        final firstTargetDraft = _loras.indexWhere(
          (item) => item.workflowNode == targetNode,
        );
        final anchorInsert = firstTargetDraft == -1
            ? _loras.length
            : firstTargetDraft;
        _loras.insertAll(anchorInsert, promotedDrafts);
        insertedIndex = anchorInsert;
        if (movingDraftIndex != null && movingDraftIndex! >= anchorInsert) {
          movingDraftIndex = movingDraftIndex! + promotedDrafts.length;
        }
      }

      final _WorkbenchLoraDraft moving;
      if (nativeItem != null) {
        final edit = _workflowLoraEdits[nativeItem.key];
        final model = edit?.model ?? nativeItem.model;
        final clip = edit?.clip ?? nativeItem.clip ?? model;
        final active = edit?.active ?? nativeItem.active;
        _workflowLoraEdits[nativeItem.key] = ComfyUIWorkflowLoraEdit(
          templateId: template.id,
          version: template.version,
          key: nativeItem.key,
          model: edit?.model,
          clip: edit?.clip,
          active: edit?.active,
          removed: true,
        );
        moving = _WorkbenchLoraDraft(
          ComfyUILora(
            name: nativeItem.key.name,
            modelStrength: model,
            clipStrength: clip,
            workflowNode: targetNode,
            active: active,
            linkWeights: edit?.linkWeights ?? true,
          ),
        );
      } else {
        final removedFrom = movingDraftIndex!;
        moving = _loras.removeAt(removedFrom);
        moving.workflowNode = targetNode;
        if (insertDraftAt != null && insertDraftAt! > removedFrom) {
          insertDraftAt = insertDraftAt! - 1;
        }
        if (insertedIndex > removedFrom) {
          insertedIndex--;
        }
      }

      if (insertedIndex != -1) {
        _loras.insert(insertedIndex, moving);
      } else if (insertDraftAt case final destIndex?) {
        _loras.insert(destIndex.clamp(0, _loras.length), moving);
      } else {
        final lastForNode = _loras.lastIndexWhere(
          (item) => item.workflowNode == targetNode,
        );
        _loras.insert(
          lastForNode == -1 ? _loras.length : lastForNode + 1,
          moving,
        );
      }
    });
    if (nativeItem != null || promotedNativeKeys.isNotEmpty) {
      unawaited(_persistWorkflowLoraDraft());
    }
  }
}

sealed class _DraggedLoraEntry {
  const _DraggedLoraEntry();
}

final class _DraggedNativeLora extends _DraggedLoraEntry {
  const _DraggedNativeLora(this.item, this.fromNode);
  final ComfyUIWorkflowLora item;
  final String fromNode;
}

final class _DraggedDraftLora extends _DraggedLoraEntry {
  const _DraggedDraftLora(this.index, this.lora);
  final int index;
  final _WorkbenchLoraDraft lora;
}

typedef _DropLoraCallback =
    void Function({
      ComfyUIWorkflowLora? nativeItem,
      int? draftIndex,
      required String targetNode,
      int? insertBeforeDraftIndex,
      ComfyUIWorkflowLoraKey? insertBeforeNativeKey,
    });

class _ImportedLoraSection extends StatefulWidget {
  const _ImportedLoraSection({
    super.key,
    required this.template,
    required this.previews,
    required this.targets,
    required this.activeBranchNodes,
    required this.draftLoras,
    required this.onAdd,
    required this.edits,
    required this.onWeight,
    required this.onToggleLink,
    required this.onToggleActive,
    required this.onRemove,
    required this.onToggleDraftActive,
    required this.onToggleDraftLink,
    required this.onDraftWeight,
    required this.onRemoveDraft,
    required this.onDropLora,
    required this.onCommit,
  });
  final WorkflowTemplate template;
  final ComfyUILoraPreviews? previews;
  final List<ComfyUIWorkflowLoraTarget> targets;
  final Set<String> activeBranchNodes;
  final List<_WorkbenchLoraDraft> draftLoras;
  final ValueChanged<String?>? onAdd;
  final Map<ComfyUIWorkflowLoraKey, ComfyUIWorkflowLoraEdit> edits;
  final void Function(ComfyUIWorkflowLora, bool clip, double) onWeight;
  final void Function(ComfyUIWorkflowLora, double model) onToggleLink;
  final ValueChanged<ComfyUIWorkflowLora> onToggleActive;
  final ValueChanged<ComfyUIWorkflowLora> onRemove;
  final ValueChanged<int> onToggleDraftActive;
  final ValueChanged<int> onToggleDraftLink;
  final void Function(int index, bool clip, double value) onDraftWeight;
  final ValueChanged<int> onRemoveDraft;
  final _DropLoraCallback onDropLora;
  final VoidCallback onCommit;

  @override
  State<_ImportedLoraSection> createState() => _ImportedLoraSectionState();
}

class _ImportedLoraSectionState extends State<_ImportedLoraSection> {
  Map<String, dynamic> _branch = const {};
  List<ComfyUIWorkflowLoraGroup> _groups = const [];
  Future<Map<String, ComfyUILoraPreview>>? _covers;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ImportedLoraSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.template != oldWidget.template ||
        widget.previews != oldWidget.previews ||
        widget.draftLoras.length != oldWidget.draftLoras.length) {
      _load();
    }
  }

  void _load() {
    final template = widget.template;
    _branch = comfyUIOutputBranch(
      template.workflowJson,
      template.outputSlots.single.nodeId,
    );
    _groups = comfyUIWorkflowLoraGroups(_branch);
    final names = {
      for (final group in _groups)
        for (final item in group.entries) item.key.name,
      for (final draft in widget.draftLoras) draft.name,
    };
    _covers = names.isEmpty ? null : widget.previews?.load(names.toList());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final targetByNode = {
      for (final target in widget.targets) target.node: target,
    };
    final knownNodes = {
      for (final group in _groups) group.node,
      for (final target in widget.targets) target.node,
    };
    final groups = <ComfyUIWorkflowLoraGroup>[
      ..._groups,
      for (final target in widget.targets)
        if (!_groups.any((group) => group.node == target.node))
          (
            node: target.node,
            type: target.type,
            source: null,
            modelOnly: target.modelOnly,
            entries: const [],
          ),
    ];
    final orphanDrafts = [
      for (final (index, lora) in widget.draftLoras.indexed)
        if (lora.workflowNode == null ||
            !knownNodes.contains(lora.workflowNode))
          (index, lora),
    ];
    final hasRows = groups.isNotEmpty || orphanDrafts.isNotEmpty;
    return FutureBuilder<Map<String, ComfyUILoraPreview>>(
      future: _covers,
      builder: (context, snapshot) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 20),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.wbLora,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (hasRows) ...[
                SizedBox(
                  width: 60,
                  child: Text(
                    l10n.wbModelWeight,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
                const SizedBox(width: 22),
                SizedBox(
                  width: 60,
                  child: Text(
                    l10n.wbClipWeight,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
              ],
              SizedBox(
                width: 24,
                child: IconButton(
                  key: const ValueKey('workbench-add-lora'),
                  tooltip: l10n.wbAddLora,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 24,
                    height: 24,
                  ),
                  onPressed: widget.onAdd == null
                      ? null
                      : () => widget.onAdd!(null),
                  icon: const Icon(Icons.add, size: 17),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          if (!hasRows && widget.onAdd == null)
            Text(l10n.wbLoraEmpty, style: theme.textTheme.bodySmall),
          for (final group in groups)
            _groupSection(
              context,
              group: group,
              canAddToNode: targetByNode.containsKey(group.node),
              covers: snapshot.data,
            ),
          ..._groupRows(
            context,
            orphanDrafts,
            (index, lora) => _draftRow(
              context,
              index: index,
              lora: lora,
              preview: snapshot.data?[lora.name],
              modelOnly: false,
            ),
          ),
        ],
      ),
    );
  }

  Widget _groupSection(
    BuildContext context, {
    required ComfyUIWorkflowLoraGroup group,
    required bool canAddToNode,
    required Map<String, ComfyUILoraPreview>? covers,
  }) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final visibleNative = [
      for (final item in group.entries)
        if (widget.edits[item.key]?.removed != true) item,
    ];
    final drafts = [
      for (final (index, lora) in widget.draftLoras.indexed)
        if (lora.workflowNode == group.node) (index, lora),
    ];

    void acceptEnd(_DraggedLoraEntry data) {
      switch (data) {
        case _DraggedNativeLora(:final item):
          widget.onDropLora(nativeItem: item, targetNode: group.node);
        case _DraggedDraftLora(:final index):
          widget.onDropLora(draftIndex: index, targetNode: group.node);
      }
    }

    return DragTarget<_DraggedLoraEntry>(
      onWillAcceptWithDetails: (details) => switch (details.data) {
        _DraggedNativeLora(:final item) => !item.locked,
        _DraggedDraftLora() => true,
      },
      onAcceptWithDetails: (details) => acceptEnd(details.data),
      builder: (context, candidateData, rejectedData) {
        final hoveringGroup = candidateData.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: hoveringGroup
              ? BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: .05),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: theme.colorScheme.primary.withValues(alpha: .45),
                  ),
                )
              : null,
          padding: hoveringGroup
              ? const EdgeInsets.symmetric(horizontal: 3)
              : EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _groupHeader(context, group, canAddToNode),
              if (group.source case final source?)
                Text(
                  l10n.wbLoraConnected(source),
                  style: theme.textTheme.bodySmall,
                ),
              if (visibleNative.isEmpty &&
                  drafts.isEmpty &&
                  group.source == null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    l10n.wbLoraEmpty,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              for (final item in visibleNative)
                _row(item, covers?[item.key.name], group.modelOnly),
              ..._groupRows(
                context,
                drafts,
                (index, lora) => _draftRow(
                  context,
                  index: index,
                  lora: lora,
                  preview: covers?[lora.name],
                  modelOnly: group.modelOnly,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _groupHeader(
    BuildContext context,
    ComfyUIWorkflowLoraGroup group,
    bool canAddToNode,
  ) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final branchActive = widget.activeBranchNodes.contains(group.node);
    final label = comfyUIWorkflowNodeLabel(_branch, group.node, group.type);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 3),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: '#${group.node} · ${group.type}',
              child: Text(
                branchActive ? label : '$label · ${l10n.wbLoraBranchInactive}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: branchActive
                      ? null
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          if (canAddToNode && widget.onAdd != null)
            IconButton(
              key: ValueKey('workbench-add-lora-${group.node}'),
              tooltip: '${l10n.wbAddLora} · $label',
              onPressed: () => widget.onAdd!(group.node),
              icon: const Icon(Icons.add, size: 15),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 24, height: 24),
              visualDensity: VisualDensity.compact,
            ),
        ],
      ),
    );
  }

  Widget _dragHandle(
    BuildContext context, {
    required _DraggedLoraEntry payload,
    required String feedbackName,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Draggable<_DraggedLoraEntry>(
        data: payload,
        feedback: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(6),
          color: colors.surfaceContainerHigh,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 240),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              border: Border.all(color: colors.primary.withValues(alpha: .6)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.drag_indicator, size: 15, color: colors.primary),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    workflowLoraLabel(feedbackName),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        childWhenDragging: SizedBox(
          width: 20,
          height: 28,
          child: Icon(
            Icons.drag_indicator,
            size: 15,
            color: colors.primary.withValues(alpha: .45),
          ),
        ),
        child: SizedBox(
          width: 20,
          height: 28,
          child: Icon(
            Icons.drag_indicator,
            size: 15,
            color: colors.onSurfaceVariant.withValues(alpha: .72),
          ),
        ),
      ),
    );
  }

  Widget _dropRowWrapper({
    required Key key,
    required String targetNode,
    int? insertBeforeDraftIndex,
    ComfyUIWorkflowLoraKey? insertBeforeNativeKey,
    required Widget child,
  }) {
    return DragTarget<_DraggedLoraEntry>(
      key: key,
      onWillAcceptWithDetails: (details) => switch (details.data) {
        _DraggedNativeLora(:final item) =>
          !item.locked && item.key != insertBeforeNativeKey,
        _DraggedDraftLora(:final index) => index != insertBeforeDraftIndex,
      },
      onAcceptWithDetails: (details) {
        switch (details.data) {
          case _DraggedNativeLora(:final item):
            widget.onDropLora(
              nativeItem: item,
              targetNode: targetNode,
              insertBeforeDraftIndex: insertBeforeDraftIndex,
              insertBeforeNativeKey: insertBeforeNativeKey,
            );
          case _DraggedDraftLora(:final index):
            widget.onDropLora(
              draftIndex: index,
              targetNode: targetNode,
              insertBeforeDraftIndex: insertBeforeDraftIndex,
              insertBeforeNativeKey: insertBeforeNativeKey,
            );
        }
      },
      builder: (context, candidateData, rejectedData) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (candidateData.isNotEmpty)
            Container(
              height: 2,
              margin: const EdgeInsets.symmetric(vertical: 1),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          child,
        ],
      ),
    );
  }

  Widget _row(
    ComfyUIWorkflowLora item,
    ComfyUILoraPreview? preview,
    bool modelOnly,
  ) {
    final l10n = context.l10n;
    final edit = widget.edits[item.key];
    final id = '${item.key.node}-${item.key.index}';
    final model = edit?.model ?? item.model;
    final clip = edit?.clip ?? item.clip;
    final active = edit?.active ?? item.active;
    final theme = Theme.of(context);
    final linked = edit?.linkWeights ?? true;
    Widget weight({required bool clipWeight}) => _WorkflowLoraWeight(
      key: ValueKey(
        'workbench-workflow-lora-${clipWeight ? 'clip' : 'model'}-$id',
      ),
      label: clipWeight ? l10n.wbClipWeight : l10n.wbModelWeight,
      value: clipWeight ? clip ?? model : model,
      hint: clipWeight && clip == null ? l10n.wbLoraFollowsModel : null,
      onChange: item.locked
          ? null
          : (value) {
              widget.onWeight(item, clipWeight, value);
              if (!clipWeight && linked && !modelOnly) {
                widget.onWeight(item, true, value);
              }
            },
      onDrag: (dragging) => setState(() => _dragging = dragging),
      onCommit: widget.onCommit,
    );
    return _dropRowWrapper(
      key: ValueKey('workbench-workflow-lora-$id'),
      targetNode: item.key.node,
      insertBeforeNativeKey: item.key,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            if (!item.locked)
              _dragHandle(
                context,
                payload: _DraggedNativeLora(item, item.key.node),
                feedbackName: item.key.name,
              )
            else
              const SizedBox(width: 20),
            Expanded(
              child: _LoraSelectableBox(
                toggleKey: ValueKey('workbench-workflow-lora-toggle-$id'),
                name: item.key.name,
                previews: widget.previews,
                uri: preview?.cover,
                suppress: _dragging,
                active: active,
                locked: item.locked,
                onToggle: item.locked
                    ? null
                    : () => widget.onToggleActive(item),
              ),
            ),
            const SizedBox(width: 4),
            SizedBox(width: 60, child: weight(clipWeight: false)),
            SizedBox(
              width: 22,
              child: modelOnly || item.locked
                  ? null
                  : IconButton(
                      key: ValueKey('workbench-workflow-lora-link-$id'),
                      tooltip: linked ? '已链接 CLIP 权重（点击断开）' : '链接模型与 CLIP 权重',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 20,
                        height: 20,
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => widget.onToggleLink(item, model),
                      icon: Icon(
                        linked ? Icons.link : Icons.link_off,
                        size: 13,
                        color: linked
                            ? WorkbenchTokens.accent
                            : WorkbenchTokens.faint,
                      ),
                    ),
            ),
            SizedBox(
              width: 60,
              child: modelOnly
                  ? Text(
                      l10n.wbLoraClipUnused,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelSmall,
                    )
                  : weight(clipWeight: true),
            ),
            SizedBox(
              width: 24,
              child: item.locked
                  ? null
                  : IconButton(
                      key: ValueKey('workbench-workflow-lora-remove-$id'),
                      tooltip: l10n.common_delete,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 24,
                        height: 24,
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => widget.onRemove(item),
                      icon: const Icon(Icons.close, size: 15),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _draftRow(
    BuildContext context, {
    required int index,
    required _WorkbenchLoraDraft lora,
    required ComfyUILoraPreview? preview,
    required bool modelOnly,
  }) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final model = double.tryParse(lora.modelWeight.text.trim()) ?? 1.0;
    final clip = double.tryParse(lora.clipWeight.text.trim()) ?? 1.0;
    final linked = lora.linkWeights;
    Widget weight({required bool clipWeight}) => _WorkflowLoraWeight(
      label: clipWeight ? l10n.wbClipWeight : l10n.wbModelWeight,
      value: clipWeight ? clip : model,
      hint: null,
      onChange: (value) {
        widget.onDraftWeight(index, clipWeight, value);
        if (!clipWeight && linked && !modelOnly) {
          widget.onDraftWeight(index, true, value);
        }
      },
      onDrag: (dragging) => setState(() => _dragging = dragging),
      onCommit: widget.onCommit,
    );
    final rowContent = Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          _dragHandle(
            context,
            payload: _DraggedDraftLora(index, lora),
            feedbackName: lora.name,
          ),
          Expanded(
            child: _LoraSelectableBox(
              toggleKey: ValueKey('workbench-draft-lora-toggle-$index'),
              name: lora.name,
              previews: widget.previews,
              uri: preview?.cover,
              suppress: _dragging,
              active: lora.active,
              locked: false,
              onToggle: () => widget.onToggleDraftActive(index),
            ),
          ),
          const SizedBox(width: 4),
          SizedBox(width: 60, child: weight(clipWeight: false)),
          SizedBox(
            width: 22,
            child: modelOnly
                ? null
                : IconButton(
                    key: ValueKey('workbench-draft-lora-link-$index'),
                    tooltip: linked ? '已链接 CLIP 权重（点击断开）' : '链接模型与 CLIP 权重',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 20,
                      height: 20,
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => widget.onToggleDraftLink(index),
                    icon: Icon(
                      linked ? Icons.link : Icons.link_off,
                      size: 13,
                      color: linked
                          ? WorkbenchTokens.accent
                          : WorkbenchTokens.faint,
                    ),
                  ),
          ),
          SizedBox(
            width: 60,
            child: modelOnly
                ? Text(
                    l10n.wbLoraClipUnused,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall,
                  )
                : weight(clipWeight: true),
          ),
          SizedBox(
            width: 24,
            child: IconButton(
              key: ValueKey('workbench-draft-lora-remove-$index'),
              tooltip: l10n.common_delete,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 24, height: 24),
              visualDensity: VisualDensity.compact,
              onPressed: () => widget.onRemoveDraft(index),
              icon: const Icon(Icons.close, size: 15),
            ),
          ),
        ],
      ),
    );
    final targetNode = lora.workflowNode;
    if (targetNode == null) {
      return KeyedSubtree(key: ObjectKey(lora), child: rowContent);
    }
    return _dropRowWrapper(
      key: ObjectKey(lora),
      targetNode: targetNode,
      insertBeforeDraftIndex: index,
      child: rowContent,
    );
  }
}

String workflowLoraLabel(String path) {
  final file = path.replaceAll('\\', '/').split('/').last;
  return file.replaceFirst(
    RegExp(r'\.(safetensors|ckpt|pt|pth|bin)$', caseSensitive: false),
    '',
  );
}

class _LoraSelectableBox extends StatelessWidget {
  const _LoraSelectableBox({
    this.toggleKey,
    required this.name,
    required this.previews,
    this.uri,
    this.suppress = false,
    required this.active,
    this.locked = false,
    required this.onToggle,
  });

  final Key? toggleKey;
  final String name;
  final ComfyUILoraPreviews? previews;
  final Uri? uri;
  final bool suppress;
  final bool active;
  final bool locked;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final highlightColor = Color.alphaBlend(
      scheme.primary.withValues(alpha: .14),
      scheme.surface,
    );
    final content = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: active ? highlightColor : Colors.transparent,
        border: Border.all(
          color: active
              ? scheme.primary.withValues(alpha: .55)
              : scheme.outlineVariant.withValues(alpha: .45),
        ),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Opacity(
            opacity: active ? 1.0 : 0.55,
            child: uri != null
                ? _WorkflowLoraName(
                    name: name,
                    previews: previews,
                    uri: uri,
                    suppress: suppress,
                    active: active,
                    showText: false,
                  )
                : _DraftLoraName(
                    name: name,
                    previews: previews,
                    suppress: suppress,
                    active: active,
                    showText: false,
                  ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Tooltip(
              message: onToggle == null
                  ? name
                  : '$name · ${active ? l10n.wbLoraDisable : l10n.wbLoraEnable}',
              child: Text(
                workflowLoraLabel(name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: active ? scheme.onSurface : scheme.onSurfaceVariant,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
          ),
          if (locked) ...[
            const SizedBox(width: 4),
            Icon(Icons.lock_outline, size: 13, color: scheme.onSurfaceVariant),
          ],
        ],
      ),
    );
    if (onToggle == null) return content;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        key: toggleKey,
        borderRadius: BorderRadius.circular(6),
        onTap: onToggle,
        child: content,
      ),
    );
  }
}

class _WorkflowLoraName extends StatelessWidget {
  const _WorkflowLoraName({
    required this.name,
    required this.previews,
    required this.uri,
    required this.suppress,
    required this.active,
    this.showText = true,
  });

  final String name;
  final ComfyUILoraPreviews? previews;
  final Uri? uri;
  final bool suppress, active, showText;

  @override
  Widget build(BuildContext context) => _LoraHover(
    previews: previews,
    uri: uri,
    suppress: suppress,
    child: showText
        ? Row(
            children: [
              SizedBox.square(
                dimension: 23,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: _LoraCover(
                    previews: previews,
                    uri: uri,
                    fit: BoxFit.cover,
                    decodeWidth: 48,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  workflowLoraLabel(name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: active
                        ? null
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          )
        : SizedBox.square(
            dimension: 23,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: _LoraCover(
                previews: previews,
                uri: uri,
                fit: BoxFit.cover,
                decodeWidth: 48,
              ),
            ),
          ),
  );
}

class _WorkflowLoraWeight extends StatefulWidget {
  const _WorkflowLoraWeight({
    super.key,
    required this.label,
    required this.value,
    required this.hint,
    required this.onChange,
    required this.onDrag,
    required this.onCommit,
  });
  final String label;
  final double value;
  final String? hint;
  final ValueChanged<double>? onChange;
  final ValueChanged<bool> onDrag;
  final VoidCallback onCommit;

  @override
  State<_WorkflowLoraWeight> createState() => _WorkflowLoraWeightState();
}

class _WorkflowLoraWeightState extends State<_WorkflowLoraWeight> {
  double _start = 0, _distance = 0;
  bool _changed = false;

  void _finish() {
    widget.onDrag(false);
    if (_changed) widget.onCommit();
  }

  Future<void> _typeValue() async {
    final l10n = context.l10n;
    final controller = TextEditingController(text: widget.value.toString());
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: controller.text.length,
    );
    final value = await showDialog<double>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, redraw) {
          final parsed = double.tryParse(controller.text.trim());
          final valid =
              parsed != null && validComfyUIWorkflowLoraWeight(parsed);
          void done() {
            if (valid) Navigator.pop(context, parsed);
          }

          return AlertDialog(
            title: Text(widget.label),
            content: TextField(
              key: const ValueKey('workbench-workflow-lora-number'),
              controller: controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: const InputDecoration(hintText: '−10 … 10'),
              onChanged: (_) => redraw(() {}),
              onSubmitted: (_) => done(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.common_cancel),
              ),
              FilledButton(
                onPressed: valid ? done : null,
                child: Text(l10n.common_save),
              ),
            ],
          );
        },
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    if (mounted && value != null) {
      widget.onChange?.call(value);
      widget.onCommit();
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChange != null;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 3),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: enabled
            ? (_) {
                _start = widget.value;
                _distance = 0;
                _changed = false;
                widget.onDrag(true);
              }
            : null,
        onHorizontalDragUpdate: enabled
            ? (event) {
                _distance += event.delta.dx;
                final next = (_start + _distance / 100).clamp(
                  comfyUIWorkflowLoraMin,
                  comfyUIWorkflowLoraMax,
                );
                if (next != widget.value) {
                  _changed = true;
                  widget.onChange!(next);
                }
              }
            : null,
        onHorizontalDragEnd: enabled ? (_) => _finish() : null,
        onHorizontalDragCancel: enabled ? _finish : null,
        dragStartBehavior: DragStartBehavior.down,
        child: Material(
          color: scheme.surfaceContainerHighest.withValues(alpha: .55),
          borderRadius: BorderRadius.circular(5),
          child: InkWell(
            mouseCursor: enabled ? SystemMouseCursors.resizeLeftRight : null,
            borderRadius: BorderRadius.circular(5),
            onTap: enabled ? _typeValue : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Tooltip(
                message: widget.hint ?? widget.label,
                child: Text(
                  widget.hint ?? widget.value.toStringAsFixed(2),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
