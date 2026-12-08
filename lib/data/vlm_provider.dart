import '../domain/limits.dart';

import 'dart:io' show HttpDate, HttpException;
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'diagnostic_log.dart';
import 'vendor_adapter.dart';
import 'prompts.dart' as prompts;

enum Vendor {
  gemini('Gemini'),
  openai('OpenAI'),
  claude('Claude');

  /// Product name shown to users; [name] stays the stored identifier.
  final String label;
  const Vendor(this.label);
}

class ApiConfig {
  final Vendor vendor;
  final String model;
  final String key;

  /// Reasoning setting confirmed for this model; null uses the model default.
  final ReasoningOption? reasoning;
  const ApiConfig(this.vendor, this.model, this.key, {this.reasoning});
}

/// A reasoning level and the request fields that set it, as accepted by a
/// model in a probe request.
class ReasoningOption {
  final String id;
  final String label;

  /// Fields merged into the request: under `generationConfig` for Gemini,
  /// at the top level for OpenAI and Claude.
  final Map<String, dynamic> fields;
  const ReasoningOption(this.id, this.label, this.fields);
  static const auto = ReasoningOption('auto', '모델 기본', {});
  Map<String, dynamic> toJson() => {'id': id, 'label': label, 'fields': fields};
  factory ReasoningOption.fromJson(Map<String, dynamic> j) => ReasoningOption(
    j['id'] as String,
    j['label'] as String,
    Map<String, dynamic>.from(j['fields'] as Map),
  );
  @override
  bool operator ==(Object other) => other is ReasoningOption && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

class ModelChoice {
  final String id;
  final String label;
  const ModelChoice(this.id, this.label);
}

class ApiFailure implements Exception {
  final String message;
  const ApiFailure(this.message);
  @override
  String toString() => message;
}

class VlmProvider {
  final Dio dio;

  /// Maximum attempts for a generation request (initial try plus 2 retries).
  static const maxAttempts = 3;

  /// Maximum `retry-after` delay honored before giving up without retrying.
  static const maxRetryAfter = Duration(seconds: 60);

  static const _backoff = [Duration(seconds: 2), Duration(seconds: 6)];
  static const _jitterMaxMs = 500;
  static const _retryStatuses = {429, 500, 502, 503, 504, 529};
  static const _blockedFinishes = {
    'SAFETY',
    'PROHIBITED_CONTENT',
    'BLOCKLIST',
    'SPII',
    'IMAGE_SAFETY',
    'CONTENT_FILTER',
    'REFUSAL',
  };

  /// Told the tokens of every reply that reports them, including failed or
  /// cut replies, which still cost tokens.
  void Function(TokenUsage usage)? onUsage;

  /// Told before waiting for an automatic retry, with the upcoming 1-based
  /// attempt number (2..[maxAttempts]), [maxAttempts], and the wait duration.
  void Function(int attempt, int maxAttempts, Duration wait)? onRetry;

  final Future<void> Function(Duration) _sleep;
  final DateTime Function() _now;
  final Random _random;

  void _report(Vendor vendor, Object? data) {
    if (onUsage == null || data is! Map) return;
    final reply = readReply(vendor, Map<String, dynamic>.from(data));
    if (reply.inputTokens == null && reply.billedOutputTokens == null) return;
    onUsage!(TokenUsage(reply.inputTokens ?? 0, reply.billedOutputTokens ?? 0));
  }

  VlmProvider([
    Dio? client,
    Future<void> Function(Duration)? sleep,
    DateTime Function()? now,
    Random? random,
  ]) : dio =
           client ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 20),
               // Long outputs with reasoning can take minutes.
               receiveTimeout: const Duration(minutes: 10),
               sendTimeout: const Duration(seconds: 60),
             ),
           ),
       _sleep = sleep ?? Future<void>.delayed,
       _now = now ?? DateTime.now,
       _random = random ?? Random();

  /// Prompts the user edited in settings; the others use their defaults.
  Map<prompts.PromptKind, String> promptOverrides = const {};

  String _template(prompts.PromptKind kind) =>
      promptOverrides[kind] ?? kind.defaultTemplate;

  /// Builds an answer-key reference that a grader model will later receive
  /// together with a student's answer sheet.
  String get keyPrompt => prompts.keyPrompt(_template(prompts.PromptKind.key));
  String keyTextPrompt(String text) =>
      prompts.keyTextPrompt(text, _template(prompts.PromptKind.keyText));
  String studentPrompt(Map<String, dynamic> reference, [int pages = 1]) =>
      prompts.studentPrompt(
        reference,
        pages,
        _template(prompts.PromptKind.student),
      );

  Future<String> readKey(ApiConfig config, List<Uint8List> photos) {
    if (photos.isEmpty || photos.length > maxKeyPhotos) {
      throw const ApiFailure('정답지 사진은 1~$maxKeyPhotos장 선택하세요.');
    }
    if (photos.fold<int>(0, (sum, p) => sum + p.length) > maxKeyPhotoBytes) {
      throw const ApiFailure(
        '전송 사진의 합계가 ${maxKeyPhotoMegabytes}MB를 넘습니다. 사진 수를 줄이세요.',
      );
    }
    return _generate(config, keyPrompt, photos);
  }

  /// Builds the same reference as [readKey] from typed or pasted text.
  Future<String> readKeyText(ApiConfig config, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) throw const ApiFailure('정답지 글자를 입력하세요.');
    if (trimmed.length > maxKeyTextChars) {
      throw const ApiFailure('정답지 글자가 $maxKeyTextChars자를 넘습니다. 나눠서 입력하세요.');
    }
    return _generate(config, keyTextPrompt(trimmed), const []);
  }

  /// Sends every page in one request so answers split across pages keep
  /// their question indices.
  Future<String> readStudent(
    ApiConfig config,
    List<Uint8List> pages,
    Map<String, dynamic> reference,
  ) {
    if (pages.isEmpty) throw const ApiFailure('답안 사진을 한 장 이상 선택하세요.');
    return _generate(config, studentPrompt(reference, pages.length), pages);
  }

  Future<List<ModelChoice>> listModels(Vendor vendor, String key) async {
    final adapter = adapterFor(vendor);
    final url = adapter.modelsUrl;
    final headers = adapter.headers(key);
    final models = <String, ModelChoice>{};
    final seenCursors = <String>{};
    String? cursor;
    try {
      do {
        final query = adapter.modelsQuery(cursor);
        final response = await dio.get<dynamic>(
          url,
          queryParameters: query,
          options: Options(headers: headers),
        );
        final data = Map<String, dynamic>.from(response.data as Map);
        final (page, next) = adapter.parseModels(data);
        for (final model in page) {
          models[model.id] = model;
        }
        cursor = next;
        if (cursor != null && !seenCursors.add(cursor)) {
          throw const ApiFailure('모델 목록 페이지가 반복됩니다. 다시 불러오세요.');
        }
      } while (cursor != null);
      return models.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    } on DioException catch (e) {
      throw _failure(e);
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('모델 목록을 읽지 못했습니다. 다시 불러오세요.');
    }
  }

  Future<void> validate(ApiConfig config) async {
    final adapter = adapterFor(config.vendor);
    final url = adapter.validationUrl(config.model);
    final headers = adapter.headers(config.key);
    try {
      await dio.get<dynamic>(url, options: Options(headers: headers));
    } on DioException catch (e) {
      throw _failure(e);
    }
  }

  /// Output token limit for every generation request.
  static const maxOutputTokens = 30000;

  /// Builds one generation request with [c]'s reasoning fields applied.
  static (String, Map<String, String>, Map<String, dynamic>) request(
    ApiConfig c,
    String prompt,
    List<Uint8List> photos,
  ) {
    final adapter = adapterFor(c.vendor);
    return (
      adapter.generationUrl(c.model),
      adapter.headers(c.key),
      adapter.buildBody(c, prompt, photos),
    );
  }

  /// Candidate reasoning levels per vendor. Each level lists request
  /// variants tried in order; the first one the model accepts is kept.
  static List<(String, String, List<Map<String, dynamic>>)> reasoningCandidates(
    Vendor vendor,
  ) => adapterFor(vendor).reasoningCandidates();

  /// Asks the model which reasoning levels it accepts by sending a tiny
  /// text request per candidate, all with the full output limit. Levels
  /// rejected with HTTP 400 are left out; the model default always stays.
  Future<List<ReasoningOption>> probeReasoning(ApiConfig config) async {
    Future<bool> accepts(Map<String, dynamic> fields) async {
      final (url, headers, body) = request(
        ApiConfig(
          config.vendor,
          config.model,
          config.key,
          reasoning: ReasoningOption('probe', '', fields),
        ),
        'Reply with OK.',
        const [],
      );
      final response = await _postWithRetry(
        url,
        headers,
        body,
        ignore400: true,
      );
      if (response == null) return false;
      _report(config.vendor, response.data);
      return true;
    }

    if (!await accepts(const {})) {
      throw const ApiFailure(
        '이 모델이 출력 토큰 $maxOutputTokens 요청을 받지 않습니다. 다른 모델을 고르세요.',
      );
    }
    final options = [ReasoningOption.auto];
    for (final (id, label, variants) in reasoningCandidates(config.vendor)) {
      for (final fields in variants) {
        if (await accepts(fields)) {
          options.add(ReasoningOption(id, label, fields));
          break;
        }
      }
    }
    return options;
  }

  static bool _isRetryable(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.connectionError) {
      return true;
    }
    if (e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.cancel ||
        e.type == DioExceptionType.badCertificate) {
      return false;
    }
    final status = e.response?.statusCode;
    return status != null && _retryStatuses.contains(status);
  }

  /// Parses a `retry-after` header (delay-seconds or HTTP-date).
  /// Returns `null` when absent or unparseable.
  Duration? _parseRetryAfter(Response<dynamic>? response) {
    final raw = response?.headers.value('retry-after')?.trim();
    if (raw == null || raw.isEmpty) return null;
    final seconds = double.tryParse(raw);
    if (seconds != null && seconds.isFinite) {
      if (seconds < 0) return null;
      if (seconds > maxRetryAfter.inSeconds) {
        return maxRetryAfter + const Duration(seconds: 1);
      }
      return Duration(milliseconds: (seconds * 1000).round());
    }
    try {
      final date = HttpDate.parse(raw);
      final delta = date.difference(_now());
      return delta.isNegative ? Duration.zero : delta;
    } on HttpException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Wait duration before retrying after failed [attempt] (1-based), or `null`
  /// when the server asked to wait longer than [maxRetryAfter].
  Duration? _retryDelay(DioException e, int attempt) {
    final retryAfter = _parseRetryAfter(e.response);
    if (retryAfter != null) {
      if (retryAfter > maxRetryAfter) return null;
      return retryAfter;
    }
    final base = _backoff[attempt - 1];
    final jitter = Duration(milliseconds: _random.nextInt(_jitterMaxMs));
    return base + jitter;
  }

  Future<Response<dynamic>?> _postWithRetry(
    String url,
    Map<String, String> headers,
    Map<String, dynamic> body, {
    bool ignore400 = false,
    DiagnosticTrace? trace,
  }) async {
    for (var attempt = 1; ; attempt++) {
      final step = trace?.start(DiagnosticStage.apiAttempt, attempt: attempt);
      try {
        final response = await dio.post<dynamic>(
          url,
          data: body,
          options: Options(headers: headers),
        );
        step?.succeed(statusCode: response.statusCode);
        return response;
      } on DioException catch (e) {
        step?.fail(
          _diagnosticFailure(e.type),
          statusCode: e.response?.statusCode,
        );
        if (ignore400 && e.response?.statusCode == 400) return null;
        final retried = attempt > 1;
        if (!_isRetryable(e)) {
          throw _failure(e, retried: retried);
        }
        if (attempt >= maxAttempts) {
          trace?.retryStopped(DiagnosticFailure.retryLimit);
          throw _failure(e, retried: retried);
        }
        final wait = _retryDelay(e, attempt);
        if (wait == null) {
          trace?.retryStopped(DiagnosticFailure.retryDelayLimit);
          throw _failure(e, retried: retried);
        }
        trace?.retry(attempt + 1, wait);
        onRetry?.call(attempt + 1, maxAttempts, wait);
        await _sleep(wait);
      } catch (_) {
        step?.fail(DiagnosticFailure.unexpected);
        rethrow;
      }
    }
  }

  static DiagnosticFailure _diagnosticFailure(DioExceptionType type) =>
      switch (type) {
        DioExceptionType.connectionTimeout =>
          DiagnosticFailure.connectionTimeout,
        DioExceptionType.connectionError => DiagnosticFailure.connection,
        DioExceptionType.sendTimeout => DiagnosticFailure.sendTimeout,
        DioExceptionType.receiveTimeout => DiagnosticFailure.receiveTimeout,
        DioExceptionType.transformTimeout => DiagnosticFailure.transformTimeout,
        DioExceptionType.badCertificate => DiagnosticFailure.certificate,
        DioExceptionType.badResponse => DiagnosticFailure.http,
        DioExceptionType.cancel => DiagnosticFailure.cancelled,
        DioExceptionType.unknown => DiagnosticFailure.transport,
      };

  Future<String> _generate(
    ApiConfig c,
    String prompt,
    List<Uint8List> photos,
  ) async {
    final trace = DiagnosticTrace.current;
    final build = trace?.start(
      DiagnosticStage.buildApiRequest,
      vendor: c.vendor,
    );
    final (String url, Map<String, String> headers, Map<String, dynamic> body)
    payload;
    try {
      payload = request(c, prompt, photos);
      build?.succeed();
    } catch (_) {
      build?.fail(DiagnosticFailure.unexpected);
      rethrow;
    }
    final (url, headers, body) = payload;
    final response = (await _postWithRetry(url, headers, body, trace: trace))!;
    final responseStatus = response.statusCode;
    final responseStep = trace?.start(DiagnosticStage.apiResponse);
    try {
      final j = Map<String, dynamic>.from(response.data as Map);
      _report(c.vendor, j);
      final reply = readReply(c.vendor, j);
      final problem = _replyProblem(reply, maxOutputTokens);
      if (problem != null) {
        final finish = reply.finish?.toUpperCase();
        final knownFinish = switch (finish) {
          'STOP' || 'MAX_TOKENS' || 'LENGTH' || 'RECITATION' => finish,
          _ when _blockedFinishes.contains(finish) => finish,
          _ => null,
        };
        debugPrint(
          '[Wordmark API] ${c.vendor.name} · HTTP $responseStatus · '
          '${problem.failure.name} finish=${knownFinish ?? '-'} '
          'output=${reply.outputTokens ?? '-'} thinking=${reply.thinkingTokens ?? '-'} '
          'text=${reply.text.length}',
        );
        responseStep?.fail(problem.failure, statusCode: responseStatus);
        throw ApiFailure(problem.message);
      }
      final text = reply.text;
      responseStep?.succeed(statusCode: responseStatus);
      return text.trim();
    } on ApiFailure {
      rethrow;
    } catch (e) {
      responseStep?.fail(
        DiagnosticFailure.invalidReply,
        statusCode: responseStatus,
      );
      debugPrint(
        '[Wordmark API] ${c.vendor.name} · HTTP $responseStatus · 응답 형식 오류: ${e.runtimeType}',
      );
      throw ApiFailure('모델 응답을 읽지 못했습니다. HTTP $responseStatus · 응답 형식 오류');
    }
  }

  /// Pulls the text and the stop details out of a provider response.
  static ModelReply readReply(Vendor vendor, Map<String, dynamic> j) {
    return adapterFor(vendor).readReply(j);
  }

  /// Why a reply cannot be used, in words a teacher can act on; null when
  /// it holds complete text. A reply cut off at the output limit is
  /// rejected even with partial text, because the CSV/JSON would be cut.
  static String? replyProblem(ModelReply r, int limit) =>
      _replyProblem(r, limit)?.message;

  static ({DiagnosticFailure failure, String message})? _replyProblem(
    ModelReply r,
    int limit,
  ) {
    final finish = r.finish?.toUpperCase();
    final thinking = r.thinkingTokens == null
        ? ''
        : ' 그중 ${r.thinkingTokens}토큰을 생각(추론)에 썼습니다.';
    if (r.blocked != null && r.text.trim().isEmpty) {
      return (
        failure: DiagnosticFailure.blockedReply,
        message: '모델이 요청을 거부했습니다 (${r.blocked}). 사진 내용을 확인하세요.',
      );
    }
    if (finish == 'MAX_TOKENS' || finish == 'LENGTH') {
      return (
        failure: DiagnosticFailure.outputLimit,
        message:
            '모델이 출력 한도($limit토큰)에 도달해 응답이 잘렸습니다.$thinking '
            '설정에서 추론 수준을 낮추거나 사진 수를 줄이세요.',
      );
    }
    if (finish == 'RECITATION') {
      return (
        failure: DiagnosticFailure.blockedReply,
        message: '원문 인용 제한으로 응답이 차단됐습니다 (RECITATION). 사진 속 문장을 그대로 옮기는 부분이 원인일 수 있습니다.',
      );
    }
    if (_blockedFinishes.contains(finish)) {
      return (
        failure: DiagnosticFailure.blockedReply,
        message: '안전 필터가 응답을 차단했습니다 ($finish). 사진 내용을 확인하세요.',
      );
    }
    if (r.text.trim().isEmpty) {
      return (
        failure: DiagnosticFailure.emptyReply,
        message: '모델이 빈 응답을 반환했습니다 (종료 사유: ${r.finish ?? '없음'}).$thinking',
      );
    }
    return null;
  }

  ApiFailure _failure(DioException e, {bool retried = false}) {
    final status = e.response?.statusCode;
    final title = switch (status) {
      401 || 403 => 'API 키 또는 모델 접근 권한을 확인하세요. 기존 설정은 유지됩니다.',
      429 =>
        retried
            ? 'API 사용량 한도에 도달했습니다. 자동 재시도 후에도 실패했습니다. 잠시 후 다시 채점하세요.'
            : 'API 사용량 한도에 도달했습니다. 잠시 후 직접 재시도하세요.',
      400 || 404 => '모델명과 이미지 입력 지원 여부를 확인하세요.',
      413 => 'API가 사진 전송 용량을 거절했습니다. 사진 수를 줄이세요.',
      _ => switch (e.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => 'API 통신 시간이 초과됐습니다. 사진은 유지됩니다.',
        DioExceptionType.badCertificate =>
          'API 서버의 인증서를 확인하지 못했습니다. 기기 시간과 네트워크를 확인하세요.',
        _ => '네트워크 또는 API 오류입니다. 사진은 유지됩니다. 재시도는 추가 비용이 발생할 수 있습니다.',
      },
    };
    final secrets = <String>[];
    for (final entry in e.requestOptions.headers.entries) {
      if ([
        'authorization',
        'x-goog-api-key',
        'x-api-key',
      ].contains(entry.key.toLowerCase())) {
        final value = entry.value.toString();
        if (value.isNotEmpty) secrets.add(value);
        if (value.startsWith('Bearer ')) secrets.add(value.substring(7));
      }
    }
    for (final name in ['key', 'api_key']) {
      final value = e.requestOptions.queryParameters[name]?.toString();
      if (value != null && value.isNotEmpty) secrets.add(value);
    }
    String safe(String value) {
      for (final secret in secrets) {
        value = value.replaceAll(secret, '[REDACTED]');
      }
      value = value.replaceAll(
        RegExp(r'data:image/[^;]+;base64,[A-Za-z0-9+/=]+'),
        '[IMAGE REDACTED]',
      );
      value = value.replaceAll(
        RegExp(r'[A-Za-z0-9+/=_-]{80,}'),
        '[DATA REDACTED]',
      );
      value = value.replaceAll(RegExp(r'[\r\n\t]+'), ' ');
      return value.length > 600 ? '${value.substring(0, 600)}…' : value;
    }

    final data = e.response?.data;
    final error = data is Map ? data['error'] : null;
    final message = error is Map
        ? error['message']
        : data is Map
        ? data['message']
        : null;
    final code = error is Map
        ? [
            error['code'],
            error['status'],
            error['type'],
          ].where((v) => v != null).map((v) => v.toString()).toSet().join('/')
        : null;
    final details = [
      'HTTP ${status ?? "응답 없음"}',
      e.type.name,
      if (code != null) safe(code.toString()),
      if (message is String && message.isNotEmpty) safe(message),
    ].join(' · ');
    debugPrint(
      '[Wordmark API] ${e.requestOptions.method} ${e.requestOptions.uri.host} · '
      'HTTP ${status ?? "응답 없음"} · ${e.type.name}',
    );
    return ApiFailure('$title\n$details');
  }
}

/// Text and stop details of one model reply.
class ModelReply {
  final String text;

  /// Provider's stop reason (Gemini finishReason, OpenAI finish_reason,
  /// Claude stop_reason).
  final String? finish;

  /// Why the provider refused the input, when it says so.
  final String? blocked;
  final int? inputTokens, outputTokens, thinkingTokens;

  /// Output tokens as billed: Gemini counts thinking apart from the answer,
  /// OpenAI and Claude already include it in their output count.
  final int? billedOutputTokens;
  const ModelReply({
    required this.text,
    this.finish,
    this.blocked,
    this.inputTokens,
    this.outputTokens,
    this.thinkingTokens,
    this.billedOutputTokens,
  });
}

/// Tokens one request used.
class TokenUsage {
  final int input, output;
  const TokenUsage(this.input, this.output);
}
