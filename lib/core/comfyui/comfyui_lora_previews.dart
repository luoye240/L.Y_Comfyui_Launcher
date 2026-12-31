import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'comfyui_lora_fingerprint.dart';

String comfyUILoraPath(String name) =>
    name.replaceAll('\\', '/').replaceFirst(RegExp(r'^\./'), '');

class ComfyUILoraPreview {
  const ComfyUILoraPreview(
    this.displayName,
    this.cover, {
    this.baseModel,
    this.triggerWords = const [],
    this.updatedAt,
    this.sha256,
    this.relativePath,
  });

  final String? displayName;
  final Uri? cover;
  final String? baseModel;
  final List<String> triggerWords;
  final int? updatedAt;
  final String? sha256;
  final String? relativePath;
}

class ComfyUILoraPreviews {
  ComfyUILoraPreviews(String address) : _instance = Uri.parse('$address/');

  final Uri _instance;
  final _covers = <Uri, Future<Uint8List?>>{};
  final _resolved = <String, ComfyUILoraPreview>{};
  Future<List<Map>>? _listing;

  void invalidate() {
    _listing = null;
    _resolved.clear();
    _covers.clear();
  }

  Dio _client() => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 6),
      followRedirects: false,
    ),
  );

  Future<Map<String, ComfyUILoraPreview>> load(List<String> names) async =>
      match(names, await (_listing ??= _loadEntries()));

  /// The native loader choices keep their exact file names and supply entries
  /// that have no LoRA Manager metadata.
  Future<Map<String, ComfyUILoraPreview>> library(
    List<String> names, {
    required bool includeManagerEntries,
  }) async {
    final entries = await (_listing ??= _loadEntries());
    final paths = includeManagerEntries
        ? <String, String>{
            for (final entry in entries)
              if (_relativePath(entry) case final path?) path: path,
            for (final name in names) comfyUILoraPath(name): name,
          }.values
        : names;
    return {
      for (final name in paths) name: const ComfyUILoraPreview(null, null),
      ...match(paths.toList(), entries),
    };
  }

  Future<List<Map>> _loadEntries() async {
    final entries = <Map>[];
    final api = _client();
    try {
      for (var page = 1, pages = 1; page <= pages; page++) {
        final result = await api.get<Map<String, dynamic>>(
          _instance.resolve('api/lm/loras/list').toString(),
          queryParameters: {'page': page, 'page_size': 100},
        );
        final data = result.data;
        final items = data?['items'];
        if (items is! List) break;
        entries.addAll(items.whereType<Map>());
        final totalPages = data?['total_pages'];
        pages = totalPages is int ? totalPages.clamp(1, 1000) : page;
        if (items.isEmpty) break;
      }
    } on DioException {
      // A missing or unavailable plugin leaves the loader list usable.
      _listing = null;
    } finally {
      api.close();
    }
    return entries;
  }

  String? _relativePath(Map entry) {
    final path = entry['file_path'];
    final filename = entry['file_name'];
    final folder = entry['folder'];
    if (folder is! String || (path is! String && filename is! String)) {
      return null;
    }
    final base = comfyUILoraPath(
      path is String && path.isNotEmpty ? path : filename as String,
    ).split('/').last;
    if (base.isEmpty || !base.contains('.')) return null;
    final directory = comfyUILoraPath(folder).trim().split('/');
    if (directory.any((part) => part == '..' || part.contains(':'))) {
      return null;
    }
    return [
      ...directory.where((part) => part.isNotEmpty && part != '.'),
      base,
    ].join('/');
  }

  Future<List<({String path, String? sha256})>> loadFingerprints() async =>
      extractFingerprints(await (_listing ??= _loadEntries()));

  List<({String path, String? sha256})> extractFingerprints(
    Iterable<Map> entries,
  ) => [
    for (final entry in entries)
      if (_relativePath(entry) case final path?)
        (path: path, sha256: extractComfyUILoraSha256(entry)),
  ];

  ComfyUILoraPreview? cachedPreview(String name) =>
      _resolved[name] ?? _resolved[comfyUILoraPath(name)];

  Future<List<String>> triggerWordsFor(String name) async {
    if (cachedPreview(name) case final cached?) return cached.triggerWords;
    final loaded = await load([name]);
    return loaded[name]?.triggerWords ?? const [];
  }

  Map<String, ComfyUILoraPreview> match(
    List<String> names,
    Iterable<Map> entries,
  ) {
    final matches = <String, List<ComfyUILoraPreview>>{};
    for (final entry in entries) {
      final relative = _relativePath(entry);
      if (relative == null) continue;
      final title = entry['model_name'];
      final raw = entry['preview_url'];
      final baseModel = entry['base_model'];
      matches
          .putIfAbsent(relative, () => [])
          .add(
            ComfyUILoraPreview(
              title is String && title.isNotEmpty ? title : null,
              raw is String && raw.isNotEmpty ? _coverUri(raw) : null,
              baseModel:
                  baseModel is String &&
                      baseModel.trim().isNotEmpty &&
                      baseModel.trim().toLowerCase() != 'unknown'
                  ? baseModel.trim()
                  : null,
              triggerWords: _extractTriggerWords(entry),
              updatedAt: _extractUpdatedAt(entry),
              sha256: extractComfyUILoraSha256(entry),
              relativePath: relative,
            ),
          );
    }
    final result = <String, ComfyUILoraPreview>{};
    for (final name in names) {
      final normalized = comfyUILoraPath(name);
      final exact = matches[normalized];
      final candidates =
          exact ??
          [
            for (final entry in matches.entries)
              if (_matchesStem(normalized, entry.key)) ...entry.value,
          ];
      if (candidates.length == 1) {
        result[name] = candidates.single;
        _resolved[name] = candidates.single;
        _resolved[normalized] = candidates.single;
      }
    }
    return result;
  }

  static List<String> _extractTriggerWords(Map entry) {
    final rawSources = <Object?>[
      if (entry['civitai'] case final Map civitai) civitai['trainedWords'],
      entry['trainedWords'],
      entry['trigger_words'],
    ];
    final seen = <String>{};
    final result = <String>[];
    void addRaw(Object? item) {
      if (item is List) {
        for (final element in item) {
          addRaw(element);
        }
        return;
      }
      if (item is! String) return;
      for (final part in item.split(RegExp(r'[,，\r\n]+'))) {
        final word = part.trim();
        if (word.isEmpty) continue;
        if (seen.add(word.toLowerCase())) {
          result.add(word);
        }
      }
    }

    for (final source in rawSources) {
      addRaw(source);
    }
    return result.isEmpty ? const [] : List.unmodifiable(result);
  }

  static int? _extractUpdatedAt(Map entry) {
    final candidates = <Object?>[
      entry['modified'],
      entry['modified_at'],
      entry['updated_at'],
      entry['update_time'],
      entry['mtime'],
      entry['created_at'],
      entry['ctime'],
      entry['date'],
      if (entry['civitai'] case final Map civitai)
        civitai['publishedAt'] ?? civitai['updatedAt'] ?? civitai['createdAt'],
    ];
    for (final raw in candidates) {
      if (raw is int) {
        return raw < 100000000000 ? raw * 1000 : raw;
      }
      if (raw is double && raw.isFinite) {
        final ms = raw < 100000000000 ? (raw * 1000).round() : raw.round();
        return ms;
      }
      if (raw is String) {
        final trimmed = raw.trim();
        if (trimmed.isEmpty) continue;
        final numeric = double.tryParse(trimmed);
        if (numeric != null && numeric.isFinite) {
          return numeric < 100000000000
              ? (numeric * 1000).round()
              : numeric.round();
        }
        final parsed = DateTime.tryParse(trimmed);
        if (parsed != null) return parsed.millisecondsSinceEpoch;
      }
    }
    return null;
  }

  bool _matchesStem(String name, String relative) {
    final stem = relative.substring(0, relative.lastIndexOf('.'));
    return name.contains('/') ? name == stem : name == stem.split('/').last;
  }

  Uri? _coverUri(String value) {
    final reference = Uri.tryParse(value);
    if (reference == null) return null;
    var uri = _instance.resolveUri(reference);
    if (reference.path.startsWith('/api/lm/') && _instance.path != '/') {
      uri = _instance.resolveUri(
        reference.replace(path: reference.path.substring(1)),
      );
    }
    if (uri.scheme != _instance.scheme ||
        uri.host != _instance.host ||
        uri.port != _instance.port ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri;
  }

  Future<Uint8List?> coverBytes(Uri uri) {
    const limit = 120;
    if (_covers.length >= limit && !_covers.containsKey(uri)) {
      _covers.remove(_covers.keys.first);
    }
    return _covers.putIfAbsent(uri, () => _readCover(uri));
  }

  Future<Uint8List?> _readCover(Uri uri) async {
    final api = _client();
    try {
      final response = await api.get<ResponseBody>(
        uri.toString(),
        options: Options(responseType: ResponseType.stream),
      );
      final result = BytesBuilder(copy: false);
      await for (final chunk in response.data!.stream) {
        if (result.length + chunk.length > 6 * 1024 * 1024) return null;
        result.add(chunk);
      }
      return result.takeBytes();
    } on DioException {
      return null;
    } finally {
      api.close(force: true);
    }
  }
}
