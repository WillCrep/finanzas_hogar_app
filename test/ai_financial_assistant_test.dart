import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/ai_assistant_models.dart';
import 'package:finanzas_hogar_app/services/ai_financial_assistant_service.dart';

void main() {
  group('AI assistant response parsing', () {
    test('accepts a whitelisted chart specification', () {
      final reply = AiAssistantReply.parse(
        jsonEncode({
          'answer': 'Tus gastos bajaron.',
          'chart': {
            'title': 'Gastos por categoría',
            'metric': 'expenses',
            'groupBy': 'category',
            'period': 'last_3_months',
            'currency': 'PEN',
          },
        }),
        {'PEN', 'USD'},
      );

      expect(reply.answer, 'Tus gastos bajaron.');
      expect(reply.chart?.groupBy, 'category');
      expect(reply.chart?.currency, 'PEN');
      expect(reply.chart?.metrics, ['expenses']);
      expect(reply.chart?.type, 'bar');
    });

    test('keeps the answer but rejects unsupported chart instructions', () {
      final reply = AiAssistantReply.parse(
        '{"answer":"No hay suficientes datos.","chart":'
        '{"metric":"expenses","groupBy":"arbitrary","period":"all_time"}}',
        {'PEN'},
      );

      expect(reply.answer, 'No hay suficientes datos.');
      expect(reply.chart, isNull);
    });

    test('rejects chart currencies not present in the financial context', () {
      final reply = AiAssistantReply.parse(
        '{"answer":"Comparación mensual.","chart":'
        '{"metric":"expenses","groupBy":"month","period":"last_3_months",'
        '"currency":"JPY"}}',
        {'PEN', 'USD'},
      );

      expect(reply.answer, 'Comparación mensual.');
      expect(reply.chart, isNull);
    });

    test('accepts comparisons and supported pie and table formats', () {
      final comparison = AiChartSpec.tryParse(
        {
          'metrics': ['expenses', 'income'],
          'type': 'bar',
          'groupBy': 'category',
          'period': 'last_3_months',
          'currency': 'PEN',
        },
        {'PEN'},
      );
      final pie = AiChartSpec.tryParse(
        {
          'metrics': ['expenses'],
          'type': 'pie',
          'groupBy': 'category',
          'period': 'this_month',
          'currency': 'PEN',
        },
        {'PEN'},
      );
      final table = AiChartSpec.tryParse(
        {
          'metrics': ['expenses', 'income'],
          'type': 'table',
          'groupBy': 'month',
          'period': 'last_6_months',
          'currency': 'PEN',
        },
        {'PEN'},
      );

      expect(comparison?.metrics, ['expenses', 'income']);
      expect(pie?.type, 'pie');
      expect(table?.type, 'table');
    });

    test('rejects unsupported chart and metric combinations', () {
      final multiMetricPie = AiChartSpec.tryParse(
        {
          'metrics': ['expenses', 'income'],
          'type': 'pie',
          'groupBy': 'category',
          'period': 'all_time',
          'currency': 'PEN',
        },
        {'PEN'},
      );
      final netByCategory = AiChartSpec.tryParse(
        {
          'metrics': ['net'],
          'type': 'bar',
          'groupBy': 'category',
          'period': 'all_time',
          'currency': 'PEN',
        },
        {'PEN'},
      );

      expect(multiMetricPie, isNull);
      expect(netByCategory, isNull);
    });
  });

  group('AI chart calculations', () {
    final accounts = [
      {'id': 1, 'currency': 'PEN'},
      {'id': 2, 'currency': 'USD'},
    ];
    final transactions = [
      {
        'accountId': 1,
        'type': 'EXPENSE',
        'date': '2026-12-01',
        'amount': 40,
        'category': 'Alimentación',
      },
      {
        'accountId': 1,
        'type': 'EXPENSE',
        'date': '2026-12-02',
        'amount': 10,
        'category': 'Transporte',
      },
      {
        'accountId': 1,
        'type': 'INCOME',
        'date': '2026-12-03',
        'amount': 100,
        'category': 'Sueldo',
      },
      {
        'accountId': 2,
        'type': 'EXPENSE',
        'date': '2026-12-04',
        'amount': 200,
        'category': 'Alimentación',
      },
      {
        'accountId': 1,
        'type': 'EXPENSE',
        'date': '2026-10-10',
        'amount': 20,
        'category': 'Alimentación',
      },
      {
        'accountId': 1,
        'type': 'TRANSFER',
        'date': '2026-12-05',
        'amount': 500,
        'category': 'Transferencia',
      },
      {
        'accountId': 1,
        'type': 'EXPENSE',
        'date': '2026-12-05',
        'amount': 500,
        'category': 'Transferencias',
        'transferId': 'older-transfer',
      },
      {
        'accountId': 2,
        'type': 'INCOME',
        'date': '2026-12-05',
        'amount': 500,
        'category': 'Transferencias',
        'transferId': 'older-transfer',
      },
    ];

    test('calculates exact local category totals in requested currency', () {
      final points = AiChartData.calculate(
        spec: const AiChartSpec(
          title: 'Gastos del mes',
          metrics: ['expenses'],
          groupBy: 'category',
          period: 'this_month',
          currency: 'PEN',
          type: 'bar',
        ),
        transactions: transactions,
        accounts: accounts,
        now: DateTime(2026, 12, 6),
      );

      expect(points.map((point) => (point.label, point.value)), [
        ('Alimentación', 40),
        ('Transporte', 10),
      ]);
    });

    test('calculates monthly net totals and excludes older periods', () {
      final points = AiChartData.calculate(
        spec: const AiChartSpec(
          title: 'Balance neto',
          metrics: ['net'],
          groupBy: 'month',
          period: 'last_3_months',
          currency: 'PEN',
          type: 'line',
        ),
        transactions: transactions,
        accounts: accounts,
        now: DateTime(2026, 12, 6),
      );

      expect(points.map((point) => (point.label, point.value)), [
        ('2026-10', -20),
        ('2026-12', 50),
      ]);
    });

    test('calculates income and expense comparison series locally', () {
      final points = AiChartData.calculate(
        spec: const AiChartSpec(
          title: 'Ingresos y gastos',
          metrics: ['income', 'expenses'],
          groupBy: 'month',
          period: 'last_3_months',
          currency: 'PEN',
          type: 'line',
        ),
        transactions: transactions,
        accounts: accounts,
        now: DateTime(2026, 12, 6),
      );

      expect(points.map((point) => point.label), ['2026-10', '2026-12']);
      expect(points[0].values, {'income': 0, 'expenses': 20});
      expect(points[1].values, {'income': 100, 'expenses': 50});
    });

    test(
      'keeps table categories readable and preserves the total in Otros',
      () {
        final points = AiChartData.calculate(
          spec: const AiChartSpec(
            title: 'Gastos por categoría',
            metrics: ['expenses'],
            groupBy: 'category',
            period: 'all_time',
            currency: 'PEN',
            type: 'table',
          ),
          transactions: List.generate(
            22,
            (index) => {
              'accountId': 1,
              'type': 'EXPENSE',
              'date': '2026-06-01',
              'amount': index + 1,
              'category': 'Categoría $index',
            },
          ),
          accounts: accounts,
          now: DateTime(2026, 12, 6),
        );

        expect(points, hasLength(21));
        expect(points.last.label, 'Otros');
        expect(points.last.values['expenses'], 3);
        expect(
          points.fold<double>(
            0,
            (sum, point) => sum + point.values['expenses']!,
          ),
          253,
        );
      },
    );
  });

  test(
    'financial context omits sensitive transaction fields and is bounded',
    () {
      final transactions = List.generate(
        300,
        (index) => {
          'id': index,
          'accountId': 1,
          'type': 'EXPENSE',
          'date': '2026-12-01',
          'amount': 4.25,
          'category': 'Alimentación',
          'storeName': 'Comercio $index',
          'description': 'Nota privada de la compra',
          'locationAddress': 'Dirección privada',
          'latitude': -12.0,
          'longitude': -77.0,
          'memberId': 'miembro-privado',
        },
      );
      final context = AiFinancialAssistantService.buildFinancialContext(
        transactions: transactions,
        accounts: const [
          {'id': 1, 'type': 'Cuenta', 'currency': 'PEN', 'balance': 100},
        ],
        assets: const [],
        subscriptions: const [],
        savingsGoals: const [],
        debts: const [
          {
            'title': 'Nombre privado de una deuda',
            'creditorName': 'Persona privada',
            'note': 'Nota privada de la deuda',
            'amount': 10,
            'paidAmount': 0,
            'currency': 'PEN',
            'direction': 'TO_THIRD_PARTY',
            'status': 'OPEN',
          },
        ],
        scope: 'PERSONAL',
      );
      final decoded = jsonDecode(context) as Map<String, dynamic>;

      expect(context.length, lessThan(12_500));
      expect(
        (decoded['recentTransactions'] as List<dynamic>).length,
        lessThanOrEqualTo(90),
      );
      expect(utf8.encode(context).length, lessThanOrEqualTo(8_000));
      expect(context, isNot(contains('Nota privada')));
      expect(context, isNot(contains('Dirección privada')));
      expect(context, isNot(contains('miembro-privado')));
      expect(context, isNot(contains('latitude')));
      expect(context, isNot(contains('"id"')));
      expect(context, isNot(contains('Nombre privado')));
      expect(context, isNot(contains('Persona privada')));
      expect(context, isNot(contains('Nota privada de la deuda')));
      expect(
        utf8
            .encode(AiFinancialAssistantService.buildSystemMessage(context))
            .length,
        lessThan(16_000),
      );
    },
  );

  test('financial context excludes linked internal transfers', () {
    final context = AiFinancialAssistantService.buildFinancialContext(
      transactions: [
        {
          'accountId': 1,
          'type': 'EXPENSE',
          'date': '2026-12-01',
          'amount': 100,
          'category': 'Transferencias',
          'transferId': 'older-transfer',
        },
        {
          'accountId': 1,
          'type': 'INCOME',
          'date': '2026-12-01',
          'amount': 100,
          'category': 'Transferencias',
          'transferId': 'older-transfer',
        },
      ],
      accounts: const [
        {'id': 1, 'type': 'Cuenta', 'currency': 'PEN', 'balance': 100},
      ],
      assets: const [],
      subscriptions: const [],
      savingsGoals: const [],
      debts: const [],
      scope: 'PERSONAL',
    );
    final decoded = jsonDecode(context) as Map<String, dynamic>;

    expect(decoded['recentTransactions'], isEmpty);
    expect(decoded['allTimeIncomeAndExpensesByCurrency'], isEmpty);
    expect(decoded['allTimeExpensesByCategory'], isEmpty);
    expect(decoded['allTimeIncomeByCategory'], isEmpty);
    expect(decoded['monthlyIncomeAndExpensesLast12Months'], isEmpty);
  });

  test('keeps Unicode context within the UTF-8 request budget', () {
    final context = AiFinancialAssistantService.buildFinancialContext(
      transactions: List.generate(
        90,
        (index) => {
          'accountId': 1,
          'type': 'EXPENSE',
          'date': '2026-12-01',
          'amount': index,
          'category': '🛒' * 24,
          'storeName': '🧾' * 24,
        },
      ),
      accounts: const [
        {'id': 1, 'type': 'Cuenta', 'currency': 'PEN', 'balance': 100},
      ],
      assets: const [],
      subscriptions: const [],
      savingsGoals: const [],
      debts: const [],
      scope: 'PERSONAL',
    );

    expect(utf8.encode(context).length, lessThanOrEqualTo(8_000));
    expect(
      utf8
          .encode(AiFinancialAssistantService.buildSystemMessage(context))
          .length,
      lessThan(16_000),
    );
  });
}
