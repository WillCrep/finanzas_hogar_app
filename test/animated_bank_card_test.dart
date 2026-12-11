import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/widgets/animated_bank_card.dart';

void main() {
  testWidgets('savings accounts use the full-size account card', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedBankCard(
            account: {
              'name': 'Ahorro de emergencia',
              'type': 'Cuenta de Ahorros',
              'balance': 250,
              'currency': 'PEN',
              'availableForUse': false,
            },
            onEdit: () {},
            onDelete: () {},
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.savings_outlined), findsOneWidget);
    expect(find.text('AHORRO RESERVADO'), findsOneWidget);
    expect(find.byType(Card), findsNothing);
    final card = find.byWidgetPredicate((widget) {
      if (widget is! Container) return false;
      final decoration = widget.decoration;
      return decoration is BoxDecoration && decoration.gradient != null;
    });
    expect(card, findsOneWidget);
    expect(tester.getSize(card).height, 221);
  });
}
