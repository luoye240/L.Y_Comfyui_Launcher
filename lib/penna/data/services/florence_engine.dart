import 'dart:io';
import 'dart:typed_data';

import 'package:onnxruntime/onnxruntime.dart';

import '../../core/harness/local/florence.dart';
import '../../l10n/l10n.dart';
import 'onnx_model.dart';

/// Florence-2 ONNX inference engine backed by `onnxruntime` FFI bindings.
class FlorenceEngine {
  FlorenceEngine._({
    required this.vision,
    required this.embed,
    required this.encoder,
    required this.decoder,
    required this.tokenizer,
    required this.past,
  });

  final OrtSession vision, embed, encoder, decoder;
  final FlorenceTokenizer tokenizer;
  final Map<String, List<int>> past;

  static Future<FlorenceEngine> load(String dir) async {
    final sep = Platform.pathSeparator;
    final tokenizerFile = [
      File('$dir$sep$florenceTokenizer'),
      File('${Directory(dir).parent.path}$sep$florenceTokenizer'),
    ].where((f) => f.existsSync()).firstOrNull;
    if (tokenizerFile == null) {
      throw FlorenceException(tr('缺少 tokenizer.json'));
    }
    final sessions = <OrtSession>[];
    try {
      for (final name in florenceOnnx) {
        sessions.add(openOrtSession('$dir$sep$name'));
      }
      final decoder = sessions[0];
      final past = <String, List<int>>{
        for (var i = 0; i < decoder.inputCount; i++)
          if (decoder.inputNames[i].startsWith('past_key_values.'))
            decoder.inputNames[i]: ortSessionInputShape(decoder, i),
      };
      return FlorenceEngine._(
        decoder: decoder,
        vision: sessions[1],
        embed: sessions[2],
        encoder: sessions[3],
        tokenizer: FlorenceTokenizer.parse(await tokenizerFile.readAsString()),
        past: past,
      );
    } on FlorenceException {
      for (final s in sessions.reversed) {
        s.release();
      }
      rethrow;
    } on Object catch (e) {
      for (final s in sessions.reversed) {
        s.release();
      }
      throw FlorenceException(tr('模型加载失败:{0}', [_brief(e)]));
    }
  }

  Future<void> close() async {
    for (final s in [vision, embed, encoder, decoder]) {
      s.release();
    }
  }

  Future<String> caption(
    Float32List pixels,
    String task, {
    bool Function()? stale,
  }) async {
    final made = <OrtValue>[];
    final runOptions = OrtRunOptions();
    OrtValueTensor value(List data, List<int> shape) {
      final v = OrtValueTensor.createTensorWithDataList(data, shape);
      made.add(v);
      return v;
    }

    Map<String, OrtValue> runSession(
      OrtSession s,
      Map<String, OrtValue> feeds,
    ) {
      final names = s.outputNames;
      final outs = s.run(runOptions, feeds, names);
      final map = <String, OrtValue>{};
      for (var i = 0; i < names.length && i < outs.length; i++) {
        final v = outs[i];
        if (v != null) {
          made.add(v);
          map[names[i]] = v;
        }
      }
      return map;
    }

    try {
      final size = florenceImageSize;
      final image = runSession(vision, {
        'pixel_values': value(pixels, [1, 3, size, size]),
      }).values.first;
      final ids = tokenizer.encodePrompt(florencePrompt(task));
      final text = runSession(embed, {
        'input_ids': value(Int64List.fromList(ids), [1, ids.length]),
      }).values.first;
      final a = ortTensorFloats(image);
      final b = ortTensorFloats(text);
      final width = ortTensorShape(image).last;
      final length = (a.length + b.length) ~/ width;
      final joined = Float32List(a.length + b.length)
        ..setAll(0, a)
        ..setAll(a.length, b);
      final mask = value(Int64List(length)..fillRange(0, length, 1), [
        1,
        length,
      ]);
      final hidden = runSession(encoder, {
        'inputs_embeds': value(joined, [1, length, width]),
        'attention_mask': mask,
      }).values.first;
      final tokens = _generate(hidden, mask, stale, runOptions);
      return tokenizer.decode(tokens).trim();
    } on FlorenceException {
      rethrow;
    } on Object catch (e) {
      throw FlorenceException(tr('推理失败:{0}', [_brief(e)]));
    } finally {
      runOptions.release();
      for (final v in made) {
        v.release();
      }
    }
  }

  List<int> _generate(
    OrtValue hidden,
    OrtValue mask,
    bool Function()? stale,
    OrtRunOptions runOptions,
  ) {
    final cache = <String, OrtValue>{};
    final generated = [florenceDecoderStart];
    try {
      for (final e in past.entries) {
        cache[e.key] = OrtValueTensor.createTensorWithDataList(
          Float32List(0),
          [1, e.value[1], 0, e.value[3]],
        );
      }
      for (var step = 0; step < florenceMaxTokens; step++) {
        if (stale?.call() ?? false) break;
        final made = <OrtValue>[];
        try {
          final ids = OrtValueTensor.createTensorWithDataList(
            Int64List.fromList([generated.last]),
            [1, 1],
          );
          made.add(ids);
          final useCache = OrtValueTensor.createTensorWithDataList(
            [step > 0],
            [1],
          );
          made.add(useCache);
          final embedOut = embed.run(runOptions, {'input_ids': ids});
          for (final o in embedOut) {
            if (o != null) made.add(o);
          }
          final stepEmbeds = embedOut.first!;

          final decOuts = decoder.run(runOptions, {
            'encoder_attention_mask': mask,
            'encoder_hidden_states': hidden,
            'inputs_embeds': stepEmbeds,
            'use_cache_branch': useCache,
            ...cache,
          });
          final outNames = decoder.outputNames;
          final outMap = <String, OrtValue>{};
          for (var i = 0; i < outNames.length && i < decOuts.length; i++) {
            final v = decOuts[i];
            if (v != null) {
              made.add(v);
              outMap[outNames[i]] = v;
            }
          }

          final logits = outMap['logits']!;
          final scores = ortTensorFloats(logits);
          for (final e in outMap.entries) {
            final name = e.key.replaceFirst('present.', 'past_key_values.');
            if (e.key.startsWith('present.') &&
                cache.containsKey(name) &&
                ortTensorShape(e.value).every((d) => d > 0)) {
              cache[name]!.release();
              cache[name] = e.value;
              made.remove(e.value);
            }
          }
          final vocab = ortTensorShape(logits).last;
          final row = scores.sublist(scores.length - vocab);
          final next = generated.length == 1
              ? florenceBos
              : argmaxExcept(row, bannedNext(generated));
          generated.add(next);
          if (next == florenceEos) break;
        } finally {
          for (final v in made) {
            v.release();
          }
        }
      }
    } finally {
      for (final v in cache.values) {
        v.release();
      }
    }
    return generated;
  }
}

String _brief(Object error) {
  final text = error.toString().trim();
  return text.length > 200 ? '${text.substring(0, 200)}…' : text;
}
