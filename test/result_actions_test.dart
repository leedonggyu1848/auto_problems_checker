import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/result_screen.dart';

import 'memory_draft_store.dart';

GradeResult _result({List<GradeItem> items = const [], List<String>? photos}) =>
    GradeResult(
      id: 'r1',
      exam: 'Exam',
      student: 'Student',
      imagePaths: photos ?? const [],
      date: DateTime(2026),
      items: items,
    );

Future<AppController> _show(WidgetTester tester, GradeResult r) async {
  final c = AppController(
    LocalStore(Directory.systemTemp),
    draftStore: MemoryDraftStore(),
  );
  c.results = [r];
  c.current = r;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ResultScreen(controller: c, onNext: () {}),
      ),
    ),
  );
  return c;
}

void main() {
  testWidgets('no repeated tally under the questions; delete is in the menu', (
    tester,
  ) async {
    await _show(
      tester,
      _result(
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
      ),
    );
    expect(find.textContaining('/ 전체 2문항'), findsNothing);
    expect(find.textContaining('정답 1개 · 오답 1개'), findsNothing);
    expect(find.text('결과 삭제'), findsNothing);

    await tester.tap(find.byTooltip('더 보기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('결과 삭제'));
    await tester.pumpAndSettle();
    // The existing confirmation still guards the delete.
    expect(find.text('Student · Exam 삭제'), findsOneWidget);
    expect(find.text('이 채점 결과를 삭제합니다.'), findsOneWidget);
  });

  testWidgets('a result without questions still offers its photos', (
    tester,
  ) async {
    await _show(tester, _result(photos: const ['/nonexistent/p1.jpg']));
    expect(find.byTooltip('원본 보기'), findsOneWidget);
  });
}
