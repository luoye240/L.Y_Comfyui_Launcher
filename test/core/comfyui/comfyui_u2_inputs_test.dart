import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/core/comfyui/comfyui_agent_draft.dart';
import 'package:nai_launcher/core/comfyui/comfyui_workflow_import.dart';
import 'package:path/path.dart' as p;

import '../../helpers/comfyui_fixture.dart';
import '../../helpers/comfyui_u2_fixture.dart';

void main() {
  late ComfyUITestFixture server;
  late Directory directory;
  late ComfyUIGenerationService service;
  late List<File> localFiles;

  setUp(() async {
    server = await ComfyUITestFixture.start();
    u2InstallNodes(server);
    server.onSubmit = (id, _) async => server.complete(id);
    directory = Directory.systemTemp.createTempSync('workbench-u2-');
    service = ComfyUIGenerationService(
      taskDirectory: directory,
      pollInterval: const Duration(milliseconds: 20),
    );
    final fixtures = Platform.environment['COMFYUI_U2_FIXTURES'];
    localFiles = [
      for (final (index, name) in const ['a', 'b'].indexed)
        if (fixtures != null)
          File(p.join(fixtures, 'images', 'u0-reference-$name.png'))
        else
          File(p.join(directory.path, 'reference-$name.png'))..writeAsBytesSync(
            image.encodePng(image.Image(width: 16 + index, height: 16)),
          ),
    ];
  });

  tearDown(() async {
    await service.stopTrackingAll();
    await server.close();
    await directory.delete(recursive: true);
  });

  ComfyUITextToImageParameters parameters(
    WorkflowTemplate template, {
    int width = 832,
    int height = 1216,
    bool appendRoles = false,
    List<ComfyUIPromptRole> roles = const [],
    Map<String, String> referenceImages = const {},
  }) => ComfyUITextToImageParameters(
    importedWorkflow: template,
    positive: 'Harbor under clear skies',
    negative: 'sea fog',
    seed: 94625,
    width: width,
    height: height,
    steps: 25,
    cfg: 5.2,
    appendRoles: appendRoles,
    roles: roles,
    referenceImages: referenceImages,
  );

  Future<ComfyUIGenerationRecord> run(
    ComfyUITextToImageParameters parameters,
  ) => service.start(serverUrl: server.url, parameters: parameters).done;

  for (final refs in [0, 1, 2]) {
    test(
      'U0 workflow with $refs reference slots submits exactly the bound fields',
      () async {
        final source = u2FixtureGraph(refs);
        final template = u2Bind(source, refs, server);
        final branch = comfyUIOutputBranch(source, '7');
        validateImportedWorkflow(
          branch,
          {
            for (final entry in server.nodes.entries)
              entry.key: {
                'input': {'required': entry.value},
              },
          },
          output: '7',
          allowUnselectedReferences: true,
        );
        expect(template.inputSlots.length, refs);
        expect(template.inputSlots.map((slot) => slot.nodeId), [
          if (refs > 0) '10',
          if (refs > 1) '11',
        ]);
        final result = await run(
          parameters(
            template,
            referenceImages: {
              for (final (index, slot) in template.inputSlots.indexed)
                slot.id: localFiles[index].path,
            },
          ),
        );
        expect(
          result.status,
          ComfyUIGenerationStatus.completed,
          reason: result.detail,
        );
        final graph = server.posts.single['prompt'] as Map;
        expect(server.uploadBodies, hasLength(refs));
        for (final (index, slot) in template.inputSlots.indexed) {
          final multipart = server.uploadBodies[index];
          expect(multipart, contains('name="overwrite"\r\n\r\nfalse'));
          expect(
            multipart,
            contains(latin1.decode(localFiles[index].readAsBytesSync())),
          );
          expect(
            graph[slot.nodeId]['inputs']['image'],
            server.uploadedNames[index],
          );
        }
        final allBoundFields = {
          for (final slot in template.slots.where((slot) => slot.field != null))
            (slot.nodeId, slot.field),
        };
        expect(graph.keys, branch.keys);
        for (final node in graph.keys) {
          expect(graph[node]['class_type'], branch[node]['class_type']);
          final actual = graph[node]['inputs'] as Map;
          final original = branch[node]['inputs'] as Map;
          expect(actual.keys, original.keys);
          for (final field in original.keys) {
            if (!allBoundFields.contains((node, field))) {
              expect(actual[field], original[field], reason: '#$node.$field');
            }
          }
        }
        expect(graph['2']['inputs']['text'], 'Harbor under clear skies');
        expect(graph['3']['inputs']['text'], 'sea fog');
        expect(graph['5']['inputs']['seed'], 94625);
        expect(graph['5']['inputs']['steps'], 25);
        expect(graph['5']['inputs']['cfg'], 5.2);
        expect(graph.containsKey('90'), isFalse);
        expect(graph.containsKey('91'), isFalse);
        final restored = await service.store.read(result.taskId);
        expect(restored!.parameters.seed, 94625);
        expect(
          restored.parameters.referenceImages,
          result.parameters.referenceImages,
        );
      },
    );
  }

  test(
    'approved in-memory reference follows native upload and stays out of history',
    () async {
      final template = u2Bind(u2FixtureGraph(1), 1, server);
      final slot = template.inputSlots.single;
      final bytes = image.encodePng(image.Image(width: 16, height: 16));
      final task = service.start(
        serverUrl: server.url,
        parameters: parameters(template),
        referenceUploads: {slot.id: (bytes: bytes, extension: '.png')},
      );
      final result = await task.done;
      expect(
        result.status,
        ComfyUIGenerationStatus.completed,
        reason: result.detail,
      );
      expect(server.uploadBodies.single, contains(latin1.decode(bytes)));
      expect(
        server.posts.single['prompt'][slot.nodeId]['inputs']['image'],
        server.uploadedNames.single,
      );
      expect(result.parameters.referenceImages, isEmpty);
      final record = (await service.store.read(task.id))!;
      expect(record.parameters.referenceImages, isEmpty);
      expect(jsonEncode(record.toJson()), isNot(contains(base64Encode(bytes))));
    },
  );

  test('reference grant cannot be applied to another slot', () async {
    final template = u2Bind(u2FixtureGraph(1), 1, server);
    final task = service.start(
      serverUrl: server.url,
      parameters: parameters(template),
      referenceUploads: {
        'reference:some-other-input': (
          bytes: image.encodePng(image.Image(width: 16, height: 16)),
          extension: '.png',
        ),
      },
    );
    final result = await task.done;
    expect(result.status, ComfyUIGenerationStatus.failed);
    expect(result.detail, contains('not an active workflow input'));
    expect(server.uploadBodies, isEmpty);
    expect(server.posts, isEmpty);
  });

  test(
    'missing or failed second upload leaves zero submissions and a retry submits once',
    () async {
      final template = u2Bind(u2FixtureGraph(2), 2, server);
      final first = template.inputSlots[0].id;
      final second = template.inputSlots[1].id;
      final missing = await run(
        parameters(
          template,
          referenceImages: {
            first: localFiles.first.path,
            second: p.join(directory.path, 'deleted.png'),
          },
        ),
      );
      expect(missing.status, ComfyUIGenerationStatus.failed);
      expect(missing.detail, contains('#11.image'));
      expect(server.posts, isEmpty);
      expect(server.uploadBodies, isEmpty);

      server.failUploadAt = 2;
      final ready = parameters(
        template,
        referenceImages: {
          first: localFiles.first.path,
          second: localFiles.last.path,
        },
      );
      final failed = await run(ready);
      expect(failed.status, ComfyUIGenerationStatus.failed);
      expect(server.uploadBodies, hasLength(2));
      expect(server.posts, isEmpty);

      final retried = await run(ready);
      expect(
        retried.status,
        ComfyUIGenerationStatus.completed,
        reason: retried.detail,
      );
      expect(server.uploadBodies, hasLength(4));
      final graph = server.posts.single['prompt'] as Map;
      expect(graph['10']['inputs']['image'], 'server-reference-3.png');
      expect(graph['11']['inputs']['image'], 'server-reference-4.png');
    },
  );

  test(
    'reachable loaders honor a known inactive switch and diagnose unsupported active inputs',
    () {
      final graph = u2FixtureGraph(0);
      graph['10'] = u2Node('LoadImageMask', {'image': 'picked.png'});
      graph['98'] = u2Node('ComfySwitchNode', {
        'switch': false,
        'on_true': ['10', 0],
        'on_false': ['6', 0],
      });
      graph['7']['inputs']['images'] = ['98', 0];
      final branch = comfyUIOutputBranch(graph, '7');
      final definitions = {
        for (final entry in server.nodes.entries)
          entry.key: {
            'input': {'required': entry.value},
          },
      };
      expect(comfyUIReferenceSlots(branch, '7'), isEmpty);
      validateImportedWorkflow(
        branch,
        definitions,
        output: '7',
        allowUnselectedReferences: true,
      );
      graph['98']['inputs']['switch'] = true;
      expect(
        () => validateImportedWorkflow(
          branch,
          definitions,
          output: '7',
          allowUnselectedReferences: true,
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('unsupported reference'),
          ),
        ),
      );
    },
  );

  test('a runtime preview branch can keep its valid server fallback', () async {
    final graph = u2FixtureGraph(0);
    graph['10'] = u2Node('LoadImage', {'image': 'server-fallback.png'});
    graph['96'] = u2Node('PreviewAvailability', {});
    graph['98'] = u2Node('ComfySwitchNode', {
      'switch': ['96', 0],
      'on_true': ['6', 0],
      'on_false': ['10', 0],
    });
    graph['7']['inputs']['images'] = ['98', 0];
    server.nodes['PreviewAvailability'] = {};
    server.nodes['LoadImage'] = {
      'image': [
        ['server-fallback.png'],
      ],
    };
    final template = u2Bind(graph, 0, server);
    expect(template.inputSlots.single.required, isFalse);
    final started = await run(parameters(template));
    expect(
      started.status,
      ComfyUIGenerationStatus.completed,
      reason: started.detail,
    );
    expect(server.uploadBodies, isEmpty);
    expect(server.posts.single['prompt']['10'], graph['10']);

    server.nodes['LoadImage'] = {
      'image': [<String>[]],
    };
    final missing = await run(parameters(template));
    expect(missing.status, ComfyUIGenerationStatus.failed);
    expect(missing.detail, contains('#10 (LoadImage).image'));
    expect(server.posts, hasLength(1));
  });

  test(
    'current server step, 16 multiples, and fixed dimensions determine submission',
    () async {
      final graph = u2FixtureGraph(0);
      final template = u2Bind(graph, 0, server);
      final good = await run(parameters(template, width: 832, height: 1216));
      expect(
        good.status,
        ComfyUIGenerationStatus.completed,
        reason: good.detail,
      );
      final unsuitable = await run(parameters(template, width: 833));
      expect(unsuitable.status, ComfyUIGenerationStatus.failed);
      expect(server.posts, hasLength(1));
      u2InstallNodes(server, sizeStep: 64);
      final outside = await run(parameters(template, width: 848));
      expect(outside.detail, contains('current node step'));
      expect(server.posts, hasLength(1));

      final fixed = u2Bind(graph, 0, server, omitSize: true);
      final restored = await run(parameters(fixed, width: 833, height: 345));
      expect(
        restored.status,
        ComfyUIGenerationStatus.completed,
        reason: restored.detail,
      );
      expect(server.posts.last['prompt']['4'], graph['4']);
    },
  );

  test(
    'named roles preserve independent binding, fallback order, seed and LoRA order',
    () {
      final graph = u2FixtureGraph(0);
      graph['22'] = u2Node('CLIPTextEncode', {
        'text': 'default character',
        'clip': ['8', 0],
      });
      graph['23'] = u2Node('ConditioningCombine', {
        'conditioning_1': ['2', 0],
        'conditioning_2': ['22', 0],
      });
      graph['5']['inputs']['positive'] = ['23', 0];
      final bound = u2Bind(graph, 0, server, roleNodes: ['22']);
      final firstSlot = bound.parameterSlots.singleWhere(comfyUIRoleSlot).id;
      const b = ComfyUIPromptRole(id: 'b', name: 'Sailor', text: 'blue coat');
      final a = ComfyUIPromptRole(
        id: 'a',
        name: 'Guide',
        text: 'red scarf',
        slotId: firstSlot,
      );
      final independent = parameters(bound, roles: [b, a], appendRoles: true);
      final bindingGraph = ComfyUITextToImage.build(independent);
      expect(bindingGraph['2']['inputs']['text'], independent.positive);
      expect(bindingGraph['22']['inputs']['text'], 'red scarf');

      final template = u2Bind(graph, 0, server);
      final fallback = parameters(template, roles: [b, a], appendRoles: true);
      expect(
        fallback.effectivePositive,
        'Harbor under clear skies\nblue coat\nred scarf',
      );
      final native = ComfyUITextToImageParameters(
        checkpoint: 'base.safetensors',
        positive: fallback.positive,
        roles: fallback.roles,
        appendRoles: true,
        seed: 94625,
        loras: const [
          ComfyUILora(name: 'second.safetensors', modelStrength: 0.4),
          ComfyUILora(name: 'first.safetensors', clipStrength: 0.7),
        ],
        referenceImages: const {'private': 'unshared-path.png'},
      );
      final configuration = ComfyUIAgentConfiguration(
        serverUrl: server.url,
        parameters: native,
        randomSeed: true,
        missingLoras: [],
      );
      expect(
        jsonEncode(configuration.description),
        isNot(contains('unshared-path')),
      );
      final draft = configuration.prepare('A harbor', 'fog');
      final resolved = draft.resolve(draft.positive, draft.negative);
      final saved = ComfyUITextToImageParameters.fromJson(
        jsonDecode(jsonEncode(resolved.toJson())) as Map<String, dynamic>,
      );
      expect(saved.positive, 'A harbor');
      expect(saved.effectivePositive, 'A harbor\nblue coat\nred scarf');
      expect(saved.seed, draft.seed);
      final submitted = ComfyUITextToImage.build(saved);
      expect(submitted['5']['inputs']['seed'], draft.seed);
      expect(submitted['2']['inputs']['text'], saved.effectivePositive);
      expect(submitted['8']['inputs']['lora_name'], 'second.safetensors');
      expect(submitted['8']['inputs']['strength_model'], 0.4);
      expect(submitted['9']['inputs']['lora_name'], 'first.safetensors');
      expect(submitted['9']['inputs']['strength_clip'], 0.7);
      expect(submitted['9']['inputs']['model'], ['8', 0]);
    },
  );
}
