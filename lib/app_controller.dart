import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'data/api_settings.dart';
import 'data/diagnostic_log.dart';
import 'data/draft_queue.dart';
import 'data/draft_store.dart';
import 'data/local_store.dart';
import 'data/drive_photos.dart';
import 'domain/archive_group.dart';
import 'data/prompts.dart';
import 'data/vlm_provider.dart';
import 'domain/answer_key_draft.dart';
import 'domain/capture_method.dart';
import 'domain/editor_draft.dart';
import 'domain/grading_engine.dart';
import 'domain/grading_queue.dart';
import 'domain/grading_status.dart';
import 'domain/limits.dart';
import 'domain/models.dart';
import 'domain/state_migration.dart';

export 'domain/state_migration.dart' show withOrphanResults;

/// One graded attempt on a student's score trend.
typedef TrendPoint = ({GradeResult result, DateTime date, int attempt});

class AppController extends ChangeNotifier {
  final LocalStore store;
  late final archive = PhotoArchive(store.root, photoDrive ?? DrivePhotos());

  /// Replaces the Google Drive client, for tests.
  final DrivePhotos? photoDrive;
  VoidCallback? openPhotoArchive;
  String? _transferringPath;

  Iterable<ArchiveGroup> archiveGroups({required bool upload}) sync* {
    final byId = {for (final r in results) r.id: r};
    final blocked = {for (final sheet in keySheets) ...sheet.imagePaths};
    final answers = <ArchiveGroup>[];
    for (final s in submissions) {
      final result = byId[s.id];
      final stage = _gradingQueue.stages[s.id];
      final state = submissionStateOf(
        s,
        linked: keyFor(s) != null,
        result: result,
        stage: stage,
        elapsed: Duration.zero,
      );
      if (result == null ||
          upload &&
              (!state.linked ||
                  !state.canArchivePhotos ||
                  stage == GradingStatus.failed)) {
        if (upload) blocked.addAll(s.imagePaths);
        continue;
      }
      answers.add(
        ArchiveGroup(
          s.id,
          s.exam,
          result.imagePaths,
          result: result,
          attempt: s.attempt,
          date: s.savedAt,
        ),
      );
    }
    for (final g in answers) {
      if (!upload || !g.paths.any(blocked.contains)) yield g;
    }
    for (final k in keys) {
      if (upload && k.imagePaths.any(blocked.contains)) continue;
      final micros = int.tryParse(k.id);
      yield ArchiveGroup(
        'key/${k.id}',
        k.name,
        k.imagePaths,
        date: micros == null
            ? null
            : DateTime.fromMicrosecondsSinceEpoch(micros),
      );
    }
  }

  /// The running or last finished batch move; kept here so leaving the
  /// archive screen neither stops it nor loses its outcome.
  ArchiveTransfer? archiveTransfer;

  Future<void> transferPhotos(
    List<String> paths, {
    required bool upload,
    required Map<String, int> sizes,
  }) async {
    if (archiveTransfer?.running ?? false) {
      diagnosticTrace?.fail(
        upload ? DiagnosticStage.uploadPhoto : DiagnosticStage.downloadPhoto,
        DiagnosticFailure.invalidSelection,
      );
      throw const FormatException('사진을 전송 중입니다.');
    }
    final job = archiveTransfer = ArchiveTransfer(
      upload: upload,
      paths: List.unmodifiable(paths),
    );
    notifyListeners();
    try {
      for (final path in paths) {
        if (job.stopping) break;
        await transferPhoto(path, upload: upload);
        job
          ..done += 1
          ..bytes += sizes[path] ?? 0;
        notifyListeners();
      }
    } catch (e) {
      job.error = e is FormatException
          ? e.message
          : '전송에 실패했습니다. 계정과 네트워크를 확인하세요.';
    } finally {
      job.running = false;
      notifyListeners();
    }
  }

  void stopArchiveTransfer() {
    final job = archiveTransfer;
    if (job == null || !job.running) return;
    job.stopping = true;
    notifyListeners();
  }

  void dismissArchiveTransfer() {
    if (archiveTransfer?.running ?? true) return;
    archiveTransfer = null;
    notifyListeners();
  }

  Future<void> transferPhoto(String path, {required bool upload}) async {
    bool eligible() =>
        archiveGroups(upload: upload).any((g) => g.paths.contains(path));
    try {
      if (upload) {
        _requireIdle(
          submissions
              .where((s) => s.imagePaths.contains(path))
              .map((s) => s.id),
        );
      }
      if (_transferringPath != null) {
        throw const FormatException('사진을 전송 중입니다.');
      }
      _transferringPath = path;
      try {
        await archive.move(path, upload: upload, eligible: eligible);
      } finally {
        _transferringPath = null;
      }
    } catch (e) {
      diagnosticTrace?.reportError(
        upload ? DiagnosticStage.uploadPhoto : DiagnosticStage.downloadPhoto,
        e,
        fallback: e is FormatException
            ? DiagnosticFailure.invalidSelection
            : DiagnosticFailure.unexpected,
      );
      rethrow;
    }
    notifyListeners();
  }

  final DiagnosticLog? diagnostics;

  DiagnosticTrace? get diagnosticTrace =>
      DiagnosticTrace.current ?? diagnostics?.session;

  final DraftStore draftStore;
  late final _draftQueue = DraftQueue(draftStore, () {
    // A draft write can finish after the controller is gone.
    if (!_disposed) notifyListeners();
  }, diagnostics: diagnostics?.session);
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Map<DraftKind, EditorDraft> get drafts => _draftQueue.drafts;
  String? get draftError => _draftQueue.error;
  bool draftSaved(DraftKind kind) => _draftQueue.isSaved(kind);
  set draftError(String? value) => _draftQueue.error = value;
  void updateDraft(DraftKind kind, EditorDraft draft) =>
      _draftQueue.update(kind, draft);
  Future<void> flushDrafts() => _draftQueue.flush();

  final ApiSettings settings;
  CaptureMethod _captureMethod = CaptureMethod.documentScanner;
  CaptureMethod get captureMethod => _captureMethod;
  final VlmProvider provider;

  /// The prompt template [kind] currently uses: the user's edit or the default.
  String promptTemplate(PromptKind kind) =>
      provider.promptOverrides[kind] ?? kind.defaultTemplate;

  bool promptEdited(PromptKind kind) =>
      provider.promptOverrides.containsKey(kind);
  List<AnswerKey> keys = [];
  List<GradeResult> results = [];
  ApiConfig? config;
  GradeResult? current;

  /// Saved answer photos, newest first, graded later against a linked key.
  List<Submission> submissions = [];

  /// Answer-key photos saved for extraction, newest first.
  List<KeySheet> keySheets = [];

  /// Tokens used per local day (`yyyy-MM-dd`), across all requests.
  Map<String, DailyUsage> usage = {};

  /// Whether the usage screen shows the daily table instead of the chart
  /// during this session.
  bool usageTableView = false;

  /// Exam name -> answer key id. An empty id means explicitly unlinked;
  /// an exam without an entry uses the key with the same name.
  Map<String, String> examKeys = {};

  /// Whether the grading tab shows the grading list instead of the save form.
  bool get gradingView => _gradingView;
  set gradingView(bool value) {
    if (_gradingView == value) return;
    _gradingView = value;
    notifyListeners();
  }

  bool _gradingView = false;

  /// The last status filter selected in the grading list during this session.
  GradingListFilter gradingListFilter = GradingListFilter.all;

  String gradingListSearch = '';
  DateTime? gradingListDate;
  final gradingListSelection = <String>{};

  /// The result's submission to reveal the next time the list appears.
  String? gradingListRevealId;

  /// The last exam the user opened in the grading list.
  String? gradingListExam;

  /// Whether the narrow layout shows the selected exam instead of the overview.
  bool gradingListDetail = false;

  /// Whether completed exams are visible in the overview.
  bool completedExamsOpen = false;

  /// Exams whose checked-only student section is currently expanded.
  final expandedCheckedExams = <String>{};

  /// Attempt currently shown in each `(exam, student)` row, keyed by
  /// submission id; absent entries default to the latest attempt.
  final selectedAttempts = <(String, String), String>{};
  late final _gradingQueue = GradingQueue(
    concurrency: gradingConcurrency,
    clock: () => clock(),
  );

  /// Most grading requests sent at once, across all batches. One slow or
  /// stuck request then holds only its own slot.
  static const gradingConcurrency = 2;

  /// Time source for [sendingElapsed] and [newId]; tests replace it.
  DateTime Function() clock = DateTime.now;

  int? _lastId;

  /// Generates a unique record id for keys, sheets, and submissions; tests
  /// may replace it like [clock].
  late String Function() newId = _nextId;

  String _nextId() {
    final now = clock().microsecondsSinceEpoch;
    final next = _lastId != null && now <= _lastId! ? _lastId! + 1 : now;
    _lastId = next;
    return next.toString();
  }

  /// How long [id] has been sending, or null when it is not sending.
  Duration? sendingElapsed(String id) {
    return _gradingQueue.sendingElapsed(id);
  }

  Set<String> get _gradingIds => {
    for (final entry in _gradingQueue.stages.entries)
      if (entry.value.isActive) entry.key,
  };
  bool isGrading(String id) => _gradingQueue.isActive(id);

  SubmissionState submissionState(Submission s) => submissionStateOf(
    s,
    linked: keyFor(s) != null,
    result: results.where((r) => r.id == s.id).firstOrNull,
    stage: _gradingQueue.stages[s.id],
    elapsed: sendingElapsed(s.id) ?? Duration.zero,
  );

  GradingStatus gradingStatus(String id) {
    if (_gradingQueue.stages[id] case final stage?) return stage;
    if (submissions.any((s) => s.id == id && s.error != null)) {
      return GradingStatus.failed;
    }
    if (results.any((r) => r.id == id)) return GradingStatus.completed;
    return GradingStatus.waiting;
  }

  int get gradingTotal => _gradingQueue.stages.length;
  int gradingCount(GradingStatus status) =>
      _gradingQueue.stages.values.where((s) => s == status).length;
  int get gradingFinished =>
      gradingCount(GradingStatus.completed) +
      gradingCount(GradingStatus.failed);
  String get gradingSummary =>
      '채점 진행 $gradingFinished/$gradingTotal · ${[for (final status in GradingStatus.values) '${status.label} ${gradingCount(status)}'].join(' · ')}';

  void requestGrading(List<String> ids) {
    error = null;
    unawaited(
      gradeSubmissions(ids, selectResult: false).catchError((Object e) {
        error = userMessage(e, '채점을 완료하지 못했습니다. 채점 목록을 확인하세요.');
        notifyListeners();
        return 0;
      }),
    );
  }

  void _requireIdle(Iterable<String> ids) {
    if (_transferringPath != null &&
        submissions.any(
          (s) => ids.contains(s.id) && s.imagePaths.contains(_transferringPath),
        )) {
      throw const FormatException('사진 전송이 끝난 뒤 다시 시도하세요.');
    }
    if (ids.any(isGrading)) {
      throw const FormatException('채점 중인 답안은 완료 후 변경하거나 삭제하세요.');
    }
  }

  bool busy = false;
  String phase = '';

  /// Counts [run] calls so the UI can tell back-to-back tasks apart.
  int busyRun = 0;
  String? error;
  String? startupError;
  AppController(
    this.store, {
    ApiSettings? settings,
    VlmProvider? provider,
    DraftStore? draftStore,
    this.photoDrive,
    this.diagnostics,
  }) : draftStore = draftStore ?? DraftStore(store.root),
       settings = settings ?? ApiSettings(),
       provider = provider ?? VlmProvider() {
    this.provider.onUsage = recordUsage;
  }

  /// Adds one request's tokens to today and saves; a failed save only
  /// loses the count, never the work that used the tokens.
  void recordUsage(TokenUsage used, {DateTime? at}) {
    final day = dayKey(at ?? DateTime.now());
    usage = {
      ...usage,
      day: (usage[day] ?? const DailyUsage()).add(used.input, used.output),
    };
    notifyListeners();
    _save().catchError((_) {});
  }

  Future<void> initialize() async {
    final trace = diagnosticTrace;
    try {
      archive.load();
    } catch (e) {
      trace?.reportError(
        DiagnosticStage.loadArchive,
        e,
        fallback: DiagnosticFailure.storage,
      );
      startupError = '사진 보관 목록을 읽지 못했습니다.';
    }
    Future<void> restore(Map<String, dynamic> state) async {
      final draftStep = trace?.start(DiagnosticStage.restoreDrafts);
      var draftReadFailed = false;
      for (final kind in DraftKind.values) {
        try {
          final draft = await draftStore.load(kind);
          if (draft != null) drafts[kind] = draft;
        } catch (_) {
          draftReadFailed = true;
          _draftQueue.failed.add(kind);
          draftError = '임시 작업을 복원하지 못했습니다. 저장 공간과 사진 파일을 확인하세요.';
        }
      }
      if (draftReadFailed) {
        draftStep?.warn(DiagnosticFailure.storage);
      } else {
        draftStep?.succeed();
      }
      final restored = restoreState(state, now: DateTime.now());
      keys = [
        for (final record in restored.keys)
          record.copyWith(
            imagePaths: record.imagePaths.map(archive.currentPath).toList(),
          ),
      ];
      results = [
        for (final record in restored.results)
          record.copyWith(
            imagePaths: record.imagePaths.map(archive.currentPath).toList(),
          ),
      ];
      submissions = [
        for (final record in restored.submissions)
          record.copyWith(
            imagePaths: record.imagePaths.map(archive.currentPath).toList(),
          ),
      ];
      examKeys = restored.examKeys;
      keySheets = [
        for (final record in restored.keySheets)
          record.copyWith(
            imagePaths: record.imagePaths.map(archive.currentPath).toList(),
          ),
      ];
      usage = restored.usage;
      _captureMethod = state['captureMethod'] == CaptureMethod.camera.name
          ? CaptureMethod.camera
          : CaptureMethod.documentScanner;
      provider.promptOverrides = _readPrompts(state['prompts']);
      final settingsStep = trace?.start(DiagnosticStage.loadApiSettings);
      try {
        config = await settings.load();
        if (config == null) {
          settingsStep?.warn(DiagnosticFailure.apiNotConfigured);
        } else {
          settingsStep?.succeed();
        }
      } catch (e) {
        settingsStep?.fail(
          e is FormatException
              ? DiagnosticFailure.invalidApiSettings
              : DiagnosticFailure.storage,
        );
        startupError = 'API 설정을 읽지 못했습니다. 설정 화면에서 다시 입력하세요.';
      }
    }

    final stateStep = trace?.start(DiagnosticStage.restoreState);
    DiagnosticStep? backupStep;
    try {
      final state = await store.load();
      if (store.recoveredFromBackup) {
        stateStep?.warn(DiagnosticFailure.storage);
        backupStep = trace?.start(DiagnosticStage.restoreBackup);
      }
      await restore(state);
      if (!store.recoveredFromBackup) stateStep?.succeed();
    } catch (_) {
      if (store.recoveredFromBackup) {
        (backupStep ?? stateStep)?.fail(DiagnosticFailure.storage);
        rethrow;
      }
      stateStep?.fail(DiagnosticFailure.storage);
      backupStep = trace?.start(DiagnosticStage.restoreBackup);
      try {
        await restore(await store.loadBackup());
      } catch (_) {
        backupStep?.fail(DiagnosticFailure.storage);
        rethrow;
      }
    }
    try {
      await store.acceptRecovery();
      backupStep?.succeed();
    } catch (e) {
      trace?.reportError(
        DiagnosticStage.acceptRecovery,
        e,
        fallback: DiagnosticFailure.storage,
      );
      backupStep?.fail(DiagnosticFailure.storage);
      rethrow;
    }
    if (store.recoveredFromBackup) {
      startupError =
          '저장 데이터가 손상되어 마지막 백업에서 복구했습니다. 최근 작업 일부가 없을 수 있습니다.'
          '${startupError == null ? '' : '\n$startupError'}';
    }
    notifyListeners();
  }

  /// The save in progress, if any; saves run one at a time so two writes
  /// of the state file never overlap.
  Future<void>? _saving;

  /// Writes the current state once no other save is running. Each save
  /// takes its snapshot when it starts, so it holds every earlier change.
  /// [undo] runs when this write fails, before the next save takes its
  /// snapshot, so that save never writes the change that was undone.
  Future<void> _save({void Function()? undo}) async {
    while (_saving != null) {
      try {
        await _saving;
      } catch (_) {}
    }
    // Future.sync also turns a synchronous throw into this save's failure.
    final run = Future.sync(
      () => store.save({
        'captureMethod': _captureMethod.name,
        'prompts': {
          for (final e in provider.promptOverrides.entries) e.key.name: e.value,
        },
        'keys': keys.map((k) => k.toJson()).toList(),
        'results': results.map((r) => r.toJson()).toList(),
        'gradingIds': _gradingIds.toList(),
        'submissions': submissions.map((s) => s.toJson()).toList(),
        'examKeys': examKeys,
        'keySheets': keySheets.map((k) => k.toJson()).toList(),
        'usage': usage.map((k, v) => MapEntry(k, v.toJson())),
      }),
    );
    _saving = run;
    try {
      await run;
    } catch (e) {
      diagnosticTrace?.reportError(
        DiagnosticStage.saveState,
        e,
        fallback: DiagnosticFailure.storage,
      );
      undo?.call();
      rethrow;
    } finally {
      if (identical(_saving, run)) _saving = null;
    }
  }

  /// Applies [change] and saves it. When the save fails, undoes only what
  /// [change] did, against the state at that moment: grading runs in the
  /// background, so other changes made during the save must survive.
  Future<void> _commit(void Function() change) async {
    final before = _State.of(this);
    change();
    final after = _State.of(this);
    try {
      await _save(undo: () => before.undo(after, this));
    } catch (_) {
      notifyListeners();
      rethrow;
    }
    notifyListeners();
  }

  ApiConfig get _config {
    if (config == null) throw const ApiFailure('설정에서 API를 먼저 연결하세요.');
    return config!;
  }

  Future<T?> run<T>(
    String label,
    Future<T> Function() action, {
    DiagnosticStage stage = DiagnosticStage.action,
  }) async {
    if (busy) return null;
    busy = true;
    busyRun++;
    phase = label;
    error = null;
    notifyListeners();
    final trace = diagnosticTrace;
    try {
      return await (trace == null ? action() : trace.run(action));
    } catch (e) {
      trace?.reportError(
        stage,
        e,
        fallback: switch (e) {
          FormatException() => switch (stage) {
            DiagnosticStage.cropPhoto ||
            DiagnosticStage.detectPaper ||
            DiagnosticStage.preparePhotos => DiagnosticFailure.invalidImage,
            DiagnosticStage.importApiSettings =>
              DiagnosticFailure.invalidApiSettings,
            _ => DiagnosticFailure.invalidSelection,
          },
          ApiFailure() => DiagnosticFailure.apiRequestFailed,
          _ => DiagnosticFailure.unexpected,
        },
      );
      error = userMessage(e, '작업을 완료하지 못했습니다. 사진·저장 공간·권한을 확인하세요.');
      return null;
    } finally {
      busy = false;
      phase = '';
      notifyListeners();
    }
  }

  Future<void> connect(ApiConfig c) async {
    if (settings.injected) {
      throw const ApiFailure('실행 시 주입된 설정이 우선입니다. 환경 변수를 변경하고 다시 실행하세요.');
    }
    final trace = diagnosticTrace;
    Future<void> validate() => provider.validate(c);
    await (trace == null ? validate() : trace.run(validate));
    try {
      await settings.save(c);
    } catch (e) {
      trace?.reportError(
        DiagnosticStage.saveApiSettings,
        e,
        fallback: DiagnosticFailure.storage,
      );
      rethrow;
    }
    config = c;
  }

  Future<void> setCaptureMethod(CaptureMethod method) async {
    if (method == _captureMethod) return;
    await run('촬영 방식 저장 중', () async {
      final previous = _captureMethod;
      _captureMethod = method;
      await _save(undo: () => _captureMethod = previous);
    }, stage: DiagnosticStage.saveCaptureMethod);
  }

  /// Saves [template] as [kind]'s prompt; null or the default text goes
  /// back to the default, so only edited prompts are stored.
  Future<void> setPrompt(PromptKind kind, String? template) async {
    if (template != null) {
      final problem = validatePrompt(kind, template);
      if (problem != null) throw ApiFailure(problem);
    }
    final previous = provider.promptOverrides;
    final next = {...previous}..remove(kind);
    if (template != null && template != kind.defaultTemplate) {
      next[kind] = template;
    }
    provider.promptOverrides = next;
    try {
      await _save(undo: () => provider.promptOverrides = previous);
    } finally {
      notifyListeners();
    }
  }

  /// Saves an answer key named after its exam, with its photos if any, and
  /// links that exam to it, creating the exam name when it is new.
  Future<void> addKey(
    String name,
    List<KeyItem> items, {
    List<Uint8List> photos = const [],
    List<String> imagePaths = const [],
  }) async {
    final validatedItems = _validatedKeyItems(items);
    final paths = photos.isEmpty
        ? imagePaths
        : await store.saveKeyPages(name, photos);
    final key = AnswerKey(newId(), name, validatedItems, imagePaths: paths);
    await _saveWithNewPages(
      photos.isEmpty ? const [] : paths,
      () => _commit(() => _registerKey(key)),
    );
  }

  List<KeyItem> _validatedKeyItems(List<KeyItem> items) {
    if (items.isEmpty) throw const FormatException('문항이 없습니다.');
    if (items.any((i) => i.needsReview)) {
      throw const FormatException('${StatusLabel.uncertain} 문항의 정답(_)을 채우세요.');
    }
    return [for (final i in items) i.copyWith(review: () => null)];
  }

  void _registerKey(AnswerKey key) {
    keys = [...keys, key];
    examKeys = {...examKeys, key.name: key.id};
  }

  Future<void> updateKeyItems(String id, List<KeyItem> items) async {
    if (items.isEmpty || items.any((i) => i.needsReview)) {
      throw const FormatException('문항 내용을 모두 확인한 뒤 저장하세요.');
    }
    keys.firstWhere((k) => k.id == id);
    await _commit(
      () => keys = [
        for (final k in keys)
          if (k.id == id) k.copyWith(items: List.of(items)) else k,
      ],
    );
  }

  /// Deletes a registered answer key, clears any exam links pointing to it,
  /// and removes its unreferenced photos. Existing grading results stay intact.
  Future<void> deleteKey(String id) async {
    final key = keys.firstWhere((k) => k.id == id);
    await _commit(() {
      keys = [
        for (final k in keys)
          if (k.id != id) k,
      ];
      examKeys = {
        for (final e in examKeys.entries)
          if (e.value != id) e.key: e.value,
      };
    });
    await _deleteUnreferenced(key.imagePaths);
  }

  Future<String> extractKey(List<Uint8List> images) =>
      provider.readKey(_config, images);

  /// Saves answer-key photos for [exam] without calling any API.
  Future<KeySheet> saveKeySheet(String exam, List<Uint8List> photos) async {
    if (exam.trim().isEmpty) throw const FormatException('문제 이름을 입력하세요.');
    if (photos.isEmpty) throw const FormatException('정답지 사진을 추가하세요.');
    final paths = await store.saveKeyPages(exam.trim(), photos);
    final sheet = KeySheet(
      id: newId(),
      exam: exam.trim(),
      imagePaths: paths,
      savedAt: DateTime.now(),
    );
    await _saveWithNewPages(paths, () => _replaceSheets([sheet, ...keySheets]));
    return sheet;
  }

  /// Saves answer-key [text] typed or pasted for [exam] without calling any
  /// API; it is extracted later like saved photos.
  Future<KeySheet> saveKeyText(String exam, String text) async {
    if (exam.trim().isEmpty) throw const FormatException('문제 이름을 입력하세요.');
    _checkKeyText(text);
    final sheet = KeySheet(
      id: newId(),
      exam: exam.trim(),
      imagePaths: const [],
      savedAt: DateTime.now(),
      text: text.trim(),
    );
    await _replaceSheets([sheet, ...keySheets]);
    return sheet;
  }

  void _checkKeyText(String text) {
    if (text.trim().isEmpty) throw const FormatException('정답지 글자를 입력하세요.');
    if (text.trim().length > maxKeyTextChars) {
      throw const FormatException(
        '정답지 글자가 $maxKeyTextChars자를 넘습니다. 나눠서 입력하세요.',
      );
    }
  }

  /// Replaces a text sheet's text; like new photos, the sheet goes back to
  /// waiting for extraction.
  Future<void> replaceSheetText(String id, String text) async {
    _checkKeyText(text);
    keySheets.firstWhere((k) => k.id == id && k.text != null);
    await _updateSheet(
      id,
      (k) =>
          k.copyWith(text: text.trim(), items: () => null, error: () => null),
    );
  }

  /// Sends a saved sheet's photos or text once and keeps the extracted reference
  /// on it for review; a failure stays on the sheet with its reason.
  Future<void> extractSheet(String id) async {
    final trace = diagnosticTrace;
    final c = _keyExtractionConfig();
    final sheet = keySheets.where((k) => k.id == id).firstOrNull;
    if (sheet == null) {
      trace?.fail(
        DiagnosticStage.extractKey,
        DiagnosticFailure.invalidSelection,
      );
      throw StateError('No element');
    }

    var stage = DiagnosticStage.readPhotos;
    var failure = DiagnosticFailure.storage;
    final List<KeyItem> items;
    try {
      final photos = [
        if (sheet.text == null)
          for (final path in sheet.imagePaths) await File(path).readAsBytes(),
      ];
      stage = DiagnosticStage.apiRequest;
      failure = DiagnosticFailure.apiRequestFailed;
      Future<String> readKey() => switch (sheet.text) {
        final text? => provider.readKeyText(c, text),
        null => provider.readKey(c, photos),
      };
      final reply = await (trace == null ? readKey() : trace.run(readKey));
      stage = DiagnosticStage.parseKey;
      failure = DiagnosticFailure.invalidReply;
      items = parseKeyReference(reply).items;
    } catch (e) {
      trace?.reportError(stage, e, fallback: failure);
      await _updateSheet(
        id,
        (k) => k.copyWith(
          error: () => userMessage(
            e,
            sheet.text != null ? '정답지 글자를 읽지 못했습니다.' : '저장된 사진을 읽지 못했습니다.',
          ),
        ),
      );
      rethrow;
    }
    await _updateSheet(
      id,
      (k) => k.copyWith(items: () => items, error: () => null),
    );
  }

  ApiConfig _keyExtractionConfig() {
    try {
      return _config;
    } on ApiFailure {
      diagnosticTrace?.fail(
        DiagnosticStage.extractKey,
        DiagnosticFailure.apiNotConfigured,
      );
      rethrow;
    }
  }

  List<KeySheet> get sheetsToExtract =>
      keySheets.where((k) => k.items == null).toList();

  /// Extracts every sheet without a reference, one request each, and
  /// returns how many succeeded. Failures stay listed with their reason.
  Future<int> extractAllSheets() async {
    _keyExtractionConfig();
    final waiting = sheetsToExtract;
    if (waiting.isEmpty) {
      diagnosticTrace?.fail(
        DiagnosticStage.extractKey,
        DiagnosticFailure.invalidSelection,
      );
      throw const FormatException('추출할 답안지가 없습니다.');
    }
    var failed = 0;
    for (var i = 0; i < waiting.length; i++) {
      phase = '정답 추출 중 ${i + 1}/${waiting.length}';
      notifyListeners();
      try {
        await extractSheet(waiting[i].id);
      } catch (_) {
        failed++;
      }
    }
    if (failed > 0) {
      throw ApiFailure('${waiting.length}건 중 $failed건 추출 실패');
    }
    return waiting.length;
  }

  /// Keeps review edits on a sheet without registering it yet.
  Future<void> updateSheetItems(String id, List<KeyItem> items) =>
      _updateSheet(id, (k) => k.copyWith(items: () => items));

  /// Registers a reviewed sheet as the answer key of its exam, reusing its
  /// saved photos, and removes it from the sheets.
  Future<void> confirmSheet(String id, List<KeyItem> items) async {
    final sheet = keySheets.firstWhere((k) => k.id == id);
    final key = AnswerKey(
      newId(),
      sheet.exam,
      _validatedKeyItems(items),
      imagePaths: sheet.imagePaths,
    );
    await _commit(() {
      _registerKey(key);
      keySheets = keySheets.where((k) => k.id != id).toList();
    });
  }

  /// Replaces a sheet's photos with edited ones (cropped, reordered,
  /// added or removed). The old extraction no longer matches the photos, so
  /// the sheet goes back to waiting for extraction.
  Future<void> replaceSheetPhotos(String id, List<Uint8List> photos) async {
    if (photos.isEmpty) throw const FormatException('정답지 사진을 추가하세요.');
    final sheet = keySheets.firstWhere((k) => k.id == id);
    final paths = await store.saveKeyPages(sheet.exam, photos);
    await _saveWithNewPages(
      paths,
      () => _updateSheet(
        id,
        (k) =>
            k.copyWith(imagePaths: paths, items: () => null, error: () => null),
      ),
    );
    await _deleteUnreferenced(sheet.imagePaths);
  }

  /// Deletes a sheet and its photos.
  Future<void> deleteSheet(String id) async {
    final sheet = keySheets.firstWhere((k) => k.id == id);
    await _replaceSheets(keySheets.where((k) => k.id != id).toList());
    await store.deletePages(sheet.imagePaths);
  }

  Future<void> _updateSheet(String id, KeySheet Function(KeySheet) change) =>
      _replaceSheets([for (final k in keySheets) k.id == id ? change(k) : k]);

  Future<void> _replaceSheets(List<KeySheet> value) =>
      _commit(() => keySheets = value);

  /// Exam names typed so far, most recently used first, without duplicates.
  List<String> get examNames => {
    for (final s in [
      ...submissions,
    ]..sort((a, b) => b.savedAt.compareTo(a.savedAt)))
      s.exam,
    for (final r in [...results]..sort((a, b) => b.date.compareTo(a.date)))
      r.exam,
    ...examKeys.keys,
    for (final k in keySheets) k.exam,
  }.where((name) => name.isNotEmpty && name != '이름 없는 문제').toList();

  /// Distinct student names, most recent use first.
  List<String> get studentNames {
    final uses = [
      for (final s in submissions) (name: s.student, date: s.savedAt),
      for (final r in results) (name: r.student, date: r.date),
    ]..sort((a, b) => b.date.compareTo(a.date));
    return {for (final use in uses) use.name.trim()}
        .where((name) => name.isNotEmpty && name != '이름 없음')
        .toList();
  }

  bool isGraded(Submission s) => results.any((r) => r.id == s.id);

  /// Whether [s] has a result a teacher has not checked yet.
  bool isUnchecked(Submission s) =>
      results.any((r) => r.id == s.id && !r.checked);

  /// Results nobody has checked, in grading-list order: most recently saved exam
  /// first, students ordered by overall urgency within each exam,
  /// and each student's unchecked attempts oldest first.
  List<GradeResult> get uncheckedResults {
    final byId = {
      for (final r in results)
        if (!r.checked) r.id: r,
    };
    final ordered = orderGradingGroups(submissions, submissionState);
    return [
      for (final students in ordered.values)
        for (final entry in students)
          for (final s in entry.value) ?byId[s.id],
    ];
  }

  /// The attempt number of a result, from its submission.
  int? attemptOf(GradeResult r) =>
      submissions.where((s) => s.id == r.id).firstOrNull?.attempt;

  /// Currently chosen student on the trend screen, kept across navigation
  /// to a result and back.
  String trendStudent = '';

  /// Date closest to when the exam was taken: submission save time,
  /// falling back to the grading date.
  DateTime resultDate(GradeResult r) =>
      submissions.where((s) => s.id == r.id).firstOrNull?.savedAt ?? r.date;

  /// One first-attempt result per exam for [student].
  List<TrendPoint> firstAttemptTrend(String student) =>
      scoreTrend(student).where((point) => point.attempt == 1).toList();

  /// Graded attempts ordered by submission time, with one first attempt per
  /// exam and every retake. Results without a submission are excluded.
  List<TrendPoint> scoreTrend(String student) {
    String norm(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    final target = norm(student);
    if (target.isEmpty) return const [];
    final submissionsById = <String, Submission>{};
    for (final submission in submissions) {
      submissionsById.putIfAbsent(submission.id, () => submission);
    }
    final candidates = <TrendPoint>[];
    for (final result in results) {
      final submission = submissionsById[result.id];
      if (submission != null &&
          submission.attempt >= 1 &&
          norm(result.student) == target) {
        candidates.add((
          result: result,
          date: submission.savedAt,
          attempt: submission.attempt,
        ));
      }
    }
    candidates.sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      if (byDate != 0) return byDate;
      final byGraded = a.result.date.compareTo(b.result.date);
      if (byGraded != 0) return byGraded;
      final byExam = a.result.exam.compareTo(b.result.exam);
      if (byExam != 0) return byExam;
      return a.result.id.compareTo(b.result.id);
    });
    final seenExams = <String>{};
    return [
      for (final point in candidates)
        if (point.attempt > 1 || seenExams.add(point.result.exam.trim())) point,
    ];
  }

  /// Marks a result checked or unchecked, keeping [current] in step.
  Future<void> setChecked(String resultId, bool value) async {
    await _commit(() {
      results = [
        for (final r in results)
          r.id == resultId ? r.copyWith(checked: value) : r,
      ];
      if (current?.id == resultId) current = current!.copyWith(checked: value);
    });
  }

  AnswerKey? keyFor(Submission s) => keyForExam(s.exam);

  AnswerKey? keyForExam(String exam) {
    final id = examKeys[exam];
    if (id != null) return keys.where((k) => k.id == id).firstOrNull;
    return keys.where((k) => k.name == exam).lastOrNull;
  }

  /// Exam names whose submissions grade against [key].
  List<String> examsFor(AnswerKey key) => [
    for (final exam in examNames)
      if (keyForExam(exam)?.id == key.id) exam,
  ];

  /// Links an exam name to an answer key for all of its submissions; null
  /// unlinks it, even when a key has the same name.
  Future<void> linkExamKey(String exam, String? keyId) async {
    await _commit(() => examKeys = {...examKeys, exam: keyId ?? ''});
  }

  /// Saves one student's page photos locally without calling any API.
  Future<Submission> saveSubmission(
    String exam,
    String student,
    List<Uint8List> pages,
  ) async {
    if (pages.isEmpty) throw const FormatException('답안 사진을 한 장 이상 선택하세요.');
    final saved = await store.saveAttemptPages(exam, student, pages);
    // Results kept from before submissions existed hold attempt numbers
    // without folders; never reuse one of them.
    final taken = submissions
        .where((s) => s.exam == exam && s.student == student)
        .fold(0, (n, s) => max(n, s.attempt));
    final submission = Submission(
      id: newId(),
      exam: exam,
      student: student,
      attempt: max(saved.attempt, taken + 1),
      imagePaths: saved.paths,
      savedAt: DateTime.now(),
    );
    await _saveWithNewPages(
      saved.paths,
      () => _replaceSubmissions([submission, ...submissions]),
    );
    return submission;
  }

  Future<void> _gradeSubmission(
    Submission s,
    AnswerKey key,
    ApiConfig config,
    bool selectResult,
    DiagnosticTrace? trace,
  ) async {
    DiagnosticStep? step;
    var failure = DiagnosticFailure.unexpected;
    void start(DiagnosticStage stage, DiagnosticFailure onFailure) {
      step = trace?.start(stage);
      failure = onFailure;
    }

    try {
      final pages = <Uint8List>[];
      for (final path in s.imagePaths) {
        start(DiagnosticStage.readPhotos, DiagnosticFailure.storage);
        final bytes = await File(path).readAsBytes();
        step?.succeed();
        start(DiagnosticStage.preparePhotos, DiagnosticFailure.invalidImage);
        pages.add(await prepareImage(bytes));
        step?.succeed();
      }
      start(DiagnosticStage.apiRequest, DiagnosticFailure.apiRequestFailed);
      Future<String> readStudent() =>
          provider.readStudent(config, pages, key.gradingReference());
      final reply = await (trace == null
          ? readStudent()
          : trace.run(readStudent));
      step?.succeed();

      start(DiagnosticStage.parseGrading, DiagnosticFailure.invalidReply);
      var malformed = false;
      final items = parseGrading(
        key,
        reply,
        onMalformed: () => malformed = true,
      );
      if (malformed) {
        step?.warn(DiagnosticFailure.invalidReply);
      } else {
        step?.succeed();
      }
      start(DiagnosticStage.saveResult, DiagnosticFailure.storage);
      await saveResult(
        GradeResult(
          id: s.id,
          exam: s.exam,
          student: s.student,
          imagePaths: s.imagePaths,
          date: DateTime.now(),
          items: items,
        ),
        select: selectResult,
      );
      step?.succeed();
      step = null;
      await _saveGradingStatus(s.id, null, trace);
    } catch (e) {
      step?.fail(failure);
      await _saveGradingStatus(
        s.id,
        userMessage(e, '채점을 완료하지 못했습니다. 사진과 저장 공간을 확인하세요.'),
        trace,
      );
      rethrow;
    }
  }

  Future<void> _saveGradingStatus(
    String id,
    String? error,
    DiagnosticTrace? trace,
  ) async {
    final step = trace?.start(DiagnosticStage.saveSubmissionStatus);
    try {
      await _update(id, (s) => s.copyWith(error: () => error));
      step?.succeed();
    } catch (_) {
      step?.fail(DiagnosticFailure.storage);
      rethrow;
    }
  }

  List<Submission> get readySubmissions =>
      submissions.where((s) => submissionState(s).readyForGrading).toList();

  Future<int> gradeAllReady({String? exam}) => gradeSubmissions([
    for (final s in readySubmissions)
      if (exam == null || s.exam == exam) s.id,
  ]);

  /// Reserves all targets before sending, so queued requests cannot be sent
  /// twice or edited. Each request uses the key and photos at submission time.
  Future<int> gradeSubmissions(
    List<String> ids, {
    bool selectResult = true,
  }) async {
    final trace = diagnostics?.newBatch();
    final batch = trace?.start(DiagnosticStage.gradingBatch);
    final ApiConfig config;
    final unique = ids.toSet();
    final List<Submission> targets;
    try {
      config = _config;
      if (unique.isEmpty) throw const FormatException('채점할 답안이 없습니다.');
      _requireIdle(unique);
      targets = [
        for (final id in unique) submissions.firstWhere((s) => s.id == id),
      ];
      if (targets.any((s) => keyFor(s) == null)) {
        throw const FormatException('답안지가 연결되지 않은 답안이 있습니다. 답안지를 연결하세요.');
      }
    } catch (e) {
      batch?.fail(
        e is ApiFailure
            ? DiagnosticFailure.apiNotConfigured
            : DiagnosticFailure.invalidSelection,
      );
      rethrow;
    }
    final keys = [for (final s in targets) keyFor(s)!];
    final traces = [for (final _ in targets) trace?.newGrading()];
    final waits = [
      for (final item in traces) item?.start(DiagnosticStage.queueWait),
    ];
    _gradingQueue.enqueue(unique);
    final pending = {...unique};
    notifyListeners();
    var failed = 0;
    // Set once a save fails: items not sent yet stay queued and are marked
    // interrupted below instead of being sent.
    var stopped = false;
    Future<void> gradeOne(int i) async {
      final s = targets[i];
      final item = traces[i];
      await _gradingQueue.acquire();
      try {
        if (stopped) return;
        waits[i]?.succeed();
        final grading = item?.start(DiagnosticStage.grading);
        _gradingQueue.markSending(s.id);
        pending.remove(s.id);
        notifyListeners();
        try {
          await _gradeSubmission(s, keys[i], config, selectResult, item);
          _gradingQueue.markCompleted(s.id);
          grading?.succeed();
        } catch (_) {
          _gradingQueue.markFailed(s.id);
          failed++;
          grading?.fail(DiagnosticFailure.gradingFailed);
        } finally {
          final save = item?.start(DiagnosticStage.saveQueueStatus);
          try {
            await _save();
            save?.succeed();
          } catch (_) {
            save?.fail(DiagnosticFailure.storage);
            stopped = true;
            rethrow;
          } finally {
            notifyListeners();
          }
        }
      } finally {
        _gradingQueue.release();
      }
    }

    try {
      final reserve = trace?.start(DiagnosticStage.reserveQueue);
      try {
        await _save();
        reserve?.succeed();
      } catch (_) {
        reserve?.fail(DiagnosticFailure.storage);
        rethrow;
      }
      await Future.wait([
        for (var i = 0; i < targets.length; i++)
          traces[i]?.run(() => gradeOne(i)) ?? gradeOne(i),
      ]);
    } catch (_) {
      batch?.fail(DiagnosticFailure.storage);
      rethrow;
    } finally {
      for (var i = 0; i < targets.length; i++) {
        final id = targets[i].id;
        if (pending.contains(id)) {
          waits[i]?.fail(DiagnosticFailure.interrupted);
          _gradingQueue.markFailed(id);
          // Keep interrupted batch entries visible with a retry action.
          submissions = [
            for (final s in submissions)
              s.id == id
                  ? s.copyWith(error: () => '채점 작업이 중단되었습니다. 다시 채점하세요.')
                  : s,
          ];
        }
      }
      notifyListeners();
    }
    if (failed > 0) {
      batch?.fail(DiagnosticFailure.gradingFailed);
      throw ApiFailure('${targets.length}건 중 $failed건 채점 실패');
    }
    batch?.succeed();
    return targets.length;
  }

  /// Replaces a submission's photos with edited ones (cropped, reordered,
  /// added or removed) in the same attempt folder. A graded submission keeps
  /// its old files because its result still shows them; it needs grading
  /// again to match the new photos.
  Future<void> replaceSubmissionPhotos(
    String submissionId,
    List<Uint8List> pages,
  ) async {
    _requireIdle([submissionId]);
    if (pages.isEmpty) throw const FormatException('답안 사진을 한 장 이상 선택하세요.');
    final s = submissions.firstWhere((s) => s.id == submissionId);
    final paths = await store.savePagesBeside(s.imagePaths, pages);
    await _saveWithNewPages(
      paths,
      () => _update(
        s.id,
        (s) => s.copyWith(imagePaths: paths, error: () => null),
      ),
    );
    await _deleteUnreferenced(s.imagePaths);
  }

  /// Deletes the chosen submissions (graded or not), any grading results with
  /// the same ids, and their unreferenced photos. Returns how many submissions
  /// were deleted.
  Future<int> deleteSubmissions(Iterable<String> ids) => _deleteByIds(
    ids,
    presentIds: [for (final s in submissions) s.id],
    emptyMessage: '삭제할 수 있는 답안이 없습니다.',
  );

  /// Deletes the chosen grading results, any submissions with the same ids,
  /// and their unreferenced photos. Returns how many results were deleted.
  Future<int> deleteResults(Iterable<String> ids) => _deleteByIds(
    ids,
    presentIds: [for (final r in results) r.id],
    emptyMessage: '삭제할 채점 결과가 없습니다.',
  );

  Future<int> _deleteByIds(
    Iterable<String> ids, {
    required Iterable<String> presentIds,
    required String emptyMessage,
  }) async {
    final chosen = ids.toSet();
    _requireIdle(chosen);
    final gone = {
      for (final id in presentIds)
        if (chosen.contains(id)) id,
    };
    if (gone.isEmpty) throw FormatException(emptyMessage);
    await _removeRecords(gone, [
      for (final s in submissions)
        if (gone.contains(s.id)) ...s.imagePaths,
      for (final r in results)
        if (gone.contains(r.id)) ...r.imagePaths,
    ]);
    return gone.length;
  }

  Future<void> _saveWithNewPages(
    List<String> newPaths,
    Future<void> Function() save,
  ) async {
    try {
      await save();
    } catch (_) {
      if (newPaths.isNotEmpty) await _deleteUnreferenced(newPaths);
      rethrow;
    }
  }

  Set<String> _referencedImagePaths() => {
    for (final s in submissions) ...s.imagePaths,
    for (final r in results) ...r.imagePaths,
    for (final k in keys) ...k.imagePaths,
    for (final s in keySheets) ...s.imagePaths,
  };

  Future<void> _deleteUnreferenced(Iterable<String> paths) async {
    final inUse = _referencedImagePaths();
    final orphanPaths = {
      for (final p in paths)
        if (!inUse.contains(p)) p,
    }.toList();
    if (orphanPaths.isNotEmpty) {
      await archive.forget(orphanPaths);
      await store.deletePages(orphanPaths);
    }
  }

  Future<void> _removeRecords(Set<String> ids, List<String> imagePaths) async {
    await _commit(() {
      submissions = [
        for (final s in submissions)
          if (!ids.contains(s.id)) s,
      ];
      results = [
        for (final r in results)
          if (!ids.contains(r.id)) r,
      ];
      if (current != null && ids.contains(current!.id)) {
        current = null;
      }
    });
    if (gradingListExam != null &&
        !submissions.any((s) => s.exam == gradingListExam)) {
      gradingListExam = null;
      gradingListDetail = false;
    }
    await _deleteUnreferenced(imagePaths);
  }

  Future<void> _update(String id, Submission Function(Submission) change) =>
      _replaceSubmissions([
        for (final s in submissions) s.id == id ? change(s) : s,
      ]);

  Future<void> _replaceSubmissions(List<Submission> value) =>
      _commit(() => submissions = value);

  Future<void> saveResult(GradeResult result, {bool select = true}) async {
    await _commit(
      () => results = [result, ...results.where((r) => r.id != result.id)],
    );
    if (select) {
      current = result;
      notifyListeners();
    }
  }
}

/// The saved parts of [AppController] that a [AppController._commit] may
/// change, kept to undo one change without touching any other.
class _State {
  final List<AnswerKey> keys;
  final List<GradeResult> results;
  final List<Submission> submissions;
  final List<KeySheet> keySheets;
  final Map<String, String> examKeys;
  final GradeResult? current;

  _State.of(AppController c)
    : keys = List.of(c.keys),
      results = List.of(c.results),
      submissions = List.of(c.submissions),
      keySheets = List.of(c.keySheets),
      examKeys = Map.of(c.examKeys),
      current = c.current;

  /// Turns every part [after] changed relative to this state back, but only
  /// where [c] still holds the value [after] set; anything changed since
  /// belongs to another operation and is kept.
  void undo(_State after, AppController c) {
    c.keys = restoreById(c.keys, keys, after.keys, (k) => k.id);
    c.results = restoreById(c.results, results, after.results, (r) => r.id);
    c.submissions = restoreById(
      c.submissions,
      submissions,
      after.submissions,
      (s) => s.id,
    );
    c.keySheets = restoreById(
      c.keySheets,
      keySheets,
      after.keySheets,
      (k) => k.id,
    );
    final links = Map.of(c.examKeys);
    for (final exam in {...examKeys.keys, ...after.examKeys.keys}) {
      final was = examKeys[exam], set = after.examKeys[exam];
      if (was == set || links[exam] != set) continue;
      was == null ? links.remove(exam) : links[exam] = was;
    }
    c.examKeys = links;
    if (!identical(current, after.current) &&
        identical(c.current, after.current)) {
      c.current = current;
    }
  }
}

/// Undoes the change from [before] to [after] on [current], entry by entry:
/// an entry the change added is removed, and an entry it replaced or removed
/// is put back, each only while [current] still holds what the change left.
/// Entries the change did not touch, or that changed again since, are kept.
@visibleForTesting
List<T> restoreById<T>(
  List<T> current,
  List<T> before,
  List<T> after,
  String Function(T) idOf,
) {
  final was = {for (final x in before) idOf(x): x};
  final set = {for (final x in after) idOf(x): x};
  final touched = {
    for (final id in {...was.keys, ...set.keys})
      if (!identical(was[id], set[id])) id,
  };
  if (touched.isEmpty) return current;
  final result = <T>[];
  final present = <String>{};
  for (final x in current) {
    final id = idOf(x);
    present.add(id);
    if (!touched.contains(id) || !identical(x, set[id])) {
      result.add(x);
    } else if (was[id] case final old?) {
      result.add(old);
    }
  }
  // Put removed entries back before the entry that followed them.
  for (var i = before.length - 1; i >= 0; i--) {
    final id = idOf(before[i]);
    if (!touched.contains(id) || set.containsKey(id) || present.contains(id)) {
      continue;
    }
    final next = [
      for (final x in before.skip(i + 1))
        if (result.any((y) => idOf(y) == idOf(x))) idOf(x),
    ].firstOrNull;
    final at = next == null
        ? result.length
        : result.indexWhere((y) => idOf(y) == next);
    result.insert(at, before[i]);
    present.add(id);
  }
  return result;
}

/// Turns a known failure into its user-facing message, falling back to
/// [fallback] for unexpected errors.
String userMessage(Object e, String fallback) => switch (e) {
  ApiFailure(:final message) => message,
  FormatException(:final message) => message,
  _ => fallback,
};

/// Edited prompts from saved state; unknown kinds and prompts that are no
/// longer valid fall back to their defaults.
Map<PromptKind, String> _readPrompts(Object? saved) => {
  if (saved is Map)
    for (final kind in PromptKind.values)
      if (saved[kind.name] case final String text
          when validatePrompt(kind, text) == null)
        kind: text,
};
