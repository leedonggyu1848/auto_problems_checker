import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;

enum DiagnosticStage {
  startup,
  framework,
  uncaught,
  openStore,
  restoreState,
  restoreBackup,
  acceptRecovery,
  restoreDrafts,
  saveDraft,
  loadApiSettings,
  saveApiSettings,
  importApiSettings,
  listModels,
  loadModelOptions,
  connectApi,
  validateApi,
  probeReasoning,
  extractKey,
  parseKey,
  saveState,
  pickPhotos,
  scanDocument,
  closeScanner,
  loadCropModel,
  detectPaper,
  runCropModel,
  disposeCropModelValues,
  cropPhoto,
  previewPhoto,
  exportPhotos,
  sharePhotos,
  cleanPhotoExports,
  loadArchive,
  driveAccount,
  uploadPhoto,
  downloadPhoto,
  restoreArchivedPhotos,
  exportDiagnostics,
  loadPackageInfo,
  deleteRecords,
  saveKey,
  savePrompt,
  saveCaptureMethod,
  saveSubmission,
  saveReview,
  linkKey,
  exportCsv,
  action,
  gradingBatch,
  reserveQueue,
  queueWait,
  grading,
  readPhotos,
  preparePhotos,
  apiRequest,
  buildApiRequest,
  apiAttempt,
  apiRetry,
  apiResponse,
  parseGrading,
  saveResult,
  saveSubmissionStatus,
  saveQueueStatus,
}

enum DiagnosticFailure {
  storage,
  invalidImage,
  paperNotFound,
  permissionDenied,
  unavailable,
  platform,
  apiNotConfigured,
  invalidApiSettings,
  apiRequestFailed,
  invalidSelection,
  invalidState,
  invalidData,
  http,
  connection,
  connectionTimeout,
  sendTimeout,
  receiveTimeout,
  transformTimeout,
  certificate,
  cancelled,
  transport,
  retryLimit,
  retryDelayLimit,
  blockedReply,
  outputLimit,
  emptyReply,
  invalidReply,
  gradingFailed,
  interrupted,
  unexpected;

  static DiagnosticFailure fromError(
    Object error, {
    DiagnosticFailure fallback = unexpected,
  }) => switch (error) {
    DioException(:final type) => switch (type) {
      DioExceptionType.connectionTimeout => connectionTimeout,
      DioExceptionType.connectionError => connection,
      DioExceptionType.sendTimeout => sendTimeout,
      DioExceptionType.receiveTimeout => receiveTimeout,
      DioExceptionType.transformTimeout => transformTimeout,
      DioExceptionType.badCertificate => certificate,
      DioExceptionType.badResponse => http,
      DioExceptionType.cancel => cancelled,
      DioExceptionType.unknown => transport,
    },
    FileSystemException() => storage,
    SocketException() => connection,
    MissingPluginException() => unavailable,
    PlatformException() => platform,
    StateError() when fallback == unexpected => invalidState,
    FormatException() || TypeError() when fallback == unexpected => invalidData,
    _ => fallback,
  };
}

enum _Outcome { started, succeeded, failed, warning }

typedef _ReplyDetails = ({
  String? finish,
  int? outputTokens,
  int? thinkingTokens,
  int textLength,
});

const _safeFinishReasons = {
  'STOP',
  'MAX_TOKENS',
  'LENGTH',
  'RECITATION',
  'SAFETY',
  'PROHIBITED_CONTENT',
  'BLOCKLIST',
  'SPII',
  'IMAGE_SAFETY',
  'CONTENT_FILTER',
  'REFUSAL',
};

/// App-private JSON Lines, with two generations of up to 128 KiB each.
/// Disk operations share a queue so rotations and exports see whole writes.
class DiagnosticLog {
  static const _maxFileBytes = 128 * 1024;
  final Future<Directory> Function() _directory;
  final _session = DateTime.now().toUtc();
  final _uptime = Stopwatch()..start();
  Directory? _root;
  Future<void> _pending = Future.value();
  int _batch = 0;
  int _grading = 0;

  DiagnosticLog(this._directory);

  late final session = DiagnosticTrace._(this);
  DiagnosticTrace newBatch() => DiagnosticTrace._(this, batch: ++_batch);

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final operation = _pending.then((_) => action());
    // I/O failures never propagate to startup, grading or future log writes.
    _pending = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  File _current(Directory dir) => File('${dir.path}/diagnostics.jsonl');
  File _previous(Directory dir) =>
      File('${dir.path}/diagnostics.previous.jsonl');

  Future<Directory> _open() async =>
      _root ??= await (await _directory()).create(recursive: true);

  void _append(Map<String, Object> fields) {
    final entry = jsonEncode({
      'time': DateTime.now().toUtc().toIso8601String(),
      'session': _session.toIso8601String(),
      'uptimeMs': _uptime.elapsedMilliseconds,
      ...fields,
    });
    final bytes = utf8.encode('$entry\n');
    _enqueue(() async {
      final dir = await _open();
      final current = _current(dir);
      if (await current.exists() &&
          await current.length() + bytes.length > _maxFileBytes) {
        await current.rename(_previous(dir).path);
      }
      await current.writeAsBytes(bytes, mode: FileMode.append, flush: true);
    });
  }

  /// A stable snapshot, ordered from oldest to newest.
  Future<Uint8List> snapshot() => _enqueue(() async {
    final dir = _root ?? await _directory();
    final bytes = BytesBuilder(copy: false);
    for (final file in [_previous(dir), _current(dir)]) {
      if (await file.exists()) bytes.add(await file.readAsBytes());
    }
    return bytes.takeBytes();
  });
}

/// Correlation numbers are generated independently of submission identifiers.
/// Serialized values are limited to known codes, counters and timestamps.
class DiagnosticTrace {
  static final _zoneKey = Object();
  final DiagnosticLog _log;
  final int? batch;
  final int? grading;

  DiagnosticTrace._(this._log, {this.batch, this.grading});

  DiagnosticTrace newGrading() =>
      DiagnosticTrace._(_log, batch: batch, grading: ++_log._grading);

  /// Services inherit the app session or a more specific grading scope.
  static DiagnosticTrace? get current =>
      Zone.current[_zoneKey] as DiagnosticTrace?;

  T run<T>(T Function() action) => identical(current, this)
      ? action()
      : runZoned(action, zoneValues: {_zoneKey: this});

  void fail(DiagnosticStage stage, DiagnosticFailure failure) =>
      _record(stage, _Outcome.failed, failure: failure);

  void warn(
    DiagnosticStage stage,
    DiagnosticFailure failure, {
    int? statusCode,
  }) => _record(
    stage,
    _Outcome.warning,
    failure: failure,
    statusCode: statusCode,
  );

  void reportError(
    DiagnosticStage stage,
    Object error, {
    DiagnosticFailure fallback = DiagnosticFailure.unexpected,
    Enum? vendor,
  }) => _record(
    stage,
    _Outcome.failed,
    failure: DiagnosticFailure.fromError(error, fallback: fallback),
    vendor: vendor,
    statusCode: error is DioException ? error.response?.statusCode : null,
  );

  DiagnosticStep start(DiagnosticStage stage, {Enum? vendor, int? attempt}) {
    _record(stage, _Outcome.started, vendor: vendor, attempt: attempt);
    return DiagnosticStep._(this, stage, vendor, attempt);
  }

  void _record(
    DiagnosticStage stage,
    _Outcome outcome, {
    DiagnosticFailure? failure,
    Enum? vendor,
    int? attempt,
    int? statusCode,
    int? elapsedMs,
    int? waitMs,
    _ReplyDetails? reply,
  }) => _log._append({
    'stage': stage.name,
    'outcome': outcome.name,
    'batch': ?batch,
    'grading': ?grading,
    'failure': ?failure?.name,
    'vendor': ?vendor?.name,
    'attempt': ?attempt,
    'httpStatus': ?statusCode,
    'elapsedMs': ?elapsedMs,
    'waitMs': ?waitMs,
    if (reply != null) ...{
      if (_safeFinishReasons.contains(reply.finish)) 'finish': reply.finish!,
      'outputTokens': ?reply.outputTokens,
      'thinkingTokens': ?reply.thinkingTokens,
      'textLength': reply.textLength,
    },
  });

  void retry(int attempt, Duration wait) => _record(
    DiagnosticStage.apiRetry,
    _Outcome.started,
    attempt: attempt,
    waitMs: wait.inMilliseconds,
  );

  void retryStopped(DiagnosticFailure reason) =>
      _record(DiagnosticStage.apiRetry, _Outcome.failed, failure: reason);
}

class DiagnosticStep {
  final DiagnosticTrace _trace;
  final DiagnosticStage _stage;
  final Enum? _vendor;
  final int? _attempt;
  final _elapsed = Stopwatch()..start();

  DiagnosticStep._(this._trace, this._stage, this._vendor, this._attempt);

  void succeed({int? statusCode}) =>
      _finish(_Outcome.succeeded, statusCode: statusCode);

  void fail(DiagnosticFailure failure, {int? statusCode}) =>
      _finish(_Outcome.failed, failure: failure, statusCode: statusCode);

  void failReply(
    DiagnosticFailure failure, {
    required int? statusCode,
    required String? finish,
    required int? outputTokens,
    required int? thinkingTokens,
    required int textLength,
  }) => _finish(
    _Outcome.failed,
    failure: failure,
    statusCode: statusCode,
    reply: (
      finish: finish,
      outputTokens: outputTokens,
      thinkingTokens: thinkingTokens,
      textLength: textLength,
    ),
  );

  void warn(DiagnosticFailure failure, {int? statusCode}) =>
      _finish(_Outcome.warning, failure: failure, statusCode: statusCode);

  void _finish(
    _Outcome outcome, {
    DiagnosticFailure? failure,
    int? statusCode,
    _ReplyDetails? reply,
  }) {
    _elapsed.stop();
    _trace._record(
      _stage,
      outcome,
      failure: failure,
      vendor: _vendor,
      attempt: _attempt,
      statusCode: statusCode,
      elapsedMs: _elapsed.elapsedMilliseconds,
      reply: reply,
    );
  }
}
