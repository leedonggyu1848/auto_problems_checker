import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/domain/grading_status.dart';
import 'package:wordmark/domain/models.dart';

void main() {
  final submission = Submission(
    id: 's',
    exam: 'Exam',
    student: 'Student',
    attempt: 1,
    imagePaths: ['a', 'b'],
    savedAt: DateTime(2026),
  );
  final result = GradeResult(
    id: submission.id,
    exam: submission.exam,
    student: submission.student,
    imagePaths: [...submission.imagePaths],
    date: submission.savedAt,
    items: [],
    checked: true,
  );
  const elapsed = Duration(seconds: 12);
  SubmissionState state(Submission s, {GradingStatus? stage}) =>
      submissionStateOf(
        s,
        linked: true,
        result: result,
        stage: stage,
        elapsed: elapsed,
      );

  test(
    'regrading and failure take priority while retaining the old result',
    () {
      final failed = submission.copyWith(error: () => 'retry');
      final queued = state(failed, stage: GradingStatus.waiting);
      final sending = state(failed, stage: GradingStatus.sending);
      expect(queued, isA<Queued>());
      expect(
        sending,
        isA<Sending>().having((s) => s.elapsed, 'elapsed', elapsed),
      );
      for (final active in [queued, sending]) {
        expect(active.result, same(result));
        expect(active.isGrading, isTrue);
        expect(active.canEdit, isFalse);
        expect(active.canDelete, isFalse);
        expect(active.canGrade, isFalse);
        expect(active.canArchivePhotos, isFalse);
      }
      final after = state(failed, stage: GradingStatus.failed);
      expect(after, isA<Failed>().having((s) => s.error, 'error', 'retry'));
      expect(after.result, same(result));
      expect(after.canGrade, isTrue);
      expect(after.canArchivePhotos, isFalse);
    },
  );

  test(
    'replaced or reordered photos retain their result but cannot be archived',
    () {
      expect(state(submission).canArchivePhotos, isTrue);
      for (final paths in [
        ['a', 'new'],
        ['b', 'a'],
      ]) {
        final edited = state(submission.copyWith(imagePaths: paths));
        expect(edited.status, SubmissionStatus.checked);
        expect(edited.result, same(result));
        expect(edited.canGrade, isTrue);
        expect(edited.canArchivePhotos, isFalse);
      }
    },
  );

  test('urgency ranks failed, unlinked/notRequested, queued/sending, unchecked, checked and sorts stably', () {
    expect(
      SubmissionStatus.failed.urgency,
      lessThan(SubmissionStatus.unlinked.urgency),
    );
    expect(
      SubmissionStatus.unlinked.urgency,
      SubmissionStatus.notRequested.urgency,
    );
    expect(
      SubmissionStatus.notRequested.urgency,
      lessThan(SubmissionStatus.queued.urgency),
    );
    expect(SubmissionStatus.queued.urgency, SubmissionStatus.sending.urgency);
    expect(
      SubmissionStatus.sending.urgency,
      lessThan(SubmissionStatus.unchecked.urgency),
    );
    expect(
      SubmissionStatus.unchecked.urgency,
      lessThan(SubmissionStatus.checked.urgency),
    );

    Submission att(String id, String student, int attempt) => Submission(
      id: id,
      exam: 'Day 1',
      student: student,
      attempt: attempt,
      imagePaths: const [],
      savedAt: DateTime(2026, 12, attempt),
    );
    GradeResult res(Submission s, {required bool checked}) => GradeResult(
      id: s.id,
      exam: s.exam,
      student: s.student,
      imagePaths: const [],
      date: s.savedAt,
      items: const [],
      checked: checked,
    );

    final a1 = att('a1', '김민준', 1);
    final a2 = att('a2', '김민준', 2);
    final a3 = att('a3', '김민준', 3);
    final a4 = att('a4', '김민준', 4);
    final b1 = att('b1', '이서연', 1);
    final c1 = att('c1', '박지훈', 1);
    final d1 = att('d1', '최유나', 1);

    final states = <String, SubmissionState>{
      a1.id: Graded(true, res(a1, checked: true), true),
      a2.id: const NotRequested(),
      a3.id: Graded(true, res(a3, checked: true), true),
      a4.id: Graded(true, res(a4, checked: false), true),
      b1.id: Graded(true, res(b1, checked: true), true),
      c1.id: const Failed(true, null, '전송 실패'),
      d1.id: const NotRequested(),
    };
    SubmissionState stateOf(Submission s) => states[s.id]!;

    // Student urgent attempt picks notRequested over unchecked/checked.
    expect(urgentSubmission([a1, a2, a3, a4], stateOf), same(a2));

    // While viewing 4th attempt (unchecked), 2nd attempt (notRequested) is more urgent.
    expect(moreUrgentOtherAttempt([a1, a2, a3, a4], a4, stateOf), same(a2));
    // While viewing 2nd attempt (notRequested), no other attempt is more urgent.
    expect(moreUrgentOtherAttempt([a1, a2, a3, a4], a2, stateOf), isNull);

    // Urgency sort puts failed first, then notRequested in original order, then checked.
    final ordered = sortStudentsByUrgency({
      '이서연': [b1],
      '김민준': [a1, a2, a3, a4],
      '최유나': [d1],
      '박지훈': [c1],
    }, stateOf);
    expect([for (final e in ordered) e.key], ['박지훈', '김민준', '최유나', '이서연']);
  });
}
