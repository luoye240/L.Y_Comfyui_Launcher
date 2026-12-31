import 'dart:async';
import 'dart:io';
import 'dart:math' show max;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'comfyui_api_service.dart';
import 'comfyui_generation_record.dart';
import 'comfyui_models.dart';
import 'comfyui_text_to_image.dart';
import 'comfyui_url_utils.dart';
import 'comfyui_websocket_service.dart';
import 'workflow_template.dart';

/// Owner-selected bytes for a single native workflow input. These are not
/// encoded into generation history or exposed to an external control client.
typedef ComfyUIReferenceUpload = ({Uint8List bytes, String extension});

class ComfyUIGenerationTask {
  ComfyUIGenerationTask._(this.id);

  final String id;
  void Function(Uint8List)? onFreshOutput;
  final _result = Completer<ComfyUIGenerationRecord>();
  final _updates = StreamController<ComfyUIGenerationRecord>.broadcast();
  final _progress = StreamController<ComfyUIProgress>.broadcast();
  final _previews = StreamController<Uint8List>.broadcast();
  ComfyUIGenerationRecord? _current;
  String? _interruptedPromptId;
  Completer<void>? _wake;
  final _stopped = Completer<void>();
  void Function()? _closeTransport;
  bool _stop = false;
  bool _cancel = false;

  ComfyUIGenerationRecord? get current => _current;
  Future<ComfyUIGenerationRecord> get done => _result.future;
  Stream<ComfyUIGenerationRecord> get updates => _updates.stream;

  /// Server events. The saved output is available after [done].
  Stream<ComfyUIProgress> get progress => _progress.stream;
  Stream<Uint8List> get previews => _previews.stream;

  Future<ComfyUIGenerationRecord> cancel() {
    _cancel = true;
    _signal();
    return done;
  }

  void stopTracking() {
    if (_stop) return;
    _stop = true;
    _stopped.complete();
    _closeTransport?.call();
    _signal();
  }

  void _signal() {
    final wake = _wake;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  Future<void> _wait(Duration delay) async {
    final wake = _wake = Completer<void>();
    final timer = Timer(delay, _signal);
    try {
      await wake.future;
    } finally {
      timer.cancel();
      _wake = null;
    }
  }

  void _publish(ComfyUIGenerationRecord record) {
    _current = record;
    _updates.add(record);
  }
}

enum _Cancellation { dispatched, pendingRemoval, legacyDeletion, noOp }

/// Own one service per workbench data directory. Both entry points can submit
/// the same native template and use its durable task ID to recover a result.
class ComfyUIGenerationService {
  ComfyUIGenerationService({
    required Directory taskDirectory,
    this.pollInterval = const Duration(seconds: 1),
    this.missingGrace = const Duration(seconds: 8),
    this.trackingTimeout = const Duration(minutes: 30),
    this.requestTimeout = const Duration(seconds: 15),
    this.webSocketTimeout = const Duration(seconds: 3),
    this.resolveLocalOutputPath,
  }) : store = ComfyUIGenerationStore(taskDirectory);

  final ComfyUIGenerationStore store;
  final Duration pollInterval;
  final Duration missingGrace;
  final Duration trackingTimeout;
  final Duration requestTimeout;
  final Duration webSocketTimeout;
  final FutureOr<String?> Function(ComfyUIHistoryImageRef ref)?
  resolveLocalOutputPath;
  final _active = <String, ComfyUIGenerationTask>{};
  static const _uuid = Uuid();

  ComfyUIGenerationTask start({
    required String serverUrl,
    required ComfyUITextToImageParameters parameters,
    ComfyUIGenerationSource source = ComfyUIGenerationSource.manual,
    String? presetId,
    String? presetVersion,
    ComfyUIGenerationCapabilities? capabilities,
    String? firstPassTaskId,
    Map<String, ComfyUIReferenceUpload> referenceUploads = const {},
  }) {
    final url = normalizeComfyUIBaseUrl(serverUrl);
    final uri = Uri.parse(url);
    if ((uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError('Expected an HTTP(S) ComfyUI server URL');
    }
    final template = ComfyUITextToImage.templateFor(parameters);
    final draft = ComfyUIGenerationRecord(
      taskId: _uuid.v4(),
      firstPassTaskId: firstPassTaskId,
      serverUrl: url,
      clientId: _uuid.v4(),
      templateId: template.id,
      templateVersion: template.version,
      source: source,
      parameters: parameters,
      capabilities: capabilities ?? const ComfyUIGenerationCapabilities(),
      presetId: presetId,
      presetVersion: presetVersion,
      status: ComfyUIGenerationStatus.preparing,
      startedAt: DateTime.now().toUtc(),
    );
    final uploads = Map<String, ComfyUIReferenceUpload>.unmodifiable(
      referenceUploads,
    );
    return _run(
      draft.taskId,
      (task) => _submit(task, draft, capabilities, uploads),
    );
  }

  /// Read and track an existing task. Resume never submits a workflow.
  ComfyUIGenerationTask resume(String taskId) => _run(taskId, (task) async {
    final record = await store.read(taskId);
    if (record == null) throw StateError('Unknown ComfyUI task: $taskId');
    if (record.status == ComfyUIGenerationStatus.failed ||
        record.status == ComfyUIGenerationStatus.cancelled) {
      return record;
    }
    task._publish(record);
    final outputFile = store.imageFile(taskId);
    if (record.output != null && await outputFile.exists()) {
      if (record.status == ComfyUIGenerationStatus.completed &&
          record.outputPath == outputFile.path) {
        return record;
      }
      return _save(
        task,
        record.update(
          status: ComfyUIGenerationStatus.completed,
          outputPath: outputFile.path,
        ),
      );
    }
    final api = _createApi(task, record);
    final ws = await _connect(task, record);
    try {
      return await _track(task, api, record);
    } finally {
      ws?.dispose();
      _releaseApi(task, api);
    }
  });

  Future<void> stopTrackingAll() async {
    final tasks = _active.values.toList();
    for (final task in tasks) {
      task.stopTracking();
    }
    await Future.wait(tasks.map((task) => task.done));
  }

  ComfyUIGenerationTask _run(
    String id,
    Future<ComfyUIGenerationRecord> Function(ComfyUIGenerationTask) run,
  ) => _active.putIfAbsent(id, () {
    final task = ComfyUIGenerationTask._(id);
    unawaited(
      Future<void>(() async {
        try {
          final record = await run(task);
          if (!identical(record, task.current)) task._publish(record);
          task._result.complete(record);
        } catch (error, stackTrace) {
          task._result.completeError(error, stackTrace);
        } finally {
          _active.remove(id);
          unawaited(task._updates.close());
          unawaited(task._progress.close());
          unawaited(task._previews.close());
        }
      }),
    );
    return task;
  });

  ComfyUIApiService _createApi(
    ComfyUIGenerationTask task,
    ComfyUIGenerationRecord record,
  ) {
    final api = ComfyUIApiService(
      baseUrl: record.serverUrl,
      receiveTimeout: requestTimeout,
      followRedirects: false,
    );
    task._closeTransport = () => api.dispose(force: true);
    if (task._stop) task._closeTransport!();
    return api;
  }

  void _releaseApi(ComfyUIGenerationTask task, ComfyUIApiService api) {
    task._closeTransport = null;
    if (!task._stop) api.dispose(force: true);
  }

  Future<ComfyUIGenerationRecord> _submit(
    ComfyUIGenerationTask task,
    ComfyUIGenerationRecord draft,
    ComfyUIGenerationCapabilities? override,
    Map<String, ComfyUIReferenceUpload> uploads,
  ) async {
    task._publish(draft);
    final api = _createApi(task, draft);
    ComfyUIWebSocketService? ws;
    try {
      final Map<String, dynamic> workflow;
      final ComfyUIGenerationCapabilities capabilities;
      try {
        workflow = ComfyUITextToImage.build(draft.parameters);
        final stats = await api.getSystemStats();
        capabilities =
            override ?? ComfyUIGenerationCapabilities.forVersion(stats.version);
        await _uploadReferences(task, api, workflow, draft.parameters, uploads);
        if (task._stop || task._cancel) {
          return draft.update(
            status: ComfyUIGenerationStatus.cancelled,
            detail: 'Stopped before submission.',
          );
        }
        await ComfyUITextToImage.validateInstance(
          api,
          workflow,
          draft.parameters,
        );
      } catch (error) {
        if (task._stop || task._cancel) {
          return draft.update(
            status: ComfyUIGenerationStatus.cancelled,
            detail: 'Stopped before submission.',
          );
        }
        return draft.update(
          status: ComfyUIGenerationStatus.failed,
          detail: error.toString(),
        );
      }
      final allocatedId = capabilities.clientPromptId ? _uuid.v4() : null;
      var record = ComfyUIGenerationRecord(
        taskId: draft.taskId,
        firstPassTaskId: draft.firstPassTaskId,
        serverUrl: draft.serverUrl,
        clientId: draft.clientId,
        templateId: draft.templateId,
        templateVersion: draft.templateVersion,
        source: draft.source,
        parameters: draft.parameters,
        presetId: draft.presetId,
        presetVersion: draft.presetVersion,
        capabilities: capabilities,
        status: ComfyUIGenerationStatus.submitting,
        promptId: allocatedId,
        startedAt: draft.startedAt,
      );
      ws = await _connect(task, record);
      await _save(task, record);
      if (task._stop || task._cancel) {
        return await _save(
          task,
          record.update(
            status: ComfyUIGenerationStatus.cancelled,
            detail: 'Stopped before submission.',
          ),
        );
      }

      final ComfyUIPromptResult response;
      try {
        response = await api.queuePrompt(
          workflow: workflow,
          clientId: record.clientId,
          promptId: allocatedId,
          previewMethod: 'latent2rgb',
        );
        if (response.promptId.trim().isEmpty) {
          throw const FormatException('Missing prompt_id');
        }
      } catch (error) {
        if (error is ComfyUIApiException &&
            (error.statusCode == 400 || error.statusCode == 422)) {
          return await _save(
            task,
            record.update(
              status: ComfyUIGenerationStatus.failed,
              detail: error.message,
            ),
          );
        }
        // The server might have accepted the POST before the connection failed.
        return await _track(task, api, record);
      }
      record = await _save(
        task,
        record.update(
          status: ComfyUIGenerationStatus.queued,
          promptId: response.promptId,
          accepted: true,
        ),
      );
      ws?.trackPrompt(response.promptId);
      return await _track(task, api, record);
    } finally {
      ws?.dispose();
      _releaseApi(task, api);
    }
  }

  Future<void> _uploadReferences(
    ComfyUIGenerationTask task,
    ComfyUIApiService api,
    Map<String, dynamic> graph,
    ComfyUITextToImageParameters parameters,
    Map<String, ComfyUIReferenceUpload> uploads,
  ) async {
    final slots = ComfyUITextToImage.referenceSlots(
      parameters.importedWorkflow,
      graph,
    );
    if (!slots.map((slot) => slot.id).toSet().containsAll(uploads.keys)) {
      throw const ComfyUIWorkflowValidationException(
        'reference',
        'Reference is not an active workflow input.',
      );
    }
    if (slots.isEmpty) return;
    final files = <(WorkflowSlot, File?, ComfyUIReferenceUpload?)>[];
    for (final slot in slots) {
      if (uploads[slot.id] case final upload?) {
        if (!{'.png', '.jpg', '.jpeg', '.webp'}.contains(upload.extension) ||
            upload.bytes.isEmpty ||
            upload.bytes.lengthInBytes > (25 << 20)) {
          throw ComfyUIWorkflowValidationException(
            '#${slot.nodeId}.${slot.field}',
            'Invalid approved reference image.',
          );
        }
        files.add((slot, null, upload));
        continue;
      }
      final path = parameters.referenceImages[slot.id];
      // A runtime switch may use its original server image. The final
      // instance validation still checks that the filename is available.
      if (!slot.required && path == null) continue;
      if (path == null || !await File(path).exists()) {
        throw ComfyUIWorkflowValidationException(
          '#${slot.nodeId}.${slot.field}',
          'Select a reference image that exists on this computer.',
        );
      }
      files.add((slot, File(path), null));
    }
    if (files.isEmpty) return;
    await ComfyUITextToImage.validateInstance(
      api,
      graph,
      parameters,
      allowUnselectedReferences: true,
    );
    for (final (index, (slot, file, upload)) in files.indexed) {
      if (task._stop || task._cancel) return;
      final bytes = upload?.bytes ?? await file!.readAsBytes();
      if (bytes.isEmpty) {
        throw ComfyUIWorkflowValidationException(
          '#${slot.nodeId}.${slot.field}',
          'The selected image file is empty.',
        );
      }
      if (task._stop || task._cancel) return;
      final name = await api.uploadImage(
        imageBytes: bytes,
        filename:
            'workbench-${task.id}-$index${upload?.extension ?? p.extension(file!.path)}',
        overwrite: false,
        includeSubfolder: true,
      );
      if (name.split('/').last.trim().isEmpty) {
        throw ComfyUIWorkflowValidationException(
          '#${slot.nodeId}.${slot.field}',
          'ComfyUI returned an empty image name.',
        );
      }
      (graph[slot.nodeId]['inputs'] as Map)[slot.field] = name;
    }
  }

  Future<ComfyUIWebSocketService?> _connect(
    ComfyUIGenerationTask task,
    ComfyUIGenerationRecord record,
  ) async {
    if (task._stop ||
        record.promptId == null &&
            record.status != ComfyUIGenerationStatus.submitting) {
      return null;
    }
    final ws = ComfyUIWebSocketService(
      baseUrl: record.serverUrl,
      clientId: record.clientId,
      includeExecutionEvents: true,
      requestPreviewMetadata: true,
    );
    String? samplingPrompt;
    ws.disconnections.listen((_) => task._signal());
    ws.progressStream.listen((progress) {
      final current = task.current;
      if (current?.promptId != progress.promptId) return;
      if (progress.totalSteps > 0) samplingPrompt = progress.promptId;
      task._progress.add(progress);
      if (progress.status == ComfyUITaskStatus.cancelled) {
        task._interruptedPromptId = progress.promptId;
      }
      if (progress.status != ComfyUITaskStatus.running) task._signal();
    });
    ws.imageStream.listen((frame) {
      final prompt = task.current?.promptId;
      if (!task._stop &&
          frame.isPreview &&
          prompt != null &&
          (frame.promptId ?? samplingPrompt) == prompt) {
        task._previews.add(frame.data);
      }
    });
    try {
      await Future.any([
        ws.connect().timeout(webSocketTimeout),
        task._stopped.future,
      ]);
      if (task._stop) {
        ws.dispose();
        return null;
      }
      if (record.promptId case final id?) ws.trackPrompt(id);
      return ws;
    } catch (_) {
      ws.dispose();
      return null;
    }
  }

  Future<ComfyUIGenerationRecord> _track(
    ComfyUIGenerationTask task,
    ComfyUIApiService api,
    ComfyUIGenerationRecord initial,
  ) async {
    var record = initial;
    final id = record.promptId;
    if (id == null) {
      return _save(
        task,
        record.update(
          status: ComfyUIGenerationStatus.submissionUnknown,
          detail: 'The server did not return a prompt ID.',
        ),
      );
    }

    final observation = Stopwatch()..start();
    Duration? firstAbsent;
    var retryCancellation = false;
    var cancellationAttempts = 0;
    var legacyDeletion =
        !record.capabilities.cancelById && record.cancellationRequested;
    while (!task._stop && observation.elapsed < trackingTimeout) {
      try {
        final history = await api.readHistory(id);
        if (task._stop) break;
        if (history != null) {
          return await _completeFromHistory(task, api, record, history);
        }
        final position = await api.readQueuePosition(id);
        if (task._stop) break;
        if (position == ComfyUIQueuePosition.absent) {
          // A job can move from queue to history between these requests.
          final latest = await api.readHistory(id);
          if (task._stop) break;
          if (latest != null) {
            return await _completeFromHistory(task, api, record, latest);
          }
          if (task._interruptedPromptId == id) {
            return await _save(
              task,
              record.update(
                status: ComfyUIGenerationStatus.cancelled,
                accepted: true,
              ),
            );
          }
          firstAbsent ??= observation.elapsed;
          if (observation.elapsed - firstAbsent >= missingGrace) {
            if (record.pendingDeletionConfirmed) {
              return await _save(
                task,
                record.update(status: ComfyUIGenerationStatus.cancelled),
              );
            }
            return await _save(
              task,
              record.update(
                status: record.accepted
                    ? ComfyUIGenerationStatus.lost
                    : ComfyUIGenerationStatus.submissionUnknown,
                detail: 'The prompt ID is absent from both queue and history.',
              ),
            );
          }
        } else {
          firstAbsent = null;
          final status = position == ComfyUIQueuePosition.running
              ? ComfyUIGenerationStatus.running
              : ComfyUIGenerationStatus.queued;
          if (!record.accepted || record.status != status) {
            record = await _save(
              task,
              record.update(
                status: status,
                accepted: true,
                pendingDeletionConfirmed:
                    position == ComfyUIQueuePosition.running ? false : null,
              ),
            );
          }
          if (position == ComfyUIQueuePosition.running &&
              (legacyDeletion ||
                  (task._cancel && !record.capabilities.cancelById))) {
            task.stopTracking();
            break;
          }
          if (task._cancel &&
              (!record.cancellationRequested || retryCancellation)) {
            retryCancellation = false;
            cancellationAttempts++;
            record = await _save(
              task,
              record.update(status: status, cancellationRequested: true),
            );
            if (task._stop) break;
            final outcome = await _cancelAtServer(task, api, record, position);
            // An explicit no-op can race with a pending job becoming running.
            retryCancellation =
                outcome == _Cancellation.noOp && cancellationAttempts < 2;
            legacyDeletion = outcome == _Cancellation.legacyDeletion;
            if (legacyDeletion || outcome == _Cancellation.pendingRemoval) {
              record = await _save(
                task,
                record.update(status: status, pendingDeletionConfirmed: true),
              );
            }
          }
        }
      } on DioException {
        // A transport failure is not evidence that a task is missing.
        firstAbsent = null;
      } on ComfyUIApiException {
        // A failed query or image download can be retried without submission.
        record = task.current ?? record;
        firstAbsent = null;
      } on FormatException catch (error) {
        return _save(
          task,
          (task.current ?? record).update(
            status: ComfyUIGenerationStatus.failed,
            detail: error.message,
          ),
        );
      }
      if (!task._stop) await task._wait(pollInterval);
    }
    if (!task._stop && task._interruptedPromptId == id) {
      return _save(
        task,
        record.update(
          status: ComfyUIGenerationStatus.cancelled,
          accepted: true,
        ),
      );
    }
    return _save(
      task,
      record.update(
        status: task._stop
            ? ComfyUIGenerationStatus.stoppedTracking
            : record.accepted
            ? ComfyUIGenerationStatus.trackingUnavailable
            : ComfyUIGenerationStatus.submissionUnknown,
        detail: task._stop
            ? 'Local tracking stopped. The task may continue in ComfyUI.'
            : 'The task could not be confirmed before the tracking deadline.',
      ),
    );
  }

  Future<_Cancellation> _cancelAtServer(
    ComfyUIGenerationTask task,
    ComfyUIApiService api,
    ComfyUIGenerationRecord record,
    ComfyUIQueuePosition position,
  ) async {
    final id = record.promptId!;
    if (record.capabilities.cancelById) {
      try {
        final dispatched = await api.cancelJob(id);
        if (!dispatched) return _Cancellation.noOp;
        return position == ComfyUIQueuePosition.pending
            ? _Cancellation.pendingRemoval
            : _Cancellation.dispatched;
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        if (status != 404 && status != 405) rethrow;
        if (position == ComfyUIQueuePosition.running) {
          task.stopTracking();
          return _Cancellation.noOp;
        }
      }
    }
    await api.deletePendingJob(id);
    return _Cancellation.legacyDeletion;
  }

  Future<ComfyUIGenerationRecord> _completeFromHistory(
    ComfyUIGenerationTask task,
    ComfyUIApiService api,
    ComfyUIGenerationRecord record,
    Map<String, dynamic> history,
  ) async {
    final rawStatus = history['status'];
    if (rawStatus != null && rawStatus is! Map) {
      throw const ComfyUIApiException('Invalid ComfyUI execution status.');
    }
    final status = rawStatus as Map?;
    final rawMessages = status?['messages'];
    final messages = rawMessages is List ? rawMessages : const [];
    final interrupted = messages.any(
      (message) =>
          message is List &&
          message.isNotEmpty &&
          message.first == 'execution_interrupted',
    );
    if (interrupted) {
      return _save(
        task,
        record.update(
          status: ComfyUIGenerationStatus.cancelled,
          accepted: true,
        ),
      );
    }
    if (status?['status_str'] == 'error') {
      return _save(
        task,
        record.update(
          status: ComfyUIGenerationStatus.failed,
          accepted: true,
          detail: 'ComfyUI reported an execution error.',
        ),
      );
    }
    final template = ComfyUITextToImage.templateFor(record.parameters);
    if (record.templateId != template.id ||
        record.templateVersion != template.version) {
      throw const FormatException('Unknown ComfyUI workflow template version.');
    }
    final List<ComfyUIHistoryImageRef> refs;
    try {
      refs = extractHistoryImageRefs(
        history,
        allowedNodeIds: template.outputSlots.map((slot) => slot.nodeId).toSet(),
      );
    } on ComfyUIApiException catch (error) {
      throw FormatException(error.message);
    } on TypeError {
      throw const FormatException('Invalid ComfyUI image output metadata.');
    }
    if (refs.length != 1 ||
        (refs.single.type != 'output' &&
            !(record.parameters.importedWorkflow != null &&
                template.outputSlots.single.nodeClass == 'PreviewImage' &&
                refs.single.type == 'temp')) ||
        refs.single.filename.isEmpty) {
      throw const FormatException('The template must return one output image.');
    }
    var ref = refs.single;
    String outputPath = store.imageFile(record.taskId).path;
    final resolvePath = resolveLocalOutputPath;
    if (resolvePath != null && task.onFreshOutput == null) {
      final candidates = <ComfyUIHistoryImageRef>[
        if (ref.type == 'output') ref,
        if (ref.type != 'output')
          ..._fallbackOutputRefs(history, excludeNodeId: ref.nodeId),
      ];
      for (final candidate in candidates) {
        final localPath = await resolvePath(candidate);
        if (localPath == null || localPath.isEmpty) continue;
        final localFile = File(localPath);
        if (!await localFile.exists()) continue;
        final bytes = await localFile.readAsBytes();
        if (task._stop) {
          return _save(
            task,
            record.update(
              status: ComfyUIGenerationStatus.stoppedTracking,
              detail: 'Local tracking stopped.',
            ),
          );
        }
        try {
          _validateImage(bytes, record.parameters);
        } on FormatException {
          if (candidate.nodeId != ref.nodeId) continue;
          rethrow;
        }
        ref = candidate;
        outputPath = localFile.path;
        break;
      }
    }
    // Persist the chosen output reference before writing the stable image path.
    record = await _save(
      task,
      record.update(status: record.status, accepted: true, output: ref),
    );
    if (outputPath == store.imageFile(record.taskId).path &&
        !await store.imageFile(record.taskId).exists()) {
      final bytes = await api.viewImage(
        filename: ref.filename,
        type: ref.type,
        subfolder: ref.subfolder,
      );
      if (task._stop) {
        return _save(
          task,
          record.update(
            status: ComfyUIGenerationStatus.stoppedTracking,
            detail: 'Local tracking stopped.',
          ),
        );
      }
      _validateImage(bytes, record.parameters);
      await store.saveImage(record.taskId, bytes);
      task.onFreshOutput?.call(bytes);
      task.onFreshOutput = null;
    }
    final finishedAt = DateTime.now().toUtc();
    final elapsedMs = record.startedAt == null
        ? null
        : max(1, finishedAt.difference(record.startedAt!).inMilliseconds);
    return _save(
      task,
      record.update(
        status: ComfyUIGenerationStatus.completed,
        outputPath: outputPath,
        completedAt: finishedAt,
        durationMs: elapsedMs,
      ),
    );
  }

  List<ComfyUIHistoryImageRef> _fallbackOutputRefs(
    Map<String, dynamic> history, {
    required String excludeNodeId,
  }) {
    try {
      return extractHistoryImageRefs(history)
          .where(
            (candidate) =>
                candidate.nodeId != excludeNodeId &&
                candidate.type == 'output' &&
                candidate.filename.isNotEmpty,
          )
          .toList();
    } on ComfyUIApiException {
      return const [];
    } on TypeError {
      return const [];
    }
  }

  void _validateImage(Uint8List bytes, ComfyUITextToImageParameters params) {
    try {
      final decoder = image.PngDecoder();
      final info = decoder.startDecode(bytes);
      if (info != null &&
          (params.importedWorkflow != null ||
              (info.width == params.width && info.height == params.height)) &&
          decoder.decodeFrame(0) != null) {
        return;
      }
    } catch (_) {
      // Invalid PNGs and mismatched dimensions have the same result contract.
    }
    throw FormatException(
      params.importedWorkflow == null
          ? 'The output is not a decodable PNG of the requested size.'
          : 'The selected output is not a decodable PNG.',
    );
  }

  Future<ComfyUIGenerationRecord> _save(
    ComfyUIGenerationTask task,
    ComfyUIGenerationRecord record,
  ) async {
    await store.write(record);
    task._publish(record);
    return record;
  }
}
