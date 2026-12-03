import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'vlm_provider.dart';

class ApiSettings {
  final FlutterSecureStorage storage;
  ApiSettings([FlutterSecureStorage? storage])
    : storage =
          storage ??
          const FlutterSecureStorage(
            mOptions: MacOsOptions(usesDataProtectionKeychain: false),
          );
  bool get injected =>
      const String.fromEnvironment('LLM_API_KEY').isNotEmpty ||
      (Platform.environment['LLM_API_KEY'] ?? '').isNotEmpty;
  Future<ApiConfig?> load() async {
    const compileKey = String.fromEnvironment('LLM_API_KEY');
    final key = compileKey.isNotEmpty
        ? compileKey
        : Platform.environment['LLM_API_KEY'];
    if (key != null && key.isNotEmpty) {
      const model = String.fromEnvironment('LLM_MODEL');
      const vendor = String.fromEnvironment('LLM_PROVIDER');
      return parse({
        'provider': vendor.isEmpty
            ? (Platform.environment['LLM_PROVIDER'] ?? 'gemini')
            : vendor,
        'model': model.isEmpty
            ? (Platform.environment['LLM_MODEL'] ?? '')
            : model,
        'api_key': key,
      });
    }
    final json = await storage.read(key: 'api_config');
    return json == null
        ? null
        : parse(Map<String, dynamic>.from(jsonDecode(json) as Map));
  }

  Future<void> save(ApiConfig c) => storage.write(
    key: 'api_config',
    value: jsonEncode({
      'provider': c.vendor.name,
      'model': c.model,
      'api_key': c.key,
      if (c.reasoning != null) 'reasoning': c.reasoning!.toJson(),
    }),
  );
  ApiConfig importText(String text) {
    if (text.trimLeft().startsWith('{')) {
      return parse(Map<String, dynamic>.from(jsonDecode(text) as Map));
    }
    final values = <String, dynamic>{};
    for (final line in text.split('\n')) {
      final s = line.trim();
      if (s.isEmpty || s.startsWith('#')) continue;
      final at = s.indexOf('=');
      if (at < 1) continue;
      var value = s.substring(at + 1).trim();
      if (value.length >= 2 &&
          ((value.startsWith('"') && value.endsWith('"')) ||
              (value.startsWith("'") && value.endsWith("'")))) {
        value = value.substring(1, value.length - 1);
      }
      values[s.substring(0, at).trim()] = value;
    }
    return parse(values);
  }

  ApiConfig parse(Map<String, dynamic> j) {
    final provider = '${j['provider'] ?? j['LLM_PROVIDER'] ?? 'gemini'}'
        .toLowerCase();
    final model = '${j['model'] ?? j['LLM_MODEL'] ?? ''}'.trim();
    final key = '${j['api_key'] ?? j['LLM_API_KEY'] ?? ''}'.trim();
    final vendors = Vendor.values.where((v) => v.name == provider);
    if (vendors.isEmpty || model.isEmpty || key.isEmpty) {
      throw const FormatException('provider, model, api_key를 확인하세요.');
    }
    final reasoning = j['reasoning'];
    return ApiConfig(
      vendors.first,
      model,
      key,
      reasoning: reasoning is Map
          ? ReasoningOption.fromJson(Map<String, dynamic>.from(reasoning))
          : null,
    );
  }
}
