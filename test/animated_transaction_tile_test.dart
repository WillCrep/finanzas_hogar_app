import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/widgets/animated_transaction_tile.dart';

void main() {
  testWidgets('tapping a movement opens its detail action', (tester) async {
    var opened = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedTransactionTile(
            transaction: {
              'type': 'EXPENSE',
              'amount': 10,
              'currency': 'PEN',
              'category': 'Compras',
              'description': 'Compra',
              'date': '2026-11-25',
            },
            index: 0,
            onTap: () => opened = true,
          ),
        ),
      ),
    );

    await tester.tap(find.byType(InkWell));

    expect(opened, isTrue);
  });

  testWidgets('shows each transfer in the account currency', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedTransactionTile(
            transaction: {
              'type': 'INCOME',
              'amount': 100,
              'currency': 'PEN',
              'accountAmount': 27.03,
              'transferId': 'transfer-1',
              'category': 'Transferencias',
              'description': 'Transferencia',
              'date': '2026-12-11',
            },
            accountCurrency: 'USD',
            index: 0,
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('+\$ 27'), findsOneWidget);
    expect(find.textContaining('+S/ 100'), findsNothing);
  });

  testWidgets('distinguishes household expenses from divided expenses', (
    tester,
  ) async {
    final transaction = {
      'type': 'EXPENSE',
      'amount': 10,
      'currency': 'PEN',
      'category': 'Compras',
      'description': 'Compra',
      'date': '2026-11-25',
      'isHousehold': true,
      'isHouseholdShared': false,
    };

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedTransactionTile(
            transaction: transaction,
            index: 0,
            onTap: () {},
          ),
        ),
      ),
    );

    expect(find.text('Hogar'), findsOneWidget);
    expect(find.text('Dividido'), findsNothing);

    transaction['isHouseholdShared'] = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedTransactionTile(
            transaction: transaction,
            index: 0,
            onTap: () {},
          ),
        ),
      ),
    );

    expect(find.text('Hogar'), findsOneWidget);
    expect(find.text('Dividido'), findsOneWidget);
  });

  testWidgets('marks a settled reimbursement as reimbursed', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedTransactionTile(
            transaction: {
              'type': 'EXPENSE',
              'amount': 75,
              'currency': 'PEN',
              'category': 'Transporte',
              'description': 'Pasaje',
              'date': '2026-11-25',
              'linkedReimbursement': {'amount': 75, 'paidAmount': 75},
            },
            index: 0,
            onTap: () {},
          ),
        ),
      ),
    );

    expect(find.text('Reembolsado'), findsOneWidget);
    expect(find.text('Por cobrar'), findsNothing);
  });

  testWidgets('marks a partial reimbursement as partial', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedTransactionTile(
            transaction: {
              'type': 'EXPENSE',
              'amount': 75,
              'currency': 'PEN',
              'category': 'Transporte',
              'description': 'Pasaje',
              'date': '2026-11-25',
              'linkedReimbursement': {'amount': 75, 'paidAmount': 25},
            },
            index: 0,
            onTap: () {},
          ),
        ),
      ),
    );

    expect(find.text('Parcial'), findsOneWidget);
    expect(find.text('Por cobrar'), findsNothing);
  });
}
