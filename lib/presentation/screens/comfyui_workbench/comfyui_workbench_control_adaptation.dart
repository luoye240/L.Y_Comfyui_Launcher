part of 'comfyui_workbench.dart';

typedef _PublishedControlAdaptation = ({
  ControlAdaptationDeclaration declaration,
  WorkflowTemplate graph,
  String endpoint,
});

extension _WorkbenchControlAdaptation on ComfyUIWorkbenchState {
  File get _externalAdaptationFile => File(
    p.join(widget.store.directory.path, 'external-workflow-approvals-v1.json'),
  );

  String _adaptationKey(WorkflowTemplate t, String mode) =>
      '${comfyUIWorkflowKey(t)}:$mode';

  Future<Map<String, ControlAdaptationDeclaration>>
  _readAdaptationApprovals() async {
    final f = _externalAdaptationFile;
    final type = await FileSystemEntity.type(f.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return {};
    if (type != FileSystemEntityType.file || await f.length() > 1024 * 1024) {
      throw const ControlError('adaptation_store_invalid');
    }
    final raw = jsonDecode(await f.readAsString());
    if (raw is! Map ||
        raw['schema'] != 1 ||
        raw['approvals'] is! List ||
        (raw['approvals'] as List).length > 128) {
      throw const ControlError('adaptation_store_invalid');
    }
    final records = <String, ControlAdaptationDeclaration>{};
    for (final entry in raw['approvals'] as List) {
      if (entry is! Map ||
          entry['key'] is! String ||
          entry['declaration'] is! Map) {
        throw const ControlError('adaptation_store_invalid');
      }
      final key = entry['key'] as String;
      if (records.containsKey(key))
        throw const ControlError('adaptation_store_invalid');
      records[key] = ControlAdaptationDeclaration.fromJson(
        Map<String, dynamic>.from(entry['declaration'] as Map),
      );
    }
    return records;
  }

  String? _localAdaptationEndpoint() {
    if (!_hasConnection) return null;
    final endpoint = _catalog?.url;
    final uri = endpoint == null ? null : Uri.tryParse(endpoint);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        !const {'127.0.0.1', '::1'}.contains(uri.host) ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment)
      return null;
    return endpoint;
  }

  Future<Map<String, dynamic>> _readCurrentAdaptationDefinitions(
    WorkflowTemplate t,
    String endpoint,
    Iterable<String> modes,
  ) async {
    requireControl(
      _localAdaptationEndpoint() == endpoint,
      'adaptation_local_server_required',
    );
    final names = {
      for (final mode in modes) ...controlAdaptationTypes(t, mode: mode),
    };
    requireControl(names.length <= 96, 'adaptation_too_many_node_types');
    final api = ComfyUIApiService(
      baseUrl: endpoint,
      followRedirects: false,
      receiveTimeout: const Duration(seconds: 4),
    );
    try {
      // Query only node schemas in the retained modes. Nothing is submitted/uploaded.
      final replies = await Future.wait([
        for (final name in names)
          api.getObjectInfo(name).catchError((Object _) => <String, dynamic>{}),
      ]);
      requireControl(
        _localAdaptationEndpoint() == endpoint,
        'adaptation_server_changed',
      );
      return {for (final schema in replies) ...schema};
    } finally {
      api.dispose(force: true);
    }
  }

  _PublishedControlAdaptation? _currentControlAdaptation(
    WorkflowTemplate t, {
    String? mode,
  }) {
    final m = mode ?? 'text';
    final a = _validatedAdaptations[_adaptationKey(t, m)];
    if (a == null ||
        _localAdaptationEndpoint() != a.endpoint ||
        a.declaration.graphDigest != controlWorkflowDigest(t))
      return null;
    return a;
  }

  Set<String> _controlAdaptationModes(WorkflowTemplate t) => {
    for (final m in const ['text', 'image'])
      if (_currentControlAdaptation(t, mode: m) != null) m,
  };

  bool _hasControlModes(WorkflowTemplate t) =>
      controlGptAstraProfile(t) ||
      !_isDesktopGrant(t) && _controlAdaptationModes(t).isNotEmpty;

  bool _isSavedExternalAdaptationWorkflow(WorkflowTemplate t) => _workflows.any(
    (item) =>
        comfyUIWorkflowKey(item.template) == comfyUIWorkflowKey(t) &&
        controlWorkflowDigest(item.template) == controlWorkflowDigest(t),
  );

  Future<_PublishedControlAdaptation?> _recheckControlAdaptation(
    WorkflowTemplate t,
    String mode,
    Map<String, ControlAdaptationDeclaration> saved,
  ) async {
    final k = _adaptationKey(t, mode);
    _validatedAdaptations.remove(k);
    final endpoint = _localAdaptationEndpoint();
    final approval = saved[k];
    if (endpoint == null || approval == null) return null;
    final defs = await _readCurrentAdaptationDefinitions(t, endpoint, [mode]);
    final graph = compileControlAdaptation(t, defs, approval);
    requireControl(
      mounted &&
          !_shuttingDown &&
          _localAdaptationEndpoint() == endpoint &&
          _isSavedExternalAdaptationWorkflow(t),
      'adaptation_workflow_changed',
    );
    final result = (declaration: approval, graph: graph, endpoint: endpoint);
    _validatedAdaptations[k] = result;
    return result;
  }

  Future<void> _refreshApprovedControlAdaptations(
    Iterable<WorkflowTemplate> templates,
  ) async {
    final saved = await _readAdaptationApprovals();
    if (saved.isEmpty || _localAdaptationEndpoint() == null) return;
    for (final t in templates) {
      for (final mode in const ['text', 'image']) {
        final key = _adaptationKey(t, mode);
        if (!saved.containsKey(key)) {
          _validatedAdaptations.remove(key);
          continue;
        }
        try {
          await _recheckControlAdaptation(t, mode, saved);
        } on Object {
          _validatedAdaptations.remove(key);
        }
      }
    }
    if (mounted && !_shuttingDown) _controlCenter.refresh();
  }
}
