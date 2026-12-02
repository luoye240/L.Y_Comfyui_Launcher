import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_canvas_layout.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:path/path.dart' as p;

import '../../helpers/comfyui_fixture.dart';
import '../../helpers/studio_capture_fonts.dart';

class _LocalHttp extends HttpOverrides {}

Finder _key(String name) => find.byKey(ValueKey('workbench-$name'));

Future<void> _until(WidgetTester tester, bool Function() condition) async {
  final timeout = DateTime.now().add(const Duration(seconds: 15));
  while (!condition() && DateTime.now().isBefore(timeout)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(condition(), isTrue);
}

Future<void> _seedResults(
  ComfyUIWorkbenchStore store,
  Directory? fixtures,
) async {
  final tasks = ComfyUIGenerationStore(store.taskDirectory);
  const ids = [
    '00000000-0000-4000-8000-000000000001',
    '00000000-0000-4000-8000-000000000002',
  ];
  for (final (index, id) in ids.indexed) {
    final size = index == 0 ? const Size(64, 96) : const Size(96, 64);
    final record = ComfyUIGenerationRecord(
      taskId: id,
      serverUrl: store.defaultServerUrl,
      clientId: 'u1-fixture',
      templateId: 'native-text-to-image',
      templateVersion: '1.0.0',
      source: ComfyUIGenerationSource.manual,
      status: ComfyUIGenerationStatus.completed,
      capabilities: const ComfyUIGenerationCapabilities(
        clientPromptId: true,
        cancelById: true,
      ),
      parameters: ComfyUITextToImageParameters(
        checkpoint: 'base.safetensors',
        positive: index == 0 ? 'Quiet harbor' : 'Dawn tide',
        seed: 94620 + index,
        width: size.width.toInt(),
        height: size.height.toInt(),
      ),
    );
    await tasks.write(record);
    if (fixtures != null) {
      await tasks.saveImage(
        id,
        await File(
          p.join(fixtures.path, 'gallery', 'tasks', id, 'output.png'),
        ).readAsBytes(),
      );
    } else {
      await tasks.saveImage(
        id,
        image.encodePng(
          image.Image(width: size.width.toInt(), height: size.height.toInt()),
        ),
      );
    }
  }
  await store.saveCanvas(
    ComfyUICanvasLayout(
      positions: {ids.first: Offset.zero, ids.last: const Offset(308, 0)},
      selected: ids.first,
      center: const Offset(296, 146),
      scale: 0.72,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadStudioCaptureFonts);
  final captureDir = Platform.environment['COMFYUI_U1_CAPTURE_DIR'];
  final fixtureDir = Platform.environment['COMFYUI_U1_FIXTURES'];

  for (final window in [const Size(1440, 950), const Size(840, 620)]) {
    for (final withResults in [false, true]) {
      final id =
          '${window.width.toInt()}x${window.height.toInt()}-${withResults ? 'results' : 'empty'}';
      testWidgets('U1 $id keeps the editor and result panel around Agent', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = window;
        HttpOverrides.global = _LocalHttp();
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(() => HttpOverrides.global = null);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final directory = Directory.systemTemp.createTempSync('workbench-u1-');
        final server = (await tester.runAsync(ComfyUITestFixture.start))!;
        final store = ComfyUIWorkbenchStore(
          directory,
          defaultServerUrl: server.url,
        );
        if (withResults) {
          await tester.runAsync(
            () => _seedResults(
              store,
              fixtureDir == null ? null : Directory(fixtureDir),
            ),
          );
        }
        addTearDown(() async {
          await server.close();
          try {
            await directory.delete(recursive: true);
          } on FileSystemException catch (error) {
            if (!Platform.isWindows || error.osError?.errorCode != 32) {
              rethrow;
            }
          }
        });

        const captureKey = ValueKey('u1-capture');
        await tester.pumpWidget(
          RepaintBoundary(
            key: captureKey,
            child: ComfyUIWorkbenchApp(
              store: store,
              locale: const Locale('zh'),
            ),
          ),
        );
        await _until(
          tester,
          () =>
              _key('result-surface').evaluate().isNotEmpty &&
              tester.widget<FilledButton>(_key('generate')).onPressed != null,
        );
        final surface = _key('result-surface');
        final context = tester.element(surface);
        expect(Theme.of(context).colorScheme.surface, Colors.white);
        expect(Theme.of(context).colorScheme.primary, const Color(0xff2563eb));
        expect(
          tester.widget<ColoredBox>(surface).color,
          const Color(0xfff8f9fa),
        );
        expect(
          _key('empty-brand'),
          withResults ? findsNothing : findsOneWidget,
        );
        if (withResults) {
          expect(_key('result-image'), findsOneWidget);
        } else {
          expect(_key('brand-opacity'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 810));
          expect(tester.widget<Opacity>(_key('brand-opacity')).opacity, 1);
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          await tester.pump();
          expect(_key('empty-brand'), findsOneWidget);
          expect(_key('brand-opacity'), findsNothing);
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
        }
        await tester.pumpAndSettle();

        Future<void> snapshot(String suffix) async {
          expect(tester.takeException(), isNull);
          if (captureDir == null) return;
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(captureKey),
          );
          await tester.runAsync(() async {
            final frame = await boundary.toImage(pixelRatio: 1);
            try {
              expect(
                [frame.width, frame.height],
                [window.width.toInt(), window.height.toInt()],
              );
              final png = (await frame.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              await File(p.join(captureDir, '$id-$suffix.png')).writeAsBytes(
                png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
              );
            } finally {
              frame.dispose();
            }
          });
        }

        final closed = tester.getRect(surface);
        final field = tester.getRect(_key('prompt-editor'));
        final trigger = _key('toggle-agent');
        expect(field.contains(tester.getCenter(trigger)), isTrue);
        expect(tester.getCenter(trigger).dx, greaterThan(field.center.dx));
        await snapshot('closed');
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        expect(tester.widget<IconButton>(trigger).isSelected, isTrue);
        final panel = tester.getRect(_key('agent-panel'));
        final opened = tester.getRect(surface);
        expect(panel.left, greaterThan(field.right));
        expect(panel.right, lessThanOrEqualTo(window.width));
        if (window.width == 840) {
          expect(opened, closed);
          expect(panel.left, lessThan(opened.right));
        } else {
          expect(opened.width, lessThan(closed.width));
          expect(panel.left, greaterThanOrEqualTo(opened.right));
        }
        await snapshot('open');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_key('hide-agent'), findsNothing);
        expect(tester.widget<IconButton>(trigger).focusNode!.hasFocus, isTrue);
        expect(tester.getRect(surface), closed);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
