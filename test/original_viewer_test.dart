import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/ui/widgets.dart';

void main() {
  testWidgets('offers export for the current page and all pages', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: OriginalViewer(['first.jpg', 'second.jpg'])),
    );

    await tester.tap(find.byTooltip('사진 내보내기'));
    await tester.pumpAndSettle();

    expect(find.text('현재 페이지 저장'), findsOneWidget);
    expect(find.text('모든 페이지 저장'), findsOneWidget);
    expect(find.text('현재 페이지 공유'), findsOneWidget);
    expect(find.text('모든 페이지 공유'), findsOneWidget);
  });

  testWidgets('swipe and keyboard page without moving beyond the ends', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: OriginalViewer(['first.jpg', 'second.jpg'])),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
  });

  testWidgets('dragging a zoomed image keeps the current page', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: OriginalViewer(['first.jpg', 'second.jpg'])),
    );
    await tester.pumpAndSettle();
    final center = tester.getCenter(find.byType(PageView));
    final left = await tester.startGesture(
      center - const Offset(24, 0),
      pointer: 1,
    );
    final right = await tester.startGesture(
      center + const Offset(24, 0),
      pointer: 2,
    );
    for (var i = 0; i < 5; i++) {
      await left.moveBy(const Offset(-12, 0));
      await right.moveBy(const Offset(12, 0));
      await tester.pump();
    }
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value
          .getMaxScaleOnAxis(),
      greaterThan(1),
    );
    await tester.drag(find.byType(PageView), const Offset(-450, 0));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
  });
}
