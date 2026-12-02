import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {}

Finder _key(String name) => find.byKey(ValueKey('workbench-$name'));

void main() {
  testWidgets(
    'gallery and statistics link the same archived works at desktop and compact widths',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 1000);
      HttpOverrides.global = _LocalHttp();
      final root = Directory.systemTemp.createTempSync(
        'workbench-gallery-stats-',
      );
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      final store = ComfyUIWorkbenchStore(root, defaultServerUrl: server.url);
      final tasks = ComfyUIGenerationStore(store.taskDirectory);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() async {
        HttpOverrides.global = null;
        await server.close();
        try {
          await root.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
      });

      const a = '00000000-0000-4000-8000-000000000001';
      const b = '00000000-0000-4000-8000-000000000002';
      const missing = '00000000-0000-4000-8000-000000000003';
      const failed = '00000000-0000-4000-8000-000000000004';
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final yesterday = DateTime(
        today.year,
        today.month,
        today.day - 1,
        23,
        59,
      );
      final png = image.encodePng(image.Image(width: 96, height: 64));
      ComfyUIGenerationRecord result(
        String id,
        DateTime date, {
        String? model = 'base.safetensors',
        ComfyUIGenerationSource source = ComfyUIGenerationSource.manual,
        ComfyUIGenerationStatus status = ComfyUIGenerationStatus.completed,
      }) => ComfyUIGenerationRecord(
        taskId: id,
        serverUrl: server.url,
        clientId: 'fixture',
        templateId: ComfyUITextToImage.template.id,
        templateVersion: ComfyUITextToImage.template.version,
        source: source,
        capabilities: const ComfyUIGenerationCapabilities(),
        status: status,
        completedAt: date,
        parameters: ComfyUITextToImageParameters(
          checkpoint: model,
          positive: 'Silver coast',
          seed: id == a ? 1729 : 918,
          loras: [if (id == a) const ComfyUILora(name: 'first.safetensors')],
        ),
      );
      await tester.runAsync(() async {
        await tasks.write(result(a, today));
        await tasks.write(
          result(b, yesterday, source: ComfyUIGenerationSource.agent),
        );
        await tasks.write(result(missing, today, model: null));
        await tasks.write(
          result(failed, today, status: ComfyUIGenerationStatus.failed),
        );
        await tasks.saveImage(a, png);
        await tasks.saveImage(b, png);
        await store.saveFavorites({a, failed});
      });

      Future<void> until(bool Function() ready) async {
        final end = DateTime.now().add(const Duration(seconds: 12));
        while (!ready() && DateTime.now().isBefore(end)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(ready(), isTrue);
      }

      Future<void> click(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      String count(String key) => tester.widget<Text>(_key(key)).data!;
      Future<void> statistics() async {
        await click(_key('statistics-tab'));
        await until(() => count('stats-storage') == '${png.length * 2} B');
      }

      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
      );
      await until(() => _key('positive').evaluate().isNotEmpty);
      await tester.enterText(_key('positive'), 'Independent draft');
      await click(_key('gallery-tab'));
      expect(count('gallery-match-count'), '3');
      await tester.enterText(
        _key('gallery-search'),
        'FIRST.safetensors silver',
      );
      await tester.pumpAndSettle();
      expect(count('gallery-match-count'), '1');
      await tester.tap(_key('gallery-select-$a'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(_key('gallery-details-$a'), findsOneWidget);
      expect(
        tester.getRect(_key('gallery-details')).left,
        greaterThan(tester.getRect(_key('gallery-$a')).right),
      );
      await tester.tap(_key('gallery-select-$a'));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tap(_key('gallery-select-$a'));
      await tester.pumpAndSettle();
      expect(_key('gallery-image-viewer'), findsOneWidget);
      await click(
        find.descendant(
          of: _key('gallery-image-viewer'),
          matching: find.byTooltip('Close'),
        ),
      );
      final artwork = find
          .descendant(
            of: _key('gallery-select-$a'),
            matching: find.byType(ColoredBox),
          )
          .first;
      Focus.of(tester.element(artwork)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(_key('gallery-image-viewer'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await click(_key('workspace-tab'));
      expect(
        tester.widget<TextField>(_key('positive')).controller!.text,
        'Independent draft',
      );

      await statistics();
      expect(count('stats-works'), '3');
      expect(count('stats-favorites'), '1');
      expect(count('stats-streak'), '2');
      expect(find.textContaining('2 active days'), findsOneWidget);
      expect(find.text('1 missing files'), findsOneWidget);

      Future<void> day(DateTime value, int expected) async {
        final calendar = find.byKey(const Key('stats-calendar-grid'));
        await tester.ensureVisible(calendar);
        final bounds = tester.getRect(calendar);
        final step = (bounds.width - 30) / 53;
        final column = value.weekday > today.weekday ? 51 : 52;
        await tester.tapAt(
          bounds.topLeft +
              Offset(
                30 + column * step + 4,
                18 + (value.weekday - 1) * step + 4,
              ),
        );
        await tester.pumpAndSettle();
        expect(count('gallery-match-count'), '$expected');
      }

      await day(today, 2);
      await statistics();
      await day(yesterday, 1);
      expect(_key('gallery-$b'), findsOneWidget);
      await statistics();
      await click(_key('stats-model-'));
      expect(count('gallery-match-count'), '1');
      expect(_key('gallery-$missing'), findsOneWidget);
      await until(() => find.text('Image unavailable').evaluate().isNotEmpty);
      await statistics();
      await click(_key('stats-size-96x64'));
      expect(count('gallery-match-count'), '2');
      expect(_key('gallery-$missing'), findsNothing);
      await statistics();
      await click(_key('stats-source-agent'));
      expect(count('gallery-match-count'), '1');
      expect(_key('gallery-$b'), findsOneWidget);

      tester.view.physicalSize = const Size(840, 620);
      await tester.pumpAndSettle();
      await statistics();
      await click(_key('stats-source-agent'));
      expect(count('gallery-match-count'), '1');
      await tester.tap(_key('gallery-select-$b'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(_key('gallery-details-$b'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await click(_key('gallery-details-restore'));
      expect(
        tester.widget<TextField>(_key('positive')).controller!.text,
        'Silver coast',
      );
      expect(server.posts, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
