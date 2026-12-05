import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/ui/widgets.dart';

void main() {
  const stats = <SummaryStat>[
    (label: 'A', value: '1', note: '아주 긴 보조 문구가 붙어 카드가 여러 줄로 늘어나는 경우를 확인합니다.'),
    (label: 'B', value: '2', note: null),
    (label: 'C', value: '3', note: null),
    (label: 'D', value: '4', note: null),
  ];

  Future<void> pump(WidgetTester tester, double width, {double? size}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: size == null
                    ? const SummaryCards(stats)
                    : SummaryCards(stats, valueSize: size),
              ),
            ),
          ),
        ),
      );

  Rect card(WidgetTester tester, String label) => tester.getRect(
    find.ancestor(of: find.text(label), matching: find.byType(Panel)),
  );

  testWidgets('cards in a wide row share one height', (tester) async {
    await pump(tester, 700);
    final rects = [
      for (final l in ['A', 'B', 'C', 'D']) card(tester, l),
    ];
    expect({for (final r in rects) r.top}, hasLength(1), reason: 'one row');
    expect({for (final r in rects) r.height}, hasLength(1));
    expect(tester.widget<Text>(find.text('1')).style?.fontSize, 26);
  });

  testWidgets('narrow screens put two cards per row of equal height', (
    tester,
  ) async {
    await pump(tester, 400, size: 32);
    final a = card(tester, 'A'), b = card(tester, 'B');
    final c = card(tester, 'C'), d = card(tester, 'D');
    expect(a.top, b.top);
    expect(c.top, d.top);
    expect(c.top, greaterThan(a.bottom));
    expect(a.height, b.height);
    expect(c.height, d.height);
    expect(a.height, greaterThan(c.height), reason: 'only row one has a note');
    expect(tester.widget<Text>(find.text('1')).style?.fontSize, 32);
  });
}
