import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../domain/grading_status.dart';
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
  _View view = const _View(0);
  int get page => view.page;
  final history = <({_View view, _ListFilters? filters})>[];
  final captureKey = GlobalKey<CaptureScreenState>();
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
  static const resultPage = 5;
  static const list = _View(1, mode: _Grading.list);
  DateTime? _exitAsked;

  int get tab {
    if (page == apiSettingsPage || page == usagePage) return settingsPage;
    if (page == resultPage) return history.lastOrNull?.view.page ?? 1;
    return page;
  }

  @override
  void initState() {
    super.initState();
    widget.controller.openPhotoArchive = archive ? () => go(archivePage) : null;
  }

  @override
  void dispose() {
    widget.controller.openPhotoArchive = null;
    super.dispose();
  }

  void show(_View next) {
    final c = widget.controller;
    setState(() {
      view = next;
      if (next.page == 1) {
        c.gradingView = next.isList;
        c.gradingListDetail = next.mode == _Grading.exam;
        if (c.gradingListDetail) c.gradingListExam = next.id;
      } else if (next.page == resultPage) {
        c.current = c.results.where((r) => r.id == next.id).firstOrNull;
      }
    });
  }

  void push(_View next, {_ListFilters? filters}) {
    if (view == next) return;
    history.add((
      view: page == resultPage
          ? _View(resultPage, id: widget.controller.current?.id)
          : view,
      filters: filters,
    ));
    if (history.length > 50) history.removeAt(0);
    show(next);
  }

  void go(int n) {
    if (page == n) return;
    if (n == 1 && widget.controller.gradingView) {
      final restoreDetail = widget.controller.gradingListDetail;
      push(list);
      widget.controller.gradingListDetail = restoreDetail;
    } else {
      push(_View(n));
    }
  }

  void openExam(String exam) {
    final next = _View(1, mode: _Grading.exam, id: exam);
    if (view.mode == _Grading.exam) {
      if (view != next) show(next);
      return;
    }
    final c = widget.controller;
    push(
      next,
      filters: (
        status: c.gradingListFilter,
        search: c.gradingListSearch,
        date: c.gradingListDate,
      ),
    );
  }

  void closeEdit() {
    if (view.mode == _Grading.edit) {
      back();
    } else {
      // A persisted draft can open in the save form on app startup.
      captureKey.currentState?.clearEdit();
      show(list);
    }
  }

  void openResult() =>
      push(_View(resultPage, id: widget.controller.current?.id));

  void toList() {
    if (history.lastOrNull?.view.isList == true) {
      back();
    } else {
      show(list);
    }
  }

  void back() {
    final c = widget.controller;
    if (c.busy) return;
    if (view.mode == _Grading.edit) captureKey.currentState?.clearEdit();
    while (history.isNotEmpty) {
      final entry = history.removeLast();
      final previous = entry.view;
      if (previous.page == resultPage &&
          !c.results.any((r) => r.id == previous.id)) {
        continue;
      }
      if (previous.mode == _Grading.exam &&
          !c.submissions.any((s) => s.exam == previous.id)) {
        continue;
      }
      if (page == resultPage && previous.isList) {
        c.gradingListRevealId = c.current?.id;
      }
      if (entry.filters case final filters?) {
        c.gradingListSearch = filters.search;
        c.gradingListDate = filters.date;
        c.gradingListFilter = filters.status;
      }
      show(previous);
      return;
    }
    if (page != 0) {
      show(const _View(0));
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
                push(const _View(1));
              },
              onSettings: () => go(apiSettingsPage),
            ),
            CaptureScreen(
              key: captureKey,
              onSelectView: (isList) => push(isList ? list : const _View(1)),
              onOpenExam: openExam,
              onOpenEdit: (id) => push(_View(1, mode: _Grading.edit, id: id)),
              onCloseEdit: closeEdit,
              onBackFromExam: back,
              controller: c,
              initialExamName: initialExamName,
              onResult: openResult,
              onSettings: () => go(apiSettingsPage),
            ),
            TrendScreen(controller: c, onResult: openResult),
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
              onDeleted: back,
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
                key: PageStorageKey(view),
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

enum _Grading { list, exam, edit }

class _View {
  const _View(this.page, {this.mode, this.id});
  final int page;
  final _Grading? mode;
  final String? id;
  bool get isList => mode == _Grading.list || mode == _Grading.exam;

  @override
  bool operator ==(Object other) =>
      other is _View &&
      other.page == page &&
      other.mode == mode &&
      other.id == id;
  @override
  int get hashCode => Object.hash(page, mode, id);
}

typedef _ListFilters = ({
  GradingListFilter status,
  String search,
  DateTime? date,
});
