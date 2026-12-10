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
                  'Penna 工作台与 Agent',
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
