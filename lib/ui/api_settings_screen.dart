import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../data/vlm_provider.dart';
import 'widgets.dart';

class ApiSettingsScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback onBack;
  const ApiSettingsScreen({
    required this.controller,
    required this.onBack,
    super.key,
  });
  @override
  State<ApiSettingsScreen> createState() => _ApiSettingsScreenState();
}

class _ApiSettingsScreenState extends State<ApiSettingsScreen> {
  final keyInput = TextEditingController();
  Vendor vendor = Vendor.gemini;
  String? selected;
  List<ModelChoice> models = [];
  bool visible = false, loaded = false;

  /// Whether the config file format help under the import button is open.
  bool showFileHelp = false;
  static const configFileHelp =
      'JSON 파일: provider, model, api_key 항목\n'
      '.env 파일: LLM_PROVIDER, LLM_MODEL, LLM_API_KEY 항목\n'
      'provider에는 gemini, openai, claude 중 하나를 적습니다.';

  /// Reasoning levels the selected model accepted when probed.
  List<ReasoningOption> reasoningOptions = [ReasoningOption.auto];
  ReasoningOption reasoning = ReasoningOption.auto;
  bool reasoningChecked = false;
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
      if (c.reasoning != null) {
        reasoning = c.reasoning!;
        reasoningOptions = [ReasoningOption.auto, reasoning];
      }
    }
  }

  void resetReasoning() {
    reasoningOptions = [ReasoningOption.auto];
    reasoning = ReasoningOption.auto;
    reasoningChecked = false;
  }

  Future<void> checkReasoning() async {
    if (selected == null || effectiveKey.isEmpty) return;
    final options = await widget.controller.run(
      '추론 수준 확인 중',
      () => widget.controller.provider.probeReasoning(
        ApiConfig(vendor, selected!, effectiveKey),
      ),
      stage: DiagnosticStage.probeReasoning,
    );
    if (!mounted || options == null) return;
    setState(() {
      reasoningOptions = options;
      reasoning = options.contains(reasoning)
          ? reasoning
          : ReasoningOption.auto;
      reasoningChecked = true;
    });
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
    resetReasoning();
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
      stage: DiagnosticStage.loadModelOptions,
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
        ApiConfig(
          vendor,
          selected!,
          effectiveKey,
          reasoning: reasoning == ReasoningOption.auto ? null : reasoning,
        ),
      );
      return true;
    }, stage: DiagnosticStage.connectApi);
    if (ok == true && mounted) {
      keyInput.clear();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('저장됨')));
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
    }, stage: DiagnosticStage.importApiSettings);
    if (config != null && mounted) {
      setState(() {
        vendor = config.vendor;
        selected = config.model;
        keyInput.text = config.key;
        models = [];
        loaded = false;
        resetReasoning();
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
        PageHeading(
          'API 설정',
          leading: Tooltip(
            message: '뒤로',
            excludeFromSemantics: true,
            child: IconButton(
              onPressed: c.busy ? null : widget.onBack,
              icon: const Icon(Icons.arrow_back, semanticLabel: '뒤로'),
            ),
          ),
        ),
        TwoColumns(
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<Vendor>(
                  initialValue: vendor,
                  key: ValueKey(vendor),
                  decoration: const InputDecoration(labelText: 'AI 서비스'),
                  items: Vendor.values
                      .map(
                        (v) => DropdownMenuItem(value: v, child: Text(v.label)),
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
                _modelSelector(locked),
                if (loaded && models.isEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('조회된 모델 없음'),
                ],
                const SizedBox(height: 18),
                _connectionActions(locked),
                if (reasoningChecked && reasoningOptions.length == 1) ...[
                  const SizedBox(height: 8),
                  const Text('이 모델은 추론 수준 설정을 받지 않습니다.'),
                ],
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
                    Tooltip(
                      message: configFileHelp,
                      child: OutlinedButton(
                        onPressed: locked ? null : importFile,
                        child: const Text('설정 파일 가져오기'),
                      ),
                    ),
                    IconButton(
                      onPressed: () =>
                          setState(() => showFileHelp = !showFileHelp),
                      icon: const Icon(Icons.help_outline),
                      tooltip: '설정 파일 형식',
                    ),
                  ],
                ),
                if (showFileHelp) ...[
                  const SizedBox(height: 8),
                  const Text(configFileHelp),
                ],
              ],
            ),
          ),
          _connectionStatus(c, context, locked),
        ),
      ],
    );
  }

  Widget _connectionActions(bool locked) => Wrap(
    spacing: 12,
    runSpacing: 12,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SizedBox(
        width: 220,
        child: DropdownButtonFormField<ReasoningOption>(
          key: ValueKey(
            'reasoning:${reasoning.id}:${reasoningOptions.map((o) => o.id).join(',')}',
          ),
          initialValue: reasoning,
          isExpanded: true,
          decoration: const InputDecoration(labelText: '추론 수준'),
          items: [
            for (final o in reasoningOptions)
              DropdownMenuItem(value: o, child: Text(o.label)),
          ],
          onChanged: locked || reasoningOptions.length < 2
              ? null
              : (v) => setState(() => reasoning = v!),
        ),
      ),
      OutlinedButton.icon(
        onPressed: locked || selected == null || effectiveKey.isEmpty
            ? null
            : checkReasoning,
        icon: const Icon(Icons.tune),
        label: const Text('추론 수준 확인'),
      ),
    ],
  );
  Widget _modelSelector(bool locked) => DropdownButtonFormField<String>(
    key: ValueKey(
      '${vendor.name}:$selected:${models.map((m) => m.id).join(',')}',
    ),
    initialValue: selected,
    isExpanded: true,
    menuMaxHeight: 360,
    decoration: const InputDecoration(labelText: '모델 선택'),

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
        : (v) => setState(() {
            if (v != selected) resetReasoning();
            selected = v;
          }),
  );
  Widget _connectionStatus(
    AppController c,
    BuildContext context,
    bool locked,
  ) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          c.config == null ? '미연결' : '연결됨 · ${c.config!.vendor.label}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (c.config != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '현재 모델: ${c.config!.model}\n'
              '추론 수준: ${c.config!.reasoning?.label ?? ReasoningOption.auto.label}',
            ),
          ),
        if (locked) ...[
          const SizedBox(height: 16),
          const Text('실행 환경 변수 설정 사용 중'),
        ],
      ],
    ),
  );
}
