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
}
