import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/document_scanner.dart';
import 'package:wordmark/data/key_photo_picker.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/editor_draft.dart';
import 'package:wordmark/domain/document_crop.dart';
import 'package:wordmark/ui/capture_screen.dart';
import 'package:wordmark/ui/key_screen.dart';

import 'memory_draft_store.dart';

class FakeScanner extends DocumentPhotoScanner {
  final List<Uint8List> images;
  final bool fail;
  int? limit;
  FakeScanner(this.images, {this.fail = false});
  @override
  Future<List<Uint8List>> scan({required int pageLimit}) async {
    limit = pageLimit;
    if (fail) throw const FileSystemException('module unavailable');
    return images;
  }
}

class FakePicker extends KeyPhotoPicker {
  int calls = 0;
  final Uint8List photo;
  FakePicker(this.photo);
  @override
  Future<List<Uint8List>> pick({bool camera = false}) async {
    calls++;
    return [photo];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('google_mlkit_document_scanner');
  for (final cancel in [true, false]) {
    test(
      'native scanner options and ${cancel ? "cancel" : "failure"}',
      () async {
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              if (call.method == 'vision#closeDocumentScanner') return null;
              throw PlatformException(
                code: 'DocumentScanner',
                message: cancel
                    ? 'Operation cancelled'
                    : 'Failed to start document scanner',
              );
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );
        final future = DocumentPhotoScanner().scan(pageLimit: 7);
        if (cancel) {
          expect(await future, isEmpty);
        } else {
          await expectLater(future, throwsA(isA<PlatformException>()));
        }
        expect((calls.first.arguments as Map)['options'], {
          'pageLimit': 7,
          'formats': ['jpeg'],
          'mode': 'base',
          'isGalleryImport': false,
        });
        expect(calls.last.method, 'vision#closeDocumentScanner');
      },
    );
  }

  for (final key in [false, true]) {
    for (final outcome in ['success', 'cancel', 'failure']) {
      testWidgets('${key ? DraftKind.key : 'student'} scanner $outcome', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        tester.view.physicalSize = const Size(1300, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final dir = Directory.systemTemp.createTempSync();
        addTearDown(() => dir.deleteSync(recursive: true));
        final c = AppController(
          LocalStore(dir),
          draftStore: MemoryDraftStore(),
        );
        final photo = Uint8List.fromList(
          img.encodeJpg(img.Image(width: 20, height: 30)),
        );
        paperDetector = (_) async => (usedModel: true, corners: null);
        addTearDown(() => paperDetector = null);
        final kind = key ? DraftKind.key : DraftKind.submission;
        c.updateDraft(
          kind,
          EditorDraft(
            photos: [
              DraftPhoto(original: photo, prepared: photo, scanned: true),
            ],
          ),
        );
        final scanner = FakeScanner(
          outcome == 'success' ? [photo, photo] : [],
          fail: outcome == 'failure',
        );
        final picker = FakePicker(photo);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: key
                  ? KeyScreen(
                      controller: c,
                      onGrade: () {},
                      scanner: scanner,
                      photoPicker: picker,
                    )
                  : CaptureScreen(
                      controller: c,
                      onResult: () {},
                      onSettings: () {},
                      scanner: scanner,
                      photoPicker: picker,
                    ),
            ),
          ),
        );
        await tester.runAsync(() async {
          await tester.tap(find.byIcon(Icons.camera_alt_outlined).first);
          await Future<void>.delayed(const Duration(milliseconds: 500));
        });
        await tester.pumpAndSettle();
        expect(scanner.limit, key ? 19 : 9);
        expect(picker.calls, outcome == 'failure' ? 1 : 0);
        expect(
          c.drafts[kind]!.photos.length,
          outcome == 'success'
              ? 3
              : outcome == 'failure'
              ? 2
              : 1,
        );
        if (outcome == 'success') {
          expect(
            c.drafts[kind]!.photos.every(
              (p) => p.scanned && p.uncropped == null,
            ),
            isTrue,
          );
          expect(find.textContaining('장 추가됨'), findsNothing);
          // All scanned pages leave the bulk auto-crop action disabled.
          expect(find.text('전체 자동 자르기'), findsNothing);
          await tester.runAsync(() async {
            await tester.tap(find.text('직접 자르기'));
            await Future<void>.delayed(const Duration(milliseconds: 500));
          });
          await tester.pumpAndSettle();
          await tester.runAsync(() async {
            await tester.tap(find.text('자르기'));
            await Future<void>.delayed(const Duration(milliseconds: 500));
          });
          await tester.pumpAndSettle();
          expect(
            c.drafts[kind]!.photos.any((p) => p.uncropped != null && p.scanned),
            isTrue,
          );
        }
        if (outcome == 'failure') {
          expect(find.text('사진 2장 추가됨'), findsOneWidget);
          await tester.tap(find.text('촬영 완료'));
          await tester.pumpAndSettle();
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
