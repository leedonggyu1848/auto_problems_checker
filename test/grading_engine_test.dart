import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/domain/grading_engine.dart';
import 'package:wordmark/domain/models.dart';

void main() {
  const key = AnswerKey('1', 'test', {
    1: 'apple',
    2: 'necessary',
    3: 'environment',
    4: 'book',
    5: 'cat',
  });
  test('ambiguous, near-match and missing count wrong immediately', () {
    final items = grade(
      key,
      '1, Apple ,H\n2,neccessary,H\n3,environment,L\n4,[blank],H',
    );
    expect(items.where((i) => i.correct).length, 1);
    expect(items[1].uncertainty, isNotNull);
    expect(items[2].correct, false);
    expect(items[3].uncertainty, isNull);
    expect(items[4].uncertainty, '응답 누락');
  });
  test('duplicate or malformed index cannot silently pass', () {
    expect(grade(key, '1,apple,H\n1,apple,H').first.correct, false);
    expect(grade(key, '1,apple,Z').first.correct, false);
    expect(grade(key, '1,apple,H\n1,bad').first.correct, false);
  });
  test('key requires explicit answers and unique positive indices', () {
    expect(() => parseAnswerKey('1,apple\n1,book'), throwsFormatException);
    expect(() => parseAnswerKey('1,?'), throwsFormatException);
    expect(parseAnswerKey('2,book\n1,apple'), {2: 'book', 1: 'apple'});
  });
  test('manual correction and persisted snapshot preserve evidence', () {
    final item = grade(key, '1,?,L').first;
    final copy = GradeItem.fromJson(item.corrected(true).toJson());
    expect(copy.correct, true);
    expect(copy.read, '?');
    expect(copy.uncertainty, isNotNull);
    expect(copy.corrected(null).correct, false);
  });
  test('distance computes insertions substitutions deletions', () {
    expect(editDistance('kitten', 'sitting'), 3);
    expect(editDistance('', 'abc'), 3);
  });
}
