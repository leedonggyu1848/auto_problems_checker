class AnswerKey {
  final String id;
  final String name;
  final Map<int, String> answers;
  const AnswerKey(this.id, this.name, this.answers);
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'answers': answers.map((k, v) => MapEntry('$k', v)),
  };
  factory AnswerKey.fromJson(Map<String, dynamic> j) => AnswerKey(
    j['id'] as String,
    j['name'] as String,
    (j['answers'] as Map<String, dynamic>).map(
      (k, v) => MapEntry(int.parse(k), v as String),
    ),
  );
}

class Reading {
  final String word;
  final bool high;
  const Reading(this.word, this.high);
}

class GradeItem {
  final int index;
  final String expected;
  final String read;
  final bool automaticCorrect;
  final String? uncertainty;
  final bool? override;
  const GradeItem({
    required this.index,
    required this.expected,
    required this.read,
    required this.automaticCorrect,
    this.uncertainty,
    this.override,
  });
  bool get correct => override ?? automaticCorrect;
  GradeItem corrected(bool? value) => GradeItem(
    index: index,
    expected: expected,
    read: read,
    automaticCorrect: automaticCorrect,
    uncertainty: uncertainty,
    override: value,
  );
  Map<String, dynamic> toJson() => {
    'index': index,
    'expected': expected,
    'read': read,
    'correct': automaticCorrect,
    'uncertainty': uncertainty,
    'override': override,
  };
  factory GradeItem.fromJson(Map<String, dynamic> j) => GradeItem(
    index: j['index'] as int,
    expected: j['expected'] as String,
    read: j['read'] as String,
    automaticCorrect: j['correct'] as bool,
    uncertainty: j['uncertainty'] as String?,
    override: j['override'] as bool?,
  );
}

class GradeResult {
  final String id;
  final String exam;
  final String student;
  final String imagePath;
  final DateTime date;
  final List<GradeItem> items;
  const GradeResult({
    required this.id,
    required this.exam,
    required this.student,
    required this.imagePath,
    required this.date,
    required this.items,
  });
  int get correctCount => items.where((i) => i.correct).length;
  double get score => items.isEmpty ? 0 : correctCount / items.length * 100;
  GradeResult withItems(List<GradeItem> value) => GradeResult(
    id: id,
    exam: exam,
    student: student,
    imagePath: imagePath,
    date: date,
    items: value,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'exam': exam,
    'student': student,
    'imagePath': imagePath,
    'date': date.toIso8601String(),
    'items': items.map((i) => i.toJson()).toList(),
  };
  factory GradeResult.fromJson(Map<String, dynamic> j) => GradeResult(
    id: j['id'] as String,
    exam: j['exam'] as String,
    student: j['student'] as String,
    imagePath: j['imagePath'] as String,
    date: DateTime.parse(j['date'] as String),
    items: (j['items'] as List)
        .map((i) => GradeItem.fromJson(Map<String, dynamic>.from(i as Map)))
        .toList(),
  );
}
