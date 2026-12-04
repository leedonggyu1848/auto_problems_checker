import 'dart:convert';
import 'dart:typed_data';

import 'vlm_provider.dart';

abstract class VendorAdapter {
  String get rowsField => 'data';
  String get idField => 'id';
  bool supportsGeneration(Map<String, dynamic> model) => true;
  String modelId(String raw) => raw;
  String? nextCursor(Map<String, dynamic> data) => null;
  String get baseUrl;
  Map<String, String> headers(String key);
  String get modelsUrl => '$baseUrl/models';
  String validationUrl(String model) =>
      '$modelsUrl/${Uri.encodeComponent(model)}';
  String generationUrl(String model);
  Map<String, dynamic> buildBody(
    ApiConfig c,
    String prompt,
    List<Uint8List> photos,
  );
  ModelReply readReply(Map<String, dynamic> j);
  List<(String, String, List<Map<String, dynamic>>)> reasoningCandidates();
  Map<String, dynamic> modelsQuery(String? cursor) => {'after_id': ?cursor};
  (List<ModelChoice>, String?) parseModels(Map<String, dynamic> data) {
    final models = <ModelChoice>[];
    final rows = data[rowsField] as List? ?? [];
    for (final row in rows) {
      final m = Map<String, dynamic>.from(row as Map);
      if (!supportsGeneration(m)) continue;
      final capabilities = m['capabilities'] as Map?;
      if (capabilities?['image_input'] is Map &&
          capabilities!['image_input']['supported'] == false) {
        continue;
      }
      final raw = m[idField] as String?;
      if (raw == null || raw.isEmpty) continue;
      final id = modelId(raw);
      final label = (m['displayName'] ?? m['display_name'] ?? id) as String;
      models.add(ModelChoice(id, label));
    }
    final cursor = nextCursor(data);

    return (models, cursor);
  }
}

VendorAdapter adapterFor(Vendor vendor) => switch (vendor) {
  Vendor.gemini => GeminiAdapter(),
  Vendor.openai => OpenAIAdapter(),
  Vendor.claude => ClaudeAdapter(),
};

class GeminiAdapter extends VendorAdapter {
  @override
  String get rowsField => 'models';
  @override
  String get idField => 'name';
  @override
  bool supportsGeneration(Map<String, dynamic> model) =>
      (model['supportedGenerationMethods'] as List? ?? []).contains(
        'generateContent',
      );
  @override
  String modelId(String raw) => raw.replaceFirst(RegExp(r'^models/'), '');
  @override
  Map<String, dynamic> modelsQuery(String? cursor) => {
    'pageSize': 1000,
    'pageToken': ?cursor,
  };
  @override
  String? nextCursor(Map<String, dynamic> data) {
    final cursor = data['nextPageToken'] as String?;
    return cursor == '' ? null : cursor;
  }

  @override
  String get baseUrl => 'https://generativelanguage.googleapis.com/v1beta';
  @override
  Map<String, String> headers(String key) => {'x-goog-api-key': key};
  @override
  String generationUrl(String model) =>
      '$modelsUrl/${Uri.encodeComponent(model)}:generateContent';
  @override
  Map<String, dynamic> buildBody(
    ApiConfig c,
    String prompt,
    List<Uint8List> photos,
  ) {
    final reasoning = c.reasoning?.fields ?? const {};
    final encodedPhotos = photos.map(base64Encode).toList();
    return {
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': prompt},
            for (final encoded in encodedPhotos)
              {
                'inline_data': {'mime_type': 'image/jpeg', 'data': encoded},
              },
          ],
        },
      ],
      'generationConfig': {
        'maxOutputTokens': VlmProvider.maxOutputTokens,
        ...reasoning,
      },
    };
  }

  @override
  List<(String, String, List<Map<String, dynamic>>)> reasoningCandidates() => [
    (
      'off',
      '끄기',
      [
        {
          'thinkingConfig': {'thinkingBudget': 0},
        },
      ],
    ),
    for (final (id, label, budget) in [
      ('low', '낮음', 1024),
      ('medium', '중간', 8192),
      ('high', '높음', 24576),
    ])
      (
        id,
        label,
        [
          {
            'thinkingConfig': {'thinkingLevel': id},
          },
          {
            'thinkingConfig': {'thinkingBudget': budget},
          },
        ],
      ),
  ];
  @override
  ModelReply readReply(Map<String, dynamic> j) {
    final candidates = j['candidates'] as List? ?? const [];
    final first = candidates.isEmpty ? null : map(candidates.first);
    final parts = map(first?['content'])?['parts'] as List? ?? const [];
    final usage = map(j['usageMetadata']);
    return ModelReply(
      text: [
        for (final p in parts)
          if (p is Map && p['text'] is String && p['thought'] != true)
            p['text'] as String,
      ].join('\n'),
      finish: first?['finishReason'] as String?,
      blocked: map(j['promptFeedback'])?['blockReason'] as String?,
      inputTokens: number(usage?['promptTokenCount']),
      outputTokens: number(usage?['candidatesTokenCount']),
      thinkingTokens: number(usage?['thoughtsTokenCount']),
      billedOutputTokens: usage == null
          ? null
          : (number(usage['candidatesTokenCount']) ?? 0) +
                (number(usage['thoughtsTokenCount']) ?? 0),
    );
  }
}

class OpenAIAdapter extends VendorAdapter {
  @override
  String get baseUrl => 'https://api.openai.com/v1';
  @override
  Map<String, String> headers(String key) => {'Authorization': 'Bearer $key'};
  @override
  String generationUrl(String model) => '$baseUrl/chat/completions';
  @override
  Map<String, dynamic> buildBody(
    ApiConfig c,
    String prompt,
    List<Uint8List> photos,
  ) {
    final reasoning = c.reasoning?.fields ?? const {};
    final encodedPhotos = photos.map(base64Encode).toList();
    return {
      'model': c.model,
      'max_completion_tokens': VlmProvider.maxOutputTokens,
      ...reasoning,
      'messages': [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': prompt},
            for (final encoded in encodedPhotos)
              {
                'type': 'image_url',
                'image_url': {'url': 'data:image/jpeg;base64,$encoded'},
              },
          ],
        },
      ],
    };
  }

  @override
  List<(String, String, List<Map<String, dynamic>>)> reasoningCandidates() => [
    (
      'off',
      '끄기',
      [
        {'reasoning_effort': 'none'},
        {'reasoning_effort': 'minimal'},
      ],
    ),
    for (final (id, label) in [('low', '낮음'), ('medium', '중간'), ('high', '높음')])
      (
        id,
        label,
        [
          {'reasoning_effort': id},
        ],
      ),
  ];
  @override
  ModelReply readReply(Map<String, dynamic> j) {
    final choices = j['choices'] as List? ?? const [];
    final first = choices.isEmpty ? null : map(choices.first);
    final message = map(first?['message']);
    final usage = map(j['usage']);
    return ModelReply(
      text: message?['content'] as String? ?? '',
      finish: first?['finish_reason'] as String?,
      blocked: message?['refusal'] as String?,
      inputTokens: number(usage?['prompt_tokens']),
      outputTokens: number(usage?['completion_tokens']),
      billedOutputTokens: number(usage?['completion_tokens']),
      thinkingTokens: number(
        map(usage?['completion_tokens_details'])?['reasoning_tokens'],
      ),
    );
  }
}

class ClaudeAdapter extends VendorAdapter {
  @override
  Map<String, dynamic> modelsQuery(String? cursor) => {
    'limit': 1000,
    'after_id': ?cursor,
  };
  @override
  String? nextCursor(Map<String, dynamic> data) {
    var cursor = data['has_more'] == true ? data['last_id'] as String? : null;
    if (cursor == '') cursor = null;
    if (data['has_more'] == true && cursor == null) {
      throw const ApiFailure('모델 목록의 다음 페이지를 읽지 못했습니다. 다시 불러오세요.');
    }
    return cursor;
  }

  @override
  String get baseUrl => 'https://api.anthropic.com/v1';
  @override
  Map<String, String> headers(String key) => {
    'x-api-key': key,
    'anthropic-version': '2023-06-01',
  };
  @override
  String generationUrl(String model) => '$baseUrl/messages';
  @override
  Map<String, dynamic> buildBody(
    ApiConfig c,
    String prompt,
    List<Uint8List> photos,
  ) {
    final reasoning = c.reasoning?.fields ?? const {};
    final encodedPhotos = photos.map(base64Encode).toList();
    return {
      'model': c.model,
      'max_tokens': VlmProvider.maxOutputTokens,
      ...reasoning,
      'messages': [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': prompt},
            for (final encoded in encodedPhotos)
              {
                'type': 'image',
                'source': {
                  'type': 'base64',
                  'media_type': 'image/jpeg',
                  'data': encoded,
                },
              },
          ],
        },
      ],
    };
  }

  @override
  List<(String, String, List<Map<String, dynamic>>)> reasoningCandidates() => [
    for (final (id, label, budget) in [
      ('low', '낮음', 2048),
      ('medium', '중간', 8192),
      ('high', '높음', 16384),
    ])
      (
        id,
        label,
        [
          {
            'thinking': {'type': 'enabled', 'budget_tokens': budget},
          },
        ],
      ),
  ];
  @override
  ModelReply readReply(Map<String, dynamic> j) {
    final usage = map(j['usage']);
    return ModelReply(
      text: [
        for (final p in j['content'] as List? ?? const [])
          if (p is Map && p['type'] == 'text' && p['text'] is String)
            p['text'] as String,
      ].join('\n'),
      finish: j['stop_reason'] as String?,
      inputTokens: number(usage?['input_tokens']),
      outputTokens: number(usage?['output_tokens']),
      billedOutputTokens: number(usage?['output_tokens']),
    );
  }
}

Map<String, dynamic>? map(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : null;
int? number(Object? v) => v is int ? v : null;
