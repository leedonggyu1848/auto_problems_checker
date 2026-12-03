/// One question of an answer-key reference, detailed enough for a grader
/// model to judge a student's answer.
class KeyItem {
  final int index;

  /// The answer exactly as printed on the key.
  final String answer;

  /// Other answers the key explicitly accepts.
  final List<String> accepted;

  /// What a grader needs to judge this question: the sentence or blank,
  /// choices, required form, hints. Empty when the answer alone suffices.
  final String context;

  /// Why the extractor could not settle this item (several candidates,
  /// missing or unreadable answer). Kept only while reviewing.
  final String? review;

  /// Placeholder answer for an item a person still has to fill in.
  static const unresolved = '_';

  /// Whether a person still has to fill in the answer.
  bool get needsReview => answer.trim().isEmpty || answer.trim() == unresolved;
  const KeyItem({
    required this.index,
    required this.answer,
    this.accepted = const [],
    this.context = '',
    this.review,
  });
  KeyItem copyWith({
    String? answer,
    List<String>? accepted,
    String? context,
    String? Function()? review,
  }) => KeyItem(
    index: index,
    answer: answer ?? this.answer,
    accepted: accepted ?? this.accepted,
    context: context ?? this.context,
    review: review == null ? this.review : review(),
  );
  Map<String, dynamic> toJson() => {
    'index': index,
    'answer': answer,
    if (accepted.isNotEmpty) 'accepted': accepted,
    if (context.isNotEmpty) 'context': context,
    if (review != null) 'review': review,
  };
  factory KeyItem.fromJson(Map<String, dynamic> j) => KeyItem(
    index: j['index'] as int,
    answer: j['answer'] as String,
    accepted: (j['accepted'] as List? ?? []).cast<String>(),
    context: j['context'] as String? ?? '',
    review: j['review'] as String?,
  );
}

List<KeyItem> keyItems(Map<int, String> answers) =>
    [for (final e in answers.entries) KeyItem(index: e.key, answer: e.value)]
      ..sort((a, b) => a.index.compareTo(b.index));

/// A saved answer key: the per-question grading reference.
class AnswerKey {
  final String id;
  final String name;
  final List<KeyItem> items;

  /// Saved answer-key photos in page order; empty for typed keys.
  final List<String> imagePaths;
  const AnswerKey(this.id, this.name, this.items, {this.imagePaths = const []});
  AnswerKey.plain(String id, String name, Map<int, String> answers)
    : this(id, name, keyItems(answers));
  Map<int, String> get answers => {for (final i in items) i.index: i.answer};
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'items': items.map((i) => i.toJson()).toList(),
    if (imagePaths.isNotEmpty) 'imagePaths': imagePaths,
  };
  factory AnswerKey.fromJson(Map<String, dynamic> j) => AnswerKey(
    j['id'] as String,
    j['name'] as String,
    j['items'] is List
        ? [
            for (final i in j['items'] as List)
              KeyItem.fromJson(Map<String, dynamic>.from(i as Map)),
          ]
        : keyItems(
            (j['answers'] as Map<String, dynamic>).map(
              (k, v) => MapEntry(int.parse(k), v as String),
            ),
          ),
    imagePaths: readImagePaths(j),
  );

  /// The reference sent to the grader, without review notes.
  Map<String, dynamic> gradingReference() => {
    'items': [
      for (final i in items)
        {
          'index': i.index,
          'answer': i.answer,
          if (i.accepted.isNotEmpty) 'accepted': i.accepted,
          if (i.context.isNotEmpty) 'context': i.context,
        },
    ],
  };
}

class GradeItem {
  final int index;
  final String expected;
  final String read;
  final bool automaticCorrect;

  /// Why the answer needs a person to check it; such items count as wrong.
  final String? uncertainty;

  /// The grader's short explanation for a wrong answer.
  final String? reason;

  /// The question as the key described it when graded (sentence, blank,
  /// choices); empty when the key had no context.
  final String question;

  /// Parts of [read] the grader judged wrong or unreadable.
  final List<String> wrongParts;
  final bool? override;
  const GradeItem({
    required this.index,
    required this.expected,
    required this.read,
    required this.automaticCorrect,
    this.uncertainty,
    this.reason,
    this.question = '',
    this.wrongParts = const [],
    this.override,
  });
  bool get correct => override ?? automaticCorrect;
  GradeItem corrected(bool? value) => GradeItem(
    index: index,
    expected: expected,
    read: read,
    automaticCorrect: automaticCorrect,
    uncertainty: uncertainty,
    reason: reason,
    question: question,
    wrongParts: wrongParts,
    override: value,
  );
  Map<String, dynamic> toJson() => {
    'index': index,
    'expected': expected,
    'read': read,
    'correct': automaticCorrect,
    'uncertainty': uncertainty,
    if (reason != null) 'reason': reason,
    if (question.isNotEmpty) 'question': question,
    if (wrongParts.isNotEmpty) 'wrongParts': wrongParts,
    'override': override,
  };
  factory GradeItem.fromJson(Map<String, dynamic> j) => GradeItem(
    index: j['index'] as int,
    expected: j['expected'] as String,
    read: j['read'] as String,
    automaticCorrect: j['correct'] as bool,
    uncertainty: j['uncertainty'] as String?,
    reason: j['reason'] as String?,
    question: j['question'] as String? ?? '',
    wrongParts: (j['wrongParts'] as List? ?? []).cast<String>(),
    override: j['override'] as bool?,
  );
}

class GradeResult {
  final String id;
  final String exam;
  final String student;
  final List<String> imagePaths;
  final DateTime date;
  final List<GradeItem> items;
  const GradeResult({
    required this.id,
    required this.exam,
    required this.student,
    required this.imagePaths,
    required this.date,
    required this.items,
  });
  int get correctCount => items.where((i) => i.correct).length;
  double get score => items.isEmpty ? 0 : correctCount / items.length * 100;
  GradeResult withItems(List<GradeItem> value) => GradeResult(
    id: id,
    exam: exam,
    student: student,
    imagePaths: imagePaths,
    date: date,
    items: value,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'exam': exam,
    'student': student,
    'imagePaths': imagePaths,
    'date': date.toIso8601String(),
    'items': items.map((i) => i.toJson()).toList(),
  };
  factory GradeResult.fromJson(Map<String, dynamic> j) => GradeResult(
    id: j['id'] as String,
    exam: j['exam'] as String,
    student: j['student'] as String,
    imagePaths: readImagePaths(j),
    date: DateTime.parse(j['date'] as String),
    items: (j['items'] as List)
        .map((i) => GradeItem.fromJson(Map<String, dynamic>.from(i as Map)))
        .toList(),
  );
}

/// Reads page paths, accepting the single-photo `imagePath` field saved by
/// earlier versions.
List<String> readImagePaths(Map<String, dynamic> j) {
  final paths = j['imagePaths'];
  if (paths is List) return paths.cast<String>().toList();
  final legacy = j['imagePath'];
  return legacy is String ? [legacy] : const [];
}

/// One student's saved answer photos. The answer key comes from the
/// exam name's link, so every submission of an exam shares one key.
///
/// Grading stores its [GradeResult] under the same [id], so a submission is
/// graded when a result with its id exists.
class Submission {
  final String id;
  final String exam;
  final String student;
  final int attempt;
  final List<String> imagePaths;
  final DateTime savedAt;
  final String? error;
  const Submission({
    required this.id,
    required this.exam,
    required this.student,
    required this.attempt,
    required this.imagePaths,
    required this.savedAt,
    this.error,
  });
  Submission withError(String? value) => Submission(
    id: id,
    exam: exam,
    student: student,
    attempt: attempt,
    imagePaths: imagePaths,
    savedAt: savedAt,
    error: value,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'exam': exam,
    'student': student,
    'attempt': attempt,
    'imagePaths': imagePaths,
    'savedAt': savedAt.toIso8601String(),
    'error': error,
  };
  factory Submission.fromJson(Map<String, dynamic> j) => Submission(
    id: j['id'] as String,
    exam: j['exam'] as String,
    student: j['student'] as String,
    attempt: j['attempt'] as int? ?? 1,
    imagePaths: readImagePaths(j),
    savedAt: DateTime.parse(j['savedAt'] as String),
    error: j['error'] as String?,
  );
}
