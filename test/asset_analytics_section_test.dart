import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/screens/financial_charts_screen.dart';

void main() {
  testWidgets('opens asset analysis with the requested category and location', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FinancialChartsScreen(
            transactions: const [],
            accounts: const [],
            assets: [
              {
                'id': 1,
                'name': 'Consola',
                'category': 'Consolas',
                'categoriesJson': '["Consolas","Entretenimiento"]',
                'locationId': 1,
                'locationStatus': 'AT_LOCATION',
                'currentEstimatedValue': 800,
                'purchasePrice': 1000,
              },
              {
                'id': 2,
                'name': 'Auriculares',
                'category': 'Electrónico',
                'categoriesJson': '["Electrónico","Entretenimiento"]',
                'locationId': 2,
                'locationStatus': 'IN_CUSTODY',
                'currentEstimatedValue': 300,
                'purchasePrice': 500,
              },
            ],
            assetLocations: const [
              {'id': 1, 'name': 'Casa'},
              {'id': 2, 'name': 'Departamento'},
            ],
            initialSection: 'ASSETS',
            initialCategory: 'Entretenimiento',
            initialLocationId: 2,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Análisis del patrimonio'), findsOneWidget);
    final categoryFilter = tester.widget<DropdownButtonFormField<String>>(
      find.byType(DropdownButtonFormField<String>).first,
    );
    final locationFilter = tester.widget<DropdownButtonFormField<int?>>(
      find.byType(DropdownButtonFormField<int?>),
    );
    expect(categoryFilter.initialValue, 'Entretenimiento');
    expect(locationFilter.initialValue, 2);
    expect(tester.takeException(), isNull);
  });
}
