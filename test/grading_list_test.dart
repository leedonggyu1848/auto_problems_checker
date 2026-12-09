import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/domain/grading_status.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/grading_list.dart';

class HeldGrader extends VlmProvider {
  final calls = <Completer<String>>[];
  @override
  Future<String> readStudent(
    ApiConfig config,
    List<Uint8List> pages,
    Map<String, dynamic> reference,
  ) {
    final response = Completer<String>();
    calls.add(response);
    return response.future;
  }
}

void main() {
  test('elapsed time reads in seconds, minutes and hours', () {
    expect(elapsedLabel(const Duration(seconds: 7)), '7초');
    expect(elapsedLabel(const Duration(minutes: 1, seconds: 20)), '1분 20초');
    expect(elapsedLabel(const Duration(hours: 1, minutes: 5)), '1시간 5분');
  });

  testWidgets('selection keeps filters above the bulk actions', (tester) async {
    final controller = AppController(LocalStore(Directory.systemTemp))
      ..submissions = [
        Submission(
          id: 'one',
          exam: 'Exam',
          student: 'Student',
          attempt: 1,
          imagePaths: const [],
          savedAt: DateTime(2026),
        ),
      ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GradingList(
              controller: controller,
              onResult: () {},
              onSettings: () {},
              onEdit: (_) {},
            ),
          ),
        ),
      ),
    );
    final chips = find.byType(ChoiceChip);
    List<Offset> chipPositions() => [
      for (var i = 0; i < chips.evaluate().length; i++)
        tester.getTopLeft(chips.at(i)),
    ];
    final positions = chipPositions();
    expect(
      tester.getBottomLeft(find.text('API 미연결')).dy,
      lessThan(tester.getTopLeft(find.text('학생 이름 검색')).dy),
    );
    expect(
      tester.getBottomLeft(find.widgetWithText(InputChip, '날짜')).dy,
      lessThan(tester.getTopLeft(find.text('전체 채점 0')).dy),
    );
    expect(
      tester.getBottomLeft(chips.last).dy,
      lessThan(tester.getTopLeft(find.text('전체 채점 0')).dy),
    );
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(chipPositions(), positions);
    expect(
      tester.getBottomLeft(chips.last).dy,
      lessThan(tester.getTopLeft(find.text('선택 삭제 1')).dy),
    );
  });

  testWidgets(
    'filters split not requested from queued and rows show sending time',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = HeldGrader();
      late Directory root;
      late AppController c;
      late List<Submission> queued;
      var now = DateTime(2026, 12, 4, 9);
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('grading-list');
        c = AppController(LocalStore(root), provider: provider)
          ..config = const ApiConfig(Vendor.openai, 'vision', 'test')
          ..clock = () => now;
        await c.addKey('Exam', keyItems({1: 'apple'}));
        final photo = Uint8List.fromList(
          img.encodeJpg(img.Image(width: 10, height: 10)),
        );
        Future<Submission> save(String exam, String student) =>
            c.saveSubmission(exam, student, [photo]);
        final graded = await save('Exam', 'Graded');
        final failed = await save('Exam', 'Failed');
        await save('Exam', 'Fresh');
        await save('Other', 'Unlinked');
        queued = [
          for (final name in ['Q1', 'Q2', 'Q3']) await save('Exam', name),
        ];
        await c.saveResult(
          GradeResult(
            id: graded.id,
            exam: 'Exam',
            student: 'Graded',
            imagePaths: graded.imagePaths,
            date: now,
            items: const [
              GradeItem(
                index: 1,
                expected: 'apple',
                read: 'apple',
                automaticCorrect: true,
              ),
            ],
          ),
          select: false,
        );
        c.submissions = [
          for (final s in c.submissions)
            s.id == failed.id ? s.copyWith(error: () => '사진을 읽지 못했습니다.') : s,
        ];
      });
      addTearDown(() => root.deleteSync(recursive: true));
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
      expect(find.text('채점 전 4'), findsOneWidget);
      expect(find.text('확인 전 1'), findsOneWidget);
      expect(find.textContaining('채점 전 · 사진 1장'), findsNWidgets(4));

      late Future<void> grading;
      await tester.runAsync(() async {
        grading = c
            .gradeSubmissions([for (final s in queued) s.id])
            .then((_) {}, onError: (_) {});
        for (var i = 0; i < 200 && provider.calls.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(provider.calls, hasLength(2));
      now = now.add(const Duration(minutes: 1, seconds: 20));
      await tester.pump(const Duration(seconds: 1));

      for (final label in ['전체 7', '채점 전 1', '확인 전 1', '더보기']) {
        expect(
          find.widgetWithText(ChoiceChip, label),
          findsOneWidget,
          reason: label,
        );
      }
      expect(find.widgetWithText(ChoiceChip, '전송 중 2'), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, '더보기'));
      await tester.pumpAndSettle();
      for (final label in ['전송 대기 1', '전송 중 2', '미연결 1', '실패 1', '확인 완료 0']) {
        expect(
          find.widgetWithText(MenuItemButton, label),
          findsOneWidget,
          reason: label,
        );
      }
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      expect(
        find.text('채점 진행 0/3 · 전송 대기 1 · 전송 중 2 · 완료 0 · 실패 0'),
        findsOneWidget,
      );
      expect(find.textContaining('전송 중 · 1분 20초 · 사진 1장'), findsNWidgets(2));
      expect(find.textContaining('전송 대기 · 사진 1장'), findsOneWidget);
      expect(find.textContaining('채점 전 · 사진 1장'), findsOneWidget);

      // The timer refreshes the sending time without other changes.
      now = now.add(const Duration(seconds: 5));
      // The ticker may run on real or fake time, depending on where the
      // sending notification came from; let both pass a second.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1100)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('전송 중 · 1분 25초'), findsNWidgets(2));

      await tester.tap(find.widgetWithText(ChoiceChip, '더보기'));
      await tester.pump();
      await tester.tap(find.widgetWithText(MenuItemButton, '전송 대기 1'));
      // The menu runs its action after closing.
      await tester.pump();
      await tester.pump();
      // The more chip names the filter picked from it.
      expect(find.widgetWithText(ChoiceChip, '전송 대기 1'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '더보기'), findsNothing);
      expect(find.textContaining('전송 대기 · 사진 1장'), findsOneWidget);
      expect(find.textContaining('전송 중 ·'), findsNothing);
      expect(find.textContaining('채점 전 ·'), findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, '채점 전 1'));
      await tester.pump();
      expect(find.textContaining('채점 전 · 사진 1장'), findsOneWidget);
      expect(find.textContaining('전송 대기 ·'), findsNothing);

      await tester.runAsync(() async {
        for (var i = 0; i < 3; i++) {
          for (var j = 0; j < 200 && provider.calls.length <= i; j++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          provider.calls[i].complete('{"ok":[1],"wrong":[]}');
        }
        await grading;
      });
      await tester.pump();
      expect(c.gradingCount(GradingStatus.completed), 3);
      expect(find.widgetWithText(ChoiceChip, '더보기'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '확인 전 4'));
      await tester.pump();
      expect(find.textContaining('100점 · 확인 전'), findsNWidgets(4));
      expect(find.textContaining('전송 중 ·'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tapping a graded row opens its result while ungraded and failed rows open photo edit',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = HeldGrader();
      late Directory root;
      late AppController c;
      late Submission unchecked,
          checked,
          fresh,
          unlinked,
          failed,
          regradeFailed;
      late Submission sending;
      final now = DateTime(2026, 12, 4, 9);
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('grading-list-tap');
        c = AppController(LocalStore(root), provider: provider)
          ..config = const ApiConfig(Vendor.openai, 'vision', 'test')
          ..clock = () => now;
        await c.addKey('Exam', keyItems({1: 'apple'}));
        final photo = Uint8List.fromList(
          img.encodeJpg(img.Image(width: 10, height: 10)),
        );
        Future<Submission> save(String exam, String student) =>
            c.saveSubmission(exam, student, [photo]);
        unchecked = await save('Exam', 'Unchecked');
        checked = await save('Exam', 'Checked');
        fresh = await save('Exam', 'Fresh');
        unlinked = await save('Other', 'Unlinked');
        failed = await save('Exam', 'Failed');
        regradeFailed = await save('Exam', 'RegradeFailed');
        sending = await save('Exam', 'Sending');
        Future<void> saveResult(Submission s, {bool isChecked = false}) =>
            c.saveResult(
              GradeResult(
                id: s.id,
                exam: s.exam,
                student: s.student,
                imagePaths: s.imagePaths,
                date: now,
                checked: isChecked,
                items: const [
                  GradeItem(
                    index: 1,
                    expected: 'apple',
                    read: 'apple',
                    automaticCorrect: true,
                  ),
                ],
              ),
              select: false,
            );
        await saveResult(unchecked);
        await saveResult(checked, isChecked: true);
        await saveResult(regradeFailed);
        c.submissions = [
          for (final s in c.submissions)
            if (s.id == failed.id || s.id == regradeFailed.id)
              s.copyWith(error: () => '사진을 읽지 못했습니다.')
            else
              s,
        ];
      });
      addTearDown(() => root.deleteSync(recursive: true));

      final openedResults = <String?>[];
      final editedIds = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (context, _) => GradingList(
                  controller: c,
                  onResult: () => openedResults.add(c.current?.id),
                  onSettings: () {},
                  onEdit: (s) => editedIds.add(s.id),
                ),
              ),
            ),
          ),
        ),
      );

      Finder rowOf(Submission s) =>
          find.byKey(ValueKey(('submission', s.exam, s.student, s.attempt)));

      // Graded (unchecked and checked) rows open the grading result.
      await tester.tap(rowOf(unchecked));
      await tester.pump();
      expect(openedResults, [unchecked.id]);
      expect(editedIds, isEmpty);

      await tester.tap(rowOf(checked));
      await tester.pump();
      expect(openedResults, [unchecked.id, checked.id]);
      expect(editedIds, isEmpty);

      // Photo edit remains accessible from the overflow menu on graded rows.
      await tester.tap(
        find.descendant(of: rowOf(unchecked), matching: find.byTooltip('더 보기')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('사진 편집'));
      await tester.pumpAndSettle();
      expect(editedIds, [unchecked.id]);
      expect(openedResults, [unchecked.id, checked.id]);

      // Not requested, unlinked, and failed rows open photo edit.
      for (final s in [fresh, unlinked, failed, regradeFailed]) {
        editedIds.clear();
        openedResults.clear();
        await tester.tap(rowOf(s));
        await tester.pump();
        expect(editedIds, [s.id], reason: s.student);
        expect(openedResults, isEmpty, reason: s.student);
      }

      // A failed regrade row still lets the user open its prior result via the button.
      await tester.tap(
        find.descendant(of: rowOf(regradeFailed), matching: find.text('결과')),
      );
      await tester.pump();
      expect(openedResults, [regradeFailed.id]);

      // A submission currently being graded ignores row taps.
      late Future<void> grading;
      await tester.runAsync(() async {
        grading = c
            .gradeSubmissions([sending.id])
            .then((_) {}, onError: (_) {});
        for (var i = 0; i < 200 && provider.calls.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump();
      editedIds.clear();
      openedResults.clear();
      await tester.tap(rowOf(sending));
      await tester.pump();
      expect(editedIds, isEmpty);
      expect(openedResults, isEmpty);

      await tester.runAsync(() async {
        provider.calls.single.complete('{"ok":[1],"wrong":[]}');
        await grading;
      });
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'every submission status uses a distinct icon shape with a status tooltip',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = HeldGrader();
      late Directory root;
      late AppController c;
      late Submission notRequested,
          unlinked,
          failed,
          unchecked,
          checked,
          sending1,
          sending2,
          queued;
      final now = DateTime(2026, 12, 4, 9);
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('grading-list-icons');
        c = AppController(LocalStore(root), provider: provider)
          ..config = const ApiConfig(Vendor.openai, 'vision', 'test')
          ..clock = () => now;
        await c.addKey('Exam', keyItems({1: 'apple'}));
        final photo = Uint8List.fromList(
          img.encodeJpg(img.Image(width: 10, height: 10)),
        );
        Future<Submission> save(String exam, String student) =>
            c.saveSubmission(exam, student, [photo]);
        notRequested = await save('Exam', 'NotRequested');
        unlinked = await save('Other', 'Unlinked');
        failed = await save('Exam', 'Failed');
        unchecked = await save('Exam', 'Unchecked');
        checked = await save('Exam', 'Checked');
        sending1 = await save('Exam', 'Sending1');
        sending2 = await save('Exam', 'Sending2');
        queued = await save('Exam', 'Queued');
        Future<void> saveResult(Submission s, {bool isChecked = false}) =>
            c.saveResult(
              GradeResult(
                id: s.id,
                exam: s.exam,
                student: s.student,
                imagePaths: s.imagePaths,
                date: now,
                checked: isChecked,
                items: const [
                  GradeItem(
                    index: 1,
                    expected: 'apple',
                    read: 'apple',
                    automaticCorrect: true,
                  ),
                ],
              ),
              select: false,
            );
        await saveResult(unchecked);
        await saveResult(checked, isChecked: true);
        c.submissions = [
          for (final s in c.submissions)
            s.id == failed.id ? s.copyWith(error: () => '사진을 읽지 못했습니다.') : s,
        ];
      });
      addTearDown(() => root.deleteSync(recursive: true));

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

      late Future<void> grading;
      await tester.runAsync(() async {
        grading = c
            .gradeSubmissions([sending1.id, sending2.id, queued.id])
            .then((_) {}, onError: (_) {});
        for (var i = 0; i < 200 && provider.calls.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(provider.calls, hasLength(2));
      await tester.pump();

      (IconData, String) statusVisualOf(Submission s) {
        final tile = tester.widget<ListTile>(
          find.byKey(ValueKey(('submission', s.exam, s.student, s.attempt))),
        );
        final leading = tile.leading! as Row;
        final tooltip = leading.children.whereType<Tooltip>().single;
        final icon = tooltip.child! as Icon;
        expect(icon.semanticLabel, tooltip.message);
        return (icon.icon!, tooltip.message!);
      }

      final byStatus = <GradingListFilter, (IconData, String)>{
        GradingListFilter.notRequested: statusVisualOf(notRequested),
        GradingListFilter.queued: statusVisualOf(queued),
        GradingListFilter.sending: statusVisualOf(sending1),
        GradingListFilter.unlinked: statusVisualOf(unlinked),
        GradingListFilter.failed: statusVisualOf(failed),
        GradingListFilter.unchecked: statusVisualOf(unchecked),
        GradingListFilter.checked: statusVisualOf(checked),
      };

      expect(byStatus[GradingListFilter.notRequested], (
        Icons.description_outlined,
        '채점 전',
      ));
      expect(byStatus[GradingListFilter.queued], (Icons.schedule, '전송 대기'));
      expect(byStatus[GradingListFilter.sending]!.$1, Icons.hourglass_top);
      expect(byStatus[GradingListFilter.sending]!.$2, startsWith('전송 중'));
      expect(byStatus[GradingListFilter.unlinked], (Icons.link_off, '미연결'));
      expect(byStatus[GradingListFilter.failed], (Icons.error_outline, '실패'));
      expect(byStatus[GradingListFilter.unchecked], (
        Icons.rate_review_outlined,
        '100점 · 확인 전',
      ));
      expect(byStatus[GradingListFilter.checked], (
        Icons.check_circle,
        '100점 · 확인 완료',
      ));

      // All 7 statuses have strictly distinct icon shapes.
      final icons = byStatus.values.map((v) => v.$1).toSet();
      expect(icons, hasLength(7));
      expect(
        byStatus[GradingListFilter.notRequested]!.$1,
        isNot(byStatus[GradingListFilter.queued]!.$1),
      );

      await tester.runAsync(() async {
        for (var i = 0; i < 3; i++) {
          for (var j = 0; j < 200 && provider.calls.length <= i; j++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          provider.calls[i].complete('{"ok":[1],"wrong":[]}');
        }
        await grading;
      });
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('student row shows short attempt count only while collapsed', (
    tester,
  ) async {
    final controller = AppController(LocalStore(Directory.systemTemp))
      ..submissions = [
        Submission(
          id: 'm1',
          exam: 'Day 1',
          student: '민수',
          attempt: 1,
          imagePaths: const [],
          savedAt: DateTime(2026),
        ),
        Submission(
          id: 'm2',
          exam: 'Day 1',
          student: '민수',
          attempt: 2,
          imagePaths: const [],
          savedAt: DateTime(2026),
        ),
        Submission(
          id: 's1',
          exam: 'Day 1',
          student: '서연',
          attempt: 1,
          imagePaths: const [],
          savedAt: DateTime(2026),
        ),
      ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GradingList(
              controller: controller,
              onResult: () {},
              onSettings: () {},
              onEdit: (_) {},
            ),
          ),
        ),
      ),
    );

    Finder headerOf(String student) =>
        find.ancestor(of: find.text(student), matching: find.byType(InkWell));

    List<String> headerTexts(String student) => [
      for (final t in tester.widgetList<Text>(
        find.descendant(of: headerOf(student), matching: find.byType(Text)),
      ))
        t.data!,
    ];

    // Expanded: student header displays only the student name.
    expect(headerTexts('민수'), ['민수']);
    expect(headerTexts('서연'), ['서연']);
    expect(find.text('1회차 · 2회차'), findsNothing);
    expect(find.text('2회'), findsNothing);
    expect(find.text('1회'), findsNothing);

    // Collapse 민수 (2 attempts): shows "2회" next to the name.
    await tester.tap(find.byTooltip('민수 회차 접기'));
    await tester.pumpAndSettle();
    expect(headerTexts('민수'), ['민수', '2회']);
    expect(headerTexts('서연'), ['서연']);
    expect(
      tester.getCenter(find.text('2회')).dy,
      moreOrLessEquals(tester.getCenter(find.text('민수')).dy, epsilon: 4),
    );

    // Collapse 서연 (1 attempt): shows "1회" next to the name.
    await tester.tap(find.byTooltip('서연 회차 접기'));
    await tester.pumpAndSettle();
    expect(headerTexts('서연'), ['서연', '1회']);

    // Re-expand 민수: returns to showing only the student name.
    await tester.tap(find.byTooltip('민수 회차 펼치기'));
    await tester.pumpAndSettle();
    expect(headerTexts('민수'), ['민수']);
    expect(headerTexts('서연'), ['서연', '1회']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'long student names differing only at the end stay fully visible at 360dp',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const first = 'ChristopherAlexanderMontgomery01';
      const second = 'ChristopherAlexanderMontgomery02';
      final controller = AppController(LocalStore(Directory.systemTemp))
        ..submissions = [
          Submission(
            id: 'a1',
            exam: 'Day 1',
            student: first,
            attempt: 1,
            imagePaths: const [],
            savedAt: DateTime(2026),
          ),
          Submission(
            id: 'a2',
            exam: 'Day 1',
            student: first,
            attempt: 2,
            imagePaths: const [],
            savedAt: DateTime(2026),
          ),
          Submission(
            id: 'b1',
            exam: 'Day 1',
            student: second,
            attempt: 1,
            imagePaths: const [],
            savedAt: DateTime(2026),
          ),
        ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: GradingList(
                controller: controller,
                onResult: () {},
                onSettings: () {},
                onEdit: (_) {},
              ),
            ),
          ),
        ),
      );

      void expectFullNameVisible(String name) {
        final finder = find.text(name);
        expect(finder, findsOneWidget);
        final text = tester.widget<Text>(finder);
        expect(text.overflow, isNot(TextOverflow.ellipsis));
        final paragraph = tester.renderObject<RenderParagraph>(finder);
        expect(paragraph.didExceedMaxLines, isFalse, reason: name);
        final suffixBoxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: name.length - 2, extentOffset: name.length),
        );
        expect(suffixBoxes, isNotEmpty, reason: name);
        final origin = tester.getTopLeft(finder);
        for (final box in suffixBoxes) {
          expect(box.right, greaterThan(box.left), reason: name);
          expect(origin.dx + box.right, lessThanOrEqualTo(360), reason: name);
          expect(box.bottom, lessThanOrEqualTo(paragraph.size.height + 0.5));
        }
      }

      // Expanded: both long names wrap cleanly so their trailing digits show.
      expectFullNameVisible(first);
      expectFullNameVisible(second);
      expect(find.text('2회'), findsNothing);
      expect(find.text('1회'), findsNothing);

      // Collapsed: both long names remain untruncated and show their counts.
      await tester.ensureVisible(find.byTooltip('$first 회차 접기'));
      await tester.tap(find.byTooltip('$first 회차 접기'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('$second 회차 접기'));
      await tester.tap(find.byTooltip('$second 회차 접기'));
      await tester.pumpAndSettle();

      expectFullNameVisible(first);
      expectFullNameVisible(second);
      expect(find.text('2회'), findsOneWidget);
      expect(find.text('1회'), findsOneWidget);
      expect(tester.getTopRight(find.text('2회')).dx, lessThanOrEqualTo(360));
      expect(tester.getTopRight(find.text('1회')).dx, lessThanOrEqualTo(360));
      expect(tester.takeException(), isNull);
    },
  );

  test('submission state preserves priority across re-sends, failures, results, and key links', () async {
    expect({
      for (final f in GradingListFilter.values)
        if (f.status != null) f.status!,
    }, SubmissionStatus.values.toSet());
    for (final status in SubmissionStatus.values) {
      expect(GradingListFilter.all.matches(status), isTrue);
      final matching = [
        for (final f in GradingListFilter.values)
          if (f != GradingListFilter.all && f.matches(status)) f,
      ];
      expect(matching.single.status, status);
      expect(matching.single.label, status.label);
    }

    final root = await Directory.systemTemp.createTemp('status-priority');
    addTearDown(() => root.deleteSync(recursive: true));
    final provider = HeldGrader();
    final now = DateTime(2026, 12, 4, 9);
    final c = AppController(LocalStore(root), provider: provider)
      ..config = const ApiConfig(Vendor.openai, 'vision', 'test')
      ..clock = () => now;
    await c.addKey('Exam', keyItems({1: 'apple'}));
    final photo = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 10, height: 10)),
    );
    final a = await c.saveSubmission('Exam', 'A', [photo]);
    final b = await c.saveSubmission('Exam', 'B', [photo]);
    final d = await c.saveSubmission('Exam', 'D', [photo]);
    final unlinked = await c.saveSubmission('Other', 'U', [photo]);

    Submission current(Submission s) =>
        c.submissions.firstWhere((item) => item.id == s.id);

    expect(c.submissionState(current(a)).status, SubmissionStatus.notRequested);
    expect(
      c.submissionState(current(unlinked)).status,
      SubmissionStatus.unlinked,
    );

    Future<void> putResult(Submission s, {required bool checked}) =>
        c.saveResult(
          GradeResult(
            id: s.id,
            exam: s.exam,
            student: s.student,
            imagePaths: s.imagePaths,
            date: now,
            checked: checked,
            items: const [
              GradeItem(
                index: 1,
                expected: 'apple',
                read: 'apple',
                automaticCorrect: true,
              ),
            ],
          ),
          select: false,
        );

    await putResult(a, checked: false);
    await putResult(b, checked: true);
    await putResult(d, checked: true);
    expect(c.submissionState(current(a)).status, SubmissionStatus.unchecked);
    expect(c.submissionState(current(b)).status, SubmissionStatus.checked);

    // Graded status wins over a later unlinked key.
    await c.linkExamKey('Exam', null);
    expect(c.submissionState(current(a)).status, SubmissionStatus.unchecked);
    expect(c.submissionState(current(b)).status, SubmissionStatus.checked);
    await c.linkExamKey('Exam', c.keys.single.id);

    // Failure wins over a prior unchecked or checked result (and unlinked key).
    c.submissions = [
      for (final s in c.submissions)
        if (s.id == a.id || s.id == b.id || s.id == d.id)
          s.copyWith(error: () => '재전송 실패')
        else
          s,
    ];
    await c.linkExamKey('Exam', null);
    expect(c.submissionState(current(a)).status, SubmissionStatus.failed);
    expect(c.submissionState(current(b)).status, SubmissionStatus.failed);
    await c.linkExamKey('Exam', c.keys.single.id);

    // Active sending and queued statuses win over failure, prior result, and unlinking.
    final grading = c
        .gradeSubmissions([a.id, b.id, d.id])
        .then((_) {}, onError: (_) {});
    for (var i = 0; i < 200 && provider.calls.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await c.linkExamKey('Exam', null);
    expect(c.submissionState(current(a)).status, SubmissionStatus.sending);
    expect(c.submissionState(current(b)).status, SubmissionStatus.sending);
    expect(c.submissionState(current(d)).status, SubmissionStatus.queued);

    for (var i = 0; i < 3; i++) {
      for (var j = 0; j < 200 && provider.calls.length <= i; j++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      provider.calls[i].complete('{"ok":[1],"wrong":[]}');
    }
    await grading;
  });

  testWidgets(
    'filter counts match displayed rows including re-sending and failed re-sends of graded submissions',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 2800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final provider = HeldGrader();
      late Directory root;
      late AppController c;
      late Submission notRequested,
          unlinked,
          unchecked,
          checked,
          unlinkedChecked,
          failed,
          regradeFailedUnchecked,
          regradeFailedChecked,
          regradeSending,
          regradeSendingFromFailed,
          regradeQueued;
      final now = DateTime(2026, 12, 4, 9);

      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('grading-list-parity');
        c = AppController(LocalStore(root), provider: provider)
          ..config = const ApiConfig(Vendor.openai, 'vision', 'test')
          ..clock = () => now;
        await c.addKey('Exam', keyItems({1: 'apple'}));
        final photo = Uint8List.fromList(
          img.encodeJpg(img.Image(width: 10, height: 10)),
        );
        Future<Submission> save(String exam, String student) =>
            c.saveSubmission(exam, student, [photo]);

        notRequested = await save('Exam', 'NotRequested');
        unlinked = await save('Other', 'Unlinked');
        unchecked = await save('Exam', 'Unchecked');
        checked = await save('Exam', 'Checked');
        unlinkedChecked = await save('Other', 'UnlinkedChecked');
        failed = await save('Exam', 'Failed');
        regradeFailedUnchecked = await save('Exam', 'RegradeFailedUnchecked');
        regradeFailedChecked = await save('Exam', 'RegradeFailedChecked');
        regradeSending = await save('Exam', 'RegradeSending');
        regradeSendingFromFailed = await save(
          'Exam',
          'RegradeSendingFromFailed',
        );
        regradeQueued = await save('Exam', 'RegradeQueued');

        Future<void> putResult(Submission s, {bool isChecked = false}) =>
            c.saveResult(
              GradeResult(
                id: s.id,
                exam: s.exam,
                student: s.student,
                imagePaths: s.imagePaths,
                date: now,
                checked: isChecked,
                items: const [
                  GradeItem(
                    index: 1,
                    expected: 'apple',
                    read: 'apple',
                    automaticCorrect: true,
                  ),
                ],
              ),
              select: false,
            );

        await putResult(unchecked);
        await putResult(checked, isChecked: true);
        await putResult(unlinkedChecked, isChecked: true);
        await putResult(regradeFailedUnchecked);
        await putResult(regradeFailedChecked, isChecked: true);
        await putResult(regradeSending, isChecked: true);
        await putResult(regradeSendingFromFailed);
        await putResult(regradeQueued, isChecked: true);

        final errorIds = {
          failed.id,
          regradeFailedUnchecked.id,
          regradeFailedChecked.id,
          regradeSendingFromFailed.id,
          regradeQueued.id,
        };
        c.submissions = [
          for (final s in c.submissions)
            if (errorIds.contains(s.id))
              s.copyWith(error: () => '네트워크 오류로 재전송에 실패했습니다.')
            else
              s,
        ];
      });
      addTearDown(() => root.deleteSync(recursive: true));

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

      late Future<void> grading;
      await tester.runAsync(() async {
        grading = c
            .gradeSubmissions([
              regradeSending.id,
              regradeSendingFromFailed.id,
              regradeQueued.id,
            ])
            .then((_) {}, onError: (_) {});
        for (var i = 0; i < 200 && provider.calls.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      expect(provider.calls, hasLength(2));
      await tester.pump();

      final expectedByFilter = <GradingListFilter, Set<Submission>>{
        GradingListFilter.notRequested: {notRequested},
        GradingListFilter.queued: {regradeQueued},
        GradingListFilter.sending: {regradeSending, regradeSendingFromFailed},
        GradingListFilter.unlinked: {unlinked},
        GradingListFilter.failed: {
          failed,
          regradeFailedUnchecked,
          regradeFailedChecked,
        },
        GradingListFilter.unchecked: {unchecked},
        GradingListFilter.checked: {checked, unlinkedChecked},
      };
      final allExpected = {
        for (final group in expectedByFilter.values) ...group,
      };
      expect(allExpected, hasLength(11));

      Set<(String, String, String, int)> expectedKeys(
        Iterable<Submission> items,
      ) => {
        for (final s in items) ('submission', s.exam, s.student, s.attempt),
      };

      Set<(String, String, String, int)> visibleRowKeys() => {
        for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
          (tile.key! as ValueKey<(String, String, String, int)>).value,
      };

      Future<void> selectFilter(GradingListFilter target, int count) async {
        const primary = {
          GradingListFilter.all,
          GradingListFilter.notRequested,
          GradingListFilter.unchecked,
        };
        final label = '${target.label} $count';
        if (primary.contains(target)) {
          await tester.tap(find.widgetWithText(ChoiceChip, label));
          await tester.pump();
          await tester.pump();
          return;
        }
        final moreChip = find.byWidgetPredicate(
          (w) => w is ChoiceChip && w.tooltip == '다른 상태로 거르기',
        );
        await tester.tap(moreChip);
        await tester.pump();
        await tester.tap(find.widgetWithText(MenuItemButton, label));
        await tester.pump();
        await tester.pump();
      }

      // Check initial "all" count and row parity.
      expect(find.widgetWithText(ChoiceChip, '전체 11'), findsOneWidget);
      expect(visibleRowKeys(), expectedKeys(allExpected));

      // Verify row visuals for re-sent and failed-re-send graded submissions.
      ListTile tileOf(Submission s) => tester.widget<ListTile>(
        find.byKey(ValueKey(('submission', s.exam, s.student, s.attempt))),
      );
      Icon iconOf(Submission s) {
        final leading = tileOf(s).leading! as Row;
        final tooltip = leading.children.whereType<Tooltip>().single;
        return tooltip.child! as Icon;
      }

      expect(iconOf(regradeSending).icon, Icons.hourglass_top);
      expect(iconOf(regradeSending).semanticLabel, startsWith('전송 중'));
      expect(iconOf(regradeSendingFromFailed).icon, Icons.hourglass_top);
      expect(iconOf(regradeQueued).icon, Icons.schedule);
      expect(iconOf(regradeQueued).semanticLabel, '전송 대기');
      expect(iconOf(regradeFailedChecked).icon, Icons.error_outline);
      expect(iconOf(regradeFailedChecked).semanticLabel, '실패');
      expect(
        (tileOf(regradeFailedChecked).subtitle! as Text).data,
        '네트워크 오류로 재전송에 실패했습니다.',
      );
      // Prior results remain accessible via the trailing button even while re-sending or failed.
      for (final s in [
        regradeSending,
        regradeQueued,
        regradeFailedUnchecked,
        regradeFailedChecked,
      ]) {
        expect(
          find.descendant(
            of: find.byKey(
              ValueKey(('submission', s.exam, s.student, s.attempt)),
            ),
            matching: find.text('결과'),
          ),
          findsOneWidget,
          reason: s.student,
        );
      }

      // Select every status filter and verify chip/menu count == visible rows.
      for (final entry in expectedByFilter.entries) {
        await selectFilter(entry.key, entry.value.length);
        expect(
          find.byType(ListTile),
          findsNWidgets(entry.value.length),
          reason: entry.key.name,
        );
        expect(
          visibleRowKeys(),
          expectedKeys(entry.value),
          reason: entry.key.name,
        );
      }

      await selectFilter(GradingListFilter.all, allExpected.length);
      expect(visibleRowKeys(), expectedKeys(allExpected));

      await tester.runAsync(() async {
        for (var i = 0; i < 3; i++) {
          for (var j = 0; j < 200 && provider.calls.length <= i; j++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          provider.calls[i].complete('{"ok":[1],"wrong":[]}');
        }
        await grading;
      });
      await tester.pumpAndSettle();

      // Completed re-sends move from sending/queued to unchecked (1 + 3 = 4).
      await selectFilter(GradingListFilter.unchecked, 4);
      expect(
        visibleRowKeys(),
        expectedKeys({
          unchecked,
          regradeSending,
          regradeSendingFromFailed,
          regradeQueued,
        }),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
