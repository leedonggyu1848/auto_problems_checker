import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wordmark/data/drive_photos.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/models.dart';

class _Drive extends DrivePhotos {
  @override
  String accountId = 'teacher';
  List<int> remote = [];
  bool fail = false;

  @override
  Future<String> put(String path, Uint8List bytes, String checksum) async {
    if (fail) throw const FormatException('checksum');
    remote = bytes;
    return 'photo';
  }

  @override
  Future<List<int>> get(String id) async => remote;
}

void main() {
  late Directory dir;
  late File page;
  late _Drive drive;
  late PhotoArchive archive;
  setUp(() {
    dir = Directory.systemTemp.createTempSync();
    page = File('${dir.path}/answers/exam/student/1/p1.jpg')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    drive = _Drive();
    archive = PhotoArchive(dir, drive);
  });
  tearDown(() => dir.deleteSync(recursive: true));
  Future<void> move(bool upload) =>
      archive.move(page.path, upload: upload, eligible: () => true);
  test('a moved photo keeps a small preview until it is forgotten', () async {
    page.writeAsBytesSync(img.encodeJpg(img.Image(width: 800, height: 1200)));
    await move(true);
    final thumb = archive.thumbnail(page.path)!;
    expect(thumb.existsSync(), isTrue);
    expect(img.decodeJpg(thumb.readAsBytesSync())!.width, 160);
    expect(archive.relative(thumb.path), isNull, reason: 'not a page');
    await archive.forget([page.path]);
    expect(thumb.existsSync(), isFalse);
  });
  test('a photo that cannot be shrunk still moves', () async {
    await move(true);
    expect(page.existsSync(), isFalse);
    expect(archive.thumbnail(page.path)!.existsSync(), isFalse);
  });
  test('verified move survives restart and restores all bytes', () async {
    await move(true);
    expect(page.existsSync(), isFalse);
    archive = PhotoArchive(dir, drive)..load();
    expect(archive.stored(page.path), isTrue);
    expect(
      File('${dir.path}/sync_index.json').readAsStringSync(),
      isNot(contains(dir.path)),
    );
    await move(false);
    expect(page.readAsBytesSync(), [1, 2, 3]);
  });
  test('failed upload or index commit keeps the original', () async {
    drive.fail = true;
    await expectLater(move(true), throwsFormatException);
    drive.fail = false;
    Directory('${dir.path}/sync_index.json.tmp').createSync();
    await expectLater(move(true), throwsA(isA<FileSystemException>()));
    expect(page.readAsBytesSync(), [1, 2, 3]);
  });
  test(
    'different account and corrupted download leave the destination empty',
    () async {
      await move(true);
      drive.accountId = 'other';
      await expectLater(move(false), throwsFormatException);
      drive.accountId = 'teacher';
      drive.remote = [9];
      await expectLater(move(false), throwsFormatException);
      expect(page.existsSync(), isFalse);
    },
  );
  test('only matching graded submissions and confirmed keys can move', () {
    final c = AppController(LocalStore(dir));
    final date = DateTime(2026, 12, 1);
    final base = Submission(
      id: 'ready',
      exam: 'exam',
      student: 'A',
      attempt: 1,
      imagePaths: [page.path],
      savedAt: date,
    );
    final result = GradeResult(
      id: base.id,
      exam: base.exam,
      student: base.student,
      imagePaths: base.imagePaths,
      date: date,
      items: [],
    );
    c.keys = [
      const AnswerKey('key', 'exam', [], imagePaths: ['key-page']),
    ];
    c.submissions = [base];
    c.results = [result];
    Iterable<String> ids() => c.archiveGroups(upload: true).map((g) => g.id);
    expect(ids(), ['ready', 'key/key']);
    c.submissions = [base.copyWith(error: () => 'failed')];
    expect(ids(), ['key/key']);
    c.submissions = [
      base.copyWith(imagePaths: ['edited']),
    ];
    expect(ids(), ['key/key']);
    c.submissions = [base];
    c.examKeys = {'exam': ''};
    expect(ids(), ['key/key']);
    c.keySheets = [
      KeySheet(
        id: 'sheet',
        exam: 'exam',
        imagePaths: ['key-page'],
        savedAt: date,
      ),
    ];
    expect(ids(), isEmpty);
    expect(c.archiveGroups(upload: false).first.paths, [page.path]);
    c.dispose();
  });
  test('forgetting an unreferenced path prevents a reused attempt finding an old photo', () async {
    await move(true);
    await archive.forget([page.path]);
    archive = PhotoArchive(dir, drive)..load();
    expect(archive.stored(page.path), isFalse);
    expect(archive.count, 0);
  });
  test('rejects draft, metadata and traversal paths', () {
    for (final p in [
      'drafts/p1.jpg',
      'state.json',
      'answers/../x/1/p1.jpg',
      'keys/x/1/state.json',
    ]) {
      expect(archive.relative('${dir.path}/$p'), isNull);
    }
  });
}
