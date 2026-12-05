import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/ui/format_date.dart';

void main() {
  test('formats local dates and answer timestamps across calendar years', () {
    final year = DateTime.now().year;
    final date = DateTime(year, 12, 6, 9, 3);
    expect(formatDate(date), '12월 6일');
    expect(formatDate(date.toUtc(), includeTime: true), '12월 6일 09:03');
    expect(
      formatDate(DateTime(year - 1, 12, 6, 14, 30), includeTime: true),
      '${year - 1}년 12월 6일',
    );
  });
}
