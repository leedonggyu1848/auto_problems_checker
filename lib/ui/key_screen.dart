import 'dart:typed_data';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/key_photo_picker.dart';
import '../domain/answer_key_draft.dart';
import '../domain/grading_engine.dart';
import '../data/local_store.dart';
import '../domain/models.dart';
import 'crop_dialog.dart';
import 'json_view.dart';
import 'widgets.dart';

class KeyScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback onGrade;
  final KeyPhotoPicker? photoPicker;
  const KeyScreen({
    required this.controller,
    required this.onGrade,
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

  /// Extracted reference as editable JSON; null while typing answers
  /// directly as `index,answer` lines.
  JsonEditingController? reference;
  int activePhoto = 0;
  bool needsExtraction = false;
  bool confirmed = false;
  @override
  void initState() {
    super.initState();
    name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    name.dispose();
    answers.dispose();
    reference?.dispose();
    super.dispose();
  }

  void photosChanged() {
    confirmed = false;
    needsExtraction = reference != null || answers.text.trim().isNotEmpty;
  }

  Future<void> pick([bool camera = false]) async {
    final added = await widget.controller.run('정답지 사진 준비 중', () async {
      final incoming = await (widget.photoPicker ?? KeyPhotoPicker()).pick(
        camera: camera,
      );
      validateKeyPhotos([...photos, ...incoming]);
      return incoming;
    });
    if (added != null && added.isNotEmpty && mounted) {
      setState(() {
        photos.addAll(added);
        activePhoto = photos.length - added.length;
        photosChanged();
      });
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
    uncropped[prepared] = uncropped[photo] ?? photo;
    setState(() {
      photos[index] = prepared;
      photosChanged();
    });
  }

  void undoCrop(int index) {
    final uncut = uncropped[photos[index]];
    if (uncut == null) return;
    setState(() {
      photos[index] = uncut;
      photosChanged();
    });
  }

  void removePhoto(int index) => setState(() {
    photos.removeAt(index);
    activePhoto = photos.isEmpty
        ? 0
        : (activePhoto >= photos.length ? photos.length - 1 : activePhoto);
    photosChanged();
  });

  void movePhoto(int index, int direction) => setState(() {
    final next = index + direction;
    final photo = photos.removeAt(index);
    photos.insert(next, photo);
    activePhoto = next;
    photosChanged();
  });

  Future<void> extract() async {
    setState(() {
      confirmed = false;
      needsExtraction = true;
    });
    final draft = await widget.controller.run('정답 추출 중', () async {
      final text = await widget.controller.extractKey(List.of(photos));
      return parseKeyReference(text);
    });
    if (draft != null && mounted) {
      setState(() {
        reference?.dispose();
        reference = JsonEditingController(text: referenceJson(draft.items));
        confirmed = false;
        needsExtraction = false;
      });
    }
  }

  String? keyNameHelper() {
    final exam = name.text.trim();
    if (exam.isEmpty) return null;
    if (!widget.controller.examNames.contains(exam)) return '새 문제';
    final linked = widget.controller.keyForExam(exam);
    return linked == null ? null : '기존 답안지 교체';
  }

  Future<void> save() async {
    final ok = await widget.controller.run('정답지 저장 중', () async {
      if (name.text.trim().isEmpty) {
        throw const FormatException('문제 이름을 입력하세요.');
      }
      await widget.controller.addKey(
        name.text.trim(),
        reference == null
            ? keyItems(parseAnswerKey(answers.text))
            : parseReferenceJson(reference!.text),
        photos: List.of(photos),
      );
      return true;
    });
    if (ok == true && mounted) {
      setState(() {
        name.clear();
        answers.clear();
        photos.clear();
        reference?.dispose();
        reference = null;
        activePhoto = 0;
        needsExtraction = false;
        confirmed = false;
      });
    }
  }

  /// The edited reference, or why it cannot be read.
  ({List<KeyItem> items, String? error}) get edited {
    try {
      return (items: parseReferenceJson(reference!.text), error: null);
    } on FormatException catch (e) {
      return (items: const <KeyItem>[], error: e.message);
    }
  }

  /// Unresolved items, counting an unreadable reference as one.
  int get pendingReview {
    if (reference == null) return 0;
    final e = edited;
    return e.error != null ? 1 : e.items.where((i) => i.needsReview).length;
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const PageHeading('답안지'),
      TwoColumns(
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExamNameField(
                controller: name,
                names: widget.controller.examNames,
                helper: keyNameHelper(),
              ),
              const SizedBox(height: 18),
              OutlinedButton.icon(
                onPressed: pick,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('사진 추가'),
              ),
              if (Platform.isAndroid)
                OutlinedButton.icon(
                  onPressed: () => pick(true),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('촬영'),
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
                        label: Text('${i + 1}페이지'),
                        selected: activePhoto == i,
                        onSelected: (_) => setState(() => activePhoto = i),
                      ),
                  ],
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
                ),
                const SizedBox(height: 12),
                FilledButton(onPressed: extract, child: const Text('정답 추출')),
              ],
              if (needsExtraction)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('사진이 바뀌었습니다. 다시 추출하세요.'),
                ),
              const SizedBox(height: 20),
              if (reference == null)
                TextField(
                  controller: answers,
                  minLines: 7,
                  maxLines: 16,
                  decoration: const InputDecoration(
                    labelText: '문항 번호,정답',
                    hintText: '1,apple\n2,necessary\n3,environment',
                  ),
                  onChanged: (_) => setState(() {
                    confirmed = false;
                    needsExtraction = false;
                  }),
                )
              else
                ReferenceEditor(
                  controller: reference!,
                  result: edited,
                  onChanged: () => setState(() => confirmed = false),
                ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: confirmed,
                onChanged: needsExtraction || pendingReview > 0
                    ? null
                    : (v) => setState(() => confirmed = v!),
                title: const Text('정답 확인 완료'),
              ),
              FilledButton(
                onPressed: confirmed && !needsExtraction && pendingReview == 0
                    ? save
                    : null,
                child: const Text('저장'),
              ),
            ],
          ),
        ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('내 답안지', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              if (widget.controller.keys.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Text('등록한 답안지 없음'),
                ),
              for (final k in widget.controller.keys)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(k.name),
                  subtitle: Text(
                    [
                      '${k.items.length}문항',
                      if (widget.controller.examsFor(k).isNotEmpty)
                        '연결: ${widget.controller.examsFor(k).join(', ')}',
                    ].join(' · '),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (k.imagePaths.isNotEmpty)
                        IconButton(
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) => OriginalViewer(k.imagePaths),
                          ),
                          icon: const Icon(Icons.photo_library_outlined),
                          tooltip: '사진 ${k.imagePaths.length}장 보기',
                        ),
                      OutlinedButton(
                        onPressed: () {
                          widget.controller.selectedKeyId = k.id;
                          widget.onGrade();
                        },
                        child: const Text('채점'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    ],
  );
}

const _amber = Color(0xff976422);

/// Review of an extracted reference: unresolved (`_`) items are listed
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
                            text: item.review ?? '정답을 입력하세요.',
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
          maxLines: 24,
          style: jsonTextStyle,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            fillColor: const Color(0xfff7f8f5),
            errorText: result.error,
            errorMaxLines: 3,
            helperText: result.error == null && review.isNotEmpty
                ? '"_"를 정답으로 바꾸세요.'
                : null,
          ),
          onChanged: (_) => onChanged(),
        ),
      ],
    );
  }
}
