import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:super_clipboard/super_clipboard.dart';

import '../../../core/utils/file_explorer_utils.dart';
import '../../../core/utils/localization_extension.dart';
import '../../utils/clipboard_image.dart';

/// Writes the original image file reference to the system clipboard so target
/// apps (such as Explorer or ComfyUI) keep embedded workflow metadata intact.
Future<void> copyWorkbenchOriginalImage(
  String filePath, {
  Future<void> Function(Uri)? writeFileUri,
}) async {
  final file = File(filePath.trim());
  if (file.path.isEmpty || !await file.exists()) {
    throw FileSystemException('Image file does not exist', filePath);
  }
  final uri = file.absolute.uri;
  if (writeFileUri != null) {
    await writeFileUri(uri);
    return;
  }
  final clipboard = SystemClipboard.instance;
  if (clipboard == null) {
    throw UnsupportedError(currentL10n.clipboard_unsupportedPlatform);
  }
  final item = DataWriterItem();
  item.add(Formats.fileUri(uri));
  await clipboard.write([item]);
}

/// Decodes [bytes] in a background isolate, removes all embedded image
/// metadata, and writes pure pixel PNG bytes to the system clipboard.
Future<void> copyWorkbenchPixelImage(
  Uint8List bytes, {
  Future<void> Function(Uint8List)? writePng,
}) async {
  final cleanPng = await stripWorkbenchImageMetadata(bytes);
  await writeImageBytesToClipboardAsPng(cleanPng, writePng: writePng);
}

/// Re-encodes [bytes] as a metadata-free PNG with normalized orientation.
Future<Uint8List> stripWorkbenchImageMetadata(Uint8List bytes) async {
  final decodeFailed = currentL10n.clipboard_decodeFailed;
  final transferable = TransferableTypedData.fromList([bytes]);
  return Isolate.run(() {
    final raw = transferable.materialize().asUint8List();
    final decoded = img.decodeImage(raw);
    if (decoded == null) {
      throw FormatException(decodeFailed);
    }
    final baked = img.bakeOrientation(decoded);
    _clearMetadata(baked);
    for (final frame in baked.frames) {
      _clearMetadata(frame);
    }
    return Uint8List.fromList(img.encodePng(baked));
  });
}

void _clearMetadata(img.Image image) {
  image.textData = null;
  image.iccProfile = null;
  image.exif = img.ExifData();
}

typedef WorkbenchBotGroupItem = ({String groupId, String? name});

typedef WorkbenchBotGroupsLoadResult = ({
  bool ok,
  List<WorkbenchBotGroupItem> groups,
  String? error,
});

typedef WorkbenchBotDispatchCallback =
    void Function(List<String> groups, bool includePrompt);

/// Optional configuration for the cascading right-side QQ group submenu inside
/// [showWorkbenchImageContextMenu].
class WorkbenchBotSubmenuConfig {
  const WorkbenchBotSubmenuConfig({
    required this.loadGroups,
    required this.onSend,
    this.initialIncludePrompt = false,
    this.hasPromptText = false,
  });

  final Future<WorkbenchBotGroupsLoadResult> Function() loadGroups;
  final WorkbenchBotDispatchCallback onSend;
  final bool initialIncludePrompt;
  final bool hasPromptText;
}

typedef WorkbenchCompareActions = ({
  VoidCallback? compare,
  VoidCallback togglePin,
  VoidCallback lab,
  VoidCallback toggleGroup,
  bool pinned,
  bool grouped,
  bool useBaseline,
});

enum _WorkbenchImageMenuAction {
  pixels,
  prompt,
  original,
  sendToObfuscation,
  sendToBotGroups,
  importMetadata,
  placeOnCanvas,
  shareLoras,
  compare,
  pin,
  lab,
  group,
  reveal,
}

sealed class _WorkbenchMenuOutcome {
  const _WorkbenchMenuOutcome();
}

final class _ActionMenuOutcome extends _WorkbenchMenuOutcome {
  const _ActionMenuOutcome(this.action);
  final _WorkbenchImageMenuAction action;
}

final class _BotDispatchMenuOutcome extends _WorkbenchMenuOutcome {
  const _BotDispatchMenuOutcome(this.groups, this.includePrompt);
  final List<String> groups;
  final bool includePrompt;
}

/// Shows an instant, compact desktop image context menu without drop-down
/// expansion animation.
Future<void> showWorkbenchImageContextMenu(
  BuildContext context, {
  required Offset globalPosition,
  String? filePath,
  Uint8List? memoryBytes,
  String? promptText,
  VoidCallback? onSendToObfuscation,
  VoidCallback? onSendToBotGroups,
  WorkbenchBotSubmenuConfig? botSubmenu,
  String sendToBotGroupsLabel = '使用机器人发送至群聊',
  VoidCallback? onImportMetadata,
  VoidCallback? onPlaceOnCanvas,
  VoidCallback? onShareLoras,
  WorkbenchCompareActions? comparison,
  Future<void> Function(String)? copyOriginal,
  Future<void> Function(Uint8List)? copyPixels,
  Future<void> Function(String)? copyPrompt,
  Future<void> Function(String)? revealFile,
}) async {
  final trimmedPath = filePath?.trim();
  final hasFile =
      trimmedPath != null &&
      trimmedPath.isNotEmpty &&
      File(trimmedPath).existsSync();
  final hasPixels = hasFile || memoryBytes != null;
  final cleanPrompt = promptText?.trim() ?? '';
  final hasPrompt = cleanPrompt.isNotEmpty;
  if (!hasFile && !hasPixels && !hasPrompt && comparison == null && onShareLoras == null) return;

  final navigator = Navigator.of(context, rootNavigator: true);
  final overlayBox =
      navigator.overlay?.context.findRenderObject() as RenderBox?;
  if (overlayBox == null) return;
  final localAnchor = overlayBox.globalToLocal(globalPosition);
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);

  final route = _InstantWorkbenchMenuRoute(
    anchor: localAnchor,
    hasPixels: hasPixels,
    hasPrompt: hasPrompt,
    hasFile: hasFile,
    hasObfuscation: onSendToObfuscation != null && hasPixels,
    hasSendToBotGroups:
        (botSubmenu != null || onSendToBotGroups != null) && hasPixels,
    botSubmenu: botSubmenu,
    comparison: comparison,
    hasShareLoras: onShareLoras != null,
    hasImportMetadata: onImportMetadata != null,
    hasPlaceOnCanvas: onPlaceOnCanvas != null && (hasFile || hasPixels),
    copyPixelsLabel: l10n.imageViewer_copyImage,
    copyPromptLabel: l10n.localGallery_copyPrompt,
    copyMetadataLabel: l10n.wbCopyImageWithMetadata,
    sendToObfuscationLabel: l10n.wbSendToObfuscation,
    sendToBotGroupsLabel: sendToBotGroupsLabel,
    importMetadataLabel: l10n.localGallery_importImageMetadata,
    placeOnCanvasLabel: l10n.img2img_placeOnCanvas,
    revealLabel: l10n.localGallery_showInFolder,
    barrierLabelText: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  );
  final outcome = await navigator.push<_WorkbenchMenuOutcome>(route);
  if (outcome == null) return;
  if (outcome is _BotDispatchMenuOutcome) {
    botSubmenu?.onSend(outcome.groups, outcome.includePrompt);
    return;
  }
  final action = (outcome as _ActionMenuOutcome).action;
  try {
    switch (action) {
      case _WorkbenchImageMenuAction.pixels:
        final bytes = memoryBytes ?? await File(trimmedPath!).readAsBytes();
        await (copyPixels ?? copyWorkbenchPixelImage)(bytes);
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.wbCopiedPixelImage)),
        );
      case _WorkbenchImageMenuAction.prompt:
        if (!hasPrompt) return;
        await (copyPrompt ??
            (text) => Clipboard.setData(ClipboardData(text: text)))(
          cleanPrompt,
        );
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.wbPromptCopied)),
        );
      case _WorkbenchImageMenuAction.original:
        if (!hasFile) return;
        await (copyOriginal ?? copyWorkbenchOriginalImage)(trimmedPath);
        messenger?.showSnackBar(
          SnackBar(content: Text(l10n.wbCopiedOriginalImage)),
        );
      case _WorkbenchImageMenuAction.sendToObfuscation:
        onSendToObfuscation?.call();
      case _WorkbenchImageMenuAction.sendToBotGroups:
        onSendToBotGroups?.call();
      case _WorkbenchImageMenuAction.importMetadata:
        onImportMetadata?.call();
      case _WorkbenchImageMenuAction.placeOnCanvas:
        onPlaceOnCanvas?.call();
      case _WorkbenchImageMenuAction.shareLoras:
        onShareLoras?.call();
      case _WorkbenchImageMenuAction.compare:
        comparison?.compare?.call();
      case _WorkbenchImageMenuAction.pin:
        comparison?.togglePin();
      case _WorkbenchImageMenuAction.lab:
        comparison?.lab();
      case _WorkbenchImageMenuAction.group:
        comparison?.toggleGroup();
      case _WorkbenchImageMenuAction.reveal:
        if (!hasFile) return;
        await (revealFile ?? FileExplorerUtils.revealFile)(trimmedPath);
    }
  } catch (_) {
    messenger?.showSnackBar(SnackBar(content: Text(l10n.wbCopyImageFailed)));
  }
}

class _InstantWorkbenchMenuRoute extends PopupRoute<_WorkbenchMenuOutcome> {
  _InstantWorkbenchMenuRoute({
    required this.anchor,
    required this.hasPixels,
    required this.hasPrompt,
    required this.hasFile,
    required this.hasObfuscation,
    required this.hasSendToBotGroups,
    required this.botSubmenu,
    required this.comparison,
    required this.hasShareLoras,
    required this.hasImportMetadata,
    required this.hasPlaceOnCanvas,
    required this.copyPixelsLabel,
    required this.copyPromptLabel,
    required this.copyMetadataLabel,
    required this.sendToObfuscationLabel,
    required this.sendToBotGroupsLabel,
    required this.importMetadataLabel,
    required this.placeOnCanvasLabel,
    required this.revealLabel,
    required this.barrierLabelText,
  });

  final Offset anchor;
  final bool hasPixels;
  final bool hasPrompt;
  final bool hasFile;
  final bool hasObfuscation;
  final bool hasSendToBotGroups;
  final WorkbenchBotSubmenuConfig? botSubmenu;
  final WorkbenchCompareActions? comparison;
  final bool hasShareLoras;
  final bool hasImportMetadata;
  final bool hasPlaceOnCanvas;
  final String copyPixelsLabel;
  final String copyPromptLabel;
  final String copyMetadataLabel;
  final String sendToObfuscationLabel;
  final String sendToBotGroupsLabel;
  final String importMetadataLabel;
  final String placeOnCanvasLabel;
  final String revealLabel;
  final String barrierLabelText;

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => barrierLabelText;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _WorkbenchContextMenuOverlay(route: this);
}

class _WorkbenchContextMenuOverlay extends StatefulWidget {
  const _WorkbenchContextMenuOverlay({required this.route});

  final _InstantWorkbenchMenuRoute route;

  @override
  State<_WorkbenchContextMenuOverlay> createState() =>
      _WorkbenchContextMenuOverlayState();
}

class _WorkbenchContextMenuOverlayState
    extends State<_WorkbenchContextMenuOverlay> {
  static const double _menuWidth = 214.0;
  static const double _submenuWidth = 248.0;
  static const double _gap = 6.0;
  static const double _pad = 8.0;

  final GlobalKey _mainMenuKey = GlobalKey();
  final GlobalKey _botRowKey = GlobalKey();
  final TextEditingController _manualCtrl = TextEditingController();

  bool _submenuOpen = false;
  bool _loadingGroups = false;
  bool _groupsLoadedOnce = false;
  String? _loadError;
  List<WorkbenchBotGroupItem> _groups = const [];
  bool _multiMode = false;
  final Set<String> _selectedIds = <String>{};
  late bool _includePrompt =
      widget.route.botSubmenu?.initialIncludePrompt ?? false;

  @override
  void dispose() {
    _manualCtrl.dispose();
    super.dispose();
  }

  void _popAction(_WorkbenchImageMenuAction action) =>
      Navigator.of(context).pop(_ActionMenuOutcome(action));

  void _popBotDispatch(List<String> groups) => Navigator.of(
    context,
  ).pop(_BotDispatchMenuOutcome(groups, _includePrompt));

  void _openSubmenu({bool forceLoad = false}) {
    final config = widget.route.botSubmenu;
    if (config == null) return;
    if (!_submenuOpen) {
      setState(() => _submenuOpen = true);
    }
    if (!_groupsLoadedOnce || forceLoad) {
      unawaited(_fetchGroups());
    }
  }

  Future<void> _fetchGroups() async {
    final config = widget.route.botSubmenu;
    if (config == null || _loadingGroups) return;
    setState(() {
      _loadingGroups = true;
      _groupsLoadedOnce = true;
      _loadError = null;
    });
    try {
      final res = await config.loadGroups();
      if (!mounted) return;
      setState(() {
        _loadingGroups = false;
        if (res.ok) {
          _groups = res.groups;
          final valid = res.groups.map((g) => g.groupId).toSet();
          _selectedIds.removeWhere((id) => !valid.contains(id));
        } else {
          _loadError = res.error ?? '读取群聊名单失败';
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingGroups = false;
        _loadError = '读取群聊名单失败：$error';
      });
    }
  }

  List<String> get _resolvedManualGroups {
    final out = <String>[];
    final seen = <String>{};
    for (final part in _manualCtrl.text.split(RegExp(r'[\s,，;；]+'))) {
      final clean = part.trim();
      if (clean.isNotEmpty && seen.add(clean)) {
        out.add(clean);
      }
    }
    return out;
  }

  List<String> get _resolvedMultiGroups {
    final out = <String>[];
    final seen = <String>{};
    for (final g in _groups) {
      if (_selectedIds.contains(g.groupId) && seen.add(g.groupId)) {
        out.add(g.groupId);
      }
    }
    for (final manual in _resolvedManualGroups) {
      if (seen.add(manual)) out.add(manual);
    }
    return out;
  }

  Widget _buildMainMenu(BuildContext context) {
    final route = widget.route;
    final colors = Theme.of(context).colorScheme;
    final hasCascade = route.botSubmenu != null;
    return Material(
      key: const ValueKey('workbench-image-context-menu'),
      color: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: .16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: .75)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        key: _mainMenuKey,
        width: _menuWidth,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _QuickActionPill(
                      icon: Icons.copy_all_outlined,
                      label: route.copyPixelsLabel,
                      enabled: route.hasPixels,
                      onTap: () => _popAction(_WorkbenchImageMenuAction.pixels),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: _QuickActionPill(
                      icon: Icons.copy_outlined,
                      label: route.copyPromptLabel,
                      enabled: route.hasPrompt,
                      onTap: () => _popAction(_WorkbenchImageMenuAction.prompt),
                    ),
                  ),
                ],
              ),
              const Divider(height: 9, thickness: 0.8),
              _MenuActionRow(
                icon: Icons.info_outline,
                label: route.copyMetadataLabel,
                enabled: route.hasFile,
                onTap: () => _popAction(_WorkbenchImageMenuAction.original),
              ),
              _MenuActionRow(
                icon: Icons.auto_awesome_mosaic_outlined,
                label: route.sendToObfuscationLabel,
                enabled: route.hasObfuscation,
                onTap: () =>
                    _popAction(_WorkbenchImageMenuAction.sendToObfuscation),
              ),
              if (route.hasSendToBotGroups)
                MouseRegion(
                  onEnter: hasCascade ? (_) => _openSubmenu() : null,
                  child: _MenuActionRow(
                    key: const ValueKey('workbench-menu-bot-row'),
                    rowKey: _botRowKey,
                    icon: Icons.send_outlined,
                    label: route.sendToBotGroupsLabel,
                    enabled: route.hasPixels,
                    selected: _submenuOpen,
                    trailing: hasCascade ? Icons.chevron_right : null,
                    onTap: () {
                      if (hasCascade) {
                        _openSubmenu();
                      } else {
                        _popAction(_WorkbenchImageMenuAction.sendToBotGroups);
                      }
                    },
                  ),
                ),
              _MenuActionRow(
                icon: Icons.download_outlined,
                label: route.importMetadataLabel,
                enabled: route.hasImportMetadata,
                onTap: () =>
                    _popAction(_WorkbenchImageMenuAction.importMetadata),
              ),
              _MenuActionRow(
                icon: Icons.crop_free,
                label: route.placeOnCanvasLabel,
                enabled: route.hasPlaceOnCanvas,
                onTap: () =>
                    _popAction(_WorkbenchImageMenuAction.placeOnCanvas),
              ),
              if (route.hasShareLoras)
                _MenuActionRow(
                  icon: Icons.share_outlined,
                  label: '分享 LoRA 组合',
                  enabled: true,
                  onTap: () => _popAction(_WorkbenchImageMenuAction.shareLoras),
                ),
              if (route.comparison case final actions?) ...[
                const Divider(height: 8),
                _MenuActionRow(
                  icon: Icons.compare_outlined,
                  label: actions.useBaseline ? context.l10n.wbCompareWithA : context.l10n.wbCompareNow,
                  enabled: actions.compare != null,
                  onTap: () => _popAction(_WorkbenchImageMenuAction.compare),
                ),
                _MenuActionRow(
                  icon: actions.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  label: actions.pinned ? context.l10n.wbCompareUnpin : context.l10n.wbComparePin,
                  enabled: true,
                  onTap: () => _popAction(_WorkbenchImageMenuAction.pin),
                ),
                _MenuActionRow(
                  icon: actions.grouped ? Icons.playlist_remove : Icons.playlist_add,
                  label: actions.grouped ? context.l10n.wbCompareLeave : context.l10n.wbCompareGroup,
                  enabled: true,
                  onTap: () => _popAction(_WorkbenchImageMenuAction.group),
                ),
                _MenuActionRow(
                  icon: Icons.science_outlined,
                  label: context.l10n.labTitle,
                  enabled: true,
                  onTap: () => _popAction(_WorkbenchImageMenuAction.lab),
                ),
                const Divider(height: 8),
              ],
              _MenuActionRow(
                icon: Icons.folder_open_outlined,
                label: route.revealLabel,
                enabled: route.hasFile,
                onTap: () => _popAction(_WorkbenchImageMenuAction.reveal),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSubmenu(BuildContext context, double maxHeight) {
    final colors = Theme.of(context).colorScheme;
    final config = widget.route.botSubmenu!;
    final showManual = _loadError != null || _groups.isEmpty || _multiMode;
    final multiTargets = _resolvedMultiGroups;

    return Material(
      key: const ValueKey('workbench-bot-submenu'),
      color: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: .18),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: .8)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: _submenuWidth,
          maxWidth: _submenuWidth,
          maxHeight: maxHeight,
        ),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 2, 2, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '选择推送群聊',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (_groups.isNotEmpty)
                        TextButton(
                          key: const ValueKey(
                            'workbench-bot-submenu-multi-toggle',
                          ),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            minimumSize: const Size(0, 24),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            textStyle: const TextStyle(fontSize: 11),
                          ),
                          onPressed: () =>
                              setState(() => _multiMode = !_multiMode),
                          child: Text(_multiMode ? '单点直发' : '多选'),
                        ),
                      IconButton(
                        key: const ValueKey('workbench-bot-submenu-refresh'),
                        icon: const Icon(Icons.refresh, size: 14),
                        tooltip: '刷新群聊名单',
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: _loadingGroups
                            ? null
                            : () => _openSubmenu(forceLoad: true),
                      ),
                    ],
                  ),
                ),
                Material(
                  key: const ValueKey('workbench-bot-submenu-all'),
                  color: colors.primary.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(8),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _popBotDispatch(const []),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: colors.primary,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Icon(
                              Icons.campaign_outlined,
                              size: 15,
                              color: colors.onPrimary,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '推送到全部群聊',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: colors.primary,
                                  ),
                                ),
                                Text(
                                  _groups.isNotEmpty
                                      ? 'AstrBot 全部预设群 (${_groups.length})'
                                      : '发送至 AstrBot 全部预设群',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const Divider(height: 10, thickness: 0.8),
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
                  child: Text(
                    _multiMode ? '其他群聊（勾选多个后发送）' : '其他群聊（点击直接单群发送）',
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                if (_loadingGroups)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '正在读取可选群聊…',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (_loadError != null)
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: colors.errorContainer.withValues(alpha: .45),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      '$_loadError\n仍可直接点击上方「推送到全部群聊」或手动填群号',
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.onErrorContainer,
                      ),
                    ),
                  )
                else if (_groups.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Text(
                      '暂无返回群聊名单，可直接全群推送或手动输入群号',
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 168),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final g in _groups)
                            _SubmenuGroupTile(
                              key: ValueKey(
                                'workbench-bot-submenu-group-${g.groupId}',
                              ),
                              group: g,
                              multiMode: _multiMode,
                              checked: _selectedIds.contains(g.groupId),
                              onTap: () {
                                if (_multiMode) {
                                  setState(() {
                                    if (!_selectedIds.add(g.groupId)) {
                                      _selectedIds.remove(g.groupId);
                                    }
                                  });
                                } else {
                                  _popBotDispatch([g.groupId]);
                                }
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                if (showManual) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('workbench-bot-submenu-manual'),
                          controller: _manualCtrl,
                          onChanged: (_) => setState(() {}),
                          style: const TextStyle(fontSize: 12),
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 7,
                            ),
                            hintText: '手动群号（逗号/空格分隔）',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      if (!_multiMode && _resolvedManualGroups.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        FilledButton(
                          key: const ValueKey(
                            'workbench-bot-submenu-manual-send',
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            minimumSize: const Size(0, 30),
                          ),
                          onPressed: () =>
                              _popBotDispatch(_resolvedManualGroups),
                          child: const Text('发送'),
                        ),
                      ],
                    ],
                  ),
                ],
                if (_multiMode) ...[
                  const SizedBox(height: 6),
                  FilledButton(
                    key: const ValueKey('workbench-bot-submenu-multi-send'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(30),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    onPressed: multiTargets.isEmpty
                        ? null
                        : () => _popBotDispatch(multiTargets),
                    child: Text('发送至所选群聊 (${multiTargets.length})'),
                  ),
                ],
                if (config.hasPromptText) ...[
                  const Divider(height: 10, thickness: 0.8),
                  InkWell(
                    key: const ValueKey('workbench-bot-submenu-include-prompt'),
                    borderRadius: BorderRadius.circular(6),
                    onTap: () =>
                        setState(() => _includePrompt = !_includePrompt),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 3,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: Checkbox(
                              value: _includePrompt,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onChanged: (v) => setState(
                                () => _includePrompt = v ?? _includePrompt,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '附带当前提示词',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: colors.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxW = constraints.maxWidth;
            final maxH = constraints.maxHeight;
            final mainBox =
                _mainMenuKey.currentContext?.findRenderObject() as RenderBox?;
            final botRowBox =
                _botRowKey.currentContext?.findRenderObject() as RenderBox?;
            final mainHeight = mainBox?.size.height ?? (route.comparison == null ? 260.0 : 414.0) + (route.hasShareLoras ? 38 : 0);
            final menuLeft = route.anchor.dx.clamp(
              _pad,
              (maxW - _menuWidth - _pad).clamp(_pad, double.infinity),
            );
            final menuTop = route.anchor.dy.clamp(
              _pad,
              (maxH - mainHeight - _pad).clamp(_pad, double.infinity),
            );

            final rowOffsetY =
                (botRowBox != null && mainBox != null)
                ? botRowBox.localToGlobal(Offset.zero, ancestor: mainBox).dy
                : 96.0;
            final canOpenRight =
                menuLeft + _menuWidth + _gap + _submenuWidth + _pad <= maxW;
            final canOpenLeft = menuLeft - _gap - _submenuWidth >= _pad;
            final openLeft = !canOpenRight && canOpenLeft;
            final subLeft = openLeft
                ? (menuLeft - _gap - _submenuWidth)
                : (menuLeft + _menuWidth + _gap).clamp(
                    _pad,
                    (maxW - _submenuWidth - _pad).clamp(_pad, double.infinity),
                  );
            final maxSubHeight = (maxH - _pad * 2).clamp(180.0, 380.0);
            final subTop = (menuTop + rowOffsetY - 4).clamp(
              _pad,
              (maxH - maxSubHeight - _pad).clamp(_pad, double.infinity),
            );

            return Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () => Navigator.of(context).pop(),
                    onSecondaryTapDown: (_) => Navigator.of(context).pop(),
                  ),
                ),
                Positioned(
                  left: menuLeft,
                  top: menuTop,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: (maxH - _pad * 2).clamp(0.0, maxH)),
                    child: SingleChildScrollView(child: _buildMainMenu(context)),
                  ),
                ),
                if (_submenuOpen && route.botSubmenu != null)
                  Positioned(
                    left: subLeft,
                    top: subTop,
                    child: _buildSubmenu(context, maxSubHeight),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SubmenuGroupTile extends StatelessWidget {
  const _SubmenuGroupTile({
    super.key,
    required this.group,
    required this.multiMode,
    required this.checked,
    required this.onTap,
  });

  final WorkbenchBotGroupItem group;
  final bool multiMode;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final cleanName = group.name?.trim() ?? '';
    final title = cleanName.isNotEmpty ? cleanName : group.groupId;
    final badgeChar = title.characters.firstOrNull ?? '#';
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          child: Row(
            children: [
              if (multiMode)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: Checkbox(
                    value: checked,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: (_) => onTap(),
                  ),
                )
              else
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest.withValues(alpha: .75),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    badgeChar,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: colors.onSurface,
                      ),
                    ),
                    if (cleanName.isNotEmpty)
                      Text(
                        group.groupId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontFamily: 'Consolas',
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (!multiMode)
                Text(
                  '直发',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: colors.primary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickActionPill extends StatelessWidget {
  const _QuickActionPill({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fg = enabled
        ? colors.onSurface
        : colors.onSurfaceVariant.withValues(alpha: .42);
    return Material(
      color: colors.surfaceContainerHighest.withValues(alpha: enabled ? .6 : .3),
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: SizedBox(
          height: 30,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 14, color: fg),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuActionRow extends StatelessWidget {
  const _MenuActionRow({
    super.key,
    this.rowKey,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.selected = false,
    this.trailing,
  });

  final Key? rowKey;
  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final bool selected;
  final IconData? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fg = !enabled
        ? colors.onSurfaceVariant.withValues(alpha: .42)
        : selected
        ? colors.primary
        : colors.onSurface;
    return Material(
      key: rowKey,
      color: selected ? colors.primary.withValues(alpha: .08) : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: SizedBox(
          height: 31,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: fg,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (trailing != null) Icon(trailing, size: 15, color: fg),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
