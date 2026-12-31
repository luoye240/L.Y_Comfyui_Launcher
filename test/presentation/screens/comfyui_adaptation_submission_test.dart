import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/core/comfyui/control_workflows.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import '../../helpers/comfyui_fixture.dart';

class _Http extends HttpOverrides {}

void main() {
  testWidgets(
    'saved approval submits locally and rejects a stale node schema',
    (tester) async {
      HttpOverrides.global = _Http();
      FlutterSecureStorage.setMockInitialValues({});
      final fake = (await tester.runAsync(ComfyUITestFixture.start))!;
      final port = (await tester.runAsync(() async {
        final reserved = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final port = reserved.port;
        await reserved.close();
        return port;
      }))!;
      final dir = Directory.systemTemp.createTempSync('ly-control-v11-ui-');
      final store = ComfyUIWorkbenchStore(dir, defaultServerUrl: fake.url);
      final original = ComfyUITextToImage.template;
      final graph =
          jsonDecode(jsonEncode(original.workflowJson)) as Map<String, dynamic>;
      final manifest = original.toManifestJson();
      manifest['id'] = 'workflow-00000000-0000-4000-8000-000000000011';
      manifest['version'] = '1';
      final slots = [for (final slot in original.slots) slot.toJson()];
      manifest['slots'] = slots;
      for (final slot in slots.where((s) => s['direction'] == 'parameter')) {
        final values = {
          'positive': 'private local default',
          'negative': '',
          'steps': 18,
          'width': 1024,
          'height': 1024,
          'cfg': 3.0,
          'seed': 0,
          'sampler': 'euler',
          'scheduler': 'normal',
          'checkpoint': 'base.safetensors',
        };
        graph[slot['node_id']]['inputs'][slot['field']] = values[slot['id']];
      }
      graph['40'] = {
        'class_type': 'Seed (rgthree)',
        'inputs': {'seed': -1},
      };
      graph['5']['inputs']['seed'] = ['40', 0];
      slots.singleWhere((s) => s['id'] == 'seed')['node_id'] = '40';
      final template = WorkflowTemplate.fromJson(manifest, graph);
      final id = comfyUIWorkflowKey(template);
      for (final type in graph.values.map((n) => n['class_type'] as String)) {
        fake.definitions[type] = {
          'output': ['*', '*', '*'],
          'input': {'required': fake.nodes[type] ?? {}},
        };
      }
      final knownSeed = {
        'python_module': 'custom_nodes.rgthree-comfy',
        'output': ['INT'],
        'input': {
          'required': {
            'seed': [
              'INT',
              {'min': -1125899906842624, 'max': 1125899906842624},
            ],
          },
        },
      };
      fake.definitions['Seed (rgthree)'] = knownSeed;
      final review = inspectControlAdaptation(template, fake.definitions);
      expect(review.state, 'review_required');
      final approval = review.declaration!;
      final approvalFile = File(
        dir.path +
            Platform.pathSeparator +
            'external-workflow-approvals-v1.json',
      );
      await tester.runAsync(() async {
        await store.saveWorkflow(
          ComfyUIWorkbenchWorkflow(template, Uint8List(0)),
        );
        await approvalFile.writeAsString(
          jsonEncode({
            'schema': 1,
            'approvals': [
              {'key': '$id:text', 'declaration': approval.toJson()},
            ],
          }),
        );
      });
      String? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (event) async {
          if (event.method == 'Clipboard.setData') {
            clipboard = (event.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
        HttpOverrides.global = null;
        await fake.close();
        try {
          await dir.delete(recursive: true);
        } on FileSystemException catch (e) {
          if (!Platform.isWindows || e.osError?.errorCode != 32) rethrow;
        }
      });
      tester.view.physicalSize = const Size(1850, 3050);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Future<void> until(bool Function() ok, String label) async {
        for (var i = 0; i < 110 && !ok(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 40));
        }
        expect(ok(), isTrue, reason: label);
      }

      Future<void> click(Finder target) async {
        await until(() => target.evaluate().isNotEmpty, '$target');
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await tester.pump(const Duration(milliseconds: 500));
      }

      final jobs = <String>[];
      fake.onSubmit = (id, client) async => jobs.add(id);
      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
      );
      await click(find.byKey(const ValueKey('workbench-open-generation-tab')));
      final generate = find.byKey(const ValueKey('workbench-generate'));
      await until(
        () =>
            generate.evaluate().isNotEmpty &&
            tester.widget<FilledButton>(generate).onPressed != null,
        'synthetic ComfyUI catalog is ready',
      );
      await click(find.byKey(const ValueKey('workbench-settings')));
      await click(
        find.byKey(const ValueKey('workbench-settings-external-control')),
      );
      await click(find.byKey(const ValueKey('ly-tab-0')));
      final portInput = find.byKey(const ValueKey('ly-control-port'));
      await tester.ensureVisible(portInput);
      await tester.enterText(portInput, '$port');
      await tester.pump();
      await click(find.byKey(const ValueKey('ly-control-start')));
      await click(find.text('Copy session token'));
      expect(clipboard?.length, greaterThanOrEqualTo(32));

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<Map<String, dynamic>> call(
        String action,
        Map<String, Object> args, {
        int expected = 200,
      }) async {
        Map<String, dynamic>? result;
        Object? problem;
        var done = false;
        await tester.runAsync(() async {
          unawaited(
            (() async {
                  final request = await client.post(
                    '127.0.0.1',
                    port,
                    '/v1/control',
                  );
                  request.headers.contentType = ContentType.json;
                  request.headers.set(
                    HttpHeaders.authorizationHeader,
                    'Bearer $clipboard',
                  );
                  request.write(jsonEncode({'action': action, 'args': args}));
                  final response = await request.close().timeout(
                    const Duration(seconds: 4),
                  );
                  final payload = await utf8.decoder.bind(response).join();
                  final body = jsonDecode(payload) as Map<String, dynamic>;
                  expect(
                    response.statusCode,
                    expected,
                    reason: body['error']?.toString(),
                  );
                  result = expected == 200
                      ? body['data'] as Map<String, dynamic>
                      : body;
                })()
                .catchError((Object error) {
                  problem = error;
                })
                .whenComplete(() {
                  done = true;
                }),
          );
        });
        await until(() => done, 'Loopback response: ' + action);
        if (problem != null) throw problem!;
        return result!;
      }

      final status = await call('status', {});
      expect(status['remaining'], 1);
      Future<void> expectPublished() async {
        final listing = await call('workflows', {'id': id});
        final modes =
            (listing['workflows'] as List).single['workflow_modes'] as List;
        final text = modes.singleWhere((v) => v['mode'] == 'text') as Map;
        expect(text['adaptation_state'], 'published_and_verified');
        expect(text['can_generate'], true);
      }

      await expectPublished();
      fake.definitions['Seed (rgthree)'] = {
        ...knownSeed,
        'output_name': ['changed'],
      };
      final denied = await call('generate', {
        'workflow': id,
        'workflow_mode': 'text',
        'request_id': 'phase11_stale_request',
        'prompt': 'synthetic',
        'seed': 244,
      }, expected: 400);
      expect(denied['error'], 'control_adaptation_review_required');
      expect(fake.posts.isEmpty && fake.uploadBodies.isEmpty, isTrue);
      expect(await call('status', {}), containsPair('remaining', 1));
      fake.definitions['Seed (rgthree)'] = knownSeed;
      await expectPublished();
      final job = await call('generate', {
        'workflow': id,
        'workflow_mode': 'text',
        'request_id': 'phase11_allowed_request',
        'prompt': 'synthetic',
        'seed': 244,
      });
      expect(job['job'], isA<String>());
      await until(
        () => fake.posts.length == 1 && jobs.length == 1,
        'one HTTP submission',
      );
      final prompt = fake.posts.single['prompt'] as Map<String, dynamic>;
      final sampler =
          prompt.values.whereType<Map>().singleWhere(
                (e) => e['class_type'] == 'KSampler',
              )['inputs']
              as Map;
      expect(sampler['seed'], ['40', 0]);
      expect(prompt['40']['inputs']['seed'], 244);
      expect(graph['40']['inputs']['seed'], -1);
      expect(sampler['steps'], 18);
      final latent =
          prompt.values.whereType<Map>().singleWhere(
                (e) => e['class_type'] == 'EmptyLatentImage',
              )['inputs']
              as Map;
      expect(latent['width'], 1024);
      expect(latent['height'], 1024);
      expect(await call('status', {}), containsPair('remaining', 0));
      await tester.runAsync(() async => fake.complete(jobs.single));
      await tester.pump(const Duration(milliseconds: 500));
      await click(find.byKey(const ValueKey('ly-control-stop')));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 500));
    },
  );
}
