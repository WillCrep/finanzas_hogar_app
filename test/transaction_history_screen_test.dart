import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:finanzas_hogar_app/screens/transaction_history_screen.dart';

void main() {
  setUpAll(() => initializeDateFormatting('es_PE'));

  testWidgets('applies a movement type filter from the history screen', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TransactionHistoryScreen(
          transactions: [
            {
              'id': 1,
              'type': 'EXPENSE',
              'amount': 25,
              'currency': 'PEN',
              'accountId': 1,
              'categoryId': 1,
              'category': 'Comida',
              'description': 'Compra',
              'date': '2026-11-25T10:00:00',
            },
            {
              'id': 2,
              'type': 'INCOME',
              'amount': 100,
              'currency': 'PEN',
              'accountId': 1,
              'categoryId': 2,
              'category': 'Sueldo',
              'description': 'Pago mensual',
              'date': '2026-11-24T10:00:00',
            },
          ],
          categories: [
            {'id': 1, 'name': 'Comida', 'type': 'EXPENSE'},
            {'id': 2, 'name': 'Sueldo', 'type': 'INCOME'},
          ],
          accounts: [
            {'id': 1, 'name': 'Cuenta principal'},
          ],
          accountCurrencies: const {1: 'PEN'},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Compra'), findsOneWidget);
    expect(find.text('Pago mensual'), findsOneWidget);

    await tester.tap(find.byTooltip('Filtrar movimientos'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gastos').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aplicar filtros'));
    await tester.pumpAndSettle();

    expect(find.text('Compra'), findsOneWidget);
    expect(find.text('Pago mensual'), findsNothing);
  });
}
