import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_ui.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {}

void main() {
  testWidgets('single results, live preview, gallery and archive restoration', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 950);
    HttpOverrides.global = _LocalHttp();
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => HttpOverrides.global = null);
    final directory = Directory.systemTemp.createTempSync('workbench-results-');
    final server = (await tester.runAsync(ComfyUITestFixture.start))!;
    const longLora = '插画/纪念版本一用于测试较长路径的中文风格模型同名文件保留目录.safetensors';
    (server.nodes['LoraLoader']!['lora_name'][0] as List).add(longLora);
    final png = image.encodePng(image.Image(width: 512, height: 512));
    server.png = png;
    final library = ComfyUIWorkbenchStore(
      directory,
      defaultServerUrl: server.url,
    );
    final tasks = ComfyUIGenerationStore(library.taskDirectory);
    const a = '00000000-0000-4000-8000-000000000001';
    const b = '00000000-0000-4000-8000-000000000002';
    const missing = '00000000-0000-4000-8000-000000000003';
    const archive = WorkflowTemplate(
      id: 'workflow-aca898bb-fde2-4452-85c6-0c42ba000001',
      version: '2',
      name: 'Archived landscape',
      description: '',
      workflowJson: {
        '1': {'class_type': 'SaveImage', 'inputs': <String, dynamic>{}},
      },
      slots: [
        WorkflowSlot(
          id: 'positive',
          direction: SlotDirection.parameter,
          dataType: SlotDataType.string,
          nodeId: '1',
          field: 'text',
          label: 'Prompt',
        ),
        WorkflowSlot(
          id: 'seed',
          direction: SlotDirection.parameter,
          dataType: SlotDataType.integer,
          nodeId: '1',
          field: 'seed',
          label: 'Seed',
        ),
        WorkflowSlot(
          id: 'output',
          direction: SlotDirection.output,
          dataType: SlotDataType.image,
          nodeId: '1',
          label: 'Image',
        ),
      ],
    );
    ComfyUIGenerationRecord record(
      String id,
      String positive, {
      WorkflowTemplate? template,
      DateTime? date,
    }) => ComfyUIGenerationRecord(
      taskId: id,
      serverUrl: server.url,
      clientId: 'fixture',
      templateId: template?.id ?? 'native-text-to-image',
      templateVersion: template?.version ?? '1.0.0',
      source: ComfyUIGenerationSource.manual,
      status: ComfyUIGenerationStatus.completed,
      capabilities: const ComfyUIGenerationCapabilities(
        clientPromptId: true,
        cancelById: true,
      ),
      completedAt: date,
      parameters: ComfyUITextToImageParameters(
        checkpoint: 'base.safetensors',
        seed: 987654,
        positive: positive,
        importedWorkflow: template,
        loras: [
          if (template == null) const ComfyUILora(name: 'first.safetensors'),
        ],
      ),
    );
    await tester.runAsync(() async {
      await tasks.write(record(a, 'Cedar ridge'));
      await tasks.saveImage(a, png);
      await tasks.write(
        record(
          b,
          'Imported valley',
          template: archive,
          date: DateTime(2025, 8, 10),
        ),
      );
      await tasks.saveImage(b, png);
      await tasks.write(
        record(missing, 'Missing file', date: DateTime(2025, 8, 10)),
      );
      await tasks.write(
        record(missing, 'Missing file', date: DateTime(2025, 8, 10)),
      );
    });
    addTearDown(() async {
      await server.close();
      try {
        await directory.delete(recursive: true);
      } on FileSystemException catch (error) {
        if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
      }
    });

    Finder key(String name) => find.byKey(ValueKey('workbench-$name'));
    Future<void> until(bool Function() condition) async {
      final end = DateTime.now().add(const Duration(seconds: 15));
      while (!condition() && DateTime.now().isBefore(end)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(condition(), isTrue);
    }

    Future<void> open() async {
      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: library, locale: const Locale('en')),
      );
      await until(
        () => find
            .byTooltip('ComfyUI · Connected · 0.46.2')
            .evaluate()
            .isNotEmpty,
      );
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> tapTileAction(String id, Finder action) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(key('gallery-$id')));
      await tester.pumpAndSettle();
      await tap(action);
      await mouse.removePointer();
      await tester.pumpAndSettle();
    }

    String imagePath() {
      final displayed = find.descendant(
        of: key('result-image'),
        matching: find.byType(Image),
      );
      return (tester.widget<Image>(displayed).image as FileImage).file.path;
    }

    await open();
    await showWorkbenchGalleryCount(tester);
    expect(tester.widget<Text>(key('gallery-count')).data, '3');
    await tap(key('gallery-tab'));
    await tester.enterText(key('gallery-search'), 'CEDAR ridge');
    await tester.pumpAndSettle();
    expect(key('gallery-$a'), findsOneWidget);
    expect(key('gallery-$b'), findsNothing);
    await tapTileAction(a, key('gallery-favorite-$a'));
    await tapTileAction(a, key('gallery-workspace-$a'));
    expect(imagePath(), tasks.imageFile(a).path);

    await tester.enterText(key('positive'), 'New render');
    expect(key('history-$b'), findsNothing);
    expect(
      tester.widget<TextField>(key('positive')).controller!.text,
      'New render',
    );
    expect(find.byTooltip('Fit canvas'), findsNothing);
    expect(find.byTooltip('Compare images'), findsNothing);

    await tester.tap(key('generate'));
    await until(() => server.posts.length == 1);
    final promptId = server.posts.single['prompt_id'] as String;
    final client = server.posts.single['client_id'] as String;
    expect(server.posts.single['extra_data'], {'preview_method': 'latent2rgb'});
    await tester.runAsync(() async {
      server.markRunning(promptId);
      server.event(client, 'progress', promptId, {
        'node': '5',
        'value': 3,
        'max': 10,
      });
      server.preview(client, promptId: 'unrelated-task');
    });
    await until(() => find.text('3 / 10').evaluate().isNotEmpty);
    expect(key('live-preview'), findsNothing);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 270));
      server.preview(client);
    });
    await until(() => key('live-preview').evaluate().isNotEmpty);
    expect(key('result-image'), findsNothing);
    expect(tester.widget<Image>(key('live-preview')).fit, BoxFit.contain);

    await tester.runAsync(() async => server.complete(promptId));
    await until(() => tester.widget<Text>(key('gallery-count')).data == '4');
    await until(() => key('result-image').evaluate().isNotEmpty);
    expect(key('live-preview'), findsNothing);
    final completed = (await tester.runAsync(tasks.listCompleted))!;
    final newTask = completed.singleWhere(
      (record) => record.promptId == promptId,
    );
    expect(imagePath(), tasks.imageFile(newTask.taskId).path);
    expect(key('history-${newTask.taskId}'), findsOneWidget);
    expect(File('${directory.path}/canvas.json').existsSync(), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.physicalSize = const Size(840, 620);
    await open();
    expect(key('result-image'), findsNothing);
    expect(key('history-${newTask.taskId}'), findsNothing);
    await tap(key('lora-shortcut'));
    await tester.enterText(key('lora-search'), '纪念版本');
    await tester.pumpAndSettle();
    await tap(key('lora-add-$longLora'));
    expect(key('lora-picker'), findsOneWidget);
    await tap(find.byTooltip('Close'));
    expect(tester.takeException(), isNull);
    await tap(key('gallery-tab'));
    await tap(key('gallery-favorites'));
    expect(key('gallery-$a'), findsOneWidget);
    expect(
      tester.widget<IconButton>(key('gallery-favorite-$a')).isSelected,
      isTrue,
    );
    expect(key('gallery-$b'), findsNothing);
    await tap(key('gallery-favorites'));
    Future<void> filter(String name, String value) async {
      final dropdown = find.descendant(
        of: key('gallery-$name'),
        matching: find.byType(DropdownButton<String>),
      );
      tester.widget<DropdownButton<String>>(dropdown).onChanged!(value);
      await tester.pumpAndSettle();
    }

    await filter('lora', 'first.safetensors');
    expect(key('gallery-$a'), findsOneWidget);
    expect(key('gallery-$b'), findsNothing);
    await filter('lora', '');
    await filter('date', '2025-8-10');
    expect(key('gallery-$a'), findsNothing);
    expect(key('gallery-$b'), findsOneWidget);
    await filter('template', '${archive.id}@${archive.version}');
    expect(key('gallery-$missing'), findsNothing);
    await filter('template', '');
    await filter('date', '');
    await tester.enterText(key('gallery-search'), 'Missing file');
    await until(() => find.text('Image unavailable').evaluate().isNotEmpty);
    await tester.enterText(key('gallery-search'), 'Imported valley');
    await tester.pumpAndSettle();
    await tapTileAction(b, key('gallery-restore-$b'));
    expect(find.text('Archived landscape · v2'), findsOneWidget);
    await tap(key('sampling-toggle'));
    final seedMode = find.descendant(
      of: key('seed-mode'),
      matching: find.byType(DropdownButton<String>),
    );
    expect(
      tester.widget<DropdownButton<String>>(seedMode).value,
      'random',
    );
    tester.widget<DropdownButton<String>>(seedMode).onChanged!('fixed');
    await tester.pumpAndSettle();
    final seed = find.descendant(
      of: find.ancestor(
        of: find.text('Fixed seed'),
        matching: find.byType(WorkbenchLabeledField),
      ),
      matching: find.byType(TextField),
    );
    final editor = find.byKey(const PageStorageKey('workbench-editor'));
    final scrollable = find
        .descendant(of: editor, matching: find.byType(Scrollable))
        .first;
    expect(tester.widget<TextField>(seed).controller!.text, '987654');
    await tap(key('sampling-toggle'));
    await tester.scrollUntilVisible(
      key('toggle-agent'),
      -110,
      scrollable: scrollable,
    );
    final viewportBeforeAgent = tester.getRect(key('result-surface'));
    await tap(key('toggle-agent'));
    expect(tester.getRect(key('result-surface')), viewportBeforeAgent);
    await tap(key('toggle-parameters'));
    expect(key('generate'), findsNothing);
    expect(key('toggle-agent'), findsNothing);
    await tap(key('toggle-parameters'));
    expect(key('generate'), findsOneWidget);
    expect(key('result-surface'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });
}
