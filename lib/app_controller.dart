import 'dart:io';

import 'package:flutter/foundation.dart';

import 'data/api_settings.dart';
import 'data/local_store.dart';
import 'data/vlm_provider.dart';
import 'domain/models.dart';
import 'domain/grading_engine.dart';

class AppController extends ChangeNotifier {
  final LocalStore store;
  final ApiSettings settings;
  final VlmProvider provider;
  List<AnswerKey> keys = [];
  String? selectedKeyId;
  List<GradeResult> results = [];
  ApiConfig? config;
  GradeResult? current;

  /// Saved answer photos, newest first, graded later against a linked key.
  List<Submission> submissions = [];

  /// Exam name -> answer key id. An empty id means explicitly unlinked;
  /// an exam without an entry uses the key with the same name.
  Map<String, String> examKeys = {};

  /// Whether the grading tab shows the grading list instead of the save form.
  bool gradingView = false;

  /// Exams whose student rows are hidden in the grading list.
  final collapsedExams = <String>{};
  bool busy = false;
  String phase = '';
  String? error;
  String? startupError;
  AppController(this.store, {ApiSettings? settings, VlmProvider? provider})
    : settings = settings ?? ApiSettings(),
      provider = provider ?? VlmProvider();
  Future<void> initialize() async {
    final state = await store.load();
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
    submissions = rawSubmissions.map(Submission.fromJson).toList();
    examKeys = Map<String, String>.from(state['examKeys'] as Map? ?? {});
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
    try {
      config = await settings.load();
    } catch (_) {
      startupError = 'API 설정을 읽지 못했습니다. 설정 화면에서 다시 입력하세요.';
    }
    notifyListeners();
  }

  Future<void> _save() => store.save({
    'keys': keys.map((k) => k.toJson()).toList(),
    'results': results.map((r) => r.toJson()).toList(),
    'submissions': submissions.map((s) => s.toJson()).toList(),
    'examKeys': examKeys,
  });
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
      error = e is ApiFailure
          ? e.message
          : e is FormatException
          ? e.message
          : '작업을 완료하지 못했습니다. 사진·저장 공간·권한을 확인하세요.';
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
  }) async {
    if (items.isEmpty) throw const FormatException('문항이 없습니다.');
    if (items.any((i) => i.needsReview)) {
      throw const FormatException('확인 필요 문항의 정답(_)을 채우세요.');
    }
    items = [for (final i in items) i.copyWith(review: () => null)];
    final paths = photos.isEmpty
        ? const <String>[]
        : await store.saveKeyPages(name, photos);
    final key = AnswerKey(
      DateTime.now().microsecondsSinceEpoch.toString(),
      name,
      List.of(items),
      imagePaths: paths,
    );
    final previousKeys = keys, previousLinks = examKeys;
    keys = [...keys, key];
    examKeys = {...examKeys, name: key.id};
    try {
      await _save();
    } catch (_) {
      keys = previousKeys;
      examKeys = previousLinks;
      await store.deletePages(paths);
      rethrow;
    }
    notifyListeners();
  }

  Future<String> extractKey(List<Uint8List> images) =>
      provider.readKey(_config, images);

  /// Exam names typed so far, most recently used first, without duplicates.
  List<String> get examNames => {
    for (final s in [
      ...submissions,
    ]..sort((a, b) => b.savedAt.compareTo(a.savedAt)))
      s.exam,
    for (final r in [...results]..sort((a, b) => b.date.compareTo(a.date)))
      r.exam,
    ...examKeys.keys,
  }.where((name) => name.isNotEmpty && name != '이름 없는 문제').toList();

  bool isGraded(Submission s) => results.any((r) => r.id == s.id);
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
    final previous = Map.of(examKeys);
    examKeys = {...examKeys, exam: keyId ?? ''};
    try {
      await _save();
    } catch (_) {
      examKeys = previous;
      rethrow;
    }
    notifyListeners();
  }

  /// Saves one student's page photos locally without calling any API.
  Future<Submission> saveSubmission(
    String exam,
    String student,
    List<Uint8List> pages,
  ) async {
    if (pages.isEmpty) throw const FormatException('답안 사진을 한 장 이상 선택하세요.');
    final saved = await store.saveAttemptPages(exam, student, pages);
    final submission = Submission(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      exam: exam,
      student: student,
      attempt: saved.attempt,
      imagePaths: saved.paths,
      savedAt: DateTime.now(),
    );
    await _replaceSubmissions([submission, ...submissions]);
    return submission;
  }

  /// Sends the saved photos once and stores the result under the
  /// submission id. A failed call keeps the submission with its error.
  Future<void> gradeSubmission(String submissionId) async {
    final c = _config;
    final s = submissions.firstWhere((s) => s.id == submissionId);
    final key = keyFor(s);
    if (key == null) {
      throw const FormatException('답안지를 연결하세요.');
    }
    final String csv;
    try {
      final pages = <Uint8List>[
        for (final path in s.imagePaths)
          await prepareImage(await File(path).readAsBytes()),
      ];
      csv = await provider.readStudent(c, pages, key.gradingReference());
    } catch (e) {
      await _update(
        s.id,
        (s) => s.withError(e is ApiFailure ? e.message : '저장된 사진을 읽지 못했습니다.'),
      );
      rethrow;
    }
    await saveResult(
      GradeResult(
        id: s.id,
        exam: s.exam,
        student: s.student,
        imagePaths: s.imagePaths,
        date: DateTime.now(),
        items: parseGrading(key, csv),
      ),
    );
    await _update(s.id, (s) => s.withError(null));
  }

  List<Submission> get readySubmissions =>
      submissions.where((s) => keyFor(s) != null && !isGraded(s)).toList();

  /// Grades every ungraded submission that has a key, one request each, and
  /// returns how many were graded. Failures stay listed with their error.
  Future<int> gradeAllReady({String? exam}) async {
    _config;
    final ready = readySubmissions
        .where((s) => exam == null || s.exam == exam)
        .toList();
    if (ready.isEmpty) {
      throw const FormatException('채점할 답안이 없습니다.');
    }
    var failed = 0;
    for (var i = 0; i < ready.length; i++) {
      phase = '채점 전송 중 ${i + 1}/${ready.length}';
      notifyListeners();
      try {
        await gradeSubmission(ready[i].id);
      } catch (_) {
        failed++;
      }
    }
    if (failed > 0) {
      throw ApiFailure('${ready.length}건 중 $failed건 전송 실패');
    }
    return ready.length;
  }

  /// Deletes an ungraded submission and its photos.
  Future<void> deleteSubmission(String submissionId) async {
    final s = submissions.firstWhere((s) => s.id == submissionId);
    if (isGraded(s)) {
      throw const FormatException('채점된 답안은 삭제할 수 없습니다.');
    }
    await _replaceSubmissions(submissions.where((x) => x.id != s.id).toList());
    await store.deletePages(s.imagePaths);
  }

  Future<void> _update(String id, Submission Function(Submission) change) =>
      _replaceSubmissions([
        for (final s in submissions) s.id == id ? change(s) : s,
      ]);

  Future<void> _replaceSubmissions(List<Submission> value) async {
    final previous = submissions;
    submissions = value;
    try {
      await _save();
    } catch (_) {
      submissions = previous;
      rethrow;
    }
    notifyListeners();
  }

  Future<void> saveResult(GradeResult result) async {
    final previous = results;
    results = [result, ...results.where((r) => r.id != result.id)];
    try {
      await _save();
    } catch (_) {
      results = previous;
      rethrow;
    }
    current = result;
    notifyListeners();
  }
}
