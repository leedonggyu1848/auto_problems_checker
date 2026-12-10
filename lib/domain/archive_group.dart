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
  ArchiveTransfer({required this.upload, required this.paths});
  final bool upload;

  /// Every photo of the batch in the order they move; the ones past [done]
  /// are what a retry picks up after a failure or a stop.
  final List<String> paths;
  int get total => paths.length;
  List<String> get remaining => paths.sublist(done);
  int done = 0, bytes = 0;
  bool running = true, stopping = false;
  String? error;
}
