part of 'comfyui_workbench.dart';

extension _ExternalControl on ComfyUIWorkbenchState {
  Future<void> _listenControl() async {
    final env = Platform.environment;
    final digest = env['LY_CONTROL_SHA256'];
    if (digest == null || digest.isEmpty) return;
    final center = _controlCenter;
    center.busy = true;
    center.fromScript = true;
    try {
      final server = WorkbenchControl(
        onActivity: center.record,
        digest: digest,
        budget: int.parse(env['LY_BUDGET'] ?? '0'),
        port: int.parse(env['LY_PORT'] ?? '18746'),
        query: _queryControl,
        prepare: _prepareControl,
      );
      _control = server;
      _pinControlFlows(server);
      center.port = await server.listen();
      center.active = true;
      center.budget = server.remaining;
    } on Object {
      _control = null;
      center.failed = true;
      center.fromScript = false;
    } finally {
      center.busy = false;
      if (mounted && !_shuttingDown) center.refresh();
    }
  }

  bool _authorizedResource(String key, String name) {
    if (!_controlCenter.fromScript) {
      return switch (key) {
        'LY_LORAS' => _control?.permissions?.contains('loras') == true,
        'LY_COMBOS' => _control?.permissions?.contains('combinations') == true,
        _ => false,
      };
    }
    final list = Platform.environment[key]?.split(';') ?? const <String>[];
    return list.contains('*') || list.contains(name);
  }

  Map<String, WorkflowTemplate> get _allControlFlows => {
    ComfyUITextToImage.template.id: ComfyUITextToImage.template,
    ComfyUITextToImage.animaTemplate.id: ComfyUITextToImage.animaTemplate,
    for (final item in _workflows)
      comfyUIWorkflowKey(item.template): item.template,
  };
  String _desktopKey(WorkflowTemplate t) =>
      isControlBuiltin(t) ? t.id : comfyUIWorkflowKey(t);

  bool _isDesktopGrant(WorkflowTemplate t) {
    if (_controlCenter.fromScript) return false;
    final grant = _controlCenter.direct[_desktopKey(t)];
    return grant != null &&
        grant.endpoint == _catalog?.url &&
        grant.digest == controlWorkflowDigest(t);
  }

  ControlError? _controlWorkflowIssue(WorkflowTemplate t, {String? mode}) {
    if (_isDesktopGrant(t)) {
      try {
        final plan = _controlExecutableTemplate(t, mode: mode);
        ComfyUITextToImage.referenceSlots(plan, plan.workflowJson);
        return null;
      } on ControlError catch (e) {
        return e;
      } on Object {
        return const ControlError('invalid_graph');
      }
    }
    return _currentControlAdaptation(t, mode: mode) != null
        ? null
        : controlWorkflowIssue(t, mode: mode);
  }

  String? _controlUnsupportedReason(WorkflowTemplate t, {String? mode}) =>
      _controlWorkflowIssue(t, mode: mode)?.code;
  WorkflowTemplate _controlExecutableTemplate(
    WorkflowTemplate t, {
    String? mode,
  }) => _isDesktopGrant(t)
      ? controlExecutableTemplate(t, mode: mode, desktop: true)
      : _currentControlAdaptation(t, mode: mode)?.graph ??
            controlExecutableTemplate(t, mode: mode);
  bool _controlFixedSeed(WorkflowTemplate t, {String? mode}) {
    if (_isDesktopGrant(t)) {
      try {
        return controlDesktopSeed(_controlExecutableTemplate(t, mode: mode));
      } on Object {
        return false;
      }
    }
    final adapted = _currentControlAdaptation(t, mode: mode);
    return adapted == null
        ? controlFixedSeed(t, mode: mode)
        : controlFixedSeed(adapted.graph);
  }

  Map<String, Set<String>> _controlSamplerFields(
    WorkflowTemplate t, {
    String? mode,
  }) {
    if (_isDesktopGrant(t)) {
      try {
        return controlSamplerFields(_controlExecutableTemplate(t, mode: mode));
      } on Object {
        return {};
      }
    }
    final adapted = _currentControlAdaptation(t, mode: mode);
    return adapted == null
        ? controlSamplerFields(t, mode: mode)
        : controlSamplerFields(adapted.graph);
  }

  void _pinControlFlows(WorkbenchControl server) {
    for (final e in _allControlFlows.entries) {
      server.pinWorkflow(e.key, controlWorkflowDigest(e.value));
    }
  }

  bool _controlFlowAllowed(
    String id,
    WorkflowTemplate t,
    bool style, {
    String? mode,
    bool pin = true,
  }) {
    if (_controlCenter.direct.containsKey(id) && !_isDesktopGrant(t)) {
      return false;
    }
    final selectedMode =
        mode ??
        (controlGptAstraProfile(t) ||
                !_isDesktopGrant(t) && _currentControlAdaptation(t) != null
            ? 'text'
            : null);
    if (_controlCenter.fromScript &&
        !isControlBuiltin(t) &&
        !_authorizedResource('LY_WORKFLOWS', id)) {
      return false;
    }
    if (_controlUnsupportedReason(t, mode: selectedMode) != null ||
        style && !_controlFixedSeed(t, mode: selectedMode)) {
      return false;
    }
    final server = _control;
    if (server == null ||
        !server.allowed('flow:$id:${style ? "style" : "generate"}') ||
        selectedMode != null && !server.allowed('mode:$id:$selectedMode')) {
      return false;
    }
    final hash = controlWorkflowDigest(t);
    final snapshot = server.snapshot(id);
    if (snapshot != null && snapshot.graphDigest != hash) return false;
    return pin
        ? server.pinWorkflow(id, hash)
        : server.matchesWorkflow(id, hash);
  }

  ControlMap _builtinControlDefaults(WorkflowTemplate t) {
    final n = ComfyUITextToImageParameters(positive: '', seed: 0);
    final values = n.toJson();
    return {
      for (final id in const [
        'width',
        'height',
        'steps',
        'cfg',
        'sampler',
        'scheduler',
      ])
        if (t.parameterSlots.any((s) => s.id == id)) id: values[id],
      'seed_policy': 'random_unless_set',
      'loras': const [],
    };
  }

  List<WorkflowSlot> _safeControlSlots(WorkflowTemplate t) {
    try {
      return _controlExecutableTemplate(t).parameterSlots;
    } on Object {
      return t.parameterSlots;
    }
  }

  List<WorkflowSlot> _controlReferenceSlots(
    WorkflowTemplate t, {
    String? mode,
  }) {
    try {
      final plan = _controlExecutableTemplate(t, mode: mode);
      return ComfyUITextToImage.referenceSlots(plan, plan.workflowJson);
    } on Object {
      return const [];
    }
  }

  bool _controlReferencesReady(String id, WorkflowTemplate t, {String? mode}) {
    final slots = _controlReferenceSlots(t, mode: mode);
    if (slots.isEmpty) return true;
    final hash = controlWorkflowDigest(t);
    final endpoint = _catalog?.url;
    return _hasConnection &&
        slots.every((slot) {
          final grant = _controlCenter.references[id]?[slot.id];
          return grant != null &&
              grant.workflowDigest == hash &&
              grant.serverUrl == endpoint &&
              _control?.allowed('ref:$id:${slot.id}:${grant.id}') == true;
        });
  }

  List<ControlMap> _describeControlReferences(
    String id,
    WorkflowTemplate t, {
    String? mode,
  }) => [
    for (final slot in _controlReferenceSlots(t, mode: mode))
      {
        'slot': slot.id,
        'required': true,
        if (_controlCenter.references[id]?[slot.id] case final grant?
            when grant.workflowDigest == controlWorkflowDigest(t) &&
                _hasConnection &&
                grant.serverUrl == _catalog?.url &&
                _control?.permissions?.contains('generate') == true &&
                (_controlFlowAllowed(id, t, false, mode: mode) ||
                    _controlFlowAllowed(id, t, true, mode: mode)) &&
                _control?.allowed('ref:$id:${slot.id}:${grant.id}') == true)
          'id': grant.id,
      },
  ];

  ControlMap _controlIssueDetails(WorkflowTemplate t, ControlError issue) {
    final node = issue.node;
    final type = node == null ? null : t.workflowJson[node]?['class_type'];
    return {
      'unsupported_reason': issue.code,
      if (node != null) 'blocked_node': node,
      if (type is String && RegExp(r'^[A-Za-z0-9_ ()-]{1,80}$').hasMatch(type))
        'blocked_node_type': type,
    };
  }

  ControlMap _controlAvailability(
    String id,
    WorkflowTemplate t, {
    String? mode,
    bool pin = true,
  }) {
    final issue = _controlWorkflowIssue(t, mode: mode);
    final server = _control;
    final style = server?.permissions?.contains('style') == true;
    final generate =
        server?.permissions?.contains('generate') ?? _controlCenter.fromScript;
    final reason = issue != null
        ? issue.code
        : !_hasConnection
        ? 'disconnected'
        : style && _controlCenter.styleEndpoint != _catalog?.url
        ? 'server_changed'
        : !generate
        ? 'generation_disabled'
        : !_controlFlowAllowed(id, t, style, mode: mode, pin: pin)
        ? 'workflow_mode_not_authorized'
        : !_controlReferencesReady(id, t, mode: mode)
        ? 'reference_authorization_required'
        : (server?.remaining ?? 0) <= 0
        ? 'budget_exhausted'
        : null;
    return {
      'can_generate': !style && reason == null,
      'can_style': style && reason == null,
      if (issue != null)
        ..._controlIssueDetails(t, issue)
      else if (reason != null)
        'blocked_reason': reason,
    };
  }

  ControlMap _describeControlMode(String id, WorkflowTemplate t, String mode) {
    return {
      'mode': mode,
      ..._controlAvailability(id, t, mode: mode),
      if (!_isDesktopGrant(t) &&
          _currentControlAdaptation(t, mode: mode) != null)
        'adaptation_state': 'published_and_verified',
      'reference_slots': _describeControlReferences(id, t, mode: mode),
    };
  }

  Map<String, WorkflowTemplate> get _controlFlows => {
    for (final e in _allControlFlows.entries)
      if (!_controlCenter.fromScript ||
          isControlBuiltin(e.value) ||
          _authorizedResource('LY_WORKFLOWS', e.key))
        e.key: e.value,
  };
  List<String> get _controlLoras => [
    for (final name in _catalog?.loras ?? const <String>[])
      if (_authorizedResource('LY_LORAS', name)) name,
  ];

  Future<ControlMap> _queryControl(String action, ControlMap args) async {
    requireControl(mounted && !_shuttingDown, 'closed');
    final catalog = _catalog;
    switch (action) {
      case 'status':
        return {
          'connected': _hasConnection,
          'busy': _active,
          'pending': _generationQueue.length,
          'images': false,
          'style_previews': _control?.permissions?.contains('style') == true,
          'history': false,
          'single_pass':
              true, // one submitted graph, possibly multiple samplers
          'node_sampling': true,
        };
      case 'workflows':
        final flows = _controlFlows;
        requireControl(
          args['id'] == null || flows.containsKey(args['id']),
          'unknown_workflow',
        );
        try {
          await _refreshApprovedControlAdaptations([
            for (final e in flows.entries)
              if ((args['id'] == null || args['id'] == e.key) &&
                  !_isDesktopGrant(e.value))
                e.value,
          ]);
        } on Object {
          _validatedAdaptations.clear();
        }
        return {
          'workflows': [
            for (final e in flows.entries)
              if (args['id'] == null || args['id'] == e.key)
                {
                  'id': e.key,
                  'name': e.value.name,
                  'source': isControlBuiltin(e.value) ? 'builtin' : 'imported',
                  'version': e.value.version,
                  if (_isDesktopGrant(e.value)) 'desktop_grant': true,
                  if (args['id'] != null && isControlBuiltin(e.value))
                    'builtin_defaults': _builtinControlDefaults(e.value),
                  'default_source': _control?.snapshot(e.key) != null
                      ? 'approved_snapshot'
                      : isControlBuiltin(e.value)
                      ? 'builtin'
                      : 'template',
                  ..._controlAvailability(e.key, e.value),
                  'sampler_nodes': [
                    for (final n in _controlSamplerFields(e.value).entries)
                      {
                        'node': n.key,
                        'fields': [
                          for (final f in n.value)
                            if (_control?.allowed(
                                  'field:${e.key}:${n.key}:$f',
                                ) ==
                                true)
                              f,
                        ],
                      },
                  ],
                  'slots': [for (final s in _safeControlSlots(e.value)) s.id],
                  if (_control?.snapshot(e.key) case final grant?
                      when !_isDesktopGrant(e.value))
                    'overridable_fields': grant.fields.toList()..sort(),
                  'requires_input': _controlReferenceSlots(e.value).isNotEmpty,
                  'has_snapshot': _control?.snapshot(e.key) != null,
                  'reference_slots': _describeControlReferences(e.key, e.value),
                  if (_hasControlModes(e.value)) ...{
                    if (controlGptAstraProfile(e.value) ||
                        _currentControlAdaptation(e.value) != null)
                      'default_workflow_mode': 'text',
                    'workflow_modes': [
                      for (final m in const ['text', 'image'])
                        if (controlGptAstraProfile(e.value) ||
                            _currentControlAdaptation(e.value, mode: m) != null)
                          _describeControlMode(e.key, e.value, m),
                    ],
                  },
                  'lora_modes': const ['append', 'replace', 'disable_embedded'],
                  'lora_nodes': [
                    for (final t in comfyUIWorkflowLoraTargets(
                      e.value.workflowJson,
                    ))
                      t.node,
                  ],
                },
          ],
        };
      case 'combinations':
        if (_controlCenter.fromScript &&
            (Platform.environment['LY_COMBOS'] ?? '').isEmpty) {
          return {'combinations': []};
        }
        final combos = await widget.store.loadLoraCombos();
        final allowed = _controlLoras.toSet();
        return {
          'combinations': [
            for (final c in combos)
              if (_authorizedResource('LY_COMBOS', c.id) &&
                  c.activeLoras.every((l) => allowed.contains(l.name)))
                {
                  'id': c.id,
                  'name': c.name,
                  'loras': [
                    for (final l in c.activeLoras)
                      {
                        'name': l.name,
                        'model': l.modelStrength,
                        'clip': l.clipStrength,
                      },
                  ],
                },
          ],
        };
    }
    if (!_hasConnection || catalog == null) {
      throw const ControlError('disconnected');
    }
    if (const {'knowledge', 'research', 'annotate'}.contains(action)) {
      final name = args['name'] as String;
      requireControl(_controlLoras.contains(name), 'unknown_lora');
      final server = _control;
      final revision = server?.scopeRevision;
      bool authorized() =>
          mounted &&
          !_shuttingDown &&
          server != null &&
          identical(_control, server) &&
          server.scopeRevision == revision &&
          server.canResearch(action) &&
          _controlLoras.contains(name) &&
          identical(_catalog, catalog);
      final hash = _knowledgeHash(name);
      try {
        if (action == 'research') {
          await _knowledge.research(
            name,
            hash,
            external: true,
            authorized: authorized,
          );
        } else if (action == 'annotate') {
          await _knowledge.addAnalysis(
            name,
            hash,
            args['summary'] as String,
            authorized: authorized,
          );
        }
        if (mounted &&
            !_shuttingDown &&
            (action == 'research' || action == 'annotate')) {
          _knowledgeRevision.value++;
        }
        requireControl(authorized(), 'revoked');
        return await _knowledge.shared(name, hash);
      } on KnowledgeError catch (e) {
        throw ControlError(e.code);
      }
    }
    if (action == 'models') {
      return {
        'checkpoints': catalog.checkpoints,
        'diffusion_models': catalog.diffusionModels,
        'text_encoders': catalog.textEncoders,
        'vaes': catalog.vaes,
        'samplers': catalog.samplers,
        'schedulers': catalog.schedulers,
      };
    }
    final terms = (args['query'] as String? ?? '').toLowerCase().split(
      RegExp(r'\s+'),
    );
    final names = _controlLoras;
    final index =
        _control?.permissions?.contains('knowledge') == true &&
            terms.first.isNotEmpty
        ? await _knowledge.searchIndex(names, _knowledgeHash, external: true)
        : const <String, String>{};
    final items = names
        .where(
          (n) =>
              terms.every(
                (term) =>
                    n.toLowerCase().contains(term) ||
                    (index[n]?.contains(term) ?? false),
              ) &&
              (args['name'] == null || args['name'] == n),
        )
        .toList();
    requireControl(args['name'] == null || items.isNotEmpty, 'unknown_lora');
    final offset = args['offset'] as int? ?? 0;
    return {
      'total': items.length,
      'loras': items
          .skip(offset)
          .take(100)
          .map((n) => {'name': n, 'sha256': _loraFingerprints.hashFor(n)})
          .toList(),
    };
  }

  FutureOr<ControlPlan> _prepareControl(ControlMap args) {
    final id = args['workflow'] ?? ComfyUITextToImage.template.id;
    final original = _controlFlows[id];
    final mode = args['workflow_mode'] ?? 'text';
    if (original == null ||
        _isDesktopGrant(original) ||
        isControlBuiltin(original) ||
        controlGptAstraProfile(original) ||
        !const {'text', 'image'}.contains(mode) ||
        controlWorkflowIssue(original, mode: mode == 'text' ? null : 'image') ==
            null) {
      return _prepareControlNative(args);
    }
    return _preparePublishedControl(args, original, mode as String);
  }

  Future<ControlPlan> _preparePublishedControl(
    ControlMap args,
    WorkflowTemplate original,
    String mode,
  ) async {
    final server = _control;
    final endpoint = _catalog?.url;
    final id = comfyUIWorkflowKey(original);
    final style = server?.permissions?.contains('style') == true;
    requireControl(
      server != null &&
          server.allowed('flow:$id:${style ? "style" : "generate"}') &&
          server.allowed('mode:$id:$mode'),
      'workflow_mode_not_authorized',
    );
    final saved = await _readAdaptationApprovals();
    if (!saved.containsKey(_adaptationKey(original, mode))) {
      _validatedAdaptations.remove(_adaptationKey(original, mode));
      return _prepareControlNative(args);
    }
    final verified = await _recheckControlAdaptation(original, mode, saved);
    requireControl(
      verified != null &&
          identical(_control, server) &&
          endpoint == _catalog?.url &&
          _hasConnection,
      'adaptation_stale',
    );
    return _prepareControlNative(args, published: verified);
  }

  ControlPlan _prepareControlNative(
    ControlMap args, {
    _PublishedControlAdaptation? published,
  }) {
    final c = _catalog;
    if (c == null || !mounted || _shuttingDown || !_hasConnection) {
      throw const ControlError('disconnected');
    }
    requireControl(!_active && _generationQueue.isEmpty, 'busy');
    final id = args['workflow'] ?? ComfyUITextToImage.template.id;
    final original = _controlFlows[id];
    if (original == null) throw const ControlError('unknown_workflow');
    final desktop = _isDesktopGrant(original);
    final profile = controlGptAstraProfile(original);
    final requestedMode = args['workflow_mode'];
    if (args.containsKey('workflow_mode')) {
      requireControl(
        const {'text', 'image'}.contains(requestedMode),
        'invalid_workflow_mode',
      );
      requireControl(
        profile || published != null,
        'workflow_mode_not_supported',
      );
    }
    final workflowMode =
        published?.declaration.mode ??
        (profile ? (requestedMode as String? ?? 'text') : null);
    if (_controlWorkflowIssue(original, mode: workflowMode) case final issue?)
      throw issue;
    var t = _controlExecutableTemplate(original, mode: workflowMode);
    final custom = !isControlBuiltin(t);
    final visual = _control?.permissions?.contains('style') == true;
    if (visual) {
      requireControl(
        _controlFixedSeed(original, mode: workflowMode),
        'workflow_seed_not_shared',
      );
      requireControl(_controlCenter.styleEndpoint == c.url, 'server_changed');
    }
    if (workflowMode != null) {
      requireControl(
        _control?.allowed('mode:$id:$workflowMode') == true,
        'workflow_mode_not_authorized',
      );
    }
    requireControl(
      _controlFlowAllowed(id as String, original, visual, mode: workflowMode),
      'workflow_not_authorized',
    );
    final server = _control!;
    final requiredKeys = <String>{
      if (workflowMode != null) 'mode:$id:$workflowMode',
    };
    final snapshot = server.snapshot(id);
    if (snapshot != null && !desktop) {
      for (final key in args.keys) {
        requireControl(
          const {
                'request_id',
                'workflow',
                'prompt',
                'negative',
                'reference_ids',
                'workflow_mode',
              }.contains(key) ||
              visual && key == 'seed' ||
              snapshot.fields.contains(key),
          'field_not_authorized',
        );
      }
    }
    final grantIds = args['reference_ids'] ?? const <String, String>{};
    requireControl(
      grantIds is Map && grantIds.length <= 8,
      'invalid_reference_ids',
    );
    final activeReferences = ComfyUITextToImage.referenceSlots(
      t,
      t.workflowJson,
    );
    final uploads = <String, ComfyUIReferenceUpload>{};
    final digest = controlWorkflowDigest(original);
    final references = Map.of(
      _controlCenter.references[id] ?? const <String, _ControlReferenceGrant>{},
    );
    requireControl(
      (grantIds as Map).keys.every(
        (k) => activeReferences.any((s) => s.id == k),
      ),
      'unknown_reference_slot',
    );
    for (final slot in activeReferences) {
      final grant = references[slot.id];
      if (grant == null ||
          grant.workflowDigest != digest ||
          grant.serverUrl != c.url ||
          grant.id != grantIds[slot.id]) {
        throw ControlError(
          'reference_authorization_required',
          node: slot.nodeId,
        );
      }
      final key = 'ref:$id:${slot.id}:${grant.id}';
      requireControl(server.allowed(key), 'reference_authorization_required');
      requiredKeys.add(key);
      uploads[slot.id] = grant.upload;
    }
    final nodeFields = _controlSamplerFields(original, mode: workflowMode);
    bool fieldAllowed(String node, String field) {
      final key = 'field:$id:$node:$field';
      requiredKeys.add(key);
      return server.allowed(key);
    }

    final requestedOverrides = controlOverrides(
      t,
      args['sampler_overrides'],
      args,
      allowed: fieldAllowed,
      samplers: c.samplers,
      schedulers: c.schedulers,
    );
    if (visual) {
      requireControl(
        requestedOverrides.values.every(
          (v) => !v.containsKey('seed') || v['seed'] == args['seed'],
        ),
        'seed_locked',
      );
    }
    // Only explicitly supplied fields consume sampler write permissions. Omitted
    // values come from the approved local template, not a client's defaults.
    final inheritedSlots = snapshot?.slots ?? const <String, Object?>{};
    final effective = {
      for (final k in const [
        'width',
        'height',
        'seed',
        'steps',
        'cfg',
        'sampler',
        'scheduler',
        'checkpoint',
        'diffusion_model',
        'text_encoder',
        'vae',
      ])
        if (snapshot?.slots.containsKey(k) == true) k: inheritedSlots[k],
      ...args,
    };
    final overrides = {
      for (final e
          in (snapshot?.nodes ?? const <String, Map<String, Object?>>{})
              .entries)
        e.key: {...e.value},
    };
    // A top-level caller override supersedes the inherited value for that node.
    for (final field in t.parameterSlots) {
      if (args.containsKey(field.id)) overrides[field.nodeId]?.remove(field.id);
    }
    for (final e in requestedOverrides.entries) {
      (overrides[e.key] ??= <String, Object?>{}).addAll(e.value);
    }
    overrides.removeWhere((_, v) => v.isEmpty);
    final validatedOverrides = controlOverrides(
      t,
      overrides,
      {},
      allowed: (node, field) => true,
      samplers: c.samplers,
      schedulers: c.schedulers,
    );

    for (final slot in t.parameterSlots) {
      if (nodeFields[slot.nodeId]?.contains(slot.id) != true) continue;
      if (args.containsKey(slot.id)) {
        requireControl(
          fieldAllowed(slot.nodeId, slot.id),
          'sampler_field_not_authorized',
        );
      }
      final v = overrides[slot.nodeId]?[slot.id];
      if (v != null) effective[slot.id] = v;
    }
    Object? preset(String key) {
      final slot = t.parameterSlots.where((s) => s.id == key).firstOrNull;
      if (slot == null) return null;
      return controlSlotDefault(t, slot);
    }

    final slots = t.parameterSlots.map((s) => s.id).toSet();
    const fields = {
      'positive',
      'negative',
      'width',
      'height',
      'steps',
      'seed',
      'cfg',
      'sampler',
      'scheduler',
      'checkpoint',
      'diffusion_model',
      'text_encoder',
      'vae',
    };
    requireControl(
      desktop ||
          slots.containsAll({'positive', 'seed', 'steps'}) &&
              fields.containsAll(slots),
      'unsupported_workflow',
    );
    requireControl(
      args.keys.every(
        (k) =>
            const {
              'prompt',
              'request_id',
              'workflow',
              'loras',
              'sampler_overrides',
              'role_prompts',
              'lora_mode',
              'reference_ids',
              'workflow_mode',
            }.contains(k) ||
            k != 'positive' && fields.contains(k) && slots.contains(k),
      ),
      'unsupported_setting',
    );
    String? choice(String key, List<String> available, [String? fallback]) {
      if (!slots.contains(key)) return null;
      final value = effective[key] ?? (custom ? preset(key) : null) ?? fallback;
      requireControl(
        value is String && available.contains(value),
        'invalid_$key',
      );
      return value as String;
    }

    int integer(String key, int defaultValue, int low, int high) {
      final v =
          effective[key] ??
          (custom && (desktop || key != 'seed') ? preset(key) : null) ??
          defaultValue;
      requireControl(v is int && v >= low && v <= high, 'invalid_$key');
      return v as int;
    }

    final prompt =
        args['prompt'] as String? ??
        (desktop && custom ? preset('positive') as String? : null) ??
        '';
    final roleValues = args['role_prompts'] as Map? ?? const {};
    requireControl(
      roleValues.isEmpty ||
          desktop &&
              roleValues.keys.every(
                (key) => t.parameterSlots.any(
                  (s) => s.id == key && comfyUIRoleSlot(s),
                ),
              ) &&
              roleValues.values.every((v) => v is String && v.length <= 16000),
      'invalid_role_prompts',
    );
    final negative =
        args['negative'] as String? ??
        (desktop && custom ? preset('negative') as String? : null) ??
        '';
    requireControl(
      (prompt.trim().isNotEmpty ||
              desktop && custom && !args.containsKey('prompt')) &&
          ((args['prompt'] as String?)?.length ?? 0) +
                  ((args['negative'] as String?)?.length ?? 0) <=
              16000,
      'invalid_prompt',
    );
    final cfg =
        (effective['cfg'] ?? (custom ? preset('cfg') : null) ?? 7) as num;
    requireControl(cfg >= 0 && cfg <= 30, 'invalid_cfg');
    final raw = args['loras'] as List? ?? const [];
    final mode = args['lora_mode'] ?? 'append';
    requireControl(
      const {'append', 'replace', 'disable_embedded'}.contains(mode),
      'invalid_lora_mode',
    );
    requireControl(
      mode != 'disable_embedded' || raw.isEmpty,
      'conflicting_lora_mode',
    );
    requireControl(raw.length <= 12, 'too_many_loras');
    final names = _controlLoras.toSet();
    final allNames = c.loras;
    if (desktop && mode != 'append')
      requireControl(
        _control?.permissions?.contains('loras') == true,
        'permission_denied',
      );
    final inheritedLoras = mode != 'replace'
        ? (snapshot?.loras ?? const <Map<String, Object?>>[])
              .map((x) => ComfyUILora.fromJson(Map<String, dynamic>.from(x)))
              .toList()
        : const <ComfyUILora>[];
    List<ComfyUIWorkflowLoraEdit> edits = const [];
    if (custom) {
      // All changes are on the request's private cloned graph.
      final normalized = controlNormalizeEmbedded(
        t,
        allNames,
        ComfyUIWorkflowLoraEdit.readList(snapshot?.loraEdits),
      );
      t = normalized.template;
      edits = controlEmbeddedLoraEdits(t, mode as String, normalized.edits);
    }
    final originalEmbedded = custom
        ? comfyUIWorkflowLoraGroups(t.workflowJson)
        : const <ComfyUIWorkflowLoraGroup>[];

    final targets = custom
        ? comfyUIWorkflowLoraTargets(t.workflowJson)
        : const [];
    final seen = <(String, String?)>{};
    final loras = <ComfyUILora>[];
    for (final l in inheritedLoras) {
      if (!l.active) continue;
      requireControl(
        names.contains(l.name) &&
            validComfyUIWorkflowLoraWeight(l.modelStrength) &&
            validComfyUIWorkflowLoraWeight(l.clipStrength),
        'snapshot_lora_not_authorized',
      );
      final target = targets.where((x) => x.node == l.workflowNode).firstOrNull;
      requireControl(
        custom ? target != null : l.workflowNode == null,
        'invalid_lora_node',
      );
      requireControl(
        seen.add((comfyUIWorkflowLoraIdentity(l.name), l.workflowNode)),
        'duplicate_lora',
      );
      loras.add(
        target?.modelOnly == true
            ? ComfyUILora(
                name: l.name,
                workflowNode: l.workflowNode,
                modelStrength: l.modelStrength,
                clipStrength: l.modelStrength,
                sha256: l.sha256,
              )
            : l,
      );
    }
    for (final entry in raw) {
      final l = entry as ControlMap;
      final name = l['name'] as String;
      final node = l['node'] as String?;
      final model = (l['model'] as num? ?? 1).toDouble();
      final clip = (l['clip'] as num? ?? model).toDouble();
      requireControl(
        l.keys.every(const {'name', 'node', 'model', 'clip'}.contains) &&
            names.contains(name) &&
            seen.add((comfyUIWorkflowLoraIdentity(name), node)) &&
            model.abs() <= 3 &&
            clip.abs() <= 3,
        'invalid_lora',
      );
      requireControl(
        custom
            ? targets.any(
                (v) => v.node == node && (!v.modelOnly || clip == model),
              )
            : node == null,
        'invalid_lora_node',
      );
      loras.add(
        ComfyUILora(
          name: name,
          workflowNode: node,
          modelStrength: model,
          clipStrength: clip,
        ),
      );
    }
    final params = ComfyUITextToImageParameters(
      importedWorkflow: custom ? t : null,
      samplerOverrides: custom ? validatedOverrides : const {},
      workflowLoraEdits: edits,
      positive: prompt,
      negative: negative,
      roles: [
        for (final r in roleValues.entries)
          ComfyUIPromptRole(
            id: r.key,
            name: r.key,
            text: r.value,
            slotId: r.key,
          ),
      ],
      loras: loras,
      checkpoint: choice('checkpoint', c.checkpoints),
      anima: slots.contains('diffusion_model')
          ? ComfyUIAnimaModels(
              diffusionModel: choice('diffusion_model', c.diffusionModels)!,
              textEncoder: choice('text_encoder', c.textEncoders)!,
              vae: choice('vae', c.vaes)!,
            )
          : null,
      seed: integer(
        'seed',
        Random.secure().nextInt(1 << 31),
        0,
        9007199254740991,
      ),
      width: integer('width', 1024, 64, 2048),
      height: integer('height', 1024, 64, 2048),
      steps: integer('steps', 20, 1, 80),
      cfg: cfg.toDouble(),
      sampler: choice('sampler', c.samplers, 'euler') ?? 'euler',
      scheduler: choice('scheduler', c.schedulers, 'normal') ?? 'normal',
    );
    final graph = ComfyUITextToImage.build(params);
    validateControlWindows(
      t,
      graph,
      width: params.width,
      height: params.height,
    );
    var usesLoras = loras.isNotEmpty || desktop && mode != 'append';
    final applied = <ControlMap>[];
    final embedded = <ControlMap>[], disabled = <ControlMap>[];
    final activeEntries = <(String, String)>{};
    final embeddedGroups = {
      for (final group in comfyUIWorkflowLoraGroups(graph)) group.node: group,
    };
    for (final e in graph.entries) {
      final node = e.value as Map;
      final nativeRows = embeddedGroups[e.key]?.entries
          .where((l) => l.active)
          .toList();
      for (final (position, lora) in extractComfyUINodeLoras(node).indexed) {
        final index = nativeRows != null && nativeRows.length > position
            ? nativeRows[position].key.index
            : position;
        // Fixed embedded weights can run as part of a trusted local
        // template, without exposing the user's library or allowing additions.
        if (desktop && names.isEmpty && mode == 'append' && loras.isEmpty)
          continue;
        usesLoras = true;
        final name = controlCanonicalLora(lora.name, allNames);
        if (name == null)
          throw ControlError(
            'embedded_lora_unresolved_or_ambiguous',
            node: e.key,
            index: index,
          );
        if (!names.contains(name))
          throw ControlError(
            'embedded_lora_not_authorized',
            node: e.key,
            index: index,
          );
        final key = comfyUIWorkflowLoraIdentity(name);
        requireControl(activeEntries.add((e.key, key)), 'duplicate_lora');
        final row = <String, dynamic>{
          'node': e.key,
          'name': name,
          'model': lora.modelStrength,
          'clip': lora.clipStrength,
        };
        if (loras.any(
          (l) =>
              l.name == name &&
              (l.workflowNode == e.key ||
                  !custom ||
                  node['class_type'] == 'LoraLoaderModelOnly' &&
                      !t.workflowJson.containsKey(e.key)),
        )) {
          applied.add(row);
        } else {
          embedded.add(row);
        }
      }
    }
    if (custom && (!desktop || names.isNotEmpty)) {
      for (final group in originalEmbedded) {
        for (final entry in group.entries.where((l) => l.active)) {
          final name = controlCanonicalLora(entry.key.name, allNames);
          final key = name == null ? '' : comfyUIWorkflowLoraIdentity(name);
          // Explicit removal is visible even when a replacement reuses the
          // same identity, but never disclose unauthorized names.
          if (mode != 'append' || !activeEntries.contains((group.node, key))) {
            disabled.add({
              'node': group.node,
              'index': entry.key.index,
              if (names.contains(name)) 'name': name,
            });
          }
        }
      }
    }
    final settings = params.toJson()..remove('workflow_snapshot');
    if (desktop && !args.containsKey('negative')) settings.remove('negative');
    if (desktop && !args.containsKey('prompt')) settings.remove('positive');
    return (
      settings: {
        'workflow': id,
        '_style': visual,
        '_uses_loras': usesLoras,
        if (snapshot != null) '_snapshot': snapshot.revision,
        'lora_mode': mode,
        if (workflowMode != null) 'workflow_mode': workflowMode,
        if (published != null) 'adaptation_state': 'published_and_verified',
        'lora_effects': {
          'embedded': embedded,
          'applied': applied,
          'disabled': disabled,
        },
        '_required_keys': requiredKeys.toList(),
        if (overrides.isNotEmpty) 'sampler_overrides': overrides,
        for (final k in slots)
          if (settings.containsKey(k)) k: settings[k],
        'loras': settings['loras'],
      },
      start: () {
        requireControl(
          identical(_control, server) &&
              identical(_catalog, c) &&
              _hasConnection &&
              _controlFlowAllowed(id, original, visual, mode: workflowMode) &&
              snapshot?.revision == server.snapshot(id)?.revision &&
              activeReferences.every(
                (s) =>
                    _controlCenter.references[id]?[s.id]?.id == grantIds[s.id],
              ) &&
              requiredKeys.every(server.allowed),
          'scope_changed',
        );
        final done = Completer<BotJobResult>();
        ComfyUIGenerationTask? task;
        Future<String?>? pending;
        String? thumbnail;
        final request = _QueuedGenerationRequest(
          id: _nextQueueSeq++,
          label: _describeQueuedRequest(params, null),
          summary: prompt,
          params: params,
          presetId: null,
          presetVersion: null,
          botCompleter: done,
          referenceUploads: uploads,
          onStarted: (started) {
            task = started;
            if (visual)
              started.onFreshOutput = (bytes) {
                pending = stylePreview(bytes);
              };
          },
        );
        _submitNativeGeneration(request);
        return (
          preview: () => thumbnail,
          done: done.future.then<int?>((r) async {
            if (r.error != null || r.images.isEmpty) {
              final record = task == null ? null : await task!.done;
              if (record == null ||
                  !record.accepted &&
                      (record.status == ComfyUIGenerationStatus.failed ||
                          record.status == ComfyUIGenerationStatus.cancelled &&
                              record.detail == 'Stopped before submission.')) {
                throw ControlPreflightFailure(
                  cancelled:
                      record?.status == ComfyUIGenerationStatus.cancelled,
                );
              }
              return null;
            }
            if (visual) {
              thumbnail = await pending;
              final record = await task!.done;
              if (mounted && !_shuttingDown) {
                _updateComparison(() => _experiment[record.taskId] = record);
              }
            }
            return r.durationMs ?? 0;
          }),
          cancel: () => _cancelNativeGeneration(request),
        );
      },
    );
  }
}
