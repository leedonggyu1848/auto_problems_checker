import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../domain/grading_engine.dart';
import '../domain/models.dart';
import 'format_date.dart';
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

/// Saved answers grouped by exam: each exam links one answer key, and
/// grading is sent per student or for a whole exam.
class GradingList extends StatefulWidget {
  final Widget? heading;
  final AppController controller;
  final VoidCallback onResult, onSettings;

  /// Opens a submission's photos for cropping and other edits.
  final void Function(Submission) onEdit;
  final ValueChanged<String>? onOpenExam;
  final VoidCallback? onBackFromExam, onAddSubmission;
  const GradingList({
    this.heading,
    this.onOpenExam,
    this.onBackFromExam,
    this.onAddSubmission,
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
  String? _lastDetail;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncTicker);
    _syncTicker();
    final c = widget.controller;
    final id = c.gradingListRevealId;
    c.gradingListRevealId = null;
    if (id != null) {
      final revealed = c.submissions.where((s) => s.id == id).firstOrNull;
      if (revealed != null) {
        final revealedState = c.submissionState(revealed);
        if (!c.gradingListFilter.matches(revealedState.status)) {
          c.gradingListFilter = GradingListFilter.all;
        }
        final q = normalizeStudentName(c.gradingListSearch);
        if (q.isNotEmpty &&
            !normalizeStudentName(revealed.student).contains(q) &&
            !normalizeStudentName(revealed.exam).contains(q)) {
          c.gradingListSearch = '';
        }
        final filterDate = c.gradingListDate;
        if (filterDate != null &&
            !DateUtils.isSameDay(revealed.savedAt.toLocal(), filterDate)) {
          c.gradingListDate = null;
        }
        c.gradingListExam = revealed.exam;
        c.gradingListDetail = true;
        if (c.submissions
            .where((s) => s.exam == revealed.exam)
            .every(
              (s) => c.submissionState(s).status == SubmissionStatus.checked,
            )) {
          c.completedExamsOpen = true;
        }
        c.selectedAttempts[(revealed.exam, revealed.student)] = revealed.id;
        final visiblePeers = [
          for (final s in c.submissions)
            if (s.exam == revealed.exam &&
                s.student == revealed.student &&
                c.gradingListFilter.matches(c.submissionState(s).status) &&
                (c.gradingListDate == null ||
                    DateUtils.isSameDay(
                      s.savedAt.toLocal(),
                      c.gradingListDate,
                    )))
              s,
        ]..sort((a, b) => a.attempt.compareTo(b.attempt));
        if (visiblePeers.isNotEmpty &&
            c
                    .submissionState(
                      urgentSubmission(visiblePeers, c.submissionState),
                    )
                    .status ==
                SubmissionStatus.checked) {
          c.expandedCheckedExams.add(revealed.exam);
        }
      }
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
    if (old.controller == widget.controller) {
      if (search.text != widget.controller.gradingListSearch) {
        search.text = widget.controller.gradingListSearch;
      }
      return;
    }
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
    final targets = chosen.where((s) => c.submissionState(s).canGrade).toList();
    final photos = targets.fold<int>(0, (n, s) => n + s.imagePaths.length);
    if (!await confirmSend(photos)) return;
    if (!mounted ||
        !await restoreArchivedPhotos(
          context,
          c,
          targets.expand((s) => s.imagePaths),
        )) {
      return;
    }
    c.requestGrading([for (final s in targets) s.id]);
    if (mounted) setState(() => selected.removeAll(targets.map((s) => s.id)));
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
    if (!mounted || !await restoreArchivedPhotos(context, c, s.imagePaths)) {
      return;
    }
    c.requestGrading([s.id]);
  }

  Future<void> gradeMany(List<Submission> ready, {String? exam}) async {
    final photos = ready.fold<int>(0, (n, s) => n + s.imagePaths.length);
    if (!await confirmSend(photos)) return;
    if (!mounted ||
        !await restoreArchivedPhotos(
          context,
          widget.controller,
          ready.expand((s) => s.imagePaths),
        )) {
      return;
    }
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
      destructive: true,
    );
    if (yes != true || !mounted) return;
    final deleted = await c.run(
      '삭제 중',
      () => c.deleteSubmissions(doomed.map((s) => s.id)),
      stage: DiagnosticStage.deleteRecords,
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
      }, stage: DiagnosticStage.exportCsv);

  Future<void> copyCsv(List<GradeResult> results) async {
    try {
      await Clipboard.setData(ClipboardData(text: resultsCsv(results)));
    } catch (e) {
      widget.controller.diagnosticTrace?.reportError(
        DiagnosticStage.exportCsv,
        e,
      );
      rethrow;
    }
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
      destructive: true,
    );
    if (yes != true) return;
    await c.run(
      '삭제 중',
      () => c.deleteSubmissions([s.id]),
      stage: DiagnosticStage.deleteRecords,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    selected.retainWhere((id) => c.submissions.any((s) => s.id == id));
    final states = <String, SubmissionState>{};
    final statusCounts = {
      for (final status in SubmissionStatus.values) status: 0,
    };
    for (final s in c.submissions) {
      final state = states[s.id] = c.submissionState(s);
      final status = state.status;
      statusCounts[status] = statusCounts[status]! + 1;
    }
    final gradable = selected.where((id) => states[id]!.canGrade).length;
    final deletable = selected.every((id) => states[id]!.canDelete)
        ? selected.length
        : 0;
    final counts = {
      for (final f in GradingListFilter.values)
        f: f.status == null ? c.submissions.length : statusCounts[f.status!]!,
    };
    final orderedGroups = orderGradingGroups(
      c.submissions,
      (s) => states[s.id]!,
    );
    final query = normalizeStudentName(search.text);
    bool matches(Submission s) =>
        filter.matches(states[s.id]!.status) &&
        (query.isEmpty ||
            normalizeStudentName(s.student).contains(query) ||
            normalizeStudentName(s.exam).contains(query)) &&
        (date == null || DateUtils.isSameDay(s.savedAt.toLocal(), date));
    final exams = <String, List<MapEntry<String, List<Submission>>>>{};
    for (final MapEntry(key: exam, value: orderedStudents)
        in orderedGroups.entries) {
      final filteredStudents = <MapEntry<String, List<Submission>>>[];
      for (final MapEntry(key: student, value: attempts) in orderedStudents) {
        final visible = [
          for (final s in attempts)
            if (matches(s)) s,
        ];
        if (visible.isNotEmpty) {
          filteredStudents.add(MapEntry(student, visible));
        }
      }
      if (filteredStudents.isNotEmpty) {
        exams[exam] = filteredStudents;
      }
    }
    final ready = c.submissions
        .where((s) => states[s.id]!.readyForGrading)
        .toList();
    final exportable = chosenResults;
    final filtered =
        query.isNotEmpty || date != null || filter != GradingListFilter.all;
    final totalFiltered = exams.values.fold<int>(
      0,
      (sum, list) => sum + list.length,
    );
    final active = <String>[], completed = <String>[];
    final countsByExam = <String, Map<SubmissionStatus, int>>{};
    for (final entry in orderedGroups.entries) {
      final totals = <SubmissionStatus, int>{};
      for (final student in entry.value) {
        final urgent = urgentSubmission(student.value, (s) => states[s.id]!);
        final status = states[urgent.id]!.status;
        totals.update(status, (n) => n + 1, ifAbsent: () => 1);
      }
      countsByExam[entry.key] = totals;
      (totals[SubmissionStatus.checked] == entry.value.length
              ? completed
              : active)
          .add(entry.key);
    }
    void openExam(String exam, bool wide) {
      if (!wide) widget.onOpenExam?.call(exam);
      setState(() {
        search.clear();
        c.gradingListSearch = '';
        date = null;
        c.gradingListFilter = GradingListFilter.all;
        c.gradingListExam = exam;
        c.gradingListDetail = true;
        if (completed.contains(exam)) {
          c.completedExamsOpen = true;
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final scrollable = Scrollable.maybeOf(context);
        if (scrollable != null &&
            scrollable.position.hasPixels &&
            scrollable.position.pixels != 0) {
          scrollable.position.jumpTo(0);
        }
      });
    }

    Widget detail(String exam, {bool flat = false, bool wide = false}) =>
        _ExamGroup(
          controller: c,
          exam: exam,
          students: exams[exam]!,
          totalAttemptsByStudent: {
            for (final entry in orderedGroups[exam]!)
              entry.key: entry.value.length,
          },
          states: states,
          flat: flat,
          onOpenExam: flat ? () => openExam(exam, wide) : null,
          onGradeExam: (ready) => gradeMany(ready, exam: exam),
          onGrade: gradeOne,
          onDelete: delete,
          onEdit: widget.onEdit,
          selected: selected,
          onSelect: select,
          onResult: widget.onResult,
          onToggle: () => setState(() {}),
          returnTarget: _returnTarget,
        );
    final selectedExam = c.gradingListExam;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        final current = orderedGroups.containsKey(selectedExam)
            ? selectedExam
            : wide
            ? active.firstOrNull ?? completed.firstOrNull
            : null;
        final showDetail = current != null && (wide || c.gradingListDetail);
        final phoneDetail = !wide && showDetail && !filtered;
        // A restored selection or a revealed result can also open the phone detail.
        if (phoneDetail && _lastDetail != current) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                c.gradingListDetail &&
                c.gradingListExam == current) {
              widget.onOpenExam?.call(current);
            }
          });
        }
        _lastDetail = phoneDetail ? current : null;
        Widget examRow(String exam) {
          final students = orderedGroups[exam]!;
          return _ExamRow(
            key: ValueKey(('exam', exam)),
            exam: exam,
            selected: wide && current == exam,
            studentCount: students.length,
            latestSave: latestExamSave(students.map((e) => e.value)),
            counts: countsByExam[exam]!,
            linked: c.keyForExam(exam) != null,
            onTap: () => setState(() {
              c.gradingListExam = exam;
              c.gradingListDetail = !wide;
              if (!wide) widget.onOpenExam?.call(exam);
            }),
          );
        }

        final overview = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
              child: Text(
                '진행 중 ${active.length}',
                style: const TextStyle(
                  color: mutedInk,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            for (final exam in active) examRow(exam),
            _foldToggle(
              context,
              '완료된 시험 ${completed.length}개',
              c.completedExamsOpen,
              () =>
                  setState(() => c.completedExamsOpen = !c.completedExamsOpen),
            ),
            if (c.completedExamsOpen)
              for (final exam in completed) examRow(exam),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!phoneDetail && widget.heading != null) widget.heading!,
            if (phoneDetail)
              TextButton.icon(
                icon: const Icon(Icons.arrow_back),
                label: const Text('시험 목록'),
                onPressed:
                    widget.onBackFromExam ??
                    () => setState(() => c.gradingListDetail = false),
              ),
            if (c.config == null)
              Panel(child: ApiMissingNotice(onSettings: widget.onSettings)),
            GradingProgressView(controller: c),
            if (!phoneDetail) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: StudentNameField(
                  controller: search,
                  names: c.studentNames,
                  label: '학생·시험 이름 검색',
                  clearable: true,
                  onChanged: (value) =>
                      setState(() => c.gradingListSearch = value),
                ),
              ),
              _filters(counts, c),
              const SizedBox(height: 16),
            ],
            if (!phoneDetail || selected.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: _listActions(ready, c, gradable, deletable, exportable),
              ),
            if (exams.isEmpty)
              _emptyResults(hasSearch: query.isNotEmpty)
            else if (filtered) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                child: Text(
                  '$totalFiltered명 · 시험별로 묶음',
                  style: const TextStyle(
                    color: mutedInk,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              for (final exam in exams.keys)
                detail(exam, flat: true, wide: wide),
            ] else if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 300,
                      maxHeight: MediaQuery.sizeOf(context).height * 0.75,
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      child: overview,
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (showDetail) Expanded(child: detail(current)),
                ],
              )
            else if (showDetail) ...[
              detail(current),
            ] else
              overview,
          ],
        );
      },
    );
  }

  Widget _emptyResults({required bool hasSearch}) {
    final c = widget.controller;
    final pickedDate = date;
    final conditions = [
      if (filter != GradingListFilter.all) filter.label,
      if (hasSearch) '검색어 “${search.text.trim()}”',
      if (pickedDate != null) formatDate(pickedDate),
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
              if (!registered && widget.onAddSubmission != null)
                TextButton(
                  onPressed: widget.onAddSubmission,
                  child: const Text('학생 답안 저장'),
                ),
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

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      helpText: '날짜 선택',
      cancelText: '취소',
      confirmText: '선택',
      fieldLabelText: '날짜',
      fieldHintText: '연도. 월. 일.',
      errorFormatText: '날짜 형식을 확인하세요.',
      errorInvalidText: '선택할 수 없는 날짜입니다.',
      initialDate: date ?? DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime(2100, 12, 31),
    );
    if (picked != null && mounted) setState(() => date = picked);
  }

  Widget _filters(Map<GradingListFilter, int> counts, AppController c) => Wrap(
    spacing: 8,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      InputChip(
        avatar: const Icon(Icons.calendar_today, size: 18),
        label: Text(date == null ? '날짜' : '${formatDate(date!)} 결과'),
        selected: date != null,
        showCheckmark: false,
        tooltip: date == null ? '날짜 선택' : '날짜 변경',
        deleteButtonTooltipMessage: '날짜 필터 해제',
        onPressed: _pickDate,
        onDeleted: date == null ? null : () => setState(() => date = null),
      ),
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
    ],
  );

  Widget _listActions(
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
}

Color _statusColor(SubmissionStatus status) => switch (status) {
  SubmissionStatus.failed => failureColor,
  SubmissionStatus.unlinked ||
  SubmissionStatus.queued ||
  SubmissionStatus.sending ||
  SubmissionStatus.unchecked => reviewColor,
  SubmissionStatus.notRequested => mutedInk,
  SubmissionStatus.checked => green,
};

IconData _statusIcon(SubmissionStatus status) => switch (status) {
  SubmissionStatus.notRequested => Icons.description_outlined,
  SubmissionStatus.queued => Icons.schedule,
  SubmissionStatus.sending => Icons.hourglass_top,
  SubmissionStatus.unlinked => Icons.link_off,
  SubmissionStatus.failed => Icons.error_outline,
  SubmissionStatus.unchecked => Icons.rate_review_outlined,
  SubmissionStatus.checked => Icons.check_circle,
};

String _statusLabel(SubmissionState state) {
  final label = state.status.label;
  return switch (state) {
    Sending(:final elapsed) => '$label · ${elapsedLabel(elapsed)}',
    Graded(:final result) => '${result.score.toStringAsFixed(0)}점 · $label',
    _ => label,
  };
}

String _rowStatusText(SubmissionState state) => switch (state) {
  Failed(:final error) when error.trim().isNotEmpty => error,
  _ => _statusLabel(state),
};

String _narrowStatusText(SubmissionState state) => switch (state) {
  Failed() => '전송 실패',
  _ => _statusLabel(state),
};

class _ExamRow extends StatelessWidget {
  const _ExamRow({
    required super.key,
    required this.exam,
    required this.selected,
    required this.studentCount,
    required this.latestSave,
    required this.counts,
    required this.linked,
    required this.onTap,
  });
  final String exam;
  final bool selected, linked;
  final int studentCount;
  final DateTime latestSave;
  final Map<SubmissionStatus, int> counts;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pending = counts[SubmissionStatus.checked] != studentCount;
    final remaining = [
      for (final status in statusDisplayOrder)
        if (status != SubmissionStatus.checked && counts.containsKey(status))
          status,
    ];
    const meta = TextStyle(color: mutedInk, fontSize: 13);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? selectedFill : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide.none,
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Semantics(
            selected: selected,
            child: Padding(
              padding: EdgeInsets.symmetric(
                vertical: pending ? 12 : 10,
                horizontal: 12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          exam,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '$studentCount명 · ${formatDate(latestSave)}',
                          style: meta,
                        ),
                      ),
                    ],
                  ),
                  if (pending) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        SizedBox(
                          width: 46,
                          child: _statusBar(counts, studentCount),
                        ),
                        const SizedBox(width: 8),
                        if (!linked) ...[
                          const Icon(
                            Icons.link_off,
                            size: 16,
                            color: reviewColor,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          child: !linked
                              ? const Text(
                                  '답안지 미연결',
                                  style: TextStyle(
                                    color: reviewColor,
                                    fontSize: 13,
                                  ),
                                )
                              : Text.rich(
                                  TextSpan(
                                    style: meta,
                                    children: [
                                      for (final (i, status)
                                          in remaining.indexed) ...[
                                        if (i > 0) const TextSpan(text: ' · '),
                                        TextSpan(
                                          text:
                                              '${status.label} ${counts[status]}',
                                          style:
                                              status == SubmissionStatus.failed
                                              ? const TextStyle(
                                                  color: failureColor,
                                                )
                                              : null,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExamGroup extends StatelessWidget {
  final AppController controller;
  final String exam;
  final List<MapEntry<String, List<Submission>>> students;
  final Map<String, int> totalAttemptsByStudent;
  final Map<String, SubmissionState> states;
  final void Function(List<Submission>) onGradeExam;
  final void Function(Submission) onGrade, onDelete, onEdit;
  final VoidCallback onResult, onToggle;
  final Set<String> selected;
  final ({String id, GlobalKey key})? returnTarget;
  final void Function(Iterable<String> ids, bool value) onSelect;
  final bool flat;
  final VoidCallback? onOpenExam;
  const _ExamGroup({
    required this.selected,
    required this.onSelect,
    required this.controller,
    required this.exam,
    required this.students,
    required this.totalAttemptsByStudent,
    required this.states,
    required this.onGradeExam,
    required this.onGrade,
    required this.onDelete,
    required this.onEdit,
    required this.onResult,
    required this.onToggle,
    required this.returnTarget,
    this.flat = false,
    this.onOpenExam,
  });

  Submission _displayedFor(String student, List<Submission> attempts) {
    final pickedId = controller.selectedAttempts[(exam, student)];
    if (pickedId != null) {
      for (final a in attempts) {
        if (a.id == pickedId) return a;
      }
    }
    return attempts.last;
  }

  @override
  Widget build(BuildContext context) {
    final c = controller, key = c.keyForExam(exam);
    SubmissionState stateOf(Submission s) => states[s.id]!;
    final ready = c.submissions
        .where((s) => s.exam == exam && states[s.id]!.readyForGrading)
        .toList();
    final studentStatusCounts = {
      for (final status in SubmissionStatus.values) status: 0,
    };
    final todoStudents = <MapEntry<String, List<Submission>>>[];
    final checkedStudents = <MapEntry<String, List<Submission>>>[];
    for (final entry in students) {
      final status = stateOf(urgentSubmission(entry.value, stateOf)).status;
      studentStatusCounts[status] = studentStatusCounts[status]! + 1;
      if (status == SubmissionStatus.checked) {
        checkedStudents.add(entry);
      } else {
        todoStudents.add(entry);
      }
    }
    final selectable = [
      for (final entry in students) _displayedFor(entry.key, entry.value).id,
    ];
    final chosen = selectable.where(selected.contains).length;
    final checkedOpen =
        c.expandedCheckedExams.contains(exam) || todoStudents.isEmpty;

    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 600;
        if (flat) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 8, 2, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        exam,
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    TextButton(
                      onPressed: onOpenExam,
                      child: const Text('시험 열기'),
                    ),
                  ],
                ),
              ),
              Panel(
                padding: narrow
                    ? const EdgeInsets.symmetric(horizontal: 14, vertical: 4)
                    : const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
                child: _studentRows(
                  context,
                  students,
                  narrow,
                  showTopDivider: false,
                ),
              ),
            ],
          );
        }
        return Panel(
          flat: narrow,
          padding: narrow
              ? const EdgeInsets.symmetric(vertical: 12)
              : const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _groupHeader(
                chosen,
                selectable,
                c,
                context,
                students.length,
                key,
                ready,
              ),
              const SizedBox(height: 10),
              _statusBar(studentStatusCounts, students.length),
              const SizedBox(height: 6),
              _statusLegend(context, studentStatusCounts),
              if (todoStudents.isNotEmpty) ...[
                const SizedBox(height: 8),
                _studentRows(context, todoStudents, narrow),
              ],
              if (checkedStudents.isNotEmpty && todoStudents.isNotEmpty)
                _foldToggle(
                  context,
                  '확인 완료 ${checkedStudents.length}명',
                  checkedOpen,
                  () {
                    checkedOpen
                        ? c.expandedCheckedExams.remove(exam)
                        : c.expandedCheckedExams.add(exam);
                    onToggle();
                  },
                ),
              if (checkedStudents.isNotEmpty && checkedOpen) ...[
                if (todoStudents.isEmpty) const SizedBox(height: 8),
                _studentRows(context, checkedStudents, narrow),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _statusLegend(
    BuildContext context,
    Map<SubmissionStatus, int> counts,
  ) {
    final baseStyle = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: mutedInk, fontSize: 13);
    final countStyle = baseStyle?.copyWith(
      color: ink,
      fontWeight: FontWeight.w600,
    );
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        for (final status in statusDisplayOrder)
          if (counts[status]! > 0)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: _statusColor(status),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 4),
                Text.rich(
                  TextSpan(
                    style: baseStyle,
                    children: [
                      TextSpan(text: '${status.label} '),
                      TextSpan(text: '${counts[status]}', style: countStyle),
                    ],
                  ),
                ),
              ],
            ),
      ],
    );
  }

  Widget _studentRows(
    BuildContext context,
    List<MapEntry<String, List<Submission>>> entries,
    bool narrow, {
    bool showTopDivider = true,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (showTopDivider) const Divider(height: 1, color: neutralBorder),
      for (var i = 0; i < entries.length; i++) ...[
        if (i > 0) const Divider(height: 1, color: neutralBorder),
        _buildStudentRow(entries[i].key, entries[i].value, narrow),
      ],
    ],
  );

  Widget _buildStudentRow(
    String student,
    List<Submission> attempts,
    bool narrow,
  ) {
    final displayed = _displayedFor(student, attempts);
    final row = _StudentRow(
      controller: controller,
      student: student,
      attempts: attempts,
      totalAttempts: totalAttemptsByStudent[student] ?? attempts.length,
      displayed: displayed,
      states: states,
      narrow: narrow,
      checked: selected.contains(displayed.id),
      onCheck: (v) => onSelect([displayed.id], v),
      onPickAttempt: (a) {
        controller.selectedAttempts[(exam, student)] = a.id;
        onToggle();
      },
      onGrade: () => onGrade(displayed),
      onDelete: () => onDelete(displayed),
      onEdit: () => onEdit(displayed),
      onResult: onResult,
    );
    if (returnTarget?.id == displayed.id) {
      return KeyedSubtree(key: returnTarget!.key, child: row);
    }
    return row;
  }

  Widget _groupHeader(
    int chosen,
    List<String> selectable,
    AppController c,
    BuildContext context,
    int studentCount,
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
      Text(
        exam,
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(fontWeight: FontWeight.bold),
      ),
      Text(
        '$studentCount명',
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: mutedInk),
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
              color: key == null ? reviewColor : green,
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
          onChanged: (v) => c.run(
            '답안지 연결 중',
            () => c.linkExamKey(exam, v),
            stage: DiagnosticStage.linkKey,
          ),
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

class _StudentRow extends StatelessWidget {
  final AppController controller;
  final String student;
  final List<Submission> attempts;
  final int totalAttempts;
  final Submission displayed;
  final Map<String, SubmissionState> states;
  final bool narrow;
  final bool checked;
  final ValueChanged<bool> onCheck;
  final ValueChanged<Submission> onPickAttempt;
  final VoidCallback onGrade, onDelete, onEdit, onResult;

  const _StudentRow({
    required this.controller,
    required this.student,
    required this.attempts,
    required this.totalAttempts,
    required this.displayed,
    required this.states,
    required this.narrow,
    required this.checked,
    required this.onCheck,
    required this.onPickAttempt,
    required this.onGrade,
    required this.onDelete,
    required this.onEdit,
    required this.onResult,
  });

  @override
  Widget build(BuildContext context) {
    final c = controller, s = displayed;
    final state = states[s.id]!;
    final statusTooltip = _statusLabel(state);
    final rowStatus = _rowStatusText(state);
    final icon = s.imagePaths.isNotEmpty && s.imagePaths.every(c.archive.stored)
        ? Icons.cloud_outlined
        : _statusIcon(state.status);
    final color = _statusColor(state.status);
    final shortDate = formatDate(s.savedAt);
    final fullDate = formatDate(s.savedAt, includeTime: true);
    final urgentOther = moreUrgentOtherAttempt(
      attempts,
      s,
      (item) => states[item.id]!,
    );
    final theme = Theme.of(context);
    final canSend = state.canGrade && c.config != null;

    void openResult(GradeResult result) {
      c.current = result;
      onResult();
    }

    final actionButton = _actionButton(context, state, canSend, openResult);
    return InkWell(
      key: ValueKey(('submission', s.exam, s.student, s.attempt)),
      onTap: switch (state) {
        Graded(:final result) => () => openResult(result),
        _ when state.canEdit => onEdit,
        _ => null,
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Checkbox(
                value: checked,
                onChanged: (v) => onCheck(v!),
                semanticLabel: '${s.student} 선택',
                materialTapTargetSize: narrow
                    ? MaterialTapTargetSize.shrinkWrap
                    : null,
                visualDensity: narrow
                    ? const VisualDensity(horizontal: -4, vertical: -2)
                    : VisualDensity.compact,
              ),
              SizedBox(width: narrow ? 4 : 6),
              Tooltip(
                message: statusTooltip,
                excludeFromSemantics: true,
                child: Icon(
                  icon,
                  size: 20,
                  color: color,
                  semanticLabel: statusTooltip,
                ),
              ),
              SizedBox(width: narrow ? 6 : 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          student,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: ink,
                          ),
                        ),
                        if (attempts.length > 1)
                          _attemptSelector(context)
                        else if (totalAttempts > 1)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              border: Border.all(color: neutralBorder),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${displayed.attempt}회차',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: ink,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        if (urgentOther != null)
                          _urgentBadge(context, urgentOther),
                      ],
                    ),
                    if (narrow)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: _narrowMetaLine(theme, state, shortDate),
                      ),
                  ],
                ),
              ),
              if (!narrow) ...[
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: state is Failed && state.error.trim().isNotEmpty
                      ? Tooltip(
                          message: state.error,
                          child: Text(
                            rowStatus,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: failureColor,
                              fontSize: 13,
                            ),
                          ),
                        )
                      : Text(
                          rowStatus,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: state is Failed ? failureColor : ink,
                            fontSize: 13,
                          ),
                        ),
                ),
                const SizedBox(width: 10),
                Tooltip(
                  message: fullDate,
                  child: Text(
                    shortDate,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: mutedInk,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
              if (actionButton != null) ...[
                SizedBox(width: narrow ? 6 : 10),
                actionButton,
              ],
              PopupMenuButton<String>(
                popUpAnimationStyle: WorkspaceMotion.menu(context),
                tooltip: '더 보기',
                icon: Icon(
                  Icons.more_vert,
                  size: narrow ? 20 : 24,
                  color: mutedInk,
                ),
                padding: EdgeInsets.zero,
                constraints: BoxConstraints(
                  minWidth: narrow ? 28 : 36,
                  minHeight: 40,
                ),
                onSelected: (v) => switch (v) {
                  'error' => showDialog<void>(
                    context: context,
                    animationStyle: WorkspaceMotion.dialog(context),
                    builder: (dialogContext) => AlertDialog(
                      title: Text('${s.student} · ${s.attempt}회차 실패 사유'),
                      content: SelectableText((state as Failed).error),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          child: const Text('닫기'),
                        ),
                      ],
                    ),
                  ),
                  'photos' => showDialog<void>(
                    context: context,
                    animationStyle: WorkspaceMotion.dialog(context),
                    builder: (_) => OriginalViewer(
                      s.imagePaths,
                      controller: c,
                      exportName: '${s.student}_채점지',
                    ),
                  ),
                  'edit' => onEdit(),
                  'regrade' => onGrade(),
                  'delete' => onDelete(),
                  _ => null,
                },
                itemBuilder: (_) => [
                  if (state is Failed && state.error.trim().isNotEmpty)
                    const PopupMenuItem(
                      value: 'error',
                      child: Text('실패 사유 보기'),
                    ),
                  PopupMenuItem(
                    value: 'photos',
                    child: Text('사진 보기 · ${s.imagePaths.length}장'),
                  ),
                  if (state.canEdit)
                    const PopupMenuItem(value: 'edit', child: Text('사진 편집')),
                  if (state.result != null && canSend)
                    const PopupMenuItem(value: 'regrade', child: Text('다시 채점')),
                  if (state.canDelete)
                    const PopupMenuItem(value: 'delete', child: Text('삭제')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _narrowMetaLine(
    ThemeData theme,
    SubmissionState state,
    String shortDate,
  ) {
    final isFailed = state is Failed;
    final statusStyle = theme.textTheme.bodySmall?.copyWith(
      color: isFailed ? failureColor : mutedInk,
      fontSize: 12,
    );
    final dateStyle = theme.textTheme.bodySmall?.copyWith(
      color: mutedInk,
      fontSize: 12,
    );
    final row = LayoutBuilder(
      builder: (context, box) {
        final status = Text(
          _narrowStatusText(state),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: statusStyle,
        );
        final date = Text(' · $shortDate', style: dateStyle);
        if (box.maxWidth < MediaQuery.textScalerOf(context).scale(108)) {
          return Wrap(children: [status, date]);
        }
        return Row(
          children: [
            Flexible(child: status),
            date,
          ],
        );
      },
    );
    if (state is Failed && state.error.trim().isNotEmpty) {
      return Tooltip(message: state.error, child: row);
    }
    return row;
  }

  Widget? _actionButton(
    BuildContext context,
    SubmissionState state,
    bool canSend,
    void Function(GradeResult) openResult,
  ) {
    final compact = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(narrow ? 44 : 48, 36)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: narrow ? 10 : 14, vertical: 0),
      ),
      textStyle: narrow
          ? WidgetStatePropertyAll(
              Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 13),
            )
          : null,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    if (state.result case final result?) {
      return OutlinedButton(
        style: compact,
        onPressed: () => openResult(result),
        child: const Text('결과'),
      );
    }
    if (canSend) {
      return TextButton(
        style: compact,
        onPressed: onGrade,
        child: Text(state is Failed ? '재전송' : '채점'),
      );
    }
    return null;
  }

  Widget _attemptSelector(BuildContext context) {
    final theme = Theme.of(context);
    final scores = [
      for (final a in attempts)
        if (states[a.id]?.result case final r?) r.score.toStringAsFixed(0),
    ];
    return MenuAnchor(
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(Colors.white),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(6),
        shadowColor: const WidgetStatePropertyAll(Color(0x26000000)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: neutralBorder),
          ),
        ),
      ),
      menuChildren: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$student · 회차 ${attempts.length}개',
                style: theme.textTheme.bodySmall?.copyWith(color: mutedInk),
              ),
              if (scores.length > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '점수 변화 ${scores.join(' → ')}',
                    style: theme.textTheme.bodySmall?.copyWith(color: mutedInk),
                  ),
                ),
            ],
          ),
        ),
        for (final a in attempts.reversed)
          _attemptMenuItem(a, states[a.id]!, a.id == displayed.id),
      ],
      builder: (context, menu, _) => Tooltip(
        message: '회차 선택',
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => menu.isOpen ? menu.close() : menu.open(),
          child: Container(
            padding: const EdgeInsets.fromLTRB(7, 1, 2, 1),
            decoration: BoxDecoration(
              border: Border.all(color: neutralBorder),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${displayed.attempt}회차',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: ink,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const Icon(Icons.arrow_drop_down, size: 18, color: ink),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _attemptMenuItem(
    Submission attempt,
    SubmissionState aState,
    bool current,
  ) => MenuItemButton(
    style: current
        ? MenuItemButton.styleFrom(backgroundColor: selectedFill)
        : null,
    onPressed: () => onPickAttempt(attempt),
    child: SizedBox(
      width: narrow ? 252 : 260,
      child: Row(
        children: [
          Icon(
            _statusIcon(aState.status),
            size: 18,
            color: _statusColor(aState.status),
          ),
          const SizedBox(width: 6),
          Text(
            '${attempt.attempt}회차',
            style: const TextStyle(fontWeight: FontWeight.w600, color: ink),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _statusLabel(aState),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: aState is Failed ? failureColor : ink,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            formatDate(attempt.savedAt),
            style: const TextStyle(color: mutedInk, fontSize: 12),
          ),
        ],
      ),
    ),
  );

  Widget _urgentBadge(BuildContext context, Submission other) {
    final otherStatus = states[other.id]!.status;
    return Tooltip(
      message: '${other.attempt}회차로 전환',
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => onPickAttempt(other),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
          decoration: BoxDecoration(
            color: reviewBannerFill,
            border: Border.all(color: reviewBannerBorder),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            '${other.attempt}회차 ${otherStatus.label}',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: reviewColor, fontWeight: FontWeight.w500),
          ),
        ),
      ),
    );
  }
}

Widget _statusBar(Map<SubmissionStatus, int> counts, int total) {
  if (total <= 0) return const SizedBox.shrink();
  return ClipRRect(
    borderRadius: BorderRadius.circular(3),
    child: Container(
      height: 6,
      color: neutralBorder,
      child: Row(
        children: [
          for (final status in statusDisplayOrder)
            if ((counts[status] ?? 0) > 0)
              Expanded(
                flex: counts[status]!,
                child: Container(color: _statusColor(status)),
              ),
        ],
      ),
    ),
  );
}

Widget _foldToggle(
  BuildContext context,
  String label,
  bool open,
  VoidCallback onTap,
) => InkWell(
  borderRadius: BorderRadius.circular(8),
  onTap: onTap,
  child: Padding(
    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
    child: Row(
      children: [
        AnimatedRotation(
          turns: open ? .25 : 0,
          duration: WorkspaceMotion.time(context, open ? 180 : 140),
          curve: WorkspaceMotion.settle,
          child: const Icon(Icons.chevron_right, size: 20, color: mutedInk),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: mutedInk),
        ),
      ],
    ),
  ),
);
