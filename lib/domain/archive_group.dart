import 'models.dart';

class ArchiveGroup {
  final String id, exam;
  final List<String> paths;
  final GradeResult? result;
  final int attempt;
  const ArchiveGroup(
    this.id,
    this.exam,
    this.paths, {
    this.result,
    this.attempt = 0,
  });
  bool get isKey => result == null;
}
