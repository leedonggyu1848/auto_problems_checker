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
}
