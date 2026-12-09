import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../domain/models.dart';
import 'format_date.dart';
import 'widgets.dart';

/// Categorical slots 1 and 2 of the reference palette, validated as a pair.
const inputColor = Color(0xff2a78d6), outputColor = Color(0xffeb6834);
const _muted = Color(0xff6b7570), _grid = Color(0xffe6e9e4);

/// "12,345" style grouping.
String groupDigits(int n) =>
    n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// Short axis label: 950, 1.2K, 34K, 1.5M.
String compact(num n) {
  if (n >= 1000000) return '${_trim(n / 1000000)}M';
  if (n >= 1000) return '${_trim(n / 1000)}K';
  return n.round().toString();
}

String _trim(num v) =>
    v >= 10 ? v.round().toString() : v.toStringAsFixed(1).replaceAll('.0', '');

/// One day of the chart, including days without requests.
typedef UsageDay = ({DateTime day, DailyUsage usage});

/// The last [days] local days ending today, oldest first, zero-filled.
List<UsageDay> usageRange(
  Map<String, DailyUsage> usage,
  int days, {
  DateTime? today,
}) {
  final now = today ?? DateTime.now();
  final end = DateTime(now.year, now.month, now.day);
  return [
    for (var i = days - 1; i >= 0; i--)
      () {
        final d = DateTime(end.year, end.month, end.day - i);
        return (day: d, usage: usage[dayKey(d)] ?? const DailyUsage());
      }(),
  ];
}

class UsageScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback? onBack;
  const UsageScreen({required this.controller, this.onBack, super.key});
  @override
  State<UsageScreen> createState() => _UsageScreenState();
}

class _UsageScreenState extends State<UsageScreen> {
  var days = 30;

  @override
  Widget build(BuildContext context) {
    final usage = widget.controller.usage;
    final range = usageRange(usage, days);
    int sum(int n) => usageRange(usage, n).fold(0, (t, d) => t + d.usage.total);
    final all = usage.values.fold<DailyUsage>(
      const DailyUsage(),
      (a, b) => DailyUsage(
        input: a.input + b.input,
        output: a.output + b.output,
        requests: a.requests + b.requests,
      ),
    );
    final today = range.last.usage;
    final showTable = widget.controller.usageTableView;
    final hasUsage = range.any((d) => d.usage.requests > 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeading(
          '토큰 사용량',
          leading: widget.onBack == null
              ? null
              : Tooltip(
                  message: '뒤로',
                  excludeFromSemantics: true,
                  child: IconButton(
                    onPressed: widget.onBack,
                    icon: const Icon(Icons.arrow_back, semanticLabel: '뒤로'),
                  ),
                ),
          action: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 7, label: Text('7일')),
              ButtonSegment(value: 30, label: Text('30일')),
              ButtonSegment(value: 90, label: Text('90일')),
            ],
            selected: {days},
            onSelectionChanged: (v) => setState(() => days = v.first),
          ),
        ),
        SummaryCards([
          (
            label: '오늘',
            value: '${groupDigits(today.total)} 토큰',
            note: '요청 ${today.requests}회',
          ),
          (label: '최근 7일', value: '${groupDigits(sum(7))} 토큰', note: null),
          (label: '최근 30일', value: '${groupDigits(sum(30))} 토큰', note: null),
          (
            label: '전체',
            value: '${groupDigits(all.total)} 토큰',
            note: '요청 ${all.requests}회',
          ),
        ]),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Text(
                      '날짜별 토큰',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: false,
                          icon: Icon(Icons.bar_chart, semanticLabel: '그래프'),
                          tooltip: '그래프',
                        ),
                        ButtonSegment(
                          value: true,
                          icon: Icon(
                            Icons.table_chart_outlined,
                            semanticLabel: '표',
                          ),
                          tooltip: '표',
                        ),
                      ],
                      selected: {showTable},
                      onSelectionChanged: (v) => setState(
                        () => widget.controller.usageTableView = v.first,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              if (showTable)
                UsageTable(range.reversed.toList())
              else if (!hasUsage)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('사용 기록 없음'),
                )
              else ...[
                const Wrap(
                  spacing: 16,
                  children: [
                    _Legend(inputColor, '입력'),
                    _Legend(outputColor, '출력(추론 포함)'),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(height: 260, child: UsageChart(days: range)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  final Color color;
  final String label;
  const _Legend(this.color, this.label);
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 6),
      Text(label, style: const TextStyle(fontSize: 13)),
    ],
  );
}

/// Stacked columns per day (input below, output above) with a hover or tap
/// tooltip for the day's numbers.
class UsageChart extends StatefulWidget {
  final List<UsageDay> days;
  const UsageChart({required this.days, super.key});
  @override
  State<UsageChart> createState() => _UsageChartState();
}

class _UsageChartState extends State<UsageChart> {
  int? active;

  @override
  void didUpdateWidget(UsageChart old) {
    super.didUpdateWidget(old);
    if (old.days.length != widget.days.length) active = null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final geometry = _Geometry(widget.days, box.biggest);
      int? hit(Offset p) => geometry.indexAt(p.dx);
      final i = active;
      return MouseRegion(
        onHover: (e) => setState(() => active = hit(e.localPosition)),
        onExit: (_) => setState(() => active = null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (e) => setState(() => active = hit(e.localPosition)),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _ChartPainter(
                    geometry,
                    active,
                    DefaultTextStyle.of(context).style
                        .copyWith(fontSize: 11, color: _muted),
                  ),
                ),
              ),
              if (i != null) _tooltip(geometry, i, box.biggest),
            ],
          ),
        ),
      );
    },
  );

  Widget _tooltip(_Geometry g, int i, Size size) {
    final d = widget.days[i];
    const width = 168.0;
    final left = (g.centerOf(i) - width / 2).clamp(0.0, size.width - width);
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
                    formatDate(d.day),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  _row(inputColor, '입력', d.usage.input),
                  _row(outputColor, '출력', d.usage.output),
                  Text(
                    '합계 ${groupDigits(d.usage.total)} · 요청 ${d.usage.requests}회',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(Color c, String label, int value) => Row(
    children: [
      Container(width: 8, height: 8, color: c),
      const SizedBox(width: 6),
      Expanded(child: Text(label)),
      Text(groupDigits(value)),
    ],
  );
}

/// Shared layout of plot area, scale and columns.
class _Geometry {
  final List<UsageDay> days;
  final Size size;
  static const left = 44.0, bottom = 24.0, top = 8.0;
  late final double plotWidth = math.max(0, size.width - left);
  late final double plotHeight = math.max(0, size.height - bottom - top);
  late final double slot = days.isEmpty ? 0 : plotWidth / days.length;
  late final double bar = math.min(24, slot * 0.7);
  late final _scale = _niceScale(
    days.fold<int>(0, (m, d) => math.max(m, d.usage.total)),
  );
  late final double step = _scale.$1;
  late final int ticks = _scale.$2;
  late final double max = step * ticks;
  _Geometry(this.days, this.size);

  double centerOf(int i) => left + slot * (i + 0.5);
  double yOf(num v) => top + plotHeight * (1 - v / max);
  int? indexAt(double x) {
    if (x < left || slot == 0) return null;
    final i = ((x - left) / slot).floor();
    return i >= 0 && i < days.length ? i : null;
  }

  /// The smallest round step (1, 2 or 5 times a power of ten) that covers
  /// [v] in at most five gridlines, and how many steps that takes.
  static (double, int) _niceScale(int v) {
    if (v <= 0) return (1000, 4);
    var p = math.pow(10, (math.log(v / 5) / math.ln10).floor()).toDouble();
    while (true) {
      for (final m in [1, 2, 5]) {
        final step = m * p, n = (v / step).ceil();
        if (n <= 5) return (step, math.max(n, 1));
      }
      p *= 10;
    }
  }
}

class _ChartPainter extends CustomPainter {
  final _Geometry g;
  final int? active;
  final TextStyle label;
  _ChartPainter(this.g, this.active, this.label);

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = _grid
      ..strokeWidth = 1;
    for (var k = 0; k <= g.ticks; k++) {
      final v = g.step * k, y = g.yOf(v);
      canvas.drawLine(
        Offset(_Geometry.left, y),
        Offset(size.width, y),
        gridPaint,
      );
      _text(
        canvas,
        compact(v),
        Offset(_Geometry.left - 6, y),
        alignRight: true,
      );
    }
    // About one date label per 56px, so labels never collide.
    final fit = math.max(2, (g.plotWidth / 56).floor());
    final labelEvery = math.max(1, (g.days.length / fit).ceil());
    for (var i = 0; i < g.days.length; i++) {
      final d = g.days[i];
      final x = g.centerOf(i), base = g.yOf(0);
      final dim = active != null && active != i;
      if (d.usage.total > 0) {
        final inTop = g.yOf(d.usage.input);
        final outTop = g.yOf(d.usage.total);
        final rect = Rect.fromLTRB(x - g.bar / 2, outTop, x + g.bar / 2, base);
        // Input from the baseline; a 2px surface gap; output above with the
        // rounded data end.
        if (d.usage.input > 0) {
          final hasOutput = d.usage.output > 0;
          canvas.drawRRect(
            RRect.fromRectAndCorners(
              Rect.fromLTRB(rect.left, inTop, rect.right, base),
              topLeft: Radius.circular(hasOutput ? 0 : 4),
              topRight: Radius.circular(hasOutput ? 0 : 4),
            ),
            Paint()..color = inputColor.withValues(alpha: dim ? 0.35 : 1),
          );
        }
        if (d.usage.output > 0) {
          final gap = d.usage.input > 0 ? 2.0 : 0.0;
          canvas.drawRRect(
            RRect.fromRectAndCorners(
              Rect.fromLTRB(
                rect.left,
                outTop,
                rect.right,
                math.max(outTop, inTop - gap),
              ),
              topLeft: const Radius.circular(4),
              topRight: const Radius.circular(4),
            ),
            Paint()..color = outputColor.withValues(alpha: dim ? 0.35 : 1),
          );
        }
      }
      if (i % labelEvery == 0 || i == g.days.length - 1) {
        // The last day always gets a label; skip one that would crowd it.
        if (i == g.days.length - 1 || g.days.length - 1 - i >= labelEvery) {
          _text(
            canvas,
            '${d.day.month}/${d.day.day}',
            Offset(x, base + 6),
            center: true,
          );
        }
      }
    }
    canvas.drawLine(
      Offset(_Geometry.left, g.yOf(0)),
      Offset(size.width, g.yOf(0)),
      Paint()
        ..color = const Color(0xffb7bfb9)
        ..strokeWidth = 1,
    );
  }

  void _text(
    Canvas canvas,
    String s,
    Offset at, {
    bool alignRight = false,
    bool center = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: label),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = alignRight
        ? at.dx - tp.width
        : center
        ? at.dx - tp.width / 2
        : at.dx;
    final dy = center ? at.dy : at.dy - tp.height / 2;
    tp.paint(canvas, Offset(dx, dy));
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.active != active ||
      old.g.days != g.days ||
      old.g.size != g.size ||
      old.label != label;
}

/// The chart's numbers as a table, newest day first; days without requests
/// are left out.
class UsageTable extends StatelessWidget {
  final List<UsageDay> days;
  const UsageTable(this.days, {super.key});
  @override
  Widget build(BuildContext context) {
    final used = days.where((d) => d.usage.requests > 0).toList();
    const head = TextStyle(fontSize: 12, color: _muted);
    Widget cell(String s, {TextStyle? style, bool end = true}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        s,
        textAlign: end ? TextAlign.end : TextAlign.start,
        style: style,
      ),
    );
    if (used.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text('사용 기록 없음'),
      );
    }
    return Table(
      columnWidths: const {0: IntrinsicColumnWidth()},
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: Theme.of(context).dividerColor),
            ),
          ),
          children: [
            cell('날짜', style: head, end: false),
            cell('요청', style: head),
            cell('입력', style: head),
            cell('출력', style: head),
            cell('합계', style: head),
          ],
        ),
        for (final d in used)
          TableRow(
            children: [
              cell(formatDate(d.day), end: false),
              cell('${d.usage.requests}'),
              cell(groupDigits(d.usage.input)),
              cell(groupDigits(d.usage.output)),
              cell(groupDigits(d.usage.total)),
            ],
          ),
      ],
    );
  }
}
