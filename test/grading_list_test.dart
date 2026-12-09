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
import 'package:wordmark/ui/widgets.dart';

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
      lessThan(tester.getTopLeft(find.text('학생·시험 이름 검색')).dy),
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
      expect(find.widgetWithText(ChoiceChip, '채점 전 4'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '확인 전 1'), findsOneWidget);
      expect(find.text('채점 전'), findsNWidgets(4));
      expect(find.textContaining('사진 1장'), findsNothing);

      // Photo count is shown inside the row overflow menu.
      await tester.tap(find.byTooltip('더 보기').first);
      await tester.pumpAndSettle();
      expect(find.text('사진 보기 · 1장'), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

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
      expect(find.text('전송 중 · 1분 20초'), findsNWidgets(2));
      expect(find.text('전송 대기'), findsOneWidget);
      expect(find.text('채점 전'), findsOneWidget);

      // The timer refreshes the sending time without other changes.
      now = now.add(const Duration(seconds: 5));
      // The ticker may run on real or fake time, depending on where the
      // sending notification came from; let both pass a second.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1100)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('전송 중 · 1분 25초'), findsNWidgets(2));

      await tester.tap(find.widgetWithText(ChoiceChip, '더보기'));
      await tester.pump();
      await tester.tap(find.widgetWithText(MenuItemButton, '전송 대기 1'));
      // The menu runs its action after closing.
      await tester.pump();
      await tester.pump();
      // The more chip names the filter picked from it.
      expect(find.widgetWithText(ChoiceChip, '전송 대기 1'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '더보기'), findsNothing);
      expect(find.text('전송 대기'), findsOneWidget);
      expect(find.textContaining('전송 중 ·'), findsNothing);
      expect(find.text('채점 전'), findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, '채점 전 1'));
      await tester.pump();
      expect(find.text('채점 전'), findsOneWidget);
      expect(find.text('전송 대기'), findsNothing);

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

      // Checked student is folded under 확인 완료 1명 by default.
      expect(rowOf(checked), findsNothing);
      await tester.tap(find.text('확인 완료 1명'));
      await tester.pumpAndSettle();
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
        await tester.tap(find.byKey(ValueKey(('exam', s.exam))));
        await tester.pump();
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

      // Expand folded checked student so its icon can be inspected too.
      await tester.tap(find.text('확인 완료 1명'));
      await tester.pumpAndSettle();

      (IconData, String) statusVisualOf(Submission s) {
        final row = find.byKey(
          ValueKey(('submission', s.exam, s.student, s.attempt)),
        );
        final tooltip = tester
            .widgetList<Tooltip>(
              find.descendant(of: row, matching: find.byType(Tooltip)),
            )
            .firstWhere((t) => t.child is Icon);
        final icon = tooltip.child! as Icon;
        expect(icon.semanticLabel, tooltip.message);
        return (icon.icon!, tooltip.message!);
      }

      final byStatus = <GradingListFilter, (IconData, String)>{
        GradingListFilter.notRequested: statusVisualOf(notRequested),
        GradingListFilter.queued: statusVisualOf(queued),
        GradingListFilter.sending: statusVisualOf(sending1),

        GradingListFilter.failed: statusVisualOf(failed),
        GradingListFilter.unchecked: statusVisualOf(unchecked),
        GradingListFilter.checked: statusVisualOf(checked),
      };

      await tester.tap(find.byKey(const ValueKey(('exam', 'Other'))));
      await tester.pumpAndSettle();
      byStatus[GradingListFilter.unlinked] = statusVisualOf(unlinked);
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

  testWidgets(
    'student rows keep equal height for 1, 4, and 6 attempts and switch attempts via dropdown',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final c = AppController(LocalStore(Directory.systemTemp))
        ..config = const ApiConfig(Vendor.openai, 'vision', 'test')
        ..keys = [
          AnswerKey('k1', 'Day 29', keyItems({1: 'a', 2: 'b'})),
        ];

      GradeResult makeResult(
        String id,
        String student,
        int correct,
        int total, {
        required bool checked,
      }) => GradeResult(
        id: id,
        exam: 'Day 29',
        student: student,
        imagePaths: const ['p.jpg'],
        date: DateTime(2026, 12, 7),
        checked: checked,
        items: [
          for (var i = 1; i <= total; i++)
            GradeItem(
              index: i,
              expected: 'a',
              read: i <= correct ? 'a' : 'x',
              automaticCorrect: i <= correct,
            ),
        ],
      );

      // 1-attempt student (이서연: notRequested)
      final lee1 = Submission(
        id: 'lee-1',
        exam: 'Day 29',
        student: '이서연',
        attempt: 1,
        imagePaths: const ['p1.jpg', 'p2.jpg'],
        savedAt: DateTime(2026, 12, 7),
      );
      // 4-attempt student (김민준: 1=65 checked, 2=notRequested, 3=85 checked, 4=95 unchecked)
      final kim1 = Submission(
        id: 'kim-1',
        exam: 'Day 29',
        student: '김민준',
        attempt: 1,
        imagePaths: const ['p.jpg'],
        savedAt: DateTime(2026, 11, 25),
      );
      final kim2 = Submission(
        id: 'kim-2',
        exam: 'Day 29',
        student: '김민준',
        attempt: 2,
        imagePaths: const ['p.jpg'],
        savedAt: DateTime(2026, 11, 29),
      );
      final kim3 = Submission(
        id: 'kim-3',
        exam: 'Day 29',
        student: '김민준',
        attempt: 3,
        imagePaths: const ['p.jpg'],
        savedAt: DateTime(2026, 12, 3),
      );
      final kim4 = Submission(
        id: 'kim-4',
        exam: 'Day 29',
        student: '김민준',
        attempt: 4,
        imagePaths: const ['p.jpg'],
        savedAt: DateTime(2026, 12, 7),
      );
      // 6-attempt student (황시우: 1..5 checked, 6 unchecked)
      final hwang = [
        for (var i = 1; i <= 6; i++)
          Submission(
            id: 'hwang-$i',
            exam: 'Day 29',
            student: '황시우',
            attempt: i,
            imagePaths: const ['p.jpg'],
            savedAt: DateTime(2026, 11, 17 + i * 3),
          ),
      ];
      c.submissions = [lee1, kim1, kim2, kim3, kim4, ...hwang];
      c.results = [
        makeResult('kim-1', '김민준', 13, 20, checked: true),
        makeResult('kim-3', '김민준', 17, 20, checked: true),
        makeResult('kim-4', '김민준', 19, 20, checked: false),
        for (var i = 0; i < 6; i++)
          makeResult('hwang-${i + 1}', '황시우', 10 + i * 2, 20, checked: i < 5),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: GradingList(
                controller: c,
                onResult: () {},
                onSettings: () {},
                onEdit: (_) {},
              ),
            ),
          ),
        ),
      );

      final leeRow = find.byKey(
        const ValueKey(('submission', 'Day 29', '이서연', 1)),
      );
      final kimRow4 = find.byKey(
        const ValueKey(('submission', 'Day 29', '김민준', 4)),
      );
      final hwangRow6 = find.byKey(
        const ValueKey(('submission', 'Day 29', '황시우', 6)),
      );
      expect(leeRow, findsOneWidget);
      expect(kimRow4, findsOneWidget);
      expect(hwangRow6, findsOneWidget);

      // Equal row height regardless of having 1, 4, or 6 attempts.
      final leeH = tester.getSize(leeRow).height;
      final kimH = tester.getSize(kimRow4).height;
      final hwangH = tester.getSize(hwangRow6).height;
      expect(kimH, leeH);
      expect(hwangH, leeH);

      // 1-attempt student has no attempt dropdown; multi-attempt students do.
      expect(
        find.descendant(of: leeRow, matching: find.byTooltip('회차 선택')),
        findsNothing,
      );
      expect(
        find.descendant(of: kimRow4, matching: find.text('4회차')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: hwangRow6, matching: find.text('6회차')),
        findsOneWidget,
      );
      // Earlier urgent attempt badge shows on 김민준 (2회차 채점 전).
      expect(
        find.descendant(of: kimRow4, matching: find.text('2회차 채점 전')),
        findsOneWidget,
      );

      // Open 김민준's attempt dropdown: newest first + score progression.
      await tester.tap(
        find.descendant(of: kimRow4, matching: find.text('4회차')),
      );
      await tester.pumpAndSettle();
      expect(find.text('김민준 · 회차 4개'), findsOneWidget);
      expect(find.text('점수 변화 65 → 85 → 95'), findsOneWidget);
      final menuItems = tester
          .widgetList<MenuItemButton>(find.byType(MenuItemButton))
          .toList();
      expect(menuItems, hasLength(4));
      final itemTexts = [
        for (final item in menuItems)
          tester
              .widgetList<Text>(
                find.descendant(
                  of: find.byWidget(item),
                  matching: find.byType(Text),
                ),
              )
              .first
              .data!,
      ];
      expect(itemTexts, ['4회차', '3회차', '2회차', '1회차']);

      // Pick 2회차 from dropdown: updates status, button, and checkbox target.
      await tester.tap(
        find.descendant(
          of: find.byWidget(menuItems[2]),
          matching: find.text('2회차'),
        ),
      );
      await tester.pumpAndSettle();
      final kimRow2 = find.byKey(
        const ValueKey(('submission', 'Day 29', '김민준', 2)),
      );
      expect(kimRow2, findsOneWidget);
      expect(kimRow4, findsNothing);
      expect(
        find.descendant(of: kimRow2, matching: find.text('채점 전')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: kimRow2,
          matching: find.widgetWithText(FilledButton, '채점'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: kimRow2, matching: find.text('2회차 채점 전')),
        findsNothing,
      );

      // Checkbox selects the currently displayed attempt (kim-2), not latest (kim-4).
      await tester.tap(
        find.descendant(of: kimRow2, matching: find.byType(Checkbox)),
      );
      await tester.pump();
      expect(c.gradingListSelection, {'kim-2'});

      // Switch back to 4회차: checkbox is unchecked since only kim-2 is selected.
      await tester.tap(
        find.descendant(of: kimRow2, matching: find.text('2회차')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(MenuItemButton).first,
          matching: find.text('4회차'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Checkbox>(
              find.descendant(of: kimRow4, matching: find.byType(Checkbox)),
            )
            .value,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'earlier ungraded attempt sorts checked-latest student into todo with clickable badge and exam progress legend',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final c = AppController(LocalStore(Directory.systemTemp))
        ..config = const ApiConfig(Vendor.openai, 'vision', 'test')
        ..keys = [
          AnswerKey('k1', 'Day 1', keyItems({1: 'a'})),
        ];

      GradeResult res(String id, String student, {required bool checked}) =>
          GradeResult(
            id: id,
            exam: 'Day 1',
            student: student,
            imagePaths: const [],
            date: DateTime(2026, 12, 7),
            checked: checked,
            items: const [
              GradeItem(
                index: 1,
                expected: 'a',
                read: 'a',
                automaticCorrect: true,
              ),
            ],
          );

      c.submissions = [
        // All-checked student (first in submission list, should fold at bottom).
        Submission(
          id: 'done-1',
          exam: 'Day 1',
          student: '한완료',
          attempt: 1,
          imagePaths: const [],
          savedAt: DateTime(2026, 12, 7),
        ),
        // Unchecked student.
        Submission(
          id: 'unc-1',
          exam: 'Day 1',
          student: '정확인전',
          attempt: 1,
          imagePaths: const [],
          savedAt: DateTime(2026, 12, 7),
        ),
        // Latest is checked, earlier is notRequested -> must sort into todo with badge!
        Submission(
          id: 'mix-1',
          exam: 'Day 1',
          student: '김혼합',
          attempt: 1,
          imagePaths: const [],
          savedAt: DateTime(2026, 12, 5),
        ),
        Submission(
          id: 'mix-2',
          exam: 'Day 1',
          student: '김혼합',
          attempt: 2,
          imagePaths: const [],
          savedAt: DateTime(2026, 12, 7),
        ),
        // Failed student (last in list, should sort to top!).
        Submission(
          id: 'fail-1',
          exam: 'Day 1',
          student: '박실패',
          attempt: 1,
          imagePaths: const [],
          savedAt: DateTime(2026, 12, 7),
          error: '전송 실패',
        ),
      ];
      c.results = [
        res('done-1', '한완료', checked: true),
        res('unc-1', '정확인전', checked: false),
        res('mix-2', '김혼합', checked: true),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: GradingList(
                controller: c,
                onResult: () {},
                onSettings: () {},
                onEdit: (_) {},
              ),
            ),
          ),
        ),
      );

      // Urgency order: 박실패 (failed) -> 김혼합 (notRequested on attempt 1) -> 정확인전 (unchecked).
      final failRow = find.byKey(
        const ValueKey(('submission', 'Day 1', '박실패', 1)),
      );
      final mixRow2 = find.byKey(
        const ValueKey(('submission', 'Day 1', '김혼합', 2)),
      );
      final uncRow = find.byKey(
        const ValueKey(('submission', 'Day 1', '정확인전', 1)),
      );
      final doneRow = find.byKey(
        const ValueKey(('submission', 'Day 1', '한완료', 1)),
      );

      expect(failRow, findsOneWidget);
      expect(mixRow2, findsOneWidget);
      expect(uncRow, findsOneWidget);
      expect(doneRow, findsNothing, reason: 'checked-only student is folded');
      expect(find.text('확인 완료 1명'), findsOneWidget);

      expect(
        tester.getTopLeft(failRow).dy,
        lessThan(tester.getTopLeft(mixRow2).dy),
      );
      expect(
        tester.getTopLeft(mixRow2).dy,
        lessThan(tester.getTopLeft(uncRow).dy),
      );

      // Student-based status legend in exam header.
      final examPanel = find.byType(Panel);
      expect(
        find.descendant(of: examPanel, matching: find.text('실패 1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: examPanel, matching: find.text('채점 전 1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: examPanel, matching: find.text('확인 전 1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: examPanel, matching: find.text('확인 완료 1')),
        findsOneWidget,
      );

      // Badge on 김혼합 switches directly to 1회차 when tapped.
      final badge = find.descendant(
        of: mixRow2,
        matching: find.text('1회차 채점 전'),
      );
      expect(badge, findsOneWidget);
      await tester.tap(badge);
      await tester.pumpAndSettle();
      final mixRow1 = find.byKey(
        const ValueKey(('submission', 'Day 1', '김혼합', 1)),
      );
      expect(mixRow1, findsOneWidget);
      expect(
        find.descendant(
          of: mixRow1,
          matching: find.widgetWithText(FilledButton, '채점'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: mixRow1, matching: find.text('1회차 채점 전')),
        findsNothing,
      );

      // Expanding 확인 완료 1명 reveals 한완료 below todo rows.
      await tester.tap(find.text('확인 완료 1명'));
      await tester.pumpAndSettle();
      expect(doneRow, findsOneWidget);
      expect(
        tester.getTopLeft(uncRow).dy,
        lessThan(tester.getTopLeft(doneRow).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow phone width places status and date below the student name',
    (tester) async {
      tester.view.physicalSize = const Size(380, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final c = AppController(LocalStore(Directory.systemTemp))
        ..config = const ApiConfig(Vendor.openai, 'vision', 'test')
        ..keys = [
          AnswerKey('k1', 'Day 29', keyItems({1: 'a'})),
        ]
        ..gradingListExam = 'Day 29'
        ..gradingListDetail = true
        ..submissions = [
          Submission(
            id: 'k1',
            exam: 'Day 29',
            student: '김민준',
            attempt: 1,
            imagePaths: const ['p.jpg'],
            savedAt: DateTime(2026, 11, 29),
          ),
          Submission(
            id: 'k2',
            exam: 'Day 29',
            student: '김민준',
            attempt: 2,
            imagePaths: const ['p.jpg'],
            savedAt: DateTime(2026, 12, 7),
          ),
        ]
        ..results = [
          GradeResult(
            id: 'k2',
            exam: 'Day 29',
            student: '김민준',
            imagePaths: const ['p.jpg'],
            date: DateTime(2026, 12, 7),
            items: const [
              GradeItem(
                index: 1,
                expected: 'a',
                read: 'a',
                automaticCorrect: true,
              ),
            ],
          ),
        ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: GradingList(
                controller: c,
                onResult: () {},
                onSettings: () {},
                onEdit: (_) {},
              ),
            ),
          ),
        ),
      );

      final name = find.text('김민준');
      final status = find.text('100점 · 확인 전');
      final dateText = find.text(' · 12월 7일');
      expect(name, findsOneWidget);
      expect(status, findsOneWidget);
      expect(dateText, findsOneWidget);
      expect(
        tester.getTopLeft(status).dy,
        greaterThan(tester.getTopLeft(name).dy),
        reason: 'status and saved date move under the name on narrow screens',
      );
      expect(
        tester.getCenter(dateText).dy,
        moreOrLessEquals(tester.getCenter(status).dy, epsilon: 2),
      );
      expect(find.text('1회차 채점 전'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '390dp failure row keeps short status and saved date visible and exposes full error in menu and tooltip',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const recitationError =
          '원문 인용 제한으로 응답이 차단됐습니다 (RECITATION). '
          '사진 속 문장을 그대로 옮기는 부분이 원인일 수 있습니다.';
      final c = AppController(LocalStore(Directory.systemTemp))
        ..config = const ApiConfig(Vendor.openai, 'vision', 'test')
        ..keys = [
          AnswerKey('k1', 'Day 29', keyItems({1: 'a'})),
        ]
        ..gradingListExam = 'Day 29'
        ..gradingListDetail = true
        ..submissions = [
          Submission(
            id: 'park-1',
            exam: 'Day 29',
            student: '박지훈',
            attempt: 1,
            imagePaths: const ['p.jpg'],
            savedAt: DateTime(2026, 12, 7),
            error: recitationError,
          ),
        ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: GradingList(
                controller: c,
                onResult: () {},
                onSettings: () {},
                onEdit: (_) {},
              ),
            ),
          ),
        ),
      );

      final row = find.byKey(
        const ValueKey(('submission', 'Day 29', '박지훈', 1)),
      );
      final statusFinder = find.descendant(
        of: row,
        matching: find.text('전송 실패'),
      );
      final dateFinder = find.descendant(
        of: row,
        matching: find.text(' · 12월 7일'),
      );
      expect(statusFinder, findsOneWidget);
      expect(dateFinder, findsOneWidget);

      // Saved date renders in full without ellipsis and within the 390dp viewport.
      final dateParagraph = tester.renderObject<RenderParagraph>(dateFinder);
      expect(dateParagraph.didExceedMaxLines, isFalse);
      final dateBoxes = dateParagraph.getBoxesForSelection(
        const TextSelection(baseOffset: 3, extentOffset: 8),
      );
      expect(dateBoxes, isNotEmpty);
      final dateOrigin = tester.getTopLeft(dateFinder);
      for (final box in dateBoxes) {
        expect(box.right, greaterThan(box.left));
        expect(dateOrigin.dx + box.right, lessThanOrEqualTo(390));
      }

      // Full error is attached via Tooltip on the status/date line.
      final errorTooltip = tester
          .widgetList<Tooltip>(
            find.descendant(of: row, matching: find.byType(Tooltip)),
          )
          .where((t) => t.message == recitationError);
      expect(errorTooltip, hasLength(1));

      // Full error is also directly viewable from the overflow menu dialog.
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('더 보기')),
      );
      await tester.pumpAndSettle();
      expect(find.text('실패 사유 보기'), findsOneWidget);
      await tester.tap(find.text('실패 사유 보기'));
      await tester.pumpAndSettle();
      expect(find.text(recitationError), findsOneWidget);
      await tester.tap(find.text('닫기'));
      await tester.pumpAndSettle();
      expect(find.text(recitationError), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '390dp phone rows keep equal height across 1, 4, and 6 attempts without wrapping badge while a wrapping urgent badge adds a line',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final c = AppController(LocalStore(Directory.systemTemp))
        ..config = const ApiConfig(Vendor.openai, 'vision', 'test')
        ..keys = [
          AnswerKey('k1', 'Day 29', keyItems({1: 'a'})),
        ]
        ..gradingListExam = 'Day 29'
        ..gradingListDetail = true
        ..submissions = [
          // Like-for-like 1-attempt row (no badge)
          Submission(
            id: 'one-1',
            exam: 'Day 29',
            student: '이서연',
            attempt: 1,
            imagePaths: const ['p.jpg'],
            savedAt: DateTime(2026, 12, 7),
          ),
          // Like-for-like 4-attempt row (no urgent earlier attempt -> no badge)
          for (var i = 1; i <= 4; i++)
            Submission(
              id: 'four-$i',
              exam: 'Day 29',
              student: '정하준',
              attempt: i,
              imagePaths: const ['p.jpg'],
              savedAt: DateTime(2026, 12, i),
            ),
          // Like-for-like 6-attempt row (no urgent earlier attempt -> no badge)
          for (var i = 1; i <= 6; i++)
            Submission(
              id: 'six-$i',
              exam: 'Day 29',
              student: '황시우',
              attempt: i,
              imagePaths: const ['p.jpg'],
              savedAt: DateTime(2026, 12, i),
            ),
          // 4-attempt row WITH earlier urgent attempt -> wrapping badge on 390dp
          for (var i = 1; i <= 4; i++)
            Submission(
              id: 'badge-$i',
              exam: 'Day 29',
              student: '김민준',
              attempt: i,
              imagePaths: const ['p.jpg'],
              savedAt: DateTime(2026, 12, i),
            ),
        ];
      GradeResult res(String id, String student, {required bool checked}) =>
          GradeResult(
            id: id,
            exam: 'Day 29',
            student: student,
            imagePaths: const ['p.jpg'],
            date: DateTime(2026, 12, 7),
            checked: checked,
            items: const [
              GradeItem(
                index: 1,
                expected: 'a',
                read: 'a',
                automaticCorrect: true,
              ),
            ],
          );
      c.results = [
        res('one-1', '이서연', checked: false),
        for (var i = 1; i <= 4; i++) res('four-$i', '정하준', checked: i < 4),
        for (var i = 1; i <= 6; i++) res('six-$i', '황시우', checked: i < 6),
        res('badge-1', '김민준', checked: true),
        // badge-2 left ungraded (채점 전) so 김민준 shows wrapping badge `2회차 채점 전`
        res('badge-3', '김민준', checked: true),
        res('badge-4', '김민준', checked: false),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: GradingList(
                controller: c,
                onResult: () {},
                onSettings: () {},
                onEdit: (_) {},
              ),
            ),
          ),
        ),
      );

      final oneRow = find.byKey(
        const ValueKey(('submission', 'Day 29', '이서연', 1)),
      );
      final fourRow = find.byKey(
        const ValueKey(('submission', 'Day 29', '정하준', 4)),
      );
      final sixRow = find.byKey(
        const ValueKey(('submission', 'Day 29', '황시우', 6)),
      );
      final badgeRow4 = find.byKey(
        const ValueKey(('submission', 'Day 29', '김민준', 4)),
      );

      final h1 = tester.getSize(oneRow).height;
      final h4 = tester.getSize(fourRow).height;
      final h6 = tester.getSize(sixRow).height;
      final hWithBadge = tester.getSize(badgeRow4).height;

      // Attempt count itself (1 vs 4 vs 6) does not increase phone row height.
      expect(h4, h1);
      expect(h6, h1);
      // A wrapping urgent badge may add a line on narrow screens (matching prototype).
      expect(hWithBadge, greaterThan(h1));

      // Tapping the badge switches to 2회차 (no badge left), returning row height to h1.
      await tester.tap(
        find.descendant(of: badgeRow4, matching: find.text('2회차 채점 전')),
      );
      await tester.pumpAndSettle();
      final badgeRow2 = find.byKey(
        const ValueKey(('submission', 'Day 29', '김민준', 2)),
      );
      expect(tester.getSize(badgeRow2).height, h1);
      expect(tester.takeException(), isNull);
    },
  );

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
        ..gradingListExam = 'Day 1'
        ..gradingListDetail = true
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

      // Both long names wrap cleanly so their trailing digits show, with attempt dropdown on 2-attempt student.
      expectFullNameVisible(first);
      expectFullNameVisible(second);
      expect(find.text('2회차'), findsOneWidget);
      expect(tester.getTopRight(find.text('2회차')).dx, lessThanOrEqualTo(360));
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

      Finder submissionRows() => find.byWidgetPredicate(
        (w) => w.key is ValueKey<(String, String, String, int)>,
      );

      Set<(String, String, String, int)> visibleRowKeys() => {
        for (final element in submissionRows().evaluate())
          (element.widget.key! as ValueKey<(String, String, String, int)>)
              .value,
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

      expect(find.widgetWithText(ChoiceChip, '전체 11'), findsOneWidget);
      for (final exam in ['Other', 'Exam']) {
        await tester.tap(find.byKey(ValueKey(('exam', exam))));
        await tester.pump();
        expect(
          visibleRowKeys(),
          expectedKeys(
            allExpected.where(
              (s) => s.exam == exam && s != checked && s != unlinkedChecked,
            ),
          ),
        );
        await tester.tap(find.text('확인 완료 1명'));
        await tester.pump();
        expect(
          visibleRowKeys(),
          expectedKeys(allExpected.where((s) => s.exam == exam)),
        );
      }
      // Verify row visuals for re-sent and failed-re-send graded submissions.
      Finder rowOf(Submission s) =>
          find.byKey(ValueKey(('submission', s.exam, s.student, s.attempt)));
      Icon iconOf(Submission s) {
        final tooltip = tester
            .widgetList<Tooltip>(
              find.descendant(of: rowOf(s), matching: find.byType(Tooltip)),
            )
            .firstWhere((t) => t.child is Icon);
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
        find.descendant(
          of: rowOf(regradeFailedChecked),
          matching: find.text('네트워크 오류로 재전송에 실패했습니다.'),
        ),
        findsOneWidget,
      );
      // Prior results remain accessible via the trailing button even while re-sending or failed.
      for (final s in [
        regradeSending,
        regradeQueued,
        regradeFailedUnchecked,
        regradeFailedChecked,
      ]) {
        expect(
          find.descendant(of: rowOf(s), matching: find.text('결과')),
          findsOneWidget,
          reason: s.student,
        );
      }

      // Select every status filter and verify chip/menu count == visible rows.
      for (final entry in expectedByFilter.entries) {
        await selectFilter(entry.key, entry.value.length);
        expect(
          submissionRows(),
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
      expect(
        visibleRowKeys(),
        expectedKeys(allExpected.where((s) => s.exam == 'Exam')),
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
