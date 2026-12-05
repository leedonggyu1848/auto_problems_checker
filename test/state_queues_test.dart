import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/domain/state_migration.dart';
import 'package:wordmark/data/draft_queue.dart';
import 'package:wordmark/domain/grading_queue.dart';
import 'package:wordmark/domain/grading_status.dart';
import 'package:wordmark/domain/editor_draft.dart';

import 'memory_draft_store.dart';

void main() {
  test('draft errors remain until every failed kind is saved', () async {
    final store = FailingDraftStore();
    var notifications = 0;
    final queue = DraftQueue(store, () => notifications++);
    queue.update(DraftKind.key, const EditorDraft(name: 'key'));
    queue.update(DraftKind.submission, const EditorDraft(name: 'student'));
    await queue.flush();
    expect(queue.failed, {DraftKind.key, DraftKind.submission});
    expect(queue.isSaved(DraftKind.key), isFalse);
    expect(notifications, 2);
    store.fail = false;
    queue.update(DraftKind.key, const EditorDraft(name: 'retry'));
    await queue.flush();
    expect(queue.error, isNotNull);
    queue.update(DraftKind.submission, const EditorDraft(name: 'retry'));
    await queue.flush();
    expect(queue.error, isNull);
    // Every finished write notifies so the saved status can refresh.
    expect(notifications, 4);
    expect(queue.isSaved(DraftKind.key), isTrue);
    expect(queue.isSaved(DraftKind.submission), isTrue);
    queue.update(DraftKind.key, const EditorDraft(name: 'pending'));
    expect(queue.isSaved(DraftKind.key), isFalse);
    await queue.flush();
    expect(queue.isSaved(DraftKind.key), isTrue);
  });
  test(
    'legacy pending uses supplied time and replaces the interrupted job',
    () {
      final now = DateTime(2026, 12, 5);
      final state = restoreState({
        'pending': {
          'id': 'pending',
          'student': 'A',
          'imagePaths': ['page.jpg'],
          'key': {
            'id': 'key',
            'name': 'Exam',
            'items': [
              {'index': 1, 'context': 'Answer'},
            ],
          },
        },
      }, now: now);
      expect(state.keys.single.id, 'key');
      expect(state.examKeys, {'Exam': 'key'});
      expect(state.submissions.single.savedAt, now);
      expect(state.submissions.single.imagePaths, ['page.jpg']);
      expect(state.submissions.single.error, isNotNull);
    },
  );
  test('restoration defaults and migrated links do not mutate input', () {
    final input = <String, dynamic>{
      'submissions': [
        {
          'id': 's',
          'exam': 'Exam',
          'student': 'A',
          'attempt': 1,
          'imagePaths': <String>[],
          'savedAt': DateTime(2026).toIso8601String(),
          'keyId': 'old',
        },
      ],
      'gradingIds': ['s'],
    };
    final restored = restoreState(input, now: DateTime(2026));
    expect(restored.examKeys, {'Exam': 'old'});
    expect(restored.submissions.single.error, contains('중단'));
    expect((input['submissions'] as List).single['error'], isNull);
    expect(restored.keys, isEmpty);
  });
  test('draft queue coalesces pending writes and flushes latest', () async {
    final store = MemoryDraftStore();
    final queue = DraftQueue(store, () {});
    queue.update(DraftKind.key, const EditorDraft(name: 'old'));
    queue.update(DraftKind.key, const EditorDraft(name: 'new'));
    await queue.flush();
    expect(store.saved[DraftKind.key]!.name, 'new');
    expect(queue.error, isNull);
  });
  test('grading slots transfer in FIFO order and elapsed uses clock', () async {
    var now = DateTime(2026);
    final queue = GradingQueue(concurrency: 1, clock: () => now);
    await queue.acquire();
    var acquired = false;
    final waiting = queue.acquire().then((_) => acquired = true);
    await Future<void>.value();
    expect(acquired, isFalse);
    queue.release();
    await waiting;
    queue.stages['s'] = GradingStatus.sending;
    queue.sendingSince['s'] = now;
    now = now.add(const Duration(seconds: 5));
    expect(queue.sendingElapsed('s'), const Duration(seconds: 5));
    expect(queue.sendingElapsed('missing'), isNull);
    queue.release();
  });
}

class FailingDraftStore extends MemoryDraftStore {
  bool fail = true;
  @override
  Future<void> save(DraftKind kind, EditorDraft draft) async {
    if (fail) throw const FormatException('disk');
    await super.save(kind, draft);
  }
}
