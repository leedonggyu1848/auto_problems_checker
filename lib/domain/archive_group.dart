import 'models.dart';

class ArchiveGroup {
  final String id, exam;
  final List<String> paths;
  final GradeResult? result;
  final int attempt;

  /// When the photos were saved: the submission's save time for an answer,
  /// the creation time for a key; null when it cannot be told.
  final DateTime? date;
  const ArchiveGroup(
    this.id,
    this.exam,
    this.paths, {
    this.result,
    this.attempt = 0,
    this.date,
  });
  bool get isKey => result == null;
}

/// A batch of photo moves owned by the controller, so it keeps going and
/// keeps its outcome when the archive screen is left.
class ArchiveTransfer {
  ArchiveTransfer({required this.upload, required this.total});
  final bool upload;
  final int total;
  int done = 0, bytes = 0;
  bool running = true, stopping = false;
  String? error;
}
