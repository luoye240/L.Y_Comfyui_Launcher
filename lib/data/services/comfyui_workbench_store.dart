import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:synchronized/synchronized.dart';

import '../../core/comfyui/comfyui_files.dart';
import '../../core/comfyui/comfyui_lora_fingerprint.dart';
import '../../core/comfyui/comfyui_text_to_image.dart';
import '../../core/comfyui/comfyui_workflow_loras.dart';
import '../../core/comfyui/workflow_template.dart';
import 'comfyui_canvas_layout.dart';
import 'comfyui_gallery_folders.dart';
import 'comfyui_lora_combo.dart';
import 'comfyui_prompt_block.dart';
import 'comfyui_workflow_recipe.dart';
export 'comfyui_workflow_recipe.dart';
import 'comfyui_workbench_preferences.dart';

String comfyUIWorkflowKey(WorkflowTemplate template) =>
    '${template.id}@${template.version}';

class ComfyUIWorkbenchWorkflow {
  const ComfyUIWorkbenchWorkflow(this.template, this.original);

  final WorkflowTemplate template;
  final Uint8List original;

  Map<String, dynamic> toJson() => {
    'manifest': template.toManifestJson(),
    'api': template.workflowJson,
    'original_base64': base64Encode(original),
  };

  factory ComfyUIWorkbenchWorkflow.fromJson(Map<String, dynamic> json) =>
      ComfyUIWorkbenchWorkflow(
        WorkflowTemplate.fromJson(
          json['manifest'] as Map<String, dynamic>,
          json['api'] as Map<String, dynamic>,
        ),
        base64Decode(json['original_base64'] as String),
      );
}

class ComfyUIWorkbenchPreset {
  const ComfyUIWorkbenchPreset({
    required this.id,
    required this.name,
    required this.revision,
    required this.parameters,
    required this.randomSeed,
  });

  final String id;
  final String name;
  final int revision;
  final ComfyUITextToImageParameters parameters;
  final bool randomSeed;

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'revision': revision,
    'parameters': parameters.toJson(),
    'random_seed': randomSeed,
  };

  factory ComfyUIWorkbenchPreset.fromJson(Map<String, dynamic> json) =>
      ComfyUIWorkbenchPreset(
        id: json['id'] as String,
        name: json['name'] as String,
        revision: json['revision'] as int,
        parameters: ComfyUITextToImageParameters.fromJson(
          json['parameters'] as Map<String, dynamic>,
        ),
        randomSeed: json['random_seed'] as bool,
      );
}

class ComfyUIWorkbenchSettings {
  ComfyUIWorkbenchSettings({
    this.serverUrl = 'http://127.0.0.1:8188',
    this.selectedPresetId,
    this.selectedWorkflow,
    Iterable<ComfyUIWorkbenchPreset> presets = const [],
  }) : presets = List.unmodifiable(presets);

  final String serverUrl;
  final String? selectedPresetId;
  final String? selectedWorkflow;
  final List<ComfyUIWorkbenchPreset> presets;

  ComfyUIWorkbenchPreset? get selectedPreset =>
      presets.where((preset) => preset.id == selectedPresetId).firstOrNull;

  factory ComfyUIWorkbenchSettings.fromJson(Map<String, dynamic> json) =>
      ComfyUIWorkbenchSettings(
        serverUrl: json['server_url'] as String,
        selectedPresetId: json['selected_preset_id'] as String?,
        selectedWorkflow: json['selected_workflow'] as String?,
        presets: (json['presets'] as List).cast<Map<String, dynamic>>().map(
          ComfyUIWorkbenchPreset.fromJson,
        ),
      );

  Map<String, Object?> toJson() => {
    'server_url': serverUrl,
    'selected_preset_id': selectedPresetId,
    if (selectedWorkflow != null) 'selected_workflow': selectedWorkflow,
    'presets': presets.map((preset) => preset.toJson()).toList(growable: false),
  };
}

class ComfyUIWorkbenchStore {
  ComfyUIWorkbenchStore(
    this.directory, {
    this.defaultServerUrl = 'http://127.0.0.1:8188',
  });

  final Directory directory;
  late final recipes = WorkflowRecipeStore(directory);
  final String defaultServerUrl;
  final _writes = Lock();

  Directory get taskDirectory => Directory(p.join(directory.path, 'tasks'));
  Directory get _workflows => Directory(p.join(directory.path, 'workflows'));
  File get _settings => File(p.join(directory.path, 'settings.json'));
  File get _canvas => File(p.join(directory.path, 'canvas.json'));
  File get _gallery => File(p.join(directory.path, 'gallery.json'));
  File get _promptBlocks => File(p.join(directory.path, 'prompt-blocks.json'));
  File get _externalAgentGuide =>
      File(p.join(directory.path, 'external-agent-guide.json'));
  Future<String?> loadExternalAgentGuide() async =>
      (await _readOptional(_externalAgentGuide))?['text'] as String?;
  Future<void> saveExternalAgentGuide(String text) =>
      _writeSidecar(_externalAgentGuide, {'text': text});
  File get _agentInstructions =>
      File(p.join(directory.path, 'agent-instructions.json'));
  File get _panelWidths => File(p.join(directory.path, 'panels.json'));
  File get _draft => File(p.join(directory.path, 'generation-draft.json'));

  Future<Map<String, dynamic>?> loadGenerationDraft() => _readOptional(_draft);

  Future<void> saveGenerationDraft(Map<String, Object?> data) =>
      _writeSidecar(_draft, data);

  File get _preferences =>
      File(p.join(directory.path, 'workbench-preferences.json'));

  Future<ComfyUIWorkbenchPreferences> loadPreferences() async =>
      ComfyUIWorkbenchPreferences.fromJson(await _readOptional(_preferences));

  Future<void> savePreferences(ComfyUIWorkbenchPreferences value) =>
      _writeSidecar(_preferences, value.toJson());

  Future<void> backUpGenerationDraft(Map<String, Object?> data) =>
      _writeSidecar(
        File(
          p.join(
            directory.path,
            'draft-backups',
            'before-online-${DateTime.now().microsecondsSinceEpoch}.json',
          ),
        ),
        data,
      );
  File get _workflowLoras =>
      File(p.join(directory.path, 'workflow-lora-draft.json'));

  Future<({String? selection, List<ComfyUIWorkflowLoraEdit> edits})>
  loadWorkflowLoraDraft() async {
    final data = await _readOptional(_workflowLoras);
    return (
      selection: data?['selection'] as String?,
      edits: ComfyUIWorkflowLoraEdit.readList(data?['edits']).toList(),
    );
  }

  Future<void> saveWorkflowLoraDraft(
    String? selection,
    Iterable<ComfyUIWorkflowLoraEdit> edits,
  ) => _writeSidecar(_workflowLoras, {
    'selection': selection,
    'edits': edits.map((edit) => edit.toJson()).toList(),
  });
  File get _galleryFolders =>
      File(p.join(directory.path, 'gallery-folders.json'));

  Future<ComfyUIGalleryFolders> loadGalleryFolders() async =>
      ComfyUIGalleryFolders.fromJson(await _readOptional(_galleryFolders));

  Future<void> saveGalleryFolders(ComfyUIGalleryFolders settings) =>
      _writeSidecar(_galleryFolders, settings.toJson());

  String get _folderIndex =>
      p.join(directory.path, 'gallery-folder-index.json');

  Future<Map<String, ComfyUIFolderImage>> loadGalleryFolderIndex() =>
      readComfyUIFolderIndex(_folderIndex);

  Future<void> saveGalleryFolderIndex(Map<String, ComfyUIFolderImage> images) =>
      _writes.synchronized(() => writeComfyUIFolderIndex(_folderIndex, images));

  Future<Map<String, double>> loadPanelWidths() async {
    final values = await _readOptional(_panelWidths) ?? const {};
    return {
      for (final entry in values.entries)
        if (entry.value case final num width when width.isFinite && width > 0)
          entry.key: width.toDouble(),
    };
  }

  Future<void> savePanelWidths(Map<String, double> values) =>
      _writeSidecar(_panelWidths, values);

  Future<List<ComfyUIPromptBlock>> loadPromptBlocks() =>
      _writes.synchronized(() async {
        final values = (await _readOptional(_promptBlocks))?['blocks'];
        if (values is! List) return <ComfyUIPromptBlock>[];
        return [
          for (final value in values.whereType<Map<String, dynamic>>())
            ComfyUIPromptBlock.fromJson(value),
        ];
      });

  Future<void> savePromptBlocks(List<ComfyUIPromptBlock> blocks) =>
      _writeSidecar(_promptBlocks, {
        'blocks': blocks.map((block) => block.toJson()).toList(),
      });

  File get _blocksOrganization =>
      File(p.join(directory.path, 'prompt-block-organization.json'));

  Future<Map<String, dynamic>> loadBlockOrganization() async =>
      await _readOptional(_blocksOrganization) ?? {};

  Future<void> saveBlockOrganization(Map<String, Object> data) =>
      _writeSidecar(_blocksOrganization, data);

  File get _loraCombos => File(p.join(directory.path, 'lora-combos.json'));

  Future<List<ComfyUILoraCombo>> loadLoraCombos() =>
      _writes.synchronized(() async {
        final values = (await _readOptional(_loraCombos))?['combos'];
        if (values is! List) return <ComfyUILoraCombo>[];
        return [
          for (final value in values.whereType<Map<String, dynamic>>())
            ComfyUILoraCombo.fromJson(value),
        ];
      });

  Future<void> saveLoraCombos(List<ComfyUILoraCombo> combos) => _writeSidecar(
    _loraCombos,
    {'combos': combos.map((combo) => combo.toJson()).toList()},
  );

  File get _loraComboOrganization =>
      File(p.join(directory.path, 'lora-combo-organization.json'));

  Future<Map<String, dynamic>> loadLoraComboOrganization() async =>
      await _readOptional(_loraComboOrganization) ?? {};

  Future<void> saveLoraComboOrganization(Map<String, Object> data) =>
      _writeSidecar(_loraComboOrganization, data);

  File get _loraFingerprints =>
      File(p.join(directory.path, 'lora-fingerprints.json'));

  Future<ComfyUILoraFingerprintIndex> loadLoraFingerprints() =>
      _writes.synchronized(() async {
        final raw = await _readOptional(_loraFingerprints);
        if (raw == null) return ComfyUILoraFingerprintIndex();
        return ComfyUILoraFingerprintIndex.fromJson(raw);
      });

  Future<void> saveLoraFingerprints(ComfyUILoraFingerprintIndex index) =>
      _writeSidecar(_loraFingerprints, index.toJson());

  Future<String> loadAgentInstructions() async {
    final text = (await _readOptional(_agentInstructions))?['global'];
    return text is String ? text : '';
  }

  Future<void> saveAgentInstructions(String text) =>
      _writeSidecar(_agentInstructions, {'global': text});

  Future<ComfyUICanvasLayout?> loadCanvas() async {
    final data = await _readOptional(_canvas);
    return data == null ? null : ComfyUICanvasLayout.fromJson(data);
  }

  Future<void> saveCanvas(ComfyUICanvasLayout layout) =>
      _writeSidecar(_canvas, layout.toJson());

  Future<Set<String>> loadFavorites() async {
    final favorites = (await _readOptional(_gallery))?['favorites'];
    return favorites is List ? favorites.whereType<String>().toSet() : {};
  }

  Future<void> saveFavorites(Set<String> ids) =>
      _writeSidecar(_gallery, {'favorites': ids.toList()..sort()});

  Future<Map<String, dynamic>?> _readOptional(File file) async {
    try {
      if (!await file.exists()) return null;
      final json = jsonDecode(await file.readAsString());
      return json is Map<String, dynamic> ? json : null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _writeSidecar(File file, Map<String, Object?> data) =>
      _writes.synchronized(
        () => writeComfyUIFile(file, utf8.encode(jsonEncode(data))),
      );

  Future<ComfyUIWorkbenchSettings> load() async {
    if (!await _settings.exists()) {
      return ComfyUIWorkbenchSettings(serverUrl: defaultServerUrl);
    }
    return ComfyUIWorkbenchSettings.fromJson(
      jsonDecode(await _settings.readAsString()) as Map<String, dynamic>,
    );
  }

  Future<void> save(ComfyUIWorkbenchSettings settings) => _writes.synchronized(
    () =>
        writeComfyUIFile(_settings, utf8.encode(jsonEncode(settings.toJson()))),
  );

  Future<void> flush() => _writes.synchronized(() {});

  Future<List<ComfyUIWorkbenchWorkflow>> loadWorkflows() async {
    final templates = <ComfyUIWorkbenchWorkflow>[];
    if (!await _workflows.exists()) return templates;
    await for (final entry in _workflows.list(followLinks: false)) {
      if (entry is! File || !entry.path.endsWith('.json')) continue;
      try {
        templates.add(
          ComfyUIWorkbenchWorkflow.fromJson(
            jsonDecode(await entry.readAsString()) as Map<String, dynamic>,
          ),
        );
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
    templates.sort((a, b) {
      final name = a.template.name.compareTo(b.template.name);
      return name == 0
          ? (int.tryParse(b.template.version) ?? 0).compareTo(
              int.tryParse(a.template.version) ?? 0,
            )
          : name;
    });
    return templates;
  }

  File _workflowFileForKey(String key) {
    if (!RegExp(r'^workflow-[0-9a-f-]{36}@[1-9]\d*$').hasMatch(key)) {
      throw const FormatException('Invalid workflow identity.');
    }
    return File(p.join(_workflows.path, '$key.json'));
  }

  Future<void> saveWorkflow(
    ComfyUIWorkbenchWorkflow workflow,
  ) => _writes.synchronized(() async {
    final target = _workflowFileForKey(comfyUIWorkflowKey(workflow.template));
    if (await target.exists()) {
      throw StateError('This workflow version already exists.');
    }
    await writeComfyUIFile(target, utf8.encode(jsonEncode(workflow.toJson())));
  });

  Future<ComfyUIWorkbenchWorkflow> renameWorkflow(
    ComfyUIWorkbenchWorkflow workflow,
    String newName,
  ) => _writes.synchronized(() async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Workflow name cannot be empty.');
    }
    final target = _workflowFileForKey(comfyUIWorkflowKey(workflow.template));
    final updated = ComfyUIWorkbenchWorkflow(
      workflow.template.copyWith(name: trimmed),
      workflow.original,
    );
    await writeComfyUIFile(target, utf8.encode(jsonEncode(updated.toJson())));
    return updated;
  });

  Future<void> deleteWorkflow(String key) => _writes.synchronized(() async {
    final target = _workflowFileForKey(key);
    if (await target.exists()) {
      await target.delete();
    }
  });
}
