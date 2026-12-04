import 'crop_dialog.dart';
import 'photo_editor.dart';
import '../domain/limits.dart';

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/key_photo_picker.dart';
import '../domain/answer_key_draft.dart';
import '../data/document_scanner.dart';
import '../domain/models.dart';
import '../domain/editor_draft.dart';
import 'json_view.dart';
import 'widgets.dart';

class KeyScreen extends StatefulWidget {
  final AppController controller;
  final DocumentPhotoScanner? scanner;
  final VoidCallback onGrade;
  final ValueChanged<String>? onGradeExam;
  final KeyPhotoPicker? photoPicker;
  const KeyScreen({
    required this.controller,
    this.scanner,
    required this.onGrade,
    this.onGradeExam,
    this.photoPicker,
    super.key,
  });
  @override
  State<KeyScreen> createState() => _KeyScreenState();
}

class _KeyScreenState extends State<KeyScreen> with PhotoEditor<KeyScreen> {
  @override
  AppController get editorApp => widget.controller;
  @override
  DocumentPhotoScanner? get editorScanner => widget.scanner;
  @override
  KeyPhotoPicker? get editorPicker => widget.photoPicker;
  @override
  int get photoLimit => maxKeyPhotos;
  @override
  bool get keyEditor => true;
  final name = TextEditingController();

  /// What the photo editor is changing: null for a new answer key, a sheet
  /// id to replace that sheet's pages, or an answer key whose pages are
  /// saved as a new sheet of the same exam.
  ({String? sheetId, String? keyName})? editing;
  final editorKey = GlobalKey();
  @override
  void initState() {
    super.initState();
    final draft = widget.controller.drafts[DraftKind.key];
    if (draft != null) {
      name.text = draft.name;
      pages.addAll(draft.photos);
      for (final p in draft.photos) {
        cropFailed[p.original] = p.cropFailed;
        scanned[p.original] = p.scanned;
      }
      shown = pages.isEmpty ? 0 : draft.selected.clamp(0, pages.length - 1);
      if (draft.sheetId != null &&
          widget.controller.keySheets.any((s) => s.id == draft.sheetId)) {
        editing = (sheetId: draft.sheetId, keyName: null);
      } else if (draft.keyName != null) {
        editing = (sheetId: null, keyName: draft.keyName);
      }
    }
    name.addListener(() => change(() {}));
  }

  @override
  void change(VoidCallback action) {
    setState(action);
    stashDraft();
  }

  void stashDraft() => widget.controller.updateDraft(
    DraftKind.key,
    EditorDraft(
      name: name.text,
      selected: shown,
      sheetId: editing?.sheetId,
      keyName: editing?.keyName,
      photos: [
        for (final p in pages)
          DraftPhoto(
            original: p.original,
            prepared: p.prepared,
            uncropped: p.uncropped,
            scanned: scanned[p.original] == true,
            cropFailed: cropFailed[p.original] == true,
          ),
      ],
    ),
  );

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> deleteKey(AnswerKey k) async {
    final c = widget.controller;
    final linked = c.examsFor(k);
    final parts = <String>[
      if (linked.isNotEmpty) '연결된 문제(${linked.join(', ')})의 답안지 연결이 해제됩니다.',
      if (k.imagePaths.isNotEmpty) '사진 ${k.imagePaths.length}장도 함께 삭제합니다.',
    ];
    final yes = await confirm(
      context,
      title: '${k.name} 삭제',
      body: parts.isEmpty ? '이 답안지를 삭제합니다.' : parts.join('\n'),
      action: '삭제',
    );
    if (yes != true || !mounted) return;
    final ok = await c.run('삭제 중', () async {
      await c.deleteKey(k.id);
      return true;
    });
    if (ok == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('삭제됨')));
    }
  }

  void removePhoto(int index) => removePage(index);
  void movePhoto(int index, int direction) => movePage(index, direction);
  String? keyNameHelper() {
    final exam = name.text.trim();
    if (exam.isEmpty) return null;
    if (!widget.controller.examNames.contains(exam)) return '새 문제';
    final linked = widget.controller.keyForExam(exam);
    return linked == null ? null : '기존 답안지 교체';
  }

  /// Loads saved pages into the editor so they can be cropped, reordered,
  /// added to or removed like new ones.
  Future<void> edit(String exam, List<String> paths, {String? sheetId}) async {
    if ((pages.isNotEmpty || name.text.isNotEmpty) &&
        !await confirmReplaceDraft(context)) {
      return;
    }
    if (!mounted) return;
    final loaded = await widget.controller.run('사진 불러오는 중', () async {
      return [for (final p in paths) await File(p).readAsBytes()];
    });
    if (loaded == null || !mounted) return;
    change(() {
      editing = (sheetId: sheetId, keyName: sheetId == null ? exam : null);
      name.text = exam;
      pages
        ..clear()
        ..addAll(loaded.map((p) => DraftPhoto(original: p, prepared: p)));
      shown = 0;
    });
    final target = editorKey.currentContext;
    if (target != null && target.mounted) {
      await Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 250),
      );
    }
  }

  void cancelEdit() => change(() {
    editing = null;
    name.clear();
    pages.clear();
    shown = 0;
  });

  /// Saves the edited pages: over the sheet being edited, or as a new
  /// sheet when the pages came from a registered answer key.
  Future<void> saveEdit() async {
    final c = widget.controller, target = editing!;
    final sheet = c.keySheets.where((k) => k.id == target.sheetId).firstOrNull;
    if (sheet?.items != null) {
      final yes = await confirm(
        context,
        title: '사진을 바꿀까요?',
        body: '추출한 내용과 검수 중인 수정이 지워지고 다시 추출해야 합니다.',
        action: '바꾸기',
      );
      if (yes != true || !mounted) return;
    }
    final ok = await c.run('정답지 사진 저장 중', () async {
      if (target.sheetId != null) {
        await c.replaceSheetPhotos(
          target.sheetId!,
          pages.map((p) => p.prepared).toList(),
        );
      } else {
        await c.saveKeySheet(
          target.keyName!,
          pages.map((p) => p.prepared).toList(),
        );
      }
      return true;
    });
    if (ok == true && mounted) cancelEdit();
  }

  /// Saves the pages for later extraction; no API is called.
  Future<void> savePhotos() async {
    final saved = await widget.controller.run(
      '정답지 사진 저장 중',
      () => widget.controller.saveKeySheet(
        name.text,
        pages.map((p) => p.prepared).toList(),
      ),
    );
    if (saved == null || !mounted) return;
    change(() {
      name.clear();
      pages.clear();
      shown = 0;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${saved.exam} · 사진 ${saved.imagePaths.length}장 저장됨'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final ready = name.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeading('답안지'),
        if (name.text.isNotEmpty || pages.isNotEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text('작성 중인 작업은 자동으로 임시 저장됩니다.'),
          ),
        TwoColumns(
          Panel(
            key: editorKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  editing == null ? '새 답안지' : '사진 편집 · ${name.text}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (editing?.keyName != null)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('등록된 답안지는 그대로 두고, 편집한 사진을 새로 저장합니다.'),
                  ),
                const SizedBox(height: 16),
                ExamNameField(
                  controller: name,
                  names: c.examNames,
                  helper: editing == null ? keyNameHelper() : null,
                  enabled: editing == null,
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => pick(false),
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: const Text('사진 추가'),
                    ),
                    if (Platform.isAndroid || widget.scanner != null)
                      OutlinedButton.icon(
                        onPressed: pages.length < maxKeyPhotos
                            ? () => pick(true)
                            : null,
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: Text(pages.isEmpty ? '촬영' : '한 장 더 촬영'),
                      ),
                  ],
                ),
                if (pages.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    '사진 ${pages.length}장',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < pages.length; i++)
                        ChoiceChip(
                          avatar: cropFailed[pages[i].original] == true
                              ? const Icon(
                                  Icons.warning_amber_rounded,
                                  color: _amber,
                                  size: 18,
                                )
                              : null,
                          label: Text('${i + 1}페이지'),
                          selected: shown == i,
                          onSelected: (_) => change(() => shown = i),
                        ),
                    ],
                  ),
                  if (pages.any((p) => cropFailed[p.original] == true))
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xfffdf6ea),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '자동 자르기 실패',
                            style: TextStyle(
                              color: _amber,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const Text('페이지를 선택해 사진을 확인하고 직접 자르기를 사용하세요.'),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (var i = 0; i < pages.length; i++)
                                if (cropFailed[pages[i].original] == true)
                                  ActionChip(
                                    avatar: const Icon(
                                      Icons.warning_amber_rounded,
                                      size: 18,
                                      color: _amber,
                                    ),
                                    label: Text('${i + 1}페이지 확인'),
                                    onPressed: () => change(() => shown = i),
                                  ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 240,
                    child: InteractiveViewer(
                      key: ValueKey(pages[shown]),
                      maxScale: 5,
                      child: Image.memory(pages[shown].prepared),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      IconButton(
                        onPressed: shown > 0
                            ? () => movePhoto(shown, -1)
                            : null,
                        icon: const Icon(Icons.arrow_back),
                        tooltip: '이전 순서로 이동',
                      ),
                      IconButton(
                        onPressed: shown < pages.length - 1
                            ? () => movePhoto(shown, 1)
                            : null,
                        icon: const Icon(Icons.arrow_forward),
                        tooltip: '다음 순서로 이동',
                      ),
                      TextButton.icon(
                        onPressed: () => removePhoto(shown),
                        icon: const Icon(Icons.delete_outline),
                        label: Text('${shown + 1}페이지 삭제'),
                      ),
                    ],
                  ),
                  PaperCropBar(
                    cropped: pages[shown].uncropped != null,
                    onAuto: () => crop(shown, manual: false),
                    onManual: () => crop(shown, manual: true),
                    onUndo: () => undoCrop(shown),
                    onAutoAll:
                        pages.length > 1 &&
                            pages.any(
                              (p) =>
                                  p.uncropped == null &&
                                  scanned[p.original] != true,
                            )
                        ? cropAll
                        : null,
                    onUndoAll:
                        pages.length > 1 &&
                            pages.any((p) => p.uncropped != null)
                        ? undoAllCrops
                        : null,
                  ),
                ],
                const SizedBox(height: 16),
                if (editing != null)
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: pages.isNotEmpty ? saveEdit : null,
                          icon: const Icon(Icons.save_outlined),
                          label: const Text('변경 저장'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton(
                        onPressed: cancelEdit,
                        child: const Text('취소'),
                      ),
                    ],
                  )
                else
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: ready && pages.isNotEmpty ? savePhotos : null,
                      icon: const Icon(Icons.save_outlined),
                      label: Text(
                        pages.isEmpty ? '사진 저장' : '사진 ${pages.length}장 저장',
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
          Column(
            children: [
              KeySheetList(
                controller: c,
                editing: editing?.sheetId,
                onEdit: (k) => edit(k.exam, k.imagePaths, sheetId: k.id),
              ),
              if (c.keys.isEmpty) const Panel(child: Text('등록한 답안지 없음')),
              for (final k in c.keys)
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        k.name,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        [
                          '${k.items.length}문항',
                          if (c.examsFor(k).isNotEmpty)
                            '연결: ${c.examsFor(k).join(', ')}',
                        ].join(' · '),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          IconButton(
                            onPressed: () => showDialog<void>(
                              context: context,
                              builder: (_) => KeyReviewDialog.registered(
                                controller: c,
                                answerKey: k,
                              ),
                            ),
                            icon: const Icon(Icons.data_object),
                            tooltip: 'JSON 수정',
                          ),
                          if (k.imagePaths.isNotEmpty) ...[
                            IconButton(
                              onPressed: () => showDialog<void>(
                                context: context,
                                builder: (_) => OriginalViewer(k.imagePaths),
                              ),
                              icon: const Icon(Icons.photo_library_outlined),
                              tooltip: '사진 ${k.imagePaths.length}장 보기',
                            ),
                            IconButton(
                              onPressed: () => edit(k.name, k.imagePaths),
                              icon: const Icon(Icons.edit_outlined),
                              tooltip: '사진 편집',
                            ),
                          ],
                          OutlinedButton(
                            onPressed: () {
                              widget.onGradeExam?.call(k.name);
                              widget.onGrade();
                            },
                            child: const Text('채점'),
                          ),
                          IconButton(
                            onPressed: () => deleteKey(k),
                            icon: const Icon(Icons.delete_outline),
                            tooltip: '답안지 삭제',
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Saved answer-key pages waiting for extraction or review.
class KeySheetList extends StatelessWidget {
  final AppController controller;

  /// The sheet whose photos are open in the editor, if any.
  final String? editing;
  final void Function(KeySheet) onEdit;
  const KeySheetList({
    required this.controller,
    required this.onEdit,
    this.editing,
    super.key,
  });

  Future<bool> confirmSend(BuildContext context, int photos) async =>
      await confirm(
        context,
        title: '정답 추출',
        body: '사진 $photos장을 외부 API로 전송합니다.',
        action: '전송',
      ) ==
      true;

  Future<void> extract(BuildContext context, KeySheet sheet) async {
    if (!await confirmSend(context, sheet.imagePaths.length)) return;
    await controller.run('정답 추출 중', () => controller.extractSheet(sheet.id));
    if (!context.mounted || controller.error != null) return;
    final done = controller.keySheets
        .where((k) => k.id == sheet.id)
        .firstOrNull;
    if (done != null) await review(context, done);
  }

  Future<void> extractAll(BuildContext context) async {
    final waiting = controller.sheetsToExtract;
    final photos = waiting.fold<int>(0, (n, k) => n + k.imagePaths.length);
    if (!await confirmSend(context, photos)) return;
    final n = await controller.run('정답 추출 중', controller.extractAllSheets);
    if (n != null && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$n건 추출 완료')));
    }
  }

  Future<void> review(BuildContext context, KeySheet sheet) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => KeyReviewDialog(controller: controller, sheet: sheet),
  );

  @override
  Widget build(BuildContext context) {
    final c = controller, waiting = c.sheetsToExtract.length;
    if (c.keySheets.isEmpty) return const SizedBox.shrink();
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '저장된 사진 ${c.keySheets.length}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (waiting > 0)
                FilledButton.icon(
                  onPressed: c.config == null
                      ? null
                      : () => extractAll(context),
                  icon: const Icon(Icons.send),
                  label: Text('모두 추출 $waiting'),
                ),
            ],
          ),
          if (c.config == null)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('API 미연결'),
            ),
          const SizedBox(height: 8),
          for (final k in c.keySheets)
            ListTile(
              contentPadding: EdgeInsets.zero,
              selected: k.id == editing,
              onTap: () => onEdit(k),
              leading: Icon(
                k.items != null
                    ? Icons.rate_review_outlined
                    : k.error != null
                    ? Icons.error_outline
                    : Icons.schedule,
                color: k.items != null
                    ? _amber
                    : k.error != null
                    ? const Color(0xffad5547)
                    : ink,
              ),
              title: Text(k.exam),
              subtitle: Text(
                k.items != null
                    ? '검수 필요${k.pendingReview > 0 ? ' · 확인 필요 ${k.pendingReview}' : ''} · ${k.items!.length}문항'
                    : k.error ?? '추출 대기 · 사진 ${k.imagePaths.length}장',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: k.items == null && k.error != null
                      ? const Color(0xffad5547)
                      : null,
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (k.items != null)
                    FilledButton(
                      onPressed: () => review(context, k),
                      child: const Text('검수'),
                    )
                  else
                    FilledButton(
                      onPressed: c.config == null
                          ? null
                          : () => extract(context, k),
                      child: Text(k.error != null ? '다시 추출' : '정답 추출'),
                    ),
                  PopupMenuButton<String>(
                    tooltip: '더 보기',
                    onSelected: (v) => switch (v) {
                      'photos' => showDialog<void>(
                        context: context,
                        builder: (_) => OriginalViewer(k.imagePaths),
                      ),
                      'edit' => onEdit(k),
                      'again' => extract(context, k),
                      'delete' => c.run('삭제 중', () => c.deleteSheet(k.id)),
                      _ => null,
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'photos',
                        child: Text('사진 보기'),
                      ),
                      const PopupMenuItem(value: 'edit', child: Text('사진 편집')),
                      if (k.items != null && c.config != null)
                        const PopupMenuItem(
                          value: 'again',
                          child: Text('다시 추출'),
                        ),
                      const PopupMenuItem(value: 'delete', child: Text('삭제')),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Review of an extracted sheet: the photos beside the editable reference.
/// "나중에 계속" keeps the edits; "저장" registers the answer key.
class KeyReviewDialog extends StatefulWidget {
  final AppController controller;
  final KeySheet? sheet;
  final AnswerKey? answerKey;
  const KeyReviewDialog({
    required this.controller,
    required this.sheet,
    super.key,
  }) : answerKey = null;
  const KeyReviewDialog.registered({
    required this.controller,
    required AnswerKey this.answerKey,
    super.key,
  }) : sheet = null;
  @override
  State<KeyReviewDialog> createState() => _KeyReviewDialogState();
}

class _KeyReviewDialogState extends State<KeyReviewDialog> {
  late final reference = JsonEditingController(
    text: referenceJson(
      widget.answerKey?.items ?? widget.sheet?.items ?? const [],
    ),
  );
  bool confirmed = false;
  int page = 0;

  @override
  void dispose() {
    reference.dispose();
    super.dispose();
  }

  ({List<KeyItem> items, String? error}) get edited {
    try {
      return (items: parseReferenceJson(reference.text), error: null);
    } on FormatException catch (e) {
      return (items: const <KeyItem>[], error: e.message);
    }
  }

  Future<void> keep() async {
    final e = edited;
    if (e.error != null) return;
    final ok = await widget.controller.run('검수 내용 저장 중', () async {
      await widget.controller.updateSheetItems(widget.sheet!.id, e.items);
      return true;
    });
    if (ok == true && mounted) Navigator.pop(context);
  }

  Future<void> save() async {
    final ok = await widget.controller.run('정답지 저장 중', () async {
      if (widget.answerKey case final key?) {
        await widget.controller.updateKeyItems(key.id, edited.items);
      } else {
        await widget.controller.confirmSheet(widget.sheet!.id, edited.items);
      }
      return true;
    });
    if (ok == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final e = edited;
    final pending = e.error != null
        ? 1
        : e.items.where((i) => i.needsReview).length;
    final paths = widget.answerKey?.imagePaths ?? widget.sheet!.imagePaths;
    final photo = paths.isEmpty
        ? const SizedBox.shrink()
        : Column(
            children: [
              if (paths.length > 1)
                Wrap(
                  spacing: 8,
                  children: [
                    for (var i = 0; i < paths.length; i++)
                      ChoiceChip(
                        label: Text('${i + 1}페이지'),
                        selected: page == i,
                        onSelected: (_) => setState(() => page = i),
                      ),
                  ],
                ),
              Expanded(
                child: InteractiveViewer(
                  key: ValueKey(page),
                  maxScale: 6,
                  child: Image.file(
                    File(paths[page]),
                    errorBuilder: (_, _, _) =>
                        const Center(child: Text('사진을 열 수 없습니다.')),
                  ),
                ),
              ),
            ],
          );
    final editor = SingleChildScrollView(
      child: ReferenceEditor(
        controller: reference,
        result: e,
        onChanged: () => setState(() => confirmed = false),
      ),
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 1200,
        height: 860,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${widget.answerKey?.name ?? widget.sheet!.exam} ${widget.answerKey != null ? 'JSON 수정' : '검수'}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                    tooltip: '닫기',
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: LayoutBuilder(
                  builder: (_, box) => paths.isEmpty
                      ? editor
                      : box.maxWidth >= 800
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: photo),
                            const SizedBox(width: 16),
                            Expanded(child: editor),
                          ],
                        )
                      : Column(
                          children: [
                            SizedBox(
                              height: box.maxHeight * 0.35,
                              child: photo,
                            ),
                            const SizedBox(height: 12),
                            Expanded(child: editor),
                          ],
                        ),
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: confirmed,
                    onChanged: pending > 0
                        ? null
                        : (v) => setState(() => confirmed = v!),
                    title: const Text('정답 확인 완료'),
                    subtitle: pending > 0
                        ? Text(
                            e.error != null
                                ? 'JSON 오류를 수정하면 확인할 수 있습니다.'
                                : '확인 필요 $pending개 문항을 먼저 검토하세요.',
                          )
                        : null,
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(
                      spacing: 12,
                      children: [
                        OutlinedButton(
                          onPressed: widget.answerKey != null
                              ? () => Navigator.pop(context)
                              : e.error == null
                              ? keep
                              : null,
                          child: Text(
                            widget.answerKey != null ? '취소' : '나중에 계속',
                          ),
                        ),
                        FilledButton(
                          onPressed: confirmed && pending == 0 ? save : null,
                          child: const Text('저장'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const _amber = Color(0xff976422);

/// Review of an extracted reference: questions with a review note are listed
/// first with the reason, and the person fixes them in the JSON below.
class ReferenceEditor extends StatelessWidget {
  final JsonEditingController controller;
  final ({List<KeyItem> items, String? error}) result;
  final VoidCallback onChanged;
  const ReferenceEditor({
    required this.controller,
    required this.result,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final review = result.items.where((i) => i.needsReview).toList();
    final title = Theme.of(context).textTheme.titleMedium;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (review.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xfffdf6ea),
              border: Border.all(color: const Color(0xffe8cfa4)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded, color: _amber),
                    const SizedBox(width: 8),
                    Text('확인 필요 ${review.length}', style: title),
                  ],
                ),
                for (final item in review)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '${item.index}번  ',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          TextSpan(
                            text: item.review ?? '문항 내용을 입력하세요.',
                            style: const TextStyle(color: _amber),
                          ),
                          if (item.context.isNotEmpty)
                            TextSpan(
                              text: '\n${item.context}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.black54,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Row(
          children: [
            Expanded(child: Text('채점 기준 JSON', style: title)),
            TextButton.icon(
              onPressed: () {
                final pretty = prettyJson(controller.text);
                if (pretty != null && pretty != controller.text) {
                  controller.text = pretty;
                  onChanged();
                }
              },
              icon: const Icon(Icons.format_align_left, size: 18),
              label: const Text('정렬'),
            ),
            TextButton.icon(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => JsonViewDialog(controller.text),
              ),
              icon: const Icon(Icons.open_in_full, size: 18),
              label: const Text('크게 보기'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          minLines: 10,
          maxLines: null,
          style: jsonTextStyle,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            fillColor: const Color(0xfff7f8f5),
            errorText: result.error,
            errorMaxLines: 3,
            helperText: result.error == null && review.isNotEmpty
                ? '내용을 확인·수정한 뒤 해당 문항의 "review" 줄을 지우세요.'
                : null,
          ),
          onChanged: (_) => onChanged(),
        ),
      ],
    );
  }
}
