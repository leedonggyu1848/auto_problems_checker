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
  final keyInput = TextEditingController();
  Vendor vendor = Vendor.gemini;
  String? selected;
  List<ModelChoice> models = [];
  bool visible = false, loaded = false;
  String get effectiveKey {
    if (keyInput.text.trim().isNotEmpty) return keyInput.text.trim();
    final saved = widget.controller.config;
    return saved?.vendor == vendor ? saved!.key : '';
  }

  @override
  void initState() {
    super.initState();
    final c = widget.controller.config;
    if (c != null) {
      vendor = c.vendor;
      selected = c.model;
      models = [ModelChoice(c.model, c.model)];
    }
  }

  @override
  void dispose() {
    keyInput.dispose();
    super.dispose();
  }

  void invalidate() {
    selected = null;
    models = [];
    loaded = false;
  }

  Future<void> loadModels() async {
    if (effectiveKey.isEmpty) return;
    final previous = selected;
    setState(() {
      models = [];
      selected = null;
      loaded = false;
    });
    final choices = await widget.controller.run(
      '모델 목록 불러오는 중',
      () => widget.controller.provider.listModels(vendor, effectiveKey),
    );
    if (!mounted || choices == null) return;
    setState(() {
      models = choices;
      selected = choices.any((m) => m.id == previous) ? previous : null;
      loaded = true;
    });
  }

  Future<void> connect() async {
    if (!loaded || selected == null || effectiveKey.isEmpty) return;
    final ok = await widget.controller.run('API 연결 확인 중', () async {
      await widget.controller.connect(
        ApiConfig(vendor, selected!, effectiveKey),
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
        selected = config.model;
        keyInput.text = config.key;
        models = [];
        loaded = false;
      });
      await loadModels();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final locked = c.settings.injected;
    return Column(
      children: [
        const PageHeading(
          'PREFERENCES',
          '나의 API로 연결하기',
          'Provider와 키를 준비하고 목록에서 모델을 선택하세요.',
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
                  onChanged: locked
                      ? null
                      : (v) => setState(() {
                          vendor = v!;
                          keyInput.clear();
                          invalidate();
                        }),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: keyInput,
                  readOnly: locked,
                  obscureText: !visible,
                  enableSuggestions: false,
                  autocorrect: false,
                  onChanged: (_) => setState(invalidate),
                  decoration: InputDecoration(
                    labelText: 'API 키',
                    helperText: c.config?.vendor == vendor
                        ? '비워두면 저장된 키를 사용합니다.'
                        : null,
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => visible = !visible),
                      icon: Icon(
                        visible ? Icons.visibility_off : Icons.visibility,
                      ),
                      tooltip: '키 표시 전환',
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                OutlinedButton.icon(
                  onPressed: locked || effectiveKey.isEmpty ? null : loadModels,
                  icon: const Icon(Icons.refresh),
                  label: const Text('모델 목록 불러오기'),
                ),
                const SizedBox(height: 18),
                DropdownButtonFormField<String>(
                  key: ValueKey(
                    '${vendor.name}:$selected:${models.map((m) => m.id).join(',')}',
                  ),
                  initialValue: selected,
                  isExpanded: true,
                  menuMaxHeight: 360,
                  decoration: const InputDecoration(labelText: '모델 선택'),
                  hint: Text(loaded ? '사용할 모델을 선택하세요' : '먼저 모델 목록을 불러오세요'),
                  items: models
                      .map(
                        (m) => DropdownMenuItem(
                          value: m.id,
                          child: Text(
                            m.label == m.id ? m.id : '${m.label} · ${m.id}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: locked || !loaded || models.isEmpty
                      ? null
                      : (v) => setState(() => selected = v),
                ),
                const SizedBox(height: 12),
                Text(
                  loaded
                      ? (models.isEmpty
                            ? '조회된 모델이 없습니다. 키와 모델 접근 권한을 확인하세요.'
                            : '${models.length}개 모델을 불러왔습니다.')
                      : '키를 입력하고 목록을 불러오세요. 새 키는 저장 전에 검증합니다.',
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    FilledButton(
                      onPressed: locked || !loaded || selected == null
                          ? null
                          : connect,
                      child: const Text('연결 확인 후 저장'),
                    ),
                    OutlinedButton(
                      onPressed: locked ? null : importFile,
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
                if (c.config != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('현재 모델: ${c.config!.model}'),
                  ),
                const SizedBox(height: 16),
                Text(
                  locked
                      ? '실행 시 주입된 설정 사용 중. 환경 변수 변경 후 다시 실행하세요.'
                      : 'API 키는 Keychain / Android 보안 저장소에 보관합니다.',
                ),
                const SizedBox(height: 16),
                const Text(
                  'Provider가 반환한 모델 목록을 표시합니다. 일부 API는 이미지 지원 정보를 제공하지 않으므로 목록 조회만으로 이미지 입력 지원이나 잔여 쿼터를 보장하지 않습니다.',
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
