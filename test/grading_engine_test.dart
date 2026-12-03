import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/domain/grading_engine.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/result_screen.dart';

void main() {
  final key = AnswerKey.plain('1', 'test', {
    1: 'apple',
    2: 'necessary',
    3: 'environment',
    4: 'book',
    5: 'cat',
  });
  test('verdicts become O/X; unreadable and missing answers need checking', () {
    final items = parseGrading(key, """
```json
{"items":[
 {"index":1,"read":"Apple","verdict":"O"},
 {"index":2,"read":"neccessary","verdict":"X","reason":"철자 오류"},
 {"index":3,"read":"envir?","verdict":"?","reason":"글씨를 읽을 수 없음"},
 {"index":4,"read":"[blank]","verdict":"X"}
]}
```""");
    expect(items.where((i) => i.correct).length, 1);
    expect(items[1].reason, '철자 오류');
    expect(items[1].uncertainty, isNull);
    expect(items[2].correct, false);
    expect(items[2].uncertainty, '글씨를 읽을 수 없음');
    expect(items[3].uncertainty, isNull);
    expect(items[3].read, '[blank]');
    expect(items[4].uncertainty, '응답 누락');
    expect(items[4].expected, 'cat');
  });
  test('duplicate, unknown or malformed verdicts cannot silently pass', () {
    final dup = parseGrading(
      key,
      '{"items":[{"index":1,"verdict":"O"},{"index":1,"verdict":"O"}]}',
    );
    expect(dup.first.correct, false);
    expect(dup.first.uncertainty, '중복 응답');
    final odd = parseGrading(key, '{"items":[{"index":1,"verdict":"Y"}]}');
    expect(odd.first.correct, false);
    expect(odd.first.uncertainty, '판독 불확실');
    final broken = parseGrading(key, 'not json');
    expect(broken.every((i) => !i.correct), isTrue);
    expect(broken.first.uncertainty, '응답 형식 오류');
  });
  test('typed keys require explicit answers and unique positive indices', () {
    expect(() => parseAnswerKey('1,apple\n1,book'), throwsFormatException);
    expect(() => parseAnswerKey('1,?'), throwsFormatException);
    expect(parseAnswerKey('2,book\n1,apple'), {2: 'book', 1: 'apple'});
  });
  test('manual correction and persisted snapshot preserve evidence', () {
    final item = parseGrading(
      key,
      '{"items":[{"index":1,"read":"?","verdict":"?"}]}',
    ).first;
    final copy = GradeItem.fromJson(item.corrected(true).toJson());
    expect(copy.correct, true);
    expect(copy.read, '?');
    expect(copy.uncertainty, isNotNull);
    expect(copy.corrected(null).correct, false);
  });
  test('reference keeps context, drops review, and old keys load', () {
    const full = AnswerKey('k', 'Day 1', [
      KeyItem(
        index: 1,
        answer: 'went',
        accepted: ['had gone'],
        context: 'Yesterday I ___ (go) to school. 과거형',
      ),
    ]);
    final copy = AnswerKey.fromJson(full.toJson());
    expect(copy.items.single.accepted, ['had gone']);
    final ref = copy.gradingReference();
    expect(ref.containsKey('notes'), isFalse);
    expect((ref['items'] as List).single['context'], contains('과거형'));
    expect((ref['items'] as List).single.containsKey('review'), isFalse);
    final legacy = AnswerKey.fromJson({
      'id': 'o',
      'name': 'Old',
      'answers': {'2': 'book', '1': 'apple'},
    });
    expect(legacy.items.map((i) => i.index), [1, 2]);
    expect(legacy.answers, {1: 'apple', 2: 'book'});
  });
  test('CSV export includes the grader reason', () {
    final items = parseGrading(
      key,
      '{"items":[{"index":1,"read":"aple","verdict":"X","reason":"철자 오류"}]}',
    );
    final csv = resultsCsv([
      GradeResult(
        id: 'r',
        exam: 'Exam',
        student: 'S',
        imagePaths: const [],
        date: DateTime(2026),
        items: items,
      ),
    ]);
    expect(csv, contains('판단 이유'));
    expect(csv, contains('"철자 오류"'));
  });
  test('wrong parts must come from the read text and the question is kept', () {
    final withContext = AnswerKey('k', 'Day', const [
      KeyItem(index: 1, answer: 'went', context: 'Yesterday I ___ to school.'),
    ]);
    final item = parseGrading(
      withContext,
      '{"items":[{"index":1,"read":"goed","verdict":"X","wrong":["goed","xx",""]}]}',
    ).single;
    expect(item.wrongParts, ['goed']);
    expect(item.question, 'Yesterday I ___ to school.');
    final copy = GradeItem.fromJson(item.toJson());
    expect(copy.wrongParts, ['goed']);
    expect(copy.question, item.question);
    final right = parseGrading(
      withContext,
      '{"items":[{"index":1,"read":"went","verdict":"O","wrong":["went"]}]}',
    ).single;
    expect(right.wrongParts, isEmpty);
  });
  group('result highlighting', () {
    GradeItem item(String read, List<String> wrong, [String question = '']) =>
        GradeItem(
          index: 1,
          expected: 'receive',
          read: read,
          automaticCorrect: false,
          question: question,
          wrongParts: wrong,
        );
    bool red(TextSpan s) => s.style?.color == const Color(0xffc62828);
    test('only the marked part is red', () {
      final spans = answerSpans(item('recieve', ['ie']));
      expect(spans.map((s) => s.text), ['rec', 'ie', 've']);
      expect(spans.map(red), [false, true, false]);
    });
    test('unmarked or blank answers are red as a whole', () {
      expect(answerSpans(item('apple', [])).single.text, 'apple');
      expect(red(answerSpans(item('apple', [])).single), isTrue);
      expect(answerSpans(item('[blank]', [])).single.text, '(빈칸)');
    });
    test('the answer fills the first blank of the question', () {
      final spans = questionSpans(
        item('recieve', ['ie'], 'Did you ___ my letter? (동사원형)'),
      );
      expect(
        spans.map((s) => (s as TextSpan).text).join(),
        'Did you recieve my letter? (동사원형)',
      );
      final plain = questionSpans(item('recieve', ['ie'], 'Spell: 받다'));
      expect(
        plain.map((s) => (s as TextSpan).text).join(),
        'Spell: 받다\n학생 답  recieve',
      );
    });
  });
}
