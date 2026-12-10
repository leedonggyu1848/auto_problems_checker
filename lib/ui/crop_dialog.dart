import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../domain/document_crop.dart';
import 'widgets.dart';

/// Opens the corner editor with the detected paper bounds when available.
/// Returns the cropped JPEG, or null when nothing was cut.
Future<Uint8List?> cropToPaper(
  BuildContext context,
  AppController controller, {
  required Uint8List source,
  required Uint8List preview,
}) async {
  final found = await controller.run(
    '종이 영역 찾는 중',
    () async =>
        (corners: await _detectPaper(source, controller.diagnosticTrace)),
    stage: DiagnosticStage.detectPaper,
  );
  if (found == null || !context.mounted) return null;
  final corners = await showCropDialog(
    context,
    preview,
    initial: found.corners,
    detectSource: source,
    diagnostics: controller.diagnosticTrace,
  );
  if (corners == null) return null;
  return controller.run(
    '종이 영역 자르는 중',
    () => cropPaper(source, corners),
    stage: DiagnosticStage.cropPhoto,
  );
}

Future<PaperCorners?> _detectPaper(
  Uint8List source,
  DiagnosticTrace? trace,
) async {
  final found = await detectPaper(source);
  if (found == null) {
    trace?.warn(DiagnosticStage.detectPaper, DiagnosticFailure.paperNotFound);
  }
  return found;
}

/// Opens the four-corner editor over [preview] (an upright photo). Starts
/// from [initial], or from inset corners when automatic detection found no
/// paper. Returns the corners to cut, or null when cancelled.
Future<PaperCorners?> showCropDialog(
  BuildContext context,
  Uint8List preview, {
  PaperCorners? initial,
  Uint8List? detectSource,
  DiagnosticTrace? diagnostics,
}) async {
  final trace = diagnostics ?? DiagnosticTrace.current;
  final ui.Image image;
  try {
    image = await decodeImageFromList(preview);
  } catch (e) {
    trace?.reportError(
      DiagnosticStage.previewPhoto,
      e,
      fallback: DiagnosticFailure.invalidImage,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('사진을 열 수 없습니다.')));
    }
    return null;
  }
  if (!context.mounted) {
    image.dispose();
    return null;
  }
  return showDialog<PaperCorners>(
    context: context,
    animationStyle: WorkspaceMotion.dialog(context),
    builder: (_) => CropDialog(
      image: image,
      preview: preview,
      initial: initial,
      detectSource: detectSource,
      diagnostics: trace,
    ),
  );
}

class CropDialog extends StatefulWidget {
  final ui.Image image;
  final Uint8List preview;
  final PaperCorners? initial;
  final Uint8List? detectSource;
  final DiagnosticTrace? diagnostics;
  const CropDialog({
    required this.image,
    required this.preview,
    this.initial,
    this.detectSource,
    this.diagnostics,
    super.key,
  });
  @override
  State<CropDialog> createState() => _CropDialogState();
}

class _CropDialogState extends State<CropDialog> {
  late PaperCorners corners = List.of(widget.initial ?? defaultCorners);
  late String? status = widget.initial == null
      ? '자동 인식 실패 · 네 모서리를 직접 맞추세요'
      : null;
  bool detecting = false;

  Future<void> detect() async {
    setState(() => detecting = true);
    final trace = widget.diagnostics ?? DiagnosticTrace.current;
    PaperCorners? found;
    try {
      found = await _detectPaper(widget.detectSource ?? widget.preview, trace);
    } catch (e) {
      trace?.reportError(
        DiagnosticStage.detectPaper,
        e,
        fallback: DiagnosticFailure.invalidImage,
      );
    }
    if (!mounted) return;
    setState(() {
      detecting = false;
      if (found case final detected?) corners = List.of(detected);
      status = found == null ? '종이를 찾지 못했습니다' : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final valid = isConvexQuad(corners);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 900,
        height: 760,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '종이 영역',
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
            Expanded(
              child: Container(
                color: const Color(0xff2b302d),
                padding: const EdgeInsets.all(20),
                child: CornerEditor(
                  image: widget.image,
                  corners: corners,
                  onChanged: (c) => setState(() {
                    corners = c;
                    status = null;
                  }),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (status != null || !valid)
                    Text(
                      !valid ? '네 점이 사각형이 되도록 맞추세요' : status!,
                      style: const TextStyle(color: failureColor),
                    ),
                  OutlinedButton.icon(
                    onPressed: detecting ? null : detect,
                    icon: const Icon(Icons.auto_fix_high),
                    label: const Text('자동 인식'),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      corners = List.of(defaultCorners);
                      status = null;
                    }),
                    child: const Text('초기화'),
                  ),
                  FilledButton.icon(
                    onPressed: valid
                        ? () => Navigator.pop(context, corners)
                        : null,
                    icon: const Icon(Icons.crop),
                    label: const Text('자르기'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Whether TL, TR, BR, BL form a convex quadrilateral in that order.
bool isConvexQuad(PaperCorners c) {
  for (var i = 0; i < 4; i++) {
    final a = c[i], b = c[(i + 1) % 4], d = c[(i + 2) % 4];
    final cross = (b.x - a.x) * (d.y - a.y) - (b.y - a.y) * (d.x - a.x);
    if (cross <= 0) return false;
  }
  return true;
}

/// The photo with four draggable corner handles and the outline between
/// them; corners are normalized to the image.
class CornerEditor extends StatelessWidget {
  final ui.Image image;
  final PaperCorners corners;
  final ValueChanged<PaperCorners> onChanged;
  const CornerEditor({
    required this.image,
    required this.corners,
    required this.onChanged,
    super.key,
  });

  static const _labels = ['왼쪽 위', '오른쪽 위', '오른쪽 아래', '왼쪽 아래'];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final fitted = applyBoxFit(
        BoxFit.contain,
        Size(image.width.toDouble(), image.height.toDouble()),
        box.biggest,
      ).destination;
      final rect = Alignment.center.inscribe(fitted, Offset.zero & box.biggest);
      Offset at(Corner c) =>
          Offset(rect.left + c.x * rect.width, rect.top + c.y * rect.height);
      return Stack(
        children: [
          Positioned.fromRect(
            rect: rect,
            child: RawImage(image: image, fit: BoxFit.fill),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _OutlinePainter([for (final c in corners) at(c)]),
              ),
            ),
          ),
          for (var i = 0; i < 4; i++)
            Positioned(
              left: at(corners[i]).dx - 24,
              top: at(corners[i]).dy - 24,
              child: Semantics(
                label: '${_labels[i]} 모서리',
                child: GestureDetector(
                  key: ValueKey('corner-$i'),
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (d) {
                    final p = at(corners[i]) + d.delta;
                    onChanged([
                      for (var k = 0; k < 4; k++)
                        k == i
                            ? (
                                x: ((p.dx - rect.left) / rect.width).clamp(
                                  0.0,
                                  1.0,
                                ),
                                y: ((p.dy - rect.top) / rect.height).clamp(
                                  0.0,
                                  1.0,
                                ),
                              )
                            : corners[k],
                    ]);
                  },
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Center(
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(color: green, width: 3),
                          boxShadow: const [
                            BoxShadow(color: Colors.black45, blurRadius: 4),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _OutlinePainter extends CustomPainter {
  final List<Offset> points;
  const _OutlinePainter(this.points);
  @override
  void paint(Canvas canvas, Size size) {
    final quad = Path()..addPolygon(points, true);
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        quad,
      ),
      Paint()..color = const Color(0x88000000),
    );
    canvas.drawPath(
      quad,
      Paint()
        ..color = const Color(0xff7fd18b)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(_OutlinePainter old) => old.points != points;
}

/// Buttons under a photo preview for cutting out the paper.
class PaperCropBar extends StatelessWidget {
  final bool cropped;
  final VoidCallback onManual, onUndo;
  final VoidCallback? onAutoAll, onUndoAll;
  const PaperCropBar({
    required this.cropped,
    required this.onManual,
    required this.onUndo,
    this.onAutoAll,
    this.onUndoAll,
    super.key,
  });
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 4,
    runSpacing: 4,
    children: [
      TextButton.icon(
        onPressed: onManual,
        icon: const Icon(Icons.crop, size: 18),
        label: const Text('직접 자르기'),
      ),
      if (cropped)
        TextButton.icon(
          onPressed: onUndo,
          icon: const Icon(Icons.undo, size: 18),
          label: const Text('원래대로'),
        ),
      if (onAutoAll != null)
        TextButton.icon(
          onPressed: onAutoAll,
          icon: const Icon(Icons.auto_fix_high, size: 18),
          label: const Text('전체 자동 자르기'),
        ),
      if (onUndoAll != null)
        TextButton.icon(
          onPressed: onUndoAll,
          icon: const Icon(Icons.undo, size: 18),
          label: const Text('전체 원래대로'),
        ),
    ],
  );
}
