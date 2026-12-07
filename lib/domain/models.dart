/// One question of an answer-key reference, detailed enough for a grader
/// model to judge a student's answer.
class KeyItem {
  final int index;

  /// The complete question with the printed answer filled in (no blanks),
  /// plus anything else a grader needs such as the translation or choices.
  final String context;

  /// What a person must check because the extractor could not understand
  /// this question's context; null once confirmed.
  final String? review;

  /// Whether a person still has to check this question.
  bool get needsReview => review != null || context.trim().isEmpty;
  const KeyItem({required this.index, required this.context, this.review});
  KeyItem copyWith({String? context, String? Function()? review}) => KeyItem(
    index: index,
    context: context ?? this.context,
    review: review == null ? this.review : review(),
  );
  Map<String, dynamic> toJson() => {
    'index': index,
    'context': context,
    if (review != null) 'review': review,
  };

  /// Reads an item; earlier versions kept the answer apart from the
  /// context, so a separate answer is folded into the context.
  factory KeyItem.fromJson(Map<String, dynamic> j) {
    final context = (j['context'] as String? ?? '').trim();
    final answer = (j['answer'] as String? ?? '').trim();
    return KeyItem(
      index: j['index'] as int,
      context: answer.isEmpty || answer == '_' || context.contains(answer)
          ? context
          : context.isEmpty
          ? answer
          : '$context (정답: $answer)',
      review: j['review'] as String?,
    );
  }
}

/// Items from typed `index -> answer` pairs, the answer being the context.
List<KeyItem> keyItems(Map<int, String> answers) =>
    [for (final e in answers.entries) KeyItem(index: e.key, context: e.value)]
      ..sort((a, b) => a.index.compareTo(b.index));

/// A saved answer key: the per-question grading reference.
class AnswerKey {
  final String id;
  final String name;
  final List<KeyItem> items;

  /// Saved answer-key photos in page order; empty for typed keys.
  final List<String> imagePaths;
  const AnswerKey(this.id, this.name, this.items, {this.imagePaths = const []});
  AnswerKey copyWith({
    String? name,
    List<KeyItem>? items,
    List<String>? imagePaths,
  }) => AnswerKey(
    id,
    name ?? this.name,
    items ?? this.items,
    imagePaths: imagePaths ?? this.imagePaths,
  );

  /// Each question's context by index.
  Map<int, String> get contexts => {for (final i in items) i.index: i.context};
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
      for (final i in items) {'index': i.index, 'context': i.context},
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

  /// Where in [read] the wrong parts are, as `(start, end)` character
  /// offsets. Empty for results graded before positions were requested;
  /// those fall back to finding [wrongParts] in [read].
  final List<(int, int)> wrongSpans;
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
    this.wrongSpans = const [],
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
    wrongSpans: wrongSpans,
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
    if (wrongSpans.isNotEmpty)
      'wrongSpans': [
        for (final (start, end) in wrongSpans) [start, end],
      ],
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
    wrongSpans: [
      for (final span in j['wrongSpans'] as List? ?? [])
        (span[0] as int, span[1] as int),
    ],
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

  /// Whether a teacher has looked the result over. Results saved before
  /// this existed, and every new grading, start unchecked.
  final bool checked;
  const GradeResult({
    required this.id,
    required this.exam,
    required this.student,
    required this.imagePaths,
    required this.date,
    required this.items,
    this.checked = false,
  });
  int get correctCount => items.where((i) => i.correct).length;
  double get score => items.isEmpty ? 0 : correctCount / items.length * 100;
  GradeResult copyWith({
    String? exam,
    String? student,
    List<String>? imagePaths,
    DateTime? date,
    List<GradeItem>? items,
    bool? checked,
  }) => GradeResult(
    id: id,
    exam: exam ?? this.exam,
    student: student ?? this.student,
    imagePaths: imagePaths ?? this.imagePaths,
    date: date ?? this.date,
    items: items ?? this.items,
    checked: checked ?? this.checked,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'exam': exam,
    'student': student,
    'imagePaths': imagePaths,
    'date': date.toIso8601String(),
    'items': items.map((i) => i.toJson()).toList(),
    if (checked) 'checked': true,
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
    checked: j['checked'] as bool? ?? false,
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
  Submission copyWith({
    String? exam,
    String? student,
    int? attempt,
    List<String>? imagePaths,
    DateTime? savedAt,
    String? Function()? error,
  }) => Submission(
    id: id,
    exam: exam ?? this.exam,
    student: student ?? this.student,
    attempt: attempt ?? this.attempt,
    imagePaths: imagePaths ?? this.imagePaths,
    savedAt: savedAt ?? this.savedAt,
    error: error == null ? this.error : error(),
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

/// Groups [submissions] by exam and student in the order each first appears,
/// with each student's attempts sorted in ascending order.
Map<String, Map<String, List<Submission>>> groupSubmissions(
  Iterable<Submission> submissions,
) {
  final groups = <String, Map<String, List<Submission>>>{};
  for (final s in submissions) {
    ((groups[s.exam] ??= {})[s.student] ??= []).add(s);
  }
  for (final students in groups.values) {
    for (final attempts in students.values) {
      attempts.sort((a, b) => a.attempt.compareTo(b.attempt));
    }
  }
  return groups;
}

/// Answer-key photos saved first and sent for extraction later, like a
/// student [Submission]. It becomes an [AnswerKey] once a person confirms
/// the extracted reference.
class KeySheet {
  final String id;
  final String exam;
  final List<String> imagePaths;
  final DateTime savedAt;

  /// Answer-key text typed or pasted instead of photos; null for a photo
  /// sheet. A text sheet has no [imagePaths].
  final String? text;

  /// Extracted reference under review (may still hold `_` answers); null
  /// until extraction succeeds.
  final List<KeyItem>? items;

  /// Why the last extraction failed.
  final String? error;
  const KeySheet({
    required this.id,
    required this.exam,
    required this.imagePaths,
    required this.savedAt,
    this.text,
    this.items,
    this.error,
  });
  KeySheet copyWith({
    String? exam,
    List<String>? imagePaths,
    DateTime? savedAt,
    String? text,
    List<KeyItem>? Function()? items,
    String? Function()? error,
  }) => KeySheet(
    id: id,
    exam: exam ?? this.exam,
    imagePaths: imagePaths ?? this.imagePaths,
    savedAt: savedAt ?? this.savedAt,
    text: text ?? this.text,
    items: items == null ? this.items : items(),
    error: error == null ? this.error : error(),
  );
  int get pendingReview => items?.where((i) => i.needsReview).length ?? 0;
  Map<String, dynamic> toJson() => {
    'id': id,
    'exam': exam,
    'imagePaths': imagePaths,
    'savedAt': savedAt.toIso8601String(),
    if (text != null) 'text': text,
    if (items != null) 'items': [for (final i in items!) i.toJson()],
    if (error != null) 'error': error,
  };
  factory KeySheet.fromJson(Map<String, dynamic> j) => KeySheet(
    id: j['id'] as String,
    exam: j['exam'] as String,
    imagePaths: readImagePaths(j),
    savedAt: DateTime.parse(j['savedAt'] as String),
    text: j['text'] as String?,
    items: j['items'] is List
        ? [
            for (final i in j['items'] as List)
              KeyItem.fromJson(Map<String, dynamic>.from(i as Map)),
          ]
        : null,
    error: j['error'] as String?,
  );
}

/// Tokens used on one local calendar day.
class DailyUsage {
  final int input, output, requests;
  const DailyUsage({this.input = 0, this.output = 0, this.requests = 0});
  int get total => input + output;
  DailyUsage add(int input, int output) => DailyUsage(
    input: this.input + input,
    output: this.output + output,
    requests: requests + 1,
  );
  Map<String, dynamic> toJson() => {
    'input': input,
    'output': output,
    'requests': requests,
  };
  factory DailyUsage.fromJson(Map<String, dynamic> j) => DailyUsage(
    input: j['input'] as int? ?? 0,
    output: j['output'] as int? ?? 0,
    requests: j['requests'] as int? ?? 0,
  );
}

/// The local date as `yyyy-MM-dd`, the key of [DailyUsage] entries.
String dayKey(DateTime t) {
  final d = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}
