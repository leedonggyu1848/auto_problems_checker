import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/domain/editor_draft.dart';
import 'package:wordmark/domain/photo_editor_controller.dart';

void main() {
  test('restore prepares the uncut source and clears crop history', () async {
    final original = Uint8List.fromList([1]);
    final cut = Uint8List.fromList([2]);
    final prepared = Uint8List.fromList([3]);
    final editor = PhotoEditorController(
      prepare: (source) async {
        expect(source, same(original));
        return prepared;
      },
    );
    addTearDown(editor.dispose);
    final photo = await editor.restore(
      DraftPhoto(
        original: cut,
        prepared: cut,
        uncropped: original,
        scanned: true,
        cropFailed: true,
      ),
    );
    expect(photo.original, same(original));
    expect(photo.prepared, same(prepared));
    expect(photo.uncropped, isNull);
    expect(photo.scanned, isTrue);
    expect(photo.cropFailed, isFalse);
    expect(await editor.restore(photo), same(photo));
  });
  test('move and remove preserve photo metadata and clamp selection', () {
    final bytes = Uint8List(1);
    final scanned = DraftPhoto(original: bytes, prepared: bytes, scanned: true);
    final editor = PhotoEditorController(prepare: (p) async => p);
    addTearDown(editor.dispose);
    editor.photos.addAll([
      scanned,
      DraftPhoto(original: bytes, prepared: bytes),
    ]);
    editor.move(0, 1);
    expect(editor.selected, 1);
    expect(editor.photos.last, same(scanned));
    editor.remove(0);
    expect(editor.selected, 0);
    expect(editor.photos.single.scanned, isTrue);
    editor.remove(0);
    expect(editor.selected, 0);
  });
}
