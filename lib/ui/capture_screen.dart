import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';

import '../app_controller.dart';
import '../data/local_store.dart';
import '../domain/models.dart';
import 'widgets.dart';

/// Upper bound on photos per student, keeping one request within provider
/// image and payload limits.
const maxPages = 10;

/// Saves student answer photos first; grading is sent later from the saved
/// list once an answer key is linked.
class CaptureScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback onResult, onSettings;
  const CaptureScreen({
    required this.controller,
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

  /// Answer key to link on save; null saves the photos unlinked.
  String? keyId;

  /// Pages in send order: original bytes are stored, prepared bytes preview
  /// exactly what is uploaded later.
  final pages = <({Uint8List original, Uint8List prepared})>[];
  var shown = 0;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    exam.text = c.examNames.firstOrNull ?? '';
    final preset = c.keys.where((k) => k.id == c.selectedKeyId).firstOrNull;
    if (preset != null) {
      keyId = preset.id;
      exam.text = preset.name;
    }
  }

  @override
  void dispose() {
    exam.dispose();
    student.dispose();
    super.dispose();
  }

  Future<void> pick(bool camera) async {
    final added = await widget.controller.run('답안 사진 준비 중', () async {
      final originals = <Uint8List>[];
      if (camera) {
        final image = await ImagePicker().pickImage(source: ImageSource.camera);
        if (image != null) originals.add(await image.readAsBytes());
      } else {
        final files = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['jpg', 'jpeg', 'png'],
        );
        for (final file in files) {
          originals.add(await file.readAsBytes());
        }
      }
      if (pages.length + originals.length > maxPages) {
        throw const FormatException('답안 사진은 학생당 최대 $maxPages장까지 저장할 수 있습니다.');
      }
      return [
        for (final original in originals)
          (original: original, prepared: await prepareImage(original)),
      ];
    });
    if (added != null && added.isNotEmpty && mounted) {
      setState(() {
        shown = pages.length;
        pages.addAll(added);
      });
    }
  }

  void removePage(int index) => setState(() {
    pages.removeAt(index);
    if (shown >= pages.length) shown = pages.isEmpty ? 0 : pages.length - 1;
  });

  void movePage(int index, int offset) => setState(() {
    final page = pages.removeAt(index);
    pages.insert(index + offset, page);
    shown = index + offset;
  });

  void chooseKey(String? id) => setState(() {
    final c = widget.controller;
    final previous = c.keys.where((k) => k.id == keyId).firstOrNull;
    keyId = id;
    final key = c.keys.where((k) => k.id == id).firstOrNull;
    if (key != null &&
        (exam.text.trim().isEmpty || exam.text.trim() == previous?.name)) {
      exam.text = key.name;
    }
  });

  Future<void> save() async {
    final c = widget.controller;
    final saved = await c.run(
      '답안 사진 저장 중',
      () => c.saveSubmission(
        exam.text.trim().isEmpty ? '이름 없는 문제' : exam.text.trim(),
        student.text.trim().isEmpty ? '이름 없음' : student.text.trim(),
        [for (final page in pages) page.original],
        keyId: keyId,
      ),
    );
    if (saved == null || !mounted) return;
    setState(() {
      pages.clear();
      shown = 0;
      student.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${saved.exam} / ${saved.student} / ${saved.attempt}회차 사진 ${saved.imagePaths.length}장을 저장했습니다.',
        ),
      ),
    );
  }

  Future<bool> confirmSend(int submissions, int photos) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            submissions > 1 ? '답안 $submissions건을 채점 전송할까요?' : '채점 전송할까요?',
          ),
          content: Text(
            '사진 $photos장을 외부 API로 전송합니다. 답안마다 요청을 한 번씩 보냅니다. 정답과 입력한 학생 이름은 전송하지 않으며, 사진에 적힌 이름은 이미지에 포함될 수 있습니다. 다시 전송하면 추가 비용이 발생할 수 있습니다.',
          ),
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

  Future<void> gradeOne(Submission s) async {
    if (!await confirmSend(1, s.imagePaths.length)) return;
    final c = widget.controller;
    await c.run('채점 전송 중 · 정답은 전송하지 않습니다', () => c.gradeSubmission(s.id));
    if (mounted && c.error == null) widget.onResult();
  }

  Future<void> gradeAll() async {
    final c = widget.controller, ready = c.readySubmissions;
    final photos = ready.fold<int>(0, (n, s) => n + s.imagePaths.length);
    if (!await confirmSend(ready.length, photos)) return;
    final graded = await c.run('채점 전송 중', c.gradeAllReady);
    if (graded != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('답안 $graded건을 채점했습니다.')));
    }
  }

  Future<void> delete(Submission s) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('저장한 답안을 삭제할까요?'),
        content: Text(
          '${s.exam} / ${s.student} / ${s.attempt}회차 사진 ${s.imagePaths.length}장을 기기에서 삭제합니다.',
        ),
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
    if (yes != true) return;
    final c = widget.controller;
    await c.run('저장한 답안 삭제 중', () => c.deleteSubmission(s.id));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    if (keyId != null && !c.keys.any((k) => k.id == keyId)) keyId = null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeading(
          'SAVE & GRADE',
          '답안 사진을 먼저 저장하세요',
          '저장할 때는 외부로 전송하지 않습니다. 답안지를 연결한 뒤 원할 때 채점을 전송합니다.',
        ),
        TwoColumns(
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('새 답안 저장', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 16),
                DropdownButtonFormField<String?>(
                  key: ValueKey('key-$keyId-${c.keys.length}'),
                  initialValue: keyId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: '답안지 (나중에 연결 가능)',
                  ),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('나중에 연결')),
                    ...c.keys.map(
                      (k) => DropdownMenuItem(
                        value: k.id,
                        child: Text(
                          '${k.name} · ${k.answers.length}문항',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: chooseKey,
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: exam,
                  decoration: InputDecoration(
                    labelText: '문제 이름',
                    helperText: '저장 폴더: 문제 / 학생 / 회차',
                    suffixIcon: c.examNames.isEmpty
                        ? null
                        : PopupMenuButton<String>(
                            icon: const Icon(Icons.arrow_drop_down),
                            tooltip: '이전 문제 이름 선택',
                            onSelected: (name) =>
                                setState(() => exam.text = name),
                            itemBuilder: (_) => [
                              for (final name in c.examNames)
                                PopupMenuItem(value: name, child: Text(name)),
                            ],
                          ),
                  ),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: student,
                  decoration: const InputDecoration(labelText: '학생 이름 / 식별자'),
                ),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => pick(false),
                      icon: const Icon(Icons.upload_file),
                      label: Text(pages.isEmpty ? '사진 선택 (여러 장 가능)' : '사진 추가'),
                    ),
                    if (Platform.isAndroid)
                      OutlinedButton.icon(
                        onPressed: () => pick(true),
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: Text(pages.isEmpty ? '카메라 촬영' : '페이지 촬영 추가'),
                      ),
                  ],
                ),
                const SizedBox(height: 24),
                const Text(
                  '문항 번호와 학생이 쓴 답안 전체가 보이게 촬영하세요. 답안지가 여러 장이면 페이지 순서대로 추가하세요(최대 $maxPages장). JPEG/PNG를 지원합니다.',
                ),
              ],
            ),
          ),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '저장할 사진 미리보기',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 16),
                if (pages.isEmpty)
                  const SizedBox(
                    height: 240,
                    child: Center(child: Text('사진을 선택하세요.')),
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
                      Expanded(
                        child: Text('${shown + 1} / ${pages.length}페이지'),
                      ),
                      IconButton(
                        onPressed: shown == 0
                            ? null
                            : () => movePage(shown, -1),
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
                            onTap: () => setState(() => shown = i),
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
                FilledButton(
                  onPressed: pages.isNotEmpty ? save : null,
                  child: Text(
                    pages.length > 1 ? '사진 ${pages.length}장 저장' : '답안 저장',
                  ),
                ),
              ],
            ),
          ),
        ),
        SavedSubmissions(
          controller: c,
          onGrade: gradeOne,
          onGradeAll: gradeAll,
          onDelete: delete,
          onResult: widget.onResult,
          onSettings: widget.onSettings,
        ),
      ],
    );
  }
}

/// Saved answers with their key link, status and grading actions.
class SavedSubmissions extends StatelessWidget {
  final AppController controller;
  final void Function(Submission) onGrade, onDelete;
  final VoidCallback onGradeAll, onResult, onSettings;
  const SavedSubmissions({
    required this.controller,
    required this.onGrade,
    required this.onGradeAll,
    required this.onDelete,
    required this.onResult,
    required this.onSettings,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final c = controller, ready = c.readySubmissions.length;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '저장된 답안 ${c.submissions.length}건',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              FilledButton(
                onPressed: ready > 0 && c.config != null ? onGradeAll : null,
                child: Text('연결된 답안 모두 채점 전송 ($ready건)'),
              ),
            ],
          ),
          if (c.config == null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Expanded(child: Text('채점 전송 전에 API 연결이 필요합니다.')),
                OutlinedButton(
                  onPressed: onSettings,
                  child: const Text('설정 열기'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (c.submissions.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('저장된 답안이 없습니다. 위에서 사진을 저장하세요.'),
            )
          else
            for (final s in c.submissions) ...[
              const Divider(),
              _SubmissionRow(
                controller: c,
                submission: s,
                onGrade: () => onGrade(s),
                onDelete: () => onDelete(s),
                onResult: onResult,
              ),
            ],
        ],
      ),
    );
  }
}

class _SubmissionRow extends StatelessWidget {
  final AppController controller;
  final Submission submission;
  final VoidCallback onGrade, onDelete, onResult;
  const _SubmissionRow({
    required this.controller,
    required this.submission,
    required this.onGrade,
    required this.onDelete,
    required this.onResult,
  });

  @override
  Widget build(BuildContext context) {
    final c = controller, s = submission;
    final key = c.keyFor(s);
    final result = c.results.where((r) => r.id == s.id).firstOrNull;
    final (status, color) = result != null
        ? ('채점 완료 · ${result.score.toStringAsFixed(0)}점', green)
        : s.error != null
        ? ('전송 실패', const Color(0xffad5547))
        : key == null
        ? ('답안지 미연결', const Color(0xff976422))
        : ('채점 대기', ink);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${s.exam} / ${s.student} / ${s.attempt}회차',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(status, style: TextStyle(color: color)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '사진 ${s.imagePaths.length}장 · ${s.savedAt.toLocal().toString().substring(0, 16)} 저장',
            style: const TextStyle(fontSize: 12),
          ),
          if (s.error != null && result == null) ...[
            const SizedBox(height: 4),
            Text(
              s.error!,
              style: const TextStyle(fontSize: 12, color: Color(0xffad5547)),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 260,
                child: DropdownButtonFormField<String?>(
                  key: ValueKey('link-${s.id}-${s.keyId}-${c.keys.length}'),
                  initialValue: key?.id,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: '연결할 답안지',
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('연결 안 함')),
                    ...c.keys.map(
                      (k) => DropdownMenuItem(
                        value: k.id,
                        child: Text(k.name, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ],
                  onChanged: (v) => c.run('답안지 연결 중', () => c.linkKey(s.id, v)),
                ),
              ),
              OutlinedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => OriginalViewer(s.imagePaths),
                ),
                child: const Text('사진 보기'),
              ),
              if (result != null)
                OutlinedButton(
                  onPressed: () {
                    c.current = result;
                    onResult();
                  },
                  child: const Text('결과 보기'),
                ),
              FilledButton(
                onPressed: key != null && c.config != null ? onGrade : null,
                child: Text(
                  result != null
                      ? '다시 채점'
                      : s.error != null
                      ? '다시 전송'
                      : '채점 전송',
                ),
              ),
              if (result == null)
                TextButton(onPressed: onDelete, child: const Text('삭제')),
            ],
          ),
        ],
      ),
    );
  }
}
