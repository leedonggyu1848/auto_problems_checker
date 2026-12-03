import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import 'widgets.dart';
import 'key_screen.dart';
import 'capture_screen.dart';
import 'result_screen.dart';
import 'settings_screen.dart';
import 'history_screen.dart';
import 'usage_screen.dart';

class WordmarkApp extends StatelessWidget {
  final AppController controller;
  const WordmarkApp({required this.controller, super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Wordmark',
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: green, surface: background),
      scaffoldBackgroundColor: background,
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
        filled: true,
        fillColor: Color(0xfffafbf8),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          backgroundColor: green,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
    ),
    home: AppShell(controller: controller),
  );
}

class AppShell extends StatefulWidget {
  final AppController controller;
  const AppShell({required this.controller, super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int page = 0;
  static const labels = ['답안지', '채점하기', '채점 결과', '채점 이력', '사용량', '설정'];
  static const icons = [
    Icons.library_books_outlined,
    Icons.document_scanner_outlined,
    Icons.check_circle_outline,
    Icons.history,
    Icons.bar_chart,
    Icons.settings_outlined,
  ];
  void go(int n) => setState(() => page = n);
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final screens = [
        KeyScreen(
          controller: c,
          onGrade: () {
            c.gradingView = false;
            go(1);
          },
        ),
        CaptureScreen(
          controller: c,
          onResult: () => go(2),
          onRequested: () => go(3),
          onSettings: () => go(5),
        ),
        ResultScreen(
          controller: c,
          onNext: () {
            c.gradingView = true;
            go(1);
          },
        ),
        HistoryScreen(controller: c, onOpen: () => go(2)),
        UsageScreen(controller: c),
        SettingsScreen(controller: c),
      ];
      return LayoutBuilder(
        builder: (context, size) {
          final wide = size.maxWidth >= 900;
          final rail = size.maxWidth >= 600;
          return Scaffold(
            body: SafeArea(
              child: Row(
                children: [
                  if (rail)
                    NavigationRail(
                      extended: wide,
                      minExtendedWidth: 210,
                      backgroundColor: const Color(0xffeef1e9),
                      leading: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          wide ? '◩ wordmark' : '◩',
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      destinations: List.generate(
                        labels.length,
                        (i) => NavigationRailDestination(
                          icon: Icon(icons[i]),
                          label: Text(labels[i]),
                        ),
                      ),
                      selectedIndex: page,
                      onDestinationSelected: c.busy ? null : go,
                    ),
                  Expanded(
                    child: Column(
                      children: [
                        if (c.busy)
                          LinearProgressIndicator(semanticsLabel: c.phase),
                        if (c.busy)
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: Text(c.phase),
                          ),
                        if (c.draftError != null)
                          MaterialBanner(
                            content: Text(c.draftError!),
                            actions: [
                              TextButton(
                                onPressed: () async {
                                  for (final entry in Map.of(
                                    c.drafts,
                                  ).entries) {
                                    c.updateDraft(entry.key, entry.value);
                                  }
                                  await c.flushDrafts();
                                },
                                child: const Text('임시 저장 재시도'),
                              ),
                            ],
                          ),
                        if (c.error != null || c.startupError != null)
                          MaterialBanner(
                            content: Text(c.error ?? c.startupError!),
                            actions: [
                              TextButton(
                                onPressed: () {
                                  c.error = null;
                                  c.startupError = null;
                                  setState(() {});
                                },
                                child: const Text('닫기'),
                              ),
                            ],
                          ),
                        Expanded(
                          child: AbsorbPointer(
                            absorbing: c.busy,
                            child: SingleChildScrollView(
                              padding: EdgeInsets.all(wide ? 32 : 16),
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 1200,
                                  ),
                                  child: screens[page],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: rail
                ? null
                : NavigationBar(
                    selectedIndex: page,
                    onDestinationSelected: c.busy ? null : go,
                    destinations: List.generate(
                      labels.length,
                      (i) => NavigationDestination(
                        icon: Icon(icons[i]),
                        label: labels[i],
                      ),
                    ),
                  ),
          );
        },
      );
    },
  );
}
