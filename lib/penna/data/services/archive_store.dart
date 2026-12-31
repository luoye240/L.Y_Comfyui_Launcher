import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../l10n/l10n.dart';

/// Preserve the editable blocks, including the independent draft hidden by sync.
typedef ArchivedBlock = ({String text, bool pinned});
typedef ArchivedDraft = ({
  List<ArchivedBlock> first,
  List<ArchivedBlock> second,
  bool dualPass,
  bool samePrompts,
});

Map<String, Object> encodeArchivedDraft(ArchivedDraft draft) => {
  'first': [
    for (final b in draft.first) {'text': b.text, 'pinned': b.pinned},
  ],
  'second': [
    for (final b in draft.second) {'text': b.text, 'pinned': b.pinned},
  ],
  'dualPass': draft.dualPass,
  'samePrompts': draft.samePrompts,
};

ArchivedDraft? _readDraft(Object? value) {
  if (value is! Map) return null;
  List<ArchivedBlock> read(String key) => List.unmodifiable([
    for (final b in (value[key] as List? ?? const []).whereType<Map>())
      if (b['text'] is String)
        (text: b['text'] as String, pinned: b['pinned'] == true),
  ]);
  final first = read('first');
  final second = read('second');
  if (first.isEmpty && second.isEmpty) return null;
  return (
    first: first,
    second: second,
    dualPass: value['dualPass'] == true,
    samePrompts: value['samePrompts'] == true,
  );
}

/// 档案库里的一条:用户主动存下来的一份成稿([kind] 是 [archivePrompt]),
/// 或区域控制工作台上的一份布局([kind] 是 [archiveLayout],[text] 是 `Layout.toJson` 的 JSON)。
/// [image] 是用户上传的预览图(WebP 文件的路径),没有就是空串。
typedef ArchiveEntry = ({
  String id,
  DateTime time,
  String category,
  String title,
  String text,
  String kind,
  String image,
  ArchivedDraft? draft,
});

/// 档案库的分区:成稿、区域控制的布局、漫画分镜(一整部作品,`MangaProject.toJson` 的 JSON)。
const archivePrompt = 'prompt',
    archiveLayout = 'layout',
    archiveManga = 'manga';

/// 没填分类时归到这里。
const uncategorized = '未分类';

/// 档案库:用户点「保存」存下来的成稿,带时间和分类。存在「文档\Penna\archive.json」,
/// 预览图在旁边的 archive 文件夹里。顺序就是显示的顺序:新存的在最前,用户能拖着换。
class ArchiveStore extends ChangeNotifier {
  /// [file] 为 null 时只在内存里(测试用)。
  ArchiveStore([this.file]);

  final File? file;

  List<ArchiveEntry> _entries = const [];

  /// 显示的顺序(新存的在前,拖过的照拖完的)。
  List<ArchiveEntry> get entries => _entries;

  /// [kind] 这个分区里用过的分类,按最近用到的先后。
  /// 最近存过东西的在前(按存的时刻,不按拖过的位置),「未分类」放最后
  /// (2026-11-11 用户反馈:按条目的位置排,分类一多就乱)。
  List<String> categoriesOf(String kind) {
    final latest = <String, DateTime>{};
    for (final e in _entries) {
      if (e.kind != kind) continue;
      final t = latest[e.category];
      if (t == null || e.time.isAfter(t)) latest[e.category] = e.time;
    }
    int rank(String c) => c == uncategorized ? 1 : 0;
    return latest.keys.toList()..sort(
      (a, b) => rank(a) != rank(b)
          ? rank(a) - rank(b)
          : latest[b]!.compareTo(latest[a]!),
    );
  }

  /// [kind] 这个分区里每个分类有几条。
  Map<String, int> countsOf(String kind) {
    final out = <String, int>{};
    for (final e in _entries) {
      if (e.kind == kind) out[e.category] = (out[e.category] ?? 0) + 1;
    }
    return out;
  }

  /// 存一条,返回它的 id;[text] 是空的就不存,返回 null。分类没填归「未分类」。
  String? add({
    required String text,
    String title = '',
    String category = '',
    String kind = archivePrompt,
    DateTime? now,
    ArchivedDraft? draft,
  }) {
    if (text.trim().isEmpty) return null;
    final time = now ?? DateTime.now();
    var stamp = time.microsecondsSinceEpoch;
    while (_entries.any((e) => e.id == '$stamp')) {
      stamp++;
    }
    final id = '$stamp';
    final saved = _set([
      (
        id: id,
        time: time,
        category: category.trim().isEmpty ? uncategorized : category.trim(),
        title: title.trim(),
        text: text,
        kind: kind,
        image: '',
        draft: draft,
      ),
      ..._entries,
    ]);
    return saved ? id : null;
  }

  /// Commit every page in one file replacement before the editor releases it.
  List<ArchiveEntry>? saveSeriesDrafts(
    String name,
    List<({String title, String text, ArchivedDraft? draft})> pages,
  ) {
    if (pages.isEmpty) return const [];
    final taken = categoriesOf(archivePrompt).toSet();
    final existing = _entries
        .where((e) => e.kind == archivePrompt && e.category == name)
        .toList();
    String signature(ArchivedDraft? draft) =>
        jsonEncode(draft == null ? null : encodeArchivedDraft(draft));
    if (existing.length == pages.length &&
        pages.indexed.every((item) {
          final (i, page) = item;
          final old = existing[i];
          return old.title == page.title &&
              old.text == page.text &&
              signature(old.draft) == signature(page.draft);
        })) {
      // A previous write may have been externally lost. Verify before removal.
      if (!_save(_entries)) return null;
      return const [];
    }
    var category = name;
    for (var n = 2; taken.contains(category); n++) {
      category = '$name $n';
    }
    final ids = _entries.map((e) => e.id).toSet();
    var stamp = DateTime.now().microsecondsSinceEpoch;
    final added = <ArchiveEntry>[];
    for (final page in pages) {
      while (!ids.add('$stamp')) {
        stamp++;
      }
      added.add((
        id: '$stamp',
        time: DateTime.fromMicrosecondsSinceEpoch(stamp),
        category: category,
        title: page.title,
        text: page.text,
        kind: archivePrompt,
        image: '',
        draft: page.draft,
      ));
      stamp++;
    }
    return _set([...added, ..._entries]) ? added : null;
  }

  void remove(String id) {
    final old = _entries.where((e) => e.id == id).firstOrNull;
    if (old != null && _set(_entries.where((e) => e.id != id))) {
      _deleteImage(old.image);
    }
  }

  /// [kind] 分区里分类在 [from] 里的条目都改成分类 [to](改名、合并几个系列)。
  void recategorize(String kind, Set<String> from, String to) {
    final name = to.trim().isEmpty ? uncategorized : to.trim();
    _set([
      for (final e in _entries)
        e.kind == kind && from.contains(e.category)
            ? (
                id: e.id,
                time: e.time,
                category: name,
                title: e.title,
                text: e.text,
                kind: e.kind,
                image: e.image,
                draft: e.draft,
              )
            : e,
    ]);
  }

  /// 删掉 [kind] 分区里分类在 [categories] 里的全部条目(连预览图)。
  void removeCategories(String kind, Set<String> categories) {
    bool gone(ArchiveEntry e) =>
        e.kind == kind && categories.contains(e.category);
    final removed = _entries.where(gone).toList();
    if (_set(_entries.where((e) => !gone(e)))) {
      for (final e in removed) {
        _deleteImage(e.image);
      }
    }
  }

  /// 把 [id] 挪到 [before] 前面(拖着换顺序)。
  void move(String id, String before) {
    final moving = _entries.where((e) => e.id == id).firstOrNull;
    if (moving == null || id == before) return;
    final rest = _entries.where((e) => e.id != id).toList();
    final at = rest.indexWhere((e) => e.id == before);
    if (at < 0) return;
    _set([...rest.take(at), moving, ...rest.skip(at)]);
  }

  /// 换上一张预览图([webp] 是已经转好的 WebP)。只在内存里时不存图,返回 false。
  bool setImage(String id, Uint8List webp) {
    final file = this.file;
    final old = _entries.where((e) => e.id == id).firstOrNull;
    if (file == null || old == null) return false;
    final sep = Platform.pathSeparator;
    try {
      // 文件名带着时刻:换图之后路径不同,界面不会还显示旧图。
      final image = File(
        '${file.parent.path}${sep}archive$sep$id-'
        '${DateTime.now().microsecondsSinceEpoch}.webp',
      );
      image.parent.createSync(recursive: true);
      image.writeAsBytesSync(webp, flush: true);
      final saved = _set([
        for (final e in _entries)
          e.id == id
              ? (
                  id: e.id,
                  time: e.time,
                  category: e.category,
                  title: e.title,
                  text: e.text,
                  kind: e.kind,
                  image: image.path,
                  draft: e.draft,
                )
              : e,
      ]);
      if (saved) _deleteImage(old.image);
      return saved;
    } on FileSystemException catch (e) {
      debugPrint(tr('预览图没存上:{0}', [e.message]));
      return false;
    }
  }

  void _deleteImage(String path) {
    if (path.isEmpty) return;
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } on FileSystemException {
      // 删不掉就留着,不碍事。
    }
  }

  bool _set(Iterable<ArchiveEntry> next) {
    final candidate = List<ArchiveEntry>.unmodifiable(next);
    if (!_save(candidate)) return false;
    _entries = candidate;
    notifyListeners();
    return true;
  }

  bool _save(List<ArchiveEntry> entries) {
    final file = this.file;
    if (file == null) return true;
    try {
      file.parent.createSync(recursive: true);
      final encoded = jsonEncode([
        for (final e in entries)
          {
            'id': e.id,
            'time': e.time.toIso8601String(),
            'category': e.category,
            'title': e.title,
            'text': e.text,
            'kind': e.kind,
            if (e.image.isNotEmpty) 'image': e.image,
            if (e.draft case final draft?) 'draft': encodeArchivedDraft(draft),
          },
      ]);
      final temp = File('${file.path}.tmp')
        ..writeAsStringSync(encoded, flush: true);
      if (temp.readAsStringSync() != encoded) return false;
      temp.renameSync(file.path);
      return true;
    } on FileSystemException catch (e) {
      debugPrint(tr('档案库没存上:{0}', [e.message]));
      return false;
    }
  }

  Future<void> load() async {
    final file = this.file;
    if (file == null || !file.existsSync()) return;
    try {
      final list = jsonDecode(await file.readAsString()) as List;
      _entries = List.unmodifiable([
        for (final e in list.cast<Map<String, dynamic>>())
          (
            id: e['id'] as String,
            time: DateTime.parse(e['time'] as String),
            category: e['category'] as String? ?? uncategorized,
            title: e['title'] as String? ?? '',
            text: e['text'] as String,
            kind: e['kind'] as String? ?? archivePrompt,
            image: e['image'] as String? ?? '',
            draft: _readDraft(e['draft']),
          ),
      ]);
      notifyListeners();
    } on Object {
      // 读不了的文件留个底再重新开始,不让下一次保存把它盖掉。
      try {
        file.renameSync(
          '${file.path}.bad-${DateTime.now().millisecondsSinceEpoch}',
        );
      } on FileSystemException {
        // 留底失败也不拦着程序启动。
      }
    }
  }
}
