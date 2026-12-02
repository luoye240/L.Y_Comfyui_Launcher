import 'dart:convert';

import 'comfyui_text_to_image.dart';
import 'workflow_template.dart';

class ComfyUIAgentConfiguration {
  ComfyUIAgentConfiguration({
    required this.serverUrl,
    required this.parameters,
    required this.randomSeed,
    required this.missingLoras,
    this.presetId,
    this.presetVersion,
    this.presetName,
    this.seedSlot,
    this.pass2Parameters,
    this.samePrompts = true,
  });

  final String serverUrl;
  final ComfyUITextToImageParameters parameters;
  final bool randomSeed;
  final List<String> missingLoras;
  final String? presetId, presetVersion, presetName;
  final WorkflowSlot? seedSlot;
  final ComfyUITextToImageParameters? pass2Parameters;
  final bool samePrompts;

  Map<String, Object> get _fields => parameters.toJson()
    ..remove('positive')
    ..remove('negative')
    ..remove('workflow_snapshot')
    ..remove('reference_images')
    ..remove('roles')
    ..remove('append_roles');

  Map<String, Object?> get description => {
    'preset': presetName,
    'template': ComfyUITextToImage.templateFor(parameters).id,
    'template_version': ComfyUITextToImage.templateFor(parameters).version,
    ..._fields,
    if (randomSeed) 'seed': 'random',
    'missing_loras': missingLoras,
    if (pass2Parameters != null) ...{
      'dual_pass': true,
      'same_prompts': samePrompts,
      'pass2_template': ComfyUITextToImage.templateFor(pass2Parameters!).name,
    },
  };

  String get signature => jsonEncode({
    'server_url': serverUrl,
    'preset_id': presetId,
    'preset_version': presetVersion,
    ...description,
    'reference_images': parameters.referenceImages,
    'roles': parameters.roles.map((role) => role.toJson()).toList(),
    'append_roles': parameters.appendRoles,
  });

  ComfyUIAgentDraft prepare(
    String positive,
    String negative, {
    String? pass2Positive,
    String? pass2Negative,
  }) => ComfyUIAgentDraft(
    configuration: this,
    seed: randomSeed
        ? ComfyUITextToImage.randomSeed(
            seedSlot ??
                ComfyUITextToImage.templateFor(
                  parameters,
                ).parameterSlots.firstWhere((slot) => slot.id == 'seed'),
          )
        : parameters.seed,
    positive: positive,
    negative: negative,
    pass2Positive: pass2Positive,
    pass2Negative: pass2Negative,
  );
}

class ComfyUIAgentDraft {
  const ComfyUIAgentDraft({
    required this.configuration,
    required this.seed,
    required this.positive,
    required this.negative,
    this.pass2Positive,
    this.pass2Negative,
  });

  final ComfyUIAgentConfiguration configuration;
  final int seed;
  final String positive, negative;
  final String? pass2Positive, pass2Negative;

  ComfyUITextToImageParameters resolve(String positive, String negative) =>
      ComfyUITextToImageParameters.fromJson({
        ...configuration.parameters.toJson(),
        'seed': seed,
        'positive': positive,
        'negative': negative,
      });

  ComfyUITextToImageParameters? resolvePass2(
    String pass2Positive,
    String pass2Negative,
  ) {
    final pass2 = configuration.pass2Parameters;
    if (pass2 == null) return null;
    return ComfyUITextToImageParameters.fromJson({
      ...pass2.toJson(),
      'positive': pass2Positive,
      'negative': pass2Negative,
    });
  }
}
