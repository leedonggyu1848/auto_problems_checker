enum GradingStatus {
  waiting('대기'),
  sending('전송 중'),
  completed('완료'),
  failed('실패');

  final String label;
  const GradingStatus(this.label);
}
