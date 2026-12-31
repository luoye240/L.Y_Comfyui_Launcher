import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

typedef KnowledgeData = Map<String, dynamic>;
typedef KnowledgeFetch = Future<KnowledgeData?> Function(Uri);

/// Local presentation fields never enter the external shared projection.
String knowledgeSummary(KnowledgeData? profile) {
  final history = profile?['analysis'];
  if (history is List) {
    for (final row in history.reversed.whereType<Map>()) {
      final text = row['text'];
      if (text is String && text.trim().isNotEmpty) return text.trim();
    }
  }
  return '';
}

bool knowledgeArchived(KnowledgeData? profile) =>
    profile?['agent_retrieved'] != null || knowledgeSummary(profile).isNotEmpty;

String knowledgeSuggestion(KnowledgeData? profile) {
  final summary = knowledgeSummary(profile);
  if (summary.isNotEmpty) return summary;
  final public = profile?['public'];
  if (public is Map) {
    for (final key in ['model_description', 'description']) {
      final value = _text(public[key]);
      if (value.isNotEmpty) return value;
    }
  }
  return '';
}

String knowledgeIntroduction(KnowledgeData? profile) {
  final local = profile?['introduction'];
  return local is String && local.trim().isNotEmpty
      ? local.trim()
      : knowledgeSuggestion(profile);
}

class KnowledgeError implements Exception {
  const KnowledgeError(this.code);
  final String code;
}

String? knowledgeHash(String? value) {
  final normalized = value?.trim().toLowerCase() ?? '';
  return RegExp(r'^[a-f0-9]{64}$').hasMatch(normalized) ? normalized : null;
}

String _text(Object? raw, [int limit = 12000]) {
  if (raw is! String) return '';
  final text = raw
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return text.length <= limit ? text : text.substring(0, limit);
}

/// Stream the selected model without deserializing tensors.
Future<String> localLoraDigest(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

/// Extract only allowlisted fields and aggregate tags across training folders.
Future<KnowledgeData> readLoraHeader(File file) async {
  if (!file.path.toLowerCase().endsWith('.safetensors')) {
    throw const KnowledgeError('invalid_file');
  }
  final f = await file.open();
  try {
    final prefix = await f.read(8);
    if (prefix.length != 8) throw const KnowledgeError('invalid_header');
    final size = ByteData.sublistView(prefix).getUint64(0, Endian.little);
    if (size <= 1 || size > 16 * 1024 * 1024 || size + 8 > await f.length()) {
      throw const KnowledgeError('invalid_header');
    }
    final raw = jsonDecode(utf8.decode(await f.read(size))) as KnowledgeData;
    final meta = raw['__metadata__'];
    if (meta is! Map) return {};
    final tags = <String, int>{};
    try {
      final counts = jsonDecode(meta['ss_tag_frequency'] as String) as Map;
      for (final group in counts.values.whereType<Map>()) {
        for (final e in group.entries) {
          final tag = _text(e.key, 100);
          if (tag.isNotEmpty && e.value is int && e.value > 0) {
            tags[tag] = (tags[tag] ?? 0) + (e.value as int);
          }
        }
      }
    } on Object {
      /* optional training statistics */
    }
    final ranked = tags.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return {
      for (final k in [
        'modelspec.title',
        'modelspec.author',
        'modelspec.description',
        'modelspec.trigger_phrase',
        'ss_base_model_version',
        'ss_num_train_images',
        'ss_network_dim',
        'ss_training_comment',
        'ss_network_module',
        'sshs_model_hash',
      ])
        if (_text(meta[k]).isNotEmpty) k: _text(meta[k]),
      if (ranked.isNotEmpty) 'training_tags': Map.fromEntries(ranked.take(30)),
    };
  } finally {
    await f.close();
  }
}

Future<KnowledgeData?> _publicJson(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set('Accept', 'application/json');
    final response = await request.close().timeout(const Duration(seconds: 12));
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) throw const KnowledgeError('network');
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 8))) {
      if (bytes.length + chunk.length > 4194304) {
        throw const KnowledgeError('too_large');
      }
      bytes.add(chunk);
    }
    return jsonDecode(utf8.decode(bytes.takeBytes())) as KnowledgeData;
  } finally {
    client.close(force: true);
  }
}

class LoraKnowledge {
  LoraKnowledge(
    this.directory, {
    KnowledgeFetch? fetch,
    DateTime Function()? now,
  }) : _fetch = fetch ?? _publicJson,
       _now = now ?? DateTime.now;
  final Directory directory;
  final KnowledgeFetch _fetch;
  final DateTime Function() _now;
  Future<void> _tail = Future.value();
  final _pending = <String, Future<KnowledgeData>>{};
  static const sources = [
    'unknown',
    'qq',
    'private',
    'removed',
    'self',
    'web',
    'civitai',
    'huggingface',
  ];
  File get _file => File('${directory.path}/lora-knowledge-v1.json');
  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<KnowledgeData> _load() async {
    if (!await _file.exists()) return {};
    final data = jsonDecode(await _file.readAsString()) as KnowledgeData;
    if (data['version'] != 1) throw const KnowledgeError('unsupported_version');
    return data['profiles'] as KnowledgeData;
  }

  static const _defaultsKey = '@library-defaults';
  Future<KnowledgeData> permissionPreview() => _serial(() async {
    final all = await _load();
    final defaults = all[_defaultsKey] as Map?;
    var inherited = 0, overrides = 0, restricted = 0, legacy = 0;
    for (final row in all.entries) {
      if (row.key == _defaultsKey ||
          row.value is! Map ||
          row.value['alias'] != null)
        continue;
      final p = row.value as Map;
      if (p['source'] == 'private') {
        restricted++;
        continue;
      }
      if (p.containsKey('online') || p.containsKey('shared')) {
        overrides++;
        if ([
          'online',
          'shared',
        ].any((flag) => p.containsKey(flag) && p['explicit_$flag'] != true))
          legacy++;
      } else {
        inherited++;
      }
    }
    return {
      'online': defaults?['online'] != false,
      'shared': defaults?['shared'] != false,
      'inherited': inherited,
      'overrides': overrides,
      'restricted': restricted,
      'legacy': legacy,
    };
  });
  Future<void> setPermissionDefaults(
    bool online,
    bool shared, {
    bool adoptLegacy = false,
  }) => _serial(() async {
    final all = await _load();
    if (adoptLegacy) {
      for (final entry in all.entries) {
        if (entry.key == _defaultsKey || entry.value is! Map) continue;
        final profile = entry.value as Map;
        if (profile['alias'] != null || profile['source'] == 'private')
          continue;
        for (final flag in ['online', 'shared']) {
          if (profile['explicit_$flag'] != true) profile.remove(flag);
        }
      }
    }
    all[_defaultsKey] = {'online': online, 'shared': shared};
    await directory.create(recursive: true);
    final tmp = File('${_file.path}.$pid.tmp');
    await tmp.writeAsString(
      jsonEncode({'version': 1, 'profiles': all}),
      flush: true,
    );
    await tmp.rename(_file.path);
  });
  String _pathKey(String name) =>
      'local:${sha256.convert(utf8.encode(name.replaceAll("\\", "/")))}';
  Future<KnowledgeData> _access(
    String name,
    String? hash, [
    void Function(KnowledgeData)? edit,
  ]) => _serial(() async {
    final all = await _load();
    final local = _pathKey(name);
    final h = knowledgeHash(hash);
    final key = h == null ? local : 'sha256:$h';
    final alias = all[local];
    final effective = h == null && alias is Map && alias['alias'] is String
        ? alias['alias'] as String
        : key;
    final fallback = alias is Map && alias['alias'] == null ? alias : null;
    final defaults = all[_defaultsKey] as Map?;
    final onlineDefault = defaults?['online'] != false;
    final sharedDefault = defaults?['shared'] != false;
    final data = <String, dynamic>{
      'source': 'unknown',
      'online': onlineDefault,
      'shared': sharedDefault,
      ...?((all[effective] ?? fallback) as KnowledgeData?),
      if (h != null) 'sha256': h,
    };
    if (data['source'] == 'private') data['shared'] = false;
    if (['private', 'removed'].contains(data['source'])) data['online'] = false;
    if (edit != null) {
      edit(data);
      data['updated'] = _now().toUtc().toIso8601String();
      final persisted = Map<String, dynamic>.of(data);
      for (final flag in ['online', 'shared']) {
        if ((all[effective] ?? fallback)?[flag] == null &&
            data['explicit_$flag'] != true) {
          persisted.remove(flag);
        }
      }
      all[effective] = persisted;
      if (h != null) all[local] = {'alias': key};
      await directory.create(recursive: true);
      final temp = File('${_file.path}.$pid.tmp');
      await temp.writeAsString(
        jsonEncode({'version': 1, 'profiles': all}),
        flush: true,
      );
      await temp.rename(_file.path);
    }
    return data;
  });
  Future<KnowledgeData> read(String name, String? hash) => _access(name, hash);

  /// Read the library once per search, never open model or preview files.
  Future<Map<String, String>> searchIndex(
    Iterable<String> names,
    String? Function(String) fingerprint, {
    bool external = false,
    void Function(String, KnowledgeData)? localProfile,
  }) => _serial(() async {
    final all = await _load();
    final result = <String, String>{};
    if (all.isEmpty) return result;
    for (final name in names) {
      final hash = knowledgeHash(fingerprint(name));
      final local = all[_pathKey(name)];
      final key = hash == null
          ? (local is Map ? local['alias'] : null)
          : 'sha256:$hash';
      final profile = all[key] ?? (local?['alias'] == null ? local : null);
      if (profile is! KnowledgeData) continue;
      if (external &&
          ((profile['shared'] ??
                      (all[_defaultsKey] as Map?)?['shared'] ??
                      true) !=
                  true ||
              profile['source'] == 'private')) {
        continue;
      }
      final parts = <String>[];
      void append(Object? value) {
        if (value is String) {
          parts.add(value);
        }
        if (value is List) {
          value.forEach(append);
        }
        if (value is Map) {
          value.values.forEach(append);
        }
      }

      if (!external) localProfile?.call(name, profile);
      append(profile['public']);
      append(profile['analysis']);
      if (!external) {
        for (final field in [
          'source',
          'title',
          'author',
          'base',
          'notes',
          'introduction',
          'triggers',
          'observations',
          'experiments',
          'header',
        ]) {
          append(profile[field]);
        }
        final tags = profile['header']?['training_tags'];
        if (tags is Map) parts.addAll(tags.keys.whereType<String>());
      }
      result[name] = parts.join(' ').toLowerCase();
    }
    return result;
  });

  Future<KnowledgeData> save(String name, String? hash, KnowledgeData values) =>
      _access(name, hash, (data) {
        if (!sources.contains(values['source'])) {
          throw const KnowledgeError('invalid_source');
        }
        for (final k in [
          'source',
          'author',
          'title',
          'link',
          'notes',
          'weight',
          'triggers',
          'base',
          'observations',
        ]) {
          if (values[k] is String) data[k] = values[k];
        }
        if (values['introduction'] case final String input) {
          final text = input.trim();
          final previous = data['introduction'];
          if (previous is String && previous.isNotEmpty && previous != text) {
            data['prior_introduction'] = previous;
          }
          if (text.isEmpty) {
            data.remove('introduction');
          } else {
            data['introduction'] = text;
          }
        }
        if (values['header'] is KnowledgeData)
          data['header'] = values['header'];
        for (final flag in ['online', 'shared']) {
          if (values.containsKey(flag) &&
              (!values.containsKey('explicit_$flag') ||
                  values['explicit_$flag'] == true ||
                  values[flag] != data[flag])) {
            data['explicit_$flag'] = true;
          }
        }
        data['online'] =
            (values['online'] ?? data['online']) == true &&
            !['private', 'removed'].contains(data['source']);
        data['shared'] =
            (values['shared'] ?? data['shared']) == true &&
            data['source'] != 'private';
      });

  void _requireShared(KnowledgeData data) {
    if (data['shared'] != true || data['source'] == 'private') {
      throw const KnowledgeError('not_shared');
    }
  }

  Future<KnowledgeData> shared(String name, String? hash) async {
    final data = await read(name, hash);
    _requireShared(data);
    return {
      for (final k in ['sha256', 'public', 'status', 'checked', 'analysis'])
        if (data.containsKey(k)) k: data[k],
    };
  }

  Future<void> saveExperiment(
    String name,
    String? hash,
    String id,
    String text,
    List<String> tasks, {
    List<String> labels = const [],
  }) async {
    if (text.trim().isEmpty || text.length > 16000 || tasks.length > 13) {
      throw const KnowledgeError('invalid_experiment');
    }
    await _access(name, hash, (data) {
      final prior = (data['experiments'] as List? ?? [])
          .where((item) => item['id'] != id)
          .toList();
      if (prior.length >= 100) throw const KnowledgeError('experiments_full');
      data['experiments'] = [
        {
          'id': id,
          'at': _now().toUtc().toIso8601String(),
          'text': text,
          'tasks': tasks,
          'labels': labels,
        },
        ...prior,
      ];
    });
  }

  Future<void> addAnalysis(
    String name,
    String? hash,
    String summary, {
    bool Function()? authorized,
  }) async {
    if (summary.trim().isEmpty || summary.length > 4000) {
      throw const KnowledgeError('invalid_summary');
    }
    await _access(name, hash, (data) {
      _requireShared(data);
      if (authorized != null && !authorized()) {
        throw const KnowledgeError('revoked');
      }
      final list = data['analysis'] as List? ?? [];
      if (list.length >= 100) throw const KnowledgeError('analysis_full');
      if (!list.any((v) => v['text'] == summary.trim())) {
        data['analysis'] = [
          ...list,
          {'text': summary.trim(), 'at': _now().toUtc().toIso8601String()},
        ];
      }
    });
  }

  Future<KnowledgeData> research(
    String name,
    String? hash, {
    bool refresh = false,
    bool external = false,
    bool Function()? authorized,
  }) async {
    final initial = await read(name, hash);
    final h = knowledgeHash(initial['sha256'] as String?);
    if (h == null) throw const KnowledgeError('hash_required');
    void allowed(KnowledgeData d) {
      if (external) _requireShared(d);
      if (d['online'] != true ||
          ['private', 'removed'].contains(d['source']) ||
          authorized?.call() == false) {
        throw const KnowledgeError('offline');
      }
    }

    allowed(initial);
    final link = initial['link'] as String? ?? '';
    final hf = initial['source'] == 'huggingface';
    final repo = hf
        ? RegExp(
            r'^https://huggingface\.co/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/?$',
          ).firstMatch(link.trim())
        : null;
    if (hf && (repo == null || repo[0]!.contains('..'))) {
      throw const KnowledgeError('invalid_repo');
    }
    final provider = hf ? repo![0]! : 'civitai';
    final last = DateTime.tryParse(initial['checked'] as String? ?? '');
    final ttl = initial['status'] == 'error'
        ? const Duration(minutes: 10)
        : const Duration(days: 7);
    if ((!refresh || external) &&
        initial['provider'] == provider &&
        last != null &&
        _now().difference(last) < ttl) {
      return initial;
    }
    final key = '$provider:$h';
    if (_pending.containsKey(key)) return _pending[key]!;
    final operation = () async {
      var status = 'unknown';
      KnowledgeData? info;
      try {
        if (hf) {
          final id = '${repo![1]}/${repo[2]}';
          final r = await _fetch(
            Uri.https('huggingface.co', '/api/models/$id', {'blobs': 'true'}),
          );
          if (r != null) {
            final match = (r['siblings'] as List? ?? []).whereType<Map>().any(
              (f) =>
                  f['lfs'] is Map &&
                  knowledgeHash(f['lfs']['sha256'] as String?) == h,
            );
            status = match ? 'matched' : 'unverified';
            if (match) {
              info = {
                'author': repo[1],
                'title': repo[2],
                'url': 'https://huggingface.co/$id',
                'base': _text(r['cardData']?['base_model']),
                'version': _text(r['sha']),
              };
            }
          }
        } else {
          final r = await _fetch(
            Uri.https('civitai.com', '/api/v1/model-versions/by-hash/$h'),
          );
          if (r != null) {
            final model = r['model'] as Map? ?? {};
            final mid = r['modelId'];
            final match = (r['files'] as List? ?? []).whereType<Map>().any(
              (f) =>
                  f['hashes'] is Map &&
                  knowledgeHash(f['hashes']['SHA256'] as String?) == h,
            );
            if (['Archived', 'TakenDown'].contains(model['mode'])) {
              status = 'removed';
            } else if (!match || mid is! int || r['id'] is! int) {
              status = 'unverified';
            } else {
              status = 'matched';
              KnowledgeData? detail;
              try {
                allowed(await read(name, h));
                detail = await _fetch(
                  Uri.https('civitai.com', '/api/v1/models/$mid'),
                );
              } on Object {
                /* version metadata still valid */
              }
              info = {
                'title': _text(model['name']),
                'version': _text(r['name']),
                'base': _text(r['baseModel']),
                'author': _text(detail?['creator']?['username']),
                'description': _text(r['description']),
                'model_description': _text(detail?['description']),
                'triggers': (r['trainedWords'] as List? ?? [])
                    .whereType<String>()
                    .take(80)
                    .map((s) => _text(s, 200))
                    .toList(),
                'url':
                    'https://civitai.com/models/$mid?modelVersionId=${r['id']}',
              };
            }
          }
        }
      } on Object {
        status = 'error';
      }
      return _access(name, h, (d) {
        allowed(d);
        if ((d['source'] == 'huggingface') != hf || hf && d['link'] != link) {
          throw const KnowledgeError('source_changed');
        }
        d['provider'] = provider;
        d['checked'] = _now().toUtc().toIso8601String();
        d['status'] = status;
        if (info != null) {
          final old = d['public'];
          if (old is Map && old['url'] == info['url']) {
            for (final field in [
              'author',
              'model_description',
              'description',
            ]) {
              if (info[field] == '' && old[field] is String) {
                info[field] = old[field];
              }
            }
          }
          d['public'] = {...info, 'retrieved': d['checked']};
          if (external && status == 'matched') {
            d['agent_retrieved'] = d['checked'];
          }
        }
      });
    }();
    _pending[key] = operation;
    try {
      return await operation;
    } finally {
      _pending.remove(key);
    }
  }
}
