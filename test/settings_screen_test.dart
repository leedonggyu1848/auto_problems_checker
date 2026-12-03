import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/api_settings.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/ui/settings_screen.dart';

class FakeSettings extends ApiSettings {
  ApiConfig? saved;
  @override
  bool get injected => false;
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
                builder: (_, child) => SettingsScreen(controller: c),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(TextField), findsOneWidget);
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
      await tester.tap(find.text('openai').last);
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
                builder: (_, child) => SettingsScreen(controller: c),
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
}
