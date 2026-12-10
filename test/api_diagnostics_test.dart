import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/data/diagnostic_log.dart';
import 'package:wordmark/data/vlm_provider.dart';

import 'support/http_adapters.dart';

class TimeoutAdapter implements HttpClientAdapter {
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancel,
  ) async {
    throw DioException(
      requestOptions: options,
      type: DioExceptionType.receiveTimeout,
    );
  }
}

void main() {
  late DiagnosticLog log;

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('wordmark-api-log-');
    log = DiagnosticLog(() async => root);
    addTearDown(() => root.delete(recursive: true));
  });

  test('API diagnostics retain status while redacting credentials and image data', () async {
    final encoded = base64Encode(Uint8List(150));
    final errorBody = {
      'error': {
        'code': 503,
        'status': 'UNAVAILABLE',
        'message':
            'Model busy. Retry later. Key secret-value. data:image/jpeg;base64,$encoded',
      },
    };
    final adapter = CatalogAdapter(List.filled(3, errorBody))..status = 503;
    final dio = Dio()..httpClientAdapter = adapter;
    try {
      await log.session.run(
        () => VlmProvider(dio, (_) async {}).readKey(
          const ApiConfig(Vendor.gemini, 'gemini-3.8-flash', 'secret-value'),
          [
            Uint8List.fromList([1]),
          ],
        ),
      );
      fail('expected API error');
    } on ApiFailure catch (e) {
      expect(e.message, contains('HTTP 503'));
      expect(e.message, contains('Model busy'));
      expect(e.message, isNot(contains('secret-value')));
      expect(e.message, isNot(contains(encoded)));
    }
    final snapshot = utf8.decode(await log.snapshot());
    final rows = const LineSplitter()
        .convert(snapshot)
        .map((line) => jsonDecode(line) as Map<String, dynamic>);
    final failures = rows.where((row) => row['failure'] == 'http').toList();
    expect(failures, hasLength(3));
    expect(failures.map((row) => row['httpStatus']), everyElement(503));
    expect(failures.map((row) => row['vendor']), everyElement('gemini'));
    expect(snapshot, isNot(contains('Model busy')));
    expect(snapshot, isNot(contains('secret-value')));
    expect(snapshot, isNot(contains(encoded)));
  });
  test('timeouts are distinguished from provider HTTP errors', () async {
    final dio = Dio()..httpClientAdapter = TimeoutAdapter();
    await expectLater(
      VlmProvider(dio).readStudent(
        const ApiConfig(Vendor.gemini, 'vision', 'secret'),
        [Uint8List(1)],
        const {"items": []},
      ),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('시간이 초과'),
            contains('receiveTimeout'),
            contains('HTTP 응답 없음'),
          ),
        ),
      ),
    );
  });
  group('empty or cut replies explain why', () {
    Future<String> failure(Vendor vendor, Map<String, dynamic> reply) async {
      final dio = Dio()..httpClientAdapter = CatalogAdapter([reply]);
      try {
        await log.session.run(
          () => VlmProvider(dio)
              .readKey(ApiConfig(vendor, 'vision', 'secret'), [Uint8List(1)]),
        );
      } on ApiFailure catch (e) {
        return e.message;
      }
      fail('expected ApiFailure');
    }

    test('Gemini thinking that uses up the output limit', () async {
      final message = await failure(Vendor.gemini, {
        'candidates': [
          {
            'content': {'role': 'model'},
            'finishReason': 'MAX_TOKENS',
          },
        ],
        'usageMetadata': {
          'candidatesTokenCount': 0,
          'thoughtsTokenCount': 8190,
        },
      });
      expect(message, contains('출력 한도(30000토큰)'));
      expect(message, contains('8190토큰을 생각'));
      final snapshot = utf8.decode(await log.snapshot());
      final last = jsonDecode(const LineSplitter().convert(snapshot).last);
      expect(last, containsPair('failure', 'outputLimit'));
      expect(last, containsPair('finish', 'MAX_TOKENS'));
      expect(last, containsPair('thinkingTokens', 8190));
      expect(snapshot, isNot(contains('secret')));
    });
    test('Gemini partial text cut at the limit is not used', () async {
      final message = await failure(Vendor.gemini, {
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': '1,1,app'},
              ],
            },
            'finishReason': 'MAX_TOKENS',
          },
        ],
      });
      expect(message, contains('응답이 잘렸습니다'));
    });
    test('Gemini recitation, safety and blocked prompts', () async {
      expect(
        await failure(Vendor.gemini, {
          'candidates': [
            {'finishReason': 'RECITATION'},
          ],
        }),
        contains('RECITATION'),
      );
      expect(
        await failure(Vendor.gemini, {
          'candidates': [
            {'finishReason': 'SAFETY'},
          ],
        }),
        contains('안전 필터'),
      );
      expect(
        await failure(Vendor.gemini, {
          'promptFeedback': {'blockReason': 'OTHER'},
        }),
        contains('거부했습니다 (OTHER)'),
      );
    });
    test('thought parts are not taken as the answer', () async {
      expect(
        await failure(Vendor.gemini, {
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'thinking...', 'thought': true},
                ],
              },
              'finishReason': 'STOP',
            },
          ],
        }),
        contains('빈 응답을 반환했습니다 (종료 사유: STOP)'),
      );
    });
    test('OpenAI and Claude limits and refusals', () async {
      expect(
        await failure(Vendor.openai, {
          'choices': [
            {
              'message': {'content': null},
              'finish_reason': 'length',
            },
          ],
          'usage': {
            'completion_tokens': 8192,
            'completion_tokens_details': {'reasoning_tokens': 8000},
          },
        }),
        allOf(contains('출력 한도'), contains('8000토큰')),
      );
      expect(
        await failure(Vendor.openai, {
          'choices': [
            {
              'message': {'content': null, 'refusal': 'cannot help'},
              'finish_reason': 'stop',
            },
          ],
        }),
        contains('거부했습니다 (cannot help)'),
      );
      expect(
        await failure(Vendor.claude, {
          'content': [],
          'stop_reason': 'max_tokens',
        }),
        contains('출력 한도'),
      );
      expect(
        await failure(Vendor.claude, {'content': [], 'stop_reason': 'refusal'}),
        contains('안전 필터'),
      );
    });
  });
}
