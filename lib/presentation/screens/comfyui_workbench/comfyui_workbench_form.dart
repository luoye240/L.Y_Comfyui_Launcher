part of 'comfyui_workbench.dart';

extension _WorkbenchForm on ComfyUIWorkbenchState {
  /// Apply only LoRA and sampling. No prompt controller is touched here.
  Future<void> _workflowRecipes(BuildContext anchor) async {
    final template = _formTemplate;
    final scope = WorkflowRecipe.scopeFor(template);
    final l = context.l10n;
    void note(String text) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(text)));
    }

    try {
      final recipes = await widget.store.recipes.list(scope);
      if (!mounted || WorkflowRecipe.scopeFor(_formTemplate) != scope) return;
      if (!anchor.mounted) return;
      final box = anchor.findRenderObject() as RenderBox;
      final overlay =
          Overlay.of(anchor).context.findRenderObject() as RenderBox;
      final offset = box.localToGlobal(
        Offset(0, box.size.height + 4),
        ancestor: overlay,
      );
      final action = await showMenu<({String kind, WorkflowRecipe? value})>(
        context: anchor,
        position: RelativeRect.fromRect(
          offset & Size(box.size.width, 0),
          Offset.zero & overlay.size,
        ),
        constraints: const BoxConstraints(minWidth: 240, maxWidth: 320),
        items: [
          PopupMenuItem(
            enabled: false,
            child: Text(
              l.lyWorkflowRecipeHint,
              style: UiText.sans(12, color: WorkbenchTokens.muted),
            ),
          ),
          for (final r in recipes)
            PopupMenuItem(
              value: (kind: 'load', value: r),
              child: Row(
                children: [
                  if (_lastRecipeByScope[scope] == r.name)
                    const Icon(
                      Icons.check,
                      size: 16,
                      color: WorkbenchTokens.accent,
                    ),
                  Expanded(
                    child: Text(
                      r.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    '${r.loras.length} LoRA',
                    style: UiText.sans(11, color: WorkbenchTokens.muted),
                  ),
                  Builder(
                    builder: (ctx) => IconButton(
                      tooltip: l.common_delete,
                      icon: const Icon(Icons.delete_outline, size: 17),
                      onPressed: () =>
                          Navigator.pop(ctx, (kind: 'delete', value: r)),
                    ),
                  ),
                ],
              ),
            ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: (kind: 'save', value: null),
            child: Row(
              children: [
                const Icon(Icons.save_as_outlined, size: 18),
                const SizedBox(width: 10),
                Expanded(child: Text(l.wbSaveAs)),
              ],
            ),
          ),
        ],
      );
      if (action == null ||
          !mounted ||
          WorkflowRecipe.scopeFor(_formTemplate) != scope)
        return;
      if (action.kind == 'save') {
        var name = '';
        final chosen = await showDialog<String>(
          context: context,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, change) => AlertDialog(
              title: Text(l.wbSaveAs),
              content: TextField(
                autofocus: true,
                maxLength: 100,
                onChanged: (s) => change(() => name = s.trim()),
                decoration: InputDecoration(
                  labelText: l.wbPresetName,
                  errorText:
                      name.isNotEmpty &&
                          recipes.any(
                            (r) => r.name.toLowerCase() == name.toLowerCase(),
                          )
                      ? l.lyRecipeDuplicate
                      : null,
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(l.common_cancel),
                ),
                FilledButton(
                  onPressed:
                      name.isEmpty ||
                          recipes.any(
                            (r) => r.name.toLowerCase() == name.toLowerCase(),
                          )
                      ? null
                      : () => Navigator.pop(ctx, name),
                  child: Text(l.common_confirm),
                ),
              ],
            ),
          ),
        );
        if (chosen == null ||
            !mounted ||
            WorkflowRecipe.scopeFor(_formTemplate) != scope)
          return;
        final drafts = _capturedSamplerDrafts();
        final samples = _currentSamplerFormMap();
        final loras = <ComfyUILora>[];
        for (final draft in _loras) {
          if ((draft.workflowNode == null) != (_imported == null)) continue;
          final m = double.tryParse(draft.modelWeight.text.trim()),
              c = double.tryParse(draft.clipWeight.text.trim());
          if (m == null || c == null || !m.isFinite || !c.isFinite)
            throw const FormatException('Invalid weights');
          loras.add(
            ComfyUILora(
              name: draft.name,
              modelStrength: m,
              clipStrength: c,
              workflowNode: draft.workflowNode,
              active: draft.active,
              linkWeights: draft.linkWeights,
              group: draft.group,
              sha256: _loraFingerprints.hashFor(draft.name),
            ),
          );
        }
        final recipe = WorkflowRecipe(
          name: chosen,
          scope: scope,
          sampling: samples,
          nodes: drafts,
          loras: loras,
          edits: _imported == null ? [] : _workflowLoraEdits.values.toList(),
        );
        await widget.store.recipes.add(recipe);
        _lastRecipeByScope[scope] = recipe.name;
        note('${l.lyWorkflowRecipes}: $chosen');
        return;
      }
      final r = action.value!;
      if (action.kind == 'delete') {
        final yes = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(l.common_confirmDelete),
            content: Text(r.name),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l.common_cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l.common_confirm),
              ),
            ],
          ),
        );
        if (yes == true) {
          await widget.store.recipes.remove(scope, r.name);
          if (_lastRecipeByScope[scope] == r.name) {
            _lastRecipeByScope.remove(scope);
          }
        }
        return;
      }
      final samplers = _orderedWorkflowSamplers();
      final ids = samplers.map((n) => n.nodeId).toSet();
      final targets = _loraTargets.map((t) => t.node).toSet();
      final existing = {
        for (final g in _loraGraphGroups)
          for (final e in g.entries) e.key,
      };
      final missing = <String>{};
      if (r.nodes.keys.any((k) => !ids.contains(k)) ||
          r.edits.any(
            (e) =>
                e.templateId != template.id ||
                e.version != template.version ||
                !existing.contains(e.key),
          )) {
        note(l.lyRecipeUnavailable);
        return;
      }
      final catalog = _catalog?.loras;
      final resolved = <ComfyUILora>[];
      for (final item in r.loras) {
        final resolvedName = _resolveCatalogLoraName(
          item.name,
          sha256: item.sha256,
        );
        if (item.workflowNode != null && !targets.contains(item.workflowNode) ||
            catalog == null ||
            !catalog.any(
              (c) =>
                  comfyUIWorkflowLoraIdentity(c) ==
                  comfyUIWorkflowLoraIdentity(resolvedName),
            )) {
          missing.add(item.name);
          continue;
        }
        resolved.add(
          ComfyUILora(
            name: resolvedName,
            modelStrength: item.modelStrength,
            clipStrength: item.clipStrength,
            active: item.active,
            linkWeights: item.linkWeights,
            sha256: item.sha256,
            workflowNode: item.workflowNode,
          ),
        );
      }
      if (missing.isNotEmpty) {
        note('${l.lyRecipeUnavailable}: ${missing.join(', ')}');
        return;
      }
      // Preserve unsaved edits unless the user expressly selects Apply.
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(r.name),
          content: Text(l.lyConfirmRecipe),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l.common_cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l.common_confirm),
            ),
          ],
        ),
      );
      if (yes != true ||
          !mounted ||
          WorkflowRecipe.scopeFor(_formTemplate) != scope)
        return;
      _edit(() {
        _replaceLoras(resolved);
        _workflowLoraEdits
          ..clear()
          ..addEntries(r.edits.map((e) => MapEntry(e.key, e)));
        _samplerDrafts
          ..clear()
          ..addEntries(
            r.nodes.entries.map(
              (e) => MapEntry(e.key, Map<String, Object?>.of(e.value)),
            ),
          );
        final vals = r.sampling;
        if (vals['steps'] case final num v) _steps.text = v.toInt().toString();
        if (vals['cfg'] case final num v) _cfg.text = v.toString();
        if (vals['sampler'] case final String v) _sampler = v;
        if (vals['scheduler'] case final String v) _scheduler = v;
        if (vals['seed'] case final int v) _seed.text = v.toString();
        if (vals['random_seed'] case final bool v) _randomSeed = v;
        if (samplers.length >= 2) {
          _activeSamplerIndex = 0;
          _applySamplerToForm(samplers.first);
        }
        _formDraftVersion++;
      });
      unawaited(_refreshLoraTriggerWords());
      _lastRecipeByScope[scope] = r.name;
      note('${l.lyWorkflowRecipes}: ${r.name}');
    } catch (_) {
      note(l.wbSettingsError);
    }
  }

  WorkflowTemplate get _formTemplate =>
      _imported ??
      (_usesDiffusionModels
          ? ComfyUITextToImage.animaTemplate
          : ComfyUITextToImage.template);

  String? get _currentDefinitionsKey =>
      _workflowSelection == null || _catalog == null
      ? null
      : '${_catalog!.url}|$_workflowSelection';

  Future<void> _refreshWorkflowDefinitions() async {
    final template = _imported;
    final key = _currentDefinitionsKey;
    if (_workflowSchemaApi != null && key == _requestedDefinitionsKey) return;
    _workflowSchemaApi?.dispose(force: true);
    _workflowSchemaApi = null;
    if (template == null || key == null || key == _definitionsKey) return;
    final nodes = {
      for (final slot in template.parameterSlots)
        slot.nodeId: template.workflowJson[slot.nodeId],
    };
    final api = ComfyUIApiService(
      baseUrl: _catalog!.url,
      receiveTimeout: const Duration(seconds: 8),
      followRedirects: false,
    );
    _requestedDefinitionsKey = key;
    _workflowSchemaApi = api;
    try {
      final definitions = await getImportedWorkflowDefinitions(api, nodes);
      if (mounted &&
          identical(_workflowSchemaApi, api) &&
          _currentDefinitionsKey == key) {
        _edit(() {
          _workflowDefinitions = definitions;
          _definitionsKey = key;
        });
      }
    } catch (_) {
      // Keep the saved binding constraints available while the server is offline.
    } finally {
      if (identical(_workflowSchemaApi, api)) {
        _workflowSchemaApi = null;
        api.dispose();
      }
    }
  }

  WorkflowSlot? _formSlot(String id) {
    final template = _formTemplate;
    final slot = template.parameterSlots
        .where((item) => item.id == id)
        .firstOrNull;
    if (slot == null || slot.jsonMember != null || slot.field == null) {
      return slot;
    }
    final type = template.workflowJson[slot.nodeId]['class_type'] as String;
    final field = slot.field!;
    final definitions = _definitionsKey == _currentDefinitionsKey
        ? _workflowDefinitions
        : const <String, dynamic>{};
    final spec = definitions[type]?['input'];
    final shape = _imported == null
        ? _catalog?.inputDefinition(type, field)
        : spec?['required']?[field] ?? spec?['optional']?[field];
    if (shape is! List || shape.isEmpty) return slot;
    final options = shape.length > 1 && shape[1] is Map
        ? shape[1] as Map
        : const {};
    final liveMinimum = (options['min'] as num?)?.toDouble();
    final liveMaximum = (options['max'] as num?)?.toDouble();
    final savedMinimum = slot.min;
    final savedMaximum = slot.max;
    var step = (options['step'] as num?)?.toDouble() ?? slot.step;
    if ((id == 'width' || id == 'height') &&
        step != null &&
        slot.step != null) {
      final saved = max(1, slot.step!.round());
      final live = max(1, step.round());
      step = (live * (saved ~/ live.gcd(saved))).toDouble();
    }
    return WorkflowSlot(
      id: slot.id,
      direction: slot.direction,
      dataType: slot.dataType,
      nodeId: slot.nodeId,
      field: slot.field,
      label: slot.label,
      min: savedMinimum == null || liveMinimum == null
          ? savedMinimum ?? liveMinimum
          : max(savedMinimum, liveMinimum),
      max: savedMaximum == null || liveMaximum == null
          ? savedMaximum ?? liveMaximum
          : min(savedMaximum, liveMaximum),
      step: step,
      choices: extractChoiceListFromObjectInfoField(shape) ?? slot.choices,
    );
  }

  Widget _promptEditor() {
    final l10n = context.l10n;
    final hasPositive = _hasSlot('positive');
    final hasNegative = _hasSlot('negative');
    final showNegative = hasNegative && (_negativeTab || !hasPositive);
    final promptLockedBySame =
        _dualPassEnabled && _activePass == 1 && _samePrompts;
    final height = (_panelWidths['promptHeight'] ?? 116.0).clamp(80.0, 620.0);
    Widget input(bool negative, bool enabled) {
      final controller = negative ? _negative : _positive;
      return ExcludeFocus(
        excluding: showNegative != negative || !enabled,
        child: workbenchPromptClipboard(
          controller,
          Focus(
            onFocusChange: (focused) {
              if (focused) _rememberBlockTarget(controller);
            },
            child: TextField(
              key: ValueKey('workbench-${negative ? 'negative' : 'positive'}'),
              enabled: enabled,
              readOnly: promptLockedBySame,
              controller: controller,
              style: promptLockedBySame
                  ? const TextStyle(color: WorkbenchTokens.faint)
                  : null,
              contextMenuBuilder: (context, editable) =>
                  workbenchPromptContextMenu(context, editable, controller),
              scrollController: negative ? _negativeScroll : _positiveScroll,
              onChanged: promptLockedBySame ? null : (_) => _edit(() {}),
              expands: true,
              minLines: null,
              maxLines: null,
              textAlignVertical: TextAlignVertical.top,
              decoration: InputDecoration(
                hintText: negative ? l10n.wbNegative : l10n.wbPositive,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.all(10),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      key: const ValueKey('workbench-prompt-editor'),
      decoration: BoxDecoration(
        color: promptLockedBySame
            ? const Color(0xFFF3F4F6)
            : WorkbenchTokens.card,
        border: Border.all(color: WorkbenchTokens.border),
        borderRadius: BorderRadius.circular(WorkbenchTokens.controlRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WorkbenchUnderlineTabBar<bool>(
            expandTabs: true,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            tabs: [
              (
                value: false,
                label: l10n.wbPositive,
                key: const ValueKey('workbench-prompt-tab-positive'),
                enabled: hasPositive,
              ),
              (
                value: true,
                label: l10n.wbNegative,
                key: const ValueKey('workbench-prompt-tab-negative'),
                enabled: hasNegative,
              ),
            ],
            selected: showNegative,
            onSelected: (negative) {
              if (negative != showNegative) {
                FocusManager.instance.primaryFocus?.unfocus();
              }
              _edit(() {
                _negativeTab = negative;
                _rememberBlockTarget(negative ? _negative : _positive);
              });
            },
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (promptLockedBySame)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE5E7EB),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      '同提示词锁定',
                      style: UiText.sans(10.5, color: WorkbenchTokens.muted),
                    ),
                  ),
                if (!promptLockedBySame)
                  ..._blockActions(
                    showNegative ? l10n.wbNegative : l10n.wbPositive,
                    showNegative ? _negative : _positive,
                  ),
              ],
            ),
          ),
          _FrozenPromptBlocksRow(
            key: const ValueKey('workbench-frozen-blocks-row'),
            controller: showNegative ? _negative : _positive,
            readOnly: promptLockedBySame,
            onChange: (change) =>
                _changeFrozen(showNegative ? _negative : _positive, change),
          ),
          _FrozenText(showNegative ? _negative : _positive, trailing: false),
          SizedBox(
            height: height,
            child: IndexedStack(
              index: showNegative ? 1 : 0,
              sizing: StackFit.expand,
              children: [
                KeyedSubtree(
                  key: const PageStorageKey('workbench-positive-scroll'),
                  child: input(false, hasPositive),
                ),
                KeyedSubtree(
                  key: const PageStorageKey('workbench-negative-scroll'),
                  child: input(true, hasNegative),
                ),
              ],
            ),
          ),
          _FrozenText(showNegative ? _negative : _positive, trailing: true),
          SizedBox(
            height: 12,
            child: WorkbenchResizeSeam(
              key: const ValueKey('workbench-resize-prompt'),
              label: showNegative ? l10n.wbNegative : l10n.wbPositive,
              axis: Axis.vertical,
              onDelta: (delta) => _edit(
                () => _panelWidths['promptHeight'] =
                    ((_panelWidths['promptHeight'] ?? height) + delta).clamp(
                      80.0,
                      620.0,
                    ),
              ),
              onEnd: _savePanelWidths,
            ),
          ),
          if (!hasPositive || !hasNegative)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Text(
                l10n.wbPromptUnmapped,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }

  Widget _triggerWordsEditor() {
    final visibleTokens = _currentTriggerTokens;
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    const triggerBlue = WorkbenchTokens.accent;
    return Container(
      key: const ValueKey('workbench-trigger-words-editor'),
      decoration: BoxDecoration(
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
            child: Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: l10n.wbLoraTriggerWords,
                    child: Text(
                      l10n.wbLoraTriggerWords,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                if (visibleTokens.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(
                    '${visibleTokens.where((t) => t.active).length}/${visibleTokens.length}',
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                Tooltip(
                  message: '重新检测已启用 LoRA 触发词',
                  child: InkWell(
                    key: const ValueKey('workbench-trigger-words-refresh'),
                    borderRadius: BorderRadius.circular(5),
                    onTap: () => unawaited(_refreshLoraTriggerWords()),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 3,
                        children: [
                          const Icon(
                            Icons.refresh,
                            size: 13,
                            color: WorkbenchTokens.accent,
                          ),
                          Text(
                            '刷新',
                            style: UiText.sans(
                              11,
                              weight: FontWeight.w500,
                              color: WorkbenchTokens.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (visibleTokens.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
              child: Text(
                l10n.wbTriggerWordsEmpty,
                style: TextStyle(
                  fontSize: 11.5,
                  color: colors.onSurfaceVariant.withValues(alpha: .72),
                ),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 34, maxHeight: 118),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final token in visibleTokens)
                      _buildTriggerWordChip(
                        context,
                        token,
                        accentBlue: triggerBlue,
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTriggerWordChip(
    BuildContext context,
    WorkbenchTriggerToken token, {
    required Color accentBlue,
  }) {
    final colors = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final active = token.active;
    return Tooltip(
      message: '${token.word} · ${l10n.wbTriggerWordToggleHint}',
      child: InkWell(
        key: ValueKey('workbench-trigger-pill-${token.loraKey}-${token.word}'),
        onTap: () => _toggleTriggerToken(token),
        borderRadius: BorderRadius.circular(5),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: active
                ? accentBlue.withValues(alpha: .10)
                : colors.surfaceContainerHighest.withValues(alpha: .35),
            border: Border.all(
              color: active ? accentBlue : colors.outlineVariant,
              width: 1.2,
            ),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            token.word,
            style: TextStyle(
              fontSize: 12,
              height: 1.2,
              fontWeight: active ? FontWeight.w500 : FontWeight.normal,
              color: active
                  ? accentBlue
                  : colors.onSurfaceVariant.withValues(alpha: .65),
              decoration: active ? null : TextDecoration.lineThrough,
            ),
          ),
        ),
      ),
    );
  }

  void _updateRole(int index, {String? name, String? text, String? slot}) {
    final role = _roles[index];
    _edit(
      () => _roles[index] = ComfyUIPromptRole(
        id: role.id,
        name: name ?? role.name,
        text: text ?? role.text,
        slotId: slot == '' ? null : slot ?? role.slotId,
      ),
    );
  }

  Widget _formGroup(Widget child, {Key? key}) => DecoratedBox(
    key: key,
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(6),
    ),
    child: child,
  );

  Future<void> _chooseReference(WorkflowSlot slot) async {
    final key = _workflowSelection;
    if (key == null) return;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        lockParentWindow: true,
      );
      final path = result?.files.single.path;
      if (!mounted || key != _workflowSelection || path == null) return;
      _edit(() => _referenceDrafts.putIfAbsent(key, () => {})[slot.id] = path);
    } catch (_) {
      if (mounted && key == _workflowSelection) {
        _edit(() => _error = context.l10n.wbReferenceMissing);
      }
    }
  }

  Map<String, dynamic> _activeFormBranch(WorkflowTemplate template) {
    final graph = buildImportedComfyUIWorkflow(template, {
      'image_review': _imageReview,
    });
    return comfyUIOutputBranch(
      graph,
      template.outputSlots.single.nodeId,
      activeSwitchesOnly: true,
    );
  }

  Widget _referenceEditor() {
    final template = _imported;
    if (template == null) return const SizedBox.shrink();
    final slots = ComfyUITextToImage.referenceSlots(
      template,
      _activeFormBranch(template),
    );
    final review = _formSlot('image_review');
    if (slots.isEmpty && review == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final paths = _referenceDrafts[_workflowSelection];
    String hint(WorkflowSlot slot) =>
        '${template.name} · v${template.version} · #${slot.nodeId}';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: _formGroup(
        key: const ValueKey('workbench-references'),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, slot) in slots.indexed) ...[
              if (index > 0) const Divider(height: 1),
              Padding(
                key: ValueKey('workbench-reference-${slot.nodeId}'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                child: Row(
                  children: [
                    if (paths?[slot.id] case final path?) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Image.file(
                          File(path),
                          width: 32,
                          height: 32,
                          cacheWidth: 96,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Tooltip(
                            message: l10n.wbReferenceMissing,
                            child: const Icon(
                              Icons.broken_image_outlined,
                              size: 30,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                    ],
                    Expanded(
                      child: Tooltip(
                        message: paths?[slot.id] == null && !slot.required
                            ? '${hint(slot)}\n${l10n.wbReferenceBranchDefault}'
                            : hint(slot),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              slot.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                            Text(
                              switch (paths?[slot.id]) {
                                final path? => p.basename(path),
                                null when !slot.required =>
                                  l10n.wbReferenceFromWorkflow,
                                null => l10n.wbReferenceMissing,
                              },
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    _compactIconButton(
                      key: ValueKey('workbench-pick-reference-${slot.nodeId}'),
                      tooltip: paths?[slot.id] == null
                          ? l10n.wbChooseReference
                          : l10n.wbReplaceReference,
                      onPressed: () => _chooseReference(slot),
                      icon: const Icon(
                        Icons.add_photo_alternate_outlined,
                        size: 17,
                      ),
                    ),
                    if (paths?[slot.id] != null)
                      _compactIconButton(
                        tooltip: l10n.common_delete,
                        onPressed: () => _edit(() => paths!.remove(slot.id)),
                        icon: const Icon(Icons.close, size: 16),
                      ),
                  ],
                ),
              ),
            ],
            if (review != null) ...[
              if (slots.isNotEmpty) const Divider(height: 1),
              Tooltip(
                message: '${hint(review)} · ${review.label}',
                child: WorkbenchSwitchRow(
                  dense: true,
                  title: l10n.wbWorkflowImageReview,
                  value: _imageReview,
                  onChanged: (value) => _edit(() => _imageReview = value),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  (int, int)? _fixedDimensions() {
    final template = _imported;
    if (template == null) return null;
    final sizes = <(int, int)>{};
    for (final node in _activeFormBranch(template).values) {
      final type = node['class_type'] as String;
      if (!(type.startsWith('Empty') && type.contains('Latent')) &&
          type != 'ImageScale') {
        continue;
      }
      final input = node['inputs'] as Map;
      final width = input['width'];
      final height = input['height'];
      if (width is int && height is int && width > 0 && height > 0) {
        sizes.add((width, height));
      }
    }
    return sizes.length == 1 ? sizes.single : null;
  }

  int? _nearestDimension(int? value, WorkflowSlot slot) {
    final step = max(1, slot.step?.round() ?? 1);
    final unit = 16 * (step ~/ 16.gcd(step));
    final minimum = max(1, slot.min?.ceil() ?? 1);
    final first = ((minimum + unit - 1) ~/ unit) * unit;
    final last = slot.max == null ? null : (slot.max!.floor() ~/ unit) * unit;
    if (last != null && first > last) return null;
    final estimate = max(
      first,
      (((value ?? first) + unit ~/ 2) ~/ unit) * unit,
    );
    return last == null ? estimate : min(estimate, last);
  }

  Widget _dimensionsEditor() {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final width = _formSlot('width');
    final height = _formSlot('height');
    final fixed = width == null || height == null ? _fixedDimensions() : null;
    final suggestions = <(TextEditingController, int)>[];
    var hasInvalidSize = false;

    Widget dimension(
      String shortPrefix,
      String label,
      WorkflowSlot? slot,
      TextEditingController controller,
      int? fixedValue,
    ) {
      final value = int.tryParse(controller.text.trim());
      final invalid =
          slot != null &&
          (value == null || !ComfyUITextToImage.validDimension(value, slot));
      if (invalid) {
        hasInvalidSize = true;
        if (_nearestDimension(value, slot) case final nearest?) {
          suggestions.add((controller, nearest));
        }
      }
      return DecoratedBox(
        key: slot == null ? null : ValueKey('workbench-${slot.id}'),
        decoration: BoxDecoration(
          color: const Color(0xfff1f2f4),
          borderRadius: BorderRadius.circular(5),
        ),
        child: SizedBox(
          height: 32,
          child: slot == null
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      shortPrefix,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      fixedValue?.toString() ?? '–',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ],
                )
              : Semantics(
                  label: label,
                  child: Tooltip(
                    message: label,
                    child: TextField(
                      controller: controller,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => _edit(() {}),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: invalid ? colors.error : colors.onSurface,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        prefixIcon: Padding(
                          padding: const EdgeInsets.only(left: 8, right: 2),
                          child: Text(
                            shortPrefix,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 0,
                          minHeight: 0,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 8,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(5),
                          borderSide: BorderSide(color: colors.primary),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      );
    }

    final sizes = [
      if (width != null && height != null)
        for (final option in [
          (1536, 1024, Icons.crop_landscape, l10n.gen_landscape),
          (1024, 1536, Icons.crop_portrait, l10n.gen_portrait),
          (1024, 1024, Icons.crop_square, l10n.gen_square),
          (1920, 832, Icons.crop_16_9, '宽屏'),
          (832, 1920, Icons.stay_current_portrait, '长竖图'),
        ])
          if (ComfyUITextToImage.validDimension(option.$1, width) &&
              ComfyUITextToImage.validDimension(option.$2, height))
            option,
    ];
    final fixedSize = width == null && height == null;
    final widthField = dimension(
      l10n.wbWidthShort,
      l10n.wbWidth,
      width,
      _width,
      fixed?.$1,
    );
    final heightField = dimension(
      l10n.wbHeightShort,
      l10n.wbHeight,
      height,
      _height,
      fixed?.$2,
    );
    return Column(
      key: const ValueKey('workbench-image-dimensions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Text(
          l10n.gen_image,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        if (fixedSize)
          Text(
            fixed == null
                ? l10n.wbWorkflowSize
                : '${l10n.wbWorkflowSize} · ${fixed.$1} × ${fixed.$2}',
            key: const ValueKey('workbench-fixed-size'),
            style: const TextStyle(fontSize: 12),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final presets = <Widget>[
                if (sizes.isNotEmpty) ...[
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xfff1f2f4),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final (w, h, icon, label) in sizes)
                            Tooltip(
                              message: '$label · $w × $h',
                              child: IconButton(
                                key: ValueKey('workbench-size-$w-$h'),
                                isSelected:
                                    int.tryParse(_width.text) == w &&
                                    int.tryParse(_height.text) == h,
                                onPressed: () => _edit(() {
                                  _width.text = '$w';
                                  _height.text = '$h';
                                }),
                                icon: Icon(icon, size: 15),
                                style:
                                    IconButton.styleFrom(
                                      foregroundColor: colors.onSurfaceVariant,
                                      fixedSize: const Size.square(24),
                                      minimumSize: const Size.square(24),
                                      padding: EdgeInsets.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ).copyWith(
                                      backgroundColor:
                                          WidgetStateProperty.resolveWith(
                                            (states) =>
                                                states.contains(
                                                  WidgetState.selected,
                                                )
                                                ? colors.surface
                                                : Colors.transparent,
                                          ),
                                    ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                if (width != null && height != null)
                  LayoutSizePicker.generation(
                    key: const ValueKey('workbench-size-presets'),
                    board: _penna.layoutBoard,
                    sizeChanges: Listenable.merge([_width, _height]),
                    snap: () => _penna.config?.config.layoutSnap ?? 16,
                    readSize: () => (
                      width: (int.tryParse(_width.text) ?? 1024).clamp(
                        minLayoutSide,
                        maxLayoutSide,
                      ),
                      height: (int.tryParse(_height.text) ?? 1024).clamp(
                        minLayoutSide,
                        maxLayoutSide,
                      ),
                    ),
                    canSave: (s) =>
                        s.width == int.tryParse(_width.text) &&
                        s.height == int.tryParse(_height.text) &&
                        ComfyUITextToImage.validDimension(s.width, width) &&
                        ComfyUITextToImage.validDimension(s.height, height),
                    onSize: (s) {
                      int? fit(int v, WorkflowSlot slot) =>
                          ComfyUITextToImage.validDimension(v, slot)
                          ? v
                          : _nearestDimension(v, slot);
                      final w = fit(s.width, width);
                      final h = fit(s.height, height);
                      if (w == null ||
                          h == null ||
                          !ComfyUITextToImage.validDimension(w, width) ||
                          !ComfyUITextToImage.validDimension(h, height)) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(l10n.wbDimensionInvalid)),
                        );
                        return;
                      }
                      _edit(() {
                        _width.text = w.toString();
                        _height.text = h.toString();
                      });
                      if (w != s.width || h != s.height) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('${l10n.wbUseNearestSize} · $w × $h'),
                          ),
                        );
                      }
                    },
                  ),
              ];
              final dimensions = <Widget>[
                Expanded(child: widthField),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Text('×', style: TextStyle(fontSize: 12)),
                ),
                Expanded(child: heightField),
                if (width != null && height != null)
                  _compactIconButton(
                    tooltip: l10n.wbSwapSize,
                    icon: const Icon(Icons.swap_horiz, size: 16),
                    onPressed: () => _edit(() {
                      final previous = _width.text;
                      _width.text = _height.text;
                      _height.text = previous;
                    }),
                  ),
              ];
              if (constraints.maxWidth < 370 && presets.isNotEmpty) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      runSpacing: 4,
                      children: presets,
                    ),
                    const SizedBox(height: 5),
                    Row(children: dimensions),
                  ],
                );
              }
              return Row(children: [...presets, ...dimensions]);
            },
          ),
        if (hasInvalidSize)
          Text(
            l10n.wbDimensionInvalid,
            style: TextStyle(fontSize: 11, color: colors.error),
          ),
        if (suggestions.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('workbench-suggest-size'),
              onPressed: () => _edit(() {
                for (final (controller, value) in suggestions) {
                  controller.text = value.toString();
                }
              }),
              child: Text(
                '${l10n.wbUseNearestSize} · ${suggestions.map((item) => item.$2).join(' × ')}',
              ),
            ),
          ),
      ],
    );
  }

  static const List<({Color bg, Color border, Color fg})> _samplerColors = [
    (bg: Color(0xFFEFF6FF), border: Color(0xFF93C5FD), fg: Color(0xFF1D4ED8)),
    (bg: Color(0xFFFFFBEB), border: Color(0xFFFCD34D), fg: Color(0xFFB45309)),
    (bg: Color(0xFFF5F3FF), border: Color(0xFFC4B5FD), fg: Color(0xFF6D28D9)),
    (bg: Color(0xFFECFDF5), border: Color(0xFF6EE7B7), fg: Color(0xFF047857)),
  ];

  List<ComfyUISamplerNodeInfo> _orderedWorkflowSamplers() {
    final template = _imported;
    if (template == null || template.outputSlots.isEmpty) return const [];
    return comfyUIOrderedSamplerNodes(
      _activeFormBranch(template),
      template.outputSlots.single.nodeId,
    );
  }

  Map<String, Object?> _currentSamplerFormMap() => {
    if (int.tryParse(_steps.text.trim()) case final v?) 'steps': v,
    if (double.tryParse(_cfg.text.trim()) case final v? when v.isFinite)
      'cfg': v,
    if (int.tryParse(_seed.text.trim()) case final v?) 'seed': v,
    'random_seed': _randomSeed,
    if (_sampler.trim().isNotEmpty) 'sampler': _sampler,
    if (_scheduler.trim().isNotEmpty) 'scheduler': _scheduler,
  };

  void _syncActiveSamplerIntoDraft() {
    final samplers = _orderedWorkflowSamplers();
    if (samplers.length < 2) return;
    final idx = _activeSamplerIndex.clamp(0, samplers.length - 1);
    _samplerDrafts[samplers[idx].nodeId] = _currentSamplerFormMap();
  }

  Map<String, Map<String, Object?>> _capturedSamplerDrafts() {
    final copy = <String, Map<String, Object?>>{
      for (final entry in _samplerDrafts.entries)
        entry.key: Map<String, Object?>.of(entry.value),
    };
    final samplers = _orderedWorkflowSamplers();
    if (samplers.length >= 2) {
      final idx = _activeSamplerIndex.clamp(0, samplers.length - 1);
      copy[samplers[idx].nodeId] = _currentSamplerFormMap();
    }
    return copy;
  }

  void _applySamplerToForm(ComfyUISamplerNodeInfo node) {
    final draft = _samplerDrafts[node.nodeId];
    final inputs = node.inputs;
    final steps =
        draft?['steps'] ?? (inputs['steps'] is num ? inputs['steps'] : null);
    if (steps is num) _steps.text = steps.toInt().toString();
    final cfg = draft?['cfg'] ?? (inputs['cfg'] is num ? inputs['cfg'] : null);
    if (cfg is num) _cfg.text = cfg.toString();
    final rawSeed =
        draft?['seed'] ??
        (inputs['noise_seed'] is num
            ? inputs['noise_seed']
            : (inputs['seed'] is num ? inputs['seed'] : null));
    if (rawSeed is num) _seed.text = rawSeed.toInt().toString();
    if (draft?['random_seed'] case final bool random) {
      _randomSeed = random;
    } else if (rawSeed is num) {
      _randomSeed = false;
    }
    final rawSampler =
        draft?['sampler'] ??
        (inputs['sampler_name'] is String
            ? inputs['sampler_name']
            : (inputs['sampler'] is String ? inputs['sampler'] : null));
    if (rawSampler is String && rawSampler.trim().isNotEmpty) {
      _sampler = rawSampler;
    }
    final rawScheduler =
        draft?['scheduler'] ??
        (inputs['scheduler'] is String ? inputs['scheduler'] : null);
    if (rawScheduler is String && rawScheduler.trim().isNotEmpty) {
      _scheduler = rawScheduler;
    }
  }

  void _switchActiveSampler(int targetIndex) {
    final samplers = _orderedWorkflowSamplers();
    if (samplers.length < 2) return;
    _edit(() {
      _syncActiveSamplerIntoDraft();
      _activeSamplerIndex = targetIndex % samplers.length;
      _applySamplerToForm(samplers[_activeSamplerIndex]);
    });
  }

  Map<String, Map<String, Object?>> _cleanSamplerOverrides(
    Map<String, Map<String, Object?>> drafts, {
    required bool resolveSeed,
    WorkflowSlot? seedSlot,
  }) {
    final result = <String, Map<String, Object?>>{};
    for (final entry in drafts.entries) {
      final draft = entry.value;
      if (draft.isEmpty) continue;
      final clean = <String, Object?>{};
      if (draft['steps'] case final num s) clean['steps'] = s.toInt();
      if (draft['cfg'] case final num c) clean['cfg'] = c.toDouble();
      if (draft['sampler'] case final String s when s.trim().isNotEmpty) {
        clean['sampler'] = s;
      }
      if (draft['scheduler'] case final String s when s.trim().isNotEmpty) {
        clean['scheduler'] = s;
      }
      final isRandom = draft['random_seed'] == true;
      if (isRandom && resolveSeed && seedSlot != null) {
        clean['seed'] = ComfyUITextToImage.randomSeed(seedSlot);
      } else if (draft['seed'] case final num seedVal) {
        clean['seed'] = seedVal.toInt();
      }
      if (clean.isNotEmpty) result[entry.key] = clean;
    }
    return result;
  }

  Map<String, Map<String, Object?>> _buildSamplerOverrides({
    required bool resolveSeed,
  }) {
    final samplers = _orderedWorkflowSamplers();
    if (samplers.length < 2) return const {};
    _syncActiveSamplerIntoDraft();
    return _cleanSamplerOverrides(
      _samplerDrafts,
      resolveSeed: resolveSeed,
      seedSlot: _formSlot('seed'),
    );
  }

  Widget _samplingEditor(Widget editor) {
    final l10n = context.l10n;
    final seed = _formSlot('seed');
    final sampler = _formSlot('sampler');
    final scheduler = _formSlot('scheduler');
    final steps = _formSlot('steps');
    final cfg = _formSlot('cfg');
    if ([seed, sampler, scheduler, steps, cfg].every((slot) => slot == null)) {
      return editor;
    }
    final samplers = _orderedWorkflowSamplers();
    final hasMultiSampler = samplers.length >= 2;
    final activeSamplerIdx = hasMultiSampler
        ? _activeSamplerIndex.clamp(0, samplers.length - 1)
        : 0;
    final activePalette =
        _samplerColors[activeSamplerIdx % _samplerColors.length];
    Widget summary(String label, String value, {bool locked = false}) =>
        Tooltip(
          message: '$label · $value',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 1,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              Row(
                children: [
                  if (locked) ...[
                    Icon(
                      Icons.lock_outline,
                      size: 10,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 3),
                  ],
                  Expanded(
                    child: Text(
                      value.isEmpty ? '–' : value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                editor,
                if (_samplerExpanded)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _edit(() => _samplerExpanded = false),
                      child: const ColoredBox(color: Color(0x18111827)),
                    ),
                  ),
              ],
            ),
          ),
          TapRegion(
            groupId: 'workbench-sampling-drawer',
            onTapOutside: (_) {
              if (_samplerExpanded) _edit(() => _samplerExpanded = false);
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: WorkbenchTokens.card,
                borderRadius: _samplerExpanded
                    ? const BorderRadius.vertical(top: Radius.circular(12))
                    : BorderRadius.zero,
                border: Border(
                  top: BorderSide(
                    color: _samplerExpanded
                        ? const Color(0xFFD1D5DB)
                        : WorkbenchTokens.border,
                  ),
                ),
                boxShadow: _samplerExpanded
                    ? const [
                        BoxShadow(
                          color: Color(0x22111827),
                          blurRadius: 20,
                          offset: Offset(0, -8),
                        ),
                        BoxShadow(
                          color: Color(0x0D111827),
                          blurRadius: 6,
                          offset: Offset(0, -2),
                        ),
                      ]
                    : const [],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_samplerExpanded)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: min(
                          250.0,
                          max(0.0, constraints.maxHeight - 52) * 0.6,
                        ),
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                        child: Column(
                          spacing: 8,
                          children: [
                            if (hasMultiSampler)
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: activePalette.bg,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: activePalette.border,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: 5,
                                      children: [
                                        Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            color: activePalette.fg,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        Text(
                                          'K${activeSamplerIdx + 1} · ${samplers[activeSamplerIdx].label} (#${samplers[activeSamplerIdx].nodeId})',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: activePalette.fg,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Spacer(),
                                  for (var i = 0; i < samplers.length; i++) ...[
                                    if (i > 0) const SizedBox(width: 4),
                                    InkWell(
                                      onTap: () => _switchActiveSampler(i),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: i == activeSamplerIdx
                                              ? _samplerColors[i %
                                                        _samplerColors.length]
                                                    .bg
                                              : Colors.transparent,
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          border: Border.all(
                                            color: i == activeSamplerIdx
                                                ? _samplerColors[i %
                                                          _samplerColors.length]
                                                      .border
                                                : WorkbenchTokens.border,
                                          ),
                                        ),
                                        child: Text(
                                          'K${i + 1}',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: i == activeSamplerIdx
                                                ? _samplerColors[i %
                                                          _samplerColors.length]
                                                      .fg
                                                : Theme.of(context)
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            if (seed != null || sampler != null)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (seed != null)
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          _WorkbenchChoice(
                                            key: const ValueKey(
                                              'workbench-seed-mode',
                                            ),
                                            label: l10n.generation_seed,
                                            value: _randomSeed
                                                ? 'random'
                                                : 'fixed',
                                            direction: _DropdownDirection.up,
                                            entries: {
                                              'random': l10n.wbRandomSeed,
                                              'fixed': l10n.wbFixedSeed,
                                            },
                                            onChanged: (value) => _edit(
                                              () => _randomSeed =
                                                  value == 'random',
                                            ),
                                          ),
                                          if (!_randomSeed)
                                            _NumberField(
                                              label: l10n.wbFixedSeed,
                                              controller: _seed,
                                              onChanged: (_) => _edit(() {}),
                                            ),
                                        ],
                                      ),
                                    ),
                                  if (seed != null && sampler != null)
                                    const SizedBox(width: 8),
                                  if (sampler != null)
                                    Expanded(
                                      child: _WorkbenchChoice.list(
                                        label: l10n.generation_sampler,
                                        value: _sampler,
                                        direction: _DropdownDirection.up,
                                        choices:
                                            sampler.choices ??
                                            _catalog?.samplers,
                                        onChanged: (value) =>
                                            _edit(() => _sampler = value),
                                      ),
                                    ),
                                ],
                              ),
                            if (scheduler != null)
                              _WorkbenchChoice.list(
                                label: l10n.wbScheduler,
                                value: _scheduler,
                                direction: _DropdownDirection.up,
                                choices:
                                    scheduler.choices ?? _catalog?.schedulers,
                                onChanged: (value) =>
                                    _edit(() => _scheduler = value),
                              ),
                            if (steps != null)
                              _samplingNumber(steps, _steps, l10n.wbSteps),
                            if (cfg != null)
                              _samplingNumber(cfg, _cfg, l10n.wbCfg),
                          ],
                        ),
                      ),
                    ),
                  if (_samplerExpanded)
                    const Divider(
                      height: 1,
                      thickness: 1,
                      color: WorkbenchTokens.rowDivider,
                    ),
                  TextButton(
                    key: const ValueKey('workbench-sampling-toggle'),
                    onPressed: () =>
                        _edit(() => _samplerExpanded = !_samplerExpanded),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.fromLTRB(9, 5, 7, 5),
                      shape: const RoundedRectangleBorder(),
                    ),
                    child: Row(
                      spacing: 6,
                      children: [
                        if (hasMultiSampler)
                          Tooltip(
                            message:
                                '切换 K 采样器 (${samplers[activeSamplerIdx].label} · ${activeSamplerIdx + 1}/${samplers.length})',
                            child: Material(
                              color: activePalette.bg,
                              shape: StadiumBorder(
                                side: BorderSide(color: activePalette.border),
                              ),
                              child: InkWell(
                                key: const ValueKey('workbench-sampler-switch'),
                                onTap: () =>
                                    _switchActiveSampler(activeSamplerIdx + 1),
                                customBorder: const StadiumBorder(),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 3,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 3,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: activePalette.fg,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      Text(
                                        'K${activeSamplerIdx + 1}',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: activePalette.fg,
                                          height: 1.1,
                                        ),
                                      ),
                                      Icon(
                                        Icons.swap_horiz,
                                        size: 11,
                                        color: activePalette.fg,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (steps != null)
                          SizedBox(
                            width: hasMultiSampler ? 32 : 36,
                            child: summary(l10n.wbSteps, _steps.text),
                          ),
                        if (cfg != null)
                          SizedBox(
                            width: hasMultiSampler ? 36 : 42,
                            child: summary(l10n.wbCfg, _cfg.text),
                          ),
                        if (seed != null)
                          Expanded(
                            flex: 4,
                            child: summary(
                              _randomSeed
                                  ? l10n.generation_seed
                                  : l10n.wbFixedSeed,
                              _randomSeed ? l10n.wbRandomSeed : _seed.text,
                              locked: !_randomSeed,
                            ),
                          ),
                        if (sampler != null || scheduler != null)
                          Expanded(
                            flex: 2,
                            child: sampler != null
                                ? summary(l10n.generation_sampler, _sampler)
                                : summary(l10n.wbScheduler, _scheduler),
                          ),
                        if (seed == null &&
                            sampler == null &&
                            scheduler == null)
                          const Spacer(),
                        Icon(
                          _samplerExpanded
                              ? Icons.keyboard_arrow_down
                              : Icons.keyboard_arrow_up,
                          size: 16,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _samplingNumber(
    WorkflowSlot slot,
    TextEditingController controller,
    String label,
  ) {
    final isSteps = slot.id == 'steps';
    final isCfg = slot.id == 'cfg';
    final decimal = isCfg || slot.dataType == SlotDataType.number;
    final minimum = isSteps ? 0.0 : (isCfg ? 0.0 : slot.min);
    final maximum = isSteps ? 100.0 : (isCfg ? 10.0 : slot.max);
    final step = isSteps
        ? 1.0
        : (isCfg
              ? 0.01
              : ((slot.step ?? 0) > 0 ? slot.step! : (decimal ? 0.1 : 1.0)));
    final divisions = isSteps ? 100 : (isCfg ? 1000 : null);
    final value = double.tryParse(controller.text);
    final bounded = minimum != null && maximum != null && minimum < maximum;
    final valid =
        value != null &&
        (isSteps || isCfg
            ? value >= minimum! && value <= maximum!
            : ComfyUITextToImage.fitsNumericSlot(value, slot));
    return Row(
      children: [
        SizedBox(
          width: bounded ? 96 : 140,
          child: _NumberField(
            label: label,
            controller: controller,
            decimal: decimal,
            errorText: valid ? null : context.l10n.wbInvalidNumber,
            onChanged: (_) => _edit(() {}),
          ),
        ),
        if (bounded)
          Expanded(
            child: Slider(
              label: label,
              min: minimum,
              max: maximum,
              divisions: divisions,
              value: (value != null && value.isFinite ? value : minimum).clamp(
                minimum,
                maximum,
              ),
              onChanged: (value) => _edit(() {
                final adjusted = ((value / step).roundToDouble() * step).clamp(
                  minimum,
                  maximum,
                );
                controller.text = decimal
                    ? adjusted.toStringAsFixed(isCfg ? 2 : _precision(step))
                    : '${adjusted.round()}';
              }),
            ),
          ),
      ],
    );
  }

  int _precision(double step) {
    for (var digits = 0; digits < 10; digits++) {
      if (double.parse(step.toStringAsFixed(digits)) == step) return digits;
    }
    return 10;
  }
}

/// Fixed single-line Excel-style frozen header bar above the prompt body for
/// attached prompt block pills.
Color _blockInk(bool tail) =>
    tail ? const Color(0xFF7735BC) : const Color(0xFF215ADA);
Color _blockTint(bool tail) =>
    tail ? const Color(0xFFF4EDFF) : const Color(0xFFEDF4FF);

class _FrozenText extends StatelessWidget {
  const _FrozenText(this.controller, {required this.trailing});
  final WorkbenchPromptController controller;
  final bool trailing;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final content = controller.frozenText(trailing: trailing);
        if (content.isEmpty) return const SizedBox.shrink();
        final ink = _blockInk(trailing);
        return Container(
          key: ValueKey(
            trailing ? 'workbench-tail-text' : 'workbench-head-text',
          ),
          margin: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: _blockTint(trailing),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Tooltip(
                message: trailing ? '后置积木 · 只读' : '前置积木 · 只读',
                child: Icon(
                  trailing ? Icons.arrow_downward : Icons.arrow_upward,
                  color: ink,
                  size: 16,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 72),
                  child: SingleChildScrollView(
                    primary: false,
                    child: SelectionArea(
                      child: Text(
                        content,
                        style: UiText.sans(
                          13,
                          color: ink,
                        ).copyWith(height: 1.45),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Icon(
                Icons.lock_outline,
                size: 14,
                color: ink.withValues(alpha: .65),
              ),
            ],
          ),
        );
      },
    );
  }
}

typedef _FrozenDrag = ({WorkbenchPromptController controller, int index});

class _FrozenPromptBlocksRow extends StatelessWidget {
  const _FrozenPromptBlocksRow({
    super.key,
    required this.controller,
    required this.readOnly,
    required this.onChange,
  });

  final WorkbenchPromptController controller;
  final bool readOnly;
  final ValueChanged<VoidCallback> onChange;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final blocks = controller.frozenBlocks;
        return Container(
          height: blocks.isEmpty ? 28 : 36,
          decoration: const BoxDecoration(
            color: Color(0xFFF8FAFC),
            border: Border(bottom: BorderSide(color: WorkbenchTokens.border)),
          ),
          child: blocks.isEmpty
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '点击右上角积木图标添加前置或后置提示词',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: UiText.sans(11, color: WorkbenchTokens.muted),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  scrollDirection: Axis.horizontal,
                  itemCount: blocks.length,
                  separatorBuilder: (_, i) => i + 1 == controller.leadingCount
                      ? const VerticalDivider(
                          width: 14,
                          indent: 8,
                          endIndent: 8,
                        )
                      : const SizedBox(width: 6),
                  itemBuilder: (context, index) =>
                      Center(child: _item(blocks[index], index)),
                ),
        );
      },
    );
  }

  Widget _item(ComfyUIPromptBlock block, int index) {
    final tail = index >= controller.leadingCount;
    final ink = _blockInk(tail);
    final path = block.previewPath?.trim();
    final thumb = path != null && path.isNotEmpty && File(path).existsSync();
    Widget pill({bool hover = false, bool feedback = false}) {
      return Container(
        key: feedback ? null : ValueKey('workbench-frozen-pill-$index'),
        height: 26,
        decoration: BoxDecoration(
          color: _blockTint(tail),
          border: Border.all(color: ink.withValues(alpha: hover ? 1 : .25)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: readOnly
                  ? (tail ? '后置' : '前置')
                  : (tail ? '移到正文前' : '移到正文后'),
              child: InkWell(
                key: feedback ? null : ValueKey('workbench-frozen-flip-$index'),
                onTap: readOnly
                    ? null
                    : () => onChange(() => controller.flipFrozenBlock(index)),
                child: SizedBox(
                  width: 26,
                  height: 24,
                  child: Icon(
                    tail ? Icons.arrow_downward : Icons.arrow_upward,
                    color: ink,
                    size: 16,
                  ),
                ),
              ),
            ),
            if (thumb)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: Image.file(
                    File(path),
                    width: 14,
                    height: 14,
                    fit: BoxFit.cover,
                    cacheWidth: 40,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            Tooltip(
              message: block.effectiveText,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 170),
                child: Text(
                  block.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: UiText.sans(12, weight: FontWeight.w500, color: ink),
                ),
              ),
            ),
            if (!readOnly)
              Tooltip(
                message: '移除积木',
                child: InkWell(
                  key: feedback
                      ? null
                      : ValueKey('workbench-frozen-remove-$index'),
                  onTap: () =>
                      onChange(() => controller.removeFrozenBlockAt(index)),
                  child: SizedBox(
                    width: 23,
                    height: 24,
                    child: Icon(Icons.close, size: 13, color: ink),
                  ),
                ),
              )
            else
              const SizedBox(width: 7),
          ],
        ),
      );
    }

    if (readOnly) return pill();
    return DragTarget<_FrozenDrag>(
      onWillAcceptWithDetails: (d) =>
          identical(d.data.controller, controller) && d.data.index != index,
      onAcceptWithDetails: (d) =>
          onChange(() => controller.swapFrozenBlocks(d.data.index, index)),
      builder: (context, candidates, _) => MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Draggable<_FrozenDrag>(
          data: (controller: controller, index: index),
          maxSimultaneousDrags: 1,
          feedback: Material(
            color: Colors.transparent,
            child: pill(feedback: true),
          ),
          childWhenDragging: Opacity(opacity: .35, child: pill()),
          child: pill(hover: candidates.isNotEmpty),
        ),
      ),
    );
  }
}
