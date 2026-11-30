import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/data/vlm_provider.dart';

class CatalogAdapter implements HttpClientAdapter {
  final List<Map<String, dynamic>> pages;
  final requests = <RequestOptions>[];
  int status = 200;
  CatalogAdapter(this.pages);
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(pages[requests.length - 1]),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

void main() {
  test('Gemini paginates, strips resource prefix, filters methods and deduplicates', () async {
    final a = CatalogAdapter([
      {
        'models': [
          {
            'name': 'models/vision-b',
            'displayName': 'Vision B',
            'supportedGenerationMethods': ['generateContent'],
          },
          {
            'name': 'models/embed',
            'supportedGenerationMethods': ['embedContent'],
          },
        ],
        'nextPageToken': 'second',
      },
      {
        'models': [
          {
            'name': 'models/vision-a',
            'supportedGenerationMethods': ['generateContent'],
          },
          {
            'name': 'models/vision-b',
            'displayName': 'Vision B',
            'supportedGenerationMethods': ['generateContent'],
          },
        ],
      },
    ]);
    final dio = Dio()..httpClientAdapter = a;
    final models = await VlmProvider(dio).listModels(Vendor.gemini, 'secret');
    expect(models.map((m) => m.id), ['vision-a', 'vision-b']);
    expect(models.last.label, 'Vision B');
    expect(a.requests.last.queryParameters['pageToken'], 'second');
    expect(a.requests.first.headers['x-goog-api-key'], 'secret');
    expect(a.requests.first.uri.toString(), isNot(contains('secret')));
  });
  test(
    'Claude follows cursor and excludes explicitly unsupported image input',
    () async {
      final a = CatalogAdapter([
        {
          'data': [
            {'id': 'model-b', 'display_name': 'Model B'},
          ],
          'has_more': true,
          'last_id': 'model-b',
        },
        {
          'data': [
            {
              'id': 'model-a',
              'capabilities': {
                'image_input': {'supported': true},
              },
            },
            {
              'id': 'text-only',
              'capabilities': {
                'image_input': {'supported': false},
              },
            },
          ],
          'has_more': false,
        },
      ]);
      final dio = Dio()..httpClientAdapter = a;
      expect(
        (await VlmProvider(
          dio,
        ).listModels(Vendor.claude, 'key')).map((m) => m.id),
        ['model-a', 'model-b'],
      );
      expect(a.requests.last.queryParameters['after_id'], 'model-b');
      expect(a.requests.first.headers['anthropic-version'], '2023-06-01');
    },
  );
  test(
    'OpenAI uses authenticated model catalog and returns empty lists',
    () async {
      final a = CatalogAdapter([
        {
          'data': [
            {'id': 'vision-model'},
          ],
        },
      ]);
      final dio = Dio()..httpClientAdapter = a;
      expect(
        (await VlmProvider(dio).listModels(Vendor.openai, 'key')).single.id,
        'vision-model',
      );
      expect(a.requests.single.headers['Authorization'], 'Bearer key');
      final empty = CatalogAdapter([
        {'data': []},
      ]);
      dio.httpClientAdapter = empty;
      expect(await VlmProvider(dio).listModels(Vendor.openai, 'key'), isEmpty);
    },
  );
  test('bad authentication reports safe error without exposing key', () async {
    final a = CatalogAdapter([{}])..status = 401;
    final dio = Dio()..httpClientAdapter = a;
    await expectLater(
      VlmProvider(dio).listModels(Vendor.openai, 'secret'),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.message,
          'message',
          isNot(contains('secret')),
        ),
      ),
    );
  });
  test('repeated pagination cursor fails instead of looping', () async {
    final a = CatalogAdapter([
      {'models': [], 'nextPageToken': 'same'},
      {'models': [], 'nextPageToken': 'same'},
    ]);
    final dio = Dio()..httpClientAdapter = a;
    await expectLater(
      VlmProvider(dio).listModels(Vendor.gemini, 'key'),
      throwsA(isA<ApiFailure>()),
    );
    expect(a.requests.length, 2);
  });
}
