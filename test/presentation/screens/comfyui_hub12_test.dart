import 'dart:async';
import 'package:nai_launcher/core/comfyui/lora_knowledge.dart';
import 'dart:io';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import '../../helpers/comfyui_fixture.dart';

class _Http extends HttpOverrides {}

void main() {
  testWidgets(
    'LoRA hub keeps local records separate and adapts to desktop widths',
    (tester) async {
      HttpOverrides.global = _Http();
      FlutterSecureStorage.setMockInitialValues({});
      final fake = (await tester.runAsync(ComfyUITestFixture.start))!;

      final dir = Directory.systemTemp.createTempSync('hub-test-');
      final store = ComfyUIWorkbenchStore(dir, defaultServerUrl: fake.url);
      await tester.runAsync(
        () => LoraKnowledge(dir).saveExperiment(
          'first.safetensors',
          null,
          'ex1',
          'synthetic observation',
          [],
        ),
      );
      await tester.runAsync(
        () => LoraKnowledge(
          dir,
        ).addAnalysis('first.safetensors', null, 'example summary'),
      );
      addTearDown(() async {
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

      Finder key(String k) => find.byKey(ValueKey(k));
      Future<void> checkOpen(bool expected) async {
        var flushed = false;
        store.flush().then((_) => flushed = true);
        await until(() => flushed, 'preference write completed');
        final saved = await tester.runAsync(store.loadPreferences);
        expect(saved!.editorOpen, expected);
      }

      await checkOpen(true);
      await click(key('workbench-left-tab-history'));
      await click(key('workbench-collapse-left-drawer'));
      await checkOpen(true);
      await click(key('workbench-open-generation-tab'));
      await click(key('workbench-collapse-left-drawer'));
      await checkOpen(false);
      await click(key('workbench-lora-combos-tab'));
      await until(
        () => key('lora-archived-first.safetensors').evaluate().isNotEmpty,
        'AI archive',
      );
      await click(key('lora-archived-filter'));
      expect(key('second.safetensors'), findsNothing);
      await click(key('lora-knowledge-first.safetensors'));
      await until(
        () => key('kb-introduction').evaluate().isNotEmpty,
        'description',
      );
      expect(
        tester.widget<TextField>(key('kb-introduction')).controller!.text,
        'example summary',
      );
      await tester.enterText(key('kb-introduction'), 'my local introduction');
      await click(key('kb-save'));
      await until(() => key('kb-introduction').evaluate().isEmpty, 'saved');
      await tester.runAsync(
        () => LoraKnowledge(
          dir,
        ).addAnalysis('first.safetensors', null, 'new summary'),
      );
      await click(key('lora-knowledge-first.safetensors'));
      await until(
        () => key('kb-introduction').evaluate().isNotEmpty,
        'updated description',
      );
      expect(
        tester.widget<TextField>(key('kb-introduction')).controller!.text,
        'my local introduction',
      );
      await click(key('kb-save'));
      await until(
        () => key('kb-introduction').evaluate().isEmpty,
        'dialog closed',
      );
      await click(key('ly-hub-records'));
      await until(
        () => find.text('synthetic observation').evaluate().isNotEmpty,
        'experiment',
      );
      expect(key('second.safetensors'), findsNothing);
      await click(key('ly-hub-inbox'));
      expect(key('first.safetensors'), findsNothing);
      expect(key('second.safetensors'), findsOneWidget);
      for (final size in const [
        Size(1920, 1080),
        Size(1440, 900),
        Size(1280, 720),
        Size(1024, 720),
        Size(840, 620),
      ]) {
        tester.view.physicalSize = size;
        await tester.pump(const Duration(milliseconds: 400));
        for (final tab in ['favorites', 'profiles', 'lab', 'all', 'combos']) {
          await click(key('ly-hub-$tab'));
          expect(tester.takeException(), isNull, reason: '$tab $size');
        }
      }
      await click(key('ly-hub-all'));
      await until(() => key('first.safetensors').evaluate().isNotEmpty, 'card');
      await click(
        find.descendant(
          of: key('first.safetensors'),
          matching: find.text('Inspect'),
        ),
      );
      expect(key('ly-profile-first.safetensors'), findsOneWidget);
      expect(fake.posts, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 25));
    },
  );
}
