import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/grading_status.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/app.dart';

import 'memory_draft_store.dart';

void main() {
  testWidgets('phone back returns from a completed exam to its open group', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('navigation-completed');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    c.results = [
      GradeResult(
        id: 'r',
        exam: 'Day 1',
        student: '가',
        date: DateTime(2026),
        checked: true,
        imagePaths: const [],
        items: const [],
      ),
    ];
    c.submissions = withOrphanResults([], c.results);
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('채점 목록').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('완료된 시험 1개'));
    await tester.pumpAndSettle();
    final exam = find.byKey(const ValueKey(('exam', 'Day 1')));
    for (final systemBack in [true, false]) {
      await tester.tap(exam);
      await tester.pumpAndSettle();
      expect(find.text('시험 목록'), findsOneWidget);
      if (systemBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.text('시험 목록'));
      }
      await tester.pumpAndSettle();
      expect(exam.hitTestable(), findsOneWidget);
    }
    final search = find.widgetWithText(TextField, '학생·시험 이름 검색');
    await tester.enterText(search, 'Day');
    await tester.pumpAndSettle();
    await tester.tap(find.text('시험 열기'));
    await tester.pumpAndSettle();
    expect(find.text('시험 목록'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, 'Day');
    expect(find.text('시험 열기'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(c.gradingView, isFalse);
  });

  testWidgets('cancel and system back both close an edit once', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('navigation-edit');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    c.gradingView = true;
    c.submissions = [
      Submission(
        id: 's',
        exam: 'Day 1',
        student: '가',
        attempt: 1,
        imagePaths: const [],
        savedAt: DateTime(2026),
      ),
    ];
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    final exam = find.byKey(const ValueKey(('exam', 'Day 1')));
    await tester.tap(exam);
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey(('submission', 'Day 1', '가', 1)));
    for (final systemBack in [false, true]) {
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('사진 편집 · 가 · 1회차'), findsOneWidget);
      if (systemBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.text('취소'));
      }
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(exam, findsOneWidget);
  });

  testWidgets('saving answers from a key prefills its exam name', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('navigation-preset');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    c.keys = [
      AnswerKey('key', 'Selected exam', [
        const KeyItem(index: 1, context: 'Answer'),
      ]),
    ];
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.widgetWithText(FilledButton, '답안 저장'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Selected exam'), findsOneWidget);
  });

  testWidgets('back returns to earlier screens and exits on a second press', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('navigation');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    final exits = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        exits.add(call.method);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(WordmarkApp(controller: c));
    int tab() => tester
        .widget<NavigationRail>(find.byType(NavigationRail))
        .selectedIndex!;
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('사용량').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('채점 목록').first);
    await tester.pumpAndSettle();
    expect((tab(), c.gradingView), (1, true));

    await back();
    expect((tab(), c.gradingView), (1, false), reason: 'list -> save form');
    await back();
    expect(tab(), 3, reason: 'grading tab -> usage');
    await back();
    expect(tab(), 0);
    expect(exits.where((m) => m == 'SystemNavigator.pop'), isEmpty);

    await back();
    expect(find.text('한 번 더 누르면 종료됩니다'), findsOneWidget);
    expect(exits.where((m) => m == 'SystemNavigator.pop'), isEmpty);
    await back();
    expect(exits.where((m) => m == 'SystemNavigator.pop'), hasLength(1));
  });

  testWidgets('grading filters survive navigation and refresh after checking', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('navigation-result');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    c.results = [
      GradeResult(
        id: 'old',
        exam: 'Day 1',
        student: '가',
        imagePaths: const [],
        date: DateTime(2025),
        items: const [
          GradeItem(index: 1, expected: 'a', read: 'a', automaticCorrect: true),
        ],
      ),
    ];
    c.submissions = withOrphanResults(c.submissions, c.results);
    c.submissions.add(
      Submission(
        id: 'unlinked',
        exam: 'Day 2',
        student: '나',
        attempt: 1,
        imagePaths: const [],
        savedAt: DateTime(2025),
      ),
    );
    await tester.pumpWidget(WordmarkApp(controller: c));
    expect(find.text('채점 결과'), findsNothing, reason: 'no result tab');
    expect(find.text('채점 이력'), findsNothing, reason: 'no history tab');
    int tab() => tester
        .widget<NavigationRail>(find.byType(NavigationRail))
        .selectedIndex!;

    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('채점 목록').first);
    await tester.pumpAndSettle();
    final unchecked = find.widgetWithText(ChoiceChip, '확인 전 1');
    await tester.tap(unchecked);
    await tester.pumpAndSettle();
    await tester.tap(find.text('사용량').last);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(unchecked).selected, isTrue);
    expect(find.text('가'), findsOneWidget);
    expect(find.text('나'), findsNothing);

    await tester.tap(find.text('결과'));
    await tester.pumpAndSettle();
    expect(find.text('가 · 1회차'), findsOneWidget);
    expect(find.text('Day 1'), findsWidgets);
    expect(tab(), 1, reason: 'the grading tab stays highlighted');

    await tester.tap(find.widgetWithText(TextButton, '채점 목록'));
    await tester.pumpAndSettle();
    expect(c.gradingView, isTrue);
    expect(tester.widget<ChoiceChip>(unchecked).selected, isTrue);
    expect(find.text('나'), findsNothing);

    await tester.tap(find.text('결과'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, '확인 완료'));
      for (var i = 0; i < 100 && (c.busy || !c.results.single.checked); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(c.results.single.checked, isTrue);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // Completing the final unchecked result relaxes the conflicting 확인 전 filter
    // to 전체 and expands 확인 완료 1명 so 가 stays visible on return.
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '전체 2'))
          .selected,
      isTrue,
    );
    expect(find.text('가'), findsOneWidget);
    expect(find.text('나'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, '확인 전 0'));
    await tester.pumpAndSettle();
    expect(find.text('확인 전 답안이 없습니다'), findsOneWidget);
    expect(find.text('가'), findsNothing);
    expect(find.text('나'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, '더보기'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, '확인 완료 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('사용량').last);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '확인 완료 1'))
          .selected,
      isTrue,
    );
    expect(find.text('가'), findsOneWidget);
    expect(find.text('나'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, '확인 전 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('전체 답안 보기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('사용량').last);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '전체 2'))
          .selected,
      isTrue,
    );
    expect(find.text('가'), findsOneWidget);
    expect(find.text('나'), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      (tab(), c.gradingView),
      (1, false),
      reason: 'the list was not stacked again behind the result',
    );
  });

  testWidgets('grading list restores filters, selection, and the opened row', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('navigation-list-state');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    final today = DateUtils.dateOnly(DateTime.now());
    Submission answer(String id, String student, int attempt, DateTime date) =>
        Submission(
          id: id,
          exam: 'Day 1',
          student: student,
          attempt: attempt,
          imagePaths: const [],
          savedAt: date,
        );
    c.submissions = [
      answer('other', '이나경', 1, today),
      for (var i = 1; i <= 14; i++) answer('p$i', '김민서$i', 1, today),
      answer('previous', '김민수', 13, today.subtract(const Duration(days: 1))),
      for (var i = 1; i <= 12; i++) answer('s$i', '김민수', i, today),
    ];
    c.results = [
      GradeResult(
        id: 's12',
        exam: 'Day 1',
        student: '김민수',
        imagePaths: const [],
        date: today,
        items: const [],
      ),
    ];
    await tester.pumpWidget(WordmarkApp(controller: c));
    final gradingTab = find.text('채점하기');
    await tester.tap(gradingTab);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('채점 목록'));
    await tester.pumpAndSettle();

    final search = find.widgetWithText(TextField, '학생·시험 이름 검색');
    await tester.enterText(search, '김민');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(InputChip, '날짜'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '선택'));
    await tester.pumpAndSettle();
    final dateLabel = find.widgetWithText(
      InputChip,
      '${today.month}월 ${today.day}일 결과',
    );
    final row = find.byKey(const ValueKey(('submission', 'Day 1', '김민수', 12)));
    final checkbox = find.descendant(of: row, matching: find.byType(Checkbox));
    final result = find.descendant(of: row, matching: find.text('결과'));

    expect(result.hitTestable(), findsNothing);
    await tester.ensureVisible(result);
    await tester.pumpAndSettle();
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    await tester.tap(result);
    await tester.pumpAndSettle();
    expect(find.text('김민수 · 12회차'), findsOneWidget);
    expect(find.text('Day 1'), findsWidgets);
    await tester.tap(find.widgetWithText(TextButton, '채점 목록'));
    await tester.pumpAndSettle();

    void expectListState() {
      expect(tester.widget<TextField>(search).controller!.text, '김민');
      expect(dateLabel, findsOneWidget);
      expect(tester.widget<Checkbox>(checkbox).value, isTrue);
      expect(find.text('이나경'), findsNothing);
      expect(find.text('13회차'), findsNothing);
    }

    expectListState();
    expect(result.hitTestable(), findsOneWidget);

    await tester.tap(find.text('사용량').last);
    await tester.pumpAndSettle();
    await tester.tap(gradingTab);
    await tester.pumpAndSettle();
    expectListState();
  });

  for (final width in [390.0, 1300.0]) {
    testWidgets(
      'returning from a checked result expands the folded checked section and reveals the attempt at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final dir = Directory.systemTemp.createTempSync(
          'navigation-reveal-done',
        );
        addTearDown(() => dir.deleteSync(recursive: true));
        final c = AppController(
          LocalStore(dir),
          draftStore: MemoryDraftStore(),
        );
        final today = DateUtils.dateOnly(DateTime.now());
        c.submissions = [
          Submission(
            id: 'newer',
            exam: 'Day 2',
            student: '다른 학생',
            attempt: 1,
            imagePaths: const [],
            savedAt: today.add(const Duration(days: 1)),
          ),
          for (var i = 1; i <= 14; i++)
            Submission(
              id: 'todo-$i',
              exam: 'Day 1',
              student: '대기$i',
              attempt: 1,
              imagePaths: const [],
              savedAt: today,
            ),
          Submission(
            id: 'done-1',
            exam: 'Day 1',
            student: '김완료',
            attempt: 1,
            imagePaths: const [],
            savedAt: today,
          ),
          Submission(
            id: 'done-2',
            exam: 'Day 1',
            student: '김완료',
            attempt: 2,
            imagePaths: const [],
            savedAt: today,
          ),
        ];
        c.results = [
          GradeResult(
            id: 'done-1',
            exam: 'Day 1',
            student: '김완료',
            imagePaths: const [],
            date: today,
            checked: true,
            items: const [],
          ),
          GradeResult(
            id: 'done-2',
            exam: 'Day 1',
            student: '김완료',
            imagePaths: const [],
            date: today,
            checked: false,
            items: const [],
          ),
        ];
        c.gradingView = true;
        await tester.pumpWidget(WordmarkApp(controller: c));
        await tester.tap(find.text('채점하기').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey(('exam', 'Day 1'))));
        await tester.pumpAndSettle();
        final row2 = find.byKey(
          const ValueKey(('submission', 'Day 1', '김완료', 2)),
        );
        await tester.ensureVisible(row2);
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: row2, matching: find.text('결과')));
        await tester.pumpAndSettle();

        // Mark the remaining attempt checked so 김완료 moves into the folded section.
        await tester.runAsync(() async {
          await tester.tap(find.widgetWithText(FilledButton, '확인 완료'));
          for (
            var i = 0;
            i < 100 &&
                (c.busy ||
                    !c.results.firstWhere((r) => r.id == 'done-2').checked);
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();
        expect(c.expandedCheckedExams, isEmpty);

        // Returning to the list auto-expands 확인 완료 1명 and scrolls 김완료 into view.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(c.expandedCheckedExams, contains('Day 1'));
        expect(find.text('확인 완료 1명'), findsOneWidget);
        expect(row2.hitTestable(), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        if (width < 720) {
          expect(find.byKey(const ValueKey(('exam', 'Day 1'))), findsOneWidget);
        } else {
          expect(
            tester
                .widget<NavigationRail>(find.byType(NavigationRail))
                .selectedIndex,
            0,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'return reveal preserves compatible filters and minimally relaxes only conflicting filters',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dir = Directory.systemTemp.createTempSync('navigation-reveal-min');
      addTearDown(() => dir.deleteSync(recursive: true));
      final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
      final dec7 = DateTime(2026, 12, 7);
      final dec6 = DateTime(2026, 12, 6);
      c.submissions = [
        Submission(
          id: 'kim-1',
          exam: 'Day 1',
          student: '김민준',
          attempt: 1,
          imagePaths: const [],
          savedAt: dec7,
        ),
        Submission(
          id: 'kim-other',
          exam: 'Day 1',
          student: '김민서',
          attempt: 1,
          imagePaths: const [],
          savedAt: dec7,
        ),
        Submission(
          id: 'park-1',
          exam: 'Day 1',
          student: '박지훈',
          attempt: 1,
          imagePaths: const [],
          savedAt: dec6,
        ),
      ];
      c.results = [
        GradeResult(
          id: 'kim-1',
          exam: 'Day 1',
          student: '김민준',
          imagePaths: const [],
          date: dec7,
          checked: false,
          items: const [],
        ),
        GradeResult(
          id: 'park-1',
          exam: 'Day 1',
          student: '박지훈',
          imagePaths: const [],
          date: dec6,
          checked: false,
          items: const [],
        ),
      ];
      c.gradingView = true;
      c.gradingListFilter = GradingListFilter.unchecked;
      c.gradingListSearch = '김민';
      c.gradingListDate = dec7;

      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();

      // Case 1: Return without checking -> all three compatible filters remain active.
      final kimRow = find.byKey(
        const ValueKey(('submission', 'Day 1', '김민준', 1)),
      );
      expect(kimRow, findsOneWidget);
      await tester.tap(find.descendant(of: kimRow, matching: find.text('결과')));
      await tester.pumpAndSettle();
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '채점 목록'));
      await tester.pumpAndSettle();
      expect(c.gradingListFilter, GradingListFilter.unchecked);
      expect(c.gradingListSearch, '김민');
      expect(c.gradingListDate, dec7);
      expect(kimRow, findsOneWidget);

      // Case 2: Advance via 확인 · 다음 박지훈 (Dec 6, unchecked) and return ->
      // compatible 확인 전 filter is preserved while conflicting search and date relax.
      await tester.tap(find.descendant(of: kimRow, matching: find.text('결과')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, '확인 · 다음 박지훈'));
        for (var i = 0; i < 100 && (c.busy || c.current?.id != 'park-1'); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '채점 목록'));
      await tester.pumpAndSettle();
      expect(c.gradingListFilter, GradingListFilter.unchecked);
      expect(c.gradingListSearch, isEmpty);
      expect(c.gradingListDate, isNull);
      final parkRow = find.byKey(
        const ValueKey(('submission', 'Day 1', '박지훈', 1)),
      );
      expect(parkRow, findsOneWidget);

      // Case 3: With search '박지' and date dec6 active on the final unchecked result,
      // completing 박지훈 and returning relaxes ONLY status filter (확인 전 -> 전체)
      // while preserving compatible search and date, and reveals 박지훈.
      c.gradingListSearch = '박지';
      c.gradingListDate = dec6;
      await tester.tap(find.descendant(of: parkRow, matching: find.text('결과')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, '확인 완료'));
        for (
          var i = 0;
          i < 100 &&
              (c.busy ||
                  !c.results.firstWhere((r) => r.id == 'park-1').checked);
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      ScaffoldMessenger.of(tester.element(find.byType(Scaffold)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '채점 목록'));
      await tester.pumpAndSettle();
      expect(c.gradingListFilter, GradingListFilter.all);
      expect(c.gradingListSearch, '박지');
      expect(c.gradingListDate, dec6);
      expect(parkRow, findsOneWidget);
      expect(find.text('김민준'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a trend result does not scroll the grading list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('navigation-trend-result');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    final date = DateTime(2026);
    c.gradingView = true;
    c.trendStudent = '김민수';
    c.results = [
      GradeResult(
        id: 'result',
        exam: 'Day 1',
        student: '김민수',
        imagePaths: const [],
        date: date,
        items: const [
          GradeItem(index: 1, expected: 'a', read: 'a', automaticCorrect: true),
        ],
      ),
    ];
    c.submissions = withOrphanResults([
      for (var i = 1; i <= 15; i++)
        Submission(
          id: 's$i',
          exam: 'Day 1',
          student: '이나경$i',
          attempt: 1,
          imagePaths: const [],
          savedAt: date,
        ),
    ], c.results);
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.text('성적 추이'));
    await tester.pumpAndSettle();
    final trendResult = find.byKey(const ValueKey(('trend-item', 'result')));
    await tester.ensureVisible(trendResult);
    await tester.pumpAndSettle();
    await tester.tap(trendResult);
    await tester.pumpAndSettle();
    expect(find.text('김민수 · 1회차'), findsOneWidget);
    expect(find.text('Day 1'), findsWidgets);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(trendResult, findsOneWidget);
    await tester.ensureVisible(trendResult);
    await tester.pumpAndSettle();
    await tester.tap(trendResult);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '채점 목록'));
    await tester.pumpAndSettle();

    final listResult = find.text('결과');
    expect(listResult, findsOneWidget);
    expect(listResult.hitTestable(), findsNothing);
    expect(
      find.widgetWithText(TextField, '학생·시험 이름 검색').hitTestable(),
      findsOneWidget,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(trendResult, findsOneWidget);
    await tester.ensureVisible(trendResult);
    await tester.pumpAndSettle();
    await tester.tap(trendResult);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('더 보기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('결과 삭제'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pump();
    for (var i = 0; i < 200 && c.busy; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(c.results, isEmpty);
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      2,
    );
  });

  test('results without a submission get one with later attempts', () {
    final existing = Submission(
      id: 's',
      exam: 'Day 1',
      student: '가',
      attempt: 2,
      imagePaths: const [],
      savedAt: DateTime(2026),
    );
    GradeResult result(String id, DateTime date) => GradeResult(
      id: id,
      exam: 'Day 1',
      student: '가',
      imagePaths: const ['p.jpg'],
      date: date,
      items: const [],
    );
    final merged = withOrphanResults(
      [existing],
      [
        result('s', DateTime(2026)),
        result('b', DateTime(2025, 2)),
        result('a', DateTime(2025, 1)),
      ],
    );
    expect(
      [for (final s in merged) (s.id, s.attempt)],
      [('s', 2), ('a', 3), ('b', 4)],
    );
    expect(merged.last.imagePaths, ['p.jpg']);
    expect(withOrphanResults([existing], [result('s', DateTime(2026))]), [
      existing,
    ]);
  });
}
