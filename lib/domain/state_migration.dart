import 'dart:math';

import 'models.dart';

/// Restores legacy records without storage or clock side effects.
RestoredState restoreState(
  Map<String, dynamic> state, {
  required DateTime now,
}) {
  var keys = (state['keys'] as List? ?? [])
      .map((j) => AnswerKey.fromJson(Map<String, dynamic>.from(j as Map)))
      .toList();
  var results = (state['results'] as List? ?? [])
      .map((j) => GradeResult.fromJson(Map<String, dynamic>.from(j as Map)))
      .toList();
  final rawSubmissions = [
    for (final j in state['submissions'] as List? ?? [])
      Map<String, dynamic>.from(j as Map),
  ];
  final interrupted = (state['gradingIds'] as List? ?? []).toSet();
  var submissions = rawSubmissions
      .map(Submission.fromJson)
      .map(
        (s) => interrupted.contains(s.id)
            ? s.copyWith(error: () => '앱이 종료되어 채점이 중단되었습니다. 다시 채점하세요.')
            : s,
      )
      .toList();
  var examKeys = Map<String, String>.from(state['examKeys'] as Map? ?? {});
  var keySheets = [
    for (final j in state['keySheets'] as List? ?? [])
      KeySheet.fromJson(Map<String, dynamic>.from(j as Map)),
  ];
  var usage = {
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
        savedAt: now,
        error: '이전 버전에서 완료하지 못한 채점입니다.',
      ),
      ...submissions.where((s) => s.id != job['id']),
    ];
  }
  submissions = withOrphanResults(submissions, results);

  return RestoredState(keys, results, submissions, examKeys, keySheets, usage);
}

class RestoredState {
  final List<AnswerKey> keys;
  final List<GradeResult> results;
  final List<Submission> submissions;
  final Map<String, String> examKeys;
  final List<KeySheet> keySheets;
  final Map<String, DailyUsage> usage;
  RestoredState(
    this.keys,
    this.results,
    this.submissions,
    this.examKeys,
    this.keySheets,
    this.usage,
  );
}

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
