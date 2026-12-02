import 'dart:async';
import 'dart:convert';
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

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 12));
  while (!ready() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(ready(), isTrue);
}

Future<void> _seedHistory(ComfyUIWorkbenchStore store) async {
  final tasks = ComfyUIGenerationStore(store.taskDirectory);
  final fixtures = Platform.environment['COMFYUI_R1_FIXTURES'];
  const ids = [
    '00000000-0000-4000-8000-000000000001',
    '00000000-0000-4000-8000-000000000002',
  ];
  final draft = ComfyUITextToImageParameters(
    checkpoint: 'base.safetensors',
    positive: '海港黎明，薄云和柔和的暖光，安静的街道',
    negative: '文字，水印',
    seed: 94620,
    width: 832,
    height: 1216,
    cfg: 4,
    steps: 28,
  );
  await store.save(
    ComfyUIWorkbenchSettings(
      serverUrl: store.defaultServerUrl,
      selectedPresetId: 'r1-harbor',
      presets: [
        ComfyUIWorkbenchPreset(
          id: 'r1-harbor',
          name: '海港示例',
          revision: 1,
          parameters: draft,
          randomSeed: false,
        ),
      ],
    ),
  );
  for (final (index, id) in ids.indexed) {
    await tasks.write(
      ComfyUIGenerationRecord(
        taskId: id,
        serverUrl: store.defaultServerUrl,
        clientId: 'r1-fixture',
        templateId: 'native-text-to-image',
        templateVersion: '1.0.0',
        source: ComfyUIGenerationSource.manual,
        status: ComfyUIGenerationStatus.completed,
        capabilities: const ComfyUIGenerationCapabilities(),
        completedAt: DateTime(2026, 11, 26, 10, index * 30),
        parameters: ComfyUITextToImageParameters(
          checkpoint: 'base.safetensors',
          positive: index == 0 ? '海港晨光' : '傍晚潮汐',
          seed: 94619 + index,
          width: index == 0 ? 64 : 96,
          height: index == 0 ? 96 : 64,
        ),
      ),
    );
    await tasks.saveImage(
      id,
      fixtures == null
          ? image.encodePng(image.Image(width: 64, height: 96))
          : await File(
              p.join(fixtures, 'gallery', 'tasks', id, 'output.png'),
            ).readAsBytes(),
    );
  }
  await store.saveCanvas(ComfyUICanvasLayout());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadStudioCaptureFonts);
  final captureDir = Platform.environment['COMFYUI_R1_CAPTURE_DIR'];
  const boundary = ValueKey('r1-preview');

  for (final size in [
    const Size(1920, 1080),
    const Size(1440, 950),
    const Size(840, 620),
  ]) {
    final id = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('R1 $id has stable columns, navigation and connection states', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      HttpOverrides.global = _LocalHttp();
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(() => HttpOverrides.global = null);
      final temp = Directory.systemTemp.createTempSync('workbench-r1-');
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      final store = ComfyUIWorkbenchStore(temp, defaultServerUrl: server.url);
      addTearDown(() async {
        await server.close();
        try {
          await temp.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
      });
      await tester.runAsync(() => _seedHistory(store));
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ComfyUIWorkbenchApp(store: store, locale: const Locale('zh')),
        ),
      );
      Finder connected() => find.byTooltip('ComfyUI · 已连接 · ${server.version}');
      await _until(tester, () => connected().evaluate().isNotEmpty);
      await tester.pumpAndSettle();

      Rect rect(String name) => tester.getRect(_key(name));
      Color dot() =>
          (tester.widget<DecoratedBox>(_key('connection-dot')).decoration
                  as BoxDecoration)
              .color!;
      final measurements = <String, Map<String, List<double>>>{};
      Future<void> snapshot(String state, List<String> panels) async {
        expect(tester.takeException(), isNull);
        measurements[state] = {
          for (final panel in panels)
            panel: [
              rect(panel).left,
              rect(panel).top,
              rect(panel).width,
              rect(panel).height,
            ],
        };
        if (captureDir == null) return;
        final render = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundary),
        );
        await tester.runAsync(() async {
          final frame = await render.toImage(pixelRatio: 1);
          try {
            expect(Size(frame.width.toDouble(), frame.height.toDouble()), size);
            final bytes = (await frame.toByteData(
              format: ui.ImageByteFormat.png,
            ))!.buffer.asUint8List();
            await File(
              p.join(captureDir, '$id-$state.png'),
            ).writeAsBytes(bytes);
          } finally {
            frame.dispose();
          }
        });
      }

      final compact = size.width == 840;
      final nav = rect('navigation');
      expect(nav, Rect.fromLTWH(0, 0, 48, size.height));
      expect(rect('generation-settings').left, nav.right);
      expect(rect('generation-settings').top, 0);
      expect(rect('generation-settings').bottom, size.height);
      expect(rect('result-surface').left, rect('generation-settings').right);
      expect(rect('result-surface').bottom, size.height);
      expect(_key('address'), findsNothing);
      expect(_key('agent-panel'), findsNothing);
      expect(dot(), const Color(0xff188048));

      if (!compact) {
        final history = rect('history-panel');
        expect(history.top, 0);
        expect(history.right, size.width);
        expect(history.left, rect('result-surface').right);
        expect(
          _key('history-00000000-0000-4000-8000-000000000002'),
          findsNothing,
        );
        const panels = [
          'navigation',
          'generation-settings',
          'result-surface',
          'history-panel',
        ];
        await snapshot('agent-closed', panels);
        await tester.tap(_key('toggle-agent'));
        await tester.pumpAndSettle();
        final agent = rect('agent-panel');
        expect(agent.top, 0);
        expect(agent.right, size.width);
        expect(rect('history-panel').right, agent.left);
        expect(rect('history-panel').width, history.width);
        await snapshot('agent-open', [...panels, 'agent-panel']);

        final draft = tester.widget<TextField>(_key('positive')).controller!;
        await tester.enterText(_key('positive'), '离屏草稿，切页后继续编辑');
        await tester.tap(_key('gallery-tab'));
        await tester.pumpAndSettle();
        expect(_key('local-gallery'), findsOneWidget);
        expect(_key('history-panel'), findsNothing);
        await tester.tap(_key('workspace-tab'));
        await tester.pumpAndSettle();
        expect(_key('agent-panel'), findsOneWidget);
        expect(draft.text, '离屏草稿，切页后继续编辑');
        await tester.tap(_key('hide-agent'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<IconButton>(_key('toggle-agent')).focusNode!.hasFocus,
          isTrue,
        );
        await tester.tap(_key('toggle-navigation'));
        await tester.pumpAndSettle();
        expect(rect('navigation').width, 176);
        await tester.tap(_key('toggle-navigation'));
        await tester.pumpAndSettle();
        expect(rect('navigation'), nav);
      } else {
        const panels = [
          'navigation',
          'generation-settings',
          'result-surface',
          'history-rail',
        ];
        expect(_key('history-panel'), findsNothing);
        expect(
          find.descendant(
            of: _key('connection-entry'),
            matching: find.byType(Text),
          ),
          findsNothing,
        );
        await snapshot('collapsed-connected', panels);
        final viewport = rect('result-surface');
        await tester.tap(_key('open-history'));
        await tester.pumpAndSettle();
        expect(rect('history-panel').right, size.width);
        await tester.tap(_key('toggle-agent'));
        await tester.pumpAndSettle();
        expect(rect('agent-panel').right, size.width);
        expect(rect('result-surface'), viewport);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_key('history-panel'), findsOneWidget);
        await tester.tap(_key('hide-history'));
        await tester.pumpAndSettle();
        await tester.tap(_key('toggle-parameters'));
        await tester.pumpAndSettle();
        expect(_key('generate'), findsNothing);
        expect(_key('toggle-agent'), findsNothing);
        await tester.tap(_key('toggle-parameters'));
        await tester.pumpAndSettle();
        expect(_key('generate'), findsOneWidget);

        await tester.tap(_key('connection-entry'));
        await tester.pumpAndSettle();
        expect(_key('address'), findsOneWidget);
        expect(rect('connection-popover').right, lessThanOrEqualTo(size.width));
        final started = Completer<void>();
        final paused = Completer<void>();
        server.beforeStats = () {
          if (!started.isCompleted) started.complete();
          return paused.future;
        };
        server.failStats = true;
        await tester.tap(_key('connect'));
        await _until(tester, () => started.isCompleted);
        expect(dot(), const Color(0xff737982));
        expect(find.byTooltip('ComfyUI · 正在连接'), findsOneWidget);
        paused.complete();
        await _until(
          tester,
          () => find.byTooltip('ComfyUI · 未连接').evaluate().isNotEmpty,
        );
        expect(dot(), const Color(0xffba3732));
        await tester.tapAt(const Offset(490, 200));
        await tester.pumpAndSettle();
        expect(_key('address'), findsNothing);
        final editor = find.byKey(const PageStorageKey('workbench-editor'));
        tester.widget<ListView>(editor).controller!.jumpTo(0);
        await tester.pumpAndSettle();
        await snapshot('collapsed-disconnected', panels);
        expect(server.posts, isEmpty);
      }

      if (captureDir != null) {
        final json = const JsonEncoder.withIndent('  ').convert(measurements);
        File(
          p.join(captureDir, '$id-layout.json'),
        ).writeAsStringSync('$json\n');
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
}
