import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/core/comfyui/comfyui_works.dart';

ComfyUIGenerationRecord _record(
  String id,
  DateTime time, {
  required String path,
  String? model = 'art.safetensors',
  ComfyUIGenerationSource source = ComfyUIGenerationSource.manual,
  ComfyUIGenerationStatus status = ComfyUIGenerationStatus.completed,
}) => ComfyUIGenerationRecord(
  taskId: id,
  serverUrl: 'http://127.0.0.1:8188',
  clientId: 'fixture',
  templateId: ComfyUITextToImage.template.id,
  templateVersion: ComfyUITextToImage.template.version,
  source: source,
  parameters: ComfyUITextToImageParameters(
    checkpoint: model,
    positive: 'Silver coast',
    seed: 90210,
    loras: [const ComfyUILora(name: 'studio/light.safetensors')],
  ),
  capabilities: const ComfyUIGenerationCapabilities(),
  status: status,
  outputPath: path,
  completedAt: time.toUtc(),
);

void main() {
  test(
    'shared library counts archived works and inspects distinct output files',
    () async {
      final temp = await Directory.systemTemp.createTemp('workbench-stats-');
      addTearDown(() => temp.delete(recursive: true));
      final png = image.encodePng(image.Image(width: 120, height: 80));
      final shared = await File('${temp.path}/shared.png').writeAsBytes(png);
      final yesterday = DateTime(2026, 11, 25);
      final today = DateTime(2026, 11, 26);
      final older = _record(
        'older',
        DateTime(2026, 11, 25, 23, 59),
        path: shared.path,
      );
      final newest = _record(
        'newest',
        today,
        path: shared.path,
        source: ComfyUIGenerationSource.agent,
      );
      final archivedJson = _record(
        'archived',
        today,
        model: null,
        path: '${temp.path}/missing.png',
      ).toJson();
      final values =
          Map<String, dynamic>.of(
              archivedJson['parameters'] as Map<String, Object?>,
            )
            ..remove('steps')
            ..remove('sampler')
            ..remove('scheduler')
            ..remove('cfg');
      final archived = ComfyUIGenerationRecord.fromJson({
        ...archivedJson,
        'parameters': values,
      });
      expect(archived.missingParameters, {
        'steps',
        'sampler',
        'scheduler',
        'cfg',
      });
      final archivedWrite = archived.toJson()['parameters'] as Map;
      expect(archivedWrite.containsKey('steps'), isFalse);
      final failed = _record(
        'failed',
        today,
        path: shared.path,
        status: ComfyUIGenerationStatus.failed,
      );
      final works = await ComfyUIWorks([
        newest,
        older,
        archived,
        newest,
        failed,
      ]).inspectFiles();
      final favorites = {'older', 'failed', 'outside'};
      final stats = ComfyUIWorkStatistics(
        works,
        favorites,
        DateTime(2026, 11, 27, 4),
      );

      expect(stats.total, 3);
      expect(stats.days, {yesterday: 1, today: 2});
      expect(stats.favorites, 1);
      expect(stats.streak, 2);
      expect(stats.sources, {
        ComfyUIGenerationSource.manual: 2,
        ComfyUIGenerationSource.agent: 1,
      });
      expect(stats.models, {'art.safetensors': 2, '': 1});
      expect(stats.bytes, png.length);
      expect(stats.missingFiles, 1);
      const real = (width: 120, height: 80);
      expect(stats.resolutions[real], 2);
      expect(stats.steps, {20: 2});
      expect(stats.cfg, {7.0: 2});
      expect(stats.samplers, {'euler': 2});
      expect(stats.schedulers, {'normal': 2});
      String ids(ComfyUIWorkFilter filter) =>
          works.matching(filter, favorites).map((work) => work.id).join(' ');
      expect(
        ids(const ComfyUIWorkFilter(query: 'ART.SAFETENSORS light')),
        'newest older',
      );
      expect(ids(const ComfyUIWorkFilter(model: '')), 'archived');
      expect(ids(const ComfyUIWorkFilter(resolution: real)), 'newest older');
      expect(
        ids(ComfyUIWorkFilter(start: today, end: DateTime(2026, 11, 27))),
        'newest archived',
      );
      expect(ids(ComfyUIWorkFilter(start: yesterday, end: today)), 'older');
      expect(ids(const ComfyUIWorkFilter(favorites: true)), 'older');
    },
  );

  test(
    'empty library has no statistics even if a favorite still refers to an old ID',
    () {
      final stats = ComfyUIWorkStatistics(ComfyUIWorks([]), {
        'old',
      }, DateTime(2026, 11, 26));
      expect(
        [stats.total, stats.favorites, stats.bytes, stats.streak],
        [0, 0, 0, 0],
      );
      expect(stats.models, isEmpty);
      expect(stats.days, isEmpty);
    },
  );
}
