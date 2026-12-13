import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:finanzas_hogar_app/widgets/transaction_history_list.dart';

void main() {
  setUpAll(() => initializeDateFormatting('es_PE'));

  testWidgets('groups movements by date and shows category icons', (
    tester,
  ) async {
    final transactions = [
      {
        'id': 1,
        'type': 'EXPENSE',
        'amount': 12,
        'currency': 'PEN',
        'category': 'Comida',
        'categoryId': 4,
        'description': 'Almuerzo',
        'date': '2026-11-25T11:05:00',
      },
      {
        'id': 3,
        'type': 'EXPENSE',
        'amount': 24,
        'currency': 'PEN',
        'category': 'Comida',
        'categoryId': 4,
        'description': 'Cena',
        'date': '2026-11-25T14:30:00',
      },
      {
        'id': 2,
        'type': 'EXPENSE',
        'amount': 8,
        'currency': 'PEN',
        'category': 'Comida',
        'categoryId': 4,
        'description': 'Desayuno',
        'date': '2026-11-24T08:12:00',
      },
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransactionHistoryList(
            transactions: transactions,
            categories: [
              {'id': 4, 'name': 'Comida', 'type': 'EXPENSE', 'iconEmoji': '🍜'},
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('NOVIEMBRE 2026'), findsOneWidget);
    expect(find.text('25'), findsOneWidget);
    expect(find.text('24'), findsOneWidget);
    expect(find.text('Comida - 14:30'), findsOneWidget);
    expect(find.text('🍜'), findsNWidgets(3));
    expect(find.byIcon(Icons.arrow_upward), findsNothing);
    expect(find.byIcon(Icons.arrow_downward), findsNothing);
    expect(find.byType(Card), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
    expect(
      find.ancestor(of: find.text('25'), matching: find.byType(Card)),
      findsOneWidget,
    );
    expect(
      tester.element(
        find.ancestor(of: find.text('25'), matching: find.byType(Card)),
      ),
      same(
        tester.element(
          find.ancestor(of: find.text('Cena'), matching: find.byType(Card)),
        ),
      ),
    );
    expect(
      tester.getTopLeft(find.text('Cena')).dy,
      lessThan(tester.getTopLeft(find.text('Almuerzo')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Almuerzo')).dy,
      lessThan(tester.getTopLeft(find.text('Desayuno')).dy),
    );
  });

  testWidgets('loads another page of movements on demand', (tester) async {
    final transactions = List.generate(
      31,
      (index) => {
        'id': index + 1,
        'type': 'EXPENSE',
        'amount': 10,
        'currency': 'PEN',
        'category': 'General',
        'description': 'Movimiento ${index + 1}',
        'date': '2026-11-25T10:00:${(30 - index).toString().padLeft(2, '0')}',
      },
    );
    var visibleCount = 30;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => TransactionHistoryList(
              transactions: transactions,
              categories: const [],
              transactionLimit: visibleCount,
              onLoadMore: () => setState(() => visibleCount = 31),
              scrollable: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Movimiento 31'), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -100000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cargar 30 movimientos más'));
    await tester.pumpAndSettle();

    expect(find.text('Movimiento 31'), findsOneWidget);
  });
}
