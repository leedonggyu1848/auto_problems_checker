import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/app.dart';
import 'package:wordmark/ui/trend_screen.dart';
import 'package:wordmark/ui/widgets.dart';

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
    expect(c.scoreTrend('민 수').map((p) => (p.result.id, p.attempt)), [
      ('d1-a1', 1),
      ('d1-a2', 2),
      ('d2-a1', 1),
      ('d3-a1', 1),
    ]);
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
        attempt: 1,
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
          attempt: 1,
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
          attempt: 1,
        ),
      ], size);
      expect(triple.hitTest(triple.pointOf(0)), 0);
      expect(triple.hitTest(triple.pointOf(1)), 1);
      expect(triple.hitTest(triple.pointOf(2)), 2);
      expect(triple.yOf(100), TrendChartGeometry.top);
      expect(triple.yOf(0), TrendChartGeometry.top + triple.plotHeight);
    },
  );

  testWidgets('retake-only chart plots every retake and opens its result', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = makeController();
    c.submissions = [
      // Attempt 1 is ungraded.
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
      _submission(
        id: 'g3',
        exam: 'Day 1',
        student: '민수',
        attempt: 3,
        savedAt: DateTime(2026, 12, 3),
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
      _result(
        id: 'g3',
        exam: 'Day 1',
        student: '민수',
        date: DateTime(2026, 12, 3),
        correct: 9,
      ),
    ];

    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.text('성적 추이').last);
    await tester.pumpAndSettle();

    expect(find.text('학생을 선택하면 성적 추이를 볼 수 있습니다.'), findsOneWidget);
    expect(find.byType(TrendChart), findsNothing);

    await tester.tap(find.byTooltip('학생 선택'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('민수').last);
    await tester.pumpAndSettle();

    final chartFinder = find.byType(TrendChart);
    final chart = tester.widget<TrendChart>(chartFinder);
    expect(chart.points.map((p) => p.attempt), [2, 3]);
    expect(find.text('1회차 시험 목록'), findsNothing);
    expect(chartFinder, paintsExactlyCountTimes(#drawPath, 0));
    expect(chartFinder, paintsExactlyCountTimes(#drawCircle, 4));

    final rect = tester.getRect(chartFinder);
    final g = TrendChartGeometry(chart.points, rect.size);
    await tester.tapAt(rect.topLeft + g.pointOf(1));
    await tester.pumpAndSettle();

    expect(c.current?.id, 'g3');
    expect(find.text('민수 · 3회차'), findsOneWidget);
    expect(find.text('Day 1'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one first attempt stays unconnected and opens its result', (
    tester,
  ) async {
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
    expect(chart.points.map((p) => p.result.id), ['only-1', 'only-2']);
    expect(chartFinder, paintsExactlyCountTimes(#drawPath, 0));
    expect(find.text('1회'), findsOneWidget);

    final rect = tester.getRect(chartFinder);
    final g = TrendChartGeometry(chart.points, rect.size);
    await tester.tapAt(rect.topLeft + g.pointOf(0));
    await tester.pumpAndSettle();

    expect(c.current?.id, 'only-1');
    expect(find.text('지민 · 1회차'), findsOneWidget);
    expect(find.text('Day 1'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'line skips the intervening retake, dot opens result, and back keeps student',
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
        [
          ('d1', 'Day 1', 50.0),
          ('d1-retake', 'Day 1', 100.0),
          ('d2', 'Day 2', 80.0),
          ('d3', 'Day 3', 90.0),
        ],
      );
      expect(find.text('3회'), findsOneWidget);

      final rect = tester.getRect(chartFinder);
      final g = TrendChartGeometry(chart.points, rect.size);
      final retakeX = g.centerOf(1);
      // The straight first-attempt segment crosses the retake column at 65 points.
      expect(
        chartFinder,
        paints
          ..path(
            includes: [Offset(retakeX, g.yOf(64))],
            excludes: [Offset(retakeX, g.yOf(66))],
            style: PaintingStyle.fill,
          )
          ..path(style: PaintingStyle.stroke),
      );
      await tester.tapAt(rect.topLeft + g.pointOf(1));
      await tester.pumpAndSettle();

      expect(c.current?.id, 'd1-retake');
      expect(find.text('민수 · 2회차'), findsOneWidget);
      expect(find.text('Day 1'), findsWidgets);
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

  test('formatTrendScore formats integer and rounded scores in 점 units', () {
    expect(formatTrendScore(0), '0점');
    expect(formatTrendScore(85), '85점');
    expect(formatTrendScore(85.4), '85점');
    expect(formatTrendScore(85.5), '86점');
    expect(formatTrendScore(2 / 3 * 100), '67점');
    expect(formatTrendScore(100), '100점');
    expect(TrendChartGeometry.yTicks.map(formatTrendScore), [
      '0점',
      '25점',
      '50점',
      '75점',
      '100점',
    ]);
  });

  testWidgets(
    'displays scores in 점 units across summaries, list, chart, tooltip, and semantics',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      try {
        final c = makeController();
        c.submissions = [
          _submission(
            id: 'd1-a1',
            exam: 'Day 1',
            student: '민수',
            attempt: 1,
            savedAt: DateTime(DateTime.now().year, 12, 1),
          ),
          _submission(
            id: 'd1-a2',
            exam: 'Day 1',
            student: '민수',
            attempt: 2,
            savedAt: DateTime(DateTime.now().year, 12, 2),
          ),
          _submission(
            id: 'd2-a1',
            exam: 'Day 2',
            student: '민수',
            attempt: 1,
            savedAt: DateTime(DateTime.now().year, 12, 3),
          ),
        ];
        c.results = [
          _result(
            id: 'd1-a1',
            exam: 'Day 1',
            student: '민수',
            date: DateTime(DateTime.now().year, 12, 1),
            correct: 17,
            total: 20, // 85.0 -> 85점
          ),
          _result(
            id: 'd1-a2',
            exam: 'Day 1',
            student: '민수',
            date: DateTime(DateTime.now().year, 12, 2),
            correct: 19,
            total: 20, // 95.0 -> 95점 (retake)
          ),
          _result(
            id: 'd2-a1',
            exam: 'Day 2',
            student: '민수',
            date: DateTime(DateTime.now().year, 12, 3),
            correct: 2,
            total: 3, // 66.666... -> 67점
          ),
        ];
        c.trendStudent = '민수';

        await tester.pumpWidget(WordmarkApp(controller: c));
        await tester.tap(find.text('성적 추이').last);
        await tester.pumpAndSettle();

        Finder inCard(String label, String value) => find.descendant(
          of: find.ancestor(of: find.text(label), matching: find.byType(Panel)),
          matching: find.text(value),
        );
        Finder inItem(String id, String value) => find.descendant(
          of: find.byKey(ValueKey(('trend-item', id))),
          matching: find.text(value),
        );

        // Summary cards (average of 85 and 66.666... is 75.833... -> 76점).
        expect(inCard('평균 점수', '76점'), findsOneWidget);
        expect(inCard('최근 점수', '67점'), findsOneWidget);
        expect(inCard('최고 점수', '85점'), findsOneWidget);

        // First-attempt exam list.
        expect(inItem('d1-a1', '85점'), findsOneWidget);
        expect(inItem('d2-a1', '67점'), findsOneWidget);
        expect(find.textContaining('%'), findsNothing);

        // Chart paints 5 Y-axis ticks + 3 score labels + 3 date labels + 3 exam labels.
        final chartFinder = find.byType(TrendChart);
        final chart = tester.widget<TrendChart>(chartFinder);
        expect(chartFinder, paintsExactlyCountTimes(#drawParagraph, 14));

        // Tooltip shows selected attempt score in 점 units for first attempt and retake.
        final rect = tester.getRect(chartFinder);
        final g = TrendChartGeometry(chart.points, rect.size);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);

        await mouse.moveTo(rect.topLeft + g.pointOf(0));
        await tester.pump();
        expect(find.text('12월 1일 · 1회차 · 85점'), findsOneWidget);
        expect(find.textContaining('%'), findsNothing);

        await mouse.moveTo(rect.topLeft + g.pointOf(1));
        await tester.pump();
        expect(find.text('12월 2일 · 2회차 · 95점'), findsOneWidget);

        await mouse.moveTo(rect.topLeft + g.pointOf(2));
        await tester.pump();
        expect(find.text('12월 3일 · 1회차 · 67점'), findsOneWidget);

        // Screen reader semantics announce scores in 점 units.
        final labels = <String>[];
        void collect(SemanticsNode node) {
          if (node.label.isNotEmpty) labels.add(node.label);
          node.visitChildren((child) {
            collect(child);
            return true;
          });
        }

        collect(tester.getSemantics(chartFinder));
        expect(
          labels,
          containsAllInOrder([
            'Day 1, 12월 1일, 1회차, 85점, 결과 보기',
            'Day 1, 12월 2일, 2회차, 95점, 결과 보기',
            'Day 2, 12월 3일, 1회차, 67점, 결과 보기',
          ]),
        );
        expect(labels.where((label) => label.contains('%')), isEmpty);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'chart legend matches line and retake dot while tap hint stays in tooltip only',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = makeController();
      c.submissions = [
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
          id: 'd2-a1',
          exam: 'Day 2',
          student: '민수',
          attempt: 1,
          savedAt: DateTime(2026, 12, 3),
        ),
      ];
      c.results = [
        _result(
          id: 'd1-a1',
          exam: 'Day 1',
          student: '민수',
          date: DateTime(2026, 12, 1),
          correct: 6,
        ),
        _result(
          id: 'd1-a2',
          exam: 'Day 1',
          student: '민수',
          date: DateTime(2026, 12, 2),
          correct: 9,
        ),
        _result(
          id: 'd2-a1',
          exam: 'Day 2',
          student: '민수',
          date: DateTime(2026, 12, 3),
          correct: 8,
        ),
      ];

      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('성적 추이').last);
      await tester.pumpAndSettle();

      // Legend is hidden when no student is selected.
      expect(find.text('1회차'), findsNothing);
      expect(find.text('재응시'), findsNothing);

      await tester.tap(find.byTooltip('학생 선택'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('민수').last);
      await tester.pumpAndSettle();

      // Long explanation text and duplicate tap-to-open hint are gone.
      expect(find.textContaining('1회차는 선으로 연결'), findsNothing);
      expect(find.textContaining('점을 누르면'), findsNothing);
      expect(find.textContaining('눌러서 결과 보기'), findsNothing);

      // Legend uses the same Wrap/Row format as UsageScreen.
      final chartPanel = find.ancestor(
        of: find.byType(TrendChart),
        matching: find.byType(Panel),
      );
      final firstLabel = find.descendant(
        of: chartPanel,
        matching: find.text('1회차'),
      );
      final retakeLabel = find.descendant(
        of: chartPanel,
        matching: find.text('재응시'),
      );
      expect(firstLabel, findsOneWidget);
      expect(retakeLabel, findsOneWidget);
      expect(
        find.ancestor(of: firstLabel, matching: find.byType(Wrap)),
        findsOneWidget,
      );

      // Inspect legend markers: green rounded line for 1회차, blue dot for 재응시.
      final firstRow = find
          .ancestor(of: firstLabel, matching: find.byType(Row))
          .first;
      final firstMarkerFinder = find.descendant(
        of: firstRow,
        matching: find.byType(Container),
      );
      final firstMarker = tester.widget<Container>(firstMarkerFinder);
      final firstDeco = firstMarker.decoration! as BoxDecoration;
      final firstSize = tester.getSize(firstMarkerFinder);
      expect(firstDeco.color, green);
      expect(firstDeco.shape, BoxShape.rectangle);
      expect(firstSize.width, greaterThan(firstSize.height));
      expect(firstSize.height, 2.5);

      final retakeRow = find
          .ancestor(of: retakeLabel, matching: find.byType(Row))
          .first;
      final retakeMarkerFinder = find.descendant(
        of: retakeRow,
        matching: find.byType(Container),
      );
      final retakeMarker = tester.widget<Container>(retakeMarkerFinder);
      final retakeDeco = retakeMarker.decoration! as BoxDecoration;
      final retakeSize = tester.getSize(retakeMarkerFinder);
      expect(retakeDeco.color, retakeColor);
      expect(retakeDeco.shape, BoxShape.circle);
      expect(retakeSize, const Size(9, 9));

      // Legend colors and dimensions match the painted line and retake dot.
      final chartFinder = find.byType(TrendChart);
      final chart = tester.widget<TrendChart>(chartFinder);
      final rect = tester.getRect(chartFinder);
      final g = TrendChartGeometry(chart.points, rect.size);
      expect(
        chartFinder,
        paints
          ..path(style: PaintingStyle.fill)
          ..path(
            color: green,
            strokeWidth: firstSize.height,
            style: PaintingStyle.stroke,
          )
          ..circle(color: Colors.white)
          ..circle(color: green)
          ..circle(color: Colors.white)
          ..circle(
            x: g.pointOf(1).dx,
            y: g.pointOf(1).dy,
            radius: retakeSize.width / 2,
            color: retakeColor,
          ),
      );

      // Tap-to-view guidance still appears in the hover tooltip.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(rect.topLeft + g.pointOf(1));
      await tester.pump();
      expect(find.textContaining('눌러서 결과 보기'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [360.0, 1200.0]) {
    testWidgets(
      'a long latest exam name stays on one line at ${width.toInt()}dp',
      (tester) async {
        tester.view.physicalSize = Size(width, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        Future<double> cardHeight(String exam) async {
          final c = makeController();
          c.submissions = [
            _submission(
              id: 'a1',
              exam: exam,
              student: '민수',
              attempt: 1,
              savedAt: DateTime(2026, 12, 1),
            ),
          ];
          c.results = [
            _result(
              id: 'a1',
              exam: exam,
              student: '민수',
              date: DateTime(2026, 12, 1),
              correct: 8,
            ),
          ];
          c.trendStudent = '민수';
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: TrendScreen(controller: c, onResult: () {}),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          return tester
              .getSize(
                find.ancestor(
                  of: find.text('최근 점수'),
                  matching: find.byType(Panel),
                ),
              )
              .height;
        }

        final short = await cardHeight('Day 1');
        final longName = '아주 긴 시험 이름 ' * 12;
        final long = await cardHeight(longName);
        expect(long, short);
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: find.ancestor(
                    of: find.text('최근 점수'),
                    matching: find.byType(Panel),
                  ),
                  matching: find.text(longName),
                ),
              )
              .maxLines,
          1,
          reason: 'cut with an ellipsis instead of wrapping',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
