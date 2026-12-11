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

  test('reimbursements reduce card debt without becoming ordinary income', () {
    final debts = FinancialSummaryService.calculateCreditCardDebtByCurrency(
      accounts: [
        {'id': 1, 'type': 'Tarjeta de Crédito', 'currency': 'PEN'},
      ],
      transactions: [
        {'accountId': 1, 'type': 'EXPENSE', 'amount': 120},
        {'accountId': 1, 'type': 'REIMBURSEMENT', 'amount': 50},
      ],
    );

    expect(debts, {'PEN': 70});
  });

  test('keeps credit card debt grouped in each account currency', () {
    final debts = FinancialSummaryService.calculateCreditCardDebtByCurrency(
      accounts: [
        {'id': 1, 'type': 'Tarjeta de Crédito', 'currency': 'PEN'},
        {'id': 2, 'type': 'Tarjeta de Crédito', 'currency': 'USD'},
      ],
      transactions: [
        {
          'accountId': 1,
          'type': 'EXPENSE',
          'amount': 10,
          'accountAmount': 37.5,
        },
        {'accountId': 2, 'type': 'EXPENSE', 'amount': 10},
      ],
    );

    expect(debts, {'PEN': 37.5, 'USD': 10});
  });

  test('shows multi-currency card debts in their transaction currencies', () {
    final debts =
        FinancialSummaryService.calculateCreditCardDebtByTransactionCurrency(
          accounts: [
            {
              'id': 1,
              'type': 'Tarjeta de Crédito',
              'currency': 'PEN',
              'multiCurrency': 1,
            },
          ],
          transactions: [
            {
              'accountId': 1,
              'type': 'EXPENSE',
              'amount': 100,
              'currency': 'USD',
              'accountAmount': 370,
            },
            {
              'accountId': 1,
              'type': 'EXPENSE',
              'amount': 50,
              'currency': 'PEN',
              'accountAmount': 50,
            },
            {
              'accountId': 1,
              'type': 'INCOME',
              'amount': 20,
              'currency': 'USD',
              'accountAmount': 75,
            },
          ],
        );

    expect(debts, {'USD': 80, 'PEN': 50});
  });
}
