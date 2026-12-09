import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/api_settings.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/prompts.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/ui/prompt_editor_dialog.dart';
import 'package:wordmark/ui/settings_screen.dart';

class _Settings extends ApiSettings {
  @override
  bool get injected => false;
  @override
  Future<ApiConfig?> load() async => null;
}

/// Records each request body and answers with an empty reference.
class _Recorder implements HttpClientAdapter {
  final bodies = <String>[];
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    bodies.add(jsonEncode(options.data));
    return ResponseBody.fromString(
      jsonEncode({
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': '{"items":[]}'},
              ],
            },
          },
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

void main() {
  group('prompt templates', () {
    test('defaults fill the placeholders', () {
      expect(keyPrompt(), keyPromptTemplate);
      final text = keyTextPrompt('1. apple');
      expect(text, contains('<answer_key>\n1. apple\n</answer_key>'));
      expect(text, isNot(contains('{{')));
      // Answer keys are transcribed, never decided: a missing answer is left
      // as printed and flagged in review (which blocks saving the key), with
      // any guess offered only there. No marker can clash with printed blanks.
      for (final key in [keyPromptTemplate, keyTextPromptTemplate]) {
        expect(key, contains('정답을 직접 판단하지 마세요'));
        expect(key, contains('그대로 두고, "review"에'));
        expect(key, contains('추정:'));
        expect(key, isNot(contains('____')));
      }
      expect(studentPromptTemplate, isNot(contains('____')));
      final one = studentPrompt({'items': []});
      expect(one, contains('채점합니다.\n\n규칙:'));
      expect(one, endsWith('Reference:\n{"items":[]}\n'));
      expect(
        studentPrompt({'items': []}, 2),
        contains('사진 2장은 같은 답안지의 연속된 페이지'),
      );
    });

    test('inserted text is never scanned for placeholders again', () {
      expect(
        keyTextPrompt('{{reference}} {{answer_key}}', 'A {{answer_key}} B'),
        'A {{reference}} {{answer_key}} B',
      );
    });

    test('validation reports empty, missing and foreign placeholders', () {
      expect(validatePrompt(PromptKind.key, '  \n'), '프롬프트가 비어 있습니다.');
      for (final kind in PromptKind.values) {
        expect(validatePrompt(kind, kind.defaultTemplate), isNull);
      }
      expect(validatePrompt(PromptKind.key, 'Read the photos.'), isNull);
      expect(
        validatePrompt(PromptKind.keyText, 'Read it.'),
        contains('{{answer_key}}'),
      );
      final student = validatePrompt(PromptKind.student, 'Grade.');
      expect(student, contains('{{reference}}'));
      expect(student, isNot(contains('{{pages_note}}')));
      expect(validatePrompt(PromptKind.student, 'Grade {{reference}}'), isNull);
      expect(
        validatePrompt(PromptKind.key, 'Use {{reference}}'),
        contains('쓸 수 없는'),
      );
    });
  });

  test('edited prompts are sent, kept after restart, and reset', () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final recorder = _Recorder();
    final provider = VlmProvider(Dio()..httpClientAdapter = recorder);
    final c = AppController(
      LocalStore(dir),
      settings: _Settings(),
      provider: provider,
    );
    addTearDown(c.dispose);
    await c.initialize();
    expect(c.promptEdited(PromptKind.keyText), isFalse);

    await expectLater(
      c.setPrompt(PromptKind.keyText, 'no placeholder'),
      throwsA(isA<ApiFailure>()),
    );
    await expectLater(
      c.setPrompt(PromptKind.keyText, ''),
      throwsA(isA<ApiFailure>()),
    );
    expect(c.promptEdited(PromptKind.keyText), isFalse);

    await c.setPrompt(PromptKind.keyText, 'CUSTOM KEY: {{answer_key}}');
    await c.setPrompt(PromptKind.student, 'CUSTOM GRADE {{reference}}');
    const config = ApiConfig(Vendor.gemini, 'm', 'k');
    await provider.readKeyText(config, 'apple');
    expect(recorder.bodies.last, contains('CUSTOM KEY: apple'));
    await provider.readStudent(config, [Uint8List(4)], {'items': []});
    expect(recorder.bodies.last, contains('CUSTOM GRADE {\\"items\\":[]}'));

    final state =
        jsonDecode(File('${dir.path}/state.json').readAsStringSync()) as Map;
    expect(state['prompts'], {
      'keyText': 'CUSTOM KEY: {{answer_key}}',
      'student': 'CUSTOM GRADE {{reference}}',
    });

    final restarted = AppController(
      LocalStore(dir),
      settings: _Settings(),
      provider: VlmProvider(),
    );
    addTearDown(restarted.dispose);
    await restarted.initialize();
    expect(
      restarted.promptTemplate(PromptKind.keyText),
      'CUSTOM KEY: {{answer_key}}',
    );
    expect(restarted.promptEdited(PromptKind.key), isFalse);

    // Saving the default text or resetting stores nothing for that prompt.
    await restarted.setPrompt(
      PromptKind.keyText,
      PromptKind.keyText.defaultTemplate,
    );
    await restarted.setPrompt(PromptKind.student, null);
    expect(restarted.promptEdited(PromptKind.keyText), isFalse);
    expect(restarted.promptEdited(PromptKind.student), isFalse);
    final reset =
        jsonDecode(File('${dir.path}/state.json').readAsStringSync()) as Map;
    expect(reset['prompts'], isEmpty);
  });

  test('a stored prompt that is no longer valid uses the default', () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/state.json').writeAsStringSync(
      jsonEncode({
        'prompts': {'keyText': 'lost placeholder', 'key': 'Photos only.'},
      }),
    );
    final c = AppController(LocalStore(dir), settings: _Settings());
    addTearDown(c.dispose);
    await c.initialize();
    expect(c.promptEdited(PromptKind.keyText), isFalse);
    expect(c.promptTemplate(PromptKind.key), 'Photos only.');
  });

  testWidgets('settings edits, validates and resets a prompt', (tester) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), settings: _Settings());
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: c,
              builder: (_, _) =>
                  SettingsScreen(controller: c, onApiSettings: () {}),
            ),
          ),
        ),
      ),
    );

    /// Waits for the save started by the last tap to finish.
    Future<void> saved() async {
      while (c.busy) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    final tile = find.widgetWithText(ListTile, PromptKind.student.label);
    expect(
      find.descendant(of: tile, matching: find.text('기본값')),
      findsOneWidget,
    );

    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byType(PromptEditorDialog), findsOneWidget);
    expect(find.textContaining('결과를 읽지 못합니다'), findsOneWidget);
    final field = find.byType(TextField);
    expect(
      tester.widget<TextField>(field).controller!.text,
      PromptKind.student.defaultTemplate,
    );
    final restore = find.widgetWithText(TextButton, '기본값으로 되돌리기');
    expect(tester.widget<TextButton>(restore).onPressed, isNull);

    await tester.enterText(field, 'Grade carefully.');
    await tester.pump();
    expect(find.textContaining('{{reference}}'), findsWidgets);
    final save = find.widgetWithText(FilledButton, '저장');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);

    await tester.enterText(field, 'Grade carefully.\n{{reference}}');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(save);
      await saved();
    });
    await tester.pumpAndSettle();
    expect(
      c.promptTemplate(PromptKind.student),
      'Grade carefully.\n{{reference}}',
    );
    expect(
      find.descendant(of: tile, matching: find.text('수정함')),
      findsOneWidget,
    );

    await tester.tap(tile);
    await tester.pumpAndSettle();
    await tester.tap(restore);
    await tester.pump();
    expect(
      tester.widget<TextField>(field).controller!.text,
      PromptKind.student.defaultTemplate,
    );
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, '저장'));
      await saved();
    });
    await tester.pumpAndSettle();
    expect(c.promptEdited(PromptKind.student), isFalse);
    expect(
      find.descendant(of: tile, matching: find.text('기본값')),
      findsOneWidget,
    );
  });
}
