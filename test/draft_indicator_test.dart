import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/editor_draft.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/app.dart';

import 'memory_draft_store.dart';

/// Holds every draft write until [release] is called.
class GatedDraftStore extends MemoryDraftStore {
  Completer<void>? gate;
  @override
  Future<void> save(DraftKind kind, EditorDraft draft) async {
    await gate?.future;
    await super.save(kind, draft);
  }

  void release() {
    gate?.complete();
    gate = null;
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('draft-indicator'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> open(WidgetTester tester, AppController c) async {
    tester.view.physicalSize = const Size(1300, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.pumpAndSettle();
  }

  Finder input(String label) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
  );

  testWidgets('draft status shows only while there is input on both editors', (
    tester,
  ) async {
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    await open(tester, c);

    // Answer key screen: nothing until a name is typed.
    expect(find.textContaining('자동으로 임시 저장됩니다'), findsNothing);
    expect(find.text('임시 저장됨'), findsNothing);
    await tester.enterText(input('문제 이름'), 'Key');
    await tester.pumpAndSettle();
    expect(find.text('임시 저장됨'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('임시 저장 완료')), findsOneWidget);
    expect(find.byTooltip('작성 중인 내용이 자동으로 임시 저장되었습니다'), findsOneWidget);
    await tester.enterText(input('문제 이름'), '');
    await tester.pumpAndSettle();
    expect(find.text('임시 저장됨'), findsNothing);

    // Capture screen: the same status appears once a student is typed.
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('자동으로 임시 저장됩니다'), findsNothing);
    expect(find.text('임시 저장됨'), findsNothing);
    await tester.enterText(input('학생 이름'), 'Student');
    await tester.pumpAndSettle();
    expect(find.text('임시 저장됨'), findsOneWidget);

    // A failed draft save keeps the error banner and drops the saved status.
    c.draftError = '임시 저장에 실패했습니다. 앱을 닫기 전에 사진과 입력 내용을 저장하세요.';
    c.notifyListeners();
    await tester.pump();
    expect(find.text('임시 저장 재시도'), findsOneWidget);
    expect(find.text('임시 저장됨'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('status reads 저장 중 until the latest input is written', (
    tester,
  ) async {
    final store = GatedDraftStore();
    final c = AppController(LocalStore(dir), draftStore: store);
    await open(tester, c);
    for (final tab in ['답안지', '채점하기']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      final label = tab == '답안지' ? '문제 이름' : '학생 이름';
      store.gate = Completer<void>();
      await tester.enterText(input(label), 'Typed');
      await tester.pump();
      expect(find.text('저장 중'), findsOneWidget, reason: tab);
      expect(find.text('임시 저장됨'), findsNothing, reason: tab);
      store.release();
      await tester.pumpAndSettle();
      expect(find.text('저장 중'), findsNothing, reason: tab);
      expect(find.text('임시 저장됨'), findsOneWidget, reason: tab);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'auto-filled exam name alone shows no status but a typed one does',
    (tester) async {
      final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
      c.submissions = [
        Submission(
          id: 'saved',
          exam: 'Saved exam',
          student: 'Other',
          attempt: 1,
          imagePaths: const ['missing.jpg'],
          savedAt: DateTime(2026),
        ),
      ];
      await open(tester, c);
      await tester.tap(find.text('채점하기').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input('문제 이름')).controller!.text,
        'Saved exam',
      );
      expect(find.text('임시 저장됨'), findsNothing);
      await tester.enterText(input('문제 이름'), 'New exam');
      await tester.pumpAndSettle();
      expect(c.drafts[DraftKind.submission]!.name, 'New exam');
      expect(find.text('임시 저장됨'), findsOneWidget);
      await tester.enterText(input('문제 이름'), 'Saved exam');
      await tester.pumpAndSettle();
      expect(find.text('임시 저장됨'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
