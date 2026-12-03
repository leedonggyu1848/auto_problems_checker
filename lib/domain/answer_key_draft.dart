import 'dart:convert';

import 'grading_engine.dart';
import 'models.dart';

/// An extracted answer-key reference awaiting review.
class AnswerKeyDraft {
  final List<KeyItem> items;
  const AnswerKeyDraft(this.items);
  List<KeyItem> get needsReview => items.where((i) => i.needsReview).toList();
}

/// Reads the extractor's JSON reference. Items the extractor could not
/// settle (a review note, an empty answer, conflicting duplicates) get the
/// `_` placeholder so a person fills them in; nothing is guessed.
AnswerKeyDraft parseKeyReference(String response) {
  final j = decodeModelJson(response);
  final byIndex = <int, List<KeyItem>>{};
  var unusable = 0;
  String text(Object? v) => v is String ? v.trim() : '';
  for (final row in j['items'] as List? ?? []) {
    final index = row is Map ? row['index'] : null;
    if (row is! Map || index is! int || index < 1) {
      unusable++;
      continue;
    }
    var answer = text(row['answer']);
    var review = text(row['review']);
    if (answer.isEmpty || answer == KeyItem.unresolved) {
      answer = KeyItem.unresolved;
      if (review.isEmpty) review = '정답이 보이지 않습니다.';
    } else if (review.isNotEmpty) {
      if (!review.contains(answer)) review = '$review (추출값: $answer)';
      answer = KeyItem.unresolved;
    }
    (byIndex[index] ??= []).add(
      KeyItem(
        index: index,
        answer: answer,
        accepted: [
          for (final a in row['accepted'] as List? ?? [])
            if (text(a).isNotEmpty) text(a),
        ],
        context: text(row['context']),
        review: review.isEmpty ? null : review,
      ),
    );
  }
  if (byIndex.isEmpty && unusable > 0) {
    throw const FormatException('추출 결과에서 문항을 읽지 못했습니다.');
  }
  final items = <KeyItem>[];
  for (final index in byIndex.keys.toList()..sort()) {
    final rows = byIndex[index]!;
    final answers = [
      for (final r in rows)
        if (!r.needsReview) r.answer,
    ];
    final first = rows.firstWhere(
      (r) => !r.needsReview,
      orElse: () => rows.first,
    );
    if (answers.map(normalize).toSet().length > 1) {
      items.add(
        first.copyWith(
          answer: KeyItem.unresolved,
          review: () => '여러 정답 후보: ${answers.toSet().join(' / ')}',
        ),
      );
    } else if (answers.isNotEmpty && rows.any((r) => r.needsReview)) {
      items.add(
        first.copyWith(
          answer: KeyItem.unresolved,
          review: () =>
              '${rows.map((r) => r.review).whereType<String>().first} '
              '(다른 페이지: ${answers.first})',
        ),
      );
    } else {
      items.add(first);
    }
  }
  return AnswerKeyDraft(items);
}

/// The reference as indented JSON for a person to read and edit.
String referenceJson(List<KeyItem> items) =>
    const JsonEncoder.withIndent('  ')
        .convert({'items': items.map((i) => i.toJson()).toList()});

/// Reads a reference a person edited. Unlike [parseKeyReference] it accepts
/// nothing ambiguous and explains the first problem it finds.
List<KeyItem> parseReferenceJson(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException catch (e) {
    final at = e.offset;
    final line = at == null
        ? null
        : '\n'.allMatches(text.substring(0, at.clamp(0, text.length))).length +
              1;
    throw FormatException(
      'JSON 문법 오류${line == null ? '' : ' ($line번째 줄)'}: 쉼표·따옴표·괄호를 확인하세요.',
    );
  }
  final rows = decoded is Map ? decoded['items'] : null;
  if (rows is! List || rows.isEmpty) {
    throw const FormatException('"items" 목록에 문항이 하나 이상 있어야 합니다.');
  }
  final items = <KeyItem>[];
  final seen = <int>{};
  for (final row in rows) {
    final index = row is Map ? row['index'] : null;
    if (row is! Map || index is! int || index < 1) {
      throw const FormatException('모든 문항에 1 이상의 숫자 "index"가 필요합니다.');
    }
    if (!seen.add(index)) throw FormatException('$index번 문항이 중복됩니다.');
    final answer = row['answer'], accepted = row['accepted'] ?? const [];
    final context = row['context'] ?? '', review = row['review'];
    if (answer is! String) {
      throw FormatException('$index번 "answer"는 문자열이어야 합니다.');
    }
    if (accepted is! List || accepted.any((a) => a is! String)) {
      throw FormatException('$index번 "accepted"는 문자열 목록이어야 합니다.');
    }
    if (context is! String || (review != null && review is! String)) {
      throw FormatException('$index번 "context"와 "review"는 문자열이어야 합니다.');
    }
    items.add(
      KeyItem(
        index: index,
        answer: answer.trim(),
        accepted: [
          for (final a in accepted.cast<String>())
            if (a.trim().isNotEmpty) a.trim(),
        ],
        context: context.trim(),
        review: review as String?,
      ),
    );
  }
  return items..sort((a, b) => a.index.compareTo(b.index));
}
