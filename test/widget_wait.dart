import 'package:flutter_test/flutter_test.dart';

Future<void> waitForState(
  WidgetTester tester,
  bool Function() ready,
  String description,
) async {
  final elapsed = Stopwatch()..start();
  while (!ready()) {
    if (elapsed.elapsed >= const Duration(seconds: 30)) {
      fail('Timed out waiting for $description.');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

Future<void> waitForText(
  WidgetTester tester,
  String label, {
  bool visible = true,
}) => waitForState(
  tester,
  () => find.text(label).evaluate().isNotEmpty == visible,
  '"$label" to ${visible ? "appear" : "disappear"}',
);
