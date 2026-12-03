import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';

import '../app_controller.dart';
import '../data/local_store.dart';
import 'widgets.dart';

/// Upper bound on photos per student, keeping one request within provider
/// image and payload limits.
const maxPages = 10;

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
  final student = TextEditingController();
  String? keyId;

  /// Pages in send order: original bytes are stored, prepared bytes preview
  /// exactly what is uploaded.
  final pages = <({Uint8List original, Uint8List prepared})>[];
  var shown = 0;
  bool consent = false;
  @override
  void dispose() {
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
        throw const FormatException('답안 사진은 학생당 최대 $maxPages장까지 보낼 수 있습니다.');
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
        consent = false;
      });
    }
  }

  void removePage(int index) => setState(() {
    pages.removeAt(index);
    if (shown >= pages.length) shown = pages.isEmpty ? 0 : pages.length - 1;
    consent = false;
  });

  void movePage(int index, int offset) => setState(() {
    final page = pages.removeAt(index);
    pages.insert(index + offset, page);
    shown = index + offset;
    consent = false;
  });

  Future<void> start() async {
    final c = widget.controller;
    final key = c.keys.firstWhere(
      (k) => k.id == (keyId ?? c.selectedKeyId ?? c.keys.first.id),
    );
    await c.run(
      '학생 답안 판독 중 · 정답은 전송하지 않습니다',
      () => c.startGrade(
        key,
        student.text.trim().isEmpty ? '이름 없음' : student.text.trim(),
        [for (final page in pages) page.original],
      ),
    );
    if (mounted && c.error == null) widget.onResult();
  }

  Future<void> retry() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('보관한 사진으로 재시도할까요?'),
        content: const Text('API를 다시 호출합니다. 이전 요청이 처리됐다면 추가 비용이 발생할 수 있습니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('재시도'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await widget.controller.run('보관된 답안 재시도 중', widget.controller.retry);
    if (mounted && widget.controller.error == null) widget.onResult();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final selected =
        keyId ?? c.selectedKeyId ?? (c.keys.isEmpty ? null : c.keys.first.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeading(
          'NEW GRADING',
          '다음 답안지를 준비해주세요',
          '전체 사진을 확인하고 한 번의 판독으로 채점합니다.',
        ),
        if (c.pending != null)
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('완료하지 못한 채점 사진을 보관하고 있습니다.'),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  children: [
                    FilledButton(
                      onPressed: retry,
                      child: const Text('보관한 사진으로 재시도'),
                    ),
                    TextButton(
                      onPressed: () => c.run('보관 작업 정리 중', c.discardPending),
                      child: const Text('보관 작업 닫기'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (c.config == null)
          Panel(
            child: Row(
              children: [
                const Expanded(child: Text('판독 전에 API 연결이 필요합니다.')),
                OutlinedButton(
                  onPressed: widget.onSettings,
                  child: const Text('설정 열기'),
                ),
              ],
            ),
          ),
        TwoColumns(
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (c.keys.isEmpty)
                  const Text('먼저 답안지를 등록하세요.')
                else
                  DropdownButtonFormField<String>(
                    initialValue: selected,
                    decoration: const InputDecoration(labelText: '답안지 선택'),
                    items: c.keys
                        .map(
                          (k) => DropdownMenuItem(
                            value: k.id,
                            child: Text(
                              '${k.name} · ${k.answers.length}문항',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setState(() => keyId = v),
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
                  '문항 번호와 학생이 쓴 답안 전체가 보이게 촬영하세요. 답안지가 여러 장이면 페이지 순서대로 추가하세요(최대 $maxPages장). JPEG/PNG를 지원합니다. 문항별 자동 크롭은 사용하지 않습니다.',
                ),
              ],
            ),
          ),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '전송 사진 미리보기',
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
                const SizedBox(height: 16),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: consent,
                  onChanged: pages.isEmpty
                      ? null
                      : (v) => setState(() => consent = v!),
                  title: Text(
                    pages.length > 1
                        ? '전체 답안이 보이며, 이 사진 ${pages.length}장을 외부 API에 전송하는 것을 확인했습니다.'
                        : '전체 답안이 보이며, 이 사진을 외부 API에 전송하는 것을 확인했습니다.',
                  ),
                ),
                const Text(
                  '정답 데이터와 입력한 학생 이름은 전송하지 않습니다. 사진에 적힌 이름은 이미지에 포함될 수 있습니다.',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 18),
                FilledButton(
                  onPressed:
                      pages.isNotEmpty &&
                          consent &&
                          selected != null &&
                          c.config != null &&
                          c.pending == null
                      ? start
                      : null,
                  child: const Text('사진 전송 · 채점 시작'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
