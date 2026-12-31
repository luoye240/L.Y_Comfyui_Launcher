import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import '../../helpers/comfyui_fixture.dart';
import '../../core/comfyui/control_vnext_test.dart' show dual;

class _Http extends HttpOverrides {}

void main() {
  testWidgets(
    'grants remember expansions and stage a saved same-workflow snapshot',
    (tester) async {
      HttpOverrides.global = _Http();
      final srv = (await tester.runAsync(ComfyUITestFixture.start))!;
      final dir = Directory.systemTemp.createTempSync('ly-ctrl-snapshot-test-');
      final store = ComfyUIWorkbenchStore(dir, defaultServerUrl: srv.url);
      addTearDown(() async {
        HttpOverrides.global = null;
        await srv.close();
        try {
          await dir.delete(recursive: true);
        } on FileSystemException catch (e) {
          if (!Platform.isWindows || e.osError?.errorCode != 32) rethrow;
        }
      });
      const fixtureId = 'workflow-00000000-0000-4000-8000-000000000010';
      await tester.runAsync(() async {
        final example = dual();
        final unsupported = WorkflowTemplate.fromJson({
          ...example.toManifestJson(),
          'id': fixtureId,
          'version': '1',
        }, example.workflowJson);
        unsupported.workflowJson['982']['class_type'] =
            'FixtureUnsupportedNode';
        await store.saveWorkflow(
          ComfyUIWorkbenchWorkflow(unsupported, Uint8List(0)),
        );
        for (final f in [
          ComfyUITextToImage.template,
          ComfyUITextToImage.animaTemplate,
        ]) {
          await store.recipes.add(
            WorkflowRecipe(
              name: 'reference fixture',
              scope: WorkflowRecipe.scopeFor(f),
              sampling: {'steps': 14, 'cfg': 3, 'positive': 'MUST_NOT_APPEAR'},
              nodes: {},
              loras: [],
              edits: [],
            ),
          );
        }
      });
      tester.view.physicalSize = const Size(1900, 1570);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
      );
      Future<void> wait(Finder f) async {
        for (var i = 0; i < 110 && f.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 45));
        }
        expect(f, findsWidgets);
      }

      Future<void> tap(Finder f) async {
        await wait(f);
        await tester.ensureVisible(f.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tap(f.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      await tap(find.byKey(const ValueKey('workbench-settings')));
      final tab = find.byKey(
        const ValueKey('workbench-settings-external-control'),
      );
      await tap(tab);
      await tap(find.byKey(const PageStorageKey('ly-scope-flows')));
      final id = ComfyUITextToImage.template.id;
      final flow = find.byKey(PageStorageKey('ly-scope-flow-$id'));
      await tap(flow);
      await tap(find.byKey(ValueKey('ly-snapshot-$id')));
      await wait(find.byType(AlertDialog));
      expect(find.text('MUST_NOT_APPEAR'), findsNothing);
      await tap(find.byType(DropdownButton<int>));
      await tap(find.text('reference fixture').hitTestable().last);
      await tap(find.widgetWithText(FilledButton, 'Confirm'));
      expect(find.text('reference fixture'), findsOneWidget);
      // Navigate away, then verify that the selected workflow displays the snapshot.
      await tap(find.byKey(const ValueKey('workbench-settings-network')));
      await tap(tab);
      await wait(find.text('reference fixture'));
      expect(find.byKey(ValueKey('ly-snapshot-$id')), findsOneWidget);
      expect(find.byKey(const ValueKey('ly-control-start')), findsOneWidget);
      const unsupportedKey = '$fixtureId@1';
      final flowTile = find.byKey(
        const PageStorageKey('ly-scope-flow-$unsupportedKey'),
      );
      await tester.enterText(
        find.byKey(const ValueKey('ly-flow-search')),
        unsupportedKey,
      );
      await tester.pump();
      await tap(flowTile);
      expect(
        find.byKey(const ValueKey('ly-direct-$unsupportedKey')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('ly-adapt-flow-$unsupportedKey')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('ly-adaptation-dialog')), findsNothing);
      // Nothing in this test starts external control or sends a model request or generation.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(seconds: 25));
    },
  );
}
