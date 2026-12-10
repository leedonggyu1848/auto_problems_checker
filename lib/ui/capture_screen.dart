import 'photo_editor.dart';
import '../domain/limits.dart';

import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../data/local_store.dart';
import '../data/document_scanner.dart';
import '../data/key_photo_picker.dart';
import '../domain/models.dart';
import '../domain/editor_draft.dart';
import 'grading_list.dart';
import 'widgets.dart';

/// Upper bound on photos per student, keeping one request within provider
/// image and payload limits.

/// Saves student answer photos locally; grading is sent later from the
/// grading list once the exam has an answer key.
class CaptureScreen extends StatefulWidget {
  final AppController controller;
  final String? initialExamName;
  final DocumentPhotoScanner? scanner;
  final KeyPhotoPicker? photoPicker;
  final VoidCallback onResult, onSettings;
  final ValueChanged<bool>? onSelectView;
  final ValueChanged<String>? onOpenExam, onOpenEdit;
  final VoidCallback? onCloseEdit, onBackFromExam;
  const CaptureScreen({
    this.onSelectView,
    this.onOpenExam,
    this.onOpenEdit,
    this.onCloseEdit,
    this.onBackFromExam,
    required this.controller,
    this.initialExamName,
    this.scanner,
    this.photoPicker,
    required this.onResult,
    required this.onSettings,
    super.key,
  });
  @override
  State<CaptureScreen> createState() => CaptureScreenState();
}

class CaptureScreenState extends State<CaptureScreen>
    with PhotoEditor<CaptureScreen> {
  @override
  AppController get editorApp => widget.controller;
  @override
  DocumentPhotoScanner? get editorScanner => widget.scanner;
  @override
  KeyPhotoPicker? get editorPicker => widget.photoPicker;
  @override
  int get photoLimit => maxPages;
  @override
  bool get keyEditor => false;
  final exam = TextEditingController();
  final student = TextEditingController();

  /// Exam name filled in automatically; on its own it is not user input.
  String defaultExam = '';

  /// Whether the draft holds any user-entered text beyond the automatically
  /// filled exam name.
  bool get hasTextInput =>
      student.text.isNotEmpty ||
      (exam.text.trim().isNotEmpty && exam.text != defaultExam);

  /// Whether the draft holds anything the user entered, beyond the
  /// automatically filled exam name.
  bool get hasInput => hasTextInput || pages.isNotEmpty || editing != null;

  /// The saved submission whose photos are open for editing, if any.
  Submission? editing;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    exam.text = c.examNames.firstOrNull ?? '';
    if (widget.initialExamName != null) exam.text = widget.initialExamName!;
    defaultExam = exam.text;
    final draft = c.drafts[DraftKind.submission];
    if (draft != null && !draft.isEmpty) {
      exam.text = draft.name;
      student.text = draft.student;
      restoreDraftPhotos(draft);
      editing = c.submissions
          .where((s) => s.id == draft.submissionId)
          .firstOrNull;
    }
    student.addListener(() => change(() {}));
    exam.addListener(() => change(() {}));
  }

  @override
  void change(VoidCallback action) {
    setState(action);
    stashDraft();
  }

  void stashDraft() {
    final snapshot = snapshotDraftPhotos();
    widget.controller.updateDraft(
      DraftKind.submission,
      EditorDraft(
        name: exam.text,
        student: student.text,
        selected: snapshot.selected,
        submissionId: editing?.id,
        photos: snapshot.photos,
      ),
    );
  }

  @override
  void dispose() {
    exam.dispose();
    student.dispose();
    super.dispose();
  }

  /// Loads a saved submission's photos into the form so they can be
  /// cropped, reordered, added to or removed like new ones.
  Future<void> edit(Submission s) async {
    final hasText = hasTextInput;
    if ((pages.isNotEmpty || hasText) &&
        !await confirmReplaceDraft(
          context,
          photos: pages.length,
          hasText: hasText,
        )) {
      return;
    }
    if (!mounted) return;
    final c = widget.controller;
    if (!await restoreArchivedPhotos(context, c, s.imagePaths) || !mounted) {
      return;
    }
    final loaded = await c.run('사진 불러오는 중', () async {
      return [
        for (final path in s.imagePaths)
          await () async {
            final original = await File(path).readAsBytes();
            return DraftPhoto(
              original: original,
              prepared: await prepareImage(original),
              uncropped: null as Uint8List?,
            );
          }(),
      ];
    }, stage: DiagnosticStage.readPhotos);
    if (loaded == null || !mounted) return;
    change(() {
      if (widget.onOpenEdit == null) c.gradingView = false;
      editing = s;
      exam.text = s.exam;
      student.text = s.student;
      pages
        ..clear()
        ..addAll(loaded);
      shown = 0;
    });
    widget.onOpenEdit?.call(s.id);
  }

  void selectView(bool list) {
    if (widget.onSelectView case final callback?) {
      callback(list);
    } else {
      change(() => widget.controller.gradingView = list);
    }
  }

  void cancelEdit() {
    if (widget.onCloseEdit case final close?) {
      close();
    } else {
      clearEdit();
      selectView(true);
    }
  }

  void clearEdit() => change(() {
    editing = null;
    pages.clear();
    shown = 0;
    student.clear();
    defaultExam = exam.text;
  });

  /// Saves the edited photos over the submission being edited. A graded
  /// one keeps its result, which must be graded again to match.
  Future<void> saveEdit() async {
    final c = widget.controller, s = editing!;
    if (c.isGraded(s)) {
      final yes = await confirm(
        context,
        title: '사진을 바꿀까요?',
        body: '기존 채점 결과는 이전 사진 기준으로 남습니다. 바꾼 뒤 다시 채점하세요.',
        action: '바꾸기',
      );
      if (yes != true || !mounted) return;
    }
    final ok = await c.run('답안 사진 저장 중', () async {
      await c.replaceSubmissionPhotos(s.id, [
        for (final page in pages) page.original,
      ]);
      return true;
    }, stage: DiagnosticStage.saveSubmission);
    if (ok == true && mounted) cancelEdit();
  }

  Future<void> save() async {
    final c = widget.controller;
    final saved = await c.run(
      '답안 저장 중',
      () => c.saveSubmission(
        exam.text.trim().isEmpty ? '이름 없는 문제' : exam.text.trim(),
        student.text.trim().isEmpty ? '이름 없음' : student.text.trim(),
        [for (final page in pages) page.original],
      ),
      stage: DiagnosticStage.saveSubmission,
    );
    if (saved == null || !mounted) return;
    change(() {
      pages.clear();
      shown = 0;
      student.clear();
      // The exam name stays for the next student, so it is the new default.
      defaultExam = exam.text;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${saved.student} · ${saved.attempt}회차 저장됨'),
        // A snack bar with an action stays until dismissed by default.
        persist: false,
        action: SnackBarAction(
          label: '채점 목록',
          onPressed: () => selectView(true),
        ),
      ),
      snackBarAnimationStyle: WorkspaceMotion.dialog(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final waiting = c.submissions.where((s) => !c.isGraded(s)).length;
    final heading = PageHeading(
      '채점하기',
      action: WorkspaceSegments<bool>(
        segments: [
          const ButtonSegment(
            value: false,
            icon: Icon(Icons.add_a_photo_outlined),
            label: Text('답안 저장'),
          ),
          ButtonSegment(
            value: true,
            icon: const Icon(Icons.fact_check_outlined),
            label: Text('채점 목록 $waiting'),
          ),
        ],
        selected: {c.gradingView},
        onSelectionChanged: (v) => selectView(v.first),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (c.gradingView)
          GradingList(
            heading: heading,
            controller: c,
            onResult: widget.onResult,
            onSettings: widget.onSettings,
            onEdit: edit,
            onOpenExam: widget.onOpenExam,
            onBackFromExam: widget.onBackFromExam,
            onAddSubmission: () => selectView(false),
          )
        else ...[
          heading,
          if (hasInput && c.draftError == null)
            DraftSavedIndicator(saved: c.draftSaved(DraftKind.submission)),
          saveForm(c),
        ],
      ],
    );
  }

  Widget saveForm(AppController c) {
    final examName = exam.text.trim();
    final keyHint = switch (c.keyForExam(examName)?.name) {
      null => '답안지 미연결',
      final name when name == examName => '답안지 연결됨',
      final name => '답안지: $name',
    };
    return TwoColumns(
      Panel(
        flat: true,
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (editing != null) ...[
              Text(
                '사진 편집 · ${editing!.student} · ${editing!.attempt}회차',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
            ],
            ExamNameField(
              controller: exam,
              names: c.examNames,
              enabled: editing == null,
              helper: examName.isEmpty ? null : keyHint,
            ),
            const SizedBox(height: 18),
            StudentNameField(
              names: c.studentNames,
              controller: student,
              enabled: editing == null,
              onSubmitted: (_) => pages.isNotEmpty ? save() : null,
            ),
          ],
        ),
      ),
      Panel(
        flat: true,
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Divider(height: 20),
            Text('답안 사진', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),

            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                OutlinedButton.icon(
                  onPressed: () => pick(false),
                  icon: const Icon(Icons.upload_file),
                  label: Text(pages.isEmpty ? '사진 선택' : '사진 추가'),
                ),
                if (Platform.isAndroid || widget.scanner != null)
                  OutlinedButton.icon(
                    onPressed: pages.length < maxPages
                        ? () => pick(true)
                        : null,
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: Text(pages.isEmpty ? '촬영' : '한 장 더 촬영'),
                  ),
              ],
            ),
            if (pages.isNotEmpty) ...[const SizedBox(height: 16), pageEditor()],
            const SizedBox(height: 18),
            if (editing == null && pages.isNotEmpty) ...[
              Text(
                '기기에 저장 · 채점할 때 전송',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
            ],
            SizedBox(
              width: double.infinity,
              child: editing != null
                  ? Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: pages.isNotEmpty ? saveEdit : null,
                            child: const Text('변경 저장'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        OutlinedButton(
                          onPressed: cancelEdit,
                          child: const Text('취소'),
                        ),
                      ],
                    )
                  : FilledButton(
                      onPressed: pages.isNotEmpty ? save : null,
                      child: Text(
                        pages.isEmpty ? '사진 저장' : '사진 ${pages.length}장 저장',
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
