class FinancialSummaryService {
  static num calculateCreditCardDebt({
    required List<Map<String, dynamic>> accounts,
    required List<Map<String, dynamic>> transactions,
  }) {
    final creditCards = accounts.where(
      (account) =>
          (account['type'] as String? ?? '').toLowerCase().contains('crédito'),
    );

    return creditCards.fold<num>(0, (totalDebt, account) {
      final cardTransactions = transactions.where(
        (transaction) => transaction['accountId'] == account['id'],
      );
      final charges = cardTransactions
          .where((transaction) => transaction['type'] == 'EXPENSE')
          .fold<num>(
            0,
            (total, transaction) => total + (transaction['amount'] as num),
          );
      final credits = cardTransactions
          .where((transaction) => transaction['type'] == 'INCOME')
          .fold<num>(
            0,
            (total, transaction) => total + (transaction['amount'] as num),
          );

      return totalDebt + (charges - credits).clamp(0, double.infinity);
    });
  }
}
