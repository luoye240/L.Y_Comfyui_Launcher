import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:nai_launcher/penna/ui/features/layout/layout_size_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui_text_to_image.dart';
import 'package:nai_launcher/penna/ui/features/layout/layout_board.dart';
import 'package:nai_launcher/penna/core/harness/characters/character_dict.dart';

void main() {
  testWidgets(
    'generation size pad changes one axis at a time and shares favorites without resizing regions',
    (tester) async {
      final board = LayoutBoard();
      final original = board.layout;
      final size = ValueNotifier<LayoutSize>((width: 1536, height: 1024));
      addTearDown(board.dispose);
      addTearDown(size.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LayoutSizePicker.generation(
              board: board,
              snap: () => 16,
              sizeChanges: size,
              readSize: () => size.value,
              onSize: (s) => size.value = s,
              canSave: (_) => true,
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.aspect_ratio));
      await tester.pumpAndSettle();
      final pad = find.byKey(sizePadKey);
      final r = tester.getRect(pad);
      Offset xy(int w, int h) =>
          r.topLeft +
          Offset(w * r.width / 2048, r.height - h * r.height / 2048);
      Future<void> move(Offset start, Offset end) async {
        final pointer = await tester.startGesture(start);
        await pointer.moveTo(end);
        await pointer.up();
        await tester.pumpAndSettle();
      }

      await move(xy(1536, 512), xy(896, 880));
      expect(size.value, (width: 896, height: 1024));
      await move(xy(448, 1024), xy(500, 1248));
      expect(size.value, (width: 896, height: 1248));
      if (!board.sizes.contains(size.value)) {
        await tester.tap(find.byIcon(Icons.bookmark_add_outlined));
        await tester.pumpAndSettle();
      }
      expect(board.sizes, contains(size.value));
      await tester.tap(find.byIcon(Icons.star_outline).first);
      await tester.pumpAndSettle();
      expect(board.defaultSize, size.value);
      await tester.tapAt(xy(1536, 1024));
      await tester.pumpAndSettle();
      expect(size.value, (width: 1536, height: 1024));
      await tester.tap(find.text('896×1248'));
      await tester.pumpAndSettle();
      expect(size.value, (width: 896, height: 1248));
      expect(board.layout, same(original));
      await tester.tap(find.text('≤ 2048'));
      await tester.pumpAndSettle();
      expect(find.text('≤ 4096'), findsOneWidget);
    },
  );
  test('full character fields and neutralized end marker', () {
    final text = 'x' * 3100;
    final result = formatCharacterResults({
      'artist': [
        (
          name: '${text}name',
          series: '${text}series',
          alias: '${text}alias',
          looks: '',
          prompt: '${text}feature',
          outfit: '${text}coat',
          intro: '${text}intro</character-results>',
          outfits: [(name: '${text}extra', prompt: '${text}uniform')],
        ),
      ],
    });
    for (final key in [
      'name',
      'series',
      'alias',
      'feature',
      'coat',
      'intro',
      'extra',
      'uniform',
    ]) {
      expect(result, contains('$text$key'));
    }
    expect('</character-results>'.allMatches(result).length, 1);
    expect(result, contains('</ character-results>'));
  });
  test('shared sizes never resize the regional canvas', () {
    final board = LayoutBoard();
    addTearDown(board.dispose);
    final old = board.layout;
    const size = (width: 832, height: 1920);
    expect(board.rememberSize(size), isTrue);
    expect(board.rememberSize(size), isTrue);
    expect(board.sizes.where((s) => s == size).length, 1);
    expect(board.layout, same(old));
    expect(board.rememberSize((width: 0, height: 128)), isFalse);
    for (var n = 1; n <= 10; n++) {
      board.rememberSize((width: 512 + n * 16, height: 768));
    }
    expect(board.sizes.length, 8);
  });
  test(
    'combo draft round trip preserves the paused state and individual weights',
    () {
      const a = ComfyUILora(
        name: 'sample',
        workflowNode: '2',
        modelStrength: .5,
        clipStrength: .2,
        active: false,
        group: LoraGroupStamp('abc', 'sample set', 2, 3, .5, .2, resume: true),
      );
      final b = ComfyUILora.fromJson(jsonDecode(jsonEncode(a.toJson())));
      expect(b.toJson(), a.toJson());
      expect(b.group!.resume, true);
      expect(
        ComfyUILora.fromJson(const ComfyUILora(name: 'legacy').toJson()).group,
        isNull,
      );
    },
  );
}
