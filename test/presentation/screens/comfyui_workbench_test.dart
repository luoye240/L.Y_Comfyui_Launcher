import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {}

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _iconButton(String label) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == label,
);

Future<void> _until(
  WidgetTester tester,
  bool Function() condition,
  String description,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(condition(), isTrue, reason: description);
}

Future<void> _editorScroll(WidgetTester tester, double delta) async {
  final editor = find.byKey(const PageStorageKey('workbench-editor'));
  final scroll = tester
      .state<ScrollableState>(
        find.descendant(of: editor, matching: find.byType(Scrollable)).first,
      )
      .position;
  scroll.jumpTo(
    (scroll.pixels - delta).clamp(0.0, scroll.maxScrollExtent).toDouble(),
  );
  await tester.pumpAndSettle();
}

Future<void> _addLora(WidgetTester tester, String name) async {
  await tester.tap(_key('workbench-lora-shortcut'));
  await tester.pumpAndSettle();
  await tester.enterText(_key('workbench-lora-search'), name);
  await tester.pumpAndSettle();
  await tester.tap(_key('workbench-lora-add-$name'));
  await tester.pump();
  await tester.tap(find.byTooltip('Close'));
  await tester.pumpAndSettle();
}

Future<void> _savePreset(WidgetTester tester, String name) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  final editor = find.byKey(const PageStorageKey('workbench-editor'));
  final scrollable = tester.state<ScrollableState>(
    find.descendant(of: editor, matching: find.byType(Scrollable)).first,
  );
  scrollable.position.jumpTo(0);
  await tester.pumpAndSettle();
  expect(scrollable.position.pixels, 0);
  await tester.tap(_key('workbench-workflow'));
  await tester.pumpAndSettle();
  final saveAs = find.text('Save as new preset').hitTestable();
  await tester.tap(
    saveAs.evaluate().isNotEmpty
        ? saveAs.last
        : find.text('Save').hitTestable().last,
  );
  await tester.pumpAndSettle();
  await tester.enterText(_key('workbench-preset-name'), name);
  await tester.pump();
  await tester.tap(find.widgetWithText(FilledButton, 'Save'));
  await tester.pumpAndSettle();
}

Future<void> _selectPreset(WidgetTester tester, String name) async {
  await tester.tap(_key('workbench-workflow'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(name).hitTestable().last);
  await tester.pumpAndSettle();
}

String _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

void main() {
  testWidgets('presets, frozen submissions, and gallery survive a restart', (
    tester,
  ) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = _LocalHttp();
    tester.view.physicalSize = const Size(1440, 1020);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => HttpOverrides.global = null);

    final directory = Directory.systemTemp.createTempSync('comfy-workbench-');
    final oldSettings = File('${directory.path}/user-data/hive/settings.hive')
      ..createSync(recursive: true)
      ..writeAsStringSync('legacy-data-fixture');
    final oldHash = sha256.convert(oldSettings.readAsBytesSync());
    final source = (await tester.runAsync(ComfyUITestFixture.start))!;
    final destination = (await tester.runAsync(ComfyUITestFixture.start))!;
    source.nodes['UNETLoader']!['unet_name'] = [
      ['anima_baseV10.safetensors', 'alternate-diffusion.safetensors'],
    ];
    source.png = image.encodePng(image.Image(width: 512, height: 512));
    final store = ComfyUIWorkbenchStore(
      Directory('${directory.path}/comfyui-workbench-data'),
      defaultServerUrl: source.url,
    );
    addTearDown(() async {
      await source.close();
      await destination.close();
      try {
        await directory.delete(recursive: true);
      } on FileSystemException catch (error) {
        if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
      }
    });

    Future<void> open() async {
      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
      );
      await _until(
        tester,
        () => find
            .byTooltip('ComfyUI · Connected · 0.46.2')
            .evaluate()
            .isNotEmpty,
        'clean workbench shows the local catalog',
      );
    }

    await open();
    await tester.tap(_key('workbench-model'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('alternate-diffusion.safetensors').hitTestable().last,
    );
    await tester.pumpAndSettle();
    final positive = _key('workbench-positive');
    await tester.enterText(positive, 'copper observatory under the stars');
    await _editorScroll(tester, -400);
    await _addLora(tester, 'first.safetensors');
    await _addLora(tester, 'second.safetensors');
    await _editorScroll(tester, -560);
    final secondUp = _iconButton('Move up').hitTestable().last;
    await tester.tap(secondUp);
    await tester.pumpAndSettle();
    final modelWeight = find.descendant(
      of: find.ancestor(
        of: find.text('Model weight'),
        matching: find.byType(Column),
      ).first,
      matching: find.byType(TextField),
    );
    final clipWeight = find.descendant(
      of: find.ancestor(
        of: find.text('CLIP weight'),
        matching: find.byType(Column),
      ).first,
      matching: find.byType(TextField),
    );
    await tester.enterText(modelWeight.first, '0.65');
    await tester.enterText(clipWeight.first, '0.2');
    await _savePreset(tester, 'Observatory');

    await tester.enterText(positive, 'moon over a silent lake');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final editor = find.byKey(const PageStorageKey('workbench-editor'));
    final scrollable = find
        .descendant(of: editor, matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
      find.text('first.safetensors'),
      180,
      scrollable: scrollable,
    );
    final removeFirst = find.descendant(
      of: find.ancestor(
        of: find.text('first.safetensors'),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Row &&
              widget.children.whereType<IconButton>().any(
                (button) => button.tooltip == 'Delete',
              ),
        ),
      ),
      matching: _iconButton('Delete'),
    );
    await tester.ensureVisible(removeFirst);
    await tester.pumpAndSettle();
    await tester.tap(removeFirst.hitTestable());
    await tester.pumpAndSettle();
    await _savePreset(tester, 'Lake');
    await _selectPreset(tester, 'Observatory');
    expect(_field(tester, 'workbench-positive'), contains('observatory'));

    ComfyUIWorkbenchSettings? savedSettings;
    final settingsFile = File('${store.directory.path}/settings.json');
    await _until(tester, () {
      if (!settingsFile.existsSync()) return false;
      final data = jsonDecode(settingsFile.readAsStringSync());
      savedSettings = ComfyUIWorkbenchSettings.fromJson(data);
      return savedSettings!.presets.length == 2 &&
          savedSettings!.selectedPreset?.name == 'Observatory';
    }, 'the user selected preset and both drafts were saved');
    final saved = savedSettings!;
    expect(saved.presets.map((preset) => preset.name), ['Observatory', 'Lake']);
    final observatory = saved.selectedPreset!;
    expect(observatory.name, 'Observatory');
    expect(observatory.parameters.loras.map((item) => item.name), [
      'second.safetensors',
      'first.safetensors',
    ]);
    expect(observatory.parameters.loras.first.modelStrength, 0.65);
    expect(observatory.parameters.loras.first.clipStrength, 0.2);
    expect(saved.presets.last.parameters.loras.map((item) => item.name), [
      'second.safetensors',
    ]);

    await tester.pumpWidget(const SizedBox.shrink());
    await open();
    expect(_field(tester, 'workbench-positive'), contains('observatory'));
    await _selectPreset(tester, 'Lake');
    expect(_field(tester, 'workbench-positive'), contains('silent lake'));
    await _selectPreset(tester, 'Observatory');

    await tester.tap(_key('workbench-generate'));
    await _until(tester, () => source.posts.length == 1, 'one POST to source');
    final post = source.posts.single;
    final id = post['prompt_id'] as String;
    final graph = post['prompt'] as Map<String, dynamic>;
    expect(
      graph['1']['inputs']['unet_name'],
      'alternate-diffusion.safetensors',
    );
    final loras = graph.values.where(
      (node) => node['class_type'] == 'LoraLoader',
    );
    expect(loras.map((node) => node['inputs']['lora_name']), [
      'second.safetensors',
      'first.safetensors',
    ]);
    expect(loras.first['inputs']['strength_model'], 0.65);
    expect(loras.first['inputs']['strength_clip'], 0.2);
    final seed = graph.values.singleWhere(
      (node) => node['class_type'] == 'KSampler',
    )['inputs']['seed'];
    await _until(
      tester,
      () => find.text('Queued').evaluate().isNotEmpty,
      'source accepted the task',
    );
    await tester.enterText(positive, 'draft edited after submission');
    await tester.tap(_key('workbench-connection-entry'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(_key('workbench-address'), destination.url);
    await tester.tap(_key('workbench-connect'));
    final resume = find.text('Resume tracking');
    await _until(
      tester,
      () =>
          resume.evaluate().isNotEmpty &&
          find.byTooltip('ComfyUI · Connected · 0.46.2').evaluate().isNotEmpty,
      'instance switch stops only local tracking',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(source.url), findsOneWidget);
    expect(source.cancellations, isEmpty);
    expect(destination.posts, isEmpty);
    await tester.runAsync(() async => source.complete(id));
    await tester.tap(resume);
    await _until(
      tester,
      () => _key('workbench-result-image').evaluate().isNotEmpty,
      'resume retrieves the completed image on the original instance',
    );
    expect(source.posts, hasLength(1));
    expect(destination.posts, isEmpty);
    expect(source.imageRequests, hasLength(1));
    await showWorkbenchGalleryCount(tester);
    expect(tester.widget<Text>(_key('workbench-gallery-count')).data, '1');
    expect(
      _field(tester, 'workbench-positive'),
      'draft edited after submission',
    );
    await tester.tap(_key('workbench-gallery-tab'));
    final tile = find.byWidgetPredicate(
      (widget) =>
          widget is InkWell &&
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith(
            'workbench-gallery-select-',
          ),
    );
    await _until(
      tester,
      () => tile.evaluate().isNotEmpty,
      'standalone gallery displays the completed task',
    );
    await tester.tap(tile);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(_key('workbench-gallery-details-restore'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      _field(tester, 'workbench-positive'),
      observatory.parameters.positive,
    );

    final taskFile = store.taskDirectory
        .listSync(recursive: true)
        .whereType<File>()
        .singleWhere((file) => file.path.endsWith('.json'));
    final record = jsonDecode(taskFile.readAsStringSync()) as Map;
    expect(record['server_url'], source.url);
    expect(record['parameters']['seed'], seed);
    expect(record['parameters']['positive'], observatory.parameters.positive);
    expect(
      record['parameters']['loras'],
      observatory.parameters.toJson()['loras'],
    );
    expect(sha256.convert(oldSettings.readAsBytesSync()), oldHash);

    await tester.pumpWidget(const SizedBox.shrink());
    await open();
    expect(_key('workbench-result-image'), findsNothing);
    await showWorkbenchGalleryCount(tester);
    expect(tester.widget<Text>(_key('workbench-gallery-count')).data, '1');
    expect(_field(tester, 'workbench-positive'), contains('observatory'));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
