import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/domain/grading_status.dart';
import 'package:wordmark/domain/models.dart';

/// Holds every grading request until the test answers it, and records how
/// many were in flight at once. Each test photo has its own width, so a
/// request is found by the width of the photo it carries.
class QueuedGrader extends VlmProvider {
  final calls = <Completer<String>>[];
  final widths = <int>[];
  int inFlight = 0, maxInFlight = 0;

  /// Completes once [count] requests have started.
  Future<void> started(int count) async {
    for (var i = 0; i < 400 && calls.length < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(calls.length, greaterThanOrEqualTo(count));
  }

  /// The open request for the submission saved with [photoOf] ([width]).
  Completer<String> call(int width) {
    for (var i = calls.length - 1; i >= 0; i--) {
      if (widths[i] == width && !calls[i].isCompleted) return calls[i];
    }
    throw StateError('no open request for photo width $width');
  }

  /// Widths of the requests sent so far, in the order they started.
  Set<int> get sent => widths.toSet();

  @override
  Future<String> readStudent(
    ApiConfig config,
    List<Uint8List> pages,
    Map<String, dynamic> reference,
  ) async {
    final response = Completer<String>();
    calls.add(response);
    widths.add(img.decodeJpg(pages.first)!.width);
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      return await response.future;
    } finally {
      inFlight--;
    }
  }
}

const okJson = '{"ok":[1],"wrong":[]}';

/// A photo [width] pixels wide, telling its request apart from others.
Uint8List photoOf(int width) =>
    Uint8List.fromList(img.encodeJpg(img.Image(width: width, height: 10)));

Future<(AppController, Directory)> setUpController(VlmProvider provider) async {
  final root = await Directory.systemTemp.createTemp('grading-progress');
  addTearDown(() => root.delete(recursive: true));
  final c = AppController(LocalStore(root), provider: provider)
    ..config = const ApiConfig(Vendor.openai, 'vision', 'test');
  await c.addKey('Exam', keyItems({1: 'apple'}));
  return (c, root);
}

/// Saves a submission for [student] whose photo is [width] pixels wide.
Future<Submission> save(AppController c, String student, int width) =>
    c.saveSubmission('Exam', student, [photoOf(width)]);

void main() {
  test('gradingConcurrency is two', () {
    expect(AppController.gradingConcurrency, 2);
  });

  test(
    'finishing a batch preserves a retry already running in another batch',
    () async {
      final provider = QueuedGrader();
      final (c, _) = await setUpController(provider);
      final a = await save(c, 'A', 11);
      final b = await save(c, 'B', 12);
      final d = await save(c, 'D', 13);
      final first = c.gradeSubmissions([a.id, b.id, d.id]);
      await provider.started(2);
      provider.call(11).complete(okJson);
      await provider.started(3);
      final retry = c.gradeSubmissions([a.id]);
      provider.call(12).complete(okJson);
      await provider.started(4);
      provider.call(13).complete(okJson);
      await first;
      expect(c.gradingStatus(a.id), GradingStatus.sending);
      provider.call(11).complete(okJson);
      expect(await retry, 1);
    },
  );

  test('batch shows queued, sending, completion and failure counts and retries reset totals', () async {
    final provider = QueuedGrader();
    final (c, root) = await setUpController(provider);
    final a = await save(c, 'A', 11);
    final b = await save(c, 'B', 12);
    final d = await save(c, 'D', 13);
    final grading = expectLater(
      c.gradeSubmissions([a.id, b.id, d.id]),
      throwsA(
        isA<ApiFailure>().having((e) => e.message, 'message', '3건 중 1건 채점 실패'),
      ),
    );
    for (final s in [a, b, d]) {
      expect(c.gradingStatus(s.id), GradingStatus.waiting);
    }
    expect(c.gradingSummary, '채점 진행 0/3 · 전송 대기 3 · 전송 중 0 · 완료 0 · 실패 0');
    await provider.started(2);
    expect(provider.sent, {11, 12}, reason: 'the first two in request order');
    expect(c.gradingStatus(a.id), GradingStatus.sending);
    expect(c.gradingStatus(b.id), GradingStatus.sending);
    expect(c.gradingStatus(d.id), GradingStatus.waiting);
    expect(c.gradingSummary, '채점 진행 0/3 · 전송 대기 1 · 전송 중 2 · 완료 0 · 실패 0');
    await expectLater(c.gradeSubmissions([d.id]), throwsFormatException);
    provider.call(11).complete(okJson);
    await provider.started(3);
    expect(c.gradingStatus(a.id), GradingStatus.completed);
    expect(c.gradingStatus(d.id), GradingStatus.sending);
    expect(c.gradingSummary, contains('채점 진행 1/3'));
    provider.call(12).completeError(const ApiFailure('failed'));
    provider.call(13).complete(okJson);
    await grading;
    expect(c.gradingStatus(b.id), GradingStatus.failed);
    expect(c.gradingSummary, '채점 진행 3/3 · 전송 대기 0 · 전송 중 0 · 완료 2 · 실패 1');
    expect(c.isGrading(b.id), isFalse);
    expect(provider.maxInFlight, 2);
    final restarted = AppController(LocalStore(root));
    await restarted.initialize();
    expect(restarted.gradingStatus(a.id), GradingStatus.completed);
    expect(restarted.gradingStatus(b.id), GradingStatus.failed);
    expect(restarted.gradingStatus(d.id), GradingStatus.completed);
    final retry = c.gradeSubmissions([b.id]);
    expect(c.gradingTotal, 1);
    expect(c.gradingFinished, 0);
    await provider.started(4);
    provider.call(12).complete(okJson);
    await retry;
    expect(c.gradingSummary, contains('채점 진행 1/1'));
    expect(c.gradingCount(GradingStatus.failed), 0);
  });

  test(
    'at most two requests are in flight and every result is saved',
    () async {
      final provider = QueuedGrader();
      final (c, root) = await setUpController(provider);
      final ids = [
        for (var i = 0; i < 6; i++) (await save(c, 'S$i', 20 + i)).id,
      ];
      final grading = c.gradeSubmissions(ids, selectResult: false);
      await provider.started(2);
      for (var n = 1; n <= 6; n++) {
        await provider.started(n);
        expect(provider.inFlight, lessThanOrEqualTo(2));
        expect(c.gradingCount(GradingStatus.sending), lessThanOrEqualTo(2));
        // Answer the oldest open request; the next one takes its slot.
        provider.calls.firstWhere((r) => !r.isCompleted).complete(okJson);
      }
      expect(await grading, 6);
      expect(provider.calls, hasLength(6));
      expect(provider.sent, {for (var i = 0; i < 6; i++) 20 + i});
      expect(provider.maxInFlight, 2);
      expect(c.current, isNull);
      expect({for (final r in c.results) r.id}, ids.toSet());
      final restarted = AppController(LocalStore(root));
      await restarted.initialize();
      expect({for (final r in restarted.results) r.id}, ids.toSet());
    },
  );

  test('a stuck request does not block the next ones', () async {
    final provider = QueuedGrader();
    final (c, _) = await setUpController(provider);
    final stuck = await save(c, 'Stuck', 11);
    final b = await save(c, 'B', 12);
    final d = await save(c, 'D', 13);
    final grading = c.gradeSubmissions([stuck.id, b.id, d.id]);
    await provider.started(2);
    provider.call(12).complete(okJson);
    await provider.started(3);
    provider.call(13).complete(okJson);
    final completed = Completer<void>();
    void checkFinished() {
      if (c.gradingFinished >= 2 && !completed.isCompleted) {
        completed.complete();
      }
    }

    c.addListener(checkFinished);
    try {
      checkFinished();
      await completed.future.timeout(const Duration(seconds: 5));
    } finally {
      c.removeListener(checkFinished);
    }
    expect(c.gradingStatus(stuck.id), GradingStatus.sending);
    expect(c.gradingStatus(b.id), GradingStatus.completed);
    expect(c.gradingStatus(d.id), GradingStatus.completed);
    expect({for (final r in c.results) r.id}, {b.id, d.id});
    provider.call(11).complete(okJson);
    expect(await grading, 3);
    expect(c.results, hasLength(3));
  });

  test('a second batch shares the slots and never sends an id twice', () async {
    final provider = QueuedGrader();
    final (c, _) = await setUpController(provider);
    final s = [for (var i = 0; i < 4; i++) await save(c, 'S$i', 30 + i)];
    final first = c.gradeSubmissions([s[0].id, s[1].id]);
    await provider.started(2);
    expect(() => c.gradeSubmissions([s[1].id, s[2].id]), throwsFormatException);
    final second = c.gradeSubmissions([s[2].id, s[3].id]);
    expect(provider.calls, hasLength(2), reason: 'both slots are taken');
    expect(c.gradingStatus(s[2].id), GradingStatus.waiting);
    expect(c.gradingStatus(s[3].id), GradingStatus.waiting);
    expect(c.gradingTotal, 4);
    provider.call(30).complete(okJson);
    await provider.started(3);
    expect(provider.calls, hasLength(3));
    expect(c.gradingStatus(s[2].id), GradingStatus.sending);
    expect(c.gradingStatus(s[3].id), GradingStatus.waiting);
    provider.call(31).complete(okJson);
    expect(await first, 2);
    await provider.started(4);
    provider.call(32).complete(okJson);
    provider.call(33).complete(okJson);
    expect(await second, 2);
    expect(provider.widths, unorderedEquals([30, 31, 32, 33]));
    expect(provider.maxInFlight, 2);
    expect({for (final r in c.results) r.id}, {for (final x in s) x.id});
  });

  test('sending items report how long they have been sending', () async {
    final provider = QueuedGrader();
    final (c, _) = await setUpController(provider);
    var now = DateTime(2026, 12, 4, 9);
    c.clock = () => now;
    final a = await save(c, 'A', 11);
    final b = await save(c, 'B', 12);
    final d = await save(c, 'D', 13);
    final grading = c.gradeSubmissions([a.id, b.id, d.id]);
    expect(c.sendingElapsed(a.id), isNull, reason: 'still queued');
    await provider.started(2);
    now = now.add(const Duration(minutes: 1, seconds: 20));
    expect(c.sendingElapsed(a.id), const Duration(minutes: 1, seconds: 20));
    expect(c.sendingElapsed(d.id), isNull);
    provider.call(11).complete(okJson);
    await provider.started(3);
    expect(c.sendingElapsed(a.id), isNull);
    expect(c.sendingElapsed(d.id), Duration.zero);
    provider.call(12).complete(okJson);
    provider.call(13).complete(okJson);
    await grading;
    expect(c.sendingElapsed(b.id), isNull);
    expect(c.sendingElapsed(d.id), isNull);
  });
}
