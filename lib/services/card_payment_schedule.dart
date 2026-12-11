class CardPaymentSchedule {
  static DateTime dateForMonth(DateTime month, int day) {
    final lastDay = DateTime(month.year, month.month + 1, 0).day;
    return DateTime(month.year, month.month, day.clamp(1, lastDay).toInt());
  }

  static DateTime statementDate({
    required DateTime billingMonth,
    required int statementDay,
  }) {
    return dateForMonth(billingMonth, statementDay);
  }

  static DateTime paymentDate({
    required DateTime statement,
    required int paymentDueDay,
  }) {
    return dateForMonth(
      DateTime(statement.year, statement.month + 1, 1),
      paymentDueDay,
    );
  }

  static DateTime previousStatementDate(DateTime statement) {
    final month = DateTime(statement.year, statement.month - 1, 1);
    final day = statement.day;
    return dateForMonth(month, day);
  }

  static DateTime periodStart(DateTime statement) {
    return previousStatementDate(statement).add(const Duration(days: 1));
  }

  static String billingMonth(DateTime statement) {
    return '${statement.year.toString().padLeft(4, '0')}-'
        '${statement.month.toString().padLeft(2, '0')}';
  }

  static DateTime nextMonth(DateTime date) {
    return DateTime(date.year, date.month + 1, 1);
  }

  static DateTime resolveStatement({
    required DateTime month,
    required int statementDay,
  }) {
    return dateForMonth(month, statementDay);
  }

  static DateTime resolvePayment({
    required DateTime statement,
    required int paymentDueDay,
  }) {
    return paymentDate(statement: statement, paymentDueDay: paymentDueDay);
  }

  static DateTime firstCycleOnOrAfter({
    required DateTime date,
    required int statementDay,
  }) {
    final thisMonth = resolveStatement(
      month: DateTime(date.year, date.month, 1),
      statementDay: statementDay,
    );
    if (!thisMonth.isBefore(date)) return thisMonth;
    return resolveStatement(month: nextMonth(date), statementDay: statementDay);
  }

  static double estimateMinimumPayment({
    required double debt,
    required double percentage,
  }) {
    if (debt <= 0 || percentage <= 0) return 0;
    final estimated = debt * percentage.clamp(0, 100) / 100;
    return estimated.clamp(0, debt).toDouble();
  }
}
