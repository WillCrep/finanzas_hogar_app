import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/financial_summary_service.dart';

void main() {
  test(
    'calculates card debt from charges, independent of available credit',
    () {
      final debt = FinancialSummaryService.calculateCreditCardDebt(
        accounts: [
          {'id': 1, 'type': 'Tarjeta de Crédito', 'balance': 900},
          {'id': 2, 'type': 'Cuenta de Ahorros', 'balance': 500},
        ],
        transactions: [
          {'accountId': 1, 'type': 'EXPENSE', 'amount': 100},
          {'accountId': 1, 'type': 'EXPENSE', 'amount': 50},
          {'accountId': 2, 'type': 'EXPENSE', 'amount': 200},
        ],
      );

      expect(debt, 150);
    },
  );

  test('credits reduce card debt but not below zero', () {
    final debt = FinancialSummaryService.calculateCreditCardDebt(
      accounts: [
        {'id': 1, 'type': 'Tarjeta de Crédito'},
      ],
      transactions: [
        {'accountId': 1, 'type': 'EXPENSE', 'amount': 80},
        {'accountId': 1, 'type': 'INCOME', 'amount': 100},
      ],
    );

    expect(debt, 0);
  });
}
