import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/app.dart';
import 'package:wordmark/ui/format_date.dart';
import 'package:wordmark/ui/usage_screen.dart';
import 'package:wordmark/ui/widgets.dart';

import 'support/http_adapters.dart';

Future<List<TokenUsage>> usageOf(
  Vendor vendor,
  Map<String, dynamic> reply,
) async {
  final seen = <TokenUsage>[];
  final provider = VlmProvider(
    Dio()..httpClientAdapter = CatalogAdapter([reply]),
  )..onUsage = seen.add;
  try {
    await provider.readKey(ApiConfig(vendor, 'm', 'k'), [Uint8List(1)]);
  } on ApiFailure {
    // Cut or empty replies still report what they used.
  }
  return seen;
}

void main() {
  test('each provider reports input and billed output tokens', () async {
    final gemini = await usageOf(Vendor.gemini, {
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': '{"items":[]}'},
            ],
          },
          'finishReason': 'STOP',
        },
      ],
      'usageMetadata': {
        'promptTokenCount': 1200,
        'candidatesTokenCount': 300,
        'thoughtsTokenCount': 500,
      },
    });
    expect(gemini.single.input, 1200);
    expect(gemini.single.output, 800, reason: 'thinking is billed as output');
    final openai = await usageOf(Vendor.openai, {
      'choices': [
        {
          'message': {'content': 'x'},
          'finish_reason': 'stop',
        },
      ],
      'usage': {'prompt_tokens': 900, 'completion_tokens': 400},
    });
    expect((openai.single.input, openai.single.output), (900, 400));
    final claude = await usageOf(Vendor.claude, {
      'content': [
        {'type': 'text', 'text': 'x'},
      ],
      'stop_reason': 'end_turn',
      'usage': {'input_tokens': 700, 'output_tokens': 50},
    });
    expect((claude.single.input, claude.single.output), (700, 50));
  });

  test('a cut reply still counts; a reply without usage does not', () async {
    final cut = await usageOf(Vendor.gemini, {
      'candidates': [
        {
          'content': {'role': 'model'},
          'finishReason': 'MAX_TOKENS',
        },
      ],
      'usageMetadata': {'promptTokenCount': 10, 'thoughtsTokenCount': 30000},
    });
    expect((cut.single.input, cut.single.output), (10, 30000));
    final none = await usageOf(Vendor.claude, {
      'content': [
        {'type': 'text', 'text': 'x'},
      ],
    });
    expect(none, isEmpty);
  });

  test('reasoning probes count their tokens too', () async {
    final seen = <TokenUsage>[];
    final reply = {
      'content': [
        {'type': 'text', 'text': 'OK'},
      ],
      'usage': {'input_tokens': 5, 'output_tokens': 2},
    };
    final provider = VlmProvider(
      Dio()..httpClientAdapter = CatalogAdapter(List.filled(4, reply)),
    )..onUsage = seen.add;
    await provider.probeReasoning(const ApiConfig(Vendor.claude, 'm', 'k'));
    expect(seen, hasLength(4));
  });

  test('usage adds up per local day and survives a restart', () async {
    final dir = await Directory.systemTemp.createTemp('wordmark-usage');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalStore(dir), c = AppController(store);
    c.recordUsage(const TokenUsage(100, 20), at: DateTime(2026, 12, 3, 23, 59));
    c.recordUsage(const TokenUsage(50, 5), at: DateTime(2026, 12, 3, 8));
    c.recordUsage(const TokenUsage(1, 1), at: DateTime(2026, 12, 4, 0, 1));
    // Many saves at once must not clobber the state file.
    await Future.wait([
      for (var i = 0; i < 5; i++)
        c.saveSubmission('Day', 'S$i', [Uint8List(3)]),
    ]);
    expect(c.usage['2026-12-03']!.toJson(), {
      'input': 150,
      'output': 25,
      'requests': 2,
    });
    final restarted = AppController(store);
    await restarted.initialize();
    expect(restarted.usage['2026-12-04']!.total, 2);
    expect(restarted.usage['2026-12-03']!.requests, 2);
    expect(restarted.submissions, hasLength(5));
    expect(
      jsonDecode(File('${dir.path}/state.json').readAsStringSync()),
      isA<Map>(),
    );
  });

  test('ranges are zero-filled and numbers are formatted', () {
    final range = usageRange(
      {'2026-12-02': const DailyUsage(input: 5, output: 1, requests: 1)},
      3,
      today: DateTime(2026, 12, 3, 15),
    );
    expect(range.map((d) => dayKey(d.day)), [
      '2026-12-01',
      '2026-12-02',
      '2026-12-03',
    ]);
    expect(range.map((d) => d.usage.total), [0, 6, 0]);
    expect(groupDigits(1234567), '1,234,567');
    expect(compact(950), '950');
    expect(compact(1200), '1.2K');
    expect(compact(34000), '34K');
    expect(compact(1500000), '1.5M');
  });

  testWidgets('usage table keeps both date formats on one line at 360dp', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final year = DateTime.now().year;
    final days = [
      for (final y in [year, year - 1])
        (day: DateTime(y, 12, 16), usage: const DailyUsage(requests: 1)),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Panel(child: UsageTable(days)),
          ),
        ),
      ),
    );
    for (final d in days) {
      final label = formatDate(d.day);
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: label.length),
      );
      expect(boxes.map((box) => box.top).toSet(), hasLength(1));
      expect(
        boxes.last.right,
        lessThanOrEqualTo(paragraph.size.width.ceilToDouble()),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('usage tab shows totals, a table and a tooltip per day', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = AppController(LocalStore(Directory.systemTemp));
    final today = DateTime.now();
    c.usage = {
      dayKey(today): const DailyUsage(input: 12000, output: 3456, requests: 3),
      dayKey(today.subtract(const Duration(days: 2))): const DailyUsage(
        input: 1000,
        output: 500,
        requests: 1,
      ),
      dayKey(today.subtract(const Duration(days: 60))): const DailyUsage(
        input: 9,
        output: 1,
        requests: 1,
      ),
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: UsageScreen(controller: c)),
        ),
      ),
    );
    expect(find.text('15,456 토큰'), findsOneWidget, reason: 'today total');
    expect(
      find.text('16,956 토큰'),
      findsNWidgets(2),
      reason: 'last 7 and 30 days',
    );
    expect(find.text('16,966 토큰'), findsOneWidget, reason: 'all time');
    expect(find.text('요청 5회'), findsOneWidget);
    // Cards without a request count are as tall as those with one.
    final heights = {
      for (final label in ['오늘', '최근 7일', '최근 30일', '전체'])
        tester
            .getSize(
              find.ancestor(of: find.text(label), matching: find.byType(Panel)),
            )
            .height,
    };
    expect(heights, hasLength(1));
    // Default view is the chart in a single daily-token panel (4 summary cards + 1 panel).
    expect(find.byType(Panel), findsNWidgets(5));
    expect(find.byType(UsageChart), findsOneWidget);
    expect(find.byType(UsageTable), findsNothing);
    expect(find.byTooltip('그래프'), findsOneWidget);
    expect(find.byTooltip('표'), findsOneWidget);
    expect(
      tester.widget<Icon>(find.byIcon(Icons.bar_chart)).semanticLabel,
      '그래프',
    );
    expect(
      tester
          .widget<Icon>(find.byIcon(Icons.table_chart_outlined))
          .semanticLabel,
      '표',
    );
    expect(find.bySemanticsLabel('그래프'), findsOneWidget);
    expect(find.bySemanticsLabel('표'), findsOneWidget);
    final chart = tester.getRect(find.byType(UsageChart));
    await tester.tapAt(Offset(chart.right - 6, chart.center.dy));
    await tester.pump();
    expect(find.textContaining('합계 15,456 · 요청 3회'), findsOneWidget);
    // Switch to the table in the same panel.
    await tester.tap(find.byTooltip('표'));
    await tester.pumpAndSettle();
    expect(find.byType(UsageChart), findsNothing);
    expect(find.byType(UsageTable), findsOneWidget);
    expect(find.text(formatDate(today)), findsOneWidget);
    expect(
      find.text(formatDate(today.subtract(const Duration(days: 60)))),
      findsNothing,
      reason: 'outside the 30-day table',
    );
    await tester.tap(find.text('90일'));
    await tester.pumpAndSettle();
    expect(
      find.text(formatDate(today.subtract(const Duration(days: 60)))),
      findsOneWidget,
    );
    // Switch back to the chart.
    await tester.tap(find.byTooltip('그래프'));
    await tester.pumpAndSettle();
    expect(find.byType(UsageChart), findsOneWidget);
    expect(find.byType(UsageTable), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('usage view toggle persists across tabs during the session', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dir = Directory.systemTemp.createTempSync('wordmark-usage-nav');
    addTearDown(() => dir.deleteSync(recursive: true));
    final c = AppController(LocalStore(dir));
    c.usage = {
      dayKey(DateTime.now()): const DailyUsage(
        input: 100,
        output: 50,
        requests: 1,
      ),
    };
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.text('설정').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('토큰 사용량').last);
    await tester.pumpAndSettle();
    expect(find.byType(UsageChart), findsOneWidget);
    expect(find.byType(UsageTable), findsNothing);

    await tester.tap(find.byTooltip('표'));
    await tester.pumpAndSettle();
    expect(find.byType(UsageTable), findsOneWidget);
    expect(find.byType(UsageChart), findsNothing);

    // Navigate to another tab and come back; table selection stays active.
    await tester.tap(find.text('설정').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('토큰 사용량').last);
    await tester.pumpAndSettle();
    expect(find.byType(UsageTable), findsOneWidget);
    expect(find.byType(UsageChart), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('usage screen keeps empty notice in both graph and table views', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = AppController(LocalStore(Directory.systemTemp));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: UsageScreen(controller: c)),
        ),
      ),
    );
    expect(find.text('사용 기록 없음'), findsOneWidget);
    expect(find.byType(UsageChart), findsNothing);
    expect(find.byType(UsageTable), findsNothing);

    await tester.tap(find.byTooltip('표'));
    await tester.pumpAndSettle();
    expect(find.text('사용 기록 없음'), findsOneWidget);
    expect(find.byType(UsageTable), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
