import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/personal_debt_service.dart';

void main() {
  test('groups debts for the same person regardless of name casing', () {
    final groups = PersonalDebtService.groupPersonalDebts([
      {
        'title': 'Préstamo',
        'direction': 'TO_THIRD_PARTY',
        'creditorName': '  Ana Pérez ',
        'amount': 100,
        'paidAmount': 20,
        'currency': 'PEN',
      },
      {
        'title': 'Compra',
        'direction': 'TO_THIRD_PARTY',
        'creditorName': 'ana pérez',
        'amount': 50,
        'paidAmount': 0,
        'currency': 'PEN',
      },
    ]);

    expect(groups, hasLength(1));
    expect(groups.first['amount'], 150.0);
    expect(groups.first['paidAmount'], 20.0);
    expect(groups.first['remaining'], 130.0);
    expect((groups.first['entries'] as List).length, 2);
  });

  test('keeps debts from different directions and currencies separate', () {
    final groups = PersonalDebtService.groupPersonalDebts([
      {
        'title': 'Deuda',
        'direction': 'TO_THIRD_PARTY',
        'creditorName': 'Ana',
        'amount': 100,
        'paidAmount': 0,
        'currency': 'PEN',
      },
      {
        'title': 'Deuda',
        'direction': 'FROM_THIRD_PARTY',
        'creditorName': 'Ana',
        'amount': 80,
        'paidAmount': 0,
        'currency': 'PEN',
      },
      {
        'title': 'Deuda',
        'direction': 'TO_THIRD_PARTY',
        'creditorName': 'Ana',
        'amount': 30,
        'paidAmount': 0,
        'currency': 'USD',
      },
    ]);

    expect(groups, hasLength(3));
  });
}
