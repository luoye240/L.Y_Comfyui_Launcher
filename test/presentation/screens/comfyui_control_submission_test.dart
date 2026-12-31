import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import '../../helpers/comfyui_fixture.dart';

class _Http extends HttpOverrides {}

void main() {
  for (final direct in [false, true]) {
    testWidgets(
      'external panel authorizes a real loopback generation request direct=$direct',
      (tester) async {
        HttpOverrides.global = _Http();
        FlutterSecureStorage.setMockInitialValues({});
        final fake = (await tester.runAsync(ComfyUITestFixture.start))!;
        final port = (await tester.runAsync(() async {
          final reserved = await HttpServer.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          final port = reserved.port;
          await reserved.close();
          return port;
        }))!;
        final dir = Directory.systemTemp.createTempSync('ly-control-v9-ui-');
        final store = ComfyUIWorkbenchStore(dir, defaultServerUrl: fake.url);
        const localId = 'workflow-00000000-0000-4000-8000-000000000079';
        const localKey = '$localId@1';
        final native = ComfyUITextToImage.template;
        final graph = ComfyUITextToImage.build(
          ComfyUITextToImageParameters(
            positive: 'fixture',
            negative: 'local negative',
            seed: 234,
            steps: 22,
            width: 768,
            height: 640,
            checkpoint: 'base.safetensors',
          ),
        );
        graph['2']['class_type'] = 'FixtureCustomEncoder';
        fake.nodes['FixtureCustomEncoder'] = {};
        final local = WorkflowTemplate.fromJson({
          ...native.toManifestJson(),
          'id': localId,
          'version': '1',
        }, graph);
        await tester.runAsync(
          () =>
              store.saveWorkflow(ComfyUIWorkbenchWorkflow(local, Uint8List(0))),
        );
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
        await click(
          find.byKey(const ValueKey('workbench-open-generation-tab')),
        );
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
          Map<String, Object> args,
        ) async {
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
                      200,
                      reason: body['error']?.toString(),
                    );
                    result = body['data'] as Map<String, dynamic>;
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
        Future<bool> authorized() async =>
            ((await call('workflows', {'id': localKey}))['workflows'] as List)
                .single['can_generate'] ==
            true;
        if (direct) {
          expect(await authorized(), isFalse);
          await click(find.byKey(const PageStorageKey('ly-scope-flows')));
          await tester.enterText(
            find.byKey(const ValueKey('ly-flow-search')),
            localKey,
          );
          await tester.pumpAndSettle();
          final grant = find.byKey(const ValueKey('ly-direct-$localKey'));
          await tester.pumpAndSettle();
          await click(grant);
          final inspected = await call('workflows', {'id': localKey});
          expect(
            (inspected['workflows'] as List).single['can_generate'],
            isTrue,
            reason: inspected.toString(),
          );
          await click(grant);
          expect(await authorized(), isFalse);
          await click(grant);
          expect(await authorized(), isTrue);
        }
        if (!direct) {
          await click(find.byKey(const ValueKey('ly-tab-2')));
          final style = find.byKey(const ValueKey('ly-control-style'));
          Future<Map> capabilities() async =>
              ((await call('workflows', {
                            'id': 'native-text-to-image',
                          }))['workflows']
                          as List)
                      .single
                  as Map;
          Future<void> apply() async {
            await click(
              find.widgetWithText(TextButton, 'Apply permissions now'),
            );
            await click(
              find.widgetWithText(FilledButton, 'Apply permissions now'),
            );
          }

          await click(style);
          expect((await capabilities())['can_generate'], isTrue);
          await apply();
          final applied = await capabilities();
          expect(applied['can_generate'], isFalse);
          expect(applied['can_style'], isTrue);
          await click(find.byKey(const ValueKey('ly-pause')));
          expect((await call('style_status', {}))['state'], 'paused');
          await click(find.byKey(const ValueKey('ly-pause')));
          await click(style);
          expect((await capabilities())['can_generate'], isFalse);
          await apply();
          expect((await capabilities())['can_generate'], isTrue);
        }
        final job = await call('generate', {
          'workflow': direct ? localKey : 'native-text-to-image',
          if (!direct) ...{
            'checkpoint': 'base.safetensors',
            'seed': 244,
            'width': 768,
            'height': 640,
          },
          'request_id': 'phase9_test_native',
          'prompt': 'locally fabricated prompt',

          'steps': 16,
          'cfg': 3.3,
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
        expect(sampler['seed'], direct ? 234 : 244);
        if (direct) expect(prompt['3']['inputs']['text'], 'local negative');
        expect(sampler['steps'], 16);
        expect(sampler['cfg'], 3.3);
        final latent =
            prompt.values.whereType<Map>().singleWhere(
                  (e) => e['class_type'] == 'EmptyLatentImage',
                )['inputs']
                as Map;
        expect(latent['width'], 768);
        expect(latent['height'], 640);
        expect(await call('status', {}), containsPair('remaining', 0));
        final used = await call('workflows', {
          'id': direct ? localKey : 'native-text-to-image',
        });
        final exhausted = (used['workflows'] as List).single;
        expect(exhausted['can_generate'], isFalse);
        expect(exhausted['blocked_reason'], 'budget_exhausted');
        await tester.runAsync(() async => fake.complete(jobs.single));
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          find.byKey(const ValueKey('ly-control-stop')).hitTestable(),
          findsOneWidget,
        );
        await click(find.byKey(const ValueKey('ly-control-stop')));
        await tester.pumpWidget(const SizedBox.shrink());
        // Allow the mock HTTP client's outstanding receive timers to expire.
        await tester.pump(const Duration(seconds: 25));
      },
    );
  }
}
