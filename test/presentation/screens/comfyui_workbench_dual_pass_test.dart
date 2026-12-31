import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';

import 'package:nai_launcher/penna/ui/features/studio/prompt_pane.dart';
import 'package:nai_launcher/penna/ui/features/studio/studio_view_model.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..idleTimeout = Duration.zero;
}

WorkflowTemplate _txt2imgWorkflow(String id, String name) => WorkflowTemplate(
  id: id,
  version: '1',
  name: name,
  description: '',
  workflowJson: const {
    '1': {
      'class_type': 'CheckpointLoaderSimple',
      'inputs': {'ckpt_name': 'base.safetensors'},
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
      'inputs': {'width': 512, 'height': 512, 'batch_size': 1},
    },
    '5': {
      'class_type': 'KSampler',
      'inputs': {
        'model': ['1', 0],
        'positive': ['2', 0],
        'negative': ['3', 0],
        'latent_image': ['4', 0],
        'seed': 11,
        'steps': 20,
        'cfg': 7.0,
        'sampler_name': 'euler',
        'scheduler': 'normal',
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
        'filename_prefix': 'pass1',
      },
    },
  },
  slots: const [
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
      max: 2048,
      step: 8,
      defaultValue: 512,
    ),
    WorkflowSlot(
      id: 'height',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.integer,
      nodeId: '4',
      field: 'height',
      label: 'Height',
      min: 64,
      max: 2048,
      step: 8,
      defaultValue: 512,
    ),
    WorkflowSlot(
      id: 'seed',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.integer,
      nodeId: '5',
      field: 'seed',
      label: 'Seed',
      defaultValue: 11,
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

WorkflowTemplate _img2imgWorkflow(String id, String name) => WorkflowTemplate(
  id: id,
  version: '1',
  name: name,
  description: '',
  workflowJson: const {
    '1': {
      'class_type': 'CheckpointLoaderSimple',
      'inputs': {'ckpt_name': 'krea2.safetensors'},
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
    '8': {
      'class_type': 'LoadImage',
      'inputs': {'image': 'default.png'},
    },
    '9': {
      'class_type': 'VAEEncode',
      'inputs': {
        'pixels': ['8', 0],
        'vae': ['1', 2],
      },
    },
    '5': {
      'class_type': 'KSampler',
      'inputs': {
        'model': ['1', 0],
        'positive': ['2', 0],
        'negative': ['3', 0],
        'latent_image': ['9', 0],
        'seed': 22,
        'steps': 8,
        'cfg': 1.0,
        'sampler_name': 'euler',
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
        'filename_prefix': 'pass2',
      },
    },
  },
  slots: const [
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
      id: 'reference_1',
      direction: SlotDirection.input,
      dataType: SlotDataType.image,
      nodeId: '8',
      field: 'image',
      label: 'Load Image',
    ),
    WorkflowSlot(
      id: 'seed',
      direction: SlotDirection.parameter,
      dataType: SlotDataType.integer,
      nodeId: '5',
      field: 'seed',
      label: 'Seed',
      defaultValue: 22,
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

  testWidgets(
    'dual-pass chains 一采moss工作流测试 into 二采krea2 with stacked deck, same-prompt toggle, and split canvas compare',
    (tester) async {
      HttpOverrides.global = _LocalHttp();
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 1050);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => HttpOverrides.global = null);

      final directory = Directory.systemTemp.createTempSync('dual-pass-test-');
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      server.nodes['CheckpointLoaderSimple']!['ckpt_name'] = [
        ['base.safetensors', 'moss.safetensors', 'krea2.safetensors'],
      ];
      server.nodes['LoadImage'] = {
        'image': [
          ['default.png'],
        ],
      };
      server.nodes['VAEEncode'] = {};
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
      final moss = _txt2imgWorkflow(
        'workflow-00000000-0000-4000-8000-000000000001',
        '一采moss工作流测试',
      );
      final krea2 = _img2imgWorkflow(
        'workflow-00000000-0000-4000-8000-000000000002',
        '二采krea2',
      );
      await tester.runAsync(() async {
        await store.saveWorkflow(ComfyUIWorkbenchWorkflow(moss, Uint8List(0)));
        await store.saveWorkflow(ComfyUIWorkbenchWorkflow(krea2, Uint8List(0)));
        await store.save(ComfyUIWorkbenchSettings(serverUrl: server.url));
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
      final opener = find.byKey(
        const ValueKey('workbench-open-generation-tab'),
      );
      await until(
        () =>
            opener.evaluate().isNotEmpty ||
            find
                .byKey(const ValueKey('workbench-generate'))
                .evaluate()
                .isNotEmpty,
      );
      if (opener.evaluate().isNotEmpty) await tester.tap(opener);
      await tester.pump();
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

      // Enable dual-pass mode
      await tester.tap(
        find.byKey(const ValueKey('workbench-dual-pass-toggle')),
      );
      await tester.pumpAndSettle();

      // Choose 一采moss工作流测试 for Pass 1
      await tester.tap(find.byKey(const ValueKey('workbench-workflow')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('一采moss工作流测试 · v1').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('workbench-positive')),
        'moss base anime portrait',
      );
      await tester.pumpAndSettle();

      // Switch to Pass 2 via the staggered stacked card tab
      await tester.tap(find.byKey(const ValueKey('workbench-pass-tab-1')));
      await tester.pumpAndSettle();

      // Choose 二采krea2 for Pass 2
      await tester.tap(find.byKey(const ValueKey('workbench-workflow')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('二采krea2 · v1').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('workbench-positive')),
        'krea2 refined texture lighting',
      );
      await tester.pumpAndSettle();

      // Switch back to Pass 1 via staggered stacked card tab and verify independent prompt
      await tester.tap(find.byKey(const ValueKey('workbench-pass-tab-0')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('workbench-positive')))
            .controller!
            .text,
        'moss base anime portrait',
      );

      // Generate! Should run Pass 1 (moss), upload its output, then run Pass 2 (krea2)
      await tester.tap(find.byKey(const ValueKey('workbench-generate')));
      await until(() => server.posts.length == 1 && submittedIds.length == 1);
      await tester.runAsync(() async => server.complete(submittedIds[0]));
      await until(() => server.posts.length == 2 && submittedIds.length == 2);
      await tester.runAsync(() async => server.complete(submittedIds[1]));
      await tester.tap(
        find.byKey(const ValueKey('workbench-center-tab-canvas')),
      );
      await tester.pump();
      await until(
        () => find
            .byKey(const ValueKey('workbench-dual-canvas'))
            .evaluate()
            .isNotEmpty,
      );

      final pass1Prompt = server.posts[0]['prompt'] as Map<String, dynamic>;
      final pass2Prompt = server.posts[1]['prompt'] as Map<String, dynamic>;
      expect(pass1Prompt['2']['inputs']['text'], 'moss base anime portrait');
      expect(
        pass2Prompt['2']['inputs']['text'],
        'krea2 refined texture lighting',
      );
      expect(server.uploadedNames, isNotEmpty);
      expect(pass2Prompt['8']['inputs']['image'], server.uploadedNames.last);

      // Verify split comparison region is visible on canvas
      expect(
        find.byKey(const ValueKey('workbench-dual-split-region')),
        findsOneWidget,
      );

      final workspace = find.byKey(
        const ValueKey('workbench-generate-workspace'),
      );
      final vm = tester
          .widget<PromptPane>(find.byType(PromptPane, skipOffstage: false))
          .vm;
      await tester.tap(workspace);
      await tester.pump();
      expect(find.text('请先在提示词工作区填写正面提示词'), findsOneWidget);
      expect(server.posts, hasLength(2));
      expect(vm.placeDraft('workspace base'), isNull);
      expect(vm.placeDraft('workspace detail', pass: 2), isNull);
      await tester.pumpAndSettle();
      await tester.tap(workspace);
      await until(() => server.posts.length == 3 && submittedIds.length == 3);
      await tester.runAsync(() async => server.complete(submittedIds[2]));
      await until(() => server.posts.length == 4 && submittedIds.length == 4);
      await tester.runAsync(() async => server.complete(submittedIds[3]));
      expect(
        (server.posts[2]['prompt'] as Map)['2']['inputs']['text'],
        'workspace base',
      );
      expect(
        (server.posts[3]['prompt'] as Map)['2']['inputs']['text'],
        'workspace detail',
      );
      await until(() => find.text('工作区生成').evaluate().isNotEmpty);
      await tester.pumpAndSettle();

      // Test same-prompt toggle preserves Pass 2's text as read-only while generating with Pass 1's prompt
      await tester.tap(
        find.byKey(const ValueKey('workbench-same-prompt-toggle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workbench-pass-tab-1')));
      await tester.pumpAndSettle();
      final lockedField = tester.widget<TextField>(
        find.byKey(const ValueKey('workbench-positive')),
      );
      expect(lockedField.controller!.text, 'krea2 refined texture lighting');
      expect(lockedField.readOnly, isTrue);

      await tester.tap(find.byKey(const ValueKey('workbench-generate')));
      await until(() => server.posts.length == 5 && submittedIds.length == 5);
      await tester.runAsync(() async => server.complete(submittedIds[4]));
      await until(() => server.posts.length == 6 && submittedIds.length == 6);
      await tester.runAsync(() async => server.complete(submittedIds[5]));
      expect(
        (server.posts[5]['prompt']
            as Map<String, dynamic>)['2']['inputs']['text'],
        'moss base anime portrait',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
