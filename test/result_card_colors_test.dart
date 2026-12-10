import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/result_screen.dart';
import 'package:wordmark/ui/widgets.dart';

import 'memory_draft_store.dart';

void main() {
  testWidgets(
    'review rows keep the paper surface and highlight selected items',
    (tester) async {
      final c = AppController(
        LocalStore(Directory.systemTemp),
        draftStore: MemoryDraftStore(),
      );
      c.current = GradeResult(
        id: 'colors',
        exam: 'Exam',
        student: 'Student',
        imagePaths: const [],
        date: DateTime(2026),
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
          GradeItem(
            index: 3,
            expected: 'plum',
            read: 'plum?',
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
      await tester.ensureVisible(find.text('정답 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('정답 1'));
      await tester.pumpAndSettle();

      Material card(int n) => tester.widget<Material>(
        find
            .ancestor(of: find.text('$n번'), matching: find.byType(Material))
            .first,
      );
      for (final n in [1, 2, 3]) {
        expect(card(n).color, Colors.transparent);
      }
      expect(find.text('채점 기준'), findsWidgets);
      for (final n in [1, 2, 3]) {
        await tester.ensureVisible(find.text('$n번'));
        await tester.tap(find.text('$n번'));
        await tester.pumpAndSettle();
        expect(card(n).color, selectedFill);
      }
    },
  );
}
