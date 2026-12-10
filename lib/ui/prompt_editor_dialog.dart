import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../data/prompts.dart';
import 'workspace_theme.dart';

/// Edits one model prompt. "저장" keeps the edit, "기본값으로 되돌리기" puts
/// the default text back in the editor, and closing with X or back while
/// the text changed asks before discarding.
class PromptEditorDialog extends StatefulWidget {
  final AppController controller;
  final PromptKind kind;
  const PromptEditorDialog({
    required this.controller,
    required this.kind,
    super.key,
  });
  @override
  State<PromptEditorDialog> createState() => _PromptEditorDialogState();
}

class _PromptEditorDialogState extends State<PromptEditorDialog> {
  late final String original = widget.controller.promptTemplate(widget.kind);
  late final text = TextEditingController(text: original);
  bool saving = false;

  bool get changed => text.text != original;
  String? get problem => validatePrompt(widget.kind, text.text);

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  void close() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || route.isCurrent) {
      Navigator.pop(context);
    } else {
      Navigator.removeRoute(context, route);
    }
  }

  Future<void> save() async {
    if (saving || problem != null) return;
    setState(() => saving = true);
    final ok = await widget.controller.run('프롬프트 저장 중', () async {
      await widget.controller.setPrompt(widget.kind, text.text);
      return true;
    }, stage: DiagnosticStage.savePrompt);
    if (!mounted) return;
    setState(() => saving = false);
    if (ok == true) close();
  }

  void restoreDefault() => setState(() {
    text.text = widget.kind.defaultTemplate;
  });

  Future<void> confirmClose() async {
    if (saving) return;
    final canSave = problem == null;
    final choice = await showDialog<bool>(
      context: context,
      animationStyle: WorkspaceMotion.dialog(context),
      builder: (context) => AlertDialog(
        title: const Text('변경 내용이 있습니다'),
        content: Text(
          canSave
              ? '고친 프롬프트를 저장하고 닫을까요?'
              : '프롬프트에 문제가 있어 저장할 수 없습니다. 버리고 닫을까요?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('계속 편집'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('버리고 닫기'),
          ),
          FilledButton(
            onPressed: canSave ? () => Navigator.pop(context, true) : null,
            child: const Text('저장하고 닫기'),
          ),
        ],
      ),
    );
    if (!mounted || saving) return;
    if (choice == true) await save();
    if (choice == false) close();
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    final error = problem;
    final theme = Theme.of(context);
    final isDefault = text.text == kind.defaultTemplate;
    return PopScope(
      canPop: !changed && !saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) confirmClose();
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: SizedBox(
          width: 900,
          height: 860,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${kind.label} 프롬프트',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      onPressed: saving
                          ? null
                          : () => Navigator.maybePop(context),
                      icon: const Icon(Icons.close),
                      tooltip: '닫기',
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Text(kind.description),
                    const SizedBox(height: 8),
                    if (kind.placeholders.isEmpty)
                      Text('자리표시자는 쓰지 않습니다.', style: theme.textTheme.bodySmall)
                    else
                      for (final e in kind.placeholders.entries)
                        Text(
                          '{{${e.key}}} ${e.value ? '(필수)' : '(선택)'}: '
                          '${placeholderHelp[e.key]}',
                          style: theme.textTheme.bodySmall,
                        ),
                    const SizedBox(height: 8),
                    Text(
                      '응답 JSON 형식(${kind == PromptKind.student ? 'ok · wrong' : 'items'})은 '
                      '앱이 결과를 읽는 형식입니다. 이 형식을 바꾸면 결과를 읽지 못합니다.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: text,
                      readOnly: saving,
                      minLines: 12,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      style: const TextStyle(fontSize: 13, height: 1.4),
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        errorText: error,
                        errorMaxLines: 3,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: saving || isDefault ? null : restoreDefault,
                      child: const Text('기본값으로 되돌리기'),
                    ),
                    FilledButton(
                      onPressed: saving || error != null ? null : save,
                      child: const Text('저장'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
