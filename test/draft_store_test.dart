import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/draft_store.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/domain/editor_draft.dart';

class FailingDraftStore extends DraftStore {
  bool fail = true;
  FailingDraftStore(super.root);
  @override
  Future<void> save(DraftKind kind, EditorDraft draft) async {
    if (fail && kind == DraftKind.key) {
      throw const FileSystemException('disk full');
    }
    await super.save(kind, draft);
  }
}

void main() {
  test('drafts restore photos, crop undo, order, input and editing target after restart', () async {
    final root = await Directory.systemTemp.createTemp('draft-roundtrip');
    addTearDown(() => root.delete(recursive: true));
    final c = AppController(LocalStore(root));
    final original = Uint8List.fromList([1, 2, 3]);
    final cropped = Uint8List.fromList([4, 5]);
    final other = Uint8List.fromList([6, 7]);
    c.updateDraft(
      DraftKind.key,
      EditorDraft(
        name: 'Draft',
        answers: '1,apple',
        sheetId: 'sheet',
        selected: 1,
        photos: [
          DraftPhoto(original: cropped, prepared: cropped, uncropped: original),
          DraftPhoto(
            original: other,
            prepared: other,
            cropFailed: true,
            scanned: true,
          ),
        ],
      ),
    );
    c.updateDraft(
      DraftKind.submission,
      EditorDraft(
        name: 'Exam',
        student: 'Student',
        submissionId: 'attempt',
        photos: [
          DraftPhoto(
            original: original,
            prepared: cropped,
            uncropped: other,
            scanned: true,
          ),
        ],
      ),
    );
    await c.flushDrafts();
    final restored = AppController(LocalStore(root));
    await restored.initialize();
    final key = restored.drafts[DraftKind.key]!;
    expect(key.name, 'Draft');
    expect(key.answers, '1,apple');
    expect(key.sheetId, 'sheet');
    expect(key.selected, 1);
    expect(key.photos.first.prepared, cropped);
    expect(key.photos.first.uncropped, original);
    expect(key.photos.last.prepared, other);
    expect(key.photos.last.cropFailed, isTrue);
    expect(key.photos.last.scanned, isTrue);
    final submission = restored.drafts[DraftKind.submission]!;
    expect(submission.student, 'Student');
    expect(submission.photos.single.scanned, isTrue);
    expect(submission.submissionId, 'attempt');
    expect(submission.photos.single.original, original);
    expect(submission.photos.single.prepared, cropped);
    expect(submission.photos.single.uncropped, other);
    // Subsequent edits and clearing only affect the matching editor's files.
    restored.updateDraft(DraftKind.key, const EditorDraft());
    await restored.flushDrafts();
    final files = await Directory('${root.path}/drafts/key').list().toList();
    expect(files.where((f) => f.path.endsWith('.bin')), isEmpty);
    expect(
      (await DraftStore(root).load(DraftKind.submission))!
          .photos
          .single
          .original,
      original,
    );
    expect((await DraftStore(root).load(DraftKind.key))!.isEmpty, isTrue);
  });

  test(
    'rapid updates save the latest text and failed drafts can be retried',
    () async {
      final root = await Directory.systemTemp.createTemp('draft-retry');
      addTearDown(() => root.delete(recursive: true));
      final store = FailingDraftStore(root);
      final c = AppController(LocalStore(root), draftStore: store);
      c.updateDraft(DraftKind.key, const EditorDraft(name: 'first'));
      c.updateDraft(DraftKind.key, const EditorDraft(name: 'latest'));
      c.updateDraft(
        DraftKind.submission,
        const EditorDraft(student: 'Student'),
      );
      await c.flushDrafts();
      expect(c.drafts[DraftKind.key]!.name, 'latest');
      expect(
        c.draftError,
        isNotNull,
        reason: 'another editor saving must not hide a failed draft',
      );
      store.fail = false;
      c.updateDraft(DraftKind.key, c.drafts[DraftKind.key]!);
      await c.flushDrafts();
      expect(c.draftError, isNull);
      expect((await DraftStore(root).load(DraftKind.key))!.name, 'latest');
    },
  );
}
