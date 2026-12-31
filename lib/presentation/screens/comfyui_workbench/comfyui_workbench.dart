import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart'
    show ValueListenable, listEquals, setEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../data/services/comfyui_combo_share.dart';
import '../../../penna/core/harness/providers/llm_http.dart' as lab_http;
import '../../../penna/core/harness/providers/llm_router.dart' as lab_router;
import '../../../penna/data/models/app_config.dart' as lab_config;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as lensweb;
import 'package:path/path.dart' as p;
import 'package:super_clipboard/super_clipboard.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';
import 'package:uuid/uuid.dart';

import '../../../core/comfyui/comfyui.dart';
import '../../../core/comfyui/style_preview.dart';
import '../../../core/comfyui/comfyui_agent_draft.dart';
import '../../../core/comfyui/comfyui_comparison.dart';
import '../../../core/comfyui/workbench_control.dart';
import '../../../core/comfyui/control_workflows.dart';
import '../../../core/comfyui/workbench_dsh_bridge.dart';
import '../../../core/comfyui/lora_knowledge.dart';
import '../../../core/comfyui/comfyui_gallery_thumb_cache.dart';
import '../../../core/comfyui/comfyui_image_obfuscator.dart';
import '../../../core/comfyui/comfyui_lora_fingerprint.dart';
import '../../../core/comfyui/comfyui_lora_previews.dart';
import '../../../core/comfyui/object_info_parser.dart';
import '../../../core/comfyui/comfyui_agent_settings.dart';
import '../../../core/comfyui/comfyui_workbench_catalog.dart';
import '../../../core/comfyui/comfyui_works.dart';
import '../../../core/comfyui/comfyui_workflow_import.dart';
import '../../../core/comfyui/comfyui_workflow_loras.dart';
import '../../../core/network/proxy_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/utils/localization_extension.dart';
import '../../../data/services/comfyui_agent_model_store.dart';
import '../../../data/services/comfyui_chat_store.dart';
import '../../../data/services/comfyui_gallery_folders.dart';
import '../../../data/services/comfyui_lora_combo.dart';
import '../../../data/services/comfyui_combo_effect.dart';
import '../../../data/services/comfyui_prompt_block.dart';
import '../../../data/services/comfyui_workbench_store.dart';
import '../../../data/services/comfyui_workbench_preferences.dart';
import '../../../data/models/settings/proxy_settings.dart';
import '../../../data/services/comfyui_workflow_file.dart';
import '../../../data/services/gallery/gallery_group_mode.dart';
import '../../../data/services/gallery/gallery_view_mode.dart';
import '../../../data/services/gallery/unified_gallery_service.dart'
    show GalleryTimelineEntry;
import '../../../l10n/app_localizations.dart';
import '../../widgets/gallery/date_range_picker_dialog.dart';
import '../../widgets/gallery/gallery_category_tree_view.dart'
    show GalleryCategoryItem, GallerySidebarSectionHeader;
import '../../widgets/gallery/gallery_inspector_panel.dart'
    show GalleryInfoTable, GalleryParameterGrid;
import '../../widgets/gallery/local_gallery_toolbar.dart'
    show GalleryViewModeSegment;
import '../../widgets/gallery/timeline/gallery_timeline_header.dart';
import '../../widgets/gallery/timeline/gallery_timeline_layout.dart';
import '../../widgets/gallery/timeline/gallery_timeline_scrubber.dart';
import '../../ui/kit/ui_card.dart';
import '../../ui/kit/ui_controls.dart';
import '../../ui/kit/ui_text.dart';
import '../../ui/blocks/blocks_contract.dart';
import '../../ui/blocks/blocks_page.dart';
import '../../ui/statistics/statistics_calendar.dart';
import '../../ui/statistics/statistics_format.dart';
import '../../ui/statistics/statistics_layout.dart';
import '../../ui/statistics/statistics_production.dart' show StatsBarRow;
import '../../ui/channel/channel_contract.dart';
import '../../ui/settings/settings_contract.dart';
import '../../ui/settings/settings_format.dart';
import '../../ui/settings/settings_kit.dart';
import '../../ui/settings/settings_scope.dart';
import '../../ui/settings/settings_system.dart' show SettingsNetworkPage;
import '../../ui/online/online_contract.dart' show OnlineSendMode;
import '../../utils/clipboard_image.dart';
import '../../utils/dropped_file_reader.dart';
import '../../wiring/clipboard_history_paste.dart';
import '../../wiring/online_wiring.dart';
import '../../../penna/core/harness/attachment.dart';
import '../../../penna/core/harness/layout.dart';
import '../../../penna/data/services/archive_store.dart' show archivePrompt;
import '../../../penna/data/services/config_service.dart' show ConfigService;
import '../../../penna/ui/features/archive/archive_page.dart';
import '../../../penna/ui/features/notebook/notebook_page.dart';
import '../../../penna/ui/features/characters/characters_page.dart';
import '../../../penna/ui/features/layout/layout_page.dart';
import '../../../penna/ui/features/layout/layout_size_picker.dart' show LayoutSizePicker;
import '../../../penna/ui/features/local/local_model.dart';
import '../../../penna/ui/features/local/local_page.dart';
import '../../../penna/ui/features/manga/manga_page.dart';
import '../../../penna/ui/features/poses/poses_page.dart';
import '../../../penna/ui/features/settings/settings_agent_sections.dart'
    show AbilitySection, PresetSection, QuickActionSection;
import '../../../penna/ui/features/settings/settings_app_section.dart'
    show PennaChatOptions;
import '../../../penna/ui/features/settings/settings_extension_sections.dart'
    show McpSection, SkillsSection;
import '../../../penna/ui/features/settings/settings_llm_section.dart'
    show LlmSection, llmSectionMaxWidth, WorkbenchSearchSettings;
import '../../../penna/ui/features/settings/settings_local_section.dart'
    show LocalSection;
import '../../../penna/ui/features/settings/settings_soul_section.dart'
    show ExperimentalSection;
import '../../../penna/ui/features/settings/settings_translate_section.dart'
    show TranslateSection;
import '../../../penna/ui/features/studio/chat_pane.dart';
import '../../../penna/ui/features/studio/prompt_pane.dart';
import '../../../penna/ui/features/studio/right_bar.dart';
import '../../../penna/l10n/l10n.dart' as penna_l10n;
import '../../../penna/ui/features/studio/studio_view_model.dart';
import 'comfyui_agent_session.dart';
import 'comfyui_frontend_converter.dart';
import 'comfyui_workbench_agent.dart';
import 'comfyui_workbench_bot_server.dart';
import 'comfyui_workflow_match.dart';
import '../../../penna/core/harness/providers/grok_auth.dart' show grokAccessToken;
import 'comfyui_workbench_image_menu.dart';
import 'comfyui_workbench_penna_bridge.dart';
import 'comfyui_workbench_resize.dart';
import 'comfyui_workbench_prompt_controller.dart';
import 'comfyui_workbench_ui.dart';

part 'comfyui_workbench_panels.dart';
part 'comfyui_workbench_shell.dart';
part 'comfyui_workbench_form.dart';
part 'comfyui_workbench_blocks.dart';
part 'comfyui_workbench_draft.dart';
part 'comfyui_workbench_settings.dart';
part 'comfyui_workbench_online.dart';
part 'comfyui_workbench_blocks_page.dart';
part 'comfyui_workbench_lora_combos_page.dart';
part 'comfyui_workbench_combo_effects.dart';
part 'comfyui_workbench_workflow_loras.dart';
part 'comfyui_workbench_lora_picker.dart';
part 'comfyui_workbench_knowledge.dart';
part 'comfyui_workbench_lab.dart';
part 'comfyui_workbench_import.dart';
part 'comfyui_workbench_result.dart';
part 'comfyui_workbench_compare.dart';
part 'comfyui_workbench_control.dart';
part 'comfyui_workbench_control_center.dart';
part 'comfyui_workbench_control_help.dart';
part 'comfyui_workbench_control_references.dart';
part 'comfyui_workbench_control_adaptation.dart';
part 'comfyui_workbench_dual_pass.dart';
part 'comfyui_workbench_gallery.dart';
part 'comfyui_workbench_wof_gallery.dart';
part 'comfyui_workbench_gallery_sources.dart';
part 'comfyui_workbench_statistics.dart';
part 'comfyui_workbench_obfuscation.dart';
part 'comfyui_workbench_lens.dart';
part 'comfyui_workbench_combo_groups.dart';

const _workbenchCanvasColor = WorkbenchTokens.canvas;
const _workbenchControlShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(WorkbenchTokens.controlRadius)),
);

class ComfyUIWorkbenchApp extends StatelessWidget {
  const ComfyUIWorkbenchApp({
    super.key,
    required this.store,
    this.workbenchKey,
    this.locale,
    this.agentSessionFactory = ComfyUIAgentSession.start,
    this.agentModelStore,
    this.httpOverrides,
    this.prepareOnline,
    this.frontendConverter = convertComfyUIEditorWorkflow,
  });

  final ComfyUIWorkbenchStore store;
  final GlobalKey<ComfyUIWorkbenchState>? workbenchKey;
  final Locale? locale;
  final ComfyUIAgentSessionFactory agentSessionFactory;
  final ComfyUIAgentModelStore? agentModelStore;
  final ComfyUIWorkbenchHttpOverrides? httpOverrides;
  final Future<void> Function()? prepareOnline;
  final ComfyUIFrontendConverter frontendConverter;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) => context.l10n.wbTitle,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: locale,
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Geist',
        fontFamilyFallback: const ['HarmonyOS Sans SC'],
        colorScheme: ColorScheme.fromSeed(
          seedColor: WorkbenchTokens.accent,
          primary: WorkbenchTokens.accent,
          onPrimary: Colors.white,
          surface: WorkbenchTokens.card,
          surfaceContainerLowest: WorkbenchTokens.card,
          surfaceContainerLow: const Color(0xFFF9FAFB),
          surfaceContainer: _workbenchCanvasColor,
          surfaceContainerHighest: WorkbenchTokens.controlBg,
          onSurface: WorkbenchTokens.ink,
          onSurfaceVariant: WorkbenchTokens.muted,
          outline: WorkbenchTokens.faint,
          outlineVariant: WorkbenchTokens.border,
          error: WorkbenchTokens.danger,
        ),
        scaffoldBackgroundColor: _workbenchCanvasColor,
        dividerTheme: const DividerThemeData(
          color: WorkbenchTokens.border,
          thickness: 1,
          space: 1,
        ),
        cardTheme: CardThemeData(
          color: WorkbenchTokens.card,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WorkbenchTokens.cardRadius),
            side: const BorderSide(color: WorkbenchTokens.border),
          ),
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: WorkbenchTokens.card,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WorkbenchTokens.cardRadius),
            side: const BorderSide(color: WorkbenchTokens.border),
          ),
        ),
        sliderTheme: const SliderThemeData(
          trackHeight: 3,
          activeTrackColor: WorkbenchTokens.accent,
          inactiveTrackColor: WorkbenchTokens.border,
          thumbColor: WorkbenchTokens.accent,
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
          overlayShape: RoundSliderOverlayShape(overlayRadius: 12),
        ),
        inputDecorationTheme: const InputDecorationTheme(
          isDense: true,
          filled: true,
          fillColor: WorkbenchTokens.card,
          floatingLabelBehavior: FloatingLabelBehavior.never,
          contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(
              Radius.circular(WorkbenchTokens.controlRadius),
            ),
            borderSide: BorderSide(color: WorkbenchTokens.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.all(
              Radius.circular(WorkbenchTokens.controlRadius),
            ),
            borderSide: BorderSide(color: WorkbenchTokens.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.all(
              Radius.circular(WorkbenchTokens.controlRadius),
            ),
            borderSide: BorderSide(color: WorkbenchTokens.accent, width: 1.2),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            elevation: 0,
            shape: _workbenchControlShape,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            backgroundColor: WorkbenchTokens.card,
            foregroundColor: WorkbenchTokens.ink,
            side: const BorderSide(color: WorkbenchTokens.border),
            shape: _workbenchControlShape,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: WorkbenchTokens.muted,
            shape: _workbenchControlShape,
            minimumSize: const Size(0, 30),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          ),
        ),
      ),
      home: ComfyUIWorkbench(
        key: workbenchKey,
        store: store,
        agentSessionFactory: agentSessionFactory,
        agentModelStore: agentModelStore,
        httpOverrides: httpOverrides,
        prepareOnline: prepareOnline,
        frontendConverter: frontendConverter,
      ),
    );
  }
}

class ComfyUIWorkbench extends StatefulWidget {
  const ComfyUIWorkbench({
    super.key,
    required this.store,
    required this.agentSessionFactory,
    this.agentModelStore,
    this.httpOverrides,
    this.prepareOnline,
    required this.frontendConverter,
  });

  final ComfyUIWorkbenchStore store;
  final ComfyUIAgentSessionFactory agentSessionFactory;
  final ComfyUIAgentModelStore? agentModelStore;
  final ComfyUIWorkbenchHttpOverrides? httpOverrides;
  final Future<void> Function()? prepareOnline;
  final ComfyUIFrontendConverter frontendConverter;

  @override
  ComfyUIWorkbenchState createState() => ComfyUIWorkbenchState();
}

class ComfyUIWorkbenchState extends State<ComfyUIWorkbench> {
  static const _defaultModels = ComfyUIAnimaModels(
    diffusionModel: 'anima_baseV10.safetensors',
    textEncoder: 'qwen_3_06b_base.safetensors',
    vae: 'qwen_image_vae.safetensors',
  );

  late final _generation = ComfyUIGenerationService(
    taskDirectory: widget.store.taskDirectory,
    resolveLocalOutputPath: _resolveComfyOutputPath,
  );
  late final _agentModelStore =
      widget.agentModelStore ?? ComfyUIAgentModelStore(widget.store.directory);
  final _agentKey = GlobalKey<ComfyUIWorkbenchAgentState>();
  final _agentPanelDropKey = GlobalKey();
  final _agentTrigger = FocusNode(debugLabel: 'workbench-prompt-agent');
  final _connectionMenu = MenuController();
  final _connectionTooltip = GlobalKey<TooltipState>();
  final _agentClose = FocusNode(debugLabel: 'workbench-agent-close');
  final _editorScroll = ScrollController();
  final _address = TextEditingController();
  late final _positive = WorkbenchPromptController(
    onTriggerChanged: () {
      if (mounted && !_shuttingDown) {
        _edit(() {});
      }
    },
  );
  final _positiveScroll = ScrollController();
  final _negativeScroll = ScrollController();
  final _triggerTokens = <WorkbenchTriggerToken>[];
  final _roles = <ComfyUIPromptRole>[];
  final _rolePrompts = <String, WorkbenchPromptController>{};
  _PromptBlockEdit? _blockUndo;
  String _globalInstructions = '';
  ComfyUIWorkFilter? _galleryFilter;
  (int, String)? _requestedGalleryFolder;
  ComfyUIGalleryFolders _galleryFolders = const ComfyUIGalleryFolders();
  Map<String, ComfyUIFolderImage> _folderImages = {};
  Future<void>? _folderIndexWarmup;
  int _folderScanId = 0, _inaccessibleFolders = 0;
  bool _folderScanning = false, _foldersScanned = false;
  late final _chatStore = ComfyUIChatStore(widget.store.directory);
  Map<String, double> _panelWidths = {};
  late final _thumbCache = ComfyUIGalleryThumbCache(
    Directory(p.join(widget.store.directory.path, 'thumb-cache')),
    enabled: Platform.environment['FLUTTER_TEST'] != 'true',
  );
  ComfyUIWorks _works = ComfyUIWorks(const []);
  ComfyUIWorks? _scanningWorks;
  int _fileScan = 0;
  bool _workFilesLoading = false;
  bool _shuttingDown = false;
  WorkbenchControl? _control;
  final _controlCenter = _ControlCenter();
  Timer? _draftSaveTimer;
  String? _savedDraft;
  bool _draftLoaded = false;
  late AppLocalizations _formLocale;
  final _referenceDrafts = <String, Map<String, String>>{};
  Map<String, dynamic> _workflowDefinitions = {};
  String? _definitionsKey;
  String? _requestedDefinitionsKey;
  ComfyUIApiService? _workflowSchemaApi;
  int _formDraftVersion = 0;
  bool _negativeTab = false;
  bool _appendRoles = false;
  bool _samplerExpanded = false;
  final _negative = WorkbenchPromptController();
  final _width = TextEditingController(text: '512');
  final _height = TextEditingController(text: '512');
  final _steps = TextEditingController(text: '30');
  final _cfg = TextEditingController(text: '4');
  final _seed = TextEditingController(text: '0');
  final _loras = <_WorkbenchLoraDraft>[];
  final _workflowLoraEdits =
      <ComfyUIWorkflowLoraKey, ComfyUIWorkflowLoraEdit>{};
  WorkflowTemplate? _triggerBranchTemplate;
  bool? _triggerBranchReview;
  Set<String> _triggerBranchNodes = const {};
  WorkflowTemplate? _loraGraphTemplate;
  List<ComfyUIWorkflowLoraGroup> _loraGraphGroups = const [];
  List<ComfyUIWorkflowLoraTarget> _loraGraphTargets = const [];
  late ComfyUIWorkbenchSettings _settings;
  ComfyUIWorkbenchCatalog? _catalog;
  ComfyUILoraPreviews? _loraPreviews;
  ComfyUILoraFingerprintIndex _loraFingerprints = ComfyUILoraFingerprintIndex();
  final _knowledgeRevision = ValueNotifier<int>(0);
  late final _knowledge=LoraKnowledge(widget.store.directory);
  final _loraPickerMemory = _LoraPickerMemory();
  List<ComfyUIWorkbenchWorkflow> _workflows = [];
  WorkflowTemplate? _imported;
  bool _importing = false;
  List<ComfyUIGenerationRecord> _gallery = [];
  final List<ComfyUIGenerationRecord> _sessionHistory = [];
  final _obfuscationKey = GlobalKey<_WorkbenchObfuscationPageState>();
  final _pendingObfuscationInputs =
      <({String name, Uint8List bytes, String? path})>[];
  String? _selectedResultId;
  ComfyUIGenerationRecord? _canvasRecord;
  bool _viewingLiveTask = true;
  ComfyUIGenerationRecord? _compareAnchor;
  final _experiment = <String, ComfyUIGenerationRecord>{};
  final _trialResults = <String>{};
  _HistoryPair? _historyPair;
  final _validatedAdaptations = <String, _PublishedControlAdaptation>{};
  bool _dualPassEnabled = false;
  int _activePass = 0;
  bool _samePrompts = false;
  Color _pass2BgColor = const Color(0xFFF3F6FC);
  String? _pass2InputSlotId;
  final Map<int, _WorkbenchPassSnapshot> _passSnapshots = {};
  final Map<String, Map<String, Object?>> _workflowMemory = {};
  ({
    ComfyUITextToImageParameters params,
    String? presetId,
    String? presetVersion,
    bool keepAgent,
    String? pass2InputSlotId,
  })?
  _pendingPass2;
  final List<_QueuedGenerationRequest> _generationQueue = [];
  int _nextQueueSeq = 1;
  bool _queuePanelCollapsed = false;
  _QueuedGenerationRequest? _activeQueueRequest;
  ComfyUIGenerationRecord? _pass1Record;
  ComfyUIGenerationRecord? _pass2Record;
  _DualCanvasMode _dualCanvasMode = _DualCanvasMode.split;
  double _splitRatio = 0.5;
  bool _splitLocked = false;
  Set<String> _favorites = {};
  ComfyUIGenerationTask? _task;
  ComfyUIGenerationRecord? _record;
  ComfyUIProgress? _progress;
  Uint8List? _livePreview;
  StreamSubscription<ComfyUIGenerationRecord>? _updates;
  StreamSubscription<ComfyUIProgress>? _progressUpdates;
  StreamSubscription<Uint8List>? _previewUpdates;
  String? _presetId;
  String _checkpoint = '';
  String _diffusionModel = '';
  String _textEncoder = '';
  String _vae = '';
  String _sampler = 'er_sde';
  String _scheduler = 'simple';
  String? _error;
  bool _loading = true;
  bool _connecting = false;
  bool _connectionProbeFailed = false;
  bool _usesDiffusionModels = true;
  bool _randomSeed = true;
  bool _imageReview = false;
  int _activeSamplerIndex = 0;
  final Map<String, Map<String, Object?>> _samplerDrafts = {};
  bool _cancelling = false;
  bool _galleryOpen = false;
  final _galleryMemory = _WorkbenchGalleryMemory();
  bool _statisticsOpen = false;
  bool _blocksOpen = false;
  int _blocksRevision = 0;
  bool _loraCombosOpen = false;
  int _loraCombosRevision = 0;
  WorkbenchPreviewPickTarget? _galleryPreviewTarget;
  bool _onlineOpen = false;
  bool _onlineVisited = false;
  bool _obfuscationOpen = false;
  bool _obfuscationVisited = false;
  bool _layoutOpen = false;
  bool _mangaOpen = false;
  bool _charactersOpen = false;
  bool _posesOpen = false;
  bool _localOpen = false;
  bool _archiveOpen = false;
  bool _notebookOpen = false;
  Future<void>? _onlineInitialization;
  ({WorkbenchPromptController controller, String? role})? _lastBlockTarget;
  _WorkbenchBlockTarget? _libraryTarget;
  bool _settingsOpen = false;
  SettingsPageId _settingsPage = SettingsPageId.models;
  _WorkbenchSettingsTab _settingsTab = _WorkbenchSettingsTab.llm;
  bool _settingsDirty = false;
  String? _systemProxy;
  Future<void>? _proxyDetection;
  ComfyUIWorkbenchPreferences _preferences =
      const ComfyUIWorkbenchPreferences();
  String? _settingsModelLabel;
  bool _editorOpen = false;
  bool? _manualEditorOpen;
  final _lastRecipeByScope = <String, String>{};

  void _toggleEditor(bool open) {
    final remember = open || !_historyOpen;
    if (remember && _loading) _manualEditorOpen = open;
    final save = remember && !_loading && _preferences.editorOpen != open;
    _edit(() {
      _editorOpen = open;
      _historyOpen = false;
      if (save) _preferences = _preferences.copyWith(editorOpen: open);
    });
    if (save) {
      unawaited(widget.store.savePreferences(_preferences).catchError((Object _) {}));
    }
  }

  bool _agentOpen = true;
  bool _navigationExpanded = false;
  bool _historyOpen = false;
  int _centerTab = 0;
  late final PennaWorkbenchBridge _penna = PennaWorkbenchBridge(
    archiveLookup: _agentArchiveLookup,
    enableNetworkLookup:
        Platform.environment['FLUTTER_TEST'] != 'true' &&
        widget.agentSessionFactory == ComfyUIAgentSession.start,
  )..addListener(_onPennaChanged);
  late final WorkbenchBotServer _botServer = WorkbenchBotServer(
    _createBotHost(),
    sendOriginal: () => _preferences.botSendOriginal,
  )..addListener(_onBotServerChanged);
  late final _clipboardHistoryPaste = ClipboardHistoryPaste(
    onFallbackPaste: () {
      if (mounted && _obfuscationOpen && !_settingsOpen) {
        _obfuscationKey.currentState?.pasteFromClipboardShortcut();
      }
    },
  );

  bool get _active => _task != null;
  bool get _hasConnection =>
      !_connecting &&
      !_connectionProbeFailed &&
      _catalog?.url == normalizeComfyUIBaseUrl(_address.text);
  ComfyUIWorkbenchPreset? get _preset =>
      _settings.presets.where((item) => item.id == _presetId).firstOrNull;

  @override
  void initState() {
    super.initState();
    _clipboardHistoryPaste.register();
    _settings = ComfyUIWorkbenchSettings(
      serverUrl: widget.store.defaultServerUrl,
    );
    _address.text = _settings.serverUrl;
    for (final controller in [
      _positive,
      _negative,
      _width,
      _height,
      _steps,
      _cfg,
      _seed,
    ]) {
      controller.addListener(_scheduleDraftSave);
    }
    unawaited(_open());
    unawaited(_listenControl());
    unawaited(_checkDshPair());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    setCurrentL10nLocale(Localizations.localeOf(context));
    _formLocale = context.l10n;
  }

  void _onPennaChanged() {
    if (mounted && !_shuttingDown) {
      setState(() {});
    }
  }

  void _onBotServerChanged() {
    if (mounted && !_shuttingDown) {
      setState(() {});
    }
  }

  Future<void> _applyBotServerPolicy() async {
    var prefs = _preferences;
    if (prefs.botGatewayEnabled && prefs.botGatewayToken.trim().isEmpty) {
      prefs = prefs.copyWith(
        botGatewayToken: WorkbenchBotServer.generateToken(),
      );
      _edit(() => _preferences = prefs);
      try {
        await widget.store.savePreferences(prefs);
      } catch (_) {}
    }
      await _botServer.applyPolicy(
      enabled: prefs.botGatewayEnabled,
      port: prefs.botGatewayPort,
      token: prefs.botGatewayToken,
      maxWidth: prefs.botMaxWidth,
      maxHeight: prefs.botMaxHeight,
      maxQueue: prefs.botMaxQueue,
      allowReverse: prefs.botAllowReverse,
      allowSavePrompt: prefs.botAllowSavePrompt,
    );
  }

  void _hydrateLoraPickerMemory(ComfyUIWorkbenchPreferences prefs) {
    _loraPickerMemory
      ..folder = prefs.loraPickerFolder
      ..sortLatest = prefs.loraPickerSortLatest
      ..width = prefs.loraPickerWidth
      ..height = prefs.loraPickerHeight
      ..expanded.clear()
      ..expanded.addAll(prefs.loraPickerExpanded);
  }

  void _updateWorkbenchPreferences(
    ComfyUIWorkbenchPreferences Function(ComfyUIWorkbenchPreferences) mutate,
  ) {
    final next = mutate(_preferences);
    _edit(() => _preferences = next);
    unawaited(widget.store.savePreferences(next).catchError((Object _) {}));
  }

  void _toggleLoraFavorite(String path) {
    final id = comfyUIWorkflowLoraIdentity(path);
    if (id.isEmpty) return;
    _updateWorkbenchPreferences((prefs) {
      final favs = prefs.loraFavoriteIds.toSet();
      if (!favs.add(id)) favs.remove(id);
      return prefs.copyWith(loraFavoriteIds: favs.toList(growable: false));
    });
  }

  void _persistLoraPickerMemory() {
    _updateWorkbenchPreferences(
      (prefs) => prefs.copyWith(
        loraPickerFolder: _loraPickerMemory.folder,
        clearLoraPickerFolder: _loraPickerMemory.folder == null,
        loraPickerSortLatest: _loraPickerMemory.sortLatest,
        loraPickerExpanded: _loraPickerMemory.expanded.toList(growable: false),
        loraPickerWidth: _loraPickerMemory.width,
        loraPickerHeight: _loraPickerMemory.height,
      ),
    );
  }

  ({ComfyUITextToImageParameters? params, String? error})
  _withIsolatedComboLoras(
    ComfyUITextToImageParameters base,
    ComfyUILoraCombo combo, {
    required bool requireTargetNode,
  }) {
    final active = [
      for (final lora in combo.loras)
        if (lora.active && lora.name.trim().isNotEmpty) lora,
    ];
    final template = base.importedWorkflow;
    if (template == null) {
      return (
        params: _applyPassOverrides(
          base,
          overrideLoras: [
            for (final lora in active)
              ComfyUILora(
                name: _resolveCatalogLoraName(lora.name),
                modelStrength: lora.modelStrength,
                clipStrength: lora.clipStrength,
                active: true,
              ),
          ],
          overrideWorkflowLoraEdits: const [],
        ),
        error: null,
      );
    }
    final branch = comfyUIOutputBranch(
      template.workflowJson,
      template.outputSlots.single.nodeId,
    );
    final groups = comfyUIWorkflowLoraGroups(branch);
    final targets = comfyUIWorkflowLoraTargets(branch);
    final firstNode = targets.firstOrNull?.node;
    if (firstNode == null) {
      if (requireTargetNode) {
        return (params: null, error: '当前工作流没有可用的 LoRA 加载节点');
      }
      return (params: base, error: null);
    }
    final removedEdits = [
      for (final g in groups)
        for (final item in g.entries)
          ComfyUIWorkflowLoraEdit(
            templateId: template.id,
            version: '${template.version}',
            key: item.key,
            removed: true,
          ),
    ];
    final injectedLoras = [
      for (final lora in active)
        ComfyUILora(
          name: _resolveCatalogLoraName(lora.name),
          modelStrength: lora.modelStrength,
          clipStrength: lora.clipStrength,
          workflowNode: firstNode,
          active: true,
        ),
    ];
    return (
      params: _applyPassOverrides(
        base,
        overrideLoras: injectedLoras,
        overrideWorkflowLoraEdits: removedEdits,
      ),
      error: null,
    );
  }

  WorkbenchBotHost _createBotHost() => WorkbenchBotHost(
    comfyConnected: () => _hasConnection,
    pass1WorkflowName: () => _dualPassEnabled
        ? _passDisplayName(0)
        : (_imported?.name ?? (_usesDiffusionModels ? 'Diffusion' : 'Checkpoint')),
    pass2WorkflowName: () => _hasPass2Snapshot ? _passDisplayName(1) : null,
    pass2Ready: () => _hasPass2Snapshot,
    defaultWidth: () => int.tryParse(_width.text.trim()) ?? 1024,
    defaultHeight: () => int.tryParse(_height.text.trim()) ?? 1536,
    queuePending: () => _generationQueue.length + (_active ? 1 : 0),
    queueRunning: () => _active,
    sizePresets: () => const [
      (label: '竖版 1024×1536', width: 1024, height: 1536),
      (label: '横版 1536×1024', width: 1536, height: 1024),
      (label: '宽屏 1920×832', width: 1920, height: 832),
      (label: '长竖 832×1920', width: 832, height: 1920),
      (label: '竖版 832×1216', width: 832, height: 1216),
      (label: '方图 1024×1024', width: 1024, height: 1024),
    ],
    listWorkflows: () {
      final pass1Key = _dualPassEnabled
          ? (_activePass == 0
                ? _workflowSelection
                : (_passSnapshots[0]?.imported == null
                      ? null
                      : comfyUIWorkflowKey(_passSnapshots[0]!.imported!)))
          : _workflowSelection;
      final pass2Key = _hasPass2Snapshot
          ? (_dualPassEnabled && _activePass == 1
                ? _workflowSelection
                : (_passSnapshots[1]?.imported == null
                      ? null
                      : comfyUIWorkflowKey(_passSnapshots[1]!.imported!)))
          : null;
      return [
        for (final item in _workflows)
          () {
            final t = item.template;
            final key = comfyUIWorkflowKey(t);
            final branch = t.outputSlots.isEmpty
                ? const <String, dynamic>{}
                : comfyUIOutputBranch(
                    t.workflowJson,
                    t.outputSlots.single.nodeId,
                  );
            final loraNodes = [
              for (final target in comfyUIWorkflowLoraTargets(branch))
                target.node,
            ];
            final mem = key == _workflowSelection
                ? {
                    'width': int.tryParse(_width.text.trim()) ?? 1024,
                    'height': int.tryParse(_height.text.trim()) ?? 1536,
                    'steps': _steps.text.trim(),
                    'cfg': _cfg.text.trim(),
                    'sampler': _sampler,
                    'scheduler': _scheduler,
                    'loras_count': _loras.length,
                  }
                : _workflowMemory[key] == null
                ? null
                : {
                    if (_workflowMemory[key]!['width'] != null)
                      'width': _workflowMemory[key]!['width'],
                    if (_workflowMemory[key]!['height'] != null)
                      'height': _workflowMemory[key]!['height'],
                    if (_workflowMemory[key]!['steps'] != null)
                      'steps': _workflowMemory[key]!['steps'],
                    if (_workflowMemory[key]!['cfg'] != null)
                      'cfg': _workflowMemory[key]!['cfg'],
                    if (_workflowMemory[key]!['sampler'] != null)
                      'sampler': _workflowMemory[key]!['sampler'],
                    if (_workflowMemory[key]!['scheduler'] != null)
                      'scheduler': _workflowMemory[key]!['scheduler'],
                    if (_workflowMemory[key]!['loras'] is List)
                      'loras_count':
                          (_workflowMemory[key]!['loras'] as List).length,
                  };
            return (
              key: key,
              id: t.id,
              name: t.name,
              version: t.version,
              usesDiffusionModels: _usesDiffusionModels,
              slots: [for (final s in t.parameterSlots) s.id],
              loraNodes: loraNodes,
              isCurrentPass1: key == pass1Key,
              isCurrentPass2: key == pass2Key,
              remembered: mem,
            );
          }(),
      ];
    },
    loadLoraCombos: widget.store.loadLoraCombos,
    savePrompt: ({required title, required text, String category = 'QQBot'}) {
      final archive = _penna.archive;
      if (archive == null) return null;
      return archive.add(
        text: text,
        title: title,
        category: category,
        kind: archivePrompt,
      );
    },
    reversePrompt: ({
      required mode,
      required bytes,
      required filename,
      String? model,
    }) async {
      final local = _penna.local;
      if (local == null) {
        return (text: null, model: null, error: '本地反推未初始化');
      }
      final sep = Platform.pathSeparator;
      final tmp = await Directory.systemTemp.createTemp('ly-bot-rev-');
      try {
        final safeName = filename.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final file = File('${tmp.path}$sep$safeName');
        await file.writeAsBytes(bytes, flush: true);
        final att = Attachment.saved(
          name: safeName,
          file: file.path,
          mime: safeName.toLowerCase().endsWith('.webp')
              ? 'image/webp'
              : safeName.toLowerCase().endsWith('.jpg') ||
                    safeName.toLowerCase().endsWith('.jpeg')
              ? 'image/jpeg'
              : 'image/png',
        );
        return await local.reverseForBot(mode, model ?? '', att);
      } finally {
        try {
          await tmp.delete(recursive: true);
        } catch (_) {}
      }
    },
    submitGeneration: (req) {
      if (_shuttingDown || !_hasConnection) {
        return (jobId: null, done: null, error: 'ComfyUI 未连接', statusCode: 503);
      }
      try {
        ComfyUITextToImageParameters pass1;
        if (req.workflowKey case final wfKey?) {
          final resolved = _parametersForBotWorkflow(
            wfKey,
            resolveSeed: true,
            overridePositive: req.positive,
            overrideNegative: req.negative,
          );
          if (resolved == null) {
            return (
              jobId: null,
              done: null,
              error: '未找到工作流 $wfKey',
              statusCode: 404,
            );
          }
          pass1 = resolved;
        } else {
          pass1 = _dualPassEnabled
              ? _parametersForPass(
                  0,
                  resolveSeed: true,
                  overridePositive: req.positive,
                  overrideNegative: req.negative,
                )
              : _applyPassOverrides(
                  _parameters(resolveSeed: true),
                  overridePositive: req.positive,
                  overrideNegative: req.negative,
                );
        }
        pass1 = _applyPassOverrides(
          pass1,
          overrideWidth: req.width,
          overrideHeight: req.height,
        );
        if (req.combo case final combo?) {
          final replaced = _withIsolatedComboLoras(
            pass1,
            combo,
            requireTargetNode: true,
          );
          if (replaced.error != null || replaced.params == null) {
            return (
              jobId: null,
              done: null,
              error: replaced.error ?? '替换 LoRA 组合失败',
              statusCode: 400,
            );
          }
          pass1 = replaced.params!;
        }
        ComfyUITextToImageParameters? pass2;
        if (req.dualPass) {
          if (req.pass2WorkflowKey case final wf2Key?) {
            final resolved2 = _parametersForBotWorkflow(
              wf2Key,
              resolveSeed: true,
              overridePositive: req.positive,
              overrideNegative: req.negative,
            );
            if (resolved2 == null) {
              return (
                jobId: null,
                done: null,
                error: '未找到二采工作流 $wf2Key',
                statusCode: 404,
              );
            }
            pass2 = resolved2;
          } else {
            if (!_hasPass2Snapshot) {
              return (
                jobId: null,
                done: null,
                error: '工作台尚未配置二采工作流快照',
                statusCode: 400,
              );
            }
            pass2 = _parametersForPass(
              1,
              resolveSeed: true,
              forceFromSnapshot: !_dualPassEnabled && _passSnapshots[1] != null,
              overridePositive: req.positive,
              overrideNegative: req.negative,
            );
          }
          pass2 = _applyPassOverrides(
            pass2,
            overrideWidth: req.width,
            overrideHeight: req.height,
          );
          if (req.combo case final combo?) {
            final replaced2 = _withIsolatedComboLoras(
              pass2,
              combo,
              requireTargetNode: false,
            );
            if (replaced2.params != null) pass2 = replaced2.params!;
          }
        }
        final botCompleter = Completer<BotJobResult>();
        final seq = _nextQueueSeq;
        _enqueueGeneration(
          overridePass1Params: pass1,
          overridePass2Params: pass2,
          explicitNoPass2: !req.dualPass,
          botCompleter: botCompleter,
        );
        return (
          jobId: 'bot-job-$seq',
          done: botCompleter.future,
          error: null,
          statusCode: 200,
        );
      } catch (error) {
        return (
          jobId: null,
          done: null,
          error: error.toString(),
          statusCode: 400,
        );
      }
    },
  );

  bool get _leftDrawerOpen => _editorOpen || _historyOpen;

  Future<ComfyResult> _executeFromPenna(
    String prompt, {
    String? secondPrompt,
    Object? owner,
    ({int width, int height})? size,
  }) async {
    if (_shuttingDown || !mounted) {
      return (images: const <GeneratedImage>[], error: '工作台已关闭');
    }
    if (!_hasConnection) {
      return (
        images: const <GeneratedImage>[],
        error: '未连接到 ComfyUI，请先在左侧连接服务器',
      );
    }
    try {
      final template = _dualPassEnabled && _activePass == 1
          ? _passSnapshots[0]?.imported
          : _imported;
      if (template != null &&
          !template.parameterSlots.any((slot) => slot.id == 'positive')) {
        return (
          images: const <GeneratedImage>[],
          error: penna_l10n.tr('当前工作流没有正向提示词输入'),
        );
      }
      // Prompt content belongs to the submitting page, never to the focused tab.
      final completer = Completer<ComfyResult>();
      _enqueueGeneration(
        pennaCompleter: completer,
        pass1PositiveOverride: prompt,
        pass2PositiveOverride: secondPrompt,
        requestedWidth: size?.width,
        requestedHeight: size?.height,
      );
      return await completer.future;
    } catch (err) {
      return (images: const <GeneratedImage>[], error: err.toString());
    }
  }

  ComfyStatus _pennaComfyStatus() => (
    connected: _hasConnection,
    ms: 1,
    version: 'ComfyUI',
    error: _connectionProbeFailed ? 'ComfyUI 未连接' : null,
  );

  String _pennaFlowsForAgent() {
    final activeKey = _workflowSelection;
    final items = <String>[
      for (final wf in _workflows)
        '- ${wf.template.name}${comfyUIWorkflowKey(wf.template) == activeKey ? '(当前使用)' : ''}',
    ];
    if (items.isEmpty) {
      final modelName = _usesDiffusionModels ? _diffusionModel : _checkpoint;
      items.add('- 默认文生图(当前使用):${modelName.isEmpty ? '默认模型' : modelName}');
    }
    return items.join('\n');
  }

  String _pennaSettingsForAgent() =>
      'size=${_width.text}x${_height.text} steps=${_steps.text} '
      'cfg=${_cfg.text} sampler=$_sampler scheduler=$_scheduler';

  String _pennaDualPassSummary() {
    if (!_dualPassEnabled) return '';
    final p1 = _passDisplayName(0);
    final p2 = _passDisplayName(1);
    return '【当前双采工作流】一采：$p1；二采：$p2；'
        '提示词联动：${_samePrompts ? '同提示词锁定' : '独立一/二采提示词'}。';
  }

  ({String? flow, String? problem}) _pennaSwitchWorkflow(
    String wanted, {
    int pass = 1,
  }) {
    final target = wanted.trim().toLowerCase();
    if (target.isEmpty) return (flow: null, problem: '未指定工作流名称');
    final exact = _workflows
        .where((w) => w.template.name.toLowerCase() == target)
        .firstOrNull;
    final loose = _workflows
        .where((w) => w.template.name.toLowerCase().contains(target))
        .toList();
    final matched = exact ?? (loose.length == 1 ? loose.first : null);
    if (matched == null) {
      return (
        flow: null,
        problem: loose.length > 1
            ? '「$wanted」匹配到多个工作流'
            : '未找到名为「$wanted」的工作流',
      );
    }
    final targetPass = pass == 2 ? 1 : 0;
    if (targetPass == 1 && !_dualPassEnabled) _toggleDualPass(true);
    final prevPass = _activePass;
    if (_dualPassEnabled && prevPass != targetPass) {
      _switchActivePass(targetPass);
    }
    _chooseWorkflow(comfyUIWorkflowKey(matched.template));
    if (_dualPassEnabled && prevPass != targetPass) {
      _switchActivePass(prevPass);
    }
    return (flow: matched.template.name, problem: null);
  }

  ({List<String> changed, String? problem}) _pennaApplySet(
    String spec, {
    int pass = 1,
  }) {
    final changed = <String>[];
    final target = pass == 2 ? 1 : 0;
    final snapshot = target == _activePass ? null : _passSnapshots[target];
    final template = snapshot == null ? _imported : snapshot.imported;
    final Map<String, String> fields;
    try {
      fields = parseWorkbenchAgentSettings(
        spec,
        pass: pass,
        slots: template?.parameterSlots.map((s) => s.id).toSet(),
        samplers: _catalog?.samplers ?? const [],
        schedulers: _catalog?.schedulers ?? const [],
      );
    } on FormatException catch (error) {
      return (
        changed: changed,
        problem: penna_l10n.tr('参数无效或当前工作流不支持：{0}', [error.message]),
      );
    }
    if (fields['dual'] case final value?) {
      _toggleDualPass(const {'on', 'true', '1'}.contains(value.toLowerCase()));
    }
    if (target == 1 && !_dualPassEnabled) _toggleDualPass(true);
    final previous = _activePass;
    if (_dualPassEnabled && previous != target) _switchActivePass(target);
    try {
      for (final entry in fields.entries) {
        final v = entry.value;
        switch (entry.key) {
          case 'size':
            final dimensions = v.toLowerCase().split('x');
            _width.text = dimensions.first;
            _height.text = dimensions.last;
          case 'steps':
            _steps.text = v;
          case 'cfg':
            _cfg.text = v;
          case 'sampler':
            _edit(() => _sampler = v);
          case 'scheduler':
            _edit(() => _scheduler = v);
        }
        changed.add('${entry.key}=$v');
      }
    } finally {
      if (_dualPassEnabled && previous != target) _switchActivePass(previous);
    }
    return (changed: changed, problem: null);
  }

  Future<void> _open() async {
    try {
      await widget.store.directory.create(recursive: true);
      final saved = await widget.store.load();
      final gallery = await _generation.store.listCompleted();
      final favorites = await widget.store.loadFavorites();
      final workflows = await widget.store.loadWorkflows();
      final instructions = await widget.store.loadAgentInstructions();
      final panelWidths = await widget.store.loadPanelWidths();
      final galleryFolders = await widget.store.loadGalleryFolders();
      final loraDraft = await widget.store.loadWorkflowLoraDraft();
      final loraFingerprints = await widget.store.loadLoraFingerprints();
      final draft = await widget.store.loadGenerationDraft();
      final preferences = await widget.store.loadPreferences();
      if (!mounted) return;
      setState(() {
        _settings = saved;
        final pending = _manualEditorOpen;
        _manualEditorOpen = null;
        _preferences = pending == null
            ? preferences
            : preferences.copyWith(editorOpen: pending);
        if (!_historyOpen) _editorOpen = _preferences.editorOpen;
        if (pending != null && pending != preferences.editorOpen) {
          unawaited(widget.store.savePreferences(_preferences).catchError((Object _) {}));
        }
        _hydrateLoraPickerMemory(preferences);
        _address.text = saved.serverUrl;
        _presetId = saved.selectedPresetId;
        _workflows = workflows;
        _globalInstructions = instructions;
        _panelWidths = panelWidths;
        _galleryFolders = galleryFolders;
        _loraFingerprints = loraFingerprints;
        if (galleryFolders.roots.isNotEmpty) {
          _folderIndexWarmup = _restoreFolderIndex();
        }
        _restoreWorkflowMemoryMap(draft);
        if (saved.selectedPreset case final preset?) {
          _restore(preset.parameters, randomSeed: preset.randomSeed);
        } else if (workflows
                .where(
                  (item) =>
                      comfyUIWorkflowKey(item.template) ==
                      saved.selectedWorkflow,
                )
                .firstOrNull
            case final workflow?) {
          _activateWorkflow(workflow.template);
        }
        if (!_restoreSavedDraft(draft) &&
            _imported != null &&
            _workflowLoraDraftKey == loraDraft.selection) {
          for (final edit in loraDraft.edits) {
            _workflowLoraEdits[edit.key] = edit;
          }
        }
        _setGallery(gallery);
        _favorites = favorites;
        _selectedResultId = null;
        _loading = false;
        _draftLoaded = true;
      });
      _applyNetworkPolicy();
      unawaited(_applyBotServerPolicy());
      if (_preferences.proxy.enabled &&
          _preferences.proxy.mode == ProxyMode.auto) {
        unawaited(_detectWorkbenchProxy());
      }
      if (_galleryOpen || _statisticsOpen) _openWorkFiles();
      unawaited(
        _penna.initialize(
          store: widget.store,
          agentModelStore: _agentModelStore,
          executeHook: _executeFromPenna,
          stopHook: _cancel,
          statusHook: _pennaComfyStatus,
          flowsForAgentHook: _pennaFlowsForAgent,
          settingsForAgentHook: _pennaSettingsForAgent,
          switchWorkflowHook: _pennaSwitchWorkflow,
          applySetHook: _pennaApplySet,
          dualPassEnabledHook: () => _dualPassEnabled,
          samePromptsHook: () => _samePrompts,
          dualPassSummaryHook: _pennaDualPassSummary,
          initialDualPassEnabled: () => _dualPassEnabled,
          initialSamePrompts: () => _samePrompts,
          initialActivePass: () => _activePass,
          onEditingPassChanged: (pass) {
            if (_dualPassEnabled) _switchActivePass(pass - 1);
          },
          onNegativeDrafts: _receiveNegativeDrafts,
          onSamePromptsChanged: _toggleSamePrompts,
          onEnableDualPass: () => _toggleDualPass(true),
        ),
      );
      await _connect();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = context.l10n.wbSettingsError;
      });
    }
  }

  Future<void> _connect() async {
    if (_connecting || _loading) return;
    final entered = _address.text;
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      _applyNetworkPolicy();
      unawaited(_applyBotServerPolicy());
      final catalog = await ComfyUIWorkbenchCatalog.connect(entered);
      if (!mounted || _address.text != entered) return;
      if (_catalog != null && _catalog!.url != catalog.url) {
        _task?.stopTracking();
      }
      setState(() {
        if (_catalog?.url != catalog.url) {
          _loraPreviews = ComfyUILoraPreviews(catalog.url);
        }
        _catalog = catalog;
        _connectionProbeFailed = false;
        _address.text = catalog.url;
        _applyNetworkPolicy();
      unawaited(_applyBotServerPolicy());
        if (_presetId == null && _imported == null) _selectDefaults(catalog);
      });
      unawaited(_refreshWorkflowDefinitions());
      unawaited(_syncLoraFingerprints());
      await _saveSettings(
        ComfyUIWorkbenchSettings(
          serverUrl: catalog.url,
          selectedPresetId: _settings.selectedPresetId,
          selectedWorkflow: _workflowSelection,
          presets: _settings.presets,
        ),
      );
    } catch (_) {
      if (mounted && _address.text == entered) {
        setState(() => _connectionProbeFailed = true);
      }
    } finally {
      if (mounted) {
        setState(() => _connecting = false);
        if (_localAdaptationEndpoint() != null) {
          unawaited(_refreshApprovedControlAdaptations(
            _workflows.map((item) => item.template),
          ).catchError((Object _) {}));
        }
      }
    }
  }

  void _selectDefaults(ComfyUIWorkbenchCatalog catalog) {
    final listedAnima = catalog.diffusionModels.contains(
      _defaultModels.diffusionModel,
    );
    if (_checkpoint.isEmpty && _diffusionModel.isEmpty) {
      _usesDiffusionModels =
          catalog.diffusionModels.isNotEmpty || catalog.checkpoints.isEmpty;
    }
    if (_checkpoint.isEmpty) {
      _checkpoint = catalog.checkpoints.firstOrNull ?? '';
    }
    if (_diffusionModel.isEmpty) {
      _diffusionModel = listedAnima
          ? _defaultModels.diffusionModel
          : catalog.diffusionModels.firstOrNull ?? '';
    }
    if (_diffusionModel == _defaultModels.diffusionModel) {
      if (_textEncoder.isEmpty &&
          catalog.textEncoders.contains(_defaultModels.textEncoder)) {
        _textEncoder = _defaultModels.textEncoder;
      }
      if (_vae.isEmpty && catalog.vaes.contains(_defaultModels.vae)) {
        _vae = _defaultModels.vae;
      }
    }
    if (!catalog.samplers.contains(_sampler)) {
      _sampler = catalog.samplers.firstOrNull ?? _sampler;
    }
    if (!catalog.schedulers.contains(_scheduler)) {
      _scheduler = catalog.schedulers.firstOrNull ?? _scheduler;
    }
  }

  Future<void> _saveSettings(ComfyUIWorkbenchSettings next) async {
    final previous = _settings;
    setState(() => _settings = next);
    try {
      await widget.store.save(next);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        if (identical(_settings, next)) _settings = previous;
        _error = context.l10n.wbSettingsError;
      });
    }
  }

  void _restore(
    ComfyUITextToImageParameters params, {
    required bool randomSeed,
  }) {
    _imported = params.importedWorkflow;
    _workflowLoraEdits
      ..clear()
      ..addEntries(
        params.workflowLoraEdits.map((edit) => MapEntry(edit.key, edit)),
      );
    _usesDiffusionModels = params.anima != null;
    _checkpoint = params.checkpoint ?? '';
    final models = params.anima;
    _diffusionModel = models?.diffusionModel ?? '';
    _textEncoder = models?.textEncoder ?? '';
    _vae = models?.vae ?? '';
    _positive.clearFrozenBlocks();
    _positive.text = params.positive;
    _triggerTokens.clear();
    _negative.clearFrozenBlocks();
    _negative.text = params.negative;
    _negativeTab = !_hasSlot('positive') && _hasSlot('negative');
    _formDraftVersion++;
    _resetRolePrompts();
    _roles
      ..clear()
      ..addAll(params.roles);
    _appendRoles = params.appendRoles;
    if (_workflowSelection case final key?) {
      _referenceDrafts[key] = Map.of(params.referenceImages);
    }
    unawaited(_refreshWorkflowDefinitions());
    _width.text = params.width.toString();
    _height.text = params.height.toString();
    _steps.text = params.steps.toString();
    _cfg.text = params.cfg.toString();
    _sampler = params.sampler;
    _scheduler = params.scheduler;
    _seed.text = params.seed.toString();
    _randomSeed = randomSeed;
    _imageReview = params.imageReview ?? false;
    _activeSamplerIndex = 0;
    _samplerDrafts.clear();
    if (params.samplerOverrides.isNotEmpty) {
      for (final entry in params.samplerOverrides.entries) {
        _samplerDrafts[entry.key] = Map<String, Object?>.of(entry.value);
      }
      final samplers = _orderedWorkflowSamplers();
      if (samplers.length >= 2 &&
          _samplerDrafts.containsKey(samplers.first.nodeId)) {
        _applySamplerToForm(samplers.first);
      }
    }
    _replaceLoras(params.loras);
  }

  void _replaceLoras(List<ComfyUILora> values) {
    final old = _loras.toList();
    _loras
      ..clear()
      ..addAll(values.map(_WorkbenchLoraDraft.new));
    for (final lora in old) {
      _disposeLora(lora);
    }
  }

  void _disposeLora(_WorkbenchLoraDraft lora) {
    WidgetsBinding.instance.addPostFrameCallback((_) => lora.dispose());
  }

  ComfyUITextToImageParameters _parameters({
    required bool resolveSeed,
    bool strict = true,
  }) {
    final l10n = _formLocale;
    int integer(
      TextEditingController field,
      String label, {
      int fallback = 0,
    }) {
      final parsed = int.tryParse(field.text.trim());
      if (parsed != null) return parsed;
      if (!strict) return fallback;
      throw FormatException('$label · ${l10n.wbInvalidNumber}');
    }

    double decimal(
      TextEditingController field,
      String label, {
      double fallback = 1.0,
    }) {
      final value = double.tryParse(field.text.trim());
      if (value != null && value.isFinite) return value;
      if (!strict) return fallback;
      throw FormatException('$label · ${l10n.wbInvalidNumber}');
    }

    return ComfyUITextToImageParameters(
      importedWorkflow: _imported,
      imageReview: _imported != null && _hasSlot('image_review')
          ? _imageReview
          : null,
      checkpoint: _usesDiffusionModels && _imported == null
          ? null
          : _checkpoint,
      anima: _usesDiffusionModels || _imported != null
          ? ComfyUIAnimaModels(
              diffusionModel: _diffusionModel,
              textEncoder: _textEncoder,
              vae: _vae,
            )
          : null,
      positive: _effectivePositivePrompt(),
      negative: _negative.expandedText,
      roles: _roles,
      appendRoles: _appendRoles,
      referenceImages: _referenceDrafts[_workflowSelection] ?? const {},
      seed: !_hasSlot('seed')
          ? 0
          : _randomSeed
          ? (resolveSeed
                ? ComfyUITextToImage.randomSeed(_formSlot('seed')!)
                : int.tryParse(_seed.text.trim()) ?? 0)
          : integer(_seed, l10n.generation_seed, fallback: 0),
      width: integer(_width, l10n.wbWidth, fallback: 512),
      height: integer(_height, l10n.wbHeight, fallback: 512),
      steps: integer(_steps, l10n.wbSteps, fallback: 20),
      cfg: decimal(_cfg, l10n.wbCfg, fallback: 7.0),
      sampler: _sampler,
      scheduler: _scheduler,
      samplerOverrides: _buildSamplerOverrides(resolveSeed: resolveSeed),
      workflowLoraEdits: _imported == null
          ? const []
          : _workflowLoraEdits.values,
      usedBlockIds: {
        for (final block in _positive.frozenBlocks) block.id,
        for (final block in _negative.frozenBlocks) block.id,
        for (final ctrl in _rolePrompts.values)
          for (final block in ctrl.frozenBlocks) block.id,
      },
      loras: [
        for (final lora in _loras)
          if ((lora.workflowNode == null) == (_imported == null))
            ComfyUILora(
              name: lora.name,
              modelStrength: decimal(lora.modelWeight, l10n.wbModelWeight),
              clipStrength: decimal(lora.clipWeight, l10n.wbClipWeight),
              workflowNode: lora.workflowNode,
              active: lora.active,
              linkWeights: lora.linkWeights,
              group: lora.group,
              sha256: _loraFingerprints.hashFor(lora.name),
            ),
      ],
    );
  }

  void _moveLora(int from, int to) =>
      _edit(() => _loras.insert(to, _loras.removeAt(from)));

  // Comparison controls are transient and must not persist an editor draft.
  void _updateComparison(VoidCallback action) => setState(action);

  void _edit(VoidCallback action) {
    final wasGallery = _galleryOpen && !_settingsOpen;
    final wasOnline = _onlineOpen && !_settingsOpen;
    final wasObfuscation = _obfuscationOpen && !_settingsOpen;
    setState(action);
    if ((wasGallery && !(_galleryOpen && !_settingsOpen)) ||
        (wasOnline && !(_onlineOpen && !_settingsOpen)) ||
        (wasObfuscation && !(_obfuscationOpen && !_settingsOpen))) {
      PaintingBinding.instance.imageCache.clear();
    }
    _scheduleDraftSave();
  }

  ComfyUIAgentConfiguration? _agentConfiguration() {
    if (!_hasConnection ||
        _loading ||
        (_imported != null && !_hasSlot('positive'))) {
      return null;
    }
    try {
      final parameters = _dualPassEnabled
          ? _parametersForPass(0, resolveSeed: false)
          : _parameters(resolveSeed: false);
      final pass2Parameters = _dualPassEnabled
          ? _parametersForPass(1, resolveSeed: false)
          : null;
      final catalog = _catalog!;
      final preset = _preset;
      return ComfyUIAgentConfiguration(
        serverUrl: catalog.url,
        parameters: parameters,
        randomSeed: _randomSeed && _hasSlot('seed'),
        seedSlot: _formSlot('seed'),
        missingLoras: [
          for (final lora in parameters.loras)
            if (lora.active &&
                !_loraTargets.any(
                  (target) =>
                      target.node == lora.workflowNode && target.manager,
                ) &&
                !catalog.loras.contains(lora.name))
              lora.name,
        ],
        presetId: preset?.id,
        presetVersion: preset?.revision.toString(),
        presetName: preset?.name,
        pass2Parameters: pass2Parameters,
        samePrompts: _samePrompts,
      );
    } on FormatException {
      return null;
    }
  }

  String? _confirmAgent(
    ComfyUIAgentDraft draft,
    String positive,
    String negative, {
    String? pass2Positive,
    String? pass2Negative,
  }) {
    final configuration = _agentConfiguration();
    if (_shuttingDown ||
        _active ||
        configuration == null ||
        configuration.signature != draft.configuration.signature ||
        configuration.missingLoras.isNotEmpty) {
      return null;
    }
    try {
      final parameters = draft.resolve(positive, negative);
      if (parameters.effectivePositive.trim().isEmpty) return null;
      ComfyUITextToImage.build(parameters);
      if (configuration.pass2Parameters != null) {
        final p2Pos = configuration.samePrompts
            ? positive
            : (pass2Positive ?? positive);
        final p2Neg = configuration.samePrompts
            ? negative
            : (pass2Negative ?? negative);
        final pass2Params = draft.resolvePass2(p2Pos, p2Neg);
        if (pass2Params != null) {
          _pendingPass2 = (
            params: pass2Params,
            presetId: configuration.presetId,
            presetVersion: configuration.presetVersion,
            keepAgent: true,
            pass2InputSlotId: _pass2InputSlotId,
          );
          _pass1Record = null;
          _pass2Record = null;
        }
      } else {
        _pendingPass2 = null;
      }
      final task = _generation.start(
        serverUrl: configuration.serverUrl,
        parameters: parameters,
        source: ComfyUIGenerationSource.agent,
        presetId: configuration.presetId,
        presetVersion: configuration.presetVersion,
      );
      _observe(task, keepAgent: true, isPass2: false);
      return task.id;
    } catch (error) {
      _pendingPass2 = null;
      setState(() => _error = error.toString());
      return null;
    }
  }

  Future<({Uint8List bytes, String name})?> _readActiveCanvasImage() async {
    final record =
        _gallery.where((item) => item.taskId == _selectedResultId).firstOrNull ??
        (_canvasRecord?.taskId == _selectedResultId ? _canvasRecord : null) ??
        _works.items
            .map((work) => work.record)
            .where((item) => item.taskId == _selectedResultId)
            .firstOrNull;
    final path = record?.outputPath ?? _record?.outputPath;
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      if (await file.exists()) {
        return (bytes: await file.readAsBytes(), name: p.basename(path));
      }
    }
    final preview = _active ? _livePreview : null;
    if (preview != null && preview.isNotEmpty) {
      return (bytes: preview, name: 'preview.png');
    }
    return null;
  }

  void _savePanelWidths() {
    unawaited(
      widget.store.savePanelWidths(Map.of(_panelWidths)).catchError((
        Object error,
      ) {
        if (mounted && !_shuttingDown) {
          setState(() => _error = context.l10n.wbSettingsError);
        }
      }),
    );
  }

  String _describeQueuedRequest(
    ComfyUITextToImageParameters params,
    ComfyUITextToImageParameters? pass2Params,
  ) {
    final wfName = params.importedWorkflow?.name ??
        (params.anima != null ? 'Diffusion' : (params.checkpoint ?? 'Checkpoint'));
    final size = params.importedWorkflow != null &&
            !params.importedWorkflow!.parameterSlots.any((s) => s.id == 'width')
        ? ''
        : ' · ${params.width}×${params.height}';
    if (pass2Params != null) {
      final wf2 = pass2Params.importedWorkflow?.name ?? '二采';
      return '$wfName → $wf2$size';
    }
    return '$wfName$size';
  }

  void _startQueuedRequest(_QueuedGenerationRequest request) {
    if (_shuttingDown || _catalog == null) {
      request.pennaCompleter?.complete((
        images: const <GeneratedImage>[],
        error: '工作台不可用',
      ));
      request.botCompleter?.complete((
        images: const <BotJobImage>[],
        durationMs: null,
        error: '工作台不可用',
      ));
      return;
    }
    setState(() => _activeQueueRequest = request);
    if (request.pass2Params case final pass2?) {
      _pendingPass2 = (
        params: pass2,
        presetId: request.presetId,
        presetVersion: request.presetVersion,
        keepAgent: false,
        pass2InputSlotId: request.pass2InputSlotId,
      );
      _pass1Record = null;
      _pass2Record = null;
    } else {
      _pendingPass2 = null;
    }
    final task = _generation.start(
      serverUrl: _catalog!.url,
      parameters: request.params,
      referenceUploads: request.referenceUploads,
      firstPassTaskId: request.trialBase?.firstPassTaskId ?? request.labParent,
      presetId: request.presetId,
      presetVersion: request.presetVersion,
    );
    request.onStarted?.call(task);
    _observe(
      task,
      isPass2: false,
      pennaCompleter: request.pennaCompleter,
      botCompleter: request.botCompleter,
    );
  }

  /// Native admission shared by the workbench form and external control.
  void _submitNativeGeneration(_QueuedGenerationRequest request) {
    if (_active) {
      setState(() {
        _error = null;
        _generationQueue.add(request);
      });
      return;
    }
    _historyPair = null;
    _viewingLiveTask = true;
    _startQueuedRequest(request);
  }

  void _cancelNativeGeneration(_QueuedGenerationRequest request) {
    if (identical(_activeQueueRequest, request)) {
      _cancel();
      return;
    }
    if (!_generationQueue.contains(request)) return;
    setState(() => _generationQueue.remove(request));
    final done = request.botCompleter;
    if (done != null && !done.isCompleted) {
      done.complete((
        images: const <BotJobImage>[],
        durationMs: null,
        error: 'cancelled_before_submission',
      ));
    }
  }

  void _generate() => _enqueueGeneration();

  void _generateFromWorkspace() {
    void warn(String message) => setState(() => _error = message);
    final vm = _penna.vm;
    if (vm == null) return warn('提示词工作区尚未就绪');
    final prompts = vm.promptsForGeneration(vm.pageIndex);
    bool acceptsPrompt(int index) {
      final template = index == _activePass ? _imported : _passSnapshots[index]?.imported;
      return template == null || template.parameterSlots.any((slot) => slot.id == 'positive');
    }
    if (!acceptsPrompt(0)) return warn('当前工作流没有正向提示词输入');
    if (prompts.first.trim().isEmpty) return warn('请先在提示词工作区填写正面提示词');
    if (_dualPassEnabled && !_samePrompts && acceptsPrompt(1) &&
        (prompts.second?.trim().isEmpty ?? true)) {
      return warn('请填写工作区的二采提示词，或开启同提示词');
    }
    _enqueueGeneration(
      pass1PositiveOverride: prompts.first,
      pass2PositiveOverride: prompts.second,
    );
  }

  void _enqueueGeneration({
    Completer<ComfyResult>? pennaCompleter,
    String? pass1PositiveOverride,
    String? pass2PositiveOverride,
    int? requestedWidth,
    int? requestedHeight,
    ComfyUITextToImageParameters? overridePass1Params,
    ComfyUITextToImageParameters? overridePass2Params,
    bool explicitNoPass2 = false,
    Completer<BotJobResult>? botCompleter,
  }) {
    if (_shuttingDown || !_hasConnection) {
      pennaCompleter?.complete((
        images: const <GeneratedImage>[],
        error: '未连接到 ComfyUI',
      ));
      botCompleter?.complete((
        images: const <BotJobImage>[],
        durationMs: null,
        error: '未连接到 ComfyUI',
      ));
      return;
    }
    try {
      final preset = _preset;
      final ComfyUITextToImageParameters pass1Params;
      ComfyUITextToImageParameters? pass2Params;
      if (overridePass1Params != null) {
        pass1Params = overridePass1Params;
        pass2Params = explicitNoPass2 ? null : overridePass2Params;
        ComfyUITextToImage.build(pass1Params);
      } else if (_dualPassEnabled) {
        String? withPassBlocks(int pass, String? body) {
          if (body == null || _isLayoutPrompt(body)) return body;
          if (pass == _activePass) return _positive.withFrozenBlocks(body);
          final snap = _passSnapshots[pass];
          if (snap == null) return body;
          return WorkbenchPromptController.fromSnapshot(
            snap.positive,
            snap.positiveDocument,
            override: body,
          );
        }

        final first = _parametersForPass(
          0,
          resolveSeed: true,
          overridePositive: withPassBlocks(0, pass1PositiveOverride),
        );
        pass1Params = requestedWidth == null && requestedHeight == null
            ? first
            : _applyPassOverrides(
                first,
                overrideWidth: requestedWidth,
                overrideHeight: requestedHeight,
              );
        if (pass1Params.effectivePositive.trim().isEmpty &&
            (pass1Params.importedWorkflow == null ||
                pass1Params.importedWorkflow!.parameterSlots.any(
                  (s) => s.id == 'positive',
                ))) {
          throw FormatException(context.l10n.wbInvalidPrompt);
        }
        pass2Params = _parametersForPass(
          1,
          resolveSeed: true,
          overridePositive: _samePrompts
              ? pass1Params.positive
              : withPassBlocks(1, pass2PositiveOverride),
          overrideNegative: _samePrompts ? pass1Params.negative : null,
        );
        ComfyUITextToImage.build(pass1Params);
      } else {
        final base = _parameters(resolveSeed: true);
        pass1Params = pass1PositiveOverride == null
            ? base
            : _applyPassOverrides(
                base,
                overridePositive: _isLayoutPrompt(pass1PositiveOverride)
                    ? pass1PositiveOverride
                    : _effectivePositivePrompt(draft: pass1PositiveOverride),
                overrideWidth: requestedWidth,
                overrideHeight: requestedHeight,
              );
        if (_hasSlot('positive') &&
            pass1Params.effectivePositive.trim().isEmpty) {
          throw FormatException(context.l10n.wbInvalidPrompt);
        }
      }
      final request = _QueuedGenerationRequest(
        id: _nextQueueSeq++,
        label: _describeQueuedRequest(pass1Params, pass2Params),
        summary: pass1Params.effectivePositive.trim(),
        params: pass1Params,
        presetId: preset?.id,
        presetVersion: preset?.revision.toString(),
        pass2Params: pass2Params,
        pass2InputSlotId: _pass2InputSlotId,
        pennaCompleter: pennaCompleter,
        botCompleter: botCompleter,
      );
      _submitNativeGeneration(request);
    } catch (error) {
      if (!_active) _pendingPass2 = null;
      setState(() => _error = error.toString());
      pennaCompleter?.complete((
        images: const <GeneratedImage>[],
        error: error.toString(),
      ));
      botCompleter?.complete((
        images: const <BotJobImage>[],
        durationMs: null,
        error: error.toString(),
      ));
    }
  }

  void _observe(
    ComfyUIGenerationTask task, {
    bool keepAgent = false,
    bool isPass2 = false,
    Completer<ComfyResult>? pennaCompleter,
    Completer<BotJobResult>? botCompleter,
    BotJobImage? botPass1Image,
    int? botPass1DurationMs,
  }) {
    setState(() {
      _task = task;
      _record = task.current;
      _progress = null;
      _livePreview = null;
      _error = null;
      _cancelling = false;
      if (!keepAgent && !(_settingsOpen && _settingsTab == _WorkbenchSettingsTab.control)) {
        _clearPrimaryPages();
      }
    });
    _updates = task.updates.listen((event) {
      if (mounted && identical(_task, task)) setState(() => _record = event);
    });
    _progressUpdates = task.progress.listen((event) {
      if (mounted && identical(_task, task)) {
        setState(() => _progress = event);
        if (event.totalSteps > 0) {
          _penna.comfyRunner?.updateExternalProgress(
            (event.currentStep / event.totalSteps).clamp(0.0, 1.0),
          );
        }
      }
    });
    _previewUpdates = task.previews.listen((bytes) {
      if (mounted && identical(_task, task)) {
        setState(() => _livePreview = bytes);
      }
    });
    unawaited(
      _finish(
        task,
        isPass2: isPass2,
        pennaCompleter: pennaCompleter,
        botCompleter: botCompleter,
        botPass1Image: botPass1Image,
        botPass1DurationMs: botPass1DurationMs,
      ),
    );
  }

  Future<void> _finish(
    ComfyUIGenerationTask task, {
    required bool isPass2,
    Completer<ComfyResult>? pennaCompleter,
    Completer<BotJobResult>? botCompleter,
    BotJobImage? botPass1Image,
    int? botPass1DurationMs,
  }) async {
    ComfyUIGenerationRecord? result;
    try {
      result = await task.done;
      if (!mounted || _shuttingDown) {
        pennaCompleter?.complete((
          images: const <GeneratedImage>[],
          error: '生成已中断',
        ));
        if (botCompleter != null && !botCompleter.isCompleted) {
          botCompleter.complete((
            images: const <BotJobImage>[],
            durationMs: null,
            error: '生成已中断',
          ));
        }
        return;
      }
      setState(() {
        _record = result;
        if (result!.status == ComfyUIGenerationStatus.completed) {
          if (_viewingLiveTask) {
            _selectedResultId = result.taskId;
            _canvasRecord = result;
          }
          if (isPass2) {
            _pass2Record = result;
            if (_viewingLiveTask) {
              _dualCanvasMode = _DualCanvasMode.split;
            }
          } else if (_pendingPass2 != null) {
            _pass1Record = result;
            _pass2Record = null;
          }
          if (_activeQueueRequest?.trialBase case final base?) {
            _trialResults.add(result.taskId);
            _experiment[base.taskId] = base;
            _experiment[result.taskId] = result;
            if (_historyPair != null &&
                _historyPair == _activeQueueRequest?.trialPair) {
              _historyPair = (a: base, b: result);
              _viewingLiveTask = false;
            }
          }
          _sessionHistory
            ..removeWhere((item) => item.taskId == result!.taskId)
            ..insert(0, result);
          _setGallery([
            result,
            ..._gallery.where((item) => item.taskId != result!.taskId),
          ]);
        }
      });
      _agentKey.currentState?.updateTask(result);
      if (result.status == ComfyUIGenerationStatus.completed) {
        _foldersScanned = false;
        if (_galleryOpen || _statisticsOpen) {
          unawaited(_scanGalleryFolders());
        }
      }
    } catch (err) {
      if (mounted) setState(() => _error = context.l10n.wbSettingsError);
      pennaCompleter?.complete((
        images: const <GeneratedImage>[],
        error: err.toString(),
      ));
      if (botCompleter != null && !botCompleter.isCompleted) {
        botCompleter.complete((
          images: const <BotJobImage>[],
          durationMs: null,
          error: err.toString(),
        ));
      }
    } finally {
      await _updates?.cancel();
      await _progressUpdates?.cancel();
      await _previewUpdates?.cancel();
      final pending = !isPass2 ? _pendingPass2 : null;
      if (!isPass2) _pendingPass2 = null;
      if (mounted && identical(_task, task)) {
        setState(() {
          _task = null;
          _livePreview = null;
          _cancelling = false;
        });
      }
      final willChainPass2 =
          mounted &&
          !_shuttingDown &&
          pending != null &&
          result?.status == ComfyUIGenerationStatus.completed &&
          result?.outputPath != null &&
          _catalog != null;
      if (willChainPass2) {
        final p1Path = result!.outputPath!;
        final p1Image = (
          pass: 1,
          filename: p.basename(p1Path),
          path: p1Path,
        );
        final p1Duration = result.durationMs;
        try {
          final chained = _applyPassOverrides(
            pending.params,
            injectedImagePath: p1Path,
            targetSlotIdOverride: pending.pass2InputSlotId,
          );
          final pass2Task = _generation.start(
            serverUrl: _catalog!.url,
            parameters: chained,
            firstPassTaskId: result.taskId,
            presetId: pending.presetId,
            presetVersion: pending.presetVersion,
          );
          if (pending.keepAgent && pass2Task.current != null) {
            _agentKey.currentState?.appendTask(pass2Task.current!);
          }
          _observe(
            pass2Task,
            keepAgent: pending.keepAgent,
            isPass2: true,
            pennaCompleter: pennaCompleter,
            botCompleter: botCompleter,
            botPass1Image: p1Image,
            botPass1DurationMs: p1Duration,
          );
          return;
        } catch (error) {
          if (mounted) setState(() => _error = error.toString());
          if (pennaCompleter != null && !pennaCompleter.isCompleted) {
            pennaCompleter.complete((
              images: const <GeneratedImage>[],
              error: error.toString(),
            ));
          }
          if (botCompleter != null && !botCompleter.isCompleted) {
            botCompleter.complete((
              images: [p1Image],
              durationMs: p1Duration,
              error: error.toString(),
            ));
          }
        }
      } else {
        if (pennaCompleter != null && !pennaCompleter.isCompleted) {
          final outPath = result?.outputPath;
          if (result?.status == ComfyUIGenerationStatus.completed &&
              outPath != null &&
              outPath.isNotEmpty) {
            pennaCompleter.complete((
              images: [
                (
                  path: outPath,
                  prompt: result!.parameters.effectivePositive,
                  time: result.completedAt ?? DateTime.now(),
                ),
              ],
              error: null,
            ));
          } else {
            pennaCompleter.complete((
              images: const <GeneratedImage>[],
              error:
                  result?.detail ??
                  (mounted
                      ? _statusLabel(
                          context.l10n,
                          result?.status ?? ComfyUIGenerationStatus.failed,
                        )
                      : '生成失败'),
            ));
          }
        }
        if (botCompleter != null && !botCompleter.isCompleted) {
          final outPath = result?.outputPath;
          final totalDuration =
              (botPass1DurationMs ?? 0) + (result?.durationMs ?? 0);
          if (result?.status == ComfyUIGenerationStatus.completed &&
              outPath != null &&
              outPath.isNotEmpty) {
            final currentImg = (
              pass: isPass2 ? 2 : 1,
              filename: p.basename(outPath),
              path: outPath,
            );
            botCompleter.complete((
              images: [?botPass1Image, currentImg],
              durationMs: totalDuration > 0 ? totalDuration : result?.durationMs,
              error: null,
            ));
          } else {
            botCompleter.complete((
              images: [?botPass1Image],
              durationMs: totalDuration > 0 ? totalDuration : result?.durationMs,
              error: result?.detail ?? '生成失败',
            ));
          }
        }
      }
      if (mounted && identical(_task, null)) {
        setState(() => _activeQueueRequest = null);
      }
      if (mounted &&
          !_shuttingDown &&
          !_active &&
          _generationQueue.isNotEmpty &&
          _catalog != null) {
        while (_generationQueue.isNotEmpty) {
          final next = _generationQueue.removeAt(0);
          if (next.trialBase != null &&
              !WorkbenchComparison.canSubmitTo(
                next.trialBase!,
                _hasConnection ? _catalog!.url : null,
              )) {
            setState(() => _error = context.l10n.wbCompareBlocked);
            continue;
          }
          _startQueuedRequest(next);
          break;
        }
      }
    }
  }

  void _cancel() {
    final task = _task;
    if (task == null || _cancelling) return;
    setState(() => _cancelling = true);
    // The task's completion is already handled by _finish.
    unawaited(
      task.cancel().then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  Future<void> stopTracking() async {
    _shuttingDown = true;
    _draftSaveTimer?.cancel();
    _workflowSchemaApi?.dispose(force: true);
    _workflowSchemaApi = null;
    try {
      await Future.wait([
        _persistDraft(),
        _penna.flush(),
        _botServer.stop(),
        if (_control != null) _control!.close(),
        _agentKey.currentState?.shutdown() ?? Future<void>.value(),
        _generation.stopTrackingAll(),
      ]);
    } finally {
      await widget.store.flush();
    }
  }

  void _restoreImage(ComfyUIGenerationRecord record) {
    if (!_canRestoreWork(record)) return;
    setState(() {
      _presetId = null;
      if (record.source == ComfyUIGenerationSource.external) {
        _restoreExternalParameters(record);
      } else {
        _restore(record.parameters, randomSeed: true);
      }
      _clearPrimaryPages();
      _editorOpen = true;
      _error = null;
    });
    if (_imported != null) {
      unawaited(_saveWorkflowSelection());
      unawaited(_persistWorkflowLoraDraft());
    }
    _scheduleDraftSave();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.wbResultRestored)));
  }

  void _restoreExternalParameters(ComfyUIGenerationRecord record) {
    final params = record.parameters;
    final missing = record.missingParameters;
    _positive.text = params.positive;
    _triggerTokens.clear();
    if (!missing.contains('negative') || params.negative.isNotEmpty) {
      _negative.text = params.negative;
    }
    _negativeTab = !_hasSlot('positive') && _hasSlot('negative');
    _formDraftVersion++;
    _resetRolePrompts();
    _roles.clear();

    if (params.width > 0) _width.text = params.width.toString();
    if (params.height > 0) _height.text = params.height.toString();
    if (!missing.contains('steps') && params.steps > 0) {
      _steps.text = params.steps.toString();
    }
    if (!missing.contains('cfg') && params.cfg > 0) {
      _cfg.text = params.cfg.toString();
    }
    if (!missing.contains('sampler') && params.sampler.isNotEmpty) {
      _sampler = params.sampler;
    }
    if (!missing.contains('scheduler') && params.scheduler.isNotEmpty) {
      _scheduler = params.scheduler;
    }
    if (!missing.contains('seed')) {
      _seed.text = params.seed.toString();
      _randomSeed = true;
    }
    if (params.checkpoint case final model? when model.isNotEmpty) {
      final useDiffusion = _imported == null
          ? _usesDiffusionModels
          : _hasSlot('diffusion_model');
      final slotId = useDiffusion ? 'diffusion_model' : 'checkpoint';
      final choices =
          _formSlot(slotId)?.choices ??
          (useDiffusion ? _catalog?.diffusionModels : _catalog?.checkpoints);
      if (choices == null || choices.contains(model)) {
        if (useDiffusion) {
          _diffusionModel = model;
        } else if (_hasSlot('checkpoint')) {
          _checkpoint = model;
        }
      }
    }

    if (_imported == null) {
      _replaceLoras(params.loras);
      return;
    }
    final template = _imported!;
    final byIdentity = <String, ComfyUILora>{
      for (final lora in params.loras)
        if (lora.active && comfyUIWorkflowLoraIdentity(lora.name).isNotEmpty)
          comfyUIWorkflowLoraIdentity(lora.name): lora,
    };
    final matched = <String>{};
    for (final group in _loraGraphGroups) {
      for (final item in group.entries) {
        if (item.locked) continue;
        final identity = comfyUIWorkflowLoraIdentity(item.key.name);
        final hit = byIdentity[identity];
        if (hit != null) {
          matched.add(identity);
          final edit = ComfyUIWorkflowLoraEdit(
            templateId: template.id,
            version: template.version,
            key: item.key,
            model: hit.modelStrength == item.model ? null : hit.modelStrength,
            clip: group.modelOnly || hit.clipStrength == item.clip
                ? null
                : hit.clipStrength,
            active: item.active ? null : true,
          );
          if (edit.isEmpty) {
            _workflowLoraEdits.remove(item.key);
          } else {
            _workflowLoraEdits[item.key] = edit;
          }
        } else {
          final previous = _workflowLoraEdits[item.key];
          if (previous?.removed == true) continue;
          final edit = ComfyUIWorkflowLoraEdit(
            templateId: template.id,
            version: template.version,
            key: item.key,
            model: previous?.model,
            clip: previous?.clip,
            active: item.active ? false : null,
          );
          if (edit.isEmpty) {
            _workflowLoraEdits.remove(item.key);
          } else {
            _workflowLoraEdits[item.key] = edit;
          }
        }
      }
    }
    final targetNode = _loraTargets.firstOrNull?.node;
    _replaceLoras([
      for (final lora in params.loras)
        if (lora.active &&
            !matched.contains(comfyUIWorkflowLoraIdentity(lora.name)))
          ComfyUILora(
            name: lora.name,
            modelStrength: lora.modelStrength,
            clipStrength: lora.clipStrength,
            workflowNode: targetNode,
            active: true,
            linkWeights: lora.linkWeights,
            group: lora.group,
          ),
    ]);
  }

  String _effectivePositivePrompt({String? draft}) {
    final activeTriggers = [
      for (final token in _currentTriggerTokens)
        if (token.active && token.word.trim().isNotEmpty) token.word.trim(),
    ];
    final base = draft == null
        ? _positive.expandedText
        : _positive.withFrozenBlocks(draft);
    if (activeTriggers.isEmpty) return base;
    final prefix = activeTriggers.join(', ');
    final trimmedLeft = base.trimLeft();
    if (trimmedLeft.isEmpty) return prefix;
    if (trimmedLeft.startsWith(',') || trimmedLeft.startsWith('，')) {
      return '$prefix$trimmedLeft';
    }
    return '$prefix, $trimmedLeft';
  }

  void _toggleTriggerToken(WorkbenchTriggerToken token) {
    final index = _triggerTokens.indexOf(token);
    if (index < 0 || !_currentLoraNames.containsKey(token.loraKey)) return;
    _edit(() {
      _triggerTokens[index] = _triggerTokens[index].copyWith(
        active: !_triggerTokens[index].active,
      );
    });
  }

  // The graph is immutable. Only the review switch changes its output branch.
  // Read mutable LoRA edits and draft toggles on every use, including submission.
  Set<String> _triggerNodes(WorkflowTemplate template) {
    if (!identical(_triggerBranchTemplate, template) ||
        _triggerBranchReview != _imageReview) {
      _triggerBranchNodes = _activeFormBranch(template).keys.toSet();
      _triggerBranchTemplate = template;
      _triggerBranchReview = _imageReview;
    }
    return _triggerBranchNodes;
  }

  Map<String, String> get _currentLoraNames {
    final template = _imported;
    final names = <String, String>{};
    void include(String name) {
      final key = comfyUIWorkflowLoraIdentity(name);
      if (key.isNotEmpty) names.putIfAbsent(key, () => name);
    }

    if (template == null) {
      for (final draft in _loras) {
        if (draft.active && draft.workflowNode == null) include(draft.name);
      }
      return names;
    }
    final nodes = _triggerNodes(template);
    // Refresh the workflow graph before reading its groups, even if the
    // LoRA controls have not been built since switching workflows or passes.
    final targets = _loraTargets.map((t) => t.node).toSet();
    for (final group in _loraGraphGroups) {
      if (!nodes.contains(group.node)) continue;
      for (final item in group.entries) {
        final edit = _workflowLoraEdits[item.key];
        if (edit?.removed != true && (edit?.active ?? item.active)) {
          include(item.key.name);
        }
      }
    }
    for (final draft in _loras) {
      if (draft.active &&
          nodes.contains(draft.workflowNode) &&
          targets.contains(draft.workflowNode)) {
        include(draft.name);
      }
    }
    return names;
  }

  List<WorkbenchTriggerToken> get _currentTriggerTokens {
    if (_triggerTokens.isEmpty) return const [];
    final names = _currentLoraNames;
    return _triggerTokens.where((t) => names.containsKey(t.loraKey)).toList();
  }

  void _pruneTriggerTokens() {
    if (_triggerTokens.isEmpty) return;
    final names = _currentLoraNames;
    _triggerTokens.removeWhere((t) => !names.containsKey(t.loraKey));
  }

  Future<void> _syncLoraTriggerWords(
    String loraName, {
    required bool active,
  }) async {
    if (!mounted || _shuttingDown) return;
    final key = comfyUIWorkflowLoraIdentity(loraName);
    if (key.isEmpty) return;
    if (!active) {
      // A duplicate on another active loader may still own these words.
      if (!_currentLoraNames.containsKey(key) &&
          _triggerTokens.any((t) => t.loraKey == key)) {
        _edit(() => _triggerTokens.removeWhere((t) => t.loraKey == key));
      }
      return;
    }
    final previews = _loraPreviews;
    if (previews == null || !_currentLoraNames.containsKey(key)) return;
    final template = _imported, pass = _activePass;
    final words = await previews.triggerWordsFor(loraName);
    if (!mounted ||
        _shuttingDown ||
        !identical(template, _imported) ||
        pass != _activePass ||
        !identical(previews, _loraPreviews) ||
        !_currentLoraNames.containsKey(key)) {
      return;
    }
    // Refresh should never turn a word back on after the user muted it.
    final existing = {
      for (final t in _triggerTokens)
        if (t.loraKey == key) t.word.trim().toLowerCase(),
    };
    final additions = [
      for (final word in words.map((w) => w.trim()))
        if (word.isNotEmpty && existing.add(word.toLowerCase()))
          WorkbenchTriggerToken(loraKey: key, word: word),
    ];
    if (additions.isNotEmpty) _edit(() => _triggerTokens.addAll(additions));
  }

  Future<void> _refreshLoraTriggerWords() async {
    if (!mounted || _shuttingDown) return;
    final names = _currentLoraNames;
    if (_triggerTokens.any((t) => !names.containsKey(t.loraKey))) {
      _edit(_pruneTriggerTokens);
    }
    final template = _imported, pass = _activePass;
    for (final name in names.values) {
      if (!mounted ||
          _shuttingDown ||
          !identical(template, _imported) ||
          pass != _activePass) {
        return;
      }
      await _syncLoraTriggerWords(name, active: true);
    }
  }

  bool _isLoraCurrentlyActive(String loraName) =>
      _currentLoraNames.containsKey(comfyUIWorkflowLoraIdentity(loraName));

  String? _resolveComfyOutputPath(ComfyUIHistoryImageRef ref) {
    if (!_preferences.avoidDuplicateSave || ref.type != 'output') return null;
    final fileName = ref.filename.trim();
    if (fileName.isEmpty ||
        fileName.contains('/') ||
        fileName.contains('\\') ||
        fileName == '.' ||
        fileName == '..') {
      return null;
    }
    final subParts = (ref.subfolder ?? '')
        .replaceAll('\\', '/')
        .split('/')
        .where((part) => part.isNotEmpty && part != '.')
        .toList();
    if (subParts.any((part) => part == '..' || part.contains(':'))) {
      return null;
    }
    final roots = <String>[
      if (_preferences.comfyOutputDirectory case final dir?
          when dir.trim().isNotEmpty)
        dir.trim(),
      ..._galleryFolders.roots,
    ];
    for (final root in roots) {
      final candidate = p.normalize(p.joinAll([root, ...subParts, fileName]));
      if (File(candidate).existsSync()) return candidate;
      if (p.basename(root).toLowerCase() != 'output') {
        final nested = p.normalize(
          p.joinAll([root, 'output', ...subParts, fileName]),
        );
        if (File(nested).existsSync()) return nested;
      }
    }
    return null;
  }

  void _setGallery(List<ComfyUIGenerationRecord> gallery) {
    _gallery = gallery;
    _combineWorkSources();
  }

  Future<void> _refreshWorkFiles() async {
    final input = _works;
    if (_gallery.isEmpty ||
        input.filesInspected ||
        identical(input, _scanningWorks)) {
      return;
    }
    _scanningWorks = input;
    final scan = ++_fileScan;
    setState(() => _workFilesLoading = true);
    final scanned = await input.inspectFiles();
    if (!mounted || scan != _fileScan) return;
    setState(() {
      _scanningWorks = null;
      if (identical(input, _works)) _works = scanned;
      _workFilesLoading = false;
    });
  }

  void _openFilteredGallery(
    ComfyUIWorkFilter filter, {
    WorkbenchPreviewPickTarget? previewTarget,
  }) {
    setState(() {
      _galleryFilter = filter;
      _galleryPreviewTarget = previewTarget;
      _clearPrimaryPages();
      _galleryOpen = true;
    });
  }

  Future<void> _syncLoraFingerprints() async {
    final previews = _loraPreviews;
    if (previews == null) return;
    final entries = await previews.loadFingerprints();
    if (!mounted || _shuttingDown || entries.isEmpty) return;
    if (_loraFingerprints.recordEntries(entries)) {
      _edit(() {});
      await widget.store
          .saveLoraFingerprints(_loraFingerprints)
          .catchError((Object _) {});
    }
  }

  void _openBlockGallery(ComfyUIPromptBlock block) {
    _openFilteredGallery(
      ComfyUIWorkFilter(
        promptBlockId: block.id,
        promptBlockName: block.name,
        promptBlockText: block.effectiveText,
        promptBlockIsNegative: block.isNegative,
      ),
      previewTarget: (
        label: block.name,
        onBack: _openBlocksPage,
        onPick: (path) async {
          final blocks = await widget.store.loadPromptBlocks();
          final next = [
            for (final item in blocks)
              if (item.id == block.id)
                item.patch({
                  'preview_path': path,
                  'updated': DateTime.now().toIso8601String(),
                })
              else
                item,
          ];
          await widget.store.savePromptBlocks(next);
          if (!mounted || _shuttingDown) return;
          _edit(() => _blocksRevision++);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已将图片设为《${block.name}》的预览图')),
          );
        },
      ),
    );
  }

  void _openLoraComboGallery(ComfyUILoraCombo combo) {
    _openFilteredGallery(
      ComfyUIWorkFilter(
        loraComboId: combo.id,
        loraComboName: combo.name,
        loraComboLoras: combo.activeLoras,
        loraComboExactMatch: true,
      ),
      previewTarget: (
        label: combo.name,
        onBack: _openLoraCombosPage,
        onPick: (path) async {
          final combos = await widget.store.loadLoraCombos();
          final next = [
            for (final item in combos)
              if (item.id == combo.id)
                item.patch({
                  'preview_path': path,
                  'updated': DateTime.now().toIso8601String(),
                })
              else
                item,
          ];
          await widget.store.saveLoraCombos(next);
          if (!mounted || _shuttingDown) return;
          _edit(() => _loraCombosRevision++);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已将图片设为 LoRA 组合《${combo.name}》的预览图')),
          );
        },
      ),
    );
  }

  bool _canRestoreWork(ComfyUIGenerationRecord record) {
    if (record.source == ComfyUIGenerationSource.external) {
      final params = record.parameters;
      final missing = record.missingParameters;
      return params.positive.isNotEmpty ||
          params.negative.isNotEmpty ||
          params.loras.isNotEmpty ||
          (params.checkpoint ?? '').isNotEmpty ||
          !const {'seed', 'steps', 'cfg', 'sampler', 'width', 'height'}
              .every(missing.contains);
    }
    final template = ComfyUITextToImage.templateFor(record.parameters);
    return template.id == record.templateId &&
        template.version == record.templateVersion &&
        !template.parameterSlots.any(
          (slot) => record.missingParameters.contains(slot.id),
        );
  }

  void _openResult(ComfyUIGenerationRecord record) {
    setState(() {
      _historyPair = null;
      _viewingLiveTask = false;
      _selectedResultId = record.taskId;
      _canvasRecord = record;
      _centerTab = 1;
      _clearPrimaryPages();
    });
  }

  WorkbenchBotSubmenuConfig? _botSubmenuAction({
    String? filePath,
    Uint8List? memoryBytes,
    String? promptText,
  }) {
    if (!_preferences.botBroadcastEnabled) return null;
    final cleanPath = filePath?.trim();
    final hasSource =
        (memoryBytes != null && memoryBytes.isNotEmpty) ||
        (cleanPath != null && cleanPath.isNotEmpty);
    if (!hasSource) return null;
    final cleanPrompt = promptText?.trim() ?? '';
    return WorkbenchBotSubmenuConfig(
      initialIncludePrompt: _preferences.botBroadcastIncludePrompt,
      hasPromptText: cleanPrompt.isNotEmpty,
      loadGroups: () async {
        final token = _preferences.botBroadcastReuseGatewayToken
            ? _preferences.botGatewayToken
            : _preferences.botBroadcastToken;
        final res = await _botServer.fetchAstrBotGroups(
          broadcastUrl: _preferences.botBroadcastUrl,
          token: token,
        );
        return (
          ok: res.ok,
          groups: [
            for (final g in res.groups) (groupId: g.groupId, name: g.name),
          ],
          error: res.error,
        );
      },
      onSend: (groups, includePrompt) => unawaited(
        _dispatchImageToBotGroups(
          filePath: cleanPath,
          memoryBytes: memoryBytes,
          promptText: cleanPrompt,
          groups: groups,
          includePrompt: includePrompt,
        ),
      ),
    );
  }

  Future<void> _dispatchImageToBotGroups({
    String? filePath,
    Uint8List? memoryBytes,
    String? promptText,
    required List<String> groups,
    required bool includePrompt,
  }) async {
    if (!mounted || _shuttingDown) return;
    final token = _preferences.botBroadcastReuseGatewayToken
        ? _preferences.botGatewayToken
        : _preferences.botBroadcastToken;
    final cleanPrompt = promptText?.trim() ?? '';
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    final targetLabel = groups.isEmpty
        ? '全部预设群聊'
        : '${groups.length} 个指定群聊';
    messenger?.showSnackBar(
      SnackBar(
        content: Text('正在通过 QQ 机器人发送至$targetLabel…'),
        duration: const Duration(seconds: 2),
      ),
    );
    final caption = includePrompt && cleanPrompt.isNotEmpty ? cleanPrompt : null;
    final result = await _botServer.broadcastToAstrBot(
      url: _preferences.botBroadcastUrl,
      token: token,
      filePath: filePath,
      bytes: memoryBytes,
      caption: caption,
      groups: groups,
    );
    if (!mounted || _shuttingDown) return;
    messenger?.hideCurrentSnackBar();
    final String text;
    if (result.ok) {
      if (result.failed.isNotEmpty) {
        text =
            '已推送 ${result.sent}/${result.total} 个群聊（失败 ${result.failed.length} 个：${result.failed.join(', ')}）';
      } else if (result.total > 0) {
        text = '已成功推送至 ${result.sent}/${result.total} 个群聊';
      } else {
        text = '已通过 QQ 机器人发送至$targetLabel';
      }
    } else {
      text = '推送群聊失败：${result.error ?? '未知错误'}';
    }
    messenger?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _sendToObfuscation({
    String? filePath,
    Uint8List? memoryBytes,
    String? name,
  }) async {
    try {
      final path = filePath?.trim();
      final bytes =
          memoryBytes ??
          (path != null && path.isNotEmpty
              ? await File(path).readAsBytes()
              : null);
      if (bytes == null || bytes.isEmpty || !mounted || _shuttingDown) return;
      final label =
          name ??
          (path != null && path.isNotEmpty
              ? p.basename(path)
              : 'image_${DateTime.now().millisecondsSinceEpoch}.png');
      _pendingObfuscationInputs.add((name: label, bytes: bytes, path: path));
      setState(() {
        _clearPrimaryPages();
        _obfuscationOpen = true;
        _obfuscationVisited = true;
      });
      _obfuscationKey.currentState?.consumePendingInputs();
    } catch (_) {
      if (mounted && !_shuttingDown) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.wbCopyImageFailed)),
        );
      }
    }
  }

  void _toggleFavorite(String id) {
    final next = {..._favorites};
    if (!next.add(id)) next.remove(id);
    setState(() => _favorites = next);
    unawaited(_persistFavorites(next));
  }

  Future<void> _persistFavorites(Set<String> ids) async {
    try {
      await widget.store.saveFavorites(ids);
    } catch (_) {
      if (mounted) setState(() => _error = context.l10n.wbSettingsError);
    }
  }

  @override
  void dispose() {
    _thumbCache.dispose();
    _knowledgeRevision.dispose();
    _clipboardHistoryPaste.dispose();
    _draftSaveTimer?.cancel();
    if (!_shuttingDown) {
      _shuttingDown = true;
      unawaited(_persistDraft());
    }
    _task?.stopTracking();
    unawaited(_updates?.cancel());
    unawaited(_progressUpdates?.cancel());
    unawaited(_previewUpdates?.cancel());
    for (final controller in [
      _address,
      _positive,
      _negative,
      _width,
      _height,
      _steps,
      _cfg,
      _seed,
    ]) {
      controller.dispose();
    }
    for (final lora in _loras) {
      lora.dispose();
    }
    for (final controller in _rolePrompts.values) {
      controller.dispose();
    }
    _penna
      ..removeListener(_onPennaChanged)
      ..dispose();
    unawaited(_botServer.stop());
    unawaited(_control?.close());
    if (_controlCenter.dshPaired && !_controlCenter.fromScript) { unawaited(_controlCenter.dshBridge.deactivate().catchError((Object _) {})); }
    _controlCenter.dispose();
    _botServer
      ..removeListener(_onBotServerChanged)
      ..dispose();
    _agentTrigger.dispose();
    _agentClose.dispose();
    _editorScroll.dispose();
    _positiveScroll.dispose();
    _negativeScroll.dispose();
    _workflowSchemaApi?.dispose(force: true);
    _workflowSchemaApi = null;
    super.dispose();
  }

  void _clearPrimaryPages({bool clearSettings = true}) {
    if (_galleryOpen) {
      _galleryFilter = null;
      _galleryPreviewTarget = null;
    }
    _galleryOpen = false;
    _statisticsOpen = false;
    _blocksOpen = false;
    _loraCombosOpen = false;
    _onlineOpen = false;
    _obfuscationOpen = false;
    _layoutOpen = false;
    _mangaOpen = false;
    _charactersOpen = false;
    _posesOpen = false;
    _localOpen = false;
    _archiveOpen = false;
    _notebookOpen = false;
    if (clearSettings) _settingsOpen = false;
  }

  bool get _hasSecondaryPageOpen =>
      _galleryOpen ||
      _settingsOpen ||
      _statisticsOpen ||
      _blocksOpen ||
      _loraCombosOpen ||
      _onlineOpen ||
      _obfuscationOpen ||
      _layoutOpen ||
      _mangaOpen ||
      _charactersOpen ||
      _posesOpen ||
      _localOpen ||
      _archiveOpen ||
      _notebookOpen;

  void _openPromptWorkspace() => _edit(() {
    _clearPrimaryPages();
    _centerTab = 0;
  });

  void _openPennaPage(VoidCallback markOpen) => _edit(() {
    _clearPrimaryPages();
    markOpen();
  });

  String? _mangaToLayout(
    List<Layout> pages,
    int open,
    String name,
    String request,
    Attachment? image,
  ) {
    final layoutChat = _penna.layoutChat;
    if (layoutChat == null) return '区域控制未初始化';
    final problem = layoutChat.receiveLayouts(pages, name: name, open: open);
    if (problem != null) return problem;
    _openPennaPage(() => _layoutOpen = true);
    return layoutChat.send(request, attachments: [?image]);
  }

  String? _mangaToStudio(String brief, Attachment? image) {
    final vm = _penna.vm;
    if (vm == null) return '工作台未初始化';
    _switchToWorkspace();
    final problem = vm.send(brief, attachments: [?image]);
    if (problem != null) {
      _penna.fillChatHandoff(text: brief, image: image);
    }
    return problem;
  }

  void _setAgentOpen(bool open) {
    setState(() {
      _agentOpen = open;
      _clearPrimaryPages();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _agentOpen != open || _galleryOpen) return;
      if (open) {
        _agentClose.requestFocus();
      } else if (_agentTrigger.context case final target?) {
        _agentTrigger.requestFocus();
        unawaited(Scrollable.ensureVisible(target));
      } else if (_editorScroll.hasClients) {
        _editorScroll.jumpTo(0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_agentOpen && !_galleryOpen) {
            _agentTrigger.requestFocus();
          }
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final expanded = _navigationExpanded;
          return _workflowDropTarget(
            Row(
              children: [
                _navigation(expanded),
                Expanded(
                  child: Column(
                    children: [
                      if (_error case final error?)
                        _WorkbenchError(
                          message: error,
                          dismiss: () => setState(() => _error = null),
                        ),
                      Expanded(
                        child: _loading
                            ? const Center(child: CircularProgressIndicator())
                            : IndexedStack(
                                index: _settingsOpen
                                    ? 2
                                    : _layoutOpen
                                    ? 8
                                    : _mangaOpen
                                    ? 9
                                    : _charactersOpen
                                    ? 10
                                    : _posesOpen
                                    ? 11
                                    : _localOpen
                                    ? 12
                                    : _archiveOpen
                                    ? 13
                                    : _notebookOpen
                                    ? 14
                                    : _obfuscationOpen
                                    ? 6
                                    : _loraCombosOpen
                                    ? 7
                                    : _onlineOpen
                                    ? 5
                                    : _blocksOpen
                                    ? 4
                                    : _statisticsOpen
                                    ? 3
                                    : _galleryOpen
                                    ? 1
                                    : 0,
                                sizing: StackFit.expand,
                                children: [
                                  ExcludeFocus(
                                    excluding: _hasSecondaryPageOpen,
                                    child: TickerMode(
                                      enabled: !_hasSecondaryPageOpen,
                                      child: _workspace(context),
                                    ),
                                  ),
                                  if (_galleryOpen && !_settingsOpen)
                                    _galleryPanel(context)
                                  else
                                    const SizedBox.shrink(),
                                  if (_settingsOpen)
                                    _workbenchSettings()
                                  else
                                    const SizedBox.shrink(),
                                  if (_statisticsOpen && !_settingsOpen)
                                    _WorkbenchStatistics(
                                      works: _works,
                                      favorites: _favorites,
                                      loading:
                                          _workFilesLoading || _folderScanning,
                                      onOpenGallery: _openFilteredGallery,
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  if (_blocksOpen && !_settingsOpen)
                                    _WorkbenchBlocksPage(
                                      store: widget.store,
                                      revision: _blocksRevision,
                                      insert: _insertFromLibrary,
                                      onOpenGallery: _openBlockGallery,
                                      onSummarizeTitle: (text, {required isNegative}) =>
                                          _penna.summarizeBlockTitle(
                                            text,
                                            isNegative: isNegative,
                                          ),
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  if (_onlineVisited)
                                    ExcludeFocus(
                                      excluding: !_onlineOpen || _settingsOpen,
                                      child: TickerMode(
                                        enabled: _onlineOpen && !_settingsOpen,
                                        child: Offstage(
                                          offstage:
                                              !_onlineOpen || _settingsOpen,
                                          child: _workbenchOnlineGallery(),
                                        ),
                                      ),
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  if (_obfuscationVisited)
                                    ExcludeFocus(
                                      excluding:
                                          !_obfuscationOpen || _settingsOpen,
                                      child: TickerMode(
                                        enabled:
                                            _obfuscationOpen && !_settingsOpen,
                                        child: _WorkbenchObfuscationPage(
                                          key: _obfuscationKey,
                                          active:
                                              _obfuscationOpen && !_settingsOpen,
                                          botSubmenuForBytes:
                                              _preferences.botBroadcastEnabled
                                              ? (bytes) => _botSubmenuAction(
                                                  memoryBytes: bytes,
                                                )
                                              : null,
                                          takePendingInputs: () {
                                            if (_pendingObfuscationInputs
                                                .isEmpty) {
                                              return const [];
                                            }
                                            final items = List.of(
                                              _pendingObfuscationInputs,
                                            );
                                            _pendingObfuscationInputs.clear();
                                            return items;
                                          },
                                        ),
                                      ),
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  if (_loraCombosOpen && !_settingsOpen)
                                    _WorkbenchLoraCombosPage(
                                      libraryBuilder: _buildLoraLibraryBrowser,
                                      onKnowledgePolicy: _editLibraryKnowledgePolicy,
                                      store: widget.store,
                                      revision: _loraCombosRevision,
                                      availableLoras:
                                          _catalog?.loras ?? const [],
                                      fingerprints: _loraFingerprints,
                                      onApply: _applyLoraCombo,
                                      onOpenGallery: _openLoraComboGallery,
                                      onEffects: _comboEffects,
                                      works: _works,
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  if (_layoutOpen &&
                                      !_settingsOpen &&
                                      _penna.initialized &&
                                      _penna.layoutBoard != null &&
                                      _penna.vm != null &&
                                      _penna.layoutChat != null &&
                                      _penna.config != null &&
                                      _penna.archive != null)
                                    LayoutPage(
                                      board: _penna.layoutBoard!,
                                      vm: _penna.vm!,
                                      chat: _penna.layoutChat!,
                                      config: _penna.config!,
                                      archive: _penna.archive!,
                                      onOpenStudio: _openPromptWorkspace,
                                      onOpenSettings: () =>
                                          _openPennaSettingsTab(
                                            _WorkbenchSettingsTab.llm,
                                          ),
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  if (_mangaOpen &&
                                      !_settingsOpen &&
                                      _penna.initialized &&
                                      _penna.mangaBoard != null &&
                                      _penna.mangaChat != null &&
                                      _penna.config != null &&
                                      _penna.archive != null)
                                    MangaWorkbench(
                                      board: _penna.mangaBoard!,
                                      chat: _penna.mangaChat!,
                                      config: _penna.config!,
                                      archive: _penna.archive!,
                                      onToLayout: _mangaToLayout,
                                      onToStudio: _mangaToStudio,
                                      onOpenSettings: () =>
                                          _openPennaSettingsTab(
                                            _WorkbenchSettingsTab.llm,
                                          ),
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  if (_charactersOpen &&
                                      !_settingsOpen &&
                                      _penna.initialized &&
                                      _penna.characters != null &&
                                      _penna.vm != null)
                                    CharactersPage(
                                      store: _penna.characters!,
                                      dict: _penna.vm!.characterDict,
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  if (_posesOpen &&
                                      !_settingsOpen &&
                                      _penna.initialized &&
                                      _penna.poses != null)
                                    PosesPage(
                                      library: _penna.poses!,
                                      onSend: (image, text) {
                                        _switchToWorkspace();
                                        _penna.fillChatHandoff(
                                          text: text,
                                          image: image,
                                        );
                                      },
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  if (_localOpen &&
                                      !_settingsOpen &&
                                      _penna.initialized &&
                                      _penna.local != null &&
                                      _penna.config != null &&
                                      _penna.vm != null)
                                    LocalPage(
                                      model: _penna.local!,
                                      config: _penna.config!,
                                      vm: _penna.vm!,
                                      onOpenStudio: _openPromptWorkspace,
                                      onSendToAgent: (text) {
                                        _switchToWorkspace();
                                        _penna.fillChatHandoff(text: text);
                                      },
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  if (_archiveOpen &&
                                      !_settingsOpen &&
                                      _penna.initialized &&
                                      _penna.archive != null &&
                                      _penna.vm != null &&
                                      _penna.layoutBoard != null)
                                    ArchivePage(
                                      archive: _penna.archive!,
                                      vm: _penna.vm!,
                                      board: _penna.layoutBoard!,
                                      onOpenStudio: _openPromptWorkspace,
                                      onOpenLayout: () => _openPennaPage(
                                        () => _layoutOpen = true,
                                      ),
                                      onOpenManga: (project) {
                                        final board = _penna.mangaBoard;
                                        if (board == null) {
                                          return '漫画分镜工作台未初始化';
                                        }
                                        final problem = board.addSeries(
                                          project,
                                        );
                                        if (problem != null) return problem;
                                        _openPennaPage(
                                          () => _mangaOpen = true,
                                        );
                                        return null;
                                      },
                                    )
                                  else
                                    const SizedBox.shrink(),
                                  if (_notebookOpen &&
                                      !_settingsOpen &&
                                      _penna.initialized &&
                                      _penna.notebooks != null)
                                    NotebookPage(store: _penna.notebooks!)
                                  else
                                    const SizedBox.shrink(),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

class _QueuedGenerationRequest {
  const _QueuedGenerationRequest({
    required this.id,
    required this.label,
    required this.summary,
    required this.params,
    required this.presetId,
    required this.presetVersion,
    this.labParent,
    this.trialBase,
    this.trialPair,
    this.pass2Params,
    this.pass2InputSlotId,
    this.pennaCompleter,
    this.botCompleter,
    this.referenceUploads = const {},
    this.onStarted,
  });

  final int id;
  final String label;
  final String summary;
  final ComfyUITextToImageParameters params;
  final String? presetId;
  final String? presetVersion;
  final String? labParent;
  final ComfyUIGenerationRecord? trialBase;
  final _HistoryPair? trialPair;
  final ComfyUITextToImageParameters? pass2Params;
  final String? pass2InputSlotId;
  final Completer<ComfyResult>? pennaCompleter;
  final Completer<BotJobResult>? botCompleter;
  final Map<String, ComfyUIReferenceUpload> referenceUploads;
  final void Function(ComfyUIGenerationTask task)? onStarted;
}
