import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/grading_status.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/domain/editor_draft.dart';
import 'package:wordmark/ui/app.dart';
import 'package:wordmark/ui/format_date.dart';
import 'package:wordmark/ui/grading_list.dart';
import 'package:wordmark/ui/capture_screen.dart';

import 'memory_draft_store.dart';
import 'widget_wait.dart';

void main() {
  late AppController c;
  setUp(() {
    final dir = Directory.systemTemp.createTempSync('browse');
    addTearDown(() => dir.deleteSync(recursive: true));
    c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    c.submissions = [
      for (final (id, exam, name, day) in [
        ('a', '시험 A', '김 민수', 4),
        ('b', '시험 B', '이민수', 5),
      ])
        Submission(
          id: id,
          exam: exam,
          student: name,
          attempt: 1,
          imagePaths: const [],
          savedAt: DateTime(2026, 12, day),
        ),
    ];
  });
  Future<void> mount(
    WidgetTester t, {
    bool capture = false,
    double width = 1300,
  }) async {
    t.view.physicalSize = Size(width, width < 720 ? 844 : 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: capture
                ? CaptureScreen(
                    controller: c,
                    onResult: () {},
                    onSettings: () {},
                  )
                : GradingList(
                    controller: c,
                    onResult: () {},
                    onSettings: () {},
                    onEdit: (_) {},
                  ),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'shared search suggestions deduplicate results and prioritize prefix then recency',
    (t) async {
      c.results = [
        for (final (id, name, day) in [
          ('r1', '민수', 6),
          ('r2', '이민수', 7),
          ('r3', '민지', 8),
        ])
          GradeResult(
            id: id,
            exam: '시험',
            student: name,
            imagePaths: const [],
            date: DateTime(2026, 12, day),
            items: const [],
          ),
      ];
      expect(c.studentNames, ['민지', '이민수', '민수', '김 민수']);
      await mount(t);
      await t.enterText(find.byType(TextField), '민');
      await t.pumpAndSettle();
      final names = t
          .widgetList<ListTile>(find.byType(ListTile))
          .map((w) => (w.title! as Text).data)
          .toList();
      expect(names.take(4), ['민지', '민수', '이민수', '김 민수']);
      await t.tap(find.widgetWithText(ListTile, '김 민수'));
      await t.pump();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '김 민수',
      );
      expect(find.text('시험 B'), findsNothing);
    },
  );

  testWidgets('wide list opens newest exam and switches the detail pane', (
    t,
  ) async {
    await mount(t);
    expect(find.text('이민수'), findsOneWidget);
    expect(find.text('김 민수'), findsNothing);
    expect(
      t.getTopLeft(find.byKey(const ValueKey(('exam', '시험 B')))).dy,
      lessThan(t.getTopLeft(find.byKey(const ValueKey(('exam', '시험 A')))).dy),
    );
    await t.tap(find.byKey(const ValueKey(('exam', '시험 A'))));
    await t.pump();
    expect(find.text('김 민수'), findsOneWidget);
    expect(find.text('이민수'), findsNothing);
  });

  GradeResult checkedResult(Submission s) => GradeResult(
    id: s.id,
    exam: s.exam,
    student: s.student,
    imagePaths: s.imagePaths,
    date: s.savedAt,
    items: const [],
    checked: true,
  );

  for (final completed in [false, true]) {
    testWidgets(
      'deleting the open exam returns to the phone overview (remaining checked: $completed)',
      (t) async {
        if (completed) c.results = [checkedResult(c.submissions.first)];
        await mount(t, width: 390);
        await t.tap(find.byKey(const ValueKey(('exam', '시험 B'))));
        await t.pump();
        expect(find.text('이민수'), findsOneWidget);
        await t.runAsync(() => c.deleteSubmissions(['b']));
        await mount(t, width: 390);
        expect(find.text('시험 목록'), findsNothing);
        if (completed) {
          await t.tap(find.text('완료된 시험 1개'));
          await t.pump();
        }
        expect(find.byKey(const ValueKey(('exam', '시험 A'))), findsOneWidget);
        expect(find.text('김 민수'), findsNothing);
        expect(c.gradingListDetail, isFalse);
        expect(c.gradingListExam, isNull);
      },
    );
  }

  testWidgets('wide completed exams retain detail when the list is folded', (
    t,
  ) async {
    c.results = c.submissions.map(checkedResult).toList();
    await mount(t);
    expect(find.text('이민수'), findsOneWidget);
    final fold = find.text('완료된 시험 2개');
    await t.tap(fold);
    await t.pump();
    await t.tap(find.byKey(const ValueKey(('exam', '시험 A'))));
    await t.pump();
    await t.tap(fold);
    await t.pump();
    expect(find.text('김 민수'), findsOneWidget);
    expect(find.byKey(const ValueKey(('exam', '시험 A'))), findsNothing);
  });

  testWidgets('unchecking a saved result moves its exam into ongoing work', (
    t,
  ) async {
    c.results = c.submissions.map(checkedResult).toList();
    await mount(t);
    expect(find.text('완료된 시험 2개'), findsOneWidget);
    await t.runAsync(() => c.setChecked('a', false));
    await mount(t);
    expect(find.text('진행 중 1'), findsOneWidget);
    expect(find.text('완료된 시험 1개'), findsOneWidget);
    expect(find.byKey(const ValueKey(('exam', '시험 A'))), findsOneWidget);
    expect(find.byKey(const ValueKey(('exam', '시험 B'))), findsNothing);
  });

  testWidgets('a retake moves a completed exam to the top of ongoing work', (
    t,
  ) async {
    final original = c.submissions.first;
    c.results = [
      GradeResult(
        id: original.id,
        exam: original.exam,
        student: original.student,
        imagePaths: const [],
        date: original.savedAt,
        items: const [],
        checked: true,
      ),
    ];
    await mount(t);
    final older = find.byKey(const ValueKey(('exam', '시험 A')));
    final newer = find.byKey(const ValueKey(('exam', '시험 B')));
    expect(older, findsNothing);
    await t.tap(find.text('완료된 시험 1개'));
    await t.pump();
    expect(t.getTopLeft(older).dy, greaterThan(t.getTopLeft(newer).dy));
    c.submissions = [
      ...c.submissions,
      Submission(
        id: 'retake',
        exam: original.exam,
        student: original.student,
        attempt: 2,
        imagePaths: const [],
        savedAt: DateTime(2026, 12, 6),
      ),
    ];
    await mount(t);
    expect(find.text('진행 중 2'), findsOneWidget);
    expect(find.text('완료된 시험 0개'), findsOneWidget);
    expect(t.getTopLeft(older).dy, lessThan(t.getTopLeft(newer).dy));
    expect(
      find.descendant(
        of: older,
        matching: find.text('1명 · ${formatDate(DateTime(2026, 12, 6))}'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'partial whitespace insensitive search combines with status and clears',
    (t) async {
      await mount(t);
      await t.enterText(find.byType(TextField), '김민');
      await t.pump();
      expect(find.text('시험 A'), findsOneWidget);
      expect(find.text('시험 B'), findsNothing);
      await t.tap(find.text('확인 전 0'));
      await t.pump();
      expect(find.text('조건에 맞는 답안 없음'), findsOneWidget);
      await t.tap(find.text('전체 2'));
      await t.pump();
      await t.tap(find.byTooltip('검색 지우기'));
      await t.pump();
      expect(find.byKey(const ValueKey(('exam', '시험 B'))), findsOneWidget);
    },
  );

  testWidgets(
    'date filter uses a single removable chip without a separate all-dates button',
    (t) async {
      final semanticsHandle = t.ensureSemantics();
      try {
        await mount(t);
        final chipFinder = find.byType(InputChip);
        expect(chipFinder, findsOneWidget);
        expect(
          find.descendant(of: chipFinder, matching: find.text('날짜')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: chipFinder,
            matching: find.byIcon(Icons.calendar_today),
          ),
          findsOneWidget,
        );
        expect(t.widget<InputChip>(chipFinder).selected, isFalse);
        expect(t.widget<InputChip>(chipFinder).onDeleted, isNull);
        expect(find.text('날짜 선택'), findsNothing);
        expect(find.text('전체 날짜'), findsNothing);
        expect(find.byTooltip('날짜 필터 해제'), findsNothing);

        Future<void> pickDate(String input) async {
          await t.tap(find.byIcon(Icons.edit_outlined));
          await t.pumpAndSettle();
          await t.enterText(find.byType(TextField).last, input);
          await t.tap(find.text('선택'));
          await t.pumpAndSettle();
        }

        await t.tap(chipFinder);
        await t.pumpAndSettle();
        await pickDate('12/04/2026');

        expect(chipFinder, findsOneWidget);
        final dec4 = '${formatDate(DateTime(2026, 12, 4))} 결과';
        expect(
          find.descendant(of: chipFinder, matching: find.text(dec4)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: chipFinder,
            matching: find.byIcon(Icons.calendar_today),
          ),
          findsOneWidget,
        );
        expect(t.widget<InputChip>(chipFinder).selected, isTrue);
        expect(t.widget<InputChip>(chipFinder).showCheckmark, isFalse);
        expect(find.text('전체 날짜'), findsNothing);
        expect(find.text('시험 A'), findsOneWidget);
        expect(find.text('시험 B'), findsNothing);

        final clearChip = find.byTooltip('날짜 필터 해제');
        expect(clearChip, findsOneWidget);
        expect(
          find.descendant(of: clearChip, matching: find.byIcon(Icons.clear)),
          findsOneWidget,
        );
        expect(t.getSemantics(clearChip).tooltip, '날짜 필터 해제');

        // Tapping the selected chip label reopens the date picker to change date.
        await t.tap(find.descendant(of: chipFinder, matching: find.text(dec4)));
        await t.pumpAndSettle();
        await pickDate('12/05/2026');

        final dec5 = '${formatDate(DateTime(2026, 12, 5))} 결과';
        expect(
          find.descendant(of: chipFinder, matching: find.text(dec5)),
          findsOneWidget,
        );
        expect(find.text('시험 A'), findsNothing);
        expect(find.text('시험 B'), findsOneWidget);

        // Tapping the clear icon removes the date filter.
        await t.tap(clearChip);
        await t.pumpAndSettle();

        expect(c.gradingListDate, isNull);
        expect(
          find.descendant(of: chipFinder, matching: find.text('날짜')),
          findsOneWidget,
        );
        expect(t.widget<InputChip>(chipFinder).selected, isFalse);
        expect(find.byTooltip('날짜 필터 해제'), findsNothing);
        expect(find.text('전체 날짜'), findsNothing);
        expect(find.text('시험 A'), findsOneWidget);
        expect(find.byKey(const ValueKey(('exam', '시험 B'))), findsOneWidget);
      } finally {
        semanticsHandle.dispose();
      }
    },
  );

  testWidgets(
    'empty results keep the active filters visible and can reset them',
    (t) async {
      await mount(t);
      await t.tap(find.widgetWithText(InputChip, '날짜'));
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.edit_outlined));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, '12/04/2026');
      await t.tap(find.text('선택'));
      await t.pumpAndSettle();
      expect(
        find.widgetWithText(
          InputChip,
          '${formatDate(DateTime(2026, 12, 4))} 결과',
        ),
        findsOneWidget,
      );
      expect(find.text('시험 B'), findsNothing);
      await t.enterText(find.byType(TextField), '민 수');
      await t.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pump();
      expect(find.text('시험 A'), findsOneWidget);
      await t.tap(find.text('확인 전 0'));
      await t.pump();
      expect(find.text('조건에 맞는 답안 없음'), findsOneWidget);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '민 수',
      );
      expect(
        t
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '확인 전 0'))
            .selected,
        isTrue,
      );
      expect(
        find.widgetWithText(
          InputChip,
          '${formatDate(DateTime(2026, 12, 4))} 결과',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('전체 답안 보기'));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(find.widgetWithText(InputChip, '날짜'), findsOneWidget);
      expect(
        t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '전체 2')).selected,
        isTrue,
      );
      expect(find.text('전체 답안 보기'), findsNothing);
      expect(find.text('시험 A'), findsOneWidget);
      expect(find.byKey(const ValueKey(('exam', '시험 B'))), findsOneWidget);
    },
  );

  testWidgets('an empty grading list explains that no answers are registered', (
    t,
  ) async {
    c.submissions = [];
    await mount(t);
    await t.tap(find.text('확인 전 0'));
    await t.pumpAndSettle();
    expect(find.text('등록된 답안 없음'), findsOneWidget);
    expect(find.text('전체 답안 보기'), findsNothing);
  });

  testWidgets('capture suggestions select into draft and allow new names', (
    t,
  ) async {
    final photo = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 10, height: 10)),
    );
    c.updateDraft(
      DraftKind.submission,
      EditorDraft(
        name: '새 시험',
        photos: [DraftPhoto(original: photo, prepared: photo)],
      ),
    );
    await mount(t, capture: true);
    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == '학생 이름',
    );
    await t.enterText(field, '민');
    await t.pumpAndSettle();
    expect(find.text('이민수'), findsOneWidget);
    await t.tap(find.text('김 민수'));
    await t.pump();
    expect(t.widget<TextField>(field).controller!.text, '김 민수');
    expect(c.drafts[DraftKind.submission]!.student, '김 민수');
    await t.enterText(field, '새 학생');
    await t.pump();
    expect(c.drafts[DraftKind.submission]!.student, '새 학생');
    await t.tap(find.text('사진 1장 저장'));
    await waitForState(
      t,
      () => (c.drafts[DraftKind.submission]?.student ?? '').isEmpty,
      'saved submission draft to clear',
    );
    await t.pumpAndSettle();
    expect(c.submissions.any((s) => s.student == '새 학생'), isTrue);
    expect(c.drafts[DraftKind.submission]?.student ?? '', isEmpty);
  });

  for (final width in [390.0, 1300.0]) {
    testWidgets(
      'flat filter results search exams, combine filters, open exam, and restore overview at ${width.toInt()}dp',
      (t) async {
        t.view.physicalSize = Size(width, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);

        c.keys = [
          AnswerKey('k1', 'Day 29 정답', const [
            KeyItem(index: 1, context: '1. apple'),
          ]),
          AnswerKey('k2', 'Day 12 정답', const [
            KeyItem(index: 1, context: '1. book'),
          ]),
        ];
        c.examKeys = {'Day 29 · 문법': 'k1', 'Day 12 · 영단어': 'k2'};
        final dec7 = DateTime(2026, 12, 7, 10);
        final dec5 = DateTime(2026, 12, 5, 10);
        final dec8 = DateTime(2026, 12, 8, 10);
        c.submissions = [
          // Kim Minjun has 2 attempts in Day 29: attempt 1 (dec5, unchecked) and attempt 2 (dec7, checked).
          Submission(
            id: 'd29-kim-1',
            exam: 'Day 29 · 문법',
            student: '김민준',
            attempt: 1,
            imagePaths: const [],
            savedAt: dec5,
          ),
          Submission(
            id: 'd29-kim-2',
            exam: 'Day 29 · 문법',
            student: '김민준',
            attempt: 2,
            imagePaths: const [],
            savedAt: dec7,
          ),
          Submission(
            id: 'd29-lee-1',
            exam: 'Day 29 · 문법',
            student: '이서연',
            attempt: 1,
            imagePaths: const [],
            savedAt: dec7,
          ),
          Submission(
            id: 'd12-kim-1',
            exam: 'Day 12 · 영단어',
            student: '김민준',
            attempt: 1,
            imagePaths: const [],
            savedAt: dec8,
          ),
        ];
        c.results = [
          GradeResult(
            id: 'd29-kim-1',
            exam: 'Day 29 · 문법',
            student: '김민준',
            imagePaths: const [],
            date: dec5,
            checked: false,
            items: const [
              GradeItem(
                index: 1,
                expected: 'apple',
                read: 'apple',
                automaticCorrect: true,
              ),
            ],
          ),
          GradeResult(
            id: 'd29-kim-2',
            exam: 'Day 29 · 문법',
            student: '김민준',
            imagePaths: const [],
            date: dec7,
            checked: true,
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

        await mount(t, width: width);

        // Overview starts without flat summary or 시험 열기.
        expect(find.textContaining('필터 결과 '), findsNothing);
        expect(find.text('시험 열기'), findsNothing);
        expect(
          find.byKey(const ValueKey(('exam', 'Day 12 · 영단어'))),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey(('exam', 'Day 29 · 문법'))),
          findsOneWidget,
        );

        // 1. Exam name search (whitespace-insensitive, partial) shows all students of matching exam.
        await t.enterText(find.byType(TextField), 'day29');
        await t.pumpAndSettle();
        expect(find.text('필터 결과 2명'), findsOneWidget);
        expect(find.text('Day 29 · 문법'), findsOneWidget);
        expect(find.text('Day 12 · 영단어'), findsNothing);
        expect(find.text('김민준'), findsOneWidget);
        expect(find.text('이서연'), findsOneWidget);
        expect(find.text('시험 열기'), findsOneWidget);

        // 2. Combined filters (exam search + date + status) select the matching attempt.
        await t.tap(find.widgetWithText(InputChip, '날짜'));
        await t.pumpAndSettle();
        await t.tap(find.byIcon(Icons.edit_outlined));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField).last, '12/05/2026');
        await t.tap(find.text('선택'));
        await t.pumpAndSettle();
        expect(
          find.widgetWithText(InputChip, '${formatDate(dec5)} 결과'),
          findsOneWidget,
        );
        await t.tap(find.widgetWithText(ChoiceChip, '확인 전 1'));
        await t.pumpAndSettle();
        expect(find.text('필터 결과 1명'), findsOneWidget);
        expect(
          find.byKey(const ValueKey(('submission', 'Day 29 · 문법', '김민준', 1))),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey(('submission', 'Day 29 · 문법', '김민준', 2))),
          findsNothing,
        );
        expect(find.text('이서연'), findsNothing);

        // 3. Clearing all filters restores overview at both widths.
        await t.tap(find.byTooltip('날짜 필터 해제'));
        await t.pumpAndSettle();
        await t.tap(find.widgetWithText(ChoiceChip, '전체 4'));
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('검색 지우기'));
        await t.pumpAndSettle();
        expect(find.textContaining('필터 결과 '), findsNothing);
        expect(find.text('시험 열기'), findsNothing);
        expect(
          find.byKey(const ValueKey(('exam', 'Day 12 · 영단어'))),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey(('exam', 'Day 29 · 문법'))),
          findsOneWidget,
        );

        // 4. Searching student across exams groups by exam in overview order; 시험 열기 clears filters and opens detail.
        await t.enterText(find.byType(TextField), '김민준');
        await t.pumpAndSettle();
        expect(find.text('필터 결과 2명'), findsOneWidget);
        expect(find.text('시험 열기'), findsNWidgets(2));
        final d12Top = testerTop(t, find.text('Day 12 · 영단어'));
        final d29Top = testerTop(t, find.text('Day 29 · 문법'));
        expect(d12Top, lessThan(d29Top));

        await t.tap(find.text('시험 열기').last);
        await t.pumpAndSettle();
        expect(c.gradingListSearch, isEmpty);
        expect(c.gradingListDate, isNull);
        expect(c.gradingListFilter, GradingListFilter.all);
        expect(c.gradingListExam, 'Day 29 · 문법');
        expect(find.text('시험 열기'), findsNothing);
        expect(find.text('이서연'), findsOneWidget);
        if (width < 720) {
          expect(find.text('시험 목록'), findsOneWidget);
        } else {
          expect(
            find.byKey(const ValueKey(('exam', 'Day 29 · 문법'))),
            findsOneWidget,
          );
        }
      },
    );

    testWidgets(
      'multi-attempt student shows actual attempt when filtered to one attempt and excludes filtered-out attempts at ${width.toInt()}dp',
      (t) async {
        t.view.physicalSize = Size(width, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);

        c.keys = [
          AnswerKey('k29', 'Day 29 정답', const [
            KeyItem(index: 1, context: '1. apple'),
          ]),
        ];
        c.examKeys = {'Day 29 · 문법': 'k29'};
        final nov25 = DateTime(2026, 11, 25, 10);
        final nov29 = DateTime(2026, 11, 29, 10);
        final dec3 = DateTime(2026, 12, 3, 10);
        final dec7 = DateTime(2026, 12, 7, 10);
        c.submissions = [
          Submission(
            id: 'k-1',
            exam: 'Day 29 · 문법',
            student: '김민준',
            attempt: 1,
            imagePaths: const [],
            savedAt: nov25,
          ),
          Submission(
            id: 'k-2',
            exam: 'Day 29 · 문법',
            student: '김민준',
            attempt: 2,
            imagePaths: const [],
            savedAt: nov29,
          ),
          Submission(
            id: 'k-3',
            exam: 'Day 29 · 문법',
            student: '김민준',
            attempt: 3,
            imagePaths: const [],
            savedAt: dec3,
          ),
          Submission(
            id: 'k-4',
            exam: 'Day 29 · 문법',
            student: '김민준',
            attempt: 4,
            imagePaths: const [],
            savedAt: dec7,
          ),
          Submission(
            id: 'single-1',
            exam: 'Day 29 · 문법',
            student: '이서연',
            attempt: 1,
            imagePaths: const [],
            savedAt: nov29,
          ),
        ];
        c.results = [
          GradeResult(
            id: 'k-1',
            exam: 'Day 29 · 문법',
            student: '김민준',
            imagePaths: const [],
            date: nov25,
            checked: true,
            items: const [],
          ),
          GradeResult(
            id: 'k-3',
            exam: 'Day 29 · 문법',
            student: '김민준',
            imagePaths: const [],
            date: dec3,
            checked: true,
            items: const [],
          ),
          GradeResult(
            id: 'k-4',
            exam: 'Day 29 · 문법',
            student: '김민준',
            imagePaths: const [],
            date: dec7,
            checked: false,
            items: const [],
          ),
        ];

        await mount(t, width: width);

        // Filter: Day29 -> 11월 29일 -> 채점 전 (leaves only 김민준 attempt 2).
        await t.enterText(find.byType(TextField), 'Day29');
        await t.pumpAndSettle();
        await t.tap(find.widgetWithText(InputChip, '날짜'));
        await t.pumpAndSettle();
        await t.tap(find.byIcon(Icons.edit_outlined));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField).last, '11/29/2026');
        await t.tap(find.text('선택'));
        await t.pumpAndSettle();
        await t.tap(find.widgetWithText(ChoiceChip, '채점 전 2'));
        await t.pumpAndSettle();

        final row2 = find.byKey(
          const ValueKey(('submission', 'Day 29 · 문법', '김민준', 2)),
        );
        expect(row2, findsOneWidget);
        expect(
          find.descendant(of: row2, matching: find.text('2회차')),
          findsOneWidget,
        );
        // Excluded attempts (1, 3, 4) are not in selection.
        expect(
          find.descendant(of: row2, matching: find.byTooltip('회차 선택')),
          findsNothing,
        );
        // Single-attempt student on the same date does not show an attempt pill.
        await t.tap(find.widgetWithText(ChoiceChip, '전체 5'));
        await t.pumpAndSettle();
        final leeRow = find.byKey(
          const ValueKey(('submission', 'Day 29 · 문법', '이서연', 1)),
        );
        expect(leeRow, findsOneWidget);
        expect(
          find.descendant(of: leeRow, matching: find.text('1회차')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'opening a lower exam from a scrolled filtered list opens detail at top at ${width.toInt()}dp',
      (t) async {
        t.view.physicalSize = Size(width, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);

        c.keys = [
          for (var n = 1; n <= 30; n++)
            AnswerKey('k$n', 'Day $n 정답', const [
              KeyItem(index: 1, context: '1. apple'),
            ]),
        ];
        c.examKeys = {
          for (var n = 1; n <= 30; n++)
            'Day ${n.toString().padLeft(2, '0')} · 숙어': 'k$n',
        };
        c.submissions = [
          for (var n = 30; n >= 1; n--)
            Submission(
              id: 's-$n',
              exam: 'Day ${n.toString().padLeft(2, '0')} · 숙어',
              student: '김민준',
              attempt: 1,
              imagePaths: const [],
              savedAt: DateTime(2026, 12, 9).subtract(Duration(days: 30 - n)),
            ),
        ];
        c.results = [
          for (var n = 30; n >= 1; n--)
            GradeResult(
              id: 's-$n',
              exam: 'Day ${n.toString().padLeft(2, '0')} · 숙어',
              student: '김민준',
              imagePaths: const [],
              date: DateTime(2026, 12, 9).subtract(Duration(days: 30 - n)),
              checked: true,
              items: const [],
            ),
        ];
        c.gradingView = true;
        await t.pumpWidget(WordmarkApp(controller: c));
        await t.pumpAndSettle();

        await t.tap(find.text('채점하기').last);
        await t.pumpAndSettle();

        await t.enterText(find.widgetWithText(TextField, '학생·시험 이름 검색'), '김민준');
        await t.pumpAndSettle();

        final openButtons = find.text('시험 열기');
        await t.scrollUntilVisible(
          find.text('Day 01 · 숙어'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();

        await t.tap(openButtons.last);
        await t.pumpAndSettle();

        final scrollable = t.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        expect(scrollable.position.pixels, 0);
        expect(c.gradingListExam, 'Day 01 · 숙어');
        expect(c.gradingListSearch, isEmpty);
        final detailTitle = find.text('Day 01 · 숙어').last;
        expect(t.getTopLeft(detailTitle).dy, greaterThanOrEqualTo(0));
        expect(t.getTopLeft(detailTitle).dy, lessThan(900));
        if (width < 720) {
          final backButton = find.text('시험 목록');
          expect(backButton, findsOneWidget);
          expect(t.getTopLeft(backButton).dy, greaterThanOrEqualTo(0));
        }
      },
    );
  }
}

double testerTop(WidgetTester t, Finder finder) => t.getTopLeft(finder).dy;
