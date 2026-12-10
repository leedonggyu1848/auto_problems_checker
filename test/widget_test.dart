import 'dart:io';
import 'dart:async';

import 'memory_draft_store.dart';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/app.dart';
import 'package:wordmark/ui/format_date.dart';
import 'package:wordmark/ui/result_screen.dart' show ResultScreen;
import 'package:wordmark/ui/widgets.dart' show Panel;

import 'support/http_adapters.dart';
import 'support/memory_store.dart';

class HeldGrader extends VlmProvider {
  final response = Completer<String>();
  bool started = false;
  @override
  Future<String> readStudent(
    ApiConfig config,
    List<Uint8List> pages,
    Map<String, dynamic> reference,
  ) {
    started = true;
    return response.future;
  }
}

Finder correctionAction(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate((widget) => widget is TextButton),
);

const wrongItems = [
  GradeItem(index: 3, expected: 'apple', read: 'aple', automaticCorrect: false),
  GradeItem(index: 5, expected: 'book', read: 'bok', automaticCorrect: false),
];

void main() {
  testWidgets('grading list and review remain usable with large phone text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final c = AppController(MemoryStore(Directory.systemTemp));
    showResult(
      c,
      GradeResult(
        id: 'r',
        exam: '중등 영어 서술형 모의평가',
        student: '김서윤',
        imagePaths: [],
        date: DateTime(2026),
        items: wrongItems,
      ),
    );
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    final review = find.widgetWithText(OutlinedButton, '결과');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('3번'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'exam key sheet selects, dismisses and unlinks on a large-text phone',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const exam = '관계대명사';
      const alternate = '중등 영어 관계대명사 서술형 기말 평가 B형';
      final c =
          AppController(
              MemoryStore(Directory.systemTemp),
              draftStore: MemoryDraftStore(),
            )
            ..gradingView = true
            ..keys = [
              AnswerKey('a', exam, keyItems({1: 'who'})),
              AnswerKey('b', alternate, keyItems({1: 'who', 2: 'which'})),
            ]
            ..submissions = [
              Submission(
                id: 's',
                exam: exam,
                student: '서윤',
                attempt: 1,
                imagePaths: [],
                savedAt: DateTime(2026),
              ),
            ]
            ..config = const ApiConfig(Vendor.openai, 'test', 'test');
      await tester.pumpWidget(WordmarkApp(controller: c));
      Future<void> tap(Finder control) async {
        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await tap(find.text('채점하기').last);
      await tap(find.text(exam));
      final linked = find.text('답안지 연결됨 · 1문항');
      expect(linked, findsOneWidget);
      final linkControl = find.bySemanticsLabel('답안지 변경, $exam, 1문항');
      expect(tester.getSize(linkControl).height, greaterThanOrEqualTo(48));
      await tap(linkControl);
      expect(
        tester.widget<ListTile>(find.widgetWithText(ListTile, exam)).selected,
        isTrue,
      );
      await tap(find.byTooltip('닫기'));
      expect(
        c.examKeys,
        isEmpty,
        reason: 'dismissing preserves the same-name default',
      );
      await tap(linked);
      await tap(find.widgetWithText(ListTile, alternate));
      expect(c.keyForExam(exam)?.id, 'b');
      final other = find.text('답안지 · $alternate · 2문항');
      expect(tester.widget<Text>(other).maxLines, 2);
      await tap(other);
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, alternate))
            .selected,
        isTrue,
      );
      await tap(find.text('연결 해제'));
      expect(c.keyForExam(exam), isNull);
      expect(find.text('답안지 미연결'), findsOneWidget);
      expect(find.text('1건 채점'), findsNothing);
      await tap(find.widgetWithText(FilledButton, '답안지 연결'));
      expect(find.text('연결 해제'), findsNothing);
      await tap(find.widgetWithText(ListTile, exam));
      expect(c.keyForExam(exam)?.id, 'a');
      expect(find.widgetWithText(FilledButton, '1건 채점'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('grading date picker uses Korean calendar and input order', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = AppController(MemoryStore(Directory.systemTemp))
      ..gradingView = true;
    await tester.pumpWidget(WordmarkApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    final dateButton = find.widgetWithText(InputChip, '날짜');
    await tester.ensureVisible(dateButton);
    await tester.tap(dateButton);
    await tester.pumpAndSettle();
    final labels = MaterialLocalizations.of(
      tester.element(find.byType(DatePickerDialog)),
    );
    expect(labels.copyButtonLabel, '복사');
    expect(labels.pasteButtonLabel, '붙여넣기');
    expect(find.text(labels.formatMonthYear(DateTime.now())), findsOneWidget);
    expect(find.text('월'), findsOneWidget);
    await tester.tap(find.byTooltip(labels.inputDateModeButtonLabel));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byType(DatePickerDialog),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(field).decoration?.hintText, '연도. 월. 일.');
    await tester.enterText(field, '2026. 12. 4.');
    await tester.tap(find.text('선택'));
    await tester.pumpAndSettle();
    expect(
      find.text('${formatDate(DateTime(2026, 12, 4))} 결과'),
      findsOneWidget,
    );
  });

  testWidgets('grading runs in history while other work remains available', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('background-grade');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(1300, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = HeldGrader();
    final c = AppController(
      MemoryStore(dir),
      draftStore: MemoryDraftStore(),
      provider: provider,
    )..config = const ApiConfig(Vendor.openai, 'vision', 'test');
    final photo = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 20, height: 30)),
    );
    late Submission submission;
    await tester.runAsync(() async {
      await c.addKey('Exam', keyItems({1: 'apple'}));
      submission = await c.saveSubmission('Exam', 'Student', [photo]);
    });
    c.gradingView = true;
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '채점'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('전송'));
    await tester.pumpAndSettle();
    expect(find.textContaining('채점 진행 0/1'), findsOneWidget);
    expect(c.busy, isFalse);
    expect(c.isGrading(submission.id), isTrue);
    for (var i = 0; i < 100 && !provider.started; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(provider.started, isTrue);
    await tester.runAsync(() async {
      await expectLater(
        c.gradeSubmissions([submission.id]),
        throwsFormatException,
      );
      await expectLater(
        c.deleteSubmissions([submission.id]),
        throwsFormatException,
      );
      await expectLater(
        c.replaceSubmissionPhotos(submission.id, [photo]),
        throwsFormatException,
      );
      final added = await c.run(
        '답안 사진 저장 중',
        () => c.saveSubmission('Exam', 'Next student', [photo]),
      );
      expect(added, isNotNull);
    });
    // The grading list also labels each exam's 답안지; use the tab icon.
    await tester.tap(find.byIcon(Icons.library_books_outlined));
    await tester.pumpAndSettle();
    expect(find.text('새 답안지'), findsOneWidget);
    provider.response.complete('{"ok":[1],"wrong":[]}');
    for (var i = 0; i < 100 && c.isGrading(submission.id); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(c.isGrading(submission.id), isFalse);
    expect(c.results.single.id, submission.id);
    expect(
      find.text('새 답안지'),
      findsOneWidget,
      reason: 'completion keeps the current screen',
    );
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    expect(find.text('결과'), findsOneWidget);
    expect(find.textContaining('전송 중 ·'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'mobile result summaries agree and explain how pending review affects the score',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('wordmark-widget');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(360, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(MemoryStore(dir), draftStore: MemoryDraftStore());
      showResult(
        c,
        GradeResult(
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
              uncertainty: '글씨가 흐립니다.',
            ),
            const GradeItem(
              index: 8,
              expected: 'cat',
              read: 'dog',
              automaticCorrect: false,
            ),
            const GradeItem(
              index: 9,
              expected: 'red',
              read: 'blue',
              automaticCorrect: false,
            ),
          ],
        ),
      );
      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('결과'));
      await tester.pumpAndSettle();
      expect(find.text('7번'), findsOneWidget);
      expect(find.text('1번'), findsNothing);
      expect(find.text('판독 불확실 1'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is Tooltip && w.message == '판독 불확실'),
        findsOneWidget,
      );
      expect(find.text('글씨가 흐립니다.'), findsOneWidget);
      // The counts live only in the cards; no repeated tally below the list.
      expect(find.textContaining('/ 전체 4문항'), findsNothing);
      Finder inCard(String label, String value) => find.descendant(
        of: find.ancestor(of: find.text(label), matching: find.byType(Panel)),
        matching: find.text(value),
      );
      const scoreLabel = '점수';
      const scoreTip = '판독 불확실 1개는 0점으로 계산됩니다';
      Rect scoreCard() => tester.getRect(
        find.ancestor(of: find.text(scoreLabel), matching: find.byType(Panel)),
      );
      final scoreInfo = find.byIcon(Icons.info_outline);
      expect(inCard('O 정답', '1'), findsOneWidget);
      expect(inCard('X 오답', '2'), findsOneWidget);
      expect(inCard('판독 불확실', '1'), findsOneWidget);
      expect(inCard(scoreLabel, '25점'), findsOneWidget);
      // The explanation is an info icon's tooltip, not text in the card.
      expect(find.textContaining('0점'), findsNothing);
      expect(scoreInfo, findsOneWidget);
      expect(tester.widget<Icon>(scoreInfo).semanticLabel, scoreTip);
      expect(
        find.ancestor(of: scoreInfo, matching: find.byType(Tooltip)),
        findsOneWidget,
      );
      final tip = tester.widget<Tooltip>(
        find.ancestor(of: scoreInfo, matching: find.byType(Tooltip)),
      );
      expect(tip.message, scoreTip);
      expect(tip.excludeFromSemantics, isTrue);
      final withInfo = scoreCard();
      await tester.ensureVisible(find.text('7번'));
      await tester.tap(find.text('7번'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('정답으로'));
      await tester.tap(find.text('정답으로'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(inCard('O 정답', '2'), findsOneWidget);
      expect(inCard('X 오답', '2'), findsOneWidget);
      expect(find.text('판독 불확실'), findsNothing);
      expect(scoreInfo, findsNothing);
      expect(inCard(scoreLabel, '50점'), findsOneWidget);
      // The icon does not make the card taller on a 360dp screen.
      expect(scoreCard().height, withInfo.height);
      expect(c.current!.score, 50);
      await tester.tap(correctionAction('되돌리기'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(inCard('O 정답', '1'), findsOneWidget);
      expect(inCard('판독 불확실', '1'), findsOneWidget);
      expect(scoreInfo, findsOneWidget);
      expect(c.current!.score, 25);
      expect(tester.takeException(), isNull);
    },
  );
  group('result corrections', () {
    testWidgets('selection controls stay pinned on a narrow result screen', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('wordmark-corr');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(MemoryStore(dir), draftStore: MemoryDraftStore());
      showResult(
        c,
        GradeResult(
          id: 'r',
          exam: 'Exam',
          student: 'Student',
          imagePaths: const ['missing.jpg'],
          date: DateTime(2026),
          items: [
            for (var i = 1; i <= 20; i++)
              GradeItem(
                index: i,
                expected: 'apple',
                read: 'aple',
                automaticCorrect: i <= 2,
                override: i <= 2 ? false : null,
              ),
          ],
        ),
      );
      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('결과'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('결과'));
      await tester.pumpAndSettle();

      Finder checkbox(int index) => find.byWidgetPredicate(
        (w) => w is Checkbox && w.semanticLabel == '$index번 선택',
      );
      const reset = '자동 판정';
      final resetButton = find.widgetWithText(OutlinedButton, reset);
      final first = checkbox(1);
      await tester.ensureVisible(first);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(first).value, isFalse);
      expect(resetButton, findsNothing);
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(first).value, isTrue);
      expect(find.text('1개 선택됨').hitTestable(), findsOneWidget);
      final actionPosition = tester.getTopLeft(resetButton);
      expect(resetButton.hitTestable(), findsOneWidget);

      final last = find.text('20번');
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      expect(first.hitTestable(), findsNothing);
      expect(tester.getTopLeft(resetButton), actionPosition);
      expect(resetButton.hitTestable(), findsOneWidget);
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(checkbox(20)).value, isTrue);
      expect(find.text('2개 선택됨').hitTestable(), findsOneWidget);
      await tester.tap(checkbox(20));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(checkbox(20)).value, isFalse);
      expect(find.text('1개 선택됨').hitTestable(), findsOneWidget);

      // The pinned action can be used with the selected card offscreen.
      await tester.tap(resetButton);
      await tester.pumpAndSettle();
      expect(c.current!.items[0].override, isNull);
      expect(c.current!.items[1].override, isFalse);
      expect(c.current!.score, 5);
      expect(find.text('1개 선택됨'), findsNothing);
      expect(resetButton, findsNothing);
      expect(correctionAction('되돌리기').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    Future<AppController> open(
      WidgetTester tester, {
      List<GradeItem>? items,
      VlmProvider? provider,
    }) async {
      final dir = Directory.systemTemp.createTempSync('wordmark-corr');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(430, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(
        MemoryStore(dir),
        draftStore: MemoryDraftStore(),
        provider: provider,
      )..config = const ApiConfig(Vendor.openai, 'vision', 'test');
      showResult(
        c,
        GradeResult(
          id: 'r',
          exam: 'Exam',
          student: 'Student',
          imagePaths: const ['missing.jpg'],
          date: DateTime(2026),
          items:
              items ??
              const [
                GradeItem(
                  index: 1,
                  expected: 'apple',
                  read: '',
                  automaticCorrect: true,
                ),
                GradeItem(
                  index: 2,
                  expected: 'book',
                  read: 'bok',
                  automaticCorrect: false,
                ),
              ],
        ),
      );
      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('결과'));
      await tester.pumpAndSettle();
      return c;
    }

    Future<void> press(WidgetTester tester, String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'mark correct wrong, reset to automatic, undo; no save button',
      (tester) async {
        final c = await open(tester);
        expect(find.text('결과 저장'), findsNothing);
        expect(find.text('정답 1'), findsOneWidget);
        expect(find.text('1번'), findsNothing);
        await tester.tap(find.text('정답 1'));
        await tester.pumpAndSettle();
        expect(find.text('1번'), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().contains('(정답으로 판정됨)'),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('1번'));
        await tester.pumpAndSettle();
        await press(tester, '오답으로');
        expect(c.current!.items.first.override, false);
        expect(c.current!.score, 0);
        expect(find.text('수동 수정'), findsOneWidget);
        await press(tester, '되돌리기');
        expect(c.current!.items.first.override, isNull);
        expect(c.current!.score, 50);
        await tester.tap(find.text('1번'));
        await tester.pumpAndSettle();
        await press(tester, '오답으로');
        await tester.tap(find.text('1번'));
        await tester.pumpAndSettle();
        await press(tester, '자동 판정');
        expect(c.current!.items.first.override, isNull);
        expect(c.current!.score, 50);
        expect(find.text('수동 수정'), findsNothing);
        // No selection and no override left: the lone undo says what it undoes.
        expect(find.text('1개 선택됨'), findsNothing);
        expect(find.textContaining('수동 수정 '), findsNothing);
        expect(correctionAction('모두 되돌리기'), findsNothing);
        expect(correctionAction('되돌리기'), findsOneWidget);
        final status = find.text('방금 한 수정');
        expect(status, findsOneWidget);
        expect(
          find.ancestor(of: status, matching: find.byType(Wrap)),
          findsOneWidget,
        );
        await press(tester, '되돌리기');
        expect(c.current!.items.first.override, false);
        expect(status, findsNothing);
        expect(find.text('수동 수정 1개'), findsOneWidget);
      },
    );

    testWidgets('mark wrong item right', (tester) async {
      final c = await open(tester);
      await tester.tap(find.text('2번'));
      await tester.pumpAndSettle();
      await press(tester, '정답으로');
      expect(c.current!.items.last.override, true);
      expect(c.current!.score, 100);
      expect(find.text('모두 정답'), findsOneWidget);
    });

    testWidgets('undo restores one correction or one batch, then hides', (
      tester,
    ) async {
      final c = await open(tester, items: wrongItems);
      expect(correctionAction('되돌리기'), findsNothing);
      await press(tester, '3번');
      await press(tester, '정답으로');
      await press(tester, '5번');
      await press(tester, '정답으로');
      expect(correctionAction('되돌리기'), findsOneWidget);
      expect(find.byIcon(Icons.undo), findsOneWidget);
      await press(tester, '되돌리기');
      expect(c.current!.items.map((item) => item.override), [true, null]);
      expect(correctionAction('되돌리기'), findsNothing);

      await press(tester, '모두 되돌리기');
      await press(tester, '3번');
      await press(tester, '5번');
      await press(tester, '정답으로');
      expect(c.current!.items.map((item) => item.override), [true, true]);
      await press(tester, '되돌리기');
      expect(c.current!.items.map((item) => item.override), [null, null]);
      expect(correctionAction('되돌리기'), findsNothing);
    });

    for (final selectOne in [false, true]) {
      testWidgets('reset all overrides with selection = $selectOne', (
        tester,
      ) async {
        final provider = HeldGrader();
        final c = await open(
          tester,
          provider: provider,
          items: wrongItems.map((item) => item.corrected(true)).toList(),
        );
        expect(c.current!.score, 100);
        expect(correctionAction('되돌리기'), findsNothing);
        expect(correctionAction('모두 되돌리기'), findsOneWidget);
        expect(find.text('수동 수정 2개'), findsOneWidget);
        expect(find.byIcon(Icons.restart_alt), findsOneWidget);
        if (selectOne) {
          await press(tester, '정답 2');
          await press(tester, '3번');
          expect(find.text('1개 선택됨'), findsOneWidget);
          expect(find.text('자동 판정'), findsOneWidget);
        }
        await press(tester, '모두 되돌리기');
        expect(c.current!.items.map((item) => item.override), [null, null]);
        expect(c.results.single.items.map((item) => item.override), [
          null,
          null,
        ]);
        expect(c.current!.score, 0);
        expect(
          find.descendant(
            of: find.ancestor(
              of: find.text('O 정답'),
              matching: find.byType(Panel),
            ),
            matching: find.text('0'),
          ),
          findsOneWidget,
        );
        expect(correctionAction('모두 되돌리기'), findsNothing);
        expect(provider.started, isFalse);
      });
    }

    testWidgets('correction bar fits 360dp and labels every action', (
      tester,
    ) async {
      final c = await open(
        tester,
        items: [
          ...wrongItems,
          const GradeItem(
            index: 7,
            expected: 'cat',
            read: 'cat',
            automaticCorrect: true,
            override: false,
          ),
        ],
      );
      tester.view.physicalSize = const Size(360, 740);
      await tester.pumpAndSettle();
      // No selection: the bar states why it is there.
      expect(find.text('수동 수정 1개'), findsOneWidget);
      expect(find.textContaining('선택됨'), findsNothing);
      await press(tester, '3번');
      await press(tester, '정답으로');
      expect(c.current!.items[0].override, isTrue);
      expect(find.text('수동 수정 2개'), findsOneWidget);
      await press(tester, '5번');
      expect(find.text('수동 수정 2개'), findsNothing);
      final bar = find.ancestor(
        of: find.text('1개 선택됨'),
        matching: find.byType(Wrap),
      );
      final labels = ['1개 선택됨', '정답으로', '오답으로', '자동 판정', '되돌리기', '모두 되돌리기'];
      final rects = [
        for (final label in labels)
          tester.getRect(
            label.endsWith('선택됨')
                ? find.text(label)
                : find.ancestor(
                    of: find.descendant(of: bar, matching: find.text(label)),
                    matching: find.byWidgetPredicate(
                      (w) => w is ButtonStyleButton,
                    ),
                  ),
          ),
      ];
      final barRect = tester.getRect(bar);
      for (var i = 0; i < rects.length; i++) {
        expect(barRect.contains(rects[i].topLeft), isTrue, reason: labels[i]);
        expect(rects[i].right, lessThanOrEqualTo(360), reason: labels[i]);
        for (var j = i + 1; j < rects.length; j++) {
          // Touching rects would mean buttons pressed against each other.
          expect(
            rects[i].inflate(2).overlaps(rects[j]),
            isFalse,
            reason: '${labels[i]} / ${labels[j]}',
          );
        }
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('correction bar background spans a wide window', (
      tester,
    ) async {
      await open(tester, items: wrongItems);
      tester.view.physicalSize = const Size(1600, 900);
      await tester.pumpAndSettle();
      await press(tester, '3번');
      final bar = find
          .ancestor(of: find.text('1개 선택됨'), matching: find.byType(Material))
          .first;
      // Edge to edge of the result pane (beside the navigation rail),
      // not just the 1200-wide content column.
      final pane = tester.getRect(find.byType(ResultScreen));
      expect(pane.width, greaterThan(1200 + 64));
      expect(tester.getRect(bar).left, pane.left);
      expect(tester.getRect(bar).right, pane.right);
      // The actions start exactly where the centered content column starts.
      final contentLeft = pane.left + (pane.width - 760) / 2;
      final questions = find
          .ancestor(of: find.text('오답 2'), matching: find.byType(Panel))
          .last;
      expect(tester.getRect(questions).left, contentLeft);
      expect(tester.getTopLeft(find.text('1개 선택됨')).dx, contentLeft);
      expect(tester.takeException(), isNull);
    });
  });
  testWidgets(
    'grading list groups answers by exam with one key link per exam',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('wordmark-saved');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(430, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(MemoryStore(dir), draftStore: MemoryDraftStore());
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
      expect(find.widgetWithText(ChoiceChip, '전체 3'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '확인 전 1'), findsOneWidget);
      await tester.tap(find.text('더보기'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(MenuItemButton, '미연결 1'), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Day 1'));
      await tester.pumpAndSettle();
      expect(find.text('전체 채점 1'), findsNothing);
      expect(find.text('1건 채점'), findsOneWidget);
      expect(find.text('서연'), findsOneWidget);
      expect(find.text('결과'), findsOneWidget);
      expect(find.text('2명'), findsOneWidget);
      await tester.tap(find.text('시험 목록'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Day 2'));
      await tester.pumpAndSettle();
      expect(find.text('민수'), findsOneWidget);
      expect(find.text('서연'), findsNothing);
      await tester.tap(find.text('시험 목록'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('더보기'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, '미연결 1'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(ChoiceChip, '미연결 1'),
        findsOneWidget,
        reason: 'chip shows it',
      );
      expect(
        find.byKey(const ValueKey(('submission', 'Day 2', '민수', 1))),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey(('submission', 'Day 1', '서연', 1))),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'student attempts show in one row with dropdown and keep selection when switching exams',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('student-attempts');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(1300, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(MemoryStore(dir), draftStore: MemoryDraftStore());
      await tester.runAsync(() async {
        await c.saveSubmission('Day 1', '민수', [
          Uint8List.fromList([1]),
        ]);
        await c.saveSubmission('Day 1', '민수', [
          Uint8List.fromList([2]),
        ]);
        await c.saveSubmission('Day 1', '서연', [
          Uint8List.fromList([3]),
        ]);
        await c.saveSubmission('Day 2', '민수', [
          Uint8List.fromList([4]),
        ]);
      });
      c.gradingView = true;
      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      final first = find.byKey(
        const ValueKey(('submission', 'Day 1', '민수', 1)),
      );
      final second = find.byKey(
        const ValueKey(('submission', 'Day 1', '민수', 2)),
      );
      expect(find.text('민수'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey(('exam', 'Day 1'))));
      await tester.pumpAndSettle();
      expect(second, findsOneWidget);
      expect(find.text('2명'), findsOneWidget);
      await tester.tap(find.text('2회차'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1회차'));
      await tester.pumpAndSettle();
      expect(first, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey(('exam', 'Day 2'))));
      await tester.pumpAndSettle();
      expect(first, findsNothing);
      expect(
        find.byKey(const ValueKey(('submission', 'Day 2', '민수', 1))),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey(('exam', 'Day 1'))));
      await tester.pumpAndSettle();
      expect(first, findsOneWidget);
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
      final c = AppController(MemoryStore(dir), draftStore: MemoryDraftStore());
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
    final c = AppController(MemoryStore(dir), draftStore: MemoryDraftStore());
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
    expect(find.text('텍스트로 직접 입력'), findsNothing);
    await tester.enterText(find.byType(TextField).at(0), 'Day 4');
    await tester.pump();
    expect(find.text('새 문제'), findsOneWidget);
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
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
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
    await tester.tap(
      find.byKey(const ValueKey(('submission', 'Day 1', '민수', 1))),
    );
    for (var i = 0; i < 200 && find.text('변경 저장').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.text('사진 편집 · 민수 · 1회차'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1페이지'))
          .selected,
      isTrue,
    );
    expect(find.text('전체 자동 자르기'), findsOneWidget);
    expect(find.text('자동 자르기'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).enabled,
      isFalse,
    );
    await tester.tap(find.text('1페이지 삭제'));
    await tester.pump();
    expect(tester.widget<ChoiceChip>(find.byType(ChoiceChip)).selected, isTrue);
    for (final label in ['앞으로 옮기기', '뒤로 옮기기']) {
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, label))
            .onPressed,
        isNull,
      );
    }
    expect(find.text('전체 자동 자르기'), findsOneWidget);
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
    expect(
      find.byKey(const ValueKey(('submission', 'Day 1', '민수', 1))),
      findsOneWidget,
    );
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
      draftStore: MemoryDraftStore(),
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

    await tester.tap(find.byKey(const ValueKey(('exam', 'Day 1'))));
    await tester.pumpAndSettle();
    await tester.tap(check('Day 1 전체 선택'));
    await tester.pump();
    expect(find.text('선택 채점 3'), findsOneWidget);
    await tester.tap(check('나 선택'));
    await tester.tap(find.byKey(const ValueKey(('exam', 'Day 2'))));
    await tester.pumpAndSettle();
    await tester.tap(check('라 선택'));
    await tester.tap(find.byKey(const ValueKey(('exam', 'Day 1'))));
    await tester.pumpAndSettle();

    await tester.pump();
    expect(find.text('선택 채점 2'), findsOneWidget, reason: '라 has no key');
    expect(find.text('선택 삭제 3'), findsOneWidget);
    expect(box('Day 1 전체 선택').value, isNull, reason: 'partly chosen');

    Future<void> waitIdle() async {
      for (
        var i = 0;
        i < 300 && (c.busy || c.submissions.any((s) => c.isGrading(s.id)));
        i++
      ) {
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
    // Sending keeps the list open; 라 had no key and stays checked.
    expect(find.text('선택 채점 0'), findsOneWidget);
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
    // Only checked answers with a result go into the CSV.
    expect(find.text('CSV 추출 1'), findsOneWidget);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.tap(find.text('CSV 추출 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('클립보드에 복사'));
    await tester.pumpAndSettle();
    expect(copied, contains('"가"'));
    expect(copied, isNot(contains('"나"')));
    expect(find.text('채점 결과 1건 복사됨'), findsOneWidget);
    await tester.tap(find.text('선택 삭제 2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('채점 결과 1건도 함께 삭제합니다'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pump();
    await waitIdle();
    expect(c.submissions.map((s) => s.student).toSet(), {'다'});
    expect(c.results.map((r) => r.student).toSet(), {'다'});
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'graded records can be deleted from grading list and result screen',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('wordmark-del-history');
      addTearDown(() => dir.deleteSync(recursive: true));
      tester.view.physicalSize = const Size(430, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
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
      await tester.tap(find.byKey(const ValueKey(('exam', 'Day 1'))));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('더 보기').first);
      await tester.pumpAndSettle();
      expect(find.text('삭제'), findsOneWidget);
      await tester.tap(find.text('삭제'));
      await tester.pumpAndSettle();
      expect(find.textContaining('채점 결과와 사진 1장도 함께 삭제합니다'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pump();
      await waitIdle();
      expect(c.results.length, 3);
      expect(c.submissions.length, 3);

      // 2. Bulk-delete checked items from the grading list.
      await tester.tap(find.bySemanticsLabel('${c.submissions[0].student} 선택'));
      await tester.tap(find.bySemanticsLabel('${c.submissions[1].student} 선택'));
      await tester.pump();
      await tester.tap(find.text('선택 삭제 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pump();
      await waitIdle();
      expect(c.results.length, 1);
      expect(c.submissions.length, 1);

      // 3. Open the last record and delete it from the result screen,
      // which returns to the grading list.
      await tester.tap(find.text('결과'));
      await tester.pumpAndSettle();
      // 결과 삭제 sits in the heading's menu, not under the questions.
      expect(find.text('결과 삭제'), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(ResultScreen),
          matching: find.byTooltip('더 보기'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('결과 삭제'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '삭제'));
      await tester.pump();
      await waitIdle();
      expect(c.results, isEmpty);
      expect(c.submissions, isEmpty);
      expect(c.current, isNull);
      expect(c.gradingView, isTrue);
      expect(find.text('등록된 답안 없음'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

/// Puts [r] in the grading list as a graded submission, shown on open, so
/// the test can open it with the list's 결과 button.
void showResult(AppController c, GradeResult r) {
  c.submissions = [
    Submission(
      id: r.id,
      exam: r.exam,
      student: r.student,
      attempt: 1,
      imagePaths: r.imagePaths,
      savedAt: r.date,
    ),
  ];
  c.results = [r];
  c.gradingListExam = r.exam;
  c.gradingListDetail = true;
  c.gradingView = true;
}
