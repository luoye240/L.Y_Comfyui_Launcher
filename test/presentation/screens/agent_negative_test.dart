import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/penna/core/harness/draft_block.dart';
import 'package:nai_launcher/penna/core/harness/independent_search.dart';
import 'package:nai_launcher/penna/data/models/app_config.dart';

void main() {
  test('upgrade only unchanged old presets and preserve user settings', () {
    final preset = factoryPresets.firstWhere((p) => p.id == 'realistic');
    const previous = '你只处理文生图的【正面】提示词,不写负面提示词,也不负责出图。回答用用户的语言,提示词本身用英文。';
    final old = preset.systemPrompt.split('默认写文生图').first + previous;
    AgentPreset read(String text) => AppConfig.fromJson({
      'presetsVersion': 5,
      'presets': [
        preset.copyWith(systemPrompt: text, temperature: 0.2).toJson(),
      ],
    }).presets.single;
    expect(read(old).systemPrompt, preset.systemPrompt);
    expect(read(old).temperature, 0.2);
    expect(read('custom $old').systemPrompt, 'custom $old');
  });
  test('separate negative candidates per pass and keep positive annotations', () {
    final result = splitDrafts(
      '<draft>【主体】blue sky\n〔译〕蓝天</draft><negative>fog</negative><draft pass="2">stars\n【负向】noise\n〔译〕噪点</draft><negative pass="2">blur</negative>',
    );
    expect(result.negatives, {
      1: ['fog'],
      2: ['noise', 'blur'],
    });
    expect(result.drafts.map((d) => d.text), ['【主体】blue sky\n〔译〕蓝天', 'stars']);
  });
  test('headings, glosses, nested tags and plain positive words', () {
    for (final heading in [
      'Negative Prompt:',
      'Negative：',
      '【负面提示词】',
      '【负向】',
      '反向提示词：',
      '**Negative Prompt:**',
    ]) {
      final result = splitDrafts(
        '<draft>negative space, sky\n$heading\nblur, noise\n〔译〕模糊</draft>',
      );
      expect(result.drafts.single.text, 'negative space, sky');
      expect(result.negatives[1], ['blur, noise']);
    }
    final nested = splitDrafts(
      '<draft pass="2">stars<negative>blur</negative></draft>',
    );
    expect(nested.drafts.single.text, 'stars');
    expect(nested.negatives, {
      2: ['blur'],
    });
  });
  test('negative-only and incomplete drafts never enter positives', () {
    expect(splitDrafts('<draft>【负面】noise</draft>').drafts, isEmpty);
    expect(splitDrafts('<negative>noise</negative>').negatives[1], ['noise']);
    expect(splitDrafts('<negative>noise').negatives, isEmpty);
    expect(splitDrafts('<draft>sky\nNegative: blur').negatives, isEmpty);
    expect(splitDrafts('<draft>sky</draft>').negatives, isEmpty);
    expect(splitDrafts('【主体】sky\n【负面】noise').drafts.single.text, '【主体】sky');
  });
  test('explicit bare pairs and separate headings', () {
    final pair = splitDrafts('Positive prompt: sky\nNegative Prompt: fog');
    expect(pair.drafts.single.text, 'sky');
    expect(pair.negatives[1], ['fog']);
    expect(
      splitDrafts('<draft pass="2">sky</draft>\nNegative: fog').negatives[2],
      ['fog'],
    );
    expect(splitDrafts('Negative: this is a discussion').negatives, isEmpty);
  });
  test('new engines use their own response formats', () async {
    for (final (name, host, field) in [
      ('Exa', 'api.exa.ai', 'results'),
      ('Serper', 'google.serper.dev', 'organic'),
      ('SerpApi', 'serpapi.com', 'organic_results'),
      ('Jina Search', 's.jina.ai', 'data'),
    ]) {
      final cfg = const AppConfig().setSecret('search.$name', 'mock-key');
      final search = IndependentSearch(
        fetch: (uri, headers, body, page) async {
          expect(uri.host, host);
          expect(headers.values.join() + uri.toString(), contains('mock-key'));
          final row = {
            'title': 'title',
            if (name.startsWith('Serp'))
              'link': 'https://example.org'
            else
              'url': 'https://example.org',
            if (name == 'Exa')
              'highlights': ['sample']
            else if (name == 'Jina Search')
              'description': 'sample'
            else
              'snippet': 'sample',
          };
          return jsonEncode({
            field: [row],
          });
        },
      );
      final result = await search.run(cfg, 'sky');
      expect(result.failed, isFalse, reason: result.text);
      expect(result.text, contains('sample'));
      expect(result.text, isNot(contains('mock-key')));
    }
  });
  test(
    'Reader is opt-in, never forwards query strings or disabled reads',
    () async {
      final calls = <String>[];
      final search = IndependentSearch(
        fetch: (uri, headers, body, page) async {
          calls.add(uri.host);
          return 'page text';
        },
      );
      final cfg = const AppConfig().setSecret('search.Jina Search', 'mock');
      final reader = cfg.setField('search.jinaReader', 'on');
      await search.run(cfg, 'web_read https://example.org/');
      await search.run(reader, 'web_read https://example.org/');
      await search.run(reader, 'web_read https://example.org/path?q=test');
      await search.run(
        reader.setField('search.read', 'off'),
        'web_read https://example.org/',
      );
      expect(calls, ['example.org', 'r.jina.ai', 'example.org']);
    },
  );
}
