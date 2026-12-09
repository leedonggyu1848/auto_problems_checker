import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import 'widgets.dart';
import 'key_screen.dart';
import 'capture_screen.dart';
import 'result_screen.dart';
import 'settings_screen.dart';
import 'api_settings_screen.dart';
import 'trend_screen.dart';
import 'usage_screen.dart';
import 'photo_archive_screen.dart';

class WordmarkApp extends StatelessWidget {
  final AppController controller;
  const WordmarkApp({required this.controller, super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Wordmark',
    locale: const Locale('ko'),
    supportedLocales: const [Locale('ko')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: green,
        surface: background,
        error: failureColor,
      ),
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
  String? initialExamName;

  /// Whether this platform offers the Drive photo archive. Where it does
  /// not, the fourth tab stays token usage as it was before the archive.
  bool get archive => widget.controller.archive.drive.available;
  List<String> get labels => [
    '답안지',
    '채점하기',
    '성적 추이',
    archive ? '사진 보관' : '사용량',
    '설정',
  ];
  List<IconData> get icons => [
    Icons.library_books_outlined,
    Icons.document_scanner_outlined,
    Icons.show_chart,
    archive ? Icons.cloud_outlined : Icons.bar_chart,
    Icons.settings_outlined,
  ];
  static const settingsPage = 4;
  static const apiSettingsPage = 6;
  static const archivePage = 3;
  static const usagePage = 7;
  static const _gradingList = (page: 1, list: true);

  /// The result screen has no tab of its own: it opens from the grading
  /// list or trend screen, and the originating tab stays highlighted while
  /// it is shown.
  static const resultPage = 5;
  int get tab {
    if (page == apiSettingsPage || page == usagePage) return settingsPage;
    if (page != resultPage) return page;
    final from = history.lastOrNull?.page;
    return from != null && from < resultPage ? from : 1;
  }

  /// Back to the grading list: a step back when the result was opened from
  /// it, so the list is not stacked again behind the result.
  void toList() {
    if (history.lastOrNull == _gradingList) return back();
    widget.controller.gradingView = true;
    go(1);
  }

  /// Screens visited before the current one, most recent last, so the
  /// system back button can return to them. The grading tab counts its
  /// save form and grading list as separate screens.
  final history = <_View>[];
  late _View _at;
  DateTime? _exitAsked;

  _View get _now =>
      (page: page, list: page == 1 && widget.controller.gradingView);

  @override
  void initState() {
    super.initState();
    widget.controller.openPhotoArchive = archive ? () => go(archivePage) : null;
    _at = _now;
    widget.controller.addListener(_track);
  }

  @override
  void dispose() {
    widget.controller.openPhotoArchive = null;
    widget.controller.removeListener(_track);
    super.dispose();
  }

  /// Records the screen being left whenever the visible screen changes.
  void _track() {
    final now = _now;
    if (now == _at) return;
    history.add(_at);
    if (history.length > 50) history.removeAt(0);
    _at = now;
  }

  void go(int n) {
    _rememberResult(
      returningToList:
          n == _gradingList.page &&
          widget.controller.gradingView &&
          history.lastOrNull == _gradingList,
    );
    setState(() => page = n);
    _track();
  }

  void _rememberResult({required bool returningToList}) {
    if (page == resultPage) {
      final c = widget.controller;
      c.gradingListRevealId = returningToList ? c.current?.id : null;
    }
  }

  /// Returns to the previous screen, then to the first tab, and only then
  /// leaves the app after a second press.
  void back() {
    final c = widget.controller;
    if (c.busy) return;
    while (history.isNotEmpty) {
      final previous = history.removeLast();
      if (previous == _now) continue;
      _rememberResult(returningToList: previous == _gradingList);
      page = previous.page;
      _at = previous;
      if (previous.page == 1) c.gradingView = previous.list;
      setState(() {});
      return;
    }
    if (page != 0) {
      _rememberResult(returningToList: false);
      page = 0;
      _at = _now;
      setState(() {});
      return;
    }
    final now = DateTime.now();
    final asked = _exitAsked;
    if (asked != null && now.difference(asked) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _exitAsked = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('한 번 더 누르면 종료됩니다'),
          duration: Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      return LayoutBuilder(
        builder: (context, size) {
          final wide = size.maxWidth >= 900;
          final rail = size.maxWidth >= 600;
          final screens = [
            KeyScreen(
              controller: c,
              onGradeExam: (name) => initialExamName = name,
              onGrade: () {
                c.gradingView = false;
                go(1);
              },
              onSettings: () => go(apiSettingsPage),
            ),
            CaptureScreen(
              controller: c,
              initialExamName: initialExamName,
              onResult: () => go(resultPage),
              onSettings: () => go(apiSettingsPage),
            ),
            TrendScreen(controller: c, onResult: () => go(resultPage)),
            if (archive)
              PhotoArchiveScreen(
                controller: c,
                padding: EdgeInsets.all(wide ? 32 : 16),
              )
            else
              UsageScreen(controller: c),
            SettingsScreen(
              controller: c,
              onUsage: archive ? () => go(usagePage) : null,
              onApiSettings: () => go(apiSettingsPage),
            ),
            ResultScreen(
              controller: c,
              onNext: toList,
              padding: EdgeInsets.all(wide ? 32 : 16),
            ),
            ApiSettingsScreen(controller: c, onBack: back),
            UsageScreen(controller: c, onBack: back),
          ];
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) back();
            },
            child: Scaffold(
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
                        selectedIndex: tab,
                        onDestinationSelected: c.busy ? null : go,
                      ),
                    _screenContent(c, wide, screens),
                  ],
                ),
              ),
              bottomNavigationBar: rail
                  ? null
                  : NavigationBar(
                      selectedIndex: tab,
                      onDestinationSelected: c.busy ? null : go,
                      destinations: List.generate(
                        labels.length,
                        (i) => NavigationDestination(
                          icon: Icon(icons[i]),
                          label: labels[i],
                        ),
                      ),
                    ),
            ),
          );
        },
      );
    },
  );
  Widget _screenContent(
    AppController c,
    bool wide,
    List<StatefulWidget> screens,
  ) => Expanded(
    child: Column(
      children: [
        if (c.draftError != null)
          MaterialBanner(
            content: Text(c.draftError!),
            actions: [
              TextButton(
                onPressed: () async {
                  for (final entry in Map.of(c.drafts).entries) {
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
          child: Stack(
            children: [
              Positioned.fill(child: _pageBody(c, wide, screens)),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: BusyOverlay(
                  busy: c.busy,
                  phase: c.phase,
                  run: c.busyRun,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget _pageBody(AppController c, bool wide, List<StatefulWidget> screens) =>
      AbsorbPointer(
        absorbing: c.busy,
        child: page == resultPage || (archive && page == archivePage)
            // These screens limit their own content width so their
            // action bars can span the whole window.
            ? screens[page]
            : SingleChildScrollView(
                key: page == apiSettingsPage
                    ? const ValueKey(apiSettingsPage)
                    : null,
                padding: EdgeInsets.all(wide ? 32 : 16),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1200),
                    child: screens[page],
                  ),
                ),
              ),
      );
}

/// Progress for short blocking work, drawn over the page so it never moves
/// the content. The bar is announced right away; the visible phase text
/// waits [textDelay] so quick saves do not flash it.
class BusyOverlay extends StatefulWidget {
  final bool busy;
  final String phase;

  /// Identifies the current task; a new value restarts the text delay so
  /// each task gets its own delay even when tasks start back to back.
  final int run;
  final Duration textDelay;
  const BusyOverlay({
    required this.busy,
    required this.phase,
    this.run = 0,
    this.textDelay = const Duration(milliseconds: 400),
    super.key,
  });
  @override
  State<BusyOverlay> createState() => _BusyOverlayState();
}

class _BusyOverlayState extends State<BusyOverlay> {
  Timer? timer;
  bool showText = false;

  @override
  void initState() {
    super.initState();
    if (widget.busy) start();
  }

  @override
  void didUpdateWidget(BusyOverlay old) {
    super.didUpdateWidget(old);
    if (widget.busy && (!old.busy || widget.run != old.run)) start();
    if (!widget.busy && old.busy) {
      timer?.cancel();
      showText = false;
    }
  }

  void start() {
    timer?.cancel();
    showText = false;
    timer = Timer(widget.textDelay, () {
      if (mounted && widget.busy) setState(() => showText = true);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.busy) return const SizedBox.shrink();
    return IgnorePointer(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            liveRegion: true,
            child: LinearProgressIndicator(semanticsLabel: widget.phase),
          ),
          if (showText && widget.phase.isNotEmpty)
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Material(
                  elevation: 2,
                  borderRadius: BorderRadius.circular(16),
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Text(widget.phase),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

typedef _View = ({int page, bool list});
