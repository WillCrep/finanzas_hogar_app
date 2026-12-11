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
          'type': 'TRANSFER',
          'date': '2026-11-05',
          'amount': 50,
        },
      ],
    );

    expect(totals, hasLength(1));
    expect(totals.single.income, 100);
    expect(totals.single.expense, 20);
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
}
