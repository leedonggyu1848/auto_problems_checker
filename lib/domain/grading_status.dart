import 'package:flutter/foundation.dart' show listEquals;

import 'models.dart';

abstract final class StatusLabel {
  static const notRequested = '채점 전';
  static const unchecked = '확인 전';
  static const checked = '확인 완료';
  static const uncertain = '판독 불확실';
  static const keyReview = '검수 필요';
  static const keyConfirmed = '정답 확인 완료';
}

/// Where a requested submission is in a grading batch.
enum GradingStatus {
  /// Reserved in a running batch, waiting for a free send slot.
  waiting('전송 대기'),
  sending('전송 중'),
  completed('완료'),
  failed('실패');

  final String label;
  const GradingStatus(this.label);

  bool get isActive => this == waiting || this == sending;
}

/// Display status of one submission in the grading list.
enum SubmissionStatus {
  /// Linked to a key, never requested and not graded yet.
  notRequested(StatusLabel.notRequested),

  /// Reserved in a running batch, waiting for a free send slot.
  queued('전송 대기'),
  sending('전송 중'),
  unlinked('미연결'),
  failed('실패'),

  /// Graded, and no teacher has checked the result yet.
  unchecked(StatusLabel.unchecked),

  /// Graded and checked on the result screen.
  checked(StatusLabel.checked);

  final String label;
  const SubmissionStatus(this.label);

  bool get isGrading => this == queued || this == sending;

  /// Sort priority for urgency: lower numbers need teacher attention sooner.
  int get urgency => switch (this) {
    SubmissionStatus.failed => 0,
    SubmissionStatus.unlinked || SubmissionStatus.notRequested => 1,
    SubmissionStatus.queued || SubmissionStatus.sending => 2,
    SubmissionStatus.unchecked => 3,
    SubmissionStatus.checked => 4,
  };
}

/// Display order for status progress bars and legends, most urgent first.
const statusDisplayOrder = [
  SubmissionStatus.failed,
  SubmissionStatus.unlinked,
  SubmissionStatus.notRequested,
  SubmissionStatus.queued,
  SubmissionStatus.sending,
  SubmissionStatus.unchecked,
  SubmissionStatus.checked,
];

/// Status categories available in the grading list.
enum GradingListFilter {
  all,

  /// Linked to a key, never requested and not graded yet.
  notRequested(SubmissionStatus.notRequested),

  /// Reserved in a running batch, waiting for a free send slot.
  queued(SubmissionStatus.queued),
  sending(SubmissionStatus.sending),
  unlinked(SubmissionStatus.unlinked),
  failed(SubmissionStatus.failed),

  /// Graded, and no teacher has checked the result yet.
  unchecked(SubmissionStatus.unchecked),

  /// Graded and checked on the result screen.
  checked(SubmissionStatus.checked);

  final SubmissionStatus? status;
  const GradingListFilter([this.status]);

  String get label => status?.label ?? '전체';
  bool matches(SubmissionStatus value) => status == null || status == value;
}

sealed class SubmissionState {
  const SubmissionState(this.linked);

  final bool linked;
  SubmissionStatus get status;
  GradeResult? get result => null;
  bool get isGrading => status.isGrading;
  bool get canEdit => !isGrading;
  bool get canDelete => !isGrading;
  bool get canGrade => linked && !isGrading;
  bool get readyForGrading => canGrade && result == null;
  bool get canArchivePhotos => false;
}

final class Queued extends SubmissionState {
  const Queued(super.linked, this.result);
  @override
  final GradeResult? result;
  @override
  SubmissionStatus get status => SubmissionStatus.queued;
}

final class Sending extends SubmissionState {
  const Sending(super.linked, this.result, this.elapsed);
  @override
  final GradeResult? result;
  final Duration elapsed;
  @override
  SubmissionStatus get status => SubmissionStatus.sending;
}

final class Failed extends SubmissionState {
  const Failed(super.linked, this.result, this.error);
  @override
  final GradeResult? result;
  final String error;
  @override
  SubmissionStatus get status => SubmissionStatus.failed;
}

final class Graded extends SubmissionState {
  const Graded(super.linked, this.result, this.canArchivePhotos);
  @override
  final GradeResult result;
  @override
  final bool canArchivePhotos;
  @override
  SubmissionStatus get status =>
      result.checked ? SubmissionStatus.checked : SubmissionStatus.unchecked;
}

final class Unlinked extends SubmissionState {
  const Unlinked() : super(false);
  @override
  SubmissionStatus get status => SubmissionStatus.unlinked;
}

final class NotRequested extends SubmissionState {
  const NotRequested() : super(true);
  @override
  SubmissionStatus get status => SubmissionStatus.notRequested;
}

SubmissionState submissionStateOf(
  Submission submission, {
  required bool linked,
  required GradeResult? result,
  required GradingStatus? stage,
  required Duration elapsed,
}) {
  if (stage == GradingStatus.waiting) return Queued(linked, result);
  if (stage == GradingStatus.sending) return Sending(linked, result, elapsed);
  if (submission.error case final error?) return Failed(linked, result, error);
  if (result != null) {
    // A previous result stays viewable after replacing the answer photos.
    return Graded(
      linked,
      result,
      listEquals(submission.imagePaths, result.imagePaths),
    );
  }
  return linked ? const NotRequested() : const Unlinked();
}

/// Returns the submission with the highest urgency among [attempts],
/// preferring the latest attempt on ties.
Submission urgentSubmission(
  List<Submission> attempts,
  SubmissionState Function(Submission) stateOf,
) {
  var best = attempts.last;
  var bestUrgency = stateOf(best).status.urgency;
  for (final s in attempts) {
    final urgency = stateOf(s).status.urgency;
    if (urgency < bestUrgency) {
      best = s;
      bestUrgency = urgency;
    }
  }
  return best;
}

/// Returns the most urgent attempt other than [displayed] that is strictly
/// more urgent than [displayed] and not yet checked, or null if none exists.
Submission? moreUrgentOtherAttempt(
  List<Submission> attempts,
  Submission displayed,
  SubmissionState Function(Submission) stateOf,
) {
  final currentUrgency = stateOf(displayed).status.urgency;
  Submission? best;
  var bestUrgency = currentUrgency;
  for (final s in attempts) {
    if (s.id == displayed.id) continue;
    final status = stateOf(s).status;
    if (status == SubmissionStatus.checked) continue;
    if (status.urgency < bestUrgency) {
      best = s;
      bestUrgency = status.urgency;
    }
  }
  return best;
}

/// Orders [students] by their most urgent attempt's urgency ascending,
/// preserving their original appearance order on ties.
List<MapEntry<String, List<Submission>>> sortStudentsByUrgency(
  Map<String, List<Submission>> students,
  SubmissionState Function(Submission) stateOf,
) {
  final indexed = students.entries.indexed.toList();
  indexed.sort((a, b) {
    final ua = stateOf(urgentSubmission(a.$2.value, stateOf)).status.urgency;
    final ub = stateOf(urgentSubmission(b.$2.value, stateOf)).status.urgency;
    final byUrgency = ua.compareTo(ub);
    return byUrgency != 0 ? byUrgency : a.$1.compareTo(b.$1);
  });
  return [for (final (_, entry) in indexed) entry];
}

/// Groups [allSubmissions] by most recently saved exam and orders each exam's
/// students by their overall urgency across all attempts.
///
/// Both the grading list (regardless of active filters) and
/// `AppController.uncheckedResults` use this canonical ordering so shared
/// results always keep the same relative order.
Map<String, List<MapEntry<String, List<Submission>>>> orderGradingGroups(
  Iterable<Submission> allSubmissions,
  SubmissionState Function(Submission) stateOf,
) {
  final groups = groupSubmissions(allSubmissions);
  final latest = <String, DateTime>{};
  for (final entry in groups.entries) {
    latest[entry.key] = latestExamSave(entry.value.values);
  }
  final exams = groups.keys.toList()
    ..sort((a, b) {
      final byDate = latest[b]!.compareTo(latest[a]!);
      return byDate != 0 ? byDate : a.compareTo(b);
    });
  return {
    for (final exam in exams)
      exam: sortStudentsByUrgency(groups[exam]!, stateOf),
  };
}

DateTime latestExamSave(Iterable<List<Submission>> students) => students
    .expand((attempts) => attempts)
    .map((s) => s.savedAt)
    .reduce((a, b) => a.isAfter(b) ? a : b);
