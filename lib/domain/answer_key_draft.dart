import 'dart:convert';

import 'grading_engine.dart';
import 'models.dart';

/// An extracted answer-key reference awaiting review.
class AnswerKeyDraft {
  final List<KeyItem> items;
  const AnswerKeyDraft(this.items);
  List<KeyItem> get needsReview => items.where((i) => i.needsReview).toList();
}

/// Reads the extractor's JSON reference. Questions whose context the
/// extractor could not understand keep its review note; an empty context or
/// one question read differently on two pages gets a note too.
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
    final context = text(row['context']);
    final review = text(row['review']);
    (byIndex[index] ??= []).add(
      KeyItem(
        index: index,
        context: context,
        review: review.isNotEmpty
            ? review
            : context.isEmpty
            ? '문항 내용을 읽지 못했습니다.'
            : null,
      ),
    );
  }
  if (byIndex.isEmpty && unusable > 0) {
    throw const FormatException('추출 결과에서 문항을 읽지 못했습니다.');
  }
  final items = <KeyItem>[];
  for (final index in byIndex.keys.toList()..sort()) {
    final rows = byIndex[index]!;
    final contexts = [
      for (final r in rows)
        if (r.context.isNotEmpty) r.context,
    ];
    final first = rows.firstWhere(
      (r) => r.context.isNotEmpty,
      orElse: () => rows.first,
    );
    if (contexts.map(withoutPunctuation).map(normalize).toSet().length > 1) {
      items.add(
        first.copyWith(
          review: () => '페이지마다 내용이 다릅니다: ${contexts.toSet().join(' / ')}',
        ),
      );
    } else {
      items.add(
        first.copyWith(
          review: () =>
              rows.map((r) => r.review).whereType<String>().firstOrNull,
        ),
      );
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
    for (final unused in ['answer', 'accepted']) {
      if (row.containsKey(unused)) {
        throw FormatException(
          '$index번: "$unused"는 쓰지 않습니다. 정답을 채운 문장을 "context"에 두세요.',
        );
      }
    }
    final context = row['context'], review = row['review'];
    if (context is! String || (review != null && review is! String)) {
      throw FormatException('$index번 "context"와 "review"는 문자열이어야 합니다.');
    }
    items.add(
      KeyItem(index: index, context: context.trim(), review: review as String?),
    );
  }
  return items..sort((a, b) => a.index.compareTo(b.index));
}
