import 'dart:typed_data';
import 'dart:io';

import 'package:image_picker/image_picker.dart';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/local_store.dart';
import '../domain/grading_engine.dart';
import 'widgets.dart';

class KeyScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback onGrade;
  const KeyScreen({required this.controller, required this.onGrade, super.key});
  @override
  State<KeyScreen> createState() => _KeyScreenState();
}

class _KeyScreenState extends State<KeyScreen> {
  final name = TextEditingController(), answers = TextEditingController();
  Uint8List? photo;
  bool confirmed = false;
  @override
  void dispose() {
    name.dispose();
    answers.dispose();
    super.dispose();
  }

  Future<void> pick([bool camera = false]) async {
    final bytes = await widget.controller.run('정답지 사진 준비 중', () async {
      if (camera) {
        final captured = await ImagePicker().pickImage(
          source: ImageSource.camera,
        );
        return captured == null
            ? null
            : prepareImage(await captured.readAsBytes());
      }
      final files = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png'],
      );
      if (files == null) return null;
      return prepareImage(await files.readAsBytes());
    });
    if (bytes != null && mounted) {
      setState(() {
        photo = bytes;
        confirmed = false;
      });
    }
  }

  Future<void> extract() async {
    final text = await widget.controller.run(
      '사진에서 명시된 정답 추출 중',
      () => widget.controller.extractKey(photo!),
    );
    if (text != null && mounted) {
      setState(() {
        answers.text = text;
        confirmed = false;
      });
    }
  }

  Future<void> save() async {
    final ok = await widget.controller.run('정답지 저장 중', () async {
      if (name.text.trim().isEmpty) {
        throw const FormatException('시험지 이름을 입력하세요.');
      }
      final parsed = parseAnswerKey(answers.text);
      await widget.controller.addKey(name.text.trim(), parsed);
      return true;
    });
    if (ok == true && mounted) {
      setState(() {
        name.clear();
        answers.clear();
        photo = null;
        confirmed = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const PageHeading(
        'ANSWER LIBRARY',
        '정답을 한 번만 등록하세요',
        '사진에서 읽은 정답을 텍스트로 확인한 뒤 저장합니다.',
      ),
      TwoColumns(
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: '시험지 이름'),
              ),
              const SizedBox(height: 18),
              OutlinedButton.icon(
                onPressed: pick,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('정답지 사진 가져오기'),
              ),
              if (Platform.isAndroid)
                OutlinedButton.icon(
                  onPressed: () => pick(true),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('정답지 촬영'),
                ),
              if (photo != null) ...[
                const SizedBox(height: 16),
                SizedBox(
                  height: 240,
                  child: InteractiveViewer(
                    maxScale: 5,
                    child: Image.memory(photo!),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  '문제·보기·해설이 섞여 있어도 사진에 명시된 정답만 추출합니다. 전송 후 아래 텍스트를 확인하세요.',
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: extract,
                  child: const Text('사진 전송 · 정답 추출'),
                ),
              ],
              const SizedBox(height: 20),
              TextField(
                controller: answers,
                minLines: 7,
                maxLines: 16,
                decoration: const InputDecoration(
                  labelText: '문항 번호,정답',
                  hintText: '1,apple\n2,necessary\n3,environment',
                  helperText: '직접 입력 가능 · ?는 원본을 보고 수정하세요.',
                ),
                onChanged: (_) => setState(() => confirmed = false),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: confirmed,
                onChanged: (v) => setState(() => confirmed = v!),
                title: const Text('사진의 문항 번호와 정답 텍스트를 모두 확인했습니다.'),
              ),
              FilledButton(
                onPressed: confirmed ? save : null,
                child: const Text('확인한 정답지 저장'),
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
                  child: Text('아직 등록한 답안지가 없습니다. 사진이나 텍스트로 등록하세요.'),
                ),
              for (final k in widget.controller.keys)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(k.name),
                  subtitle: Text('${k.answers.length}문항 · 확인 완료'),
                  trailing: OutlinedButton(
                    onPressed: () {
                      widget.controller.selectedKeyId = k.id;
                      widget.onGrade();
                    },
                    child: const Text('채점'),
                  ),
                ),
              const Divider(),
              const Text(
                '복잡한 사진은 번호 연결과 누락을 꼭 확인하세요. 정답이 보이지 않는 문항은 추측하지 않고 ?로 남깁니다.',
              ),
            ],
          ),
        ),
      ),
    ],
  );
}
