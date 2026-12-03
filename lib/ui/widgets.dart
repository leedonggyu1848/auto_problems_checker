import 'dart:io';

import 'package:material_ui/material_ui.dart';

const ink = Color(0xff20362d),
    green = Color(0xff294f3b),
    background = Color(0xfff5f6f2);

class PageHeading extends StatelessWidget {
  final String title;
  final Widget? action;
  const PageHeading(this.title, {this.action, super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 24,
        runSpacing: 12,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          ?action,
        ],
      ),
    ),
  );
}

/// Exam name input that offers earlier exam names; a typed name that is not
/// in [names] becomes a new exam.
class ExamNameField extends StatelessWidget {
  final TextEditingController controller;
  final List<String> names;
  final String label;
  final String? helper;
  final bool enabled;
  const ExamNameField({
    required this.controller,
    required this.names,
    this.label = '문제 이름',
    this.helper,
    this.enabled = true,
    super.key,
  });
  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    enabled: enabled,
    decoration: InputDecoration(
      labelText: label,
      helperText: helper,
      suffixIcon: names.isEmpty || !enabled
          ? null
          : PopupMenuButton<String>(
              icon: const Icon(Icons.arrow_drop_down),
              tooltip: '문제 이름 선택',
              onSelected: (name) => controller.text = name,
              itemBuilder: (_) => [
                for (final name in names)
                  PopupMenuItem(value: name, child: Text(name)),
              ],
            ),
    ),
  );
}

class Panel extends StatelessWidget {
  final Widget child;
  const Panel({required this.child, super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: SizedBox(
      width: double.infinity,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: Color(0xffe0e5de)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(padding: const EdgeInsets.all(24), child: child),
      ),
    ),
  );
}

class TwoColumns extends StatelessWidget {
  final Widget left, right;
  const TwoColumns(this.left, this.right, {super.key});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, c) => c.maxWidth < 750
        ? Column(children: [left, right])
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: left),
              const SizedBox(width: 20),
              Expanded(child: right),
            ],
          ),
  );
}

class OriginalViewer extends StatefulWidget {
  final List<String> paths;
  const OriginalViewer(this.paths, {super.key});
  @override
  State<OriginalViewer> createState() => _OriginalViewerState();
}

class _OriginalViewerState extends State<OriginalViewer> {
  var page = 0;
  @override
  Widget build(BuildContext context) {
    final count = widget.paths.length;
    return Dialog(
      child: SizedBox(
        width: 1000,
        height: 700,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(count > 1 ? '${page + 1} / $count' : '원본'),
                  ),
                  if (count > 1) ...[
                    IconButton(
                      onPressed: page == 0
                          ? null
                          : () => setState(() => page--),
                      icon: const Icon(Icons.chevron_left),
                      tooltip: '이전 페이지',
                    ),
                    IconButton(
                      onPressed: page == count - 1
                          ? null
                          : () => setState(() => page++),
                      icon: const Icon(Icons.chevron_right),
                      tooltip: '다음 페이지',
                    ),
                  ],
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                    tooltip: '닫기',
                  ),
                ],
              ),
            ),
            Expanded(
              child: count == 0
                  ? const Center(child: Text('원본 사진을 열 수 없습니다.'))
                  : InteractiveViewer(
                      key: ValueKey(page),
                      minScale: .5,
                      maxScale: 6,
                      child: Image.file(
                        File(widget.paths[page]),
                        fit: BoxFit.contain,
                        errorBuilder: (_, error, stack) =>
                            const Center(child: Text('원본 사진을 열 수 없습니다.')),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<bool> confirmReplaceDraft(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('작성 중인 작업을 바꿀까요?'),
        content: const Text(
          '현재 임시 작업의 사진과 입력 내용이 새로 여는 작업으로 바뀝니다. 보관하려면 먼저 저장하세요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('계속 작성'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('작업 바꾸기'),
          ),
        ],
      ),
    ) ==
    true;
