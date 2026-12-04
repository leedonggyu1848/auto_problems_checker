import 'dart:convert';

import 'models.dart';

String normalize(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), '');

Map<int, String> parseAnswerKey(String text) {
  final result = <int, String>{};
  for (final line in text.split('\n').where((s) => s.trim().isNotEmpty)) {
    final cells = line.split(',');
    final n = int.tryParse(cells.first.trim());
    if (cells.length != 2 ||
        n == null ||
        n <= 0 ||
        cells[1].trim().isEmpty ||
        cells[1].trim() == '?' ||
        result.containsKey(n)) {
      throw const FormatException(
        '번호와 정답을 한 줄에 하나씩 입력하세요. 중복 번호와 미확인 정답은 저장할 수 없습니다.',
      );
    }
    result[n] = cells[1].trim();
  }
  if (result.isEmpty) throw const FormatException('정답을 하나 이상 입력하세요.');
  return result;
}

/// Decodes the JSON object a model returned, tolerating code fences and
/// text around it.
Map<String, dynamic> decodeModelJson(String response) {
  final start = response.indexOf('{'), end = response.lastIndexOf('}');
  if (start < 0 || end <= start) {
    throw const FormatException('모델 응답에서 JSON을 찾지 못했습니다.');
  }
  final decoded = jsonDecode(response.substring(start, end + 1));
  if (decoded is! Map) throw const FormatException('모델 응답 형식이 올바르지 않습니다.');
  return Map<String, dynamic>.from(decoded);
}

/// Turns the grader's per-question verdicts into grade items for every
/// question of [key]. Unreadable, missing, duplicated or malformed verdicts
/// count as wrong and are marked for a person to check.
List<GradeItem> parseGrading(AnswerKey key, String response) {
  final verdicts = <int, Map<String, dynamic>>{};
  final duplicated = <int>{};
  var malformed = false;
  void record(int index, Map<String, dynamic> entry) {
    if (verdicts.containsKey(index)) duplicated.add(index);
    verdicts[index] = entry;
  }

  try {
    final decoded = decodeModelJson(response);
    final hasCompact =
        decoded.containsKey('ok') || decoded.containsKey('wrong');
    final hasItems = decoded.containsKey('items');
    if (!hasCompact && !hasItems) {
      malformed = true;
    }
    if (decoded.containsKey('ok')) {
      final ok = decoded['ok'];
      if (ok is! List) {
        malformed = true;
      } else {
        for (final entry in ok) {
          if (entry is! int) {
            malformed = true;
            continue;
          }
          record(entry, const {'verdict': 'O'});
        }
      }
    }
    if (decoded.containsKey('wrong')) {
      final wrong = decoded['wrong'];
      if (wrong is! List) {
        malformed = true;
      } else {
        for (final row in wrong) {
          if (row is! Map || row['index'] is! int) {
            malformed = true;
            continue;
          }
          record(row['index'] as int, Map<String, dynamic>.from(row));
        }
      }
    }
    if (decoded.containsKey('items')) {
      final items = decoded['items'];
      if (items is! List) {
        malformed = true;
      } else {
        for (final row in items) {
          if (row is! Map || row['index'] is! int) {
            malformed = true;
            continue;
          }
          record(row['index'] as int, Map<String, dynamic>.from(row));
        }
      }
    }
  } on FormatException {
    malformed = true;
  }
  return [
    for (final item in key.items)
      () {
        final v = verdicts[item.index];
        final rawRead = v?['read'];
        final read = rawRead == null
            ? (v?['verdict'] == 'O' ? '' : '?')
            : '$rawRead';
        final note = (v?['reason'] as String?)?.trim();
        // Punctuation never decides correctness, whatever the grader said.
        final verdict =
            v?['verdict'] == 'X' &&
                read.trim() != '[blank]' &&
                withoutPunctuation(read) == withoutPunctuation(item.context)
            ? 'O'
            : v?['verdict'];
        final String? uncertainty = v == null
            ? (malformed ? '응답 형식 오류' : '응답 누락')
            : duplicated.contains(item.index)
            ? '중복 응답'
            : verdict == 'O' || verdict == 'X'
            ? null
            : (note?.isNotEmpty == true ? note : '판독 불확실');
        final marked = verdict == 'O'
            ? const <(int, int)>[]
            : markedSpans(read, v?['marked']);
        return GradeItem(
          index: item.index,
          expected: item.context,
          read: read,
          automaticCorrect: uncertainty == null && verdict == 'O',
          uncertainty: uncertainty,
          reason:
              uncertainty == null && verdict == 'X' && note?.isNotEmpty == true
              ? note
              : null,
          question: item.context,
          wrongParts: verdict == 'O'
              ? const []
              : marked.isNotEmpty
              ? [for (final (start, end) in marked) read.substring(start, end)]
              : [
                  for (final w in v?['wrong'] as List? ?? [])
                    if (w is String &&
                        withoutPunctuation(w).isNotEmpty &&
                        read.contains(w))
                      w,
                ],
          wrongSpans: marked,
        );
      }(),
  ];
}

/// The wrong parts of [read] as the grader marked them: [marked] is [read]
/// with each wrong part wrapped in `[[` and `]]`. Positions are what tell
/// apart repeated spellings, like the second "the" in "the the". Returns
/// nothing when [marked] is missing, unbalanced or not [read] itself
/// (surrounding spaces aside), and
/// drops punctuation-only parts, which never count as wrong.
List<(int, int)> markedSpans(String read, Object? marked) {
  if (marked is! String) return const [];
  final spans = <(int, int)>[];
  final plain = StringBuffer();
  var at = 0;
  while (at < marked.length) {
    final open = marked.indexOf('[[', at);
    if (open < 0) {
      if (marked.indexOf(']]', at) >= 0) return const [];
      plain.write(marked.substring(at));
      break;
    }
    final close = marked.indexOf(']]', open + 2);
    if (close < 0 || marked.substring(at, open).contains(']]')) {
      return const [];
    }
    final part = marked.substring(open + 2, close);
    if (part.contains('[[')) return const [];
    plain.write(marked.substring(at, open));
    final start = plain.length;
    plain.write(part);
    if (withoutPunctuation(part).isNotEmpty) spans.add((start, plain.length));
    at = close + 2;
  }
  final text = plain.toString();
  if (text.trim() != read.trim()) return const [];
  int lead(String s) => s.length - s.trimLeft().length;
  final shift = lead(read) - lead(text);
  return [for (final (start, end) in spans) (start + shift, end + shift)];
}

final _punctuation = RegExp(r'[.,!?;:"“”«»…/]');

/// [s] without punctuation and with single spaces; apostrophes stay, since
/// they are part of spellings like "doesn't". The " / " between blank parts
/// counts as punctuation.
String withoutPunctuation(String s) =>
    s.replaceAll(_punctuation, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

String resultsCsv(Iterable<GradeResult> results) {
  String cell(Object? s) {
    var text = '${s ?? ''}';
    if (RegExp(r'^[=+\-@\t\r]').hasMatch(text)) text = "'$text";
    return '"${text.replaceAll('"', '""')}"';
  }

  final rows = <List<Object?>>[
    ['시험지', '학생', '점수', '번호', '정답', '판독값', '판정', '확인 필요 사유', '판단 이유', '수동 수정'],
  ];
  for (final r in results) {
    for (final i in r.items) {
      rows.add([
        r.exam,
        r.student,
        r.score.toStringAsFixed(0),
        i.index,
        i.expected,
        i.read,
        i.correct ? 'O' : 'X',
        i.uncertainty,
        i.reason,
        i.override != null,
      ]);
    }
  }
  return '\uFEFF${rows.map((r) => r.map(cell).join(',')).join('\r\n')}';
}
