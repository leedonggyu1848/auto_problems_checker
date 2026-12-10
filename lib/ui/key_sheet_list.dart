import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../domain/grading_status.dart';
import '../domain/models.dart';
import 'key_review_dialog.dart';
import 'widgets.dart';

/// Saved answer-key pages waiting for extraction or review.
class KeySheetList extends StatelessWidget {
  final AppController controller;

  /// The sheet whose photos are open in the editor, if any.
  final String? editing;
  final void Function(KeySheet) onEdit;

  /// Opens the API settings from the notice shown while no API is connected.
  final VoidCallback? onSettings;
  const KeySheetList({
    required this.controller,
    required this.onEdit,
    this.onSettings,
    this.editing,
    super.key,
  });

  Future<bool> confirmSend(
    BuildContext context, {
    int photos = 0,
    int texts = 0,
  }) async =>
      await confirm(
        context,
        title: '정답 추출',
        body:
            '${[if (photos > 0) '사진 $photos장', if (texts > 0) '글자 $texts건'].join('과 ')}을 외부 API로 전송합니다.',
        action: '전송',
      ) ==
      true;

  Future<void> extract(BuildContext context, KeySheet sheet) async {
    if (!await confirmSend(
      context,
      photos: sheet.imagePaths.length,
      texts: sheet.text != null ? 1 : 0,
    )) {
      return;
    }
    await controller.run(
      '정답 추출 중',
      () => controller.extractSheet(sheet.id),
      stage: DiagnosticStage.extractKey,
    );
    if (!context.mounted || controller.error != null) return;
    final done = controller.keySheets
        .where((k) => k.id == sheet.id)
        .firstOrNull;
    if (done != null) await review(context, done);
  }

  Future<void> extractAll(BuildContext context) async {
    final waiting = controller.sheetsToExtract;
    final photos = waiting.fold<int>(0, (n, k) => n + k.imagePaths.length);
    final texts = waiting.where((k) => k.text != null).length;
    if (!await confirmSend(context, photos: photos, texts: texts)) return;
    final n = await controller.run(
      '정답 추출 중',
      controller.extractAllSheets,
      stage: DiagnosticStage.extractKey,
    );
    if (n != null && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$n건 추출 완료')));
    }
  }

  Future<void> review(BuildContext context, KeySheet sheet) => showDialog<void>(
    context: context,
    animationStyle: WorkspaceMotion.dialog(context),
    barrierDismissible: false,
    builder: (_) => KeyReviewDialog(controller: controller, sheet: sheet),
  );

  Future<void> delete(BuildContext context, KeySheet sheet) async {
    final yes = await confirm(
      context,
      title: sheet.text != null
          ? '${sheet.exam} 글자 삭제'
          : '${sheet.exam} 사진 ${sheet.imagePaths.length}장 삭제',
      body: sheet.items != null
          ? '추출한 내용과 검수 중인 수정도 함께 삭제합니다.'
          : sheet.text != null
          ? '저장된 글자를 삭제합니다.'
          : '저장된 사진을 삭제합니다.',
      action: '삭제',
      destructive: true,
    );
    if (!yes || !context.mounted) return;
    final ok = await controller.run('삭제 중', () async {
      await controller.deleteSheet(sheet.id);
      return true;
    }, stage: DiagnosticStage.deleteRecords);
    if (ok == true && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('삭제됨')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = controller, waiting = c.sheetsToExtract.length;
    if (c.keySheets.isEmpty) return const SizedBox.shrink();
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '저장된 정답지 ${c.keySheets.length}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (waiting > 0)
                FilledButton.icon(
                  onPressed: c.config == null
                      ? null
                      : () => extractAll(context),
                  icon: const Icon(Icons.send),
                  label: Text('모두 추출 $waiting'),
                ),
            ],
          ),
          if (c.config == null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: ApiMissingNotice(onSettings: onSettings),
            ),
          const SizedBox(height: 8),
          for (final k in c.keySheets) _sheetTile(k, context, c),
        ],
      ),
    );
  }

  Widget _sheetTile(KeySheet k, BuildContext context, AppController c) {
    final (icon, color, status) = k.items != null
        ? (Icons.fact_check_outlined, reviewColor, StatusLabel.keyReview)
        : k.error != null
        ? (Icons.error_outline, failureColor, '추출 실패')
        : (Icons.description_outlined, ink, '추출 대기');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      selected: k.id == editing,
      onTap: () => onEdit(k),
      leading: Tooltip(
        message: status,
        excludeFromSemantics: true,
        child: Icon(icon, color: color, semanticLabel: status),
      ),
      title: Text(k.exam),
      subtitle: _sheetSubtitle(k),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (k.items != null)
            FilledButton(
              onPressed: () => review(context, k),
              child: const Text('검수'),
            )
          else
            FilledButton(
              onPressed: c.config == null ? null : () => extract(context, k),
              child: Text(k.error != null ? '다시 추출' : '정답 추출'),
            ),
          PopupMenuButton<String>(
            popUpAnimationStyle: WorkspaceMotion.menu(context),
            tooltip: '더 보기',
            onSelected: (v) => switch (v) {
              'photos' => showDialog<void>(
                context: context,
                animationStyle: WorkspaceMotion.dialog(context),
                builder: (_) =>
                    OriginalViewer(k.imagePaths, exportName: '${k.exam}_답안지'),
              ),
              'edit' => onEdit(k),
              'again' => extract(context, k),
              'delete' => delete(context, k),
              _ => null,
            },
            itemBuilder: (_) => [
              if (k.text == null)
                const PopupMenuItem(value: 'photos', child: Text('사진 보기')),
              PopupMenuItem(
                value: 'edit',
                child: Text(k.text != null ? '글자 편집' : '사진 편집'),
              ),
              if (k.items != null && c.config != null)
                const PopupMenuItem(value: 'again', child: Text('다시 추출')),
              const PopupMenuItem(value: 'delete', child: Text('삭제')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sheetSubtitle(KeySheet k) {
    if (k.items case final items?) {
      return Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('${items.length}문항'),
          if (k.pendingReview > 0) _pendingReviewBadge(k.pendingReview),
        ],
      );
    }
    if (k.error case final error?) {
      return Text(
        error,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: failureColor),
      );
    }
    return Text(
      k.text != null ? '글자 ${k.text!.length}자' : '사진 ${k.imagePaths.length}장',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _pendingReviewBadge(int count) {
    final label = '${StatusLabel.uncertain} $count';
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: reviewBannerFill,
          border: Border.all(color: reviewBannerBorder),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.warning_amber_rounded,
              size: 14,
              color: reviewColor,
              semanticLabel: label,
            ),
            const SizedBox(width: 3),
            ExcludeSemantics(
              child: Text(
                '$count',
                style: const TextStyle(
                  color: reviewColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
