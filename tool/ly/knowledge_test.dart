// Run directly with Dart. Only synthetic headers, fake URLs and a temporary store.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:nai_launcher/core/comfyui/lora_knowledge.dart';

void check(bool ok, String label) {
  if (!ok) throw StateError(label);
  stdout.writeln('PASS $label');
}

Future<void> denied(Future<dynamic> operation, String code) async {
  try {
    await operation;
  } on KnowledgeError catch (e) {
    check(e.code == code, code);
    return;
  }
  throw StateError('Expected $code');
}

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('ly-knowledge-');
  try {
    final file = File('${dir.path}/fixture.safetensors');
    final bytes = utf8.encode(
      jsonEncode({
        '__metadata__': {
          'ss_tag_frequency': jsonEncode({
            'private-folder': {'sky': 2},
            'group': {'sky': 4, 'ink': 1},
          }),
          'ss_network_dim': '16',
          'secret': 'hidden',
        },
      }),
    );
    await file.writeAsBytes([
      ...(ByteData(
        8,
      )..setUint64(0, bytes.length, Endian.little)).buffer.asUint8List(),
      ...bytes,
    ]);
    final header = await readLoraHeader(file);
    check(
      header['training_tags']['sky'] == 6 &&
          !jsonEncode(header).contains('private-folder') &&
          !header.containsKey('secret'),
      'training tags and allowlist',
    );
    final h = await localLoraDigest(file);
    await file.writeAsBytes(List.filled(8, 255));
    await denied(readLoraHeader(file), 'invalid_header');
    var time = DateTime.utc(2026, 1, 1);
    final calls = <Uri>[];
    var response = 'ok';
    final store = LoraKnowledge(
      dir,
      now: () => time,
      fetch: (u) async {
        calls.add(u);
        if (response == 'offline') throw const SocketException('mock');
        if (response == 'missing') return null;
        if (u.host == 'huggingface.co') {
          return {
            'siblings': [
              {
                'lfs': {'sha256': h},
              },
            ],
          };
        }
        if (u.path.startsWith('/api/v1/models/')) {
          return {
            'creator': {'username': 'artist'},
            'description': '<b>ink</b>',
          };
        }
        return {
          'id': 4,
          'modelId': 1,
          'model': {
            'name': 'sample',
            'mode': response == 'removed' ? 'Archived' : null,
          },
          'files': [
            {
              'hashes': {
                'SHA256': response == 'mismatch' ? 'b' * 64 : h.toUpperCase(),
              },
            },
          ],
          'images': [
            {'url': 'never-cache'},
          ],
          'trainedWords': ['ink'],
        };
      },
    );
    const n = 'folder/ink.safetensors';
    await store.save(n, null, {
      'source': 'qq',
      'notes': 'local-only',
      'observations': 'secret',
      'header': header,
    });
    await denied(store.research(n, null), 'hash_required');
    await store.save(n, h, {
      'source': 'private',
      'online': true,
      'shared': true,
    });
    await denied(store.research(n, h), 'offline');
    await denied(store.shared(n, h), 'not_shared');
    check(calls.isEmpty, 'no network by default or for private entries');
    await store.save(n, h, {'source': 'qq', 'online': true, 'shared': true});
    final entries = await Future.wait([
      store.research(n, h, external: true),
      store.research(n, h),
    ]);
    check(
      entries.first['status'] == 'matched' &&
          entries.first['public']['author'] == 'artist' &&
          calls.length == 2,
      'coalesced version and author lookup',
    );
    check(
      calls.first.path.endsWith(h) && !calls.first.toString().contains('ink'),
      'hash only',
    );
    await store.research(n, h, external: true, refresh: true);
    check(calls.length == 2, 'positive cache');
    check(
      knowledgeArchived(entries.first) &&
          knowledgeIntroduction(entries.first) == 'ink',
      'verified agent lookup and public introduction',
    );
    check(
      !knowledgeArchived({'status': 'error', 'notes': 'test'}) &&
          !knowledgeArchived({
            'public': {'description': 'test'},
          }) &&
          knowledgeArchived({
            'analysis': [
              {'text': 'old'},
            ],
          }),
      'manual, failed and legacy records',
    );
    await store.save(n, h, {'source': 'qq', 'introduction': 'secret-intro'});
    await Future.wait([
      store.addAnalysis(n, h, 'soft'),
      store.addAnalysis(n, h, 'soft'),
      store.addAnalysis(n, h, 'dark'),
    ]);
    await store.saveExperiment(n, h, 'batch', 'initial', ['a']);
    await store.saveExperiment(n, h, 'batch', 'secret-lab', ['a', 'b']);
    final runs = (await store.read(n, h))['experiments'] as List;
    check(
      runs.single['text'] == 'secret-lab' && runs.single['tasks'].length == 2,
      'batch update',
    );
    final edited = await store.read(n, h);
    check(
      knowledgeIntroduction(edited) == 'secret-intro' &&
          knowledgeSuggestion(edited) == 'dark',
      'manual introduction survives newer agent analysis',
    );
    await store.save(n, h, {'source': 'qq', 'introduction': ''});
    final adopted = await store.read(n, h);
    check(
      knowledgeIntroduction(adopted) == 'dark' &&
          adopted['prior_introduction'] == 'secret-intro',
      'adopting analysis preserves previous introduction locally',
    );
    final safe = await store.shared(n, h);
    check(
      safe['analysis'].length == 2 &&
          !RegExp(
            'local-only|never-cache|secret|training_tags',
          ).hasMatch(jsonEncode(safe)),
      'separate layers and deduplication',
    );
    final localIndex = await store.searchIndex([n], (_) => h);
    final remoteIndex = await store.searchIndex([n], (_) => h, external: true);
    check(
      localIndex[n]!.contains('local-only') &&
          localIndex[n]!.contains('secret-lab') &&
          !remoteIndex[n]!.contains('secret-lab') &&
          !remoteIndex[n]!.contains('local-only') &&
          remoteIndex[n]!.contains('artist'),
      'local vs shared search',
    );
    final restored = await LoraKnowledge(dir).read('renamed', h);
    check(
      restored['notes'] == 'local-only' &&
          restored['public']['model_description'] == 'ink',
      'disk round trip and rename',
    );
    check(
      (await store.read(n, 'c' * 64))['notes'] == null,
      'same filename different hash',
    );
    time = time.add(const Duration(days: 8));
    response = 'missing';
    final missing = await store.research(n, h);
    check(
      missing['status'] == 'unknown' && missing['public']['title'] == 'sample',
      'missing does not erase evidence',
    );
    await store.research(n, h);
    check(calls.length == 3, 'negative cache');
    for (final entry in {
      'offline': 'error',
      'mismatch': 'unverified',
      'removed': 'removed',
    }.entries) {
      response = entry.key;
      check(
        (await store.research(n, h, refresh: true))['status'] == entry.value,
        entry.value,
      );
    }
    response = 'ok';
    await store.save(n, h, {
      'source': 'huggingface',
      'online': true,
      'link': 'https://other.invalid/x/y',
    });
    await denied(store.research(n, h), 'invalid_repo');
    await store.save(n, h, {
      'source': 'huggingface',
      'online': true,
      'link': 'https://huggingface.co/test/model',
    });
    final hf = await store.research(n, h);
    check(
      hf['public']['author'] == 'test' && !calls.last.toString().contains(h),
      'repository hash verified locally',
    );
    await store.save(n, h, {'source': 'qq', 'online': true, 'shared': true});
    await denied(
      store.addAnalysis(n, h, 'blocked', authorized: () => false),
      'revoked',
    );
    await denied(
      store.research(n, h, external: true, authorized: () => false),
      'offline',
    );
  } finally {
    await dir.delete(recursive: true);
  }
}
