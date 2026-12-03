import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/data/vlm_provider.dart';

class _Step {
  final int? status;
  final Object? body;
  final Map<String, List<String>> headers;
  final DioExceptionType? errorType;

  const _Step.response(this.status, this.body, {this.headers = const {}})
    : errorType = null;

  const _Step.error(this.errorType)
    : status = null,
      body = null,
      headers = const {};
}

class _SequenceAdapter implements HttpClientAdapter {
  final List<_Step> steps;
  int calls = 0;

  _SequenceAdapter(this.steps);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final step = steps[calls++];
    if (step.errorType != null) {
      throw DioException(requestOptions: options, type: step.errorType!);
    }
    return ResponseBody.fromString(
      step.body is String ? step.body as String : jsonEncode(step.body),
      step.status!,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
        ...step.headers,
      },
    );
  }
}

Map<String, dynamic> _geminiOk(
  String text, {
  int? inputTokens,
  int? outputTokens,
}) => {
  'candidates': [
    {
      'content': {
        'parts': [
          {'text': text},
        ],
      },
      'finishReason': 'STOP',
    },
  ],
  if (inputTokens != null || outputTokens != null)
    'usageMetadata': {
      'promptTokenCount': ?inputTokens,
      'candidatesTokenCount': ?outputTokens,
    },
};

Future<void> Function(Duration) _recordSleeps(List<Duration> log) => (d) async {
  log.add(d);
};

const _config = ApiConfig(Vendor.gemini, 'gemini-test', 'secret');
final _photo = Uint8List.fromList([1, 2, 3]);

void main() {
  test('503 then 200 succeeds with 2 calls and reports usage once', () async {
    final adapter = _SequenceAdapter([
      const _Step.response(503, {
        'error': {'message': 'overloaded'},
      }),
      _Step.response(
        200,
        _geminiOk('{"items":[]}', inputTokens: 100, outputTokens: 25),
      ),
    ]);
    final sleeps = <Duration>[];
    final retries = <(int, int, Duration)>[];
    final usages = <TokenUsage>[];
    final provider =
        VlmProvider(
            Dio()..httpClientAdapter = adapter,
            _recordSleeps(sleeps),
            null,
            Random(0),
          )
          ..onRetry = (a, m, w) {
            retries.add((a, m, w));
          }
          ..onUsage = usages.add;

    final result = await provider.readKey(_config, [_photo]);
    expect(result, '{"items":[]}');
    expect(adapter.calls, 2);
    expect(sleeps, hasLength(1));
    expect(sleeps.single, greaterThanOrEqualTo(const Duration(seconds: 2)));
    expect(sleeps.single, lessThan(const Duration(milliseconds: 2500)));
    expect(retries, [(2, 3, sleeps.single)]);
    expect(usages, hasLength(1));
    expect((usages.single.input, usages.single.output), (100, 25));
  });

  test('429 with retry-after: 3 waits exact 3s and retries', () async {
    final adapter = _SequenceAdapter([
      const _Step.response(
        429,
        {
          'error': {'message': 'rate limited'},
        },
        headers: {
          'Retry-After': ['3'],
        },
      ),
      _Step.response(200, _geminiOk('{"ok":[1],"wrong":[]}')),
    ]);
    final sleeps = <Duration>[];
    final retries = <(int, int, Duration)>[];
    final provider = VlmProvider(
      Dio()..httpClientAdapter = adapter,
      _recordSleeps(sleeps),
    )..onRetry = (a, m, w) => retries.add((a, m, w));

    final result = await provider.readStudent(
      _config,
      [_photo],
      const {'items': []},
    );
    expect(result, '{"ok":[1],"wrong":[]}');
    expect(adapter.calls, 2);
    expect(sleeps, [const Duration(seconds: 3)]);
    expect(retries, [(2, 3, const Duration(seconds: 3))]);
  });

  test('429 with HTTP-date retry-after uses delta until date', () async {
    final fixedNow = DateTime.utc(2026, 12, 4, 0, 0, 10);
    final adapter = _SequenceAdapter([
      const _Step.response(
        429,
        {
          'error': {'message': 'rate limited'},
        },
        headers: {
          'retry-after': ['Fri, 04 Dec 2026 00:00:25 GMT'],
        },
      ),
      _Step.response(200, _geminiOk('ok')),
    ]);
    final sleeps = <Duration>[];
    final provider = VlmProvider(
      Dio()..httpClientAdapter = adapter,
      _recordSleeps(sleeps),
      () => fixedNow,
    );

    expect(await provider.readKey(_config, [_photo]), 'ok');
    expect(adapter.calls, 2);
    expect(sleeps, [const Duration(seconds: 15)]);
  });

  test('past HTTP-date retry-after waits zero; malformed header falls back to backoff', () async {
    final fixedNow = DateTime.utc(2026, 12, 4, 0, 0, 30);
    final adapter = _SequenceAdapter([
      const _Step.response(
        429,
        {},
        headers: {
          'retry-after': ['Fri, 04 Dec 2026 00:00:10 GMT'],
        },
      ),
      const _Step.response(
        503,
        {},
        headers: {
          'retry-after': ['not-a-valid-header'],
        },
      ),
      _Step.response(200, _geminiOk('ok')),
    ]);
    final sleeps = <Duration>[];
    final provider = VlmProvider(
      Dio()..httpClientAdapter = adapter,
      _recordSleeps(sleeps),
      () => fixedNow,
      Random(1),
    );

    expect(await provider.readKey(_config, [_photo]), 'ok');
    expect(adapter.calls, 3);
    expect(sleeps, hasLength(2));
    expect(sleeps[0], Duration.zero);
    expect(sleeps[1], greaterThanOrEqualTo(const Duration(seconds: 6)));
    expect(sleeps[1], lessThan(const Duration(milliseconds: 6500)));
  });

  test(
    '429 with retry-after > 60s does not retry and keeps existing text',
    () async {
      final adapter = _SequenceAdapter([
        const _Step.response(
          429,
          {
            'error': {'message': 'quota exhausted'},
          },
          headers: {
            'retry-after': ['120'],
          },
        ),
      ]);
      final sleeps = <Duration>[];
      final retries = <(int, int, Duration)>[];
      final provider = VlmProvider(
        Dio()..httpClientAdapter = adapter,
        _recordSleeps(sleeps),
      )..onRetry = (a, m, w) => retries.add((a, m, w));

      await expectLater(
        provider.readKey(_config, [_photo]),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.message,
            'message',
            allOf(contains('한도'), isNot(contains('자동 재시도 후에도'))),
          ),
        ),
      );
      expect(adapter.calls, 1);
      expect(sleeps, isEmpty);
      expect(retries, isEmpty);
    },
  );

  test('429 with HTTP-date retry-after > 60s does not retry', () async {
    final fixedNow = DateTime.utc(2026, 12, 4, 0, 0, 0);
    final adapter = _SequenceAdapter([
      const _Step.response(
        429,
        {},
        headers: {
          'retry-after': ['Fri, 04 Dec 2026 00:02:00 GMT'],
        },
      ),
    ]);
    final sleeps = <Duration>[];
    final provider = VlmProvider(
      Dio()..httpClientAdapter = adapter,
      _recordSleeps(sleeps),
      () => fixedNow,
    );

    await expectLater(
      provider.readKey(_config, [_photo]),
      throwsA(isA<ApiFailure>()),
    );
    expect(adapter.calls, 1);
    expect(sleeps, isEmpty);
  });

  test('429 with retry-after: 60 is honored at the 60s cap', () async {
    final adapter = _SequenceAdapter([
      const _Step.response(
        429,
        {},
        headers: {
          'retry-after': ['60'],
        },
      ),
      _Step.response(200, _geminiOk('ok')),
    ]);
    final sleeps = <Duration>[];
    final provider = VlmProvider(
      Dio()..httpClientAdapter = adapter,
      _recordSleeps(sleeps),
    );

    expect(await provider.readKey(_config, [_photo]), 'ok');
    expect(adapter.calls, 2);
    expect(sleeps, [const Duration(seconds: 60)]);
  });

  test(
    '3x 503 fails after 3 calls with 2s then 6s backoff and matching onRetry',
    () async {
      final adapter = _SequenceAdapter([
        const _Step.response(503, {
          'error': {'message': 'busy 1'},
        }),
        const _Step.response(503, {
          'error': {'message': 'busy 2'},
        }),
        const _Step.response(503, {
          'error': {'message': 'busy 3'},
        }),
      ]);
      final sleeps = <Duration>[];
      final retries = <(int, int, Duration)>[];
      final usages = <TokenUsage>[];
      final provider =
          VlmProvider(
              Dio()..httpClientAdapter = adapter,
              _recordSleeps(sleeps),
              null,
              Random(7),
            )
            ..onRetry = (a, m, w) {
              retries.add((a, m, w));
            }
            ..onUsage = usages.add;

      await expectLater(
        provider.readKey(_config, [_photo]),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.message,
            'message',
            allOf(contains('HTTP 503'), contains('busy 3')),
          ),
        ),
      );
      expect(adapter.calls, 3);
      expect(sleeps, hasLength(2));
      expect(sleeps[0], greaterThanOrEqualTo(const Duration(seconds: 2)));
      expect(sleeps[0], lessThan(const Duration(milliseconds: 2500)));
      expect(sleeps[1], greaterThanOrEqualTo(const Duration(seconds: 6)));
      expect(sleeps[1], lessThan(const Duration(milliseconds: 6500)));
      expect(retries, [(2, 3, sleeps[0]), (3, 3, sleeps[1])]);
      expect(usages, isEmpty);
    },
  );

  test('3x 429 reports exhausted automatic retry message', () async {
    final adapter = _SequenceAdapter([
      const _Step.response(429, {}),
      const _Step.response(429, {}),
      const _Step.response(429, {}),
    ]);
    final provider = VlmProvider(
      Dio()..httpClientAdapter = adapter,
      (_) async {},
    );

    await expectLater(
      provider.readKey(_config, [_photo]),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.message,
          'message',
          allOf(contains('자동 재시도 후에도 실패했습니다'), contains('HTTP 429')),
        ),
      ),
    );
    expect(adapter.calls, 3);
  });

  test(
    'retries on 500, 502, 504, 529, connectionTimeout, connectionError',
    () async {
      final cases = <_Step>[
        const _Step.response(500, {}),
        const _Step.response(502, {}),
        const _Step.response(504, {}),
        const _Step.response(529, {}),
        const _Step.error(DioExceptionType.connectionTimeout),
        const _Step.error(DioExceptionType.connectionError),
      ];
      for (final first in cases) {
        final adapter = _SequenceAdapter([
          first,
          _Step.response(200, _geminiOk('ok')),
        ]);
        final sleeps = <Duration>[];
        final provider = VlmProvider(
          Dio()..httpClientAdapter = adapter,
          _recordSleeps(sleeps),
        );
        expect(await provider.readKey(_config, [_photo]), 'ok');
        expect(adapter.calls, 2);
        expect(sleeps, hasLength(1));
      }
    },
  );

  test('does not retry 400/401/403/404/413, send/receiveTimeout, cancel, or bad content', () async {
    final nonRetryable = <_Step>[
      const _Step.response(400, {}),
      const _Step.response(401, {}),
      const _Step.response(403, {}),
      const _Step.response(404, {}),
      const _Step.response(413, {}),
      const _Step.error(DioExceptionType.sendTimeout),
      const _Step.error(DioExceptionType.receiveTimeout),
      const _Step.error(DioExceptionType.cancel),
      const _Step.error(DioExceptionType.badCertificate),
      const _Step.response(200, {
        'candidates': [
          {
            'content': {'role': 'model'},
            'finishReason': 'MAX_TOKENS',
          },
        ],
        'usageMetadata': {'promptTokenCount': 10, 'candidatesTokenCount': 50},
      }),
      const _Step.response(200, 'not-a-json-map'),
    ];
    for (final step in nonRetryable) {
      final adapter = _SequenceAdapter([step]);
      final sleeps = <Duration>[];
      final retries = <(int, int, Duration)>[];
      final provider = VlmProvider(
        Dio()..httpClientAdapter = adapter,
        _recordSleeps(sleeps),
      )..onRetry = (a, m, w) => retries.add((a, m, w));

      await expectLater(
        provider.readKey(_config, [_photo]),
        throwsA(isA<ApiFailure>()),
      );
      expect(adapter.calls, 1);
      expect(sleeps, isEmpty);
      expect(retries, isEmpty);
    }
  });

  test(
    'probeReasoning retries transient errors and does not retry 400',
    () async {
      final adapter = _SequenceAdapter([
        // Baseline check: 503 then 200
        const _Step.response(503, {}),
        const _Step.response(200, {
          'content': [
            {'type': 'text', 'text': 'OK'},
          ],
          'usage': {'input_tokens': 5, 'output_tokens': 1},
        }),
        // Claude has 3 candidates (low, medium, high): reject all with 400.
        const _Step.response(400, {}),
        const _Step.response(400, {}),
        const _Step.response(400, {}),
      ]);
      final sleeps = <Duration>[];
      final usages = <TokenUsage>[];
      final provider = VlmProvider(
        Dio()..httpClientAdapter = adapter,
        _recordSleeps(sleeps),
      )..onUsage = usages.add;

      final options = await provider.probeReasoning(
        const ApiConfig(Vendor.claude, 'm', 'k'),
      );
      expect(options.map((o) => o.id), ['auto']);
      expect(adapter.calls, 5);
      expect(sleeps, hasLength(1));
      expect(usages, hasLength(1));
      expect((usages.single.input, usages.single.output), (5, 1));
    },
  );

  test('validate and listModels do not retry on 503', () async {
    final validateAdapter = _SequenceAdapter([const _Step.response(503, {})]);
    final sleeps = <Duration>[];
    await expectLater(
      VlmProvider(
        Dio()..httpClientAdapter = validateAdapter,
        _recordSleeps(sleeps),
      ).validate(_config),
      throwsA(isA<ApiFailure>()),
    );
    expect(validateAdapter.calls, 1);
    expect(sleeps, isEmpty);

    final listAdapter = _SequenceAdapter([const _Step.response(503, {})]);
    await expectLater(
      VlmProvider(
        Dio()..httpClientAdapter = listAdapter,
        _recordSleeps(sleeps),
      ).listModels(Vendor.gemini, 'k'),
      throwsA(isA<ApiFailure>()),
    );
    expect(listAdapter.calls, 1);
    expect(sleeps, isEmpty);
  });
}
