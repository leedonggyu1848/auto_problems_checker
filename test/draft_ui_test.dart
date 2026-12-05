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

import 'memory_draft_store.dart';

void main() {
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
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '2페이지'))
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
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1페이지'))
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
      expect(find.text('자동 자르기 실패'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
