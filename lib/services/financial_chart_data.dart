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

class FinancialChartData {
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
      if (type != 'INCOME' && type != 'EXPENSE') continue;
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
      if (transaction['type'] != 'EXPENSE' ||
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
              transaction['type'] == 'INCOME' ||
              transaction['type'] == 'EXPENSE' ||
              transaction['type'] == 'REIMBURSEMENT',
        )
        .map(
          (transaction) => _transactionCurrency(transaction, accountCurrencies),
        )
        .toSet();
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
