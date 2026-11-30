class AutomaticPaymentSchedule {
  static DateTime firstDueDateOnOrAfter(DateTime date, int dueDay) {
    _validateDueDay(dueDay);
    final today = DateTime(date.year, date.month, date.day);
    final dueThisMonth = _dateForMonth(date.year, date.month, dueDay);
    if (!dueThisMonth.isBefore(today)) return dueThisMonth;
    return _dateForMonth(date.year, date.month + 1, dueDay);
  }

  static DateTime nextDueDate(DateTime previousDueDate, int dueDay) {
    _validateDueDay(dueDay);
    return _dateForMonth(
      previousDueDate.year,
      previousDueDate.month + 1,
      dueDay,
    );
  }

  static String formatDate(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }

  static DateTime parseDate(String date) {
    final parts = date.split('-').map(int.parse).toList();
    return DateTime(parts[0], parts[1], parts[2]);
  }

  static DateTime _dateForMonth(int year, int month, int dueDay) {
    final firstOfNextMonth = DateTime(year, month + 1, 1);
    final lastDay = firstOfNextMonth.subtract(const Duration(days: 1)).day;
    return DateTime(year, month, dueDay.clamp(1, lastDay));
  }

  static void _validateDueDay(int dueDay) {
    if (dueDay < 1 || dueDay > 31) {
      throw RangeError.range(dueDay, 1, 31, 'dueDay');
    }
  }
}
