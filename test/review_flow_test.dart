import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/grading_status.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/grading_list.dart';
import 'package:wordmark/ui/result_screen.dart';
import 'package:wordmark/ui/widgets.dart';

import 'memory_draft_store.dart';

GradeResult result(
  String id,
  String student, {
  String exam = 'Exam',
  bool checked = false,
}) => GradeResult(
  id: id,
  exam: exam,
  student: student,
  imagePaths: const [],
  date: DateTime(2026, 12, 4),
  checked: checked,
  items: const [
    GradeItem(
      index: 1,
      expected: 'apple',
      read: 'apple',
      automaticCorrect: true,
    ),
    GradeItem(
      index: 2,
      expected: 'pear',
      read: 'paer',
      automaticCorrect: false,
    ),
  ],
);

Submission submission(
  String id,
  String student,
  int attempt, {
  String exam = 'Exam',
}) => Submission(
  id: id,
  exam: exam,
  student: student,
  attempt: attempt,
  imagePaths: const [],
  savedAt: DateTime(2026, 12, 4),
);

void main() {
  testWidgets(
    'review questions come first and originals preserve their position',
    (tester) async {
      tester.view.physicalSize = const Size(390, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(
        LocalStore(Directory.systemTemp),
        draftStore: MemoryDraftStore(),
      );
      final photo = File('assets/icon/app_icon.png').absolute.path;
      c.current = GradeResult(
        id: 'review',
        exam: 'Exam',
        student: 'Student',
        imagePaths: [photo, photo],
        date: DateTime(2026),
        items: [
          const GradeItem(
            index: 1,
            expected: 'pear',
            read: 'paer',
            automaticCorrect: false,
          ),
          GradeItem(
            index: 2,
            expected: 'apple',
            read: List.filled(80, 'Long student answer.').join('\n'),
            automaticCorrect: false,
            uncertainty: '판독 불확실',
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ResultScreen(controller: c, onNext: () {}),
          ),
        ),
      );

      final reviewQuestion = find.text('2번');
      expect(
        tester.getTopLeft(reviewQuestion).dy,
        lessThan(tester.getTopLeft(find.text('1번')).dy),
      );
      await Scrollable.ensureVisible(
        tester.element(reviewQuestion),
        alignment: .3,
      );
      await tester.pumpAndSettle();
      final questionPosition = tester.getTopLeft(reviewQuestion);
      final scroll = Scrollable.of(tester.element(reviewQuestion)).position;
      final scrollPosition = scroll.pixels;
      expect(scrollPosition, greaterThan(0));
      // The item's explanation is below its long answer. The compact score
      // summary may still be visible above the question.
      expect(
        find
            .descendant(
              of: find.ancestor(
                of: reviewQuestion,
                matching: find.byType(InkWell),
              ),
              matching: find.text('판독 불확실'),
            )
            .hitTestable(),
        findsNothing,
      );
      final card = find.ancestor(
        of: reviewQuestion,
        matching: find.byType(InkWell),
      );
      final original = find.descendant(
        of: card,
        matching: find.byTooltip('원본 보기 (2장)'),
      );
      expect(original.hitTestable(), findsOneWidget);
      await tester.tap(original);
      await tester.pumpAndSettle();
      expect(find.byType(OriginalViewer), findsOneWidget);
      await tester.tap(find.byTooltip('다음 페이지'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      await tester.tap(find.byTooltip('닫기'));
      await tester.pumpAndSettle();
      expect(find.byType(OriginalViewer), findsNothing);
      expect(scroll.pixels, scrollPosition);
      expect(tester.getTopLeft(reviewQuestion), questionPosition);
      expect(original.hitTestable(), findsOneWidget);
      expect(find.text('1개 선택됨'), findsNothing);
    },
  );

  test('results start unchecked and old saves read as unchecked', () {
    final r = result('1', 'Kim');
    expect(r.checked, isFalse);
    expect(r.toJson().containsKey('checked'), isFalse);
    final json = r.copyWith(checked: true).toJson();
    expect(GradeResult.fromJson(json).checked, isTrue);
    // Corrections keep the checked state.
    expect(GradeResult.fromJson(json).copyWith(items: r.items).checked, isTrue);
  });

  test('checked state survives a restart', () async {
    final dir = Directory.systemTemp.createTempSync('review-flow');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    await c.saveResult(result('1', 'Kim'));
    await c.setChecked('1', true);
    expect(c.current!.checked, isTrue);

    final again = AppController(
      LocalStore(dir),
      draftStore: MemoryDraftStore(),
    );
    await again.initialize();
    expect(again.results.single.checked, isTrue);
    expect(again.uncheckedResults, isEmpty);
  });

  test('groupSubmissions preserves first-seen exam and student order and sorts attempts ascending without mutating input', () {
    final input = [
      submission('e2-lee-2', '이서연', 2, exam: '2과'),
      submission('e1-kim-3', '김민수', 3, exam: '1과'),
      submission('e2-kim-1', '김민수', 1, exam: '2과'),
      submission('e2-lee-1', '이서연', 1, exam: '2과'),
      submission('e1-lee-1', '이서연', 1, exam: '1과'),
      submission('e1-kim-1', '김민수', 1, exam: '1과'),
      submission('e1-kim-2', '김민수', 2, exam: '1과'),
    ];
    final originalIds = [for (final s in input) s.id];

    final grouped = groupSubmissions(input);

    expect([for (final s in input) s.id], originalIds);
    expect(grouped.keys.toList(), ['2과', '1과']);
    expect(grouped['2과']!.keys.toList(), ['이서연', '김민수']);
    expect(
      [for (final s in grouped['2과']!['이서연']!) s.id],
      ['e2-lee-1', 'e2-lee-2'],
    );
    expect([for (final s in grouped['2과']!['김민수']!) s.id], ['e2-kim-1']);
    expect(grouped['1과']!.keys.toList(), ['김민수', '이서연']);
    expect(
      [for (final s in grouped['1과']!['김민수']!) s.id],
      ['e1-kim-1', 'e1-kim-2', 'e1-kim-3'],
    );
    expect([for (final s in grouped['1과']!['이서연']!) s.id], ['e1-lee-1']);
    expect(groupSubmissions(const []), isEmpty);
  });

  testWidgets(
    'grading list and unchecked results share exam, student, and attempt ordering across retakes and checked results',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final dir = Directory.systemTemp.createTempSync('shared-order');
      addTearDown(() => dir.deleteSync(recursive: true));
      final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());

      final allSubmissions = [
        submission('e3-park-1', '박지훈', 1, exam: '3과'),
        submission('e2-lee-1', '이서연', 1, exam: '2과'),
        submission('e2-kim-3', '김민수', 3, exam: '2과'),
        submission('e1-choi-2', '최유진', 2, exam: '1과'),
        submission('e2-lee-2', '이서연', 2, exam: '2과'),
        submission('e2-kim-1', '김민수', 1, exam: '2과'),
        submission('e2-kim-2', '김민수', 2, exam: '2과'),
        submission('e1-kim-1', '김민수', 1, exam: '1과'),
        submission('e1-lee-1', '이서연', 1, exam: '1과'),
        submission('e1-choi-1', '최유진', 1, exam: '1과'),
        submission('e3-han-2', '한지민', 2, exam: '3과'),
        submission('e3-han-1', '한지민', 1, exam: '3과'),
      ];
      c.submissions = [
        for (final s in allSubmissions)
          s.copyWith(savedAt: DateTime(2026, 12, int.parse(s.exam[0]))),
      ];
      await tester.runAsync(() async {
        for (final r in [
          result('e3-park-1', '박지훈', exam: '3과', checked: true),
          result('e2-lee-1', '이서연', exam: '2과', checked: true),
          result('e2-kim-3', '김민수', exam: '2과'),
          result('e1-choi-2', '최유진', exam: '1과'),
          result('e2-lee-2', '이서연', exam: '2과'),
          result('e2-kim-1', '김민수', exam: '2과'),
          result('e2-kim-2', '김민수', exam: '2과', checked: true),
          result('e1-lee-1', '이서연', exam: '1과'),
          result('e1-choi-1', '최유진', exam: '1과'),
          result('e3-han-2', '한지민', exam: '3과'),
          result('e3-han-1', '한지민', exam: '3과'),
        ]) {
          await c.saveResult(r, select: false);
        }
      });

      final idByKey = {
        for (final s in allSubmissions)
          ('submission', s.exam, s.student, s.attempt): s.id,
      };

      List<String> renderedSubmissionOrder() {
        final entries = <({String id, double dy})>[];
        final rowFinder = find.byWidgetPredicate(
          (w) => w.key is ValueKey<(String, String, String, int)>,
        );
        for (final element in rowFinder.evaluate()) {
          final key =
              element.widget.key! as ValueKey<(String, String, String, int)>;
          entries.add((
            id: idByKey[key.value]!,
            dy: tester.getTopLeft(find.byKey(key)).dy,
          ));
        }
        final inTreeOrder = [for (final e in entries) e.id];
        final inVerticalOrder = [
          for (final e in [...entries]..sort((a, b) => a.dy.compareTo(b.dy)))
            e.id,
        ];
        expect(inVerticalOrder, inTreeOrder);
        return inVerticalOrder;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (context, _) => GradingList(
                  controller: c,
                  onResult: () {},
                  onSettings: () {},
                  onEdit: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      // Each student shows one row (latest attempt) ordered by urgency per exam;
      // checked-only student 박지훈 in 3과 is folded under 확인 완료 1명.
      expect(renderedSubmissionOrder(), ['e3-han-2']);
      expect(find.text('확인 완료 1명'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey(('exam', '2과'))));
      await tester.pump();
      expect(renderedSubmissionOrder(), ['e2-lee-2', 'e2-kim-3']);
      await tester.tap(find.byKey(const ValueKey(('exam', '1과'))));
      await tester.pump();
      expect(renderedSubmissionOrder(), ['e1-kim-1', 'e1-choi-2', 'e1-lee-1']);
      // uncheckedResults follows the same exam and urgency-sorted student order.
      const expectedUncheckedOrder = [
        'e3-han-1',
        'e3-han-2',
        'e2-lee-2',
        'e2-kim-1',
        'e2-kim-3',
        'e1-choi-1',
        'e1-choi-2',
        'e1-lee-1',
      ];
      expect([
        for (final r in c.uncheckedResults) r.id,
      ], expectedUncheckedOrder);

      await tester.tap(
        find.widgetWithText(
          ChoiceChip,
          '${GradingListFilter.unchecked.label} 8',
        ),
      );
      await tester.pump();
      expect(renderedSubmissionOrder(), [
        'e3-han-2',
        'e2-lee-2',
        'e2-kim-3',
        'e1-choi-2',
        'e1-lee-1',
      ]);

      // ResultScreen's unchecked queue and next-button progression follow the same shared ordering at every step.
      c.current = c.results.firstWhere(
        (r) => r.id == expectedUncheckedOrder.first,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (context, _) =>
                  ResultScreen(controller: c, onNext: () {}),
            ),
          ),
        ),
      );

      List<String> renderedNextIds() => [
        for (final element in find.byType(ListTile).evaluate())
          if (element.widget.key case ValueKey<(String, String)>(
            value: ('next', final id),
          ))
            id,
      ];

      expect(renderedNextIds(), expectedUncheckedOrder.sublist(1));

      final visited = <String>[c.current!.id];
      while (c.uncheckedResults.length > 1) {
        final queue = [for (final r in c.uncheckedResults) r.id];
        final at = queue.indexOf(c.current!.id);
        final remainingInOrder = [...queue.skip(at + 1), ...queue.take(at)];
        expect(renderedNextIds(), remainingInOrder);

        final nextId = remainingInOrder.first;
        final nextStudent = c.results.firstWhere((r) => r.id == nextId).student;
        await tester.runAsync(() async {
          await tester.tap(
            find.widgetWithText(FilledButton, '확인 · 다음 $nextStudent'),
          );
          for (var i = 0; i < 100 && (c.current?.id != nextId || c.busy); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pump();
        visited.add(c.current!.id);
      }
      expect(visited, expectedUncheckedOrder);
      expect(find.widgetWithText(FilledButton, '확인 완료'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'uncheckedResults orders students by urgency matching the grading list',
    () async {
      final dir = Directory.systemTemp.createTempSync('urgency-unchecked');
      addTearDown(() => dir.deleteSync(recursive: true));
      final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
      await c.addKey('Day 1', keyItems({1: 'apple'}));

      // Saved order: 박지훈 (only unchecked), 김민준 (earlier notRequested + later unchecked),
      // 이서연 (earlier failed + later unchecked).
      c.submissions = [
        submission('park-1', '박지훈', 1, exam: 'Day 1'),
        submission('kim-1', '김민준', 1, exam: 'Day 1'),
        submission('kim-2', '김민준', 2, exam: 'Day 1'),
        submission(
          'lee-1',
          '이서연',
          1,
          exam: 'Day 1',
        ).copyWith(error: () => '전송 실패'),
        submission('lee-2', '이서연', 2, exam: 'Day 1'),
      ];
      for (final r in [
        result('park-1', '박지훈', exam: 'Day 1'),
        result('kim-2', '김민준', exam: 'Day 1'),
        result('lee-2', '이서연', exam: 'Day 1'),
      ]) {
        await c.saveResult(r, select: false);
      }

      // Urgency order: 이서연 (failed) -> 김민준 (notRequested) -> 박지훈 (unchecked).
      expect(
        [for (final r in c.uncheckedResults) r.id],
        ['lee-2', 'kim-2', 'park-1'],
      );
    },
  );

  testWidgets(
    'filtered unchecked list and ResultScreen next queue keep identical relative student order',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dir = Directory.systemTemp.createTempSync('filtered-urgency-order');
      addTearDown(() => dir.deleteSync(recursive: true));
      final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
      await tester.runAsync(() => c.addKey('Day 29', keyItems({1: 'apple'})));

      // Input order: 황시우 -> 김민준 (attempt 1 unchecked, attempt 2 notRequested) -> 정하준.
      final dec7 = DateTime(2026, 12, 7);
      final dec5 = DateTime(2026, 12, 5);
      c.submissions = [
        Submission(
          id: 'hwang-1',
          exam: 'Day 29',
          student: '황시우',
          attempt: 1,
          imagePaths: const [],
          savedAt: dec7,
        ),
        Submission(
          id: 'kim-1',
          exam: 'Day 29',
          student: '김민준',
          attempt: 1,
          imagePaths: const [],
          savedAt: dec7,
        ),
        Submission(
          id: 'kim-2',
          exam: 'Day 29',
          student: '김민준',
          attempt: 2,
          imagePaths: const [],
          savedAt: dec5,
        ),
        Submission(
          id: 'jung-1',
          exam: 'Day 29',
          student: '정하준',
          attempt: 1,
          imagePaths: const [],
          savedAt: dec7,
        ),
      ];
      await tester.runAsync(() async {
        for (final r in [
          result('hwang-1', '황시우', exam: 'Day 29'),
          result('kim-1', '김민준', exam: 'Day 29'),
          result('jung-1', '정하준', exam: 'Day 29'),
        ]) {
          await c.saveResult(r, select: false);
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (context, _) => GradingList(
                  controller: c,
                  onResult: () {},
                  onSettings: () {},
                  onEdit: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      List<String> renderedStudents() {
        final rows = <({String student, double dy})>[];
        final finder = find.byWidgetPredicate(
          (w) => w.key is ValueKey<(String, String, String, int)>,
        );
        for (final el in finder.evaluate()) {
          final key = el.widget.key! as ValueKey<(String, String, String, int)>;
          rows.add((
            student: key.value.$3,
            dy: tester.getTopLeft(find.byKey(key)).dy,
          ));
        }
        rows.sort((a, b) => a.dy.compareTo(b.dy));
        return [for (final r in rows) r.student];
      }

      // Unfiltered list, 확인 전 filter, and date filter (which hides kim-2 on dec5)
      // all preserve the same canonical student order: 김민준 -> 황시우 -> 정하준.
      expect(renderedStudents(), ['김민준', '황시우', '정하준']);

      await tester.tap(find.widgetWithText(ChoiceChip, '확인 전 3'));
      await tester.pump();
      expect(renderedStudents(), ['김민준', '황시우', '정하준']);

      c.gradingListDate = dec7;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (context, _) => GradingList(
                  controller: c,
                  onResult: () {},
                  onSettings: () {},
                  onEdit: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(renderedStudents(), ['김민준', '황시우', '정하준']);

      // Opening 정하준's result presents next results in the exact same wrap-around order: 김민준 -> 황시우.
      expect(
        [for (final r in c.uncheckedResults) r.student],
        ['김민준', '황시우', '정하준'],
      );
      c.current = c.results.firstWhere((r) => r.id == 'jung-1');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (context, _) =>
                  ResultScreen(controller: c, onNext: () {}),
            ),
          ),
        ),
      );
      final nextIds = [
        for (final el in find.byType(ListTile).evaluate())
          if (el.widget.key case ValueKey<(String, String)>(
            value: ('next', final id),
          ))
            id,
      ];
      expect(nextIds, ['kim-1', 'hwang-1']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('checking moves to the next unchecked result', (tester) async {
    tester.view.physicalSize = const Size(1300, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('review-flow');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    await tester.runAsync(() async {
      c.submissions = [
        submission('a', 'Kim', 1),
        submission('b', 'Lee', 1),
        submission('c', 'Park', 1),
      ];
      for (final r in [
        result('a', 'Kim'),
        result('b', 'Lee'),
        result('c', 'Park', checked: true),
      ]) {
        await c.saveResult(r, select: false);
      }
      c.current = c.results.firstWhere((r) => r.id == 'a');
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: c,
            builder: (context, _) => ResultScreen(controller: c, onNext: () {}),
          ),
        ),
      ),
    );
    expect(find.text('Kim · 1회차'), findsOneWidget);
    expect(find.text('Exam'), findsWidgets);
    expect(find.text('확인 전 1'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Lee'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Park'), findsNothing);
    // One button carries the next student; no separate "다음 학생:" text.
    expect(find.textContaining('다음 학생:'), findsNothing);
    expect(find.text('Lee'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '확인 완료'), findsNothing);
    // The check button sits right under the wrong items, not in the heading.
    final nextButton = find.widgetWithText(FilledButton, '확인 · 다음 Lee');
    expect(nextButton, findsOneWidget);
    expect(
      find.descendant(
        of: nextButton,
        matching: find.byIcon(Icons.arrow_forward),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Icon>(
            find.descendant(
              of: nextButton,
              matching: find.byIcon(Icons.arrow_forward),
            ),
          )
          .semanticLabel,
      '다음 학생으로 이동',
    );
    expect(
      find.ancestor(of: nextButton, matching: find.byType(Tooltip)),
      findsOneWidget,
    );
    final lastWrongCard = find
        .ancestor(of: find.text('2번'), matching: find.byType(Material))
        .first;
    expect(
      find.descendant(of: find.byType(PageHeading), matching: nextButton),
      findsNothing,
    );
    expect(
      tester.getTopLeft(nextButton).dy,
      greaterThan(tester.getBottomLeft(lastWrongCard).dy),
    );
    expect(
      tester.getBottomLeft(nextButton).dy,
      lessThan(tester.getTopLeft(find.text('정답 1')).dy),
    );

    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, '확인 · 다음 Lee'));
      for (var i = 0; i < 100 && (c.current?.id != 'b' || c.busy); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    expect(c.results.firstWhere((r) => r.id == 'a').checked, isTrue);
    expect(c.current!.id, 'b');
    expect(find.text('Lee · 1회차'), findsOneWidget);
    expect(find.text('Exam'), findsWidgets);
    expect(find.text('확인 전 0'), findsNothing);
    expect(find.text('Kim 확인 완료'), findsOneWidget);
    expect(find.textContaining('다음 학생:'), findsNothing);
    expect(find.textContaining('확인 · 다음'), findsNothing);
    expect(find.widgetWithText(FilledButton, '확인 완료'), findsOneWidget);

    // With nothing left to check, the result stays open and can be unchecked.
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, '확인 완료'));
      for (var i = 0; i < 100 && (!c.current!.checked || c.busy); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    expect(c.current!.id, 'b');
    expect(find.widgetWithText(OutlinedButton, '확인 취소'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(OutlinedButton, '확인 취소'));
      for (var i = 0; i < 100 && (c.current!.checked || c.busy); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    expect(c.current!.checked, isFalse);
    expect(find.widgetWithText(FilledButton, '확인 완료'), findsOneWidget);

    // Opening a result from the list below.
    await tester.runAsync(() => c.setChecked('a', false));
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, 'Kim'));
    await tester.pump();
    expect(c.current!.id, 'a');
    expect(find.text('Kim · 1회차'), findsOneWidget);
    expect(find.text('Exam'), findsWidgets);
    expect(find.widgetWithText(FilledButton, '확인 · 다음 Lee'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a result with no graded items has its own empty state', (
    tester,
  ) async {
    final c = AppController(
      LocalStore(Directory.systemTemp),
      draftStore: MemoryDraftStore(),
    )..current = result('empty', 'Kim').copyWith(items: []);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResultScreen(controller: c, onNext: () {}),
        ),
      ),
    );
    expect(find.text('채점된 문항 없음'), findsOneWidget);
    expect(find.text('모두 정답'), findsNothing);
  });

  testWidgets('an all-correct result is checked under its notice', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('review-all-correct');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    await tester.runAsync(() async {
      final r = result('a', 'Kim');
      await c.saveResult(
        r.copyWith(items: [for (final i in r.items) i.corrected(true)]),
        select: false,
      );
      c.current = c.results.single;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: c,
            builder: (context, _) => ResultScreen(controller: c, onNext: () {}),
          ),
        ),
      ),
    );
    final done = find.widgetWithText(FilledButton, '확인 완료');
    expect(done, findsOneWidget);
    expect(
      tester.getTopLeft(done).dy,
      greaterThan(tester.getBottomLeft(find.text('모두 정답')).dy),
    );
    expect(
      tester.getBottomLeft(done).dy,
      lessThan(tester.getTopLeft(find.text('정답 2')).dy),
    );
    await tester.runAsync(() async {
      await tester.tap(done);
      for (var i = 0; i < 100 && (!c.current!.checked || c.busy); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    expect(c.results.single.checked, isTrue);
    expect(find.widgetWithText(OutlinedButton, '확인 취소'), findsOneWidget);
  });
}
