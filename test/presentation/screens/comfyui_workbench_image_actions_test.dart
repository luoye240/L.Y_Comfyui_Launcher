import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/l10n/app_localizations.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_image_menu.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..idleTimeout = Duration.zero;
}

Uint8List _pngWithWorkflowMetadata() {
  final image = img.Image(width: 48, height: 32);
  img.fill(image, color: img.ColorRgba8(40, 120, 210, 255));
  image.textData = {
    'workflow': '{"nodes":[{"id":1,"type":"KSampler"}]}',
    'prompt': '{"1":{"class_type":"KSampler"}}',
  };
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  test('stripWorkbenchImageMetadata keeps pixels and drops workflow chunks', () async {
    final original = _pngWithWorkflowMetadata();
    final originalDecoded = img.decodePng(original)!;
    expect(originalDecoded.textData?['workflow'], isNotNull);
    expect(originalDecoded.textData?['prompt'], isNotNull);

    final stripped = await stripWorkbenchImageMetadata(original);
    final strippedDecoded = img.decodePng(stripped)!;
    expect(strippedDecoded.width, 48);
    expect(strippedDecoded.height, 32);
    expect(strippedDecoded.textData ?? const <String, String>{}, isEmpty);
    expect(strippedDecoded.hasExif, isFalse);
    expect(strippedDecoded.iccProfile, isNull);
    final pixel = strippedDecoded.getPixel(10, 10);
    expect([pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()], [40, 120, 210]);
  });

  test('copyWorkbenchOriginalImage writes file URI without stripping bytes', () async {
    final temp = Directory.systemTemp.createTempSync('wb-copy-original-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final file = File('${temp.path}/result.png')
      ..writeAsBytesSync(_pngWithWorkflowMetadata());

    Uri? captured;
    await copyWorkbenchOriginalImage(
      file.path,
      writeFileUri: (uri) async => captured = uri,
    );
    expect(captured, file.absolute.uri);
  });

  testWidgets('context menu supports original copy, pixel copy, and reveal', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('wb-menu-test-');
    addTearDown(() async {
      try {
        await temp.delete(recursive: true);
      } on FileSystemException catch (error) {
        if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
      }
    });
    final file = File('${temp.path}/sample.png')
      ..writeAsBytesSync(_pngWithWorkflowMetadata());

    String? copiedOriginalPath;
    Uint8List? copiedPixelBytes;
    String? copiedPromptText;
    String? revealedPath;
    var obfuscationTriggered = false;
    var importTriggered = false;
    var canvasTriggered = false;

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: GestureDetector(
                key: const ValueKey('target-image'),
                behavior: HitTestBehavior.opaque,
                onSecondaryTapDown: (details) => showWorkbenchImageContextMenu(
                  context,
                  globalPosition: details.globalPosition,
                  filePath: file.path,
                  promptText: 'masterpiece, sky',
                  copyOriginal: (path) async => copiedOriginalPath = path,
                  copyPixels: (bytes) async => copiedPixelBytes = bytes,
                  copyPrompt: (text) async => copiedPromptText = text,
                  revealFile: (path) async => revealedPath = path,
                  onSendToObfuscation: () => obfuscationTriggered = true,
                  onImportMetadata: () => importTriggered = true,
                  onPlaceOnCanvas: () => canvasTriggered = true,
                ),
                child: const SizedBox(width: 120, height: 120),
              ),
            ),
          ),
        ),
      ),
    );

    final target = find.byKey(const ValueKey('target-image'));

    Future<void> openMenu() async {
      await tester.tap(target, buttons: kSecondaryMouseButton);
      await tester.pump();
    }

    await openMenu();
    await tester.tap(find.text('Copy image (with metadata)'));
    await tester.pump();
    expect(copiedOriginalPath, file.path);

    await openMenu();
    await tester.tap(find.text('Copy image'));
    for (var i = 0; i < 40 && copiedPixelBytes == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    await tester.pump();
    expect(copiedPixelBytes, isNotNull);

    await openMenu();
    await tester.tap(find.text('Copy Prompt'));
    await tester.pump();
    expect(copiedPromptText, 'masterpiece, sky');

    await openMenu();
    await tester.tap(find.text('Send to Obfuscator'));
    await tester.pump();
    expect(obfuscationTriggered, isTrue);

    await openMenu();
    await tester.tap(find.text('Import Image Metadata'));
    await tester.pump();
    expect(importTriggered, isTrue);

    await openMenu();
    await tester.tap(find.text('Place on canvas'));
    await tester.pump();
    expect(canvasTriggered, isTrue);

    await openMenu();
    await tester.tap(find.text('Show in Folder'));
    await tester.pump();
    expect(revealedPath, file.path);
  });

  testWidgets('canvas result supports zoom, reset button, and right-click menu', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    HttpOverrides.global = _LocalHttp();
    final server = (await tester.runAsync(ComfyUITestFixture.start))!;
    final temp = Directory.systemTemp.createTempSync('wb-canvas-zoom-');
    final store = ComfyUIWorkbenchStore(temp, defaultServerUrl: server.url);
    addTearDown(() async {
      HttpOverrides.global = null;
      await server.close();
      try {
        await temp.delete(recursive: true);
      } on FileSystemException catch (error) {
        if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
      }
    });

    const taskId = '00000000-0000-4000-8000-000000000011';
    final pngBytes = _pngWithWorkflowMetadata();
    final tasks = ComfyUIGenerationStore(store.taskDirectory);
    await tester.runAsync(() async {
      await tasks.write(
        ComfyUIGenerationRecord(
          taskId: taskId,
          serverUrl: server.url,
          clientId: 'fixture',
          templateId: ComfyUITextToImage.animaTemplate.id,
          templateVersion: ComfyUITextToImage.animaTemplate.version,
          source: ComfyUIGenerationSource.manual,
          status: ComfyUIGenerationStatus.completed,
          capabilities: const ComfyUIGenerationCapabilities(
            clientPromptId: true,
            cancelById: true,
          ),
          completedAt: DateTime.utc(2026, 11, 27, 10, 1),
          parameters: ComfyUITextToImageParameters(
            anima: const ComfyUIAnimaModels(
              diffusionModel: 'anima_baseV10.safetensors',
              textEncoder: 'qwen_3_06b_base.safetensors',
              vae: 'qwen_image_vae.safetensors',
            ),
            positive: 'zoomable landscape',
            seed: 42,
          ),
        ),
      );
      await tasks.saveImage(taskId, pngBytes);
    });

    await tester.pumpWidget(
      ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
    );
    final galleryTab = find.byKey(const ValueKey('workbench-gallery-tab'));
    for (var i = 0; i < 200 && galleryTab.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    final resultZoom = find.byKey(const ValueKey('workbench-result-zoom'));
    expect(resultZoom, findsNothing);

    await tester.tap(galleryTab);
    await tester.pump();
    final tile = find.byKey(const ValueKey('workbench-gallery-$taskId'));
    for (var i = 0; i < 80 && tile.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(tile));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('workbench-gallery-workspace-$taskId')),
    );
    await mouse.removePointer();
    await tester.pump();
    expect(resultZoom, findsOneWidget);
    expect(find.byKey(const ValueKey('workbench-zoom-reset')), findsNothing);

    final viewer = tester.widget<InteractiveViewer>(resultZoom);
    viewer.transformationController!.value = Matrix4.diagonal3Values(2.0, 2.0, 1);
    await tester.pump();

    final reset = find.byKey(const ValueKey('workbench-zoom-reset'));
    expect(reset, findsOneWidget);
    expect(find.text('200%'), findsOneWidget);
    await tester.tap(reset);
    await tester.pump();
    expect(reset, findsNothing);

    await tester.tap(resultZoom, buttons: kSecondaryMouseButton);
    await tester.pump();
    expect(find.text('Copy image'), findsOneWidget);
    expect(find.text('Copy Prompt'), findsOneWidget);
    expect(find.text('Copy image (with metadata)'), findsOneWidget);
    expect(find.text('Send to Obfuscator'), findsOneWidget);
    expect(find.text('Import Image Metadata'), findsOneWidget);
    expect(find.text('Place on canvas'), findsOneWidget);
    expect(find.text('Show in Folder'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 20));
  });
}
