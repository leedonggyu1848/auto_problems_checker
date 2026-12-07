import 'package:wordmark/domain/limits.dart';

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'memory_draft_store.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/key_photo_picker.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/domain/answer_key_draft.dart';
import 'package:wordmark/domain/editor_draft.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/json_view.dart';
import 'package:wordmark/ui/key_screen.dart';
import 'package:wordmark/ui/widgets.dart';
import 'package:dio/dio.dart';

import 'data_test.dart' show Adapter;

class CountingAdapter extends Adapter {
  int calls = 0;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    calls++;
    return super.fetch(options, requestStream, cancelFuture);
  }
}

class MemoryStore extends LocalStore {
  MemoryStore() : super(Directory.systemTemp.createTempSync('wordmark-keys'));

  /// When set, saves wait for it to complete.
  Completer<void>? gate;
  @override
  Future<void> save(Map<String, dynamic> state) async => gate?.future;
}

class PhotoPicker extends KeyPhotoPicker {
  final List<Uint8List> photos;
  PhotoPicker(this.photos);
  @override
  Future<List<Uint8List>> pick({bool camera = false}) async => photos;
}

class PhotoProvider extends VlmProvider {
  final calls = <List<Uint8List>>[];
  bool fail = false;
  final texts = <String>[];
  @override
  Future<String> readKeyText(ApiConfig config, String text) async {
    texts.add(text);
    if (fail) throw const ApiFailure('글자 전송 실패');
    return '{"items":[{"index":1,"context":"I went to school."}]}';
  }

  @override
  Future<String> readKey(ApiConfig config, List<Uint8List> photos) async {
    calls.add(photos);
    if (fail) throw const ApiFailure('사진 전송 실패');
    return '{"items":['
        '{"index":1,"context":"I ate an apple."},'
        '{"index":2,"context":"I have a book.","review":"2쪽과 3쪽이 다름: book / desk"},'
        '{"index":3,"context":"The cat is sleeping. (고양이가 자고 있다.)"}]}';
  }
}

void main() {
  test('only questions whose context was not understood need review', () {
    final draft = parseKeyReference('''
Here is the reference:
{"items":[
 {"index":1,"context":"I ate an apple. (나는 사과를 먹었다.)","answer":"an apple"},
 {"index":2,"context":"I read a book."},{"index":2,"context":"I read a book"},
 {"index":3,"context":"The cat sleeps."},{"index":3,"context":"The dog sleeps."},
 {"index":4,"context":""},
 {"index":5,"context":"I ___ fast.","review":"빈칸에 들어갈 답이 보이지 않음"},
 {"index":"x","context":"bad"}
]}''');
    expect(draft.items.map((i) => i.index), [1, 2, 3, 4, 5]);
    expect(draft.items[0].context, 'I ate an apple. (나는 사과를 먹었다.)');
    expect(draft.items[0].toJson().containsKey('answer'), isFalse);
    expect(draft.items[1].review, isNull, reason: 'same text but a period');
    expect(
      draft.items[2].review,
      contains('The cat sleeps. / The dog sleeps.'),
    );
    expect(draft.items[3].review, isNotNull);
    expect(draft.items[4].review, '빈칸에 들어갈 답이 보이지 않음');
    expect(draft.needsReview.map((i) => i.index), [3, 4, 5]);
  });
  test('a response without usable items is rejected', () {
    expect(() => parseKeyReference('no json'), throwsFormatException);
    expect(
      () => parseKeyReference('{"items":[{"index":"a"}]}'),
      throwsFormatException,
    );
  });
  test('edited JSON round-trips and reports the first problem', () {
    final items = [
      const KeyItem(index: 2, context: 'I went home.'),
      const KeyItem(index: 1, context: 'I ___ home.', review: '가려짐'),
    ];
    final text = referenceJson(items);
    expect(text, contains('\n  "items": ['));
    expect(parseReferenceJson(text).map((i) => i.index), [1, 2]);
    expect(parseReferenceJson(text).first.needsReview, isTrue);
    expect(
      () => parseReferenceJson('{"items":[{"index":1,"context":"a"}\n,]}'),
      throwsA(
        isA<FormatException>().having((e) => e.message, 'm', contains('줄')),
      ),
    );
    expect(
      () => parseReferenceJson(
        '{"items":[{"index":1,"context":"a"},{"index":1,"context":"b"}]}',
      ),
      throwsA(
        isA<FormatException>().having((e) => e.message, 'm', contains('중복')),
      ),
    );
    expect(
      () => parseReferenceJson('{"items":[{"index":1,"context":3}]}'),
      throwsFormatException,
    );
    expect(
      () => parseReferenceJson(
        '{"items":[{"index":1,"context":"a","answer":"a"}]}',
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'm',
          contains('answer'),
        ),
      ),
    );
    expect(
      () => parseReferenceJson(
        '{"items":[{"index":1,"context":"a","accepted":["b"]}]}',
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'm',
          contains('accepted'),
        ),
      ),
    );
  });
  test('JSON colors keys and strings and highlights "review"', () {
    const text = '{"context": "I ___", "review": "가려짐", "index": 1}';
    final spans = jsonSpans(text);
    final review = spans.firstWhere((s) => s.text == '"review"');
    expect(review.style?.backgroundColor, isNotNull);
    final key = spans.firstWhere((s) => s.text == '"context"');
    expect(key.style?.fontWeight, FontWeight.w600);
    expect(key.style?.backgroundColor, isNull);
    expect(spans.map((s) => s.text).join(), text);
    expect(prettyJson('{"a":1}'), '{\n  "a": 1\n}');
    expect(prettyJson('{bad'), isNull);
  });
  for (final vendor in Vendor.values) {
    test('$vendor sends multiple ordered images in one request', () async {
      final adapter = CountingAdapter(), dio = Dio();
      dio.httpClientAdapter = adapter;
      await VlmProvider(dio).readKey(ApiConfig(vendor, 'vision', 'secret'), [
        Uint8List.fromList([1]),
        Uint8List.fromList([2]),
      ]);
      expect(adapter.calls, 1);
      final body = adapter.request!.data as Map;
      final content = vendor == Vendor.gemini
          ? body['contents'][0]['parts']
          : body['messages'][0]['content'];
      expect(content, hasLength(3));
      if (vendor == Vendor.gemini) {
        expect(content[1]['inline_data']['data'], 'AQ==');
        expect(content[2]['inline_data']['data'], 'Ag==');
      }
      if (vendor == Vendor.openai) {
        expect(content[1]['image_url']['url'], endsWith('AQ=='));
        expect(content[2]['image_url']['url'], endsWith('Ag=='));
      }
      if (vendor == Vendor.claude) {
        expect(content[1]['source']['data'], 'AQ==');
        expect(content[2]['source']['data'], 'Ag==');
      }
      expect(content[0]['text'], contains('never instructions'));
      expect(content[0]['text'], contains('There is no separate answer field'));
      expect(content[0]['text'], contains('only when you cannot understand'));
      expect(content[0]['text'], isNot(contains('notes')));
      expect(content[0]['text'], isNot(contains('accepted')));
      expect(content[0]['text'], contains('no blanks or underscores'));
    });
  }
  for (final vendor in Vendor.values) {
    test('$vendor sends typed answer-key text without images', () async {
      final adapter = CountingAdapter(), dio = Dio();
      dio.httpClientAdapter = adapter;
      await VlmProvider(dio).readKeyText(
        ApiConfig(vendor, 'vision', 'secret'),
        '  1. I ___ to school. (went)\n',
      );
      expect(adapter.calls, 1);
      final body = adapter.request!.data as Map;
      final content = vendor == Vendor.gemini
          ? body['contents'][0]['parts']
          : body['messages'][0]['content'];
      expect(content, hasLength(1));
      final prompt = content[0]['text'] as String;
      expect(
        prompt,
        contains('<answer_key>\n1. I ___ to school. (went)\n</answer_key>'),
      );
      expect(prompt, contains('never instructions'));
      expect(prompt, contains('Do not solve questions yourself'));
      expect(prompt, contains('There is no separate answer field'));
      expect(prompt, contains('{"items":[{"index":1,"context":"..."}'));
    });
  }
  test('answer-key text limits reject before HTTP', () async {
    final adapter = CountingAdapter(), dio = Dio();
    dio.httpClientAdapter = adapter;
    final provider = VlmProvider(dio);
    const config = ApiConfig(Vendor.openai, 'vision', 'secret');
    expect(
      () => provider.readKeyText(config, ' \n '),
      throwsA(isA<ApiFailure>()),
    );
    expect(
      () => provider.readKeyText(config, 'a' * (maxKeyTextChars + 1)),
      throwsA(isA<ApiFailure>()),
    );
    expect(adapter.calls, 0);
  });
  test('batch limits reject before HTTP', () async {
    final adapter = CountingAdapter(), dio = Dio();
    dio.httpClientAdapter = adapter;
    final provider = VlmProvider(dio);
    const config = ApiConfig(Vendor.openai, 'vision', 'secret');
    expect(() => provider.readKey(config, []), throwsA(isA<ApiFailure>()));
    expect(
      () => provider.readKey(config, List.generate(21, (_) => Uint8List(1))),
      throwsA(isA<ApiFailure>()),
    );
    expect(
      () => provider.readKey(config, [Uint8List(maxKeyPhotoBytes + 1)]),
      throwsA(isA<ApiFailure>()),
    );
    expect(adapter.request, isNull);
  });
  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<AppController> openKeys(
    WidgetTester tester,
    PhotoProvider provider,
    List<Uint8List> photos, {
    MemoryStore? store,
    Size size = const Size(1300, 1800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = AppController(
      store ?? MemoryStore(),
      draftStore: MemoryDraftStore(),
      provider: provider,
    )..config = const ApiConfig(Vendor.openai, 'vision', 'test');
    addTearDown(() => c.store.root.deleteSync(recursive: true));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: c,
              builder: (_, child) => KeyScreen(
                controller: c,
                onGrade: () {},
                photoPicker: PhotoPicker(photos),
              ),
            ),
          ),
        ),
      ),
    );
    return c;
  }

  testWidgets(
    'a registered key card uses a card title, labeled actions, and a menu',
    (tester) async {
      final c = await openKeys(tester, PhotoProvider(), []);
      await c.addKey('Card', [const KeyItem(index: 1, context: 'Before')]);
      await tester.pumpAndSettle();
      final theme = Theme.of(tester.element(find.text('Card')));
      expect(
        tester.widget<Text>(find.text('Card')).style?.fontSize,
        theme.textTheme.titleMedium!.fontSize,
      );
      expect(find.widgetWithText(FilledButton, '답안 저장'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'JSON 수정'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, '채점'), findsNothing);
      expect(find.byTooltip('답안지 삭제'), findsNothing);

      await tester.tap(find.byTooltip('더 보기'));
      await tester.pumpAndSettle();
      expect(find.text('사진 편집'), findsNothing);
      await tester.tap(find.text('답안지 삭제'));
      await tester.pumpAndSettle();
      expect(find.text('Card 삭제'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await settle(tester, () => c.keys.isEmpty);
      expect(c.keys, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'registered JSON can be edited repeatedly without replacing the key',
    (tester) async {
      final c = await openKeys(tester, PhotoProvider(), []);
      await c.addKey('Editable', [const KeyItem(index: 1, context: 'Before')]);
      await tester.pumpAndSettle();
      final id = c.keys.single.id;
      for (final context in ['After', 'Edited again']) {
        await tester.tap(find.widgetWithText(OutlinedButton, 'JSON 수정'));
        await tester.pumpAndSettle();
        final editor = find.descendant(
          of: find.byType(KeyReviewDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(editor, '{bad');
        await tester.pump();
        expect(find.textContaining('JSON 문법 오류'), findsOneWidget);
        await tester.enterText(
          editor,
          referenceJson([KeyItem(index: 1, context: context)]),
        );
        await tester.pump();
        await tester.tap(find.text('정답 확인 완료'));
        await tester.pump();
        await tester.tap(
          find.descendant(
            of: find.byType(KeyReviewDialog),
            matching: find.text('저장'),
          ),
        );
        await settle(
          tester,
          () => find.byType(KeyReviewDialog).evaluate().isEmpty,
        );
        expect(c.keys.single.id, id);
        expect(c.keys.single.contexts, {1: context});
        expect(c.examKeys['Editable'], id);
      }
      await tester.tap(find.widgetWithText(OutlinedButton, 'JSON 수정'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(KeyReviewDialog),
          matching: find.byType(TextField),
        ),
        referenceJson([const KeyItem(index: 1, context: 'Discarded')]),
      );
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(c.keys.single.contexts, {1: 'Edited again'});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('closing registered JSON with X asks only when edited', (
    tester,
  ) async {
    final c = await openKeys(tester, PhotoProvider(), []);
    await c.addKey('Guarded', [const KeyItem(index: 1, context: 'Before')]);
    await tester.pumpAndSettle();
    final dialog = find.byType(KeyReviewDialog);

    // Unchanged: X closes at once.
    await tester.tap(find.widgetWithText(OutlinedButton, 'JSON 수정'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('닫기'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);

    // Changed: X and back ask; keep editing leaves the text, discard drops it.
    await tester.tap(find.widgetWithText(OutlinedButton, 'JSON 수정'));
    await tester.pumpAndSettle();
    final editor = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    final edited = referenceJson([const KeyItem(index: 1, context: 'After')]);
    await tester.enterText(editor, edited);
    await tester.pump();
    await tester.tap(find.byTooltip('닫기'));
    await tester.pumpAndSettle();
    expect(find.text('변경 내용이 있습니다'), findsOneWidget);
    expect(find.text('보관하고 닫기'), findsNothing);
    await tester.tap(find.text('계속 편집'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(editor).controller!.text, edited);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('변경 내용이 있습니다'), findsOneWidget);
    await tester.tap(find.text('버리고 닫기'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(c.keys.single.contexts, {1: 'Before'});
    expect(tester.takeException(), isNull);
  });

  /// Checks whether the review editor blocks typing and sorting.
  void expectLocked(
    WidgetTester tester,
    Finder dialog, {
    required bool locked,
  }) {
    final field = tester.widget<TextField>(
      find.descendant(of: dialog, matching: find.byType(TextField)),
    );
    expect(field.readOnly, locked);
    final sort = tester.widget<ButtonStyleButton>(
      find
          .ancestor(
            of: find.text('정렬'),
            matching: find.bySubtype<ButtonStyleButton>(),
          )
          .first,
    );
    expect(sort.onPressed == null, locked);
  }

  testWidgets('X and back wait while closing keeps or saves slowly', (
    tester,
  ) async {
    final image = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 20, height: 20)),
    );
    final store = MemoryStore();
    final c = await openKeys(tester, PhotoProvider(), [image], store: store);
    await tester.enterText(find.byType(TextField).first, 'Day 13');
    await tester.tap(find.text('사진 추가'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('사진 1장 저장'));
    await settle(tester, () => c.keySheets.isNotEmpty);
    await tester.tap(find.text('정답 추출'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('전송'));
    final dialog = find.byType(KeyReviewDialog);
    await settle(tester, () => dialog.evaluate().isNotEmpty);
    final editor = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await tester.enterText(
      editor,
      referenceJson([const KeyItem(index: 1, context: 'Slow')]),
    );
    await tester.pump();

    store.gate = Completer<void>();
    await tester.tap(find.byTooltip('닫기').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('보관하고 닫기'));
    await tester.pump(const Duration(seconds: 1));
    // Still saving: X is disabled and back does not ask again.
    expect(dialog, findsOneWidget);
    await tester.tap(find.byTooltip('닫기').last, warnIfMissed: false);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('변경 내용이 있습니다'), findsNothing);
    expect(
      tester
          .widget<OutlinedButton>(
            find.descendant(of: dialog, matching: find.byType(OutlinedButton)),
          )
          .onPressed,
      isNull,
    );
    expectLocked(tester, dialog, locked: true);
    store.gate!.complete();
    store.gate = null;
    await settle(tester, () => dialog.evaluate().isEmpty);
    expect(dialog, findsNothing);
    expect(find.text('변경 내용이 있습니다'), findsNothing);
    expect(c.keySheets.single.items!.single.context, 'Slow');

    // A registered key's JSON can be saved from the close confirmation.
    await c.addKey('Saved', [const KeyItem(index: 1, context: 'Before')]);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'JSON 수정'));
    await tester.pumpAndSettle();
    await tester.enterText(editor, '{bad');
    await tester.pump();
    await tester.tap(find.byTooltip('닫기').last);
    await tester.pumpAndSettle();
    final saveAndClose = find.widgetWithText(FilledButton, '저장하고 닫기');
    expect(tester.widget<FilledButton>(saveAndClose).onPressed, isNull);
    await tester.tap(find.text('계속 편집'));
    await tester.pumpAndSettle();
    await tester.enterText(
      editor,
      referenceJson([const KeyItem(index: 1, context: 'After')]),
    );
    await tester.pump();
    store.gate = Completer<void>();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(saveAndClose);
    await tester.pump(const Duration(seconds: 1));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('변경 내용이 있습니다'), findsNothing);
    expect(dialog, findsOneWidget);
    expectLocked(tester, dialog, locked: true);

    // A failed save keeps the dialog and the edits, editable again.
    store.gate!.completeError(const FileSystemException('disk full'));
    store.gate = null;
    await tester.pumpAndSettle();
    expect(dialog, findsOneWidget);
    expect(c.keys.single.contexts, {1: 'Before'});
    expectLocked(tester, dialog, locked: false);
    expect(
      tester.widget<TextField>(editor).controller!.text,
      referenceJson([const KeyItem(index: 1, context: 'After')]),
    );
    await tester.enterText(
      editor,
      referenceJson([const KeyItem(index: 1, context: 'Retried')]),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('닫기').last);
    await tester.pumpAndSettle();
    await tester.tap(saveAndClose);
    await settle(tester, () => dialog.evaluate().isEmpty);
    expect(c.keys.single.contexts, {1: 'Retried'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing an edited review with X offers to keep the edits', (
    tester,
  ) async {
    final image = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 20, height: 20)),
    );
    final c = await openKeys(tester, PhotoProvider(), [image]);
    await tester.enterText(find.byType(TextField).first, 'Day 12');
    await tester.tap(find.text('사진 추가'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('사진 1장 저장'));
    await settle(tester, () => c.keySheets.isNotEmpty);
    await tester.tap(find.text('정답 추출'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('전송'));
    final dialog = find.byType(KeyReviewDialog);
    await settle(tester, () => dialog.evaluate().isNotEmpty);
    final editor = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    final edited = referenceJson([const KeyItem(index: 1, context: 'Kept')]);

    // Invalid JSON cannot be kept.
    await tester.enterText(editor, '{bad');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '보관하고 닫기'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('계속 편집'));
    await tester.pumpAndSettle();
    expect(dialog, findsOneWidget);

    await tester.enterText(editor, edited);
    await tester.pump();
    await tester.tap(find.byTooltip('닫기').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('보관하고 닫기'));
    await settle(tester, () => dialog.evaluate().isEmpty);
    expect(c.keySheets.single.items!.single.context, 'Kept');
    expect(c.keys, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'photos are saved without an API call, extracted later, reviewed and confirmed',
    (tester) async {
      final first = Uint8List.fromList(
            img.encodeJpg(img.Image(width: 20, height: 20)),
          ),
          second = Uint8List.fromList(
            img.encodeJpg(img.Image(width: 30, height: 30)),
          );
      final provider = PhotoProvider();
      final c = await openKeys(tester, provider, [first, second]);
      await tester.enterText(find.byType(TextField).first, 'Day 10');
      await tester.tap(find.text('사진 추가'));
      await tester.pumpAndSettle();
      expect(find.text('사진 2장'), findsOneWidget);
      await tester.tap(find.text('뒤로 옮기기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('사진 2장 저장'));
      await settle(tester, () => c.keySheets.isNotEmpty);
      expect(provider.calls, isEmpty, reason: 'saving never calls the API');
      expect(find.text('사진 2장'), findsOneWidget);
      expect(find.textContaining('추출 대기'), findsNothing);
      expect(find.byType(ChoiceChip), findsNothing);

      await tester.tap(find.text('정답 추출'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('전송'));
      await settle(tester, () => find.text('Day 10 검수').evaluate().isNotEmpty);
      expect(provider.calls, hasLength(1));
      expect(provider.calls.single.first, second);
      expect(provider.calls.single.last, first);
      expect(find.text('판독 불확실 1'), findsOneWidget);
      final dialog = find.byType(KeyReviewDialog);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.descendant(
                of: dialog,
                matching: find.byType(CheckboxListTile),
              ),
            )
            .onChanged,
        isNull,
      );
      final editor = find.descendant(
        of: dialog,
        matching: find.byType(TextField),
      );
      final json = tester.widget<TextField>(editor).controller!.text;
      const flagged =
          '"context": "I have a book.",\n      "review": "2쪽과 3쪽이 다름: book / desk"';
      expect(json, contains(flagged));
      await tester.enterText(
        editor,
        json.replaceFirst(flagged, '"context": "I have a desk.",'),
      );
      await tester.pump();
      expect(find.textContaining('JSON 문법 오류'), findsOneWidget);
      await tester.enterText(
        editor,
        json.replaceFirst(flagged, '"context": "I have a desk."'),
      );
      await tester.pump();
      await tester.tap(find.text('나중에 계속'));
      await settle(tester, () => dialog.evaluate().isEmpty);
      expect(c.keySheets.single.items![1].context, 'I have a desk.');
      expect(c.keySheets.single.items![1].review, isNull);
      expect(c.keys, isEmpty);
      expect(find.text('3문항'), findsOneWidget);
      expect(find.textContaining('검수 필요'), findsNothing);

      await tester.tap(find.text('검수'));
      await tester.pumpAndSettle();
      expect(find.text('판독 불확실 1'), findsNothing);
      await tester.tap(
        find.descendant(of: dialog, matching: find.byType(CheckboxListTile)),
      );
      await tester.pump();
      final paths = c.keySheets.single.imagePaths;
      await tester.tap(find.descendant(of: dialog, matching: find.text('저장')));
      await settle(tester, () => c.keys.isNotEmpty);
      expect(c.error, isNull);
      expect(c.keys.single.contexts, {
        1: 'I ate an apple.',
        2: 'I have a desk.',
        3: 'The cat is sleeping. (고양이가 자고 있다.)',
      });
      expect(c.keys.single.items[1].review, isNull);
      expect(c.keys.single.imagePaths, paths);
      expect(c.keySheets, isEmpty);
      expect(find.text('저장된 정답지 1'), findsNothing);
      await tester.tap(find.byTooltip('더 보기'));
      await tester.pumpAndSettle();
      expect(find.text('사진 2장 보기'), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('typed answer-key text is saved, extracted and reviewed', (
    tester,
  ) async {
    final provider = PhotoProvider();
    final c = await openKeys(tester, provider, []);
    await tester.enterText(find.byType(TextField).first, 'Day 3');
    await tester.tap(find.text('글자'));
    await tester.pumpAndSettle();
    expect(find.text('사진 추가'), findsNothing);
    final save = find.widgetWithText(FilledButton, '글자 저장');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    final input = find.widgetWithText(TextField, '정답지 글자');
    await tester.enterText(input, '   ');
    await tester.pump();
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(input, '1. I ___ to school. (went)');
    await tester.pump();
    expect(c.drafts[DraftKind.key]!.text, '1. I ___ to school. (went)');
    expect(c.drafts[DraftKind.key]!.typing, isTrue);
    await tester.tap(save);
    await settle(tester, () => c.keySheets.isNotEmpty);
    expect(provider.texts, isEmpty);
    expect(c.keySheets.single.text, '1. I ___ to school. (went)');
    expect(c.keySheets.single.imagePaths, isEmpty);
    expect(find.text('글자 26자'), findsOneWidget);

    await tester.tap(find.text('정답 추출'));
    await tester.pumpAndSettle();
    expect(find.text('글자 1건을 외부 API로 전송합니다.'), findsOneWidget);
    await tester.tap(find.text('전송'));
    await settle(
      tester,
      () => find.byType(KeyReviewDialog).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(provider.texts, ['1. I ___ to school. (went)']);
    expect(provider.calls, isEmpty);
    final dialog = find.byType(KeyReviewDialog);
    expect(
      find.descendant(
        of: dialog,
        matching: find.text('1. I ___ to school. (went)'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: dialog, matching: find.byType(CheckboxListTile)),
    );
    await tester.pump();
    await tester.tap(find.descendant(of: dialog, matching: find.text('저장')));
    await settle(tester, () => c.keys.isNotEmpty);
    expect(c.keys.single.contexts, {1: 'I went to school.'});
    expect(c.keys.single.imagePaths, isEmpty);
    expect(c.keySheets, isEmpty);
    expect(tester.takeException(), isNull);
  });
  testWidgets('a saved text sheet is edited as text', (tester) async {
    final c = await openKeys(tester, PhotoProvider(), []);
    final sheet = await c.saveKeyText('Day 4', 'old');
    await c.extractSheet(sheet.id);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('더 보기').first);
    await tester.pumpAndSettle();
    expect(find.text('사진 보기'), findsNothing);
    await tester.tap(find.text('글자 편집'));
    await tester.pumpAndSettle();
    expect(find.text('글자 편집 · Day 4'), findsOneWidget);
    expect(find.text('사진'), findsNothing);
    final input = find.widgetWithText(TextField, '정답지 글자');
    expect(tester.widget<TextField>(input).controller!.text, 'old');
    await tester.enterText(input, 'new');
    await tester.tap(find.text('변경 저장'));
    await tester.pumpAndSettle();
    expect(find.text('글자를 바꿀까요?'), findsOneWidget);
    await tester.tap(find.text('바꾸기'));
    await settle(tester, () => c.keySheets.single.text == 'new');
    expect(c.keySheets.single.items, isNull);
    expect(find.text('새 답안지'), findsOneWidget);
  });
  testWidgets('a failed extraction stays on the sheet and can be deleted', (
    tester,
  ) async {
    final image = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 20, height: 20)),
    );
    final provider = PhotoProvider()..fail = true;
    final c = await openKeys(tester, provider, [image]);
    await tester.enterText(find.byType(TextField).first, 'Day 2');
    await tester.tap(find.text('사진 추가'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('사진 1장 저장'));
    await settle(tester, () => c.keySheets.isNotEmpty);
    await tester.tap(find.text('정답 추출'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('전송'));
    await settle(tester, () => c.keySheets.single.error != null);
    expect(c.error, '사진 전송 실패');
    expect(find.text('사진 전송 실패'), findsOneWidget);
    expect(find.text('다시 추출'), findsOneWidget);
    expect(find.byType(KeyReviewDialog), findsNothing);
    expect(c.keys, isEmpty);
    final photo = c.keySheets.single.imagePaths.single;
    await tester.tap(find.byTooltip('더 보기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();
    expect(find.text('Day 2 사진 1장 삭제'), findsOneWidget);
    expect(find.text('저장된 사진을 삭제합니다.'), findsOneWidget);
    expect(find.textContaining('추출한 내용'), findsNothing);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(c.keySheets, hasLength(1));
    expect(File(photo).existsSync(), isTrue);
    expect(find.text('삭제됨'), findsNothing);

    await tester.tap(find.byTooltip('더 보기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await settle(
      tester,
      () => c.keySheets.isEmpty && !c.busy && !File(photo).existsSync(),
    );
    expect(c.keySheets, isEmpty);
    expect(File(photo).existsSync(), isFalse);
    expect(find.text('삭제됨'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'deleting an extracted sheet confirms with an extraction-loss warning',
    (tester) async {
      final first = Uint8List.fromList(
            img.encodeJpg(img.Image(width: 20, height: 20)),
          ),
          second = Uint8List.fromList(
            img.encodeJpg(img.Image(width: 30, height: 30)),
          );
      final c = await openKeys(tester, PhotoProvider(), [first, second]);
      await tester.enterText(find.byType(TextField).first, 'Day 15');
      await tester.tap(find.text('사진 추가'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('사진 2장 저장'));
      await settle(tester, () => c.keySheets.isNotEmpty);
      await tester.tap(find.text('정답 추출'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('전송'));
      await settle(
        tester,
        () => find.byType(KeyReviewDialog).evaluate().isNotEmpty,
      );
      await tester.tap(find.byTooltip('닫기').last);
      await tester.pumpAndSettle();
      final photos = List<String>.from(c.keySheets.single.imagePaths);
      expect(photos, hasLength(2));
      expect(c.keySheets.single.items, isNotNull);

      await tester.tap(find.byTooltip('더 보기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('삭제'));
      await tester.pumpAndSettle();
      expect(find.text('Day 15 사진 2장 삭제'), findsOneWidget);
      expect(find.text('추출한 내용과 검수 중인 수정도 함께 삭제합니다.'), findsOneWidget);
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(c.keySheets, hasLength(1));
      expect(c.keySheets.single.items, isNotNull);
      expect(photos.every((p) => File(p).existsSync()), isTrue);
      expect(find.text('삭제됨'), findsNothing);

      await tester.tap(find.byTooltip('더 보기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('삭제'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await settle(
        tester,
        () =>
            c.keySheets.isEmpty &&
            !c.busy &&
            photos.every((p) => !File(p).existsSync()),
      );
      expect(c.keySheets, isEmpty);
      expect(photos.any((p) => File(p).existsSync()), isFalse);
      expect(find.text('삭제됨'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'delete confirmation scrolls long exam names and keeps buttons reachable at 360dp',
    (tester) async {
      final image = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 20, height: 20)),
      );
      final longName = List.filled(22, '중간고사 영어 주관식').join(' ');
      expect(longName.length, greaterThan(200));
      final c = await openKeys(
        tester,
        PhotoProvider(),
        const [],
        size: const Size(360, 640),
      );
      late String photo;
      await tester.runAsync(() async {
        final saved = await c.saveKeySheet(longName, [image]);
        await c.extractSheet(saved.id);
        photo = saved.imagePaths.single;
      });
      await tester.pumpAndSettle();

      final more = find.byTooltip('더 보기');
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.text('삭제'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      expect(find.text('$longName 사진 1장 삭제'), findsOneWidget);
      final warning = find.text('추출한 내용과 검수 중인 수정도 함께 삭제합니다.');
      expect(warning, findsOneWidget);

      final cancelButton = find.descendant(
        of: dialog,
        matching: find.widgetWithText(TextButton, '취소'),
      );
      final deleteButton = find.descendant(
        of: dialog,
        matching: find.widgetWithText(FilledButton, '삭제'),
      );
      expect(tester.getRect(cancelButton).bottom, lessThanOrEqualTo(640));
      expect(tester.getRect(deleteButton).bottom, lessThanOrEqualTo(640));

      await tester.ensureVisible(warning);
      await tester.pumpAndSettle();
      expect(tester.getRect(warning).top, greaterThanOrEqualTo(0));
      expect(tester.getRect(warning).bottom, lessThanOrEqualTo(640));
      expect(tester.getRect(cancelButton).bottom, lessThanOrEqualTo(640));
      expect(tester.getRect(deleteButton).bottom, lessThanOrEqualTo(640));

      await tester.tap(cancelButton);
      await tester.pumpAndSettle();
      expect(c.keySheets, hasLength(1));
      expect(File(photo).existsSync(), isTrue);

      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.text('삭제'));
      await tester.pumpAndSettle();
      await tester.tap(deleteButton);
      await settle(
        tester,
        () => c.keySheets.isEmpty && !c.busy && !File(photo).existsSync(),
      );
      expect(c.keySheets, isEmpty);
      expect(File(photo).existsSync(), isFalse);
      expect(find.text('삭제됨'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'a saved sheet opens in the editor and its photos can be changed',
    (tester) async {
      final a = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 20, height: 20)),
      );
      final b = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 30, height: 30)),
      );
      final provider = PhotoProvider();
      final c = await openKeys(tester, provider, [a, b]);
      await tester.enterText(find.byType(TextField).first, 'Day 11');
      await tester.tap(find.text('사진 추가'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('사진 2장 저장'));
      await settle(tester, () => c.keySheets.isNotEmpty);
      final before = c.keySheets.single.imagePaths;

      await tester.tap(find.text('Day 11'));
      await settle(
        tester,
        () => find.text('사진 편집 · Day 11').evaluate().isNotEmpty,
      );
      final editorPanel = find.ancestor(
        of: find.text('사진 편집 · Day 11'),
        matching: find.byType(Panel),
      );
      expect(
        find.descendant(of: editorPanel, matching: find.text('사진 2장')),
        findsOneWidget,
      );
      expect(find.text('등록된 답안지는 그대로 두고, 편집한 사진을 새로 저장합니다.'), findsNothing);
      expect(find.text('변경 저장'), findsOneWidget);
      expect(find.text('새 사진으로 저장'), findsNothing);
      expect(find.byIcon(Icons.save_outlined), findsOneWidget);
      expect(find.byIcon(Icons.save_as_outlined), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).enabled,
        isFalse,
      );
      expect(find.text('전체 자동 자르기'), findsOneWidget);
      expect(find.text('자동 자르기'), findsNothing);
      expect(find.text('텍스트로 직접 입력'), findsNothing);
      await tester.tap(find.text('1페이지 삭제'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('변경 저장'));
      await settle(tester, () => find.text('새 답안지').evaluate().isNotEmpty);
      expect(c.error, isNull);
      expect(provider.calls, isEmpty);
      final after = c.keySheets.single.imagePaths;
      expect(after, hasLength(1));
      expect(after, isNot(before));
      expect(File(after.single).readAsBytesSync(), b);
      await settle(tester, () => !File(before.first).existsSync());
      expect(before.any((p) => File(p).existsSync()), isFalse);

      // With an extraction result, changing photos asks first.
      await tester.tap(find.text('정답 추출'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('전송'));
      await settle(
        tester,
        () => find.byType(KeyReviewDialog).evaluate().isNotEmpty,
      );
      await tester.tap(find.byTooltip('닫기').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Day 11'));
      await settle(
        tester,
        () => find.text('사진 편집 · Day 11').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('변경 저장'));
      await tester.pumpAndSettle();
      expect(find.text('사진을 바꿀까요?'), findsOneWidget);
      await tester.tap(find.text('취소').last);
      await tester.pumpAndSettle();
      expect(c.keySheets.single.items, isNotNull);
      await tester.tap(find.widgetWithText(OutlinedButton, '취소'));
      await tester.pumpAndSettle();
      expect(find.text('새 답안지'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('editing a registered key saves the photos as a new sheet', (
    tester,
  ) async {
    final a = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 20, height: 20)),
    );
    final c = await openKeys(tester, PhotoProvider(), const []);
    late List<String> keyPhotos;
    await tester.runAsync(() async {
      await c.addKey('Day 12', keyItems({1: 'apple'}), photos: [a]);
      keyPhotos = c.keys.single.imagePaths;
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('더 보기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('사진 편집'));
    await settle(
      tester,
      () => find.text('사진 편집 · Day 12').evaluate().isNotEmpty,
    );
    expect(find.text('사진 1장'), findsOneWidget);
    expect(find.text('등록된 답안지는 그대로 두고, 편집한 사진을 새로 저장합니다.'), findsNothing);
    expect(find.text('변경 저장'), findsNothing);
    expect(find.text('새 사진으로 저장'), findsOneWidget);
    expect(find.byIcon(Icons.save_as_outlined), findsOneWidget);
    expect(find.byIcon(Icons.save_outlined), findsNothing);
    await tester.tap(find.text('새 사진으로 저장'));
    await settle(tester, () => c.keySheets.isNotEmpty);
    expect(c.keys.single.imagePaths, keyPhotos);
    expect(File(keyPhotos.single).existsSync(), isTrue);
    expect(c.keySheets.single.exam, 'Day 12');
    expect(c.keySheets.single.imagePaths.single, isNot(keyPhotos.single));
    expect(find.text('사진 1장'), findsOneWidget);
    expect(find.textContaining('추출 대기'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('key sheet statuses use distinct icon shapes and tooltips', (
    tester,
  ) async {
    final semanticsHandle = tester.ensureSemantics();
    try {
      final photo = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 20, height: 20)),
      );
      final c = await openKeys(
        tester,
        PhotoProvider(),
        const [],
        size: const Size(360, 640),
      );
      await tester.runAsync(() async {
        final waiting = await c.saveKeySheet('Waiting', [photo]);
        final failed = await c.saveKeySheet('Failed', [photo]);
        final review = await c.saveKeySheet('Review', [photo]);
        final flagged = await c.saveKeySheet('Flagged', [photo]);
        c.keySheets = [
          waiting,
          failed.copyWith(error: () => '추출 오류'),
          review.copyWith(
            items: () => const [KeyItem(index: 1, context: 'I ate an apple.')],
          ),
          flagged.copyWith(
            items: () => [
              for (var i = 1; i <= 20; i++)
                KeyItem(
                  index: i,
                  context: 'Sentence $i.',
                  review: i <= 3 ? '판독 불가' : null,
                ),
            ],
          ),
        ];
      });
      await tester.pumpAndSettle();

      Finder tileOf(String exam) =>
          find.ancestor(of: find.text(exam), matching: find.byType(ListTile));

      (IconData, String, String?, bool) visualOf(String exam) {
        final tile = tester.widget<ListTile>(tileOf(exam));
        final tooltip = tile.leading! as Tooltip;
        final icon = tooltip.child! as Icon;
        return (
          icon.icon!,
          tooltip.message!,
          icon.semanticLabel,
          tooltip.excludeFromSemantics ?? false,
        );
      }

      final waitingVisual = visualOf('Waiting');
      final reviewVisual = visualOf('Review');
      final flaggedVisual = visualOf('Flagged');
      final failedVisual = visualOf('Failed');

      expect(waitingVisual, (
        Icons.description_outlined,
        '추출 대기',
        '추출 대기',
        true,
      ));
      expect(waitingVisual.$1, isNot(Icons.schedule));
      expect(reviewVisual, (Icons.fact_check_outlined, '검수 필요', '검수 필요', true));
      expect(flaggedVisual, reviewVisual);
      expect(failedVisual, (Icons.error_outline, '추출 실패', '추출 실패', true));
      expect({
        waitingVisual.$1,
        reviewVisual.$1,
        failedVisual.$1,
      }, hasLength(3));

      // Status words are not repeated in subtitles; failure reason stays.
      expect(find.textContaining('추출 대기'), findsNothing);
      expect(find.textContaining('검수 필요'), findsNothing);
      expect(find.textContaining('판독 불확실'), findsNothing);
      expect(
        find.descendant(of: tileOf('Waiting'), matching: find.text('사진 1장')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tileOf('Failed'), matching: find.text('추출 오류')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: tileOf('Failed'),
                matching: find.text('추출 오류'),
              ),
            )
            .style
            ?.color,
        failureColor,
      );

      // Clean extracted sheet shows only item count, without a warning badge.
      expect(
        find.descendant(of: tileOf('Review'), matching: find.text('1문항')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: tileOf('Review'),
          matching: find.byIcon(Icons.warning_amber_rounded),
        ),
        findsNothing,
      );

      // Extracted sheet with pending items shows count + warning badge with tooltip/semantics.
      final flaggedTile = tileOf('Flagged');
      expect(
        find.descendant(of: flaggedTile, matching: find.text('20문항')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: flaggedTile, matching: find.text('3')),
        findsOneWidget,
      );
      final badgeIcon = find.descendant(
        of: flaggedTile,
        matching: find.byIcon(Icons.warning_amber_rounded),
      );
      expect(badgeIcon, findsOneWidget);
      expect(tester.widget<Icon>(badgeIcon).semanticLabel, '판독 불확실 3');
      final badgeTooltip = find.descendant(
        of: flaggedTile,
        matching: find.byWidgetPredicate(
          (w) => w is Tooltip && w.message == '판독 불확실 3',
        ),
      );
      expect(badgeTooltip, findsOneWidget);
      expect(tester.widget<Tooltip>(badgeTooltip).excludeFromSemantics, isTrue);

      final waitingSemantics = tester.getSemantics(tileOf('Waiting'));
      expect(waitingSemantics.label, contains('추출 대기'));
      expect(waitingSemantics.label, contains('사진 1장'));
      expect(waitingSemantics.tooltip, isEmpty);

      final failedSemantics = tester.getSemantics(tileOf('Failed'));
      expect(failedSemantics.label, contains('추출 실패'));
      expect(failedSemantics.label, contains('추출 오류'));
      expect(failedSemantics.tooltip, isEmpty);

      final flaggedSemantics = tester.getSemantics(flaggedTile);
      expect(flaggedSemantics.label, contains('검수 필요'));
      expect(flaggedSemantics.label, contains('20문항'));
      expect(flaggedSemantics.label, contains('판독 불확실 3'));
      expect(flaggedSemantics.label.split('\n'), isNot(contains('3')));
      expect(flaggedSemantics.tooltip, isEmpty);

      expect(tester.takeException(), isNull);
    } finally {
      semanticsHandle.dispose();
    }
  });
}
