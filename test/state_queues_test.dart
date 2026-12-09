import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/state_migration.dart';
import 'package:wordmark/data/draft_queue.dart';
import 'package:wordmark/domain/grading_queue.dart';
import 'package:wordmark/domain/grading_status.dart';
import 'package:wordmark/domain/editor_draft.dart';

import 'memory_draft_store.dart';

void main() {
  test(
    'a write superseded by a newer one of its kind does not notify',
    () async {
      final store = GatedDraftStore()..gate = Completer<void>();
      var notifications = 0;
      final queue = DraftQueue(store, () => notifications++);
      queue.update(DraftKind.key, const EditorDraft(name: 'first'));
      await Future<void>.delayed(Duration.zero);
      queue.update(DraftKind.key, const EditorDraft(name: 'latest'));
      store.release();
      await queue.flush();
      expect(store.writes, 2);
      expect(store.saved[DraftKind.key]!.name, 'latest');
      expect(queue.isSaved(DraftKind.key), isTrue);
      expect(notifications, 1);
    },
  );

  test(
    'draft writes finishing after dispose neither throw nor stall',
    () async {
      final dir = Directory.systemTemp.createTempSync('draft-dispose');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = GatedDraftStore()..gate = Completer<void>();
      final c = AppController(LocalStore(dir), draftStore: store);
      c.updateDraft(DraftKind.key, const EditorDraft(name: 'first'));
      await Future<void>.delayed(Duration.zero);
      c.updateDraft(DraftKind.submission, const EditorDraft(name: 'next'));
      c.dispose();
      store.release();
      await c.flushDrafts();
      expect(store.saved[DraftKind.key]!.name, 'first');
      expect(store.saved[DraftKind.submission]!.name, 'next');
      expect(c.draftError, isNull);
    },
  );

  test('draft errors remain until every failed kind is saved', () async {
    final store = FailingDraftStore();
    var notifications = 0;
    final queue = DraftQueue(store, () => notifications++);
    queue.update(DraftKind.key, const EditorDraft(name: 'key'));
    queue.update(DraftKind.submission, const EditorDraft(name: 'student'));
    await queue.flush();
    expect(queue.failed, {DraftKind.key, DraftKind.submission});
    expect(queue.isSaved(DraftKind.key), isFalse);
    // The second failure leaves the shown status unchanged.
    expect(notifications, 1);
    store.fail = false;
    queue.update(DraftKind.key, const EditorDraft(name: 'retry'));
    await queue.flush();
    expect(queue.error, isNotNull);
    queue.update(DraftKind.submission, const EditorDraft(name: 'retry'));
    await queue.flush();
    expect(queue.error, isNull);
    // Each retry changes a saved status, the last also clears the error.
    expect(notifications, 3);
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
  test('queue guards transitions and keeps timestamps only while sending', () {
    var now = DateTime(2026);
    final queue = GradingQueue(concurrency: 1, clock: () => now);
    expect(() => queue.markSending('a'), throwsStateError);
    expect(() => queue.markFailed('a'), throwsStateError);
    queue.enqueue({'a', 'b'});
    expect(() => queue.enqueue({'c', 'a'}), throwsStateError);
    expect(queue.stages.containsKey('c'), isFalse);
    expect(() => queue.markCompleted('a'), throwsStateError);
    queue.markSending('a');
    now = now.add(const Duration(seconds: 2));
    expect(() => queue.markSending('a'), throwsStateError);
    expect(queue.sendingElapsed('a'), const Duration(seconds: 2));
    queue.markCompleted('a');
    expect(queue.sendingElapsed('a'), isNull);
    expect(() => queue.markFailed('a'), throwsStateError);
    queue.enqueue({'a'});
    queue.markFailed('b');
    expect(queue.sendingElapsed('b'), isNull);
    queue.markSending('a');
    expect(queue.sendingElapsed('a'), Duration.zero);
    queue.markFailed('a');
    expect(queue.sendingElapsed('a'), isNull);
    expect(queue.stages.values, everyElement(GradingStatus.failed));
    queue.enqueue({'c'});
    expect(queue.stages, {'c': GradingStatus.waiting});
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
    queue.enqueue({'s'});
    queue.markSending('s');
    now = now.add(const Duration(seconds: 5));
    expect(queue.sendingElapsed('s'), const Duration(seconds: 5));
    expect(queue.sendingElapsed('missing'), isNull);
    queue.release();
  });
}

/// Holds draft writes until [release] is called.
class GatedDraftStore extends MemoryDraftStore {
  Completer<void>? gate;
  var writes = 0;
  @override
  Future<void> save(DraftKind kind, EditorDraft draft) async {
    await gate?.future;
    writes++;
    await super.save(kind, draft);
  }

  void release() {
    gate?.complete();
    gate = null;
  }
}

class FailingDraftStore extends MemoryDraftStore {
  bool fail = true;
  @override
  Future<void> save(DraftKind kind, EditorDraft draft) async {
    if (fail) throw const FormatException('disk');
    await super.save(kind, draft);
  }
}
