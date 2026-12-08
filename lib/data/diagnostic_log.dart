import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

enum DiagnosticStage {
  startup,
  openStore,
  restoreState,
  restoreBackup,
  restoreDrafts,
  loadApiSettings,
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
  apiNotConfigured,
  invalidApiSettings,
  apiRequestFailed,
  invalidSelection,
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
  unexpected,
}

enum _Outcome { started, succeeded, failed, warning }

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
/// All serialized values come from fixed enums, counters or timestamps.
class DiagnosticTrace {
  static final _zoneKey = Object();
  final DiagnosticLog _log;
  final int? batch;
  final int? grading;

  DiagnosticTrace._(this._log, {this.batch, this.grading});

  DiagnosticTrace newGrading() =>
      DiagnosticTrace._(_log, batch: batch, grading: ++_log._grading);

  /// The API provider reads this scope without a shared, mutable callback.
  static DiagnosticTrace? get current =>
      Zone.current[_zoneKey] as DiagnosticTrace?;

  T run<T>(T Function() action) =>
      runZoned(action, zoneValues: {_zoneKey: this});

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

  void warn(DiagnosticFailure failure, {int? statusCode}) =>
      _finish(_Outcome.warning, failure: failure, statusCode: statusCode);

  void _finish(
    _Outcome outcome, {
    DiagnosticFailure? failure,
    int? statusCode,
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
    );
  }
}
