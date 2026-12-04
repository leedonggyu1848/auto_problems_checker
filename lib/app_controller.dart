import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'data/api_settings.dart';
import 'data/draft_store.dart';
import 'domain/editor_draft.dart';
import 'domain/grading_status.dart';
import 'data/local_store.dart';
import 'data/vlm_provider.dart';
import 'domain/answer_key_draft.dart';
import 'domain/models.dart';
import 'domain/grading_engine.dart';

/// One exam point on a student's first-attempt score trend.
typedef TrendPoint = ({GradeResult result, DateTime date});

class AppController extends ChangeNotifier {
  final LocalStore store;
  final DraftStore draftStore;
  final drafts = <String, EditorDraft>{};
  final _pendingDrafts = <String, EditorDraft>{};
  Future<void>? _draftSaving;
  String? draftError;
  final _failedDrafts = <String>{};

  void updateDraft(String kind, EditorDraft draft) {
    drafts[kind] = draft;
    _pendingDrafts[kind] = draft;
    _draftSaving ??= _drainDrafts();
  }

  Future<void> _drainDrafts() async {
    // Start after updateDraft has assigned _draftSaving, even for in-memory stores.
    await Future<void>.value();
    try {
      while (_pendingDrafts.isNotEmpty) {
        final kind = _pendingDrafts.keys.first;
        final draft = _pendingDrafts.remove(kind)!;
        try {
          await draftStore.save(kind, draft);
          _failedDrafts.remove(kind);
          if (_failedDrafts.isEmpty && draftError != null) {
            draftError = null;
            notifyListeners();
          }
        } catch (_) {
          _failedDrafts.add(kind);
          draftError = '임시 저장에 실패했습니다. 앱을 닫기 전에 사진과 입력 내용을 저장하세요.';
          notifyListeners();
        }
      }
    } finally {
      _draftSaving = null;
    }
  }

  Future<void> flushDrafts() async {
    while (_draftSaving != null) {
      await _draftSaving;
    }
  }

  final ApiSettings settings;
  final VlmProvider provider;
  List<AnswerKey> keys = [];
  String? selectedKeyId;
  List<GradeResult> results = [];
  ApiConfig? config;
  GradeResult? current;

  /// Saved answer photos, newest first, graded later against a linked key.
  List<Submission> submissions = [];

  /// Answer-key photos saved for extraction, newest first.
  List<KeySheet> keySheets = [];

  /// Tokens used per local day (`yyyy-MM-dd`), across all requests.
  Map<String, DailyUsage> usage = {};

  /// Exam name -> answer key id. An empty id means explicitly unlinked;
  /// an exam without an entry uses the key with the same name.
  Map<String, String> examKeys = {};

  /// Whether the grading tab shows the grading list instead of the save form.
  /// Changes are announced so the app shell can record them for back
  /// navigation.
  bool get gradingView => _gradingView;
  set gradingView(bool value) {
    if (_gradingView == value) return;
    _gradingView = value;
    notifyListeners();
  }

  bool _gradingView = false;

  /// Exams whose student rows are hidden in the grading list.
  final collapsedExams = <String>{};
  final collapsedStudents = <(String, String)>{};
  final _gradingStages = <String, GradingStatus>{};

  /// Most grading requests sent at once, across all batches. One slow or
  /// stuck request then holds only its own slot.
  static const gradingConcurrency = 2;
  int _activeSends = 0;
  final _slotWaiters = Queue<Completer<void>>();

  /// When each item currently sending entered [GradingStatus.sending].
  final _sendingSince = <String, DateTime>{};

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
    final since = _sendingSince[id];
    return since == null ? null : clock().difference(since);
  }

  Set<String> get _gradingIds => {
    for (final entry in _gradingStages.entries)
      if (entry.value == GradingStatus.waiting ||
          entry.value == GradingStatus.sending)
        entry.key,
  };
  bool isGrading(String id) =>
      _gradingStages[id] == GradingStatus.waiting ||
      _gradingStages[id] == GradingStatus.sending;
  GradingStatus gradingStatus(String id) {
    if (_gradingStages[id] case final stage?) return stage;
    if (submissions.any((s) => s.id == id && s.error != null)) {
      return GradingStatus.failed;
    }
    if (results.any((r) => r.id == id)) return GradingStatus.completed;
    return GradingStatus.waiting;
  }

  int get gradingTotal => _gradingStages.length;
  int gradingCount(GradingStatus status) =>
      _gradingStages.values.where((s) => s == status).length;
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
    if (ids.any(isGrading)) {
      throw const FormatException('채점 중인 답안은 완료 후 변경하거나 삭제하세요.');
    }
  }

  bool busy = false;
  String phase = '';
  String? error;
  String? startupError;
  AppController(
    this.store, {
    ApiSettings? settings,
    VlmProvider? provider,
    DraftStore? draftStore,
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
    Future<void> restore(Map<String, dynamic> state) async {
      for (final kind in ['key', 'submission']) {
        try {
          final draft = await draftStore.load(kind);
          if (draft != null) drafts[kind] = draft;
        } catch (_) {
          _failedDrafts.add(kind);
          draftError = '임시 작업을 복원하지 못했습니다. 저장 공간과 사진 파일을 확인하세요.';
        }
      }
      keys = (state['keys'] as List? ?? [])
          .map((j) => AnswerKey.fromJson(Map<String, dynamic>.from(j as Map)))
          .toList();
      results = (state['results'] as List? ?? [])
          .map((j) => GradeResult.fromJson(Map<String, dynamic>.from(j as Map)))
          .toList();
      final rawSubmissions = [
        for (final j in state['submissions'] as List? ?? [])
          Map<String, dynamic>.from(j as Map),
      ];
      final interrupted = (state['gradingIds'] as List? ?? []).toSet();
      submissions = rawSubmissions
          .map(Submission.fromJson)
          .map(
            (s) => interrupted.contains(s.id)
                ? s.withError('앱이 종료되어 채점이 중단되었습니다. 다시 채점하세요.')
                : s,
          )
          .toList();
      examKeys = Map<String, String>.from(state['examKeys'] as Map? ?? {});
      keySheets = [
        for (final j in state['keySheets'] as List? ?? [])
          KeySheet.fromJson(Map<String, dynamic>.from(j as Map)),
      ];
      usage = {
        for (final e in (state['usage'] as Map? ?? {}).entries)
          e.key as String: DailyUsage.fromJson(
            Map<String, dynamic>.from(e.value as Map),
          ),
      };
      // Earlier versions linked keys per submission; keep the newest per exam.
      for (final j in rawSubmissions) {
        final keyId = j['keyId'];
        if (keyId is String) {
          examKeys.putIfAbsent(j['exam'] as String, () => keyId);
        }
      }
      final legacy = state['pending'];
      if (legacy is Map) {
        final job = Map<String, dynamic>.from(legacy);
        final key = AnswerKey.fromJson(
          Map<String, dynamic>.from(job['key'] as Map),
        );
        if (!keys.any((k) => k.id == key.id)) keys = [...keys, key];
        examKeys.putIfAbsent(key.name, () => key.id);
        submissions = [
          Submission(
            id: job['id'] as String,
            exam: key.name,
            student: job['student'] as String,
            attempt: 1,
            imagePaths: readImagePaths(job),
            savedAt: DateTime.now(),
            error: '이전 버전에서 완료하지 못한 채점입니다.',
          ),
          ...submissions.where((s) => s.id != job['id']),
        ];
      }
      submissions = withOrphanResults(submissions, results);
      try {
        config = await settings.load();
      } catch (_) {
        startupError = 'API 설정을 읽지 못했습니다. 설정 화면에서 다시 입력하세요.';
      }
    }

    try {
      await restore(await store.load());
    } catch (_) {
      if (store.recoveredFromBackup) rethrow;
      await restore(await store.loadBackup());
    }
    await store.acceptRecovery();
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
    } catch (_) {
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

  Future<T?> run<T>(String label, Future<T> Function() action) async {
    if (busy) return null;
    busy = true;
    phase = label;
    error = null;
    notifyListeners();
    try {
      return await action();
    } catch (e) {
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
    await provider.validate(c);
    await settings.save(c);
    config = c;
  }

  /// Saves an answer key named after its exam, with its photos if any, and
  /// links that exam to it, creating the exam name when it is new.
  Future<void> addKey(
    String name,
    List<KeyItem> items, {
    List<Uint8List> photos = const [],
    List<String> imagePaths = const [],
  }) async {
    if (items.isEmpty) throw const FormatException('문항이 없습니다.');
    if (items.any((i) => i.needsReview)) {
      throw const FormatException('확인 필요 문항의 정답(_)을 채우세요.');
    }
    items = [for (final i in items) i.copyWith(review: () => null)];
    final paths = photos.isEmpty
        ? imagePaths
        : await store.saveKeyPages(name, photos);
    final key = AnswerKey(newId(), name, List.of(items), imagePaths: paths);
    try {
      await _commit(() {
        keys = [...keys, key];
        examKeys = {...examKeys, name: key.id};
      });
    } catch (_) {
      if (photos.isNotEmpty) await store.deletePages(paths);
      rethrow;
    }
  }

  Future<void> updateKeyItems(String id, List<KeyItem> items) async {
    if (items.isEmpty || items.any((i) => i.needsReview)) {
      throw const FormatException('문항 내용을 모두 확인한 뒤 저장하세요.');
    }
    final key = keys.firstWhere((k) => k.id == id);
    await _commit(
      () => keys = [
        for (final k in keys)
          if (k.id == id)
            AnswerKey(
              key.id,
              key.name,
              List.of(items),
              imagePaths: key.imagePaths,
            )
          else
            k,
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
      if (selectedKeyId == id) selectedKeyId = null;
    });
    final inUse = _referencedImagePaths();
    final orphanPaths = {
      for (final p in key.imagePaths)
        if (!inUse.contains(p)) p,
    }.toList();
    if (orphanPaths.isNotEmpty) {
      await store.deletePages(orphanPaths);
    }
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
    try {
      await _replaceSheets([sheet, ...keySheets]);
    } catch (_) {
      await store.deletePages(paths);
      rethrow;
    }
    return sheet;
  }

  /// Sends a saved sheet's photos once and keeps the extracted reference
  /// on it for review; a failure stays on the sheet with its reason.
  Future<void> extractSheet(String id) async {
    final c = _config;
    final sheet = keySheets.firstWhere((k) => k.id == id);
    final List<KeyItem> items;
    try {
      final photos = [
        for (final path in sheet.imagePaths) await File(path).readAsBytes(),
      ];
      items = parseKeyReference(await provider.readKey(c, photos)).items;
    } catch (e) {
      await _updateSheet(
        id,
        (k) => k.copyWith(error: () => userMessage(e, '저장된 사진을 읽지 못했습니다.')),
      );
      rethrow;
    }
    await _updateSheet(
      id,
      (k) => k.copyWith(items: () => items, error: () => null),
    );
  }

  List<KeySheet> get sheetsToExtract =>
      keySheets.where((k) => k.items == null).toList();

  /// Extracts every sheet without a reference, one request each, and
  /// returns how many succeeded. Failures stay listed with their reason.
  Future<int> extractAllSheets() async {
    _config;
    final waiting = sheetsToExtract;
    if (waiting.isEmpty) throw const FormatException('추출할 답안지가 없습니다.');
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
    await addKey(sheet.exam, items, imagePaths: sheet.imagePaths);
    await _replaceSheets(keySheets.where((k) => k.id != id).toList());
  }

  /// Replaces a sheet's photos with edited ones (cropped, reordered,
  /// added or removed). The old extraction no longer matches the photos, so
  /// the sheet goes back to waiting for extraction.
  Future<void> replaceSheetPhotos(String id, List<Uint8List> photos) async {
    if (photos.isEmpty) throw const FormatException('정답지 사진을 추가하세요.');
    final sheet = keySheets.firstWhere((k) => k.id == id);
    final paths = await store.saveKeyPages(sheet.exam, photos);
    try {
      await _replaceSheets([
        for (final k in keySheets)
          k.id == id
              ? KeySheet(
                  id: k.id,
                  exam: k.exam,
                  imagePaths: paths,
                  savedAt: k.savedAt,
                )
              : k,
      ]);
    } catch (_) {
      await store.deletePages(paths);
      rethrow;
    }
    await store.deletePages(sheet.imagePaths);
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

  /// Results nobody has checked, in grading-list order: exams and students
  /// in the order they first appear, each student's attempts oldest first.
  List<GradeResult> get uncheckedResults {
    final byId = {
      for (final r in results)
        if (!r.checked) r.id: r,
    };
    final groups = <String, Map<String, List<Submission>>>{};
    for (final s in submissions) {
      if (!byId.containsKey(s.id)) continue;
      ((groups[s.exam] ??= {})[s.student] ??= []).add(s);
    }
    return [
      for (final students in groups.values)
        for (final attempts in students.values)
          for (final s
              in attempts..sort((a, b) => a.attempt.compareTo(b.attempt)))
            byId[s.id]!,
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

  /// One first-attempt result per exam for [student], ordered oldest first
  /// by [resultDate]. Results without a submission or from later attempts
  /// are excluded.
  List<TrendPoint> firstAttemptTrend(String student) {
    String norm(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    final target = norm(student);
    if (target.isEmpty) return const [];
    final candidates =
        <TrendPoint>[
          for (final r in results)
            if (norm(r.student) == target && attemptOf(r) == 1)
              (result: r, date: resultDate(r)),
        ]..sort((a, b) {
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
        if (seenExams.add(point.result.exam.trim())) point,
    ];
  }

  /// Marks a result checked or unchecked, keeping [current] in step.
  Future<void> setChecked(String resultId, bool value) async {
    await _commit(() {
      results = [
        for (final r in results) r.id == resultId ? r.withChecked(value) : r,
      ];
      if (current?.id == resultId) current = current!.withChecked(value);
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
    await _replaceSubmissions([submission, ...submissions]);
    return submission;
  }

  /// Sends the saved photos once and stores the result under the
  /// submission id. A failed call keeps the submission with its error.
  Future<void> gradeSubmission(String submissionId) async {
    await gradeSubmissions([submissionId]);
  }

  Future<void> _gradeSubmission(
    Submission s,
    AnswerKey key,
    ApiConfig config,
    bool selectResult,
  ) async {
    try {
      final pages = <Uint8List>[
        for (final path in s.imagePaths)
          await prepareImage(await File(path).readAsBytes()),
      ];
      final csv = await provider.readStudent(
        config,
        pages,
        key.gradingReference(),
      );
      await saveResult(
        GradeResult(
          id: s.id,
          exam: s.exam,
          student: s.student,
          imagePaths: s.imagePaths,
          date: DateTime.now(),
          items: parseGrading(key, csv),
        ),
        select: selectResult,
      );
      await _update(s.id, (s) => s.withError(null));
    } catch (e) {
      await _update(
        s.id,
        (s) => s.withError(userMessage(e, '채점을 완료하지 못했습니다. 사진과 저장 공간을 확인하세요.')),
      );
      rethrow;
    }
  }

  List<Submission> get readySubmissions => submissions
      .where((s) => keyFor(s) != null && !isGraded(s) && !isGrading(s.id))
      .toList();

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
    final config = _config;
    final unique = ids.toSet();
    if (unique.isEmpty) throw const FormatException('채점할 답안이 없습니다.');
    _requireIdle(unique);
    final targets = [
      for (final id in unique) submissions.firstWhere((s) => s.id == id),
    ];
    if (targets.any((s) => keyFor(s) == null)) {
      throw const FormatException('답안지가 연결되지 않은 답안이 있습니다. 답안지를 연결하세요.');
    }
    final keys = [for (final s in targets) keyFor(s)!];
    if (_gradingIds.isEmpty) _gradingStages.clear();
    for (final id in unique) {
      _gradingStages[id] = GradingStatus.waiting;
    }
    notifyListeners();
    var failed = 0;
    // Set once a save fails: items not sent yet stay queued and are marked
    // interrupted below instead of being sent.
    var stopped = false;
    Future<void> gradeOne(int i) async {
      final s = targets[i];
      await _acquireSendSlot();
      try {
        if (stopped) return;
        _gradingStages[s.id] = GradingStatus.sending;
        _sendingSince[s.id] = clock();
        notifyListeners();
        try {
          await _gradeSubmission(s, keys[i], config, selectResult);
          _gradingStages[s.id] = GradingStatus.completed;
        } catch (_) {
          _gradingStages[s.id] = GradingStatus.failed;
          failed++;
        } finally {
          _sendingSince.remove(s.id);
          try {
            await _save();
          } catch (_) {
            stopped = true;
            rethrow;
          } finally {
            notifyListeners();
          }
        }
      } finally {
        _releaseSendSlot();
      }
    }

    try {
      await _save();
      await Future.wait([for (var i = 0; i < targets.length; i++) gradeOne(i)]);
    } finally {
      for (final id in unique) {
        if (isGrading(id)) {
          _gradingStages[id] = GradingStatus.failed;
          _sendingSince.remove(id);
          // Keep interrupted batch entries visible with a retry action.
          submissions = [
            for (final s in submissions)
              s.id == id ? s.withError('채점 작업이 중단되었습니다. 다시 채점하세요.') : s,
          ];
        }
      }
      notifyListeners();
    }
    if (failed > 0) throw ApiFailure('${targets.length}건 중 $failed건 채점 실패');
    return targets.length;
  }

  /// Waits for one of the [gradingConcurrency] send slots, first come first
  /// served across batches.
  Future<void> _acquireSendSlot() async {
    if (_activeSends < gradingConcurrency) {
      _activeSends++;
      return;
    }
    final turn = Completer<void>();
    _slotWaiters.add(turn);
    await turn.future;
  }

  /// Hands the slot to the next waiting item, or frees it.
  void _releaseSendSlot() {
    if (_slotWaiters.isNotEmpty) {
      _slotWaiters.removeFirst().complete();
    } else {
      _activeSends--;
    }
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
    try {
      await _update(
        s.id,
        (s) => Submission(
          id: s.id,
          exam: s.exam,
          student: s.student,
          attempt: s.attempt,
          imagePaths: paths,
          savedAt: s.savedAt,
        ),
      );
    } catch (_) {
      await store.deletePages(paths);
      rethrow;
    }
    final referenced = _referencedImagePaths();
    await store.deletePages(
      s.imagePaths.where((path) => !referenced.contains(path)).toList(),
    );
  }

  /// Deletes the chosen submissions (graded or not), any grading results with
  /// the same ids, and their unreferenced photos. Returns how many submissions
  /// were deleted.
  Future<int> deleteSubmissions(Iterable<String> ids) async {
    final chosen = ids.toSet();
    _requireIdle(chosen);
    final doomed = [
      for (final s in submissions)
        if (chosen.contains(s.id)) s,
    ];
    if (doomed.isEmpty) throw const FormatException('삭제할 수 있는 답안이 없습니다.');
    final gone = {for (final s in doomed) s.id};
    final doomedResults = [
      for (final r in results)
        if (gone.contains(r.id)) r,
    ];
    await _removeRecords(gone, [
      for (final s in doomed) ...s.imagePaths,
      for (final r in doomedResults) ...r.imagePaths,
    ]);
    return doomed.length;
  }

  /// Deletes a submission (graded or not), its grading result if any, and
  /// their unreferenced photos.
  Future<void> deleteSubmission(String submissionId) async {
    final s = submissions.firstWhere((s) => s.id == submissionId);
    await deleteSubmissions([s.id]);
  }

  /// Deletes the chosen grading results, any submissions with the same ids,
  /// and their unreferenced photos. Returns how many results were deleted.
  Future<int> deleteResults(Iterable<String> ids) async {
    final chosen = ids.toSet();
    _requireIdle(chosen);
    final doomed = [
      for (final r in results)
        if (chosen.contains(r.id)) r,
    ];
    if (doomed.isEmpty) throw const FormatException('삭제할 채점 결과가 없습니다.');
    final gone = {for (final r in doomed) r.id};
    final doomedSubmissions = [
      for (final s in submissions)
        if (gone.contains(s.id)) s,
    ];
    await _removeRecords(gone, [
      for (final r in doomed) ...r.imagePaths,
      for (final s in doomedSubmissions) ...s.imagePaths,
    ]);
    return doomed.length;
  }

  /// Deletes a grading result, any submission with the same id, and their
  /// unreferenced photos.
  Future<void> deleteResult(String resultId) async {
    final r = results.firstWhere((r) => r.id == resultId);
    await deleteResults([r.id]);
  }

  Set<String> _referencedImagePaths() => {
    for (final s in submissions) ...s.imagePaths,
    for (final r in results) ...r.imagePaths,
    for (final k in keys) ...k.imagePaths,
    for (final s in keySheets) ...s.imagePaths,
  };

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
    final inUse = _referencedImagePaths();
    final orphanPaths = {
      for (final p in imagePaths)
        if (!inUse.contains(p)) p,
    }.toList();
    if (orphanPaths.isNotEmpty) {
      await store.deletePages(orphanPaths);
    }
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
  final String? selectedKeyId;

  _State.of(AppController c)
    : keys = List.of(c.keys),
      results = List.of(c.results),
      submissions = List.of(c.submissions),
      keySheets = List.of(c.keySheets),
      examKeys = Map.of(c.examKeys),
      current = c.current,
      selectedKeyId = c.selectedKeyId;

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
    if (selectedKeyId != after.selectedKeyId &&
        c.selectedKeyId == after.selectedKeyId) {
      c.selectedKeyId = selectedKeyId;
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

/// [submissions] plus one for every result that has none, so results kept
/// from versions without submissions still show in the grading list, the
/// only place results are opened. Each gets the next attempt numbers for
/// its exam and student, oldest first.
List<Submission> withOrphanResults(
  List<Submission> submissions,
  List<GradeResult> results,
) {
  final ids = {for (final s in submissions) s.id};
  final orphans = [
    for (final r in results)
      if (!ids.contains(r.id)) r,
  ]..sort((a, b) => a.date.compareTo(b.date));
  if (orphans.isEmpty) return submissions;
  final last = <(String, String), int>{};
  for (final s in submissions) {
    final id = (s.exam, s.student);
    last[id] = max(last[id] ?? 0, s.attempt);
  }
  return [
    ...submissions,
    for (final r in orphans)
      Submission(
        id: r.id,
        exam: r.exam,
        student: r.student,
        attempt: last[(r.exam, r.student)] =
            (last[(r.exam, r.student)] ?? 0) + 1,
        imagePaths: r.imagePaths,
        savedAt: r.date,
      ),
  ];
}
