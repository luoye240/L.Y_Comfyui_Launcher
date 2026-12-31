part of 'comfyui_workbench.dart';

extension _WorkbenchGenerationDraft on ComfyUIWorkbenchState {
  String get _draftIdentity => _presetId == null
      ? (_workflowSelection ?? 'builtin')
      : 'preset:$_presetId';

  void _rememberCurrentWorkflow() {
    final key = _workflowSelection;
    if (key == null || _imported == null) return;
    _workflowMemory[key] = _captureCurrentPassSnapshot().toJson();
  }

  void _restoreWorkflowMemoryMap(Map<String, dynamic>? data) {
    if (data?['workflow_memory'] case final Map rawMemory) {
      _workflowMemory.clear();
      for (final entry in rawMemory.entries) {
        if (entry.key is String && entry.value is Map) {
          _workflowMemory[entry.key as String] =
              (entry.value as Map).cast<String, Object?>();
        }
      }
    }
  }

  Map<String, Object?> _draftData() {
    _rememberCurrentWorkflow();
    final triggers = _currentTriggerTokens;
    final parameters = _parameters(resolveSeed: false, strict: false).toJson()
      ..remove('workflow_snapshot')
      ..['positive'] = _positive.expandedText;
    return {
      'selection': _draftIdentity,
      'parameters': parameters,
      'random_seed': _randomSeed,
      'prompt_tab_negative': _negativeTab,
      'queue_collapsed': _queuePanelCollapsed,
      'dual_pass_enabled': _dualPassEnabled,
      'active_pass': _activePass,
      'active_sampler_index': _activeSamplerIndex,
      if (_samplerDrafts.isNotEmpty) 'sampler_drafts': _samplerDrafts,
      'same_prompts': _samePrompts,
      'pass2_bg_color': _pass2BgColor.toARGB32(),
      if (_pass2InputSlotId != null) 'pass2_input_slot': _pass2InputSlotId,
      if (_passSnapshots.isNotEmpty)
        'pass_snapshots': {
          for (final entry in _passSnapshots.entries)
            '${entry.key}': entry.value.toJson(),
        },
      if (_workflowMemory.isNotEmpty) 'workflow_memory': _workflowMemory,
      if (triggers.isNotEmpty)
        'trigger_tokens': [for (final token in triggers) token.toJson()],
      if (_positive.saveDraftDocument() case final document?)
        'positive_document': document,
      if (_negative.saveDraftDocument() case final document?)
        'negative_document': document,
      if (_rolePrompts.isNotEmpty)
        'role_documents': {
          for (final entry in _rolePrompts.entries)
            if (entry.value.saveDraftDocument() case final document?)
              entry.key: document,
        },
    };
  }

  bool _restoreSavedDraft(Map<String, dynamic>? data) {
    if (data == null) return false;
    _restoreWorkflowMemoryMap(data);
    if (data['queue_collapsed'] case final bool collapsed) {
      _queuePanelCollapsed = collapsed;
    }

    final savedSelection = data['selection'];
    if (savedSelection != _draftIdentity && _presetId == null) {
      if (savedSelection == 'builtin') {
        _imported = null;
      } else if (savedSelection is String) {
        final matched = _workflows
            .map((w) => w.template)
            .where((t) => comfyUIWorkflowKey(t) == savedSelection)
            .firstOrNull;
        if (matched != null) {
          _imported = matched;
        }
      }
    }
    if (savedSelection != _draftIdentity) return false;

    final parameters = data['parameters'];
    if (parameters is! Map<String, dynamic>) return false;
    try {
      final snapshot = ComfyUITextToImageParameters.fromJson({
        ...parameters,
        if (_imported case final template?)
          'workflow_snapshot': {
            'manifest': template.toManifestJson(),
            'api': template.workflowJson,
          },
      });
      _restore(snapshot, randomSeed: data['random_seed'] == true);
      _positive.restoreDraftDocument(data['positive_document']);
      final legacyTriggers = _positive.takeInlineTriggers();
      if (data['trigger_tokens'] case final List rawTriggers) {
        for (final item in rawTriggers.whereType<Map>()) {
          _triggerTokens.add(
            WorkbenchTriggerToken.fromJson(item.cast<String, dynamic>()),
          );
        }
      } else if (legacyTriggers.isNotEmpty) {
        _triggerTokens.addAll(legacyTriggers);
      }
      _negative.restoreDraftDocument(data['negative_document']);
      if (data['role_documents'] case final Map documents) {
        for (final role in _roles) {
          if (documents[role.id] case final document?) {
            _rolePrompt(role).restoreDraftDocument(document);
          }
        }
      }
      _negativeTab =
          data['prompt_tab_negative'] == true && _hasSlot('negative');
      _dualPassEnabled = data['dual_pass_enabled'] == true;
      _activePass = (data['active_pass'] as num?)?.toInt() ?? 0;
      _activeSamplerIndex = (data['active_sampler_index'] as num?)?.toInt() ?? 0;
      if (data['sampler_drafts'] case final Map rawSamplerDrafts) {
        _samplerDrafts.clear();
        for (final entry in rawSamplerDrafts.entries) {
          if (entry.key is String && entry.value is Map) {
            _samplerDrafts[entry.key as String] =
                (entry.value as Map).cast<String, Object?>();
          }
        }
        final samplers = _orderedWorkflowSamplers();
        if (samplers.isNotEmpty) {
          final safeIdx = _activeSamplerIndex.clamp(0, samplers.length - 1);
          _activeSamplerIndex = safeIdx;
          _applySamplerToForm(samplers[safeIdx]);
        }
      }
      _samePrompts = data['same_prompts'] == true;
      if (data['pass2_bg_color'] case final int colorValue) {
        _pass2BgColor = Color(colorValue);
      }
      _pass2InputSlotId = data['pass2_input_slot'] as String?;
      _passSnapshots.clear();
      if (data['pass_snapshots'] case final Map rawSnaps) {
        for (final entry in rawSnaps.entries) {
          final idx = int.tryParse('${entry.key}');
          if (idx != null && entry.value is Map) {
            final snap = _WorkbenchPassSnapshot.fromJson(
              (entry.value as Map).cast<String, dynamic>(),
              _workflows,
            );
            if (snap != null) _passSnapshots[idx] = snap;
          }
        }
      }
      _pruneTriggerTokens();
      _savedDraft = jsonEncode(_draftData());
      return true;
    } on FormatException {
      return false;
    } on TypeError {
      return false;
    }
  }

  void _scheduleDraftSave() {
    if (!_draftLoaded || _shuttingDown) return;
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 300), () {
      _draftSaveTimer = null;
      unawaited(_persistDraft());
    });
  }

  Future<void> _persistDraft() async {
    if (!_draftLoaded) return;
    final Map<String, Object?> data;
    try {
      data = _draftData();
    } on FormatException {
      return;
    }
    final encoded = jsonEncode(data);
    if (_savedDraft == encoded) return;
    final previous = _savedDraft;
    _savedDraft = encoded;
    try {
      await widget.store.saveGenerationDraft(data);
    } catch (_) {
      if (_savedDraft == encoded) _savedDraft = previous;
      if (mounted && !_shuttingDown) {
        _edit(() => _error = context.l10n.wbSettingsError);
        _draftSaveTimer?.cancel();
      }
    }
  }
}
