import 'package:material_ui/material_ui.dart';

import 'widgets.dart';

import '../domain/grading_status.dart';
import '../domain/models.dart';
import 'json_view.dart';

/// Review of an extracted reference: questions with a review note are listed
/// first with the reason, and the person fixes them in the JSON below.
class ReferenceEditor extends StatelessWidget {
  final JsonEditingController controller;
  final ({List<KeyItem> items, String? error}) result;
  final VoidCallback onChanged;

  /// Blocks typing and sorting, e.g. while the edits are being saved.
  final bool readOnly;
  const ReferenceEditor({
    required this.controller,
    required this.result,
    required this.onChanged,
    this.readOnly = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final review = result.items.where((i) => i.needsReview).toList();
    final title = Theme.of(context).textTheme.titleMedium;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (review.isNotEmpty) _reviewWarnings(review, title),
        Row(
          children: [
            Expanded(child: Text('채점 기준 JSON', style: title)),
            TextButton.icon(
              onPressed: readOnly
                  ? null
                  : () {
                      final pretty = prettyJson(controller.text);
                      if (pretty != null && pretty != controller.text) {
                        controller.text = pretty;
                        onChanged();
                      }
                    },
              icon: const Icon(Icons.format_align_left, size: 18),
              label: const Text('정렬'),
            ),
            TextButton.icon(
              onPressed: () => showDialog<void>(
                context: context,
                animationStyle: WorkspaceMotion.dialog(context),
                builder: (_) => JsonViewDialog(controller.text),
              ),
              icon: const Icon(Icons.open_in_full, size: 18),
              label: const Text('크게 보기'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          readOnly: readOnly,
          minLines: 10,
          maxLines: null,
          style: jsonTextStyle,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            fillColor: const Color(0xfff7f8f5),
            errorText: result.error,
            errorMaxLines: 3,
            helperText: result.error == null && review.isNotEmpty
                ? '내용을 확인·수정한 뒤 해당 문항의 "review" 줄을 지우세요.'
                : null,
          ),
          onChanged: (_) => onChanged(),
        ),
      ],
    );
  }

  Widget _reviewWarnings(List<KeyItem> review, TextStyle? title) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: reviewBannerFill,
      border: Border.all(color: reviewBannerBorder),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Tooltip(
              message: StatusLabel.uncertain,
              excludeFromSemantics: true,
              child: Icon(
                Icons.warning_amber_rounded,
                color: reviewColor,
                semanticLabel: StatusLabel.uncertain,
              ),
            ),
            const SizedBox(width: 8),
            Text('${StatusLabel.uncertain} ${review.length}', style: title),
          ],
        ),
        for (final item in review)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${item.index}번  ',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  TextSpan(
                    text: item.review ?? '문항 내용을 입력하세요.',
                    style: const TextStyle(color: reviewColor),
                  ),
                  if (item.context.isNotEmpty)
                    TextSpan(
                      text: '\n${item.context}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black54,
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}
