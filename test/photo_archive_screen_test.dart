import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/drive_photos.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/app.dart';
import 'package:wordmark/ui/photo_archive_screen.dart';

class _Drive extends DrivePhotos {
  @override
  String clientId = 'test-client';
  @override
  String? accountId = 'teacher';
  @override
  String? accountEmail = 'a@school.kr';
  bool gated = true;
  final gates = <Completer<void>>[];
  @override
  Future<String> put(String path, Uint8List bytes, String checksum) async {
    if (gated) {
      final gate = Completer<void>();
      gates.add(gate);
      await gate.future;
    }
    return 'id-$path';
  }
}

final now = DateTime(2026, 12, 9, 12);

/// Two exams with one checked answer each, saved on Dec 3 and Dec 4, and
/// one key created on Dec 4.
AppController seed(Directory dir, {DrivePhotos? drive}) {
  final c = AppController(
    LocalStore(dir),
    photoDrive: drive ?? (_Drive()..gated = false),
  )..clock = () => now;
  String page(String rel) {
    final f = File('${dir.path}/$rel')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    return f.path;
  }

  final keyDay = DateTime(2026, 12, 4, 9);
  c.keys = [
    AnswerKey(
      '${keyDay.microsecondsSinceEpoch}',
      '국어',
      [],
      imagePaths: [page('keys/k/1/p1.jpg')],
    ),
    const AnswerKey('k2', '수학', []),
  ];
  final subs = <Submission>[];
  final results = <GradeResult>[];
  for (final (id, exam, student, saved) in [
    ('a', '국어', '가', DateTime(2026, 12, 3, 23)),
    ('b', '수학', '나', DateTime(2026, 12, 4, 8)),
  ]) {
    final paths = [page('answers/$exam/$student/1/p1.jpg')];
    subs.add(
      Submission(
        id: id,
        exam: exam,
        student: student,
        attempt: 1,
        imagePaths: paths,
        savedAt: saved,
      ),
    );
    // Graded later than saved, so the filter must use the save date.
    results.add(
      GradeResult(
        id: id,
        exam: exam,
        student: student,
        imagePaths: paths,
        date: DateTime(2026, 12, 8),
        items: const [],
        checked: true,
      ),
    );
  }
  c.submissions = subs;
  c.results = results;
  return c;
}

Future<void> pump(WidgetTester tester, AppController c) async {
  // The screen measures photos with real file IO, which only completes
  // outside the fake test clock.
  await tester.runAsync(() async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: c,
            builder: (_, _) => PhotoArchiveScreen(controller: c),
          ),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
  });
  await tester.pumpAndSettle();
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('archive-screen'));
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets(
    'nothing starts selected and filters keep the selection and the open exam',
    (tester) async {
      final c = seed(dir);
      await pump(tester, c);
      expect(find.text('Drive로 이동 0장'), findsOneWidget);

      await tester.tap(find.text('국어').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      expect(find.text('Drive로 이동 1장'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '가');
      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '전체'));
      await tester.pumpAndSettle();
      expect(find.text('← 시험 목록'), findsOneWidget, reason: 'stays in the exam');
      expect(find.text('Drive로 이동 1장'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '없는 학생');
      await tester.pumpAndSettle();
      expect(find.text('검색·필터 조건에 맞는 답안이 없습니다.'), findsOneWidget);
      expect(find.textContaining('숨겨진 선택 1건 제외'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(find.text('Drive로 이동 1장'), findsOneWidget);
      c.dispose();
    },
  );

  testWidgets('a picked day lists only that day by save date, keys included', (
    tester,
  ) async {
    final c = seed(dir);
    await pump(tester, c);
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    await tester.tap(find.text('날짜'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('하루'),
      findsNWidgets(2),
      reason: 'the chip and the condition summary',
    );
    expect(find.text('수학'), findsOneWidget, reason: 'saved Dec 4');
    expect(find.text('국어'), findsOneWidget, reason: 'only the Dec 4 key');
    expect(find.text('시험 1개 · 답안지 1개'), findsOneWidget);
    c.dispose();
  });

  testWidgets(
    'a transfer outlives the screen and its outcome shows on return',
    (tester) async {
      final drive = _Drive();
      final c = seed(dir, drive: drive);
      c.keys = [...c.keys, const AnswerKey('k3', '국어', [])];
      final paths = [for (final s in c.submissions) ...s.imagePaths];
      late Future<void> running;
      await tester.runAsync(() async {
        running = c.transferPhotos(
          paths,
          upload: true,
          sizes: {for (final p in paths) p: 3},
        );
        while (drive.gates.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      });
      await pump(tester, c);
      expect(find.text('업로드 중 0/2장'), findsOneWidget);
      await tester.pumpWidget(const SizedBox()); // leave the tab
      await tester.runAsync(() async {
        for (var i = 0; i < 2; i++) {
          while (drive.gates.length <= i) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          drive.gates[i].complete();
        }
        await running;
      });
      expect(c.archiveTransfer!.done, 2);
      expect(paths.every((p) => !File(p).existsSync()), isTrue);
      await pump(tester, c);
      expect(find.textContaining('2장 이동'), findsOneWidget);
      c.dispose();
    },
  );

  testWidgets(
    'photos archived under another account cannot be picked for download',
    (tester) async {
      final drive = _Drive()..gated = false;
      final c = seed(dir, drive: drive);
      final [a, b] = [for (final s in c.submissions) s.imagePaths.single];
      await tester.runAsync(() async {
        await c.archive.move(a, upload: true, eligible: () => true);
        drive
          ..accountId = 'other'
          ..accountEmail = 'b@school.kr';
        await c.archive.move(b, upload: true, eligible: () => true);
        drive
          ..accountId = 'teacher'
          ..accountEmail = 'a@school.kr';
      });
      expect(c.archive.downloadable(a), isTrue);
      expect(c.archive.downloadable(b), isFalse);
      expect(c.archive.ownerEmail(b), 'b@school.kr');

      await pump(tester, c);
      await tester.tap(find.text('Drive → 기기'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('다른 계정에 보관된 사진 1장 · b@school.kr'),
        findsOneWidget,
      );
      expect(find.textContaining('다른 계정 1장'), findsOneWidget);

      // Selecting everything takes only what this account can bring back.
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      expect(find.text('내려받기 1장'), findsOneWidget);

      await tester.ensureVisible(find.text('수학'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('수학'));
      await tester.pumpAndSettle();
      expect(find.textContaining('다른 계정에 보관됨 · b@school.kr'), findsOneWidget);
      final row = tester.widget<ListTile>(
        find.ancestor(
          of: find.text('나 · 1회차'),
          matching: find.byType(ListTile),
        ),
      );
      expect(row.enabled, isFalse);
      c.dispose();
    },
  );

  testWidgets(
    'on a phone the list starts high and the action bar stays on screen',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = seed(dir);
      for (var i = 0; i < 12; i++) {
        final f = File('${dir.path}/keys/x$i/1/p1.jpg')
          ..createSync(recursive: true)
          ..writeAsBytesSync([1]);
        c.keys = [
          ...c.keys,
          AnswerKey('$i', '시험$i', [], imagePaths: [f.path]),
        ];
      }
      await pump(tester, c);
      expect(tester.getTopLeft(find.text('국어').first).dy, lessThan(420));
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -2000),
      );
      await tester.pumpAndSettle();
      expect(find.text('국어').hitTestable(), findsNothing, reason: 'scrolled');
      expect(find.text('Drive로 이동 0장').hitTestable(), findsOneWidget);
      expect(find.textContaining('선택 0건').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      c.dispose();
    },
  );

  testWidgets('an empty list says which conditions hide the movable photos', (
    tester,
  ) async {
    final c = seed(dir)..clock = () => DateTime(2026, 12, 5);
    await pump(tester, c);
    expect(find.text('지금 조건에 맞는 항목이 없습니다.'), findsOneWidget);
    expect(find.textContaining('조건에서 제외 3건 (기간 3건)'), findsOneWidget);
    expect(find.textContaining('지금 조건 0장'), findsOneWidget);
    await tester.tap(find.text('모두 보기'));
    await tester.pumpAndSettle();
    expect(find.text('국어'), findsWidgets);
    expect(find.textContaining('지금 조건 3장'), findsOneWidget);
    c.dispose();
  });

  testWidgets(
    'signed out, the archive asks the user to sign in to Google Drive',
    (tester) async {
      final drive = _Drive()..accountId = null;
      final c = seed(dir, drive: drive);
      await pump(tester, c);
      expect(find.text('Google Drive에 로그인하세요'), findsOneWidget);
      expect(find.textContaining('지금 옮길 수 있는 사진 3장'), findsOneWidget);
      final button = find.widgetWithText(FilledButton, 'Google Drive 로그인');
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      expect(find.text('Drive로 이동 0장'), findsNothing, reason: 'no list yet');

      drive.clientId = '';
      await pump(tester, c);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(find.textContaining('아직 지원하지 않습니다'), findsOneWidget);
      c.dispose();
    },
  );

  for (final supported in [true, false]) {
    testWidgets(
      'the fourth tab is ${supported ? 'the photo archive' : 'token usage'} when Drive sign-in is ${supported ? '' : 'not '}available',
      (tester) async {
        tester.view.physicalSize = const Size(1300, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final drive = _Drive()..accountId = null;
        if (!supported) drive.clientId = '';
        final c = AppController(LocalStore(dir), photoDrive: drive);
        await tester.pumpWidget(WordmarkApp(controller: c));
        await tester.pumpAndSettle();
        expect(find.text('사진 보관'), supported ? findsOneWidget : findsNothing);
        expect(find.text('사용량'), supported ? findsNothing : findsOneWidget);
        await tester.tap(find.text('설정').last);
        await tester.pumpAndSettle();
        expect(
          find.text('토큰 사용량'),
          supported ? findsOneWidget : findsNothing,
          reason: 'usage moves into settings only beside the archive',
        );
        c.dispose();
      },
    );
  }
}
