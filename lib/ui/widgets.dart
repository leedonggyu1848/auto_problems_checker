import 'dart:io';

import 'package:material_ui/material_ui.dart';

const ink = Color(0xff20362d),
    green = Color(0xff294f3b),
    background = Color(0xfff5f6f2);

class PageHeading extends StatelessWidget {
  final String eyebrow, title, description;
  final Widget? action;
  const PageHeading(
    this.eyebrow,
    this.title,
    this.description, {
    this.action,
    super.key,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          eyebrow,
          style: const TextStyle(
            fontSize: 12,
            letterSpacing: 2,
            color: Color(0xff718078),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 24,
          runSpacing: 16,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(description),
              ],
            ),
            ?action,
          ],
        ),
      ],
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

class OriginalViewer extends StatelessWidget {
  final String path;
  const OriginalViewer(this.path, {super.key});
  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 1000,
      height: 700,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const Expanded(child: Text('전체 원본 · 확대/축소 가능')),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                  tooltip: '닫기',
                ),
              ],
            ),
          ),
          Expanded(
            child: InteractiveViewer(
              minScale: .5,
              maxScale: 6,
              child: Image.file(
                File(path),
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
