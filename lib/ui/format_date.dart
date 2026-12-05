/// Formats a local Korean date, including the year for past or future years.
/// Set [includeTime] to append hours and minutes to dates in the current year.
String formatDate(DateTime date, {bool includeTime = false}) {
  final local = date.toLocal();
  final day = '${local.month}월 ${local.day}일';
  if (local.year != DateTime.now().year) return '${local.year}년 $day';
  if (!includeTime) return day;
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$day $hour:$minute';
}
