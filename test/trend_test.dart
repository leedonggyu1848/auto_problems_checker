import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/app.dart';
import 'package:wordmark/ui/trend_screen.dart';

import 'memory_draft_store.dart';

GradeResult _result({
  required String id,
  required String exam,
  required String student,
  required DateTime date,
  required int correct,
  int total = 10,
}) => GradeResult(
  id: id,
  exam: exam,
  student: student,
  imagePaths: const [],
  date: date,
  items: [
    for (var i = 1; i <= total; i++)
      GradeItem(
        index: i,
        expected: 'w$i',
        read: i <= correct ? 'w$i' : 'x',
        automaticCorrect: i <= correct,
      ),
  ],
);

Submission _submission({
  required String id,
  required String exam,
  required String student,
  required int attempt,
  required DateTime savedAt,
}) => Submission(
  id: id,
  exam: exam,
  student: student,
  attempt: attempt,
  imagePaths: const [],
  savedAt: savedAt,
);

void main() {
  AppController makeController() {
    final dir = Directory.systemTemp.createTempSync('trend');
    addTearDown(() => dir.deleteSync(recursive: true));
    return AppController(LocalStore(dir), draftStore: MemoryDraftStore());
  }

  test('firstAttemptTrend keeps attempt 1 only, excludes missing submissions, deduplicates exams, and sorts by savedAt', () {
    final c = makeController();
    final orphan = _result(
      id: 'orphan',
      exam: 'Day 0',
      student: '민수',
      date: DateTime(2026, 11, 30),
      correct: 6,
    );
    c.submissions = [
      _submission(
        id: 'd2-a1',
        exam: 'Day 2',
        student: '민수',
        attempt: 1,
        savedAt: DateTime(2026, 12, 3),
      ),
      _submission(
        id: 'd1-a1',
        exam: 'Day 1',
        student: '민수',
        attempt: 1,
        savedAt: DateTime(2026, 12, 1),
      ),
      _submission(
        id: 'd1-a2',
        exam: 'Day 1',
        student: '민수',
        attempt: 2,
        savedAt: DateTime(2026, 12, 2),
      ),
      _submission(
        id: 'd3-a1',
        exam: 'Day 3',
        student: '민수',
        attempt: 1,
        savedAt: DateTime(2026, 12, 5),
      ),
      _submission(
        id: 'd3-a1-dup',
        exam: 'Day 3',
        student: '민수',
        attempt: 1,
        savedAt: DateTime(2026, 12, 6),
      ),
      _submission(
        id: 'other-student',
        exam: 'Day 1',
        student: '이민수',
        attempt: 1,
        savedAt: DateTime(2026, 12, 1),
      ),
    ];
    c.results = [
      _result(
        id: 'd2-a1',
        exam: 'Day 2',
        student: '민수',
        date: DateTime(2026, 12, 4),
        correct: 8,
      ),
      // Graded much later than Day 2, but saved earlier -> must come first.
      _result(
        id: 'd1-a1',
        exam: 'Day 1',
        student: '민수',
        date: DateTime(2026, 12, 10),
        correct: 5,
      ),
      _result(
        id: 'd1-a2',
        exam: 'Day 1',
        student: '민수',
        date: DateTime(2026, 12, 2),
        correct: 10,
      ),
      _result(
        id: 'd3-a1',
        exam: 'Day 3',
        student: '민수',
        date: DateTime(2026, 12, 5),
        correct: 9,
      ),
      _result(
        id: 'd3-a1-dup',
        exam: 'Day 3',
        student: '민수',
        date: DateTime(2026, 12, 6),
        correct: 4,
      ),
      _result(
        id: 'other-student',
        exam: 'Day 1',
        student: '이민수',
        date: DateTime(2026, 12, 1),
        correct: 10,
      ),
      orphan,
    ];

    expect(
      c.resultDate(orphan),
      DateTime(2026, 11, 30),
      reason:
          'resultDate falls back to GradeResult.date when submission is gone',
    );
    final points = c.firstAttemptTrend('민수');
    expect(points.map((p) => p.result.id), ['d1-a1', 'd2-a1', 'd3-a1']);
    expect(points.map((p) => p.date), [
      DateTime(2026, 12, 1),
      DateTime(2026, 12, 3),
      DateTime(2026, 12, 5),
    ]);
    expect(points.map((p) => p.result.score), [50, 80, 90]);
    // Whitespace-insensitive match without mixing another student.
    expect(c.firstAttemptTrend('민 수').map((p) => p.result.id), [
      'd1-a1',
      'd2-a1',
      'd3-a1',
    ]);
    expect(c.firstAttemptTrend(''), isEmpty);
  });

  test(
    'TrendChartGeometry handles empty, single, and multi-point hit tests',
    () {
      const size = Size(400, 280);
      final empty = TrendChartGeometry(const [], size);
      expect(empty.slot, 0);
      expect(empty.hitTest(const Offset(200, 140)), isNull);

      final singlePoint = (
        result: _result(
          id: 'only',
          exam: 'Day 1',
          student: '민수',
          date: DateTime(2026, 12, 1),
          correct: 7,
        ),
        date: DateTime(2026, 12, 1),
      );
      final single = TrendChartGeometry([singlePoint], size);
      expect(single.hitTest(single.pointOf(0)), 0);
      expect(single.hitTest(const Offset(50, 140)), isNull);

      final triple = TrendChartGeometry([
        singlePoint,
        (
          result: _result(
            id: 'second',
            exam: 'Day 2',
            student: '민수',
            date: DateTime(2026, 12, 2),
            correct: 10,
          ),
          date: DateTime(2026, 12, 2),
        ),
        (
          result: _result(
            id: 'third',
            exam: 'Day 3',
            student: '민수',
            date: DateTime(2026, 12, 3),
            correct: 0,
          ),
          date: DateTime(2026, 12, 3),
        ),
      ], size);
      expect(triple.hitTest(triple.pointOf(0)), 0);
      expect(triple.hitTest(triple.pointOf(1)), 1);
      expect(triple.hitTest(triple.pointOf(2)), 2);
      expect(triple.yOf(100), TrendChartGeometry.top);
      expect(triple.yOf(0), TrendChartGeometry.top + triple.plotHeight);
    },
  );

  testWidgets(
    'empty state shows prompts for no selection and 0 attempt-1 results',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = makeController();
      c.submissions = [
        // Attempt 1 is ungraded; only attempt 2 is graded.
        _submission(
          id: 'u1',
          exam: 'Day 1',
          student: '민수',
          attempt: 1,
          savedAt: DateTime(2026, 12, 1),
        ),
        _submission(
          id: 'g2',
          exam: 'Day 1',
          student: '민수',
          attempt: 2,
          savedAt: DateTime(2026, 12, 2),
        ),
      ];
      c.results = [
        _result(
          id: 'g2',
          exam: 'Day 1',
          student: '민수',
          date: DateTime(2026, 12, 2),
          correct: 9,
        ),
      ];

      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('성적 추이').last);
      await tester.pumpAndSettle();

      expect(find.text('학생을 선택하면 1회차 성적 추이를 볼 수 있습니다.'), findsOneWidget);
      expect(find.byType(TrendChart), findsNothing);

      await tester.tap(find.byTooltip('학생 선택'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('민수').last);
      await tester.pumpAndSettle();

      expect(find.text('1회차 채점 결과가 없습니다.'), findsOneWidget);
      expect(find.byType(TrendChart), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'single-point state renders cleanly and tapping opens the result',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = makeController();
      c.submissions = [
        _submission(
          id: 'only-1',
          exam: 'Day 1',
          student: '지민',
          attempt: 1,
          savedAt: DateTime(2026, 12, 4),
        ),
        _submission(
          id: 'only-2',
          exam: 'Day 1',
          student: '지민',
          attempt: 2,
          savedAt: DateTime(2026, 12, 5),
        ),
      ];
      c.results = [
        _result(
          id: 'only-1',
          exam: 'Day 1',
          student: '지민',
          date: DateTime(2026, 12, 4),
          correct: 7,
        ),
        _result(
          id: 'only-2',
          exam: 'Day 1',
          student: '지민',
          date: DateTime(2026, 12, 5),
          correct: 10,
        ),
        // Missing submission must not crash or appear.
        _result(
          id: 'missing-sub',
          exam: 'Day 0',
          student: '지민',
          date: DateTime(2026, 12, 1),
          correct: 5,
        ),
      ];

      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('성적 추이').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '지민');
      await tester.pumpAndSettle();

      final chartFinder = find.byType(TrendChart);
      expect(chartFinder, findsOneWidget);
      final chart = tester.widget<TrendChart>(chartFinder);
      expect(chart.points.map((p) => p.result.id), ['only-1']);
      expect(find.text('1회'), findsOneWidget);

      final rect = tester.getRect(chartFinder);
      final g = TrendChartGeometry(chart.points, rect.size);
      await tester.tapAt(rect.topLeft + g.pointOf(0));
      await tester.pumpAndSettle();

      expect(c.current?.id, 'only-1');
      expect(find.text('Day 1 · 지민 · 1회차'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'chart plots attempt 1 in date order, tap opens result, and back keeps student',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = makeController();
      c.submissions = [
        _submission(
          id: 'd2',
          exam: 'Day 2',
          student: '민수',
          attempt: 1,
          savedAt: DateTime(2026, 12, 3),
        ),
        _submission(
          id: 'd1',
          exam: 'Day 1',
          student: '민수',
          attempt: 1,
          savedAt: DateTime(2026, 12, 1),
        ),
        _submission(
          id: 'd1-retake',
          exam: 'Day 1',
          student: '민수',
          attempt: 2,
          savedAt: DateTime(2026, 12, 2),
        ),
        _submission(
          id: 'd3',
          exam: 'Day 3',
          student: '민수',
          attempt: 1,
          savedAt: DateTime(2026, 12, 5),
        ),
        _submission(
          id: 'other',
          exam: 'Day 1',
          student: '서연',
          attempt: 1,
          savedAt: DateTime(2026, 12, 1),
        ),
      ];
      c.results = [
        _result(
          id: 'd2',
          exam: 'Day 2',
          student: '민수',
          date: DateTime(2026, 12, 4),
          correct: 8,
        ),
        _result(
          id: 'd1',
          exam: 'Day 1',
          student: '민수',
          date: DateTime(2026, 12, 9),
          correct: 5,
        ),
        _result(
          id: 'd1-retake',
          exam: 'Day 1',
          student: '민수',
          date: DateTime(2026, 12, 2),
          correct: 10,
        ),
        _result(
          id: 'd3',
          exam: 'Day 3',
          student: '민수',
          date: DateTime(2026, 12, 5),
          correct: 9,
        ),
        _result(
          id: 'other',
          exam: 'Day 1',
          student: '서연',
          date: DateTime(2026, 12, 1),
          correct: 10,
        ),
      ];

      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('성적 추이').last);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '민');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '민수'));
      await tester.pumpAndSettle();

      final chartFinder = find.byType(TrendChart);
      expect(chartFinder, findsOneWidget);
      final chart = tester.widget<TrendChart>(chartFinder);
      expect(
        chart.points.map((p) => (p.result.id, p.result.exam, p.result.score)),
        [('d1', 'Day 1', 50.0), ('d2', 'Day 2', 80.0), ('d3', 'Day 3', 90.0)],
      );
      expect(find.text('3회'), findsOneWidget);

      // Tap the second point (Day 2) directly on the chart.
      final rect = tester.getRect(chartFinder);
      final g = TrendChartGeometry(chart.points, rect.size);
      await tester.tapAt(rect.topLeft + g.pointOf(1));
      await tester.pumpAndSettle();

      expect(c.current?.id, 'd2');
      expect(find.text('Day 2 · 민수 · 1회차'), findsOneWidget);
      expect(
        tester
            .widget<NavigationRail>(find.byType(NavigationRail))
            .selectedIndex,
        2,
        reason: 'the trend tab stays highlighted while viewing its result',
      );

      // Back returns to the trend screen with the same student selected.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(TrendChart), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '민수',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('narrow mobile screen renders long exam names without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = makeController();
    for (var i = 1; i <= 5; i++) {
      final exam = '2026년 1학기 아주 긴 영어 단어 시험 $i회';
      final day = DateTime(2026, 12, i);
      c.submissions.add(
        _submission(
          id: 'e$i',
          exam: exam,
          student: '하늘',
          attempt: 1,
          savedAt: day,
        ),
      );
      c.results.add(
        _result(
          id: 'e$i',
          exam: exam,
          student: '하늘',
          date: day,
          correct: i * 2,
        ),
      );
    }
    c.trendStudent = '하늘';

    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.text('성적 추이').last);
    await tester.pumpAndSettle();

    expect(find.byType(TrendChart), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
