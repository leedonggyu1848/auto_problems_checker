import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/domain/models.dart';

/// Writes to disk, but the next save after [holdNext] waits until the test
/// lets it through or fails it.
class GatedStore extends LocalStore {
  GatedStore(super.root);
  Completer<void>? _gate;
  final _held = Completer<void>();
  int saveCalls = 0;

  /// Holds the next save; completes [held] once that save has started.
  Completer<void> holdNext() => _gate = Completer<void>();
  Future<void> get held => _held.future;

  @override
  Future<void> save(Map<String, dynamic> state) async {
    saveCalls++;
    final gate = _gate;
    _gate = null;
    if (gate != null) {
      _held.complete();
      await gate.future;
    }
    await super.save(state);
  }
}

/// Answers grading requests right away, holding the store's next save first
/// when [holdSave] is set, so the result save is the one held.
class HoldingGrader extends VlmProvider {
  GatedStore? store;
  Completer<void>? gate;
  @override
  Future<String> readStudent(
    ApiConfig config,
    List<Uint8List> pages,
    Map<String, dynamic> reference,
  ) async {
    gate = store?.holdNext();
    return '{"ok":[1],"wrong":[]}';
  }
}

final photo = Uint8List.fromList(
  img.encodeJpg(img.Image(width: 10, height: 10)),
);

const failure = FileSystemException('disk full');

Future<(AppController, GatedStore, Directory)> setUpController([
  VlmProvider? provider,
]) async {
  final root = await Directory.systemTemp.createTemp('rollback');
  addTearDown(() => root.delete(recursive: true));
  final store = GatedStore(root);
  final c = AppController(store, provider: provider)
    ..config = const ApiConfig(Vendor.openai, 'vision', 'test');
  await c.addKey('Exam', keyItems({1: 'apple'}));
  return (c, store, root);
}

Future<AppController> reload(Directory root) async {
  final c = AppController(LocalStore(root));
  await c.initialize();
  return c;
}

GradeResult result(String id) => GradeResult(
  id: id,
  exam: 'Exam',
  student: id,
  imagePaths: const [],
  date: DateTime(2026),
  items: const [
    GradeItem(
      index: 1,
      expected: 'apple',
      read: 'apple',
      automaticCorrect: true,
    ),
  ],
);

// The held write blocks persistence and listener notifications. Wait for the
// concurrent submission to appear in memory before triggering the rollback.
Future<void> waitForSubmission(AppController controller, String student) async {
  const timeout = Duration(seconds: 5);
  final elapsed = Stopwatch()..start();
  while (!controller.submissions.any((s) => s.student == student)) {
    if (elapsed.elapsed >= timeout) {
      fail('Submission "$student" did not appear within $timeout.');
    }
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('a failed submission save removes the new record and photos', () async {
    final (c, store, root) = await setUpController();
    final existing = await c.saveSubmission('Exam', 'Student', [photo]);
    final gate = store.holdNext();
    final saving = expectLater(
      c.saveSubmission('Exam', 'Student', [photo, photo]),
      throwsA(same(failure)),
    );
    await store.held;
    final pending = c.submissions.first;
    gate.completeError(failure);
    await saving;

    expect(c.submissions.map((s) => s.id), [existing.id]);
    expect((await reload(root)).submissions.map((s) => s.id), [existing.id]);
    expect(pending.imagePaths, hasLength(2));
    for (final path in pending.imagePaths) {
      expect(await File(path).exists(), isFalse, reason: path);
    }
    expect(await File(existing.imagePaths.single).readAsBytes(), photo);
  });

  test('a failed grading save keeps a submission saved meanwhile', () async {
    final provider = HoldingGrader();
    final (c, store, root) = await setUpController(provider);
    provider.store = store;
    final graded = await c.saveSubmission('Exam', 'Graded', [photo]);
    final grading = expectLater(
      c.gradeSubmissions([graded.id], selectResult: false),
      throwsA(isA<ApiFailure>()),
    );
    // The result save is held; the user saves another answer meanwhile.
    await store.held;
    expect(c.results.map((r) => r.id), [graded.id]);
    final added = c.saveSubmission('Exam', 'Added', [photo]);
    try {
      await waitForSubmission(c, 'Added');
    } catch (_) {
      addTearDown(() async {
        await (added, grading).wait;
      });
      rethrow;
    } finally {
      provider.gate!.completeError(failure);
    }
    final saved = await added;
    await grading;
    expect(c.results, isEmpty, reason: 'only the failed result is undone');
    expect(c.submissions.map((s) => s.id), [saved.id, graded.id]);
    expect(c.submissions.last.error, isNotNull);
    final restarted = await reload(root);
    expect(restarted.results, isEmpty);
    expect(restarted.submissions.map((s) => s.id), [saved.id, graded.id]);
  });

  test('a failed delete restores only what it removed', () async {
    final (c, store, root) = await setUpController();
    final a = await c.saveSubmission('Exam', 'A', [photo]);
    final b = await c.saveSubmission('Exam', 'B', [photo]);
    await c.saveResult(result(a.id));
    final gate = store.holdNext();
    final deleting = expectLater(
      c.deleteSubmissions([a.id]),
      throwsA(same(failure)),
    );
    await store.held;
    expect(c.submissions.map((s) => s.id), [b.id]);
    expect(c.current, isNull);
    // Meanwhile another answer is saved and b gets a result.
    final adding = c.saveSubmission('Exam', 'C', [photo]);
    final grading = c.saveResult(result(b.id), select: false);
    try {
      await waitForSubmission(c, 'C');
    } catch (_) {
      addTearDown(() async {
        await (deleting, adding, grading).wait;
      });
      rethrow;
    } finally {
      gate.completeError(failure);
    }
    await deleting;
    final added = await adding;
    await grading;
    expect(c.submissions.map((s) => s.id), [added.id, b.id, a.id]);
    expect(c.results.map((r) => r.id), [b.id, a.id]);
    expect(c.current?.id, a.id, reason: 'the cleared selection comes back');
    final restarted = await reload(root);
    expect(restarted.submissions.map((s) => s.id), [added.id, b.id, a.id]);
    expect(restarted.results.map((r) => r.id), [b.id, a.id]);
  });

  test('a failed result save keeps another result saved meanwhile', () async {
    final (c, store, root) = await setUpController();
    final gate = store.holdNext();
    final failing = expectLater(
      c.saveResult(result('one')),
      throwsA(same(failure)),
    );
    await store.held;
    final other = c.saveResult(result('two'), select: false);
    gate.completeError(failure);
    await failing;
    await other;
    expect(c.results.map((r) => r.id), ['two']);
    expect(c.current, isNull);
    expect((await reload(root)).results.map((r) => r.id), ['two']);
  });

  test('a failed link change keeps other links changed meanwhile', () async {
    final (c, store, root) = await setUpController();
    final key = c.keys.single;
    final gate = store.holdNext();
    final failing = expectLater(
      c.linkExamKey('Exam', null),
      throwsA(same(failure)),
    );
    await store.held;
    final other = c.linkExamKey('Other', key.id);
    gate.completeError(failure);
    await failing;
    await other;
    expect(c.examKeys, {'Exam': key.id, 'Other': key.id});
    expect((await reload(root)).examKeys, {'Exam': key.id, 'Other': key.id});
  });

  test('a failed key save removes only its key', () async {
    final (c, store, root) = await setUpController();
    final first = c.keys.single;
    final gate = store.holdNext();
    final failing = expectLater(
      c.addKey('Second', keyItems({1: 'book'})),
      throwsA(same(failure)),
    );
    await store.held;
    final other = c.updateKeyItems(first.id, keyItems({1: 'pear'}));
    gate.completeError(failure);
    await failing;
    await other;
    expect(c.keys.map((k) => k.name), ['Exam']);
    expect(c.keys.single.items.single.context, contains("pear"));
    expect(c.examKeys, {'Exam': first.id});
    final restarted = await reload(root);
    expect(restarted.keys.single.items.single.context, contains("pear"));
    expect(restarted.examKeys, {'Exam': first.id});
  });

  test('a failed sheet confirmation rolls back and retry saves once', () async {
    final (c, store, root) = await setUpController();
    final previousKey = c.keys.single;
    final sheet = await c.saveKeySheet('Exam', [photo]);
    final items = keyItems({1: 'book'});
    await c.updateSheetItems(sheet.id, items);
    final reviewedSheet = c.keySheets.single;
    final file = File(sheet.imagePaths.single);

    final gate = store.holdNext();
    final confirming = expectLater(
      c.confirmSheet(sheet.id, items),
      throwsA(same(failure)),
    );
    await store.held;
    gate.completeError(failure);
    await confirming;

    expect(c.keys, [previousKey]);
    expect(c.examKeys, {'Exam': previousKey.id});
    expect(c.keySheets, [reviewedSheet]);
    expect(await file.readAsBytes(), photo);
    final failedState = await reload(root);
    expect(failedState.keys.map((k) => k.id), [previousKey.id]);
    expect(failedState.examKeys, c.examKeys);
    expect(failedState.keySheets.single.toJson(), reviewedSheet.toJson());

    final savesBeforeRetry = store.saveCalls;
    await c.confirmSheet(sheet.id, items);

    expect(store.saveCalls - savesBeforeRetry, 1);
    final savedState = await reload(root);
    expect(savedState.keySheets, isEmpty);
    expect(savedState.keys, hasLength(2));
    final confirmed = savedState.keys.singleWhere(
      (k) => k.id != previousKey.id,
    );
    expect(savedState.examKeys, {'Exam': confirmed.id});
    expect(confirmed.contexts, {1: 'book'});
    expect(confirmed.imagePaths, sheet.imagePaths);
    expect(await file.readAsBytes(), photo);
  });

  group('restoreById', () {
    String id(String x) => x.split(':').first;

    test('puts back replaced and removed entries in place', () {
      final before = ['a:1', 'b:1', 'c:1'];
      final after = ['a:2', 'c:1'];
      // Meanwhile d was added at the front and c changed.
      final now = ['d:1', after[0], 'c:2'];
      expect(restoreById(now, before, after, id), ['d:1', 'a:1', 'b:1', 'c:2']);
    });

    test('drops added entries unless changed again', () {
      final before = ['a:1'];
      final after = ['n:1', 'm:1', 'a:1'];
      final now = [after[0], 'm:2', 'a:1'];
      expect(restoreById(now, before, after, id), ['m:2', 'a:1']);
    });

    test('keeps the list when the change touched nothing', () {
      final list = ['a:1'];
      expect(restoreById(['x:1'], list, list, id), ['x:1']);
    });
  });
}
