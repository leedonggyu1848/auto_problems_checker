import 'grading_engine.dart';

class AnswerKeyDraft {
  final String csv;
  final List<String> warnings;
  const AnswerKeyDraft(this.csv, this.warnings);
}

AnswerKeyDraft parseKeyPhotos(String response, int photoCount) {
  final byIndex = <int, List<String>>{};
  final seenPages = <int>{};
  final warnings = <String>[];
  var malformed = false;
  for (final line in response.split('\n').where((s) => s.trim().isNotEmpty)) {
    final cells = line.trim().split(',');
    final page = cells.length == 3 ? int.tryParse(cells[0].trim()) : null;
    final index = cells.length == 3 ? int.tryParse(cells[1].trim()) : null;
    if (page == null ||
        page < 1 ||
        page > photoCount ||
        index == null ||
        index < 1 ||
        cells[2].trim().isEmpty) {
      malformed = true;
      continue;
    }
    seenPages.add(page);
    byIndex.putIfAbsent(index, () => []).add(cells[2].trim());
  }
  final indices = byIndex.keys.toList()..sort();
  final rows = <String>[];
  for (final n in indices) {
    final words = byIndex[n]!;
    final distinct = words.map(normalize).toSet();
    if (distinct.length > 1) {
      rows.add('$n,?');
      warnings.add(
        '$n번 정답이 사진마다 다릅니다: ${words.toSet().join(' / ')}. 원본을 보고 수정하세요.',
      );
    } else {
      rows.add('$n,${words.first}');
      if (words.length > 1) {
        warnings.add('$n번이 중복되어 같은 정답을 하나로 모았습니다. 번호 연결을 확인하세요.');
      }
    }
  }
  for (var p = 1; p <= photoCount; p++) {
    if (!seenPages.contains(p)) {
      warnings.add('$p번째 사진에서 문항이 추출되지 않았습니다. 누락된 정답을 직접 추가하세요.');
    }
  }
  if (malformed) warnings.add('형식이 잘못된 응답 행이 있습니다. 원본의 모든 문항과 비교하세요.');
  return AnswerKeyDraft(rows.join('\n'), warnings);
}
