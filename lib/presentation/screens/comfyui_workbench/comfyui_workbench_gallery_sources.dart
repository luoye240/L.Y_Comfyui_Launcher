part of 'comfyui_workbench.dart';

extension _WorkbenchGallerySources on ComfyUIWorkbenchState {
  Future<void> _restoreFolderIndex() async {
    final images = await widget.store.loadGalleryFolderIndex();
    if (!mounted || _shuttingDown || images.isEmpty) return;
    final roots = _galleryFolders.roots;
    _edit(() {
      _folderImages = {
        for (final entry in images.entries)
          if (roots.any(
            (root) =>
                comfyUIFolderContains(root, entry.value.record.outputPath),
          ))
            entry.key: entry.value,
      };
      _combineWorkSources();
    });
  }

  void _openWorkFiles() {
    unawaited(_refreshWorkFiles());
    if (!_foldersScanned && !_folderScanning) unawaited(_scanGalleryFolders());
  }

  void _combineWorkSources() {
    final combined =
        <ComfyUIGenerationRecord>[
          ..._gallery,
          for (final image in _folderImages.values) image.record,
        ]..sort((a, b) {
          final date = (b.completedAt?.millisecondsSinceEpoch ?? 0).compareTo(
            a.completedAt?.millisecondsSinceEpoch ?? 0,
          );
          return date == 0 ? a.taskId.compareTo(b.taskId) : date;
        });
    _works = ComfyUIWorks(combined, {
      for (final record in _gallery)
        if (_works.files[record.taskId] case final file?) record.taskId: file,
      for (final image in _folderImages.values) image.record.taskId: image.file,
    });
  }

  Future<void> _scanGalleryFolders() async {
    final roots = _galleryFolders.roots;
    final scan = ++_folderScanId;
    if (roots.isEmpty) {
      _edit(() {
        _folderScanning = false;
        _foldersScanned = true;
        _inaccessibleFolders = 0;
        if (_folderImages.isNotEmpty) {
          _folderImages = {};
          _combineWorkSources();
        }
      });
      unawaited(_refreshWorkFiles());
      return;
    }
    _edit(() => _folderScanning = true);
    try {
      await _folderIndexWarmup;
      if (!mounted || _shuttingDown || scan != _folderScanId) return;
      final previous = _folderImages;
      final scanned = await scanComfyUIGalleryFolders(
        roots,
        previous,
        onBatch: (images) {
          if (!mounted ||
              _shuttingDown ||
              scan != _folderScanId ||
              !_folderScanning) {
            return;
          }
          _edit(() {
            _folderImages = {..._folderImages, ...images};
            _combineWorkSources();
          });
        },
      );
      if (!mounted || _shuttingDown || scan != _folderScanId) return;
      _edit(() {
        _folderImages = scanned.images;
        _inaccessibleFolders = scanned.inaccessible;
        _folderScanning = false;
        _foldersScanned = true;
        _combineWorkSources();
      });
      if (scanned.images.length != previous.length ||
          scanned.images.entries.any((entry) {
            final old = previous[entry.key];
            return old == null ||
                old.file.bytes != entry.value.file.bytes ||
                old.file.modifiedAt != entry.value.file.modifiedAt;
          })) {
        unawaited(
          widget.store.saveGalleryFolderIndex(scanned.images).catchError((
            Object error,
          ) {
            if (mounted && !_shuttingDown) {
              _edit(() => _error = context.l10n.wbSettingsError);
            }
          }),
        );
      }
      unawaited(_refreshWorkFiles());
    } catch (_) {
      if (!mounted || _shuttingDown || scan != _folderScanId) return;
      _edit(() {
        _folderScanning = false;
        _foldersScanned = true;
        _error = context.l10n.wbSettingsError;
      });
    }
  }

  Future<void> _chooseGalleryFolder() async {
    try {
      final chosen = await FilePicker.platform.getDirectoryPath(
        dialogTitle: context.l10n.wbAddGalleryFolder,
      );
      if (!mounted || _shuttingDown || chosen == null) return;
      final path = p.normalize(await Directory(chosen).resolveSymbolicLinks());
      if (!mounted || _shuttingDown) return;
      final roots = _galleryFolders.roots;
      _edit(() {
        _requestedGalleryFolder = (
          (_requestedGalleryFolder?.$1 ?? 0) + 1,
          path,
        );
        _galleryFilter = null;
      });
      if (roots.any((root) => comfyUIFileKey(root) == comfyUIFileKey(path))) {
        if (!_folderScanning) unawaited(_scanGalleryFolders());
        return;
      }
      _updateGalleryFolders(
        ComfyUIGalleryFolders(
          roots: [...roots, path],
          collections: _galleryFolders.collections,
        ),
      );
      unawaited(_scanGalleryFolders());
    } catch (_) {
      if (mounted) _edit(() => _error = context.l10n.wbSettingsError);
    }
  }

  void _removeGalleryFolder(String folder) {
    _updateGalleryFolders(
      ComfyUIGalleryFolders(
        roots: _galleryFolders.roots.where((root) => root != folder).toList(),
        collections: _galleryFolders.collections,
      ),
    );
    unawaited(_scanGalleryFolders());
  }

  void _updateGalleryFolders(ComfyUIGalleryFolders settings) {
    _edit(() => _galleryFolders = settings);
    unawaited(
      widget.store.saveGalleryFolders(settings).catchError((Object error) {
        if (mounted && !_shuttingDown) {
          _edit(() => _error = context.l10n.wbSettingsError);
        }
      }),
    );
  }

  void _setGalleryCollection(
    String name,
    Set<String> add, {
    Set<String> remove = const {},
  }) {
    _updateGalleryFolders(
      ComfyUIGalleryFolders(
        roots: _galleryFolders.roots,
        collections: {
          ..._galleryFolders.collections,
          name: {...?_galleryFolders.collections[name], ...add}
            ..removeAll(remove),
        },
      ),
    );
  }
}
