import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui_text_to_image.dart';
import 'package:nai_launcher/core/comfyui/control_workflows.dart';
import 'package:nai_launcher/core/comfyui/workbench_control.dart';
import 'package:nai_launcher/core/comfyui/workflow_template.dart';

void main() {
  const id = 'workflow-7e67e05b-dd78-4f35-9531-669c67b622c0';
  test('graph fingerprint is required even for matching id and version', () {
    const impostor = WorkflowTemplate(
      id: id,
      name: 'synthetic',
      version: '1',
      description: '',
      slots: [],
      workflowJson: {},
    );
    expect(controlGptAstraProfile(impostor), isTrue);
    expect(controlUnsupportedReason(impostor), 'astra_profile_changed');
    expect(
      controlUnsupportedReason(ComfyUITextToImage.template, mode: 'image'),
      'unsupported_workflow_mode',
    );
  });
  final path = Platform.environment['LY_TEST_ASTRA_PROFILE'];
  if (path != null) {
    WorkflowTemplate installed() {
      final value =
          jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
      return WorkflowTemplate.fromJson(value['manifest'], value['api']);
    }

    test(
      'installed v1 uses native sampler in both explicit routes and no fallback path',
      () {
        final original = installed(), raw = controlWorkflowDigest(original);
        for (final mode in ['text', 'image']) {
          final issue = controlWorkflowIssue(original, mode: mode);
          expect([issue?.code, issue?.node], [null, null], reason: mode);
          final plan = controlExecutableTemplate(original, mode: mode);
          expect(plan.workflowJson['853']['inputs']['images'], ['691:239', 0]);
          expect(plan.workflowJson['691:239']['inputs']['samples'], [
            '691:1240',
            0,
          ]);
          expect(plan.workflowJson['691:1240']['inputs']['model'], [
            '299:751',
            0,
          ]);
          expect(plan.workflowJson['299:751']['inputs']['on_false'], ['72', 0]);
          expect(
            plan.workflowJson['72']['class_type'],
            'Lora Loader (LoraManager)',
          );
          final names = plan.workflowJson.values.map((n) => n['class_type']);
          expect(
            names,
            isNot(
              contains(
                anyOf(
                  'PromptExpand',
                  'AaaliceImagePicker',
                  'SimpleNotify',
                  'VRAM_Debug',
                  'ConditionalSaveImage',
                  'ImpactIfNone',
                  'PreviewAny',
                ),
              ),
            ),
          );
          expect(plan.workflowJson.keys, isNot(contains('1341:1340')));
          expect(
            plan.parameterSlots.map((x) => x.id),
            isNot(contains('image_review')),
          );
          expect(
            controlSamplerFields(original, mode: mode)['691:1240'],
            containsAll(['steps', 'cfg', 'sampler', 'scheduler', 'denoise']),
          );
          expect(controlFixedSeed(original, mode: mode), isTrue);
          final validRefs = ComfyUITextToImage.referenceSlots(
            plan,
            plan.workflowJson,
          );
          expect(validRefs.length, mode == 'image' ? 1 : 0);
          if (mode == 'image') {
            expect(validRefs.single.id, controlGptAstraImageSlot);
            expect(validRefs.single.required, isTrue);
            expect(validRefs.single.nodeId, '1576:1573');
            expect(
              plan.workflowJson['1576:1573']['inputs']['image'],
              '__ly_reference_required__',
            );
            expect(plan.workflowJson['691:1577']['inputs']['on_true'], [
              '691:1578',
              0,
            ]);
            expect(plan.workflowJson.keys, isNot(contains('76')));
          } else {
            expect(plan.workflowJson.keys, isNot(contains('1576:1573')));
            expect(plan.workflowJson['691:1577']['inputs']['on_false'], [
              '691:53',
              0,
            ]);
            expect(plan.workflowJson['691:53']['inputs']['batch_size'], 1);
          }
          Object? value(String key) => controlSlotDefault(
            plan,
            plan.parameterSlots.firstWhere((s) => s.id == key),
          );
          final width = mode == 'text' ? value('width') as int : 1024;
          final height = mode == 'text' ? value('height') as int : 1024;
          final overrides = controlOverrides(
            plan,
            {
              '691:1240': {'steps': 8, 'cfg': 1, 'denoise': 0.75},
            },
            {},
            allowed: (_, _) => true,
            samplers: [value('sampler') as String],
            schedulers: [value('scheduler') as String],
          );
          expect(overrides['691:1240']?['denoise'], 0.75);
          expect(
            () => controlOverrides(
              plan,
              {
                '691:1240': {'seed': 7},
              },
              {},
              allowed: (_, _) => true,
              samplers: [],
              schedulers: [],
            ),
            throwsA(isA<ControlError>()),
          );
          final graph = ComfyUITextToImage.build(
            ComfyUITextToImageParameters(
              importedWorkflow: plan,
              positive: 'synthetic',
              negative: '',
              seed: 42,
              width: width,
              height: height,
              steps: 8,
              cfg: 1,
              sampler: value('sampler') as String,
              scheduler: value('scheduler') as String,
              anima: ComfyUIAnimaModels(
                diffusionModel: value('diffusion_model') as String,
                textEncoder: value('text_encoder') as String,
                vae: value('vae') as String,
              ),
            ),
          );
          validateControlWindows(plan, graph, width: width, height: height);
          expect(graph['691:1240']['inputs']['steps'], 8);
          expect(graph['691:1240']['inputs']['seed'], 42);
          expect(graph['168']['inputs']['value'], 'synthetic');
          expect(controlWorkflowDigest(original), raw);
        }
      },
    );
    test(
      'edited exact profile fails closed rather than using a guessed branch',
      () {
        final t = installed();
        t.workflowJson['691:1577']['inputs']['on_true'] = ['1341:1340', 0];
        final issue = controlWorkflowIssue(t, mode: 'image');
        expect(issue, isA<ControlError>());
        expect(issue?.code, 'astra_profile_changed');
        expect(
          controlUnsupportedReason(t, mode: 'text'),
          'astra_profile_changed',
        );
      },
    );
  }
}
