class MonthlyFinancialTotal {
  final DateTime month;
  final double income;
  final double expense;

  const MonthlyFinancialTotal({
    required this.month,
    required this.income,
    required this.expense,
  });
}

class CategoryExpenseTotal {
  final String category;
  final double amount;

  const CategoryExpenseTotal({required this.category, required this.amount});
}

class DailyExpenseTotal {
  final int day;
  final double cumulativeExpense;

  const DailyExpenseTotal({required this.day, required this.cumulativeExpense});
}

class ExpensePaceData {
  final int elapsedDays;
  final int daysInMonth;
  final double spentToDate;
  final double previousPeriodSpend;
  final List<DailyExpenseTotal> dailyTotals;
  final bool isCurrentMonth;

  const ExpensePaceData({
    required this.elapsedDays,
    required this.daysInMonth,
    required this.spentToDate,
    required this.previousPeriodSpend,
    required this.dailyTotals,
    required this.isCurrentMonth,
  });

  double get projectedTotal {
    if (!canProject) return spentToDate;
    return spentToDate / elapsedDays * daysInMonth;
  }

  bool get canProject =>
      isCurrentMonth &&
      elapsedDays >= 3 &&
      elapsedDays < daysInMonth &&
      spentToDate > 0;
}

class FinancialChartData {
  static ExpensePaceData expensePace({
    required List<Map<String, dynamic>> transactions,
    required List<Map<String, dynamic>> accounts,
    required String currency,
    required DateTime month,
    DateTime? asOf,
  }) {
    final normalizedMonth = DateTime(month.year, month.month);
    final today = asOf ?? DateTime.now();
    final currentMonth = DateTime(today.year, today.month);
    final isCurrentMonth = normalizedMonth == currentMonth;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final elapsedDays = isCurrentMonth
        ? today.day
        : normalizedMonth.isBefore(currentMonth)
        ? daysInMonth
        : 0;
    final previousMonth = DateTime(month.year, month.month - 1);
    final previousMonthDays = DateTime(
      previousMonth.year,
      previousMonth.month + 1,
      0,
    ).day;
    final previousCutoff = elapsedDays.clamp(0, previousMonthDays);
    final accountCurrencies = {
      for (final account in accounts)
        account['id']: account['currency'] as String? ?? 'PEN',
    };
    final dailyExpenses = List<double>.filled(elapsedDays, 0);
    var previousPeriodSpend = 0.0;

    for (final transaction in transactions) {
      if (_isCardPayment(transaction) ||
          transaction['transferId'] != null ||
          transaction['type'] == 'TRANSFER' ||
          transaction['type'] != 'EXPENSE' ||
          _transactionCurrency(transaction, accountCurrencies) != currency) {
        continue;
      }

      final date = DateTime.tryParse(transaction['date'] as String? ?? '');
      if (date == null) continue;
      final amount = _accountAmount(transaction);
      if (!amount.isFinite || amount <= 0) continue;

      if (date.year == month.year &&
          date.month == month.month &&
          date.day <= elapsedDays &&
          elapsedDays > 0) {
        dailyExpenses[date.day - 1] += amount;
      }

      if (date.year == previousMonth.year &&
          date.month == previousMonth.month &&
          date.day <= previousCutoff) {
        previousPeriodSpend += amount;
      }
    }

    var cumulativeExpense = 0.0;
    final dailyTotals = [
      for (var index = 0; index < dailyExpenses.length; index++)
        DailyExpenseTotal(
          day: index + 1,
          cumulativeExpense: cumulativeExpense += dailyExpenses[index],
        ),
    ];

    return ExpensePaceData(
      elapsedDays: elapsedDays,
      daysInMonth: daysInMonth,
      spentToDate: cumulativeExpense,
      previousPeriodSpend: previousPeriodSpend,
      dailyTotals: dailyTotals,
      isCurrentMonth: isCurrentMonth,
    );
  }

  static List<MonthlyFinancialTotal> monthlyTotals({
    required List<Map<String, dynamic>> transactions,
    required List<Map<String, dynamic>> accounts,
    required String currency,
    required List<DateTime> months,
  }) {
    final totals = months.map((month) => _MutableMonthlyTotal(month)).toList();
    final accountCurrencies = {
      for (final account in accounts)
        account['id']: account['currency'] as String? ?? 'PEN',
    };

    for (final transaction in transactions) {
      final type = transaction['type'];
      if (_isCardPayment(transaction) ||
          transaction['transferId'] != null ||
          type == 'TRANSFER' ||
          (type != 'INCOME' && type != 'EXPENSE')) {
        continue;
      }
      if (_transactionCurrency(transaction, accountCurrencies) != currency) {
        continue;
      }

      final date = DateTime.tryParse(transaction['date'] as String? ?? '');
      if (date == null) continue;
      final total = totals.cast<_MutableMonthlyTotal?>().firstWhere(
        (item) =>
            item?.month.year == date.year && item?.month.month == date.month,
        orElse: () => null,
      );
      if (total == null) continue;

      final amount = _accountAmount(transaction);
      if (type == 'INCOME') {
        total.income += amount;
      } else {
        total.expense += amount;
      }
    }

    return totals
        .map(
          (total) => MonthlyFinancialTotal(
            month: total.month,
            income: total.income,
            expense: total.expense,
          ),
        )
        .toList();
  }

  static List<CategoryExpenseTotal> expenseTotalsByCategory({
    required List<Map<String, dynamic>> transactions,
    required List<Map<String, dynamic>> accounts,
    required String currency,
    required DateTime month,
  }) {
    final totals = <String, double>{};
    final accountCurrencies = {
      for (final account in accounts)
        account['id']: account['currency'] as String? ?? 'PEN',
    };

    for (final transaction in transactions) {
      if (_isCardPayment(transaction) ||
          transaction['transferId'] != null ||
          transaction['type'] == 'TRANSFER' ||
          transaction['type'] != 'EXPENSE' ||
          _transactionCurrency(transaction, accountCurrencies) != currency) {
        continue;
      }
      final date = DateTime.tryParse(transaction['date'] as String? ?? '');
      if (date == null ||
          date.year != month.year ||
          date.month != month.month) {
        continue;
      }

      final category = (transaction['category'] as String?)?.trim();
      final label = category == null || category.isEmpty
          ? 'Sin categoría'
          : category;
      totals[label] = (totals[label] ?? 0) + _accountAmount(transaction);
    }

    return totals.entries
        .map(
          (entry) =>
              CategoryExpenseTotal(category: entry.key, amount: entry.value),
        )
        .where((entry) => entry.amount > 0)
        .toList()
      ..sort((a, b) => b.amount.compareTo(a.amount));
  }

  static Set<String> availableCurrencies({
    required List<Map<String, dynamic>> transactions,
    required List<Map<String, dynamic>> accounts,
  }) {
    final accountCurrencies = {
      for (final account in accounts)
        account['id']: account['currency'] as String? ?? 'PEN',
    };
    return transactions
        .where(
          (transaction) =>
              transaction['transferId'] == null &&
              !_isCardPayment(transaction) &&
              (transaction['type'] == 'INCOME' ||
                  transaction['type'] == 'EXPENSE' ||
                  transaction['type'] == 'REIMBURSEMENT'),
        )
        .map(
          (transaction) => _transactionCurrency(transaction, accountCurrencies),
        )
        .toSet();
  }

  static bool _isCardPayment(Map<String, dynamic> transaction) {
    return transaction['transactionMethod'] == 'Pago de tarjeta' ||
        transaction['category'] == 'Pago de tarjeta' ||
        transaction['category'] == 'Abono de tarjeta';
  }

  static String _transactionCurrency(
    Map<String, dynamic> transaction,
    Map<dynamic, String> accountCurrencies,
  ) {
    return accountCurrencies[transaction['accountId']] ??
        transaction['currency'] as String? ??
        'PEN';
  }

  static double _accountAmount(Map<String, dynamic> transaction) {
    final amount =
        transaction['accountAmount'] as num? ??
        transaction['amount'] as num? ??
        0;
    return amount.toDouble();
  }
}

class _MutableMonthlyTotal {
  final DateTime month;
  double income = 0;
  double expense = 0;

  _MutableMonthlyTotal(this.month);
}
