import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../domain/archive_group.dart';
import 'widgets.dart';
import 'format_date.dart';

String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

class PhotoArchiveScreen extends StatefulWidget {
  final AppController controller;
  const PhotoArchiveScreen({super.key, required this.controller});
  @override
  State<PhotoArchiveScreen> createState() => _PhotoArchiveScreenState();
}

class _PhotoArchiveScreenState extends State<PhotoArchiveScreen> {
  AppController get c => widget.controller;
  bool upload = true, unchecked = false, running = false, stopped = false;
  int days = 3, done = 0, total = 0;
  DateTime? date;
  String query = '';
  String? exam, message;
  final selected = <String>{};
  final sizes = <String, int>{};
  bool get locked => running;
  int size(String p) => sizes[p] ?? c.archive.remoteSize(p);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      c.archive.load();
      for (final folder in ['answers', 'keys']) {
        final dir = Directory('${c.store.root.path}/$folder');
        if (!await dir.exists()) continue;
        await for (final file in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (file is File && c.archive.relative(file.path) != null) {
            sizes[file.path] = await file.length();
          }
        }
      }
      if (!mounted) return;
      reset();
      await c.archive.drive.initialize();
    } catch (_) {
      message = '사진 보관 목록 또는 계정 정보를 불러오지 못했습니다.';
    }
    if (mounted) setState(() {});
  }

  List<String> pages(ArchiveGroup g) => g.paths
      .where((p) => upload ? sizes.containsKey(p) : c.archive.stored(p))
      .toList();

  List<ArchiveGroup> get groups {
    final cutoff =
        date ?? (days == 0 ? null : c.clock().subtract(Duration(days: days)));
    return c.archiveGroups(upload: upload).where((g) {
      final r = g.result;
      if (r != null &&
          (upload && !unchecked && !r.checked ||
              cutoff != null && r.date.isAfter(cutoff))) {
        return false;
      }
      return '${g.exam} ${r?.student ?? ''}'.toLowerCase().contains(
            query.toLowerCase(),
          ) &&
          pages(g).isNotEmpty;
    }).toList();
  }

  void reset() => setState(() {
    selected.clear();
    selected.addAll(groups.where((g) => !g.isKey).map((g) => g.id));
    exam = null;
  });

  Future<void> account() async {
    setState(() {
      running = true;
      message = null;
    });
    try {
      final drive = c.archive.drive;
      if (drive.account == null) {
        await drive.connect();
      } else {
        await drive.disconnect();
      }
    } catch (e) {
      message = e is FormatException ? e.message : 'Drive 계정 연결을 변경하지 못했습니다.';
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  Future<void> transfer(List<String> paths) async {
    if (running || paths.isEmpty) return;
    final bytes = paths.fold(0, (n, p) => n + size(p));
    if (upload &&
        !await confirm(
          context,
          title: 'Drive로 이동',
          body:
              '사진 ${paths.length}장(${_mb(bytes)})을 올린 뒤 기기에서 삭제합니다. 사진 보관에서 다시 내려받을 수 있습니다.',
          action: '이동',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() {
      running = true;
      stopped = false;
      done = 0;
      total = paths.length;
      message = null;
    });
    var movedBytes = 0;
    try {
      for (final path in paths) {
        if (!mounted || stopped) break;
        await c.transferPhoto(path, upload: upload);
        movedBytes += size(path);
        if (upload) {
          sizes.remove(path);
        } else {
          sizes[path] = c.archive.remoteSize(path);
        }
        done++;
        if (mounted) setState(() {});
      }
      message =
          '${stopped ? '중지됨 · ' : ''}${upload ? '$done장 이동 · ${_mb(movedBytes)} 확보' : '$done장 내려받음'}';
    } catch (e) {
      message = e is FormatException
          ? e.message
          : '$done장 완료 · 전송에 실패했습니다. 계정과 네트워크를 확인하세요.';
    } finally {
      if (mounted) {
        setState(() {
          running = false;
          total = 0;
        });
      }
    }
  }

  Widget check(List<ArchiveGroup> rows) {
    final n = rows.where((g) => selected.contains(g.id)).length;
    return Checkbox(
      tristate: true,
      value: n == 0
          ? false
          : n == rows.length
          ? true
          : null,
      onChanged: locked
          ? null
          : (_) => setState(() {
              for (final g in rows) {
                if (n == rows.length) {
                  selected.remove(g.id);
                } else {
                  selected.add(g.id);
                }
              }
            }),
    );
  }

  Widget groupRow(ArchiveGroup g) {
    final r = g.result;
    final n = g.paths.where(c.archive.stored).length;
    return ListTile(
      leading: check([g]),
      selected: selected.contains(g.id),
      selectedTileColor: selectedFill,
      title: Text(r == null ? g.exam : '${r.student} · ${g.attempt}회차'),
      subtitle: Text(
        [
          if (r != null)
            '${r.score.round()}점 · ${r.checked ? '확인 완료' : '확인 전'} · ${formatDate(r.date)}',
          if (n > 0 && n < g.paths.length) '일부 보관됨',
          summary([g]),
        ].join('\n'),
      ),
      trailing: Icon(
        upload ? Icons.check_circle_outline : Icons.cloud_outlined,
      ),
    );
  }

  String summary(List<ArchiveGroup> rows) {
    final paths = rows.expand(pages).toSet();
    return '${paths.length}장 · ${_mb(paths.fold(0, (n, p) => n + size(p)))}';
  }

  @override
  Widget build(BuildContext context) {
    final rows = groups;
    final exams = <String, List<ArchiveGroup>>{};
    for (final g in rows.where((g) => !g.isKey)) {
      (exams[g.exam] ??= []).add(g);
    }
    final keys = rows.where((g) => g.isKey).toList();
    final chosen = rows.where((g) => selected.contains(g.id)).toList();
    final paths = chosen.expand(pages).toSet().toList();
    final local = sizes.values.fold(0, (a, b) => a + b);
    final movable = c
        .archiveGroups(upload: true)
        .expand((g) => g.paths)
        .toSet()
        .fold(0, (n, p) => n + (sizes[p] ?? 0));
    final detail = exams[exam];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeading('사진 보관'),
        Panel(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.cloud_outlined),
                title: Text(c.archive.drive.account?.email ?? 'Google Drive'),
                trailing: TextButton(
                  onPressed: locked ? null : account,
                  child: Text(c.archive.drive.account == null ? '연결' : '연결 해제'),
                ),
              ),
              Text(
                '기기 ${_mb(local)} · 이동 가능 ${_mb(movable)} · Drive ${c.archive.count}장',
              ),
              LinearProgressIndicator(
                value: local == 0 ? 0 : (movable / local).clamp(0, 1),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('기기 → Drive')),
            ButtonSegment(value: false, label: Text('Drive → 기기')),
          ],
          selected: {upload},
          onSelectionChanged: locked
              ? null
              : (v) {
                  upload = v.first;
                  days = upload ? 3 : 0;
                  date = null;
                  reset();
                },
        ),
        TextField(
          enabled: !locked,
          decoration: const InputDecoration(
            labelText: '학생·시험 이름 검색',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (v) {
            query = v.trim();
            reset();
          },
        ),
        Wrap(
          spacing: 6,
          children: [
            ActionChip(
              label: Text(date == null ? '날짜' : formatDate(date!)),
              onPressed: locked
                  ? null
                  : () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: date ?? c.clock(),
                        firstDate: DateTime(2000),
                        lastDate: c.clock(),
                      );
                      if (d != null && mounted) {
                        date = DateTime(
                          d.year,
                          d.month,
                          d.day + 1,
                        ).subtract(const Duration(microseconds: 1));
                        reset();
                      }
                    },
            ),
            for (final v in [3, 7, 30, 90, 0])
              ChoiceChip(
                label: Text(v == 0 ? '전체' : '$v일 이전'),
                selected: date == null && days == v,
                onSelected: locked
                    ? null
                    : (_) {
                        date = null;
                        days = v;
                        reset();
                      },
              ),
            if (upload)
              FilterChip(
                label: const Text('확인 전 포함'),
                selected: unchecked,
                onSelected: locked
                    ? null
                    : (v) {
                        unchecked = v;
                        reset();
                      },
              ),
          ],
        ),
        if (total > 0) ...[
          LinearProgressIndicator(value: done / total),
          TextButton(
            onPressed: stopped ? null : () => setState(() => stopped = true),
            child: Text('${upload ? '업로드' : '다운로드'} 중 $done/$total장 · 중지'),
          ),
        ] else
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              FilledButton(
                onPressed:
                    locked || paths.isEmpty || c.archive.drive.account == null
                    ? null
                    : () => transfer(paths),
                child: Text(
                  '${upload ? 'Drive로 이동' : '내려받기'} ${paths.length}장',
                ),
              ),
              Text(
                '${chosen.length}건 · ${_mb(paths.fold(0, (n, p) => n + size(p)))}',
              ),
              TextButton(
                onPressed: locked ? null : () => setState(selected.clear),
                child: const Text('선택 해제'),
              ),
            ],
          ),
        if (message != null) Text(message!),
        if (detail != null) ...[
          TextButton(
            onPressed: () => setState(() => exam = null),
            child: const Text('← 시험 목록'),
          ),
          ListTile(leading: check(detail), title: Text(exam!)),
          ...detail.map(groupRow),
        ] else ...[
          Text('시험 ${exams.length}개'),
          for (final entry in exams.entries)
            Card(
              child: ListTile(
                leading: check(entry.value),
                title: Text(entry.key),
                selected: entry.value.any((g) => selected.contains(g.id)),
                selectedTileColor: selectedFill,
                subtitle: Text(
                  '${entry.value.length}건 · ${formatDate(entry.value.first.result!.date)} · ${summary(entry.value)}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => setState(() => exam = entry.key),
              ),
            ),
          Text('답안지 ${keys.length}개'),
          ...keys.map(groupRow),
        ],
      ],
    );
  }
}
