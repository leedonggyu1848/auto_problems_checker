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
  bool upload = true, unchecked = false, connecting = false;
  int days = 3;

  /// A single picked day; the chip shows exactly this day.
  DateTime? date;
  String query = '';
  String? exam, message;
  final selected = <String>{};
  final sizes = <String, int>{};
  ArchiveTransfer? get job => c.archiveTransfer;
  bool get transferring => job?.running ?? false;
  bool get locked => connecting || transferring;
  int size(String p) => sizes[p] ?? c.archive.remoteSize(p);

  /// Present on this device now, whether it was there at load time or
  /// came back from Drive since.
  bool onDevice(String p) =>
      !c.archive.stored(p) &&
      (sizes.containsKey(p) || c.archive.remoteSize(p) > 0);

  @override
  void initState() {
    super.initState();
    final current = job;
    if (current != null) {
      upload = current.upload;
      days = upload ? 3 : 0;
    }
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
      setState(() {});
      await c.archive.drive.initialize();
    } catch (_) {
      message = '사진 보관 목록 또는 계정 정보를 불러오지 못했습니다.';
    }
    if (mounted) setState(() {});
  }

  List<String> pages(ArchiveGroup g) =>
      g.paths.where((p) => upload ? onDevice(p) : c.archive.stored(p)).toList();

  bool inDateRange(ArchiveGroup g) {
    final picked = date;
    if (picked == null && days == 0) return true;
    final d = g.date;
    if (d == null) return false;
    if (picked != null) return DateUtils.isSameDay(d, picked);
    return !d.isAfter(c.clock().subtract(Duration(days: days)));
  }

  /// Every group this direction could move, before search and filters.
  List<ArchiveGroup> get movableGroups => c
      .archiveGroups(upload: upload)
      .where((g) => pages(g).isNotEmpty)
      .toList();

  List<ArchiveGroup> get groups {
    final q = query.toLowerCase();
    return movableGroups.where((g) {
      final r = g.result;
      if (upload && r != null && !unchecked && !r.checked) return false;
      if (!inDateRange(g)) return false;
      return '${g.exam} ${r?.student ?? ''}'.toLowerCase().contains(q);
    }).toList();
  }

  /// Filters only narrow the list; they never change what is selected or
  /// leave the exam being viewed.
  void refilter(VoidCallback change) => setState(change);

  Future<void> account() async {
    setState(() {
      connecting = true;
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
      if (mounted) setState(() => connecting = false);
    }
  }

  Future<void> transfer(List<String> paths) async {
    if (locked || paths.isEmpty) return;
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
    setState(() => message = null);
    final moving = upload;
    // Runs on the controller: leaving this tab does not stop it.
    await c.transferPhotos(
      paths,
      upload: moving,
      sizes: {for (final p in paths) p: size(p)},
    );
    if (mounted && !transferring) {
      setState(() => selected.removeWhere((id) => !movableIds.contains(id)));
    }
  }

  Set<String> get movableIds => movableGroups.map((g) => g.id).toSet();

  String jobSummary(ArchiveTransfer j) {
    final what = j.upload
        ? '${j.done}장 이동 · ${_mb(j.bytes)} 확보'
        : '${j.done}장 내려받음';
    if (j.running) {
      return '${j.upload ? '업로드' : '다운로드'} 중 ${j.done}/${j.total}장'
          '${j.stopping ? ' · 현재 사진까지 마치고 중지합니다' : ''}';
    }
    if (j.error != null) return '$what · ${j.total - j.done}장 남음 · ${j.error}';
    return '${j.stopping ? '중지됨 · ' : ''}$what';
  }

  /// Archived pages of [g] that the connected account cannot bring back.
  /// Without a connection nothing is flagged; the button explains instead.
  List<String> foreign(ArchiveGroup g) =>
      upload || c.archive.drive.accountId == null
      ? const []
      : pages(g).where((p) => !c.archive.downloadable(p)).toList();

  bool selectable(ArchiveGroup g) =>
      foreign(g).length < pages(g).length || pages(g).isEmpty;

  String owners(Iterable<String> paths) {
    final emails = paths.map(c.archive.ownerEmail).toSet();
    final known = emails.whereType<String>().toList()..sort();
    return [...known, if (emails.contains(null)) '이전 계정'].join(', ');
  }

  Widget check(List<ArchiveGroup> all) {
    final rows = all.where(selectable).toList();
    if (rows.isEmpty) return const Checkbox(value: false, onChanged: null);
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
    final other = foreign(g);
    return ListTile(
      enabled: selectable(g),
      leading: check([g]),
      selected: selected.contains(g.id),
      selectedTileColor: selectedFill,
      title: Text(r == null ? g.exam : '${r.student} · ${g.attempt}회차'),
      subtitle: Text(
        [
          if (r != null)
            '${r.score.round()}점 · ${r.checked ? '확인 완료' : '확인 전'} · ${formatDate(g.date ?? r.date)} 저장',
          if (r == null && g.date != null) '${formatDate(g.date!)} 저장',
          if (n > 0 && n < g.paths.length) '일부 보관됨',
          if (other.isNotEmpty)
            '${other.length == pages(g).length ? '' : '${other.length}장은 '}다른 계정에 보관됨 · ${owners(other)}',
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
    final chosen = rows
        .where((g) => selected.contains(g.id) && selectable(g))
        .toList();
    final paths = chosen
        .expand(pages)
        .where((p) => upload || c.archive.downloadable(p))
        .toSet()
        .toList();
    final connected = c.archive.drive.accountId != null;
    final elsewhere = c.archive.drive.accountId == null
        ? const <String>[]
        : c
              .archiveGroups(upload: false)
              .expand((g) => g.paths)
              .toSet()
              .where((p) => c.archive.stored(p) && !c.archive.downloadable(p))
              .toList();
    final hidden = selected
        .intersection(movableIds)
        .difference(chosen.map((g) => g.id).toSet())
        .length;
    final local = {
      ...sizes.keys,
      ...c.archiveGroups(upload: false).expand((g) => g.paths),
    }.where(onDevice).fold(0, (n, p) => n + size(p));
    final movable = c
        .archiveGroups(upload: true)
        .expand((g) => g.paths)
        .toSet()
        .where(onDevice)
        .fold(0, (n, p) => n + size(p));
    final detail = exam == null ? null : exams[exam] ?? const <ArchiveGroup>[];
    final otherExams = exam == null
        ? 0
        : chosen.where((g) => g.exam != exam || g.isKey).length;
    final current = job;
    DateTime? latest(List<ArchiveGroup> gs) => gs
        .map((g) => g.date)
        .whereType<DateTime>()
        .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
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
              if (elsewhere.isNotEmpty)
                Text(
                  '다른 계정에 보관된 사진 ${elsewhere.length}장 · ${owners(elsewhere)}\n'
                  '내려받으려면 그 계정으로 다시 연결하세요.',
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
              : (v) => setState(() {
                  // The two directions list different photos, so a
                  // selection made for one does not carry over.
                  upload = v.first;
                  days = upload ? 3 : 0;
                  date = null;
                  exam = null;
                  selected.clear();
                }),
        ),
        TextField(
          enabled: !locked,
          decoration: const InputDecoration(
            labelText: '학생·시험 이름 검색',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (v) => refilter(() => query = v.trim()),
        ),
        Wrap(
          spacing: 6,
          children: [
            ActionChip(
              label: Text(date == null ? '날짜' : '${formatDate(date!)} 하루'),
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
                        refilter(() => date = DateUtils.dateOnly(d));
                      }
                    },
            ),
            for (final v in [3, 7, 30, 90, 0])
              ChoiceChip(
                label: Text(v == 0 ? '전체' : '$v일 이전'),
                selected: date == null && days == v,
                onSelected: locked
                    ? null
                    : (_) => refilter(() {
                        date = null;
                        days = v;
                      }),
              ),
            if (upload)
              FilterChip(
                label: const Text('확인 전 포함'),
                selected: unchecked,
                onSelected: locked
                    ? null
                    : (v) => refilter(() => unchecked = v),
              ),
          ],
        ),
        if (current != null && current.running) ...[
          LinearProgressIndicator(value: current.done / current.total),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(jobSummary(current)),
              TextButton(
                onPressed: current.stopping ? null : c.stopArchiveTransfer,
                child: const Text('중지'),
              ),
            ],
          ),
        ] else ...[
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              FilledButton(
                onPressed: locked || paths.isEmpty || !connected
                    ? null
                    : () => transfer(paths),
                child: Text(
                  '${upload ? 'Drive로 이동' : '내려받기'} ${paths.length}장',
                ),
              ),
              Text(
                [
                  '선택 ${chosen.length}건 · ${_mb(paths.fold(0, (n, p) => n + size(p)))}',
                  if (otherExams > 0) '다른 시험·답안지 $otherExams건 포함',
                  if (hidden > 0) '검색·필터로 숨겨진 선택 $hidden건 제외',
                  if (!connected)
                    'Drive를 연결해야 ${upload ? '이동' : '내려받기'}할 수 있습니다',
                ].join(' · '),
              ),
              TextButton(
                onPressed: locked || selected.isEmpty
                    ? null
                    : () => setState(selected.clear),
                child: const Text('선택 해제'),
              ),
            ],
          ),
          if (current != null)
            Row(
              children: [
                Expanded(child: Text(jobSummary(current))),
                IconButton(
                  tooltip: '닫기',
                  icon: const Icon(Icons.close),
                  onPressed: c.dismissArchiveTransfer,
                ),
              ],
            ),
        ],
        if (message != null) Text(message!),
        if (detail != null) ...[
          TextButton(
            onPressed: () => setState(() => exam = null),
            child: const Text('← 시험 목록'),
          ),
          ListTile(
            leading: detail.isEmpty ? null : check(detail),
            title: Text(exam!),
            subtitle: Text(
              '이 시험 ${detail.where((g) => selected.contains(g.id)).length}/${detail.length}건 선택',
            ),
          ),
          if (detail.isEmpty) const Text('검색·필터 조건에 맞는 답안이 없습니다.'),
          ...detail.map(groupRow),
        ] else ...[
          ListTile(
            leading: rows.isEmpty ? null : check(rows),
            title: Text('시험 ${exams.length}개 · 답안지 ${keys.length}개'),
            subtitle: const Text('보이는 항목 모두 선택'),
          ),
          for (final entry in exams.entries)
            Card(
              child: ListTile(
                leading: check(entry.value),
                title: Text(entry.key),
                selected: entry.value.any((g) => selected.contains(g.id)),
                selectedTileColor: selectedFill,
                subtitle: Text(
                  [
                    '${entry.value.length}건',
                    if (latest(entry.value) case final d?)
                      '최근 ${formatDate(d)}',
                    summary(entry.value),
                    if (entry.value.expand(foreign).length case final f
                        when f > 0)
                      '다른 계정 $f장',
                  ].join(' · '),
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
