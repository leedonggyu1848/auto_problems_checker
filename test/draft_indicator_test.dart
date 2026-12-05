import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/ui/app.dart';

import 'memory_draft_store.dart';

void main() {
  testWidgets('draft status shows only while there is input on both editors', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('draft-indicator');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.pumpAndSettle();
    Finder input(String label) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
    );

    // Answer key screen: nothing until a name is typed.
    expect(find.textContaining('자동으로 임시 저장됩니다'), findsNothing);
    expect(find.text('임시 저장됨'), findsNothing);
    await tester.enterText(input('문제 이름'), 'Key');
    await tester.pump();
    expect(find.text('임시 저장됨'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('임시 저장 완료')), findsOneWidget);
    expect(find.byTooltip('작성 중인 내용이 자동으로 임시 저장되었습니다'), findsOneWidget);
    await tester.enterText(input('문제 이름'), '');
    await tester.pump();
    expect(find.text('임시 저장됨'), findsNothing);

    // Capture screen: the same status appears once a student is typed.
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('자동으로 임시 저장됩니다'), findsNothing);
    expect(find.text('임시 저장됨'), findsNothing);
    await tester.enterText(input('학생 이름'), 'Student');
    await tester.pump();
    expect(find.text('임시 저장됨'), findsOneWidget);

    // A failed draft save keeps the error banner and drops the saved status.
    c.draftError = '임시 저장에 실패했습니다. 앱을 닫기 전에 사진과 입력 내용을 저장하세요.';
    c.notifyListeners();
    await tester.pump();
    expect(find.text('임시 저장 재시도'), findsOneWidget);
    expect(find.text('임시 저장됨'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
