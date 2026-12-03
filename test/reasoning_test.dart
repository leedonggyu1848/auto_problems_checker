import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/data/api_settings.dart';
import 'package:wordmark/data/vlm_provider.dart';

/// Answers 400 for request bodies [rejects] matches, 200 otherwise, and
/// records every body it receives.
class ProbeAdapter implements HttpClientAdapter {
  final bool Function(Map<String, dynamic> body) rejects;
  int status = 400;
  final bodies = <Map<String, dynamic>>[];
  ProbeAdapter(this.rejects);
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = Map<String, dynamic>.from(options.data as Map);
    bodies.add(body);
    final bad = rejects(body);
    return ResponseBody.fromString(
      jsonEncode(bad ? {'error': 'unsupported'} : {'ok': true}),
      bad ? status : 200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

Future<List<ReasoningOption>> probe(
  Vendor vendor,
  bool Function(Map<String, dynamic>) rejects,
) {
  final dio = Dio()..httpClientAdapter = ProbeAdapter(rejects);
  return VlmProvider(dio).probeReasoning(ApiConfig(vendor, 'm', 'secret'));
}

void main() {
  test('requests use a 30000 output limit and put reasoning in place', () {
    const fields = {
      'thinkingConfig': {'thinkingLevel': 'low'},
    };
    final (_, _, gemini) = VlmProvider.request(
      const ApiConfig(
        Vendor.gemini,
        'm',
        'k',
        reasoning: ReasoningOption('low', '낮음', fields),
      ),
      'p',
      const [],
    );
    expect(gemini['generationConfig'], {
      'maxOutputTokens': 30000,
      'thinkingConfig': {'thinkingLevel': 'low'},
    });
    final (_, _, openai) = VlmProvider.request(
      const ApiConfig(
        Vendor.openai,
        'm',
        'k',
        reasoning: ReasoningOption('high', '높음', {'reasoning_effort': 'high'}),
      ),
      'p',
      const [],
    );
    expect(openai['max_completion_tokens'], 30000);
    expect(openai['reasoning_effort'], 'high');
    final (_, _, claude) = VlmProvider.request(
      const ApiConfig(Vendor.claude, 'm', 'k'),
      'p',
      const [],
    );
    expect(claude['max_tokens'], 30000);
    expect(claude.containsKey('thinking'), isFalse);
  });

  test('Gemini falls back from thinkingLevel to thinkingBudget', () async {
    final options = await probe(Vendor.gemini, (b) {
      final thinking = (b['generationConfig'] as Map)['thinkingConfig'];
      return thinking is Map && thinking.containsKey('thinkingLevel');
    });
    expect(options.map((o) => o.id), ['auto', 'off', 'low', 'medium', 'high']);
    expect(options[2].fields, {
      'thinkingConfig': {'thinkingBudget': 1024},
    });
  });

  test(
    'a model that cannot turn thinking off keeps the other levels',
    () async {
      final options = await probe(Vendor.gemini, (b) {
        final thinking = (b['generationConfig'] as Map)['thinkingConfig'];
        return thinking is Map && thinking['thinkingBudget'] == 0;
      });
      expect(options.map((o) => o.id), ['auto', 'low', 'medium', 'high']);
      expect(options[1].fields, {
        'thinkingConfig': {'thinkingLevel': 'low'},
      });
    },
  );

  test(
    'OpenAI tries none then minimal; non-reasoning models keep default',
    () async {
      final options = await probe(
        Vendor.openai,
        (b) => b['reasoning_effort'] == 'none',
      );
      expect(options.map((o) => o.id), [
        'auto',
        'off',
        'low',
        'medium',
        'high',
      ]);
      expect(options[1].fields, {'reasoning_effort': 'minimal'});
      final plain = await probe(
        Vendor.openai,
        (b) => b.containsKey('reasoning_effort'),
      );
      expect(plain.map((o) => o.id), ['auto']);
    },
  );

  test('Claude thinking budgets fit under the output limit', () async {
    final options = await probe(Vendor.claude, (_) => false);
    expect(options.map((o) => o.id), ['auto', 'low', 'medium', 'high']);
    for (final o in options.skip(1)) {
      final budget = (o.fields['thinking'] as Map)['budget_tokens'] as int;
      expect(budget, lessThan(VlmProvider.maxOutputTokens));
    }
  });

  test(
    'a model rejecting the output limit or a bad key fails clearly',
    () async {
      await expectLater(
        probe(Vendor.openai, (_) => true),
        throwsA(
          isA<ApiFailure>().having((e) => e.message, 'm', contains('30000')),
        ),
      );
      final adapter = ProbeAdapter((_) => true)..status = 401;
      final dio = Dio()..httpClientAdapter = adapter;
      await expectLater(
        VlmProvider(dio)
            .probeReasoning(const ApiConfig(Vendor.openai, 'm', 'secret')),
        throwsA(
          isA<ApiFailure>().having((e) => e.message, 'm', contains('API 키')),
        ),
      );
      expect(adapter.bodies, hasLength(1));
    },
  );

  test('probe requests are tiny text requests without images', () async {
    final adapter = ProbeAdapter((_) => false);
    final dio = Dio()..httpClientAdapter = adapter;
    await VlmProvider(dio)
        .probeReasoning(const ApiConfig(Vendor.claude, 'm', 'secret'));
    final content = adapter.bodies.first['messages'][0]['content'] as List;
    expect(content, hasLength(1));
    expect(content.single['text'], 'Reply with OK.');
  });

  test('saved settings keep the chosen reasoning level', () {
    final settings = ApiSettings();
    final parsed = settings.parse({
      'provider': 'gemini',
      'model': 'm',
      'api_key': 'k',
      'reasoning': const ReasoningOption('low', '낮음', {
        'thinkingConfig': {'thinkingBudget': 1024},
      }).toJson(),
    });
    expect(parsed.reasoning!.id, 'low');
    expect(parsed.reasoning!.fields['thinkingConfig'], {
      'thinkingBudget': 1024,
    });
    expect(
      settings.parse({
        'provider': 'gemini',
        'model': 'm',
        'api_key': 'k',
      }).reasoning,
      isNull,
    );
  });
}
