String formatDate(DateTime date, {bool includeTime = false}) {
  final local = date.toLocal();
  final day = '${local.month}월 ${local.day}일';
  if (local.year != DateTime.now().year) return '${local.year}년 $day';
  if (!includeTime) return day;
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$day $hour:$minute';
}
