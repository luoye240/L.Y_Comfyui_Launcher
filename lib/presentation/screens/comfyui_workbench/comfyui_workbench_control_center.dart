part of 'comfyui_workbench.dart';

typedef _ControlEvent = ({
  DateTime time,
  String client,
  String action,
  String outcome,
});

class _ControlCenter extends ChangeNotifier {
  bool busy = false,
      active = false,
      failed = false,
      fromScript = false,
      _disposed = false;
  int tab = 0;
  String query = '';
  String? selectedFlow;
  int port = 18746, budget = 1;
  String? token, styleEndpoint;
  final permissions = {'models', 'workflows', 'generate'};
  final denied = <String>{};
  final direct = <String, ({String digest, String endpoint})>{};
  final snapshotEdits = <String, ControlWorkflowSnapshot>{};
  final snapshotLabels = <String, String>{};
  Map<String, String> publishedSnapshotLabels = const {};
  final referenceEdits = <String, Map<String, _ControlReferenceGrant>>{};
  final retiredReferenceKeys = <String>{};
  Map<String, Map<String, _ControlReferenceGrant>> references = const {};

  final dshBridge = WorkbenchDshBridge();
  bool dshPaired = false, pairBusy = false, scopeDirty = false;
  final clients = <String, DateTime>{};
  final events = <_ControlEvent>[];

  void refresh() {
    if (!_disposed) notifyListeners();
  }

  void record(String client, String action, String outcome) {
    if (_disposed) return;
    final now = DateTime.now();
    clients[client] = now;
    events.insert(0, (
      time: now,
      client: client,
      action: action,
      outcome: outcome,
    ));
    if (events.length > 100) events.removeLast();
    refresh();
  }

  @override
  void dispose() {
    _disposed = true;
    token = null;
    snapshotEdits.clear();
    snapshotLabels.clear();
    publishedSnapshotLabels = const {};
    referenceEdits.clear();
    retiredReferenceKeys.clear();
    references = const {};
    super.dispose();
  }
}

extension _ExternalControlCenter on ComfyUIWorkbenchState {
  Future<void> _toggleExternal(bool enable) async {
    final c = _controlCenter;
    if (c.busy || _shuttingDown || enable == c.active) return;
    c.busy = true;
    c.failed = false;
    c.refresh();
    try {
      if (!enable) {
        final server = _control;
        _control = null;
        c.token = null;
        c.direct.clear();
        c.snapshotEdits.clear();
        c.snapshotLabels.clear();
        c.publishedSnapshotLabels = const {};
        c.references = const {};
        c.referenceEdits.clear();
        c.retiredReferenceKeys.clear();
        c.active = false;
        c.fromScript = false;
        c.permissions.remove('style');
        c.styleEndpoint = null;
        c.budget = 1;
        await server?.close(cancelJobs: true);
        if (c.dshPaired) await c.dshBridge.deactivate();
        c.scopeDirty = false;
        c.record('UI', 'stop', 'ok');
        return;
      }
      if (c.permissions.contains('style')) {
        if (!_hasConnection) throw const ControlError('disconnected');
        c.styleEndpoint = _catalog!.url;
      }
      final token = WorkbenchBotServer.generateToken();
      final server = WorkbenchControl(
        digest: WorkbenchControl.tokenDigest(token),
        port: c.port,
        budget: c.permissions.contains('generate') ? c.budget : 0,
        permissions: Set.unmodifiable(c.permissions),
        denied: Set.unmodifiable(c.denied),
        snapshots: c.snapshotEdits,
        query: _queryControl,
        prepare: _prepareControl,
        onActivity: c.record,
      );
      _control = server;
      _pinControlFlows(server);
      final bound = await server.listen();
      if (_shuttingDown || !mounted || bound == 0) {
        await server.close();
        return;
      }
      c.port = bound;
      c.token = token;
      c.active = true;
      c.publishedSnapshotLabels = Map.unmodifiable(c.snapshotLabels);
      _publishControlReferences();
      c.scopeDirty = false;
      c.dshPaired = await c.dshBridge.isPaired();
      if (c.dshPaired) await c.dshBridge.publish(port: bound, token: token);
      c.clients.clear();
      c.record('UI', 'start', 'ok');
    } on Object {
      await _control?.close();
      _control = null;
      c.failed = true;
      c.active = false;
      c.references = const {};
      c.publishedSnapshotLabels = const {};
      if (c.dshPaired) {
        try {
          await c.dshBridge.deactivate();
        } catch (_) {}
      }

      c.token = null;
    } finally {
      c.busy = false;
      c.refresh();
    }
  }

  Future<void> _checkDshPair() async {
    final c = _controlCenter;
    try {
      c.dshPaired = await c.dshBridge.isPaired();
    } catch (_) {
      c.dshPaired = false;
    }
    c.refresh();
  }

  Future<void> _setDshPair(bool pair) async {
    final c = _controlCenter;
    if (c.pairBusy || c.busy || c.fromScript) return;
    final l = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(pair ? l.lyPairDsh : l.lyForgetDsh),
        content: Text(pair ? l.lyPairTrust : l.lyForgetWarn),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(pair ? l.lyPairDsh : l.lyForgetDsh),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || _shuttingDown) return;
    c.pairBusy = true;
    c.refresh();
    try {
      if (pair) {
        await c.dshBridge.pair();
        c.dshPaired = true;
        if (c.active && c.token != null)
          await c.dshBridge.publish(port: c.port, token: c.token!);
      } else {
        if (c.active) await _toggleExternal(false);
        await c.dshBridge.unpair();
        c.dshPaired = false;
      }
    } catch (_) {
      if (mounted) _agentHelpNotice(l.lyControlFailed);
    } finally {
      c.pairBusy = false;
      c.refresh();
    }
  }

  Future<void> _applyControlScope() async {
    final c = _controlCenter, server = _control;
    if (server == null || !c.active || c.fromScript || c.busy) return;
    final l = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.lyApplyScope),
        content: Text(l.lyScopeApplyHint),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l.lyApplyScope),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || !identical(server, _control)) return;
    try {
      if (c.permissions.contains('style') && !_hasConnection)
        throw const ControlError('disconnected');
      server.updateScope(
        permissions: c.permissions,
        denied: {...c.denied, ..._controlReferenceDenials()},
        budget: c.permissions.contains('generate') ? c.budget : 0,
        snapshots: c.snapshotEdits,
      );
      c.publishedSnapshotLabels = Map.unmodifiable(c.snapshotLabels);
      _publishControlReferences();
      if (c.permissions.contains('style')) c.styleEndpoint = _catalog!.url;
      c.scopeDirty = false;
      c.record('UI', 'scope', 'ok');
    } catch (_) {
      _agentHelpNotice(l.lyControlFailed);
    }
  }

  bool get _controlChinese =>
      Localizations.localeOf(context).languageCode == 'zh';
  String _controlLabel(String zh, String en) => _controlChinese ? zh : en;

  String _controlReasonLabel(String code) {
    final pieces = code.split(':');
    final base = pieces.first;
    final description = switch (base) {
      'input_or_output_not_supported' => '暂不支持此输入或输出组合',
      'unsupported_slots' => '缺少必要的输入参数，或含未支持的自定义参数',
      'unsupported_model_slots' => '扩散模型、编码器与 VAE 参数不完整',
      'unsupported_graph' || 'invalid_graph' => '工作流图不完整或无法验证',
      'unsupported_output' || 'unsupported_output_path' => '输出类型或路径超出外控支持范围',
      'unsupported_node_type' => '工作流包含外控尚不支持的节点',
      'unsupported_slot_binding' => '参数绑定无法安全覆写',
      'unsupported_sampler' => '没有受支持的采样节点',
      'unsupported_batch' => '外控仅支持单张生成',
      _ => '暂不支持（$base）',
    };
    final suffix = pieces.length >= 3 ? ' · #${pieces[1]} · ${pieces[2]}' : '';
    return (_controlChinese ? description : base) + suffix;
  }

  bool _controlIsCurrentFlow(WorkflowTemplate template) =>
      WorkflowRecipe.scopeFor(_formTemplate) ==
      WorkflowRecipe.scopeFor(template);

  ControlWorkflowSnapshot _captureControlSnapshot(
    WorkflowTemplate template,
    WorkflowRecipe? recipe,
  ) {
    final current = _controlIsCurrentFlow(template);
    requireControl(recipe != null || current, 'workflow_changed');
    final modes = _controlAdaptationModes(template);
    final String? mode = modes.contains('text')
        ? 'text'
        : modes.contains('image')
        ? 'image'
        : null;
    final executable = _controlExecutableTemplate(template, mode: mode);
    final tSlots = executable.parameterSlots.map((s) => s.id).toSet();
    final legacyUnet = template.parameterSlots.any(
      (s) =>
          s.id == 'checkpoint' &&
          s.field == 'unet_name' &&
          template.workflowJson[s.nodeId]?['class_type'] == 'UNETLoader',
    );
    const samplingKeys = {'steps', 'cfg', 'sampler', 'scheduler', 'seed'};
    final form = current ? _currentSamplerFormMap() : const <String, Object?>{};
    final samples = recipe?.sampling ?? form;
    final draftNodes = recipe?.nodes ?? _capturedSamplerDrafts();
    final allowedNodes = _controlSamplerFields(template, mode: mode);
    final sampleNodes = <String, Map<String, Object?>>{};
    for (final e in draftNodes.entries) {
      final allowed = allowedNodes[e.key];
      if (allowed == null) continue;
      final safe = {
        for (final item in e.value.entries)
          if (allowed.contains(item.key)) item.key: item.value,
      };
      if (safe.isNotEmpty) sampleNodes[e.key] = safe;
    }
    final randomSeed = samples['random_seed'] == true;
    final slots = <String, Object?>{
      for (final k in samplingKeys)
        if (tSlots.contains(k) &&
            samples[k] != null &&
            (k != 'seed' || !randomSeed))
          k: samples[k],
      if (current && recipe == null) ...{
        if (int.tryParse(_width.text) case final v?
            when tSlots.contains('width'))
          'width': v,
        if (int.tryParse(_height.text) case final v?
            when tSlots.contains('height'))
          'height': v,
      },
      if (current)
        for (final v in {
          'checkpoint': _checkpoint,
          'diffusion_model': legacyUnet && _checkpoint.trim().isNotEmpty
              ? _checkpoint
              : _diffusionModel,
          'text_encoder': _textEncoder,
          'vae': _vae,
        }.entries)
          if (tSlots.contains(v.key) && v.value.trim().isNotEmpty)
            v.key: v.value,
    };
    // When the form is on sampler #2, its scalar values are not #1 defaults.
    // Prefer the actual slot binding and otherwise keep the graph default.
    if (allowedNodes.length > 1) {
      for (final slot in executable.parameterSlots.where(
        (s) => samplingKeys.contains(s.id) && s.id != 'seed',
      )) {
        final node = sampleNodes[slot.nodeId];
        if (node?.containsKey(slot.id) == true) {
          slots[slot.id] = node![slot.id];
        } else {
          slots.remove(slot.id);
        }
      }
    }
    final loras =
        recipe?.loras ??
        [
          for (final lora in _loras)
            if ((lora.workflowNode == null) == (_imported == null))
              ComfyUILora(
                name: lora.name,
                modelStrength: _controlWeight(lora.modelWeight.text),
                clipStrength: _controlWeight(lora.clipWeight.text),
                workflowNode: lora.workflowNode,
                active: lora.active,
                linkWeights: lora.linkWeights,
                sha256: _loraFingerprints.hashFor(lora.name),
              ),
        ];
    final edits =
        recipe?.edits ??
        (_imported == null
            ? const <ComfyUIWorkflowLoraEdit>[]
            : _workflowLoraEdits.values.toList());
    return ControlWorkflowSnapshot(
      graphDigest: controlWorkflowDigest(template),
      fields: {
        ...tSlots.difference({'positive', 'negative'}),
        'loras',
        'lora_mode',
        'sampler_overrides',
      },
      slots: slots,
      nodes: sampleNodes,
      loras: [
        for (final lora in loras)
          lora.toJson()
            ..['name'] = _resolveCatalogLoraName(
              lora.name,
              sha256: lora.sha256,
            ),
      ],
      loraEdits: edits.map((l) => l.toJson()).toList(),
    );
  }

  double _controlWeight(String text) {
    final value = double.tryParse(text.trim());
    if (value == null || !value.isFinite)
      throw const FormatException('Invalid LoRA weight');
    return value;
  }

  Future<void> _selectControlSnapshot(
    String id,
    WorkflowTemplate template,
  ) async {
    final c = _controlCenter;
    if (c.busy || c.fromScript) return;
    final scope = WorkflowRecipe.scopeFor(template);
    final zh = _controlChinese;
    String label(String cn, String en) => zh ? cn : en;
    try {
      final list = await widget.store.recipes.list(scope);
      if (!mounted || _shuttingDown || c.busy || c.fromScript) return;
      var choice = _controlIsCurrentFlow(template)
          ? -1
          : list.isEmpty
          ? -2
          : 0;
      final chosen = await showDialog<int>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, edit) => AlertDialog(
            title: Text(
              label('选择 Agent 配置快照', 'Choose an Agent configuration snapshot'),
            ),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(template.name),
                    Text(
                      label(
                        '只复制可用的模型、采样和 LoRA 状态；不会读取或发布当前提示词、角色或参考图。',
                        'Only supported models, samplers and LoRA settings are copied. Prompts, characters and references are not read or shared.',
                      ),
                    ),
                    if (!_controlIsCurrentFlow(template))
                      Text(
                        label(
                          '此流程不是当前生图流程；保存的配置会搭配模板默认模型。',
                          'For inactive workflows, saved recipes use the template model defaults.',
                        ),
                      ),
                    DropdownButton<int>(
                      isExpanded: true,
                      value: choice,
                      items: [
                        DropdownMenuItem(
                          value: -2,
                          child: Text(
                            label(
                              '不使用快照：沿用原流程默认值',
                              'No snapshot: use workflow defaults',
                            ),
                          ),
                        ),
                        if (_controlIsCurrentFlow(template))
                          DropdownMenuItem(
                            value: -1,
                            child: Text(
                              label(
                                '当前生图配置',
                                'Current generation configuration',
                              ),
                            ),
                          ),
                        for (final (index, item) in list.indexed)
                          DropdownMenuItem(
                            value: index,
                            child: Text(
                              item.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => edit(() => choice = v ?? -2),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(ctx.l10n.common_cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, choice),
                child: Text(ctx.l10n.common_confirm),
              ),
            ],
          ),
        ),
      );
      final target = _allControlFlows[id];
      if (chosen == null ||
          !mounted ||
          _shuttingDown ||
          c.busy ||
          c.fromScript ||
          target == null ||
          WorkflowRecipe.scopeFor(target) != scope)
        return;
      if (chosen == -2) {
        c.snapshotEdits.remove(id);
        c.snapshotLabels.remove(id);
      } else {
        final recipe = chosen < 0 ? null : list[chosen];
        final snap = _captureControlSnapshot(target, recipe);
        c.snapshotEdits[id] = snap;
        c.snapshotLabels[id] =
            recipe?.name ?? label('当前生图配置', 'Current generation configuration');
      }
      c.scopeDirty = true;
      c.refresh();
    } catch (_) {
      if (mounted)
        _agentHelpNotice(
          label(
            '无法复制此配置：采样或 LoRA 配置无效。',
            'Cannot copy this configuration: invalid sampling or LoRA settings.',
          ),
        );
    }
  }

  void _grantDesktopWorkflow(String id, WorkflowTemplate t, bool enable) {
    final c = _controlCenter;
    if (c.busy || c.fromScript || enable && !_hasConnection) return;
    final digest = controlWorkflowDigest(t);
    if (c.active) _control!.grantWorkflow(id, digest, enable: enable);
    c.denied.removeWhere((key) => WorkbenchControl.workflowGrantKey(id, key));
    if (enable) {
      c.direct[id] = (digest: digest, endpoint: _catalog!.url);
      if (c.active && _control?.snapshot(id) == null) {
        c.publishedSnapshotLabels = Map.unmodifiable(
          Map.of(c.publishedSnapshotLabels)..remove(id),
        );
      }
      if (c.snapshotEdits[id]?.graphDigest != digest) {
        c.snapshotEdits.remove(id);
        c.snapshotLabels.remove(id);
      }
    } else {
      c.direct.remove(id);
      c.denied.addAll({'flow:$id:generate', 'flow:$id:style'});
    }
    c.record('UI', enable ? 'workflow_grant' : 'workflow_revoke', 'ok');
  }

  bool _pendingControlScope(WorkbenchControl server) {
    final c = _controlCenter;
    final live = server.permissions;
    if (!c.scopeDirty || live == null) return false;
    if (live.length != c.permissions.length ||
        !live.containsAll(c.permissions) ||
        live.contains('generate') && c.budget != server.budget) {
      return true;
    }
    final denied = {...c.denied, ..._controlReferenceDenials()};
    if (server.denied.length != denied.length ||
        !server.denied.containsAll(denied)) {
      return true;
    }
    for (final id in {
      ...c.snapshotEdits.keys,
      ...c.publishedSnapshotLabels.keys,
    }) {
      if (server.snapshot(id)?.revision != c.snapshotEdits[id]?.revision) {
        return true;
      }
    }
    for (final id in {...c.references.keys, ...c.referenceEdits.keys}) {
      final applied = c.references[id], draft = c.referenceEdits[id];
      for (final slot in {...?applied?.keys, ...?draft?.keys}) {
        if (applied?[slot]?.id != draft?[slot]?.id) return true;
      }
    }
    return false;
  }

  Widget _controlFlowOptions() {
    final c = _controlCenter, l = context.l10n;
    Widget grant(String key, String label, {bool supported = true}) =>
        FilterChip(
          key: ValueKey('ly-grant-$key'),
          label: Text(
            c.active &&
                    supported &&
                    _control?.allowed(key) == c.denied.contains(key)
                ? '$label · ${l.lyUiDraft}'
                : label,
          ),
          selected: supported && !c.denied.contains(key),
          onSelected: !supported || c.busy
              ? null
              : (v) {
                  if (v) {
                    c.denied.remove(key);
                  } else {
                    c.denied.add(key);
                  }
                  c.scopeDirty = true;
                  c.refresh();
                },
        );
    final query = c.query.trim().toLowerCase();
    final flows = _allControlFlows.entries
        .where((e) => '${e.value.name} ${e.key}'.toLowerCase().contains(query))
        .toList();
    final selected =
        flows.where((e) => e.key == c.selectedFlow).firstOrNull ??
        flows.firstOrNull;
    String fieldName(String f) => switch (f) {
      'steps' => l.wbSteps,
      'scheduler' => l.wbScheduler,
      'sampler_name' => l.generation_sampler,
      'seed' || 'noise_seed' => l.wbRandomSeed,
      'denoise' => l.wbCompareDenoise,
      'cfg' => 'CFG',
      _ => f,
    };
    Widget detail(MapEntry<String, WorkflowTemplate> e) {
      final t = e.value;
      final id = e.key;
      final direct = _isDesktopGrant(t);
      final pairedMode = _hasControlModes(t);
      final issue = _controlWorkflowIssue(t, mode: pairedMode ? 'text' : null);
      final imageIssue = pairedMode
          ? _controlWorkflowIssue(t, mode: 'image')
          : issue;
      String? describe(ControlError? block) {
        if (block == null) return null;
        final node = block.node;
        return node == null
            ? _controlReasonLabel(block.code)
            : '${_controlReasonLabel(block.code)} · #$node · ${t.workflowJson[node]?['class_type'] ?? '?'}';
      }

      final reason = describe(issue);
      final imageReason = describe(imageIssue);
      final canUse = reason == null || pairedMode && imageReason == null;
      final textNodes = reason == null
          ? _controlSamplerFields(t, mode: pairedMode ? 'text' : null)
          : const <String, Set<String>>{};
      final imageNodes = pairedMode && imageReason == null
          ? _controlSamplerFields(t, mode: 'image')
          : const <String, Set<String>>{};
      final nodes = {
        for (final n in {...textNodes.keys, ...imageNodes.keys})
          n: {...?textNodes[n], ...?imageNodes[n]},
      };
      final refs = _controlReferenceSlots(t, mode: pairedMode ? 'image' : null);
      final graphDigest = refs.isEmpty ? null : controlWorkflowDigest(t);
      bool ready(Map<String, _ControlReferenceGrant>? grants) =>
          graphDigest != null &&
          refs.every((slot) => grants?[slot.id]?.workflowDigest == graphDigest);
      final refsApplied =
          c.active &&
          refs.isNotEmpty &&
          _controlReferencesReady(id, t, mode: pairedMode ? 'image' : null);
      final refsStaged = ready(c.referenceEdits[id]);
      final canStyle =
          (reason == null &&
              _controlFixedSeed(t, mode: pairedMode ? 'text' : null)) ||
          (pairedMode &&
              imageReason == null &&
              _controlFixedSeed(t, mode: 'image'));
      final staged = c.snapshotLabels[id],
          published = c.publishedSnapshotLabels[id];
      String live(String? mode) {
        final result = _controlAvailability(id, t, mode: mode, pin: false);
        if (result['can_generate'] == true) return l.lyUiReady;
        if (result['can_style'] == true) return l.lyUiStyle;
        return switch (result['blocked_reason']) {
          'server_changed' => l.lyUiChanged,
          'disconnected' => l.lyUiOffline,
          'generation_disabled' => l.lyUiNone,
          'budget_exhausted' => l.lyUiNoBudget,
          'reference_authorization_required' => l.lyDirectNeedRef,
          _ => l.lyUiBlocked,
        };
      }

      return ListView(
        key: PageStorageKey('ly-detail-$id'),
        padding: const EdgeInsets.all(12),
        children: [
          Text(t.name, style: UiText.sans(17, weight: FontWeight.w600)),
          SelectableText(
            id,
            style: UiText.sans(12, color: WorkbenchTokens.muted),
          ),
          if (c.active)
            Text(
              '${l.lyUiLive} · ${pairedMode ? "${_controlLabel('纯文', 'Text')} · ${live('text')} / ${_controlLabel('图文', 'Image')} · ${live('image')}" : live(null)}',
            ),
          if (direct)
            Text(
              !canUse
                  ? '${l.lyDirectIssue} · $reason'
                  : c.active
                  ? l.lyDirectReady
                  : l.lyDirectStaged,
            )
          else if (c.direct.containsKey(id))
            Text(l.lyUiChanged)
          else if (!canUse)
            Text(
              _controlLabel(
                '可直接授权信任的本地工作流',
                'You can grant a trusted local workflow directly.',
              ),
            ),
          const Divider(height: 22),
          Text(l.lyUiInputs, style: UiText.sans(14, weight: FontWeight.w600)),
          if (pairedMode)
            Text(
              '${_controlLabel('纯文', 'Text only')} · ${reason == null ? _controlLabel('能力可用：不读取参考图', 'Supported: no reference is used') : reason}',
              key: ValueKey('ly-mode-text-$id'),
            ),
          if (pairedMode || refs.isNotEmpty)
            Text(
              '${_controlLabel('图文', 'Text with image')} · ${imageReason != null
                  ? imageReason
                  : refsApplied
                  ? _controlLabel('参考图已授权并生效', 'Reference approved and applied')
                  : refsStaged
                  ? _controlLabel('参考图已选择，待开启会话或应用权限', 'Reference selected; start the session or apply permissions')
                  : _controlLabel('缺少已授权的参考图，请先选择图片', 'Missing approved reference; choose an image first')}',
              key: ValueKey('ly-mode-image-$id'),
            ),
          if (pairedMode && !direct)
            Text(
              _controlLabel(
                '模式开关只控制外部调用，不会改动当前生图模板；打开图文开关也不会自动授权图片。',
                'Mode permissions do not edit the generation template, and enabling image mode does not grant a reference automatically.',
              ),
              style: UiText.sans(12, color: WorkbenchTokens.muted),
            ),
          if (!pairedMode && !direct && reason != null) Text(reason),
          if (!direct)
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                grant(
                  'flow:${e.key}:generate',
                  l.lyControlGenerate,
                  supported: canUse,
                ),
                grant('flow:${e.key}:style', l.styleLoop, supported: canStyle),
              ],
            ),
          if (pairedMode && !direct)
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                grant(
                  'mode:$id:text',
                  _controlLabel('允许纯文', 'Allow text only'),
                  supported: reason == null,
                ),
                grant(
                  'mode:$id:image',
                  _controlLabel('允许图文', 'Allow text with image'),
                  supported: imageReason == null,
                ),
              ],
            ),
          if (canUse && !canStyle)
            Text(
              _controlLabel(
                '此流程的采样器未共用可固定种子，不支持风格迭代。',
                'Style iteration is unavailable because the samplers do not share a fixed seed.',
              ),
            ),
          if (canUse)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 10),
              title: Text(_controlLabel('配置快照', 'Configuration snapshot')),
              subtitle: Text(
                c.active
                    ? '${_controlLabel('已应用', 'Applied')}: ${published ?? _controlLabel('无', 'None')}'
                          '${staged != published ? '\n${_controlLabel('待应用', 'Pending')}: ${staged ?? _controlLabel('无', 'None')}' : ''}'
                    : (staged ??
                          _controlLabel(
                            '无：沿用工作流默认值',
                            'None: use workflow defaults',
                          )),
              ),
              trailing: OutlinedButton(
                key: ValueKey('ly-snapshot-$id'),
                onPressed: c.busy || c.fromScript
                    ? null
                    : () => _selectControlSnapshot(id, e.value),
                child: Text(_controlLabel('选择', 'Choose')),
              ),
            ),
          if (refs.isNotEmpty && imageReason == null)
            OutlinedButton.icon(
              key: ValueKey('ly-reference-$id'),
              icon: const Icon(Icons.image_outlined),
              onPressed: c.busy || c.fromScript
                  ? null
                  : () => _showControlReferencePicker(
                      id,
                      e.value,
                      mode: pairedMode ? 'image' : null,
                    ),
              label: Text(
                _controlLabel(
                  '授权此流程的参考图片',
                  'Grant reference images for this workflow',
                ),
              ),
            ),

          if (nodes.isNotEmpty) ...[
            const Divider(height: 22),
            Text(
              l.lyUiSampling,
              style: UiText.sans(14, weight: FontWeight.w600),
            ),
            for (final n in nodes.entries)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '#${n.key} · ${t.workflowJson[n.key]?["class_type"] ?? ""}',
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final f in n.value)
                          Tooltip(
                            message: f,
                            child: direct
                                ? Chip(label: Text(fieldName(f)))
                                : grant(
                                    'field:$id:${n.key}:$f',
                                    fieldName(f),
                                    supported: canUse,
                                  ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, size) {
        final wide = size.maxWidth >= 720;
        final list = Column(
          children: [
            TextFormField(
              key: const ValueKey('ly-flow-search'),
              initialValue: c.query,
              decoration: InputDecoration(
                hintText: l.lyUiSearch,
                prefixIcon: const Icon(Icons.search),
                suffixText: '${flows.length}',
                isDense: true,
              ),
              onChanged: (v) {
                c.query = v;
                c.refresh();
              },
            ),
            Expanded(
              child: ListView.builder(
                key: const PageStorageKey('ly-flow-list'),
                itemCount: flows.length,
                itemBuilder: (context, index) {
                  final e = flows[index], id = e.key, t = e.value;
                  final direct = _isDesktopGrant(t);
                  return Material(
                    key: PageStorageKey('ly-scope-flow-$id'),
                    color: Colors.transparent,
                    child: ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                      selected: selected?.key == id,
                      selectedTileColor: Theme.of(
                        context,
                      ).colorScheme.primary.withValues(alpha: 0.09),
                      onTap: () {
                        c.selectedFlow = id;
                        c.refresh();
                      },
                      title: Tooltip(
                        message: t.name,
                        child: Text(
                          t.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      subtitle: Text(
                        direct ? l.lyUiGrant : id,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: FilledButton.tonal(
                        key: ValueKey('ly-direct-$id'),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: c.busy || !direct && !_hasConnection
                            ? null
                            : () {
                                c.selectedFlow = id;
                                _grantDesktopWorkflow(id, t, !direct);
                              },
                        child: Text(direct ? l.lyDirectOff : l.lyDirectOn),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
        final body = selected == null
            ? Center(child: Text(l.lyUiEmpty))
            : detail(selected);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                l.lyDirectHint,
                style: UiText.sans(12, color: WorkbenchTokens.muted),
              ),
            ),
            Expanded(
              child: wide
                  ? Row(
                      children: [
                        SizedBox(
                          width: (size.maxWidth * .34).clamp(276.0, 380.0),
                          child: list,
                        ),
                        const VerticalDivider(width: 20),
                        Expanded(child: body),
                      ],
                    )
                  : Column(
                      children: [
                        Expanded(flex: 4, child: list),
                        const Divider(height: 1),
                        Expanded(flex: 6, child: body),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _controlPage(BuildContext context) {
    final c = _controlCenter;
    final l = context.l10n;
    final base = p.dirname(Platform.resolvedExecutable);
    final node = p.join(base, 'tools', 'nai-agent', 'node.exe');
    final script = p.join(base, 'tools', 'ly', 'ly.mjs');
    final present = File(node).existsSync() && File(script).existsSync();
    String quote(String s) => "'${s.replaceAll("'", "''")}'";
    String powershell() => [
      '. {',
      if (!c.fromScript) ...[
        r'$env:LY_TOKEN = [System.Net.NetworkCredential]::new("", (Read-Host LY_TOKEN -AsSecureString)).Password',
        '\$env:LY_PORT = "${c.port}"',
      ],
      'function Invoke-Ly { & ${quote(node)} ${quote(script)} @args }',
      'Invoke-Ly status',
      '}',
    ].join('\r\n');
    final codex = [
      '[mcp_servers.ly]',
      'command = ${jsonEncode(node)}',
      'args = ${jsonEncode([script, "mcp"])}',
      'env_vars = ["LY_TOKEN", "LY_PORT"]',
    ].join('\n');
    final generic = const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'ly': {
          'command': node,
          'args': [script, 'mcp'],
        },
      },
    });
    Future<void> copy(String value) async {
      final messenger = ScaffoldMessenger.of(context);
      String msg = l.common_copied;
      try {
        await Clipboard.setData(ClipboardData(text: value));
      } on Object {
        msg = l.lyControlCopyFailed;
      }
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text(msg)));
    }

    Widget button(String label, String Function() value) => OutlinedButton.icon(
      onPressed: () => unawaited(copy(value())),
      icon: const Icon(Icons.copy_outlined, size: 16),
      label: Text(label),
    );
    Widget section(String title, List<Widget> children) => WorkbenchCard(
      padding: const EdgeInsets.all(16),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: UiText.sans(15, weight: FontWeight.w600)),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
    String stamp(DateTime t) => t.toLocal().toString().substring(0, 19);
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final locked = c.active || c.busy;
        final remaining = _control?.remaining ?? 0;
        Widget option(String key, String label) => CheckboxListTile(
          key: ValueKey('ly-control-$key'),
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          subtitle:
              c.active &&
                  _control?.permissions?.contains(key) !=
                      c.permissions.contains(key)
              ? Text(
                  '${l.lyUiLive} · ${_control?.permissions?.contains(key) == true ? l.common_enabled : l.common_disabled}',
                )
              : null,
          dense: true,
          value: c.permissions.contains(key),
          onChanged:
              c.busy ||
                  c.fromScript ||
                  key == 'style' && !c.permissions.contains('generate') ||
                  const {'combinations', 'knowledge'}.contains(key) &&
                      !c.permissions.contains('loras') ||
                  const {'research', 'annotate'}.contains(key) &&
                      !c.permissions.contains('knowledge')
              ? null
              : (v) {
                  if (v == true) {
                    c.permissions.add(key);
                  } else {
                    c.permissions.remove(key);
                    if (key == 'generate') c.permissions.remove('style');
                    if (key == 'loras') {
                      c.permissions.removeAll({'combinations', 'knowledge'});
                    }
                    if (!c.permissions.contains('knowledge')) {
                      c.permissions.removeAll({'research', 'annotate'});
                    }
                  }
                  c.scopeDirty = true;
                  c.refresh();
                },
        );
        final server = _control;
        final state = server?.permissions?.contains('style') == true
            ? server!.styleStatus
            : null;
        final paused = state?['state'] == 'paused';
        final pending =
            c.active &&
            !c.fromScript &&
            server != null &&
            _pendingControlScope(server);
        final tabs = [
          l.lyUiOverview,
          l.lyUiFlows,
          l.lyUiResources,
          l.lyUiConnect,
          l.lyUiActivity,
        ];
        final mode = server?.permissions?.contains('generate') == false
            ? l.lyUiNone
            : state == null
            ? l.lyUiMode
            : l.lyUiStyle;
        final status = switch (state?['state']) {
          'paused' => l.lyUiPaused,
          'ready' => l.lyUiReady,
          'awaiting_review' => l.lyUiReview,
          'matched' => l.lyUiMatched,
          'plateau' => l.lyUiPlateau,
          'limit' => l.lyUiLimit,
          'failed' => l.lyUiFailed,
          'scope_changed' => l.lyUiScope,
          'finished' => l.lyUiDone,
          _ => l.lyUiIdle,
        };
        Widget page(List<Widget> children) => ListView(
          key: PageStorageKey('ly-panel-${c.tab}'),
          padding: const EdgeInsets.only(top: 12, bottom: 24),
          children: children,
        );
        Widget roundTile(dynamic r, {bool best = false}) => ListTile(
          selected: r['job'] == state?['best'],
          contentPadding: EdgeInsets.zero,
          leading: switch (server?.desktopThumbnail(r['job'] as String)) {
            final bytes? => Image.memory(
              base64Decode(bytes),
              width: 64,
              cacheWidth: 128,
              gaplessPlayback: true,
            ),
            _ => const Icon(Icons.hourglass_empty),
          },
          title: SelectableText(
            '${r["job"] == state?["best"] ? "★ " : ""}${r["score"] ?? "…"} / 100   ${r["note"] ?? ""}',
          ),
          subtitle: best
              ? Text(l.lyUiBest)
              : SelectableText(r['job'] as String),
        );
        Widget overview() => page([
          section(l.lyControlTitle, [
            if (!locked)
              TextFormField(
                key: const ValueKey('ly-control-port'),
                initialValue: c.port.toString(),
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(5),
                ],
                decoration: InputDecoration(labelText: l.lyControlPort),
                autovalidateMode: AutovalidateMode.onUserInteraction,
                validator: (v) =>
                    c.port < 1024 || c.port > 65535 ? '1024 – 65535' : null,
                onChanged: (v) {
                  c.port = int.tryParse(v) ?? 0;
                  c.refresh();
                },
              ),

            if (c.active)
              Text(
                '${l.lyUiLive} · $mode  /  ${l.lyScopeRevision} ${server?.scopeRevision}',
              ),
            const SizedBox(height: 8),
            Text(l.lyControlNotice),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (c.active && !c.busy && c.token != null)
                  button(l.lyControlCopyToken, () => c.token!),
                OutlinedButton.icon(
                  onPressed: _showAgentInstructions,
                  icon: const Icon(Icons.assignment_outlined),
                  label: Text(l.lyGuideTitle),
                ),
                OutlinedButton.icon(
                  onPressed: present
                      ? () => _showAgentCommands(node, script)
                      : null,
                  icon: const Icon(Icons.menu_book_outlined),
                  label: Text(l.lyCommandsTitle),
                ),
              ],
            ),

            const SizedBox(height: 10),
            Text(
              l.lyControlPrivate,
              style: UiText.sans(12, color: WorkbenchTokens.muted),
            ),
          ]),
          if (state != null && server != null) ...[
            const SizedBox(height: 12),
            section(
              '${l.styleLoop} · $status  ${(state['rounds'] as List).length}/${state['limit']}',
              [
                if (state['goal'] != null) Text(state['goal'] as String),
                for (final r in state['rounds'] as List)
                  if (r['job'] == state['best']) roundTile(r, best: true),
                if ((state['rounds'] as List).isNotEmpty)
                  ExpansionTile(
                    key: const PageStorageKey('ly-style-rounds'),
                    tilePadding: EdgeInsets.zero,
                    title: Text(
                      '${l.lyUiActivity} · ${(state["rounds"] as List).length}',
                    ),
                    children: [
                      for (final r in (state['rounds'] as List).reversed)
                        roundTile(r),
                    ],
                  ),
              ],
            ),
          ],
        ]);
        Widget resources() => page([
          section(l.lyControlScope, [
            Text(
              c.fromScript
                  ? l.lyControlScript
                  : !c.active
                  ? l.lyUiNext
                  : pending
                  ? l.lyUiDraft
                  : l.lyUiLive,
            ),
            if (!c.fromScript) ...[
              option('generate', l.lyControlGenerate),
              option('style', l.styleScope),
              if (c.permissions.contains('style'))
                Text(_hasConnection ? _catalog!.url : l.lyUiOffline),
              if (c.permissions.contains('generate'))
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${l.lyControlBudget}  ${c.budget}'),
                    SizedBox(
                      child: Slider(
                        value: c.budget.toDouble(),
                        min: 1,
                        max: 100,
                        divisions: 99,
                        label: c.budget.toString(),
                        onChanged: c.busy
                            ? null
                            : (v) {
                                c.budget = v.round();
                                c.scopeDirty = true;
                                c.refresh();
                              },
                      ),
                    ),
                  ],
                ),
            ],
            Text(
              l.lyControlPrivate,
              style: UiText.sans(12, color: WorkbenchTokens.muted),
            ),
          ]),
          if (!c.fromScript) ...[
            const SizedBox(height: 12),
            section(l.lyUiResources, [
              option('models', l.lyControlModels),
              option('workflows', l.lyControlFlows),
              option('loras', l.lyControlLoras),
              option('combinations', l.lyControlCombos),
              option('knowledge', l.kbRead),
              option('research', l.kbResearch),
              option('annotate', l.kbAnnotate),
            ]),
          ],
        ]);
        Widget connect() => page([
          section(l.lyDshTitle, [
            Text(c.dshPaired ? l.lyDshPaired : l.lyDshUnpaired),
            Text(l.lyDshSetup),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.link),
                  onPressed: c.pairBusy || c.fromScript || !present
                      ? null
                      : () => _setDshPair(!c.dshPaired),
                  label: Text(c.dshPaired ? l.lyForgetDsh : l.lyPairDsh),
                ),
                button(
                  l.lyDshCopy,
                  () => const JsonEncoder.withIndent('  ').convert({
                    'mcpServers': {
                      'ly': {
                        'command': node,
                        'args': [script, 'mcp', '--paired'],
                      },
                    },
                  }),
                ),
              ],
            ),
          ]),
          if (c.active && !c.busy) ...[
            const SizedBox(height: 14),
            section(l.lyControlConnect, [
              if (!present) Text(l.lyControlMissing),
              if (!c.fromScript) Text(l.lyControlGuide),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (present) button(l.lyControlCopyCli, powershell),
                  if (c.token != null)
                    button(l.lyControlCopyToken, () => c.token!),
                  if (present) ...[
                    button('${l.common_copy} Codex TOML', () => codex),
                    button('${l.common_copy} MCP JSON', () => generic),
                  ],
                ],
              ),
            ]),
          ],
          const SizedBox(height: 14),
        ]);
        Widget activity() => page([
          section(l.lyControlClients, [
            if (c.clients.keys.where((k) => k != 'UI').isEmpty)
              Text(l.lyControlEmpty),
            for (final e in c.clients.entries)
              if (e.key != 'UI') Text('${e.key}   ·   ${stamp(e.value)}'),
          ]),
          const SizedBox(height: 14),
          section(l.lyControlAudit, [
            if (c.events.isEmpty) Text(l.lyControlEmpty),
            for (final e in c.events)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  switch (e.outcome) {
                    'ok' || 'completed' => Icons.check_circle_outline,
                    'cancelled' => Icons.cancel_outlined,
                    _ => Icons.error_outline,
                  },
                  color: const {'ok', 'completed'}.contains(e.outcome)
                      ? WorkbenchTokens.success
                      : WorkbenchTokens.muted,
                ),
                title: Text(
                  '${e.client} · ${switch (e.action) {
                    'workflow_grant' => l.lyDirectOn,
                    'workflow_revoke' => l.lyDirectOff,
                    'start' => l.lyControlEnable,
                    'stop' => l.lyUiStop,
                    'scope' => l.lyApplyScope,
                    'generate' => l.lyUiMode,
                    'workflows' => l.lyControlFlows,
                    'style_step' => l.styleLoop,
                    _ => e.action,
                  }}',
                ),
                subtitle: SelectableText(
                  '${stamp(e.time)}  ·  ${switch (e.outcome) {
                    'ok' => l.common_success,
                    'completed' => l.wbCompleted,
                    'cancelled' => l.wbCancelled,
                    'failed' => l.modelRequest_statusFailed,
                    'paused' => l.lyUiPaused,
                    'scope_changed' => l.lyUiScope,
                    'disconnected' => l.lyUiOffline,
                    'generation_not_authorized_or_budget_exhausted' => l.lyUiBlocked,
                    _ => e.outcome,
                  }}',
                ),
                trailing: Tooltip(
                  message: '${e.action} · ${e.outcome}',
                  child: const Icon(Icons.info_outline, size: 16),
                ),
              ),
          ]),
        ]);
        return Padding(
          key: const PageStorageKey('ly-control-center'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (c.busy)
                    const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    Icon(
                      Icons.circle,
                      size: 10,
                      color: c.active
                          ? WorkbenchTokens.success
                          : WorkbenchTokens.muted,
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      [
                        '${c.active ? l.common_enabled : l.common_disabled} · 127.0.0.1:${c.port}',
                        if (c.active)
                          '${l.lyControlRemaining}  $remaining / ${server?.budget ?? 0} · ${state == null ? mode : status}',
                      ].join('\n'),
                      style: UiText.sans(13, weight: FontWeight.w600),
                    ),
                  ),
                  if (state != null &&
                      server != null &&
                      const [
                        'idle',
                        'paused',
                        'ready',
                        'awaiting_review',
                      ].contains(state['state']))
                    IconButton(
                      key: const ValueKey('ly-pause'),
                      tooltip: paused ? l.styleResume : l.stylePause,
                      icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                      onPressed: c.busy
                          ? null
                          : () {
                              server.pauseStyle(!paused);
                              c.refresh();
                            },
                    ),
                  if (!c.active)
                    FilledButton.icon(
                      key: const ValueKey('ly-control-start'),
                      onPressed: locked || c.port < 1024 || c.port > 65535
                          ? null
                          : () => _toggleExternal(true),
                      icon: const Icon(Icons.power_settings_new),
                      label: Text(l.lyControlEnable),
                    ),

                  if (c.active)
                    Tooltip(
                      message: l.lyControlStop,
                      child: FilledButton.icon(
                        key: const ValueKey('ly-control-stop'),
                        style: FilledButton.styleFrom(
                          backgroundColor: WorkbenchTokens.danger,
                        ),
                        onPressed: c.busy ? null : () => _toggleExternal(false),
                        icon: const Icon(Icons.stop_circle_outlined),
                        label: Text(l.lyUiStop),
                      ),
                    ),
                ],
              ),
              if (c.failed)
                Text(
                  l.lyControlFailed,
                  style: const TextStyle(color: WorkbenchTokens.danger),
                ),
              if (pending)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${l.lyUiDraft} · ${c.permissions.contains("generate") ? "${l.lyControlBudget} ${c.budget}" : l.lyUiNone}',
                      ),
                    ),
                    TextButton.icon(
                      onPressed: c.busy ? null : _applyControlScope,
                      icon: const Icon(Icons.check),
                      label: Text(l.lyApplyScope),
                    ),
                  ],
                ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 4,
                children: [
                  for (var i = 0; i < tabs.length; i++)
                    WorkbenchPanelTab(
                      key: i == 1
                          ? const PageStorageKey('ly-scope-flows')
                          : ValueKey('ly-tab-$i'),
                      label: tabs[i],
                      selected: c.tab == i,
                      onTap: () {
                        c.tab = i;
                        c.refresh();
                      },
                    ),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: switch (c.tab) {
                  1 =>
                    c.fromScript
                        ? page([Text(l.lyControlScript)])
                        : _controlFlowOptions(),
                  2 => resources(),
                  3 => connect(),
                  4 => activity(),
                  _ => overview(),
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
