import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import '../../helpers/comfyui_fixture.dart';

class _Http extends HttpOverrides {}

void main() {
  testWidgets(
    'native external-control page opens an independently saved guide without a running session',
    (tester) async {
      HttpOverrides.global = _Http();
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      final dir = Directory.systemTemp.createTempSync('ly-ctrl-guide-test-');
      final store = ComfyUIWorkbenchStore(dir, defaultServerUrl: server.url);
      addTearDown(() async {
        HttpOverrides.global = null;
        await server.close();
        try {
          await dir.delete(recursive: true);
        } on FileSystemException catch (e) {
          if (!Platform.isWindows || e.osError?.errorCode != 32) rethrow;
        }
      });
      tester.view.physicalSize = const Size(1850, 1550);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
      );
      Future<void> settle(Finder f) async {
        for (var i = 0; i < 100 && f.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 35));
        }
        expect(f, findsWidgets);
      }

      final settings = find.byKey(const ValueKey('workbench-settings'));
      await settle(settings);
      await tester.tap(settings);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final entry = find.byKey(
        const ValueKey('workbench-settings-external-control'),
      );
      await settle(entry);
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final guide = find.text('Agent instructions');
      expect(guide, findsOneWidget);
      expect(find.text('CLI / MCP reference'), findsOneWidget);
      expect(find.byKey(const ValueKey('ly-control-start')), findsOneWidget);
      await tester.tap(guide);
      await settle(find.byType(AlertDialog));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final input = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(input).controller!.text,
        contains(r'tools\ly\STYLE.md'),
      );
      await tester.tap(find.text('Edit'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.enterText(input, 'local guide fixture');
      await tester.tap(find.text('Save'));
      await tester.pump();
      for (
        var i = 0;
        i < 100 && find.byType(AlertDialog).evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(
        await tester.runAsync(store.loadExternalAgentGuide),
        'local guide fixture',
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    },
  );
}
