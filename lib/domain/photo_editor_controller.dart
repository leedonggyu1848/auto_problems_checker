import 'package:flutter/foundation.dart';

import 'editor_draft.dart';

class PhotoEditorController extends ChangeNotifier {
  final List<DraftPhoto> photos = [];
  int selected = 0;
  final Future<Uint8List> Function(Uint8List) prepare;
  PhotoEditorController({required this.prepare});

  Future<DraftPhoto> restore(DraftPhoto photo) async {
    final original = photo.uncropped;
    if (original == null) return photo;
    return DraftPhoto(
      original: original,
      prepared: await prepare(original),
      scanned: photo.scanned,
    );
  }

  void remove(int index) {
    photos.removeAt(index);
    selected = photos.isEmpty ? 0 : selected.clamp(0, photos.length - 1);
    notifyListeners();
  }

  void move(int index, int offset) {
    final photo = photos.removeAt(index);
    photos.insert(index + offset, photo);
    selected = index + offset;
    notifyListeners();
  }
}
