import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/api_settings.dart';
import 'package:wordmark/data/diagnostic_log.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/domain/editor_draft.dart';
import 'package:wordmark/domain/grading_status.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/settings_screen.dart';

import 'support/http_adapters.dart';
import 'widget_wait.dart';

const _key = 'private-api-key';
const _model = 'private-model-name';
const _exam = 'private-exam';
const _answer = 'private-answer';
const _reply = 'private-raw-model-reply';

class _Settings extends ApiSettings {
  @override
  Future<ApiConfig?> load() async =>
      const ApiConfig(Vendor.gemini, _model, _key);
}

class _SavePicker extends FilePickerPlatform {
  String? name;
  Uint8List? exported;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    void Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    name = fileName;
    exported = bytes;
    return Uri.file('/test/$fileName');
  }
}

List<Map<String, dynamic>> _entries(List<int> bytes) => [
  for (final line in const LineSplitter().convert(utf8.decode(bytes)))
    jsonDecode(line) as Map<String, dynamic>,
];

void main() {
  late Directory root;
  late Directory diagnosticsDir;
  late DiagnosticLog log;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('wordmark-diagnostics-test-');
    diagnosticsDir = Directory('${root.path}/diagnostics');
    log = DiagnosticLog(() async => diagnosticsDir);
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'a new session reads the bounded history in chronological order',
    () async {
      final first = log.session.start(DiagnosticStage.startup);
      first.succeed();
      final original = _entries(await log.snapshot());
      final reopened = DiagnosticLog(() async => diagnosticsDir);
      reopened.session.start(DiagnosticStage.startup).succeed();
      final combined = _entries(await reopened.snapshot());
      expect(combined.take(2), original);
      expect(combined.last['session'], isNot(combined.first['session']));

      final current = File('${diagnosticsDir.path}/diagnostics.jsonl');
      final previous = File(
        '${diagnosticsDir.path}/diagnostics.previous.jsonl',
      );
      await current.copy(previous.path);
      final line = '${jsonEncode(combined.last)}\n';
      final count = 128 * 1024 ~/ utf8.encode(line).length;
      await current.writeAsString(line * count);

      final batch = reopened.newBatch();
      for (var i = 1; i <= 5; i++) {
        batch.retry(i, const Duration(milliseconds: 50));
      }
      final snapshot = await reopened.snapshot();
      final records = _entries(snapshot);
      final files = await diagnosticsDir
          .list()
          .where((entry) => entry is File)
          .toList();
      expect(files, hasLength(2));
      for (final entry in files) {
        expect(await (entry as File).length(), lessThanOrEqualTo(128 * 1024));
      }
      expect(snapshot.length, lessThanOrEqualTo(256 * 1024));
      expect(records, hasLength(count + 5));
      expect(records.first, combined.last);
      expect(records.skip(count).map((row) => row['attempt']), [1, 2, 3, 4, 5]);
    },
  );

  test(
    'a write failure does not poison subsequent diagnostic events',
    () async {
      final blocker = File(diagnosticsDir.path);
      await blocker.writeAsString('occupied');
      log.session.start(DiagnosticStage.startup).succeed();
      expect(await log.snapshot(), isEmpty);
      await blocker.delete();
      log.session.start(DiagnosticStage.grading).succeed();
      expect(_entries(await log.snapshot()).map((row) => row['stage']), [
        'grading',
        'grading',
      ]);
    },
  );

  test('concurrent grading correlates retries and preserves errors without exporting private data', () async {
    final sleep = Completer<void>();
    final gradingAdapter = _GradingAdapter();
    final dio = Dio()..httpClientAdapter = gradingAdapter;
    addTearDown(() => dio.close(force: true));
    final c = AppController(
      LocalStore(root),
      provider: VlmProvider(dio, (_) => sleep.future),
      settings: _Settings(),
      diagnostics: log,
    );
    addTearDown(c.dispose);
    await c.initialize();
    c.keys = const [
      AnswerKey('private-key-record', _exam, [
        KeyItem(index: 1, context: _answer),
      ]),
    ];
    final photo = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 8, height: 8)),
    );
    final one = await c.saveSubmission(_exam, 'private-student-one', [photo]);
    final two = await c.saveSubmission(_exam, 'private-student-two', [photo]);

    final grading = c.gradeSubmissions([one.id, two.id]);
    final result = expectLater(grading, throwsA(isA<ApiFailure>()));
    await gradingAdapter.secondRequest.future;
    sleep.complete();
    await result;

    final failed = c.submissions.singleWhere(
      (s) => c.gradingStatus(s.id) == GradingStatus.failed,
    );
    expect(failed.error, contains('HTTP 401'));
    expect(c.results.single.items.single.expected, _answer);
    final snapshot = await log.snapshot();
    final records = _entries(snapshot);
    final retry = records.singleWhere((row) => row['stage'] == 'apiRetry');
    expect(retry, containsPair('attempt', 2));
    expect(retry, containsPair('waitMs', 1000));
    final attempts = records.where(
      (row) => row['stage'] == 'apiAttempt' && row['outcome'] != 'started',
    );
    final failedAttempts = attempts.where(
      (row) => row['grading'] == retry['grading'],
    );
    expect(failedAttempts.map((row) => row['httpStatus']), [503, 401]);
    expect(failedAttempts.map((row) => row['failure']), ['http', 'http']);
    final success = attempts.singleWhere((row) => row['httpStatus'] == 200);
    expect(success['grading'], isNot(retry['grading']));
    expect(success['batch'], retry['batch']);
    final parse = records.singleWhere(
      (row) => row['stage'] == 'parseGrading' && row['outcome'] == 'warning',
    );
    expect(parse['failure'], 'invalidReply');
    expect(parse['grading'], success['grading']);
    expect(records, contains(containsPair('stage', 'loadApiSettings')));
    expect(records, contains(containsPair('stage', 'preparePhotos')));
    expect(records, contains(containsPair('stage', 'saveResult')));
    expect(records.last['outcome'], 'failed');
    for (final row in records.where((row) => row['outcome'] != 'started')) {
      expect(
        row['elapsedMs'],
        isA<int>().having((ms) => ms, 'duration', isNonNegative),
      );
    }

    final exported = utf8.decode(snapshot);
    for (final secret in [
      _key,
      _model,
      _exam,
      _answer,
      _reply,
      'private-student',
      'private-key-record',
      'private-error-message',
      one.id,
      two.id,
      one.imagePaths.single,
      two.imagePaths.single,
      base64Encode(photo),
    ]) {
      expect(exported, isNot(contains(secret)));
    }
  });

  test('missing key photos, invalid extraction replies and draft writes use the same log', () async {
    final dio = Dio()
      ..httpClientAdapter = CatalogAdapter([
        {
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': _reply},
                ],
              },
            },
          ],
        },
      ]);
    addTearDown(() => dio.close(force: true));
    final c = AppController(
      LocalStore(root),
      settings: _Settings(),
      provider: VlmProvider(dio),
      diagnostics: log,
    );
    addTearDown(c.dispose);
    await c.initialize();
    final photo = await c.saveKeySheet(_exam, [
      Uint8List.fromList([0xff, 0xd8]),
    ]);
    await File(photo.imagePaths.single).delete();
    await expectLater(
      c.extractSheet(photo.id),
      throwsA(isA<FileSystemException>()),
    );

    final typed = await c.saveKeyText(_exam, _answer);
    await expectLater(
      c.extractSheet(typed.id),
      throwsA(isA<FormatException>()),
    );
    expect(c.keySheets.every((sheet) => sheet.error != null), isTrue);

    await File('${root.path}/drafts').create();
    c.updateDraft(DraftKind.key, const EditorDraft(name: _exam));
    await c.flushDrafts();
    expect(c.draftError, isNotNull);

    final snapshot = await log.snapshot();
    final failures = _entries(snapshot)
        .where((row) => row['outcome'] == 'failed');
    expect(failures.map((row) => (row['stage'], row['failure'])), [
      ('readPhotos', 'storage'),
      ('parseKey', 'invalidReply'),
      ('saveDraft', 'storage'),
    ]);
    expect(
      _entries(snapshot),
      contains(
        allOf(
          containsPair('stage', 'apiAttempt'),
          containsPair('httpStatus', 200),
        ),
      ),
    );
    for (final secret in [_key, _model, _exam, _answer, _reply, root.path]) {
      expect(utf8.decode(snapshot), isNot(contains(secret)));
    }
  });

  testWidgets('settings saves a snapshot through the file picker', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'Wordmark',
      packageName: 'wordmark',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final previous = FilePickerPlatform.instance;
    final picker = _SavePicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    final c = AppController(LocalStore(root), diagnostics: log);
    addTearDown(c.dispose);
    final expected = await tester.runAsync(() {
      log.session.start(DiagnosticStage.startup).succeed();
      return log.snapshot();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SettingsScreen(controller: c, onApiSettings: () {}),
          ),
        ),
      ),
    );
    final tile = find.text('진단 로그 내보내기');
    await tester.ensureVisible(tile);
    await tester.runAsync(() => tester.tap(tile));
    await waitForText(tester, '진단 로그를 저장했습니다.');
    expect(picker.name, 'wordmark-diagnostics.jsonl');
    expect(picker.exported, expected);
  });
}

class _GradingAdapter implements HttpClientAdapter {
  int _calls = 0;
  final secondRequest = Completer<void>();

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final status = switch (++_calls) {
      1 => 503,
      2 => 200,
      _ => 401,
    };
    if (status == 200) secondRequest.complete();
    return ResponseBody.fromString(
      jsonEncode(
        status == 200
            ? {
                'candidates': [
                  {
                    'content': {
                      'parts': [
                        {'text': _reply},
                      ],
                    },
                  },
                ],
              }
            : {
                'error': {'message': 'private-error-message $_key $_answer'},
              },
      ),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
        if (status == 503) 'retry-after': ['1'],
      },
    );
  }
}
