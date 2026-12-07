import 'dart:typed_data';

enum DraftKind { key, submission }

class DraftPhoto {
  final Uint8List original, prepared;
  final Uint8List? uncropped;
  final bool cropFailed, scanned;
  const DraftPhoto({
    required this.original,
    required this.prepared,
    this.uncropped,
    this.cropFailed = false,
    this.scanned = false,
  });
}

class EditorDraft {
  final String name, student;

  /// Answer-key text typed instead of photos, and whether the key editor
  /// is showing the text input.
  final String text;
  final bool typing;
  final String? sheetId, keyName, submissionId;
  final int selected;
  final List<DraftPhoto> photos;
  const EditorDraft({
    this.name = '',
    this.student = '',
    this.text = '',
    this.typing = false,
    this.sheetId,
    this.keyName,
    this.submissionId,
    this.selected = 0,
    this.photos = const [],
  });
  bool get isEmpty =>
      name.isEmpty &&
      student.isEmpty &&
      text.isEmpty &&
      !typing &&
      photos.isEmpty &&
      sheetId == null &&
      keyName == null &&
      submissionId == null;
}
