import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:path/path.dart' as p;

import '../../helpers/comfyui_fixture.dart';
import '../../helpers/comfyui_u2_fixture.dart';

class _LocalHttp extends HttpOverrides {}

class _ReferencePicker extends FilePicker {
  File? next;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    expect(type, FileType.image);
    expect(allowMultiple, isFalse);
    final file = next;
    return file == null
        ? null
        : FilePickerResult([
            PlatformFile(
              name: p.basename(file.path),
              path: file.path,
              size: file.lengthSync(),
            ),
          ]);
  }
}

Finder key(String name) => find.byKey(ValueKey('workbench-$name'));
final editor = find.byKey(const PageStorageKey('workbench-editor'));
Finder field(String id) =>
    find.descendant(of: key(id), matching: find.byType(TextField));

Future<void> until(WidgetTester tester, bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 12));
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(condition(), isTrue);
}

Future<void> showInEditor(WidgetTester tester, Finder target) async {
  final list = find
      .descendant(of: editor, matching: find.byType(Scrollable))
      .first;
  if (target.evaluate().isEmpty) {
    tester.state<ScrollableState>(list).position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(target, 85, scrollable: list);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

void main() {
  late Directory directory;
  late ComfyUITestFixture server;
  late ComfyUIWorkbenchStore store;
  late _ReferencePicker picker;

  Future<void> setup(WidgetTester tester, Size window) async {
    HttpOverrides.global = _LocalHttp();
    picker = _ReferencePicker();
    FilePicker.platform = picker;
    server = (await tester.runAsync(ComfyUITestFixture.start))!;
    directory = Directory.systemTemp.createTempSync('workbench-u2-ui-');
    store = ComfyUIWorkbenchStore(directory, defaultServerUrl: server.url);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = window;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(() async {
      HttpOverrides.global = null;
      await server.close();
      try {
        await directory.delete(recursive: true);
      } on FileSystemException catch (error) {
        if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
      }
    });
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
    );
    await until(tester, () {
      final generate = key('generate');
      return generate.evaluate().isNotEmpty &&
          tester.widget<FilledButton>(generate).onPressed != null;
    });
    await tester.pumpAndSettle();
  }

  Future<void> chooseWorkflow(
    WidgetTester tester,
    WorkflowTemplate template,
  ) async {
    final dropdown = find.descendant(
      of: key('workflow'),
      matching: find.byType(DropdownButton<String>),
    );
    final change = tester.widget<DropdownButton<String>>(dropdown).onChanged!;
    await tester.runAsync(() async {
      change(comfyUIWorkflowKey(template));
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await tester.pumpAndSettle();
  }

  Future<void> install(
    WidgetTester tester,
    Iterable<WorkflowTemplate> templates,
  ) async {
    await tester.runAsync(() async {
      for (final template in templates) {
        await store.saveWorkflow(
          ComfyUIWorkbenchWorkflow(
            template,
            utf8.encode(jsonEncode(template.workflowJson)),
          ),
        );
      }
    });
  }

  testWidgets(
    'shared prompt tabs retain independent text, selections and scrolling three times',
    (tester) async {
      await setup(tester, const Size(1440, 950));
      u2InstallNodes(server);
      final positiveOnly = u2Bind(
        u2FixtureGraph(0),
        0,
        server,
        omitNegative: true,
      );
      await install(tester, [positiveOnly]);
      await open(tester);
      const intro = 'Long prompt used to check independent scrolling.';
      final positive = List.filled(28, intro).join('\n');
      final negative = List.filled(22, 'Noise and low contrast.').join('\n');
      await tester.enterText(key('positive'), positive);
      final positiveField = tester.widget<TextField>(key('positive'));
      positiveField.controller!.selection = const TextSelection(
        baseOffset: 5,
        extentOffset: 13,
      );
      await tester.pumpAndSettle();
      positiveField.scrollController!.jumpTo(80);
      await tester.tap(key('prompt-tab-negative'));
      await tester.pumpAndSettle();
      await tester.enterText(key('negative'), negative);
      final negativeField = tester.widget<TextField>(key('negative'));
      negativeField.controller!.selection = const TextSelection(
        baseOffset: 2,
        extentOffset: 8,
      );
      await tester.pumpAndSettle();
      negativeField.scrollController!.jumpTo(64);
      for (var count = 0; count < 3; count++) {
        for (final (tab, content, selection, scroll) in [
          (
            'positive',
            positive,
            const TextSelection(baseOffset: 5, extentOffset: 13),
            80,
          ),
          (
            'negative',
            negative,
            const TextSelection(baseOffset: 2, extentOffset: 8),
            64,
          ),
        ]) {
          await tester.tap(key('prompt-tab-$tab'));
          await tester.pumpAndSettle();
          final active = tester.widget<TextField>(key(tab));
          expect(active.controller!.text, content);
          expect(active.controller!.selection, selection);
          expect(active.scrollController!.offset, scroll);
        }
      }
      expect(key('references'), findsNothing);
      await chooseWorkflow(tester, positiveOnly);
      expect(
        tester.widget<TextButton>(key('prompt-tab-negative')).onPressed,
        isNull,
      );
      expect(
        find.text('This prompt has no input mapped in the selected template.'),
        findsOneWidget,
      );
      expect(negativeField.controller!.text, negative);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'role reorder and confirmed append preview match a submitted graph',
    (tester) async {
      await setup(tester, const Size(1440, 950));
      u2InstallNodes(server);
      server.onSubmit = (id, _) async => server.complete(id);
      server.png = image.encodePng(image.Image(width: 512, height: 512));
      await open(tester);
      await tester.enterText(key('positive'), 'Wide harbor');
      for (final text in ['blue coat', 'red scarf']) {
        await showInEditor(tester, key('add-role'));
        await tester.tap(key('add-role'));
        await tester.pumpAndSettle();
        final prompts = find.widgetWithText(TextFormField, 'Character prompt');
        await showInEditor(tester, prompts.last);
        await tester.enterText(prompts.last, text);
      }
      await showInEditor(tester, key('append-roles'));
      await tester.tap(key('append-roles'));
      await tester.pumpAndSettle();
      final down = find.byTooltip('Move down').first;
      await showInEditor(tester, down);
      await tester.tap(down);
      await tester.pumpAndSettle();
      await showInEditor(tester, key('effective-positive'));
      final effective = tester.widget<Text>(key('effective-positive')).data;
      expect(effective, 'Wide harbor\nred scarf\nblue coat');
      await tester.tap(key('generate'));
      await until(tester, () => server.posts.length == 1);
      expect(server.posts.single['prompt']['2']['inputs']['text'], effective);
      await showWorkbenchGalleryCount(tester);
      await until(
        tester,
        () => tester.widget<Text>(key('gallery-count')).data == '1',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'compact form has fixed sizes and filters new node constraints, with version-scoped references',
    (tester) async {
      await setup(tester, const Size(840, 620));
      u2InstallNodes(server, sizeStep: 128);
      final fixed = u2Bind(u2FixtureGraph(0), 0, server, omitSize: true);
      final single = u2Bind(u2FixtureGraph(1), 1, server);
      final dual = u2Bind(u2FixtureGraph(2), 2, server, manifestSizeStep: 16);
      final second = u2Bind(u2FixtureGraph(2), 2, server, version: '2');
      await install(tester, [fixed, single, dual, second]);
      await open(tester);
      final model = tester.getRect(key('model'));
      final workflow = tester.getRect(key('workflow'));
      expect(model.width, workflow.width);
      expect(model.top, workflow.top);
      expect(model.left, lessThan(workflow.left));
      expect(key('presets'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Save'), findsNothing);
      await chooseWorkflow(tester, fixed);
      await showInEditor(tester, key('fixed-size'));
      expect(
        tester.widget<Text>(key('fixed-size')).data,
        contains('832 × 1216'),
      );
      expect(key('references'), findsNothing);

      await chooseWorkflow(tester, single);
      await showInEditor(tester, key('reference-10'));
      expect(key('reference-11'), findsNothing);
      await chooseWorkflow(tester, dual);
      await showInEditor(tester, key('reference-11'));
      expect(key('reference-90'), findsNothing);
      expect(find.text('Reference images'), findsNothing);
      for (final id in ['10', '11']) {
        expect(
          find.descendant(
            of: key('references'),
            matching: key('reference-$id'),
          ),
          findsOneWidget,
        );
      }
      final fixture = File(p.join(directory.path, 'selected-local.png'))
        ..writeAsBytesSync(server.png);
      picker.next = fixture;
      await tester.tap(key('pick-reference-11'));
      await tester.pumpAndSettle();
      expect(find.text('selected-local.png'), findsOneWidget);

      await chooseWorkflow(tester, second);
      await showInEditor(tester, key('reference-11'));
      expect(find.text('selected-local.png'), findsNothing);
      await chooseWorkflow(tester, dual);
      await showInEditor(tester, key('reference-11'));
      expect(find.text('selected-local.png'), findsOneWidget);
      await showInEditor(tester, key('size-1024-1024'));
      expect(key('size-832-1216'), findsNothing);
      expect(key('size-1216-832'), findsNothing);
      await tester.tap(key('size-1024-1024'));
      await tester.pumpAndSettle();
      await showInEditor(tester, key('width'));
      await tester.enterText(field('width'), '833');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field('width')).controller!.text, '833');
      expect(key('suggest-size'), findsOneWidget);
      await showInEditor(tester, key('suggest-size'));
      expect(find.textContaining('896'), findsOneWidget);
      await tester.tap(key('suggest-size'));
      await tester.pumpAndSettle();
      await showInEditor(tester, key('width'));
      expect(tester.widget<TextField>(field('width')).controller!.text, '896');

      await tester.tap(key('sampling-toggle'));
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsNWidgets(2));
      expect(
        tester.getTopLeft(key('seed-mode')).dy,
        lessThan(tester.getTopLeft(find.byType(Slider).first).dy),
      );
      await tester.tap(key('sampling-toggle'));
      await tester.pumpAndSettle();
      await tester.tap(key('workflow'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').hitTestable().last);
      await tester.pumpAndSettle();
      await tester.enterText(key('preset-name'), 'References after restarting');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      final settings = File(p.join(directory.path, 'settings.json'));
      await until(tester, () {
        try {
          return settings.readAsStringSync().contains(
            'References after restarting',
          );
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
          return false;
        }
      });
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await open(tester);
      await showInEditor(tester, key('reference-11'));
      expect(find.text('selected-local.png'), findsOneWidget);
      expect(server.posts, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
