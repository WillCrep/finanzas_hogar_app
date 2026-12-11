import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/widgets/financial_charts_section.dart';

void main() {
  testWidgets('renders interactive trend and category charts', (tester) async {
    final now = DateTime.now();
    final date = '${now.year}-${now.month.toString().padLeft(2, '0')}-05';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: FinancialChartsSection(
              accounts: [
                {'id': 1, 'currency': 'PEN'},
              ],
              transactions: [
                {'accountId': 1, 'type': 'INCOME', 'date': date, 'amount': 100},
                {
                  'accountId': 1,
                  'type': 'EXPENSE',
                  'date': date,
                  'amount': 40,
                  'category': 'Alimentación',
                },
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LineChart), findsOneWidget);
    expect(find.byType(PieChart), findsOneWidget);
    expect(find.text('Ingresos y gastos'), findsOneWidget);
    expect(find.text('Gastos por categoría'), findsOneWidget);
    expect(find.text('Alimentación'), findsWidgets);

    await tester.tap(find.text('Este mes'));
    await tester.pumpAndSettle();
    expect(find.text('Mes anterior'), findsOneWidget);
  });
}
