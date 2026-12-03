import 'dart:typed_data';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/app.dart';

import 'data_test.dart' show Adapter;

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
    await tester.tap(find.byTooltip('답안지 삭제'));
    await tester.pumpAndSettle();
    expect(find.text('Day 3 삭제'), findsOneWidget);
    expect(find.textContaining('연결된 문제(Day 3)'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(c.keys, isEmpty);
    expect(find.text('등록한 답안지 없음'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('a saved answer sheet opens in the form and its photos change', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('wordmark-edit');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1300, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = AppController(LocalStore(dir));
    final page = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 20, height: 30)),
    );
    late List<String> before;
    await tester.runAsync(() async {
      final s = await c.saveSubmission('Day 1', '민수', [page, page]);
      before = s.imagePaths;
    });
    c.gradingView = true;
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('민수 · 1회차'));
    for (var i = 0; i < 200 && find.text('변경 저장').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.text('사진 편집 · 민수 · 1회차'), findsOneWidget);
    expect(find.text('1 / 2페이지'), findsOneWidget);
    expect(find.text('자동 자르기'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).enabled,
      isFalse,
    );
    await tester.tap(find.byTooltip('이 페이지 삭제'));
    await tester.pump();
    await tester.tap(find.text('변경 저장'));
    for (
      var i = 0;
      i < 200 && (c.busy || c.submissions.single.imagePaths.length != 1);
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(c.error, isNull);
    expect(c.submissions.single.imagePaths, hasLength(1));
    expect(c.gradingView, isTrue);
    expect(find.text('민수 · 1회차'), findsOneWidget);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    expect(before.any((p) => File(p).existsSync()), isFalse);
    expect(tester.takeException(), isNull);
  });
  testWidgets('checked answers are the only ones sent for grading', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('wordmark-pick');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1300, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final adapter = Adapter();
    final c = AppController(
      LocalStore(dir),
      provider: VlmProvider(Dio()..httpClientAdapter = adapter),
    )..config = const ApiConfig(Vendor.openai, 'vision', 'secret');
    final page = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 20, height: 30)),
    );
    await tester.runAsync(() async {
      await c.addKey('Day 1', keyItems({1: 'apple'}));
      for (final n in ['가', '나', '다']) {
        await c.saveSubmission('Day 1', n, [page]);
      }
      await c.saveSubmission('Day 2', '라', [page]);
    });
    c.gradingView = true;
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    Checkbox box(String label) => tester.widget<Checkbox>(
      find.byWidgetPredicate((w) => w is Checkbox && w.semanticLabel == label),
    );
    Finder check(String label) => find.byWidgetPredicate(
      (w) => w is Checkbox && w.semanticLabel == label,
    );
    expect(box('라 선택').onChanged, isNotNull, reason: 'any row can be checked');
    expect(find.text('전체 채점 3'), findsOneWidget);

    await tester.tap(check('Day 1 전체 선택'));
    await tester.pump();
    expect(find.text('선택 채점 3'), findsOneWidget);
    await tester.tap(check('나 선택'));
    await tester.tap(check('라 선택'));
    await tester.pump();
    expect(find.text('선택 채점 2'), findsOneWidget, reason: '라 has no key');
    expect(find.text('선택 삭제 3'), findsOneWidget);
    expect(box('Day 1 전체 선택').value, isNull, reason: 'partly chosen');

    Future<void> waitIdle() async {
      for (var i = 0; i < 300 && c.busy; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        // Dio schedules timers, which only fire when fake time moves.
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('선택 채점 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('전송'));
    await tester.pump();
    await waitIdle();
    expect(c.error, isNull);
    expect({for (final r in c.results) r.student}, {'가', '다'});
    expect(find.text('선택 채점 0'), findsOneWidget, reason: '라 stays checked');
    expect(find.text('선택 삭제 1'), findsOneWidget);

    await tester.tap(find.text('선택 삭제 1'));
    await tester.pumpAndSettle();
    expect(find.text('답안 1건 삭제'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pump();
    await waitIdle();
    expect(c.submissions.map((s) => s.student), isNot(contains('라')));

    await tester.tap(check('가 선택'));
    await tester.tap(check('나 선택'));
    await tester.pump();
    expect(
      find.text('선택 삭제 2'),
      findsOneWidget,
      reason: 'graded 가 can also be deleted',
    );
    await tester.tap(find.text('선택 삭제 2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('채점 이력 1건도 함께 삭제합니다'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pump();
    await waitIdle();
    expect(c.submissions.map((s) => s.student).toSet(), {'다'});
    expect(c.results.map((r) => r.student).toSet(), {'다'});
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'graded records can be deleted from grading list, history screen, and result screen',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('wordmark-del-history');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(430, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(LocalStore(dir));
      final page = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 20, height: 30)),
      );
      await tester.runAsync(() async {
        for (final name in ['가', '나', '다', '라']) {
          final s = await c.saveSubmission('Day 1', name, [page]);
          await c.saveResult(
            GradeResult(
              id: s.id,
              exam: 'Day 1',
              student: name,
              imagePaths: s.imagePaths,
              date: DateTime(2026, 1, 1, 9, 0),
              items: const [
                GradeItem(
                  index: 1,
                  expected: 'apple',
                  read: 'apple',
                  automaticCorrect: true,
                ),
              ],
            ),
          );
        }
      });

      Future<void> waitIdle() async {
        for (var i = 0; i < 200 && c.busy; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      c.gradingView = true;
      await tester.pumpWidget(WordmarkApp(controller: c));

      // 1. Delete a graded item via popup menu in grading list.
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('더 보기').first);
      await tester.pumpAndSettle();
      expect(find.text('삭제'), findsOneWidget);
      await tester.tap(find.text('삭제'));
      await tester.pumpAndSettle();
      expect(find.textContaining('채점 이력과 사진 1장도 함께 삭제합니다'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pump();
      await waitIdle();
      expect(c.results.length, 3);
      expect(c.submissions.length, 3);

      // 2. Delete one item and then bulk-delete from history screen.
      await tester.tap(find.text('채점 이력').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('삭제').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pump();
      await waitIdle();
      expect(c.results.length, 2);
      expect(c.submissions.length, 2);

      final remaining = c.results.first;
      await tester.tap(
        find.byWidgetPredicate(
          (w) =>
              w is Checkbox &&
              w.semanticLabel == '${remaining.student} · ${remaining.exam} 선택',
        ),
      );
      await tester.pump();
      expect(find.text('선택 삭제 1'), findsOneWidget);
      await tester.tap(find.text('선택 삭제 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pump();
      await waitIdle();
      expect(c.results.length, 1);
      expect(c.submissions.length, 1);

      // 3. Open the last record and delete it from result screen.
      await tester.tap(find.text('결과 보기'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('이력 삭제'));
      await tester.tap(find.text('이력 삭제'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pump();
      await waitIdle();
      expect(c.results, isEmpty);
      expect(c.submissions, isEmpty);
      expect(c.current, isNull);
      expect(find.text('채점 결과 없음'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
