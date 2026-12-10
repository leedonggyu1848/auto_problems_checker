import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/photo_export.dart';
import '../app_controller.dart';
import '../data/diagnostic_log.dart';

const ink = Color(0xff20362d),
    mutedInk = Color(0xff6b7a70),
    green = Color(0xff294f3b),
    background = Color(0xfff5f6f2),
    selectedFill = Color(0xffe3ece4);

const correctColor = green,
    failureColor = Color(0xffc62828),
    reviewColor = Color(0xff976422),
    neutralBorder = Color(0xffe0e5de),
    correctFill = Color(0xfffbfcfa),
    wrongFill = Color(0xfffffaf7),
    unsureFill = Color(0xfffffbf2),
    reviewBannerFill = Color(0xfffdf6ea),
    reviewBannerBorder = Color(0xffe8cfa4);

class PageHeading extends StatelessWidget {
  final String title;
  final Widget? leading;
  final Widget? action;
  const PageHeading(this.title, {this.leading, this.action, super.key});
  @override
  Widget build(BuildContext context) {
    final heading = Text(
      title,
      style: Theme.of(context).textTheme.headlineSmall
          ?.copyWith(fontWeight: FontWeight.bold),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 24,
          runSpacing: 12,
          children: [
            if (leading != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  leading!,
                  const SizedBox(width: 4),
                  Flexible(child: heading),
                ],
              )
            else
              heading,
            ?action,
          ],
        ),
      ),
    );
  }
}

/// Exam name input that offers earlier exam names; a typed name that is not
/// in [names] becomes a new exam.
class ExamNameField extends StatelessWidget {
  final TextEditingController controller;
  final List<String> names;
  final String label;
  final String? helper;
  final bool enabled;
  const ExamNameField({
    required this.controller,
    required this.names,
    this.label = '문제 이름',
    this.helper,
    this.enabled = true,
    super.key,
  });
  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    enabled: enabled,
    decoration: InputDecoration(
      labelText: label,
      helperText: helper,
      suffixIcon: names.isEmpty || !enabled
          ? null
          : PopupMenuButton<String>(
              icon: const Icon(Icons.arrow_drop_down),
              tooltip: '문제 이름 선택',
              onSelected: (name) => controller.text = name,
              itemBuilder: (_) => [
                for (final name in names)
                  PopupMenuItem(value: name, child: Text(name)),
              ],
            ),
    ),
  );
}

String normalizeStudentName(String value) =>
    value.replaceAll(RegExp(r'\s+'), '').toLowerCase();

class StudentNameField extends StatefulWidget {
  final TextEditingController controller;
  final List<String> names;
  final String label;
  final bool enabled, clearable, pickable;
  final ValueChanged<String>? onChanged, onSubmitted;
  const StudentNameField({
    required this.controller,
    required this.names,
    this.label = '학생 이름',
    this.enabled = true,
    this.clearable = false,
    this.pickable = false,
    this.onChanged,
    this.onSubmitted,
    super.key,
  });
  @override
  State<StudentNameField> createState() => _StudentNameFieldState();
}

class _StudentNameFieldState extends State<StudentNameField> {
  final focus = FocusNode();
  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawAutocomplete<String>(
    textEditingController: widget.controller,
    focusNode: focus,
    optionsBuilder: (value) {
      final query = normalizeStudentName(value.text);
      if (query.isEmpty || !widget.enabled) {
        return const Iterable<String>.empty();
      }
      final matches = widget.names.where(
        (n) => normalizeStudentName(n).contains(query),
      );
      return [
        ...matches.where((n) => normalizeStudentName(n).startsWith(query)),
        ...matches.where((n) => !normalizeStudentName(n).startsWith(query)),
      ];
    },
    onSelected: (name) {
      setState(() {});
      widget.onChanged?.call(name);
    },
    fieldViewBuilder: (context, controller, focusNode, submit) => TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: widget.enabled,
      onTapOutside: (_) => focus.unfocus(),
      decoration: InputDecoration(
        labelText: widget.label,
        suffixIcon: widget.clearable && controller.text.isNotEmpty
            ? IconButton(
                tooltip: '검색 지우기',
                icon: const Icon(Icons.close),
                onPressed: () {
                  controller.clear();
                  setState(() {});
                  widget.onChanged?.call('');
                },
              )
            : widget.pickable && widget.enabled && widget.names.isNotEmpty
            ? PopupMenuButton<String>(
                icon: const Icon(Icons.arrow_drop_down),
                tooltip: '학생 선택',
                onSelected: (name) {
                  controller.text = name;
                  focus.unfocus();
                  setState(() {});
                  widget.onChanged?.call(name);
                },
                itemBuilder: (_) => [
                  for (final name in widget.names)
                    PopupMenuItem(value: name, child: Text(name)),
                ],
              )
            : null,
      ),
      onChanged: (value) {
        setState(() {});
        widget.onChanged?.call(value);
      },
      onSubmitted: widget.onSubmitted,
    ),
    optionsViewBuilder: (context, select, options) => Align(
      alignment: Alignment.topLeft,
      child: Material(
        elevation: 4,
        child: SizedBox(
          width: 280,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [
                for (final name in options)
                  ListTile(title: Text(name), onTap: () => select(name)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class Panel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const Panel({
    required this.child,
    this.padding = const EdgeInsets.all(24),
    super.key,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: SizedBox(
      width: double.infinity,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: neutralBorder),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(padding: padding, child: child),
      ),
    ),
  );
}

/// Small status shown on editor screens while unsaved work is kept as a
/// draft; the screen hides it when there is no input. Until the latest input
/// is written, it reads "저장 중" instead of "임시 저장됨".
class DraftSavedIndicator extends StatelessWidget {
  final bool saved;
  const DraftSavedIndicator({required this.saved, super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Tooltip(
      message: saved ? '작성 중인 내용이 자동으로 임시 저장되었습니다' : '작성 중인 내용을 임시 저장하고 있습니다',
      child: MergeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              saved ? Icons.cloud_done_outlined : Icons.cloud_upload_outlined,
              size: 16,
              color: const Color(0xff6b7a70),
              semanticLabel: saved ? '임시 저장 완료' : '임시 저장 중',
            ),
            const SizedBox(width: 4),
            Text(
              saved ? '임시 저장됨' : '저장 중',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: const Color(0xff6b7a70)),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Shown where an action needs the API but none is connected, with a button
/// that opens the API settings.
class ApiMissingNotice extends StatelessWidget {
  final VoidCallback? onSettings;
  const ApiMissingNotice({required this.onSettings, super.key});
  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Expanded(child: Text('API 미연결')),
      OutlinedButton(onPressed: onSettings, child: const Text('API 설정')),
    ],
  );
}

class TwoColumns extends StatelessWidget {
  final Widget left, right;
  const TwoColumns(this.left, this.right, {super.key});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, c) => c.maxWidth < 750
        ? Column(children: [left, right])
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: left),
              const SizedBox(width: 20),
              Expanded(child: right),
            ],
          ),
  );
}

Future<bool> restoreArchivedPhotos(
  BuildContext context,
  AppController controller,
  Iterable<String> paths, {
  bool prompt = true,
  bool inDialog = false,
  Future<bool> Function()? closeEditor,
}) async {
  final archive = controller.archive;
  final missing = paths.where(archive.stored).toSet();
  if (missing.isEmpty) return true;
  var stage = DiagnosticStage.driveAccount;
  try {
    await archive.drive.initialize();
    if (!context.mounted) return false;
    Future<bool> sendToArchive(String title, String body) async {
      if (await confirm(context, title: title, body: body, action: '사진 보관') &&
          context.mounted) {
        if (closeEditor != null && !await closeEditor()) return false;
        if (inDialog && context.mounted) Navigator.pop(context);
        controller.openPhotoArchive?.call();
      }
      return false;
    }

    if (archive.drive.accountId == null) {
      if (!archive.drive.available) {
        throw const FormatException(
          '이 기기에서는 Google Drive 로그인을 지원하지 않아 보관한 사진을 내려받을 수 없습니다.',
        );
      }
      if (!await confirm(
            context,
            title: 'Google Drive 로그인',
            body:
                '사진 ${missing.length}장이 Google Drive에 보관되어 있습니다. '
                '사진을 올린 Google 계정으로 로그인하면 내려받습니다.',
            action: 'Google Drive 로그인',
          ) ||
          !await archive.drive.connect() ||
          !context.mounted) {
        return false;
      }
      // Signing in was the consent to download; do not ask twice.
      prompt = false;
    }
    final foreign = missing.where((p) => !archive.downloadable(p)).toList();
    if (foreign.isNotEmpty) {
      controller.diagnosticTrace?.warn(
        DiagnosticStage.downloadPhoto,
        DiagnosticFailure.invalidSelection,
      );
      final emails = foreign
          .map(archive.ownerEmail)
          .whereType<String>()
          .toSet();
      return await sendToArchive(
        'Google 계정 확인',
        '사진 ${foreign.length}장은 ${emails.isEmpty ? '다른 Google 계정' : emails.join(', ')}에 '
            '보관되어 있습니다. 사진 보관에서 그 계정으로 다시 연결하세요.',
      );
    }
    if (prompt &&
        !await confirm(
          context,
          title: '보관한 사진 내려받기',
          body: '사진 ${missing.length}장을 내려받은 뒤 계속합니다.',
          action: '내려받기',
        )) {
      return false;
    }
    stage = DiagnosticStage.restoreArchivedPhotos;
    for (final path in missing) {
      await controller.transferPhoto(path, upload: false);
    }
    return true;
  } catch (e) {
    controller.diagnosticTrace?.reportError(stage, e);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e is FormatException ? e.message : '사진을 내려받지 못했습니다.'),
        ),
      );
    }
    return false;
  }
}

Widget photoPreviewError(
  Object error,
  Widget fallback, {
  DiagnosticTrace? trace,
}) {
  (trace ?? DiagnosticTrace.current)?.reportError(
    DiagnosticStage.previewPhoto,
    error,
    fallback: DiagnosticFailure.invalidImage,
  );
  return fallback;
}

class OriginalViewer extends StatefulWidget {
  final List<String> paths;
  final String exportName;
  final AppController? controller;
  const OriginalViewer(
    this.paths, {
    this.controller,
    this.exportName = '사진',
    super.key,
  });
  @override
  State<OriginalViewer> createState() => _OriginalViewerState();
}

enum _PhotoExport { savePage, saveAll, sharePage, shareAll }

class _OriginalViewerState extends State<OriginalViewer> {
  final _exportMenu = GlobalKey();
  var page = 0;
  var _exporting = false;
  String? _exportMessage;

  Future<void> _restore({bool save = false}) async {
    setState(() => _exporting = true);
    final restored = await restoreArchivedPhotos(
      context,
      widget.controller!,
      widget.paths,
      prompt: save,
      inDialog: true,
    );
    if (!mounted) return;
    setState(() => _exporting = false);
    if (restored && save) await _export(_PhotoExport.saveAll);
  }

  Future<void> _export(_PhotoExport action) async {
    if (_exporting) return;
    final box = _exportMenu.currentContext!.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero) & box.size;
    setState(() {
      _exporting = true;
      _exportMessage = null;
    });
    final message = await exportPhotos(
      paths: widget.paths,
      name: widget.exportName,
      page: switch (action) {
        _PhotoExport.savePage || _PhotoExport.sharePage => page,
        _PhotoExport.saveAll || _PhotoExport.shareAll => null,
      },
      share:
          action == _PhotoExport.sharePage || action == _PhotoExport.shareAll,
      shareOrigin: origin,
      diagnostics: widget.controller?.diagnosticTrace,
    );
    if (!mounted) return;
    setState(() {
      _exporting = false;
      _exportMessage = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.paths.length;
    final archived = widget.paths
        .where((p) => widget.controller?.archive.stored(p) ?? false)
        .toSet();
    return Dialog(
      child: SizedBox(
        width: 1000,
        height: 700,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(count > 1 ? '${page + 1} / $count' : '원본'),
                  ),
                  if (count > 1) ...[
                    IconButton(
                      onPressed: page == 0
                          ? null
                          : () => setState(() => page--),
                      icon: const Icon(Icons.chevron_left),
                      tooltip: '이전 페이지',
                    ),
                    IconButton(
                      onPressed: page == count - 1
                          ? null
                          : () => setState(() => page++),
                      icon: const Icon(Icons.chevron_right),
                      tooltip: '다음 페이지',
                    ),
                  ],
                  PopupMenuButton<_PhotoExport>(
                    key: _exportMenu,
                    enabled: count > 0 && !_exporting && archived.isEmpty,
                    tooltip: archived.isEmpty
                        ? '사진 내보내기'
                        : 'Drive에 보관된 사진을 내려받은 뒤 내보낼 수 있습니다',
                    icon: const Icon(Icons.ios_share),
                    onSelected: _export,
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: _PhotoExport.savePage,
                        child: Text(count > 1 ? '현재 페이지 저장' : '갤러리에 저장'),
                      ),
                      if (count > 1)
                        const PopupMenuItem(
                          value: _PhotoExport.saveAll,
                          child: Text('모든 페이지 저장'),
                        ),
                      PopupMenuItem(
                        value: _PhotoExport.sharePage,
                        child: Text(count > 1 ? '현재 페이지 공유' : '공유'),
                      ),
                      if (count > 1)
                        const PopupMenuItem(
                          value: _PhotoExport.shareAll,
                          child: Text('모든 페이지 공유'),
                        ),
                    ],
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                    tooltip: '닫기',
                  ),
                ],
              ),
            ),
            if (_exporting) const LinearProgressIndicator(),
            if (_exportMessage case final message?)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Text(message),
                ),
              ),
            Expanded(
              child: count == 0
                  ? const Center(child: Text('원본 사진을 열 수 없습니다.'))
                  : archived.contains(widget.paths[page])
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Drive에 보관됨'),
                          TextButton(
                            onPressed: _exporting ? null : () => _restore(),
                            child: Text('내려받기 ${archived.length}장'),
                          ),
                          TextButton(
                            onPressed: _exporting
                                ? null
                                : () => _restore(save: true),
                            child: const Text('내려받아 모두 저장'),
                          ),
                        ],
                      ),
                    )
                  : InteractiveViewer(
                      key: ValueKey(page),
                      minScale: .5,
                      maxScale: 6,
                      child: Image.file(
                        File(widget.paths[page]),
                        fit: BoxFit.contain,
                        errorBuilder: (_, error, _) => photoPreviewError(
                          error,
                          const Center(child: Text('원본 사진을 열 수 없습니다.')),
                          trace: widget.controller?.diagnosticTrace,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<bool> confirmReplaceDraft(
  BuildContext context, {
  required int photos,
  bool hasText = false,
}) async =>
    await confirm(
      context,
      title: '작성 중인 작업을 바꿀까요?',
      body: switch ((photos > 0, hasText)) {
        (true, true) => '작성 중인 사진 $photos장과 입력 내용이 사라집니다.',
        (true, false) => '작성 중인 사진 $photos장이 사라집니다.',
        (false, _) => '작성 중인 입력 내용이 사라집니다.',
      },
      action: '바꾸기',
      cancel: '계속 작성',
    ) ==
    true;

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  String cancel = '취소',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ==
    true;

/// One card of a [SummaryCards] row: a label, a large value and an optional
/// note under the value.
typedef SummaryStat = ({String label, String value, String? note});

/// The row of summary cards at the top of the result, trend and usage
/// screens: four across, or two per row on narrow screens. Cards in the same
/// row share the height of the tallest, so a card without a note is as tall
/// as one with a note.
class SummaryCards extends StatelessWidget {
  final List<SummaryStat> stats;
  final double valueSize;

  /// Extra explanations by card label, shown as a small info icon beside
  /// the label whose tooltip (and screen reader label) is the explanation.
  /// Unlike a note, the icon never makes the card taller.
  final Map<String, String> labelTips;
  const SummaryCards(
    this.stats, {
    this.valueSize = 26,
    this.labelTips = const {},
    super.key,
  });

  static const _muted = Color(0xff6b7570);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final perRow = box.maxWidth < 650 ? 2 : 4;
      return Column(
        children: [
          for (var start = 0; start < stats.length; start += perRow) ...[
            if (start > 0) const SizedBox(height: 12),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = start; i < start + perRow; i++) ...[
                    if (i > start) const SizedBox(width: 12),
                    Expanded(
                      child: i < stats.length
                          ? _card(stats[i])
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );

  Widget _card(SummaryStat s) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(s.label, style: const TextStyle(fontSize: 12)),
            ),
            if (labelTips[s.label] case final tip?) ...[
              const SizedBox(width: 4),
              Tooltip(
                message: tip,
                excludeFromSemantics: true,
                child: Icon(
                  Icons.info_outline,
                  size: 14,
                  color: _muted,
                  semanticLabel: tip,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Text(s.value, style: TextStyle(fontSize: valueSize)),
        if (s.note case final note?)
          Text(
            note,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: _muted),
          ),
      ],
    ),
  );
}
