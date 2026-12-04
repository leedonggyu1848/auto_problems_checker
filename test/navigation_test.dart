import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/ui/app.dart';

import 'memory_draft_store.dart';

void main() {
  testWidgets('back returns to earlier screens and exits on a second press', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('navigation');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir), draftStore: MemoryDraftStore());
    final exits = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        exits.add(call.method);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(WordmarkApp(controller: c));
    int tab() => tester
        .widget<NavigationRail>(find.byType(NavigationRail))
        .selectedIndex!;
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('사용량').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('채점하기').last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('채점 목록').first);
    await tester.pumpAndSettle();
    expect((tab(), c.gradingView), (1, true));

    await back();
    expect((tab(), c.gradingView), (1, false), reason: 'list -> save form');
    await back();
    expect(tab(), 4, reason: 'grading tab -> usage');
    await back();
    expect(tab(), 0);
    expect(exits.where((m) => m == 'SystemNavigator.pop'), isEmpty);

    await back();
    expect(find.text('한 번 더 누르면 종료됩니다'), findsOneWidget);
    expect(exits.where((m) => m == 'SystemNavigator.pop'), isEmpty);
    await back();
    expect(exits.where((m) => m == 'SystemNavigator.pop'), hasLength(1));
  });
}
