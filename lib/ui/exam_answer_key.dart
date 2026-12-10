import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../domain/models.dart';
import 'workspace_theme.dart';

/// Shows the key used for this exam beside its primary action.
class ExamAnswerKeyActions extends StatelessWidget {
  const ExamAnswerKeyActions({
    super.key,
    required this.controller,
    required this.exam,
    required this.readyCount,
    required this.onGrade,
  });

  final AppController controller;
  final String exam;
  final int readyCount;
  final VoidCallback? onGrade;

  @override
  Widget build(BuildContext context) {
    final linked = controller.keyForExam(exam);
    final label = switch (linked) {
      null => '답안지 미연결',
      AnswerKey(:final name, :final items) when name == exam =>
        '답안지 연결됨 · ${items.length}문항',
      AnswerKey(:final name, :final items) => '답안지 · $name · ${items.length}문항',
    };
    final text = Text(
      label,
      style: Theme.of(context).textTheme.bodySmall,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    final description = linked == null
        ? text
        : Semantics(
            button: true,
            onTap: () => _choose(context, linked),
            label: '답안지 변경, ${linked.name}, ${linked.items.length}문항',
            excludeSemantics: true,
            child: InkWell(
              onTap: () => _choose(context, linked),
              borderRadius: BorderRadius.circular(8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    Flexible(child: text),
                    const SizedBox(width: 2),
                    const Icon(Icons.chevron_right, size: 18, color: mutedInk),
                  ],
                ),
              ),
            ),
          );
    final action = FilledButton(
      onPressed: linked == null ? () => _choose(context, null) : onGrade,
      child: Text(linked == null ? '답안지 연결' : '$readyCount건 채점'),
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < MediaQuery.textScalerOf(context).scale(230)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              description,
              const SizedBox(height: 4),
              Align(alignment: AlignmentDirectional.centerStart, child: action),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: description),
            const SizedBox(width: 8),
            action,
          ],
        );
      },
    );
  }

  Future<void> _choose(BuildContext context, AnswerKey? linked) async {
    // Dismissing returns null. An explicit unlink returns a record with a null ID.
    final choice = await showModalBottomSheet<({String? id})>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: background,
      constraints: BoxConstraints(
        maxWidth: 560,
        maxHeight: MediaQuery.sizeOf(context).height * .8,
      ),
      sheetAnimationStyle: WorkspaceMotion.dialog(context),
      builder: (sheet) {
        final keys = controller.keys;
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(24, 0, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          '답안지 선택',
                          style: Theme.of(sheet).textTheme.titleLarge,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '닫기',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(sheet),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: keys.isEmpty ? 1 : keys.length,
                  itemBuilder: (_, i) {
                    if (keys.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.fromLTRB(24, 8, 24, 24),
                        child: Text('답안지 탭에서 먼저 답안지를 등록하세요.'),
                      );
                    }
                    final key = keys[i];
                    final selected = linked?.id == key.id;
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 24,
                      ),
                      selected: selected,
                      title: Text(key.name),
                      subtitle: Text('${key.items.length}문항'),
                      trailing: selected
                          ? const Icon(Icons.check, color: green)
                          : null,
                      onTap: () => Navigator.pop(sheet, (id: key.id)),
                    );
                  },
                ),
              ),
              if (linked != null) ...[
                const Divider(height: 1),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  leading: const Icon(Icons.link_off, color: mutedInk),
                  title: const Text('연결 해제'),
                  onTap: () => Navigator.pop<({String? id})>(sheet, (id: null)),
                ),
              ],
            ],
          ),
        );
      },
    );
    if (!context.mounted || choice == null || choice.id == linked?.id) return;
    await controller.run(
      '답안지 연결 중',
      () => controller.linkExamKey(exam, choice.id),
      stage: DiagnosticStage.linkKey,
    );
  }
}
