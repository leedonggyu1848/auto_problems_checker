import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import 'workspace_theme.dart';

class GradingProgressView extends StatelessWidget {
  final AppController controller;
  const GradingProgressView({required this.controller, super.key});
  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c.gradingTotal == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(c.gradingSummary),
          const SizedBox(height: 8),
          TweenAnimationBuilder<double>(
            tween: Tween(end: c.gradingFinished / c.gradingTotal),
            duration: WorkspaceMotion.time(context, 120),
            curve: Curves.linear,
            builder: (_, value, _) => LinearProgressIndicator(value: value),
          ),
        ],
      ),
    );
  }
}
