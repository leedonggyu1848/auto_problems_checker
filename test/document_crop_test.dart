import 'dart:math' as math;

import 'dart:io';
import 'dart:typed_data';

import 'memory_draft_store.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/key_photo_picker.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/ui/crop_dialog.dart';
import 'package:wordmark/ui/key_screen.dart';
import 'package:wordmark/ui/capture_screen.dart';
import 'package:wordmark/domain/editor_draft.dart';
import 'package:image/image.dart' as img;
import 'package:wordmark/domain/document_crop.dart';

/// A dark desk photo with a white, tilted sheet whose corners are [sheet]
/// (pixels, TL TR BR BL), plus dark "text" lines on the sheet.
img.Image photo(List<(int, int)> sheet, {int w = 1200, int h = 900}) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(70, 60, 50));
  img.fillPolygon(
    image,
    vertices: [for (final (x, y) in sheet) img.Point(x, y)],
    color: img.ColorRgb8(235, 235, 228),
  );
  final (x0, y0) = sheet[0];
  final (x2, y2) = sheet[2];
  for (var i = 1; i < 8; i++) {
    final y = y0 + (y2 - y0) * i ~/ 9;
    img.drawLine(
      image,
      x1: x0 + 60,
      y1: y,
      x2: x2 - 80,
      y2: y + 6,
      color: img.ColorRgb8(30, 30, 30),
      thickness: 3,
    );
  }
  return image;
}

void main() {
  test('finds the corners of a tilted sheet', () {
    const sheet = [(260, 110), (930, 160), (880, 820), (190, 760)];
    final corners = detectPaperIn(photo(sheet))!;
    expect(corners, hasLength(4));
    for (var i = 0; i < 4; i++) {
      final (x, y) = sheet[i];
      expect(corners[i].x * 1200, closeTo(x, 20), reason: 'corner $i x');
      expect(corners[i].y * 900, closeTo(y, 20), reason: 'corner $i y');
    }
  });

  test('a sheet filling the photo yields near-full corners', () {
    final corners = detectPaperIn(
      photo([(5, 5), (1195, 5), (1195, 895), (5, 895)]),
    )!;
    expect(corners.first.x, lessThan(0.02));
    expect(corners[2].x, greaterThan(0.98));
  });

  test('no paper-like region means no corners', () {
    final blank = img.Image(width: 600, height: 400);
    img.fill(blank, color: img.ColorRgb8(90, 90, 90));
    expect(detectPaperIn(blank), isNull);
    final small = photo([(500, 400), (560, 400), (560, 450), (500, 450)]);
    expect(detectPaperIn(small), isNull);
    final disc = img.Image(width: 800, height: 800);
    img.fill(disc, color: img.ColorRgb8(40, 40, 40));
    img.fillCircle(
      disc,
      x: 400,
      y: 400,
      radius: 330,
      color: img.ColorRgb8(240, 240, 240),
    );
    expect(detectPaperIn(disc), isNull, reason: 'a round blob is not a sheet');
  });

  test('perspective crop straightens the sheet into a bright rectangle', () {
    const sheet = [(260, 110), (930, 160), (880, 820), (190, 760)];
    final source = photo(sheet);
    final corners = [for (final (x, y) in sheet) (x: x / 1199, y: y / 899)];
    final out = warpPaper(source, corners);
    // The longer of the opposite edges sets each side.
    expect(out.width, closeTo(math.sqrt(690 * 690 + 60 * 60), 2));
    expect(out.height, closeTo(math.sqrt(50 * 50 + 660 * 660), 2));
    double brightness(int x, int y) =>
        out.getPixel(x, y).luminanceNormalized.toDouble();
    expect(brightness(3, 3), greaterThan(0.8), reason: 'corner is paper');
    expect(brightness(out.width - 4, out.height - 4), greaterThan(0.8));
    expect(brightness(out.width ~/ 2, 2), greaterThan(0.8));
  });

  test('very large crops are scaled to the size cap', () {
    final big = img.Image(width: 4000, height: 3000);
    img.fill(big, color: img.ColorRgb8(240, 240, 240));
    final out = warpPaper(big, const [
      (x: 0.0, y: 0.0),
      (x: 1.0, y: 0.0),
      (x: 1.0, y: 1.0),
      (x: 0.0, y: 1.0),
    ]);
    expect(math.max(out.width, out.height), maxCropSize);
  });

  test('DocAligner input tensor is 256x256 NCHW BGR normalized to 0..1', () {
    final solid = img.Image(width: 40, height: 20);
    // R=255, G=128, B=0 -> BGR planes should be 0.0, ~0.502, 1.0.
    img.fill(solid, color: img.ColorRgb8(255, 128, 0));
    final tensor = prepareDocAlignerInputImage(solid);
    const plane = docAlignerInputSize * docAlignerInputSize;
    expect(tensor.length, 3 * plane);
    expect(tensor[0], closeTo(0.0, 1e-6), reason: 'B channel first');
    expect(tensor[plane], closeTo(128 / 255, 1e-5), reason: 'G channel second');
    expect(tensor[2 * plane], closeTo(1.0, 1e-6), reason: 'R channel third');
  });

  test(
    'DocAligner heatmap decoder picks the largest blob centroid per corner',
    () {
      const h = 64, w = 64, plane = h * w;
      final hm = List<double>.filled(4 * plane, 0.0);
      void paintBlob(int ch, int cx, int cy, int r, double v) {
        for (var y = cy - r; y <= cy + r; y++) {
          for (var x = cx - r; x <= cx + r; x++) {
            if (x >= 0 && x < w && y >= 0 && y < h) {
              hm[ch * plane + y * w + x] = v;
            }
          }
        }
      }

      // Valid sheet blobs + a smaller noise speck in channel 0 that must be ignored.
      paintBlob(0, 12, 10, 2, 0.9);
      paintBlob(0, 50, 50, 0, 0.95);
      paintBlob(1, 52, 12, 2, 0.8);
      paintBlob(2, 50, 54, 2, 0.85);
      paintBlob(3, 10, 52, 2, 0.75);

      final corners = decodeDocAlignerHeatmap(hm, h, w)!;
      expect(corners, hasLength(4));
      expect(corners[0].x, closeTo(12.5 / w, 1e-6));
      expect(corners[0].y, closeTo(10.5 / h, 1e-6));
      expect(corners[1].x, closeTo(52.5 / w, 1e-6));
      expect(corners[2].y, closeTo(54.5 / h, 1e-6));
      expect(corners[3].x, closeTo(10.5 / w, 1e-6));

      // Missing one corner (below threshold) yields null.
      final missing = List<double>.from(hm);
      for (var i = 0; i < plane; i++) {
        missing[3 * plane + i] = 0.2;
      }
      expect(decodeDocAlignerHeatmap(missing, h, w), isNull);

      // Crossed / non-convex corners (swapping TR and BR) yield null.
      final crossed = List<double>.from(hm);
      for (var i = 0; i < plane; i++) {
        final tmp = crossed[plane + i];
        crossed[plane + i] = crossed[2 * plane + i];
        crossed[2 * plane + i] = tmp;
      }
      expect(decodeDocAlignerHeatmap(crossed, h, w), isNull);
    },
  );

  test(
    'detectPaper uses ML detector when available and falls back otherwise',
    () async {
      final bytes = Uint8List.fromList(
        img.encodeJpg(
          photo(const [(260, 110), (930, 160), (880, 820), (190, 760)]),
        ),
      );
      const mlCorners = [
        (x: 0.15, y: 0.15),
        (x: 0.85, y: 0.15),
        (x: 0.85, y: 0.85),
        (x: 0.15, y: 0.85),
      ];
      addTearDown(() => paperDetector = null);

      paperDetector = (_) async => (usedModel: true, corners: mlCorners);
      expect(await detectPaper(bytes), mlCorners);

      paperDetector = (_) async => (usedModel: true, corners: null);
      expect(
        await detectPaper(bytes),
        isNull,
        reason: 'authoritative ML null does not fall back to heuristic',
      );

      paperDetector = (_) async => (usedModel: false, corners: null);
      final fallback = await detectPaper(bytes);
      expect(fallback, isNotNull);
      expect(fallback!.first.x * 1200, closeTo(260, 25));
    },
  );

  testWidgets('corners can be dragged; a crossed shape cannot be cut', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = Uint8List.fromList(
      img.encodePng(
        photo(const [(260, 110), (930, 160), (880, 820), (190, 760)]),
      ),
    );
    final image = (await tester.runAsync(() => decodeImageFromList(bytes)))!;
    PaperCorners? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<PaperCorners>(
              context: context,
              builder: (_) => CropDialog(image: image, preview: bytes),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('자동 인식 실패 · 네 모서리를 직접 맞추세요'), findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('corner-0')),
      const Offset(40, 30),
    );
    await tester.pump();
    final cut = find.widgetWithText(FilledButton, '자르기');
    expect(tester.widget<FilledButton>(cut).onPressed, isNotNull);
    await tester.drag(
      find.byKey(const ValueKey('corner-0')),
      const Offset(900, 0),
    );
    await tester.pump();
    expect(find.text('네 점이 사각형이 되도록 맞추세요'), findsOneWidget);
    expect(tester.widget<FilledButton>(cut).onPressed, isNull);
    await tester.tap(find.text('초기화'));
    await tester.pump();
    await tester.drag(
      find.byKey(const ValueKey('corner-2')),
      const Offset(-30, -20),
    );
    await tester.pump();
    await tester.tap(cut);
    await tester.pumpAndSettle();
    expect(result, hasLength(4));
    expect(result![0], defaultCorners[0]);
    expect(result![2].x, lessThan(defaultCorners[2].x));
    expect(tester.takeException(), isNull);
  });

  testWidgets('answer-key photo is cut automatically and can be undone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('wordmark-crop');
    addTearDown(() => dir.deleteSync(recursive: true));
    final original = Uint8List.fromList(
      img.encodeJpg(
        photo(const [(260, 110), (930, 160), (880, 820), (190, 760)]),
      ),
    );
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: c,
              builder: (_, _) => KeyScreen(
                controller: c,
                onGrade: () {},
                photoPicker: _Picker(original),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('사진 추가'));
    await tester.pumpAndSettle();
    expect(find.text('전체 자동 자르기'), findsOneWidget);
    expect(find.text('자동 자르기'), findsNothing);
    expect(find.text('직접 자르기'), findsOneWidget);
    await tester.tap(find.text('전체 자동 자르기'));
    for (var i = 0; i < 200 && find.text('원래대로').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.text('원래대로'), findsOneWidget);
    expect(find.text('전체 자동 자르기'), findsNothing);
    expect(c.error, isNull);
    final shown =
        tester.widget<Image>(find.byType(Image).first).image as MemoryImage;
    final cropped = img.decodeImage(shown.bytes)!;
    expect(cropped.width, closeTo(693, 20));
    expect(cropped.height, closeTo(662, 20));
    await tester.runAsync(() async {
      await tester.tap(find.text('원래대로'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    final restored =
        tester.widget<Image>(find.byType(Image).first).image as MemoryImage;
    expect(
      img.decodeImage(restored.bytes)!.width,
      img.decodeImage(original)!.width,
    );
    expect(find.text('원래대로'), findsNothing);
    expect(find.text('전체 자동 자르기'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'student batch crop identifies failed pages through reordering and deletion',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('student-crop');
      addTearDown(() => dir.deleteSync(recursive: true));
      final sheet = Uint8List.fromList(
        img.encodeJpg(
          photo(const [(260, 110), (930, 160), (880, 820), (190, 760)]),
        ),
      );
      final blankImage = img.Image(width: 600, height: 400);
      img.fill(blankImage, color: img.ColorRgb8(90, 90, 90));
      final blank = Uint8List.fromList(img.encodeJpg(blankImage));
      final scanned = Uint8List.fromList(sheet);
      final alreadyCropped = Uint8List.fromList(sheet);
      final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
      c.drafts[DraftKind.submission] = EditorDraft(
        name: 'Exam',
        student: 'Student',
        photos: [
          DraftPhoto(original: sheet, prepared: sheet),
          DraftPhoto(original: blank, prepared: blank),
          DraftPhoto(original: scanned, prepared: scanned, scanned: true),
          DraftPhoto(
            original: alreadyCropped,
            prepared: alreadyCropped,
            uncropped: Uint8List.fromList(sheet),
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (_, _) => CaptureScreen(
                  controller: c,
                  onResult: () {},
                  onSettings: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('자동 자르기'), findsNothing);
      await tester.tap(find.text('전체 자동 자르기'));
      for (
        var i = 0;
        i < 300 && find.text('자동 자르기 실패').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('1장 완료 · 1장 자동 인식 실패'), findsOneWidget);
      expect(find.text('2페이지 확인'), findsOneWidget);
      final photos = c.drafts[DraftKind.submission]!.photos;
      expect(photos[1].cropFailed, isTrue);
      expect(photos[2].original, same(scanned));
      expect(photos[2].uncropped, isNull);
      expect(photos[3].original, same(alreadyCropped));
      await tester.tap(find.text('2페이지 확인'));
      await tester.pumpAndSettle();
      final preview =
          tester.widget<Image>(find.byType(Image).first).image as MemoryImage;
      expect(identical(preview.bytes, blank), isTrue);
      await tester.tap(find.byTooltip('앞 페이지로 이동'));
      await tester.pumpAndSettle();
      expect(find.text('1페이지 확인'), findsOneWidget);
      await tester.tap(find.byTooltip('이 페이지 삭제'));
      await tester.pumpAndSettle();
      expect(find.text('자동 자르기 실패'), findsNothing);
      expect(find.text('전체 자동 자르기'), findsNothing);
      expect(
        c.drafts[DraftKind.submission]!.photos.any((p) => p.cropFailed),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'batch auto-crop cuts all detectable pages and can be undone before saving',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('wordmark-crop-all');
      addTearDown(() => dir.deleteSync(recursive: true));

      final sheetA = Uint8List.fromList(
        img.encodeJpg(
          photo(const [(260, 110), (930, 160), (880, 820), (190, 760)]),
        ),
      );
      final sheetB = Uint8List.fromList(
        img.encodeJpg(
          photo(const [(200, 120), (980, 140), (940, 800), (220, 780)]),
        ),
      );
      final blankImg = img.Image(width: 600, height: 400);
      img.fill(blankImg, color: img.ColorRgb8(90, 90, 90));
      final uncroppable = Uint8List.fromList(img.encodeJpg(blankImg));

      final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (_, _) => KeyScreen(
                  controller: c,
                  onGrade: () {},
                  photoPicker: _MultiPicker([sheetA, sheetB, uncroppable]),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('사진 추가'));
      await tester.pumpAndSettle();
      expect(find.text('전체 자동 자르기'), findsOneWidget);
      expect(find.text('전체 원래대로'), findsNothing);

      await tester.tap(find.text('전체 자동 자르기'));
      for (var i = 0; i < 300 && find.text('전체 원래대로').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.text('2장 완료 · 1장 자동 인식 실패'), findsOneWidget);
      expect(find.text('전체 원래대로'), findsOneWidget);
      final croppedA = img.decodeImage(
        (tester.widget<Image>(find.byType(Image).first).image as MemoryImage)
            .bytes,
      )!;
      expect(croppedA.width, closeTo(693, 20));

      expect(find.text('자동 자르기 실패'), findsOneWidget);
      expect(find.text('3페이지 확인'), findsOneWidget);
      expect(find.text('1페이지 확인'), findsNothing);
      await tester.tap(find.text('3페이지 확인'));
      await tester.pumpAndSettle();
      final failedPhoto =
          tester.widget<Image>(find.byType(Image).first).image as MemoryImage;
      expect(identical(failedPhoto.bytes, uncroppable), isTrue);
      await tester.tap(find.text('1페이지'));
      await tester.pumpAndSettle();

      // Undo all restores all cropped pages before saving.
      await tester.runAsync(() async {
        await tester.tap(find.text('전체 원래대로'));
        await Future<void>.delayed(const Duration(seconds: 1));
      });
      await tester.pumpAndSettle();
      expect(find.text('전체 원래대로'), findsNothing);
      final restoredA =
          tester.widget<Image>(find.byType(Image).first).image as MemoryImage;
      expect(
        img.decodeImage(restoredA.bytes)!.width,
        img.decodeImage(sheetA)!.width,
      );
      await tester.tap(find.text('3페이지 확인'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('이전 순서로 이동'));
      await tester.pumpAndSettle();
      expect(find.text('2페이지 확인'), findsOneWidget);
      expect(find.text('3페이지 확인'), findsNothing);
      await tester.tap(find.text('2페이지 삭제'));
      await tester.pumpAndSettle();
      expect(find.text('자동 자르기 실패'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

class _Picker extends KeyPhotoPicker {
  final Uint8List photo;
  _Picker(this.photo);
  @override
  Future<List<Uint8List>> pick({bool camera = false}) async => [photo];
}

class _MultiPicker extends KeyPhotoPicker {
  final List<Uint8List> photos;
  _MultiPicker(this.photos);
  @override
  Future<List<Uint8List>> pick({bool camera = false}) async => photos;
}
