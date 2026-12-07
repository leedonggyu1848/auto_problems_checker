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
}
