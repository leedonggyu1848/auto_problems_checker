import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../domain/models.dart';
import 'widgets.dart';

/// Color used for retake points in the trend chart and its legend.
const retakeColor = Color(0xff315e87);

const _muted = Color(0xff6b7570),
    _grid = Color(0xffe6e9e4),
    _axis = Color(0xffb7bfb9),
    _lineStrokeWidth = 2.5,
    _dotRadius = 4.5;

/// Formats a 0-100 score using the integer point unit.
String formatTrendScore(num score) => '${score.toStringAsFixed(0)}점';

/// Shows one student's score trend across exams in date order.
class TrendScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback onResult;
  const TrendScreen({
    required this.controller,
    required this.onResult,
    super.key,
  });

  @override
  State<TrendScreen> createState() => _TrendScreenState();
}

class _TrendScreenState extends State<TrendScreen> {
  final student = TextEditingController();

  @override
  void initState() {
    super.initState();
    student.text = widget.controller.trendStudent;
  }

  @override
  void didUpdateWidget(TrendScreen old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      student.text = widget.controller.trendStudent;
    }
  }

  @override
  void dispose() {
    student.dispose();
    super.dispose();
  }

  void _openResult(GradeResult result) {
    widget.controller.current = result;
    widget.onResult();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final picked = student.text.trim();
    final scores = c.scoreTrend(picked);
    final points = scores.where((point) => point.attempt == 1).toList();
    final average = points.isEmpty
        ? 0.0
        : points.fold<double>(0, (sum, p) => sum + p.result.score) /
              points.length;
    final best = points.isEmpty
        ? 0.0
        : points.fold<double>(0, (m, p) => math.max(m, p.result.score));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeading('성적 추이'),
        Panel(
          child: StudentNameField(
            controller: student,
            names: c.studentNames,
            label: '학생 이름',
            clearable: true,
            pickable: true,
            onChanged: (value) {
              c.trendStudent = value;
              setState(() {});
            },
          ),
        ),
        if (points.isNotEmpty) _trendSummary(points, average, best),
        _studentTrend(context, picked, c, scores),
        if (points.isNotEmpty)
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '1회차 시험 목록',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                for (final p in points)
                  ListTile(
                    key: ValueKey(('trend-item', p.result.id)),
                    contentPadding: EdgeInsets.zero,
                    title: Text(p.result.exam),
                    subtitle: Text(
                      '${dayKey(p.date)} · 정답 ${p.result.correctCount}/${p.result.items.length}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          formatTrendScore(p.result.score),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                    onTap: () => _openResult(p.result),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _trendSummary(List<TrendPoint> points, double average, double best) =>
      LayoutBuilder(
        builder: (_, box) {
          final narrow = box.maxWidth < 650;
          final width = (box.maxWidth - (narrow ? 12 : 36)) / (narrow ? 2 : 4);
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final (label, value, note) in [
                ('1회차 시험', '${points.length}회', null),
                ('평균 점수', formatTrendScore(average), null),
                (
                  '최근 점수',
                  formatTrendScore(points.last.result.score),
                  points.last.result.exam,
                ),
                ('최고 점수', formatTrendScore(best), null),
              ])
                SizedBox(
                  width: width,
                  child: Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: const TextStyle(fontSize: 12)),
                        const SizedBox(height: 10),
                        Text(value, style: const TextStyle(fontSize: 26)),
                        if (note != null)
                          Text(
                            note,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: _muted),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      );
  Widget _studentTrend(
    BuildContext context,
    String picked,
    AppController c,
    List<TrendPoint> points,
  ) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('응시 성적 추이', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (picked.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Text(
                c.studentNames.isEmpty
                    ? '채점된 학생 기록이 없습니다.'
                    : '학생을 선택하면 성적 추이를 볼 수 있습니다.',
              ),
            ),
          )
        else if (points.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: Text('채점 결과가 없습니다.')),
          )
        else ...[
          const Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _TrendLegend.line(green, '1회차'),
              _TrendLegend.dot(retakeColor, '재응시'),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 280,
            child: TrendChart(points: points, onSelect: _openResult),
          ),
        ],
      ],
    ),
  );
}

class _TrendLegend extends StatelessWidget {
  final Color color;
  final String label;
  final bool isLine;
  const _TrendLegend.line(this.color, this.label) : isLine = true;
  const _TrendLegend.dot(this.color, this.label) : isLine = false;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: isLine ? 18 : _dotRadius * 2,
        height: isLine ? _lineStrokeWidth : _dotRadius * 2,
        decoration: isLine
            ? BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(_lineStrokeWidth / 2),
              )
            : BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Text(label, style: const TextStyle(fontSize: 13)),
    ],
  );
}

/// Connects first attempts and plots retakes as individual points.
class TrendChart extends StatefulWidget {
  final List<TrendPoint> points;
  final ValueChanged<GradeResult> onSelect;
  const TrendChart({required this.points, required this.onSelect, super.key});

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  int? active;

  @override
  void didUpdateWidget(TrendChart old) {
    super.didUpdateWidget(old);
    if (old.points.length != widget.points.length ||
        !_sameIds(old.points, widget.points)) {
      active = null;
    }
  }

  static bool _sameIds(List<TrendPoint> a, List<TrendPoint> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i].result.id != b[i].result.id) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final geometry = TrendChartGeometry(widget.points, box.biggest);
      final i = active;
      return MouseRegion(
        cursor: i != null ? SystemMouseCursors.click : MouseCursor.defer,
        onHover: (e) =>
            setState(() => active = geometry.hitTest(e.localPosition)),
        onExit: (_) => setState(() => active = null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (e) =>
              setState(() => active = geometry.hitTest(e.localPosition)),
          onTapCancel: () => setState(() => active = null),
          onTapUp: (e) {
            final hit = geometry.hitTest(e.localPosition);
            if (hit != null) widget.onSelect(widget.points[hit].result);
          },
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _TrendChartPainter(
                    geometry,
                    active,
                    DefaultTextStyle.of(context).style
                        .copyWith(fontSize: 11, color: _muted),
                    widget.onSelect,
                  ),
                ),
              ),
              if (i != null && i < widget.points.length)
                _tooltip(geometry, i, box.biggest),
            ],
          ),
        ),
      );
    },
  );

  Widget _tooltip(TrendChartGeometry g, int i, Size size) {
    final p = widget.points[i];
    final d = p.date.toLocal();
    const width = 180.0;
    final maxLeft = math.max(0.0, size.width - width);
    final left = (g.centerOf(i) - width / 2).clamp(0.0, maxLeft);
    return Positioned(
      left: left,
      top: 0,
      width: width,
      child: IgnorePointer(
        child: Material(
          elevation: 3,
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: DefaultTextStyle.merge(
              style: const TextStyle(fontSize: 12, color: ink),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.result.exam,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${d.month}월 ${d.day}일 · ${p.attempt}회차 · ${formatTrendScore(p.result.score)}',
                  ),
                  Text(
                    '정답 ${p.result.correctCount}/${p.result.items.length} · 눌러서 결과 보기',
                    style: const TextStyle(fontSize: 11, color: _muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared layout of plot area, 0-100 score scale, and point hit-testing.
class TrendChartGeometry {
  final List<TrendPoint> points;
  final Size size;
  static const yTicks = [0, 25, 50, 75, 100];
  static const left = 44.0, right = 24.0, top = 24.0, bottom = 44.0;
  late final double plotWidth = math.max(0, size.width - left - right);
  late final double plotHeight = math.max(0, size.height - top - bottom);
  late final double slot = points.isEmpty ? 0 : plotWidth / points.length;

  TrendChartGeometry(this.points, this.size);

  double centerOf(int i) => left + slot * (i + 0.5);

  double yOf(double score) =>
      top + plotHeight * (1 - score.clamp(0, 100) / 100);

  Offset pointOf(int i) => Offset(centerOf(i), yOf(points[i].result.score));

  int? indexAt(double x) {
    if (x < left || x > size.width - right || slot == 0) return null;
    final i = ((x - left) / slot).floor();
    return i >= 0 && i < points.length ? i : null;
  }

  /// Returns the point index nearest [p] when within touch distance of a dot
  /// or its column, or null when tapping outside any point.
  int? hitTest(Offset p) {
    if (points.isEmpty) return null;
    if (p.dx < left - 16 || p.dx > size.width - right + 16) return null;
    if (p.dy < 0 || p.dy > size.height) return null;
    var best = -1;
    var bestDist = double.infinity;
    for (var i = 0; i < points.length; i++) {
      final d = (pointOf(i) - p).distance;
      if (d < bestDist) {
        bestDist = d;
        best = i;
      }
    }
    if (best >= 0 && bestDist <= 36) return best;
    final col = indexAt(p.dx);
    if (col != null && (p.dx - centerOf(col)).abs() <= math.min(slot / 2, 44)) {
      return col;
    }
    return null;
  }
}

class _TrendChartPainter extends CustomPainter {
  final TrendChartGeometry g;
  final int? active;
  final TextStyle label;
  final ValueChanged<GradeResult> onSelect;

  _TrendChartPainter(this.g, this.active, this.label, this.onSelect);

  @override
  void paint(Canvas canvas, Size size) {
    final rightEdge = math.max(
      TrendChartGeometry.left,
      size.width - TrendChartGeometry.right,
    );
    final gridPaint = Paint()
      ..color = _grid
      ..strokeWidth = 1;
    for (final v in TrendChartGeometry.yTicks) {
      final y = g.yOf(v.toDouble());
      canvas.drawLine(
        Offset(TrendChartGeometry.left, y),
        Offset(rightEdge, y),
        gridPaint,
      );
      _text(
        canvas,
        formatTrendScore(v),
        Offset(TrendChartGeometry.left - 6, y),
        alignRight: true,
      );
    }

    final base = g.yOf(0);
    canvas.drawLine(
      Offset(TrendChartGeometry.left, base),
      Offset(rightEdge, base),
      Paint()
        ..color = _axis
        ..strokeWidth = 1,
    );

    if (g.points.isEmpty) return;

    final firstAttemptPoints = [
      for (var i = 0; i < g.points.length; i++)
        if (g.points[i].attempt == 1) g.pointOf(i),
    ];
    if (firstAttemptPoints.length >= 2) {
      final line = Path();
      final fill = Path();
      for (var i = 0; i < firstAttemptPoints.length; i++) {
        final pt = firstAttemptPoints[i];
        if (i == 0) {
          line.moveTo(pt.dx, pt.dy);
          fill.moveTo(pt.dx, base);
          fill.lineTo(pt.dx, pt.dy);
        } else {
          line.lineTo(pt.dx, pt.dy);
          fill.lineTo(pt.dx, pt.dy);
        }
      }
      fill
        ..lineTo(firstAttemptPoints.last.dx, base)
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..color = green.withValues(alpha: 0.08)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        line,
        Paint()
          ..color = green
          ..strokeWidth = _lineStrokeWidth
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    final fit = math.max(2, (g.plotWidth / 72).floor());
    final labelEvery = math.max(1, (g.points.length / fit).ceil());
    final maxLabelWidth = math.max(40.0, g.slot * labelEvery - 8);

    for (var i = 0; i < g.points.length; i++) {
      final p = g.points[i];
      final pt = g.pointOf(i);
      final isActive = active == i;
      final dim = active != null && !isActive;
      final color = p.attempt == 1 ? green : retakeColor;
      canvas.drawCircle(pt, isActive ? 8 : 6.5, Paint()..color = Colors.white);
      canvas.drawCircle(
        pt,
        isActive ? 6 : _dotRadius,
        Paint()..color = color.withValues(alpha: dim ? 0.45 : 1),
      );
      if (isActive || g.slot >= 36) {
        _text(
          canvas,
          formatTrendScore(p.result.score),
          Offset(pt.dx, pt.dy - 19),
          center: true,
          style: label.copyWith(
            color: ink.withValues(alpha: dim ? 0.45 : 1),
            fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
          ),
          clampWidth: size.width,
        );
      }
      if (g.points.length == 1 ||
          i % labelEvery == 0 ||
          i == g.points.length - 1) {
        if (g.points.length == 1 ||
            i == g.points.length - 1 ||
            g.points.length - 1 - i >= labelEvery) {
          final d = p.date.toLocal();
          _text(
            canvas,
            '${d.month}/${d.day}',
            Offset(pt.dx, base + 6),
            center: true,
            clampWidth: size.width,
          );
          _text(
            canvas,
            p.result.exam,
            Offset(pt.dx, base + 22),
            center: true,
            maxWidth: maxLabelWidth,
            clampWidth: size.width,
          );
        }
      }
    }
  }

  void _text(
    Canvas canvas,
    String s,
    Offset at, {
    bool alignRight = false,
    bool center = false,
    double? maxWidth,
    double? clampWidth,
    TextStyle? style,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: style ?? label),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: maxWidth == null ? null : '…',
    )..layout(maxWidth: maxWidth ?? double.infinity);
    var dx = alignRight
        ? at.dx - tp.width
        : center
        ? at.dx - tp.width / 2
        : at.dx;
    if (clampWidth != null) {
      dx = dx.clamp(0.0, math.max(0.0, clampWidth - tp.width));
    }
    final dy = center ? at.dy : at.dy - tp.height / 2;
    tp.paint(canvas, Offset(dx, dy));
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder =>
      (size) => [
        for (var i = 0; i < g.points.length; i++)
          () {
            final p = g.points[i];
            final d = p.date.toLocal();
            final pt = g.pointOf(i);
            return CustomPainterSemantics(
              rect: Rect.fromCenter(center: pt, width: 48, height: 48),
              properties: SemanticsProperties(
                button: true,
                textDirection: TextDirection.ltr,
                label:
                    '${p.result.exam}, ${d.month}월 ${d.day}일, ${p.attempt}회차, ${formatTrendScore(p.result.score)}, 결과 보기',
                onTap: () => onSelect(p.result),
              ),
            );
          }(),
      ];

  @override
  bool shouldRepaint(_TrendChartPainter old) =>
      old.active != active ||
      old.g.points != g.points ||
      old.g.size != g.size ||
      old.label != label;
}
