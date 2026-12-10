import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../domain/archive_group.dart';
import 'widgets.dart';
import 'format_date.dart';

String _mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

class PhotoArchiveScreen extends StatefulWidget {
  final AppController controller;

  /// Space around the content; the screen scrolls its own list so the
  /// action bar can stay pinned at the bottom.
  final EdgeInsets padding;
  const PhotoArchiveScreen({
    super.key,
    required this.controller,
    this.padding = const EdgeInsets.all(16),
  });
  @override
  State<PhotoArchiveScreen> createState() => _PhotoArchiveScreenState();
}

class _PhotoArchiveScreenState extends State<PhotoArchiveScreen> {
  AppController get c => widget.controller;
  bool upload = true, unchecked = false, connecting = false;

  /// Until Google says whether an earlier sign-in can be reused.
  bool checking = true;
  bool filtersOpen = false;
  final search = TextEditingController();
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
  void dispose() {
    search.dispose();
    super.dispose();
  }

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
    var stage = DiagnosticStage.loadArchive;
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
      stage = DiagnosticStage.driveAccount;
      await c.archive.drive.initialize();
    } catch (e) {
      c.diagnosticTrace?.reportError(stage, e);
      message = '사진 보관 목록 또는 계정 정보를 불러오지 못했습니다.';
    }
    if (mounted) setState(() => checking = false);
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
      if (drive.accountId == null) {
        await drive.connect();
      } else {
        await drive.disconnect();
        selected.clear();
        exam = null;
      }
    } catch (e) {
      c.diagnosticTrace?.reportError(DiagnosticStage.driveAccount, e);
      message = e is FormatException
          ? e.message
          : 'Google Drive 로그인 상태를 바꾸지 못했습니다.';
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
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          check([g]),
          thumbnail(g),
        ],
      ),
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
      trailing: other.isEmpty
          ? null
          : const Tooltip(
              message: '다른 Google 계정에 보관됨',
              child: Icon(Icons.lock_outline),
            ),
    );
  }

  /// The first page, so the right sheet can be told apart at a glance;
  /// a cloud stands in for a page that is only on Drive.
  Widget thumbnail(ArchiveGroup g) {
    final local = g.paths.where((p) => !c.archive.stored(p)).firstOrNull;
    const size = Size(40, 52);
    return Container(
      width: size.width,
      height: size.height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: local == null
          ? const Icon(Icons.cloud_outlined, size: 20)
          : Image.file(
              File(local),
              fit: BoxFit.cover,
              cacheWidth: 120,
              errorBuilder: (_, error, _) => photoPreviewError(
                error,
                const Icon(Icons.image_not_supported_outlined, size: 20),
                trace: c.diagnosticTrace,
              ),
            ),
    );
  }

  String get conditions => [
    date != null
        ? '${formatDate(date!)} 하루'
        : days == 0
        ? '전체 기간'
        : '$days일 이전',
    if (upload) unchecked ? '확인 전 포함' : '확인 완료만',
  ].join(' · ');

  void clearConditions() => refilter(() {
    date = null;
    days = 0;
    unchecked = true;
    query = '';
    search.clear();
  });

  String summary(List<ArchiveGroup> rows) {
    final paths = rows.expand(pages).toSet();
    return '${paths.length}장 · ${_mb(paths.fold(0, (n, p) => n + size(p)))}';
  }

  /// Shown instead of the archive until the user signs in to Google Drive
  /// themselves; nothing here can move without an account.
  Widget signIn(BuildContext context) {
    final theme = Theme.of(context);
    final drive = c.archive.drive;
    final local = c
        .archiveGroups(upload: true)
        .expand((g) => g.paths)
        .toSet()
        .where(onDevice);
    final checking = this.checking && drive.available;
    final waiting = checking || connecting;
    return SingleChildScrollView(
      padding: widget.padding,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PageHeading('사진 보관'),
              Panel(
                child: Column(
                  children: [
                    const Icon(Icons.cloud_outlined, size: 48),
                    const SizedBox(height: 12),
                    Text(
                      'Google Drive에 로그인하세요',
                      style: theme.textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '채점을 마친 사진을 내 Google Drive로 옮겨 기기 공간을 비우고, '
                      '필요할 때 다시 내려받을 수 있습니다. '
                      '앱은 이 앱이 올린 파일에만 접근합니다.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: mutedInk,
                      ),
                    ),
                    if (local.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        '지금 옮길 수 있는 사진 ${local.length}장 · '
                        '${_mb(local.fold(0, (n, p) => n + size(p)))}',
                        textAlign: TextAlign.center,
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: waiting || !drive.available ? null : account,
                      icon: connecting
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.login),
                      label: Text(checking ? '확인 중' : 'Google Drive 로그인'),
                    ),
                    if (!drive.available) ...[
                      const SizedBox(height: 8),
                      Text(
                        '이 기기에서는 Google Drive 로그인을 아직 지원하지 않습니다.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ],
                    if (message != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        message!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (c.archive.drive.accountId == null && !transferring) {
      return signIn(context);
    }
    final theme = Theme.of(context);
    final rows = groups;
    final exams = <String, List<ArchiveGroup>>{};
    for (final g in rows.where((g) => !g.isKey)) {
      (exams[g.exam] ??= []).add(g);
    }
    final keys = rows.where((g) => g.isKey).toList();
    final chosen = rows
        .where((g) => selected.contains(g.id) && selectable(g))
        .toList();
    bool usable(String p) => upload || c.archive.downloadable(p);
    int bytes(Iterable<String> ps) => ps.fold(0, (n, p) => n + size(p));
    final paths = chosen.expand(pages).where(usable).toSet().toList();
    final connected = c.archive.drive.accountId != null;
    final elsewhere = !connected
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
    final local = bytes(
      {
        ...sizes.keys,
        ...c.archiveGroups(upload: false).expand((g) => g.paths),
      }.where(onDevice),
    );
    final listed = rows.expand(pages).where(usable).toSet();

    // Why movable items are not listed, so an empty list explains itself.
    final all = movableGroups;
    final q = query.toLowerCase();
    final byDate = all.where((g) => !inDateRange(g)).length;
    final byUnchecked = upload && !unchecked
        ? all.where((g) => g.result != null && !g.result!.checked).length
        : 0;
    final bySearch = all
        .where(
          (g) =>
              !'${g.exam} ${g.result?.student ?? ''}'.toLowerCase().contains(q),
        )
        .length;
    final excluded = all.length - rows.length;
    final reasons = [
      if (byDate > 0) '기간 $byDate건',
      if (byUnchecked > 0) '확인 전 $byUnchecked건',
      if (bySearch > 0) '검색 $bySearch건',
    ].join(' · ');

    final detail = exam == null ? null : exams[exam] ?? const <ArchiveGroup>[];
    final otherExams = exam == null
        ? 0
        : chosen.where((g) => g.exam != exam || g.isKey).length;
    final current = job;
    DateTime? latest(List<ArchiveGroup> gs) => gs
        .map((g) => g.date)
        .whereType<DateTime>()
        .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    final muted = theme.textTheme.bodySmall?.copyWith(color: mutedInk);
    final error = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.error,
    );
    final verb = upload ? 'Drive로 이동' : '내려받기';

    final account = Panel(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            leading: const Icon(Icons.cloud_outlined),
            title: Text(
              c.archive.drive.account?.email ??
                  (connected ? 'Google Drive' : 'Google Drive 연결 안 됨'),
            ),
            subtitle: Text(
              upload
                  ? '지금 조건 ${listed.length}장 · ${_mb(bytes(listed))} 이동 가능 · 기기 ${_mb(local)}'
                  : '지금 조건 ${listed.length}장 · ${_mb(bytes(listed))} 내려받기 가능 · Drive ${c.archive.count}장',
            ),
            trailing: TextButton(
              onPressed: locked ? null : this.account,
              child: Text(connected ? '로그아웃' : 'Google Drive 로그인'),
            ),
          ),
          if (elsewhere.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Text(
                '다른 계정에 보관된 사진 ${elsewhere.length}장 · ${owners(elsewhere)}\n'
                '내려받으려면 그 계정으로 다시 연결하세요.',
                style: muted,
              ),
            ),
        ],
      ),
    );

    final filters = [
      WorkspaceSegments<bool>(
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
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: search,
              enabled: !locked,
              decoration: const InputDecoration(
                isDense: true,
                hintText: '학생·시험 이름 검색',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => refilter(() => query = v.trim()),
            ),
          ),
          const SizedBox(width: 4),
          TextButton.icon(
            onPressed: () => setState(() => filtersOpen = !filtersOpen),
            icon: Icon(filtersOpen ? Icons.expand_less : Icons.tune),
            label: Text(conditions),
          ),
        ],
      ),
      if (filtersOpen)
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
    ];

    final List<Widget> list;
    if (all.isEmpty) {
      list = [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Text(
            upload
                ? '기기에서 Drive로 옮길 수 있는 사진이 없습니다.\n채점을 마친 답안과 등록된 답안지만 옮길 수 있습니다.'
                : 'Drive에 보관된 사진이 없습니다.',
            textAlign: TextAlign.center,
            style: muted,
          ),
        ),
      ];
    } else if (detail != null) {
      list = [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => exam = null),
            child: const Text('← 시험 목록'),
          ),
        ),
        ListTile(
          leading: detail.isEmpty ? null : check(detail),
          title: Text(exam!),
          subtitle: Text(
            '이 시험 ${detail.where((g) => selected.contains(g.id)).length}/${detail.length}건 선택',
          ),
        ),
        if (detail.isEmpty) Text('검색·필터 조건에 맞는 답안이 없습니다.', style: muted),
        ...detail.map(groupRow),
      ];
    } else {
      list = [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: rows.isEmpty ? null : check(rows),
          title: Text('시험 ${exams.length}개 · 답안지 ${keys.length}개'),
          subtitle: excluded > 0 ? Text('조건에서 제외 $excluded건 ($reasons)') : null,
          trailing: excluded > 0
              ? TextButton(
                  onPressed: locked ? null : clearConditions,
                  child: const Text('모두 보기'),
                )
              : null,
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              '지금 조건에 맞는 항목이 없습니다.',
              textAlign: TextAlign.center,
              style: muted,
            ),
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
                  if (latest(entry.value) case final d?) '최근 ${formatDate(d)}',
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
        if (keys.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              '답안지 ${keys.length}개',
              style: theme.textTheme.titleSmall,
            ),
          ),
          ...keys.map(groupRow),
        ],
      ];
    }

    final bar = current != null && current.running
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: current.done / current.total),
              Row(
                children: [
                  Expanded(child: Text(jobSummary(current))),
                  TextButton(
                    onPressed: current.stopping ? null : c.stopArchiveTransfer,
                    child: const Text('중지'),
                  ),
                ],
              ),
            ],
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (current != null)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        jobSummary(current),
                        style: current.error == null ? null : error,
                      ),
                    ),
                    IconButton(
                      tooltip: '닫기',
                      icon: const Icon(Icons.close),
                      onPressed: c.dismissArchiveTransfer,
                    ),
                  ],
                ),
              if (message != null) Text(message!, style: error),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('선택 ${chosen.length}건 · ${_mb(bytes(paths))}'),
                        for (final note in [
                          if (otherExams > 0) '다른 시험·답안지 $otherExams건 포함',
                          if (hidden > 0) '숨겨진 선택 $hidden건 제외',
                          if (!connected) 'Drive를 연결해야 $verb할 수 있습니다',
                        ])
                          Text(note, style: muted),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '선택 해제',
                    onPressed: locked || selected.isEmpty
                        ? null
                        : () => setState(selected.clear),
                    icon: const Icon(Icons.deselect),
                  ),
                  FilledButton(
                    onPressed: locked || paths.isEmpty || !connected
                        ? null
                        : () => transfer(paths),
                    child: Text('$verb ${paths.length}장'),
                  ),
                ],
              ),
            ],
          );

    Widget constrained(Widget child, EdgeInsets padding) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1200),
        child: Padding(padding: padding, child: child),
      ),
    );
    final pad = widget.padding;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: constrained(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const PageHeading('사진 보관'),
                  account,
                  const SizedBox(height: 8),
                  ...filters,
                  const SizedBox(height: 4),
                  ...list,
                ],
              ),
              pad,
            ),
          ),
        ),
        Material(
          elevation: 3,
          color: theme.colorScheme.surface,
          child: SafeArea(
            top: false,
            child: constrained(
              bar,
              EdgeInsets.fromLTRB(pad.left, 8, pad.right, 8),
            ),
          ),
        ),
      ],
    );
  }
}
