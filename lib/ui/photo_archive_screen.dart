import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../domain/archive_group.dart';
import 'widgets.dart';
import 'format_date.dart';

String _fileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Answers count in students and keys in sheets, so a total never mixes
/// the two with photo counts.
String _count(Iterable<_Item> items) {
  final answers = items.where((i) => !i.group.isKey).length;
  final keys = items.length - answers;
  return [
    if (answers > 0 || keys == 0) '$answers명',
    if (keys > 0) '답안지 $keys개',
  ].join(' · ');
}

/// A group this direction could move, with the pages that would move and
/// those only another Google account can bring back.
class _Item {
  _Item(this.group, this.pages, this.foreign);
  final ArchiveGroup group;
  final List<String> pages, foreign;
  String get id => group.id;
  bool get selectable => foreign.length < pages.length;
  bool get unchecked => group.result?.checked == false;
}

enum _Move { all, checkedOnly }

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
  final search = TextEditingController();
  bool searching = false;

  /// Only photos saved at least this many days before today; 0 is any day.
  int days = 3;

  /// A single picked day, which replaces [days] while set.
  DateTime? date;
  String query = '';
  String? exam, message;
  final selected = <String>{};
  final sizes = <String, int>{};
  ArchiveTransfer? get job => c.archiveTransfer;
  bool get transferring => job?.running ?? false;
  bool get locked => connecting || transferring;
  int size(String p) => sizes[p] ?? c.archive.remoteSize(p);
  int bytes(Iterable<String> ps) => ps.fold(0, (n, p) => n + size(p));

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
      final files = <File>[];
      for (final folder in ['answers', 'keys']) {
        final dir = Directory('${c.store.root.path}/$folder');
        if (!await dir.exists()) continue;
        await for (final file in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (file is File && c.archive.relative(file.path) != null) {
            files.add(file);
          }
        }
      }
      // One unreadable size must not hide the photo; it only counts as 0.
      await Future.wait(
        files.map((f) async {
          sizes[f.path] = await f.length().catchError((Object _) => 0);
        }),
      );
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

  /// Every group this direction could move, before search and filters.
  List<_Item> movable() {
    final connected = c.archive.drive.accountId != null;
    return [
      for (final g in c.archiveGroups(upload: upload))
        if (g.paths
                .where((p) => upload ? onDevice(p) : c.archive.stored(p))
                .toList()
            case final pages when pages.isNotEmpty)
          _Item(
            g,
            pages,
            upload || !connected
                ? const []
                : pages.where((p) => !c.archive.downloadable(p)).toList(),
          ),
    ];
  }

  bool inDateRange(ArchiveGroup g) {
    final picked = date;
    if (picked == null && days == 0) return true;
    final d = g.date;
    if (d == null) return false;
    final day = DateUtils.dateOnly(d);
    if (picked != null) return day == picked;
    final today = DateUtils.dateOnly(c.clock());
    return !day.isAfter(today.subtract(Duration(days: days)));
  }

  bool hiddenByCheck(_Item i) => upload && !unchecked && i.unchecked;

  bool matches(_Item i) {
    String bare(String s) => s.replaceAll(RegExp(r'\s'), '').toLowerCase();
    final q = bare(query);
    return q.isEmpty ||
        bare('${i.group.exam} ${i.group.result?.student ?? ''}').contains(q);
  }

  void clearConditions() => setState(() {
    date = null;
    days = 0;
    unchecked = true;
    query = '';
    search.clear();
  });

  Future<void> account() async {
    setState(() {
      connecting = true;
      message = null;
    });
    try {
      await c.archive.drive.connect();
    } catch (e) {
      c.diagnosticTrace?.reportError(DiagnosticStage.driveAccount, e);
      message = e is FormatException
          ? e.message
          : 'Google Drive 로그인 상태를 바꾸지 못했습니다.';
    } finally {
      if (mounted) setState(() => connecting = false);
    }
  }

  Future<void> logout() async {
    final n = selected.length;
    if (!await confirm(
      context,
      title: '로그아웃할까요?',
      body: [
        if (n > 0) '선택한 $n건이 해제됩니다.',
        'Drive에 보관한 사진은 그대로 남습니다.',
      ].join(' '),
      action: '로그아웃',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() {
      connecting = true;
      message = null;
    });
    try {
      await c.archive.drive.disconnect();
      selected.clear();
      exam = null;
    } catch (e) {
      c.diagnosticTrace?.reportError(DiagnosticStage.driveAccount, e);
      message = 'Google Drive 로그인 상태를 바꾸지 못했습니다.';
    } finally {
      if (mounted) setState(() => connecting = false);
    }
  }

  Future<_Move?> confirmUpload(List<_Item> items) {
    final paths = items.expand((i) => i.pages).toSet();
    final pending = items.where((i) => i.unchecked).length;
    return showDialog<_Move>(
      context: context,
      animationStyle: WorkspaceMotion.dialog(context),
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Drive로 사진 ${paths.length}장 이동'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '업로드한 원본은 기기에서 삭제됩니다. '
              '${_fileSize(bytes(paths))}를 확보하며, 다시 내려받을 수 있습니다.',
            ),
            if (pending > 0) ...[
              const SizedBox(height: 8),
              Text(
                '확인 전 답안 $pending명 포함',
                style: const TextStyle(
                  color: reviewColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('취소'),
          ),
          if (pending > 0 && pending < items.length) ...[
            TextButton(
              onPressed: () => Navigator.pop(context, _Move.all),
              child: const Text('모두 옮기기'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, _Move.checkedOnly),
              child: const Text('확인 전 빼고 옮기기'),
            ),
          ] else
            FilledButton(
              onPressed: () => Navigator.pop(context, _Move.all),
              child: const Text('옮기기'),
            ),
        ],
      ),
    );
  }

  Future<void> transfer(List<_Item> chosen) async {
    if (locked || chosen.isEmpty) return;
    var items = chosen;
    if (upload) {
      final move = await confirmUpload(items);
      if (move == null || !mounted) return;
      if (move == _Move.checkedOnly) {
        items = items.where((i) => !i.unchecked).toList();
      }
    }
    await run(
      {for (final i in items) ...i.pages.where((p) => !i.foreign.contains(p))}
          .toList(),
    );
  }

  /// Moves [paths] on the controller, so leaving this tab does not stop it.
  Future<void> run(List<String> paths, {bool? direction}) async {
    if (paths.isEmpty) return;
    setState(() => message = null);
    try {
      await c.transferPhotos(
        paths,
        upload: direction ?? upload,
        sizes: {for (final p in paths) p: size(p)},
      );
    } on FormatException catch (e) {
      if (mounted) setState(() => message = e.message);
    }
    if (mounted && !transferring) {
      final left = movable().map((i) => i.id).toSet();
      setState(() => selected.removeWhere((id) => !left.contains(id)));
    }
  }

  String jobSummary(ArchiveTransfer j) {
    if (j.running) {
      return '${j.upload ? '업로드' : '다운로드'} 중 ${j.done}/${j.total}장'
          '${j.stopping ? ' · 현재 사진까지 마치고 중지합니다' : ''}';
    }
    final left = j.total - j.done;
    if (j.error != null) return '$left장을 옮기지 못했습니다 · ${j.error}';
    final done = j.upload
        ? '${j.done}장 이동 · ${_fileSize(j.bytes)} 확보'
        : '${j.done}장 내려받음';
    return left > 0 ? '중지됨 · $done · $left장 남음' : done;
  }

  /// Signed out: shown instead of the archive, since nothing here can move
  /// without an account.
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
                      '채점한 사진을 Drive로 옮기면 기기 공간이 확보됩니다. '
                      '다시 내려받을 수 있습니다. 앱에서 올린 파일에만 접근합니다.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: mutedInk,
                      ),
                    ),
                    if (local.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        '옮길 사진 ${local.length}장 · '
                        '${_fileSize(bytes(local))}',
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
                        '이 기기는 Drive 로그인을 지원하지 않습니다.',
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

  Widget accountButton() {
    final email = c.archive.drive.accountEmail;
    return MenuAnchor(
      menuChildren: [
        if (email != null)
          MenuItemButton(
            leadingIcon: const Icon(Icons.cloud_outlined, size: 18),
            child: Text(email),
          ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.logout, size: 18),
          onPressed: locked ? null : logout,
          child: const Text('로그아웃'),
        ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: email ?? 'Google 계정',
        icon: const Icon(Icons.account_circle_outlined),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }

  Future<void> pickDate() async {
    final d = await showDatePicker(
      context: context,
      helpText: '저장한 날짜',
      cancelText: '취소',
      confirmText: '선택',
      initialDate: date ?? c.clock(),
      firstDate: DateTime(2000),
      lastDate: c.clock(),
    );
    if (d != null && mounted) setState(() => date = DateUtils.dateOnly(d));
  }

  Widget filters(List<_Item> hidden) {
    final period = date != null
        ? '${formatDate(date!)} 저장'
        : days == 0
        ? '전체 기간'
        : '$days일 지난 사진';
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        MenuAnchor(
          menuChildren: [
            for (final v in [3, 7, 30, 90, 0])
              MenuItemButton(
                leadingIcon: Icon(
                  date == null && days == v ? Icons.check : null,
                  size: 18,
                ),
                onPressed: () => setState(() {
                  date = null;
                  days = v;
                }),
                child: Text(v == 0 ? '전체 기간' : '$v일 지난 사진'),
              ),
            MenuItemButton(
              leadingIcon: Icon(
                date != null ? Icons.check : Icons.calendar_today,
                size: 18,
              ),
              onPressed: pickDate,
              child: const Text('날짜 선택'),
            ),
          ],
          builder: (context, menu, _) => ChoiceChip(
            avatar: const Icon(Icons.expand_more, size: 18),
            label: Text(period),
            selected: date != null || days != 0,
            showCheckmark: false,
            tooltip: '저장한 날짜로 거르기',
            onSelected: locked
                ? null
                : (_) => menu.isOpen ? menu.close() : menu.open(),
          ),
        ),
        if (upload)
          FilterChip(
            label: const Text('확인 완료만'),
            selected: !unchecked,
            onSelected: locked ? null : (v) => setState(() => unchecked = !v),
          ),
        if (hidden.isNotEmpty)
          TextButton(
            onPressed: locked ? null : clearConditions,
            child: Text('${_count(hidden)} 숨김'),
          ),
      ],
    );
  }

  Widget selectBox(List<_Item> items, {String? label}) {
    final rows = items.where((i) => i.selectable).toList();
    final n = rows.where((i) => selected.contains(i.id)).length;
    return Checkbox(
      tristate: true,
      value: n == 0
          ? false
          : n == rows.length
          ? true
          : null,
      semanticLabel: label,
      onChanged: locked || rows.isEmpty
          ? null
          : (_) => setState(() {
              final all = n == rows.length;
              for (final i in rows) {
                all ? selected.remove(i.id) : selected.add(i.id);
              }
            }),
    );
  }

  /// The first page, so the right sheet can be told apart at a glance;
  /// a page on Drive shows the small copy kept when it moved.
  Widget thumbnail(ArchiveGroup g) {
    final first = g.paths.firstOrNull;
    final thumb = first == null ? null : c.archive.thumbnail(first);
    final file = first == null
        ? null
        : !c.archive.stored(first)
        ? File(first)
        : thumb != null && thumb.existsSync()
        ? thumb
        : null;
    return Container(
      width: 36,
      height: 48,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: background,
        border: Border.all(color: neutralBorder),
        borderRadius: BorderRadius.circular(6),
      ),
      child: file == null
          ? const Icon(Icons.cloud_outlined, size: 18, color: mutedInk)
          : Image.file(
              file,
              fit: BoxFit.cover,
              cacheWidth: 120,
              errorBuilder: (_, error, _) => photoPreviewError(
                error,
                const Icon(
                  Icons.image_not_supported_outlined,
                  size: 18,
                  color: mutedInk,
                ),
                trace: c.diagnosticTrace,
              ),
            ),
    );
  }

  /// One answer or key; the whole row toggles it and the picture opens
  /// the pages.
  Widget itemRow(_Item i) {
    final g = i.group;
    final r = g.result;
    final on = selected.contains(i.id) && i.selectable;
    final theme = Theme.of(context);
    final email = i.foreign.map(c.archive.ownerEmail).whereType<String>();
    final note = i.foreign.isEmpty
        ? null
        : [
            if (i.foreign.length < i.pages.length) '${i.foreign.length}장',
            '다른 계정',
            ...email.toSet(),
          ].join(' · ');
    void toggle() =>
        setState(() => on ? selected.remove(i.id) : selected.add(i.id));
    return Material(
      color: on ? selectedFill : Colors.transparent,
      child: InkWell(
        onTap: locked || !i.selectable ? null : toggle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.only(left: 4, right: 8),
            child: Row(
              children: [
                Checkbox(
                  value: on,
                  semanticLabel: '${r?.student ?? g.exam} 선택',
                  onChanged: locked || !i.selectable ? null : (_) => toggle(),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        r == null
                            ? g.exam
                            : g.attempt > 1
                            ? '${r.student} · ${g.attempt}회차'
                            : r.student,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: i.selectable ? ink : mutedInk,
                        ),
                      ),
                      Text(
                        [
                          if (r != null && !r.checked) '확인 전',
                          if (r != null) '${r.score.round()}점',
                          if (r == null && g.date != null) formatDate(g.date!),
                          '${i.pages.length}장',
                        ].join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: r?.checked == false ? reviewColor : mutedInk,
                        ),
                      ),
                      if (note != null)
                        Text(
                          note,
                          style: const TextStyle(color: mutedInk, fontSize: 13),
                        ),
                    ],
                  ),
                ),
                if (i.foreign.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: Icon(Icons.lock_outline, size: 18, color: mutedInk),
                  ),
                const SizedBox(width: 4),
                Tooltip(
                  message: '사진 ${g.paths.length}장 보기',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => showDialog<void>(
                      context: context,
                      animationStyle: WorkspaceMotion.dialog(context),
                      builder: (_) => OriginalViewer(
                        g.paths,
                        controller: c,
                        exportName: r == null
                            ? g.exam
                            : '${g.exam} ${r.student}',
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: thumbnail(g),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget examRow(String name, List<_Item> items) {
    final n = items.where((i) => selected.contains(i.id) && i.selectable);
    final any = n.isNotEmpty;
    final photos = items.expand((i) => i.pages).toSet();
    final foreign = items.where((i) => i.foreign.isNotEmpty).length;
    return Material(
      color: any ? selectedFill : Colors.transparent,
      shape: const Border(bottom: BorderSide(color: neutralBorder)),
      child: InkWell(
        onTap: () => setState(() => exam = name),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.only(left: 4, right: 8),
            child: Row(
              children: [
                selectBox(items, label: '$name 전체 선택'),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        [
                          _count(items),
                          '${photos.length}장',
                          _fileSize(bytes(photos)),
                          if (foreign > 0) '다른 계정 $foreign명',
                        ].join(' · '),
                        style: const TextStyle(color: mutedInk, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (any)
                  Text(
                    '${n.length}명 선택',
                    style: const TextStyle(
                      color: green,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                const Icon(Icons.chevron_right, color: mutedInk),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Answer sheets share a surface separated by hairlines.
  List<Widget> rowsSliver(List<_Item> items) => [
    SliverList.builder(
      itemCount: items.length,
      itemBuilder: (_, k) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 1, color: neutralBorder),
          itemRow(items[k]),
        ],
      ),
    ),
    if (items.isNotEmpty)
      const SliverToBoxAdapter(child: Divider(height: 1, color: neutralBorder)),
  ];

  Widget bar(List<_Item> chosen, List<_Item> hiddenChoice) {
    final theme = Theme.of(context);
    final current = job;
    if (current != null && current.running) {
      return Column(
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
      );
    }
    final paths = {
      for (final i in chosen) ...i.pages.where((p) => !i.foreign.contains(p)),
    };
    final error = TextStyle(color: theme.colorScheme.error);
    final left = current?.remaining ?? const <String>[];
    return Column(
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
              if (left.isNotEmpty)
                TextButton(
                  onPressed: locked
                      ? null
                      : () => run(left, direction: current.upload),
                  child: Text(current.error == null ? '이어서 옮기기' : '다시 시도'),
                ),
              IconButton(
                tooltip: '닫기',
                icon: const Icon(Icons.close),
                onPressed: c.dismissArchiveTransfer,
              ),
            ],
          ),
        if (message != null) Text(message!, style: error),
        if (hiddenChoice.isNotEmpty)
          Row(
            children: [
              Expanded(
                child: Text(
                  '보이지 않는 선택 ${_count(hiddenChoice)} 제외',
                  style: const TextStyle(color: mutedInk, fontSize: 13),
                ),
              ),
              TextButton(
                onPressed: locked
                    ? null
                    : () => setState(
                        () => selected.removeAll(hiddenChoice.map((i) => i.id)),
                      ),
                child: const Text('선택 해제'),
              ),
            ],
          ),
        if (paths.isNotEmpty)
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_count(chosen)} · ${paths.length}장',
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      upload
                          ? '${_fileSize(bytes(paths))} 확보 예정'
                          : _fileSize(bytes(paths)),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: mutedInk,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: locked ? null : () => transfer(chosen),
                child: Text(upload ? 'Drive로 이동' : '내려받기'),
              ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (c.archive.drive.accountId == null && !transferring) {
      return signIn(context);
    }
    final theme = Theme.of(context);
    final all = movable();
    final rows = [
      for (final i in all)
        if (!hiddenByCheck(i) && inDateRange(i.group) && matches(i)) i,
    ];
    final shown = rows.map((i) => i.id).toSet();
    final hidden = all.where((i) => !shown.contains(i.id)).toList();
    final exams = <String, List<_Item>>{};
    for (final i in rows.where((i) => !i.group.isKey)) {
      (exams[i.group.exam] ??= []).add(i);
    }
    final keys = rows.where((i) => i.group.isKey).toList();
    final chosen = [
      for (final i in rows)
        if (selected.contains(i.id) && i.selectable) i,
    ];
    final hiddenChoice = [
      for (final i in hidden)
        if (selected.contains(i.id)) i,
    ];
    final detail = exam == null ? null : exams[exam] ?? const <_Item>[];
    const muted = TextStyle(color: mutedInk);

    final List<Widget> list;
    if (all.isEmpty) {
      list = [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Text(
              upload ? '옮길 사진 없음' : 'Drive에 보관한 사진 없음',
              textAlign: TextAlign.center,
              style: muted,
            ),
          ),
        ),
      ];
    } else if (detail != null) {
      list = [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.arrow_back),
                label: const Text('시험 목록'),
                onPressed: () => setState(() => exam = null),
              ),
              Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: selectBox(detail, label: '$exam 전체 선택'),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      exam!,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Text(
                    '${detail.where((i) => selected.contains(i.id) && i.selectable).length}/${detail.length}명',
                    style: muted,
                  ),
                  const SizedBox(width: 8),
                ],
              ),
              const SizedBox(height: 8),
              if (detail.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: Text('조건에 맞는 답안 없음', style: muted)),
                ),
            ],
          ),
        ),
        ...rowsSliver(detail),
      ];
    } else {
      final names = exams.keys.toList();
      list = [
        if (rows.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: selectBox(rows, label: '전체 선택'),
                  ),
                  const SizedBox(width: 4),
                  const Text('전체 선택', style: muted),
                ],
              ),
            ),
          ),
        if (rows.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text(
                '조건에 맞는 항목 없음',
                textAlign: TextAlign.center,
                style: muted,
              ),
            ),
          ),
        SliverList.builder(
          itemCount: names.length,
          itemBuilder: (_, k) => examRow(names[k], exams[names[k]]!),
        ),
        if (keys.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 0, 8),
              child: Text('답안지', style: theme.textTheme.titleSmall),
            ),
          ),
          ...rowsSliver(keys),
        ],
      ];
    }

    final pad = widget.padding;
    Widget constrained(Widget child) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: child,
      ),
    );
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(
          '사진 보관',
          action: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: searching ? '검색 닫기' : '학생·시험 검색',
                icon: Icon(searching ? Icons.search_off : Icons.search),
                onPressed: locked
                    ? null
                    : () => setState(() {
                        searching = !searching;
                        if (!searching) {
                          search.clear();
                          query = '';
                        }
                      }),
              ),
              accountButton(),
            ],
          ),
        ),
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
        if (searching) ...[
          const SizedBox(height: 12),
          TextField(
            autofocus: true,
            controller: search,
            enabled: !locked,
            decoration: InputDecoration(
              isDense: true,
              hintText: '학생·시험 이름 검색',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '검색 지우기',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() {
                        search.clear();
                        query = '';
                      }),
                    ),
            ),
            onChanged: (v) => setState(() => query = v.trim()),
          ),
        ],
        const SizedBox(height: 8),
        filters(hidden),
        const SizedBox(height: 12),
      ],
    );
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              // Rows and controls share one centered column on wide screens.
              final side = ((box.maxWidth - 840) / 2).clamp(
                pad.left,
                double.infinity,
              );
              return CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(side, pad.top, side, 0),
                    sliver: SliverToBoxAdapter(child: head),
                  ),
                  for (final sliver in list)
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: side),
                      sliver: sliver,
                    ),
                  SliverToBoxAdapter(child: SizedBox(height: pad.bottom)),
                ],
              );
            },
          ),
        ),
        if (chosen.isNotEmpty ||
            hiddenChoice.isNotEmpty ||
            job != null ||
            message != null)
          Material(
            shape: const Border(top: BorderSide(color: neutralBorder)),
            color: theme.colorScheme.surface,
            child: SafeArea(
              top: false,
              child: constrained(
                Padding(
                  padding: EdgeInsets.fromLTRB(pad.left, 8, pad.right, 8),
                  child: bar(chosen, hiddenChoice),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
