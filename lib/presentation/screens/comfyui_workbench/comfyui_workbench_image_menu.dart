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

enum _WorkbenchImageMenuAction {
  pixels,
  prompt,
  original,
  sendToObfuscation,
  importMetadata,
  placeOnCanvas,
  reveal,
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
  VoidCallback? onImportMetadata,
  VoidCallback? onPlaceOnCanvas,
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
  if (!hasFile && !hasPixels && !hasPrompt) return;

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
    hasImportMetadata: onImportMetadata != null,
    hasPlaceOnCanvas: onPlaceOnCanvas != null && (hasFile || hasPixels),
    copyPixelsLabel: l10n.imageViewer_copyImage,
    copyPromptLabel: l10n.localGallery_copyPrompt,
    copyMetadataLabel: l10n.wbCopyImageWithMetadata,
    sendToObfuscationLabel: l10n.wbSendToObfuscation,
    importMetadataLabel: l10n.localGallery_importImageMetadata,
    placeOnCanvasLabel: l10n.img2img_placeOnCanvas,
    revealLabel: l10n.localGallery_showInFolder,
    barrierLabelText: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  );
  final action = await navigator.push<_WorkbenchImageMenuAction>(route);
  if (action == null) return;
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
      case _WorkbenchImageMenuAction.importMetadata:
        onImportMetadata?.call();
      case _WorkbenchImageMenuAction.placeOnCanvas:
        onPlaceOnCanvas?.call();
      case _WorkbenchImageMenuAction.reveal:
        if (!hasFile) return;
        await (revealFile ?? FileExplorerUtils.revealFile)(trimmedPath);
    }
  } catch (_) {
    messenger?.showSnackBar(SnackBar(content: Text(l10n.wbCopyImageFailed)));
  }
}

class _InstantWorkbenchMenuRoute extends PopupRoute<_WorkbenchImageMenuAction> {
  _InstantWorkbenchMenuRoute({
    required this.anchor,
    required this.hasPixels,
    required this.hasPrompt,
    required this.hasFile,
    required this.hasObfuscation,
    required this.hasImportMetadata,
    required this.hasPlaceOnCanvas,
    required this.copyPixelsLabel,
    required this.copyPromptLabel,
    required this.copyMetadataLabel,
    required this.sendToObfuscationLabel,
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
  final bool hasImportMetadata;
  final bool hasPlaceOnCanvas;
  final String copyPixelsLabel;
  final String copyPromptLabel;
  final String copyMetadataLabel;
  final String sendToObfuscationLabel;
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
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const menuWidth = 214.0;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: true,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onSecondaryTapDown: (_) => Navigator.of(context).pop(),
          child: CustomSingleChildLayout(
            delegate: _InstantMenuLayoutDelegate(anchor),
            child: Material(
              key: const ValueKey('workbench-image-context-menu'),
              color: colors.surface,
              surfaceTintColor: Colors.transparent,
              elevation: 6,
              shadowColor: Colors.black.withValues(alpha: .16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: .75),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: menuWidth,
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
                              label: copyPixelsLabel,
                              enabled: hasPixels,
                              onTap: () => Navigator.of(
                                context,
                              ).pop(_WorkbenchImageMenuAction.pixels),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: _QuickActionPill(
                              icon: Icons.copy_outlined,
                              label: copyPromptLabel,
                              enabled: hasPrompt,
                              onTap: () => Navigator.of(
                                context,
                              ).pop(_WorkbenchImageMenuAction.prompt),
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 9, thickness: 0.8),
                      _MenuActionRow(
                        icon: Icons.info_outline,
                        label: copyMetadataLabel,
                        enabled: hasFile,
                        onTap: () => Navigator.of(
                          context,
                        ).pop(_WorkbenchImageMenuAction.original),
                      ),
                      _MenuActionRow(
                        icon: Icons.auto_awesome_mosaic_outlined,
                        label: sendToObfuscationLabel,
                        enabled: hasObfuscation,
                        onTap: () => Navigator.of(
                          context,
                        ).pop(_WorkbenchImageMenuAction.sendToObfuscation),
                      ),
                      _MenuActionRow(
                        icon: Icons.download_outlined,
                        label: importMetadataLabel,
                        enabled: hasImportMetadata,
                        onTap: () => Navigator.of(
                          context,
                        ).pop(_WorkbenchImageMenuAction.importMetadata),
                      ),
                      _MenuActionRow(
                        icon: Icons.crop_free,
                        label: placeOnCanvasLabel,
                        enabled: hasPlaceOnCanvas,
                        onTap: () => Navigator.of(
                          context,
                        ).pop(_WorkbenchImageMenuAction.placeOnCanvas),
                      ),
                      _MenuActionRow(
                        icon: Icons.folder_open_outlined,
                        label: revealLabel,
                        enabled: hasFile,
                        onTap: () => Navigator.of(
                          context,
                        ).pop(_WorkbenchImageMenuAction.reveal),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InstantMenuLayoutDelegate extends SingleChildLayoutDelegate {
  const _InstantMenuLayoutDelegate(this.anchor);
  final Offset anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(constraints.biggest);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const pad = 8.0;
    final x = anchor.dx.clamp(
      pad,
      (size.width - childSize.width - pad).clamp(pad, double.infinity),
    );
    final y = anchor.dy.clamp(
      pad,
      (size.height - childSize.height - pad).clamp(pad, double.infinity),
    );
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(covariant _InstantMenuLayoutDelegate oldDelegate) =>
      anchor != oldDelegate.anchor;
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
      color: Colors.transparent,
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
                    style: TextStyle(fontSize: 12.5, color: fg),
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
