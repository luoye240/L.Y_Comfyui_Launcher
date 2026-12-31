import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';

import 'package:nai_launcher/core/comfyui/style_preview.dart';

import '../../helpers/comfyui_fixture.dart';

void main() {
  late ComfyUITestFixture server;
  late Directory directory;
  late ComfyUIGenerationService service;

  ComfyUIGenerationService createService({Duration? trackingTimeout}) =>
      ComfyUIGenerationService(
        taskDirectory: directory,
        pollInterval: const Duration(milliseconds: 10),
        missingGrace: const Duration(milliseconds: 60),
        trackingTimeout: trackingTimeout ?? const Duration(seconds: 3),
        requestTimeout: const Duration(seconds: 2),
      );

  ComfyUIGenerationTask start({ComfyUITextToImageParameters? parameters}) =>
      service.start(
        serverUrl: server.url,
        parameters: parameters ?? _parameters(),
        source: ComfyUIGenerationSource.agent,
        presetId: 'landscape',
        presetVersion: '3',
      );

  setUp(() async {
    server = await ComfyUITestFixture.start();
    directory = await Directory.systemTemp.createTemp('comfyui-generation-');
    service = createService();
  });

  tearDown(() async {
    await service.stopTrackingAll();
    await server.close();
    await directory.delete(recursive: true);
  });

  test('style preview only receives newly downloaded API output', () async {
    var resolved = false;
    service = ComfyUIGenerationService(
      taskDirectory: directory,
      resolveLocalOutputPath: (_) {
        resolved = true;
        return null;
      },
    );
    server.onSubmit = (id, _) async => server.complete(id);
    final task = start();
    Future<String?>? preview;
    task.onFreshOutput = (bytes) {
      preview = stylePreview(bytes);
    };
    expect((await task.done).status, ComfyUIGenerationStatus.completed);
    expect(resolved, isFalse);
    expect(server.imageRequests, ['image.png']);
    expect(task.onFreshOutput, isNull);
    expect(image.decodeJpg(base64Decode((await preview)!))!.width, 64);
  });

  test('one native graph saves the declared image and receipt', () async {
    server.onSubmit = (id, _) async => server.complete(id);
    final task = start();
    final result = await task.done;

    expect(result.status, ComfyUIGenerationStatus.completed);
    final submitted = server.posts.single;
    expect(submitted['prompt_id'], result.promptId);
    final graph = submitted['prompt'] as Map;
    expect(graph.length, 7);
    expect(graph['4']['inputs']['batch_size'], 1);
    expect(graph['5']['inputs']['model'], ['1', 0]);
    expect(graph['5']['inputs']['seed'], 42);
    expect(graph['2']['inputs']['clip'], ['1', 1]);
    expect(server.imageRequests, ['image.png']);
    expect(result.output!.nodeId, '7');
    final output = image.decodePng(
      await File(result.outputPath!).readAsBytes(),
    );
    expect((output!.width, output.height), (64, 64));
    final saved = await service.store.read(task.id);
    expect(saved!.toJson(), result.toJson());
    expect(saved.templateVersion, '1.0.0');
    expect(saved.source, ComfyUIGenerationSource.agent);
    expect(saved.presetId, 'landscape');
    expect(saved.presetVersion, '3');
    expect(saved.serverUrl, server.url);
    final reloaded = createService();
    expect((await reloaded.resume(task.id).done).outputPath, result.outputPath);
    expect(server.posts.length, 1);
    expect(server.imageRequests.length, 1);
  });

  test(
    'close interrupts an unanswered history poll and preserves the queued ID',
    () async {
      final polled = Completer<void>();
      final release = Completer<void>();
      server.beforeHistory = () {
        if (!polled.isCompleted) polled.complete();
        return release.future;
      };
      final task = start();
      await polled.future.timeout(const Duration(seconds: 5));
      final id = server.posts.single['prompt_id'] as String;
      try {
        await service.stopTrackingAll().timeout(const Duration(seconds: 1));
        expect(
          (await task.done).status,
          ComfyUIGenerationStatus.stoppedTracking,
        );
        expect((await service.store.read(task.id))!.promptId, id);
        expect(server.pending, contains(id));
        expect(server.cancellations, isEmpty);
      } finally {
        release.complete();
      }
      server.beforeHistory = null;
      server.complete(id);
      expect(
        (await service.resume(task.id).done).status,
        ComfyUIGenerationStatus.completed,
      );
      expect(server.posts, hasLength(1));
    },
  );

  test('LoRA nodes preserve order and separate weights', () async {
    server.onSubmit = (id, _) async => server.complete(id);
    final loras = [
      const ComfyUILora(
        name: 'first.safetensors',
        modelStrength: 0.6,
        clipStrength: -0.2,
      ),
      const ComfyUILora(
        name: 'second.safetensors',
        modelStrength: 1.1,
        clipStrength: 0.4,
      ),
    ];
    final params = _parameters(loras: loras);
    final task = start(parameters: params);
    loras.clear();
    final result = await task.done;

    expect(result.status, ComfyUIGenerationStatus.completed);
    final graph = server.posts.single['prompt'] as Map;
    expect(graph['8']['inputs'], {
      'model': ['1', 0],
      'clip': ['1', 1],
      'lora_name': 'first.safetensors',
      'strength_model': 0.6,
      'strength_clip': -0.2,
    });
    expect(graph['9']['inputs'], {
      'model': ['8', 0],
      'clip': ['8', 1],
      'lora_name': 'second.safetensors',
      'strength_model': 1.1,
      'strength_clip': 0.4,
    });
    expect(graph['5']['inputs']['model'], ['9', 0]);
    expect(graph['2']['inputs']['clip'], ['9', 1]);
    expect(graph['3']['inputs']['clip'], ['9', 1]);
    expect(graph['6']['inputs']['vae'], ['1', 2]);
    expect(result.parameters.loras.map((lora) => lora.name), [
      'first.safetensors',
      'second.safetensors',
    ]);
    expect(server.imageRequests.length, 1);
  });

  for (final withLora in [false, true]) {
    test(
      'Anima split model with LoRA=$withLora uses the native loaders',
      () async {
        server.nodes.remove('CheckpointLoaderSimple');
        server.onSubmit = (id, _) async => server.complete(id);
        final task = start(
          parameters: _animaParameters(
            loras: withLora
                ? [
                    const ComfyUILora(
                      name: 'anima-base-1-masterpiece-v51.safetensors',
                      modelStrength: 0.7,
                      clipStrength: 0,
                    ),
                  ]
                : const [],
          ),
        );
        final result = await task.done;

        expect(result.status, ComfyUIGenerationStatus.completed);
        expect(result.templateId, 'anima-text-to-image');
        final graph = server.posts.single['prompt'] as Map;
        expect(graph['1'], {
          'class_type': 'UNETLoader',
          'inputs': {
            'unet_name': 'anima_baseV10.safetensors',
            'weight_dtype': 'default',
          },
        });
        expect(graph['8'], {
          'class_type': 'CLIPLoader',
          'inputs': {
            'clip_name': 'qwen_3_06b_base.safetensors',
            'type': 'stable_diffusion',
            'device': 'default',
          },
        });
        expect(graph['9'], {
          'class_type': 'VAELoader',
          'inputs': {'vae_name': 'qwen_image_vae.safetensors'},
        });
        expect(graph['6']['inputs']['vae'], ['9', 0]);
        expect(graph['2']['inputs']['clip'], withLora ? ['10', 1] : ['8', 0]);
        expect(graph['5']['inputs']['model'], withLora ? ['10', 0] : ['1', 0]);
        if (withLora) {
          expect(graph['10']['inputs'], {
            'model': ['1', 0],
            'clip': ['8', 0],
            'lora_name': 'anima-base-1-masterpiece-v51.safetensors',
            'strength_model': 0.7,
            'strength_clip': 0.0,
          });
        } else {
          expect(graph.containsKey('10'), isFalse);
        }
        expect(
          (await service.store.read(task.id))!.parameters.anima!.toJson(),
          _animaModels.toJson(),
        );
        expect(server.imageRequests, ['image.png']);
      },
    );
  }

  test('Anima reports any missing model component before submission', () async {
    for (final (node, label) in [
      ('UNETLoader', 'diffusion_model'),
      ('CLIPLoader', 'text_encoder'),
      ('VAELoader', 'vae'),
    ]) {
      final fields = server.nodes[node]!;
      final key = fields.keys.first;
      final previous = fields[key];
      fields[key] = [[]];
      final result = await start(parameters: _animaParameters()).done;
      expect(result.status, ComfyUIGenerationStatus.failed);
      expect(result.detail, startsWith('$label:'));
      fields[key] = previous;
    }
    expect(server.posts, isEmpty);
  });

  test(
    'validation names missing nodes, model choices and invalid fields',
    () async {
      Future<void> reject(
        ComfyUITextToImageParameters params,
        String field,
      ) async {
        final result = await start(parameters: params).done;
        expect(result.status, ComfyUIGenerationStatus.failed);
        expect(result.detail, startsWith('$field:'));
      }

      await reject(
        _parameters(checkpoint: 'missing.safetensors'),
        'checkpoint',
      );
      await reject(
        _parameters(loras: [const ComfyUILora(name: 'missing.safetensors')]),
        'loras[0].name',
      );
      await reject(_parameters(sampler: 'missing'), 'sampler');
      await reject(_parameters(width: 63), 'width');
      server.nodes['EmptyLatentImage']!['width'] = [
        'INT',
        {'max': 64},
      ];
      await reject(_parameters(width: 72), 'width');
      await reject(_parameters(steps: 0), 'steps');
      await reject(_parameters(cfg: double.nan), 'cfg');
      await reject(
        _parameters(
          loras: [
            const ComfyUILora(name: 'first.safetensors', clipStrength: 101),
          ],
        ),
        'loras[0].clipStrength',
      );
      server.nodes.remove('VAEDecode');
      final missing = await start().done;
      expect(missing.status, ComfyUIGenerationStatus.failed);
      expect(missing.detail, contains('VAEDecode'));
      expect(server.posts, isEmpty);
    },
  );

  test(
    'accepted POST with a lost response recovers the durable client ID',
    () async {
      late ComfyUIGenerationTask task;
      server.dropSubmitResponse = true;
      server.onSubmit = (id, _) async {
        final beforeResponse = await service.store.read(task.id);
        expect(beforeResponse!.status, ComfyUIGenerationStatus.submitting);
        expect(beforeResponse.promptId, id);
        expect(beforeResponse.accepted, isFalse);
        server.complete(id);
      };
      task = start();

      final result = await task.done;
      expect(result.status, ComfyUIGenerationStatus.completed);
      expect(result.promptId, server.posts.single['prompt_id']);
      expect(server.imageRequests, ['image.png']);
    },
  );

  test('a missing submission with a reserved ID remains unknown', () async {
    server.dropSubmitResponse = true;
    server.onSubmit = (id, _) async => server.pending.remove(id);
    final task = start();
    final result = await task.done;
    expect(result.status, ComfyUIGenerationStatus.submissionUnknown);
    expect(result.accepted, isFalse);
    expect(result.promptId, server.posts.single['prompt_id']);
    expect(
      (await createService().resume(task.id).done).status,
      ComfyUIGenerationStatus.submissionUnknown,
    );
    expect(server.posts.length, 1);
  });

  test('a legacy response lost without a prompt ID remains unknown', () async {
    server.version = '0.3.39';
    server.dropSubmitResponse = true;
    final task = start();
    final result = await task.done;
    expect(result.status, ComfyUIGenerationStatus.submissionUnknown);
    expect(result.promptId, isNull);
    expect(server.posts.single, isNot(contains('prompt_id')));
    expect(
      (await createService().resume(task.id).done).status,
      ComfyUIGenerationStatus.submissionUnknown,
    );
    expect(server.posts.length, 1);
  });

  test(
    'early and repeated WebSocket completion only retrieves one image',
    () async {
      final seenEarly = Completer<void>();
      var replied = false;
      server.onSubmit = (id, client) async {
        server.event(client, 'execution_success', id);
        server.event(client, 'executing', id, {'node': null});
        await seenEarly.future.timeout(const Duration(seconds: 1));
        server.complete(id);
        server.event(client, 'execution_success', id);
        replied = true;
      };
      final task = start();
      final listener = task.progress.listen((progress) {
        if (progress.status == ComfyUITaskStatus.completed &&
            !seenEarly.isCompleted) {
          expect(replied, isFalse);
          seenEarly.complete();
        }
      });
      final result = await task.done;
      await listener.cancel();
      expect(seenEarly.isCompleted, isTrue);
      expect(result.status, ComfyUIGenerationStatus.completed);
      expect(server.posts.length, 1);
      expect(server.imageRequests, ['image.png']);
    },
  );

  test(
    'a websocket disconnect falls back to polling the original ID',
    () async {
      server.onSubmit = (id, client) async {
        server.markRunning(id);
        server.event(client, 'progress', id, {'value': 2, 'max': 6});
        await server.sockets[client]!.close();
      };
      final task = start();
      final running = await task.updates.firstWhere(
        (record) => record.status == ComfyUIGenerationStatus.running,
      );
      server.complete(running.promptId!);
      final result = await task.done;
      expect(result.status, ComfyUIGenerationStatus.completed);
      expect(result.promptId, running.promptId);
      expect(server.posts.length, 1);
    },
  );

  test(
    'tracking can stop and resume without submitting or cancelling again',
    () async {
      final task = start();
      final queued = await task.updates.firstWhere(
        (record) => record.status == ComfyUIGenerationStatus.queued,
      );
      task.stopTracking();
      expect((await task.done).status, ComfyUIGenerationStatus.stoppedTracking);
      final resumedService = createService();
      final resumed = resumedService.resume(task.id);
      expect(resumedService.resume(task.id), same(resumed));
      server.complete(queued.promptId!);
      final result = await resumed.done;
      expect(result.status, ComfyUIGenerationStatus.completed);
      expect(result.promptId, queued.promptId);
      expect(server.posts.length, 1);
      expect(server.cancellations, isEmpty);
    },
  );

  test(
    'server restart drops an accepted task without resubmitting it',
    () async {
      final task = start();
      final queued = await task.updates.firstWhere(
        (record) => record.status == ComfyUIGenerationStatus.queued,
      );
      server.pending.clear();
      server.running.clear();
      server.history.clear();
      final result = await task.done;
      expect(result.status, ComfyUIGenerationStatus.lost);
      expect(result.promptId, queued.promptId);
      expect((await service.store.read(task.id))!.accepted, isTrue);
      expect(server.posts.length, 1);
    },
  );

  test('HTTP failures do not prove that an accepted task was lost', () async {
    service = createService(trackingTimeout: const Duration(milliseconds: 180));
    final task = start();
    await task.updates.firstWhere(
      (record) => record.status == ComfyUIGenerationStatus.queued,
    );
    server.failHistory = true;
    final result = await task.done;
    expect(result.status, ComfyUIGenerationStatus.trackingUnavailable);
    expect(result.accepted, isTrue);
    expect(server.posts.length, 1);
  });

  test(
    'a failed image download retries the confirmed output without another POST',
    () async {
      server.viewFailures = 1;
      server.onSubmit = (id, _) async => server.complete(id);
      final task = start();
      final result = await task.done;
      expect(result.status, ComfyUIGenerationStatus.completed);
      expect(server.imageRequests, ['image.png', 'image.png']);
      expect(server.posts.length, 1);
      final file = service.store.imageFile(task.id);
      expect(await file.exists(), isTrue);
      expect(await file.parent.list().length, 2);
    },
  );

  for (final timing in ['pending', 'running', 'finishing']) {
    test(
      'targeted cancel of $timing B leaves independent client A intact',
      () async {
        final a = start();
        final aQueued = await a.updates.firstWhere(
          (record) => record.status == ComfyUIGenerationStatus.queued,
        );
        server.onSubmit = (id, _) async {
          if (timing != 'pending') server.markRunning(id);
        };
        final b = start();
        final bState = await b.updates.firstWhere(
          (record) =>
              record.status ==
              (timing == 'pending'
                  ? ComfyUIGenerationStatus.queued
                  : ComfyUIGenerationStatus.running),
        );
        if (timing == 'finishing') {
          server.onCancel = (id) {
            server.complete(id);
            return false;
          };
        }
        final bResult = await b.cancel();
        server.complete(aQueued.promptId!);
        final aResult = await a.done;

        expect(aResult.status, ComfyUIGenerationStatus.completed);
        expect(
          bResult.status,
          timing == 'finishing'
              ? ComfyUIGenerationStatus.completed
              : ComfyUIGenerationStatus.cancelled,
        );
        expect(server.cancellations, [bState.promptId]);
        expect(server.pendingDeletes, isEmpty);
        expect(server.globalInterrupts, 0);
        expect(server.posts.map((post) => post['client_id']).toSet().length, 2);
        expect(server.posts.length, 2);
      },
    );
  }

  test(
    'targeted cancellation retries an explicit no-op when B starts',
    () async {
      final task = start();
      final queued = await task.updates.firstWhere(
        (record) => record.status == ComfyUIGenerationStatus.queued,
      );
      server.onCancel = (id) {
        if (server.cancellations.length == 1) {
          server.markRunning(id);
          return false;
        }
        server.complete(id, interrupted: true);
        return true;
      };
      expect((await task.cancel()).status, ComfyUIGenerationStatus.cancelled);
      expect(server.cancellations, [queued.promptId, queued.promptId]);
      expect(server.globalInterrupts, 0);
      expect(server.posts.length, 1);
    },
  );

  test('legacy cancellation can only delete a known pending ID', () async {
    server.version = '0.3.39';
    final task = start();
    final queued = await task.updates.firstWhere(
      (record) => record.status == ComfyUIGenerationStatus.queued,
    );
    expect((await task.cancel()).status, ComfyUIGenerationStatus.cancelled);
    expect(server.pendingDeletes, [queued.promptId]);
    expect(server.cancellations, isEmpty);
    expect(server.globalInterrupts, 0);
  });

  test(
    'legacy cancellation stops tracking if a pending job starts during deletion',
    () async {
      server.version = '0.3.39';
      server.beforePendingDelete = server.markRunning;
      final task = start();
      final queued = await task.updates.firstWhere(
        (record) => record.status == ComfyUIGenerationStatus.queued,
      );
      expect(
        (await task.cancel()).status,
        ComfyUIGenerationStatus.stoppedTracking,
      );
      expect(server.running, contains(queued.promptId));
      expect(server.pendingDeletes, [queued.promptId]);
      expect(server.globalInterrupts, 0);
    },
  );

  test(
    'legacy running cancellation stops tracking and keeps the server job',
    () async {
      server.version = '0.3.39';
      server.onSubmit = (id, _) async => server.markRunning(id);
      final task = start();
      final running = await task.updates.firstWhere(
        (record) => record.status == ComfyUIGenerationStatus.running,
      );
      expect(
        (await task.cancel()).status,
        ComfyUIGenerationStatus.stoppedTracking,
      );
      expect(server.running, contains(running.promptId));
      expect(server.pendingDeletes, isEmpty);
      expect(server.cancellations, isEmpty);
      expect(server.globalInterrupts, 0);
    },
  );

  test('image dimensions must match the submitted template', () async {
    server.png = image.encodePng(image.Image(width: 32, height: 64));
    server.onSubmit = (id, _) async => server.complete(id);
    final task = start();
    final result = await task.done;
    expect(result.status, ComfyUIGenerationStatus.failed);
    expect(result.detail, contains('requested size'));
    expect(await service.store.imageFile(task.id).exists(), isFalse);
    expect(server.posts.length, 1);
  });

  test(
    'uses ComfyUI output path without duplicating file, while saving temp previews locally',
    () async {
      final comfyOutputDir = await Directory(
        '${directory.path}/comfy_output',
      ).create();
      final savedFile = File('${comfyOutputDir.path}/direct.png');
      await savedFile.writeAsBytes(server.png);
      final localService = ComfyUIGenerationService(
        taskDirectory: directory,
        pollInterval: const Duration(milliseconds: 10),
        missingGrace: const Duration(milliseconds: 60),
        trackingTimeout: const Duration(seconds: 3),
        requestTimeout: const Duration(seconds: 2),
        resolveLocalOutputPath: (ref) {
          if (ref.type != 'output') return null;
          final f = File('${comfyOutputDir.path}/${ref.filename}');
          return f.existsSync() ? f.path : null;
        },
      );
      addTearDown(localService.stopTrackingAll);

      server.onSubmit = (id, _) async {
        server.complete(id);
        (server.history[id] as Map)['outputs'] = {
          '7': {
            'images': [
              {'filename': 'direct.png', 'type': 'output', 'subfolder': ''},
            ],
          },
        };
      };
      final saveTask = localService.start(
        serverUrl: server.url,
        parameters: _parameters(),
      );
      final saveResult = await saveTask.done;
      expect(saveResult.outputPath, savedFile.path);
      expect(await localService.store.imageFile(saveTask.id).exists(), isFalse);
      expect(server.imageRequests, isEmpty);

      // Imported workflow with PreviewImage (temp) still downloads & saves local copy.
      final tempServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => tempServer.close(force: true));
      final tempImageRequests = <String>[];
      var includeSavedNode = false;
      tempServer.listen((request) async {
        final path = request.uri.path;
        if (path == '/system_stats') {
          request.response
            ..headers.contentType = ContentType.json
            ..write('{"system":{"comfyui_version":"0.46.2"}}');
        } else if (path == '/object_info/CheckpointLoaderSimple') {
          request.response
            ..headers.contentType = ContentType.json
            ..write(
              '{"CheckpointLoaderSimple":{"input":{"required":{"ckpt_name":[["base.safetensors"]]},"optional":{}}}}',
            );
        } else if (path == '/object_info/PreviewImage') {
          request.response
            ..headers.contentType = ContentType.json
            ..write('{"PreviewImage":{"input":{"required":{},"optional":{}}}}');
        } else if (path == '/prompt') {
          final body = await utf8.decoder.bind(request).join();
          final decoded = jsonDecode(body) as Map;
          request.response
            ..headers.contentType = ContentType.json
            ..write('{"prompt_id":"${decoded['prompt_id'] ?? 'p-temp'}"}');
        } else if (path.startsWith('/history/')) {
          final id = path.substring('/history/'.length);
          request.response
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                id: {
                  'status': {'status_str': 'success', 'completed': true, 'messages': []},
                  'outputs': {
                    '9': {
                      'images': [
                        {'filename': 'temp_preview.png', 'type': 'temp', 'subfolder': ''},
                      ],
                    },
                    if (includeSavedNode)
                      '10': {
                        'images': [
                          {'filename': 'moss_saved.png', 'type': 'output', 'subfolder': ''},
                        ],
                      },
                  },
                },
              }),
            );
        } else if (path == '/view') {
          expect(request.uri.queryParameters['type'], 'temp');
          tempImageRequests.add(request.uri.queryParameters['filename']!);
          request.response
            ..headers.contentType = ContentType('image', 'png')
            ..add(server.png);
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      });
      const previewTemplate = WorkflowTemplate(
        id: 'workflow-22345678-1234-1234-1234-123456789abc',
        version: '1',
        name: 'Preview Only Flow',
        description: '',
        workflowJson: {
          '1': {
            'class_type': 'CheckpointLoaderSimple',
            'inputs': {'ckpt_name': 'base.safetensors'},
          },
          '9': {
            'class_type': 'PreviewImage',
            'inputs': {'images': ['1', 0]},
          },
        },
        slots: [
          WorkflowSlot(
            id: 'output',
            direction: SlotDirection.output,
            dataType: SlotDataType.image,
            nodeId: '9',
            label: 'Preview',
            nodeClass: 'PreviewImage',
          ),
        ],
      );
      final previewTask = localService.start(
        serverUrl: 'http://127.0.0.1:${tempServer.port}',
        parameters: ComfyUITextToImageParameters(
          importedWorkflow: previewTemplate,
          positive: 'test preview',
          seed: 1,
        ),
      );
      final previewResult = await previewTask.done;
      expect(
        previewResult.outputPath,
        localService.store.imageFile(previewTask.id).path,
      );
      expect(
        await localService.store.imageFile(previewTask.id).exists(),
        isTrue,
      );
      expect(tempImageRequests, ['temp_preview.png']);

      // When the bound PreviewImage emits a temp preview while another SaveImage
      // node in the same history writes a local output PNG, reuse the output PNG
      // instead of saving a second copy in tasks/.
      final sideSaveFile = File('${comfyOutputDir.path}/moss_saved.png')
        ..writeAsBytesSync(server.png);
      includeSavedNode = true;
      tempImageRequests.clear();

      final dualTask = localService.start(
        serverUrl: 'http://127.0.0.1:${tempServer.port}',
        parameters: ComfyUITextToImageParameters(
          importedWorkflow: previewTemplate,
          positive: 'test dual output',
          seed: 2,
        ),
      );
      final dualResult = await dualTask.done;
      expect(dualResult.outputPath, sideSaveFile.path);
      expect(await localService.store.imageFile(dualTask.id).exists(), isFalse);
      expect(tempImageRequests, isEmpty);
    },
  );
}

ComfyUITextToImageParameters _parameters({
  String checkpoint = 'base.safetensors',
  String sampler = 'euler',
  int width = 64,
  int steps = 20,
  double cfg = 7,
  List<ComfyUILora> loras = const [],
}) => ComfyUITextToImageParameters(
  checkpoint: checkpoint,
  positive: 'sun over the lake',
  negative: 'fog',
  width: width,
  height: 64,
  seed: 42,
  sampler: sampler,
  steps: steps,
  cfg: cfg,
  loras: loras,
);

const _animaModels = ComfyUIAnimaModels(
  diffusionModel: 'anima_baseV10.safetensors',
  textEncoder: 'qwen_3_06b_base.safetensors',
  vae: 'qwen_image_vae.safetensors',
);

ComfyUITextToImageParameters _animaParameters({
  List<ComfyUILora> loras = const [],
}) => ComfyUITextToImageParameters(
  anima: _animaModels,
  positive: 'sun over the lake',
  width: 64,
  height: 64,
  seed: 42,
  loras: loras,
);
