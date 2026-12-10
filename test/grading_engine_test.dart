import 'package:wordmark/ui/workspace_theme.dart' show failureColor;
import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/domain/grading_engine.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/result_screen.dart';

void main() {
  final key = plainKey('1', 'test', {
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
  test('compact ok/wrong format parses verdicts and catches missing or overlapping indices', () {
    final items = parseGrading(key, """
```json
{
  "ok": [1, 4],
  "wrong": [
    {"index": 2, "verdict": "X", "read": "neccessary", "reason": "철자 오류", "wrong": ["cc"]},
    {"index": 3, "verdict": "?", "read": "envir?", "reason": "글씨를 읽을 수 없음"}
  ]
}
```""");
    expect(items[0].correct, isTrue);
    expect(items[0].read, '');
    expect(items[0].uncertainty, isNull);
    expect(items[1].correct, isFalse);
    expect(items[1].reason, '철자 오류');
    expect(items[1].wrongParts, ['cc']);
    expect(items[2].correct, isFalse);
    expect(items[2].uncertainty, '글씨를 읽을 수 없음');
    expect(items[3].correct, isTrue);
    expect(items[4].correct, isFalse);
    expect(items[4].uncertainty, '응답 누락');

    final overlap = parseGrading(
      key,
      '{"ok":[1,1],"wrong":[{"index":1,"verdict":"X","read":"aple"}]}',
    );
    expect(overlap.first.correct, isFalse);
    expect(overlap.first.uncertainty, '중복 응답');

    final emptyObj = parseGrading(key, '{}');
    expect(emptyObj.every((i) => !i.correct), isTrue);
    expect(emptyObj.first.uncertainty, '응답 형식 오류');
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
      KeyItem(index: 1, context: 'Yesterday I went to school. (어제 나는 학교에 갔다.)'),
    ]);
    final copy = AnswerKey.fromJson(full.toJson());
    expect(copy.toJson()['items'].single.containsKey('accepted'), isFalse);
    final ref = copy.gradingReference();
    expect((ref['items'] as List).single.containsKey('accepted'), isFalse);
    expect(ref.containsKey('notes'), isFalse);
    expect((ref['items'] as List).single['context'], contains('went to'));
    final withAccepted = AnswerKey.fromJson({
      'id': 'a',
      'name': 'Old',
      'items': [
        {
          'index': 1,
          'answer': 'went',
          'accepted': ['had gone'],
        },
      ],
    });
    expect(withAccepted.toJson().toString(), isNot(contains('had gone')));
    expect(withAccepted.items.single.context, 'went');
    final withAnswer = AnswerKey.fromJson({
      'id': 'b',
      'name': 'Old',
      'items': [
        {'index': 1, 'answer': 'went', 'context': 'Yesterday I ___ to school.'},
        {'index': 2, 'answer': 'book', 'context': 'I read a book.'},
      ],
    });
    expect(
      withAnswer.items[0].context,
      'Yesterday I ___ to school. (정답: went)',
    );
    expect(withAnswer.items[1].context, 'I read a book.');
    expect(withAnswer.toJson().toString(), isNot(contains('answer')));
    expect((ref['items'] as List).single.containsKey('review'), isFalse);
    final legacy = AnswerKey.fromJson({
      'id': 'o',
      'name': 'Old',
      'answers': {'2': 'book', '1': 'apple'},
    });
    expect(legacy.items.map((i) => i.index), [1, 2]);
    expect(legacy.contexts, {1: 'apple', 2: 'book'});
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
      KeyItem(index: 1, context: 'Yesterday I ___ to school.'),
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
  group('wrong positions', () {
    final key = AnswerKey('k', 'Day', const [
      KeyItem(index: 1, context: 'I like the book on the desk.'),
    ]);
    test('marked text gives the exact place of a repeated spelling', () {
      final item = parseGrading(
        key,
        '{"ok":[],"wrong":[{"index":1,"verdict":"X","read":"on the the desk",'
        '"marked":"on the [[the]] desk"}]}',
      ).single;
      expect(item.wrongSpans, [(7, 10)]);
      expect(item.wrongParts, ['the']);
      final copy = GradeItem.fromJson(item.toJson());
      expect(copy.wrongSpans, [(7, 10)]);
      expect(copy.corrected(false).wrongSpans, [(7, 10)]);
    });
    test('marks that do not reproduce the read text are ignored', () {
      expect(markedSpans('on the the desk', 'on [[a]] the desk'), isEmpty);
      expect(markedSpans('on the desk', 'on [[the desk'), isEmpty);
      expect(markedSpans('on the desk', 'on the]] desk'), isEmpty);
      expect(markedSpans('on the desk', null), isEmpty);
      expect(markedSpans('desk.', 'desk[[.]]'), isEmpty);
      expect(markedSpans(' goed', '[[goed]]'), [(1, 5)]);
    });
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
    bool red(TextSpan s) => s.style?.color == failureColor;
    test('reference emphasizes only the replacement in matching context', () {
      const sample = GradeItem(
        index: 1,
        expected: 'I saw her.',
        read: 'I see her.',
        wrongParts: ['see'],
        automaticCorrect: false,
      );
      final spans = referenceSpans(sample);
      expect(spans.map((span) => span.text), ['I ', 'saw', ' her.']);
      expect(spans[1].style?.fontWeight, FontWeight.bold);
      expect(referenceSpans(item('I see her.', ['see'])).single.style, isNull);
    });
    test('only the marked part is red', () {
      final spans = answerSpans(item('recieve', ['ie']));
      expect(spans.map((s) => s.text), ['rec', 'ie', 've']);
      expect(spans.map(red), [false, true, false]);
    });
    test('a grader position marks only that occurrence', () {
      final spans = answerSpans(
        GradeItem(
          index: 1,
          expected: 'on the desk',
          read: 'on the the desk',
          automaticCorrect: false,
          wrongParts: const ['the'],
          wrongSpans: const [(7, 10)],
        ),
      );
      expect(spans.map((s) => s.text), ['on the ', 'the', ' desk']);
      expect(spans.map(red), [false, true, false]);
    });
    test('a repeated spelling without a position is not guessed', () {
      final whole = answerSpans(item('on the the desk', ['the']));
      expect(whole.single.text, 'on the the desk');
      expect(red(whole.single), isTrue);
      final inside = answerSpans(item('I believe I recieve', ['ie']));
      expect(inside.single.text, 'I believe I recieve');
      final both = answerSpans(item('goed and goed', ['goed', 'goed']));
      expect(both.map((s) => s.text), ['goed', ' and ', 'goed']);
      expect(both.map(red), [true, false, true]);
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
  group('punctuation is not part of correctness', () {
    final key = AnswerKey('k', 'Day', const [
      KeyItem(index: 1, context: 'used black in some of his paintings.'),
      KeyItem(index: 2, context: 'The great artists were close friends.'),
      KeyItem(index: 3, context: "Why doesn't she have eyebrows?"),
    ]);
    test('an X that differs only by punctuation becomes O', () {
      final items = parseGrading(key, """
{"items":[
 {"index":1,"read":"used black in some of his paintings","verdict":"X","reason":"마침표 누락","wrong":["paintings"]},
 {"index":2,"read":"The great artists, were close friends","verdict":"X"},
 {"index":3,"read":"Why doesnt she have eyebrows","verdict":"X","wrong":["doesnt"]}
]}""");
      expect(items[0].correct, isTrue);
      expect(items[0].reason, isNull);
      expect(items[0].wrongParts, isEmpty);
      expect(items[1].correct, isTrue);
      expect(items[2].correct, isFalse, reason: 'apostrophes are spelling');
      expect(items[2].wrongParts, ['doesnt']);
    });
    test(
      'word or case differences stay wrong; punctuation-only marks drop',
      () {
        final items = parseGrading(key, """
{"items":[
 {"index":1,"read":"used black in some of her paintings.","verdict":"X","wrong":["her","."]},
 {"index":2,"read":"the great artists were close friends","verdict":"X","wrong":["the"]},
 {"index":3,"read":"[blank]","verdict":"X"}
]}""");
        expect(items[0].correct, isFalse);
        expect(items[0].wrongParts, ['her']);
        expect(items[1].correct, isFalse);
        expect(items[2].correct, isFalse);
      },
    );
    test('helper strips punctuation but keeps apostrophes', () {
      expect(
        withoutPunctuation('The great / artists, / were.'),
        'The great artists were',
      );
      expect(withoutPunctuation("doesn't?"), "doesn't");
    });
  });
  test('multi-blank questions show the answer after the question', () {
    final spans = questionSpans(
      const GradeItem(
        index: 1,
        expected: 'a / b',
        read: 'x y',
        automaticCorrect: false,
        question: '__ French __ Monet',
      ),
    );
    expect(
      spans.map((s) => (s as TextSpan).text).join(),
      '__ French __ Monet\n학생 답  x y',
    );
  });
}

AnswerKey plainKey(String id, String name, Map<int, String> answers) =>
    AnswerKey(id, name, [
      for (final entry in answers.entries)
        KeyItem(index: entry.key, context: entry.value),
    ]);
