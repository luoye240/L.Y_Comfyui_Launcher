part of 'comfyui_workbench.dart';

extension _WorkbenchOnlineGallery on ComfyUIWorkbenchState {
  void _openWorkbenchOnlineGallery() {
    _edit(() {
      _onlineOpen = true;
      _onlineVisited = true;
      _galleryOpen = false;
      _blocksOpen = false;
      _loraCombosOpen = false;
      _statisticsOpen = false;
      _obfuscationOpen = false;
      _settingsOpen = false;
      _onlineInitialization ??= _prepareWorkbenchOnlineGallery();
    });
  }

  Future<void> _prepareWorkbenchOnlineGallery() async {
    await widget.prepareOnline?.call();
  }

  Widget _workbenchOnlineGallery() => FutureBuilder<void>(
    future: _onlineInitialization,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(
          child: TextButton(
            onPressed: () => _edit(
              () => _onlineInitialization = _prepareWorkbenchOnlineGallery(),
            ),
            child: Text(context.l10n.common_retry),
          ),
        );
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      return ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWith(
            (_) => SecureStorageService(
              galleryCredentialPrefix: 'comfyui_workbench_',
            ),
          ),
        ],
        child: OnlineWiring(
          key: const ValueKey('workbench-online-gallery'),
          draftSummary: (_positive.expandedText.length, _roles.length),
          captureTransfer: _captureOnlineTransfer,
        ),
      );
    },
  );

  OnlineGalleryTransfer _captureOnlineTransfer() {
    final saved = _draftData();
    final encoded = jsonEncode(saved);
    return (detail, mode, mediaIndex, alive) async {
      final prompt = detail.promptForMedia(mediaIndex) ?? '';
      final negative =
          detail.media.elementAtOrNull(mediaIndex)?.negativePrompt ?? '';
      if (prompt.trim().isEmpty ||
          !_hasSlot('positive') ||
          mode == OnlineSendMode.withParams) {
        throw StateError(context.l10n.onlineGallery_noTagInfo);
      }

      void check() {
        if (!mounted ||
            _shuttingDown ||
            !_onlineOpen ||
            !alive() ||
            encoded != jsonEncode(_draftData())) {
          throw StateError(_formLocale.bridge_conflict);
        }
      }

      check();
      await widget.store.backUpGenerationDraft(saved);
      check();
      _edit(() {
        _positive.text = prompt;
        if (_hasSlot('negative')) _negative.text = negative;
        if (mode == OnlineSendMode.replace) {
          _roles.clear();
          _resetRolePrompts();
        }
        _formDraftVersion++;
        _negativeTab = false;
        _onlineOpen = false;
        _editorOpen = true;
      });
      await _persistDraft();
    };
  }
}
