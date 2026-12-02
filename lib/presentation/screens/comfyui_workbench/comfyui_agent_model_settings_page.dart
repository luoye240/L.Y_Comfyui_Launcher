import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/localization_extension.dart';
import '../../../data/services/comfyui_agent_model_store.dart';
import '../../../data/services/comfyui_workbench_store.dart';
import '../../ui/kit/ui_text.dart';
import '../../ui/settings/settings_contract.dart';
import '../../ui/settings/settings_format.dart';
import '../../ui/settings/settings_kit.dart';
import 'comfyui_agent_session.dart';
import 'comfyui_workbench_agent.dart'
    show comfyUIAgentModelError, workbenchInstructionPresetsRevision;
import 'comfyui_workbench_selftest.dart';
import 'comfyui_workbench_ui.dart';

class ComfyUIAgentModelSettingsPage extends StatefulWidget {
  const ComfyUIAgentModelSettingsPage({
    super.key,
    required this.store,
    required this.onSaved,
    this.embedded = false,
    this.workbenchStore,
    this.proxyAddress,
  });

  final ComfyUIAgentModelStore store;
  final VoidCallback onSaved;
  final bool embedded;
  final ComfyUIWorkbenchStore? workbenchStore;
  final String? proxyAddress;

  @override
  State<ComfyUIAgentModelSettingsPage> createState() =>
      _AgentModelSettingsPageState();
}

class _AgentModelSettingsPageState
    extends State<ComfyUIAgentModelSettingsPage> {
  late final _load = _loadModel();

  Future<({ComfyUIAgentModelSettings settings, bool hasKey})>
  _loadModel() async {
    final settings = await widget.store.load();
    final hasKey = (await widget.store.readKey(settings))?.isNotEmpty == true;
    return (settings: settings, hasKey: hasKey);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.embedded && constraints.maxWidth >= 595)
            Container(
              width: 172,
              color: WorkbenchTokens.card,
              padding: const EdgeInsets.fromLTRB(10, 16, 10, 10),
              child: Align(
                alignment: Alignment.topCenter,
                child: Semantics(
                  selected: true,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: WorkbenchTokens.accent.withValues(alpha: .08),
                      borderRadius: BorderRadius.circular(
                        WorkbenchTokens.controlRadius,
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.key_outlined,
                          size: 16,
                          color: WorkbenchTokens.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.wbAgentModelSettings,
                            style: UiText.sans(
                              12.5,
                              weight: FontWeight.w500,
                              color: WorkbenchTokens.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (!widget.embedded && constraints.maxWidth >= 595)
            const VerticalDivider(width: 1),
          Expanded(
            child: ColoredBox(
              color: WorkbenchTokens.canvas,
              child: FutureBuilder(
                future: _load,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(child: Text(l10n.wbAgentModelFailed));
                  }
                  final data = snapshot.data;
                  if (data == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return _AgentModelEditor(
                    store: widget.store,
                    workbenchStore: widget.workbenchStore,
                    proxyAddress: widget.proxyAddress,
                    previous: data.settings,
                    hasKey: data.hasKey,
                    onSaved: widget.onSaved,
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AgentModelEditor extends StatefulWidget {
  const _AgentModelEditor({
    required this.store,
    this.workbenchStore,
    this.proxyAddress,
    required this.previous,
    required this.hasKey,
    required this.onSaved,
  });
  final ComfyUIAgentModelStore store;
  final ComfyUIWorkbenchStore? workbenchStore;
  final String? proxyAddress;
  final ComfyUIAgentModelSettings previous;
  final bool hasKey;
  final VoidCallback onSaved;
  @override
  State<_AgentModelEditor> createState() => _AgentModelEditorState();
}

class _AgentModelEditorState extends State<_AgentModelEditor> {
  late final _address = TextEditingController(text: widget.previous.baseUrl);
  late final _model = TextEditingController(text: widget.previous.model);
  final _key = TextEditingController();
  late String _storedAddress = widget.previous.baseUrl;
  late bool _hasStoredKey = widget.hasKey;
  late bool _supportsVision = widget.previous.supportsVision;
  bool _saving = false, _checking = false, _selftesting = false;
  List<ComfyUIAgentModelOption> _availableModels = const [];
  String _modelFilter = '';
  String? _error;
  String? _checkResult;

  void _edited(String _) => setState(() {
    _error = null;
    _checkResult = null;
  });

  Future<void> _fetchModels({bool verifyTypedModel = false}) async {
    final l10n = context.l10n;
    setState(() {
      _checking = true;
      _error = null;
      _checkResult = null;
    });
    try {
      final typedModel = _model.text.trim();
      final settings = ComfyUIAgentModelSettings.validated(
        _address.text,
        verifyTypedModel || typedModel.isNotEmpty ? typedModel : 'probe',
        supportsVision: _supportsVision,
      );
      final typed = _key.text.trim();
      final key = typed.isNotEmpty
          ? typed
          : await widget.store.readKey(settings);
      if (!mounted) return;
      if (key == null || key.isEmpty) {
        setState(() => _error = l10n.wbAgentKeyRequired);
        return;
      }
      final models = await ComfyUIAgentSession.fetchAvailableModelOptions(
        settings,
        key,
      );
      if (!mounted) return;
      setState(() {
        _availableModels = models;
        if (!verifyTypedModel && typedModel.isEmpty && models.isNotEmpty) {
          _model.text = models.first.id;
          if (models.first.supportsVision case final v?) {
            _supportsVision = v;
          }
        }
        _checkResult = verifyTypedModel
            ? (models.any((m) => m.id == settings.model)
                  ? l10n.wbAgentCheckPassed
                  : l10n.wbAgentCheckNotListed)
            : l10n.wbAgentModelsFetched(models.length);
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = comfyUIAgentModelError(context, error));
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _check() => _fetchModels(verifyTypedModel: true);

  Future<void> _runSelfTest() async {
    final workbenchStore = widget.workbenchStore;
    if (workbenchStore == null || _selftesting || _checking || _saving) return;
    final l10n = context.l10n;
    setState(() {
      _selftesting = true;
      _error = null;
      _checkResult = '正在运行工作台全链路自检（新对话联网 / 已有对话 / 原生草稿）...';
    });
    try {
      final settings = ComfyUIAgentModelSettings.validated(
        _address.text,
        _model.text.trim().isNotEmpty ? _model.text.trim() : widget.previous.model,
        supportsVision: _supportsVision,
      );
      final typed = _key.text.trim();
      final key = typed.isNotEmpty
          ? typed
          : await widget.store.readKey(settings);
      if (!mounted) return;
      if (key == null || key.isEmpty) {
        setState(() => _error = l10n.wbAgentKeyRequired);
        return;
      }
      final report = await runComfyUIWorkbenchSelfTest(
        store: workbenchStore,
        settings: settings,
        apiKey: key,
        proxyAddress: widget.proxyAddress,
      );
      if (!mounted) return;
      setState(() {
        if (report.allPassed) {
          _checkResult = report.formatSummary();
        } else {
          _checkResult = null;
          _error = report.formatSummary();
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _checkResult = null;
          _error = comfyUIAgentModelError(context, error);
        });
      }
    } finally {
      if (mounted) setState(() => _selftesting = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
      _checkResult = null;
    });
    final l10n = context.l10n;
    final store = widget.store;
    final onSaved = widget.onSaved;
    try {
      final settings = ComfyUIAgentModelSettings.validated(
        _address.text,
        _model.text,
        supportsVision: _supportsVision,
      );
      final key = _key.text.trim();
      final hasKey =
          key.isNotEmpty || (await store.readKey(settings))?.isNotEmpty == true;
      await store.save(settings, key);
      onSaved();
      if (mounted) {
        _key.clear();
        setState(() {
          _storedAddress = settings.baseUrl;
          _hasStoredKey = hasKey;
          _saving = false;
          _checkResult = l10n.wbAgentModelSaved;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = l10n.wbAgentModelFailed;
        });
      }
    }
  }

  @override
  void dispose() {
    _address.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final keyHint = _hasStoredKey && _address.text.trim() == _storedAddress
        ? l10n.wbAgentKeyStored
        : null;
    return SettingsPageFrame(
      title: SettingsPageTitle(
        eyebrow: SettingsFormat.eyebrow(SettingsPageId.models),
        title: l10n.wbAgentModelSettings,
        description: l10n.wbAgentModelHint,
      ),
      children: [
        WorkbenchSectionHeader(title: l10n.wbAgentApiUrl),
        WorkbenchCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WorkbenchSettingRow(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                title: l10n.wbAgentApiUrl,
                subtitle: 'OpenAI-compatible /v1 endpoint',
                control: SizedBox(
                  width: 340,
                  child: WorkbenchLabeledField(
                    fieldKey: const ValueKey('workbench-agent-api-url'),
                    controller: _address,
                    enabled: !_checking && !_saving,
                    onChanged: _edited,
                    keyboardType: TextInputType.url,
                    hintText: 'https://api.example.com/v1',
                  ),
                ),
              ),
              const Divider(height: 1, color: WorkbenchTokens.rowDivider),
              WorkbenchSettingRow(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                title: l10n.wbAgentApiKey,
                subtitle: keyHint,
                control: SizedBox(
                  width: 340,
                  child: WorkbenchLabeledField(
                    fieldKey: const ValueKey('workbench-agent-api-key'),
                    controller: _key,
                    enabled: !_checking && !_saving,
                    onChanged: _edited,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    hintText: keyHint ?? 'sk-...',
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        WorkbenchSectionHeader(title: l10n.wbAgentModelId),
        WorkbenchCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WorkbenchSettingRow(
                title: l10n.wbAgentModelId,
                control: SizedBox(
                  width: 340,
                  child: Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: WorkbenchLabeledField(
                          fieldKey: const ValueKey('workbench-agent-model-id'),
                          controller: _model,
                          enabled: !_checking && !_saving,
                          onChanged: _edited,
                          hintText: 'gpt-4o / claude-sonnet-4',
                        ),
                      ),
                      OutlinedButton(
                        key: const ValueKey('workbench-agent-fetch-models'),
                        onPressed: _saving || _checking
                            ? null
                            : () => _fetchModels(verifyTypedModel: false),
                        child: Text(l10n.wbAgentFetchModels),
                      ),
                    ],
                  ),
                ),
              ),
              if (_availableModels.isNotEmpty) ...[
                const Divider(height: 1, color: WorkbenchTokens.rowDivider),
                Padding(
                  key: const ValueKey('workbench-agent-available-models'),
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Row(
                        children: [
                          Text(
                            '${l10n.wbAgentAvailableModels} (${_availableModels.length})',
                            style: UiText.sans(
                              12,
                              weight: FontWeight.w600,
                              color: WorkbenchTokens.muted,
                            ),
                          ),
                          const Spacer(),
                          if (_availableModels.length > 6)
                            SizedBox(
                              width: 220,
                              child: WorkbenchLabeledField(
                                hintText: l10n.wbAgentModelId,
                                prefixIcon: const Icon(
                                  Icons.search,
                                  size: 15,
                                  color: WorkbenchTokens.faint,
                                ),
                                onChanged: (value) => setState(
                                  () => _modelFilter = value
                                      .trim()
                                      .toLowerCase(),
                                ),
                              ),
                            ),
                        ],
                      ),
                      Container(
                        constraints: const BoxConstraints(maxHeight: 150),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF9FAFB),
                          borderRadius: BorderRadius.circular(
                            WorkbenchTokens.controlRadius,
                          ),
                          border: Border.all(color: WorkbenchTokens.border),
                        ),
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            for (final candidate in _availableModels)
                              if (_modelFilter.isEmpty ||
                                  candidate.id.toLowerCase().contains(
                                    _modelFilter,
                                  ))
                                InkWell(
                                  onTap: () => setState(() {
                                    _model.text = candidate.id;
                                    if (candidate.supportsVision
                                        case final vision?) {
                                      _supportsVision = vision;
                                    }
                                    _error = null;
                                    _checkResult = null;
                                  }),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    color: _model.text.trim() == candidate.id
                                        ? WorkbenchTokens.accent.withValues(
                                            alpha: .06,
                                          )
                                        : null,
                                    child: Row(
                                      spacing: 8,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            candidate.id,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: UiText.mono(
                                              12,
                                              color: WorkbenchTokens.ink,
                                            ),
                                          ),
                                        ),
                                        if (candidate.supportsVision == true)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: WorkbenchTokens.accent
                                                  .withValues(alpha: .10),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              l10n.wbAgentVisionBadge,
                                              style: UiText.sans(
                                                11,
                                                weight: FontWeight.w500,
                                                color: WorkbenchTokens.accent,
                                              ),
                                            ),
                                          ),
                                        if (_model.text.trim() == candidate.id)
                                          const Icon(
                                            Icons.check,
                                            size: 15,
                                            color: WorkbenchTokens.accent,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const Divider(height: 1, color: WorkbenchTokens.rowDivider),
              WorkbenchSwitchRow(
                key: const ValueKey('workbench-agent-supports-vision'),
                title: l10n.wbAgentSupportsVision,
                subtitle: l10n.wbAgentSupportsVisionSub,
                value: _supportsVision,
                onChanged: _saving || _checking
                    ? null
                    : (value) => setState(() {
                        _supportsVision = value;
                        _error = null;
                        _checkResult = null;
                      }),
              ),
              const Divider(height: 1, color: WorkbenchTokens.rowDivider),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.workbenchStore != null)
                      OutlinedButton(
                        key: const ValueKey('workbench-agent-selftest'),
                        onPressed: _saving || _checking || _selftesting
                            ? null
                            : _runSelfTest,
                        child: Text(_selftesting ? '自检中...' : '全链路自检'),
                      ),
                    OutlinedButton(
                      key: const ValueKey('workbench-agent-check'),
                      onPressed: _saving || _checking || _selftesting
                          ? null
                          : _check,
                      child: Text(
                        _checking ? l10n.wbConnecting : l10n.wbAgentCheck,
                      ),
                    ),
                    FilledButton(
                      key: const ValueKey('workbench-agent-model-save'),
                      onPressed: _saving || _checking || _selftesting
                          ? null
                          : _save,
                      child: Text(l10n.common_save),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              error,
              style: UiText.sans(12.5, color: WorkbenchTokens.danger),
            ),
          ),
        if (_checkResult case final result?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(
                result,
                style: UiText.sans(12.5, color: WorkbenchTokens.ink),
              ),
            ),
          ),
        const SizedBox(height: 20),
        const _AgentInstructionPresetsSection(),
      ],
    );
  }
}

class _AgentInstructionPreset {
  const _AgentInstructionPreset({
    required this.id,
    required this.title,
    required this.text,
  });

  final String id;
  final String title;
  final String text;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'text': text};

  static _AgentInstructionPreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final title = (raw['title'] as String? ?? '').trim();
    final text = (raw['text'] as String? ?? '').trim();
    if (text.isEmpty) return null;
    return _AgentInstructionPreset(
      id: (raw['id'] as String?) ?? const Uuid().v4(),
      title: title.isEmpty ? text.split('\n').first : title,
      text: text,
    );
  }
}

class _AgentInstructionPresetsSection extends StatefulWidget {
  const _AgentInstructionPresetsSection();

  @override
  State<_AgentInstructionPresetsSection> createState() =>
      _AgentInstructionPresetsSectionState();
}

class _AgentInstructionPresetsSectionState
    extends State<_AgentInstructionPresetsSection> {
  static const _globalKey = 'comfyui_agent_global_instruction_presets';
  static const _sessionKey = 'comfyui_agent_session_instruction_presets';

  List<_AgentInstructionPreset> _global = const [];
  List<_AgentInstructionPreset> _session = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      List<_AgentInstructionPreset> decode(String key) {
        final raw = prefs.getString(key);
        if (raw == null || raw.trim().isEmpty) return const [];
        try {
          final decoded = jsonDecode(raw);
          if (decoded is List) {
            return decoded
                .map(_AgentInstructionPreset.fromJson)
                .whereType<_AgentInstructionPreset>()
                .toList();
          }
        } catch (_) {}
        return const [];
      }

      if (!mounted) return;
      setState(() {
        _global = decode(_globalKey);
        _session = decode(_sessionKey);
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loaded = true);
    }
  }

  Future<void> _saveList(
    bool global,
    List<_AgentInstructionPreset> next,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      global ? _globalKey : _sessionKey,
      jsonEncode([for (final item in next) item.toJson()]),
    );
    workbenchInstructionPresetsRevision.value++;
    if (!mounted) return;
    setState(() {
      if (global) {
        _global = next;
      } else {
        _session = next;
      }
    });
  }

  Future<void> _editPreset({
    required bool global,
    _AgentInstructionPreset? existing,
  }) async {
    var title = existing?.title ?? '';
    var text = existing?.text ?? '';
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          existing == null
              ? (global ? '新增全局指令预设' : '新增会话指令预设')
              : (global ? '编辑全局指令预设' : '编辑会话指令预设'),
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              WorkbenchLabeledField(
                label: '预设名称',
                initialValue: title,
                onChanged: (v) => title = v,
              ),
              WorkbenchLabeledField(
                label: '指令内容',
                initialValue: text,
                minLines: 3,
                maxLines: 7,
                onChanged: (v) => text = v,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(context.l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(context.l10n.common_save),
          ),
        ],
      ),
    );
    if (saved != true || text.trim().isEmpty) return;
    final list = global ? _global : _session;
    final item = _AgentInstructionPreset(
      id: existing?.id ?? const Uuid().v4(),
      title: title.trim().isEmpty ? text.trim().split('\n').first : title.trim(),
      text: text.trim(),
    );
    final next = [
      for (final entry in list)
        if (entry.id == item.id) item else entry,
      if (existing == null) item,
    ];
    await _saveList(global, next);
  }

  Widget _group({
    required bool global,
    required String title,
    required String subtitle,
    required List<_AgentInstructionPreset> items,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    title,
                    style: UiText.sans(
                      13.5,
                      weight: FontWeight.w600,
                      color: WorkbenchTokens.ink,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: UiText.sans(12, color: WorkbenchTokens.muted),
                  ),
                ],
              ),
            ),
            OutlinedButton.icon(
              key: ValueKey(
                'workbench-agent-${global ? 'global' : 'session'}-preset-add',
              ),
              onPressed: _loaded ? () => _editPreset(global: global) : null,
              icon: const Icon(Icons.add, size: 15),
              label: const Text('新增预设'),
            ),
          ],
        ),
      ),
      if (items.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Text(
            '暂无预设，点击右上角新增后即可在聊天框快捷选用。',
            style: UiText.sans(12, color: WorkbenchTokens.faint),
          ),
        )
      else
        for (final item in items)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 16, 8),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(
                color: WorkbenchTokens.canvas,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: WorkbenchTokens.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(
                          item.title,
                          style: UiText.sans(
                            12.5,
                            weight: FontWeight.w600,
                            color: WorkbenchTokens.ink,
                          ),
                        ),
                        Text(
                          item.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: UiText.sans(11.5, color: WorkbenchTokens.muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    onPressed: () => _editPreset(global: global, existing: item),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.delete_outline,
                      size: 16,
                      color: WorkbenchTokens.danger,
                    ),
                    onPressed: () => _saveList(
                      global,
                      items.where((e) => e.id != item.id).toList(),
                    ),
                  ),
                ],
              ),
            ),
          ),
    ],
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const WorkbenchSectionHeader(title: '指令预设（全局 / 会话）'),
      WorkbenchCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _group(
              global: true,
              title: '全局指令预设',
              subtitle: '在聊天框一键切换全局系统指令',
              items: _global,
            ),
            const Divider(height: 1, color: WorkbenchTokens.rowDivider),
            _group(
              global: false,
              title: '会话指令预设',
              subtitle: '在聊天框一键应用到当前对话',
              items: _session,
            ),
          ],
        ),
      ),
    ],
  );
}
