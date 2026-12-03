import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../app_controller.dart';
import '../domain/grading_engine.dart';
import '../domain/models.dart';
import 'widgets.dart';
import 'grading_progress.dart';

class HistoryScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback onOpen;
  const HistoryScreen({
    required this.controller,
    required this.onOpen,
    super.key,
  });
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String query = '';
  final selected = <String>{};

  List<GradeResult> get chosen => [
    for (final r in widget.controller.results)
      if (selected.contains(r.id)) r,
  ];

  void select(Iterable<String> ids, bool value) =>
      setState(() => value ? selected.addAll(ids) : selected.removeAll(ids));

  String _deleteNotice(Iterable<GradeResult> targets) {
    final c = widget.controller;
    final ids = {for (final r in targets) r.id};
    final linked = c.submissions.where((s) => ids.contains(s.id)).toList();
    final photos = <String>{
      for (final r in targets) ...r.imagePaths,
      for (final s in linked) ...s.imagePaths,
    };
    if (linked.isNotEmpty && photos.isNotEmpty) {
      return '연결된 답안 ${linked.length}건과 사진 ${photos.length}장도 함께 삭제합니다.';
    }
    if (linked.isNotEmpty) {
      return '연결된 답안 ${linked.length}건도 함께 삭제합니다.';
    }
    if (photos.isNotEmpty) {
      return '사진 ${photos.length}장도 함께 삭제합니다.';
    }
    return '선택한 채점 이력을 삭제합니다.';
  }

  Future<void> deleteOne(GradeResult r) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${r.student} · ${r.exam} 삭제'),
        content: Text(_deleteNotice([r])),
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
    if (yes != true || !mounted) return;
    final c = widget.controller;
    final ok = await c.run('삭제 중', () async {
      await c.deleteResult(r.id);
      return true;
    });
    if (ok == true && mounted) {
      setState(() => selected.remove(r.id));
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('삭제됨')));
    }
  }

  Future<void> deleteSelected() async {
    final c = widget.controller;
    final doomed = chosen;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('채점 이력 ${doomed.length}건 삭제'),
        content: Text(_deleteNotice(doomed)),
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
    if (yes != true || !mounted) return;
    final deleted = await c.run(
      '삭제 중',
      () => c.deleteResults(doomed.map((r) => r.id)),
    );
    if (deleted != null && mounted) {
      setState(() => selected.removeAll(doomed.map((r) => r.id)));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$deleted건 삭제됨')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    selected.retainWhere(
      (id) => !c.isGrading(id) && c.results.any((r) => r.id == id),
    );
    final pending = c.submissions
        .where(
          (s) =>
              (c.isGrading(s.id) || s.error != null) &&
              '${s.exam} ${s.student}'.toLowerCase().contains(
                query.toLowerCase(),
              ),
        )
        .toList();
    final records = c.results
        .where(
          (r) =>
              !pending.any((s) => s.id == r.id) &&
              '${r.exam} ${r.student}'.toLowerCase().contains(
                query.toLowerCase(),
              ),
        )
        .toList();
    final visibleIds = [for (final r in records) r.id];
    final visibleSelected = visibleIds.where(selected.contains).length;
    return Column(
      children: [
        const PageHeading('채점 이력'),
        GradingProgressView(controller: c),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                decoration: const InputDecoration(
                  labelText: '검색',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (s) => setState(() => query = s),
              ),
              const SizedBox(height: 16),
              if (records.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Checkbox(
                        tristate: true,
                        value: visibleSelected == 0
                            ? false
                            : visibleSelected == visibleIds.length
                            ? true
                            : null,
                        onChanged: (_) => select(
                          visibleIds,
                          visibleSelected < visibleIds.length,
                        ),
                        semanticLabel: '채점 이력 전체 선택',
                      ),
                      Text(
                        selected.isEmpty ? '전체 선택' : '${selected.length}건 선택됨',
                      ),
                      if (selected.isNotEmpty) ...[
                        OutlinedButton.icon(
                          onPressed: deleteSelected,
                          icon: const Icon(Icons.delete_outline),
                          label: Text('선택 삭제 ${selected.length}'),
                        ),
                        TextButton(
                          onPressed: () => setState(selected.clear),
                          child: const Text('선택 해제'),
                        ),
                      ],
                    ],
                  ),
                ),
              for (final s in pending)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    c.isGrading(s.id)
                        ? Icons.hourglass_top
                        : Icons.error_outline,
                  ),
                  title: Text('${s.student} · ${s.exam}'),
                  subtitle: Text(
                    c.isGrading(s.id)
                        ? '${c.gradingStatus(s.id).label} · ${s.attempt}회차 · 사진 ${s.imagePaths.length}장'
                        : '채점 실패 · ${s.error}',
                  ),
                  trailing: c.isGrading(s.id)
                      ? null
                      : OutlinedButton(
                          onPressed: c.keyFor(s) == null || c.config == null
                              ? null
                              : () => c.requestGrading([s.id]),
                          child: const Text('다시 채점'),
                        ),
                ),
              if (records.isEmpty && pending.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('결과 없음'),
                  ),
                )
              else
                ...records.map(
                  (r) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Checkbox(
                      value: selected.contains(r.id),
                      onChanged: (v) => select([r.id], v!),
                      semanticLabel: '${r.student} · ${r.exam} 선택',
                    ),
                    title: Text('${r.student} · ${r.exam}'),
                    subtitle: Text(
                      '완료 · ${r.score.toStringAsFixed(0)}점 · 오답 ${r.items.length - r.correctCount}개 / ${r.date.toLocal().toString().substring(0, 16)}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OutlinedButton(
                          onPressed: () {
                            c.current = r;
                            widget.onOpen();
                          },
                          child: const Text('결과 보기'),
                        ),
                        IconButton(
                          tooltip: '삭제',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => deleteOne(r),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  OutlinedButton(
                    onPressed: records.isEmpty
                        ? null
                        : () => c.run('CSV 파일 저장 중', () async {
                            await FilePicker.saveFile(
                              dialogTitle: '채점 결과 CSV 저장',
                              fileName: 'wordmark-results.csv',
                              mimeType: 'text/csv',
                              bytes: Uint8List.fromList(
                                utf8.encode(resultsCsv(records)),
                              ),
                            );
                          }),
                    child: const Text('CSV 저장'),
                  ),
                  OutlinedButton(
                    onPressed: records.isEmpty
                        ? null
                        : () async {
                            await Clipboard.setData(
                              ClipboardData(text: resultsCsv(records)),
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('복사됨')),
                              );
                            }
                          },
                    child: const Text('CSV 복사'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
