import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/drive_photos.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/models.dart';
import 'package:wordmark/ui/photo_archive_screen.dart';

class _Drive extends DrivePhotos {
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
  final c = AppController(LocalStore(dir), photoDrive: drive)
    ..clock = () => now;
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
            builder: (_, _) =>
                SingleChildScrollView(child: PhotoArchiveScreen(controller: c)),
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
    await tester.tap(find.text('날짜'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('하루'), findsOneWidget);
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
}
