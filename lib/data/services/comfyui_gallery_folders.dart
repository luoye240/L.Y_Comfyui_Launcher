import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/comfyui/comfyui_generation_record.dart';
import '../../core/comfyui/comfyui_files.dart';
import '../../core/comfyui/comfyui_text_to_image.dart';
import '../../core/comfyui/comfyui_workflow_import.dart';
import '../../core/comfyui/comfyui_workflow_loras.dart';
import '../../core/comfyui/comfyui_works.dart';
import '../../core/utils/nai_resolution_adapter.dart';
import '../../core/utils/gallery_path_utils.dart';
import '../models/gallery/nai_image_metadata.dart';
import 'metadata/unified_metadata_parser.dart';

class ComfyUIGalleryFolders {
  const ComfyUIGalleryFolders({
    this.roots = const [],
    this.collections = const {},
  });

  final List<String> roots;
  final Map<String, Set<String>> collections;

  factory ComfyUIGalleryFolders.fromJson(Map<String, dynamic>? json) {
    final roots = json?['roots'];
    final collections = json?['collections'];
    return ComfyUIGalleryFolders(
      roots: roots is List
          ? roots.whereType<String>().where(p.isAbsolute).toList()
          : const [],
      collections: {
        if (collections is Map<String, dynamic>)
          for (final entry in collections.entries)
            if (entry.value is List)
              entry.key: (entry.value as List).whereType<String>().toSet(),
      },
    );
  }

  Map<String, Object> toJson() => {
    'roots': roots,
    'collections': {
      for (final entry in collections.entries) entry.key: entry.value.toList(),
    },
  };
}

class ComfyUIFolderImage {
  const ComfyUIFolderImage(this.record, this.file);

  final ComfyUIGenerationRecord record;
  final ComfyUIWorkFile file;
}

Future<Map<String, ComfyUIFolderImage>> readComfyUIFolderIndex(String path) =>
    Isolate.run(() async {
      try {
        final file = File(path);
        if (!await file.exists()) return <String, ComfyUIFolderImage>{};
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map ||
            decoded['version'] != 1 ||
            decoded['images'] is! List) {
          return <String, ComfyUIFolderImage>{};
        }
        final items = <String, ComfyUIFolderImage>{};
        for (final item in (decoded['images'] as List).whereType<Map>()) {
          final record = ComfyUIGenerationRecord.fromJson(
            (item['record'] as Map).cast<String, dynamic>(),
          );
          final original = record.outputPath;
          if (original == null ||
              !p.isAbsolute(original) ||
              record.source != ComfyUIGenerationSource.external) {
            continue;
          }
          final key = comfyUIFileKey(original);
          final width = item['width'], height = item['height'];
          items[key] = ComfyUIFolderImage(
            record,
            ComfyUIWorkFile(
              key,
              item['bytes'] as int,
              width is int && height is int
                  ? (width: width, height: height)
                  : null,
              modifiedAt: DateTime.fromMicrosecondsSinceEpoch(
                item['modified'] as int,
              ),
            ),
          );
        }
        return items;
      } on FormatException {
        return <String, ComfyUIFolderImage>{};
      } on TypeError {
        return <String, ComfyUIFolderImage>{};
      } on FileSystemException {
        return <String, ComfyUIFolderImage>{};
      }
    });

Future<void> writeComfyUIFolderIndex(
  String path,
  Map<String, ComfyUIFolderImage> images,
) => Isolate.run(
  () => writeComfyUIFile(
    File(path),
    utf8.encode(
      jsonEncode({
        'version': 1,
        'images': [
          for (final image in images.values)
            if (image.file.modifiedAt case final modified?)
              {
                'record': image.record.toJson(),
                'bytes': image.file.bytes,
                'modified': modified.microsecondsSinceEpoch,
                'width': image.file.resolution?.width,
                'height': image.file.resolution?.height,
              },
        ],
      }),
    ),
  ),
);

Future<({Map<String, ComfyUIFolderImage> images, int inaccessible})>
scanComfyUIGalleryFolders(
  List<String> roots,
  Map<String, ComfyUIFolderImage> previous, {
  void Function(Map<String, ComfyUIFolderImage>)? onBatch,
}) async {
  final updates = onBatch == null ? null : ReceivePort();
  updates?.listen(
    (batch) => onBatch!(batch as Map<String, ComfyUIFolderImage>),
  );
  try {
    return await _runScan(roots, previous, updates?.sendPort);
  } finally {
    updates?.close();
  }
}

Future<({Map<String, ComfyUIFolderImage> images, int inaccessible})> _runScan(
  List<String> roots,
  Map<String, ComfyUIFolderImage> previous,
  SendPort? progress,
) => Isolate.run(() => _scan(roots, previous, progress));

Future<({Map<String, ComfyUIFolderImage> images, int inaccessible})> _scan(
  List<String> roots,
  Map<String, ComfyUIFolderImage> previous,
  SendPort? progress,
) async {
  final result = <String, ComfyUIFolderImage>{};
  final batch = <String, ComfyUIFolderImage>{};
  final visited = <String>{};
  var inaccessible = 0;
  var sentFirst = false;
  const types = {'.gif', '.bmp', '.tif', '.tiff', '.avif', '.ico'};
  void add(String key, ComfyUIFolderImage image) {
    result[key] = image;
    if (progress == null) return;
    batch[key] = image;
    if (!sentFirst || batch.length >= 120) {
      sentFirst = true;
      progress.send(Map<String, ComfyUIFolderImage>.of(batch));
      batch.clear();
    }
  }

  for (final root in galleryDistinctRoots(roots)) {
    final dirs = [Directory(root)];
    while (dirs.isNotEmpty) {
      final dir = dirs.removeLast();
      if (p.split(dir.path).any((part) => part.toLowerCase() == '.thumbs')) {
        continue;
      }
      if (!visited.add(comfyUIFileKey(dir.path))) continue;
      List<FileSystemEntity> entries;
      try {
        entries = await dir.list(followLinks: false).toList();
      } on FileSystemException {
        inaccessible++;
        continue;
      }
      for (final item in entries) {
        if (item is Directory) {
          dirs.add(item);
        } else if (item is File &&
            (isGalleryIndexableImage(item.path) ||
                (types.contains(p.extension(item.path).toLowerCase()) &&
                    !p
                        .basename(item.path)
                        .toLowerCase()
                        .contains('.thumb.')))) {
          try {
            final stat = await item.stat();
            if (stat.type != FileSystemEntityType.file) continue;
            final key = comfyUIFileKey(item.path);
            if (result.containsKey(key)) continue;
            final old = previous[key];
            if (old != null &&
                old.file.bytes == stat.size &&
                old.file.modifiedAt?.isAtSameMomentAs(stat.modified) == true) {
              result[key] = old;
              continue;
            }
            final canonical = await item.resolveSymbolicLinks();
            final canonicalKey = comfyUIFileKey(canonical);
            if (result.containsKey(canonicalKey)) continue;
            add(
              canonicalKey,
              await _readImage(File(canonical), canonicalKey, stat),
            );
          } on FileSystemException {
            inaccessible++;
          }
        }
      }
    }
  }
  return (images: result, inaccessible: inaccessible);
}

final _outputFolderDay = RegExp(r'^(\d{4}|\d{2})([-_])(\d{1,2})\2(\d{1,2})$');

DateTime _workDate(String path, DateTime modified) {
  for (final folder in p.split(p.dirname(path)).reversed) {
    final match = _outputFolderDay.firstMatch(folder);
    if (match == null) continue;
    var year = int.parse(match[1]!);
    if (match[1]!.length == 2) year += 2000;
    final month = int.parse(match[3]!), day = int.parse(match[4]!);
    final parsed = DateTime(year, month, day);
    if (parsed.year == year && parsed.month == month && parsed.day == day) {
      return comfyUIWorkDay(modified) == parsed ? modified : parsed;
    }
  }
  return modified;
}

Future<ComfyUIFolderImage> _readImage(
  File file,
  String key,
  FileStat stat,
) async {
  const limit = 8 * 1024 * 1024;
  final handle = await file.open();
  final bytes = await (() async {
    try {
      return await handle.read(stat.size.clamp(0, limit));
    } finally {
      await handle.close();
    }
  })();
  final dimensions = NaiResolutionAdapter.readImageSize(bytes);
  Map<String, String> text = const {};
  try {
    text = UnifiedMetadataParser.extractComfyUIWorkflowText(
      bytes,
      maxTextBytes: 1920 * 1024,
      allowPartial: true,
    );
  } catch (_) {
    // Unreadable embedded metadata does not invalidate the image.
  }
  final graphText = text['prompt'];
  NaiImageMetadata? parsed;
  if (graphText != null) {
    parsed = ComfyUiParser().parse(text, stripLoraTags: false);
  } else if (p
      .extension(file.path)
      .toLowerCase()
      .contains(RegExp(r'png|jpe?g|webp'))) {
    // The shared parser also recognizes WebUI and NovelAI image metadata.
    parsed = UnifiedMetadataParser.parseFromImageBytes(bytes).metadata;
  }
  final graph = graphText == null
      ? null
      : _metadataFromGraph(graphText, p.basename(file.path));
  final model = graph?.model ?? parsed?.model;
  final seed = graphText == null ? parsed?.seed : graph?.seed;
  final sampler = graphText == null ? parsed?.sampler : graph?.sampler;
  final scheduler = graphText == null
      ? parsed?.noiseSchedule
      : graph?.scheduler;
  final steps = graphText == null ? parsed?.steps : graph?.steps;
  final cfg = graphText == null ? parsed?.scale : graph?.cfg;
  final rawPositive = parsed?.prompt ?? graph?.positive;
  final extractedPositive = rawPositive == null
      ? null
      : extractComfyUIPromptLoras(rawPositive);
  final positive = extractedPositive?.cleanedPrompt;
  final rawNegative = parsed?.negativePrompt;
  final negative = rawNegative == null
      ? null
      : extractComfyUIPromptLoras(rawNegative).cleanedPrompt;
  final loras = mergeComfyUILoras(
    graph?.loras ?? const [],
    extractedPositive?.loras ?? const [],
  );
  final width = dimensions?.$1 ?? parsed?.width;
  final height = dimensions?.$2 ?? parsed?.height;
  final id = const Uuid().v5(Namespace.url.value, 'comfyui-gallery:$key');
  final record = ComfyUIGenerationRecord(
    taskId: id,
    clientId: '',
    serverUrl: '',
    source: ComfyUIGenerationSource.external,
    status: ComfyUIGenerationStatus.completed,
    capabilities: const ComfyUIGenerationCapabilities(),
    templateId: '',
    templateVersion: '',
    completedAt: _workDate(file.path, stat.modified),
    outputPath: file.path,
    detail: graphText != null ? 'ComfyUI' : parsed?.software ?? parsed?.source,
    missingParameters: {
      if (seed == null) 'seed',
      if (sampler == null) 'sampler',
      if (scheduler == null) 'scheduler',
      if (steps == null) 'steps',
      if (cfg == null) 'cfg',
      if (positive == null) 'positive',
      if (negative == null) 'negative',
      if (width == null) 'width',
      if (height == null) 'height',
    },
    parameters: ComfyUITextToImageParameters(
      checkpoint: model,
      positive: positive ?? '',
      negative: negative ?? '',
      seed: seed ?? 0,
      width: width ?? 0,
      height: height ?? 0,
      steps: steps ?? 0,
      cfg: cfg ?? 0,
      sampler: sampler ?? '',
      scheduler: scheduler ?? '',
      loras: loras,
    ),
  );
  return ComfyUIFolderImage(
    record,
    ComfyUIWorkFile(
      key,
      stat.size,
      width != null && height != null && width > 0 && height > 0
          ? (width: width, height: height)
          : null,
      modifiedAt: stat.modified,
    ),
  );
}

typedef _GraphImageMetadata = ({
  String? model,
  String? sampler,
  String? scheduler,
  String? positive,
  int? seed,
  int? steps,
  double? cfg,
  List<ComfyUILora> loras,
});

_GraphImageMetadata? _metadataFromGraph(String source, String filename) {
  try {
    final raw = jsonDecode(source);
    if (raw is! Map<String, dynamic> || raw.length > 6000) return null;
    final graph = raw;
    final outputs = <String>[], matching = <String>[];
    for (final entry in graph.entries) {
      final node = entry.value;
      if (node is! Map ||
          (node['class_type'] is! String) ||
          node['inputs'] is! Map) {
        continue;
      }
      final type = node['class_type'] as String;
      if (type == 'SaveImage' ||
          type == 'PreviewImage' ||
          type.startsWith('SaveImage')) {
        outputs.add(entry.key);
        final prefix = (node['inputs'] as Map)['filename_prefix'];
        if (prefix is String &&
            prefix.isNotEmpty &&
            filename.toLowerCase().startsWith(
              p.basename(prefix).toLowerCase(),
            )) {
          matching.add(entry.key);
        }
      }
    }
    final output = matching.length == 1
        ? matching.single
        : outputs.length == 1
        ? outputs.single
        : null;
    final nodes =
        (output == null
                ? graph
                : comfyUIOutputBranch(graph, output, activeSwitchesOnly: true))
            .values
            .whereType<Map>()
            .toList();
    final samplerNodes = nodes
        .where((node) {
          final inputs = node['inputs'];
          return inputs is Map &&
              (inputs.containsKey('sampler_name') ||
                  inputs.containsKey('noise_seed') ||
                  (node['class_type'] as String? ?? '').contains('Sampler'));
        })
        .map((node) => node['inputs'] as Map)
        .toList();
    T? unique<T>(Iterable<T> candidates) {
      final values = candidates.toSet();
      return values.length == 1 ? values.single : null;
    }

    Iterable<String> fileModels(String field) sync* {
      for (final node in nodes) {
        final inputs = node['inputs'];
        if (inputs is! Map || inputs[field] is! String) continue;
        final name = inputs[field] as String;
        if (name.isNotEmpty && name != 'None') yield name;
      }
    }

    final model =
        unique(fileModels('unet_name')) ??
        unique(fileModels('ckpt_name')) ??
        unique(fileModels('diffusion_model')) ??
        unique(
          fileModels('model_name').where(
            (model) => const {
              ComfyUIModelFamily.anima,
              ComfyUIModelFamily.moss,
              ComfyUIModelFamily.krea,
            }.contains(ComfyUIModelFamily.of(model)),
          ),
        );
    final loras = <String, ComfyUILora>{};
    for (final node in nodes) {
      for (final lora in extractComfyUINodeLoras(node)) {
        loras[comfyUIWorkflowLoraIdentity(lora.name)] = lora;
      }
    }
    final positive = unique(
      nodes
          .where(
            (node) =>
                node['class_type'] == 'CLIPTextEncode' &&
                (node['_meta'] is Map &&
                    ('${(node['_meta'] as Map)['title']}')
                        .toLowerCase()
                        .contains('positive')),
          )
          .map((node) => (node['inputs'] as Map?)?['text'])
          .whereType<String>(),
    );
    return (
      model: model,
      positive: positive,
      seed: unique(
        samplerNodes
            .map((node) => node['seed'] ?? node['noise_seed'])
            .whereType<int>(),
      ),
      sampler: unique(
        samplerNodes.map((node) => node['sampler_name']).whereType<String>(),
      ),
      scheduler: unique(
        samplerNodes.map((node) => node['scheduler']).whereType<String>(),
      ),
      steps: unique(samplerNodes.map((node) => node['steps']).whereType<int>()),
      cfg: unique(
        samplerNodes
            .map((node) => node['cfg'])
            .whereType<num>()
            .map((value) => value.toDouble()),
      ),
      loras: loras.values.toList(),
    );
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}
