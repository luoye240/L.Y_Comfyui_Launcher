import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/core/comfyui/comfyui_workflow_loras.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import '../../helpers/comfyui_fixture.dart';

class _Http extends HttpOverrides {}

void main() {
  final path = Platform.environment['LY_TEST_ASTRA_FIXTURE'];
  testWidgets(
    'GPT Astra text-only projection and reference guard use the real panel and loopback',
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
      final dir = Directory.systemTemp.createTempSync('ly-control-v10-ui-');
      final store = ComfyUIWorkbenchStore(dir, defaultServerUrl: fake.url);
      // LY_TEST_ASTRA_FIXTURE opts in to reading just the named template; do not retain its original authoring bytes.
      final local =
          (await tester.runAsync(
                () async => jsonDecode(await File(path!).readAsString()),
              ))
              as Map;
      final graph = local['api'] as Map<String, dynamic>;
      final template = WorkflowTemplate.fromJson(
        local['manifest'] as Map<String, dynamic>,
        graph,
      );
      await tester.runAsync(
        () => store.saveWorkflow(
          ComfyUIWorkbenchWorkflow(template, Uint8List(0)),
        ),
      );
      for (final node in graph.values.whereType<Map>()) {
        final type = node['class_type'] as String;
        final catalog = fake.nodes.putIfAbsent(type, () => {});
        for (final e in (node['inputs'] as Map).entries) {
          final key = e.key as String;
          final value = e.value;
          if (value is String &&
              const {
                'unet_name',
                'clip_name',
                'vae_name',
                'sampler_name',
                'scheduler',
                'type',
                'weight_dtype',
              }.contains(key)) {
            final choices = (catalog[key] as List?)?.first as List? ?? const [];
            catalog[key] = [
              [
                ...{...choices, value},
              ],
            ];
          }
        }
      }
      final loraNames = graph.values
          .whereType<Map>()
          .expand((node) => extractComfyUINodeLoras(node))
          .map((x) => x.name)
          .toSet();
      for (final key in ['LoraLoader', 'LoraLoaderModelOnly']) {
        fake.nodes.putIfAbsent(key, () => {})['lora_name'] = [
          loraNames.toList(),
        ];
      }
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
      tester.view.physicalSize = const Size(1850, 1650);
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
      await click(find.byKey(const ValueKey('ly-tab-2')));
      await click(find.byKey(const ValueKey('ly-control-loras')));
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
      final id = comfyUIWorkflowKey(template);
      const promptText = 'locally fabricated test prompt';
      final missing = await call('generate', {
        'workflow': id,
        'request_id': 'phase10_no_ref',
        'prompt': promptText,
        'workflow_mode': 'image',
      }, expected: 400);
      expect(missing['error'], 'reference_authorization_required');
      expect(missing['detail'], containsPair('node', '1576:1573'));
      expect(fake.posts.isEmpty && fake.uploadBodies.isEmpty, isTrue);
      expect(await call('status', {}), containsPair('remaining', 1));

      final job = await call('generate', {
        'workflow': id,
        'request_id': 'phase10_text',
        'prompt': promptText,
        'workflow_mode': 'text',
      });
      expect(job['job'], isA<String>());
      await until(
        () => fake.posts.length == 1 && jobs.length == 1,
        'one HTTP submission',
      );
      final prompt = fake.posts.single['prompt'] as Map<String, dynamic>;
      // Guard assertions report only booleans, never a private workflow payload.
      expect(prompt['853']['inputs']['images'].first == '691:239', isTrue);
      expect(prompt['691:1577']['inputs']['switch'] == false, isTrue);
      expect(
        prompt['691:1577']['inputs']['on_true'].toString() ==
            prompt['691:1577']['inputs']['on_false'].toString(),
        isTrue,
      );
      expect(prompt['168']['inputs']['value'] == promptText, isTrue);
      expect(prompt.containsKey('691:1240'), isTrue);
      expect(prompt.containsKey('1576:1573'), isFalse);
      expect(
        prompt.values.whereType<Map>().any(
          (node) => const {
            'LoadImage',
            'AZ_Image_Picker_V2',
            'SaveImage',
          }.contains(node['class_type']),
        ),
        isFalse,
      );
      expect(fake.uploadBodies.isEmpty, isTrue);
      expect(await call('status', {}), containsPair('remaining', 0));
      await tester.runAsync(() async => fake.complete(jobs.single));
      await tester.pump(const Duration(milliseconds: 500));
      await click(find.byKey(const ValueKey('ly-control-stop')));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 500));
    },
    skip: path == null,
  );
}
