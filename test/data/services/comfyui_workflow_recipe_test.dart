import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/workflow_template.dart';
import 'package:nai_launcher/core/comfyui/comfyui_text_to_image.dart';
import 'package:nai_launcher/core/comfyui/lora_knowledge.dart';
import 'package:nai_launcher/data/services/comfyui_workflow_recipe.dart';

void main() {
  test(
    'recipes save only samples and ordered LoRAs; isolate graphs; do not overwrite names',
    () async {
      final d = await Directory.systemTemp.createTemp('ly-recipe-fixture-');
      addTearDown(() => d.delete(recursive: true));
      final store = WorkflowRecipeStore(d);
      WorkflowTemplate flow(String id, int steps) => WorkflowTemplate(
        id: id,
        name: 'fixture',
        description: '',
        slots: [],
        workflowJson: {
          's': {
            'class_type': 'KSampler',
            'inputs': {'steps': steps},
          },
        },
      );
      final f = WorkflowRecipe.scopeFor(flow('moss', 18));
      WorkflowRecipe sample(String name) => WorkflowRecipe(
        scope: f,
        name: name,
        sampling: {
          'steps': 18,
          'cfg': 3,
          'positive': 'do-not-store',
          'negative': 'not-in-recipe',
        },
        nodes: {
          '599': {'steps': 8, 'cfg': 1, 'secret': 'forbidden'},
          '858': {'steps': 12, 'cfg': 1},
        },
        loras: [
          const ComfyUILora(name: 'b', modelStrength: .35),
          const ComfyUILora(name: 'a', active: false),
        ],
        edits: [],
      );
      await store.add(sample('one'));
      await store.add(sample('two'));
      await expectLater(store.add(sample('one')), throwsFormatException);
      final rows = await store.list(f);
      expect(rows.map((r) => r.name), ['one', 'two']);
      expect(rows[0].nodes['858']!['steps'], 12);
      expect(rows[0].loras.map((l) => l.name), ['b', 'a']);
      expect(rows[0].loras.last.active, false);
      final json = await store.file.readAsString();
      expect(json.contains('positive'), false);
      expect(json.contains('negative'), false);
      expect(json.contains('secret'), false);
      expect(
        await store.list(WorkflowRecipe.scopeFor(flow('moss', 19))),
        isEmpty,
      );
      expect(
        await store.list(WorkflowRecipe.scopeFor(flow('anima', 18))),
        isEmpty,
      );
      await store.remove(f, 'one');
      expect((await store.list(f)).single.name, 'two');
    },
  );
  test(
    'defaults apply only to inherited flags, private always blocked, bulk legacy consent explicit',
    () async {
      final d = await Directory.systemTemp.createTemp('ly-policy-fixture-');
      addTearDown(() => d.delete(recursive: true));
      final k = LoraKnowledge(d);
      final h = 'a' * 64, h2 = 'b' * 64;
      expect((await k.read('new', h))['online'], true);
      expect((await k.read('new', h))['shared'], true);
      await k.save('new', h, {
        'source': 'unknown',
        'notes': 'LOCAL PRIVATE',
        'shared': false,
        'explicit_shared': true,
      });
      await k.setPermissionDefaults(false, true);
      final n = await k.read('new', h);
      expect(n['shared'], false);
      expect(n['online'], false);
      final p = await k.permissionPreview();
      expect(p['overrides'], 1);
      await k.save('private', h2, {
        'source': 'private',
        'online': true,
        'shared': true,
      });
      await k.setPermissionDefaults(true, true, adoptLegacy: true);
      expect((await k.read('private', h2))['online'], false);
      expect((await k.read('new', h))['shared'], false);
      await k.save('new', h, {
        'source': 'unknown',
        'shared': true,
        'explicit_shared': true,
      });
      final shared = await k.shared('new', h);
      expect(jsonEncode(shared).contains('LOCAL PRIVATE'), false);
    },
  );
}
