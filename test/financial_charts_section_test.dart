import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:finanzas_hogar_app/screens/financial_charts_screen.dart';
import 'package:finanzas_hogar_app/widgets/financial_charts_section.dart';

void main() {
  setUpAll(() async => initializeDateFormatting('es_PE'));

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

  testWidgets('renders the spending pace on its dedicated screen', (
    tester,
  ) async {
    final now = DateTime.now();
    final date = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(title: const Text('Gráficos')),
          body: FinancialChartsScreen(
            accounts: [
              {'id': 1, 'currency': 'PEN'},
            ],
            transactions: [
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
    );
    await tester.pumpAndSettle();

    expect(find.text('Gráficos'), findsOneWidget);
    expect(find.text('Ritmo de gasto'), findsOneWidget);
    expect(find.text('Mostrar proyección al cierre'), findsOneWidget);
    expect(find.byType(LineChart), findsNWidgets(2));

    await tester.dragUntilVisible(
      find.text('Tu dinero, en perspectiva'),
      find.byType(ListView),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LineChart), findsOneWidget);
    expect(find.byType(PieChart), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
