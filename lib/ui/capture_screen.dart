import '../domain/limits.dart';

import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/local_store.dart';
import '../data/document_scanner.dart';
import '../data/key_photo_picker.dart';
import '../domain/document_crop.dart';
import '../domain/models.dart';
import '../domain/editor_draft.dart';
import 'crop_dialog.dart';
import 'camera_capture.dart';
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
  const CaptureScreen({
    required this.controller,
    this.initialExamName,
    this.scanner,
    this.photoPicker,
    required this.onResult,
    required this.onSettings,
    super.key,
  });
  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  final exam = TextEditingController();
  final student = TextEditingController();

  /// Pages in send order: original bytes are stored, prepared bytes preview
  /// exactly what is uploaded later.
  final pages =
      <({Uint8List original, Uint8List prepared, Uint8List? uncropped})>[];
  var shown = 0;
  final cropFailed = Expando<bool>();
  final scanned = Expando<bool>();

  /// The saved submission whose photos are open for editing, if any.
  Submission? editing;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    exam.text = c.examNames.firstOrNull ?? '';
    if (widget.initialExamName != null) exam.text = widget.initialExamName!;
    final draft = c.drafts[DraftKind.submission];
    if (draft != null && !draft.isEmpty) {
      exam.text = draft.name;
      student.text = draft.student;
      pages.addAll(
        draft.photos.map(
          (p) => (
            original: p.original,
            prepared: p.prepared,
            uncropped: p.uncropped,
          ),
        ),
      );
      for (final p in draft.photos) {
        cropFailed[p.original] = p.cropFailed;
        scanned[p.original] = p.scanned;
      }
      shown = pages.isEmpty ? 0 : draft.selected.clamp(0, pages.length - 1);
      editing = c.submissions
          .where((s) => s.id == draft.submissionId)
          .firstOrNull;
    }
    student.addListener(stashDraft);
    exam.addListener(() => change(() {}));
  }

  void change(VoidCallback action) {
    setState(action);
    stashDraft();
  }

  void stashDraft() => widget.controller.updateDraft(
    DraftKind.submission,
    EditorDraft(
      name: exam.text,
      student: student.text,
      selected: shown,
      submissionId: editing?.id,
      photos: [
        for (final p in pages)
          DraftPhoto(
            original: p.original,
            prepared: p.prepared,
            uncropped: p.uncropped,
            cropFailed: cropFailed[p.original] == true,
            scanned: scanned[p.original] == true,
          ),
      ],
    ),
  );

  @override
  void dispose() {
    exam.dispose();
    student.dispose();
    super.dispose();
  }

  Future<void> pick(bool camera, {bool legacyCamera = false}) async {
    if (camera &&
        !legacyCamera &&
        (Platform.isAndroid || widget.scanner != null)) {
      final remaining = maxPages - pages.length;
      if (remaining <= 0) return;
      List<Uint8List>? images;
      try {
        images = await (widget.scanner ?? DocumentPhotoScanner()).scan(
          pageLimit: remaining,
        );
      } on Exception {
        // Unsupported devices and module failures use the existing camera flow.
      }
      if (!mounted) return;
      if (images != null) {
        final incoming = images;
        if (incoming.isEmpty) return;
        await widget.controller.run('스캔 사진 준비 중', () async {
          if (incoming.length > remaining) {
            throw const FormatException('사진 장수를 초과했습니다.');
          }
          final prepared = [
            for (final p in incoming)
              (
                original: p,
                prepared: await prepareImage(p),
                uncropped: null as Uint8List?,
              ),
          ];
          if (!mounted) return;
          change(() {
            shown = pages.length;
            for (final p in prepared) {
              scanned[p.original] = true;
              pages.add(p);
            }
          });
        });
        return;
      }
    }
    final added = await widget.controller.run('답안 사진 준비 중', () async {
      final originals = <Uint8List>[];
      originals.addAll(
        await (widget.photoPicker ?? KeyPhotoPicker(prepare: false)).pick(
          camera: camera,
        ),
      );
      if (pages.length + originals.length > maxPages) {
        throw const FormatException('학생당 최대 $maxPages장까지 저장할 수 있습니다.');
      }
      return [
        for (final original in originals)
          (
            original: original,
            prepared: await prepareImage(original),
            uncropped: null,
          ),
      ];
    });
    if (added != null && added.isNotEmpty && mounted) {
      change(() {
        shown = pages.length;
        pages.addAll(added);
      });
      if (camera &&
          await askForNextPhoto(
            context,
            photo: pages[shown].prepared,
            count: pages.length,
            maxPhotos: maxPages,
          ) &&
          mounted) {
        await pick(true, legacyCamera: true);
      }
    }
  }

  /// Cuts the paper out of page [index], keeping the uncut photo for undo.
  Future<void> crop(int index, {required bool manual}) async {
    final page = pages[index];
    final cut = await cropToPaper(
      context,
      widget.controller,
      source: page.original,
      preview: page.prepared,
      manual: manual,
    );
    if (cut == null || !mounted) return;
    final prepared = await widget.controller.run(
      '사진 준비 중',
      () => prepareImage(cut),
    );
    if (prepared == null || !mounted || pages[index] != page) return;
    cropFailed[page.original] = false;
    scanned[cut] = scanned[page.original];
    change(
      () => pages[index] = (
        original: cut,
        prepared: prepared,
        uncropped: page.uncropped ?? page.original,
      ),
    );
  }

  Future<void> undoCrop(int index) async {
    final page = pages[index], uncut = page.uncropped;
    if (uncut == null) return;
    scanned[uncut] = scanned[page.original];
    final prepared = await widget.controller.run(
      '사진 준비 중',
      () => prepareImage(uncut),
    );
    if (prepared == null || !mounted || pages[index] != page) return;
    change(
      () =>
          pages[index] = (original: uncut, prepared: prepared, uncropped: null),
    );
  }

  /// Automatically crops every page that has not been cropped yet, keeping
  /// each uncut original so individual or all crops can be undone before saving.
  Future<void> cropAll() async {
    final snapshot = List.of(pages);
    final targets = [
      for (var i = 0; i < snapshot.length; i++)
        if (snapshot[i].uncropped == null &&
            scanned[snapshot[i].original] != true)
          i,
    ];
    if (targets.isEmpty) return;
    final result = await widget.controller.run('전체 자동 자르기 중', () async {
      final cropped = <int, ({Uint8List original, Uint8List prepared})>{};
      final failed = <int>[];
      for (final i in targets) {
        final page = snapshot[i];
        try {
          final corners = await detectPaper(page.original);
          if (corners == null) {
            failed.add(i);
            continue;
          }
          final cut = await cropPaper(page.original, corners);
          final prepared = await prepareImage(cut);
          cropped[i] = (original: cut, prepared: prepared);
        } on Exception {
          failed.add(i);
        }
      }
      return (cropped: cropped, failed: failed);
    });
    if (result == null || !mounted) return;
    change(() {
      for (final i in targets) {
        cropFailed[snapshot[i].original] = result.failed.contains(i);
      }
      for (final entry in result.cropped.entries) {
        final i = entry.key;
        if (i < pages.length && pages[i] == snapshot[i]) {
          pages[i] = (
            original: entry.value.original,
            prepared: entry.value.prepared,
            uncropped: snapshot[i].original,
          );
        }
      }
    });
    final ok = result.cropped.length, fail = result.failed.length;
    final message = ok == 0
        ? '자동 인식 실패 · 직접 자르기를 사용하세요'
        : fail == 0
        ? '$ok장 자동 자르기 완료'
        : '$ok장 완료 · $fail장 자동 인식 실패';
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Restores every cropped page back to its uncut original before saving.
  Future<void> undoAllCrops() async {
    final snapshot = List.of(pages);
    final targets = [
      for (var i = 0; i < snapshot.length; i++)
        if (snapshot[i].uncropped != null) i,
    ];
    if (targets.isEmpty) return;
    final restored = await widget.controller.run('원래대로 되돌리는 중', () async {
      final map = <int, ({Uint8List original, Uint8List prepared})>{};
      for (final i in targets) {
        final uncut = snapshot[i].uncropped!;
        map[i] = (original: uncut, prepared: await prepareImage(uncut));
      }
      return map;
    });
    if (restored == null || !mounted) return;
    change(() {
      for (final entry in restored.entries) {
        final i = entry.key;
        if (i < pages.length && pages[i] == snapshot[i]) {
          scanned[entry.value.original] = scanned[snapshot[i].original];
          pages[i] = (
            original: entry.value.original,
            prepared: entry.value.prepared,
            uncropped: null,
          );
        }
      }
    });
  }

  void removePage(int index) => change(() {
    pages.removeAt(index);
    if (shown >= pages.length) shown = pages.isEmpty ? 0 : pages.length - 1;
  });

  void movePage(int index, int offset) => change(() {
    final page = pages.removeAt(index);
    pages.insert(index + offset, page);
    shown = index + offset;
  });

  /// Loads a saved submission's photos into the form so they can be
  /// cropped, reordered, added to or removed like new ones.
  Future<void> edit(Submission s) async {
    if ((pages.isNotEmpty || student.text.isNotEmpty) &&
        !await confirmReplaceDraft(context)) {
      return;
    }
    if (!mounted) return;
    final c = widget.controller;
    final loaded = await c.run('사진 불러오는 중', () async {
      return [
        for (final path in s.imagePaths)
          await () async {
            final original = await File(path).readAsBytes();
            return (
              original: original,
              prepared: await prepareImage(original),
              uncropped: null as Uint8List?,
            );
          }(),
      ];
    });
    if (loaded == null || !mounted) return;
    change(() {
      c.gradingView = false;
      editing = s;
      exam.text = s.exam;
      student.text = s.student;
      pages
        ..clear()
        ..addAll(loaded);
      shown = 0;
    });
  }

  void cancelEdit() => change(() {
    editing = null;
    pages.clear();
    shown = 0;
    student.clear();
    widget.controller.gradingView = true;
  });

  /// Saves the edited photos over the submission being edited. A graded
  /// one keeps its result, which must be graded again to match.
  Future<void> saveEdit() async {
    final c = widget.controller, s = editing!;
    if (c.isGraded(s)) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('사진을 바꿀까요?'),
          content: const Text('기존 채점 결과는 이전 사진 기준으로 남습니다. 바꾼 뒤 다시 채점하세요.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('바꾸기'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    final ok = await c.run('답안 사진 저장 중', () async {
      await c.replaceSubmissionPhotos(s.id, [
        for (final page in pages) page.original,
      ]);
      return true;
    });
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
    );
    if (saved == null || !mounted) return;
    change(() {
      pages.clear();
      shown = 0;
      student.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${saved.student} · ${saved.attempt}회차 저장됨'),
        // A snack bar with an action stays until dismissed by default.
        persist: false,
        action: SnackBarAction(
          label: '채점 목록',
          onPressed: () => change(() => c.gradingView = true),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final waiting = c.submissions.where((s) => !c.isGraded(s)).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeading(
          '채점하기',
          action: SegmentedButton<bool>(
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
            onSelectionChanged: (v) => change(() {
              c.gradingView = v.first;
            }),
          ),
        ),
        if (c.gradingView)
          GradingList(
            controller: c,
            onResult: widget.onResult,
            onSettings: widget.onSettings,
            onEdit: edit,
          )
        else
          saveForm(c),
      ],
    );
  }

  Widget saveForm(AppController c) {
    final key = c.keyForExam(exam.text.trim());
    return TwoColumns(
      Panel(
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
              helper: exam.text.trim().isEmpty
                  ? null
                  : key == null
                  ? '답안지 미연결'
                  : '답안지: ${key.name}',
            ),
            const SizedBox(height: 18),
            StudentNameField(
              names: c.studentNames,
              controller: student,
              enabled: editing == null,
              onSubmitted: (_) => pages.isNotEmpty ? save() : null,
            ),
            const SizedBox(height: 12),
            const Text('사진과 입력 내용은 자동으로 임시 저장됩니다.'),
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
          ],
        ),
      ),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (pages.any((p) => cropFailed[p.original] == true))
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                color: const Color(0xfffdf6ea),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '자동 자르기 실패',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const Text('페이지를 선택해 사진을 확인하고 직접 자르기를 사용하세요.'),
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
                              ),
                              label: Text('${i + 1}페이지 확인'),
                              onPressed: () => change(() => shown = i),
                            ),
                      ],
                    ),
                  ],
                ),
              ),
            if (pages.isEmpty)
              const SizedBox(
                height: 240,
                child: Center(
                  child: Icon(
                    Icons.image_outlined,
                    size: 48,
                    color: Color(0xffb7c0b9),
                  ),
                ),
              )
            else ...[
              SizedBox(
                height: 340,
                child: InteractiveViewer(
                  key: ValueKey(pages[shown]),
                  maxScale: 5,
                  child: Image.memory(pages[shown].prepared),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: Text('${shown + 1} / ${pages.length}페이지')),
                  IconButton(
                    onPressed: shown == 0 ? null : () => movePage(shown, -1),
                    icon: const Icon(Icons.arrow_back),
                    tooltip: '앞 페이지로 이동',
                  ),
                  IconButton(
                    onPressed: shown == pages.length - 1
                        ? null
                        : () => movePage(shown, 1),
                    icon: const Icon(Icons.arrow_forward),
                    tooltip: '뒤 페이지로 이동',
                  ),
                  IconButton(
                    onPressed: () => removePage(shown),
                    icon: const Icon(Icons.delete_outline),
                    tooltip: '이 페이지 삭제',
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
                    pages.length > 1 && pages.any((p) => p.uncropped != null)
                    ? undoAllCrops
                    : null,
              ),
              if (pages.length > 1)
                SizedBox(
                  height: 72,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: pages.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, i) => Semantics(
                      label: '${i + 1}페이지',
                      selected: i == shown,
                      button: true,
                      child: GestureDetector(
                        onTap: () => change(() => shown = i),
                        child: Container(
                          width: 56,
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: i == shown
                                  ? green
                                  : const Color(0xffe4d4cb),
                              width: i == shown ? 2 : 1,
                            ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.memory(
                                pages[i].prepared,
                                fit: BoxFit.cover,
                                cacheWidth: 112,
                              ),
                              if (cropFailed[pages[i].original] == true)
                                const Align(
                                  alignment: Alignment.topLeft,
                                  child: Icon(
                                    Icons.warning_amber_rounded,
                                    color: Color(0xff976422),
                                  ),
                                ),
                              Align(
                                alignment: Alignment.bottomRight,
                                child: Container(
                                  color: const Color(0xccffffff),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: Text('${i + 1}'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 18),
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
                        pages.length > 1 ? '사진 ${pages.length}장 저장' : '저장',
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
