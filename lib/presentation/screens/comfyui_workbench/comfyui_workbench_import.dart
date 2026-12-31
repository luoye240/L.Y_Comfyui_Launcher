part of 'comfyui_workbench.dart';

extension _WorkbenchWorkflowImport on ComfyUIWorkbenchState {
  String? get _workflowSelection =>
      _imported == null ? null : comfyUIWorkflowKey(_imported!);

  bool _hasSlot(String id) =>
      _imported?.parameterSlots.any((slot) => slot.id == id) ?? true;

  void _activateWorkflow(WorkflowTemplate template) {
    final key = comfyUIWorkflowKey(template);
    final remembered = _workflowMemory[key];
    if (remembered != null) {
      if (remembered.containsKey('workflow_key')) {
        final snap = _WorkbenchPassSnapshot.fromJson(
          remembered.cast<String, dynamic>(),
          _workflows,
        );
        if (snap != null) {
          _restorePassSnapshot(
            _WorkbenchPassSnapshot(
              presetId: snap.presetId,
              imported: template,
              usesDiffusionModels: snap.usesDiffusionModels,
              checkpoint: snap.checkpoint,
              diffusionModel: snap.diffusionModel,
              textEncoder: snap.textEncoder,
              vae: snap.vae,
              sampler: snap.sampler,
              scheduler: snap.scheduler,
              positive: snap.positive,
              negative: snap.negative,
              width: snap.width,
              height: snap.height,
              steps: snap.steps,
              cfg: snap.cfg,
              seed: snap.seed,
              randomSeed: snap.randomSeed,
              imageReview: snap.imageReview,
              loras: snap.loras,
              workflowLoraEdits: snap.workflowLoraEdits,
              referenceDrafts: snap.referenceDrafts,
              triggerTokens: snap.triggerTokens,
              positiveDocument: snap.positiveDocument,
              negativeDocument: snap.negativeDocument,
              activeSamplerIndex: snap.activeSamplerIndex,
              samplerDrafts: snap.samplerDrafts,
            ),
          );
          unawaited(_refreshWorkflowDefinitions());
          unawaited(_refreshLoraTriggerWords());
          return;
        }
      } else if (remembered['parameters'] is Map) {
        try {
          final params = ComfyUITextToImageParameters.fromJson({
            ...(remembered['parameters'] as Map).cast<String, dynamic>(),
            'workflow_snapshot': {
              'manifest': template.toManifestJson(),
              'api': template.workflowJson,
            },
          });
          _restore(params, randomSeed: remembered['random_seed'] == true);
          unawaited(_refreshLoraTriggerWords());
          return;
        } on FormatException {
          // Fallback to template defaults below.
        } on TypeError {
          // Fallback to template defaults below.
        }
      }
    }
    final referenceDraft = _referenceDrafts[key];
    final defaults = {
      for (final slot in template.parameterSlots) slot.id: slot.defaultValue,
    };
    _restore(
      ComfyUITextToImageParameters.fromJson({
        'workflow_snapshot': {
          'manifest': template.toManifestJson(),
          'api': template.workflowJson,
        },
        'checkpoint': '',
        'diffusion_model': '',
        'text_encoder': '',
        'vae': '',
        'positive': '',
        'negative': _negative.expandedText,
        'width': 512,
        'height': 512,
        'steps': 20,
        'cfg': 7.0,
        'seed': 0,
        'sampler': '',
        'scheduler': '',
        'loras': <Object>[],
        if (referenceDraft != null) 'reference_images': referenceDraft,
        ...defaults,
      }),
      randomSeed: false,
    );
    unawaited(_refreshLoraTriggerWords());
  }

  Future<void> _saveWorkflowSelection() => _saveSettings(
    ComfyUIWorkbenchSettings(
      serverUrl: _settings.serverUrl,
      selectedPresetId: _presetId,
      selectedWorkflow: _workflowSelection,
      presets: _settings.presets,
    ),
  );

  void _chooseWorkflow(String key) {
    final selected = _workflows
        .map((item) => item.template)
        .where((template) => comfyUIWorkflowKey(template) == key)
        .firstOrNull;
    if (selected != null) {
      _edit(() {
        _rememberCurrentWorkflow();
        _presetId = null;
        _activateWorkflow(selected);
      });
      unawaited(_saveWorkflowSelection());
      unawaited(_persistWorkflowLoraDraft());
    } else if (key == 'anima' || key == 'checkpoint') {
      final wasImported = _imported != null;
      _edit(() {
        _rememberCurrentWorkflow();
        _imported = null;
        if (wasImported) {
          _replaceLoras(const []);
          _resetRolePrompts();
          _formDraftVersion++;
          _roles.clear();
          _appendRoles = false;
          _width.text = '512';
          _height.text = '512';
          _steps.text = '30';
          _cfg.text = '4';
          _seed.text = '0';
          _randomSeed = true;
          _presetId = null;
          if (_catalog case final catalog?) _selectDefaults(catalog);
        }
        _usesDiffusionModels = key == 'anima';
      });
      if (wasImported) {
        unawaited(_refreshWorkflowDefinitions());
        unawaited(_saveWorkflowSelection());
      }
    }
  }

  Future<void> _renameImportedWorkflow(String key) async {
    final item = _workflows
        .where((w) => comfyUIWorkflowKey(w.template) == key)
        .firstOrNull;
    if (item == null) return;
    final l10n = context.l10n;
    final controller = TextEditingController(text: item.template.name);
    final nextName = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.wbRenameWorkflow),
        content: TextField(
          controller: controller,
          autofocus: true,
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) Navigator.pop(context, value.trim());
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (value.isNotEmpty) Navigator.pop(context, value);
            },
            child: Text(l10n.common_save),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted ||
        nextName == null ||
        nextName.isEmpty ||
        nextName == item.template.name) {
      return;
    }
    try {
      final updated = await widget.store.renameWorkflow(item, nextName);
      if (!mounted || _shuttingDown) return;
      _edit(() {
        _workflows = [
          for (final w in _workflows)
            if (comfyUIWorkflowKey(w.template) == key) updated else w,
        ]..sort((a, b) => a.template.name.compareTo(b.template.name));
        if (_imported != null && comfyUIWorkflowKey(_imported!) == key) {
          _imported = updated.template;
        }
      });
    } catch (_) {
      if (mounted && !_shuttingDown) {
        _edit(() => _error = context.l10n.wbSettingsError);
      }
    }
  }

  Future<void> _deleteImportedWorkflow(String key) async {
    final item = _workflows
        .where((w) => comfyUIWorkflowKey(w.template) == key)
        .firstOrNull;
    if (item == null) return;
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.wbDeleteWorkflow),
        content: Text(l10n.wbDeleteWorkflowConfirm(item.template.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.common_delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _shuttingDown) return;
    try {
      await widget.store.deleteWorkflow(key);
      if (!mounted || _shuttingDown) return;
      final remaining = _workflows
          .where((w) => comfyUIWorkflowKey(w.template) != key)
          .toList();
      final deletingActive =
          _imported != null && comfyUIWorkflowKey(_imported!) == key;
      _edit(() => _workflows = remaining);
      if (deletingActive) {
        if (remaining.isNotEmpty) {
          _chooseWorkflow(comfyUIWorkflowKey(remaining.first.template));
        } else {
          _chooseWorkflow(_usesDiffusionModels ? 'anima' : 'checkpoint');
        }
      }
    } catch (_) {
      if (mounted && !_shuttingDown) {
        _edit(() => _error = context.l10n.wbSettingsError);
      }
    }
  }

  bool _isInsideAgentPanel(Offset viewportPosition) {
    final panelContext = _agentPanelDropKey.currentContext;
    if (panelContext == null || !panelContext.mounted) return false;
    final box = panelContext.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final topLeft = box.localToGlobal(Offset.zero);
    return (topLeft & box.size).contains(viewportPosition);
  }

  Widget _workflowDropTarget(Widget child) {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') {
      return child;
    }
    return DropRegion(
      formats: const [Formats.fileUri],
      onDropOver: (event) =>
          !_importing &&
              !_settingsOpen &&
              !_obfuscationOpen &&
              !_isInsideAgentPanel(event.position.global) &&
              event.session.allowedOperations.contains(DropOperation.copy)
          ? DropOperation.copy
          : DropOperation.none,
      onPerformDrop: (event) async {
        if (_importing ||
            _settingsOpen ||
            _obfuscationOpen ||
            _isInsideAgentPanel(event.position.global)) {
          return;
        }
        final pending = <Future<Uri?>>[];
        for (final item in event.session.items) {
          final reader = item.dataReader;
          if (reader == null || !reader.canProvide(Formats.fileUri)) continue;
          final result = Completer<Uri?>();
          reader.getValue(
            Formats.fileUri,
            (uri) {
              if (!result.isCompleted) result.complete(uri);
            },
            onError: (_) {
              if (!result.isCompleted) result.complete(null);
            },
          );
          pending.add(
            result.future.timeout(
              const Duration(seconds: 10),
              onTimeout: () => null,
            ),
          );
        }
        await importDroppedWorkflows(
          (await Future.wait(pending)).whereType<Uri>(),
        );
      },
      child: child,
    );
  }

  Future<void> _pickWorkflow() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: comfyUIWorkflowFileExtensions,
    );
    final path = picked?.files.single.path;
    if (mounted && path != null) await importWorkflowFile(path);
  }
}

extension ComfyUIWorkbenchWorkflowImport on ComfyUIWorkbenchState {
  Future<void> importDroppedWorkflows(Iterable<Uri> files) async {
    if (!mounted || _importing || _settingsOpen) return;
    String? firstLocal;
    for (final uri in files) {
      if (!uri.isScheme('file')) continue;
      final String path;
      try {
        path = uri.toFilePath();
      } on UnsupportedError {
        continue;
      }
      firstLocal ??= path;
      if (isComfyUIWorkflowFile(path)) {
        await importWorkflowFile(path);
        return;
      }
    }
    if (firstLocal != null) await importWorkflowFile(firstLocal);
  }

  Future<void> importWorkflowFile(String path) async {
    if (!mounted || _importing) return;
    final catalog = _catalog;
    if (!_hasConnection || catalog == null) {
      _edit(() => _error = context.l10n.wbAgentSettingsRequired);
      return;
    }
    _edit(() {
      _importing = true;
      _error = null;
    });
    final previous = _imported;
    try {
      final sources = await readComfyUIWorkflowSources(path);
      Map<String, dynamic>? graph;
      Uint8List? original;
      Object? sourceError;
      for (final source in sources) {
        if (!mounted) return;
        try {
          final text = utf8.decode(source);
          final parsed =
              readComfyUIWorkflow(text) ??
              await widget.frontendConverter(
                catalog.url,
                widget.store.directory,
                text,
              );
          verifyComfyUIGraph(parsed);
          graph = parsed;
          original = source;
          break;
        } catch (error) {
          sourceError ??= error;
        }
      }
      if (graph == null || original == null) throw sourceError!;
      if (!mounted || !_hasConnection || _catalog?.url != catalog.url) return;
      final api = ComfyUIApiService(
        baseUrl: catalog.url,
        followRedirects: false,
        receiveTimeout: const Duration(seconds: 10),
      );
      final Map<String, dynamic> definitions;
      try {
        definitions = await getImportedWorkflowDefinitions(api, graph);
      } finally {
        api.dispose();
      }
      if (!mounted) return;
      final importer = ComfyUIWorkflowImport(graph, definitions);
      final result = await showDialog<WorkflowTemplate>(
        context: context,
        builder: (_) => _WorkflowMappingDialog(
          importer: importer,
          filename: p.basenameWithoutExtension(path),
          previous: previous,
          workflows: _workflows,
          match: (graph, notify) async {
            final service = _penna.config;
            if (service == null) throw const WorkflowMatchFailure('');
            return matchWorkflow(
              service.config,
              graph,
              onTrying: notify,
              grokToken: (id) => grokAccessToken(service, id),
            );
          },
        ),
      );
      if (!mounted || result == null) return;
      if (_catalog?.url != catalog.url || !_hasConnection) {
        throw const FormatException(
          'The ComfyUI connection changed. Import the workflow again.',
        );
      }
      final stored = ComfyUIWorkbenchWorkflow(result, original);
      await widget.store.saveWorkflow(stored);
      if (!mounted) return;
      _edit(() {
        _rememberCurrentWorkflow();
        _workflows.add(stored);
        _presetId = null;
        _activateWorkflow(result);
        _clearPrimaryPages();
        _editorOpen = true;
      });
      await _saveWorkflowSelection();
      await _persistWorkflowLoraDraft();
    } catch (error) {
      if (mounted) {
        final l10n = context.l10n;
        final detail = switch (error) {
          ComfyUIWorkflowFileIssue.unsupported =>
            l10n.wbWorkflowFileUnsupported,
          ComfyUIWorkflowFileIssue.tooLarge => l10n.wbWorkflowFileTooLarge,
          ComfyUIWorkflowFileIssue.noWorkflow => l10n.wbWorkflowImageMissing,
          FormatException(message: final message) => message.toString(),
          _ => error.toString(),
        };
        _edit(() => _error = '${l10n.wbWorkflowImportFailed}\n$detail');
      }
    } finally {
      if (mounted) _edit(() => _importing = false);
    }
  }
}

class _WorkflowMappingDialog extends StatefulWidget {
  const _WorkflowMappingDialog({
    required this.importer,
    required this.filename,
    required this.previous,
    required this.workflows,
    required this.match,
  });

  final ComfyUIWorkflowImport importer;
  final String filename;
  final WorkflowTemplate? previous;
  final List<ComfyUIWorkbenchWorkflow> workflows;
  final Future<Map<String, dynamic>> Function(
    Map<String, Object>,
    ValueChanged<String>,
  )
  match;

  @override
  State<_WorkflowMappingDialog> createState() => _WorkflowMappingDialogState();
}

class _WorkflowMappingDialogState extends State<_WorkflowMappingDialog> {
  late final _name = TextEditingController(text: widget.filename);
  final _mapping = <ComfyUIWorkflowField, ComfyUIWorkflowInput>{};
  final _reviewed = <ComfyUIWorkflowField>{};
  final _roleInputs = <ComfyUIWorkflowInput?>[];
  List<ComfyUIWorkflowInput> _roleCandidates = [];
  final _reasons = <ComfyUIWorkflowField, String>{};
  Map<ComfyUIWorkflowField, List<ComfyUIWorkflowInput>> _candidates = {};
  String? _output;
  String? _problem;
  String? _agentMessage;
  bool _newVersion = false;
  bool _suggesting = false;
  bool _requiresImageReview = false;
  final _newId = 'workflow-${const Uuid().v4()}';

  @override
  void initState() {
    super.initState();
    final outputs = widget.importer.outputs.toList();
    if (outputs.length == 1) _selectOutput(outputs.single.nodeId);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _selectOutput(String id) {
    _output = id;
    _problem = null;
    _agentMessage = null;
    _mapping.clear();
    _roleInputs.clear();
    _reviewed.clear();
    _reasons.clear();
    final importer = widget.importer;
    final editable = importer.editableInputs(id).toList();
    _candidates = {};
    _roleCandidates = editable
        .where((input) => importer.canMap(ComfyUIWorkflowField.positive, input))
        .toList();
    for (final field in ComfyUIWorkflowField.values) {
      final recognized = importer
          .candidates(field, id)
          .where((input) => importer.canMap(field, input))
          .toList();
      final choices = {for (final input in recognized) input.id: input};
      for (final input in editable.where(
        (input) => importer.canMap(field, input),
      )) {
        choices.putIfAbsent(input.id, () => input);
      }
      _candidates[field] = choices.values.toList();
    }
    _requiresImageReview = comfyUIInteractiveImageNodes(
      importer.graph,
      id,
    ).isNotEmpty;
    try {
      validateImportedWorkflow(
        comfyUIOutputBranch(importer.graph, id),
        importer.definitions,
        output: id,
        allowUnselectedReferences: true,
      );
    } catch (error) {
      _problem = error.toString();
    }
  }

  WorkflowTemplate _buildTemplate() {
    final previous = _newVersion ? widget.previous : null;
    final version = previous == null
        ? 1
        : widget.workflows
                  .map((item) => item.template)
                  .where((template) => template.id == previous.id)
                  .map((template) => int.tryParse(template.version) ?? 0)
                  .fold<int>(int.tryParse(previous.version) ?? 0, max) +
              1;
    return widget.importer.bind(
      id: previous?.id ?? _newId,
      version: version.toString(),
      name: _name.text.trim(),
      output: _output!,
      mapping: _mapping,
      roleInputs: _roleInputs.whereType<ComfyUIWorkflowInput>().toList(),
    );
  }

  void _save() {
    try {
      Navigator.pop(context, _buildTemplate());
    } catch (error) {
      setState(() => _agentMessage = error.toString());
    }
  }

  Future<void> _suggest() async {
    setState(() {
      _suggesting = true;
      _agentMessage = null;
    });
    final l10n = context.l10n;
    final language = Localizations.localeOf(context).toLanguageTag();
    final candidates = _candidates;
    final output = _output!;
    var route = '';
    try {
      final proposed = await widget.match(
        widget.importer.mappingContext(output, language),
        (name) {
          route = name;
          if (mounted && identical(_candidates, candidates)) {
            setState(() => _agentMessage = '${l10n.wbAgentWorking} · $route');
          }
        },
      );
      if (!mounted || !identical(_candidates, candidates)) return;
      setState(() {
        _reasons.clear();
        final matches = <ComfyUIWorkflowField, ComfyUIWorkflowInput>{};
        final claimed = {
          for (final entry in _mapping.entries)
            if (_reviewed.contains(entry.key)) entry.value.id,
        };
        for (final entry in candidates.entries) {
          if (_reviewed.contains(entry.key)) continue;
          final proposal = proposed[entry.key.name];
          if (proposal is! Map) continue;
          if (proposal['reason'] case final String reason
              when reason.isNotEmpty) {
            _reasons[entry.key] = reason.length > 280
                ? reason.substring(0, 280)
                : reason;
          }
          final node = switch (proposal['node']) {
            final String id => id.trim().replaceFirst(RegExp(r'^#'), ''),
            final int id => id.toString(),
            _ => null,
          };
          final member = proposal['member'];
          final choice = entry.value
              .where(
                (input) =>
                    input.node == node &&
                    input.field == proposal['input'] &&
                    input.member == (member == '' ? null : member),
              )
              .firstOrNull;
          if (choice != null && claimed.add(choice.id)) {
            matches[entry.key] = choice;
          }
        }
        if (matches.isEmpty) {
          _agentMessage = '${l10n.wbWorkflowNoMatch} · $route';
        } else {
          _mapping.removeWhere((field, _) => !_reviewed.contains(field));
          _mapping.addAll(matches);
          _agentMessage = '${l10n.wbWorkflowSuggestionsReady} · $route';
        }
      });
    } catch (error) {
      if (!mounted || !identical(_candidates, candidates)) return;
      setState(
        () => _agentMessage = switch (error) {
          WorkflowMatchFailure(:final detail) when detail.isEmpty =>
            language.startsWith('zh')
                ? '请在 API 管理中启用接口并填写模型。'
                : 'Enable a provider and model in API settings.',
          WorkflowMatchFailure(:final detail) =>
            '$detail\n${error.paymentRequired ? l10n.wbAgentPaymentRequired : l10n.wbAgentModelFailed}',
          FormatException() => '${l10n.wbWorkflowInvalidResponse} · $route',
          _ => comfyUIAgentModelError(context, error),
        },
      );
    } finally {
      if (mounted) setState(() => _suggesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final outputs = widget.importer.outputs.toList();
    final dependencies = _output == null
        ? widget.importer.graph
        : comfyUIOutputBranch(widget.importer.graph, _output!);
    final types = dependencies.values
        .map((node) => (node as Map)['class_type'])
        .toSet();
    return AlertDialog(
      title: Text(l10n.wbWorkflowImport),
      content: SizedBox(
        width: 650,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              WorkbenchLabeledField(
                controller: _name,
                fieldKey: const ValueKey('workbench-workflow-name'),
                label: l10n.wbWorkflowName,
                onChanged: (_) => setState(() {}),
              ),
              if (widget.previous != null)
                CheckboxListTile(
                  value: _newVersion,
                  title: Text(
                    '${l10n.wbWorkflowNewVersion} · ${widget.previous!.name}',
                  ),
                  onChanged: (value) =>
                      setState(() => _newVersion = value ?? false),
                ),
              if (outputs.length > 1) Text(l10n.wbWorkflowSelectBranch),
              _WorkbenchChoice(
                key: const ValueKey('workbench-workflow-output'),
                label: l10n.wbWorkflowOutput,
                value: _output ?? '',
                entries: {
                  '': l10n.wbPickModel,
                  for (final option in outputs)
                    option.nodeId: '#${option.nodeId} · ${option.title}',
                },
                onChanged: (id) {
                  if (id.isNotEmpty) setState(() => _selectOutput(id));
                },
              ),
              ExpansionTile(
                title: Text('${l10n.wbWorkflowDependencies} · ${types.length}'),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SelectableText(types.join(', ')),
                  ),
                ],
              ),
              if (outputs.isEmpty) Text(l10n.wbWorkflowNoOutput),
              if (_problem case final problem?)
                SelectableText(
                  problem,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (_requiresImageReview) Text(l10n.wbWorkflowReviewWarning),
              if (_output != null)
                for (final entry in _candidates.entries)
                  if (entry.value.isNotEmpty) ...[
                    _WorkbenchChoice(
                      key: ValueKey('workbench-mapping-${entry.key.name}'),
                      label: _workflowFieldLabel(l10n, entry.key),
                      value: _mapping[entry.key]?.id ?? '',
                      entries: {
                        '': l10n.wbWorkflowKeepDefault,
                        for (final option in entry.value)
                          option.id:
                              '#${option.node} · ${option.title}.${option.path}'
                              '${option.branch.isEmpty ? '' : ' · ${option.branch}'} · ${_shortValue(option.value)}',
                      },
                      onChanged: (id) => setState(() {
                        _reviewed.add(entry.key);
                        _reasons.remove(entry.key);
                        final chosen = entry.value
                            .where((item) => item.id == id)
                            .firstOrNull;
                        if (chosen == null) {
                          _mapping.remove(entry.key);
                        } else {
                          _mapping[entry.key] = chosen;
                        }
                      }),
                    ),
                    if (_reasons[entry.key] case final reason?)
                      Text(
                        reason,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
              if (_output != null && _roleCandidates.isNotEmpty)
                TextButton.icon(
                  onPressed: () => setState(() => _roleInputs.add(null)),
                  icon: const Icon(Icons.add),
                  label: Text(l10n.wbAddRoleSlot),
                ),
              for (final (index, chosen) in _roleInputs.indexed)
                Row(
                  children: [
                    Expanded(
                      child: _WorkbenchChoice(
                        label: l10n.wbRoleSlot,
                        value: chosen?.id ?? '',
                        entries: {
                          '': l10n.wbWorkflowKeepDefault,
                          for (final input in _roleCandidates)
                            if (input.id == chosen?.id ||
                                (!_mapping.values.any(
                                      (item) => item.id == input.id,
                                    ) &&
                                    !_roleInputs.any(
                                      (item) => item?.id == input.id,
                                    )))
                              input.id:
                                  '#${input.node} · ${input.title}.${input.path}',
                        },
                        onChanged: (id) => setState(() {
                          _roleInputs[index] = _roleCandidates
                              .where((item) => item.id == id)
                              .firstOrNull;
                        }),
                      ),
                    ),
                    IconButton(
                      onPressed: () =>
                          setState(() => _roleInputs.removeAt(index)),
                      tooltip: l10n.common_delete,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              if (_agentMessage case final message?) Text(message),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.common_cancel),
        ),
        OutlinedButton(
          onPressed: _suggesting || _output == null ? null : _suggest,
          child: Text(
            _suggesting ? l10n.wbAgentWorking : l10n.wbWorkflowSuggest,
          ),
        ),
        FilledButton(
          key: const ValueKey('workbench-workflow-save'),
          onPressed:
              _output == null || _problem != null || _name.text.trim().isEmpty
              ? null
              : _save,
          child: Text(l10n.wbWorkflowSave),
        ),
      ],
    );
  }

  String _shortValue(Object value) {
    final text = value.toString().replaceAll(RegExp(r'\s+'), ' ');
    return text.length > 36 ? '${text.substring(0, 36)}…' : text;
  }
}

String _workflowFieldLabel(AppLocalizations l10n, ComfyUIWorkflowField field) =>
    switch (field) {
      ComfyUIWorkflowField.positive => l10n.wbPositive,
      ComfyUIWorkflowField.negative => l10n.wbNegative,
      ComfyUIWorkflowField.seed => l10n.generation_seed,
      ComfyUIWorkflowField.width => l10n.wbWidth,
      ComfyUIWorkflowField.height => l10n.wbHeight,
      ComfyUIWorkflowField.steps => l10n.wbSteps,
      ComfyUIWorkflowField.cfg => l10n.wbCfg,
      ComfyUIWorkflowField.sampler => l10n.generation_sampler,
      ComfyUIWorkflowField.scheduler => l10n.wbScheduler,
      ComfyUIWorkflowField.checkpoint => l10n.wbCheckpoint,
      ComfyUIWorkflowField.diffusionModel => l10n.wbDiffusionModel,
      ComfyUIWorkflowField.textEncoder => l10n.wbTextEncoder,
      ComfyUIWorkflowField.vae => l10n.wbVae,
      ComfyUIWorkflowField.imageReview => l10n.wbWorkflowImageReview,
    };
