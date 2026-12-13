class FinancialSummaryService {
  static Map<String, num> calculateCreditCardDebtByTransactionCurrency({
    required List<Map<String, dynamic>> accounts,
    required List<Map<String, dynamic>> transactions,
  }) {
    final debts = <String, num>{};
    final cardIds = accounts
        .where(
          (account) => (account['type'] as String? ?? '')
              .toLowerCase()
              .contains('crédito'),
        )
        .map((account) => account['id'])
        .toSet();
    for (final transaction in transactions) {
      if (!cardIds.contains(transaction['accountId'])) continue;
      final account = accounts.firstWhere(
        (item) => item['id'] == transaction['accountId'],
      );
      final currency =
          transaction['currency'] as String? ??
          account['currency'] as String? ??
          'PEN';
      final amount = transaction['amount'] as num;
      final signedAmount = transaction['type'] == 'EXPENSE' ? amount : -amount;
      debts[currency] = (debts[currency] ?? 0) + signedAmount;
    }
    return debts.map(
      (currency, balance) =>
          MapEntry(currency, balance < 0.005 ? 0 : balance),
    );
  }

  static Map<String, num> calculateCreditCardDebtByCurrency({
    required List<Map<String, dynamic>> accounts,
    required List<Map<String, dynamic>> transactions,
  }) {
    final debts = <String, num>{};
    final creditCards = accounts.where(
      (account) =>
          (account['type'] as String? ?? '').toLowerCase().contains('crédito'),
    );
    for (final account in creditCards) {
      final currency = account['currency'] as String? ?? 'PEN';
      final cardTransactions = transactions.where(
        (transaction) => transaction['accountId'] == account['id'],
      );
      final charges = cardTransactions
          .where((transaction) => transaction['type'] == 'EXPENSE')
          .fold<num>(
            0,
            (total, transaction) =>
                total +
                ((transaction['accountAmount'] as num?) ??
                    (transaction['amount'] as num)),
          );
      final credits = cardTransactions
          .where(
            (transaction) =>
                transaction['type'] == 'INCOME' ||
                transaction['type'] == 'REIMBURSEMENT',
          )
          .fold<num>(
            0,
            (total, transaction) =>
                total +
                ((transaction['accountAmount'] as num?) ??
                    (transaction['amount'] as num)),
          );
      final remaining = charges - credits;
      debts[currency] =
          (debts[currency] ?? 0) + (remaining < 0.005 ? 0 : remaining);
    }
    return debts;
  }

  static num calculateCreditCardDebt({
    required List<Map<String, dynamic>> accounts,
    required List<Map<String, dynamic>> transactions,
  }) {
    return calculateCreditCardDebtByCurrency(
      accounts: accounts,
      transactions: transactions,
    ).values.fold<num>(0, (total, debt) => total + debt);
  }
}
