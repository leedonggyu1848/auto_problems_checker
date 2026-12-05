import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/ui/app.dart';

import 'widget_test.dart' show MemoryStore;

void main() {
  testWidgets('busy progress overlays the page without moving it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    final c = AppController(MemoryStore(Directory.systemTemp));
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.pumpAndSettle();
    final body = find.byType(SingleChildScrollView).first;
    final before = tester.getRect(body);

    final hold = Completer<void>();
    final done = c.run('확인 저장 중', () => hold.future);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.getRect(body), before, reason: 'the bar must not push');
    expect(
      find.bySemanticsLabel('확인 저장 중'),
      findsOneWidget,
      reason: 'screen readers hear the phase right away',
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('확인 저장 중')),
      isSemantics(label: '확인 저장 중', isLiveRegion: true),
    );
    expect(find.text('확인 저장 중'), findsNothing, reason: 'no flash');

    // A short task finishes before the text would appear.
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('확인 저장 중'), findsNothing);
    hold.complete();
    await tester.pump();
    await done;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('확인 저장 중'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.getRect(body), before);

    // A longer task shows the phase over the page, still without moving it.
    final slow = Completer<void>();
    final slowDone = c.run('답안지 연결 중', () => slow.future);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('답안지 연결 중'), findsOneWidget);
    expect(find.bySemanticsLabel('답안지 연결 중'), findsOneWidget);
    expect(tester.getRect(body), before);
    slow.complete();
    await tester.pump();
    await slowDone;
    await tester.pumpAndSettle();
    expect(find.text('답안지 연결 중'), findsNothing);
    expect(tester.getRect(body), before);
    semantics.dispose();
  });

  testWidgets('each back-to-back task gets its own text delay', (tester) async {
    final c = AppController(MemoryStore(Directory.systemTemp));
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.pumpAndSettle();

    final first = Completer<void>();
    final firstDone = c.run('확인 저장 중', () => first.future);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // The next task starts in the same frame the first one ends, so the
    // overlay never sees an idle frame in between.
    first.complete();
    await firstDone;
    final second = Completer<void>();
    final secondDone = c.run('답안지 연결 중', () => second.future);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('확인 저장 중'), findsNothing);
    expect(
      find.text('답안지 연결 중'),
      findsNothing,
      reason: 'the second task must not inherit the first task delay',
    );
    second.complete();
    await secondDone;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('답안지 연결 중'), findsNothing);
  });
}
