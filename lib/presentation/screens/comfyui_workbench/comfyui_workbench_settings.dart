part of 'comfyui_workbench.dart';

extension _WorkbenchSettings on ComfyUIWorkbenchState {
  void _applyNetworkPolicy() {
    final policy = widget.httpOverrides;
    if (policy == null) return;
    policy.address = _preferences.proxyAddress(_systemProxy);
    policy.comfyUIHost = Uri.tryParse(_address.text)?.host.toLowerCase();
  }

  ComfyUIAgentSessionFactory get _sessionFactory {
    if (widget.agentSessionFactory != ComfyUIAgentSession.start) {
      return widget.agentSessionFactory;
    }
    return (directory, settings, key, tool) {
      final proxy = _preferences.proxyAddress(_systemProxy);
      final direct = [
        'localhost',
        '127.0.0.1',
        '::1',
        if (Uri.tryParse(_address.text)?.host case final host?
            when host.isNotEmpty)
          host,
      ].join(',');
      return ComfyUIAgentSession.start(
        directory,
        settings,
        key,
        tool,
        maxRequests: _preferences.agentMaxRequests,
        thinkingEnabled: _preferences.agentThinking,
        extraToolNames: _preferences.agentOnlineLookup
            ? ComfyUIAgentSession.defaultLookupToolNames
            : const [],
        environment: {
          'NODE_USE_ENV_PROXY': proxy == null ? '0' : '1',
          'NO_PROXY': direct,
          'no_proxy': direct,
          'HTTP_PROXY': proxy == null ? '' : 'http://$proxy',
          'http_proxy': proxy == null ? '' : 'http://$proxy',
          'HTTPS_PROXY': proxy == null ? '' : 'http://$proxy',
          'https_proxy': proxy == null ? '' : 'http://$proxy',
        },
      );
    };
  }

  Future<void> _detectWorkbenchProxy() => _proxyDetection ??= () async {
    try {
      final proxy = await ProxyService.readSystemProxyAddress();
      if (!mounted || _shuttingDown) return;
      final old = _preferences.proxyAddress(_systemProxy);
      _edit(() => _systemProxy = proxy);
      _applyNetworkPolicy();
      if (old != _preferences.proxyAddress(proxy)) {
        unawaited(_agentKey.currentState?.reloadModel());
      }
    } finally {
      _proxyDetection = null;
    }
  }();

  void _openWorkbenchSettings(SettingsPageId page) {
    if (!_settingsOpen) _settingsDirty = false;
    _edit(() {
      _settingsOpen = true;
      _settingsPage = page;
      _settingsTab = switch (page) {
        SettingsPageId.network => _WorkbenchSettingsTab.network,
        SettingsPageId.storage => _WorkbenchSettingsTab.storage,
        SettingsPageId.agent => _WorkbenchSettingsTab.preset,
        _ => _WorkbenchSettingsTab.llm,
      };
    });
    if (page == SettingsPageId.network) unawaited(_detectWorkbenchProxy());
  }

  void _openPennaSettingsTab(_WorkbenchSettingsTab tab) {
    if (!_settingsOpen) _settingsDirty = false;
    _edit(() {
      _settingsOpen = true;
      _settingsTab = tab;
      _settingsPage = switch (tab) {
        _WorkbenchSettingsTab.network => SettingsPageId.network,
        _WorkbenchSettingsTab.storage => SettingsPageId.storage,
        _WorkbenchSettingsTab.preset => SettingsPageId.agent,
        _ => SettingsPageId.models,
      };
    });
    if (tab == _WorkbenchSettingsTab.network) {
      unawaited(_detectWorkbenchProxy());
    }
  }

  Future<void> _chooseWorkbenchSettingsPage(SettingsPageId page) async {
    final mapped = switch (page) {
      SettingsPageId.network => _WorkbenchSettingsTab.network,
      SettingsPageId.storage => _WorkbenchSettingsTab.storage,
      SettingsPageId.agent => _WorkbenchSettingsTab.preset,
      _ => _WorkbenchSettingsTab.llm,
    };
    await _chooseWorkbenchSettingsTab(mapped, pageOverride: page);
  }

  Future<void> _chooseWorkbenchSettingsTab(
    _WorkbenchSettingsTab tab, {
    SettingsPageId? pageOverride,
  }) async {
    if (tab == _settingsTab && pageOverride == null) return;
    if (_settingsDirty) {
      final l10n = context.l10n;
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.set_unsavedInstructions),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.common_cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.set_discard),
            ),
          ],
        ),
      );
      if (!mounted || discard != true) return;
    }
    _settingsDirty = false;
    final nextPage =
        pageOverride ??
        switch (tab) {
          _WorkbenchSettingsTab.network => SettingsPageId.network,
          _WorkbenchSettingsTab.storage => SettingsPageId.storage,
          _WorkbenchSettingsTab.preset => SettingsPageId.agent,
          _ => SettingsPageId.models,
        };
    _edit(() {
      _settingsTab = tab;
      _settingsPage = nextPage;
    });
    if (tab == _WorkbenchSettingsTab.network) {
      unawaited(_detectWorkbenchProxy());
    }
  }

  Future<void> _changeWorkbenchPreference(SettingKey key, Object? value) async {
    final before = _preferences;
    final values = before.toJson();
    switch (key) {
      case SettingKey.agentEnterToSend:
        values['enter_sends'] = value == true;
      case SettingKey.agentMaxRequests:
        if (value is! num) return;
        values['max_requests'] = value.round();
      case SettingKey.agentThinking:
        values['agent_thinking'] = value == true;
      case SettingKey.agentOnlineLookup:
        values['agent_online_lookup'] = value == true;
      case SettingKey.proxyEnabled:
        values['proxy_enabled'] = value == true;
      case SettingKey.proxyMode:
        values['proxy_mode'] = value == 'manual' ? 'manual' : 'auto';
      case SettingKey.proxyHost:
        values['proxy_host'] = value is String ? value.trim() : null;
      case SettingKey.proxyPort:
        final text = value?.toString().trim() ?? '';
        final port = int.tryParse(text);
        if (text.isNotEmpty && (port == null || port < 1 || port > 65535)) {
          _edit(() => _error = context.l10n.wbInvalidNumber);
          return;
        }
        values['proxy_port'] = port;
      default:
        return;
    }
    final updated = ComfyUIWorkbenchPreferences.fromJson(values);
    _edit(() => _preferences = updated);
    _applyNetworkPolicy();
    if (updated.proxy != before.proxy &&
        updated.proxy.enabled &&
        updated.proxy.mode == ProxyMode.auto) {
      unawaited(_detectWorkbenchProxy());
    }
    if (updated.agentMaxRequests != before.agentMaxRequests ||
        updated.agentThinking != before.agentThinking ||
        updated.agentOnlineLookup != before.agentOnlineLookup ||
        updated.proxyAddress(_systemProxy) !=
            before.proxyAddress(_systemProxy)) {
      unawaited(_agentKey.currentState?.reloadModel());
    }
    try {
      await widget.store.savePreferences(updated);
    } catch (_) {
      if (!mounted || _shuttingDown) return;
      _edit(() {
        if (identical(_preferences, updated)) _preferences = before;
        _error = context.l10n.wbSettingsError;
      });
      _applyNetworkPolicy();
    }
  }

  Future<void> _updateStoragePreference({
    bool? avoidDuplicateSave,
    String? comfyOutputDirectory,
    bool clearDirectory = false,
  }) async {
    final before = _preferences;
    final values = before.toJson();
    if (avoidDuplicateSave != null) {
      values['avoid_duplicate_save'] = avoidDuplicateSave;
    }
    if (clearDirectory) {
      values.remove('comfy_output_directory');
    } else if (comfyOutputDirectory != null) {
      values['comfy_output_directory'] = comfyOutputDirectory;
    }
    final updated = ComfyUIWorkbenchPreferences.fromJson(values);
    _edit(() => _preferences = updated);
    try {
      await widget.store.savePreferences(updated);
    } catch (_) {
      if (!mounted || _shuttingDown) return;
      _edit(() {
        if (identical(_preferences, updated)) _preferences = before;
        _error = context.l10n.wbSettingsError;
      });
    }
  }

  Future<void> _updateBotPreference(
    ComfyUIWorkbenchPreferences Function(ComfyUIWorkbenchPreferences) change,
  ) async {
    final before = _preferences;
    var updated = change(before);
    if (updated.botGatewayEnabled && updated.botGatewayToken.trim().isEmpty) {
      updated = updated.copyWith(
        botGatewayToken: WorkbenchBotServer.generateToken(),
      );
    }
    _edit(() => _preferences = updated);
    await _applyBotServerPolicy();
    try {
      await widget.store.savePreferences(updated);
    } catch (_) {
      if (!mounted || _shuttingDown) return;
      _edit(() {
        if (identical(_preferences, updated)) _preferences = before;
        _error = context.l10n.wbSettingsError;
      });
      await _applyBotServerPolicy();
    }
  }

  Future<void> _pickComfyOutputDirectory() async {
    try {
      final chosen = await FilePicker.platform.getDirectoryPath(
        dialogTitle: context.l10n.wbComfyOutputDirectory,
      );
      if (!mounted || _shuttingDown || chosen == null) return;
      final resolved = p.normalize(await Directory(chosen).resolveSymbolicLinks());
      if (!mounted || _shuttingDown) return;
      await _updateStoragePreference(comfyOutputDirectory: resolved);
    } catch (_) {
      if (mounted) _edit(() => _error = context.l10n.wbSettingsError);
    }
  }

  Widget _workbenchSettings() {
    final l10n = context.l10n;
    final page = _settingsPage;
    final preferences = _preferences;
    final proxy = preferences.proxy;
    final model = _settingsModelLabel;
    final data = SettingsViewData(
      page: page,
      values: SettingsValues({
        SettingKey.agentModel: model,
        SettingKey.agentEnterToSend: preferences.enterSends,
        SettingKey.agentMaxRequests: preferences.agentMaxRequests,
        SettingKey.agentThinking: preferences.agentThinking,
        SettingKey.agentOnlineLookup: preferences.agentOnlineLookup,
        SettingKey.proxyEnabled: proxy.enabled,
        SettingKey.proxyMode: proxy.mode == ProxyMode.manual
            ? 'manual'
            : 'system',
        SettingKey.proxyHost: proxy.manualHost,
        SettingKey.proxyPort: proxy.manualPort?.toString(),
      }),
      options: {
        SettingKey.proxyMode: [
          SettingsOption(value: 'system', label: l10n.set_nwSystem),
          SettingsOption(value: 'manual', label: l10n.set_nwManual),
        ],
        if (model != null)
          SettingKey.agentModel: [SettingsOption(value: model, label: model)],
      },
      now: DateTime.now(),
      version: '',
      account: const SettingsAccountData(),
      canvas: const SettingsCanvasData(channel: ChannelSettings()),
      shortcuts: const SettingsShortcutsData(),
      generation: const SettingsGenerationData(),
      storage: const SettingsStorageData(),
      dictionaries: const SettingsDictionaryData(),
      models: const SettingsModelsData(),
      agent: SettingsAgentData(globalInstructions: _globalInstructions),
      rag: const SettingsRagData(),
      upscale: const SettingsUpscaleData(),
      bridges: const SettingsBridgesData(),
      network: SettingsNetworkData(systemProxy: _systemProxy),
      privacy: const SettingsPrivacyData(),
      backup: const SettingsBackupData(),
      about: const SettingsAboutData(),
    );
    final activeTab = _settingsTab;
    return Row(
      key: const ValueKey('workbench-settings-page'),
      children: [
        Container(
          width: 192,
          color: WorkbenchTokens.card,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(10, 14, 10, 14),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
                child: Text(
                  'L.Y.工作台与Agent',
                  style: UiText.sans(
                    11,
                    weight: FontWeight.w600,
                    color: WorkbenchTokens.muted,
                  ),
                ),
              ),
              for (final (tab, keyName, label, icon) in [
                (
                  _WorkbenchSettingsTab.llm,
                  'models',
                  'API 管理',
                  Icons.hub_outlined,
                ),
                (
                  _WorkbenchSettingsTab.webLookup,
                  'web-search',
                  '联网搜索',
                  Icons.travel_explore,
                ),
                (
                  _WorkbenchSettingsTab.translate,
                  'translate',
                  '翻译引擎',
                  Icons.translate,
                ),
                (
                  _WorkbenchSettingsTab.preset,
                  'agent',
                  'Preset · 穿甲弹',
                  Icons.theater_comedy_outlined,
                ),
                (
                  _WorkbenchSettingsTab.skills,
                  'skills',
                  'Skills 技能库',
                  Icons.school_outlined,
                ),
                (
                  _WorkbenchSettingsTab.ability,
                  'ability',
                  '参数与工具',
                  Icons.tune,
                ),
                (
                  _WorkbenchSettingsTab.quickActions,
                  'quick-actions',
                  '快捷操作',
                  Icons.bolt_outlined,
                ),
                (
                  _WorkbenchSettingsTab.local,
                  'local',
                  '本地反推',
                  Icons.psychology_alt_outlined,
                ),
                (
                  _WorkbenchSettingsTab.mcp,
                  'mcp',
                  'MCP 扩展',
                  Icons.electrical_services,
                ),
                (
                  _WorkbenchSettingsTab.experimental,
                  'experimental',
                  '实验性功能 (Soul)',
                  Icons.science_outlined,
                ),
                (
                  _WorkbenchSettingsTab.chatDisplay,
                  'chat-display',
                  '对话与显示',
                  Icons.chat_bubble_outline,
                ),
              ])
                _SettingsNavItem(
                  key: ValueKey('workbench-settings-$keyName'),
                  label: label,
                  icon: icon,
                  selected: activeTab == tab,
                  onTap: () => unawaited(_chooseWorkbenchSettingsTab(tab)),
                ),
              const Divider(height: 18),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
                child: Text(
                  '系统与存储',
                  style: UiText.sans(
                    11,
                    weight: FontWeight.w600,
                    color: WorkbenchTokens.muted,
                  ),
                ),
              ),
              for (final (tab, keyName, label, icon) in [
                (
                  _WorkbenchSettingsTab.network,
                  'network',
                  l10n.set_pageNetwork,
                  Icons.language,
                ),
                (
                  _WorkbenchSettingsTab.storage,
                  'storage',
                  l10n.set_pageStorage,
                  Icons.folder_outlined,
                ),
                (
                  _WorkbenchSettingsTab.control,
                  'external-control',
                  l10n.lyControlTitle,
                  Icons.hub_outlined,
                ),
                (
                  _WorkbenchSettingsTab.botGateway,
                  'bot-gateway',
                  'QQ Bot 网关',
                  Icons.smart_toy_outlined,
                ),
              ])
                _SettingsNavItem(
                  key: ValueKey('workbench-settings-$keyName'),
                  label: label,
                  icon: icon,
                  selected: activeTab == tab,
                  onTap: () => unawaited(_chooseWorkbenchSettingsTab(tab)),
                ),
            ],
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: SettingsScope(
            data: data,
            actions: SettingsActions(
              onChanged: (key, value) =>
                  unawaited(_changeWorkbenchPreference(key, value)),
              onSaveInstructions:
                  ({
                    required global,
                    required prefix,
                    required expectedGlobal,
                    required expectedPrefix,
                  }) async {
                    if (expectedGlobal != _globalInstructions) return false;
                    await widget.store.saveAgentInstructions(global);
                    if (mounted && !_shuttingDown) {
                      _edit(() => _globalInstructions = global);
                    }
                    return true;
                  },
            ),
            highlight: null,
            reportDirty: (dirty) => _settingsDirty = dirty,
            jump: (id, {anchor}) => unawaited(_chooseWorkbenchSettingsPage(id)),
            confirm:
                ({
                  required title,
                  required body,
                  required confirm,
                  danger = false,
                  required onConfirm,
                }) {
                  unawaited(
                    showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: Text(title),
                        content: Text(body),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: Text(l10n.common_cancel),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: Text(confirm),
                          ),
                        ],
                      ),
                    ).then((accepted) {
                      if (mounted && accepted == true) onConfirm();
                    }),
                  );
                },
            child: switch (activeTab) {
              _WorkbenchSettingsTab.network => const SettingsNetworkPage(
                workbench: true,
              ),
              _WorkbenchSettingsTab.storage => _WorkbenchStorageSettingsPage(
                avoidDuplicateSave: preferences.avoidDuplicateSave,
                comfyOutputDirectory: preferences.comfyOutputDirectory,
                galleryFolders: _galleryFolders.roots,
                onToggleAvoidDuplicate: (value) => unawaited(
                  _updateStoragePreference(avoidDuplicateSave: value),
                ),
                onPickDirectory: () => unawaited(_pickComfyOutputDirectory()),
                onClearDirectory: () =>
                    unawaited(_updateStoragePreference(clearDirectory: true)),
              ),
              _WorkbenchSettingsTab.control => _controlPage(context),
              _WorkbenchSettingsTab.botGateway =>
                _WorkbenchBotGatewaySettingsPage(
                  server: _botServer,
                  preferences: preferences,
                  onUpdate: (fn) => unawaited(_updateBotPreference(fn)),
                ),
              _ => _pennaSettingsBody(activeTab),
            },
          ),
        ),
      ],
    );
  }

  Widget _pennaSettingsBody(_WorkbenchSettingsTab tab) {
    final ConfigService? cfg = _penna.config;
    final skills = _penna.skills;
    final soul = _penna.soul;
    final local = _penna.local;
    if (!_penna.initialized ||
        cfg == null ||
        skills == null ||
        soul == null ||
        local == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return SingleChildScrollView(
      key: ValueKey('penna-settings-scroll-${tab.name}'),
      padding: const EdgeInsets.all(24),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: tab == _WorkbenchSettingsTab.llm
                ? llmSectionMaxWidth
                : 760,
          ),
          child: switch (tab) {
            _WorkbenchSettingsTab.llm => LlmSection(service: cfg),
            _WorkbenchSettingsTab.webLookup => WorkbenchSearchSettings(cfg,embedded:true),
            _WorkbenchSettingsTab.translate => TranslateSection(service: cfg),
            _WorkbenchSettingsTab.preset => PresetSection(service: cfg),
            _WorkbenchSettingsTab.skills => SkillsSection(
              service: cfg,
              skills: skills,
            ),
            _WorkbenchSettingsTab.ability => AbilitySection(service: cfg),
            _WorkbenchSettingsTab.quickActions => QuickActionSection(
              service: cfg,
            ),
            _WorkbenchSettingsTab.local => LocalSection(
              service: cfg,
              local: local,
            ),
            _WorkbenchSettingsTab.mcp => McpSection(service: cfg),
            _WorkbenchSettingsTab.experimental => ExperimentalSection(
              service: cfg,
              soul: soul,
            ),
            _WorkbenchSettingsTab.chatDisplay => PennaChatOptions(service: cfg),
            _ => const SizedBox.shrink(),
          },
        ),
      ),
    );
  }
}

enum _WorkbenchSettingsTab {
  llm,
  webLookup,
  translate,
  preset,
  skills,
  ability,
  quickActions,
  local,
  mcp,
  experimental,
  chatDisplay,
  network,
  storage,
  botGateway,
  control,
}

class _SettingsNavItem extends StatelessWidget {
  const _SettingsNavItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(WorkbenchTokens.controlRadius),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? WorkbenchTokens.accent.withValues(alpha: .08)
                : null,
            borderRadius: BorderRadius.circular(WorkbenchTokens.controlRadius),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 16,
                color: selected
                    ? WorkbenchTokens.accent
                    : WorkbenchTokens.muted,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: UiText.sans(
                    12.5,
                    weight: selected ? FontWeight.w500 : FontWeight.w400,
                    color: selected
                        ? WorkbenchTokens.accent
                        : WorkbenchTokens.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkbenchStorageSettingsPage extends StatelessWidget {
  const _WorkbenchStorageSettingsPage({
    required this.avoidDuplicateSave,
    required this.comfyOutputDirectory,
    required this.galleryFolders,
    required this.onToggleAvoidDuplicate,
    required this.onPickDirectory,
    required this.onClearDirectory,
  });

  final bool avoidDuplicateSave;
  final String? comfyOutputDirectory;
  final List<String> galleryFolders;
  final ValueChanged<bool> onToggleAvoidDuplicate;
  final VoidCallback onPickDirectory;
  final VoidCallback onClearDirectory;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final displayPath = comfyOutputDirectory?.isNotEmpty == true
        ? comfyOutputDirectory!
        : (galleryFolders.isNotEmpty
              ? galleryFolders.join(' · ')
              : l10n.wbComfyOutputDirectoryHint);
    return SettingsPageFrame(
      title: SettingsPageTitle(
        eyebrow: SettingsFormat.eyebrow(SettingsPageId.storage),
        title: l10n.set_pageStorage,
        description: l10n.wbAvoidDuplicateSaveNote,
      ),
      children: [
        WorkbenchSectionHeader(title: l10n.set_pageStorage),
        WorkbenchCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WorkbenchSwitchRow(
                key: const ValueKey('workbench-avoid-duplicate-save'),
                title: l10n.wbAvoidDuplicateSave,
                subtitle: l10n.wbAvoidDuplicateSaveNote,
                value: avoidDuplicateSave,
                onChanged: onToggleAvoidDuplicate,
              ),
              const Divider(height: 1, color: WorkbenchTokens.rowDivider),
              WorkbenchSettingRow(
                leading: const Icon(
                  Icons.folder_open_outlined,
                  size: 18,
                  color: WorkbenchTokens.muted,
                ),
                title: l10n.wbComfyOutputDirectory,
                subtitle: displayPath,
                control: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    if (comfyOutputDirectory != null)
                      IconButton(
                        tooltip: l10n.common_delete,
                        onPressed: onClearDirectory,
                        icon: const Icon(Icons.close, size: 16),
                      ),
                    OutlinedButton.icon(
                      key: const ValueKey('workbench-pick-comfy-output'),
                      onPressed: onPickDirectory,
                      icon: const Icon(Icons.folder_outlined, size: 15),
                      label: Text(l10n.wbComfyOutputDirectory),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _WorkbenchBotGatewaySettingsPage extends StatefulWidget {
  const _WorkbenchBotGatewaySettingsPage({
    required this.server,
    required this.preferences,
    required this.onUpdate,
  });

  final WorkbenchBotServer server;
  final ComfyUIWorkbenchPreferences preferences;
  final void Function(
    ComfyUIWorkbenchPreferences Function(ComfyUIWorkbenchPreferences),
  )
  onUpdate;

  @override
  State<_WorkbenchBotGatewaySettingsPage> createState() =>
      _WorkbenchBotGatewaySettingsPageState();
}

class _WorkbenchBotGatewaySettingsPageState
    extends State<_WorkbenchBotGatewaySettingsPage> {
  late final _portCtrl = TextEditingController(
    text: '${widget.preferences.botGatewayPort}',
  );
  late final _maxSizeCtrl = TextEditingController(
    text: '${widget.preferences.botMaxWidth}',
  );
  late final _maxQueueCtrl = TextEditingController(
    text: '${widget.preferences.botMaxQueue}',
  );
  late final _broadcastUrlCtrl = TextEditingController(
    text: widget.preferences.botBroadcastUrl,
  );
  late final _broadcastTokenCtrl = TextEditingController(
    text: widget.preferences.botBroadcastToken,
  );
  bool _testingGroups = false;
  String? _groupsPreview;
  bool _groupsPreviewError = false;

  @override
  void didUpdateWidget(covariant _WorkbenchBotGatewaySettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preferences.botGatewayPort !=
        widget.preferences.botGatewayPort) {
      _portCtrl.text = '${widget.preferences.botGatewayPort}';
    }
    if (oldWidget.preferences.botMaxWidth != widget.preferences.botMaxWidth) {
      _maxSizeCtrl.text = '${widget.preferences.botMaxWidth}';
    }
    if (oldWidget.preferences.botMaxQueue != widget.preferences.botMaxQueue) {
      _maxQueueCtrl.text = '${widget.preferences.botMaxQueue}';
    }
    if (oldWidget.preferences.botBroadcastUrl !=
        widget.preferences.botBroadcastUrl) {
      _broadcastUrlCtrl.text = widget.preferences.botBroadcastUrl;
    }
    if (oldWidget.preferences.botBroadcastToken !=
        widget.preferences.botBroadcastToken) {
      _broadcastTokenCtrl.text = widget.preferences.botBroadcastToken;
    }
  }

  @override
  void dispose() {
    _portCtrl.dispose();
    _maxSizeCtrl.dispose();
    _maxQueueCtrl.dispose();
    _broadcastUrlCtrl.dispose();
    _broadcastTokenCtrl.dispose();
    super.dispose();
  }

  void _applyBroadcast() {
    final url = _broadcastUrlCtrl.text.trim();
    widget.onUpdate(
      (p) => p.copyWith(
        botBroadcastUrl: url.isEmpty
            ? 'http://127.0.0.1:17866/api/v1/bot/broadcast'
            : url,
        botBroadcastToken: _broadcastTokenCtrl.text.trim(),
      ),
    );
  }

  Future<void> _testFetchGroups() async {
    if (_testingGroups) return;
    _applyBroadcast();
    setState(() {
      _testingGroups = true;
      _groupsPreview = null;
      _groupsPreviewError = false;
    });
    final prefs = widget.preferences;
    final url = _broadcastUrlCtrl.text.trim().isEmpty
        ? prefs.botBroadcastUrl
        : _broadcastUrlCtrl.text.trim();
    final token = prefs.botBroadcastReuseGatewayToken
        ? prefs.botGatewayToken
        : _broadcastTokenCtrl.text.trim();
    final result = await widget.server.fetchAstrBotGroups(
      broadcastUrl: url,
      token: token,
    );
    if (!mounted) return;
    setState(() {
      _testingGroups = false;
      if (result.ok) {
        _groupsPreviewError = false;
        _groupsPreview = result.groups.isEmpty
            ? '连接正常，但 AstrBot 返回 0 个可用群聊'
            : '已获取 ${result.groups.length} 个群聊：${result.groups.map((g) => g.displayName).join('、')}';
      } else {
        _groupsPreviewError = true;
        _groupsPreview = '读取群聊失败：${result.error ?? '未知错误'}';
      }
    });
  }

  void _applyNumbers() {
    final port = int.tryParse(_portCtrl.text.trim());
    final maxSide = int.tryParse(_maxSizeCtrl.text.trim());
    final maxQueue = int.tryParse(_maxQueueCtrl.text.trim());
    widget.onUpdate(
      (p) => p.copyWith(
        botGatewayPort: port?.clamp(1024, 65535),
        botMaxWidth: maxSide?.clamp(256, 4096),
        botMaxHeight: maxSide?.clamp(256, 4096),
        botMaxQueue: maxQueue?.clamp(1, 20),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = widget.preferences;
    final running = widget.server.running;
    final port = widget.server.boundPort ?? prefs.botGatewayPort;
    final token = prefs.botGatewayToken;
    final audit = widget.server.auditEntries.take(15).toList();
    return SettingsPageFrame(
      title: const SettingsPageTitle(
        eyebrow: 'SNOWLUMA · BOT BRIDGE',
        title: 'QQ Bot 本地受限网关',
        description:
            '仅供本机 127.0.0.1 访问，采用独立会话快照执行：不改桌面端 LoRA / 单双采状态、不在 Penna 成稿页新开页，仅允许选用已保存的 LoRA 组合并替换注入首个节点。',
      ),
      children: [
        const WorkbenchSectionHeader(title: '监听状态与鉴权'),
        WorkbenchCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WorkbenchSwitchRow(
                key: const ValueKey('workbench-bot-gateway-toggle'),
                title: '启用 QQ Bot 本地网关',
                subtitle: running
                    ? '运行中 · http://127.0.0.1:$port'
                    : (widget.server.lastError ?? '未启动（仅绑定 127.0.0.1 回环地址）'),
                value: prefs.botGatewayEnabled,
                onChanged: (v) =>
                    widget.onUpdate((p) => p.copyWith(botGatewayEnabled: v)),
              ),
              const Divider(height: 1, color: WorkbenchTokens.rowDivider),
              WorkbenchSettingRow(
                leading: const Icon(
                  Icons.key_outlined,
                  size: 18,
                  color: WorkbenchTokens.muted,
                ),
                title: 'Bearer Token',
                subtitle: token.isEmpty ? '启用后自动生成' : token,
                control: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    if (token.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: token));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已复制 Token')),
                          );
                        },
                        icon: const Icon(Icons.copy, size: 14),
                        label: const Text('复制'),
                      ),
                    OutlinedButton.icon(
                      key: const ValueKey('workbench-bot-regen-token'),
                      onPressed: () => widget.onUpdate(
                        (p) => p.copyWith(
                          botGatewayToken: WorkbenchBotServer.generateToken(),
                        ),
                      ),
                      icon: const Icon(Icons.refresh, size: 14),
                      label: const Text('重置'),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: WorkbenchTokens.rowDivider),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  children: [
                    SizedBox(
                      width: 130,
                      child: TextField(
                        controller: _portCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '监听端口',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 140,
                      child: TextField(
                        controller: _maxSizeCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '最大边长限制',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 120,
                      child: TextField(
                        controller: _maxQueueCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '最大排队数',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                        ),
                      ),
                    ),
                    FilledButton(
                      onPressed: _applyNumbers,
                      child: const Text('应用端口与上限'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const WorkbenchSectionHeader(title: '权限细粒度开关'),
        WorkbenchCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WorkbenchSwitchRow(
                key: const ValueKey('workbench-bot-allow-reverse'),
                title: '允许调用工作台本地反推（/api/v1/reverse-prompt）',
                subtitle: '关闭后 Bot 只能使用自身多模态视觉模型反推提示词',
                value: prefs.botAllowReverse,
                onChanged: (v) =>
                    widget.onUpdate((p) => p.copyWith(botAllowReverse: v)),
              ),
              const Divider(height: 1, color: WorkbenchTokens.rowDivider),
              WorkbenchSwitchRow(
                key: const ValueKey('workbench-bot-allow-save'),
                title: '允许追加保存提示词到档案库（/api/v1/prompts/save）',
                subtitle: '仅可只增写入「QQBot」等分类，无权删除、重命名或修改已有条目',
                value: prefs.botAllowSavePrompt,
                onChanged: (v) =>
                    widget.onUpdate((p) => p.copyWith(botAllowSavePrompt: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const WorkbenchSectionHeader(title: '图片发送方式'),
        WorkbenchCard(
          child: WorkbenchSwitchRow(
            key: const ValueKey('workbench-bot-send-original'),
            title: '发送原图',
            subtitle: prefs.botSendOriginal
              ? '生图回复和右键推群均发送原文件，可能包含提示词、工作流和拍摄信息。'
              : '生图回复和右键推群仅发送去除元数据的 PNG，保留尺寸和透明度。处理失败时不发送。本地原图不变。',
            value: prefs.botSendOriginal,
            onChanged: (v) => widget.onUpdate((p) => p.copyWith(botSendOriginal: v)),
          ),
        ),
        const SizedBox(height: 14),
        const WorkbenchSectionHeader(title: '工作台右键推送至群聊（AstrBot）'),
        WorkbenchCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WorkbenchSwitchRow(
                key: const ValueKey('workbench-bot-broadcast-toggle'),
                title: '在图片右键菜单显示「使用机器人发送至群聊」',
                subtitle:
                    '右键画布、历史记录、本地画廊或图片混淆结果时，可选择发送给全部预设群聊或指定群聊（自动从 /api/v1/bot/groups 拉取）',
                value: prefs.botBroadcastEnabled,
                onChanged: (v) =>
                    widget.onUpdate((p) => p.copyWith(botBroadcastEnabled: v)),
              ),
              const Divider(height: 1, color: WorkbenchTokens.rowDivider),
              WorkbenchSwitchRow(
                key: const ValueKey('workbench-bot-broadcast-reuse-token'),
                title: '复用上方 QQ Bot 网关 Token',
                subtitle: '发送 POST 请求时自动附带 Bearer Token；关闭后可单独填写推送密钥',
                value: prefs.botBroadcastReuseGatewayToken,
                onChanged: (v) => widget.onUpdate(
                  (p) => p.copyWith(botBroadcastReuseGatewayToken: v),
                ),
              ),
              const Divider(height: 1, color: WorkbenchTokens.rowDivider),
              WorkbenchSwitchRow(
                key: const ValueKey('workbench-bot-broadcast-include-prompt'),
                title: '推送时附带当前提示词',
                subtitle: '开启后将正向提示词作为聊天文字发送，关闭「发送原图」也会附带。',
                value: prefs.botBroadcastIncludePrompt,
                onChanged: (v) => widget.onUpdate(
                  (p) => p.copyWith(botBroadcastIncludePrompt: v),
                ),
              ),
              const Divider(height: 1, color: WorkbenchTokens.rowDivider),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      spacing: 10,
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('workbench-bot-broadcast-url'),
                            controller: _broadcastUrlCtrl,
                            onSubmitted: (_) => _applyBroadcast(),
                            decoration: const InputDecoration(
                              labelText: 'AstrBot 推送接口 URL',
                              hintText:
                                  'http://127.0.0.1:17866/api/v1/bot/broadcast',
                              floatingLabelBehavior:
                                  FloatingLabelBehavior.always,
                            ),
                          ),
                        ),
                        FilledButton(
                          key: const ValueKey('workbench-bot-broadcast-apply'),
                          onPressed: _applyBroadcast,
                          child: const Text('保存推送设置'),
                        ),
                        OutlinedButton(
                          key: const ValueKey('workbench-bot-groups-test'),
                          onPressed: _testingGroups ? null : _testFetchGroups,
                          child: Text(_testingGroups ? '读取中…' : '测试获取群聊'),
                        ),
                      ],
                    ),
                    if (_groupsPreview != null)
                      Text(
                        _groupsPreview!,
                        style: UiText.sans(
                          12,
                          color: _groupsPreviewError
                              ? WorkbenchTokens.danger
                              : WorkbenchTokens.accent,
                        ),
                      ),
                    if (!prefs.botBroadcastReuseGatewayToken)
                      TextField(
                        key: const ValueKey('workbench-bot-broadcast-token'),
                        controller: _broadcastTokenCtrl,
                        onSubmitted: (_) => _applyBroadcast(),
                        decoration: const InputDecoration(
                          labelText: '自定义推送 Bearer Token',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const WorkbenchSectionHeader(title: '近期调用审计日志'),
        WorkbenchCard(
          child: audit.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '暂无 Bot 接口调用记录',
                    style: UiText.sans(12, color: WorkbenchTokens.muted),
                  ),
                )
              : Column(
                  children: [
                    for (final entry in audit)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: entry.status < 400
                                    ? const Color(0xFFECFDF5)
                                    : const Color(0xFFFEF2F2),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '${entry.status}',
                                style: UiText.mono(
                                  11,
                                  color: entry.status < 400
                                      ? const Color(0xFF065F46)
                                      : WorkbenchTokens.danger,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${entry.method} ${entry.path} · [${entry.sessionId}] ${entry.detail}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: UiText.sans(
                                  12,
                                  color: WorkbenchTokens.ink,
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
    );
  }
}
