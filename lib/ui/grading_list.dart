import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../domain/grading_engine.dart';
import '../domain/models.dart';
import 'widgets.dart';
import 'grading_progress.dart';
import '../domain/grading_status.dart';

const _primaryFilters = [
  GradingListFilter.all,
  GradingListFilter.notRequested,
  GradingListFilter.unchecked,
];
const _moreFilters = [
  GradingListFilter.queued,
  GradingListFilter.sending,
  GradingListFilter.unlinked,
  GradingListFilter.failed,
  GradingListFilter.checked,
];

/// "20초", "1분 20초" or "1시간 5분": how long a request has been sending.
String elapsedLabel(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  if (h > 0) return '$h시간 $m분';
  if (m > 0) return '$m분 $s초';
  return '$s초';
}

const _red = Color(0xffad5547), _amber = Color(0xff976422);

/// Saved answers grouped by exam: each exam links one answer key, and
/// grading is sent per student or for a whole exam.
class GradingList extends StatefulWidget {
  final AppController controller;
  final VoidCallback onResult, onSettings;

  /// Opens a submission's photos for cropping and other edits.
  final void Function(Submission) onEdit;
  const GradingList({
    required this.controller,
    required this.onResult,
    required this.onSettings,
    required this.onEdit,
    super.key,
  });
  @override
  State<GradingList> createState() => _GradingListState();
}

class _GradingListState extends State<GradingList> {
  GradingListFilter get filter => widget.controller.gradingListFilter;
  late final search = TextEditingController(
    text: widget.controller.gradingListSearch,
  );
  DateTime? get date => widget.controller.gradingListDate;
  set date(DateTime? value) => widget.controller.gradingListDate = value;
  ({String id, GlobalKey key})? _returnTarget;

  /// Rebuilds every second while a request is sending, to show its time.
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncTicker);
    _syncTicker();
    final c = widget.controller;
    final id = c.gradingListRevealId;
    c.gradingListRevealId = null;
    if (id != null) {
      final key = GlobalKey();
      _returnTarget = (id: id, key: key);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _returnTarget = null;
        final target = key.currentContext;
        if (mounted && target != null) {
          Scrollable.ensureVisible(target, alignment: 0.5);
        }
      });
    }
  }

  @override
  void didUpdateWidget(GradingList old) {
    super.didUpdateWidget(old);
    if (old.controller == widget.controller) return;
    search.text = widget.controller.gradingListSearch;
    old.controller.removeListener(_syncTicker);
    widget.controller.addListener(_syncTicker);
    _syncTicker();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncTicker);
    _ticker?.cancel();
    search.dispose();
    super.dispose();
  }

  void _syncTicker() {
    final sending = widget.controller.gradingCount(GradingStatus.sending) > 0;
    if (!sending) {
      _ticker?.cancel();
      _ticker = null;
    } else {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  /// Checked submissions, for grading (those with a linked key) or deleting.
  Set<String> get selected => widget.controller.gradingListSelection;

  List<Submission> get chosen => [
    for (final s in widget.controller.submissions)
      if (selected.contains(s.id)) s,
  ];

  void select(Iterable<String> ids, bool value) =>
      setState(() => value ? selected.addAll(ids) : selected.removeAll(ids));

  Future<void> gradeSelected() async {
    final c = widget.controller;
    final targets = chosen
        .where((s) => c.keyFor(s) != null && !c.isGrading(s.id))
        .toList();
    final photos = targets.fold<int>(0, (n, s) => n + s.imagePaths.length);
    if (!await confirmSend(photos)) return;
    c.requestGrading([for (final s in targets) s.id]);
    if (mounted) setState(() => selected.removeAll(targets.map((s) => s.id)));
  }

  GradingListFilter statusOf(Submission s) {
    final c = widget.controller;
    if (c.isGrading(s.id)) {
      return c.gradingStatus(s.id) == GradingStatus.waiting
          ? GradingListFilter.queued
          : GradingListFilter.sending;
    }
    if (s.error != null) return GradingListFilter.failed;
    if (c.isGraded(s)) {
      return c.isUnchecked(s)
          ? GradingListFilter.unchecked
          : GradingListFilter.checked;
    }
    if (c.keyFor(s) == null) return GradingListFilter.unlinked;
    return GradingListFilter.notRequested;
  }

  Future<bool> confirmSend(int photos) async =>
      await confirm(
        context,
        title: '채점 전송',
        body: '사진 $photos장을 외부 API로 전송합니다.',
        action: '전송',
      ) ==
      true;

  Future<void> gradeOne(Submission s) async {
    if (!await confirmSend(s.imagePaths.length)) return;
    final c = widget.controller;
    c.requestGrading([s.id]);
  }

  Future<void> gradeMany(List<Submission> ready, {String? exam}) async {
    final photos = ready.fold<int>(0, (n, s) => n + s.imagePaths.length);
    if (!await confirmSend(photos)) return;
    widget.controller.requestGrading([for (final s in ready) s.id]);
  }

  Future<void> deleteSelected() async {
    final c = widget.controller;
    final doomed = chosen;
    final ids = {for (final s in doomed) s.id};
    final graded = doomed.where(c.isGraded).length;
    final photos = <String>{
      for (final s in doomed) ...s.imagePaths,
      for (final r in c.results)
        if (ids.contains(r.id)) ...r.imagePaths,
    };
    final yes = await confirm(
      context,
      title: '답안 ${doomed.length}건 삭제',
      body:
          '사진 ${photos.length}장도 함께 삭제합니다.'
          '${graded > 0 ? '\n채점 결과 $graded건도 함께 삭제합니다.' : ''}',
      action: '삭제',
    );
    if (yes != true || !mounted) return;
    final deleted = await c.run(
      '삭제 중',
      () => c.deleteSubmissions(doomed.map((s) => s.id)),
    );
    if (deleted != null && mounted) {
      setState(() => selected.removeAll(doomed.map((s) => s.id)));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$deleted건 삭제됨')));
    }
  }

  /// Grading results of the checked submissions, in list order; ungraded
  /// ones have nothing to export.
  List<GradeResult> get chosenResults {
    final c = widget.controller;
    return [for (final s in chosen) ...c.results.where((r) => r.id == s.id)];
  }

  Future<void> saveCsv(List<GradeResult> results) =>
      widget.controller.run('CSV 파일 저장 중', () async {
        await FilePicker.saveFile(
          dialogTitle: '채점 결과 CSV 저장',
          fileName: 'wordmark-results.csv',
          mimeType: 'text/csv',
          bytes: Uint8List.fromList(utf8.encode(resultsCsv(results))),
        );
      });

  Future<void> copyCsv(List<GradeResult> results) async {
    await Clipboard.setData(ClipboardData(text: resultsCsv(results)));
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('채점 결과 ${results.length}건 복사됨')));
    }
  }

  Future<void> delete(Submission s) async {
    final c = widget.controller;
    final result = c.results.where((r) => r.id == s.id).firstOrNull;
    final photos = <String>{
      ...s.imagePaths,
      if (result != null) ...result.imagePaths,
    };
    final yes = await confirm(
      context,
      title: '${s.student} · ${s.attempt}회차 삭제',
      body: result != null
          ? '채점 결과와 사진 ${photos.length}장도 함께 삭제합니다.'
          : '사진 ${photos.length}장도 함께 삭제합니다.',
      action: '삭제',
    );
    if (yes != true) return;
    await c.run('삭제 중', () => c.deleteSubmissions([s.id]));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    selected.retainWhere((id) => c.submissions.any((s) => s.id == id));
    final gradable = chosen
        .where((s) => c.keyFor(s) != null && !c.isGrading(s.id))
        .length;
    final deletable = chosen.any((s) => c.isGrading(s.id)) ? 0 : chosen.length;
    final counts = {for (final f in GradingListFilter.values) f: 0};
    for (final s in c.submissions) {
      counts[statusOf(s)] = counts[statusOf(s)]! + 1;
    }
    counts[GradingListFilter.all] = c.submissions.length;
    final query = normalizeStudentName(search.text);
    final shown = c.submissions
        .where((s) => filter == GradingListFilter.all || statusOf(s) == filter)
        .where((s) => normalizeStudentName(s.student).contains(query))
        .where(
          (s) => date == null || DateUtils.isSameDay(s.savedAt.toLocal(), date),
        )
        .toList();
    final exams = <String, List<Submission>>{};
    for (final s in shown) {
      (exams[s.exam] ??= []).add(s);
    }
    final ready = c.readySubmissions;
    final exportable = chosenResults;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GradingProgressView(controller: c),
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: StudentNameField(
            controller: search,
            names: c.studentNames,
            label: '학생 이름 검색',
            clearable: true,
            onChanged: (value) => setState(() => c.gradingListSearch = value),
          ),
        ),
        _examGroups(context, exams, c),
        const SizedBox(height: 16),
        if (c.config == null)
          Panel(
            child: Row(
              children: [
                const Expanded(child: Text('API 미연결')),
                OutlinedButton(
                  onPressed: widget.onSettings,
                  child: const Text('설정'),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: _listActions(
            counts,
            ready,
            c,
            gradable,
            deletable,
            exportable,
          ),
        ),
        if (shown.isEmpty)
          _emptyResults(hasSearch: query.isNotEmpty)
        else
          for (final MapEntry(key: exam, value: items) in exams.entries)
            _ExamGroup(
              controller: c,
              exam: exam,
              items: items,
              onGradeExam: (ready) => gradeMany(ready, exam: exam),
              onGrade: gradeOne,
              onDelete: delete,
              onEdit: widget.onEdit,
              selected: selected,
              onSelect: select,
              onResult: widget.onResult,
              onToggle: () => setState(() {}),
              returnTarget: _returnTarget,
            ),
      ],
    );
  }

  Widget _emptyResults({required bool hasSearch}) {
    final c = widget.controller;
    final pickedDate = date;
    final conditions = [
      if (filter != GradingListFilter.all) filter.label,
      if (hasSearch) '학생 이름 “${search.text.trim()}”',
      if (pickedDate != null)
        '${pickedDate.year}년 ${pickedDate.month}월 ${pickedDate.day}일',
    ];
    final registered = c.submissions.isNotEmpty;
    final message = !registered
        ? '등록된 답안이 없습니다'
        : !hasSearch && pickedDate == null
        ? '${filter.label} 답안이 없습니다'
        : '${conditions.join(' · ')} 조건에 맞는 답안이 없습니다';
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Column(
            children: [
              Text(message, textAlign: TextAlign.center),
              if (registered)
                TextButton(
                  onPressed: () => setState(() {
                    search.clear();
                    c.gradingListSearch = '';
                    date = null;
                    c.gradingListFilter = GradingListFilter.all;
                  }),
                  child: const Text('전체 답안 보기'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _listActions(
    Map<GradingListFilter, int> counts,
    List<Submission> ready,
    AppController c,
    int gradable,
    int deletable,
    List<GradeResult> exportable,
  ) => Wrap(
    spacing: 8,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      for (final f in _primaryFilters)
        ChoiceChip(
          label: Text('${f.label} ${counts[f]}'),
          selected: filter == f,
          onSelected: (_) => setState(() => c.gradingListFilter = f),
        ),
      MenuAnchor(
        menuChildren: [
          for (final f in _moreFilters)
            MenuItemButton(
              leadingIcon: Icon(filter == f ? Icons.check : null, size: 18),
              onPressed: () => setState(() => c.gradingListFilter = f),
              child: Text('${f.label} ${counts[f]}'),
            ),
        ],
        builder: (context, menu, _) {
          final active = _moreFilters.contains(filter);
          return ChoiceChip(
            avatar: const Icon(Icons.expand_more, size: 18),
            label: Text(active ? '${filter.label} ${counts[filter]}' : '더보기'),
            selected: active,
            showCheckmark: false,
            tooltip: '다른 상태로 거르기',
            onSelected: (_) => menu.isOpen ? menu.close() : menu.open(),
          );
        },
      ),
      if (selected.isEmpty)
        FilledButton.icon(
          onPressed: ready.isNotEmpty && c.config != null
              ? () => gradeMany(ready)
              : null,
          icon: const Icon(Icons.send),
          label: Text('전체 채점 ${ready.length}'),
        )
      else ...[
        FilledButton.icon(
          onPressed: c.config != null && gradable > 0 ? gradeSelected : null,
          icon: const Icon(Icons.send),
          label: Text('선택 채점 $gradable'),
        ),
        OutlinedButton.icon(
          onPressed: deletable > 0 ? deleteSelected : null,
          icon: const Icon(Icons.delete_outline),
          label: Text('선택 삭제 $deletable'),
        ),
        MenuAnchor(
          menuChildren: [
            MenuItemButton(
              leadingIcon: const Icon(Icons.save_alt),
              onPressed: () => saveCsv(exportable),
              child: const Text('파일로 저장'),
            ),
            MenuItemButton(
              leadingIcon: const Icon(Icons.copy),
              onPressed: () => copyCsv(exportable),
              child: const Text('클립보드에 복사'),
            ),
          ],
          builder: (context, menu, _) => OutlinedButton.icon(
            onPressed: exportable.isEmpty
                ? null
                : () => menu.isOpen ? menu.close() : menu.open(),
            icon: const Icon(Icons.table_view_outlined),
            label: Text('CSV 추출 ${exportable.length}'),
          ),
        ),
        TextButton(
          onPressed: () => setState(selected.clear),
          child: const Text('선택 해제'),
        ),
      ],
    ],
  );
  Widget _examGroups(
    BuildContext context,
    Map<String, List<Submission>> exams,
    AppController c,
  ) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      OutlinedButton.icon(
        icon: const Icon(Icons.calendar_today),
        label: Text(
          date == null ? '날짜 선택' : '${date!.month}월 ${date!.day}일 결과',
        ),
        onPressed: () async {
          final picked = await showDatePicker(
            context: context,
            helpText: '날짜 선택',
            cancelText: '취소',
            confirmText: '선택',
            fieldLabelText: '날짜',
            fieldHintText: '월/일/연도',
            errorFormatText: '날짜 형식을 확인하세요.',
            errorInvalidText: '선택할 수 없는 날짜입니다.',
            initialDate: date ?? DateTime.now(),
            firstDate: DateTime(1900),
            lastDate: DateTime(2100, 12, 31),
          );
          if (picked != null && mounted) setState(() => date = picked);
        },
      ),
      if (date != null)
        TextButton(
          onPressed: () => setState(() => date = null),
          child: const Text('전체 날짜'),
        ),
      TextButton.icon(
        icon: Icon(
          exams.isNotEmpty && exams.keys.every(c.collapsedExams.contains)
              ? Icons.unfold_more
              : Icons.unfold_less,
        ),
        label: Text(
          exams.isNotEmpty && exams.keys.every(c.collapsedExams.contains)
              ? '모두 펼치기'
              : '모두 접기',
        ),
        onPressed: exams.isEmpty
            ? null
            : () => setState(() {
                if (exams.keys.every(c.collapsedExams.contains)) {
                  c.collapsedExams.removeAll(exams.keys);
                } else {
                  c.collapsedExams.addAll(exams.keys);
                }
              }),
      ),
    ],
  );
}

class _ExamGroup extends StatelessWidget {
  final AppController controller;
  final String exam;
  final List<Submission> items;
  final void Function(List<Submission>) onGradeExam;
  final void Function(Submission) onGrade, onDelete, onEdit;
  final VoidCallback onResult, onToggle;
  final Set<String> selected;
  final ({String id, GlobalKey key})? returnTarget;
  final void Function(Iterable<String> ids, bool value) onSelect;
  const _ExamGroup({
    required this.selected,
    required this.onSelect,
    required this.controller,
    required this.exam,
    required this.items,
    required this.onGradeExam,
    required this.onGrade,
    required this.onDelete,
    required this.onEdit,
    required this.onResult,
    required this.onToggle,
    required this.returnTarget,
  });

  void toggleStudent(String student) {
    final id = (exam, student);
    controller.collapsedStudents.contains(id)
        ? controller.collapsedStudents.remove(id)
        : controller.collapsedStudents.add(id);
    onToggle();
  }

  @override
  Widget build(BuildContext context) {
    final c = controller, key = c.keyForExam(exam);
    final ready = c.readySubmissions.where((s) => s.exam == exam).toList();
    final students = <String, List<Submission>>{};
    for (final s in items) {
      (students[s.student] ??= []).add(s);
    }
    for (final attempts in students.values) {
      attempts.sort((a, b) => a.attempt.compareTo(b.attempt));
    }
    final collapsed = c.collapsedExams.contains(exam);
    final selectable = [for (final s in items) s.id];
    final chosen = selectable.where(selected.contains).length;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _groupHeader(
            chosen,
            selectable,
            collapsed,
            c,
            context,
            students,
            key,
            ready,
          ),
          if (!collapsed) const SizedBox(height: 8),
          if (!collapsed)
            for (final entry in students.entries)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Divider(),
                  InkWell(
                    onTap: () => toggleStudent(entry.key),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.key,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.bold),
                                ),
                                Text(
                                  entry.value
                                      .map((s) => '${s.attempt}회차')
                                      .join(' · '),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip:
                                '${entry.key} 회차 ${c.collapsedStudents.contains((exam, entry.key)) ? '펼치기' : '접기'}',
                            onPressed: () => toggleStudent(entry.key),
                            icon: Icon(
                              c.collapsedStudents.contains((exam, entry.key))
                                  ? Icons.chevron_right
                                  : Icons.expand_more,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (!c.collapsedStudents.contains((exam, entry.key)))
                    for (final s in entry.value)
                      _SubmissionTile(
                        key: returnTarget?.id == s.id
                            ? returnTarget!.key
                            : null,
                        controller: c,
                        submission: s,
                        onGrade: () => onGrade(s),
                        onDelete: () => onDelete(s),
                        onEdit: () => onEdit(s),
                        onResult: onResult,
                        checked: selected.contains(s.id),
                        onCheck: (v) => onSelect([s.id], v),
                      ),
                ],
              ),
        ],
      ),
    );
  }

  Widget _groupHeader(
    int chosen,
    List<String> selectable,
    bool collapsed,
    AppController c,
    BuildContext context,
    Map<String, List<Submission>> students,
    AnswerKey? key,
    List<Submission> ready,
  ) => Wrap(
    spacing: 12,
    runSpacing: 12,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Checkbox(
        tristate: true,
        value: chosen == 0
            ? false
            : chosen == selectable.length
            ? true
            : null,
        onChanged: selectable.isEmpty
            ? null
            : (_) => onSelect(selectable, chosen < selectable.length),
        semanticLabel: '$exam 전체 선택',
      ),
      InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () {
          collapsed
              ? c.collapsedExams.remove(exam)
              : c.collapsedExams.add(exam);
          onToggle();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                collapsed ? Icons.chevron_right : Icons.expand_more,
                semanticLabel: collapsed ? '펼치기' : '접기',
              ),
              const SizedBox(width: 4),
              Text(
                exam,
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              if (collapsed) ...[
                const SizedBox(width: 8),
                Text('${students.length}명'),
              ],
            ],
          ),
        ),
      ),
      SizedBox(
        width: 240,
        child: DropdownButtonFormField<String?>(
          key: ValueKey('exam-key-$exam-${key?.id}-${c.keys.length}'),
          initialValue: key?.id,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: '답안지',
            isDense: true,
            prefixIcon: Icon(
              key == null ? Icons.link_off : Icons.link,
              color: key == null ? _amber : green,
            ),
          ),
          items: [
            const DropdownMenuItem(value: null, child: Text('연결 안 함')),
            for (final k in c.keys)
              DropdownMenuItem(
                value: k.id,
                child: Text(
                  '${k.name} · ${k.items.length}문항',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) => c.run('답안지 연결 중', () => c.linkExamKey(exam, v)),
        ),
      ),
      OutlinedButton.icon(
        onPressed: ready.isNotEmpty && c.config != null
            ? () => onGradeExam(ready)
            : null,
        icon: const Icon(Icons.send, size: 18),
        label: Text('채점 ${ready.length}'),
      ),
    ],
  );
}

class _SubmissionTile extends StatelessWidget {
  final AppController controller;
  final Submission submission;
  final VoidCallback onGrade, onDelete, onEdit, onResult;
  final bool checked;

  final ValueChanged<bool> onCheck;
  const _SubmissionTile({
    super.key,
    required this.checked,
    required this.onCheck,
    required this.controller,
    required this.submission,
    required this.onGrade,
    required this.onDelete,
    required this.onEdit,
    required this.onResult,
  });

  @override
  Widget build(BuildContext context) {
    final c = controller, s = submission;
    final linked = c.keyFor(s) != null && c.config != null;
    final result = c.results.where((r) => r.id == s.id).firstOrNull;
    final grading = c.isGrading(s.id);
    final failed = !grading && s.error != null;
    final elapsed = c.sendingElapsed(s.id);
    final (icon, color, status) = grading
        ? (
            c.gradingStatus(s.id) == GradingStatus.waiting
                ? Icons.schedule
                : Icons.hourglass_top,
            _amber,
            [
              c.gradingStatus(s.id).label,
              if (elapsed != null) elapsedLabel(elapsed),
            ].join(' · '),
          )
        : failed
        ? (Icons.error_outline, _red, GradingListFilter.failed.label)
        : result != null && result.checked
        ? (
            Icons.check_circle,
            green,
            '${result.score.toStringAsFixed(0)}점 · ${GradingListFilter.checked.label}',
          )
        : result != null
        ? (
            Icons.rate_review_outlined,
            _amber,
            '${result.score.toStringAsFixed(0)}점 · ${GradingListFilter.unchecked.label}',
          )
        : c.keyFor(s) == null
        ? (Icons.link_off, _amber, GradingListFilter.unlinked.label)
        : (
            Icons.description_outlined,
            ink,
            GradingListFilter.notRequested.label,
          );
    final date = s.savedAt.toLocal().toString().substring(5, 16);
    void openResult() {
      c.current = result;
      onResult();
    }

    return _submissionTile(
      s,
      grading,
      status,
      icon,
      color,
      failed,
      date,
      result,
      linked,
      context,
      openResult,
    );
  }

  Widget _submissionTile(
    Submission s,
    bool grading,
    String status,
    IconData icon,
    Color color,
    bool failed,
    String date,
    GradeResult? result,
    bool linked,
    BuildContext context,
    VoidCallback openResult,
  ) => ListTile(
    key: ValueKey(('submission', s.exam, s.student, s.attempt)),
    onTap: grading
        ? null
        : failed || result == null
        ? onEdit
        : openResult,
    contentPadding: EdgeInsets.zero,
    leading: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Checkbox(
          value: checked,
          onChanged: (v) => onCheck(v!),
          semanticLabel: '${s.student} 선택',
        ),
        Tooltip(
          message: status,
          child: Icon(icon, color: color),
        ),
      ],
    ),
    title: Text('${s.attempt}회차'),
    subtitle: Text(
      failed ? s.error! : '$status · 사진 ${s.imagePaths.length}장 · $date',
      style: TextStyle(color: failed ? _red : null),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (result != null)
          OutlinedButton(onPressed: openResult, child: const Text('결과'))
        else if (linked && !grading)
          FilledButton(onPressed: onGrade, child: Text(failed ? '재전송' : '채점')),
        PopupMenuButton<String>(
          tooltip: '더 보기',
          onSelected: (v) => switch (v) {
            'photos' => showDialog<void>(
              context: context,
              builder: (_) => OriginalViewer(s.imagePaths),
            ),
            'edit' => onEdit(),
            'regrade' => onGrade(),
            'delete' => onDelete(),
            _ => null,
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'photos', child: Text('사진 보기')),
            if (!grading)
              const PopupMenuItem(value: 'edit', child: Text('사진 편집')),
            if (result != null && linked && !grading)
              const PopupMenuItem(value: 'regrade', child: Text('다시 채점')),
            if (!grading)
              const PopupMenuItem(value: 'delete', child: Text('삭제')),
          ],
        ),
      ],
    ),
  );
}
