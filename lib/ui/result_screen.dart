import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../domain/grading_status.dart';
import '../domain/models.dart';
import 'widgets.dart';

class ResultScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback onNext;
  final VoidCallback? onDeleted;
  final EdgeInsets padding;
  const ResultScreen({
    required this.controller,
    required this.onNext,
    this.onDeleted,
    this.padding = const EdgeInsets.all(16),
    super.key,
  });
  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

const _maxContentWidth = 760.0;

class _ResultScreenState extends State<ResultScreen> {
  final selected = <int>{};
  final _scroll = ScrollController();
  List<GradeItem>? previousItems;
  String? activeId;
  bool showCorrect = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Whether [value] would change [i]: true/false only for items currently
  /// judged the other way, null only for items with a manual override.
  bool changes(GradeItem i, bool? value) =>
      value == null ? i.override != null : i.correct != value;

  Future<void> apply(bool? value, {bool allItems = false}) async {
    final c = widget.controller;
    final before = c.current!;
    final updated = before.copyWith(
      items: before.items
          .map(
            (i) => (allItems || selected.contains(i.index)) && changes(i, value)
                ? i.corrected(value)
                : i,
          )
          .toList(),
    );
    final ok = await c.run('수정 저장 중', () async {
      await c.saveResult(updated);
      return true;
    }, stage: DiagnosticStage.saveReview);
    if (ok == true && mounted) {
      setState(() {
        previousItems = before.items;
        selected.clear();
      });
    }
  }

  Future<void> undo() async {
    final c = widget.controller;
    final restored = c.current!.copyWith(items: previousItems!);
    final ok = await c.run('되돌리는 중', () async {
      await c.saveResult(restored);
      return true;
    }, stage: DiagnosticStage.saveReview);
    if (ok == true && mounted) setState(() => previousItems = null);
  }

  Future<void> deleteCurrent(GradeResult r) async {
    final c = widget.controller;
    final linked = c.submissions.where((s) => s.id == r.id).toList();
    final photos = <String>{
      ...r.imagePaths,
      for (final s in linked) ...s.imagePaths,
    };
    final notice = linked.isNotEmpty && photos.isNotEmpty
        ? '연결된 답안과 사진 ${photos.length}장도 함께 삭제합니다.'
        : linked.isNotEmpty
        ? '연결된 답안도 함께 삭제합니다.'
        : photos.isNotEmpty
        ? '사진 ${photos.length}장도 함께 삭제합니다.'
        : '이 채점 결과를 삭제합니다.';
    final yes = await confirm(
      context,
      title: '${r.student} · ${r.exam} 삭제',
      body: notice,
      action: '삭제',
      destructive: true,
    );
    if (yes != true || !mounted) return;
    final ok = await c.run('삭제 중', () async {
      await c.deleteResults([r.id]);
      return true;
    }, stage: DiagnosticStage.deleteRecords);
    if (ok == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('삭제됨')));
      (widget.onDeleted ?? widget.onNext)();
    }
  }

  /// Unchecked results other than [r], starting after it in list order and
  /// wrapping around, so the first is the one to check next.
  List<GradeResult> nextUnchecked(GradeResult r) {
    final queue = widget.controller.uncheckedResults;
    final at = queue.indexWhere((x) => x.id == r.id);
    return [
      ...queue.skip(at + 1),
      ...queue.take(at < 0 ? 0 : at),
    ].where((x) => x.id != r.id).toList();
  }

  void open(GradeResult r) {
    widget.controller.current = r;
    // The controller does not announce [current]; rebuild to show it.
    setState(() {});
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// Marks [r] checked and moves on to the next unchecked result, if any.
  Future<void> markChecked(GradeResult r, GradeResult? next) async {
    final c = widget.controller;
    final ok = await c.run('확인 저장 중', () async {
      await c.setChecked(r.id, true);
      return true;
    }, stage: DiagnosticStage.saveReview);
    if (ok != true || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            next == null
                ? '${r.student} ${StatusLabel.checked} · ${StatusLabel.unchecked} 답안 없음'
                : '${r.student} ${StatusLabel.checked} · 다음: ${next.student}',
          ),
        ),
      );
    if (next != null) {
      open(c.results.firstWhere((x) => x.id == next.id, orElse: () => next));
    }
  }

  Future<void> unmarkChecked(GradeResult r) => widget.controller.run(
    '확인 취소 중',
    () => widget.controller.setChecked(r.id, false),
    stage: DiagnosticStage.saveReview,
  );

  /// The unchecked results after this one, to open the next straight away.
  Widget nextList(BuildContext context, List<GradeResult> next) {
    final c = widget.controller;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${StatusLabel.unchecked} ${next.length}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          if (next.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('${StatusLabel.unchecked} 답안이 없습니다.'),
            )
          else
            for (final x in next)
              ListTile(
                key: ValueKey(('next', x.id)),
                contentPadding: EdgeInsets.zero,
                leading: const Tooltip(
                  message: StatusLabel.unchecked,
                  excludeFromSemantics: true,
                  child: Icon(
                    Icons.rate_review_outlined,
                    color: reviewColor,
                    semanticLabel: StatusLabel.unchecked,
                  ),
                ),
                title: Text(x.student),
                subtitle: Text(
                  [
                    x.exam,
                    if (c.attemptOf(x) case final n?) '$n회차',
                  ].join(' · '),
                ),
                trailing: Text(
                  '${x.score.toStringAsFixed(0)}점',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                onTap: () => open(x),
              ),
        ],
      ),
    );
  }

  Widget section(
    BuildContext context,
    String title,
    List<GradeItem> items,
    GradeResult result,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        for (final i in items) tile(context, i, result),
      ],
    ),
  );

  Widget correctSection(
    BuildContext context,
    List<GradeItem> items,
    GradeResult result,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => showCorrect = !showCorrect),
          child: Row(
            children: [
              Text(
                '정답 ${items.length}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: showCorrect ? .5 : 0,
                duration: WorkspaceMotion.time(
                  context,
                  showCorrect ? 180 : 140,
                ),
                curve: WorkspaceMotion.settle,
                child: const Icon(Icons.expand_more),
              ),
            ],
          ),
        ),
        AnimatedSize(
          duration: WorkspaceMotion.time(context, 180),
          reverseDuration: WorkspaceMotion.time(context, 140),
          curve: WorkspaceMotion.settle,
          alignment: Alignment.topCenter,
          child: showCorrect
              ? Column(
                  children: [
                    const SizedBox(height: 12),
                    for (final i in items) tile(context, i, result),
                  ],
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    ),
  );

  Widget _originalButton(BuildContext context, GradeResult result) =>
      IconButton(
        icon: const Icon(Icons.photo_outlined),
        tooltip: result.imagePaths.length > 1
            ? '원본 보기 (${result.imagePaths.length}장)'
            : '원본 보기',
        onPressed: () => showDialog<void>(
          context: context,
          animationStyle: WorkspaceMotion.dialog(context),
          builder: (_) => OriginalViewer(
            result.imagePaths,
            controller: widget.controller,
            exportName: '${result.student}_채점지',
          ),
        ),
      );

  bool get _androidPhone =>
      Theme.of(context).platform == TargetPlatform.android &&
      MediaQuery.sizeOf(context).width < 600;

  /// One question in full, with the student's answer in
  /// place and the parts judged wrong in red. Tapping selects it.
  Widget tile(BuildContext context, GradeItem i, GradeResult result) {
    final on = selected.contains(i.index);
    void toggle() => setState(() {
      if (on) {
        selected.remove(i.index);
      } else {
        selected.add(i.index);
      }
    });

    final unsure = !i.correct && i.uncertainty != null;
    final note = i.correct ? null : i.uncertainty ?? i.reason;
    final separatePrompt = i.question.isNotEmpty && i.question != i.expected;
    final manuscript = TextStyle(
      fontFamily: 'Georgia',
      fontFamilyFallback: const ['Noto Serif', 'serif'],
      fontSize: _androidPhone ? 18 : 21,
      height: 1.4,
      color: ink,
    );
    return Semantics(
      label:
          '${i.index}번 ${i.correct
              ? '정답'
              : unsure
              ? StatusLabel.uncertain
              : '오답'}',
      selected: on,
      button: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: on ? selectedFill : Colors.transparent,
          shape: const Border(top: BorderSide(color: neutralBorder)),
          child: InkWell(
            onTap: toggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (unsure)
                        const Tooltip(
                          message: StatusLabel.uncertain,
                          excludeFromSemantics: true,
                          child: Icon(
                            Icons.warning_amber_rounded,
                            color: reviewColor,
                            semanticLabel: StatusLabel.uncertain,
                          ),
                        )
                      else
                        Text(
                          i.correct ? 'O' : 'X',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: i.correct ? correctColor : failureColor,
                          ),
                        ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Wrap(
                          spacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '${i.index}번',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            if (i.override != null)
                              const Text(
                                '수동 수정',
                                style: TextStyle(
                                  color: Colors.black54,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Checkbox(
                        value: on,
                        semanticLabel: '${i.index}번 선택',
                        onChanged: (_) => toggle(),
                      ),
                      if (result.imagePaths.isNotEmpty)
                        _originalButton(context, result),
                    ],
                  ),
                  const Text(
                    '학생 답안',
                    style: TextStyle(
                      fontSize: 12,
                      color: mutedInk,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text.rich(
                    TextSpan(
                      style: manuscript,
                      children: separatePrompt
                          ? questionSpans(i)
                          : answerSpans(i),
                    ),
                  ),
                  if (i.expected.isNotEmpty &&
                      (!i.correct || i.expected != i.read)) ...[
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.subdirectory_arrow_right,
                            color: correctionInk,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '채점 기준',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: correctionInk,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text.rich(
                                TextSpan(children: referenceSpans(i)),
                                style: TextStyle(
                                  fontFamily: 'Georgia',
                                  fontFamilyFallback: const [
                                    'Noto Serif',
                                    'serif',
                                  ],
                                  fontSize: _androidPhone ? 16 : 18,
                                  height: 1.4,
                                  color: correctionInk,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (note != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        note,
                        style: const TextStyle(
                          color: mutedInk,
                          fontSize: 14,
                          height: 1.45,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool pick(GradeResult r, bool? value) =>
      r.items.any((i) => selected.contains(i.index) && changes(i, value));

  @override
  Widget build(BuildContext context) {
    final c = widget.controller, r = c.current;
    if (r == null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxContentWidth),
          child: const Panel(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('채점 결과 없음'),
            ),
          ),
        ),
      );
    }
    if (activeId != r.id) {
      activeId = r.id;
      selected.clear();
      previousItems = null;
    }
    final hasOverrides = r.items.any((item) => item.override != null);
    final right = r.items.where((i) => i.correct).toList(),
        wrong = r.items.where((i) => !i.correct).toList(),
        incorrect = wrong.where((i) => i.uncertainty == null).toList(),
        uncertain = wrong.where((i) => i.uncertainty != null).toList();
    final counts = (
      correct: right.length,
      incorrect: incorrect.length,
      uncertain: uncertain.length,
    );
    final saved = c.results.any((x) => x.id == r.id);
    final next = nextUnchecked(r);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _resultHeading(r, c, saved: saved),
        _scoreSummary(r, counts),
        _questionGroups(
          wrong,
          incorrect,
          context,
          uncertain,
          right,
          r,
          check: saved ? _checkActions(r, next.firstOrNull) : null,
        ),
        // Without questions there is no tile to open the photos from.
        if (r.items.isEmpty && r.imagePaths.isNotEmpty)
          _originalButton(context, r),
        const SizedBox(height: 16),
        nextList(context, next),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            padding: widget.padding,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _maxContentWidth),
                child: SizedBox(width: double.infinity, child: content),
              ),
            ),
          ),
        ),
        if (selected.isNotEmpty || previousItems != null || hasOverrides)
          _correctionBar(r, hasOverrides: hasOverrides),
      ],
    );
  }

  Widget _questionGroups(
    List<GradeItem> wrong,
    List<GradeItem> incorrect,
    BuildContext context,
    List<GradeItem> uncertain,
    List<GradeItem> right,
    GradeResult r, {
    Widget? check,
  }) => Panel(
    flat: true,
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (wrong.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('모든 문항이 정답입니다.'),
          )
        else ...[
          if (uncertain.isNotEmpty)
            section(
              context,
              '${StatusLabel.uncertain} ${uncertain.length}',
              uncertain,
              r,
            ),
          if (incorrect.isNotEmpty)
            section(context, '오답 ${incorrect.length}', incorrect, r),
        ],
        // Right under the items to review, so checking needs no scroll back.
        if (check != null)
          Padding(padding: const EdgeInsets.only(bottom: 20), child: check),
        if (right.isNotEmpty) correctSection(context, right, r),
      ],
    ),
  );

  Widget _correctionBar(GradeResult r, {required bool hasOverrides}) {
    final busy = widget.controller.busy;
    final overrides = r.items.where((item) => item.override != null).length;
    // Full-width background; the actions line up with the content column.
    return Material(
      elevation: 3,
      // Same order as the scrolling body (padding, then the width cap), so
      // the actions start exactly where the content column starts.
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: widget.padding.horizontal / 2,
          vertical: 8,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxContentWidth),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (selected.isNotEmpty) ...[
                    Text('${selected.length}개 선택됨'),
                    OutlinedButton(
                      onPressed: !busy && pick(r, true)
                          ? () => apply(true)
                          : null,
                      child: const Text('정답으로'),
                    ),
                    OutlinedButton(
                      onPressed: !busy && pick(r, false)
                          ? () => apply(false)
                          : null,
                      child: const Text('오답으로'),
                    ),
                    OutlinedButton(
                      onPressed: !busy && pick(r, null)
                          ? () => apply(null)
                          : null,
                      child: const Text('자동 판정'),
                    ),
                  ] else if (overrides > 0)
                    Text('수동 수정 $overrides개')
                  else if (previousItems != null)
                    const Text('방금 한 수정'),
                  if (previousItems != null)
                    TextButton.icon(
                      onPressed: busy ? null : undo,
                      icon: const Icon(Icons.undo),
                      label: const Text('되돌리기'),
                    ),
                  if (hasOverrides)
                    TextButton.icon(
                      onPressed: busy
                          ? null
                          : () => apply(null, allItems: true),
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('모두 되돌리기'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _scoreSummary(
    GradeResult r,
    ({int correct, int incorrect, int uncertain}) counts,
  ) {
    final scoreSize = _androidPhone ? 18.0 : 20.0;
    final tip = '${StatusLabel.uncertain} ${counts.uncertain}개는 0점으로 계산됩니다';
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Wrap(
        spacing: 14,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (label, value) in [
            ('점수', '${r.score.toStringAsFixed(0)}점'),
            ('O 정답', '${counts.correct}'),
            ('X 오답', '${counts.incorrect}'),
            (StatusLabel.uncertain, '${counts.uncertain}'),
          ])
            Panel(
              flat: true,
              padding: EdgeInsets.zero,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: const TextStyle(fontSize: 12, color: mutedInk),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: label == '점수' ? scoreSize : 14,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                  if (label == '점수' && counts.uncertain > 0)
                    Tooltip(
                      message: tip,
                      excludeFromSemantics: true,
                      child: Icon(
                        Icons.info_outline,
                        size: 14,
                        color: mutedInk,
                        semanticLabel: tip,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// The title with the way back and, for a saved result, a menu holding
  /// 결과 삭제, kept away from the questions being reviewed.
  Widget _resultHeading(
    GradeResult r,
    AppController c, {
    required bool saved,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            TextButton.icon(
              onPressed: widget.onNext,
              icon: const Icon(Icons.arrow_back, size: 18),
              label: const Text('채점 목록'),
            ),
            const Spacer(),
            if (saved)
              PopupMenuButton<String>(
                popUpAnimationStyle: WorkspaceMotion.menu(context),
                tooltip: '더 보기',
                onSelected: (v) {
                  if (v == 'delete') deleteCurrent(r);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      leading: Icon(Icons.delete_outline),
                      title: Text('결과 삭제'),
                    ),
                  ),
                ],
              ),
          ],
        ),
        Text(r.exam, style: Theme.of(context).textTheme.bodySmall),
        Text(
          [r.student, if (c.attemptOf(r) case final n?) '$n회차'].join(' · '),
          style: Theme.of(context).textTheme.headlineSmall
              ?.copyWith(fontSize: _androidPhone ? 20 : null),
        ),
      ],
    ),
  );

  /// Marks the saved result [r] checked (moving on to [next]) or unchecks it.
  Widget _checkActions(GradeResult r, GradeResult? next) => Wrap(
    key: const ValueKey('check-actions'),
    spacing: 12,
    runSpacing: 12,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      if (r.checked) ...[
        const Chip(
          avatar: Tooltip(
            message: StatusLabel.checked,
            excludeFromSemantics: true,
            child: Icon(
              Icons.check_circle,
              color: correctColor,
              size: 18,
              semanticLabel: StatusLabel.checked,
            ),
          ),
          label: Text(StatusLabel.checked),
        ),
        OutlinedButton(
          onPressed: () => unmarkChecked(r),
          child: const Text('확인 취소'),
        ),
      ] else ...[
        if (next == null)
          FilledButton.icon(
            onPressed: () => markChecked(r, next),
            icon: const Tooltip(
              message: StatusLabel.checked,
              excludeFromSemantics: true,
              child: Icon(
                Icons.check_circle,
                semanticLabel: StatusLabel.checked,
              ),
            ),
            label: const Text(StatusLabel.checked),
          )
        else
          Tooltip(
            message: '${StatusLabel.checked}로 표시하고 ${next.student} 답안 열기',
            child: FilledButton.icon(
              onPressed: () => markChecked(r, next),
              iconAlignment: IconAlignment.end,
              icon: const Icon(
                Icons.arrow_forward,
                semanticLabel: '다음 학생으로 이동',
              ),
              label: Text('확인 · 다음 ${next.student}'),
            ),
          ),
      ],
    ],
  );
}

/// The question with the student's answer placed in its blank (`__`) when
/// it has exactly one, otherwise the question followed by the answer.
List<InlineSpan> questionSpans(GradeItem i) {
  final answer = answerSpans(i);
  final blanks = RegExp(r'_{2,}').allMatches(i.question).toList();
  final blank = blanks.length == 1 ? blanks.single : null;
  if (i.question.isEmpty) {
    return [
      const TextSpan(
        text: '학생 답  ',
        style: TextStyle(color: Colors.black54),
      ),
      ...answer,
    ];
  }
  if (blank == null) {
    return [
      TextSpan(text: i.question),
      const TextSpan(
        text: '\n학생 답  ',
        style: TextStyle(color: Colors.black54),
      ),
      ...answer,
    ];
  }
  return [
    TextSpan(text: i.question.substring(0, blank.start)),
    ...answer,
    TextSpan(text: i.question.substring(blank.end)),
  ];
}

/// The student's answer, underlined, with the parts judged wrong in red.
/// When the wrong parts are unknown or cannot be placed for sure, the whole
/// answer is red rather than a guessed part.
List<TextSpan> answerSpans(GradeItem i) {
  final markColor = i.uncertainty == null ? failureColor : reviewColor;
  final wrong = TextStyle(
    color: markColor,
    fontWeight: FontWeight.w600,
    decoration: TextDecoration.underline,
    decorationColor: markColor,
    decorationStyle: i.uncertainty == null
        ? TextDecorationStyle.solid
        : TextDecorationStyle.dotted,
  );
  const plain = TextStyle(color: ink);
  final read = i.read.trim();
  if (i.correct && (read.isEmpty || read == '[blank]')) {
    return const [TextSpan(text: '(정답으로 판정됨)', style: plain)];
  }
  if (read.isEmpty || read == '[blank]') {
    return [TextSpan(text: '(빈칸)', style: wrong)];
  }
  if (i.correct) return [TextSpan(text: read, style: plain)];
  final marked = wrongMarks(i);
  if (marked == null) return [TextSpan(text: read, style: wrong)];
  final spans = <TextSpan>[];
  var start = 0;
  for (var k = 1; k <= read.length; k++) {
    if (k == read.length || marked[k] != marked[start]) {
      spans.add(
        TextSpan(
          text: read.substring(start, k),
          style: marked[start] ? wrong : plain,
        ),
      );
      start = k;
    }
  }
  return spans;
}

/// Emphasize a replacement only when the unchanged context matches exactly.
List<TextSpan> referenceSpans(GradeItem item) {
  final reference = item.expected;
  final plain = [TextSpan(text: reference)];
  if (item.correct || item.uncertainty != null) return plain;
  final marks = wrongMarks(item);
  if (marks == null) return plain;
  final start = marks.indexOf(true);
  final end = marks.lastIndexOf(true) + 1;
  if (start < 0 || marks.getRange(start, end).contains(false)) return plain;
  final read = item.read.trim();
  final prefix = read.substring(0, start), suffix = read.substring(end);
  final stop = reference.length - suffix.length;
  if (stop <= start ||
      !reference.startsWith(prefix) ||
      !reference.endsWith(suffix)) {
    return plain;
  }
  return [
    TextSpan(text: prefix),
    TextSpan(
      text: reference.substring(start, stop),
      style: const TextStyle(
        fontWeight: FontWeight.bold,
        decoration: TextDecoration.underline,
        decorationColor: correctionInk,
      ),
    ),
    TextSpan(text: suffix),
  ];
}

/// Which characters of the trimmed answer are wrong, or null when that is
/// unknown. Positions from the grader are used as given. Older results only
/// name the wrong text: each one is placed only where it is unambiguous,
/// meaning it occurs in the answer exactly as often as it was named, so a
/// repeated spelling is never marked at a guessed occurrence.
List<bool>? wrongMarks(GradeItem i) {
  final raw = i.read, read = raw.trim();
  final lead = raw.length - raw.trimLeft().length;
  final marked = List.filled(read.length, false);
  void mark(int start, int end) {
    for (
      var k = start.clamp(0, read.length);
      k < end.clamp(0, read.length);
      k++
    ) {
      marked[k] = true;
    }
  }

  if (i.wrongSpans.isNotEmpty) {
    for (final (start, end) in i.wrongSpans) {
      mark(start - lead, end - lead);
    }
  } else {
    final named = <String, int>{};
    for (final part in i.wrongParts) {
      if (part.isNotEmpty) named[part] = (named[part] ?? 0) + 1;
    }
    for (final MapEntry(key: part, value: count) in named.entries) {
      final found = <int>[];
      for (
        var at = read.indexOf(part);
        at >= 0;
        at = read.indexOf(part, at + 1)
      ) {
        found.add(at);
      }
      if (found.isEmpty) continue;
      if (found.length != count) return null;
      for (final at in found) {
        mark(at, at + part.length);
      }
    }
  }
  return marked.contains(true) ? marked : null;
}
