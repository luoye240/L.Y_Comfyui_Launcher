import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../../data/services/comfyui_agent_model_store.dart';
import '../../../data/services/comfyui_workbench_store.dart';
import '../../../penna/core/harness/attachment.dart';
import '../../../penna/core/harness/characters/character_dict.dart';
import '../../../penna/core/harness/local/model_scan.dart';
import '../../../penna/core/harness/mcp/mcp_hub.dart';
import '../../../penna/core/harness/independent_search.dart';
import '../../../penna/core/harness/providers/llm_router.dart';
import '../../../penna/core/harness/tags/tag_dictionary.dart';
import '../../../penna/core/harness/tags/tag_search.dart';
import '../../../penna/data/models/app_config.dart';
import '../../../penna/data/services/app_paths.dart';
import '../../../penna/data/services/archive_store.dart';
import '../../../penna/data/services/character_store.dart';
import '../../../penna/data/services/config_service.dart';
import '../../../penna/data/services/notebook_store.dart';
import '../../../penna/data/services/skill_store.dart';
import '../../../penna/data/services/soul_store.dart';
import '../../../penna/l10n/l10n.dart';
import '../../../penna/ui/core/blur_veil.dart';
import '../../../penna/ui/core/theme.dart';
import '../../../penna/ui/features/layout/layout_board.dart';
import '../../../penna/ui/features/local/local_model.dart';
import '../../../penna/ui/features/manga/manga_board.dart';
import '../../../penna/ui/features/poses/pose_library.dart';
import '../../../penna/ui/features/studio/side_chat.dart';
import '../../../penna/ui/features/studio/studio_view_model.dart';
import 'comfyui_workbench_agent.dart';

/// Bridges L.Y_Comfyui_Launcher's ComfyUI Workbench with Penna's Prompt
/// Workspace (`PromptPane`), Penna Agent (`ChatPane` + `RightBar`), Skills,
/// Presets, Piercing configuration, and ComfyUI execution queue.
class PennaWorkbenchBridge extends ChangeNotifier {
  PennaWorkbenchBridge({
    this.enableNetworkLookup = true,
    this.archiveLookup,
  });

  final bool enableNetworkLookup;
  final ArchiveLookup? archiveLookup;

  ConfigService? _config;
  SkillStore? _skills;
  ArchiveStore? _archive;
  NotebookStore? _notebooks;
  SoulStore? _soul;
  CharacterStore? _characters;
  LayoutBoard? _layoutBoard;
  MangaBoard? _mangaBoard;
  PoseLibrary? _poses;
  LocalModel? _local;
  ComfyRunner? _comfyRunner;
  StudioViewModel? _vm;
  StudioViewModel? _layoutChat;
  StudioViewModel? _mangaChat;

  final TextEditingController chatInput = TextEditingController();
  final FocusNode chatInputFocus = FocusNode();
  final ValueNotifier<Attachment?> chatAttach = ValueNotifier<Attachment?>(
    null,
  );

  bool _initializing = false;
  bool _initialized = false;
  String? _error;

  bool get initializing => _initializing;
  bool get initialized => _initialized;
  String? get error => _error;

  ConfigService? get config => _config;
  SkillStore? get skills => _skills;
  ArchiveStore? get archive => _archive;
  NotebookStore? get notebooks => _notebooks;
  SoulStore? get soul => _soul;
  CharacterStore? get characters => _characters;
  LayoutBoard? get layoutBoard => _layoutBoard;
  MangaBoard? get mangaBoard => _mangaBoard;
  PoseLibrary? get poses => _poses;
  LocalModel? get local => _local;
  ComfyRunner? get comfyRunner => _comfyRunner;
  StudioViewModel? get vm => _vm;
  StudioViewModel? get layoutChat => _layoutChat;
  StudioViewModel? get mangaChat => _mangaChat;

  void appendInput(String text) {
    final had = chatInput.text.trimRight();
    final next = had.isEmpty ? text : '$had $text';
    chatInput.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    chatInputFocus.requestFocus();
  }

  void fillChatHandoff({required String text, Attachment? image}) {
    chatAttach.value = image;
    chatInput.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    chatInputFocus.requestFocus();
  }

  void discussSection(String section) {
    _vm?.quoteSection(section);
    chatInputFocus.requestFocus();
  }

  Future<String?> summarizeBlockTitle(String promptText, {bool isNegative = false}) async {
    final vm = _vm;
    if (vm == null) throw const FormatException('Agent 尚未就绪，请稍后重试');
    return vm.summarizeBlockTitle(promptText, isNegative: isNegative);
  }

  Future<void> initialize({
    required ComfyUIWorkbenchStore store,
    required ComfyUIAgentModelStore agentModelStore,
    ComfyExecuteHook? executeHook,
    VoidCallback? stopHook,
    ComfyStatusHook? statusHook,
    String Function()? flowsForAgentHook,
    String Function()? settingsForAgentHook,
    ({String? flow, String? problem}) Function(String wanted, {int pass})?
    switchWorkflowHook,
    ({List<String> changed, String? problem}) Function(String spec, {int pass})?
    applySetHook,
    bool Function()? dualPassEnabledHook,
    bool Function()? samePromptsHook,
    String Function()? dualPassSummaryHook,
    bool Function()? initialDualPassEnabled,
    bool Function()? initialSamePrompts,
    int Function()? initialActivePass,
    ValueChanged<int>? onEditingPassChanged,
    Future<bool> Function(Map<int,List<String>>)? onNegativeDrafts,
    ValueChanged<bool>? onSamePromptsChanged,
    VoidCallback? onEnableDualPass,
  }) async {
    if (_initializing || _initialized) return;
    _initializing = true;
    _error = null;
    notifyListeners();

    try {
      final sep = Platform.pathSeparator;
      final pennaDir = Directory('${store.directory.path}${sep}penna');
      await pennaDir.create(recursive: true);
      pennaHome ??= pennaDir;

      final config = ConfigService(
        dir: pennaDir,
        locale: ConfigService.systemLocale(),
      );
      await config.load();

      await migrateLegacySettingsToPenna(
        pennaDir: pennaDir,
        config: config,
        store: store,
        agentModelStore: agentModelStore,
      );

      // Keep crisp light theme synced with L.Y_Comfyui_Launcher unless user explicitly enables dark mode in Penna settings.
      PennaColors.useDark(config.config.darkTheme == 'on');
      useLanguage(config.config.language);
      blurImages.value = config.config.blurImages;

      final skills = SkillStore(Directory('${pennaDir.path}${sep}skills'));
      await skills.load();

      final characters = CharacterStore(pennaDir);
      await characters.load();

      final archive = ArchiveStore(File('${pennaDir.path}${sep}archive.json'));
      await archive.load();

      final notebooks = NotebookStore(
        File('${pennaDir.path}${sep}notebooks.json'),
      );
      await notebooks.load();

      final soul = SoulStore(File('${pennaDir.path}${sep}soul.json'));
      await soul.load();

      final layoutBoard = LayoutBoard(
        dir: pennaDir,
        quality: () => config.config.layoutQuality,
      );
      await layoutBoard.load();

      final mangaBoard = MangaBoard(dir: pennaDir);
      await mangaBoard.load();

      final poses = PoseLibrary(pennaDir);
      await poses.load();

      final local = LocalModel(
        dir: pennaDir,
        streamChat: streamChat,
        hfToken: () => config.config.secrets[hfTokenSecret] ?? '',
        autoFolders: Platform.environment['FLUTTER_TEST'] == 'true'
            ? const []
            : cacheFolders(Platform.environment),
      );
      await local.load();

      final tagDictionary = await _loadTagDictionary();
      final characterDict = await _loadCharacterDict();
      final tagSearch = enableNetworkLookup
          ? tagSearcher(() => config.config, tagDictionary)
          : (String query) async => (
                hits: tagDictionary.search(query),
                source: '内置词库',
              );

      final comfyRunner = ComfyRunner(config)
        ..showImagesInChat = false
        ..executeHook = executeHook
        ..stopHook = stopHook
        ..statusHook = statusHook
        ..flowsForAgentHook = flowsForAgentHook
        ..settingsForAgentHook = settingsForAgentHook
        ..switchWorkflowHook = switchWorkflowHook
        ..applySetHook = applySetHook
        ..dualPassEnabledHook = dualPassEnabledHook
        ..samePromptsHook = samePromptsHook
        ..dualPassSummaryHook = dualPassSummaryHook;

      final mcp = McpHub(() => config.config);
      if (enableNetworkLookup) {
        unawaited(mcp.refresh());
      }

      final vm = StudioViewModel(
        config: config,
        streamChat: streamChat,
        ideas: enableNetworkLookup,
        skills: skills,
        tagDictionary: tagDictionary,
        tagSearch: tagSearch,
        characters: characters,
        characterDict: characterDict,
        layout: layoutBoard,
        comfy: comfyRunner,
        saveFile: File('${pennaDir.path}${sep}workspace.json'),
      );
      await vm.load();

      final layoutChat = StudioViewModel(
        config: config,
        streamChat: streamChat,
        ideas: enableNetworkLookup,
        skills: skills,
        tagDictionary: tagDictionary,
        tagSearch: tagSearch,
        characters: characters,
        characterDict: characterDict,
        layout: layoutBoard,
        layoutOnly: true,
        comfy: comfyRunner,
        saveFile: File('${pennaDir.path}${sep}layout_chat.json'),
      );
      await layoutChat.load();

      final mangaChat = StudioViewModel(
        config: config,
        streamChat: streamChat,
        ideas: enableNetworkLookup,
        skills: skills,
        tagDictionary: tagDictionary,
        tagSearch: tagSearch,
        characters: characters,
        characterDict: characterDict,
        manga: mangaBoard,
        comfy: comfyRunner,
        saveFile: File('${pennaDir.path}${sep}manga_chat.json'),
      );
      await mangaChat.load();

      void bindShared(StudioViewModel target) {
        target.archive = archive;
        target.notebooks = notebooks;
        target.mcp = mcp;
        target.archiveLookup = archiveLookup;
        target.soul = soul;
        target.local = local;
        target.poses = poses;
        target.side = SideChat(target);
      }

      bindShared(vm);
      bindShared(layoutChat);
      bindShared(mangaChat);
      vm.layoutAgent = layoutChat;
      vm.onEditingPassChanged = onEditingPassChanged;
      vm.onNegativeDrafts = onNegativeDrafts;
      vm.onSamePromptsChanged = onSamePromptsChanged;
      vm.onEnableDualPass = onEnableDualPass;
      vm.syncDualPassState(
        enabled: initialDualPassEnabled?.call() ?? false,
        samePrompts: initialSamePrompts?.call() ?? false,
        activePass: (initialActivePass?.call() ?? 0) + 1,
      );

      config.addListener(_onConfigChanged);
      vm.addListener(_onVmChanged);

      _config = config;
      _skills = skills;
      _characters = characters;
      _archive = archive;
      _notebooks = notebooks;
      _soul = soul;
      _layoutBoard = layoutBoard;
      _mangaBoard = mangaBoard;
      _poses = poses;
      _local = local;
      _comfyRunner = comfyRunner;
      _vm = vm;
      _layoutChat = layoutChat;
      _mangaChat = mangaChat;
      _initialized = true;
    } catch (err) {
      _error = err.toString();
    } finally {
      _initializing = false;
      notifyListeners();
    }
  }

  void _onConfigChanged() {
    final cfg = _config?.config;
    if (cfg != null) {
      PennaColors.useDark(cfg.darkTheme == 'on');
      useLanguage(cfg.language);
      blurImages.value = cfg.blurImages;
    }
    notifyListeners();
  }

  void _onVmChanged() {
    notifyListeners();
  }

  /// Auto-converts L.Y_Comfyui_Launcher's legacy `agent-instructions.json` into
  /// Penna's first default Piercing prompt (`穿甲弹`), and imports
  /// `agent-model.json` + API key if no LLM profiles exist yet.
  static Future<void> migrateLegacySettingsToPenna({
    required Directory pennaDir,
    required ConfigService config,
    required ComfyUIWorkbenchStore store,
    required ComfyUIAgentModelStore agentModelStore,
  }) async {
    final sep = Platform.pathSeparator;
    final marker = File('${pennaDir.path}$sep.migrated_legacy_v1');
    if (marker.existsSync()) return;

    var next = config.config;
    var changed = false;

    try {
      final rawGlobal = await store.loadAgentInstructions();
      final legacyText = composeWorkbenchAgentInstructions(rawGlobal).trim();
      if (legacyText.isNotEmpty) {
        const defaultName = '原版全局指令';
        final existing = next.piercingSaved
            .where((item) => item.text.trim() == legacyText)
            .firstOrNull;
        if (existing == null) {
          final updatedList = <PiercingPrompt>[
            (name: defaultName, text: legacyText),
            ...next.piercingSaved.where((item) => item.name != defaultName),
          ];
          next = next.copyWith(
            piercing: true,
            piercingTool: false,
            piercingDocument: false,
            piercingName: defaultName,
            piercingPrompt: legacyText,
            piercingSaved: updatedList,
          );
          changed = true;
        }
      }
    } catch (_) {}

    try {
      if (next.llms.isEmpty) {
        final legacyModelFile = File(
          '${agentModelStore.directory.path}${sep}agent-model.json',
        );
        final legacyModel = await agentModelStore.load();
        final legacyKey = (await agentModelStore.readKey(legacyModel))?.trim();
        if (legacyModelFile.existsSync() ||
            (legacyKey != null && legacyKey.isNotEmpty)) {
          const profileId = 'legacy-1';
          final profile = LlmProfile(
            id: profileId,
            name: '原版 API 配置',
            baseUrl: legacyModel.baseUrl,
            model: legacyModel.model,
            protocol: protocolOpenAi,
          );
          final secrets = Map<String, String>.from(next.secrets);
          if (legacyKey != null && legacyKey.isNotEmpty) {
            secrets[llmSecretKey(profileId)] = legacyKey;
          }
          next = next.copyWith(
            llms: [profile],
            activeLlmId: () => profileId,
            activeModel: () => legacyModel.model,
            secrets: secrets,
          );
          changed = true;
        }
      }
    } catch (_) {}

    if (changed) {
      config.update(next);
      await config.flushed();
    }
    try {
      await marker.writeAsString(DateTime.now().toIso8601String(), flush: true);
    } catch (_) {}
  }

  static Future<TagDictionary> _loadTagDictionary() async {
    try {
      final data = await rootBundle.load('assets/danbooru_tags.tsv.gz');
      return TagDictionary.parse(
        utf8.decode(gzip.decode(data.buffer.asUint8List())),
      );
    } catch (_) {
      return TagDictionary.parse('');
    }
  }

  static Future<CharacterDict> _loadCharacterDict() async {
    try {
      final data = await rootBundle.load('assets/danbooru_characters.tsv.gz');
      return CharacterDict.parse(
        utf8.decode(gzip.decode(data.buffer.asUint8List())),
      );
    } catch (_) {
      return CharacterDict.parse('');
    }
  }

  Future<void> flush() async {
    _vm?.flush();
    _layoutChat?.flush();
    _mangaChat?.flush();
    await _local?.server.stop();
    await _comfyRunner?.flushed();
    await _config?.flushed();
  }

  @override
  void dispose() {
    _config?.removeListener(_onConfigChanged);
    _vm?.removeListener(_onVmChanged);
    chatAttach.dispose();
    chatInput.dispose();
    chatInputFocus.dispose();
    unawaited(_local?.server.stop());
    _local?.dispose();
    _layoutChat?.dispose();
    _mangaChat?.dispose();
    _vm?.dispose();
    _layoutBoard?.dispose();
    _mangaBoard?.dispose();
    _poses?.dispose();
    super.dispose();
  }
}
