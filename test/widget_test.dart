import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/app.dart';

class MemoryStore extends LocalStore {
  MemoryStore(super.root);
  @override
  Future<void> save(Map<String, dynamic> state) async {}
}

void main() {
  testWidgets(
    'mobile result shows wrong numbers, uncertain counts wrong and correction can undo',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('wordmark-widget');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(430, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(MemoryStore(dir));
      c.current = GradeResult(
        id: 'r',
        exam: 'Exam',
        student: 'Student',
        imagePaths: const ['missing.jpg'],
        date: DateTime(2026),
        items: [
          const GradeItem(
            index: 1,
            expected: 'apple',
            read: 'apple',
            automaticCorrect: true,
          ),
          const GradeItem(
            index: 7,
            expected: 'book',
            read: '?',
            automaticCorrect: false,
            uncertainty: '판독 불확실',
          ),
        ],
      );
      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('채점 결과'));
      await tester.pumpAndSettle();
      expect(find.text('7번'), findsOneWidget);
      expect(find.text('1번'), findsNothing);
      expect(find.text('틀린 문항 1개'), findsOneWidget);
      expect(find.text('50'), findsOneWidget);
      await tester.tap(find.text('7번'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('선택 문항을 정답으로'));
      await tester.tap(find.text('선택 문항을 정답으로'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.text('모든 문항이 정답입니다.'), findsOneWidget);
      expect(c.current!.score, 100);
      await tester.ensureVisible(find.text('수정 취소'));
      await tester.tap(find.text('수정 취소'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(c.current!.score, 50);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'desktop shell supports manual key registration with explicit confirmation',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('wordmark-key');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(1300, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(MemoryStore(dir));
      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.enterText(find.byType(TextField).at(0), 'Day 01');
      await tester.enterText(find.byType(TextField).at(1), '1,apple\n2,book');
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, '확인한 정답지 저장'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.tap(find.text('확인한 정답지 저장'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(c.keys.single.answers.length, 2);
      expect(find.text('Day 01'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
