import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/result_screen.dart';

import 'memory_draft_store.dart';

GradeResult result(String id, String student, {bool checked = false}) =>
    GradeResult(
      id: id,
      exam: 'Exam',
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

Submission submission(String id, String student, int attempt) => Submission(
  id: id,
  exam: 'Exam',
  student: student,
  attempt: attempt,
  imagePaths: const [],
  savedAt: DateTime(2026, 12, 4),
);

void main() {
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

  test('unchecked results follow the grading list order', () {
    final c = AppController(
      LocalStore(Directory.systemTemp),
      draftStore: MemoryDraftStore(),
    );
    c.submissions = [
      submission('b2', 'Lee', 2),
      submission('a1', 'Kim', 1),
      submission('b1', 'Lee', 1),
      submission('c1', 'Park', 1),
    ];
    c.results = [
      result('a1', 'Kim'),
      result('b1', 'Lee'),
      result('b2', 'Lee'),
      result('c1', 'Park', checked: true),
    ];
    expect([for (final r in c.uncheckedResults) r.id], ['b1', 'b2', 'a1']);
  });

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
          body: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: c,
              builder: (context, _) =>
                  ResultScreen(controller: c, onNext: () {}),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Exam · Kim · 1회차'), findsOneWidget);
    expect(find.text('다음 확인 전 답안 1'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Lee'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Park'), findsNothing);

    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, '확인 완료'));
      for (var i = 0; i < 100 && (c.current?.id != 'b' || c.busy); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    expect(c.results.firstWhere((r) => r.id == 'a').checked, isTrue);
    expect(c.current!.id, 'b');
    expect(find.text('Exam · Lee · 1회차'), findsOneWidget);
    expect(find.text('다음 확인 전 답안 0'), findsOneWidget);
    expect(find.text('확인 전 답안이 없습니다.'), findsOneWidget);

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
    expect(find.text('Exam · Kim · 1회차'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
