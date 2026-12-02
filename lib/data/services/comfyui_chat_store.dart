import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:synchronized/synchronized.dart';

import '../../core/comfyui/comfyui_files.dart';

typedef ComfyUIChatLine = ({String? text, bool user, String? taskId});
typedef ComfyUIChatDraft = ({
  String positive,
  String negative,
  String signature,
  int seed,
});

class ComfyUIChat {
  const ComfyUIChat({
    required this.id,
    required this.updatedAt,
    required this.lines,
    this.lineThinking = const {},
    this.input = '',
    this.instructions = '',
    this.draft,
  });

  final String id, input, instructions;
  final DateTime updatedAt;
  final List<ComfyUIChatLine> lines;
  final Map<int, String> lineThinking;
  final ComfyUIChatDraft? draft;

  bool get hasContent =>
      lines.isNotEmpty ||
      input.trim().isNotEmpty ||
      instructions.isNotEmpty ||
      draft != null;

  String get title =>
      lines.where((line) => line.user && line.text != null).firstOrNull?.text ??
      input;

  Map<String, Object?> toJson() => {
    'id': id,
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'input': input,
    'instructions': instructions,
    'lines': [
      for (final line in lines)
        {'text': line.text, 'user': line.user, 'task_id': line.taskId},
    ],
    if (lineThinking.isNotEmpty)
      'line_thinking': {
        for (final entry in lineThinking.entries)
          entry.key.toString(): entry.value,
      },
    if (draft case final draft?)
      'draft': {
        'positive': draft.positive,
        'negative': draft.negative,
        'signature': draft.signature,
        'seed': draft.seed,
      },
  };

  factory ComfyUIChat.fromJson(Map<String, dynamic> json) {
    final draft = json['draft'];
    final rawThinking = json['line_thinking'];
    final lineThinking = <int, String>{};
    if (rawThinking is Map) {
      for (final entry in rawThinking.entries) {
        final index = int.tryParse(entry.key.toString());
        final value = entry.value;
        if (index != null && value is String && value.isNotEmpty) {
          lineThinking[index] = value;
        }
      }
    }
    return ComfyUIChat(
      id: json['id'] as String,
      updatedAt: DateTime.parse(json['updated_at'] as String),
      input: json['input'] as String? ?? '',
      instructions: json['instructions'] as String? ?? '',
      lines: [
        for (final value
            in (json['lines'] as List).whereType<Map<String, dynamic>>())
          (
            text: value['text'] as String?,
            user: value['user'] == true,
            taskId: value['task_id'] as String?,
          ),
      ],
      lineThinking: lineThinking,
      draft: draft is Map<String, dynamic>
          ? (
              positive: draft['positive'] as String,
              negative: draft['negative'] as String,
              signature: draft['signature'] as String,
              seed: draft['seed'] as int,
            )
          : null,
    );
  }
}

class ComfyUIChatStore {
  ComfyUIChatStore(Directory root)
    : _directory = Directory(p.join(root.path, 'agent-chats'));

  final Directory _directory;
  final _writes = Lock();
  static final _id = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');
  File get _selection => File(p.join(_directory.path, 'active.json'));

  Future<({String? active, List<ComfyUIChat> chats})> load() async {
    final chats = <ComfyUIChat>[];
    String? active;
    if (await _directory.exists()) {
      try {
        final selected = jsonDecode(await _selection.readAsString());
        if (selected is String) active = selected;
      } on FileSystemException {
        // A new archive has no selection.
      } on FormatException {
        // The chat files remain available.
      }
      await for (final entry in _directory.list(followLinks: false)) {
        final name = p.basenameWithoutExtension(entry.path);
        if (entry is! File ||
            !entry.path.endsWith('.json') ||
            !_id.hasMatch(name)) {
          continue;
        }
        try {
          final chat = ComfyUIChat.fromJson(
            jsonDecode(await entry.readAsString()) as Map<String, dynamic>,
          );
          if (chat.id == name && chat.hasContent) chats.add(chat);
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        } on FileSystemException {
          continue;
        }
      }
    }
    chats.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return (active: active, chats: chats);
  }

  Future<void> save(ComfyUIChat chat) => _writes.synchronized(() async {
    if (!_id.hasMatch(chat.id)) {
      throw const FormatException('Invalid chat identity.');
    }
    final file = File(p.join(_directory.path, '${chat.id}.json'));
    if (chat.hasContent) {
      await writeComfyUIFile(file, utf8.encode(jsonEncode(chat.toJson())));
    } else if (await file.exists()) {
      await file.delete();
    }
  });

  Future<void> select(String? id) => _writes.synchronized(
    () => writeComfyUIFile(_selection, utf8.encode(jsonEncode(id))),
  );

  Future<void> flush() => _writes.synchronized(() {});
}
