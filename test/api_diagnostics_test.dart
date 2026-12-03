import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/data/vlm_provider.dart';

import 'model_catalog_test.dart' show CatalogAdapter;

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
  test('API diagnostics retain status and provider reason while redacting credentials and image data', () async {
    final lines = <String>[];
    final original = debugPrint;
    debugPrint = (String? s, {int? wrapWidth}) {
      if (s != null) lines.add(s);
    };
    addTearDown(() => debugPrint = original);
    final encoded = base64Encode(Uint8List(150));
    final adapter = CatalogAdapter([
      {
        'error': {
          'code': 503,
          'status': 'UNAVAILABLE',
          'message':
              'Model busy. Retry later. Key secret-value. data:image/jpeg;base64,$encoded',
        },
      },
    ])..status = 503;
    final dio = Dio()..httpClientAdapter = adapter;
    try {
      await VlmProvider(dio).readKey(
        const ApiConfig(Vendor.gemini, 'gemini-3.8-flash', 'secret-value'),
        [
          Uint8List.fromList([1]),
        ],
      );
      fail('expected API error');
    } on ApiFailure catch (e) {
      expect(e.message, contains('HTTP 503'));
      expect(e.message, contains('Model busy'));
      expect(e.message, isNot(contains('secret-value')));
      expect(e.message, isNot(contains(encoded)));
    }
    expect(
      lines.single,
      contains('[Wordmark API] POST generativelanguage.googleapis.com'),
    );
    expect(lines.single, contains('HTTP 503'));
    expect(lines.single, isNot(contains('secret-value')));
    expect(lines.single, isNot(contains(encoded)));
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
}
