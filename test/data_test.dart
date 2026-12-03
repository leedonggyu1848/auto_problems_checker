import 'dart:convert';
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
                {'text': '1,apple,H'},
              ],
            },
          },
        ],
      },
      'api.openai.com' => {
        'choices': [
          {
            'message': {'content': '1,apple,H'},
          },
        ],
      },
      _ => {
        'content': [
          {'type': 'text', 'text': '1,apple,H'},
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
  test('all provider payloads contain indices and image, never key answers or student', () async {
    for (final vendor in Vendor.values) {
      final adapter = Adapter(), dio = Dio();
      dio.httpClientAdapter = adapter;
      final api = VlmProvider(dio);
      expect(
        await api.readStudent(
          ApiConfig(vendor, 'vision', 'secret'),
          [
            Uint8List.fromList([1, 2]),
            Uint8List.fromList([3, 4]),
          ],
          [1, 2],
        ),
        '1,apple,H',
      );
      final body = jsonEncode(adapter.request!.data);
      expect(body, contains('1,2'));
      expect(body, contains('2 images are consecutive pages'));
      expect(body.indexOf('AQI='), greaterThan(-1));
      expect(body.indexOf('AwQ='), greaterThan(body.indexOf('AQI=')));
      expect(body, isNot(contains('secret')));
      expect(body, isNot(contains('expected')));
    }
  });
  test('failed API call retains pending photo across restart, retry produces result', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-test');
    addTearDown(() => dir.delete(recursive: true));
    final adapter = Adapter()..status = 429;
    final dio = Dio()..httpClientAdapter = adapter;
    final store = LocalStore(dir),
        c = AppController(LocalStore(dir), provider: VlmProvider(dio));
    c.config = const ApiConfig(Vendor.openai, 'vision', 'secret');
    await c.run(
      'test',
      () => c.startGrade(
        const AnswerKey('a', 'Exam', {1: 'apple', 2: 'book'}),
        'Student',
        [
          Uint8List.fromList(img.encodeJpg(img.Image(width: 10, height: 10))),
          Uint8List.fromList(img.encodeJpg(img.Image(width: 12, height: 12))),
        ],
      ),
    );
    expect(c.current, isNull);
    expect(c.pending, isNotNull);
    expect(c.error, contains('한도'));
    final state = await store.load();
    expect(state['pending'], isNotNull);
    expect(jsonEncode(state), isNot(contains('secret')));
    final restarted = AppController(store, provider: VlmProvider(dio));
    await restarted.initialize();
    restarted.config = c.config;
    expect(restarted.pending, isNotNull);
    adapter.status = 200;
    await restarted.run('retry', restarted.retry);
    expect(restarted.current!.correctCount, 1);
    expect(restarted.current!.items.last.correct, false);
    expect(restarted.pending, isNull);
    expect(restarted.current!.imagePaths.length, 2);
    expect(restarted.current!.imagePaths, [
      '${dir.path}/answers/Exam/Student/1/p1.jpg',
      '${dir.path}/answers/Exam/Student/1/p2.jpg',
    ]);
    expect(File(restarted.current!.imagePaths.last).existsSync(), isTrue);
    final retried = jsonEncode(adapter.request!.data);
    expect(retried, contains('2 images are consecutive pages'));
    final restored = await store.load();
    expect((restored['results'] as List).length, 1);
    expect(restored['pending'], isNull);
  });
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
    expect(await store.saveAttemptPages('Day 1', '김민수', [page]), [
      '${dir.path}/answers/Day 1/김민수/1/p1.jpg',
    ]);
    expect(await store.saveAttemptPages('Day 1', '김민수', [page, page]), [
      '${dir.path}/answers/Day 1/김민수/2/p1.jpg',
      '${dir.path}/answers/Day 1/김민수/2/p2.jpg',
    ]);
    expect(await store.saveAttemptPages('Day 2', '김민수', [page]), [
      '${dir.path}/answers/Day 2/김민수/1/p1.jpg',
    ]);
    expect(await store.saveAttemptPages('Day 1', '', [page]), [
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
  test('image prep preserves color and limits longest edge', () async {
    final photo = img.Image(width: 2200, height: 40);
    img.fill(photo, color: img.ColorRgb8(180, 100, 80));
    final bytes = await prepareImage(Uint8List.fromList(img.encodePng(photo)));
    final decoded = img.decodeJpg(bytes)!;
    expect(decoded.width, 2048);
    expect(decoded.getPixel(0, 0).r, greaterThan(decoded.getPixel(0, 0).g));
  });
}
