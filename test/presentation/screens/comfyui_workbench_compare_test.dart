import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/core/comfyui/comfyui_comparison.dart';
import 'package:nai_launcher/core/comfyui/comfyui_lora_fingerprint.dart';
import 'package:nai_launcher/core/comfyui/comfyui_workflow_loras.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/l10n/app_localizations.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_image_menu.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalFixtureHttp extends HttpOverrides {}

ComfyUIGenerationRecord record(
  String id, {
  String? parent,
  String endpoint = 'http://127.0.0.1:8188',
  int seed = 42,
  String prompt = 'red sky',
  Set<String> missing = const {},
  List<ComfyUILora> loras = const [],
  ComfyUITextToImageParameters? params,
}) {
  final p =
      params ??
      ComfyUITextToImageParameters(
        checkpoint: 'base.safetensors',
        positive: prompt,
        seed: seed,
        loras: loras,
      );
  final t = ComfyUITextToImage.templateFor(p);
  return ComfyUIGenerationRecord(
    taskId: id,
    serverUrl: endpoint,
    clientId: 'test',
    templateId: t.id,
    templateVersion: t.version,
    source: ComfyUIGenerationSource.manual,
    parameters: p,
    capabilities: const ComfyUIGenerationCapabilities(),
    status: ComfyUIGenerationStatus.completed,
    missingParameters: missing,
    firstPassTaskId: parent,
  );
}

Widget app(Widget body) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('zh'),
  home: Scaffold(body: body),
);

void main() {
  final index = ComfyUILoraFingerprintIndex();
  const ink = ComfyUILora(
    name: 'ink.safetensors',
    modelStrength: .5,
    clipStrength: .7,
  );
  test(
    'lab isolates slots, deduplicates and keeps seed, CLIP and baseline',
    () {
      final a = record(
        'base',
        loras: [
          ink,
          const ComfyUILora(name: 'second'),
          const ComfyUILora(name: 'disabled', active: false),
        ],
      );
      final d = WorkbenchComparison(a, a, index);
      final sweep = d.labPlan(target: 0, weights: '.5, .75, .75', link: false);
      expect(sweep.map((j) => j.weight), [null, .75]);
      expect(sweep.last.params.loras.first.clipStrength, .7);
      expect(sweep.last.params.seed, 42);
      expect(
        d.labPlan(target: 0, weights: '1').last.params.loras.first.clipStrength,
        1,
      );
      final jobs = d.labPlan();
      expect(jobs.length, 2);
      expect(jobs.first.params.loras.map((l) => l.active), [
        false,
        true,
        false,
      ]);
      expect(jobs.last.params.loras.map((l) => l.active), [true, false, false]);
      expect(a.parameters.loras.first.modelStrength, .5);
      expect(a.parameters.loras.first.active, isTrue);
      for (final invalid in [
        'NaN',
        '3',
        '',
        '0,0.1,0.2,0.3,0.4,0.5,0.6,0.7,0.8,0.9,1,1.1',
      ]) {
        expect(
          () => d.labPlan(target: 0, weights: invalid),
          throwsFormatException,
        );
      }
      final missing = record('missing', loras: [ink], missing: {'seed'});
      expect(
        () => WorkbenchComparison(missing, missing, index).labPlan(),
        throwsStateError,
      );
    },
  );

  test('single parameter trial copies A without mutating either record', () {
    final a = record('a', loras: [ink]);
    final b = record(
      'b',
      seed: 15,
      prompt: 'blue sky',
      loras: [
        const ComfyUILora(
          name: 'ink.safetensors',
          modelStrength: .8,
          clipStrength: .2,
        ),
      ],
    );
    final diff = WorkbenchComparison(a, b, index);
    expect(diff.changes, 4);
    final weight = diff.trial(
      diff.rows.singleWhere((r) => r.field == 'model_strength'),
    );
    expect(weight.loras.single.modelStrength, .8);
    expect(weight.loras.single.clipStrength, .7);
    expect(weight.seed, 42);
    expect(weight.positive, 'red sky');
    expect(a.parameters.loras.single.modelStrength, .5);
    final seed = diff.trial(diff.rows.singleWhere((r) => r.field == 'seed'));
    expect(seed.toJson(), {...a.parameters.toJson(), 'seed': 15});
    expect(b.parameters.positive, 'blue sky');
  });

  test('disabled, absent, enabled and renamed are distinct', () {
    final a = record('a', loras: [ink]);
    final b = record(
      'b',
      loras: [const ComfyUILora(name: 'ink.safetensors', active: false)],
    );
    final diff = WorkbenchComparison(a, b, index);
    final state = diff.rows.firstWhere((r) => r.field == 'lora');
    expect(state.a, ComparisonValue.enabled);
    expect(state.b, ComparisonValue.disabled);
    final disabled = diff.trial(state);
    expect(disabled.loras.single.active, isFalse);
    expect(disabled.loras.single.modelStrength, .5);
    final added = WorkbenchComparison(record('c'), a, index);
    expect(added.rows.first.a, ComparisonValue.absent);
    expect(added.trial(added.rows.first).loras.single.name, ink.name);
    final removed = WorkbenchComparison(a, record('c'), index);
    expect(removed.trial(removed.rows.first).loras, isEmpty);
    final alias = WorkbenchComparison(
      record(
        'a',
        loras: [ComfyUILora(name: 'old', sha256: 'a' * 64)],
      ),
      record(
        'b',
        loras: [ComfyUILora(name: 'new', sha256: 'a' * 64)],
      ),
      index,
    );
    expect(alias.rows.where((r) => r.alias).length, 1);
    expect(alias.changes, 0);
  });

  test('missing history parameters never turn into trial defaults', () {
    final a = record('a', missing: {'seed', 'loras'});
    final saved = ComfyUIGenerationRecord.fromJson(
      jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>,
    );
    final diff = WorkbenchComparison(saved, record('b', prompt: 'test'), index);
    expect(diff.partial, isTrue);
    expect(diff.rows.singleWhere((r) => r.field == 'seed').unknown, isTrue);
    expect(
      () => diff.trial(diff.rows.singleWhere((r) => r.field == 'positive')),
      throwsStateError,
    );
  });

  test(
    'link survives serialization, duplicate sources and ambiguous children',
    () {
      final first = record('a');
      final child = record('b', parent: 'a');
      final saved = ComfyUIGenerationRecord.fromJson(
        jsonDecode(jsonEncode(child.toJson())) as Map<String, dynamic>,
      );
      expect(ComparisonRun.resolve(saved, [first]).at(1), same(first));
      expect(ComparisonRun.resolve(first, [saved, saved]).at(2), same(saved));
      expect(
        ComparisonRun.resolve(first, [saved, record('c', parent: 'a')]).at(2),
        isNull,
      );
      expect(ComparisonRun.resolve(first, [record('old')]).at(2), isNull);
      expect(
        WorkbenchComparison(
          saved,
          record('x', parent: 'y'),
          index,
        ).differentInput,
        isTrue,
      );
    },
  );

  testWidgets(
    'switch passes and views, expand text, choose a trial, collapse and close',
    (tester) async {
      final a = record('a'), b = record('b', seed: 7);
      final c = record('c', parent: 'a'),
          d = record('d', parent: 'b', prompt: 'blue sky');
      var closed = false;
      String? field;
      await tester.pumpWidget(
        app(
          WorkbenchHistoryComparison(
            a: ComparisonRun.resolve(c, [a]),
            b: ComparisonRun.resolve(d, [b]),
            fingerprints: index,
            onClose: () => closed = true,
            onSwap: () {},
            onMenu: (_, _) {},
            onTest: (_, row) => field = row.field,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String key) async {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }

      expect(find.text('blue sky'), findsOneWidget);
      await tester.tap(find.text('blue sky'));
      await tester.pumpAndSettle();
      await tap('verify-positive-');
      expect(field, 'positive');
      await tap('compare-pass-1');
      await tap('verify-seed-');
      expect(field, 'seed');
      await tap('compare-mode-split');
      expect(
        find.byKey(const ValueKey('workbench-dual-split-region')),
        findsOneWidget,
      );
      await tap('compare-mode-single');
      await tap('compare-only');
      await tap('compare-expand');
      expect(find.byKey(const ValueKey('compare-diff')), findsNothing);
      await tap('compare-close');
      expect(closed, isTrue);
    },
  );

  testWidgets(
    'history menu exposes comparison actions without touching image files',
    (tester) async {
      var chosen = '';
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showWorkbenchImageContextMenu(
                context,
                globalPosition: const Offset(120, 100),
                promptText: 'fixture',
                comparison: (
                  compare: () => chosen = 'compare',
                  togglePin: () => chosen = 'pin',
                  toggleGroup: () => chosen = 'group',
                  pinned: false,
                  grouped: false,
                  useBaseline: false,
                  lab: () => chosen = 'lab',
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      for (final entry in {
        '与当前图片对比': 'compare',
        '设为对比基准 A': 'pin',
        '加入实验组': 'group',
      }.entries) {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(entry.key));
        await tester.pumpAndSettle();
        expect(chosen, entry.value);
      }
    },
  );

  test('queued trials cannot follow a server switch or disconnect', () {
    final a = record('a');
    expect(WorkbenchComparison.canSubmitTo(a, a.serverUrl), isTrue);
    expect(
      WorkbenchComparison.canSubmitTo(a, 'http://127.0.0.1:9999'),
      isFalse,
    );
    expect(WorkbenchComparison.canSubmitTo(a, null), isFalse);
  });
  test(
    'workflow edit freezes implicit CLIP weight and isolates sampler node',
    () {
      final graph = <String, dynamic>{
        'base': {'class_type': 'CheckpointLoaderSimple', 'inputs': {}},
        'load': {
          'class_type': 'Lora Loader (LoraManager)',
          'inputs': {
            'model': ['base', 0],
            'clip': ['base', 1],
            'loras': [
              {'name': 'ink', 'strength': .6, 'active': true},
            ],
          },
        },
        'sample': {
          'class_type': 'KSampler',
          'inputs': {
            'model': ['load', 0],
            'seed': 3,
            'denoise': .5,
          },
        },
        'out': {
          'class_type': 'PreviewImage',
          'inputs': {
            'images': ['sample', 0],
          },
        },
      };
      final wf = WorkflowTemplate(
        id: 'custom',
        version: '1',
        name: 'test',
        description: '',
        workflowJson: graph,
        slots: const [
          WorkflowSlot(
            id: 'image',
            direction: SlotDirection.output,
            dataType: SlotDataType.image,
            nodeId: 'out',
            label: 'out',
          ),
        ],
      );
      ComfyUITextToImageParameters parameters(bool changed) =>
          ComfyUITextToImageParameters(
            positive: '',
            seed: 42,
            importedWorkflow: wf,
            referenceImages: {'input': 'fixture-only'},
            samplerOverrides: {
              'sample': {
                'seed': changed ? 8 : 3,
                'denoise': changed ? 0.8 : 0.5,
              },
            },
            workflowLoraEdits: [
              if (changed)
                const ComfyUIWorkflowLoraEdit(
                  templateId: 'custom',
                  version: '1',
                  key: (node: 'load', index: 0, name: 'ink'),
                  model: .9,
                ),
            ],
          );
      final a = record('a', params: parameters(false), parent: 'original');
      final b = record('b', params: parameters(true), parent: 'other');
      final diff = WorkbenchComparison(a, b, index);
      ComparisonRow row(String key) =>
          diff.rows.singleWhere((r) => r.field == key);
      final lab = WorkbenchComparison(
        a,
        a,
        index,
      ).labPlan(target: 0, weights: '.8', link: false);
      expect(lab.first.params.workflowLoraEdits.single.active, isFalse);
      expect(lab.last.params.workflowLoraEdits.single.clip, .6);
      expect(lab.last.params.samplerOverrides, a.parameters.samplerOverrides);
      expect(row('clip_strength').a, .6);
      expect(row('clip_strength').b, .9);
      final trial = diff.trial(row('model_strength'));
      final applied = ComfyUITextToImage.build(trial);
      expect(applied['load']['inputs']['loras'][0]['strength'], .9);
      expect(applied['load']['inputs']['loras'][0]['clipStrength'], .6);
      expect(trial.referenceImages, a.parameters.referenceImages);
      expect(trial.samplerOverrides, a.parameters.samplerOverrides);
      final denoise = diff.trial(row('denoise'));
      expect(denoise.samplerOverrides['sample'], {'seed': 3, 'denoise': .8});
      expect(denoise.workflowLoraEdits, isEmpty);
      expect(row('upstream').testable, isFalse);
      expect(graph['load']['inputs']['loras'][0]['strength'], .6);
    },
  );
  testWidgets(
    'compact comparison disables unsafe trials and never guesses a pair',
    (tester) async {
      final a = record('a', missing: {'seed'}),
          b = record('b', seed: 12, prompt: 'blue sky');
      await tester.pumpWidget(
        app(
          SizedBox(
            width: 320,
            height: 330,
            child: WorkbenchHistoryComparison(
              a: ComparisonRun.resolve(a, [b]),
              b: ComparisonRun.resolve(b, [a]),
              fingerprints: index,
              onClose: () {},
              onSwap: () {},
              onMenu: (_, _) {},
              onTest: (_, _) => fail('incomplete'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('compare-pass-1')), findsNothing);
      expect(find.byKey(const ValueKey('verify-positive-')), findsNothing);
      expect(find.text('未知'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'gallery A/B, cancel then confirm exactly one mock trial, show A/C',
    (tester) async {
      HttpOverrides.global = _LocalFixtureHttp();
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1560, 1020);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => HttpOverrides.global = null);
      final dir = Directory.systemTemp.createTempSync('wb-compare-');
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      addTearDown(() async {
        await server.close();
        try {
          await dir.delete(recursive: true);
        } on FileSystemException catch (e) {
          if (!Platform.isWindows || e.osError?.errorCode != 32) rethrow;
        }
      });
      final store = ComfyUIWorkbenchStore(dir, defaultServerUrl: server.url);
      final tasks = ComfyUIGenerationStore(store.taskDirectory);
      const a = '00000000-0000-4000-8000-000000000001';
      const b = '00000000-0000-4000-8000-000000000002';
      await tester.runAsync(() async {
        for (final id in [a, b]) {
          final p = ComfyUITextToImageParameters(
            checkpoint: 'base.safetensors',
            positive: id == a ? 'red sky' : 'blue sky',
            width: 64,
            height: 64,
            seed: id == a ? 42 : 71,
            loras: const [ComfyUILora(name: 'first.safetensors')],
          );
          final r = record(id, endpoint: server.url, params: p);
          await tasks.write(r);
          await tasks.saveImage(id, Uint8List.fromList(server.png));
        }
      });
      server.onSubmit = (id, _) async => server.complete(id);
      Finder key(String value) => find.byKey(ValueKey(value));
      Future<void> until(bool Function() ready, String what) async {
        final deadline = DateTime.now().add(
          Duration(seconds: what == 'lab completion' ? 45 : 12),
        );
        while (!ready() && DateTime.now().isBefore(deadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump(
            Duration(milliseconds: what == 'lab completion' ? 180 : 30),
          );
        }
        expect(
          ready(),
          isTrue,
          reason:
              '$what · ${server.posts.length} · ${tester.widgetList<Text>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text))).map((t) => t.data).toList()}',
        );
      }

      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }

      Future<void> menu(String id, String label) async {
        final item = key('workbench-gallery-select-$id');
        await until(() => item.evaluate().isNotEmpty, 'tile $id');
        await tester.tap(
          item,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        await tap(find.text(label));
      }

      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('zh')),
      );
      await until(
        () => key('workbench-open-generation-tab').evaluate().isNotEmpty,
        'rail',
      );
      await tester.tap(key('workbench-open-generation-tab'));
      await until(
        () =>
            key('workbench-generate').evaluate().isNotEmpty &&
            tester.widget<FilledButton>(key('workbench-generate')).onPressed !=
                null,
        'connection',
      );
      await tester.tap(key('workbench-gallery-tab'));
      await menu(a, '设为对比基准 A');
      await menu(b, '与基准 A 对比');
      expect(key('workbench-history-compare'), findsOneWidget);
      await tap(key('verify-positive-'));
      expect(key('compare-confirm'), findsOneWidget);
      await tap(find.text('取消').last);
      expect(server.posts, isEmpty);
      await tap(key('verify-positive-'));
      await tester.tap(key('compare-confirm'));
      await until(() => server.posts.isNotEmpty, 'submission');
      final graph = server.posts.single['prompt'] as Map;
      expect(graph['5']['inputs']['seed'], 42);
      expect(graph['2']['inputs']['text'], 'blue sky');
      await until(() {
        final surface = find.byType(WorkbenchHistoryComparison);
        return surface.evaluate().isNotEmpty &&
            tester
                    .widget<WorkbenchHistoryComparison>(surface)
                    .b
                    .selected
                    .taskId !=
                b;
      }, 'automatic result comparison');
      final pair = tester.widget<WorkbenchHistoryComparison>(
        find.byType(WorkbenchHistoryComparison),
      );
      expect(pair.a.selected.taskId, a);
      expect(pair.b.selected.parameters.seed, 42);
      expect(pair.b.selected.parameters.positive, 'blue sky');
      expect(server.posts, hasLength(1));
      await tap(key('compare-close'));
      await tap(key('workbench-gallery-tab'));
      await menu(a, 'LoRA 实验室');
      for (var i = 0; i < 20; i++) {
        await tap(find.text('开始生成 · 4'));
        if (find.text('请等待队列空闲并连接原服务器。').evaluate().isEmpty) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
      }
      expect(find.text('请等待队列空闲并连接原服务器。'), findsNothing);
      await until(
        () => find.text('存入 LoRA 档案').evaluate().isNotEmpty,
        'lab completion',
      );
      expect(server.posts, hasLength(5));
      final strengths = <double?>[];
      for (final post in server.posts.skip(1)) {
        final graph = post['prompt'] as Map;
        expect(graph['5']['inputs']['seed'], 42);
        expect(graph['2']['inputs']['text'], 'red sky');
        final loader = graph.values
            .where((n) => n['class_type'] == 'LoraLoader')
            .singleOrNull;
        strengths.add(loader?['inputs']['strength_model'] as double?);
      }
      expect(strengths, [null, .25, .5, .75]);
      await tap(find.text('存入 LoRA 档案'));
      await until(() => find.text('已保存').evaluate().isNotEmpty, 'lab archive');
      await tap(find.text('关闭').last);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
    },
  );
}
