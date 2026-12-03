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
    return '1,1,apple\n1,2,book\n2,2,desk\n2,3,cat';
  }
}

void main() {
  test('page answers merge by index, matching overlap collapses, conflicting overlap stays unresolved', () {
    final draft = parseKeyPhotos(
      '1,1,apple\n1,2,book\n2,2,Book\n2,3,cat\n3,3,dog',
      3,
    );
    expect(draft.csv, '1,apple\n2,book\n3,?');
    expect(draft.warnings, hasLength(2));
    expect(draft.warnings.last, contains('사진마다 다릅니다'));
  });
  test('missing pages and malformed source indices are reported', () {
    final draft = parseKeyPhotos('1,1,apple\n4,2,book\nbad', 3);
    expect(draft.csv, '1,apple');
    expect(draft.warnings.join(), contains('2번째 사진'));
    expect(draft.warnings.join(), contains('3번째 사진'));
    expect(draft.warnings.join(), contains('형식'));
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
      expect(content[0]['text'], contains('photo,index,word'));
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
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        '1,apple\n2,?\n3,cat',
      );
      expect(find.textContaining('2번 정답이 사진마다 다릅니다'), findsOneWidget);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, '저장'));
      await tester.pumpAndSettle();
      expect(c.keys, isEmpty);
      expect(c.error, isNotNull);
      await tester.enterText(
        find.byType(TextField).last,
        '1,apple\n2,book\n3,cat',
      );
      await tester.pump();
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
      expect(c.keys.single.answers.length, 3);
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
