import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'comfyui_api_service.dart';
import 'comfyui_files.dart';
import 'comfyui_text_to_image.dart';

enum ComfyUIGenerationSource { manual, agent, external }

enum ComfyUIGenerationStatus {
  preparing,
  submitting,
  queued,
  running,
  completed,
  failed,
  cancelled,
  submissionUnknown,
  lost,
  trackingUnavailable,
  stoppedTracking,
}

class ComfyUIGenerationCapabilities {
  const ComfyUIGenerationCapabilities({
    this.clientPromptId = false,
    this.cancelById = false,
  });

  // Only versions with a verified contract are selected automatically.
  factory ComfyUIGenerationCapabilities.forVersion(String? version) =>
      const {'0.46.0', '0.46.2'}.contains(version)
      ? const ComfyUIGenerationCapabilities(
          clientPromptId: true,
          cancelById: true,
        )
      : const ComfyUIGenerationCapabilities();

  final bool clientPromptId;
  final bool cancelById;
}

class ComfyUIGenerationRecord {
  const ComfyUIGenerationRecord({
    required this.taskId,
    required this.serverUrl,
    required this.clientId,
    required this.templateId,
    required this.templateVersion,
    required this.source,
    required this.parameters,
    required this.capabilities,
    required this.status,
    this.presetId,
    this.presetVersion,
    this.promptId,
    this.accepted = false,
    this.cancellationRequested = false,
    this.pendingDeletionConfirmed = false,
    this.output,
    this.outputPath,
    this.detail,
    this.startedAt,
    this.completedAt,
    this.durationMs,
    this.historyDateEstimated = false,
    this.missingParameters = const {},
    this.firstPassTaskId,
  });

  final String taskId;
  final String serverUrl;
  final String clientId;
  final String templateId;
  final String templateVersion;
  final ComfyUIGenerationSource source;
  final ComfyUITextToImageParameters parameters;
  final ComfyUIGenerationCapabilities capabilities;
  final ComfyUIGenerationStatus status;
  final String? presetId;
  final String? presetVersion;
  final String? promptId;
  final bool accepted;
  final bool cancellationRequested;
  final bool pendingDeletionConfirmed;
  final ComfyUIHistoryImageRef? output;
  final String? outputPath;
  final String? detail;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final int? durationMs;
  final bool historyDateEstimated;
  final Set<String> missingParameters;

  /// The exact upstream task for a chained second pass. Legacy records are unlinked.
  final String? firstPassTaskId;

  ComfyUIGenerationRecord update({
    required ComfyUIGenerationStatus status,
    String? promptId,
    bool? accepted,
    bool? cancellationRequested,
    bool? pendingDeletionConfirmed,
    ComfyUIHistoryImageRef? output,
    String? outputPath,
    String? detail,
    DateTime? startedAt,
    DateTime? completedAt,
    int? durationMs,
    bool? historyDateEstimated,
  }) => ComfyUIGenerationRecord(
    taskId: taskId,
    serverUrl: serverUrl,
    clientId: clientId,
    templateId: templateId,
    templateVersion: templateVersion,
    source: source,
    parameters: parameters,
    capabilities: capabilities,
    status: status,
    presetId: presetId,
    presetVersion: presetVersion,
    promptId: promptId ?? this.promptId,
    accepted: accepted ?? this.accepted,
    cancellationRequested: cancellationRequested ?? this.cancellationRequested,
    pendingDeletionConfirmed:
        pendingDeletionConfirmed ?? this.pendingDeletionConfirmed,
    output: output ?? this.output,
    outputPath: outputPath ?? this.outputPath,
    detail: detail,
    startedAt: startedAt ?? this.startedAt,
    completedAt: completedAt ?? this.completedAt,
    durationMs: durationMs ?? this.durationMs,
    historyDateEstimated: historyDateEstimated ?? this.historyDateEstimated,
    missingParameters: missingParameters,
    firstPassTaskId: firstPassTaskId,
  );

  Map<String, Object?> toJson() => {
    'task_id': taskId,
    if (firstPassTaskId != null) 'first_pass_task_id': firstPassTaskId,
    'server_url': serverUrl,
    'client_id': clientId,
    'template_id': templateId,
    'template_version': templateVersion,
    'source': source.name,
    'parameters': parameters.toJson()
      ..removeWhere((key, _) => missingParameters.contains(key)),
    'client_prompt_id': capabilities.clientPromptId,
    'cancel_by_id': capabilities.cancelById,
    'status': status.name,
    'preset_id': presetId,
    'preset_version': presetVersion,
    'prompt_id': promptId,
    'accepted': accepted,
    'cancellation_requested': cancellationRequested,
    'pending_deletion_confirmed': pendingDeletionConfirmed,
    'output_path': outputPath,
    'detail': detail,
    if (startedAt != null) 'started_at': startedAt!.toUtc().toIso8601String(),
    if (completedAt != null && !historyDateEstimated)
      'completed_at': completedAt!.toUtc().toIso8601String(),
    if (durationMs != null) 'duration_ms': durationMs,
    if (output case final image?)
      'output': {
        'node_id': image.nodeId,
        'filename': image.filename,
        'type': image.type,
        'subfolder': image.subfolder,
      },
  };

  factory ComfyUIGenerationRecord.fromJson(Map<String, dynamic> json) {
    final output = json['output'] as Map<String, dynamic>?;
    final archived = json['parameters'] as Map<String, dynamic>;
    const defaults = <String, Object>{
      'positive': '',
      'negative': '',
      'seed': 0,
      'width': 0,
      'height': 0,
      'steps': 0,
      'cfg': 0,
      'sampler': '',
      'scheduler': '',
      'loras': <Object>[],
    };
    final missing = {
      for (final key in defaults.keys)
        if (archived[key] == null) key,
    };
    return ComfyUIGenerationRecord(
      taskId: json['task_id'] as String,
      firstPassTaskId: json['first_pass_task_id'] as String?,
      serverUrl: json['server_url'] as String,
      clientId: json['client_id'] as String,
      templateId: json['template_id'] as String,
      templateVersion: json['template_version'] as String,
      source: ComfyUIGenerationSource.values.byName(json['source'] as String),
      parameters: ComfyUITextToImageParameters.fromJson({
        ...archived,
        for (final key in missing) key: defaults[key],
      }),
      missingParameters: Set.unmodifiable(missing),
      capabilities: ComfyUIGenerationCapabilities(
        clientPromptId: json['client_prompt_id'] as bool? ?? false,
        cancelById: json['cancel_by_id'] as bool? ?? false,
      ),
      status: ComfyUIGenerationStatus.values.byName(json['status'] as String),
      presetId: json['preset_id'] as String?,
      presetVersion: json['preset_version'] as String?,
      promptId: json['prompt_id'] as String?,
      accepted: json['accepted'] as bool? ?? false,
      cancellationRequested: json['cancellation_requested'] as bool? ?? false,
      pendingDeletionConfirmed:
          json['pending_deletion_confirmed'] as bool? ?? false,
      output: output == null
          ? null
          : ComfyUIHistoryImageRef(
              nodeId: output['node_id'] as String,
              filename: output['filename'] as String,
              type: output['type'] as String,
              subfolder: output['subfolder'] as String?,
            ),
      outputPath: json['output_path'] as String?,
      detail: json['detail'] as String?,
      startedAt: json['started_at'] is String
          ? DateTime.tryParse(json['started_at'] as String)
          : null,
      completedAt: json['completed_at'] is String
          ? DateTime.tryParse(json['completed_at'] as String)
          : null,
      durationMs: (json['duration_ms'] as num?)?.toInt(),
    );
  }
}

/// Each task owns a record and, when complete, one PNG at a stable path.
class ComfyUIGenerationStore {
  ComfyUIGenerationStore(Directory directory) : directory = directory.absolute;

  final Directory directory;

  static final _taskIdPattern = RegExp(
    r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
  );

  Directory _taskDirectory(String taskId) {
    if (!_taskIdPattern.hasMatch(taskId)) {
      throw ArgumentError.value(taskId, 'taskId');
    }
    return Directory(p.join(directory.path, taskId));
  }

  File _recordFile(String taskId) =>
      File(p.join(_taskDirectory(taskId).path, 'task.json'));

  File imageFile(String taskId) =>
      File(p.join(_taskDirectory(taskId).path, 'output.png'));

  Future<ComfyUIGenerationRecord?> read(String taskId) async {
    final file = _recordFile(taskId);
    if (!await file.exists()) return null;
    final result = ComfyUIGenerationRecord.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, dynamic>,
    );
    if (result.taskId != taskId) {
      throw const FormatException('Task ID mismatch');
    }
    return result;
  }

  /// One gallery entry per completed workbench task.
  Future<List<ComfyUIGenerationRecord>> listCompleted() async {
    if (!await directory.exists()) return [];
    final entries = <(DateTime, ComfyUIGenerationRecord)>[];
    await for (final entry in directory.list(followLinks: false)) {
      final id = p.basename(entry.path);
      if (entry is! Directory || !_taskIdPattern.hasMatch(id)) continue;
      try {
        final record = await read(id);
        if (record == null ||
            record.status != ComfyUIGenerationStatus.completed) {
          continue;
        }
        final date = record.completedAt ?? await _recordFile(id).lastModified();
        final savedImage = imageFile(id);
        final outputPath = await savedImage.exists()
            ? savedImage.path
            : (record.outputPath?.isNotEmpty == true
                  ? record.outputPath!
                  : savedImage.path);
        entries.add((
          date,
          record.update(
            status: record.status,
            outputPath: outputPath,
            completedAt: date,
            historyDateEstimated: record.completedAt == null,
          ),
        ));
      } on FileSystemException {
        // An inaccessible or concurrently removed record is omitted.
      } on FormatException {
        // A malformed record is omitted.
      } on TypeError {
        // A record with an incompatible field type is omitted.
      } on ArgumentError {
        // A record with an unknown enum value is omitted.
      }
    }
    entries.sort((a, b) {
      final result = b.$1.compareTo(a.$1);
      return result == 0 ? a.$2.taskId.compareTo(b.$2.taskId) : result;
    });
    return entries.map((entry) => entry.$2).toList(growable: false);
  }

  Future<void> write(ComfyUIGenerationRecord record) => writeComfyUIFile(
    _recordFile(record.taskId),
    utf8.encode(jsonEncode(record.toJson())),
  );

  Future<void> saveImage(String taskId, Uint8List bytes) =>
      writeComfyUIFile(imageFile(taskId), bytes);
}
