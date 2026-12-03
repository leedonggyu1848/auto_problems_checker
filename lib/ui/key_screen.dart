import 'dart:typed_data';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/key_photo_picker.dart';
import '../domain/answer_key_draft.dart';
import '../domain/grading_engine.dart';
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
  List<String> warnings = [];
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
    super.dispose();
  }

  void photosChanged() {
    confirmed = false;
    warnings = [];
    needsExtraction = answers.text.trim().isNotEmpty;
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
      return parseKeyPhotos(text, photos.length);
    });
    if (draft != null && mounted) {
      setState(() {
        answers.text = draft.csv;
        warnings = draft.warnings;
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
      final parsed = parseAnswerKey(answers.text);
      await widget.controller.addKey(
        name.text.trim(),
        parsed,
        photos: List.of(photos),
      );
      return true;
    });
    if (ok == true && mounted) {
      setState(() {
        name.clear();
        answers.clear();
        photos.clear();
        activePhoto = 0;
        warnings = [];
        needsExtraction = false;
        confirmed = false;
      });
    }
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
                const SizedBox(height: 12),
                FilledButton(onPressed: extract, child: const Text('정답 추출')),
              ],
              if (needsExtraction)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('사진이 바뀌었습니다. 다시 추출하세요.'),
                ),
              if (warnings.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '확인 필요',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      for (final warning in warnings)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(warning),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 20),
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
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: confirmed,
                onChanged: needsExtraction
                    ? null
                    : (v) => setState(() => confirmed = v!),
                title: const Text('정답 확인 완료'),
              ),
              FilledButton(
                onPressed: confirmed && !needsExtraction ? save : null,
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
                      '${k.answers.length}문항',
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
