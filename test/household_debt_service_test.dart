import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/household_debt_service.dart';

void main() {
  const members = [
    {'id': 'a', 'name': 'Ana'},
    {'id': 'b', 'name': 'Beto'},
  ];

  test('carries debts across periods without netting opposite debts', () {
    final debts = HouseholdDebtService.calculateOpenDebts(
      members: members,
      expenses: [
        {
          'id': 1,
          'date': '2025-12-10',
          'memberId': 'a',
          'amount': 100,
          'type': 'EXPENSE',
          'isHouseholdShared': 1,
        },
        {
          'id': 2,
          'date': '2026-01-10',
          'memberId': 'b',
          'amount': 100,
          'type': 'EXPENSE',
          'isHouseholdShared': 1,
        },
      ],
      shares: [
        {'transactionId': 1, 'memberId': 'a', 'amount': 50},
        {'transactionId': 1, 'memberId': 'b', 'amount': 50},
        {'transactionId': 2, 'memberId': 'a', 'amount': 50},
        {'transactionId': 2, 'memberId': 'b', 'amount': 50},
      ],
      settlements: [],
    );

    expect(debts, [
      {
        'fromMemberId': 'b',
        'toMemberId': 'a',
        'fromName': 'Beto',
        'toName': 'Ana',
        'amount': 50.0,
      },
      {
        'fromMemberId': 'a',
        'toMemberId': 'b',
        'fromName': 'Ana',
        'toName': 'Beto',
        'amount': 50.0,
      },
    ]);
  });

  test('reduces only the matching debt by confirmed partial payments', () {
    final debts = HouseholdDebtService.calculateOpenDebts(
      members: members,
      expenses: [
        {
          'id': 1,
          'date': '2025-12-10',
          'memberId': 'a',
          'amount': 100,
          'type': 'EXPENSE',
          'isHouseholdShared': 1,
        },
      ],
      shares: [
        {'transactionId': 1, 'memberId': 'a', 'amount': 50},
        {'transactionId': 1, 'memberId': 'b', 'amount': 50},
      ],
      settlements: [
        {
          'date': '2026-01-10',
          'fromMemberId': 'b',
          'toMemberId': 'a',
          'amount': 20,
        },
      ],
    );

    expect(debts, [
      {
        'fromMemberId': 'b',
        'toMemberId': 'a',
        'fromName': 'Beto',
        'toName': 'Ana',
        'amount': 30.0,
      },
    ]);
  });

  test('excludes household expenses not marked for sharing', () {
    final debts = HouseholdDebtService.calculateOpenDebts(
      members: members,
      expenses: [
        {
          'id': 1,
          'date': '2026-01-10',
          'memberId': 'a',
          'amount': 100,
          'type': 'EXPENSE',
          'isHouseholdShared': 1,
        },
        {
          'id': 2,
          'date': '2026-01-12',
          'memberId': 'a',
          'amount': 500,
          'type': 'EXPENSE',
          'isHouseholdShared': 0,
        },
      ],
      shares: [
        {'transactionId': 1, 'memberId': 'a', 'amount': 50},
        {'transactionId': 1, 'memberId': 'b', 'amount': 50},
      ],
      settlements: [],
    );

    expect(debts, [
      {
        'fromMemberId': 'b',
        'toMemberId': 'a',
        'fromName': 'Beto',
        'toName': 'Ana',
        'amount': 50.0,
      },
    ]);
  });

  test('does not infer sharing when the flag is missing or null', () {
    final debts = HouseholdDebtService.calculateOpenDebts(
      members: members,
      expenses: [
        {
          'id': 1,
          'date': '2026-01-10',
          'memberId': 'a',
          'amount': 100,
          'type': 'EXPENSE',
        },
        {
          'id': 2,
          'date': '2026-01-12',
          'memberId': 'a',
          'amount': 100,
          'type': 'EXPENSE',
          'isHouseholdShared': null,
        },
      ],
      shares: [],
      settlements: [],
    );

    expect(debts, isEmpty);
  });
}
