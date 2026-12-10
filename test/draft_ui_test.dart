import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/editor_draft.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/app.dart';
import 'package:wordmark/ui/widgets.dart';

import 'memory_draft_store.dart';

void main() {
  for (final kind in DraftKind.values) {
    testWidgets('${kind.name} round-trips draft photo state', (tester) async {
      tester.view.physicalSize = const Size(1300, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('draft-photos');
      addTearDown(() => dir.deleteSync(recursive: true));
      final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
      Uint8List photo(int width) => Uint8List.fromList(
        img.encodeJpg(img.Image(width: width, height: 20)),
      );
      final scanned = photo(20);
      final cropped = photo(30);
      final uncropped = photo(40);
      final photos = [
        DraftPhoto(original: scanned, prepared: scanned, scanned: true),
        DraftPhoto(original: cropped, prepared: scanned, uncropped: uncropped),
        DraftPhoto(original: uncropped, prepared: uncropped, cropFailed: true),
      ];
      final name = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == '문제 이름',
      );
      Finder page(int number) => find.ancestor(
        of: find.textContaining('$number페이지'),
        matching: find.byType(ChoiceChip),
      );

      Future<void> open(EditorDraft draft) async {
        await tester.pumpWidget(const SizedBox.shrink());
        c.updateDraft(kind, draft);
        await tester.pumpWidget(WordmarkApp(controller: c));
        if (kind == DraftKind.submission) {
          await tester.tap(find.text('채점하기').last);
        }
        await tester.pumpAndSettle();
      }

      await open(EditorDraft(name: 'Exam', selected: 1, photos: photos));
      expect(tester.widget<ChoiceChip>(page(2)).selected, isTrue);
      expect(
        find.text(
          kind == DraftKind.key ? '기기에 저장 · 정답 추출 때 전송' : '기기에 저장 · 채점할 때 전송',
        ),
        findsOneWidget,
      );
      expect(find.text('원래대로'), findsOneWidget);
      expect(find.text('3페이지 확인'), findsOneWidget);
      await tester.enterText(name, 'Edited exam');
      final saved = c.drafts[kind]!;
      expect(saved.selected, 1);
      expect(saved.photos.map((p) => p.original), [
        scanned,
        cropped,
        uncropped,
      ]);
      expect(saved.photos.map((p) => p.prepared), [
        scanned,
        scanned,
        uncropped,
      ]);
      expect(saved.photos.map((p) => p.uncropped), [null, uncropped, null]);
      expect(saved.photos.map((p) => p.scanned), [true, false, false]);
      expect(saved.photos.map((p) => p.cropFailed), [false, false, true]);

      for (final (selected, pageNumber) in [(-1, 1), (99, 3)]) {
        await open(
          EditorDraft(name: 'Exam', selected: selected, photos: photos),
        );
        expect(tester.widget<ChoiceChip>(page(pageNumber)).selected, isTrue);
      }

      await open(const EditorDraft(name: 'Exam', selected: 99));
      expect(page(1), findsNothing);
      expect(find.textContaining('때 전송'), findsNothing);
      await tester.enterText(name, 'Edited empty exam');
      expect(c.drafts[kind]!.photos, isEmpty);
      expect(c.drafts[kind]!.selected, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'tabs preserve both editor drafts and saving clears student photos',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('draft-ui');
      addTearDown(() => dir.deleteSync(recursive: true));
      final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
      final photo = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 20, height: 30)),
      );
      final other = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 30, height: 20)),
      );
      c.updateDraft(
        DraftKind.key,
        EditorDraft(
          name: 'Key draft',
          photos: [
            DraftPhoto(original: photo, prepared: photo, uncropped: other),
          ],
        ),
      );
      c.updateDraft(
        DraftKind.submission,
        EditorDraft(
          name: 'Exam',
          student: 'Student',
          selected: 1,
          photos: [
            DraftPhoto(original: photo, prepared: photo),
            DraftPhoto(original: other, prepared: other, cropFailed: true),
          ],
        ),
      );
      c.submissions = [
        Submission(
          id: 'saved',
          exam: 'Saved exam',
          student: 'Other',
          attempt: 1,
          imagePaths: const ['missing.jpg'],
          savedAt: DateTime(2026),
        ),
      ];
      await tester.pumpWidget(WordmarkApp(controller: c));
      Finder input(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );
      expect(
        tester.widget<TextField>(input('문제 이름')).controller!.text,
        'Key draft',
      );
      expect(find.text('원래대로'), findsOneWidget);
      expect(find.text('1,apple'), findsNothing);
      expect(find.text('임시 저장됨'), findsOneWidget);
      await tester.enterText(input('문제 이름'), 'Edited key');
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input('학생 이름')).controller!.text,
        'Student',
      );
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '2페이지 확인'))
            .selected,
        isTrue,
      );
      await tester.enterText(input('학생 이름'), 'Edited student');
      await tester.tap(find.text('2페이지 확인'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('앞으로 옮기기'));
      await tester.pumpAndSettle();
      expect(find.text('1페이지 확인'), findsOneWidget);
      await tester.tap(find.text('답안지').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input('문제 이름')).controller!.text,
        'Edited key',
      );
      expect(find.text('1,apple'), findsNothing);
      expect(find.text('원래대로'), findsOneWidget);
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input('학생 이름')).controller!.text,
        'Edited student',
      );
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1페이지 확인'))
            .selected,
        isTrue,
      );
      expect(find.text('1페이지 확인'), findsOneWidget);
      await tester.tap(find.text('채점 목록 1'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey(('submission', 'Saved exam', 'Other', 1))),
      );
      await tester.pumpAndSettle();
      expect(find.text('작성 중인 작업을 바꿀까요?'), findsOneWidget);
      expect(find.text('작성 중인 사진 2장과 입력 내용이 사라집니다.'), findsOneWidget);
      expect(find.text('바꾸기'), findsOneWidget);
      expect(find.text('계속 작성'), findsOneWidget);
      await tester.tap(find.text('계속 작성'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('답안 저장'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input('학생 이름')).controller!.text,
        'Edited student',
      );
      expect(find.text('1페이지 확인'), findsOneWidget);
      await tester.tap(find.text('사진 2장 저장'));
      for (var i = 0; i < 200 && (c.busy || c.submissions.length < 2); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(c.submissions.first.student, 'Edited student');
      expect(c.drafts[DraftKind.submission]!.photos, isEmpty);
      expect(c.drafts[DraftKind.submission]!.student, isEmpty);
      expect(c.drafts[DraftKind.key]!.photos, hasLength(1));
      expect(find.text('임시 저장됨'), findsNothing);
      // The saved notice offers a shortcut yet still goes away by itself.
      expect(find.textContaining('회차 저장됨'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.textContaining('회차 저장됨'), findsNothing);
      await tester.tap(find.text('사용량').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      expect(find.text('자동 자르기 실패 · 직접 잘라 주세요.'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('confirmReplaceDraft states exact lost draft items and actions', (
    tester,
  ) async {
    late Future<bool> pending;
    Future<void> open({required int photos, bool hasText = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                pending = confirmReplaceDraft(
                  context,
                  photos: photos,
                  hasText: hasText,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    await open(photos: 3, hasText: true);
    expect(find.text('작성 중인 작업을 바꿀까요?'), findsOneWidget);
    expect(find.text('작성 중인 사진 3장과 입력 내용이 사라집니다.'), findsOneWidget);
    expect(find.text('계속 작성'), findsOneWidget);
    expect(find.text('바꾸기'), findsOneWidget);
    await tester.tap(find.text('바꾸기'));
    await tester.pumpAndSettle();
    expect(await pending, isTrue);

    await open(photos: 2);
    expect(find.text('작성 중인 사진 2장이 사라집니다.'), findsOneWidget);
    await tester.tap(find.text('계속 작성'));
    await tester.pumpAndSettle();
    expect(await pending, isFalse);

    await open(photos: 0, hasText: true);
    expect(find.text('작성 중인 입력 내용이 사라집니다.'), findsOneWidget);
    await tester.tap(find.text('바꾸기'));
    await tester.pumpAndSettle();
    expect(await pending, isTrue);
  });

  testWidgets('key editor confirms replacing draft with actual photo count', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('draft-key-confirm');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    final photo = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 20, height: 30)),
    );
    c.updateDraft(
      DraftKind.key,
      EditorDraft(
        name: '',
        photos: [DraftPhoto(original: photo, prepared: photo)],
      ),
    );
    c.keySheets = [
      KeySheet(
        id: 'sheet-1',
        exam: 'Saved sheet',
        imagePaths: const ['missing.jpg'],
        savedAt: DateTime(2026),
      ),
    ];
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.text('Saved sheet'));
    await tester.pumpAndSettle();
    expect(find.text('작성 중인 사진 1장이 사라집니다.'), findsOneWidget);
    expect(find.text('계속 작성'), findsOneWidget);
    expect(find.text('바꾸기'), findsOneWidget);
    await tester.tap(find.text('계속 작성'));
    await tester.pumpAndSettle();

    final nameField = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == '문제 이름',
    );
    await tester.enterText(nameField, 'Draft exam');
    await tester.tap(find.text('Saved sheet'));
    await tester.pumpAndSettle();
    expect(find.text('작성 중인 사진 1장과 입력 내용이 사라집니다.'), findsOneWidget);
    await tester.tap(find.text('계속 작성'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'submission editor confirms custom exam name draft but not auto-filled default',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('draft-exam-confirm');
      addTearDown(() => dir.deleteSync(recursive: true));
      final photo = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 20, height: 30)),
      );
      final imageFile = File('${dir.path}/saved.jpg')..writeAsBytesSync(photo);
      final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
      c.submissions = [
        Submission(
          id: 'saved',
          exam: 'Saved exam',
          student: 'Other',
          attempt: 1,
          imagePaths: [imageFile.path],
          savedAt: DateTime(2026),
        ),
      ];
      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      Finder input(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );
      expect(
        tester.widget<TextField>(input('문제 이름')).controller!.text,
        'Saved exam',
      );

      // Auto-filled default exam name alone opens saved submission without confirmation.
      await tester.tap(find.text('채점 목록 1'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey(('submission', 'Saved exam', 'Other', 1))),
      );
      for (var i = 0; i < 100 && c.busy; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('작성 중인 작업을 바꿀까요?'), findsNothing);
      expect(
        tester.widget<TextField>(input('학생 이름')).controller!.text,
        'Other',
      );

      // Cancelling edit restores the default exam name with no user input.
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('답안 저장'));
      await tester.pumpAndSettle();

      // Typing a custom exam name alone triggers the text-only confirmation.
      await tester.enterText(input('문제 이름'), 'Custom exam');
      await tester.tap(find.text('채점 목록 1'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey(('submission', 'Saved exam', 'Other', 1))),
      );
      await tester.pumpAndSettle();
      expect(find.text('작성 중인 작업을 바꿀까요?'), findsOneWidget);
      expect(find.text('작성 중인 입력 내용이 사라집니다.'), findsOneWidget);
      expect(find.text('계속 작성'), findsOneWidget);
      expect(find.text('바꾸기'), findsOneWidget);
      await tester.tap(find.text('계속 작성'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('답안 저장'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input('문제 이름')).controller!.text,
        'Custom exam',
      );

      // Confirming replacement loads the saved submission.
      await tester.tap(find.text('채점 목록 1'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey(('submission', 'Saved exam', 'Other', 1))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('바꾸기'));
      for (var i = 0; i < 100 && c.busy; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input('문제 이름')).controller!.text,
        'Saved exam',
      );
      expect(
        tester.widget<TextField>(input('학생 이름')).controller!.text,
        'Other',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
