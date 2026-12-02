part of 'comfyui_workbench_agent.dart';

extension _WorkbenchWofAgent on ComfyUIWorkbenchAgentState {
  Widget _wofPanel(BuildContext context) {
    final l10n = context.l10n;
    final now = DateTime.now();
    const workspaceId = 'comfyui-workbench';
    final workspace = AgentWorkspaceInfo(
      id: workspaceId,
      name: l10n.wbTitle,
      chatCount: _archive.length,
    );
    AgentChatInfo info(ComfyUIChat chat) => AgentChatInfo(
      id: chat.id,
      title: chat.title.trim().isEmpty ? l10n.wbAgentNewChat : chat.title,
      createdAt: chat.updatedAt,
    );
    final chat = _archive[_chatId];
    final active = chat == null
        ? AgentChatInfo(id: _chatId, title: l10n.wbAgentNewChat, createdAt: now)
        : info(chat);
    final turns = <AgentTurn>[];
    String? source;
    int? sourceIndex;
    final replies = <AgentBlock>[];
    void flush({bool includeLive = false}) {
      final input = source;
      if (input == null) return;
      final attached = sourceIndex == null
          ? const <ComfyUIAgentAttachedImage>[]
          : (_lineImages[sourceIndex] ?? const <ComfyUIAgentAttachedImage>[]);
      final blocks = List<AgentBlock>.of(replies);
      if (includeLive && _sending && _liveThinking.isNotEmpty) {
        blocks.add(AgentThinkingBlock(_liveThinking, live: true));
      }
      turns.add(
        AgentTurn(
          id: '$_chatId-${turns.length}',
          user: AgentUserMessage(
            text: input,
            at: active.createdAt,
            images: [
              for (final img in attached)
                AgentImage(
                  id: img.id,
                  image: MemoryImage(img.previewBytes),
                  width: img.width,
                  height: img.height,
                  label: img.name,
                  source: AgentImageSource.attachment,
                ),
            ],
          ),
          reply: blocks.isEmpty
              ? null
              : AgentReply(
                  blocks: blocks,
                  live: includeLive && _sending,
                ),
        ),
      );
      replies.clear();
    }

    for (var i = 0; i < _conversation.length; i++) {
      final line = _conversation[i];
      if (line.user) {
        flush();
        source = line.text;
        sourceIndex = i;
      } else {
        if (_lineThinking[i] case final thought? when thought.isNotEmpty) {
          replies.add(AgentThinkingBlock(thought));
        }
        if (line.text case final reply? when reply.isNotEmpty) {
          replies.add(AgentTextBlock(reply));
        }
      }
    }
    flush(includeLive: true);
    final params = widget.configuration?.parameters;
    final model = _configuredModel;
    final view = AgentViewData(
      now: now,
      workspace: workspace,
      chat: active,
      workspaces: [workspace],
      chats: [
        active,
        for (final chat in _archive.values)
          if (chat.id != _chatId) info(chat),
      ],
      composer: AgentComposerData(
        text: _input.text,
        canSend:
            _loaded &&
            !_sending &&
            (_input.text.trim().isNotEmpty || _attachments.isNotEmpty),
        enterSends: widget.enterSends,
        canAttachCanvas:
            widget.hasCanvasImage && widget.readCanvasImage != null,
        importing: _importingImages,
        attachments: [
          for (final att in _attachments)
            AgentAttachment(
              id: att.id,
              name: att.name,
              image: MemoryImage(att.previewBytes),
              width: att.width,
              height: att.height,
              metadata: att.metadata,
            ),
        ],
      ),
      thread: turns,
      shelf: const AgentShelfData(),
      usage: const AgentUsageData(),
      models: [
        if (model != null && model.isNotEmpty)
          AgentModelOption(
            providerId: workspaceId,
            modelId: model,
            label: model,
            provider: l10n.wbAgentModelSettings,
            selected: true,
          ),
      ],
      thinking: AgentThinkingData(
        options: [
          ('off', l10n.wbAgentThinkingOff),
          ('medium', l10n.wbAgentThinkingOn),
        ],
        selected: widget.thinkingEnabled ? 'medium' : 'off',
        followsModel: false,
      ),
      permission: AgentPermissionMode.ask,
      mentions: const [],
      skills: const [],
      quick: const [],
      memory: AgentMemoryData(
        globalInstructions: _composeAgentInstructions(
          widget.globalInstructions,
        ),
        chatPrefix: _composeAgentInstructions(_conversationInstructions),
      ),
      status: _sending ? AgentRunStatus.working : AgentRunStatus.idle,
      error: _error,
      loading: !_loaded,
      revision: Object.hash(
        _conversation.length,
        _lineThinking.length,
        _liveThinking.length,
        _attachments.length,
        _importingImages,
        widget.thinkingEnabled,
      ),
      draft: params == null
          ? null
          : AgentDraftSummary(
              model:
                  params.anima?.diffusionModel ??
                  params.checkpoint ??
                  params.importedWorkflow?.name ??
                  '',
              prompt: params.positive,
              width: params.width,
              height: params.height,
              characters: params.roles.length,
              references: params.referenceImages.length,
            ),
    );
    return AgentPanel(
      data: view,
      actions: _wofActions(),
      selectedTab: AgentTab.values[_pane.index],
      onTabChanged: (tab) =>
          _changeView(() => _pane = _AgentPane.values[tab.index]),
      slots: AgentSlots(
        workbench: true,
        historyOpen: _historyOpen,
        onHistory: toggleHistory,
        closeFocus: widget.closeFocus,
        dropTarget: (context, onHover, child) {
          if (Platform.environment['FLUTTER_TEST'] == 'true') {
            return child;
          }
          return DropRegion(
            formats: Formats.standardFormats,
            onDropOver: (event) {
              final ok = event.session.allowedOperations.contains(
                DropOperation.copy,
              );
              onHover(ok);
              return ok ? DropOperation.copy : DropOperation.none;
            },
            onDropLeave: (_) => onHover(false),
            onPerformDrop: (event) async {
              onHover(false);
              await _handleComposerDrop(event);
            },
            child: child,
          );
        },
        renderTab: (tab, original) => Material(
          type: MaterialType.transparency,
          child: switch (tab) {
            AgentTab.chat => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_globalPresets.isNotEmpty || _sessionPresets.isNotEmpty)
                  _instructionPresetBar(),
                Expanded(
                  child: _draft != null ||
                          _confirmedSummary != null ||
                          _conversation.any((line) => line.taskId != null)
                      ? _taskChat()
                      : KeyedSubtree(
                          key: const ValueKey('workbench-agent-conversation'),
                          child: original,
                        ),
                ),
              ],
            ),
            AgentTab.shelf => _artifactList(),
            AgentTab.memory => _instructions(),
          },
        ),
      ),
    );
  }

  AgentActions _wofActions() => AgentActions(
    onClose: widget.onClosePanel,
    onNewChat: () async {
      await closeConversation();
      return true;
    },
    onSelectChat: (id) async {
      final chat = _archive[id];
      if (chat == null) return false;
      await _switchChat(chat);
      return true;
    },
    onRenameChat: (_, _) => _unsupported(),
    onSelectWorkspace: (_) => _unsupported(),
    onCreateWorkspace: (_) => _unsupported(),
    onRenameWorkspace: (_, _) => _unsupported(),
    onOpenWorkspaceFolder: () {},
    onCompact: _unsupported,
    onExport: _unsupported,
    onOpenSettings: widget.onOpenModels,
    onComposerChanged: (text) => _changeView(() => _input.text = text),
    onSend: ({required steer}) async {
      await _send();
      return true;
    },
    onStop: () async {
      _stopRequest();
      return true;
    },
    onPickImages: _pickComposerImages,
    onAttachCanvas: _attachCanvasImage,
    onAttachImage: (_) => _unsupported(),
    onPaste: _pasteComposer,
    onRemoveAttachment: (id) async {
      var removed = false;
      _changeView(() {
        final before = _attachments.length;
        _attachments.removeWhere((item) => item.id == id);
        removed = _attachments.length < before;
      });
      return removed;
    },
    onEditQueued: (_, _) => _unsupported(),
    onSteerQueued: (_) => _unsupported(),
    onWithdrawQueued: (_) => _unsupported(),
    onRestoreQueued: (_) => _unsupported(),
    onResendFrom: (_, _, _) => _unsupported(),
    onRegenerate: _unsupported,
    onAnswer: (_, _) {},
    onCancelAsk: (_) {},
    onApprove: (_, _) {},
    onCancelApproval: (_) {},
    onDecideGate: (_, {required confirm}) {},
    onUndoDiff: (_) => _unsupported(),
    onUndoDiffs: (_) => _unsupported(),
    onRevealImage: (_) {},
    onOpenFile: (_) {},
    onOpenLink: (_) {},
    onSelectModel: (_, _) => _unsupported(),
    onOpenModelSettings: widget.onOpenModels,
    onThinking: (effort) async {
      final enabled = effort != null && effort != 'off';
      if (enabled == widget.thinkingEnabled) return true;
      widget.onThinkingChanged?.call(enabled);
      return true;
    },
    onPermission: (_) => _unsupported(),
    onRefreshUsage: () async {},
    onDismissNotices: () {},
    onRetryInit: () => unawaited(_loadChats()),
    onEditMemory: (target) {
      if (target == AgentMemoryTarget.global ||
          target == AgentMemoryTarget.chatPrefix) {
        final global = target == AgentMemoryTarget.global;
        final items = _decodeAgentInstructions(
          global ? widget.globalInstructions : _conversationInstructions,
        );
        unawaited(
          _editInstructionItem(
            global: global,
            items: items,
            editingIndex: items.length == 1 ? 0 : null,
          ),
        );
      }
    },
    onDeleteChat: (_) async => null,
    onDeleteWorkspace: (_) async => null,
    onUndoDelete: (_) => _unsupported(),
    onSearchChats: (_) async => const [],
    onImageAction: (_, _) => _unsupported(),
    onSilenceBypass: _unsupported,
    onContinue: _unsupported,
    onAdjustLimit: widget.onOpenModels,
    onOpenSettingAt: (_, _) => widget.onOpenModels(),
  );

  Future<bool> _unsupported() async => false;

  Future<bool> _addAttachedBytes(String name, Uint8List bytes) async {
    final mime = agentImageMime(bytes);
    if (mime == null) return false;
    final size = NaiResolutionAdapter.readImageSize(bytes);
    final visual = await agentAttachmentVisualBytes(bytes, mime);
    final optimized = await optimizePromptAssistantImagePartForUpload(
      PromptAssistantImagePart(
        bytes: visual,
        mimeType: mime == 'image/bmp' ? 'image/png' : mime,
      ),
    );
    if (!mounted || _shuttingDown) return false;
    _changeView(() {
      _attachments.add((
        id: const Uuid().v4(),
        name: name,
        previewBytes: visual,
        uploadBytes: optimized.bytes,
        uploadMimeType: optimized.mimeType,
        width: size?.$1,
        height: size?.$2,
        metadata: null,
      ));
    });
    return true;
  }

  Future<bool> _pickComposerImages() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: true,
      withData: true,
    );
    if (picked == null || picked.files.isEmpty) return false;
    _changeView(() => _importingImages += picked.files.length);
    var added = false;
    try {
      for (final file in picked.files) {
        final bytes =
            file.bytes ??
            (file.path != null ? await File(file.path!).readAsBytes() : null);
        if (bytes == null || bytes.isEmpty) continue;
        if (await _addAttachedBytes(file.name, bytes)) {
          added = true;
        }
      }
    } finally {
      if (mounted && !_shuttingDown) {
        _changeView(() {
          _importingImages = (_importingImages - picked.files.length).clamp(
            0,
            1000,
          );
        });
      }
    }
    return added;
  }

  Future<bool> _attachCanvasImage() async {
    final reader = widget.readCanvasImage;
    if (reader == null) return false;
    _changeView(() => _importingImages++);
    try {
      final canvas = await reader();
      if (canvas == null || canvas.bytes.isEmpty) return false;
      return await _addAttachedBytes(canvas.name, canvas.bytes);
    } finally {
      if (mounted && !_shuttingDown) {
        _changeView(() {
          _importingImages = (_importingImages - 1).clamp(0, 1000);
        });
      }
    }
  }

  Future<String?> _pasteComposer() async {
    final clipboard = SystemClipboard.instance;
    if (clipboard != null) {
      try {
        final reader = await clipboard.read();
        var attachedAny = false;
        final names = <String>[];
        for (final item in reader.items) {
          final data = await DroppedFileReader.read(
            item,
            allowVibeFiles: false,
            allowRemoteImages: false,
            logTag: 'WorkbenchAgentPaste',
          );
          if (data != null && data.bytes.isNotEmpty) {
            if (await _addAttachedBytes(data.fileName, data.bytes)) {
              attachedAny = true;
            } else {
              names.add(data.sourcePath ?? data.fileName);
            }
          }
        }
        if (attachedAny) {
          return names.isEmpty ? null : names.join('\n');
        }
      } catch (_) {
        // Fall through to plain-text clipboard read.
      }
    }
    return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
  }

  Future<void> _handleComposerDrop(PerformDropEvent event) async {
    final items = event.session.items;
    if (items.isEmpty) return;
    _changeView(() => _importingImages += items.length);
    try {
      for (final item in items) {
        final reader = item.dataReader;
        if (reader == null) continue;
        final data = await DroppedFileReader.read(
          reader,
          allowVibeFiles: false,
          allowRemoteImages: false,
          logTag: 'WorkbenchAgentDrop',
        );
        if (data == null || data.bytes.isEmpty) continue;
        await _addAttachedBytes(data.fileName, data.bytes);
      }
    } finally {
      if (mounted && !_shuttingDown) {
        _changeView(() {
          _importingImages = (_importingImages - items.length).clamp(0, 1000);
        });
      }
    }
  }
}
