import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/key_photo_picker.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/domain/answer_key_draft.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/json_view.dart';
import 'package:wordmark/ui/key_screen.dart';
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
  @override
  Future<void> save(Map<String, dynamic> state) async {}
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
  @override
  Future<String> readKey(ApiConfig config, List<Uint8List> photos) async {
    calls.add(photos);
    if (fail) throw const ApiFailure('사진 전송 실패');
    return '{"items":['
        '{"index":1,"answer":"apple"},'
        '{"index":2,"answer":"_","review":"여러 정답 후보: book / desk"},'
        '{"index":3,"answer":"cat","context":"The ___ is sleeping."}]}';
  }
}

void main() {
  test('unsettled items become "_" with a reason; nothing is guessed', () {
    final draft = parseKeyReference('''
Here is the reference:
{"items":[
 {"index":1,"answer":"an apple","accepted":["apples"],"context":"I ate an apple. (나는 사과를 먹었다.)"},
 {"index":2,"answer":"book"},{"index":2,"answer":"Book"},
 {"index":3,"answer":"cat"},{"index":3,"answer":"dog"},
 {"index":4,"answer":""},
 {"index":5,"answer":"run","review":"후보 run / ran"},
 {"index":6,"answer":"_","review":"가려짐"},
 {"index":"x","answer":"bad"}
]}''');
    expect(draft.items.map((i) => i.index), [1, 2, 3, 4, 5, 6]);
    expect(draft.items[0].answer, 'an apple');
    expect(draft.items[0].toJson().containsKey('accepted'), isFalse);
    expect(draft.items[0].context, 'I ate an apple. (나는 사과를 먹었다.)');
    expect(draft.items[1].answer, 'book');
    expect(draft.items[2].answer, '_');
    expect(draft.items[2].review, '여러 정답 후보: cat / dog');
    expect(draft.items[3].answer, '_');
    expect(draft.items[4].answer, '_');
    expect(draft.items[4].review, '후보 run / ran');
    expect(draft.items[5].review, '가려짐');
    expect(draft.needsReview.map((i) => i.index), [3, 4, 5, 6]);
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
      const KeyItem(index: 2, answer: 'went', context: 'I ___ home.'),
      const KeyItem(index: 1, answer: '_', review: '가려짐'),
    ];
    final text = referenceJson(items);
    expect(text, contains('\n  "items": ['));
    expect(parseReferenceJson(text).map((i) => i.index), [1, 2]);
    expect(parseReferenceJson(text).first.needsReview, isTrue);
    expect(
      () => parseReferenceJson('{"items":[{"index":1,"answer":"a"}\n,]}'),
      throwsA(
        isA<FormatException>().having((e) => e.message, 'm', contains('줄')),
      ),
    );
    expect(
      () => parseReferenceJson(
        '{"items":[{"index":1,"answer":"a"},{"index":1,"answer":"b"}]}',
      ),
      throwsA(
        isA<FormatException>().having((e) => e.message, 'm', contains('중복')),
      ),
    );
    expect(
      () => parseReferenceJson('{"items":[{"index":1,"answer":3}]}'),
      throwsFormatException,
    );
    expect(
      () => parseReferenceJson(
        '{"items":[{"index":1,"answer":"a","accepted":["b"]}]}',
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
  test('JSON colors keys, strings and the "_" placeholder', () {
    final spans = jsonSpans('{"answer": "_", "index": 1}');
    final placeholder = spans.firstWhere((s) => s.text == '"_"');
    expect(placeholder.style?.backgroundColor, isNotNull);
    final key = spans.firstWhere((s) => s.text == '"answer"');
    expect(key.style?.fontWeight, FontWeight.w600);
    expect(spans.map((s) => s.text).join(), '{"answer": "_", "index": 1}');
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
      expect(content[0]['text'], contains('"answer" to "_"'));
      expect(content[0]['text'], isNot(contains('notes')));
      expect(content[0]['text'], isNot(contains('accepted')));
      expect(content[0]['text'], contains('no blanks or underscores'));
    });
  }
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
      () => provider.readKey(config, [
        Uint8List(VlmProvider.maxKeyPhotoBytes + 1),
      ]),
      throwsA(isA<ApiFailure>()),
    );
    expect(adapter.request, isNull);
  });
  testWidgets(
    'multiple photos can be ordered, sent together, conflicts edited and saved once',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final first = Uint8List.fromList(
            img.encodeJpg(img.Image(width: 20, height: 20)),
          ),
          second = Uint8List.fromList(
            img.encodeJpg(img.Image(width: 30, height: 30)),
          );
      final provider = PhotoProvider();
      final c = AppController(MemoryStore(), provider: provider)
        ..config = const ApiConfig(Vendor.openai, 'vision', 'test');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (_, child) => KeyScreen(
                  controller: c,
                  onGrade: () {},
                  photoPicker: PhotoPicker([first, second]),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'Day 10');
      await tester.tap(find.text('사진 추가'));
      await tester.pumpAndSettle();
      expect(find.text('사진 2장'), findsOneWidget);
      await tester.tap(find.byTooltip('다음 순서로 이동'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('정답 추출'));
      await tester.pumpAndSettle();
      expect(provider.calls, hasLength(1));
      expect(provider.calls.single.first, same(second));
      expect(provider.calls.single.last, same(first));
      expect(find.text('확인 필요 1'), findsOneWidget);
      expect(find.textContaining('여러 정답 후보: book / desk'), findsWidgets);
      expect(
        tester
            .widget<CheckboxListTile>(find.byType(CheckboxListTile))
            .onChanged,
        isNull,
      );
      final editor = find.byType(TextField).last;
      final json = tester.widget<TextField>(editor).controller!.text;
      expect(json, contains('"answer": "_"'));
      await tester.enterText(
        editor,
        json.replaceFirst('"answer": "_"', '"answer": "desk",'),
      );
      await tester.pump();
      expect(find.textContaining('JSON 문법 오류'), findsOneWidget);
      await tester.enterText(
        editor,
        json.replaceFirst('"answer": "_"', '"answer": "desk"'),
      );
      await tester.pump();
      expect(find.text('확인 필요 1'), findsNothing);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, '저장'));
      for (var i = 0; i < 40 && c.keys.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(c.error, isNull);
      expect(c.keys.single.answers, {1: 'apple', 2: 'desk', 3: 'cat'});
      expect(c.keys.single.items.last.context, 'The ___ is sleeping.');
      expect(c.keys.single.items[1].review, isNull);
      expect(c.keys.single.imagePaths.length, 2);
      expect(find.byTooltip('사진 2장 보기'), findsOneWidget);
      c.store.root.deleteSync(recursive: true);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'photo removal invalidates old extraction and failed upload keeps remaining photo',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final image = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 20, height: 20)),
      );
      final provider = PhotoProvider();
      final c = AppController(MemoryStore(), provider: provider)
        ..config = const ApiConfig(Vendor.openai, 'vision', 'test');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (_, child) => KeyScreen(
                  controller: c,
                  onGrade: () {},
                  photoPicker: PhotoPicker([image, image]),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('사진 추가'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('정답 추출'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1페이지 삭제'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CheckboxListTile>(find.byType(CheckboxListTile))
            .onChanged,
        isNull,
      );
      provider.fail = true;
      await tester.tap(find.text('정답 추출'));
      await tester.pumpAndSettle();
      expect(find.byType(ChoiceChip), findsOneWidget);
      expect(c.error, '사진 전송 실패');
      expect(c.keys, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
