import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/core/comfyui/comfyui_workflow_loras.dart';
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

  test(
    'ComfyUIWork omits removed and disabled workflow template LoRAs from work.loras',
    () {
      final graph = <String, dynamic>{
        'base': {'class_type': 'CheckpointLoaderSimple', 'inputs': {}},
        '943': {
          'class_type': 'Lora Loader (LoraManager)',
          'inputs': {
            'model': ['base', 0],
            'text': '<lora:tpl_a:0.60> <lora:tpl_b:0.50> <lora:tpl_c:0.40>',
            'loras': {
              '__value__': [
                {'name': 'tpl_a', 'strength': 0.6, 'active': true},
                {'name': 'tpl_b', 'strength': 0.5, 'active': true},
                {'name': 'tpl_c', 'strength': 0.4, 'active': true},
              ],
            },
          },
        },
        'out': {
          'class_type': 'PreviewImage',
          'inputs': {
            'images': ['943', 0],
          },
        },
      };
      final template = WorkflowTemplate(
        id: 'moss-work',
        version: '1',
        name: 'MOSS',
        description: '',
        workflowJson: graph,
        slots: const [
          WorkflowSlot(
            id: 'image',
            direction: SlotDirection.output,
            dataType: SlotDataType.image,
            nodeId: 'out',
            label: 'Output',
          ),
        ],
      );
      final entries = comfyUIWorkflowLoraGroups(graph).single.entries;
      final work = ComfyUIWork(
        ComfyUIGenerationRecord(
          taskId: 'task-lora-filter',
          serverUrl: 'http://127.0.0.1:8188',
          clientId: 'fixture',
          templateId: template.id,
          templateVersion: template.version,
          source: ComfyUIGenerationSource.manual,
          parameters: ComfyUITextToImageParameters(
            importedWorkflow: template,
            positive: 'p',
            seed: 1,
            workflowLoraEdits: [
              ComfyUIWorkflowLoraEdit(
                templateId: template.id,
                version: template.version,
                key: entries[0].key,
                removed: true,
              ),
              ComfyUIWorkflowLoraEdit(
                templateId: template.id,
                version: template.version,
                key: entries[1].key,
                active: false,
              ),
            ],
            loras: const [
              ComfyUILora(
                name: r'MOSS Image\kept_user.safetensors',
                workflowNode: '943',
                modelStrength: 0.8,
                active: true,
              ),
            ],
          ),
          capabilities: const ComfyUIGenerationCapabilities(),
          status: ComfyUIGenerationStatus.completed,
          outputPath: 'output.png',
        ),
        null,
      );
      expect(work.loras, {r'MOSS Image\kept_user.safetensors', 'tpl_c'});
      expect(work.loras, isNot(contains('tpl_a')));
      expect(work.loras, isNot(contains('tpl_b')));
    },
  );
}
