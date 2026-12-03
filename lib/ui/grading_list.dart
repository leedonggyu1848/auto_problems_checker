import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../domain/models.dart';
import 'widgets.dart';

enum _Filter { all, ready, unlinked, failed, graded }

const _red = Color(0xffad5547), _amber = Color(0xff976422);

/// Saved answers grouped by exam: each exam links one answer key, and
/// grading is sent per student or for a whole exam.
class GradingList extends StatefulWidget {
  final AppController controller;
  final VoidCallback onResult, onSettings;
  const GradingList({
    required this.controller,
    required this.onResult,
    required this.onSettings,
    super.key,
  });
  @override
  State<GradingList> createState() => _GradingListState();
}

class _GradingListState extends State<GradingList> {
  var filter = _Filter.all;

  _Filter statusOf(Submission s) {
    final c = widget.controller;
    if (c.isGraded(s)) return _Filter.graded;
    if (s.error != null) return _Filter.failed;
    if (c.keyFor(s) == null) return _Filter.unlinked;
    return _Filter.ready;
  }

  Future<bool> confirmSend(int photos) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('채점 전송'),
          content: Text('사진 $photos장을 외부 API로 전송합니다.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('전송'),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> gradeOne(Submission s) async {
    if (!await confirmSend(s.imagePaths.length)) return;
    final c = widget.controller;
    await c.run('채점 전송 중', () => c.gradeSubmission(s.id));
    if (mounted && c.error == null) widget.onResult();
  }

  Future<void> gradeMany(List<Submission> ready, {String? exam}) async {
    final photos = ready.fold<int>(0, (n, s) => n + s.imagePaths.length);
    if (!await confirmSend(photos)) return;
    final c = widget.controller;
    final graded = await c.run('채점 전송 중', () => c.gradeAllReady(exam: exam));
    if (graded != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$graded건 채점 완료')));
    }
  }

  Future<void> delete(Submission s) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${s.student} · ${s.attempt}회차 삭제'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    final c = widget.controller;
    await c.run('삭제 중', () => c.deleteSubmission(s.id));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final counts = {for (final f in _Filter.values) f: 0};
    for (final s in c.submissions) {
      counts[statusOf(s)] = counts[statusOf(s)]! + 1;
    }
    counts[_Filter.all] = c.submissions.length;
    final shown = c.submissions
        .where((s) => filter == _Filter.all || statusOf(s) == filter)
        .toList();
    final exams = <String, List<Submission>>{};
    for (final s in shown) {
      (exams[s.exam] ??= []).add(s);
    }
    final ready = c.readySubmissions;
    const labels = {
      _Filter.all: '전체',
      _Filter.ready: '대기',
      _Filter.unlinked: '미연결',
      _Filter.failed: '실패',
      _Filter.graded: '완료',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final f in _Filter.values)
                ChoiceChip(
                  label: Text('${labels[f]} ${counts[f]}'),
                  selected: filter == f,
                  onSelected: (_) => setState(() => filter = f),
                ),
              FilledButton.icon(
                onPressed: ready.isNotEmpty && c.config != null
                    ? () => gradeMany(ready)
                    : null,
                icon: const Icon(Icons.send),
                label: Text('전체 채점 ${ready.length}'),
              ),
            ],
          ),
        ),
        if (shown.isEmpty)
          const Panel(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('답안 없음')),
            ),
          )
        else
          for (final MapEntry(key: exam, value: items) in exams.entries)
            _ExamGroup(
              controller: c,
              exam: exam,
              items: items,
              onGradeExam: (ready) => gradeMany(ready, exam: exam),
              onGrade: gradeOne,
              onDelete: delete,
              onResult: widget.onResult,
              onToggle: () => setState(() {}),
            ),
      ],
    );
  }
}

class _ExamGroup extends StatelessWidget {
  final AppController controller;
  final String exam;
  final List<Submission> items;
  final void Function(List<Submission>) onGradeExam;
  final void Function(Submission) onGrade, onDelete;
  final VoidCallback onResult, onToggle;
  const _ExamGroup({
    required this.controller,
    required this.exam,
    required this.items,
    required this.onGradeExam,
    required this.onGrade,
    required this.onDelete,
    required this.onResult,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final c = controller, key = c.keyForExam(exam);
    final ready = c.readySubmissions.where((s) => s.exam == exam).toList();
    final collapsed = c.collapsedExams.contains(exam);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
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
                        Text('${items.length}명'),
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
                          '${k.name} · ${k.answers.length}문항',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) =>
                      c.run('답안지 연결 중', () => c.linkExamKey(exam, v)),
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
          ),
          if (!collapsed) const SizedBox(height: 8),
          if (!collapsed)
            for (final s in items)
              _SubmissionTile(
                controller: c,
                submission: s,
                onGrade: () => onGrade(s),
                onDelete: () => onDelete(s),
                onResult: onResult,
              ),
        ],
      ),
    );
  }
}

class _SubmissionTile extends StatelessWidget {
  final AppController controller;
  final Submission submission;
  final VoidCallback onGrade, onDelete, onResult;
  const _SubmissionTile({
    required this.controller,
    required this.submission,
    required this.onGrade,
    required this.onDelete,
    required this.onResult,
  });

  @override
  Widget build(BuildContext context) {
    final c = controller, s = submission;
    final linked = c.keyFor(s) != null && c.config != null;
    final result = c.results.where((r) => r.id == s.id).firstOrNull;
    final failed = result == null && s.error != null;
    final (icon, color, status) = result != null
        ? (Icons.check_circle, green, '${result.score.toStringAsFixed(0)}점')
        : failed
        ? (Icons.error_outline, _red, '실패')
        : c.keyFor(s) == null
        ? (Icons.link_off, _amber, '미연결')
        : (Icons.schedule, ink, '대기');
    final date = s.savedAt.toLocal().toString().substring(5, 16);
    void openResult() {
      c.current = result;
      onResult();
    }

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Tooltip(
        message: status,
        child: Icon(icon, color: color),
      ),
      title: Text('${s.student} · ${s.attempt}회차'),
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
          else if (linked)
            FilledButton(
              onPressed: onGrade,
              child: Text(failed ? '재전송' : '채점'),
            ),
          PopupMenuButton<String>(
            tooltip: '더 보기',
            onSelected: (v) => switch (v) {
              'photos' => showDialog<void>(
                context: context,
                builder: (_) => OriginalViewer(s.imagePaths),
              ),
              'regrade' => onGrade(),
              'delete' => onDelete(),
              _ => null,
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'photos', child: Text('사진 보기')),
              if (result != null && linked)
                const PopupMenuItem(value: 'regrade', child: Text('다시 채점')),
              if (result == null)
                const PopupMenuItem(value: 'delete', child: Text('삭제')),
            ],
          ),
        ],
      ),
    );
  }
}
