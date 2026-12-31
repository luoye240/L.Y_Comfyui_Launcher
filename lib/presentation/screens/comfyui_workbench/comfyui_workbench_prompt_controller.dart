import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/comfyui/comfyui_workflow_loras.dart';
import '../../../core/utils/localization_extension.dart';
import '../../../data/services/comfyui_prompt_block.dart';

class WorkbenchTriggerToken {
  const WorkbenchTriggerToken({
    required this.loraKey,
    required this.word,
    this.active = true,
  });

  final String loraKey;
  final String word;
  final bool active;

  WorkbenchTriggerToken copyWith({bool? active}) => WorkbenchTriggerToken(
    loraKey: loraKey,
    word: word,
    active: active ?? this.active,
  );

  Map<String, Object?> toJson() => {
    'lora_key': loraKey,
    'word': word,
    'active': active,
  };

  factory WorkbenchTriggerToken.fromJson(Map<String, dynamic> data) =>
      WorkbenchTriggerToken(
        loraKey: data['lora_key'] as String,
        word: data['word'] as String,
        active: data['active'] != false,
      );
}

sealed class _PromptInlineEntry {
  const _PromptInlineEntry();
}

final class _PromptBlockEntry extends _PromptInlineEntry {
  const _PromptBlockEntry(this.block, this.color);

  final ComfyUIPromptBlock block;
  final int color;
}

final class _PromptTriggerEntry extends _PromptInlineEntry {
  const _PromptTriggerEntry(this.token);

  final WorkbenchTriggerToken token;
}

/// One editable character per block or trigger word keeps caret and undo behavior intact.
class WorkbenchPromptController extends TextEditingController {
  WorkbenchPromptController({super.text, this.onTriggerChanged});

  final VoidCallback? onTriggerChanged;
  final _blocks = <int, _PromptInlineEntry>{};
  final _frozenBlocks = <ComfyUIPromptBlock>[];

  List<ComfyUIPromptBlock> get frozenBlocks => List.unmodifiable(_frozenBlocks);

  // The list always contains the leading blocks followed by the trailing ones.
  // Placement belongs to this insertion, even when the same block is used twice.
  int _trailingCount = 0;
  int get leadingCount => _frozenBlocks.length - _trailingCount;

  void addFrozenBlock(ComfyUIPromptBlock block, {bool trailing = false}) {
    if (block.effectiveText.trim().isEmpty) return;
    if (trailing) {
      _frozenBlocks.add(block);
      _trailingCount++;
    } else {
      _frozenBlocks.insert(leadingCount, block);
    }
    notifyListeners();
  }

  void flipFrozenBlock(int index) {
    if (index < 0 || index >= _frozenBlocks.length) return;
    final wasTrailing = index >= leadingCount;
    final block = _frozenBlocks.removeAt(index);
    if (wasTrailing) _trailingCount--;
    addFrozenBlock(block, trailing: !wasTrailing);
  }

  void swapFrozenBlocks(int from, int to) {
    if (from == to ||
        from < 0 ||
        to < 0 ||
        from >= _frozenBlocks.length ||
        to >= _frozenBlocks.length) {
      return;
    }
    final moving = _frozenBlocks[from];
    _frozenBlocks[from] = _frozenBlocks[to];
    _frozenBlocks[to] = moving;
    notifyListeners();
  }

  void removeFrozenBlockAt(int index) {
    if (index < 0 || index >= _frozenBlocks.length) return;
    if (index >= leadingCount) _trailingCount--;
    _frozenBlocks.removeAt(index);
    notifyListeners();
  }

  void replaceFrozenBlocks(
    Iterable<ComfyUIPromptBlock> blocks, {
    int? leading,
  }) {
    _frozenBlocks
      ..clear()
      ..addAll(blocks);
    _trailingCount =
        _frozenBlocks.length -
        (leading ?? _frozenBlocks.length).clamp(0, _frozenBlocks.length);
    notifyListeners();
  }

  void clearFrozenBlocks() {
    if (_frozenBlocks.isEmpty) return;
    _frozenBlocks.clear();
    _trailingCount = 0;
    notifyListeners();
  }

  String frozenText({required bool trailing}) =>
      (trailing
              ? _frozenBlocks.skip(leadingCount)
              : _frozenBlocks.take(leadingCount))
          .map((block) => block.effectiveText.trim())
          .where((text) => text.isNotEmpty)
          .join(', ');

  String get frozenExpandedPrefix => frozenText(trailing: false);
  String get frozenExpandedSuffix => frozenText(trailing: true);

  String withFrozenBlocks(String body) {
    if (_frozenBlocks.isEmpty) return body;
    final pieces = [frozenExpandedPrefix, body, frozenExpandedSuffix];
    return pieces
        .map((s) => s.replaceAll(RegExp(r'^[,，\s]+|[,，\s]+$'), ''))
        .where((s) => s.isNotEmpty)
        .join(', ');
  }

  static String fromSnapshot(
    String body,
    Object? document, {
    String? override,
  }) {
    if (document == null) return override ?? body;
    final controller = WorkbenchPromptController(text: body);
    try {
      controller.restoreDraftDocument(document);
      return override == null
          ? controller.expandedText
          : controller.withFrozenBlocks(override);
    } finally {
      controller.dispose();
    }
  }

  int? _allocateCode() {
    const first = 0xe000, last = 0xf8ff;
    for (var code = first + _blocks.length; code <= last; code++) {
      final marker = String.fromCharCode(code);
      if (!text.contains(marker) && !_blocks.containsKey(code)) return code;
    }
    for (var code = first; code <= last; code++) {
      final marker = String.fromCharCode(code);
      if (!text.contains(marker) && !_blocks.containsKey(code)) return code;
    }
    return null;
  }

  String insertMarker(ComfyUIPromptBlock block) {
    final code = _allocateCode();
    if (code == null) return block.text;
    final colorCount = _blocks.values.whereType<_PromptBlockEntry>().length;
    _blocks[code] = _PromptBlockEntry(block, colorCount);
    return String.fromCharCode(code);
  }

  String _insertTriggerMarker(WorkbenchTriggerToken token) {
    final code = _allocateCode();
    if (code == null) return token.word;
    _blocks[code] = _PromptTriggerEntry(token);
    return String.fromCharCode(code);
  }

  void toggleTrigger(int code) {
    final entry = _blocks[code];
    if (entry is! _PromptTriggerEntry) return;
    _blocks[code] = _PromptTriggerEntry(
      entry.token.copyWith(active: !entry.token.active),
    );
    notifyListeners();
    onTriggerChanged?.call();
  }

  List<WorkbenchTriggerToken> get triggerTokens => [
    for (final code in text.codeUnits)
      if (_blocks[code] case final _PromptTriggerEntry entry) entry.token,
  ];

  /// Extracts legacy inline trigger tokens and removes their markers from text.
  List<WorkbenchTriggerToken> takeInlineTriggers() {
    final extracted = <WorkbenchTriggerToken>[];
    final codesToRemove = <int>{};
    for (final code in text.codeUnits) {
      if (_blocks[code] case final _PromptTriggerEntry entry) {
        extracted.add(entry.token);
        codesToRemove.add(code);
      }
    }
    if (codesToRemove.isEmpty) return const [];
    final sentinel = String.fromCharCode(0);
    final buffer = StringBuffer();
    for (final code in text.codeUnits) {
      if (codesToRemove.contains(code)) {
        buffer.write(sentinel);
      } else {
        buffer.writeCharCode(code);
      }
    }
    for (final code in codesToRemove) {
      _blocks.remove(code);
    }
    final cleaned = _cleanSentinelDelimiters(buffer.toString(), sentinel);
    value = TextEditingValue(
      text: cleaned,
      selection: TextSelection.collapsed(offset: cleaned.length),
    );
    return extracted;
  }

  void syncLoraTriggerWords(
    String loraName,
    List<String> triggerWords, {
    required bool active,
  }) {
    final loraKey = comfyUIWorkflowLoraIdentity(loraName);
    if (loraKey.isEmpty) return;
    if (!active) {
      _removeLoraTriggerMarkers(loraKey);
      return;
    }
    final cleanedWords = <String>[
      for (final word in triggerWords)
        if (word.trim().isNotEmpty) word.trim(),
    ];
    if (cleanedWords.isEmpty) return;

    var changed = false;
    final existingWords = <String>{};
    for (final code in text.codeUnits) {
      final entry = _blocks[code];
      if (entry is _PromptTriggerEntry && entry.token.loraKey == loraKey) {
        existingWords.add(entry.token.word.toLowerCase());
        if (!entry.token.active) {
          _blocks[code] = _PromptTriggerEntry(entry.token.copyWith(active: true));
          changed = true;
        }
      }
    }

    final toAdd = [
      for (final word in cleanedWords)
        if (!existingWords.contains(word.toLowerCase())) word,
    ];
    if (toAdd.isEmpty) {
      if (changed) {
        notifyListeners();
        onTriggerChanged?.call();
      }
      return;
    }

    final markers = [
      for (final word in toAdd)
        _insertTriggerMarker(WorkbenchTriggerToken(loraKey: loraKey, word: word)),
    ];
    final current = text;
    final trimmedRight = current.trimRight();
    final String nextText;
    if (trimmedRight.isEmpty) {
      nextText = markers.join(', ');
    } else if (trimmedRight.endsWith(',') || trimmedRight.endsWith('，')) {
      nextText = '$trimmedRight ${markers.join(', ')}';
    } else {
      nextText = '$trimmedRight, ${markers.join(', ')}';
    }
    value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
    onTriggerChanged?.call();
  }

  void _removeLoraTriggerMarkers(String loraKey) {
    final codesToRemove = <int>{
      for (final code in text.codeUnits)
        if (_blocks[code] case final _PromptTriggerEntry entry
            when entry.token.loraKey == loraKey)
          code,
    };
    if (codesToRemove.isEmpty) return;
    final sentinel = String.fromCharCode(0);
    final buffer = StringBuffer();
    for (final code in text.codeUnits) {
      if (codesToRemove.contains(code)) {
        buffer.write(sentinel);
      } else {
        buffer.writeCharCode(code);
      }
    }
    for (final code in codesToRemove) {
      _blocks.remove(code);
    }
    final nextText = _cleanSentinelDelimiters(buffer.toString(), sentinel);
    final offset = selection.baseOffset.clamp(0, nextText.length);
    value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: offset),
    );
    onTriggerChanged?.call();
  }

  static String _cleanSentinelDelimiters(String input, String sentinel) {
    if (!input.contains(sentinel)) return input;
    var s = input;
    s = s.replaceAll(RegExp('[ \\t]*[,，][ \\t]*$sentinel'), sentinel);
    s = s.replaceAllMapped(
      RegExp('(^|\\n)[ \\t]*(?:$sentinel+[ \\t]*)+[,，][ \\t]*'),
      (match) => match.group(1)!,
    );
    s = s.replaceAll(RegExp(' +$sentinel +'), ' ');
    s = s.replaceAll(RegExp('[ \\t]*$sentinel[ \\t]*'), '');
    return s;
  }

  String expand(String value) {
    if (_blocks.isEmpty) return value;
    final sentinel = String.fromCharCode(0);
    var hasInactiveTrigger = false;
    final buffer = StringBuffer();
    for (final code in value.codeUnits) {
      final entry = _blocks[code];
      switch (entry) {
        case _PromptBlockEntry():
          buffer.write(entry.block.text);
        case _PromptTriggerEntry():
          if (entry.token.active) {
            buffer.write(entry.token.word);
          } else {
            hasInactiveTrigger = true;
            buffer.write(sentinel);
          }
        case null:
          buffer.writeCharCode(code);
      }
    }
    final raw = buffer.toString();
    return hasInactiveTrigger ? _cleanSentinelDelimiters(raw, sentinel) : raw;
  }

  String get expandedText => withFrozenBlocks(expand(text));

  Map<String, Object?>? saveDraftDocument() {
    final markers = text.codeUnits.toSet().intersection(_blocks.keys.toSet());
    if (markers.isEmpty && _frozenBlocks.isEmpty) return null;
    return {
      'text': text,
      'blocks': [
        for (final code in markers)
          switch (_blocks[code]!) {
            _PromptBlockEntry(:final block, :final color) => {
              'kind': 'block',
              'code': code,
              'color': color,
              'block': block.toJson(),
            },
            _PromptTriggerEntry(:final token) => {
              'kind': 'trigger',
              'code': code,
              'trigger': token.toJson(),
            },
          },
      ],
      if (_trailingCount > 0) 'frozen_trailing_count': _trailingCount,
      if (_frozenBlocks.isNotEmpty)
        'frozen_blocks': [for (final b in _frozenBlocks) b.toJson()],
    };
  }

  void restoreDraftDocument(Object? saved) {
    if (saved is! Map || saved['text'] is! String) {
      return;
    }
    final raw = saved['text'] as String;
    final frozen = <ComfyUIPromptBlock>[];
    if (saved['frozen_blocks'] case final List rawFrozen) {
      for (final item in rawFrozen.whereType<Map>()) {
        try {
          frozen.add(
            ComfyUIPromptBlock.fromJson(item.cast<String, dynamic>()),
          );
        } on TypeError {
          // Skip malformed frozen entry.
        } on ArgumentError {
          // Skip malformed frozen entry.
        }
      }
    }
    final blocks = <int, _PromptInlineEntry>{};
    if (saved['blocks'] case final List rawBlocks) {
      try {
        for (final item in rawBlocks.whereType<Map>()) {
          final code = item['code'];
          if (code is! int || code < 0xe000 || code > 0xf8ff) continue;
          if (item['kind'] == 'trigger' && item['trigger'] is Map) {
            blocks[code] = _PromptTriggerEntry(
              WorkbenchTriggerToken.fromJson(
                (item['trigger'] as Map).cast<String, dynamic>(),
              ),
            );
            continue;
          }
          if (item case {
            'color': final int color,
            'block': final Map data,
          } when color >= 0) {
            blocks[code] = _PromptBlockEntry(
              ComfyUIPromptBlock.fromJson(data.cast<String, dynamic>()),
              color,
            );
          }
        }
      } on TypeError {
        return;
      } on ArgumentError {
        return;
      }
    }
    if (blocks.isEmpty && frozen.isEmpty) return;
    if (frozen.isNotEmpty) {
      _frozenBlocks
        ..clear()
        ..addAll(frozen);
      final count = saved['frozen_trailing_count'];
      _trailingCount = count is int ? count.clamp(0, frozen.length) : 0;
    }
    if (blocks.isNotEmpty) {
      final hasTriggers = blocks.values.any((e) => e is _PromptTriggerEntry);
      if (!hasTriggers) {
        final expanded = raw.codeUnits.map((code) {
          final entry = blocks[code];
          return entry is _PromptBlockEntry
              ? entry.block.text
              : String.fromCharCode(code);
        }).join();
        final currentBody = expand(text);
        if (expanded != currentBody && expanded != expandedText) return;
      }
      _blocks
        ..clear()
        ..addAll(blocks);
    }
    value = TextEditingValue(
      text: raw,
      selection: TextSelection.collapsed(offset: raw.length),
    );
  }

  void copySelection({bool cut = false, VoidCallback? onCut}) {
    final range = selection;
    if (!range.isValid || range.isCollapsed) return;
    unawaited(
      Clipboard.setData(ClipboardData(text: expand(range.textInside(text)))),
    );
    if (cut) {
      value = TextEditingValue(
        text: range.textBefore(text) + range.textAfter(text),
        selection: TextSelection.collapsed(offset: range.start),
      );
      onCut?.call();
    }
  }

  @override
  set text(String value) {
    _blocks.clear();
    super.text = value;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (_blocks.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final spans = <InlineSpan>[];
    final composing = value.composing;
    void plain(int start, int end) {
      if (start == end) return;
      if (!withComposing ||
          !value.isComposingRangeValid ||
          composing.start >= end ||
          composing.end <= start) {
        spans.add(TextSpan(text: text.substring(start, end)));
        return;
      }
      final left = composing.start.clamp(start, end),
          right = composing.end.clamp(start, end);
      if (left > start) spans.add(TextSpan(text: text.substring(start, left)));
      spans.add(
        TextSpan(
          text: text.substring(left, right),
          style: const TextStyle(decoration: TextDecoration.underline),
        ),
      );
      if (end > right) spans.add(TextSpan(text: text.substring(right, end)));
    }

    var start = 0;
    for (var i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      final entry = _blocks[code];
      if (entry == null) continue;
      plain(start, i);
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
            child: switch (entry) {
              _PromptBlockEntry(:final block, :final color) => _PromptBlockPill(
                name: block.name,
                index: color,
              ),
              _PromptTriggerEntry(:final token) => _PromptTriggerPill(
                token: token,
                onTap: () => toggleTrigger(code),
              ),
            },
          ),
        ),
      );
      start = i + 1;
    }
    plain(start, text.length);
    return TextSpan(style: style, children: spans);
  }
}

Widget workbenchPromptClipboard(
  WorkbenchPromptController controller,
  Widget child, {
  VoidCallback? onCut,
}) => CallbackShortcuts(
  bindings: {
    const SingleActivator(LogicalKeyboardKey.keyC, control: true):
        controller.copySelection,
    const SingleActivator(LogicalKeyboardKey.keyC, meta: true):
        controller.copySelection,
    const SingleActivator(LogicalKeyboardKey.keyX, control: true): () =>
        controller.copySelection(cut: true, onCut: onCut),
    const SingleActivator(LogicalKeyboardKey.keyX, meta: true): () =>
        controller.copySelection(cut: true, onCut: onCut),
  },
  child: child,
);

Widget workbenchPromptContextMenu(
  BuildContext context,
  EditableTextState editable,
  WorkbenchPromptController controller, {
  VoidCallback? onCut,
}) => AdaptiveTextSelectionToolbar.buttonItems(
  anchors: editable.contextMenuAnchors,
  buttonItems: [
    for (final item in editable.contextMenuButtonItems)
      if (item.type == ContextMenuButtonType.copy ||
          item.type == ContextMenuButtonType.cut)
        ContextMenuButtonItem(
          type: item.type,
          onPressed: () {
            ContextMenuController.removeAny();
            controller.copySelection(
              cut: item.type == ContextMenuButtonType.cut,
              onCut: onCut,
            );
          },
        )
      else
        item,
  ],
);

class _PromptBlockPill extends StatelessWidget {
  const _PromptBlockPill({required this.name, required this.index});
  final String name;
  final int index;

  static const _palette = [
    (Color(0xffe5eefc), Color(0xff2c568d)),
    (Color(0xffe7f2ea), Color(0xff2e634d)),
    (Color(0xffffeedb), Color(0xff854c20)),
    (Color(0xffeee7fb), Color(0xff65468d)),
    (Color(0xfffce7eb), Color(0xff8a3b57)),
  ];

  @override
  Widget build(BuildContext context) {
    final (background, ink) = _palette[index % _palette.length];
    return Tooltip(
      message: name,
      child: Container(
        key: ValueKey('workbench-inserted-block-$index'),
        constraints: const BoxConstraints(maxWidth: 208),
        padding: const EdgeInsets.fromLTRB(8, 3, 8, 3),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color.alphaBlend(Colors.white.withValues(alpha: .44), background),
              background,
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
          border: Border.all(color: ink.withValues(alpha: .28)),
          borderRadius: BorderRadius.circular(7),
          boxShadow: [
            BoxShadow(
              color: ink.withValues(alpha: .17),
              blurRadius: 3,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            height: 1.15,
            color: ink,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _PromptTriggerPill extends StatelessWidget {
  const _PromptTriggerPill({required this.token, required this.onTap});

  final WorkbenchTriggerToken token;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final active = token.active;
    const blueBorder = Color(0xFF2563EB);
    const mutedBlueBorder = Color(0xFF93C5FD);
    return Tooltip(
      message: '${token.word} · ${l10n.wbTriggerWordToggleHint}',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey('workbench-trigger-pill-${token.loraKey}-${token.word}'),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 220),
            padding: const EdgeInsets.fromLTRB(8, 3, 8, 3),
            decoration: BoxDecoration(
              color: active ? const Color(0xFFE8F1FF) : const Color(0xFFF3F4F6),
              border: Border.all(
                color: active ? blueBorder : mutedBlueBorder,
                width: active ? 1.25 : 1.0,
              ),
              borderRadius: BorderRadius.circular(7),
            ),
            child: Text(
              token.word,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.15,
                color: active ? const Color(0xFF1D4ED8) : const Color(0xFF6B7280),
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                decoration: active ? null : TextDecoration.lineThrough,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
