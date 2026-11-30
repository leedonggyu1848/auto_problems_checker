import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';

import '../app_controller.dart';
import '../data/vlm_provider.dart';
import 'widgets.dart';

class SettingsScreen extends StatefulWidget {
  final AppController controller;
  const SettingsScreen({required this.controller, super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final model = TextEditingController(), keyInput = TextEditingController();
  Vendor vendor = Vendor.gemini;
  bool visible = false;
  @override
  void initState() {
    super.initState();
    final c = widget.controller.config;
    if (c != null) {
      vendor = c.vendor;
      model.text = c.model;
    }
  }

  @override
  void dispose() {
    model.dispose();
    keyInput.dispose();
    super.dispose();
  }

  Future<void> connect() async {
    final c = widget.controller;
    if (model.text.trim().isEmpty || keyInput.text.trim().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('모델명과 API 키를 입력하세요.')));
      return;
    }
    final ok = await c.run('API 연결 확인 중', () async {
      await c.connect(
        ApiConfig(vendor, model.text.trim(), keyInput.text.trim()),
      );
      return true;
    });
    if (ok == true && mounted) {
      keyInput.clear();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('연결을 확인하고 보안 저장소에 저장했습니다.')));
    }
  }

  Future<void> importFile() async {
    final config = await widget.controller.run('설정 파일 읽는 중', () async {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json', 'env'],
      );
      if (file == null) return null;
      return widget.controller.settings.importText(
        utf8.decode(await file.readAsBytes()),
      );
    });
    if (config != null && mounted) {
      setState(() {
        vendor = config.vendor;
        model.text = config.model;
        keyInput.text = config.key;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Column(
      children: [
        const PageHeading(
          'PREFERENCES',
          '나의 API로 연결하기',
          '모델과 키는 직접 선택하고 관리합니다.',
        ),
        TwoColumns(
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<Vendor>(
                  initialValue: vendor,
                  key: ValueKey(vendor),
                  decoration: const InputDecoration(labelText: 'Provider'),
                  items: Vendor.values
                      .map(
                        (v) => DropdownMenuItem(value: v, child: Text(v.name)),
                      )
                      .toList(),
                  onChanged: c.settings.injected
                      ? null
                      : (v) => setState(() => vendor = v!),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: model,
                  decoration: const InputDecoration(labelText: 'Vision 모델 ID'),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: keyInput,
                  obscureText: !visible,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'API 키',
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => visible = !visible),
                      icon: Icon(
                        visible ? Icons.visibility_off : Icons.visibility,
                      ),
                      tooltip: '키 표시 전환',
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    FilledButton(
                      onPressed: c.settings.injected ? null : connect,
                      child: const Text('연결 확인 후 저장'),
                    ),
                    OutlinedButton(
                      onPressed: c.settings.injected ? null : importFile,
                      child: const Text('설정 파일 가져오기'),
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
                Text(
                  c.config == null ? '미연결' : '연결됨 · ${c.config!.vendor.name}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 16),
                Text(
                  c.settings.injected
                      ? '실행 시 주입된 설정 사용 중. 환경 변수 변경 후 다시 실행하세요.'
                      : 'API 키는 Keychain / Android 보안 저장소에 보관합니다.',
                ),
                const SizedBox(height: 16),
                const Text(
                  '검증에 실패한 키는 저장하지 않습니다. 모델 조회 성공은 이미지 입력 지원이나 잔여 쿼터를 보장하지 않습니다.',
                ),
                const SizedBox(height: 16),
                const Text(
                  'JSON: provider, model, api_key\n.env: LLM_PROVIDER, LLM_MODEL, LLM_API_KEY',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
