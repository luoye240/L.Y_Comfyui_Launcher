import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:super_clipboard/super_clipboard.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';
import 'package:uuid/uuid.dart';

import '../../../core/comfyui/comfyui.dart';
import '../../../core/comfyui/comfyui_agent_draft.dart';
import '../../../core/nai_agent/agent_tool.dart';
import '../../../core/nai_agent/attachment_image.dart';
import '../../../core/utils/localization_extension.dart';
import '../../../core/utils/nai_resolution_adapter.dart';
import '../../../data/services/comfyui_agent_model_store.dart';
import '../../../data/services/comfyui_chat_store.dart';
import '../../prompt_assistant/services/provider_adapters/prompt_assistant_adapter.dart';
import '../../ui/agent/agent_contract.dart';
import '../../ui/agent/agent_panel.dart';
import '../../ui/agent/agent_thread.dart' show AgentThinking;
import '../../ui/kit/ui_colors.dart';
import '../../ui/kit/ui_text.dart';
import '../../utils/dropped_file_reader.dart';
import 'comfyui_agent_lookup_tools.dart';
import 'comfyui_agent_session.dart';
import 'comfyui_workbench_resize.dart';
import 'comfyui_workbench_ui.dart';

part 'comfyui_workbench_wof_agent.dart';

typedef ComfyUIAgentAttachedImage = ({
  String id,
  String name,
  Uint8List previewBytes,
  Uint8List uploadBytes,
  String uploadMimeType,
  int? width,
  int? height,
  AgentImageInfo? metadata,
});

String comfyUIAgentModelError(BuildContext context, Object error) {
  final l10n = context.l10n;
  final failure = error is ComfyUIAgentFailureException ? error.failure : error;
  final detail =
      error is ComfyUIAgentFailureException ? error.detail.trim() : '';
  final base = switch (failure) {
    ComfyUIAgentModelFailure.unauthorized => l10n.wbAgentUnauthorized,
    ComfyUIAgentModelFailure.timeout => l10n.wbAgentTimeout,
    ComfyUIAgentModelFailure.rateLimited => l10n.wbAgentRateLimited,
    ComfyUIAgentModelFailure.paymentRequired => l10n.wbAgentPaymentRequired,
    ComfyUIAgentModelFailure.modelUnavailable => l10n.wbAgentModelUnavailable,
    ComfyUIAgentModelFailure.requestRejected => l10n.wbAgentRequestRejected,
    ComfyUIAgentModelFailure.contextLimit => l10n.wbAgentContextLimit,
    _ => l10n.wbAgentModelFailed,
  };
  if (detail.isEmpty ||
      (failure != ComfyUIAgentModelFailure.requestRejected &&
          failure != ComfyUIAgentModelFailure.modelUnavailable &&
          failure != ComfyUIAgentModelFailure.unavailable)) {
    return base;
  }
  final shortDetail =
      detail.length > 260 ? '${detail.substring(0, 260)}...' : detail;
  return '$base\n$shortDetail';
}

final workbenchInstructionPresetsRevision = ValueNotifier<int>(0);

class ComfyUIWorkbenchAgent extends StatefulWidget {
  const ComfyUIWorkbenchAgent({
    super.key,
    required this.models,
    required this.sessionFactory,
    required this.configuration,
    required this.busy,
    required this.task,
    required this.progress,
    required this.confirm,
    this.confirmDual,
    required this.openResult,
    required this.locateResult,
    required this.globalInstructions,
    this.enterSends = true,
    this.thinkingEnabled = false,
    this.onlineLookupEnabled = true,
    this.onThinkingChanged,
    this.hasCanvasImage = false,
    this.readCanvasImage,
    required this.saveInstructions,
    required this.chats,
    required this.tasks,
    required this.historyWidth,
    required this.resizeHistory,
    required this.saveWidths,
    required this.onClosePanel,
    required this.onOpenModels,
    required this.closeFocus,
  });

  final ComfyUIAgentModelStore models;
  final ComfyUIAgentSessionFactory sessionFactory;
  final ComfyUIAgentConfiguration? configuration;
  final bool busy;
  final ComfyUIGenerationRecord? task;
  final ComfyUIProgress? progress;
  final String? Function(ComfyUIAgentDraft, String, String) confirm;
  final String? Function(
    ComfyUIAgentDraft,
    String,
    String, {
    String? pass2Positive,
    String? pass2Negative,
  })?
  confirmDual;
  final ValueChanged<ComfyUIGenerationRecord> openResult, locateResult;
  final String globalInstructions;
  final bool enterSends;
  final bool thinkingEnabled;
  final bool onlineLookupEnabled;
  final ValueChanged<bool>? onThinkingChanged;
  final bool hasCanvasImage;
  final Future<({Uint8List bytes, String name})?> Function()? readCanvasImage;
  final Future<void> Function(String) saveInstructions;
  final ComfyUIChatStore chats;
  final ComfyUIGenerationStore tasks;
  final double historyWidth;
  final void Function(double current, double delta, double maximum)
  resizeHistory;
  final VoidCallback saveWidths;
  final VoidCallback onClosePanel, onOpenModels;
  final FocusNode closeFocus;

  @override
  State<ComfyUIWorkbenchAgent> createState() => ComfyUIWorkbenchAgentState();
}

enum _AgentPane { conversation, artifacts, instructions }

class ComfyUIWorkbenchAgentState extends State<ComfyUIWorkbenchAgent> {
  final _input = TextEditingController();
  final _positive = TextEditingController();
  final _negative = TextEditingController();
  final _pass2Positive = TextEditingController();
  final _pass2Negative = TextEditingController();
  final _positiveZh = TextEditingController();
  final _negativeZh = TextEditingController();
  final _pass2PositiveZh = TextEditingController();
  final _pass2NegativeZh = TextEditingController();
  bool _showChinesePrompts = true;
  ({
    ComfyUIAgentDraft draft,
    String positive,
    String negative,
    String? pass2Positive,
    String? pass2Negative,
    bool expanded,
  })?
  _confirmedSummary;
  List<({String id, String title, String text})> _globalPresets = const [];
  List<({String id, String title, String text})> _sessionPresets = const [];
  final _scroll = ScrollController();
  final _conversation = <ComfyUIChatLine>[];
  final _lineThinking = <int, String>{};
  final _lineImages = <int, List<ComfyUIAgentAttachedImage>>{};
  final _attachments = <ComfyUIAgentAttachedImage>[];
  final _records = <String, ComfyUIGenerationRecord>{};
  final _archive = <String, ComfyUIChat>{};
  final _historyQuery = TextEditingController();
  String _chatId = const Uuid().v4();
  bool _historyOpen = false, _hydrating = false, _loaded = false;
  bool _modelSupportsVision = false;
  int _importingImages = 0;
  String? _configuredModel;
  String _liveThinking = '';
  Timer? _chatSave;
  ComfyUIChatDraft? _archivedDraft;
  String? _draftSignature;
  ComfyUIAgentSession? _session;
  ComfyUIAgentDraft? _draft;
  ({
    String positive,
    String negative,
    String? positiveZh,
    String? negativeZh,
    String? pass2Positive,
    String? pass2Negative,
    String? pass2PositiveZh,
    String? pass2NegativeZh,
  })?
  _proposal;
  String? _error;
  int _epoch = 0;
  bool _sending = false, _stale = false, _shuttingDown = false;
  _AgentPane _pane = _AgentPane.conversation;
  String _conversationInstructions = '';
  Future<ComfyUIAgentSession>? _starting;
  late final _lookupTools = ComfyUIAgentLookupTools(
    isAlive: () => mounted && !_shuttingDown,
    allowsImages: () => _modelSupportsVision,
    loadCanvasImage: widget.readCanvasImage,
  );

  @override
  void initState() {
    super.initState();
    for (final controller in [_input, _positive, _negative]) {
      controller.addListener(_scheduleChatSave);
    }
    unawaited(_loadChats());
    unawaited(_loadModelBadge());
    unawaited(_loadInstructionPresets());
    workbenchInstructionPresetsRevision.addListener(_onPresetsChanged);
  }

  void _onPresetsChanged() {
    unawaited(_loadInstructionPresets());
  }

  Future<void> _loadInstructionPresets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      List<({String id, String title, String text})> decode(String key) {
        final raw = prefs.getString(key);
        if (raw == null || raw.trim().isEmpty) return const [];
        try {
          final list = jsonDecode(raw);
          if (list is! List) return const [];
          return [
            for (final item in list.whereType<Map>())
              if ((item['text'] as String? ?? '').trim().isNotEmpty)
                (
                  id: (item['id'] as String?) ?? '',
                  title: (item['title'] as String? ?? '').trim().isEmpty
                      ? (item['text'] as String).trim().split('\n').first
                      : (item['title'] as String).trim(),
                  text: (item['text'] as String).trim(),
                ),
          ];
        } catch (_) {
          return const [];
        }
      }

      if (!mounted || _shuttingDown) return;
      setState(() {
        _globalPresets = decode('comfyui_agent_global_instruction_presets');
        _sessionPresets = decode('comfyui_agent_session_instruction_presets');
      });
    } catch (_) {}
  }

  void appendTask(ComfyUIGenerationRecord record) {
    if (!mounted || _shuttingDown) return;
    setState(() {
      _records[record.taskId] = record;
      if (!_conversation.any((line) => line.taskId == record.taskId)) {
        _conversation.add((text: null, user: false, taskId: record.taskId));
      }
    });
    _scrollToEnd();
    unawaited(_saveChat());
  }

  void updateTask(ComfyUIGenerationRecord record) {
    if (!mounted || _shuttingDown) return;
    if (_records.containsKey(record.taskId) ||
        _conversation.any((line) => line.taskId == record.taskId)) {
      setState(() => _records[record.taskId] = record);
    }
  }

  Future<void> _loadModelBadge() async {
    try {
      final settings = await widget.models.load();
      if (mounted && !_shuttingDown) {
        setState(() {
          _configuredModel = settings.model;
          _modelSupportsVision = settings.supportsVision;
        });
      }
    } catch (_) {
      // The next send or settings action presents a provider error if needed.
    }
  }

  void _changeView(VoidCallback update) => setState(update);

  Future<void> _loadChats() async {
    try {
      final saved = await widget.chats.load();
      if (!mounted || _shuttingDown) return;
      setState(() {
        _archive.addEntries(saved.chats.map((chat) => MapEntry(chat.id, chat)));
        _loaded = true;
        if (saved.active != null) {
          _activateChat(_archive[saved.active]);
        } else if (saved.chats.firstOrNull case final latest?) {
          _activateChat(latest);
        }
      });
    } catch (_) {
      if (!mounted || _shuttingDown) return;
      setState(() => _loaded = true);
      _showChatError();
    }
  }

  void _showChatError() {
    if (mounted && !_shuttingDown) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.wbSettingsError)));
    }
  }

  void toggleHistory() => setState(() => _historyOpen = !_historyOpen);

  void _scheduleChatSave() {
    if (_hydrating || !_loaded || _shuttingDown) return;
    _chatSave?.cancel();
    _chatSave = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(_saveChat()),
    );
  }

  Future<void> _saveChat() async {
    _chatSave?.cancel();
    if (!_loaded) return;
    final chat = ComfyUIChat(
      id: _chatId,
      updatedAt: DateTime.now(),
      lines: List.of(_conversation),
      lineThinking: Map.of(_lineThinking),
      input: _input.text,
      instructions: _conversationInstructions,
      draft: _draft == null
          ? _archivedDraft
          : (
              positive: _positive.text,
              negative: _negative.text,
              signature: _draftSignature ?? _draft!.configuration.signature,
              seed: _draft!.seed,
            ),
    );
    if (chat.hasContent) {
      _archive[chat.id] = chat;
    } else if (_archive.remove(chat.id) == null) {
      return;
    }
    if (mounted && _historyOpen && !_shuttingDown) setState(() {});
    try {
      await widget.chats.save(chat);
    } catch (_) {
      _showChatError();
    }
  }

  void _activateChat(ComfyUIChat? chat) {
    _pane = _AgentPane.conversation;
    _chatId = chat?.id ?? const Uuid().v4();
    _conversationInstructions = chat?.instructions ?? '';
    _conversation
      ..clear()
      ..addAll(chat?.lines ?? const []);
    _lineThinking
      ..clear()
      ..addAll(chat?.lineThinking ?? const {});
    _lineImages.clear();
    _attachments.clear();
    _liveThinking = '';
    _hydrating = true;
    _input.text = chat?.input ?? '';
    _archivedDraft = chat?.draft;
    _draftSignature = chat?.draft?.signature;
    _draft = null;
    _proposal = null;
    _error = null;
    _sending = false;
    _stale = false;
    _activateDraft();
    _hydrating = false;
    _scrollToEnd();
    if (chat != null) unawaited(_loadChatTasks(chat));
  }

  void _activateDraft() {
    final saved = _archivedDraft;
    final configuration = widget.configuration;
    if (saved == null || configuration == null) return;
    _draft = ComfyUIAgentDraft(
      configuration: configuration,
      seed: saved.seed,
      positive: saved.positive,
      negative: saved.negative,
    );
    _positive.text = saved.positive;
    _negative.text = saved.negative;
    _stale = saved.signature != configuration.signature;
    _archivedDraft = null;
  }

  Future<void> _loadChatTasks(ComfyUIChat chat) async {
    final ids = chat.lines
        .map((line) => line.taskId)
        .whereType<String>()
        .toSet();
    for (final id in ids) {
      try {
        final record = await widget.tasks.read(id);
        if (!mounted || _shuttingDown) return;
        if (record != null) {
          setState(() => _records.putIfAbsent(id, () => record));
        }
      } catch (_) {
        // An unavailable task remains linked from its original conversation.
      }
    }
  }

  List<({bool user, String text})> _recentTurns() {
    final turns = <({bool user, String text})>[];
    var remaining = 12000;
    for (final line in _conversation.reversed) {
      final text = line.text;
      if (text == null || text.trim().isEmpty) continue;
      if (text.length > remaining) break;
      turns.add((user: line.user, text: text));
      remaining -= text.length;
    }
    return turns.reversed.toList();
  }

  @override
  void didUpdateWidget(ComfyUIWorkbenchAgent oldWidget) {
    super.didUpdateWidget(oldWidget);
    _activateDraft();
    if (_draft case final draft?) {
      _stale |=
          draft.configuration.signature != widget.configuration?.signature;
    }
    if (widget.task case final task?) {
      if (_records.containsKey(task.taskId) ||
          _conversation.any((line) => line.taskId == task.taskId)) {
        _records[task.taskId] = task;
      }
    }
  }

  Future<void> reloadModel() async {
    unawaited(_loadModelBadge());
    unawaited(_loadInstructionPresets());
    _epoch++;
    final previous = _session;
    _session = null;
    setState(() {
      _sending = false;
      _proposal = null;
      _error = null;
    });
    await previous?.close();
  }

  Future<void> _send() async {
    final input = _input.text.trim();
    if (!_loaded || _sending || (input.isEmpty && _attachments.isEmpty)) return;
    final l10n = context.l10n;
    final epoch = _epoch;
    final globalInstructions = _composeAgentInstructions(
      widget.globalInstructions,
    );
    final conversationInstructions = _composeAgentInstructions(
      _conversationInstructions,
    );
    final previousTurns = _session == null ? _recentTurns() : null;
    setState(() {
      _sending = true;
      _error = null;
      _liveThinking = '';
      _draft = null;
      _archivedDraft = null;
      _proposal = null;
    });
    try {
      final settings = await widget.models.load();
      if (!_accepts(epoch)) return;
      _modelSupportsVision = settings.supportsVision;
      if (_attachments.isNotEmpty && !settings.supportsVision) {
        setState(() => _error = l10n.wbAgentVisionRequired);
        return;
      }
      if (_session == null) {
        final key = await widget.models.readKey(settings);
        if (!_accepts(epoch)) return;
        if (key == null || key.isEmpty) {
          setState(() => _error = l10n.wbAgentKeyRequired);
          return;
        }
        final starting = widget.sessionFactory(
          widget.models.directory,
          settings,
          key,
          (name, params, token) async {
            token.check();
            if (!_accepts(epoch) || !_sending) {
              throw const NaiAgentToolError(
                'session_closed',
                'Conversation is closed',
              );
            }
            return _runTool(name, params, token);
          },
        );
        _starting = starting;
        final ComfyUIAgentSession session;
        try {
          session = await starting;
        } finally {
          if (identical(_starting, starting)) _starting = null;
        }
        if (!_accepts(epoch)) {
          await session.close(force: _shuttingDown);
          return;
        }
        _session = session;
      }
      final attached = List<ComfyUIAgentAttachedImage>.of(_attachments);
      final piImages = [
        for (final item in attached)
          <String, dynamic>{
            'type': 'image',
            'mimeType': item.uploadMimeType,
            'data': base64Encode(item.uploadBytes),
          },
      ];
      final promptText = input.isNotEmpty ? input : l10n.wbAgentDropImages;
      setState(() {
        _input.clear();
        _attachments.clear();
        final userIndex = _conversation.length;
        _conversation.add((text: input, user: true, taskId: null));
        if (attached.isNotEmpty) {
          _lineImages[userIndex] = attached;
        }
      });
      _scrollToEnd();
      unawaited(_saveChat());
      final reply = await _session!.promptReply(
        promptText,
        globalInstructions: globalInstructions,
        conversationInstructions: conversationInstructions,
        previousTurns: previousTurns,
        images: piImages,
        onThinkingDelta: (thought) {
          if (!_accepts(epoch) || thought == _liveThinking) return;
          setState(() => _liveThinking = thought);
        },
      );
      if (!_accepts(epoch)) return;
      setState(() {
        _liveThinking = '';
        if (reply.text.isNotEmpty || reply.thinking.isNotEmpty) {
          final assistantIndex = _conversation.length;
          _conversation.add((text: reply.text, user: false, taskId: null));
          if (reply.thinking.isNotEmpty) {
            _lineThinking[assistantIndex] = reply.thinking;
          }
        }
        if (_proposal case final proposal?) {
          _prepare(
            proposal.positive,
            proposal.negative,
            positiveZh: proposal.positiveZh,
            negativeZh: proposal.negativeZh,
            pass2Positive: proposal.pass2Positive,
            pass2Negative: proposal.pass2Negative,
            pass2PositiveZh: proposal.pass2PositiveZh,
            pass2NegativeZh: proposal.pass2NegativeZh,
          );
        } else if (reply.text.isEmpty && reply.thinking.isEmpty) {
          _error = l10n.wbAgentModelFailed;
        }
      });
      _scrollToEnd();
      unawaited(_saveChat());
    } catch (error) {
      if (!_accepts(epoch)) return;
      final keepSession =
          error is ComfyUIAgentFailureException &&
          error.detail.contains('Run request limit reached');
      setState(() {
        _liveThinking = '';
        _draft = null;
        _error = comfyUIAgentModelError(context, error);
      });
      if (!keepSession) {
        final session = _session;
        _session = null;
        unawaited(session?.close());
      }
    } finally {
      if (_accepts(epoch)) {
        setState(() {
          _sending = false;
          _liveThinking = '';
          _proposal = null;
        });
      }
    }
  }

  bool _accepts(int epoch) => mounted && epoch == _epoch;

  void _stopRequest() {
    _epoch++;
    final session = _session;
    _session = null;
    setState(() {
      _sending = false;
      _liveThinking = '';
      _proposal = null;
      _error = context.l10n.wbAgentStopped;
    });
    unawaited(session?.close());
  }

  Future<Map<String, dynamic>> _runTool(
    String name,
    Map<String, dynamic> input,
    NaiAgentCancellation cancellation,
  ) async {
    switch (name) {
      case 'comfyui_generation_settings':
        final configuration = widget.configuration;
        return naiAgentTextResult(
          configuration?.description ??
              {'error': 'No usable generation settings'},
        );
      case 'comfyui_prepare_draft':
        final positive = input['positive'];
        final negative = input['negative'];
        final positiveZh = input['positive_zh'];
        final negativeZh = input['negative_zh'];
        final pass2Positive = input['pass2_positive'];
        final pass2Negative = input['pass2_negative'];
        final pass2PositiveZh = input['pass2_positive_zh'];
        final pass2NegativeZh = input['pass2_negative_zh'];
        if (positive is! String ||
            positive.trim().isEmpty ||
            positive.length > 16000 ||
            negative is! String ||
            negative.length > 16000 ||
            (pass2Positive != null &&
                (pass2Positive is! String || pass2Positive.length > 16000)) ||
            (pass2Negative != null &&
                (pass2Negative is! String || pass2Negative.length > 16000))) {
          throw const NaiAgentToolError(
            'invalid_draft',
            'Supply valid positive and negative prompts',
          );
        }
        if (_proposal != null) {
          throw const NaiAgentToolError(
            'draft_exists',
            'A prompt draft already exists for this request',
          );
        }
        _proposal = (
          positive: positive,
          negative: negative,
          positiveZh: positiveZh is String ? positiveZh : null,
          negativeZh: negativeZh is String ? negativeZh : null,
          pass2Positive: pass2Positive as String?,
          pass2Negative: pass2Negative as String?,
          pass2PositiveZh: pass2PositiveZh is String ? pass2PositiveZh : null,
          pass2NegativeZh: pass2NegativeZh is String ? pass2NegativeZh : null,
        );
        return naiAgentTextResult({'state': 'awaiting_user_review'});
      case 'comfyui_task_status':
        final id = _conversation
            .lastWhere(
              (entry) => entry.taskId != null,
              orElse: () => (text: null, user: false, taskId: null),
            )
            .taskId;
        return naiAgentTextResult({
          if (id != null) 'task_id': id,
          'status':
              _records[id]?.status.name ??
              (id == null ? 'no_task' : 'preparing'),
        });
      default:
        if (widget.onlineLookupEnabled && _lookupTools.handles(name)) {
          return _lookupTools.execute(name, input, cancellation);
        }
        throw const NaiAgentToolError(
          'unknown_tool',
          'Unsupported Workbench tool',
        );
    }
  }

  void _prepare(
    String positive,
    String negative, {
    String? positiveZh,
    String? negativeZh,
    String? pass2Positive,
    String? pass2Negative,
    String? pass2PositiveZh,
    String? pass2NegativeZh,
  }) {
    final configuration = widget.configuration;
    if (configuration == null) {
      _error = context.l10n.wbAgentSettingsRequired;
      return;
    }
    _error = null;
    _confirmedSummary = null;
    _draft = configuration.prepare(
      positive,
      negative,
      pass2Positive: pass2Positive,
      pass2Negative: pass2Negative,
    );
    _draftSignature = configuration.signature;
    _positive.text = positive;
    _negative.text = negative;
    _positiveZh.text = (positiveZh ?? '').trim();
    _negativeZh.text = (negativeZh ?? '').trim();
    _pass2Positive.text = pass2Positive ?? positive;
    _pass2Negative.text = pass2Negative ?? negative;
    _pass2PositiveZh.text = (pass2PositiveZh ?? '').trim();
    _pass2NegativeZh.text = (pass2NegativeZh ?? '').trim();
    _showChinesePrompts = _positiveZh.text.isNotEmpty;
    _stale = false;
  }

  void _confirm() {
    final draft = _draft;
    if (draft == null || _stale || widget.busy) return;
    final id = widget.confirmDual != null
        ? widget.confirmDual!(
            draft,
            _positive.text,
            _negative.text,
            pass2Positive: _pass2Positive.text,
            pass2Negative: _pass2Negative.text,
          )
        : widget.confirm(draft, _positive.text, _negative.text);
    if (id == null) {
      setState(() => _error = context.l10n.wbAgentSettingsRequired);
      return;
    }
    setState(() {
      _confirmedSummary = (
        draft: draft,
        positive: _positive.text,
        negative: _negative.text,
        pass2Positive: draft.configuration.pass2Parameters != null
            ? _pass2Positive.text
            : null,
        pass2Negative: draft.configuration.pass2Parameters != null
            ? _pass2Negative.text
            : null,
        expanded: false,
      );
      _draft = null;
      _conversation.add((text: null, user: false, taskId: id));
    });
    _scrollToEnd();
    unawaited(_saveChat());
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> closeConversation() => _switchChat(null);

  Future<void> _switchChat(ComfyUIChat? chat) async {
    if (!_loaded || chat?.id == _chatId) return;
    final saving = _saveChat();
    _epoch++;
    final session = _session;
    _session = null;
    setState(() => _activateChat(chat));
    try {
      await Future.wait([
        saving,
        widget.chats.select(_chatId),
        if (session != null) session.close(force: true),
      ]);
    } catch (_) {
      _showChatError();
    }
  }

  Future<void> shutdown() async {
    _shuttingDown = true;
    _epoch++;
    final saving = _saveChat();
    final session = _session;
    _session = null;
    if (session != null) await session.close(force: true);
    final starting = _starting;
    if (starting != null) {
      try {
        await starting
            .then((session) => session.close(force: true))
            .timeout(const Duration(seconds: 1));
      } catch (_) {
        // The original send owns startup errors and closes any late session.
      }
    }
    if (_loaded) {
      await saving;
      await widget.chats.select(_chatId);
      await widget.chats.flush();
    }
  }

  @override
  void dispose() {
    workbenchInstructionPresetsRevision.removeListener(_onPresetsChanged);
    _epoch++;
    unawaited(_session?.close());
    unawaited(_lookupTools.dispose());
    _input.dispose();
    _positive.dispose();
    _negative.dispose();
    _pass2Positive.dispose();
    _pass2Negative.dispose();
    _scroll.dispose();
    _historyQuery.dispose();
    _chatSave?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final docked = width >= 540;
      final history = widget.historyWidth.clamp(
        156.0,
        (width - 280).clamp(156.0, 420.0),
      );
      return Stack(
        children: [
          Positioned.fill(
            left: _historyOpen && docked ? history : 0,
            child: ExcludeFocus(
              excluding: _historyOpen && !docked,
              child: _wofPanel(context),
            ),
          ),
          if (_historyOpen)
            Positioned(
              top: 0,
              bottom: 0,
              left: 0,
              width: docked ? history : width,
              child: _chatHistory(docked),
            ),
          if (_historyOpen && docked)
            Positioned(
              top: 0,
              bottom: 0,
              left: history - 6,
              width: 12,
              child: WorkbenchResizeSeam(
                key: const ValueKey('workbench-resize-agent-history'),
                label: context.l10n.wbChatHistory,
                onDelta: (delta) => widget.resizeHistory(
                  history,
                  delta,
                  (width - 280).clamp(156.0, 420.0),
                ),
                onEnd: widget.saveWidths,
              ),
            ),
        ],
      );
    },
  );

  Widget _chatHistory(bool docked) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final query = _historyQuery.text.trim().toLowerCase();
    final chats =
        _archive.values
            .where(
              (chat) =>
                  query.isEmpty ||
                  chat.title.toLowerCase().contains(query) ||
                  chat.lines.any(
                    (line) => line.text?.toLowerCase().contains(query) == true,
                  ),
            )
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return Material(
      key: const ValueKey('workbench-agent-history'),
      color: theme.colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 3, 3, 0),
            child: Row(
              children: [
                const Icon(Icons.history, size: 17),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    l10n.wbChatHistory,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  tooltip: l10n.common_close,
                  onPressed: toggleHistory,
                  icon: const Icon(Icons.close, size: 17),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(11, 3, 11, 9),
            child: TextField(
              key: const ValueKey('workbench-agent-history-search'),
              controller: _historyQuery,
              decoration: InputDecoration(
                hintText: l10n.wbChatSearch,
                prefixIcon: const Icon(Icons.search, size: 17),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (chats.isEmpty)
            Expanded(
              child: Center(
                child: Text(l10n.wbNoMatches, style: theme.textTheme.bodySmall),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                itemCount: chats.length,
                itemBuilder: (context, index) {
                  final chat = chats[index];
                  return ListTile(
                    key: ValueKey('workbench-agent-chat-${chat.id}'),
                    dense: true,
                    selected: chat.id == _chatId,
                    selectedTileColor:
                        theme.colorScheme.surfaceContainerHighest,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    leading: const Icon(Icons.chat_bubble_outline, size: 16),
                    title: Text(
                      chat.title.trim().isEmpty
                          ? l10n.wbAgentNewChat
                          : chat.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      MaterialLocalizations.of(
                        context,
                      ).formatCompactDate(chat.updatedAt.toLocal()),
                    ),
                    onTap: () {
                      if (!docked) {
                        setState(() => _historyOpen = false);
                      }
                      unawaited(_switchChat(chat));
                    },
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _taskChat() {
    final colors = context.ui;
    return ListView(
      key: const ValueKey('workbench-agent-conversation'),
      controller: _scroll,
      padding: const EdgeInsets.all(12),
      children: [
        for (var i = 0; i < _conversation.length; i++)
          if (_conversation[i].taskId case final id?)
            _taskLine(id)
          else ...[
            if (!_conversation[i].user &&
                (_lineThinking[i]?.isNotEmpty ?? false))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: AgentThinking(
                  block: AgentThinkingBlock(_lineThinking[i]!),
                ),
              ),
            Align(
              alignment: _conversation[i].user
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _conversation[i].user ? colors.control : colors.card,
                  border: Border.all(color: colors.border),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_lineImages[i] case final imgs? when imgs.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(
                          bottom: (_conversation[i].text?.isNotEmpty ?? false)
                              ? 8
                              : 0,
                        ),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final img in imgs)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.memory(
                                  img.previewBytes,
                                  width: 72,
                                  height: 72,
                                  fit: BoxFit.cover,
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (_conversation[i].text?.isNotEmpty ?? false)
                      SelectableText(_conversation[i].text!),
                  ],
                ),
              ),
            ),
          ],
        if (_sending && _liveThinking.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: AgentThinking(
              block: AgentThinkingBlock(_liveThinking, live: true),
            ),
          ),
        if (_confirmedSummary case final confirmed?)
          _confirmedCard(confirmed),
        if (_draft case final draft?) _confirmation(draft),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(error, style: TextStyle(color: colors.error)),
          ),
      ],
    );
  }

  Widget _artifactList() {
    final l10n = context.l10n;
    final ids = _conversation
        .map((line) => line.taskId)
        .whereType<String>()
        .toList();
    return ListView(
      key: const PageStorageKey('workbench-agent-artifacts'),
      padding: const EdgeInsets.all(12),
      children: [
        if (_draft != null)
          ListTile(
            key: const ValueKey('workbench-agent-pending-artifact'),
            leading: const Icon(Icons.edit_note),
            title: Text(l10n.wbAgentReview),
            subtitle: Text(
              _positive.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => setState(() => _pane = _AgentPane.conversation),
          ),
        if (ids.isEmpty && _draft == null) Text(l10n.wbAgentNoArtifacts),
        for (final id in ids.reversed) _taskLine(id, artifact: true),
      ],
    );
  }

  Widget _instructions() {
    final l10n = context.l10n;
    Widget scope({
      required bool global,
      required String title,
      required String raw,
    }) {
      final scopeKey = global ? 'global' : 'session';
      final items = _decodeAgentInstructions(raw);
      final presets = global ? _globalPresets : _sessionPresets;
      final presetKeySet = {
        for (final preset in presets) 'preset:${preset.id}',
      };
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: WorkbenchCard(
          key: ValueKey('workbench-agent-$scopeKey-instructions'),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  IconButton(
                    key: ValueKey('workbench-agent-add-$scopeKey'),
                    tooltip: l10n.wbAgentAddInstruction,
                    onPressed: () =>
                        _editInstructionItem(global: global, items: items),
                    icon: const Icon(Icons.add, size: 18),
                  ),
                  IconButton(
                    key: ValueKey('workbench-agent-edit-$scopeKey'),
                    tooltip: title,
                    onPressed: () => _editInstructionItem(
                      global: global,
                      items: items,
                      editingIndex: items.length == 1 ? 0 : null,
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 17),
                  ),
                ],
              ),
              Text(
                global ? l10n.wbAgentGlobalScope : l10n.wbAgentSessionScope,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (items.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (var i = 0; i < items.length; i++)
                  if (!presetKeySet.contains(items[i].id))
                    _InstructionEntryTile(
                      key: ValueKey('workbench-agent-$scopeKey-item-$i'),
                      item: items[i],
                      onToggle: (enabled) => _persistInstructions(global, [
                        for (var j = 0; j < items.length; j++)
                          if (j == i)
                            items[j].copyWith(enabled: enabled)
                          else
                            items[j],
                      ]),
                      onEdit: () => _editInstructionItem(
                        global: global,
                        items: items,
                        editingIndex: i,
                      ),
                      onDelete: () => _persistInstructions(global, [
                        for (var j = 0; j < items.length; j++)
                          if (j != i) items[j],
                      ]),
                    ),
              ],
              if (presets.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (var pIdx = 0; pIdx < presets.length; pIdx++)
                  Builder(
                    builder: (context) {
                      final preset = presets[pIdx];
                      final presetEntryId = 'preset:${preset.id}';
                      final existingIdx = items.indexWhere(
                        (entry) => entry.id == presetEntryId,
                      );
                      final enabled =
                          existingIdx >= 0 && items[existingIdx].enabled;
                      final preview = preset.text.length > 160
                          ? '${preset.text.characters.take(160)}…'
                          : preset.text;
                      return Container(
                        key: ValueKey(
                          'workbench-agent-$scopeKey-preset-$pIdx',
                        ),
                        margin: const EdgeInsets.only(top: 6),
                        padding: const EdgeInsets.fromLTRB(6, 6, 8, 6),
                        decoration: BoxDecoration(
                          color: enabled
                              ? const Color(0xFFEFF6FF)
                              : WorkbenchTokens.canvas,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            color: enabled
                                ? const Color(0xFFBFDBFE)
                                : WorkbenchTokens.border,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Checkbox(
                              value: enabled,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onChanged: (value) {
                                final check = value ?? false;
                                final next = List<_WorkbenchAgentInstruction>.of(
                                  items,
                                );
                                if (existingIdx >= 0) {
                                  if (check) {
                                    next[existingIdx] = _WorkbenchAgentInstruction(
                                      id: presetEntryId,
                                      title: preset.title,
                                      text: preset.text,
                                      enabled: true,
                                    );
                                  } else {
                                    next.removeAt(existingIdx);
                                  }
                                } else if (check) {
                                  next.add(
                                    _WorkbenchAgentInstruction(
                                      id: presetEntryId,
                                      title: preset.title,
                                      text: preset.text,
                                      enabled: true,
                                    ),
                                  );
                                }
                                unawaited(_persistInstructions(global, next));
                              },
                            ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: 2,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            preset.title,
                                            style: UiText.sans(
                                              12,
                                              weight: FontWeight.w600,
                                              color: WorkbenchTokens.ink,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: WorkbenchTokens.card,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            border: Border.all(
                                              color: WorkbenchTokens.border,
                                            ),
                                          ),
                                          child: Text(
                                            '设置预设',
                                            style: UiText.sans(
                                              10,
                                              color: WorkbenchTokens.accent,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    Text(
                                      preview,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: UiText.sans(
                                        11,
                                        color: WorkbenchTokens.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
              ],
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        scope(
          global: true,
          title: l10n.wbAgentGlobalInstructions,
          raw: widget.globalInstructions,
        ),
        scope(
          global: false,
          title: l10n.wbAgentSessionInstructions,
          raw: _conversationInstructions,
        ),
      ],
    );
  }

  Future<void> _persistInstructions(
    bool global,
    List<_WorkbenchAgentInstruction> next,
  ) async {
    final encoded = _encodeAgentInstructions(next);
    final l10n = context.l10n;
    try {
      if (global) {
        await widget.saveInstructions(encoded);
      } else {
        setState(() => _conversationInstructions = encoded);
        await _saveChat();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.wbSettingsError)));
      }
    }
  }

  Future<void> _editInstructionItem({
    required bool global,
    required List<_WorkbenchAgentInstruction> items,
    int? editingIndex,
  }) async {
    final l10n = context.l10n;
    final editing = editingIndex != null ? items[editingIndex] : null;
    var titleDraft = editing?.title ?? '';
    var textDraft = editing?.text ?? '';
    final result = await showDialog<({bool clear, String title, String text})>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          editing == null
              ? l10n.wbAgentAddInstruction
              : (global
                    ? l10n.wbAgentGlobalInstructions
                    : l10n.wbAgentSessionInstructions),
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              WorkbenchLabeledField(
                fieldKey: const ValueKey('workbench-instruction-title'),
                initialValue: titleDraft,
                label: l10n.wbAgentInstructionTitle,
                onChanged: (value) => titleDraft = value,
              ),
              WorkbenchLabeledField(
                fieldKey: const ValueKey('workbench-instruction-text'),
                initialValue: textDraft,
                autofocus: true,
                minLines: 3,
                maxLines: 8,
                label: l10n.wbAgentInstructionContent,
                onChanged: (value) => textDraft = value,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l10n.common_cancel),
          ),
          if (editing != null)
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialog, (clear: true, title: '', text: '')),
              child: Text(l10n.common_delete),
            )
          else if (items.isNotEmpty)
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialog, (clear: true, title: '', text: '')),
              child: Text(l10n.wbClearInstructions),
            ),
          FilledButton(
            key: const ValueKey('workbench-instruction-save'),
            onPressed: () => Navigator.pop(
              dialog,
              (clear: false, title: titleDraft, text: textDraft),
            ),
            child: Text(l10n.common_save),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    if (result.clear) {
      if (editingIndex != null) {
        await _persistInstructions(global, [
          for (var i = 0; i < items.length; i++)
            if (i != editingIndex) items[i],
        ]);
      } else {
        await _persistInstructions(global, const []);
      }
      return;
    }
    final cleanedText = result.text.trim();
    if (cleanedText.isEmpty) {
      if (editingIndex != null) {
        await _persistInstructions(global, [
          for (var i = 0; i < items.length; i++)
            if (i != editingIndex) items[i],
        ]);
      }
      return;
    }
    final cleanedTitle = result.title.trim();
    if (editingIndex != null) {
      await _persistInstructions(global, [
        for (var i = 0; i < items.length; i++)
          if (i == editingIndex)
            items[i].copyWith(title: cleanedTitle, text: cleanedText)
          else
            items[i],
      ]);
    } else {
      await _persistInstructions(global, [
        ...items,
        _WorkbenchAgentInstruction(
          id: const Uuid().v4(),
          title: cleanedTitle,
          text: cleanedText,
        ),
      ]);
    }
  }

  Widget _instructionPresetBar() {
    Widget picker({
      required bool global,
      required String label,
      required List<({String id, String title, String text})> presets,
    }) => PopupMenuButton<({String id, String title, String text})>(
      tooltip: label,
      color: WorkbenchTokens.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: WorkbenchTokens.border),
      ),
      onSelected: (preset) => unawaited(
        _persistInstructions(global, [
          _WorkbenchAgentInstruction(
            id: preset.id.isEmpty ? const Uuid().v4() : preset.id,
            title: preset.title,
            text: preset.text,
            enabled: true,
          ),
        ]),
      ),
      itemBuilder: (_) => [
        for (final preset in presets)
          PopupMenuItem(
            value: preset,
            child: Text(
              preset.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: UiText.sans(12, color: WorkbenchTokens.ink),
            ),
          ),
      ],
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: WorkbenchTokens.card,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: WorkbenchTokens.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            const Icon(
              Icons.tune,
              size: 13,
              color: WorkbenchTokens.accent,
            ),
            Text(
              label,
              style: UiText.sans(
                11.5,
                weight: FontWeight.w500,
                color: WorkbenchTokens.ink,
              ),
            ),
            const Icon(
              Icons.keyboard_arrow_down,
              size: 14,
              color: WorkbenchTokens.muted,
            ),
          ],
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      decoration: const BoxDecoration(
        color: WorkbenchTokens.canvas,
        border: Border(bottom: BorderSide(color: WorkbenchTokens.rowDivider)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '指令预设',
            style: UiText.sans(
              11,
              weight: FontWeight.w600,
              color: WorkbenchTokens.muted,
            ),
          ),
          if (_globalPresets.isNotEmpty)
            picker(global: true, label: '全局指令', presets: _globalPresets),
          if (_sessionPresets.isNotEmpty)
            picker(global: false, label: '会话指令', presets: _sessionPresets),
        ],
      ),
    );
  }

  Widget _confirmedCard(
    ({
      ComfyUIAgentDraft draft,
      String positive,
      String negative,
      String? pass2Positive,
      String? pass2Negative,
      bool expanded,
    })
    summary,
  ) {
    final config = summary.draft.configuration;
    final params = config.parameters;
    final template = ComfyUITextToImage.templateFor(params);
    final isDual = config.pass2Parameters != null;
    final title = params.importedWorkflow != null
        ? '${template.name} · v${template.version}'
        : (params.anima != null ? 'Diffusion Models' : 'Checkpoint');
    return WorkbenchCard(
      key: const ValueKey('workbench-agent-confirmed-card'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      color: WorkbenchTokens.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: Text(
                  '已确认生成',
                  style: UiText.sans(
                    11,
                    weight: FontWeight.w600,
                    color: const Color(0xFF059669),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isDual ? '$title（双采串联）' : title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: UiText.sans(
                    12.5,
                    weight: FontWeight.w600,
                    color: WorkbenchTokens.ink,
                  ),
                ),
              ),
              Text(
                '${params.width}×${params.height} · ${params.steps}步',
                style: UiText.mono(11, color: WorkbenchTokens.muted),
              ),
              const SizedBox(width: 8),
              InkWell(
                key: const ValueKey('workbench-agent-confirmed-toggle'),
                borderRadius: BorderRadius.circular(6),
                onTap: () => setState(() {
                  _confirmedSummary = (
                    draft: summary.draft,
                    positive: summary.positive,
                    negative: summary.negative,
                    pass2Positive: summary.pass2Positive,
                    pass2Negative: summary.pass2Negative,
                    expanded: !summary.expanded,
                  );
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  child: Text(
                    summary.expanded ? '收起参数' : '展开参数',
                    style: UiText.sans(
                      11.5,
                      weight: FontWeight.w500,
                      color: WorkbenchTokens.accent,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (summary.expanded) ...[
            const Divider(height: 1, color: WorkbenchTokens.rowDivider),
            Text(
              '正向提示词（EN）：${summary.positive}',
              style: UiText.sans(11.5, color: WorkbenchTokens.ink),
            ),
            if (summary.negative.trim().isNotEmpty)
              Text(
                '负向提示词（EN）：${summary.negative}',
                style: UiText.sans(11, color: WorkbenchTokens.muted),
              ),
            if (summary.pass2Positive != null &&
                summary.pass2Positive != summary.positive)
              Text(
                '二采正向（EN）：${summary.pass2Positive}',
                style: UiText.sans(11.5, color: WorkbenchTokens.ink),
              ),
          ],
        ],
      ),
    );
  }

  Widget _confirmation(ComfyUIAgentDraft draft) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final configuration = draft.configuration;
    final params = configuration.parameters;
    final missing = configuration.missingLoras;
    final template = ComfyUITextToImage.templateFor(params);
    final models = params.anima;
    final imported = params.importedWorkflow != null;
    final values = params.toJson();
    final hasZh = _positiveZh.text.trim().isNotEmpty;
    final showZh = _showChinesePrompts && hasZh;

    Widget paramCell(String label, String val) => SizedBox(
      width: 148,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          Text(label, style: UiText.sans(10.5, color: WorkbenchTokens.faint)),
          Text(
            val,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: UiText.mono(
              11.5,
              weight: FontWeight.w500,
              color: WorkbenchTokens.ink,
            ),
          ),
        ],
      ),
    );

    return WorkbenchCard(
      key: const ValueKey('workbench-agent-card'),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Text(
                      '— WORKFLOW / ${configuration.pass2Parameters != null ? 'DUAL-PASS DRAFT' : 'DRAFT'}',
                      style: UiText.sans(
                        10.5,
                        weight: FontWeight.w600,
                        letterSpacing: 1.0,
                        color: WorkbenchTokens.faint,
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          imported
                              ? '${template.name} · v${template.version}'
                              : l10n.wbAgentReview,
                          style: UiText.sans(
                            15,
                            weight: FontWeight.w700,
                            color: WorkbenchTokens.ink,
                          ),
                        ),
                        if (imported)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: WorkbenchTokens.canvas,
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: WorkbenchTokens.border),
                            ),
                            child: Text(
                              '${l10n.wbWorkflowOutput} · #${template.outputSlots.single.nodeId}',
                              style: UiText.mono(
                                10.5,
                                color: WorkbenchTokens.muted,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (hasZh)
                InkWell(
                  key: const ValueKey('workbench-agent-lang-toggle'),
                  borderRadius: BorderRadius.circular(7),
                  onTap: () =>
                      setState(() => _showChinesePrompts = !_showChinesePrompts),
                  child: Container(
                    height: 30,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: WorkbenchTokens.canvas,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: WorkbenchTokens.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 5,
                      children: [
                        const Icon(
                          Icons.translate,
                          size: 14,
                          color: WorkbenchTokens.accent,
                        ),
                        Text(
                          showZh ? '中文（送入绘画：EN）' : 'EN（点击切回中文）',
                          style: UiText.sans(
                            11.5,
                            weight: FontWeight.w500,
                            color: WorkbenchTokens.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: WorkbenchTokens.canvas,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: WorkbenchTokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Text(
                  '参数与配置',
                  style: UiText.sans(
                    12,
                    weight: FontWeight.w600,
                    color: WorkbenchTokens.ink,
                  ),
                ),
                if (imported)
                  Wrap(
                    spacing: 14,
                    runSpacing: 8,
                    children: [
                      for (final slot in template.parameterSlots)
                        if (slot.id != 'positive' && slot.id != 'negative')
                          paramCell(
                            '${slot.label} · ${slot.field}',
                            '${slot.id == 'seed' ? draft.seed : values[slot.id]}',
                          ),
                    ],
                  )
                else
                  Wrap(
                    spacing: 14,
                    runSpacing: 8,
                    children: [
                      paramCell(l10n.generation_seed, '${draft.seed}'),
                      paramCell(
                        '${l10n.wbWidth} × ${l10n.wbHeight}',
                        '${params.width} × ${params.height}',
                      ),
                      paramCell(
                        '${l10n.wbSteps} / ${l10n.wbCfg}',
                        '${params.steps} / ${params.cfg}',
                      ),
                      paramCell(
                        '${l10n.generation_sampler} / ${l10n.wbScheduler}',
                        '${params.sampler} / ${params.scheduler}',
                      ),
                      if (models == null && (params.checkpoint ?? '').isNotEmpty)
                        paramCell(l10n.wbCheckpoint, params.checkpoint!)
                      else if (models != null) ...[
                        paramCell(l10n.wbDiffusionModels, models.diffusionModel),
                        paramCell(l10n.wbTextEncoder, models.textEncoder),
                        paramCell(l10n.wbVae, models.vae),
                      ],
                    ],
                  ),
                if (!imported && params.loras.isNotEmpty)
                  for (final (index, lora) in params.loras.indexed)
                    Text(
                      '${index + 1}. ${lora.name} · ${l10n.wbModelWeight} ${lora.modelStrength} · ${l10n.wbClipWeight} ${lora.clipStrength}',
                      style: UiText.mono(11, color: WorkbenchTokens.muted),
                    ),
                if (imported)
                  Text(
                    l10n.wbWorkflowPreserveLora,
                    style: UiText.sans(11, color: WorkbenchTokens.faint),
                  ),
              ],
            ),
          ),
          if (missing.isNotEmpty)
            Text(
              '${l10n.wbAgentMissingLoras}\n${missing.join('\n')}',
              style: TextStyle(color: colors.error),
            ),
          WorkbenchLabeledField(
            fieldKey: const ValueKey('workbench-agent-positive'),
            controller: showZh ? _positiveZh : _positive,
            label: showZh ? '${l10n.wbPositive}（中文预览）' : '${l10n.wbPositive}（EN）',
            maxLength: 16000,
            minLines: 2,
            maxLines: 5,
            onChanged: (_) => setState(() {}),
          ),
          if (!imported ||
              template.parameterSlots.any((slot) => slot.id == 'negative'))
            WorkbenchLabeledField(
              fieldKey: const ValueKey('workbench-agent-negative'),
              controller: showZh && _negativeZh.text.trim().isNotEmpty
                  ? _negativeZh
                  : _negative,
              label: showZh && _negativeZh.text.trim().isNotEmpty
                  ? '${l10n.wbNegative}（中文预览）'
                  : l10n.wbNegative,
              maxLength: 16000,
              minLines: 1,
              maxLines: 3,
            ),
          if (configuration.pass2Parameters != null &&
              !configuration.samePrompts) ...[
            const Divider(height: 1, color: WorkbenchTokens.rowDivider),
            WorkbenchLabeledField(
              fieldKey: const ValueKey('workbench-agent-pass2-positive'),
              controller: showZh && _pass2PositiveZh.text.trim().isNotEmpty
                  ? _pass2PositiveZh
                  : _pass2Positive,
              label: showZh && _pass2PositiveZh.text.trim().isNotEmpty
                  ? '二采 ${l10n.wbPositive}（中文预览）'
                  : '二采 ${l10n.wbPositive}（EN）',
              maxLength: 16000,
              minLines: 2,
              maxLines: 5,
              onChanged: (_) => setState(() {}),
            ),
            WorkbenchLabeledField(
              fieldKey: const ValueKey('workbench-agent-pass2-negative'),
              controller: showZh && _pass2NegativeZh.text.trim().isNotEmpty
                  ? _pass2NegativeZh
                  : _pass2Negative,
              label: showZh && _pass2NegativeZh.text.trim().isNotEmpty
                  ? '二采 ${l10n.wbNegative}（中文预览）'
                  : '二采 ${l10n.wbNegative}',
              maxLength: 16000,
              minLines: 1,
              maxLines: 3,
            ),
          ],
          if (params.roles.isNotEmpty &&
              params.appendRoles &&
              ComfyUITextToImageParameters.canAppendRoles(
                params.importedWorkflow,
              )) ...[
            Text(l10n.wbEffectivePositive),
            SelectableText(
              comfyUIEffectivePositive(
                _positive.text,
                params.roles,
                append: true,
              ),
            ),
          ],
          for (final role in params.roles)
            if (role.slotId != null &&
                template.parameterSlots.any((slot) => slot.id == role.slotId))
              Text(
                '${role.name} · ${role.text}',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
          if (_stale)
            Text(l10n.wbAgentStale, style: TextStyle(color: colors.error)),
          const Divider(height: 1, color: WorkbenchTokens.rowDivider),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 6,
            children: [
              TextButton(
                key: const ValueKey('workbench-agent-reject'),
                onPressed: () {
                  setState(() => _draft = null);
                  unawaited(_saveChat());
                },
                child: Text(l10n.wbAgentReject),
              ),
              if (_stale)
                OutlinedButton(
                  key: const ValueKey('workbench-agent-refresh'),
                  onPressed: widget.configuration == null
                      ? null
                      : () => setState(
                          () => _prepare(_positive.text, _negative.text),
                        ),
                  child: Text(l10n.wbAgentRefresh),
                ),
              FilledButton(
                key: const ValueKey('workbench-agent-confirm'),
                onPressed:
                    _stale ||
                        widget.busy ||
                        missing.isNotEmpty ||
                        _positive.text.trim().isEmpty
                    ? null
                    : _confirm,
                child: Text(l10n.wbAgentConfirm),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _taskLine(String id, {bool artifact = false}) {
    final l10n = context.l10n;
    final record = _records[id];
    final status = record?.status;
    final text = switch (status) {
      null ||
      ComfyUIGenerationStatus.preparing ||
      ComfyUIGenerationStatus.submitting => l10n.wbSubmitting,
      ComfyUIGenerationStatus.queued => l10n.wbQueued,
      ComfyUIGenerationStatus.running => l10n.wbRunning,
      ComfyUIGenerationStatus.completed => l10n.wbCompleted,
      ComfyUIGenerationStatus.failed => l10n.wbFailed,
      ComfyUIGenerationStatus.cancelled => l10n.wbCancelled,
      ComfyUIGenerationStatus.submissionUnknown => l10n.wbUnknown,
      ComfyUIGenerationStatus.lost => l10n.wbLost,
      ComfyUIGenerationStatus.trackingUnavailable => l10n.wbUnavailable,
      ComfyUIGenerationStatus.stoppedTracking => l10n.wbStopped,
    };
    final progress =
        widget.task?.taskId == id && status == ComfyUIGenerationStatus.running
        ? widget.progress
        : null;
    return WorkbenchCard(
      key: ValueKey('workbench-agent-task-$id'),
      padding: const EdgeInsets.all(12),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text(
              progress == null
                  ? text
                  : '$text · ${progress.currentStep} / ${progress.totalSteps}',
            ),
            SelectableText(id, style: Theme.of(context).textTheme.labelSmall),
            if (record?.detail case final detail?)
              if (status == ComfyUIGenerationStatus.failed) Text(detail),
            if (status == ComfyUIGenerationStatus.completed &&
                record?.outputPath != null) ...[
              Image.file(
                File(record!.outputPath!),
                height: 260,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Text(l10n.wbImageUnavailable),
              ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => widget.openResult(record),
                    child: Text(l10n.wbAgentOpenImage),
                  ),
                  if (artifact)
                    TextButton(
                      key: ValueKey('workbench-agent-gallery-$id'),
                      onPressed: () => widget.locateResult(record),
                      child: Text(l10n.wbAgentLocateGallery),
                    ),
                ],
              ),
            ],
          ],
        ),
    );
  }
}

class _WorkbenchAgentInstruction {
  const _WorkbenchAgentInstruction({
    required this.id,
    this.title = '',
    required this.text,
    this.enabled = true,
  });

  final String id;
  final String title;
  final String text;
  final bool enabled;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'text': text,
    'enabled': enabled,
  };

  _WorkbenchAgentInstruction copyWith({
    String? title,
    String? text,
    bool? enabled,
  }) => _WorkbenchAgentInstruction(
    id: id,
    title: title ?? this.title,
    text: text ?? this.text,
    enabled: enabled ?? this.enabled,
  );
}

List<_WorkbenchAgentInstruction> _decodeAgentInstructions(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const [];
  if (trimmed.startsWith('[')) {
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is List) {
        final items = <_WorkbenchAgentInstruction>[];
        for (final entry in decoded.whereType<Map>()) {
          final text = entry['text'];
          if (text is! String || text.trim().isEmpty) continue;
          final id = entry['id'];
          final title = entry['title'];
          items.add(
            _WorkbenchAgentInstruction(
              id: id is String && id.isNotEmpty ? id : 'item-${items.length}',
              title: title is String ? title : '',
              text: text,
              enabled: entry['enabled'] != false,
            ),
          );
        }
        return items;
      }
    } catch (_) {
      // Fall back to legacy plain-text instruction storage.
    }
  }
  return [
    _WorkbenchAgentInstruction(id: 'legacy', text: raw, enabled: true),
  ];
}

String _encodeAgentInstructions(List<_WorkbenchAgentInstruction> items) {
  if (items.isEmpty) return '';
  if (items.length == 1) {
    final single = items.single;
    if (single.title.trim().isEmpty &&
        single.enabled &&
        !single.text.trim().startsWith('[')) {
      return single.text;
    }
  }
  return jsonEncode([for (final item in items) item.toJson()]);
}

String composeWorkbenchAgentInstructions(String raw) {
  final active = [
    for (final item in _decodeAgentInstructions(raw))
      if (item.enabled && item.text.trim().isNotEmpty)
        item.title.trim().isNotEmpty
            ? '[${item.title.trim()}]\n${item.text.trim()}'
            : item.text.trim(),
  ];
  return active.join('\n\n');
}

String _composeAgentInstructions(String raw) =>
    composeWorkbenchAgentInstructions(raw);

class _InstructionEntryTile extends StatelessWidget {
  const _InstructionEntryTile({
    super.key,
    required this.item,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final _WorkbenchAgentInstruction item;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final preview = item.text.length > 240
        ? '${item.text.characters.take(240)}…'
        : item.text;
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(6, 6, 4, 6),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            value: item.enabled,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: (value) => onToggle(value ?? false),
          ),
          Expanded(
            child: Opacity(
              opacity: item.enabled ? 1 : 0.55,
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    if (item.title.trim().isNotEmpty)
                      Text(
                        item.title.trim(),
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    Text(
                      preview,
                      style: theme.textTheme.bodySmall,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.common_edit,
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: l10n.common_delete,
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: onDelete,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    );
  }
}
