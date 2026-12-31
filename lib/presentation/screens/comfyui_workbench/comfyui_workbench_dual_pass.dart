part of 'comfyui_workbench.dart';

enum _DualCanvasMode { split, sideBySide, single }

class _WorkbenchPassSnapshot {
  const _WorkbenchPassSnapshot({
    required this.presetId,
    required this.imported,
    required this.usesDiffusionModels,
    required this.checkpoint,
    required this.diffusionModel,
    required this.textEncoder,
    required this.vae,
    required this.sampler,
    required this.scheduler,
    required this.positive,
    required this.negative,
    required this.width,
    required this.height,
    required this.steps,
    required this.cfg,
    required this.seed,
    required this.randomSeed,
    required this.imageReview,
    required this.loras,
    required this.workflowLoraEdits,
    required this.referenceDrafts,
    this.triggerTokens = const [],
    this.positiveDocument,
    this.negativeDocument,
    this.activeSamplerIndex = 0,
    this.samplerDrafts = const {},
  });

  _WorkbenchPassSnapshot withNegative(String value) => _WorkbenchPassSnapshot(
    presetId: presetId,
    imported: imported,
    usesDiffusionModels: usesDiffusionModels,
    checkpoint: checkpoint,
    diffusionModel: diffusionModel,
    textEncoder: textEncoder,
    vae: vae,
    sampler: sampler,
    scheduler: scheduler,
    positive: positive,
    negative: value,
    width: width,
    height: height,
    steps: steps,
    cfg: cfg,
    seed: seed,
    randomSeed: randomSeed,
    imageReview: imageReview,
    loras: loras,
    workflowLoraEdits: workflowLoraEdits,
    referenceDrafts: referenceDrafts,
    triggerTokens: triggerTokens,
    positiveDocument: positiveDocument,
    activeSamplerIndex: activeSamplerIndex,
    samplerDrafts: samplerDrafts,
  );

  final String? presetId;
  final WorkflowTemplate? imported;
  final bool usesDiffusionModels;
  final String checkpoint;
  final String diffusionModel;
  final String textEncoder;
  final String vae;
  final String sampler;
  final String scheduler;
  final String positive;
  final String negative;
  final String width;
  final String height;
  final String steps;
  final String cfg;
  final String seed;
  final bool randomSeed;
  final bool imageReview;
  final List<ComfyUILora> loras;
  final Map<ComfyUIWorkflowLoraKey, ComfyUIWorkflowLoraEdit> workflowLoraEdits;
  final Map<String, Map<String, String>> referenceDrafts;
  final List<WorkbenchTriggerToken> triggerTokens;
  final Object? positiveDocument;
  final Object? negativeDocument;
  final int activeSamplerIndex;
  final Map<String, Map<String, Object?>> samplerDrafts;

  Map<String, Object?> toJson() => {
    if (presetId != null) 'preset_id': presetId,
    if (imported != null) 'workflow_key': comfyUIWorkflowKey(imported!),
    'uses_diffusion_models': usesDiffusionModels,
    'checkpoint': checkpoint,
    'diffusion_model': diffusionModel,
    'text_encoder': textEncoder,
    'vae': vae,
    'sampler': sampler,
    'scheduler': scheduler,
    'positive': positive,
    'negative': negative,
    'width': width,
    'height': height,
    'steps': steps,
    'cfg': cfg,
    'seed': seed,
    'random_seed': randomSeed,
    'image_review': imageReview,
    'loras': [for (final l in loras) l.toJson()],
    'workflow_lora_edits': [
      for (final e in workflowLoraEdits.values) e.toJson(),
    ],
    'reference_drafts': referenceDrafts,
    if (triggerTokens.isNotEmpty)
      'trigger_tokens': [for (final t in triggerTokens) t.toJson()],
    if (positiveDocument != null) 'positive_document': positiveDocument,
    if (negativeDocument != null) 'negative_document': negativeDocument,
    if (activeSamplerIndex != 0) 'active_sampler_index': activeSamplerIndex,
    if (samplerDrafts.isNotEmpty) 'sampler_drafts': samplerDrafts,
  };

  static _WorkbenchPassSnapshot? fromJson(
    Map<String, dynamic> json,
    Iterable<ComfyUIWorkbenchWorkflow> workflows,
  ) {
    final wfKey = json['workflow_key'] as String?;
    final imported = wfKey == null
        ? null
        : workflows
              .map((w) => w.template)
              .where((t) => comfyUIWorkflowKey(t) == wfKey)
              .firstOrNull;
    final loras = (json['loras'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => ComfyUILora.fromJson(e.cast<String, dynamic>()))
        .toList();
    final edits = ComfyUIWorkflowLoraEdit.readList(json['workflow_lora_edits']);
    final rawRefs = json['reference_drafts'] as Map? ?? const {};
    final refs = <String, Map<String, String>>{
      for (final entry in rawRefs.entries)
        if (entry.key is String && entry.value is Map)
          entry.key as String: (entry.value as Map).cast<String, String>(),
    };
    final triggers = (json['trigger_tokens'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => WorkbenchTriggerToken.fromJson(e.cast<String, dynamic>()))
        .toList();
    return _WorkbenchPassSnapshot(
      presetId: json['preset_id'] as String?,
      imported: imported,
      usesDiffusionModels: json['uses_diffusion_models'] != false,
      checkpoint: json['checkpoint'] as String? ?? '',
      diffusionModel: json['diffusion_model'] as String? ?? '',
      textEncoder: json['text_encoder'] as String? ?? '',
      vae: json['vae'] as String? ?? '',
      sampler: json['sampler'] as String? ?? 'euler',
      scheduler: json['scheduler'] as String? ?? 'normal',
      positive: json['positive'] as String? ?? '',
      negative: json['negative'] as String? ?? '',
      width: json['width'] as String? ?? '512',
      height: json['height'] as String? ?? '512',
      steps: json['steps'] as String? ?? '20',
      cfg: json['cfg'] as String? ?? '7',
      seed: json['seed'] as String? ?? '0',
      randomSeed: json['random_seed'] != false,
      imageReview: json['image_review'] == true,
      loras: loras,
      workflowLoraEdits: {for (final e in edits) e.key: e},
      referenceDrafts: refs,
      triggerTokens: triggers,
      positiveDocument: json['positive_document'],
      negativeDocument: json['negative_document'],
      activeSamplerIndex: (json['active_sampler_index'] as num?)?.toInt() ?? 0,
      samplerDrafts: {
        for (final entry
            in (json['sampler_drafts'] as Map? ?? const {}).entries)
          if (entry.key is String && entry.value is Map)
            entry.key as String: (entry.value as Map).cast<String, Object?>(),
      },
    );
  }
}

extension _WorkbenchDualPass on ComfyUIWorkbenchState {
  _WorkbenchPassSnapshot _captureCurrentPassSnapshot() =>
      _WorkbenchPassSnapshot(
        presetId: _presetId,
        imported: _imported,
        usesDiffusionModels: _usesDiffusionModels,
        checkpoint: _checkpoint,
        diffusionModel: _diffusionModel,
        textEncoder: _textEncoder,
        vae: _vae,
        sampler: _sampler,
        scheduler: _scheduler,
        positive: _positive.text,
        negative: _negative.text,
        width: _width.text,
        height: _height.text,
        steps: _steps.text,
        cfg: _cfg.text,
        seed: _seed.text,
        randomSeed: _randomSeed,
        imageReview: _imageReview,
        loras: [
          for (final lora in _loras)
            ComfyUILora(
              name: lora.name,
              modelStrength:
                  double.tryParse(lora.modelWeight.text.trim()) ?? 1.0,
              clipStrength: double.tryParse(lora.clipWeight.text.trim()) ?? 1.0,
              workflowNode: lora.workflowNode,
              active: lora.active,
              linkWeights: lora.linkWeights,
              group: lora.group,
            ),
        ],
        workflowLoraEdits: Map.of(_workflowLoraEdits),
        referenceDrafts: {
          for (final entry in _referenceDrafts.entries)
            entry.key: Map.of(entry.value),
        },
        triggerTokens: _currentTriggerTokens,
        positiveDocument: _positive.saveDraftDocument(),
        negativeDocument: _negative.saveDraftDocument(),
        activeSamplerIndex: _activeSamplerIndex,
        samplerDrafts: _capturedSamplerDrafts(),
      );

  void _restorePassSnapshot(_WorkbenchPassSnapshot snap) {
    _presetId = snap.presetId;
    _imported = snap.imported;
    _usesDiffusionModels = snap.usesDiffusionModels;
    _checkpoint = snap.checkpoint;
    _diffusionModel = snap.diffusionModel;
    _textEncoder = snap.textEncoder;
    _vae = snap.vae;
    _sampler = snap.sampler;
    _scheduler = snap.scheduler;
    _positive.clearFrozenBlocks();
    _positive.text = snap.positive;
    if (snap.positiveDocument != null) {
      _positive.restoreDraftDocument(snap.positiveDocument);
    }
    _negative.clearFrozenBlocks();
    _negative.text = snap.negative;
    if (snap.negativeDocument != null) {
      _negative.restoreDraftDocument(snap.negativeDocument);
    }
    _width.text = snap.width;
    _height.text = snap.height;
    _steps.text = snap.steps;
    _cfg.text = snap.cfg;
    _seed.text = snap.seed;
    _randomSeed = snap.randomSeed;
    _imageReview = snap.imageReview;
    _activeSamplerIndex = snap.activeSamplerIndex;
    _samplerDrafts
      ..clear()
      ..addAll({
        for (final entry in snap.samplerDrafts.entries)
          entry.key: Map<String, Object?>.of(entry.value),
      });
    _replaceLoras(snap.loras);
    _workflowLoraEdits
      ..clear()
      ..addAll(snap.workflowLoraEdits);
    _referenceDrafts
      ..clear()
      ..addAll({
        for (final entry in snap.referenceDrafts.entries)
          entry.key: Map.of(entry.value),
      });
    _formDraftVersion++;
    _loraGraphTemplate = null;
    _triggerTokens
      ..clear()
      ..addAll(snap.triggerTokens);
    _pruneTriggerTokens();
  }

  Future<bool> _receiveNegativeDrafts(Map<int, List<String>> drafts) async {
    var applied = true;
    for (final entry in drafts.entries) {
      if (!mounted) return false;
      final index = entry.key - 1;
      final name = index == 0 ? '一采' : '二采';
      // 每个采样阶段只有一个负面输入，多份候选默认采用第一份非空内容。
      final chosen = entry.value.where((v) => v.trim().isNotEmpty).firstOrNull;
      if (chosen == null) continue;
      final before = index == _activePass
          ? _captureCurrentPassSnapshot()
          : _passSnapshots[index];
      if ((index != 0 && (index != 1 || !_dualPassEnabled || _samePrompts)) ||
          before == null ||
          !(before.imported?.parameterSlots.any(
                (slot) => slot.id == 'negative',
              ) ??
              true)) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('$name没有独立负面输入，建议已保留在对话中')));
        applied = false;
        continue;
      }
      if (before.negative.trim() == chosen.trim()) continue;
      _edit(() {
        if (index == _activePass) {
          _negative.clearFrozenBlocks();
          _negative.text = chosen;
        } else {
          _passSnapshots[index] = before.withNegative(chosen);
        }
      });
    }
    return applied;
  }

  void _toggleDualPass(bool enabled) {
    if (_dualPassEnabled == enabled) return;
    _edit(() {
      if (enabled) {
        final current = _captureCurrentPassSnapshot();
        _passSnapshots[0] = current;
        _passSnapshots[1] ??= current;
        _dualPassEnabled = true;
        _activePass = 0;
      } else {
        if (_activePass != 0) {
          _passSnapshots[_activePass] = _captureCurrentPassSnapshot();
          final pass1 = _passSnapshots[0];
          if (pass1 != null) _restorePassSnapshot(pass1);
          _activePass = 0;
        }
        _dualPassEnabled = false;
        _pendingPass2 = null;
      }
    });
    _syncPennaDualPassState();
    unawaited(_saveWorkflowSelection());
    unawaited(_persistWorkflowLoraDraft());
    unawaited(_refreshWorkflowDefinitions());
    unawaited(_refreshLoraTriggerWords());
  }

  void _switchActivePass(int nextPass) {
    if (!_dualPassEnabled || nextPass == _activePass) return;
    final currentSnap = _captureCurrentPassSnapshot();
    final targetSnap = _passSnapshots[nextPass] ?? currentSnap;
    _edit(() {
      _passSnapshots[_activePass] = currentSnap;
      _activePass = nextPass;
      _restorePassSnapshot(targetSnap);
    });
    _syncPennaDualPassState();
    unawaited(_saveWorkflowSelection());
    unawaited(_persistWorkflowLoraDraft());
    unawaited(_refreshWorkflowDefinitions());
    unawaited(_refreshLoraTriggerWords());
  }

  void _toggleSamePrompts(bool same) {
    if (_samePrompts == same) return;
    _edit(() => _samePrompts = same);
    _syncPennaDualPassState();
  }

  void _syncPennaDualPassState() {
    _penna.vm?.syncDualPassState(
      enabled: _dualPassEnabled,
      samePrompts: _samePrompts,
      activePass: _dualPassEnabled ? _activePass + 1 : 1,
    );
  }

  String _passDisplayName(int pass) {
    final l10n = context.l10n;
    final prefix = pass == 0 ? '一采' : '二采';
    final snap = pass == _activePass ? null : _passSnapshots[pass];
    final template = pass == _activePass ? _imported : snap?.imported;
    final usesDiff = pass == _activePass
        ? _usesDiffusionModels
        : (snap?.usesDiffusionModels ?? true);
    final name = template != null
        ? '${template.name} · v${template.version}'
        : (usesDiff ? l10n.wbDiffusionModels : l10n.wbCheckpoint);
    return '$prefix · $name';
  }

  // Check if an explicit non-active pass 2 snapshot exists even when desktop dual-pass toggle is off.
  bool get _hasPass2Snapshot => _dualPassEnabled || _passSnapshots[1] != null;

  ComfyUITextToImageParameters _parametersForPass(
    int pass, {
    required bool resolveSeed,
    String? overridePositive,
    String? overrideNegative,
    String? injectedImagePath,
    bool forceFromSnapshot = false,
  }) {
    if (!forceFromSnapshot && (!_dualPassEnabled || pass == _activePass)) {
      final base = _parameters(resolveSeed: resolveSeed);
      return _applyPassOverrides(
        base,
        overridePositive: overridePositive,
        overrideNegative: overrideNegative,
        injectedImagePath: injectedImagePath,
      );
    }
    final snap = _passSnapshots[pass]!;
    return _parametersForSnapshot(
      snap,
      resolveSeed: resolveSeed,
      overridePositive: overridePositive,
      overrideNegative: overrideNegative,
      injectedImagePath: injectedImagePath,
    );
  }

  ComfyUITextToImageParameters? _parametersForBotWorkflow(
    String workflowKey, {
    required bool resolveSeed,
    String? overridePositive,
    String? overrideNegative,
    String? injectedImagePath,
  }) {
    if (_imported != null && comfyUIWorkflowKey(_imported!) == workflowKey) {
      final base = _parameters(resolveSeed: resolveSeed);
      return _applyPassOverrides(
        base,
        overridePositive: overridePositive,
        overrideNegative: overrideNegative,
        injectedImagePath: injectedImagePath,
      );
    }
    for (final snap in _passSnapshots.values) {
      if (snap.imported != null &&
          comfyUIWorkflowKey(snap.imported!) == workflowKey) {
        return _parametersForSnapshot(
          snap,
          resolveSeed: resolveSeed,
          overridePositive: overridePositive,
          overrideNegative: overrideNegative,
          injectedImagePath: injectedImagePath,
        );
      }
    }
    final template = _workflows
        .map((w) => w.template)
        .where((t) => comfyUIWorkflowKey(t) == workflowKey)
        .firstOrNull;
    if (template == null) return null;

    final remembered = _workflowMemory[workflowKey];
    _WorkbenchPassSnapshot? snap;
    if (remembered != null && remembered.containsKey('workflow_key')) {
      snap = _WorkbenchPassSnapshot.fromJson(
        remembered.cast<String, dynamic>(),
        _workflows,
      );
    }
    if (snap != null) {
      return _parametersForSnapshot(
        snap,
        templateOverride: template,
        resolveSeed: resolveSeed,
        overridePositive: overridePositive,
        overrideNegative: overrideNegative,
        injectedImagePath: injectedImagePath,
      );
    }

    final defaults = {
      for (final slot in template.parameterSlots) slot.id: slot.defaultValue,
    };
    final base = ComfyUITextToImageParameters.fromJson({
      'workflow_snapshot': {
        'manifest': template.toManifestJson(),
        'api': template.workflowJson,
      },
      'checkpoint': _checkpoint,
      'diffusion_model': _diffusionModel,
      'text_encoder': _textEncoder,
      'vae': _vae,
      'positive': '',
      'negative': '',
      'width': 1024,
      'height': 1536,
      'steps': 20,
      'cfg': 7.0,
      'seed': 0,
      'sampler': _sampler,
      'scheduler': _scheduler,
      'loras': <Object>[],
      ...defaults,
    });
    return _applyPassOverrides(
      base,
      overridePositive: overridePositive,
      overrideNegative: overrideNegative,
      injectedImagePath: injectedImagePath,
    );
  }

  ComfyUITextToImageParameters _parametersForSnapshot(
    _WorkbenchPassSnapshot snap, {
    WorkflowTemplate? templateOverride,
    required bool resolveSeed,
    String? overridePositive,
    String? overrideNegative,
    String? injectedImagePath,
  }) {
    final l10n = _formLocale;
    int integer(String text, String label) =>
        int.tryParse(text.trim()) ??
        (throw FormatException('$label · ${l10n.wbInvalidNumber}'));
    double decimal(String text, String label) {
      final value = double.tryParse(text.trim());
      if (value == null || !value.isFinite) {
        throw FormatException('$label · ${l10n.wbInvalidNumber}');
      }
      return value;
    }

    final template = templateOverride ?? snap.imported;
    final slots = template?.parameterSlots ?? const <WorkflowSlot>[];
    bool hasSlot(String id) =>
        template == null || slots.any((slot) => slot.id == id);
    WorkflowSlot? slotFor(String id) =>
        slots.where((slot) => slot.id == id).firstOrNull;
    final selection = template == null ? null : comfyUIWorkflowKey(template);
    final seedSlot =
        slotFor('seed') ??
        ComfyUITextToImage.templateFor(
          ComfyUITextToImageParameters(
            importedWorkflow: template,
            positive: '',
            width: 512,
            height: 512,
            steps: 20,
            cfg: 7,
            seed: 0,
            sampler: snap.sampler,
            scheduler: snap.scheduler,
          ),
        ).parameterSlots.where((s) => s.id == 'seed').firstOrNull;

    final base = ComfyUITextToImageParameters(
      importedWorkflow: template,
      imageReview: template != null && hasSlot('image_review')
          ? snap.imageReview
          : null,
      checkpoint: snap.usesDiffusionModels && template == null
          ? null
          : snap.checkpoint,
      anima: snap.usesDiffusionModels || template != null
          ? ComfyUIAnimaModels(
              diffusionModel: snap.diffusionModel,
              textEncoder: snap.textEncoder,
              vae: snap.vae,
            )
          : null,
      positive: WorkbenchPromptController.fromSnapshot(
        snap.positive,
        snap.positiveDocument,
      ),
      negative: WorkbenchPromptController.fromSnapshot(
        snap.negative,
        snap.negativeDocument,
      ),
      referenceImages: snap.referenceDrafts[selection] ?? const {},
      seed: !hasSlot('seed')
          ? 0
          : snap.randomSeed
          ? (resolveSeed && seedSlot != null
                ? ComfyUITextToImage.randomSeed(seedSlot)
                : int.tryParse(snap.seed.trim()) ?? 0)
          : integer(snap.seed, l10n.generation_seed),
      width: integer(snap.width, l10n.wbWidth),
      height: integer(snap.height, l10n.wbHeight),
      steps: integer(snap.steps, l10n.wbSteps),
      cfg: decimal(snap.cfg, l10n.wbCfg),
      sampler: snap.sampler,
      scheduler: snap.scheduler,
      samplerOverrides: _cleanSamplerOverrides(
        snap.samplerDrafts,
        resolveSeed: resolveSeed,
        seedSlot: seedSlot,
      ),
      workflowLoraEdits: template == null
          ? const []
          : snap.workflowLoraEdits.values,
      loras: [
        for (final lora in snap.loras)
          if ((lora.workflowNode == null) == (template == null)) lora,
      ],
    );
    return _applyPassOverrides(
      base,
      overridePositive: overridePositive,
      overrideNegative: overrideNegative,
      injectedImagePath: injectedImagePath,
    );
  }

  // Layout workflows consume a JSON document. Appending plain role text
  // would turn it into invalid JSON.
  bool _isLayoutPrompt(String text) {
    if (!text.trimLeft().startsWith('{')) return false;
    try {
      final value = jsonDecode(text);
      return value is Map &&
          value['summary'] is Map &&
          value['items'] is List &&
          value['bbox_coord_space'] != null;
    } on FormatException {
      return false;
    }
  }

  ComfyUITextToImageParameters _applyPassOverrides(
    ComfyUITextToImageParameters base, {
    String? overridePositive,
    String? overrideNegative,
    int? overrideWidth,
    int? overrideHeight,
    List<ComfyUILora>? overrideLoras,
    List<ComfyUIWorkflowLoraEdit>? overrideWorkflowLoraEdits,
    String? injectedImagePath,
    String? targetSlotIdOverride,
  }) {
    final refs = Map<String, String>.of(base.referenceImages);
    if (injectedImagePath != null &&
        injectedImagePath.isNotEmpty &&
        base.importedWorkflow != null) {
      final template = base.importedWorkflow!;
      final branch = comfyUIOutputBranch(
        template.workflowJson,
        template.outputSlots.single.nodeId,
        activeSwitchesOnly: true,
      );
      final slots = ComfyUITextToImage.referenceSlots(template, branch);
      final preferred = targetSlotIdOverride ?? _pass2InputSlotId;
      final targetSlot =
          (preferred != null && slots.any((s) => s.id == preferred))
          ? preferred
          : slots.firstOrNull?.id;
      if (targetSlot != null) {
        refs[targetSlot] = injectedImagePath;
      }
    }
    return ComfyUITextToImageParameters.fromJson({
      ...base.toJson(),
      if (overridePositive != null) 'positive': overridePositive,
      if (overridePositive != null && _isLayoutPrompt(overridePositive))
        'append_roles': false,
      if (overrideNegative != null) 'negative': overrideNegative,
      if (overrideWidth != null) 'width': overrideWidth,
      if (overrideHeight != null) 'height': overrideHeight,
      if (overrideLoras != null)
        'loras': [for (final l in overrideLoras) l.toJson()],
      if (overrideWorkflowLoraEdits != null)
        'workflow_lora_edits': [
          for (final e in overrideWorkflowLoraEdits) e.toJson(),
        ],
      if (refs.isNotEmpty) 'reference_images': refs,
    });
  }

  List<WorkflowSlot> _pass2ReferenceSlots() {
    final snap = _activePass == 1 ? null : _passSnapshots[1];
    final template = _activePass == 1 ? _imported : snap?.imported;
    if (template == null) return const [];
    final branch = comfyUIOutputBranch(
      template.workflowJson,
      template.outputSlots.single.nodeId,
      activeSwitchesOnly: true,
    );
    return ComfyUITextToImage.referenceSlots(template, branch);
  }

  Widget _dualPassControlsBar(BuildContext context) {
    final backPass = _activePass == 0 ? 1 : 0;
    final pass2Slots = _dualPassEnabled ? _pass2ReferenceSlots() : const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: const BoxDecoration(
            color: WorkbenchTokens.card,
            border: Border(
              bottom: BorderSide(color: WorkbenchTokens.rowDivider),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  spacing: 8,
                  children: [
                    Text(
                      '二采串联',
                      style: UiText.sans(
                        12,
                        weight: FontWeight.w600,
                        color: WorkbenchTokens.ink,
                      ),
                    ),
                    if (_dualPassEnabled)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: WorkbenchTokens.accent.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          _activePass == 0 ? '正在编辑 一采' : '正在编辑 二采',
                          style: UiText.sans(
                            11,
                            weight: FontWeight.w500,
                            color: WorkbenchTokens.accent,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Semantics(
                toggled: _dualPassEnabled,
                child: GestureDetector(
                  key: const ValueKey('workbench-dual-pass-toggle'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _toggleDualPass(!_dualPassEnabled),
                  child: UiSwitch(
                    value: _dualPassEnabled,
                    width: 30,
                    height: 18,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_dualPassEnabled) ...[
          // Staggered stacked card deck header (peeks top + left with shadow & swap animation)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 12,
                  child: InkWell(
                    key: ValueKey('workbench-pass-tab-$backPass'),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(10),
                    ),
                    onTap: () => _switchActivePass(backPass),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      height: 44,
                      padding: const EdgeInsets.fromLTRB(10, 6, 10, 14),
                      decoration: BoxDecoration(
                        color: backPass == 1
                            ? _pass2BgColor
                            : WorkbenchTokens.card,
                        border: Border.all(color: WorkbenchTokens.border),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(10),
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x12111827),
                            blurRadius: 10,
                            offset: Offset(-2, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Icon(
                            backPass == 0
                                ? Icons.looks_one_outlined
                                : Icons.looks_two_outlined,
                            size: 14,
                            color: WorkbenchTokens.muted,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _passDisplayName(backPass),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: UiText.sans(
                                11.5,
                                weight: FontWeight.w500,
                                color: WorkbenchTokens.muted,
                              ),
                            ),
                          ),
                          Text(
                            '点击切换',
                            style: UiText.sans(
                              11,
                              color: WorkbenchTokens.faint,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 30, left: 12),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(-0.02, -0.06),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: Container(
                      key: ValueKey('workbench-pass-front-$_activePass'),
                      decoration: BoxDecoration(
                        color: _activePass == 1
                            ? _pass2BgColor
                            : WorkbenchTokens.card,
                        border: Border.all(color: WorkbenchTokens.border),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(10),
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x14111827),
                            blurRadius: 14,
                            offset: Offset(-2, 4),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(
                            height: 2,
                            child: ColoredBox(color: WorkbenchTokens.accent),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 6,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      _activePass == 0
                                          ? Icons.looks_one
                                          : Icons.looks_two,
                                      size: 15,
                                      color: WorkbenchTokens.accent,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        _passDisplayName(_activePass),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: UiText.sans(
                                          12,
                                          weight: FontWeight.w600,
                                          color: WorkbenchTokens.ink,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    for (final swatch in const [
                                      (color: Color(0xFFF3F6FC), label: '冷灰蓝'),
                                      (color: Color(0xFFF3FAF6), label: '浅薄荷'),
                                      (color: Color(0xFFFAF7F2), label: '浅暖米'),
                                      (color: Color(0xFFF6F4FB), label: '浅紫雾'),
                                    ])
                                      Tooltip(
                                        message: '二采背景色 · ${swatch.label}',
                                        child: GestureDetector(
                                          onTap: () => _edit(
                                            () => _pass2BgColor = swatch.color,
                                          ),
                                          child: Container(
                                            width: 14,
                                            height: 14,
                                            margin: const EdgeInsets.only(
                                              right: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: swatch.color,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color:
                                                    _pass2BgColor.toARGB32() ==
                                                        swatch.color.toARGB32()
                                                    ? WorkbenchTokens.accent
                                                    : WorkbenchTokens.border,
                                                width:
                                                    _pass2BgColor.toARGB32() ==
                                                        swatch.color.toARGB32()
                                                    ? 1.5
                                                    : 1,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    const SizedBox(width: 4),
                                    GestureDetector(
                                      key: const ValueKey(
                                        'workbench-same-prompt-toggle',
                                      ),
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () =>
                                          _toggleSamePrompts(!_samePrompts),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        spacing: 5,
                                        children: [
                                          Text(
                                            '同提示词',
                                            style: UiText.sans(
                                              11,
                                              color: WorkbenchTokens.muted,
                                            ),
                                          ),
                                          UiSwitch(
                                            value: _samePrompts,
                                            width: 26,
                                            height: 15,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                if (_activePass == 1 && pass2Slots.isNotEmpty)
                                  Row(
                                    children: [
                                      Text(
                                        '接收一采图：',
                                        style: UiText.sans(
                                          11,
                                          color: WorkbenchTokens.muted,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Container(
                                          height: 26,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF9FAFB),
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                            border: Border.all(
                                              color: WorkbenchTokens.border,
                                            ),
                                          ),
                                          child: DropdownButtonHideUnderline(
                                            child: DropdownButton<String>(
                                              isDense: true,
                                              isExpanded: true,
                                              style: UiText.sans(
                                                11.5,
                                                color: WorkbenchTokens.ink,
                                              ),
                                              value:
                                                  pass2Slots.any(
                                                    (s) =>
                                                        s.id ==
                                                        _pass2InputSlotId,
                                                  )
                                                  ? _pass2InputSlotId
                                                  : pass2Slots.first.id,
                                              items: [
                                                for (final slot in pass2Slots)
                                                  DropdownMenuItem(
                                                    value: slot.id,
                                                    child: Text(
                                                      '${slot.label} (#${slot.nodeId})',
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                              ],
                                              onChanged: (value) => _edit(
                                                () => _pass2InputSlotId = value,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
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
        ],
      ],
    );
  }
}
