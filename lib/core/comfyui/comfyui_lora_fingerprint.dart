import 'comfyui_workflow_loras.dart';

String? normalizeComfyUILoraSha256(Object? raw) {
  if (raw is! String) return null;
  final cleaned = raw.trim().toLowerCase();
  if (cleaned.length < 16 || !RegExp(r'^[0-9a-f]+$').hasMatch(cleaned)) {
    return null;
  }
  return cleaned;
}

String? _extractSha256FromMap(Map entry) {
  final direct = [
    entry['sha256'],
    entry['file_hash'],
    entry['hash'],
    if (entry['civitai'] case final Map civitai) ...[
      if (civitai['hashes'] case final Map hashes) hashes['SHA256'] ?? hashes['sha256'],
      civitai['sha256'],
    ],
  ];
  for (final candidate in direct) {
    if (normalizeComfyUILoraSha256(candidate) case final valid?) {
      return valid;
    }
  }
  return null;
}

String? extractComfyUILoraSha256(Map entry) => _extractSha256FromMap(entry);

class ComfyUILoraFingerprintRecord {
  ComfyUILoraFingerprintRecord({
    required this.sha256,
    this.currentPath,
    Iterable<String> aliases = const [],
  }) : aliases = {
         for (final alias in aliases)
           if (comfyUIWorkflowLoraIdentity(alias).isNotEmpty)
             comfyUIWorkflowLoraIdentity(alias),
       };

  final String sha256;
  String? currentPath;
  final Set<String> aliases;

  factory ComfyUILoraFingerprintRecord.fromJson(
    String sha256,
    Map<String, dynamic> json,
  ) => ComfyUILoraFingerprintRecord(
    sha256: sha256,
    currentPath: (json['current_path'] as String?)?.trim(),
    aliases: (json['aliases'] as List? ?? const []).whereType<String>(),
  );

  Map<String, Object?> toJson() => {
    if (currentPath case final path? when path.isNotEmpty) 'current_path': path,
    if (aliases.isNotEmpty) 'aliases': aliases.toList()..sort(),
  };

  ComfyUILoraFingerprintRecord copy() => ComfyUILoraFingerprintRecord(
    sha256: sha256,
    currentPath: currentPath,
    aliases: aliases,
  );
}

/// Content-hash based index that keeps LoRA links valid across file renames
/// and directory moves without duplicating heavy model files.
class ComfyUILoraFingerprintIndex {
  ComfyUILoraFingerprintIndex([Map<String, ComfyUILoraFingerprintRecord>? records])
    : _records = {
        if (records != null)
          for (final entry in records.entries)
            if (normalizeComfyUILoraSha256(entry.key) case final hash?)
              hash: entry.value.copy(),
      } {
    _rebuildLookup();
  }

  final Map<String, ComfyUILoraFingerprintRecord> _records;
  final Map<String, String> _identityToHash = {};
  final Map<String, String?> _stemToUniqueHash = {};

  bool get isEmpty => _records.isEmpty;
  int get length => _records.length;

  void _rebuildLookup() {
    _identityToHash.clear();
    final stemHashes = <String, Set<String>>{};
    for (final entry in _records.entries) {
      final hash = entry.key;
      final record = entry.value;
      void addId(String raw) {
        final id = comfyUIWorkflowLoraIdentity(raw);
        if (id.isEmpty) return;
        _identityToHash[id] = hash;
        final stem = comfyUIWorkflowLoraIdentity(id.split('/').last);
        if (stem.isNotEmpty) {
          stemHashes.putIfAbsent(stem, () => {}).add(hash);
        }
      }

      if (record.currentPath case final current?) {
        addId(current);
      }
      for (final alias in record.aliases) {
        addId(alias);
      }
    }
    _stemToUniqueHash
      ..clear()
      ..addEntries([
        for (final entry in stemHashes.entries)
          if (entry.value.length == 1)
            MapEntry(entry.key, entry.value.single),
      ]);
  }

  /// Merges observed `(path, sha256)` entries and preserves old paths as aliases
  /// so renamed LoRAs stay linked to existing combos and gallery images.
  bool recordEntries(Iterable<({String path, String? sha256})> entries) {
    var changed = false;
    for (final item in entries) {
      final path = item.path.trim();
      final hash = normalizeComfyUILoraSha256(item.sha256);
      if (path.isEmpty || hash == null) continue;
      final id = comfyUIWorkflowLoraIdentity(path);
      if (id.isEmpty) continue;

      final existing = _records[hash];
      if (existing == null) {
        _records[hash] = ComfyUILoraFingerprintRecord(
          sha256: hash,
          currentPath: path,
          aliases: {id},
        );
        changed = true;
      } else {
        if (existing.currentPath != path) {
          existing.currentPath = path;
          changed = true;
        }
        if (existing.aliases.add(id)) {
          changed = true;
        }
      }
    }
    if (changed) _rebuildLookup();
    return changed;
  }

  /// Associates a manually remembered path + sha256 pair (e.g. from saved combos).
  bool remember(String path, String? sha256) =>
      recordEntries([(path: path, sha256: sha256)]);

  // Never use a filename-only guess for sharing or web queries.
  String? exactHashFor(String name) =>
      _identityToHash[comfyUIWorkflowLoraIdentity(name)];

  String? hashFor(String loraName, {String? sha256}) {
    if (normalizeComfyUILoraSha256(sha256) case final explicit?) {
      return explicit;
    }
    final id = comfyUIWorkflowLoraIdentity(loraName);
    if (id.isEmpty) return null;
    if (_identityToHash[id] case final exact?) return exact;
    final stem = comfyUIWorkflowLoraIdentity(id.split('/').last);
    return _stemToUniqueHash[stem];
  }

  /// Canonical key shared by a LoRA before and after rename/move once its SHA256
  /// has been seen in the index.
  String canonicalKey(String loraName, {String? sha256}) {
    if (hashFor(loraName, sha256: sha256) case final hash?) {
      return 'sha256:$hash';
    }
    return 'id:${comfyUIWorkflowLoraIdentity(loraName)}';
  }

  /// Resolves [rawName] against [availableNames], automatically following renames
  /// or folder moves via [sha256] / known historical aliases.
  ({String name, String? sha256, bool relinked}) resolve(
    String rawName, {
    String? sha256,
    Iterable<String> availableNames = const [],
  }) {
    final availableList = availableNames as List<String>? ?? availableNames.toList();
    final targetId = comfyUIWorkflowLoraIdentity(rawName);
    final hash = hashFor(rawName, sha256: sha256);

    if (availableList.isEmpty) {
      if (hash != null) {
        final current = _records[hash]?.currentPath;
        if (current != null &&
            current.isNotEmpty &&
            comfyUIWorkflowLoraIdentity(current) != targetId) {
          return (name: current, sha256: hash, relinked: true);
        }
      }
      return (name: rawName, sha256: hash, relinked: false);
    }

    if (availableList.contains(rawName)) {
      final resolvedHash = hash ?? hashFor(rawName);
      return (name: rawName, sha256: resolvedHash, relinked: false);
    }

    for (final candidate in availableList) {
      if (comfyUIWorkflowLoraIdentity(candidate) == targetId) {
        return (
          name: candidate,
          sha256: hash ?? hashFor(candidate),
          relinked: false,
        );
      }
    }

    if (hash != null) {
      final record = _records[hash];
      if (record?.currentPath case final current? when current.isNotEmpty) {
        final currentId = comfyUIWorkflowLoraIdentity(current);
        for (final candidate in availableList) {
          if (comfyUIWorkflowLoraIdentity(candidate) == currentId) {
            return (name: candidate, sha256: hash, relinked: true);
          }
        }
      }
      for (final candidate in availableList) {
        if (hashFor(candidate) == hash) {
          return (name: candidate, sha256: hash, relinked: true);
        }
      }
      if (record != null) {
        for (final candidate in availableList) {
          if (record.aliases.contains(comfyUIWorkflowLoraIdentity(candidate))) {
            return (name: candidate, sha256: hash, relinked: true);
          }
        }
      }
    }

    final stem = comfyUIWorkflowLoraIdentity(targetId.split('/').last);
    if (stem.isNotEmpty) {
      final stemMatches = [
        for (final candidate in availableList)
          if (comfyUIWorkflowLoraIdentity(
                comfyUIWorkflowLoraIdentity(candidate).split('/').last,
              ) ==
              stem)
            candidate,
      ];
      if (stemMatches.length == 1) {
        final matched = stemMatches.single;
        return (
          name: matched,
          sha256: hash ?? hashFor(matched),
          relinked: matched != rawName,
        );
      }
    }

    return (name: rawName, sha256: hash, relinked: false);
  }

  factory ComfyUILoraFingerprintIndex.fromJson(Map<String, dynamic> json) {
    final raw = json['fingerprints'];
    if (raw is! Map) return ComfyUILoraFingerprintIndex();
    final map = <String, ComfyUILoraFingerprintRecord>{};
    for (final entry in raw.entries) {
      if (entry.key is! String || entry.value is! Map) continue;
      final hash = normalizeComfyUILoraSha256(entry.key);
      if (hash == null) continue;
      map[hash] = ComfyUILoraFingerprintRecord.fromJson(
        hash,
        (entry.value as Map).cast<String, dynamic>(),
      );
    }
    return ComfyUILoraFingerprintIndex(map);
  }

  Map<String, Object> toJson() => {
    'fingerprints': {
      for (final entry in _records.entries) entry.key: entry.value.toJson(),
    },
  };
}
