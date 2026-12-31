import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../utils/gallery_path_utils.dart';
import 'comfyui_generation_record.dart';
import 'comfyui_lora_fingerprint.dart';
import 'comfyui_text_to_image.dart';
import 'comfyui_workflow_import.dart';
import 'comfyui_workflow_loras.dart';

typedef ComfyUIResolution = ({int width, int height});

enum ComfyUIModelFamily {
  anima('Anima'),
  moss('Moss'),
  krea('Krea'),
  other(''),
  unknown('');

  const ComfyUIModelFamily(this.label);
  final String label;

  static ComfyUIModelFamily of(String model) {
    final name = model.trim().toLowerCase();
    if (name.isEmpty || name == 'unknown' || name == 'none') return unknown;
    final file = name.split(RegExp(r'[/\\]')).last;
    final parts = file.split(RegExp(r'[^a-z0-9]+'));
    if (parts.contains('anima') || file.startsWith('animapencil')) return anima;
    if (parts.contains('moss') || file.startsWith('mossimage')) return moss;
    if (parts.contains('krea') || file.startsWith('krea')) return krea;
    return other;
  }
}

String comfyUIFileKey(String path) =>
    galleryFilePathKey(p.normalize(normalizeGalleryFilePath(path)));

bool comfyUIFolderContains(String folder, String? path) =>
    path != null &&
    comfyUIFileKey(folder) != comfyUIFileKey(path) &&
    galleryPathIsWithin(
      p.normalize(normalizeGalleryFilePath(folder)),
      p.normalize(normalizeGalleryFilePath(path)),
    );

DateTime comfyUIWorkDay(DateTime date) {
  final local = date.toLocal();
  return DateTime(local.year, local.month, local.day);
}

String comfyUIWorkDayKey(DateTime date) =>
    '${date.year}-${date.month}-${date.day}';

class ComfyUIWorkFile {
  const ComfyUIWorkFile(
    this.identity,
    this.bytes,
    this.resolution, {
    this.modifiedAt,
  });

  final String identity;
  final int bytes;
  final ComfyUIResolution? resolution;
  final DateTime? modifiedAt;

  static Future<ComfyUIWorkFile?> read(String path) async {
    final file = File(path);
    try {
      final info = await file.stat();
      if (info.type != FileSystemEntityType.file) return null;
      final identity = comfyUIFileKey(await file.resolveSymbolicLinks());
      final handle = await file.open();
      try {
        final header = await handle.read(24);
        ComfyUIResolution? resolution;
        if (header.length == 24) {
          final data = ByteData.sublistView(header);
          if (data.getUint32(0) == 0x89504e47 &&
              data.getUint32(4) == 0x0d0a1a0a &&
              data.getUint32(8) == 13 &&
              data.getUint32(12) == 0x49484452) {
            final width = data.getUint32(16), height = data.getUint32(20);
            if (width > 0 && height > 0) {
              resolution = (width: width, height: height);
            }
          }
        }
        return ComfyUIWorkFile(
          identity,
          info.size,
          resolution,
          modifiedAt: info.modified,
        );
      } finally {
        await handle.close();
      }
    } on FileSystemException {
      return null;
    }
  }
}

class ComfyUIWorks {
  ComfyUIWorks(
    Iterable<ComfyUIGenerationRecord> records, [
    this.files = const {},
    this.filesInspected = false,
  ]) {
    final byId = <String, ComfyUIGenerationRecord>{};
    for (final record in records) {
      if (record.status == ComfyUIGenerationStatus.completed) {
        byId.putIfAbsent(record.taskId, () => record);
      }
    }
    final nativeFiles = {
      for (final record in byId.values)
        if (record.source != ComfyUIGenerationSource.external &&
            record.outputPath != null)
          files[record.taskId]?.identity ?? comfyUIFileKey(record.outputPath!),
    };
    final works = [
      for (final record in byId.values)
        if (record.source != ComfyUIGenerationSource.external ||
            !nativeFiles.contains(
              files[record.taskId]?.identity ??
                  (record.outputPath == null
                      ? null
                      : comfyUIFileKey(record.outputPath!)),
            ))
          ComfyUIWork(record, files[record.taskId]),
    ];
    items = List.unmodifiable(works);
  }

  late final List<ComfyUIWork> items;
  final Map<String, ComfyUIWorkFile> files;
  final bool filesInspected;

  Future<ComfyUIWorks> inspectFiles() async {
    final found = <String, ComfyUIWorkFile>{};
    final reads = <String, Future<ComfyUIWorkFile?>>{};
    var index = 0;
    Future<void> scan() async {
      while (index < items.length) {
        final item = items[index++];
        final path = item.record.outputPath;
        if (path == null || path.isEmpty) continue;
        if (item.isExternal && item.file != null) {
          found[item.id] = item.file!;
          continue;
        }
        final file = await reads.putIfAbsent(
          path,
          () => ComfyUIWorkFile.read(path),
        );
        if (file != null) found[item.id] = file;
      }
    }

    await Future.wait(List.generate(8, (_) => scan()));
    return ComfyUIWorks(
      items.map((item) => item.record),
      Map.unmodifiable(found),
      true,
    );
  }

  Iterable<ComfyUIWork> matching(
    ComfyUIWorkFilter filter,
    Set<String> favorites, {
    ComfyUILoraFingerprintIndex? loraFingerprints,
  }) {
    final words = filter.query
        .toLowerCase()
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    return items.where((work) {
      final record = work.record;
      return (filter.task == null || filter.task == work.id) &&
          (!filter.favorites || favorites.contains(work.id)) &&
          (filter.model == null || filter.model == work.model) &&
          (filter.family == null || filter.family == work.family) &&
          (filter.folder == null ||
              comfyUIFolderContains(filter.folder!, record.outputPath)) &&
          (filter.ids == null || filter.ids!.contains(work.id)) &&
          (filter.template == null || filter.template == work.template) &&
          (filter.lora == null || work.loras.contains(filter.lora)) &&
          (filter.loraComboLoras == null ||
              comfyUIWorkMatchesLoraCombo(
                work,
                filter.loraComboLoras!,
                exactMatch: filter.loraComboExactMatch,
                fingerprints: loraFingerprints,
              )) &&
          ((filter.promptBlockId == null && filter.promptBlockText == null) ||
              comfyUIWorkMatchesPromptBlock(
                work,
                blockId: filter.promptBlockId,
                blockText: filter.promptBlockText ?? '',
                isNegative: filter.promptBlockIsNegative,
              )) &&
          (filter.source == null || filter.source == record.source) &&
          (filter.start == null || !work.day.isBefore(filter.start!)) &&
          (filter.end == null || work.day.isBefore(filter.end!)) &&
          (filter.resolution == null || work.resolution == filter.resolution) &&
          (words.isEmpty || words.every(work.searchable.contains));
    });
  }
}

class ComfyUIWorkFilter {
  const ComfyUIWorkFilter({
    this.task,
    this.model,
    this.family,
    this.folder,
    this.ids,
    this.template,
    this.lora,
    this.loraComboId,
    this.loraComboName,
    this.loraComboLoras,
    this.loraComboExactMatch = true,
    this.promptBlockId,
    this.promptBlockName,
    this.promptBlockText,
    this.promptBlockIsNegative = false,
    this.source,
    this.start,
    this.end,
    this.resolution,
    this.favorites = false,
    this.query = '',
  });

  final String? task, model, template, lora, folder;
  final String? loraComboId, loraComboName;
  final List<ComfyUILora>? loraComboLoras;
  final bool loraComboExactMatch;
  final String? promptBlockId, promptBlockName, promptBlockText;
  final bool promptBlockIsNegative;
  final ComfyUIModelFamily? family;
  final Set<String>? ids;
  final ComfyUIGenerationSource? source;
  final DateTime? start, end;
  final ComfyUIResolution? resolution;
  final bool favorites;
  final String query;

  ComfyUIWorkFilter copyWith({
    bool? loraComboExactMatch,
  }) => ComfyUIWorkFilter(
    task: task,
    model: model,
    family: family,
    folder: folder,
    ids: ids,
    template: template,
    lora: lora,
    loraComboId: loraComboId,
    loraComboName: loraComboName,
    loraComboLoras: loraComboLoras,
    loraComboExactMatch: loraComboExactMatch ?? this.loraComboExactMatch,
    promptBlockId: promptBlockId,
    promptBlockName: promptBlockName,
    promptBlockText: promptBlockText,
    promptBlockIsNegative: promptBlockIsNegative,
    source: source,
    start: start,
    end: end,
    resolution: resolution,
    favorites: favorites,
    query: query,
  );
}

String _normalizePromptFragment(String raw) {
  var value = raw.toLowerCase();
  // Strip A1111/Comfy weight syntax `(phrase:1.2)` -> `phrase` and brackets.
  value = value.replaceAllMapped(
    RegExp(r'\(([^()]+?):[-+]?\d+(?:\.\d+)?\)'),
    (m) => m.group(1) ?? '',
  );
  value = value.replaceAll(RegExp(r'[()\[\]{}]'), ' ');
  value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  return value;
}

List<String> _splitPromptUnits(String raw) => [
  for (final part in raw.split(RegExp(r'[,，;\r\n]+')))
    if (_normalizePromptFragment(part) case final clean when clean.isNotEmpty)
      clean,
];

/// Matches works generated with a specific prompt block using tracked block IDs
/// first, then polarity-isolated normalized phrase units so weights or trailing
/// commas do not break historical image matching.
bool comfyUIWorkMatchesPromptBlock(
  ComfyUIWork work, {
  String? blockId,
  required String blockText,
  required bool isNegative,
}) {
  final params = work.record.parameters;
  if (blockId != null &&
      blockId.isNotEmpty &&
      params.usedBlockIds.contains(blockId)) {
    return true;
  }
  final cleanBlock = _normalizePromptFragment(blockText);
  if (cleanBlock.isEmpty) return false;

  final haystack = isNegative
      ? _normalizePromptFragment(params.negative)
      : _normalizePromptFragment(
          [
            params.effectivePositive,
            for (final role in params.roles) role.text,
          ].where((part) => part.trim().isNotEmpty).join(', '),
        );
  if (haystack.isEmpty) return false;
  if (haystack.contains(cleanBlock)) return true;

  final units = _splitPromptUnits(blockText);
  if (units.isEmpty) return false;
  return units.every(haystack.contains);
}

/// Matches works whose active LoRA set aligns with [comboLoras]' active LoRAs
/// regardless of strength weights, optionally mapping renamed LoRAs via SHA256.
bool comfyUIWorkMatchesLoraCombo(
  ComfyUIWork work,
  List<ComfyUILora> comboLoras, {
  bool exactMatch = true,
  ComfyUILoraFingerprintIndex? fingerprints,
}) {
  String keyFor(ComfyUILora lora) =>
      fingerprints?.canonicalKey(lora.name, sha256: lora.sha256) ??
      'id:${comfyUIWorkflowLoraIdentity(lora.name)}';

  final comboKeys = <String>{
    for (final lora in comboLoras)
      if (lora.active && lora.name.trim().isNotEmpty) keyFor(lora),
  };
  if (comboKeys.isEmpty) return false;

  final workKeys = <String>{
    for (final lora in work.detailedLoras)
      if (lora.active && lora.name.trim().isNotEmpty) keyFor(lora),
  };
  if (workKeys.isEmpty) return false;

  if (exactMatch) {
    return workKeys.length == comboKeys.length &&
        workKeys.containsAll(comboKeys);
  }
  return workKeys.containsAll(comboKeys);
}

class ComfyUIWorkStatistics {
  ComfyUIWorkStatistics(
    ComfyUIWorks works,
    Set<String> favoriteIds,
    DateTime now,
  ) : today = comfyUIWorkDay(now),
      total = works.items.length {
    final identities = <String>{};
    for (final work in works.items) {
      final params = work.record.parameters;
      if (favoriteIds.contains(work.id)) favorites++;
      if (work.file case final file?) {
        if (identities.add(file.identity)) bytes += file.bytes;
      } else {
        missingFiles++;
      }
      _count(days, work.day);
      _count(models, work.model);
      _count(dailyModels.putIfAbsent(work.day, () => {}), work.model);
      _count(sources, work.record.source);
      if (work.resolution case final size?) _count(resolutions, size);
      if (work.hasParameter('steps') && params.steps > 0) {
        _count(steps, params.steps);
      }
      if (work.hasParameter('cfg') && params.cfg.isFinite) {
        _count(cfg, params.cfg);
      }
      if (work.hasParameter('sampler') && params.sampler.isNotEmpty) {
        _count(samplers, params.sampler);
      }
      if (work.hasParameter('scheduler') && params.scheduler.isNotEmpty) {
        _count(schedulers, params.scheduler);
      }
    }
    var cursor = days.containsKey(today) ? today : adjacentDay(today, -1);
    while (days.containsKey(cursor)) {
      streak++;
      cursor = adjacentDay(cursor, -1);
    }
  }

  final DateTime today;
  final int total;
  int favorites = 0, bytes = 0, missingFiles = 0, streak = 0;
  final days = <DateTime, int>{};
  final dailyModels = <DateTime, Map<String, int>>{};
  final sources = <ComfyUIGenerationSource, int>{};
  final models = <String, int>{};
  final resolutions = <ComfyUIResolution, int>{};
  final steps = <int, int>{};
  final cfg = <double, int>{};
  final samplers = <String, int>{}, schedulers = <String, int>{};

  static DateTime adjacentDay(DateTime day, int days) =>
      DateTime(day.year, day.month, day.day + days);

  static void _count<T>(Map<T, int> counts, T key) =>
      counts.update(key, (value) => value + 1, ifAbsent: () => 1);
}

class ComfyUIWork {
  ComfyUIWork(this.record, this.file)
    : day = comfyUIWorkDay(
        record.completedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
      );

  final ComfyUIGenerationRecord record;
  final ComfyUIWorkFile? file;
  final DateTime day;
  String get id => record.taskId;
  bool get isExternal => record.source == ComfyUIGenerationSource.external;
  String get template => '${record.templateId}@${record.templateVersion}';
  String get dayKey => comfyUIWorkDayKey(day);
  DateTime? get localTime => record.completedAt?.toLocal();

  // Missing files still have their archived dimensions for browsing.
  ComfyUIResolution? get resolution {
    final params = record.parameters;
    return file?.resolution ??
        (params.width > 0 && params.height > 0
            ? (width: params.width, height: params.height)
            : null);
  }

  bool hasParameter(String id) =>
      !record.missingParameters.contains(id) &&
      (record.parameters.importedWorkflow?.parameterSlots.any(
            (slot) => slot.id == id,
          ) ??
          true);

  late final List<ComfyUILora> detailedLoras = List.unmodifiable(_loraEntries());
  late final Set<String> loras = Set.unmodifiable(
    detailedLoras.map((lora) => lora.name),
  );
  late final String _savedModel = _modelName();
  String get model => family == ComfyUIModelFamily.unknown ? '' : _savedModel;
  late final ComfyUIModelFamily family = ComfyUIModelFamily.of(_savedModel);
  late final String searchable = [
    record.parameters.effectivePositive,
    record.parameters.negative,
    ...record.parameters.roles.map((role) => role.text),
    record.parameters.sampler,
    model,
    family.label,
    if (isExternal && record.outputPath != null) p.basename(record.outputPath!),
    ...loras,
  ].join('\n').toLowerCase();

  late final Map<String, dynamic> branch = _outputBranch();

  Map<String, dynamic> _outputBranch() {
    final template = record.parameters.importedWorkflow;
    if (template == null || template.outputSlots.length != 1) return const {};
    try {
      Map<String, dynamic>? built;
      try {
        built = ComfyUITextToImage.build(record.parameters);
      } on FormatException {
        built = null;
      }
      final graph =
          built ??
          (jsonDecode(jsonEncode(template.workflowJson)) as Map)
              .cast<String, dynamic>();
      verifyComfyUIGraph(graph);
      final branch = comfyUIOutputBranch(
        graph,
        template.outputSlots.single.nodeId,
        activeSwitchesOnly: true,
      );
      if (built == null) {
        applyComfyUIWorkflowLoraEdits(
          template,
          branch,
          record.parameters.workflowLoraEdits,
        );
      }
      return branch;
    } on FormatException {
      return const {};
    } on TypeError {
      return const {};
    }
  }

  String _modelName() {
    final params = record.parameters;
    final diffusion = params.anima?.diffusionModel.trim() ?? '';
    final checkpoint = params.checkpoint?.trim() ?? '';
    if (params.importedWorkflow == null) {
      return diffusion.isEmpty ? checkpoint : diffusion;
    }
    final sets = <String, Set<String>>{'unet_name': {}, 'ckpt_name': {}};
    for (final node in branch.values.whereType<Map>()) {
      final inputs = node['inputs'];
      if (inputs is! Map) continue;
      for (final key in sets.keys) {
        if (inputs[key] case final String name
            when name.trim().isNotEmpty && name != 'None') {
          sets[key]!.add(name);
        }
      }
    }
    for (final (slot, field, selected) in [
      ('diffusion_model', 'unet_name', diffusion),
      ('checkpoint', 'ckpt_name', checkpoint),
    ]) {
      if (selected.isNotEmpty && hasParameter(slot)) return selected;
      final names = sets[field]!;
      if (names.length == 1) return names.single;
    }
    return '';
  }

  List<ComfyUILora> _loraEntries() {
    final entries = <ComfyUILora>[];
    final seen = <String>{};
    void addEntry(ComfyUILora lora) {
      if (!lora.active) return;
      final id = comfyUIWorkflowLoraIdentity(lora.name);
      if (id.isEmpty || !seen.add(id)) return;
      entries.add(lora);
    }

    for (final lora in record.parameters.loras) {
      addEntry(lora);
    }
    try {
      for (final node in branch.values.cast<Map>()) {
        for (final lora in extractComfyUINodeLoras(node)) {
          addEntry(lora);
        }
      }
    } on FormatException {
      // Old or malformed graph metadata still has its ordinary gallery entry.
    } on TypeError {
      return entries;
    }
    return entries;
  }
}
