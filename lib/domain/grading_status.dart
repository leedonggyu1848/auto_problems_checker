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

/// Status categories available in the grading list.
enum GradingListFilter {
  all('전체'),

  /// Linked to a key, never requested and not graded yet.
  notRequested('채점 전'),

  /// Reserved in a running batch, waiting for a free send slot.
  queued('전송 대기'),
  sending('전송 중'),
  unlinked('미연결'),
  failed('실패'),

  /// Graded, and no teacher has checked the result yet.
  unchecked('확인 전'),

  /// Graded and checked on the result screen.
  checked('확인 완료');

  final String label;
  const GradingListFilter(this.label);
}
