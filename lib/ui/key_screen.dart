import 'dart:typed_data';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/key_photo_picker.dart';
import '../data/vlm_provider.dart';
import '../domain/answer_key_draft.dart';
import '../domain/document_crop.dart';
import '../domain/grading_engine.dart';
import '../data/local_store.dart';
import '../data/document_scanner.dart';
import '../domain/models.dart';
import '../domain/editor_draft.dart';
import 'crop_dialog.dart';
import 'camera_capture.dart';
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

class _KeyScreenState extends State<KeyScreen> {
  final name = TextEditingController(), answers = TextEditingController();
  final photos = <Uint8List>[];

  /// The uncut photo behind each cropped one, for undo.
  final uncropped = Expando<Uint8List>();
  final cropFailed = Expando<bool>();
  final scanned = Expando<bool>();
  final originals = Expando<Uint8List>();
  int activePhoto = 0;
  bool typedConfirmed = false;

  /// What the photo editor is changing: null for a new answer key, a sheet
  /// id to replace that sheet's photos, or an answer key whose photos are
  /// saved as a new sheet of the same exam.
  ({String? sheetId, String? keyName})? editing;
  final editorKey = GlobalKey();
  @override
  void initState() {
    super.initState();
    final draft = widget.controller.drafts['key'];
    if (draft != null) {
      name.text = draft.name;
      answers.text = draft.answers;
      photos.addAll(draft.photos.map((p) => p.prepared));
      for (final p in draft.photos) {
        if (p.uncropped != null) uncropped[p.prepared] = p.uncropped;
        cropFailed[p.prepared] = p.cropFailed;
        scanned[p.prepared] = p.scanned;
        originals[p.prepared] = p.original;
      }
      activePhoto = photos.isEmpty
          ? 0
          : draft.selected.clamp(0, photos.length - 1);
      if (draft.sheetId != null &&
          widget.controller.keySheets.any((s) => s.id == draft.sheetId)) {
        editing = (sheetId: draft.sheetId, keyName: null);
      } else if (draft.keyName != null) {
        editing = (sheetId: null, keyName: draft.keyName);
      }
    }
    answers.addListener(stashDraft);
    name.addListener(() => change(() {}));
  }

  void change(VoidCallback action) {
    setState(action);
    stashDraft();
  }

  void stashDraft() => widget.controller.updateDraft(
    'key',
    EditorDraft(
      name: name.text,
      answers: answers.text,
      selected: activePhoto,
      sheetId: editing?.sheetId,
      keyName: editing?.keyName,
      photos: [
        for (final p in photos)
          DraftPhoto(
            original: originals[p] ?? p,
            prepared: p,
            uncropped: uncropped[p],
            cropFailed: cropFailed[p] == true,
            scanned: scanned[p] == true,
          ),
      ],
    ),
  );

  @override
  void dispose() {
    name.dispose();
    answers.dispose();
    super.dispose();
  }

  Future<void> pick([bool camera = false, bool legacyCamera = false]) async {
    if (camera &&
        !legacyCamera &&
        (Platform.isAndroid || widget.scanner != null)) {
      final remaining = VlmProvider.maxKeyPhotos - photos.length;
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
          final prepared = [for (final p in incoming) await prepareImage(p)];
          validateKeyPhotos([...photos, ...prepared]);
          if (!mounted) return;
          change(() {
            activePhoto = photos.length;
            for (var i = 0; i < prepared.length; i++) {
              final p = prepared[i];
              originals[p] = incoming[i];
              scanned[p] = true;
              photos.add(p);
            }
          });
        });
        return;
      }
    }
    final added = await widget.controller.run('정답지 사진 준비 중', () async {
      final incoming = await (widget.photoPicker ?? KeyPhotoPicker()).pick(
        camera: camera,
      );
      validateKeyPhotos([...photos, ...incoming]);
      return incoming;
    });
    if (added != null && added.isNotEmpty && mounted) {
      change(() {
        photos.addAll(added);
        activePhoto = photos.length - added.length;
      });
      if (camera &&
          await askForNextPhoto(
            context,
            photo: photos[activePhoto],
            count: photos.length,
            maxPhotos: VlmProvider.maxKeyPhotos,
          ) &&
          mounted) {
        await pick(true, true);
      }
    }
  }

  Future<void> crop(int index, {required bool manual}) async {
    final photo = photos[index];
    final cut = await cropToPaper(
      context,
      widget.controller,
      source: photo,
      preview: photo,
      manual: manual,
    );
    if (cut == null || !mounted) return;
    final prepared = await widget.controller.run(
      '사진 준비 중',
      () => prepareImage(cut),
    );
    if (prepared == null || !mounted || photos[index] != photo) return;
    cropFailed[photo] = false;
    scanned[prepared] = scanned[photo];
    uncropped[prepared] = uncropped[photo] ?? photo;
    change(() => photos[index] = prepared);
  }

  void undoCrop(int index) {
    final uncut = uncropped[photos[index]];
    if (uncut != null) {
      scanned[uncut] = scanned[photos[index]];
      change(() => photos[index] = uncut);
    }
  }

  /// Automatically crops every uncropped key photo, keeping each original in
  /// [uncropped] so individual or all crops can be undone before saving.
  Future<void> cropAll() async {
    final snapshot = List.of(photos);
    final targets = [
      for (var i = 0; i < snapshot.length; i++)
        if (uncropped[snapshot[i]] == null && scanned[snapshot[i]] != true) i,
    ];
    if (targets.isEmpty) return;
    final result = await widget.controller.run('전체 자동 자르기 중', () async {
      final cropped = <int, Uint8List>{};
      final failed = <int>[];
      for (final i in targets) {
        final photo = snapshot[i];
        try {
          final corners = await detectPaper(photo);
          if (corners == null) {
            failed.add(i);
            continue;
          }
          final cut = await cropPaper(photo, corners);
          cropped[i] = await prepareImage(cut);
        } on Exception {
          failed.add(i);
        }
      }
      return (cropped: cropped, failed: failed);
    });
    if (result == null || !mounted) return;
    change(() {
      for (final i in targets) {
        cropFailed[snapshot[i]] = result.failed.contains(i);
      }
      for (final entry in result.cropped.entries) {
        final i = entry.key;
        if (i < photos.length && photos[i] == snapshot[i]) {
          uncropped[entry.value] = snapshot[i];
          photos[i] = entry.value;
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

  void undoAllCrops() {
    change(() {
      for (var i = 0; i < photos.length; i++) {
        final uncut = uncropped[photos[i]];
        if (uncut != null) {
          scanned[uncut] = scanned[photos[i]];
          photos[i] = uncut;
        }
      }
    });
  }

  Future<void> deleteKey(AnswerKey k) async {
    final c = widget.controller;
    final linked = c.examsFor(k);
    final parts = <String>[
      if (linked.isNotEmpty) '연결된 문제(${linked.join(', ')})의 답안지 연결이 해제됩니다.',
      if (k.imagePaths.isNotEmpty) '사진 ${k.imagePaths.length}장도 함께 삭제합니다.',
    ];
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${k.name} 삭제'),
        content: Text(parts.isEmpty ? '이 답안지를 삭제합니다.' : parts.join('\n')),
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
    final ok = await c.run('삭제 중', () async {
      await c.deleteKey(k.id);
      return true;
    });
    if (ok == true && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('삭제됨')));
    }
  }

  void removePhoto(int index) => change(() {
    photos.removeAt(index);
    activePhoto = photos.isEmpty
        ? 0
        : (activePhoto >= photos.length ? photos.length - 1 : activePhoto);
  });

  void movePhoto(int index, int direction) => change(() {
    final next = index + direction;
    final photo = photos.removeAt(index);
    photos.insert(next, photo);
    activePhoto = next;
  });

  String? keyNameHelper() {
    final exam = name.text.trim();
    if (exam.isEmpty) return null;
    if (!widget.controller.examNames.contains(exam)) return '새 문제';
    final linked = widget.controller.keyForExam(exam);
    return linked == null ? null : '기존 답안지 교체';
  }

  /// Loads saved photos into the editor so they can be cropped, reordered,
  /// added to or removed like new ones.
  Future<void> edit(String exam, List<String> paths, {String? sheetId}) async {
    if ((photos.isNotEmpty ||
            name.text.isNotEmpty ||
            answers.text.isNotEmpty) &&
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
      photos
        ..clear()
        ..addAll(loaded);
      activePhoto = 0;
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
    photos.clear();
    activePhoto = 0;
  });

  /// Saves the edited photos: over the sheet being edited, or as a new
  /// sheet when the photos came from a registered answer key.
  Future<void> saveEdit() async {
    final c = widget.controller, target = editing!;
    final sheet = c.keySheets.where((k) => k.id == target.sheetId).firstOrNull;
    if (sheet?.items != null) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('사진을 바꿀까요?'),
          content: const Text('추출한 내용과 검수 중인 수정이 지워지고 다시 추출해야 합니다.'),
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
    final ok = await c.run('정답지 사진 저장 중', () async {
      if (target.sheetId != null) {
        await c.replaceSheetPhotos(target.sheetId!, List.of(photos));
      } else {
        await c.saveKeySheet(target.keyName!, List.of(photos));
      }
      return true;
    });
    if (ok == true && mounted) cancelEdit();
  }

  /// Saves the photos for later extraction; no API is called.
  Future<void> savePhotos() async {
    final saved = await widget.controller.run(
      '정답지 사진 저장 중',
      () => widget.controller.saveKeySheet(name.text, List.of(photos)),
    );
    if (saved == null || !mounted) return;
    change(() {
      name.clear();
      photos.clear();
      activePhoto = 0;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${saved.exam} · 사진 ${saved.imagePaths.length}장 저장됨'),
      ),
    );
  }

  /// Registers answers typed as `index,answer` lines right away.
  Future<void> saveTyped() async {
    final ok = await widget.controller.run('정답지 저장 중', () async {
      if (name.text.trim().isEmpty) {
        throw const FormatException('문제 이름을 입력하세요.');
      }
      await widget.controller.addKey(
        name.text.trim(),
        keyItems(parseAnswerKey(answers.text)),
      );
      return true;
    });
    if (ok == true && mounted) {
      change(() {
        name.clear();
        answers.clear();
        typedConfirmed = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final ready = name.text.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeading('답안지'),
        if (name.text.isNotEmpty ||
            answers.text.isNotEmpty ||
            photos.isNotEmpty)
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
                      onPressed: pick,
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: const Text('사진 추가'),
                    ),
                    if (Platform.isAndroid || widget.scanner != null)
                      OutlinedButton.icon(
                        onPressed: photos.length < VlmProvider.maxKeyPhotos
                            ? () => pick(true)
                            : null,
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: Text(photos.isEmpty ? '촬영' : '한 장 더 촬영'),
                      ),
                  ],
                ),
                if (photos.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    '사진 ${photos.length}장',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < photos.length; i++)
                        ChoiceChip(
                          avatar: cropFailed[photos[i]] == true
                              ? const Icon(
                                  Icons.warning_amber_rounded,
                                  color: _amber,
                                  size: 18,
                                )
                              : null,
                          label: Text('${i + 1}페이지'),
                          selected: activePhoto == i,
                          onSelected: (_) => change(() => activePhoto = i),
                        ),
                    ],
                  ),
                  if (photos.any((p) => cropFailed[p] == true))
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
                              for (var i = 0; i < photos.length; i++)
                                if (cropFailed[photos[i]] == true)
                                  ActionChip(
                                    avatar: const Icon(
                                      Icons.warning_amber_rounded,
                                      size: 18,
                                      color: _amber,
                                    ),
                                    label: Text('${i + 1}페이지 확인'),
                                    onPressed: () =>
                                        change(() => activePhoto = i),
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
                      key: ValueKey(photos[activePhoto]),
                      maxScale: 5,
                      child: Image.memory(photos[activePhoto]),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      IconButton(
                        onPressed: activePhoto > 0
                            ? () => movePhoto(activePhoto, -1)
                            : null,
                        icon: const Icon(Icons.arrow_back),
                        tooltip: '이전 순서로 이동',
                      ),
                      IconButton(
                        onPressed: activePhoto < photos.length - 1
                            ? () => movePhoto(activePhoto, 1)
                            : null,
                        icon: const Icon(Icons.arrow_forward),
                        tooltip: '다음 순서로 이동',
                      ),
                      TextButton.icon(
                        onPressed: () => removePhoto(activePhoto),
                        icon: const Icon(Icons.delete_outline),
                        label: Text('${activePhoto + 1}페이지 삭제'),
                      ),
                    ],
                  ),
                  PaperCropBar(
                    cropped: uncropped[photos[activePhoto]] != null,
                    onAuto: () => crop(activePhoto, manual: false),
                    onManual: () => crop(activePhoto, manual: true),
                    onUndo: () => undoCrop(activePhoto),
                    onAutoAll:
                        photos.length > 1 &&
                            photos.any(
                              (p) => uncropped[p] == null && scanned[p] != true,
                            )
                        ? cropAll
                        : null,
                    onUndoAll:
                        photos.length > 1 &&
                            photos.any((p) => uncropped[p] != null)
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
                          onPressed: photos.isNotEmpty ? saveEdit : null,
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
                      onPressed: ready && photos.isNotEmpty ? savePhotos : null,
                      icon: const Icon(Icons.save_outlined),
                      label: Text(
                        photos.isEmpty ? '사진 저장' : '사진 ${photos.length}장 저장',
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                if (editing == null)
                  ExpansionTile(
                    initiallyExpanded: answers.text.isNotEmpty,
                    tilePadding: EdgeInsets.zero,
                    title: const Text('텍스트로 직접 입력'),
                    childrenPadding: const EdgeInsets.only(bottom: 8),
                    children: [
                      TextField(
                        controller: answers,
                        minLines: 6,
                        maxLines: 16,
                        decoration: const InputDecoration(
                          labelText: '문항 번호,정답',
                          hintText: '1,apple\n2,necessary\n3,environment',
                        ),
                        onChanged: (_) => change(() => typedConfirmed = false),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: typedConfirmed,
                        onChanged: (v) => change(() => typedConfirmed = v!),
                        title: const Text('정답 확인 완료'),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton(
                          onPressed:
                              ready &&
                                  typedConfirmed &&
                                  answers.text.trim().isNotEmpty
                              ? saveTyped
                              : null,
                          child: const Text('저장'),
                        ),
                      ),
                    ],
                  ),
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

/// Saved answer-key photos waiting for extraction or review.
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
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('정답 추출'),
          content: Text('사진 $photos장을 외부 API로 전송합니다.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('전송'),
            ),
          ],
        ),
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
