part of 'comfyui_workbench.dart';

extension _LoraKnowledgeActions on ComfyUIWorkbenchState {
  String? _knowledgeHash(String name) =>
      knowledgeHash(_loraPreviews?.cachedPreview(name)?.sha256) ??
      knowledgeHash(_loraFingerprints.exactHashFor(name));

  Future<({String text, bool failed})?> _agentArchiveLookup(
    String mode,
    String query,
    String note,
  ) async {
    if (!mounted || _shuttingDown || query.trim().isEmpty) return null;
    final cfg = _penna.config?.config;
    if (cfg == null || !cfg.webSearch) return null;
    final names = _catalog?.loras ?? const <String>[];
    final raw = query.toLowerCase().replaceAll('\\', '/');
    final hash = knowledgeHash(raw);
    final candidates = names.where((name) {
      if (hash != null) return _knowledgeHash(name) == hash;
      final path = name.replaceAll('\\', '/').toLowerCase();
      return path == raw ||
          path.split('/').last == raw ||
          workflowLoraLabel(path) == raw;
    }).toList();
    if (candidates.length != 1) return null;
    final name = candidates.single;
    final h = _knowledgeHash(name);
    final label = workflowLoraLabel(name);
    bool allowed() =>
        mounted && !_shuttingDown && _penna.config?.config.webSearch == true;
    var data = await _knowledge.shared(name, h);
    if (!mounted || !allowed()) return null;
    if (mode == 'knowledge_save') {
      if (note.isEmpty || note.length > 4000) {
        return (text: '请提供 1 至 4000 字的介绍和来源。', failed: true);
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('保存介绍 · $label'),
          scrollable: true,
          content: SizedBox(
            width: 520,
            child: SelectableText('将追加到共享档案，保留手动填写的介绍。\n\n$note'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('保存到档案'),
            ),
          ],
        ),
      );
      if (ok != true || !allowed()) return (text: '未保存，请勿重复请求。', failed: true);
      await _knowledge.addAnalysis(name, h, note, authorized: allowed);
      if (allowed()) _knowledgeRevision.value++;
      return (text: '已保存 $label 的介绍。', failed: false);
    }
    String summary() {
      final info = data['public'];
      return [
        knowledgeSuggestion(data),
        if (info is Map)
          for (final key in ['author', 'name', 'url'])
            if (info[key] is String) info[key] as String,
      ].where((v) => v.trim().isNotEmpty).join('\n');
    }

    final cached = summary();
    if (mode == 'knowledge_search' ||
        (cfg.fields['search.archive'] != 'off' && cached.isNotEmpty)) {
      return (
        text: cached.isEmpty ? '共享档案暂无资料' : '[本地档案 · $label]\n$cached',
        failed: cached.isEmpty,
      );
    }
    final profile = await _knowledge.read(name, h);
    if (profile['online'] != true ||
        profile['shared'] != true ||
        ['private', 'removed'].contains(profile['source'])) {
      return (
        text: cached.isNotEmpty ? cached : '该档案已禁止联网，请勿继续搜索。',
        failed: cached.isEmpty,
      );
    }
    if (knowledgeHash(profile['sha256'] as String?) != null && allowed()) {
      await _knowledge.research(name, h, external: true, authorized: allowed);
      data = await _knowledge.shared(name, h);
      if (!allowed()) return null;
      _knowledgeRevision.value++;
      if (summary().isNotEmpty) {
        return (text: '[LoRA 档案 · $label]\n${summary()}', failed: false);
      }
    }
    return (
      text:
          '已允许联网，未匹配到可靠来源。可用 web_search 搜索公开名称「$label LoRA」，核对后用 knowledge_save 提交带来源的介绍，勿将同名结果当成已验证。',
      failed: false,
    );
  }

  Future<void> _openKnowledge(String name, ComfyUILoraPreview preview) async {
    final h = knowledgeHash(preview.sha256) ?? _knowledgeHash(name);
    try {
      final profile = await _knowledge.read(name, h);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _KnowledgeDialog(
          name: name,
          preview: preview,
          store: _knowledge,
          initial: profile,
          review: _reviewLab,
        ),
      );
    } on Object {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.wbSettingsError)));
      }
    }
  }
}

class _KnowledgeDialog extends StatefulWidget {
  const _KnowledgeDialog({
    required this.name,
    required this.preview,
    required this.store,
    required this.initial,
    required this.review,
  });
  final String name;
  final ComfyUILoraPreview preview;
  final LoraKnowledge store;
  final KnowledgeData initial;
  final void Function(Map) review;
  @override
  State<_KnowledgeDialog> createState() => _KnowledgeDialogState();
}

class _KnowledgeDialogState extends State<_KnowledgeDialog> {
  late KnowledgeData profile;
  late String source;
  late bool online, shared;
  bool _changedOnline = false, _changedShared = false;
  bool busy = false;
  late final TextEditingController _intro;
  late String _initialIntro;
  bool _adopt = false, _dismissed = false;
  void _syncIntroduction() {
    _initialIntro = knowledgeIntroduction(profile);
    _intro.text = _initialIntro;
    _adopt = false;
    _dismissed = false;
  }

  String? hash, error;
  final fields = <String, TextEditingController>{};
  KnowledgeData? header;
  bool get restricted => source == 'private' || source == 'removed';

  @override
  void initState() {
    super.initState();
    profile = widget.initial;
    _intro = TextEditingController();
    _syncIntroduction();
    source = profile['source'] as String;
    online = profile['online'] == true;
    shared = profile['shared'] == true;
    hash = profile['sha256'] as String?;
    header = profile['header'] as KnowledgeData?;
    final defaults = {
      'title': widget.preview.displayName,
      'triggers': widget.preview.triggerWords.join(', '),
      'base': widget.preview.baseModel,
    };
    for (final key in [
      'title',
      'author',
      'base',
      'weight',
      'link',
      'triggers',
      'notes',
      'observations',
    ]) {
      fields[key] = TextEditingController(
        text: profile[key] as String? ?? defaults[key] ?? '',
      );
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } on Object catch (e) {
      if (mounted) {
        error = e is FileSystemException
            ? context.l10n.wbSettingsError
            : context.l10n.kbInvalid;
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _import(bool model) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: model ? ['safetensors'] : ['txt', 'md'],
    );
    final path = result?.files.single.path;
    if (!mounted || path == null) return;
    final file = File(path);
    if (!model) {
      if (!['.txt', '.md'].contains(p.extension(path).toLowerCase()) ||
          await file.length() > 65536) {
        throw const FormatException();
      }
      final text = await file.readAsString();
      if (mounted) {
        fields['notes']!.text = [
          fields['notes']!.text,
          text,
        ].where((s) => s.isNotEmpty).join('\n');
      }
      return;
    }
    if (hash == null &&
        p.windows.basename(widget.name).toLowerCase() !=
            p.basename(path).toLowerCase()) {
      throw const FormatException();
    }
    final meta = await readLoraHeader(file);
    final fingerprint = await localLoraDigest(file);
    if (hash != null && hash != fingerprint) throw const FormatException();
    if (!mounted) return;
    hash = fingerprint;
    header = meta;
    for (final pair in {
      'author': 'modelspec.author',
      'title': 'modelspec.title',
      'triggers': 'modelspec.trigger_phrase',
      'base': 'ss_base_model_version',
    }.entries) {
      if (fields[pair.key]!.text.isEmpty && meta[pair.value] is String) {
        fields[pair.key]!.text = meta[pair.value] as String;
      }
    }
  }

  Future<void> _save({bool lookup = false, bool refresh = false}) async {
    profile = await widget.store.save(widget.name, hash, {
      for (final e in fields.entries) e.key: e.value.text.trim(),
      if (_intro.text.trim() != _initialIntro || _adopt)
        'introduction': _adopt ? '' : _intro.text.trim(),
      'source': source,
      'online': online,
      'explicit_online': _changedOnline,
      'shared': shared,
      'explicit_shared': _changedShared,
      if (header != null) 'header': header,
    });
    if (!mounted) return;
    _syncIntroduction();
    if (lookup) {
      profile = await widget.store.research(
        widget.name,
        hash,
        refresh: refresh,
      );
      if (mounted) _syncIntroduction();
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final candidate = knowledgeSuggestion(profile);
    final manual = profile['introduction'] is String && !_adopt;
    final sources = {
      'unknown': l.kbUnknown,
      'private': l.kbPrivate,
      'qq': 'QQ',
      'self': l.kbSelf,
      'web': l.kbWeb,
      'removed': l.kbRemoved,
      'civitai': 'Civitai',
      'huggingface': 'Hugging Face',
    };
    final status = switch (profile['status']) {
      'matched' => l.kbMatched,
      'removed' => l.kbRemoved,
      'unverified' => l.kbUnverified,
      'error' => l.kbError,
      'unknown' => l.kbMissing,
      _ => '',
    };
    Widget field(String key, String title, {int lines = 1}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: TextField(
        key: ValueKey('kb-$key'),
        controller: fields[key],
        minLines: lines,
        maxLines: lines == 1 ? 1 : 10,
        decoration: InputDecoration(
          labelText: title,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
    Widget details(String title, Object? data) => ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(title),
      children: [
        if (data is String) SelectableText(data),
        if (data is Map)
          for (final item in data.entries)
            if (item.value != null &&
                item.value != '' &&
                item.value.toString() != '[]')
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(switch (item.key) {
                  'author' => l.kbAuthor,
                  'title' => l.kbOriginal,
                  'base' => l.kbBase,
                  'triggers' => l.wbLoraTriggerWords,
                  'description' || 'model_description' => l.kbPublic,
                  'training_tags' => l.kbTraining,
                  _ => item.key.toString(),
                }),
                subtitle: SelectableText(
                  item.value is List
                      ? (item.value as List).join(', ')
                      : item.value.toString(),
                ),
              ),
        if (data is List)
          for (final row in data.whereType<Map>().toList().reversed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: SelectableText(row['text'].toString()),
              subtitle: Text(row['at'].toString()),
              trailing: row['tasks'] is List
                  ? IconButton(
                      tooltip: l.labTitle,
                      icon: const Icon(Icons.grid_view),
                      onPressed: () => widget.review(row),
                    )
                  : null,
            ),
      ],
    );
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text(l.kbTitle),
        content: SizedBox(
          width: 680,
          child: AbsorbPointer(
            absorbing: busy,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SelectableText(
                    widget.name,
                    style: UiText.sans(14, weight: FontWeight.w600),
                  ),
                  SelectableText(
                    hash ?? l.kbNoHash,
                    style: UiText.sans(12, color: WorkbenchTokens.muted),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('kb-introduction'),
                    controller: _intro,
                    minLines: 4,
                    maxLines: 9,
                    onChanged: (_) {
                      if (_adopt) setState(() => _adopt = false);
                    },
                    decoration: InputDecoration(
                      labelText: l.lyIntro,
                      hintText: l.lyNoIntro,
                      alignLabelWithHint: true,
                      border: const OutlineInputBorder(),
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    manual
                        ? l.lyProtected
                        : knowledgeSummary(profile).isNotEmpty
                        ? l.kbAI
                        : candidate.isNotEmpty
                        ? l.lyCached
                        : l.lyIntroHint,
                    style: UiText.sans(12, color: WorkbenchTokens.muted),
                  ),
                  if (manual &&
                      candidate.isNotEmpty &&
                      candidate != _initialIntro &&
                      !_dismissed)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(l.lyCandidate),
                      children: [
                        SelectableText(candidate),
                        Wrap(
                          children: [
                            TextButton(
                              onPressed: () =>
                                  setState(() => _dismissed = true),
                              child: Text(l.lyKeep),
                            ),
                            TextButton(
                              onPressed: () => setState(() {
                                _intro.text = candidate;
                                _adopt = true;
                              }),
                              child: Text(l.lyAdopt),
                            ),
                          ],
                        ),
                      ],
                    ),
                  if (profile['prior_introduction'] case final String prior)
                    details(l.lyPrior, prior),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    initialValue: source,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: l.kbSource,
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final e in sources.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() {
                      source = v!;
                      online = false;
                      if (source == 'private') shared = false;
                    }),
                  ),
                  Row(
                    children: [
                      Expanded(child: field('title', l.kbOriginal)),
                      const SizedBox(width: 10),
                      Expanded(child: field('author', l.kbAuthor)),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(child: field('base', l.kbBase)),
                      const SizedBox(width: 10),
                      Expanded(child: field('weight', l.kbWeight)),
                    ],
                  ),
                  field('triggers', l.wbLoraTriggerWords),
                  field('link', l.kbLink),
                  field('notes', l.kbNotes, lines: 3),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _run(() => _import(false)),
                        icon: const Icon(Icons.note_add_outlined),
                        label: Text(l.kbImport),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _run(() => _import(true)),
                        icon: const Icon(Icons.memory),
                        label: Text(l.kbHeader),
                      ),
                    ],
                  ),
                  if (header != null) details(l.kbTraining, header),
                  const Divider(height: 24),
                  Text(
                    l.kbPrivacy,
                    style: UiText.sans(12, color: WorkbenchTokens.muted),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l.kbOnline),
                    value: online,
                    onChanged: restricted || hash == null
                        ? null
                        : (v) => setState(() {
                            online = v;
                            _changedOnline = true;
                          }),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l.kbShare),
                    value: shared,
                    onChanged: source == 'private'
                        ? null
                        : (v) => setState(() {
                            shared = v;
                            _changedShared = true;
                          }),
                  ),
                  if (online && !restricted && hash != null)
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: () => _run(() => _save(lookup: true)),
                          child: Text(l.kbLookup),
                        ),
                        TextButton(
                          onPressed: () =>
                              _run(() => _save(lookup: true, refresh: true)),
                          child: Text(l.kbRefresh),
                        ),
                      ],
                    ),
                  if (status.isNotEmpty)
                    Text(
                      '$status · ${profile["checked"]}',
                      style: UiText.sans(12),
                    ),
                  if (profile['public'] != null)
                    details(l.kbPublic, profile['public']),
                  if (profile['analysis'] != null)
                    details(l.kbAI, profile['analysis']),
                  if (profile['experiments'] != null)
                    details(l.labTitle, profile['experiments']),
                  field('observations', l.kbObserved, lines: 2),
                ],
              ),
            ),
          ),
        ),
        actions: [
          if (busy) const LinearProgressIndicator(),
          if (error != null)
            Text(error!, style: const TextStyle(color: WorkbenchTokens.danger)),
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: Text(l.common_close),
          ),
          FilledButton(
            key: const ValueKey('kb-save'),
            onPressed: busy ? null : () => _run(() => _save()),
            child: Text(l.common_save),
          ),
        ],
      ),
    );
  }
}
