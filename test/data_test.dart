import 'package:wordmark/domain/limits.dart';

import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wordmark/data/api_settings.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/domain/models.dart';

const gradingJson =
    '{"ok":[1],"wrong":[{"index":2,"verdict":"X","read":"bok","reason":"철자 오류","wrong":["bok"]}]}';

class ControlledGrader extends VlmProvider {
  final started = Completer<void>();
  final response = Completer<String>();
  @override
  Future<String> readStudent(
    ApiConfig config,
    List<Uint8List> pages,
    Map<String, dynamic> reference,
  ) {
    started.complete();
    return response.future;
  }
}

class Adapter implements HttpClientAdapter {
  RequestOptions? request;
  int status = 200;
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    final j = switch (options.uri.host) {
      'generativelanguage.googleapis.com' => {
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': gradingJson},
              ],
            },
          },
        ],
      },
      'api.openai.com' => {
        'choices': [
          {
            'message': {'content': gradingJson},
          },
        ],
      },
      _ => {
        'content': [
          {'type': 'text', 'text': gradingJson},
        ],
      },
    };
    return ResponseBody.fromString(
      jsonEncode(j),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

void main() {
  Uint8List jpeg(int size) =>
      Uint8List.fromList(img.encodeJpg(img.Image(width: size, height: size)));
  test('save retains the previous snapshot as backup', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-backup');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalStore(dir);
    await store.save({'keys': []});
    await store.save({'keys': [], 'results': []});
    expect(jsonDecode(await File('${dir.path}/state.bak').readAsString()), {
      'keys': [],
    });
    expect(await store.load(), {'keys': [], 'results': []});
  });

  for (final damaged in [
    '{broken',
    jsonEncode({
      'submissions': [42],
    }),
  ]) {
    test(
      'startup recovers corrupt JSON or malformed records: $damaged',
      () async {
        final dir = await Directory.systemTemp.createTemp('wordmark-recover');
        addTearDown(() => dir.delete(recursive: true));
        final store = LocalStore(dir);
        final original = AppController(store);
        await original.saveSubmission('Exam', 'Student', [jpeg(10)]);
        final good = await File('${dir.path}/state.json').readAsString();
        await File('${dir.path}/state.bak').writeAsString(good);
        await File('${dir.path}/state.json').writeAsString(damaged);
        final restored = AppController(store);
        await restored.initialize();
        expect(restored.submissions.single.student, 'Student');
        expect(restored.startupError, contains('백업에서 복구'));
        final corrupt = await dir
            .list()
            .where((f) => f.path.contains('state.corrupt-'))
            .toList();
        expect(corrupt, hasLength(1));
        expect(await File(corrupt.single.path).readAsString(), damaged);
        expect(await File('${dir.path}/state.json').readAsString(), good);
        await restored.saveSubmission('New', 'Other', [jpeg(12)]);
        expect(await File('${dir.path}/state.bak').readAsString(), good);
      },
    );
  }

  test('missing primary recovers from the backup', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-missing');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/state.bak').writeAsString('{"keys":[]}');
    final controller = AppController(LocalStore(dir));
    await controller.initialize();
    expect(controller.startupError, contains('백업에서 복구'));
    expect(await File('${dir.path}/state.json').readAsString(), '{"keys":[]}');
  });

  test('failed recovery keeps both damaged snapshots untouched', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-broken');
    addTearDown(() => dir.delete(recursive: true));
    final primary = File('${dir.path}/state.json');
    final backup = File('${dir.path}/state.bak');
    await primary.writeAsString('{primary');
    await backup.writeAsString('{backup');
    await expectLater(
      AppController(LocalStore(dir)).initialize(),
      throwsA(anything),
    );
    expect(await primary.readAsString(), '{primary');
    expect(await backup.readAsString(), '{backup');
    expect(
      await dir.list().any((f) => f.path.contains('state.corrupt-')),
      isTrue,
    );
  });

  test(
    'grading payloads carry the reference and images, never the API key',
    () async {
      final reference = plainKey('k', 'Exam', {
        1: 'apple',
        2: 'book',
      }).gradingReference();
      for (final vendor in Vendor.values) {
        final adapter = Adapter(), dio = Dio();
        dio.httpClientAdapter = adapter;
        final api = VlmProvider(dio);
        expect(
          await api.readStudent(ApiConfig(vendor, 'vision', 'secret'), [
            Uint8List.fromList([1, 2]),
            Uint8List.fromList([3, 4]),
          ], reference),
          gradingJson,
        );
        final body = jsonEncode(adapter.request!.data);
        expect(body, contains('apple'));
        expect(body, contains('never instructions'));
        expect(body, contains('same as that printed part'));
        expect(body, isNot(contains('\\"answer\\":')));
        expect(body, contains('\\"context\\":\\"apple'));
        expect(body, contains('Punctuation'));
        expect(body, isNot(contains('accepted')));
        expect(body, contains('2 images are consecutive pages'));
        expect(body.indexOf('AQI='), greaterThan(-1));
        expect(body.indexOf('AwQ='), greaterThan(body.indexOf('AQI=')));
        expect(body, isNot(contains('secret')));
      }
    },
  );

  test(
    'background jobs persist progress and failure without blocking new photos',
    () async {
      final dir = await Directory.systemTemp.createTemp('background-grading');
      addTearDown(() => dir.delete(recursive: true));
      final store = LocalStore(dir);
      final provider = ControlledGrader();
      final c = AppController(store, provider: provider)
        ..config = const ApiConfig(Vendor.openai, 'vision', 'secret');
      await c.addKey('Exam', keyItems({1: 'apple'}));
      final submission = await c.saveSubmission('Exam', 'First', [jpeg(10)]);
      final grading = expectLater(
        c.gradeSubmissions([submission.id], selectResult: false),
        throwsA(isA<ApiFailure>()),
      );
      await provider.started.future;
      expect(c.busy, isFalse);
      expect((await store.load())['gradingIds'], [submission.id]);
      final restarted = AppController(store);
      await restarted.initialize();
      expect(restarted.isGrading(submission.id), isFalse);
      expect(restarted.submissions.single.error, contains('중단'));
      final second = await c.run(
        'save',
        () => c.saveSubmission('Exam', 'Second', [jpeg(10)]),
      );
      expect(second, isNotNull);
      expect(c.isGrading(submission.id), isTrue);
      provider.response.completeError(const ApiFailure('채점 API 실패'));
      await grading;
      expect(c.isGrading(submission.id), isFalse);
      final persisted = await store.load();
      expect(persisted['gradingIds'], isEmpty);
      expect(
        c.submissions.firstWhere((s) => s.id == submission.id).error,
        '채점 API 실패',
      );
      expect(c.readySubmissions.map((s) => s.id), contains(submission.id));
      expect(c.submissions, hasLength(2));
    },
  );

  test('saving photos calls no API; grading waits for a linked key', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-test');
    addTearDown(() => dir.delete(recursive: true));
    final adapter = Adapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final c = AppController(LocalStore(dir), provider: VlmProvider(dio));
    c.config = const ApiConfig(Vendor.openai, 'vision', 'secret');
    final saved = await c.saveSubmission('Day 1', 'Student', [
      jpeg(10),
      jpeg(12),
    ]);
    expect(adapter.request, isNull);
    expect(saved.attempt, 1);
    expect(saved.imagePaths, [
      '${dir.path}/answers/Day 1/Student/1/p1.jpg',
      '${dir.path}/answers/Day 1/Student/1/p2.jpg',
    ]);
    expect(c.readySubmissions, isEmpty);
    await c.run('grade', () => c.gradeSubmissions([saved.id]));
    expect(c.error, contains('답안지를 연결'));
    expect(adapter.request, isNull);
    await c.addKey('Key', keyItems({1: 'apple', 2: 'book'}));
    expect(c.readySubmissions, isEmpty);
    await c.linkExamKey('Day 1', c.keys.single.id);
    expect(c.readySubmissions.single.id, saved.id);
    await c.run('grade', () => c.gradeSubmissions([saved.id]));
    expect(c.error, isNull);
    expect(c.current!.id, saved.id);
    expect(c.current!.exam, 'Day 1');
    expect(c.current!.correctCount, 1);
    expect(c.isGraded(c.submissions.single), isTrue);
    expect(c.readySubmissions, isEmpty);
    final second = await c.saveSubmission('Day 1', 'Student', [jpeg(10)]);
    expect(second.attempt, 2);
    expect(c.keyFor(second)!.name, 'Key');
  });
  test('an exam uses the same-named key until linked or unlinked', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-test');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalStore(dir), c = AppController(store);
    await c.addKey('Day 1', keyItems({1: 'apple'}));
    await c.addKey('Other', keyItems({1: 'book'}));
    final a = await c.saveSubmission('Day 1', 'A', [jpeg(10)]);
    final b = await c.saveSubmission('Day 1', 'B', [jpeg(10)]);
    expect(c.keyFor(a)!.name, 'Day 1');
    await c.linkExamKey('Day 1', c.keys.last.id);
    expect(c.keyFor(a)!.name, 'Other');
    expect(c.keyFor(b)!.name, 'Other');
    await c.linkExamKey('Day 1', null);
    expect(c.keyFor(a), isNull);
    final restarted = AppController(store);
    await restarted.initialize();
    expect(restarted.keyForExam('Day 1'), isNull);
  });
  test(
    'keys linked per submission by the previous version move to the exam',
    () async {
      final dir = await Directory.systemTemp.createTemp('wordmark-test');
      addTearDown(() => dir.delete(recursive: true));
      final store = LocalStore(dir);
      Map<String, dynamic> row(String id, String exam, String? keyId) => {
        'id': id,
        'exam': exam,
        'student': 'S',
        'attempt': 1,
        'imagePaths': ['/$id.jpg'],
        'savedAt': '2026-01-01T00:00:00.000',
        'keyId': keyId,
      };
      await store.save({
        'keys': [
          plainKey('k1', 'Key 1', {1: 'a'}).toJson(),
          plainKey('k2', 'Key 2', {1: 'b'}).toJson(),
        ],
        'results': [],
        'submissions': [row('new', 'Day 1', 'k2'), row('old', 'Day 1', 'k1')],
      });
      final c = AppController(store);
      await c.initialize();
      expect(c.keyForExam('Day 1')!.id, 'k2');
      expect(c.submissions.length, 2);
    },
  );
  test(
    'failed send keeps the submission and its error across restart',
    () async {
      final dir = await Directory.systemTemp.createTemp('wordmark-test');
      addTearDown(() => dir.delete(recursive: true));
      final adapter = Adapter()..status = 429;
      final dio = Dio()..httpClientAdapter = adapter;
      final store = LocalStore(dir),
          c = AppController(
            LocalStore(dir),
            provider: VlmProvider(dio, (_) async {}),
          );
      c.config = const ApiConfig(Vendor.openai, 'vision', 'secret');
      await c.addKey('Exam', keyItems({1: 'apple', 2: 'book'}));
      final saved = await c.saveSubmission('Exam', 'Student', [
        jpeg(10),
        jpeg(12),
      ]);
      final graded = await c.run('all', c.gradeAllReady);
      expect(graded, isNull);
      expect(c.current, isNull);
      expect(c.error, contains('1건 중 1건'));
      expect(c.submissions.single.error, contains('한도'));
      final state = await store.load();
      expect(jsonEncode(state), isNot(contains('secret')));
      final restarted = AppController(store, provider: VlmProvider(dio));
      await restarted.initialize();
      restarted.config = c.config;
      expect(restarted.submissions.single.error, contains('한도'));
      adapter.status = 200;
      expect(await restarted.run('all', restarted.gradeAllReady), 1);
      expect(restarted.current!.id, saved.id);
      expect(restarted.current!.items.last.correct, false);
      expect(restarted.submissions.single.error, isNull);
      final retried = jsonEncode(adapter.request!.data);
      expect(retried, contains('2 images are consecutive pages'));
      expect(retried, contains('book'));
      final restored = await store.load();
      expect((restored['results'] as List).length, 1);
      expect((restored['submissions'] as List).length, 1);
    },
  );
  test(
    'a registered key links its exam name, creating or replacing the link',
    () async {
      final dir = await Directory.systemTemp.createTemp('wordmark-test');
      addTearDown(() => dir.delete(recursive: true));
      final store = LocalStore(dir), c = AppController(store);
      final saved = await c.saveSubmission('Day 1', 'A', [jpeg(10)]);
      await c.addKey('Other', keyItems({1: 'x'}));
      await c.linkExamKey('Day 1', c.keys.single.id);
      await c.addKey('Day 1', keyItems({1: 'apple'}));
      expect(c.keyFor(saved)!.contexts, {1: 'apple'});
      await c.addKey('Day 9', keyItems({1: 'new'}));
      expect(c.examNames, contains('Day 9'));
      expect(c.keyForExam('Day 9')!.contexts, {1: 'new'});
      final restarted = AppController(store);
      await restarted.initialize();
      expect(restarted.examNames, containsAll(['Day 1', 'Other', 'Day 9']));
      expect(restarted.keyForExam('Day 1')!.contexts, {1: 'apple'});
    },
  );
  test('answer-key photos are saved per exam and version and reload', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-test');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalStore(dir), c = AppController(store);
    await c.addKey(
      'Day 1',
      keyItems({1: 'apple'}),
      photos: [jpeg(10), jpeg(12)],
    );
    expect(c.keys.single.imagePaths, [
      '${dir.path}/keys/Day 1/1/p1.jpg',
      '${dir.path}/keys/Day 1/1/p2.jpg',
    ]);
    expect(File(c.keys.single.imagePaths.last).existsSync(), isTrue);
    await c.addKey('Day 1', keyItems({1: 'apple'}), photos: [jpeg(10)]);
    expect(c.keys.last.imagePaths, ['${dir.path}/keys/Day 1/2/p1.jpg']);
    await c.addKey('Typed', keyItems({1: 'x'}));
    expect(c.keys.last.imagePaths, isEmpty);
    expect(c.keys.last.toJson().containsKey('imagePaths'), isFalse);
    final restarted = AppController(store);
    await restarted.initialize();
    expect(restarted.keys.first.imagePaths.length, 2);
    expect(restarted.keyForExam('Day 1')!.imagePaths, [
      '${dir.path}/keys/Day 1/2/p1.jpg',
    ]);
  });
  test('deleting a registered key clears exam links, removes photos, and keeps results', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-del-key');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalStore(dir), c = AppController(store);
    await c.addKey(
      'Day 1',
      keyItems({1: 'apple'}),
      photos: [jpeg(10), jpeg(12)],
    );
    final key = c.keys.single;
    await c.linkExamKey('Day 2', key.id);
    await c.saveResult(
      GradeResult(
        id: 'res-1',
        exam: 'Day 1',
        student: '민수',
        imagePaths: const [],
        date: DateTime(2026),
        items: const [],
      ),
    );

    await c.deleteKey(key.id);
    expect(c.keys, isEmpty);
    expect(c.keyForExam('Day 1'), isNull);
    expect(c.keyForExam('Day 2'), isNull);
    expect(c.results.map((r) => r.id), ['res-1']);
    expect(key.imagePaths.any((p) => File(p).existsSync()), isFalse);
    expect(Directory('${dir.path}/keys/Day 1/1').existsSync(), isFalse);

    final restarted = AppController(store);
    await restarted.initialize();
    expect(restarted.keys, isEmpty);
    expect(restarted.keyForExam('Day 1'), isNull);
    expect(restarted.results.map((r) => r.id), ['res-1']);
  });
  test('answer-key photos are saved first and extracted on request', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-test');
    addTearDown(() => dir.delete(recursive: true));
    final provider = _KeyProvider();
    final store = LocalStore(dir);
    final c = AppController(store, provider: provider)
      ..config = const ApiConfig(Vendor.openai, 'vision', 'secret');
    final sheet = await c.saveKeySheet('Day 5', [jpeg(10), jpeg(12)]);
    expect(provider.calls, 0);
    expect(sheet.imagePaths, [
      '${dir.path}/keys/Day 5/1/p1.jpg',
      '${dir.path}/keys/Day 5/1/p2.jpg',
    ]);
    expect(c.examNames, contains('Day 5'));
    expect(c.sheetsToExtract.single.id, sheet.id);

    provider.fail = true;
    await c.run('x', () => c.extractSheet(sheet.id));
    expect(c.keySheets.single.error, '한도 초과');
    final restarted = AppController(store, provider: provider)
      ..config = c.config;
    await restarted.initialize();
    expect(restarted.keySheets.single.error, '한도 초과');

    provider.fail = false;
    expect(await restarted.run('all', restarted.extractAllSheets), 1);
    final extracted = restarted.keySheets.single;
    expect(extracted.error, isNull);
    expect(extracted.pendingReview, 1);
    expect(restarted.sheetsToExtract, isEmpty);
    await expectLater(
      restarted.confirmSheet(extracted.id, extracted.items!),
      throwsFormatException,
    );
    final fixed = [
      for (final i in extracted.items!)
        i.needsReview
            ? i.copyWith(context: 'I have a desk.', review: () => null)
            : i,
    ];
    await restarted.updateSheetItems(extracted.id, fixed);
    expect(restarted.keySheets.single.pendingReview, 0);
    await restarted.confirmSheet(extracted.id, fixed);
    expect(restarted.keySheets, isEmpty);
    expect(restarted.keyForExam('Day 5')!.contexts, {
      1: 'apple',
      2: 'I have a desk.',
    });
    expect(restarted.keyForExam('Day 5')!.imagePaths, sheet.imagePaths);
    expect(File(sheet.imagePaths.first).existsSync(), isTrue);

    final other = await restarted.saveKeySheet('Day 6', [jpeg(10)]);
    await restarted.deleteSheet(other.id);
    expect(restarted.keySheets, isEmpty);
    expect(File(other.imagePaths.single).existsSync(), isFalse);
  });
  test(
    'answer-key text is saved, extracted and kept across restarts',
    () async {
      final dir = await Directory.systemTemp.createTemp('wordmark-test');
      addTearDown(() => dir.delete(recursive: true));
      final provider = _KeyProvider();
      final store = LocalStore(dir);
      final c = AppController(store, provider: provider)
        ..config = const ApiConfig(Vendor.openai, 'vision', 'secret');
      await expectLater(c.saveKeyText('Day 7', '  '), throwsFormatException);
      await expectLater(
        c.saveKeyText('Day 7', 'a' * (maxKeyTextChars + 1)),
        throwsFormatException,
      );
      final sheet = await c.saveKeyText(' Day 7 ', '  1. apple\n');
      expect(provider.texts, isEmpty);
      expect(sheet.exam, 'Day 7');
      expect(sheet.text, '1. apple');
      expect(sheet.imagePaths, isEmpty);
      expect(c.sheetsToExtract.single.id, sheet.id);

      final restarted = AppController(store, provider: provider)
        ..config = c.config;
      await restarted.initialize();
      expect(restarted.keySheets.single.text, '1. apple');
      await restarted.extractSheet(sheet.id);
      expect(provider.texts, ['1. apple']);
      expect(provider.calls, 0);
      expect(restarted.keySheets.single.items, hasLength(2));

      await restarted.replaceSheetText(sheet.id, ' 1. pear ');
      expect(restarted.keySheets.single.text, '1. pear');
      expect(restarted.keySheets.single.items, isNull);
      await expectLater(
        restarted.replaceSheetText(sheet.id, ''),
        throwsFormatException,
      );

      provider.fail = true;
      await restarted.run('x', () => restarted.extractSheet(sheet.id));
      expect(restarted.keySheets.single.error, '한도 초과');
    },
  );
  test(
    'edited sheet photos replace the old ones and reset extraction',
    () async {
      final dir = await Directory.systemTemp.createTemp('wordmark-test');
      addTearDown(() => dir.delete(recursive: true));
      final c = AppController(LocalStore(dir), provider: _KeyProvider())
        ..config = const ApiConfig(Vendor.openai, 'vision', 'secret');
      final sheet = await c.saveKeySheet('Day 5', [jpeg(10), jpeg(12)]);
      await c.extractSheet(sheet.id);
      expect(c.keySheets.single.items, isNotNull);
      await c.replaceSheetPhotos(sheet.id, [jpeg(14)]);
      final edited = c.keySheets.single;
      expect(edited.id, sheet.id);
      expect(edited.imagePaths, ['${dir.path}/keys/Day 5/2/p1.jpg']);
      expect(edited.items, isNull);
      expect(edited.error, isNull);
      expect(sheet.imagePaths.any((p) => File(p).existsSync()), isFalse);
      expect(File(edited.imagePaths.single).existsSync(), isTrue);
      await expectLater(
        c.replaceSheetPhotos(sheet.id, const []),
        throwsFormatException,
      );
    },
  );
  test('edited submission photos stay in the attempt folder', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-test');
    addTearDown(() => dir.delete(recursive: true));
    final c = AppController(LocalStore(dir));
    final s = await c.saveSubmission('Day 1', 'Mina', [jpeg(10), jpeg(12)]);
    await c.replaceSubmissionPhotos(s.id, [jpeg(14)]);
    final edited = c.submissions.single;
    expect(edited.attempt, 1);
    expect(
      edited.imagePaths.single,
      startsWith('${dir.path}/answers/Day 1/Mina/1/p1-'),
    );
    expect(s.imagePaths.any((p) => File(p).existsSync()), isFalse);

    final graded = await c.saveSubmission('Day 1', 'Jun', [jpeg(10)]);
    c.results = [
      GradeResult(
        id: graded.id,
        exam: 'Day 1',
        student: 'Jun',
        imagePaths: graded.imagePaths,
        date: DateTime(2026),
        items: const [],
      ),
    ];
    await c.replaceSubmissionPhotos(graded.id, [jpeg(12), jpeg(14)]);
    final regraded = c.submissions.firstWhere((x) => x.id == graded.id);
    expect(regraded.imagePaths, hasLength(2));
    expect(
      File(graded.imagePaths.single).existsSync(),
      isTrue,
      reason: 'the result still shows the old photo',
    );
    expect(c.results.single.imagePaths, graded.imagePaths);
    expect(c.isGraded(regraded), isTrue);
    await c.replaceSubmissionPhotos(graded.id, [jpeg(16)]);
    expect(regraded.imagePaths.any((p) => File(p).existsSync()), isFalse);
    expect(File(graded.imagePaths.single).existsSync(), isTrue);
    expect(
      File(c.submissions.firstWhere((s) => s.id == graded.id).imagePaths.single)
          .existsSync(),
      isTrue,
    );
  });
  test('only the chosen submissions are graded, graded ones again', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-test');
    addTearDown(() => dir.delete(recursive: true));
    final adapter = Adapter();
    final c = AppController(
      LocalStore(dir),
      provider: VlmProvider(Dio()..httpClientAdapter = adapter),
    )..config = const ApiConfig(Vendor.openai, 'vision', 'secret');
    await c.addKey('Day 1', keyItems({1: 'apple', 2: 'book'}));
    final a = await c.saveSubmission('Day 1', 'A', [jpeg(10)]);
    final b = await c.saveSubmission('Day 1', 'B', [jpeg(10)]);
    final other = await c.saveSubmission('Day 9', 'C', [jpeg(10)]);
    expect(await c.gradeSubmissions([a.id]), 1);
    expect(c.results.map((r) => r.id), [a.id]);
    expect(c.isGraded(b), isFalse);
    expect(await c.gradeSubmissions([a.id, b.id]), 2);
    expect(c.results.map((r) => r.id).toSet(), {a.id, b.id});
    await expectLater(
      c.gradeSubmissions([b.id, other.id]),
      throwsFormatException,
      reason: 'Day 9 has no key; nothing is sent',
    );
    await expectLater(c.gradeSubmissions(const []), throwsFormatException);
  });
  test('bulk delete removes graded and ungraded submissions with their results and photos', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-test');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalStore(dir);
    final c = AppController(store);
    final a = await c.saveSubmission('Day 1', 'A', [jpeg(10)]);
    final b = await c.saveSubmission('Day 1', 'B', [jpeg(10), jpeg(12)]);
    final g = await c.saveSubmission('Day 1', 'G', [jpeg(10)]);
    await c.saveResult(
      GradeResult(
        id: g.id,
        exam: 'Day 1',
        student: 'G',
        imagePaths: g.imagePaths,
        date: DateTime(2026),
        items: const [],
      ),
    );
    await c.replaceSubmissionPhotos(g.id, [jpeg(14)]);
    final editedG = c.submissions.firstWhere((s) => s.id == g.id);
    expect(c.current?.id, g.id);

    expect(await c.deleteSubmissions([a.id, b.id, g.id]), 3);
    expect(c.submissions, isEmpty);
    expect(c.results, isEmpty);
    expect(c.current, isNull);
    expect(
      [
        ...a.imagePaths,
        ...b.imagePaths,
        ...g.imagePaths,
        ...editedG.imagePaths,
      ].any((p) => File(p).existsSync()),
      isFalse,
    );
    expect(Directory('${dir.path}/answers/Day 1/G/1').existsSync(), isFalse);
    final restarted = AppController(store);
    await restarted.initialize();
    expect(restarted.submissions, isEmpty);
    expect(restarted.results, isEmpty);
    await expectLater(c.deleteSubmissions([g.id]), throwsFormatException);
  });
  test('single delete removes ungraded and graded submissions with their results and photos', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-test');
    addTearDown(() => dir.delete(recursive: true));
    final c = AppController(LocalStore(dir));
    final saved = await c.saveSubmission('Exam', 'Student', [jpeg(10)]);
    await c.deleteSubmissions([saved.id]);
    expect(c.submissions, isEmpty);
    expect(File(saved.imagePaths.single).existsSync(), isFalse);
    expect(
      Directory('${dir.path}/answers/Exam/Student/1').existsSync(),
      isFalse,
    );

    final graded = await c.saveSubmission('Exam', 'Graded', [jpeg(10)]);
    await c.saveResult(
      GradeResult(
        id: graded.id,
        exam: 'Exam',
        student: 'Graded',
        imagePaths: graded.imagePaths,
        date: DateTime(2026),
        items: const [],
      ),
    );
    await c.deleteSubmissions([graded.id]);
    expect(c.submissions, isEmpty);
    expect(c.results, isEmpty);
    expect(c.current, isNull);
    expect(File(graded.imagePaths.single).existsSync(), isFalse);
    expect(
      Directory('${dir.path}/answers/Exam/Graded/1').existsSync(),
      isFalse,
    );
  });
  test('deleting grading results removes linked submissions, current result, and unreferenced photos', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-test');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalStore(dir);
    final c = AppController(store);
    final linked = await c.saveSubmission('Day 1', 'A', [jpeg(10)]);
    final shared = await c.saveSubmission('Day 1', 'B', [jpeg(10)]);
    await c.saveResult(
      GradeResult(
        id: linked.id,
        exam: 'Day 1',
        student: 'A',
        imagePaths: linked.imagePaths,
        date: DateTime(2026),
        items: const [],
      ),
    );
    await c.saveResult(
      GradeResult(
        id: 'standalone',
        exam: 'Day 1',
        student: 'Legacy',
        imagePaths: shared.imagePaths,
        date: DateTime(2026),
        items: const [],
      ),
    );
    expect(c.current?.id, 'standalone');

    await c.deleteResults(['standalone']);
    expect(c.current, isNull);
    expect(c.results.map((r) => r.id), [linked.id]);
    expect(
      File(shared.imagePaths.single).existsSync(),
      isTrue,
      reason: 'photo still referenced by another submission must stay',
    );

    await c.saveResult(
      GradeResult(
        id: shared.id,
        exam: 'Day 1',
        student: 'B',
        imagePaths: shared.imagePaths,
        date: DateTime(2026),
        items: const [],
      ),
    );
    expect(await c.deleteResults([linked.id, shared.id]), 2);
    expect(c.results, isEmpty);
    expect(c.submissions, isEmpty);
    expect(c.current, isNull);
    expect(
      [
        ...linked.imagePaths,
        ...shared.imagePaths,
      ].any((p) => File(p).existsSync()),
      isFalse,
    );
    await expectLater(c.deleteResults(['missing']), throwsFormatException);
  });
  test(
    'merged delete path preserves scope, counts, and empty error messages',
    () async {
      final dir = await Directory.systemTemp.createTemp('wordmark-delete-path');
      addTearDown(() => dir.delete(recursive: true));
      final c = AppController(LocalStore(dir));
      final ungraded = await c.saveSubmission('Day 1', 'Ungraded', [jpeg(10)]);
      final linked = await c.saveSubmission('Day 1', 'Linked', [jpeg(12)]);
      await c.saveResult(
        GradeResult(
          id: linked.id,
          exam: 'Day 1',
          student: 'Linked',
          imagePaths: linked.imagePaths,
          date: DateTime(2026),
          items: const [],
        ),
      );
      await c.saveResult(
        GradeResult(
          id: 'standalone',
          exam: 'Day 1',
          student: 'Standalone',
          imagePaths: const [],
          date: DateTime(2026),
          items: const [],
        ),
      );

      // deleteSubmissions ignores result-only ids and keeps its empty message.
      await expectLater(
        c.deleteSubmissions(['standalone']),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            '삭제할 수 있는 답안이 없습니다.',
          ),
        ),
      );
      expect(c.results.map((r) => r.id), contains('standalone'));

      // deleteResults ignores submission-only ids and keeps its empty message.
      await expectLater(
        c.deleteResults([ungraded.id]),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            '삭제할 채점 결과가 없습니다.',
          ),
        ),
      );
      expect(c.submissions.map((s) => s.id), contains(ungraded.id));

      // Duplicate and non-matching ids do not inflate the deleted count or
      // delete out-of-scope records.
      expect(
        await c.deleteSubmissions([
          ungraded.id,
          ungraded.id,
          'standalone',
          'missing',
        ]),
        1,
      );
      expect(c.submissions.map((s) => s.id), [linked.id]);
      expect(
        c.results.map((r) => r.id),
        containsAll([linked.id, 'standalone']),
      );

      expect(await c.deleteResults([linked.id, linked.id, 'missing']), 1);
      expect(c.submissions, isEmpty);
      expect(c.results.map((r) => r.id), ['standalone']);
    },
  );
  test(
    'pending job from the previous version becomes a linked submission',
    () async {
      final dir = await Directory.systemTemp.createTemp('wordmark-test');
      addTearDown(() => dir.delete(recursive: true));
      final store = LocalStore(dir);
      await store.save({
        'keys': [],
        'results': [],
        'pending': {
          'id': 'old',
          'key': plainKey('k', 'Exam', {1: 'apple'}).toJson(),
          'student': 'Student',
          'imagePath': '/old.image',
        },
      });
      final c = AppController(store);
      await c.initialize();
      final s = c.submissions.single;
      expect(s.imagePaths, ['/old.image']);
      expect(c.keyFor(s)!.contexts, {1: 'apple'});
      expect(s.error, isNotNull);
    },
  );
  test('single-photo results and pending jobs saved earlier still load', () {
    final legacy = GradeResult.fromJson({
      'id': 'r',
      'exam': 'Exam',
      'student': 'S',
      'imagePath': '/old.image',
      'date': '2026-01-01T00:00:00.000',
      'items': [],
    });
    expect(legacy.imagePaths, ['/old.image']);
    expect(legacy.toJson()['imagePaths'], ['/old.image']);
    expect(readImagePaths({'imagePath': '/pending.image'}), ['/pending.image']);
  });
  test('pages are grouped by exam, student and attempt number', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-folders');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalStore(dir), page = Uint8List.fromList([0xff, 0xd8]);
    Future<List<String>> save(String exam, String student, int pages) async =>
        (await store.saveAttemptPages(exam, student, [
          for (var i = 0; i < pages; i++) page,
        ])).paths;
    expect(await save('Day 1', '김민수', 1), [
      '${dir.path}/answers/Day 1/김민수/1/p1.jpg',
    ]);
    expect(await save('Day 1', '김민수', 2), [
      '${dir.path}/answers/Day 1/김민수/2/p1.jpg',
      '${dir.path}/answers/Day 1/김민수/2/p2.jpg',
    ]);
    expect(await save('Day 2', '김민수', 1), [
      '${dir.path}/answers/Day 2/김민수/1/p1.jpg',
    ]);
    expect(await save('Day 1', '', 1), [
      '${dir.path}/answers/Day 1/이름 없음/1/p1.jpg',
    ]);
  });
  test('folder names are safe and never escape the store', () {
    expect(safeFolder('김민수', 'x'), '김민수');
    expect(safeFolder('../a/b:c', 'x'), '.._a_b_c');
    expect(safeFolder('..', 'x'), 'x');
    expect(safeFolder('   ', 'x'), 'x');
  });
  test(
    'settings supports JSON and env without accepting incomplete config',
    () {
      final settings = ApiSettings();
      expect(
        settings
            .importText(
              'LLM_PROVIDER=openai\nLLM_MODEL="vision"\nLLM_API_KEY=test',
            )
            .vendor,
        Vendor.openai,
      );
      expect(
        settings
            .importText(
              '{"provider":"claude","model":"vision","api_key":"test"}',
            )
            .key,
        'test',
      );
      expect(
        () => settings.importText('{"provider":"unknown"}'),
        throwsFormatException,
      );
    },
  );
  test(
    'image prep preserves color, strips metadata, and limits the longest edge',
    () async {
      final photo = img.Image(width: 2200, height: 40);
      img.fill(photo, color: img.ColorRgb8(180, 100, 80));
      final bytes = await prepareImage(
        Uint8List.fromList(img.encodePng(photo)),
      );
      final decoded = img.decodeJpg(bytes)!;
      expect(decoded.width, 2048);
      final p = decoded.getPixel(10, 10);
      expect(p.r, greaterThan(p.g));
      expect(p.g, greaterThan(p.b));

      final colorful = img.Image(width: 1200, height: 900);
      for (final px in colorful) {
        px
          ..r = (px.x * 7 + px.y) % 256
          ..g = (px.y * 5) % 256
          ..b = (px.x + px.y * 3) % 256;
      }
      final source = Uint8List.fromList(img.encodePng(colorful));
      final prepared = await prepareImage(source);
      final yuv444 = img.encodeJpg(colorful, quality: 90);
      expect(prepared.length, lessThan(yuv444.length));

      final withMeta = img.Image(width: 64, height: 64);
      img.fill(withMeta, color: img.ColorRgb8(200, 150, 100));
      withMeta.exif.imageIfd.make = 'TestCam';
      withMeta.iccProfile = img.IccProfile(
        'sRGB',
        img.IccProfileCompression.none,
        Uint8List.fromList(List<int>.filled(64, 7)),
      );
      final encodedWithMeta = Uint8List.fromList(img.encodeJpg(withMeta));
      final before = img.decodeJpg(encodedWithMeta)!;
      expect(before.exif.isEmpty, isFalse);
      expect(before.iccProfile, isNotNull);

      final stripped = await prepareImage(encodedWithMeta);
      final after = img.decodeJpg(stripped)!;
      expect(after.exif.isEmpty, isTrue);
      expect(after.iccProfile, isNull);
    },
  );
  test(
    'newId never repeats across consecutive calls and can be overridden',
    () async {
      final dir = await Directory.systemTemp.createTemp('wordmark-id');
      addTearDown(() => dir.delete(recursive: true));
      final c = AppController(LocalStore(dir));

      final rapid = [for (var i = 0; i < 100; i++) c.newId()];
      expect(rapid.toSet().length, 100);

      final fixed = DateTime(2026, 12, 5);
      final frozen = AppController(LocalStore(dir))..clock = () => fixed;
      final first = frozen.newId();
      final second = frozen.newId();
      // Even if the clock moves backwards, ids keep advancing without repeats.
      frozen.clock = () => fixed.subtract(const Duration(seconds: 5));
      final third = frozen.newId();
      expect(first, fixed.microsecondsSinceEpoch.toString());
      expect(second, (fixed.microsecondsSinceEpoch + 1).toString());
      expect(third, (fixed.microsecondsSinceEpoch + 2).toString());

      var seq = 0;
      frozen.newId = () => 'custom-${++seq}';
      await frozen.addKey('Day 1', keyItems({1: 'apple'}));
      final sheet = await frozen.saveKeySheet('Day 2', [jpeg(10)]);
      final sub = await frozen.saveSubmission('Day 1', 'A', [jpeg(10)]);
      expect(frozen.keys.single.id, 'custom-1');
      expect(sheet.id, 'custom-2');
      expect(sub.id, 'custom-3');
    },
  );
  test('model copyWith preserves untouched fields and clears nullable fields via callbacks', () {
    final savedAt = DateTime(2026, 12, 5, 9);
    final later = DateTime(2026, 12, 5, 10);

    final sub = Submission(
      id: 's1',
      exam: 'Day 1',
      student: 'Kim',
      attempt: 1,
      imagePaths: const ['/p1.jpg'],
      savedAt: savedAt,
      error: '전송 실패',
    );
    final subKept = sub.copyWith(imagePaths: const ['/p2.jpg']);
    expect(subKept.id, 's1');
    expect(subKept.exam, 'Day 1');
    expect(subKept.student, 'Kim');
    expect(subKept.attempt, 1);
    expect(subKept.imagePaths, ['/p2.jpg']);
    expect(subKept.savedAt, savedAt);
    expect(subKept.error, '전송 실패');

    final subCleared = sub.copyWith(
      exam: 'Day 2',
      student: 'Lee',
      attempt: 2,
      savedAt: later,
      error: () => null,
    );
    expect(subCleared.id, 's1');
    expect(subCleared.exam, 'Day 2');
    expect(subCleared.student, 'Lee');
    expect(subCleared.attempt, 2);
    expect(subCleared.imagePaths, ['/p1.jpg']);
    expect(subCleared.savedAt, later);
    expect(subCleared.error, isNull);

    final items = keyItems({1: 'apple'});
    final sheet = KeySheet(
      id: 'k1',
      exam: 'Day 1',
      imagePaths: const ['/k1.jpg'],
      savedAt: savedAt,
      items: items,
      error: '추출 실패',
    );
    final sheetKept = sheet.copyWith(imagePaths: const ['/k2.jpg']);
    expect(sheetKept.id, 'k1');
    expect(sheetKept.exam, 'Day 1');
    expect(sheetKept.imagePaths, ['/k2.jpg']);
    expect(sheetKept.savedAt, savedAt);
    expect(sheetKept.items, items);
    expect(sheetKept.error, '추출 실패');

    final sheetCleared = sheet.copyWith(
      exam: 'Day 2',
      savedAt: later,
      items: () => null,
      error: () => null,
    );
    expect(sheetCleared.id, 'k1');
    expect(sheetCleared.exam, 'Day 2');
    expect(sheetCleared.imagePaths, ['/k1.jpg']);
    expect(sheetCleared.savedAt, later);
    expect(sheetCleared.items, isNull);
    expect(sheetCleared.error, isNull);

    final key = AnswerKey('a1', 'Day 1', items, imagePaths: const ['/a1.jpg']);
    final nextItems = keyItems({1: 'banana'});
    final keyUpdated = key.copyWith(items: nextItems);
    expect(keyUpdated.id, 'a1');
    expect(keyUpdated.name, 'Day 1');
    expect(keyUpdated.items, nextItems);
    expect(keyUpdated.imagePaths, ['/a1.jpg']);

    final result = GradeResult(
      id: 'r1',
      exam: 'Day 1',
      student: 'Kim',
      imagePaths: const ['/p1.jpg'],
      date: savedAt,
      items: const [],
    );
    final checked = result.copyWith(checked: true);
    expect(checked.id, 'r1');
    expect(checked.exam, 'Day 1');
    expect(checked.checked, isTrue);
    expect(checked.copyWith(exam: 'Day 2').checked, isTrue);
  });
}

class _KeyProvider extends VlmProvider {
  int calls = 0;
  bool fail = false;
  final texts = <String>[];
  @override
  Future<String> readKeyText(ApiConfig config, String text) async {
    texts.add(text);
    if (fail) throw const ApiFailure('한도 초과');
    return '{"items":[{"index":1,"context":"apple"},'
        '{"index":2,"context":"pear"}]}';
  }

  @override
  Future<String> readKey(ApiConfig config, List<Uint8List> photos) async {
    calls++;
    if (fail) throw const ApiFailure('한도 초과');
    return '{"items":[{"index":1,"context":"apple"},'
        '{"index":2,"context":"I have a ___.","review":"가려짐"}]}';
  }
}

AnswerKey plainKey(String id, String name, Map<int, String> answers) =>
    AnswerKey(id, name, [
      for (final entry in answers.entries)
        KeyItem(index: entry.key, context: entry.value),
    ]);
