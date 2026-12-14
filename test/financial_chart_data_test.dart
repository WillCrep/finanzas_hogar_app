import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/financial_chart_data.dart';

void main() {
  final accounts = [
    {'id': 1, 'currency': 'PEN'},
    {'id': 2, 'currency': 'USD'},
  ];

  test('groups monthly totals in account currency and excludes transfers', () {
    final totals = FinancialChartData.monthlyTotals(
      accounts: accounts,
      currency: 'PEN',
      months: [DateTime(2026, 11)],
      transactions: [
        {'accountId': 1, 'type': 'INCOME', 'date': '2026-11-02', 'amount': 100},
        {'accountId': 1, 'type': 'EXPENSE', 'date': '2026-11-03', 'amount': 20},
        {
          'accountId': 1,
          'type': 'REIMBURSEMENT',
          'date': '2026-11-04',
          'amount': 30,
        },
        {
          'accountId': 2,
          'type': 'EXPENSE',
          'date': '2026-11-04',
          'amount': 10,
          'accountAmount': 37.5,
        },
        {
          'accountId': 1,
          'type': 'EXPENSE',
          'date': '2026-11-05',
          'amount': 50,
          'transferId': 'older-transfer',
        },
        {
          'accountId': 1,
          'type': 'INCOME',
          'date': '2026-11-05',
          'amount': 50,
          'transferId': 'older-transfer',
        },
      ],
    );

    expect(totals, hasLength(1));
    expect(totals.single.income, 100);
    expect(totals.single.expense, 20);
  });

  test('card payments do not count as income or expenses', () {
    final totals = FinancialChartData.monthlyTotals(
      accounts: accounts,
      currency: 'PEN',
      months: [DateTime(2026, 11)],
      transactions: [
        {
          'accountId': 1,
          'type': 'EXPENSE',
          'date': '2026-11-02',
          'amount': 300,
          'transferId': 'card-payment',
          'transactionMethod': 'Pago de tarjeta',
          'category': 'Pago de tarjeta',
        },
        {
          'accountId': 1,
          'type': 'INCOME',
          'date': '2026-11-02',
          'amount': 300,
          'category': 'Abono de tarjeta',
          'transactionMethod': 'Pago de tarjeta',
        },
      ],
    );

    expect(totals.single.income, 0);
    expect(totals.single.expense, 0);
  });

  test('groups monthly expenses by category and currency', () {
    final totals = FinancialChartData.expenseTotalsByCategory(
      accounts: accounts,
      currency: 'PEN',
      month: DateTime(2026, 11),
      transactions: [
        {
          'accountId': 1,
          'type': 'EXPENSE',
          'date': '2026-11-02',
          'amount': 20,
          'category': 'Alimentación',
        },
        {
          'accountId': 1,
          'type': 'EXPENSE',
          'date': '2026-11-03',
          'amount': 15,
          'category': 'Alimentación',
        },
        {
          'accountId': 1,
          'type': 'EXPENSE',
          'date': '2026-11-03',
          'amount': 500,
          'category': 'Transferencias',
          'transferId': 'older-transfer',
        },
        {
          'accountId': 1,
          'type': 'EXPENSE',
          'date': '2026-10-30',
          'amount': 70,
          'category': 'Vivienda',
        },
        {
          'accountId': 2,
          'type': 'EXPENSE',
          'date': '2026-11-04',
          'amount': 5,
          'category': 'Vivienda',
        },
      ],
    );

    expect(totals, hasLength(1));
    expect(totals.single.category, 'Alimentación');
    expect(totals.single.amount, 35);
  });

  test('projects current-month pace and compares the same period', () {
    final pace = FinancialChartData.expensePace(
      accounts: accounts,
      currency: 'PEN',
      month: DateTime(2026, 11),
      asOf: DateTime(2026, 11, 10),
      transactions: [
        {'accountId': 1, 'type': 'EXPENSE', 'date': '2026-11-02', 'amount': 20},
        {'accountId': 1, 'type': 'EXPENSE', 'date': '2026-11-10', 'amount': 5},
        {
          'accountId': 1,
          'type': 'EXPENSE',
          'date': '2026-11-11',
          'amount': 100,
        },
        {'accountId': 1, 'type': 'EXPENSE', 'date': '2026-10-03', 'amount': 10},
        {'accountId': 1, 'type': 'EXPENSE', 'date': '2026-10-10', 'amount': 8},
        {'accountId': 1, 'type': 'EXPENSE', 'date': '2026-10-11', 'amount': 4},
        {
          'accountId': 2,
          'type': 'EXPENSE',
          'date': '2026-11-05',
          'amount': 200,
        },
        {
          'accountId': 1,
          'type': 'REIMBURSEMENT',
          'date': '2026-11-05',
          'amount': 50,
        },
      ],
    );

    expect(pace.elapsedDays, 10);
    expect(pace.spentToDate, 25);
    expect(pace.projectedTotal, 75);
    expect(pace.previousPeriodSpend, 18);
    expect(pace.dailyTotals, hasLength(10));
    expect(pace.dailyTotals[1].cumulativeExpense, 20);
    expect(pace.dailyTotals.last.cumulativeExpense, 25);
    expect(pace.canProject, isTrue);
  });

  test('withholds projection until there is enough current-month data', () {
    final pace = FinancialChartData.expensePace(
      accounts: accounts,
      currency: 'PEN',
      month: DateTime(2026, 11),
      asOf: DateTime(2026, 11, 2),
      transactions: [
        {'accountId': 1, 'type': 'EXPENSE', 'date': '2026-11-02', 'amount': 20},
      ],
    );

    expect(pace.spentToDate, 20);
    expect(pace.projectedTotal, 20);
    expect(pace.canProject, isFalse);
  });

  test('does not show a projection on the final day of the month', () {
    final pace = FinancialChartData.expensePace(
      accounts: accounts,
      currency: 'PEN',
      month: DateTime(2026, 11),
      asOf: DateTime(2026, 11, 30),
      transactions: [
        {'accountId': 1, 'type': 'EXPENSE', 'date': '2026-11-02', 'amount': 20},
      ],
    );

    expect(pace.spentToDate, 20);
    expect(pace.projectedTotal, 20);
    expect(pace.canProject, isFalse);
  });
}
