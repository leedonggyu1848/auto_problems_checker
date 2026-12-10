import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../domain/answer_key_draft.dart';
import '../domain/grading_status.dart';
import '../domain/models.dart';
import 'json_view.dart';
import 'reference_editor.dart';
import 'widgets.dart' show photoPreviewError, restoreArchivedPhotos;
import 'workspace_theme.dart';

/// Review of an extracted sheet: the photos or typed text beside the
/// editable reference.
/// "나중에 계속" keeps the edits; "저장" registers the answer key.
/// Closing with X or back while the JSON changed asks before discarding.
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
  late final String original = reference.text;
  bool confirmed = false;
  int page = 0;

  /// True while keeping or saving; closing and the buttons wait for it.
  bool saving = false;

  bool get changed => reference.text != original;

  /// Pops this dialog even when another route (such as the close
  /// confirmation) is above it.
  void close() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || route.isCurrent) {
      Navigator.pop(context);
    } else {
      Navigator.removeRoute(context, route);
    }
  }

  /// Runs [action] once at a time and closes the dialog when it succeeds.
  Future<void> _persist(String label, Future<void> Function() action) async {
    if (saving) return;
    setState(() => saving = true);
    final ok = await widget.controller.run(label, () async {
      await action();
      return true;
    }, stage: DiagnosticStage.saveReview);
    if (!mounted) return;
    setState(() => saving = false);
    if (ok == true) close();
  }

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
    await _persist(
      '검수 내용 저장 중',
      () => widget.controller.updateSheetItems(widget.sheet!.id, e.items),
    );
  }

  Future<void> save() async {
    final items = edited.items;
    await _persist('정답지 저장 중', () async {
      if (widget.answerKey case final key?) {
        await widget.controller.updateKeyItems(key.id, items);
      } else {
        await widget.controller.confirmSheet(widget.sheet!.id, items);
      }
    });
  }

  /// Asks what to do with unsaved edits when closed by X or back.
  Future<void> confirmClose() async {
    if (saving) return;
    final e = edited;
    final canKeep = e.error == null;
    final registered = widget.answerKey != null;
    final canSave =
        canKeep && e.items.isNotEmpty && !e.items.any((i) => i.needsReview);
    final choice = await showDialog<_Close>(
      context: context,
      animationStyle: WorkspaceMotion.dialog(context),
      builder: (context) => AlertDialog(
        title: const Text('변경 내용이 있습니다'),
        content: Text(
          registered
              ? canSave
                    ? '저장하지 않은 JSON 수정 내용을 저장하고 닫을까요?'
                    : 'JSON 오류나 ${StatusLabel.uncertain} 문항이 있어 저장할 수 없습니다. 버리고 닫을까요?'
              : canKeep
              ? '고친 내용을 보관하고 닫을까요?'
              : 'JSON 오류가 있어 보관할 수 없습니다. 버리고 닫을까요?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, _Close.edit),
            child: const Text('계속 편집'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, _Close.discard),
            child: const Text('버리고 닫기'),
          ),
          if (registered)
            FilledButton(
              onPressed: canSave
                  ? () => Navigator.pop(context, _Close.save)
                  : null,
              child: const Text('저장하고 닫기'),
            )
          else
            FilledButton(
              onPressed: canKeep
                  ? () => Navigator.pop(context, _Close.keep)
                  : null,
              child: const Text('보관하고 닫기'),
            ),
        ],
      ),
    );
    if (!mounted || saving) return;
    switch (choice) {
      case _Close.keep:
        await keep();
      case _Close.save:
        await save();
      case _Close.discard:
        close();
      case _Close.edit || null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = edited;
    final pending = e.error != null
        ? 1
        : e.items.where((i) => i.needsReview).length;
    final paths = widget.answerKey?.imagePaths ?? widget.sheet!.imagePaths;
    final source = widget.sheet?.text;
    final Widget photo = source != null
        ? DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: Theme.of(context).dividerColor),
              borderRadius: BorderRadius.circular(8),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: SelectableText(source),
            ),
          )
        : paths.isEmpty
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
                child: widget.controller.archive.stored(paths[page])
                    ? Center(
                        child: TextButton(
                          onPressed: () async {
                            await restoreArchivedPhotos(
                              context,
                              widget.controller,
                              paths,
                              closeEditor: () async {
                                final route = ModalRoute.of(context)!;
                                if (changed) {
                                  await confirmClose();
                                } else {
                                  close();
                                }
                                return !route.isCurrent;
                              },
                            );
                            if (mounted) setState(() {});
                          },
                          child: const Text('Drive에 보관됨 · 내려받기'),
                        ),
                      )
                    : InteractiveViewer(
                        key: ValueKey(page),
                        maxScale: 6,
                        child: Image.file(
                          File(paths[page]),
                          errorBuilder: (_, error, _) => photoPreviewError(
                            error,
                            const Center(child: Text('사진을 열 수 없습니다.')),
                            trace: widget.controller.diagnosticTrace,
                          ),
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
        readOnly: saving,
      ),
    );
    return PopScope(
      canPop: !changed && !saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) confirmClose();
      },
      child: Dialog(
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
              _reviewContent(paths.isNotEmpty || source != null, editor, photo),
              const Divider(height: 1),
              _reviewActions(pending, e, context),
            ],
          ),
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
          onChanged: pending > 0 || saving
              ? null
              : (v) => setState(() => confirmed = v!),
          title: const Text(StatusLabel.keyConfirmed),
          subtitle: pending > 0
              ? Text(
                  e.error != null
                      ? 'JSON 오류를 수정하면 확인할 수 있습니다.'
                      : '${StatusLabel.uncertain} $pending개 문항을 먼저 검토하세요.',
                )
              : null,
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            spacing: 12,
            children: [
              OutlinedButton(
                onPressed: saving
                    ? null
                    : widget.answerKey != null
                    ? () => Navigator.pop(context)
                    : e.error == null
                    ? keep
                    : null,
                child: Text(widget.answerKey != null ? '취소' : '나중에 계속'),
              ),
              FilledButton(
                onPressed: confirmed && pending == 0 && !saving ? save : null,
                child: const Text('저장'),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget _reviewContent(
    bool hasSource,
    SingleChildScrollView editor,
    Widget photo,
  ) => Expanded(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (_, box) => !hasSource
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

enum _Close { keep, save, discard, edit }
