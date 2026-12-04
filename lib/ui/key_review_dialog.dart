import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../domain/answer_key_draft.dart';
import '../domain/models.dart';
import 'json_view.dart';

import 'reference_editor.dart';

/// Review of an extracted sheet: the photos beside the editable reference.
/// "나중에 계속" keeps the edits; "저장" registers the answer key.
class KeyReviewDialog extends StatefulWidget {
  final AppController controller;
  final KeySheet? sheet;
  final AnswerKey? answerKey;
  const KeyReviewDialog({
    required this.controller,
    required this.sheet,
    super.key,
  }) : answerKey = null;
  const KeyReviewDialog.registered({
    required this.controller,
    required AnswerKey this.answerKey,
    super.key,
  }) : sheet = null;
  @override
  State<KeyReviewDialog> createState() => _KeyReviewDialogState();
}

class _KeyReviewDialogState extends State<KeyReviewDialog> {
  late final reference = JsonEditingController(
    text: referenceJson(
      widget.answerKey?.items ?? widget.sheet?.items ?? const [],
    ),
  );
  bool confirmed = false;
  int page = 0;

  @override
  void dispose() {
    reference.dispose();
    super.dispose();
  }

  ({List<KeyItem> items, String? error}) get edited {
    try {
      return (items: parseReferenceJson(reference.text), error: null);
    } on FormatException catch (e) {
      return (items: const <KeyItem>[], error: e.message);
    }
  }

  Future<void> keep() async {
    final e = edited;
    if (e.error != null) return;
    final ok = await widget.controller.run('검수 내용 저장 중', () async {
      await widget.controller.updateSheetItems(widget.sheet!.id, e.items);
      return true;
    });
    if (ok == true && mounted) Navigator.pop(context);
  }

  Future<void> save() async {
    final ok = await widget.controller.run('정답지 저장 중', () async {
      if (widget.answerKey case final key?) {
        await widget.controller.updateKeyItems(key.id, edited.items);
      } else {
        await widget.controller.confirmSheet(widget.sheet!.id, edited.items);
      }
      return true;
    });
    if (ok == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final e = edited;
    final pending = e.error != null
        ? 1
        : e.items.where((i) => i.needsReview).length;
    final paths = widget.answerKey?.imagePaths ?? widget.sheet!.imagePaths;
    final photo = paths.isEmpty
        ? const SizedBox.shrink()
        : Column(
            children: [
              if (paths.length > 1)
                Wrap(
                  spacing: 8,
                  children: [
                    for (var i = 0; i < paths.length; i++)
                      ChoiceChip(
                        label: Text('${i + 1}페이지'),
                        selected: page == i,
                        onSelected: (_) => setState(() => page = i),
                      ),
                  ],
                ),
              Expanded(
                child: InteractiveViewer(
                  key: ValueKey(page),
                  maxScale: 6,
                  child: Image.file(
                    File(paths[page]),
                    errorBuilder: (_, _, _) =>
                        const Center(child: Text('사진을 열 수 없습니다.')),
                  ),
                ),
              ),
            ],
          );
    final editor = SingleChildScrollView(
      child: ReferenceEditor(
        controller: reference,
        result: e,
        onChanged: () => setState(() => confirmed = false),
      ),
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 1200,
        height: 860,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${widget.answerKey?.name ?? widget.sheet!.exam} ${widget.answerKey != null ? 'JSON 수정' : '검수'}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                    tooltip: '닫기',
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            _reviewContent(paths, editor, photo),
            const Divider(height: 1),
            _reviewActions(pending, e, context),
          ],
        ),
      ),
    );
  }

  Widget _reviewActions(
    int pending,
    ({String? error, List<KeyItem> items}) e,
    BuildContext context,
  ) => Padding(
    padding: const EdgeInsets.all(12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: confirmed,
          onChanged: pending > 0 ? null : (v) => setState(() => confirmed = v!),
          title: const Text('정답 확인 완료'),
          subtitle: pending > 0
              ? Text(
                  e.error != null
                      ? 'JSON 오류를 수정하면 확인할 수 있습니다.'
                      : '확인 필요 $pending개 문항을 먼저 검토하세요.',
                )
              : null,
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            spacing: 12,
            children: [
              OutlinedButton(
                onPressed: widget.answerKey != null
                    ? () => Navigator.pop(context)
                    : e.error == null
                    ? keep
                    : null,
                child: Text(widget.answerKey != null ? '취소' : '나중에 계속'),
              ),
              FilledButton(
                onPressed: confirmed && pending == 0 ? save : null,
                child: const Text('저장'),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget _reviewContent(
    List<String> paths,
    SingleChildScrollView editor,
    RenderObjectWidget photo,
  ) => Expanded(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (_, box) => paths.isEmpty
            ? editor
            : box.maxWidth >= 800
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: photo),
                  const SizedBox(width: 16),
                  Expanded(child: editor),
                ],
              )
            : Column(
                children: [
                  SizedBox(height: box.maxHeight * 0.35, child: photo),
                  const SizedBox(height: 12),
                  Expanded(child: editor),
                ],
              ),
      ),
    ),
  );
}
