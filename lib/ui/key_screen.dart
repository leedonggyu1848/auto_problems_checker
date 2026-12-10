export 'key_review_dialog.dart';
import 'key_sheet_list.dart';
import 'key_review_dialog.dart';
import 'photo_editor.dart';
import '../domain/limits.dart';

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../data/key_photo_picker.dart';
import '../data/document_scanner.dart';
import '../domain/models.dart';
import '../domain/editor_draft.dart';
import 'widgets.dart';

class KeyScreen extends StatefulWidget {
  final AppController controller;
  final DocumentPhotoScanner? scanner;
  final VoidCallback onGrade;
  final ValueChanged<String>? onGradeExam;
  final KeyPhotoPicker? photoPicker;

  /// Opens the API settings while no API is connected.
  final VoidCallback? onSettings;
  const KeyScreen({
    required this.controller,
    this.scanner,
    required this.onGrade,
    this.onGradeExam,
    this.photoPicker,
    this.onSettings,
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

  /// Answer-key text typed or pasted instead of photos.
  final text = TextEditingController();

  /// Whether the editor takes text instead of photos.
  bool typing = false;

  /// What the editor is changing: null for a new answer key, a sheet id to
  /// replace that sheet's pages or text, or an answer key whose pages are
  /// saved as a new sheet of the same exam.
  ({String? sheetId, String? keyName})? editing;
  final editorKey = GlobalKey();
  @override
  void initState() {
    super.initState();
    final draft = widget.controller.drafts[DraftKind.key];
    if (draft != null) {
      name.text = draft.name;
      text.text = draft.text;
      typing = draft.typing;
      restoreDraftPhotos(draft);
      if (draft.sheetId != null &&
          widget.controller.keySheets.any((s) => s.id == draft.sheetId)) {
        editing = (sheetId: draft.sheetId, keyName: null);
      } else if (draft.keyName != null) {
        editing = (sheetId: null, keyName: draft.keyName);
      }
    }
    name.addListener(() => change(() {}));
    text.addListener(() => change(() {}));
  }

  @override
  void change(VoidCallback action) {
    setState(action);
    stashDraft();
  }

  void stashDraft() {
    final snapshot = snapshotDraftPhotos();
    widget.controller.updateDraft(
      DraftKind.key,
      EditorDraft(
        name: name.text,
        text: text.text,
        typing: typing,
        selected: snapshot.selected,
        sheetId: editing?.sheetId,
        keyName: editing?.keyName,
        photos: snapshot.photos,
      ),
    );
  }

  @override
  void dispose() {
    name.dispose();
    text.dispose();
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
      destructive: true,
    );
    if (yes != true || !mounted) return;
    final ok = await c.run('삭제 중', () async {
      await c.deleteKey(k.id);
      return true;
    }, stage: DiagnosticStage.deleteRecords);
    if (ok == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('삭제됨')));
    }
  }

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
    if (!await _confirmReplace()) return;
    if (!mounted ||
        !await restoreArchivedPhotos(context, widget.controller, paths) ||
        !mounted) {
      return;
    }
    final loaded = await widget.controller.run('사진 불러오는 중', () async {
      return [for (final p in paths) await File(p).readAsBytes()];
    }, stage: DiagnosticStage.readPhotos);
    if (loaded == null || !mounted) return;
    change(() {
      editing = (sheetId: sheetId, keyName: sheetId == null ? exam : null);
      name.text = exam;
      typing = false;
      text.clear();
      pages
        ..clear()
        ..addAll(loaded.map((p) => DraftPhoto(original: p, prepared: p)));
      shown = 0;
    });
    await _showEditor();
  }

  /// Loads a saved text sheet into the editor so its text can be changed.
  Future<void> editText(KeySheet sheet) async {
    if (!await _confirmReplace()) return;
    change(() {
      editing = (sheetId: sheet.id, keyName: null);
      name.text = sheet.exam;
      typing = true;
      text.text = sheet.text!;
      pages.clear();
      shown = 0;
    });
    await _showEditor();
  }

  /// Asks before discarding unsaved input; true when it may be replaced.
  Future<bool> _confirmReplace() async {
    final hasText = name.text.isNotEmpty || text.text.isNotEmpty;
    if ((pages.isNotEmpty || hasText) &&
        !await confirmReplaceDraft(
          context,
          photos: pages.length,
          hasText: hasText,
        )) {
      return false;
    }
    return mounted;
  }

  Future<void> _showEditor() async {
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
    text.clear();
    typing = false;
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
        title: typing ? '글자를 바꿀까요?' : '사진을 바꿀까요?',
        body: '추출한 내용과 검수 중인 수정이 지워지고 다시 추출해야 합니다.',
        action: '바꾸기',
      );
      if (yes != true || !mounted) return;
    }
    final ok = await c.run(typing ? '정답지 글자 저장 중' : '정답지 사진 저장 중', () async {
      if (typing) {
        await c.replaceSheetText(target.sheetId!, text.text);
      } else if (target.sheetId != null) {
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
    }, stage: DiagnosticStage.saveKey);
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
      stage: DiagnosticStage.saveKey,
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

  /// Saves the text for later extraction; no API is called.
  Future<void> saveText() async {
    final saved = await widget.controller.run(
      '정답지 글자 저장 중',
      () => widget.controller.saveKeyText(name.text, text.text),
      stage: DiagnosticStage.saveKey,
    );
    if (saved == null || !mounted) return;
    change(() {
      name.clear();
      text.clear();
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('${saved.exam} · 글자 저장됨')));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final ready = name.text.trim().isNotEmpty;
    final hasText = text.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeading('답안지'),
        if ((name.text.isNotEmpty ||
                pages.isNotEmpty ||
                text.text.isNotEmpty) &&
            c.draftError == null)
          DraftSavedIndicator(saved: c.draftSaved(DraftKind.key)),
        TwoColumns(
          Panel(
            key: editorKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  editing == null
                      ? '새 답안지'
                      : '${typing ? '글자' : '사진'} 편집 · ${name.text}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 16),
                ExamNameField(
                  controller: name,
                  names: c.examNames,
                  helper: editing == null ? keyNameHelper() : null,
                  enabled: editing == null,
                ),
                const SizedBox(height: 18),
                if (editing == null) ...[
                  _sourceToggle(),
                  const SizedBox(height: 16),
                ],
                if (typing) _textInput() else _photoSources(),
                if (!typing && pages.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    '사진 ${pages.length}장',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 12),
                  pageEditor(),
                ],
                const SizedBox(height: 16),
                if (editing == null &&
                    (typing ? hasText : pages.isNotEmpty)) ...[
                  Text(
                    '기기에 저장한 뒤 정답을 추출할 수 있어요.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                ],
                if (editing != null)
                  _editActions()
                else if (typing)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: ready && hasText ? saveText : null,
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('글자 저장'),
                    ),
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
          _registeredKeys(c, context),
        ),
      ],
    );
  }

  Widget _sourceToggle() => WorkspaceSegments<bool>(
    segments: const [
      ButtonSegment(
        value: false,
        icon: Icon(Icons.photo_library_outlined),
        label: Text('사진'),
      ),
      ButtonSegment(value: true, icon: Icon(Icons.notes), label: Text('글자')),
    ],
    selected: {typing},
    onSelectionChanged: (v) => change(() => typing = v.single),
  );

  Widget _textInput() => TextField(
    controller: text,
    minLines: 8,
    maxLines: 20,
    maxLength: maxKeyTextChars,
    keyboardType: TextInputType.multiline,
    decoration: const InputDecoration(
      labelText: '정답지 글자',
      hintText: '문제와 정답을 붙여넣으세요.\n예) 1. I ___ to school. (went)',
      alignLabelWithHint: true,
      border: OutlineInputBorder(),
    ),
  );

  Widget _photoSources() => Wrap(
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
          onPressed: pages.length < maxKeyPhotos ? () => pick(true) : null,
          icon: const Icon(Icons.camera_alt_outlined),
          label: Text(pages.isEmpty ? '촬영' : '한 장 더 촬영'),
        ),
    ],
  );
  Widget _editActions() {
    final savesAsNew = editing?.keyName != null;
    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            onPressed: (typing ? text.text.trim().isNotEmpty : pages.isNotEmpty)
                ? saveEdit
                : null,
            icon: Icon(
              savesAsNew ? Icons.save_as_outlined : Icons.save_outlined,
            ),
            label: Text(savesAsNew ? '새 사진으로 저장' : '변경 저장'),
          ),
        ),
        const SizedBox(width: 12),
        OutlinedButton(onPressed: cancelEdit, child: const Text('취소')),
      ],
    );
  }

  Widget _registeredKeys(AppController c, BuildContext context) => Column(
    children: [
      KeySheetList(
        controller: c,
        editing: editing?.sheetId,
        onSettings: widget.onSettings,
        onEdit: (k) => k.text != null
            ? editText(k)
            : edit(k.exam, k.imagePaths, sheetId: k.id),
      ),
      if (c.keys.isEmpty) const Panel(child: Text('등록한 답안지 없음')),
      for (final k in c.keys)
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      k.name,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: '더 보기',
                    onSelected: (v) => switch (v) {
                      'photos' => showDialog<void>(
                        context: context,
                        animationStyle: WorkspaceMotion.dialog(context),
                        builder: (_) => OriginalViewer(
                          k.imagePaths,
                          controller: widget.controller,
                          exportName: '${k.name}_답안지',
                        ),
                      ),
                      'edit' => edit(k.name, k.imagePaths),
                      'delete' => deleteKey(k),
                      _ => null,
                    },
                    itemBuilder: (_) => [
                      if (k.imagePaths.isNotEmpty) ...[
                        PopupMenuItem(
                          value: 'photos',
                          child: Text('사진 ${k.imagePaths.length}장 보기'),
                        ),
                        const PopupMenuItem(
                          value: 'edit',
                          child: Text('사진 편집'),
                        ),
                        const PopupMenuDivider(),
                      ],
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('답안지 삭제'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 4),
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
                children: [
                  FilledButton.icon(
                    onPressed: () {
                      widget.onGradeExam?.call(k.name);
                      widget.onGrade();
                    },
                    icon: const Icon(Icons.add_a_photo_outlined),
                    label: const Text('답안 저장'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      animationStyle: WorkspaceMotion.dialog(context),
                      builder: (_) => KeyReviewDialog.registered(
                        controller: c,
                        answerKey: k,
                      ),
                    ),
                    icon: const Icon(Icons.edit_note),
                    label: const Text('JSON 수정'),
                  ),
                ],
              ),
            ],
          ),
        ),
    ],
  );
}
