import 'dart:io';

import 'package:flutter/foundation.dart';

import 'data/api_settings.dart';
import 'data/local_store.dart';
import 'data/vlm_provider.dart';
import 'domain/models.dart';
import 'domain/grading_engine.dart';

class AppController extends ChangeNotifier {
  final LocalStore store;
  final ApiSettings settings;
  final VlmProvider provider;
  List<AnswerKey> keys = [];
  String? selectedKeyId;
  List<GradeResult> results = [];
  ApiConfig? config;
  GradeResult? current;
  Map<String, dynamic>? pending;
  bool busy = false;
  String phase = '';
  String? error;
  String? startupError;
  AppController(this.store, {ApiSettings? settings, VlmProvider? provider})
    : settings = settings ?? ApiSettings(),
      provider = provider ?? VlmProvider();
  Future<void> initialize() async {
    final state = await store.load();
    keys = (state['keys'] as List? ?? [])
        .map((j) => AnswerKey.fromJson(Map<String, dynamic>.from(j as Map)))
        .toList();
    results = (state['results'] as List? ?? [])
        .map((j) => GradeResult.fromJson(Map<String, dynamic>.from(j as Map)))
        .toList();
    pending = state['pending'] == null
        ? null
        : Map<String, dynamic>.from(state['pending'] as Map);
    try {
      config = await settings.load();
    } catch (_) {
      startupError = 'API 설정을 읽지 못했습니다. 설정 화면에서 다시 입력하세요.';
    }
    notifyListeners();
  }

  Future<void> _save() => store.save({
    'keys': keys.map((k) => k.toJson()).toList(),
    'results': results.map((r) => r.toJson()).toList(),
    'pending': pending,
  });
  ApiConfig get _config {
    if (config == null) throw const ApiFailure('설정에서 API를 먼저 연결하세요.');
    return config!;
  }

  Future<T?> run<T>(String label, Future<T> Function() action) async {
    if (busy) return null;
    busy = true;
    phase = label;
    error = null;
    notifyListeners();
    try {
      return await action();
    } catch (e) {
      error = e is ApiFailure
          ? e.message
          : e is FormatException
          ? e.message
          : '작업을 완료하지 못했습니다. 사진·저장 공간·권한을 확인하세요.';
      return null;
    } finally {
      busy = false;
      phase = '';
      notifyListeners();
    }
  }

  Future<void> connect(ApiConfig c) async {
    if (settings.injected) {
      throw const ApiFailure('실행 시 주입된 설정이 우선입니다. 환경 변수를 변경하고 다시 실행하세요.');
    }
    await provider.validate(c);
    await settings.save(c);
    config = c;
  }

  Future<void> addKey(String name, Map<int, String> answers) async {
    final key = AnswerKey(
      DateTime.now().microsecondsSinceEpoch.toString(),
      name,
      Map.of(answers),
    );
    keys = [...keys, key];
    try {
      await _save();
    } catch (_) {
      keys.removeLast();
      rethrow;
    }
    notifyListeners();
  }

  Future<String> extractKey(List<Uint8List> images) =>
      provider.readKey(_config, images);

  /// Grades one student from one or more page photos, in page order.
  Future<void> startGrade(
    AnswerKey key,
    String student,
    List<Uint8List> pages,
  ) async {
    if (pages.isEmpty) throw const ApiFailure('답안 사진을 한 장 이상 선택하세요.');
    final c = _config;
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final paths = <String>[
      for (var i = 0; i < pages.length; i++)
        await store.saveImage(pages[i], pages.length == 1 ? id : '${id}_$i'),
    ];
    pending = {
      'id': id,
      'key': key.toJson(),
      'student': student,
      'imagePaths': paths,
    };
    await _save();
    await _readPending(c);
  }

  Future<void> retry() => _readPending(_config);
  Future<void> _readPending(ApiConfig c) async {
    final job = pending!;
    final key = AnswerKey.fromJson(
      Map<String, dynamic>.from(job['key'] as Map),
    );
    final paths = readImagePaths(job);
    final pages = <Uint8List>[
      for (final path in paths)
        await prepareImage(await File(path).readAsBytes()),
    ];
    final csv = await provider.readStudent(c, pages, key.answers.keys);
    final result = GradeResult(
      id: job['id'] as String,
      exam: key.name,
      student: job['student'] as String,
      imagePaths: paths,
      date: DateTime.now(),
      items: grade(key, csv),
    );
    pending = null;
    try {
      await saveResult(result);
    } catch (_) {
      pending = job;
      rethrow;
    }
  }

  Future<void> saveResult(GradeResult result) async {
    final previous = results;
    results = [result, ...results.where((r) => r.id != result.id)];
    try {
      await _save();
    } catch (_) {
      results = previous;
      rethrow;
    }
    current = result;
    notifyListeners();
  }

  Future<void> discardPending() async {
    final old = pending;
    pending = null;
    try {
      await _save();
    } catch (_) {
      pending = old;
      rethrow;
    }
    notifyListeners();
  }
}
