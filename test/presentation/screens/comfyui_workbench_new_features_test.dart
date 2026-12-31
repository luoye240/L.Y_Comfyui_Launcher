import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_preferences.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {}

/// Upstream sampler is node '20' (even though numeric ID > downstream node '5')
/// so topological order must yield ['20', '5'] -> K1='20', K2='5'.
WorkflowTemplate _dualSamplerWorkflow() => const WorkflowTemplate(
  id: 'workflow-00000000-0000-4000-8000-0000000000aa',
  version: '1',
  name: 'moss基础（无加速）',
  description: '',
  workflowJson: {
    '1': {
      'class_type': 'CheckpointLoaderSimple',
      'inputs': {'ckpt_name': 'moss_base.safetensors'},
    },
    '2': {
      'class_type': 'CLIPTextEncode',
      'inputs': {
        'text': '',
        'clip': ['1', 1],
      },
    },
    '3': {
      'class_type': 'CLIPTextEncode',
      'inputs': {
        'text': '',
        'clip': ['1', 1],
      },
    },
    '4': {
      'class_type': 'EmptyLatentImage',
      'inputs': {'width': 1024, 'height': 1024, 'batch_size': 1},
    },
    '20': {
      'class_type': 'KSampler',
      '_meta': {'title': '一采主采样器'},
      'inputs': {
        'model': ['1', 0],
        'positive': ['2', 0],
        'negative': ['3', 0],
        'latent_image': ['4', 0],
        'seed': 101,
        'steps': 20,
        'cfg': 4.0,
        'sampler_name': 'euler',
        'scheduler': 'simple',
        'denoise': 1.0,
      },
    },
    '5': {
      'class_type': 'KSampler',
      '_meta': {'title': '二采细化采样器'},
      'inputs': {
        'model': ['1', 0],
        'positive': ['2', 0],
        'negative': ['3', 0],
        'latent_image': ['20', 0],
        'seed': 202,
        'steps': 8,
        'cfg': 1.5,
        'sampler_name': 'er_sde',
        'scheduler': 'normal',
        'denoise': 0.45,
      },
    },
    '6': {
      'class_type': 'VAEDecode',
      'inputs': {
        'samples': ['5', 0],
        'vae': ['1', 2],
      },
    },
    '7': {
      'class_type': 'SaveImage',
      'inputs': {
        'images': ['6', 0],
        'filename_prefix': 'moss',
      },
    },
  },
  slots: [
    WorkflowSlot(
      id: 'positive',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.string,
      nodeId: '2',
      field: 'text',
      label: 'Positive',
      defaultValue: '',
    ),
    WorkflowSlot(
      id: 'negative',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.string,
      nodeId: '3',
      field: 'text',
      label: 'Negative',
      defaultValue: '',
    ),
    WorkflowSlot(
      id: 'width',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.integer,
      nodeId: '4',
      field: 'width',
      label: 'Width',
      min: 64,
      max: 4096,
      step: 16,
      defaultValue: 1024,
    ),
    WorkflowSlot(
      id: 'height',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.integer,
      nodeId: '4',
      field: 'height',
      label: 'Height',
      min: 64,
      max: 4096,
      step: 16,
      defaultValue: 1024,
    ),
    WorkflowSlot(
      id: 'steps',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.integer,
      nodeId: '20',
      field: 'steps',
      label: 'Steps',
      min: 1,
      max: 100,
      step: 1,
      defaultValue: 20,
    ),
    WorkflowSlot(
      id: 'cfg',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.number,
      nodeId: '20',
      field: 'cfg',
      label: 'CFG',
      min: 0.0,
      max: 20.0,
      step: 0.1,
      defaultValue: 4.0,
    ),
    WorkflowSlot(
      id: 'seed',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.integer,
      nodeId: '20',
      field: 'seed',
      label: 'Seed',
      defaultValue: 101,
    ),
    WorkflowSlot(
      id: 'sampler',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.choice,
      nodeId: '20',
      field: 'sampler_name',
      label: 'Sampler',
      choices: ['euler', 'er_sde'],
      defaultValue: 'euler',
    ),
    WorkflowSlot(
      id: 'scheduler',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.choice,
      nodeId: '20',
      field: 'scheduler',
      label: 'Scheduler',
      choices: ['simple', 'normal'],
      defaultValue: 'simple',
    ),
    WorkflowSlot(
      id: 'output',
      direction: SlotDirection.output,
      dataType: SlotDataType.image,
      nodeId: '7',
      field: 'images',
      label: 'Output',
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'comfyUIOrderedSamplerNodes orders samplers topologically and build applies overrides',
    () {
      final wf = _dualSamplerWorkflow();
      final ordered = comfyUIOrderedSamplerNodes(wf.workflowJson, '7');
      expect(ordered.map((s) => s.nodeId).toList(), ['20', '5']);
      expect(ordered[0].label, '一采主采样器');
      expect(ordered[1].label, '二采细化采样器');

      final params = ComfyUITextToImageParameters(
        importedWorkflow: wf,
        positive: '1girl',
        width: 1920,
        height: 832,
        steps: 12,
        cfg: 1.5,
        seed: 999,
        sampler: 'er_sde',
        scheduler: 'normal',
        samplerOverrides: const {
          '20': {
            'steps': 24,
            'cfg': 3.5,
            'seed': 777,
            'sampler': 'euler',
            'scheduler': 'simple',
          },
          '5': {
            'steps': 12,
            'cfg': 1.5,
            'seed': 999,
            'sampler': 'er_sde',
            'scheduler': 'normal',
          },
        },
      );
      final compiled = ComfyUITextToImage.build(params);
      expect(compiled['20']['inputs']['steps'], 24);
      expect(compiled['20']['inputs']['seed'], 777);
      expect(compiled['5']['inputs']['steps'], 12);
      expect(compiled['5']['inputs']['seed'], 999);
      expect(compiled['5']['inputs']['sampler_name'], 'er_sde');
    },
  );

  testWidgets(
    'presets 1920x832/832x1920, KSampler switcher, LoRA link, and history duration bubble work together',
    (tester) async {
      HttpOverrides.global = _LocalHttp();
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 1050);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => HttpOverrides.global = null);

      final directory = Directory.systemTemp.createTempSync(
        'new-features-test-',
      );
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      server.nodes['CheckpointLoaderSimple']!['ckpt_name'] = [
        ['moss_base.safetensors'],
      ];
      server.nodes['KSampler'] = {
        'sampler_name': [
          ['euler', 'er_sde'],
        ],
        'scheduler': [
          ['simple', 'normal'],
        ],
      };
      server.png = image.encodePng(image.Image(width: 64, height: 64));
      addTearDown(() async {
        await server.close();
        try {
          await directory.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
      });

      final store = ComfyUIWorkbenchStore(
        directory,
        defaultServerUrl: server.url,
      );
      final wf = _dualSamplerWorkflow();
      await tester.runAsync(() async {
        await store.saveWorkflow(ComfyUIWorkbenchWorkflow(wf, Uint8List(0)));
      });

      final submittedIds = <String>[];
      server.onSubmit = (id, _) async {
        submittedIds.add(id);
      };

      Future<void> until(bool Function() condition) async {
        final deadline = DateTime.now().add(const Duration(seconds: 12));
        while (!condition() && DateTime.now().isBefore(deadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(condition(), isTrue);
      }

      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('zh')),
      );
      await until(
        () => find
            .byKey(const ValueKey('workbench-open-generation-tab'))
            .evaluate()
            .isNotEmpty,
      );
      await tester.tap(
        find.byKey(const ValueKey('workbench-open-generation-tab')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await until(
        () =>
            find
                .byKey(const ValueKey('workbench-generate'))
                .evaluate()
                .isNotEmpty &&
            tester
                    .widget<FilledButton>(
                      find.byKey(const ValueKey('workbench-generate')),
                    )
                    .onPressed !=
                null,
      );

      // Select dual-sampler workflow
      await tester.tap(find.byKey(const ValueKey('workbench-workflow')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('moss基础（无加速） · v1').last);
      await tester.pumpAndSettle();

      // 1. Check 1920x832 and 832x1920 size presets
      await tester.tap(find.byKey(const ValueKey('workbench-size-1920-832')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workbench-image-dimensions')),
          matching: find.text('1920'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('workbench-size-832-1920')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workbench-image-dimensions')),
          matching: find.text('832'),
        ),
        findsOneWidget,
      );

      // 2. Check Multi-KSampler switcher (starts on K1, switch to K2, change steps, submit)
      expect(
        find.byKey(const ValueKey('workbench-sampler-switch')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workbench-sampler-switch')),
          matching: find.text('K1'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('workbench-sampler-switch')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workbench-sampler-switch')),
          matching: find.text('K2'),
        ),
        findsOneWidget,
      );

      // Open sampling drawer & edit K2 steps to 14
      await tester.tap(find.byKey(const ValueKey('workbench-sampling-toggle')));
      await tester.pumpAndSettle();
      final stepsField = find.widgetWithText(TextField, '8').first;
      await tester.enterText(stepsField, '14');
      await tester.pumpAndSettle();

      // Close drawer by tapping summary toggle, then submit
      await tester.tap(find.byKey(const ValueKey('workbench-sampling-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('workbench-positive')),
        'moss dual ksampler test',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('workbench-generate')));
      await until(() => server.posts.length == 1 && submittedIds.length == 1);
      await tester.runAsync(() async => server.complete(submittedIds[0]));

      // Verify both K1 and K2 retained their distinct steps
      final prompt = server.posts[0]['prompt'] as Map<String, dynamic>;
      expect(prompt['20']['inputs']['steps'], 20);
      expect(prompt['5']['inputs']['steps'], 14);
      expect(prompt['4']['inputs']['width'], 832);
      expect(prompt['4']['inputs']['height'], 1920);

      // 3. Check history duration pill renders inside left-drawer History tab once completed
      await tester.tap(
        find.byKey(const ValueKey('workbench-left-tab-history')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final durationBadge = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith(
              'workbench-history-duration-',
            ),
      );
      await until(() => durationBadge.evaluate().isNotEmpty);
      expect(durationBadge, findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
    },
  );

  testWidgets('LoRA link icon syncs CLIP weight with model weight changes', (
    tester,
  ) async {
    HttpOverrides.global = _LocalHttp();
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 1050);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => HttpOverrides.global = null);

    final directory = Directory.systemTemp.createTempSync('lora-link-test-');
    final server = (await tester.runAsync(ComfyUITestFixture.start))!;
    server.nodes['CheckpointLoaderSimple']!['ckpt_name'] = [
      ['moss_base.safetensors'],
    ];
    server.nodes['LoraLoader'] = {
      'lora_name': [
        ['style.safetensors'],
      ],
    };
    addTearDown(() async {
      await server.close();
      try {
        await directory.delete(recursive: true);
      } on FileSystemException catch (error) {
        if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
      }
    });

    final store = ComfyUIWorkbenchStore(
      directory,
      defaultServerUrl: server.url,
    );
    const loraWf = WorkflowTemplate(
      id: 'workflow-00000000-0000-4000-8000-0000000000bb',
      version: '1',
      name: 'moss-lora-link-test',
      description: '',
      workflowJson: {
        '1': {
          'class_type': 'CheckpointLoaderSimple',
          'inputs': {'ckpt_name': 'moss_base.safetensors'},
        },
        '8': {
          'class_type': 'Lora Loader (LoraManager)',
          'inputs': {
            'model': ['1', 0],
            'clip': ['1', 1],
            'loras': [
              {
                'name': 'style.safetensors',
                'strength': 0.8,
                'clipStrength': 0.5,
                'active': true,
              },
            ],
          },
        },
        '2': {
          'class_type': 'CLIPTextEncode',
          'inputs': {
            'text': '',
            'clip': ['8', 1],
          },
        },
        '3': {
          'class_type': 'CLIPTextEncode',
          'inputs': {
            'text': '',
            'clip': ['8', 1],
          },
        },
        '4': {
          'class_type': 'EmptyLatentImage',
          'inputs': {'width': 1024, 'height': 1024, 'batch_size': 1},
        },
        '5': {
          'class_type': 'KSampler',
          'inputs': {
            'model': ['8', 0],
            'positive': ['2', 0],
            'negative': ['3', 0],
            'latent_image': ['4', 0],
            'seed': 11,
            'steps': 20,
            'cfg': 4.0,
            'sampler_name': 'euler',
            'scheduler': 'simple',
            'denoise': 1.0,
          },
        },
        '6': {
          'class_type': 'VAEDecode',
          'inputs': {
            'samples': ['5', 0],
            'vae': ['1', 2],
          },
        },
        '7': {
          'class_type': 'SaveImage',
          'inputs': {
            'images': ['6', 0],
            'filename_prefix': 'lora_test',
          },
        },
      },
      slots: [
        WorkflowSlot(
          id: 'positive',
          direction: SlotDirection.parameter,
          dataType: SlotDataType.string,
          nodeId: '2',
          field: 'text',
          label: 'Positive',
          defaultValue: '',
        ),
        WorkflowSlot(
          id: 'output',
          direction: SlotDirection.output,
          dataType: SlotDataType.image,
          nodeId: '7',
          field: 'images',
          label: 'Output',
        ),
      ],
    );
    await tester.runAsync(() async {
      await store.saveWorkflow(ComfyUIWorkbenchWorkflow(loraWf, Uint8List(0)));
    });

    Future<void> until(bool Function() condition) async {
      final deadline = DateTime.now().add(const Duration(seconds: 12));
      while (!condition() && DateTime.now().isBefore(deadline)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(condition(), isTrue);
    }

    final workbenchKey = GlobalKey<ComfyUIWorkbenchState>();
    await tester.pumpWidget(
      ComfyUIWorkbenchApp(
        store: store,
        workbenchKey: workbenchKey,
        locale: const Locale('zh'),
      ),
    );
    await until(
      () => find
          .byKey(const ValueKey('workbench-open-generation-tab'))
          .evaluate()
          .isNotEmpty,
    );
    await tester.tap(
      find.byKey(const ValueKey('workbench-open-generation-tab')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await until(
      () =>
          find
              .byKey(const ValueKey('workbench-generate'))
              .evaluate()
              .isNotEmpty &&
          tester
                  .widget<FilledButton>(
                    find.byKey(const ValueKey('workbench-generate')),
                  )
                  .onPressed !=
              null,
    );

    await tester.tap(find.byKey(const ValueKey('workbench-workflow')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('moss-lora-link-test · v1').last);
    await tester.pumpAndSettle();

    final linkFinder = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key as ValueKey<String>).value.startsWith(
            'workbench-workflow-lora-link-',
          ),
    );
    await until(() => linkFinder.evaluate().isNotEmpty);

    // Default state is linked (Icons.link), initial workflow values 0.80 / 0.50 stay intact until edited
    expect(
      find.descendant(of: linkFinder.first, matching: find.byIcon(Icons.link)),
      findsOneWidget,
    );
    expect(find.text('0.80'), findsOneWidget);
    expect(find.text('0.50'), findsOneWidget);

    // Edit Model weight to 0.45 while default-linked -> CLIP weight follows to 0.45
    await tester.tap(find.text('0.80').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('workbench-workflow-lora-number')),
      '0.45',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(FilledButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('0.45'), findsNWidgets(2));

    // Unlink -> icon changes to Icons.link_off
    await tester.tap(linkFinder.first);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: linkFinder.first,
        matching: find.byIcon(Icons.link_off),
      ),
      findsOneWidget,
    );

    // Close and reopen workbench -> verify unlinked setting & weights persist across restart
    var stopped = false;
    workbenchKey.currentState!.stopTracking().then((_) => stopped = true);
    await until(() => stopped);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));

    final reopenedKey = GlobalKey<ComfyUIWorkbenchState>();
    await tester.pumpWidget(
      ComfyUIWorkbenchApp(
        store: store,
        workbenchKey: reopenedKey,
        locale: const Locale('zh'),
      ),
    );
    final reopen = find.byKey(const ValueKey('workbench-open-generation-tab'));
    await until(
      () =>
          reopen.evaluate().isNotEmpty ||
          find
              .byKey(const ValueKey('workbench-generate'))
              .evaluate()
              .isNotEmpty,
    );
    if (reopen.evaluate().isNotEmpty) await tester.tap(reopen);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await until(() => linkFinder.evaluate().isNotEmpty);
    expect(
      find.descendant(
        of: linkFinder.first,
        matching: find.byIcon(Icons.link_off),
      ),
      findsOneWidget,
    );

    // Edit Model weight to 0.70 while unlinked -> CLIP stays 0.45
    await tester.tap(find.text('0.45').first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('workbench-workflow-lora-number')),
      '0.70',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(FilledButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('0.70'), findsOneWidget);
    expect(find.text('0.45'), findsOneWidget);

    // Re-link -> syncs CLIP back to 0.70
    await tester.tap(linkFinder.first);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: linkFinder.first, matching: find.byIcon(Icons.link)),
      findsOneWidget,
    );
    expect(find.text('0.70'), findsNWidgets(2));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
    'LoRA picker pins favorites and persists folder/sort; anchored negative block card uses red border and frozen row; multi-queue lets user switch between history and live canvas',
    (tester) async {
      HttpOverrides.global = _LocalHttp();
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => HttpOverrides.global = null);

      const prefs = ComfyUIWorkbenchPreferences();
      final prefRoundTrip = ComfyUIWorkbenchPreferences.fromJson(
        prefs
            .copyWith(
              loraFavoriteIds: ['Styles/zeta_style'],
              loraPickerFolder: 'Styles',
              loraPickerSortLatest: true,
              promptBlockCardSize: 180,
            )
            .toJson(),
      );
      expect(prefRoundTrip.loraFavoriteIds, ['Styles/zeta_style']);
      expect(prefRoundTrip.loraPickerFolder, 'Styles');
      expect(prefRoundTrip.loraPickerSortLatest, isTrue);
      expect(prefRoundTrip.promptBlockCardSize, 180);

      final dir = Directory.systemTemp.createTempSync('wb-enhancements-');
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      addTearDown(() async {
        await server.close();
        try {
          await dir.delete(recursive: true);
        } on FileSystemException catch (e) {
          if (!Platform.isWindows || e.osError?.errorCode != 32) rethrow;
        }
      });

      final pngBytes = Uint8List.fromList(
        image.encodePng(image.Image(width: 64, height: 64)),
      );
      server.png = pngBytes;
      server.nodes['CheckpointLoaderSimple']!['ckpt_name'] = [
        ['moss_base.safetensors'],
      ];
      server.nodes['KSampler'] = {
        'sampler_name': [
          ['euler', 'er_sde'],
        ],
        'scheduler': [
          ['simple', 'normal'],
        ],
      };
      (server.nodes['LoraLoader']!['lora_name'][0] as List)
        ..clear()
        ..addAll(<String>[
          'Styles/alpha_lora.safetensors',
          'Styles/zeta_lora.safetensors',
          'Char/hero_lora.safetensors',
        ]);
      server.loraMetadata.addAll([
        {
          'folder': 'Styles',
          'file_path': '/lib/Styles/alpha_lora.safetensors',
          'file_name': 'alpha_lora',
          'model_name': 'Alpha Style',
          'updated_at': 200,
        },
        {
          'folder': 'Styles',
          'file_path': '/lib/Styles/zeta_lora.safetensors',
          'file_name': 'zeta_lora',
          'model_name': 'Zeta Style',
          'updated_at': 100,
        },
      ]);

      final store = ComfyUIWorkbenchStore(dir, defaultServerUrl: server.url);
      final wf = _dualSamplerWorkflow();
      await tester.runAsync(() async {
        await store.saveBlockOrganization({
          'groups': [
            {'id': 'g', 'name': '人物'},
            {'id': 'hands', 'name': '手部', 'parent': 'g'},
          ],
        });
        await store.saveWorkflow(ComfyUIWorkbenchWorkflow(wf, Uint8List(0)));
        await store.save(
          ComfyUIWorkbenchSettings(
            serverUrl: server.url,
            selectedWorkflow: comfyUIWorkflowKey(wf),
          ),
        );
      });

      final submitted = <String>[];
      server.onSubmit = (id, _) async => submitted.add(id);

      Future<void> until(bool Function() cond) async {
        final deadline = DateTime.now().add(const Duration(seconds: 12));
        while (!cond() && DateTime.now().isBefore(deadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(cond(), isTrue);
      }

      // Session 1: LoRA picker favorite pin + folder/sort persistence + negative card + frozen row
      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('zh')),
      );
      await until(
        () => find
            .byKey(const ValueKey('workbench-open-generation-tab'))
            .evaluate()
            .isNotEmpty,
      );
      await tester.tap(
        find.byKey(const ValueKey('workbench-open-generation-tab')),
      );
      await tester.pump();
      await until(
        () =>
            find
                .byKey(const ValueKey('workbench-add-lora'))
                .evaluate()
                .isNotEmpty &&
            tester
                    .widget<IconButton>(
                      find.byKey(const ValueKey('workbench-add-lora')),
                    )
                    .onPressed !=
                null,
      );

      // Open Add LoRA modal, switch folder to Styles, toggle sort to Latest, favorite Zeta
      await tester.tap(find.byKey(const ValueKey('workbench-add-lora')));
      await until(() => find.text('Zeta Style').evaluate().isNotEmpty);
      await tester.tap(
        find.byKey(const ValueKey('workbench-lora-folder-Styles')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('最新排序'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const ValueKey('workbench-lora-fav-Styles/zeta_lora.safetensors'),
        ),
      );
      await tester.pumpAndSettle();

      // Favorited Zeta must stay before Alpha even when sorted by Latest (Alpha=200 > Zeta=100)
      final zetaPos = tester.getTopLeft(find.text('Zeta Style'));
      final alphaPos = tester.getTopLeft(find.text('Alpha Style'));
      expect(
        zetaPos.dy < alphaPos.dy ||
            (zetaPos.dy == alphaPos.dy && zetaPos.dx < alphaPos.dx),
        isTrue,
      );

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      // Open anchored Prompt Blocks popover on Negative tab & verify red border card + frozen row
      await tester.tap(
        find.byKey(const ValueKey('workbench-prompt-tab-negative')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workbench-blocks-prompt')));
      await until(
        () =>
            find
                .byKey(const ValueKey('workbench-block-new'))
                .evaluate()
                .isNotEmpty &&
            tester
                    .widget<FilledButton>(
                      find.byKey(const ValueKey('workbench-block-new')),
                    )
                    .onPressed !=
                null,
      );
      Future<void> filterBlocks(String name) async {
        await tester.tap(find.byKey(const ValueKey('block-folder-filter')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(name).last);
        await tester.pumpAndSettle();
      }

      await filterBlocks('人物 / 手部');
      await tester.tap(find.byKey(const ValueKey('workbench-block-new')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(
        find.byKey(const ValueKey('workbench-block-text')),
        'lowres, bad hands',
      );
      await tester.enterText(
        find.byKey(const ValueKey('workbench-block-name')),
        '防崩坏红边卡片',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workbench-block-save')));
      final surfaceFinder = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith(
              'workbench-block-surface-',
            ),
      );
      await until(
        () =>
            find.byType(AlertDialog).evaluate().isEmpty &&
            surfaceFinder.evaluate().isNotEmpty,
      );

      String? savedFolder;
      store.loadPromptBlocks().then((storedBlocks) {
        savedFolder = storedBlocks.firstWhere((b) => b.name == '防崩坏红边卡片').folder ?? '';
      });
      await until(() => savedFolder != null);
      expect(savedFolder, 'hands');
      await filterBlocks('未分类');
      expect(surfaceFinder, findsNothing);
      await filterBlocks('人物');
      expect(surfaceFinder, findsOneWidget);
      // Negative card border must be red (#EF4444)
      final cardMaterial = tester.widget<Material>(surfaceFinder.first);
      final shape = cardMaterial.shape as RoundedRectangleBorder;
      expect(shape.side.color, const Color(0xFFEF4444));

      // Adjust card size slider
      final slider = find.byKey(const ValueKey('workbench-block-card-size'));
      await tester.drag(slider, const Offset(20, 0));
      await tester.pumpAndSettle();

      // Click card to pin to frozen row
      await tester.tap(find.text('防崩坏红边卡片'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('workbench-frozen-pill-0')),
        findsOneWidget,
      );

      // Multi-queue history & canvas switching: complete Task 1, then run Task 2 + queue Task 3
      await tester.tap(
        find.byKey(const ValueKey('workbench-prompt-tab-positive')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('workbench-positive')),
        'first finished scene',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workbench-generate')));
      await until(() => submitted.length == 1);
      await tester.runAsync(() async => server.complete(submitted[0]));
      await tester.tap(
        find.byKey(const ValueKey('workbench-center-tab-canvas')),
      );
      await tester.pump();
      await until(
        () => find
            .byKey(const ValueKey('workbench-result-image'))
            .evaluate()
            .isNotEmpty,
      );

      // Start Task 2 (stays running) & Task 3 (queued)
      await tester.enterText(
        find.byKey(const ValueKey('workbench-positive')),
        'second running scene',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workbench-generate')));
      await until(() => submitted.length == 2);

      await tester.enterText(
        find.byKey(const ValueKey('workbench-positive')),
        'third queued scene',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workbench-generate')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Open History tab: running Task 2 ('进行中'), queued Task 3 ('排队中'), and completed Task 1 must all show
      await tester.tap(
        find.byKey(const ValueKey('workbench-left-tab-history')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('进行中'), findsWidgets);
      expect(find.textContaining('排队中'), findsWidgets);

      // Clicking completed Task 1 switches canvas away from running Task 2 to historical result
      await tester.tap(
        find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key as ValueKey<String>).value.startsWith(
                    'workbench-history-duration-',
                  ),
            )
            .first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.byKey(const ValueKey('workbench-result-image')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-canvas-return-live')),
        findsOneWidget,
      );

      // Clicking return-live jumps back to active running canvas
      await tester.tap(
        find.byKey(const ValueKey('workbench-canvas-return-live')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.byKey(const ValueKey('workbench-canvas-return-live')),
        findsNothing,
      );

      // Finish active tasks cleanly before tearing down
      await tester.runAsync(() async => server.complete(submitted[1]));
      await until(() => submitted.length == 3);
      await tester.runAsync(() async => server.complete(submitted[2]));
      await until(
        () =>
            find.textContaining('进行中').evaluate().isEmpty &&
            find.textContaining('排队中').evaluate().isEmpty,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));

      // Session 2: relaunch with same store and verify LoRA picker memory + favorites persisted
      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('zh')),
      );
      final reopen = find.byKey(
        const ValueKey('workbench-open-generation-tab'),
      );
      await until(
        () =>
            reopen.evaluate().isNotEmpty ||
            find
                .byKey(const ValueKey('workbench-generate'))
                .evaluate()
                .isNotEmpty,
      );
      if (reopen.evaluate().isNotEmpty) await tester.tap(reopen);
      await until(
        () =>
            find
                .byKey(const ValueKey('workbench-add-lora'))
                .evaluate()
                .isNotEmpty &&
            tester
                    .widget<IconButton>(
                      find.byKey(const ValueKey('workbench-add-lora')),
                    )
                    .onPressed !=
                null,
      );
      await tester.tap(find.byKey(const ValueKey('workbench-add-lora')));
      await until(() => find.text('Zeta Style').evaluate().isNotEmpty);

      // Still inside Styles folder & Zeta remains pinned above Alpha
      expect(find.text('Zeta Style'), findsOneWidget);
      expect(find.text('hero_lora.safetensors'), findsNothing);
      final zetaPos2 = tester.getTopLeft(find.text('Zeta Style'));
      final alphaPos2 = tester.getTopLeft(find.text('Alpha Style'));
      expect(
        zetaPos2.dy < alphaPos2.dy ||
            (zetaPos2.dy == alphaPos2.dy && zetaPos2.dx < alphaPos2.dx),
        isTrue,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
    },
  );
}
