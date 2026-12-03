import 'dart:typed_data';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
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
      expect(find.text('확인 필요 1'), findsOneWidget);
      expect(find.text('판독 불확실'), findsOneWidget);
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
      await tester.tap(find.text('텍스트로 직접 입력'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), '1,apple\n2,book');
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '저장'))
            .onPressed,
        isNull,
      );
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.ensureVisible(find.widgetWithText(FilledButton, '저장'));
      await tester.tap(find.widgetWithText(FilledButton, '저장'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(c.keys.single.contexts.length, 2);
      expect(find.text('Day 01'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'grading list groups answers by exam with one key link per exam',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('wordmark-saved');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(430, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(MemoryStore(dir));
      c.config = const ApiConfig(Vendor.openai, 'vision', 'secret');
      await tester.runAsync(() async {
        await c.addKey('Day 1', keyItems({1: 'apple'}));
        await c.saveSubmission('Day 2', '민수', [
          Uint8List.fromList([1]),
        ]);
        final graded = await c.saveSubmission('Day 1', '지수', [
          Uint8List.fromList([1]),
        ]);
        c.results = [
          GradeResult(
            id: graded.id,
            exam: 'Day 1',
            student: '지수',
            imagePaths: graded.imagePaths,
            date: DateTime(2026),
            items: const [
              GradeItem(
                index: 1,
                expected: 'apple',
                read: 'apple',
                automaticCorrect: true,
              ),
            ],
          ),
        ];
        await c.saveSubmission('Day 1', '서연', [
          Uint8List.fromList([1]),
        ]);
      });
      c.gradingView = true;
      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      expect(find.text('Day 1'), findsWidgets);
      expect(find.text('Day 2'), findsOneWidget);
      expect(find.text('전체 3'), findsOneWidget);
      expect(find.text('미연결 1'), findsOneWidget);
      expect(find.text('전체 채점 1'), findsOneWidget);
      expect(find.text('서연 · 1회차'), findsOneWidget);
      expect(find.text('결과'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '채점'), findsOneWidget);
      await tester.tap(find.text('Day 2'));
      await tester.pumpAndSettle();
      expect(find.text('민수 · 1회차'), findsNothing);
      expect(find.text('1명'), findsOneWidget);
      expect(find.text('서연 · 1회차'), findsOneWidget);
      await tester.tap(find.text('Day 2'));
      await tester.pumpAndSettle();
      expect(find.text('민수 · 1회차'), findsOneWidget);
      expect(find.text('1명'), findsNothing);
      await tester.tap(find.text('미연결 1'));
      await tester.pumpAndSettle();
      expect(find.text('민수 · 1회차'), findsOneWidget);
      expect(find.text('서연 · 1회차'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'exam name starts with the most recent one and offers earlier names',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('wordmark-exams');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(1300, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(MemoryStore(dir));
      await tester.runAsync(() async {
        for (final exam in ['Day 1', 'Day 2', 'Day 1', '', 'Day 3']) {
          await c.saveSubmission(exam, '민수', [
            Uint8List.fromList([1]),
          ]);
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
      });
      c.results = [
        GradeResult(
          id: 'old',
          exam: 'Midterm',
          student: '민수',
          imagePaths: const [],
          date: DateTime(2020),
          items: const [],
        ),
      ];
      expect(c.examNames, ['Day 3', 'Day 1', 'Day 2', 'Midterm']);
      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      final field = find.widgetWithText(TextField, '문제 이름');
      expect(tester.widget<TextField>(field).controller!.text, 'Day 3');
      await tester.tap(find.byTooltip('문제 이름 선택'));
      await tester.pumpAndSettle();
      expect(find.text('Midterm'), findsOneWidget);
      await tester.tap(find.text('Day 2').last);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'Day 2');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('answer key name picks an existing exam or creates a new one', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('wordmark-keyname');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1300, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = AppController(MemoryStore(dir));
    await tester.runAsync(
      () => c.saveSubmission('Day 3', '민수', [
        Uint8List.fromList([1]),
      ]),
    );
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.byTooltip('문제 이름 선택'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Day 3').last);
    await tester.pumpAndSettle();
    expect(find.text('새 문제'), findsNothing);
    await tester.tap(find.text('텍스트로 직접 입력'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), '1,apple');
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.ensureVisible(find.widgetWithText(FilledButton, '저장'));
    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(c.keyForExam('Day 3')!.contexts, {1: 'apple'});
    expect(find.text('1문항 · 연결: Day 3'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'Day 4');
    await tester.pump();
    expect(find.text('새 문제'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
