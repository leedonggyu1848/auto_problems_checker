import 'models.dart';

String normalize(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), '');

Map<int, Reading> parseReadings(String csv) {
  final rows = <int, Reading>{};
  final invalid = <int>{};
  for (final line in csv.split('\n')) {
    final cells = line.trim().split(',');
    final index = int.tryParse(cells.first.trim());
    if (index == null || index <= 0) continue;
    if (rows.containsKey(index) ||
        cells.length != 3 ||
        !['H', 'L'].contains(cells.last.trim()) ||
        cells[1].trim().isEmpty) {
      invalid.add(index);
      continue;
    }
    rows[index] = Reading(cells[1].trim(), cells[2].trim() == 'H');
  }
  for (final i in invalid) {
    rows[i] = const Reading('?', false);
  }
  return rows;
}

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

int editDistance(String a, String b) {
  var previous = List.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final row = List.filled(b.length + 1, 0);
    row[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final values = [
        row[j - 1] + 1,
        previous[j] + 1,
        previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      ];
      row[j] = values.reduce((x, y) => x < y ? x : y);
    }
    previous = row;
  }
  return previous.last;
}

List<GradeItem> grade(AnswerKey key, String csv) {
  final rows = parseReadings(csv);
  final indices = key.answers.keys.toList()..sort();
  return indices.map((n) {
    final r = rows[n];
    final expected = normalize(key.answers[n]!);
    final word = normalize(r?.word ?? '?');
    String? reason;
    if (r == null) {
      reason = '응답 누락';
    } else if (!r.high || word == '?' || word.isEmpty) {
      reason = '판독 불확실';
    } else if (word != expected &&
        word != '[blank]' &&
        editDistance(expected, word) <= 2) {
      reason = '철자 근접 · 판독 불확실';
    }
    return GradeItem(
      index: n,
      expected: key.answers[n]!,
      read: r?.word ?? '?',
      automaticCorrect: reason == null && word == expected,
      uncertainty: reason,
    );
  }).toList();
}

String resultsCsv(Iterable<GradeResult> results) {
  String cell(Object? s) {
    var text = '${s ?? ''}';
    if (RegExp(r'^[=+\-@\t\r]').hasMatch(text)) text = "'$text";
    return '"${text.replaceAll('"', '""')}"';
  }

  final rows = <List<Object?>>[
    ['시험지', '학생', '점수', '번호', '정답', '판독값', '판정', '불확실 사유', '수동 수정'],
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
        i.override != null,
      ]);
    }
  }
  return '\uFEFF${rows.map((r) => r.map(cell).join(',')).join('\r\n')}';
}
