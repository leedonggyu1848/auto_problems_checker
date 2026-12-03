/// Where a requested submission is in a grading batch.
enum GradingStatus {
  /// Reserved in a running batch, waiting for a free send slot.
  waiting('전송 대기'),
  sending('전송 중'),
  completed('완료'),
  failed('실패');

  final String label;
  const GradingStatus(this.label);
}
