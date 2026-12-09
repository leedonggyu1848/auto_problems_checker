import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/api_settings.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/api_settings_screen.dart';
import 'package:wordmark/ui/app.dart';
import 'package:wordmark/ui/widgets.dart';

class FakeSettings extends ApiSettings {
  ApiConfig? saved;
  @override
  bool get injected => false;
  @override
  Future<ApiConfig?> load() async => saved;
  @override
  Future<void> save(ApiConfig c) async {
    saved = c;
  }
}

class FakeProvider extends VlmProvider {
  bool fail = false;
  final calls = <String>[];
  @override
  Future<List<ModelChoice>> listModels(Vendor vendor, String key) async {
    calls.add('${vendor.name}:$key');
    if (fail) throw const ApiFailure('목록 조회 실패');
    return [
      const ModelChoice('vision-a', 'Vision A'),
      const ModelChoice('vision-b', 'Vision B'),
    ];
  }

  @override
  Future<void> validate(ApiConfig config) async {}

  final probed = <String>[];
  @override
  Future<List<ReasoningOption>> probeReasoning(ApiConfig config) async {
    probed.add(config.model);
    return const [
      ReasoningOption.auto,
      ReasoningOption('low', '낮음', {'reasoning_effort': 'low'}),
      ReasoningOption('high', '높음', {'reasoning_effort': 'high'}),
    ];
  }
}

void main() {
  testWidgets('Android settings persists the default shooting method', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = LocalStore(dir);
    final c = AppController(store, settings: FakeSettings());
    addTearDown(c.dispose);

    Future<void> openSettings(AppController controller) async {
      await tester.pumpWidget(
        WordmarkApp(key: ObjectKey(controller), controller: controller),
      );
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
    }

    await openSettings(c);
    expect(find.text('Google 문서 스캐너'), findsOneWidget);
    final restarted = AppController(store, settings: FakeSettings());
    addTearDown(restarted.dispose);
    await tester.runAsync(() async {
      await tester.tap(find.text('기본 촬영 방식'));
      await tester.pumpAndSettle();
      final saved = Completer<void>();
      void onChange() {
        if (!c.busy && !saved.isCompleted) saved.complete();
      }

      c.addListener(onChange);
      await tester.tap(find.text('일반 카메라'));
      await saved.future;
      c.removeListener(onChange);
      await restarted.initialize();
    });
    await openSettings(restarted);
    expect(find.text('일반 카메라'), findsOneWidget);
  });

  testWidgets('settings shows the build version and opens saved API settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    PackageInfo.setMockInitialValues(
      appName: 'Wordmark',
      packageName: 'com.wordmark.wordmark',
      version: '9.8.7',
      buildNumber: '42',
      buildSignature: '',
    );
    final settings = FakeSettings(), provider = FakeProvider();
    const saved = ApiConfig(
      Vendor.gemini,
      'vision-a',
      'saved-key',
      reasoning: ReasoningOption('low', '낮음', {'reasoning_effort': 'low'}),
    );
    final c = AppController(
      LocalStore(Directory.systemTemp),
      settings: settings,
      provider: provider,
    )..config = saved;
    addTearDown(c.dispose);
    await tester.pumpWidget(WordmarkApp(controller: c));
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('앱 버전'), findsOneWidget);
    expect(find.text('9.8.7'), findsOneWidget);
    expect(find.text('모델 선택'), findsNothing);

    await tester.tap(find.widgetWithText(ListTile, 'API 설정'));
    await tester.pumpAndSettle();
    expect(find.text('모델 선택'), findsOneWidget);
    expect(find.text('vision-a'), findsOneWidget);
    expect(find.text('낮음'), findsOneWidget);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      4,
    );
    await tester.tap(find.text('모델 목록 불러오기'));
    await tester.pumpAndSettle();
    expect(provider.calls, ['gemini:saved-key']);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('9.8.7'), findsOneWidget);
    expect(find.text('모델 선택'), findsNothing);

    await tester.tap(find.widgetWithText(ListTile, 'API 설정'));
    await tester.pumpAndSettle();
    expect(find.text('vision-a'), findsOneWidget);
    expect(find.text('뒤로'), findsNothing);
    await tester.tap(find.bySemanticsLabel('뒤로'));
    await tester.pumpAndSettle();
    expect(find.text('9.8.7'), findsOneWidget);
  });

  testWidgets(
    'API settings places back icon left of heading and disables it while busy',
    (tester) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        final c = AppController(
          LocalStore(Directory.systemTemp),
          settings: FakeSettings(),
          provider: FakeProvider(),
        );
        addTearDown(c.dispose);
        var backed = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ListenableBuilder(
                  listenable: c,
                  builder: (_, _) =>
                      ApiSettingsScreen(controller: c, onBack: () => backed++),
                ),
              ),
            ),
          ),
        );

        final heading = find.byType(PageHeading);
        final title = find.descendant(
          of: heading,
          matching: find.text('API 설정'),
        );
        final backButton = find.descendant(
          of: heading,
          matching: find.byType(IconButton),
        );
        final backTooltip = find.descendant(
          of: heading,
          matching: find.byWidgetPredicate(
            (w) => w is Tooltip && w.message == '뒤로',
          ),
        );

        expect(find.text('뒤로'), findsNothing);
        expect(
          find.descendant(of: heading, matching: find.byType(TextButton)),
          findsNothing,
        );
        expect(backButton, findsOneWidget);
        expect(backTooltip, findsOneWidget);
        expect(find.bySemanticsLabel('뒤로'), findsOneWidget);
        expect(
          find.descendant(
            of: backButton,
            matching: find.byIcon(Icons.arrow_back),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<Tooltip>(backTooltip).excludeFromSemantics,
          isTrue,
        );
        expect(tester.widget<IconButton>(backButton).tooltip, isNull);
        expect(
          tester
              .widget<Icon>(
                find.descendant(
                  of: backButton,
                  matching: find.byIcon(Icons.arrow_back),
                ),
              )
              .semanticLabel,
          '뒤로',
        );
        final semantics = tester.getSemantics(backButton);
        expect(semantics.label, '뒤로');
        expect(semantics.tooltip, isEmpty);
        expect(
          tester.getTopRight(backButton).dx,
          lessThanOrEqualTo(tester.getTopLeft(title).dx),
        );
        expect(
          (tester.getCenter(backButton).dy - tester.getCenter(title).dy).abs(),
          lessThan(4),
        );

        final pending = Completer<void>();
        final running = c.run('작업 중', () => pending.future);
        await tester.pump();
        expect(tester.widget<IconButton>(backButton).onPressed, isNull);
        await tester.tap(backButton);
        await tester.pump();
        expect(backed, 0);

        pending.complete();
        await running;
        await tester.pumpAndSettle();
        expect(tester.widget<IconButton>(backButton).onPressed, isNotNull);
        await tester.longPress(backButton);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('뒤로'), findsOneWidget);
        await tester.tap(backButton);
        await tester.pump();
        expect(backed, 1);
      } finally {
        semanticsHandle.dispose();
      }
    },
  );

  testWidgets('settings places app version below all other settings items', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'Wordmark',
      packageName: 'com.wordmark.wordmark',
      version: '1.2.3',
      buildNumber: '1',
      buildSignature: '',
    );

    Future<void> expectVersionLast(
      TargetPlatform platform,
      List<String> expectedTitles,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      final c = AppController(
        LocalStore(Directory.systemTemp),
        settings: FakeSettings(),
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(WordmarkApp(key: ObjectKey(c), controller: c));
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();

      final tiles = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((tile) => (tile.title as Text).data)
          .toList();
      expect(tiles, expectedTitles);

      final versionTop = tester
          .getTopLeft(find.widgetWithText(ListTile, '앱 버전'))
          .dy;
      for (final title in expectedTitles.where((t) => t != '앱 버전')) {
        expect(
          versionTop,
          greaterThan(
            tester.getTopLeft(find.widgetWithText(ListTile, title)).dy,
          ),
        );
      }
    }

    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    // The test host offers no Drive sign-in, so usage is a tab rather than
    // a settings item; photo_archive_screen_test covers the other layout.
    await expectVersionLast(TargetPlatform.android, [
      '기본 촬영 방식',
      'API 설정',
      '정답지 사진 추출',
      '정답지 글자 추출',
      '학생 답안 채점',
      '앱 버전',
    ]);
    await expectVersionLast(TargetPlatform.macOS, [
      'API 설정',
      '정답지 사진 추출',
      '정답지 글자 추출',
      '학생 답안 채점',
      '앱 버전',
    ]);
  });

  testWidgets(
    'key loads dropdown, selection saves, changed key invalidates and failed fetch preserves config',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 1300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final settings = FakeSettings(), provider = FakeProvider();
      final c = AppController(
        LocalStore(Directory.systemTemp),
        settings: settings,
        provider: provider,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (_, child) =>
                    ApiSettingsScreen(controller: c, onBack: () {}),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('AI 서비스'), findsOneWidget);
      expect(find.text('Provider'), findsNothing);
      expect(find.text('Gemini'), findsOneWidget);
      expect(find.text('gemini'), findsNothing);
      expect(find.textContaining('LLM_PROVIDER'), findsNothing);
      expect(find.textContaining('JSON'), findsNothing);
      expect(
        find.byTooltip(
          'JSON 파일: provider, model, api_key 항목\n'
          '.env 파일: LLM_PROVIDER, LLM_MODEL, LLM_API_KEY 항목\n'
          'provider에는 gemini, openai, claude 중 하나를 적습니다.',
        ),
        findsOneWidget,
        reason: 'the import button explains the file format',
      );
      await tester.tap(find.byTooltip('설정 파일 형식'));
      await tester.pump();
      expect(find.textContaining('LLM_PROVIDER, LLM_MODEL'), findsOneWidget);
      await tester.tap(find.byTooltip('설정 파일 형식'));
      await tester.pump();
      expect(find.textContaining('LLM_PROVIDER, LLM_MODEL'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, '연결 확인 후 저장'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), 'first-key');
      await tester.pumpAndSettle();
      await tester.tap(find.text('모델 목록 불러오기'));
      await tester.pumpAndSettle();
      expect(provider.calls, ['gemini:first-key']);
      expect(find.text('조회된 모델 없음'), findsNothing);
      expect(settings.saved, isNull);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vision B · vision-b').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('연결 확인 후 저장'));
      await tester.pumpAndSettle();
      expect(settings.saved!.model, 'vision-b');
      expect(settings.saved!.key, 'first-key');
      expect(find.text('연결됨 · Gemini'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'other-key');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, '연결 확인 후 저장'),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('Vision B · vision-b'), findsNothing);
      provider.fail = true;
      await tester.tap(find.text('모델 목록 불러오기'));
      await tester.pumpAndSettle();
      expect(c.error, '목록 조회 실패');
      expect(c.config!.key, 'first-key');
      provider.fail = false;
      await tester.tap(find.byType(DropdownButtonFormField<Vendor>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OpenAI').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(find.text('Vision B · vision-b'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'reasoning levels come from a probe and are saved with the model',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 1300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final settings = FakeSettings(), provider = FakeProvider();
      final c = AppController(
        LocalStore(Directory.systemTemp),
        settings: settings,
        provider: provider,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ListenableBuilder(
                listenable: c,
                builder: (_, child) =>
                    ApiSettingsScreen(controller: c, onBack: () {}),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField).first, 'key-1');
      await tester.pump();
      await tester.tap(find.text('모델 목록 불러오기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('모델 선택'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vision B · vision-b').last);
      await tester.pumpAndSettle();
      final level = find.byWidgetPredicate(
        (w) => w is DropdownButtonFormField<ReasoningOption>,
      );
      expect(
        tester
            .widget<DropdownButtonFormField<ReasoningOption>>(level)
            .onChanged,
        isNull,
      );
      await tester.tap(find.text('추론 수준 확인'));
      await tester.pumpAndSettle();
      expect(provider.probed, ['vision-b']);
      await tester.tap(level);
      await tester.pumpAndSettle();
      await tester.tap(find.text('낮음').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('연결 확인 후 저장'));
      await tester.pumpAndSettle();
      expect(settings.saved!.model, 'vision-b');
      expect(settings.saved!.reasoning!.fields, {'reasoning_effort': 'low'});
      expect(find.textContaining('추론 수준: 낮음'), findsOneWidget);
      await tester.tap(find.text('모델 선택'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vision A · vision-a').last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButtonFormField<ReasoningOption>>(level)
            .onChanged,
        isNull,
        reason: 'a different model needs a new probe',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'key sheets without an API show the notice that opens API settings',
    (tester) async {
      tester.view.physicalSize = const Size(1300, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = AppController(
        LocalStore(Directory.systemTemp),
        settings: FakeSettings(),
        provider: FakeProvider(),
      );
      addTearDown(c.dispose);
      c.keySheets = [
        KeySheet(
          id: 'sheet',
          exam: 'Day 5',
          imagePaths: const ['missing.jpg'],
          savedAt: DateTime(2026),
        ),
      ];
      await tester.pumpWidget(WordmarkApp(controller: c));
      await tester.pumpAndSettle();
      expect(find.text('API 미연결'), findsOneWidget);
      expect(find.text('모델 선택'), findsNothing);
      await tester.tap(find.widgetWithText(OutlinedButton, 'API 설정'));
      await tester.pumpAndSettle();
      expect(find.text('모델 선택'), findsOneWidget);
      expect(find.text('AI 서비스'), findsOneWidget);
      expect(
        tester
            .widget<NavigationRail>(find.byType(NavigationRail))
            .selectedIndex,
        4,
      );
      await tester.tap(find.bySemanticsLabel('뒤로'));
      await tester.pumpAndSettle();
      expect(find.text('API 미연결'), findsOneWidget, reason: 'back to keys');
    },
  );
}
