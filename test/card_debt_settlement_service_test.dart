import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/card_debt_settlement_service.dart';
import 'package:finanzas_hogar_app/services/financial_summary_service.dart';

void main() {
  group('CardDebtSettlementService card payment history', () {
    test('finds the latest full payment separately by currency', () {
      final transactions = [
        {
          'id': 1,
          'accountId': 5,
          'currency': 'PEN',
          'type': 'EXPENSE',
          'amount': 100.0,
          'date': '2026-12-01',
        },
        {
          'id': 2,
          'accountId': 5,
          'currency': 'PEN',
          'type': 'INCOME',
          'amount': 100.0,
          'date': '2026-12-05',
        },
        {
          'id': 3,
          'accountId': 5,
          'currency': 'PEN',
          'type': 'EXPENSE',
          'amount': 25.0,
          'date': '2026-12-06',
        },
        {
          'id': 4,
          'accountId': 5,
          'currency': 'USD',
          'type': 'EXPENSE',
          'amount': 40.0,
          'date': '2026-12-02',
        },
      ];

      expect(
        CardDebtSettlementService.latestFullPaymentTransaction(
          accountId: 5,
          currency: 'PEN',
          throughDate: DateTime(2026, 12, 13),
          transactions: transactions,
        )?['id'],
        2,
      );
      expect(
        CardDebtSettlementService.latestFullPaymentTransaction(
          accountId: 5,
          currency: 'USD',
          throughDate: DateTime(2026, 12, 13),
          transactions: transactions,
        ),
        isNull,
      );
    });

    test('includes timestamped movements through the whole cutoff day', () {
      final transactions = [
        {
          'id': 1,
          'accountId': 5,
          'currency': 'PEN',
          'type': 'EXPENSE',
          'amount': 100.0,
          'date': '2026-12-13T21:00:00.000',
        },
        {
          'id': 2,
          'accountId': 5,
          'currency': 'PEN',
          'type': 'INCOME',
          'amount': 100.0,
          'date': '2026-12-13T22:00:00.000',
        },
      ];

      expect(
        CardDebtSettlementService.latestFullPaymentTransaction(
          accountId: 5,
          currency: 'PEN',
          throughDate: DateTime(2026, 12, 13, 9),
          transactions: transactions,
        )?['id'],
        2,
      );
    });
  });

  group('CardDebtSettlementService installment counts', () {
    test('counts historical base paid and non-historical INCOME payments', () {
      final plan = {
        'installmentPlanId': 'cc-1',
        'installmentTotal': 6,
        'installmentPaid': 2,
        'installmentOriginalAmount': 150.0,
        'installmentAmount': 150.0,
        'installmentCurrency': 'PEN',
      };
      final transactions = [
        {
          'installmentPlanId': 'cc-1',
          'type': 'EXPENSE',
          'description': 'Laptop',
          'amount': 900.0,
        },
        {
          'installmentPlanId': 'cc-1',
          'type': 'INCOME',
          'description': 'Abono histórico cuota 1/6 • Laptop',
          'amount': 150.0,
        },
        {
          'installmentPlanId': 'cc-1',
          'type': 'INCOME',
          'description': 'Abono histórico cuota 2/6 • Laptop',
          'amount': 150.0,
        },
        {
          'installmentPlanId': 'cc-1',
          'type': 'INCOME',
          'description': 'Abono cuota 3/6 • Laptop',
          'amount': 150.0,
        },
      ];

      expect(
        CardDebtSettlementService.nonHistoricalInstallmentPaymentCount(
          transactions,
          'cc-1',
        ),
        1,
      );
      expect(
        CardDebtSettlementService.paidInstallmentsCount(plan, transactions),
        3,
      );
      expect(
        CardDebtSettlementService.pendingInstallmentsCount(plan, transactions),
        3,
      );
      expect(
        CardDebtSettlementService.estimatedPendingInstallmentTotal(
          plan,
          transactions,
        ),
        450.0,
      );
      expect(
        CardDebtSettlementService.settledBasePaidValue(
          plan: plan,
          transactions: transactions,
        ),
        5,
      );
    });
  });

  group('CardDebtSettlementService settled installment archive', () {
    final plan = {
      'installmentPlanId': 'cc-archive',
      'installmentTotal': 2,
      'installmentPaid': 0,
    };

    test('archives a fully paid plan after seven calendar days', () {
      final transactions = [
        {
          'installmentPlanId': 'cc-archive',
          'type': 'INCOME',
          'date': '2026-12-01',
        },
        {
          'installmentPlanId': 'cc-archive',
          'type': 'INCOME',
          'date': '2026-12-08',
        },
      ];

      expect(
        CardDebtSettlementService.shouldArchiveSettledInstallmentPlan(
          plan: plan,
          transactions: transactions,
          now: DateTime(2026, 12, 14, 23),
        ),
        isFalse,
      );
      expect(
        CardDebtSettlementService.shouldArchiveSettledInstallmentPlan(
          plan: plan,
          transactions: transactions,
          now: DateTime(2026, 12, 15),
        ),
        isTrue,
      );
    });

    test(
      'does not archive an incomplete plan or one without a payment date',
      () {
        expect(
          CardDebtSettlementService.shouldArchiveSettledInstallmentPlan(
            plan: plan,
            transactions: [
              {
                'installmentPlanId': 'cc-archive',
                'type': 'INCOME',
                'date': '2026-12-01',
              },
            ],
            now: DateTime(2026, 12, 20),
          ),
          isFalse,
        );
        expect(
          CardDebtSettlementService.shouldArchiveSettledInstallmentPlan(
            plan: {...plan, 'installmentPaid': 2},
            transactions: const [],
            now: DateTime(2026, 12, 20),
          ),
          isFalse,
        );
      },
    );

    test('uses the payment that completed a plan with historical payments', () {
      final planWithHistory = {
        'installmentPlanId': 'cc-archive',
        'installmentTotal': 3,
        'installmentPaid': 1,
      };
      final transactions = [
        {
          'installmentPlanId': 'cc-archive',
          'type': 'INCOME',
          'description': 'Abono histórico cuota 1/3',
          'date': '2026-12-01',
        },
        {
          'installmentPlanId': 'cc-archive',
          'type': 'INCOME',
          'description': 'Abono cuota 2/3',
          'date': '2026-12-08',
        },
        {
          'installmentPlanId': 'cc-archive',
          'type': 'INCOME',
          'description': 'Abono cuota 3/3',
          'date': '2026-12-09',
        },
      ];

      expect(
        CardDebtSettlementService.installmentCompletionDate(
          planWithHistory,
          transactions,
        ),
        DateTime(2026, 12, 9),
      );
      expect(
        CardDebtSettlementService.shouldArchiveSettledInstallmentPlan(
          plan: planWithHistory,
          transactions: transactions,
          now: DateTime(2026, 12, 15),
        ),
        isFalse,
      );
      expect(
        CardDebtSettlementService.shouldArchiveSettledInstallmentPlan(
          plan: planWithHistory,
          transactions: transactions,
          now: DateTime(2026, 12, 16),
        ),
        isTrue,
      );
    });
  });

  group('CardDebtSettlementService debt adjustment math', () {
    test('estimates principal and reconciles a legacy installment plan', () {
      final plan = {
        'installmentPlanId': 'cc-principal',
        'amount': 200.0,
        'installmentTotal': 7,
        'installmentPaid': 1,
        'installmentAmount': 35.53,
        'installmentOriginalAmount': 35.53,
        'installmentTea': 95.89,
      };
      final transactions = [
        {
          'installmentPlanId': 'cc-principal',
          'type': 'EXPENSE',
          'amount': 200.0,
          'installmentTotal': 7,
        },
        {
          'installmentPlanId': 'cc-principal',
          'type': 'INCOME',
          'amount': 35.53,
          'description': 'Abono histórico cuota 1/7',
        },
      ];
      final principal = CardDebtSettlementService.estimatedRemainingPrincipal(
        plan: plan,
        transactions: transactions,
      );
      final recordedDebt = CardDebtSettlementService.planRemainingLedgerDebt(
        currentCardDebt: 164.47,
        plan: plan,
        transactions: transactions,
      );

      expect(principal, closeTo(176, 0.1));
      expect(recordedDebt, 164.47);

      final result = CardDebtSettlementService.computePlanOnlyLiquidation(
        planRemainingDebt: principal,
        recordedPlanDebt: recordedDebt,
        paymentAmount: principal,
      );
      expect(result.adjustmentAmount, closeTo(principal - recordedDebt, 0.01));
      expect(result.debtAfterPayment, 0);
    });

    test('uses a bank-confirmed principal override for older plans', () {
      final plan = {
        'installmentPlanId': 'cc-override',
        'amount': 200.0,
        'installmentTotal': 7,
        'installmentPaid': 1,
        'installmentOriginalAmount': 35.53,
        'installmentTea': 95.89,
        'installmentPrincipalRemaining': 18.61,
      };

      expect(
        CardDebtSettlementService.estimatedRemainingPrincipal(
          plan: plan,
          transactions: const [],
        ),
        18.61,
      );
    });

    test('includes separately recorded installment interest in plan debt', () {
      final plan = {
        'id': 1,
        'installmentPlanId': 'cc-interest',
        'amount': 200.0,
        'installmentTotal': 7,
        'installmentPaid': 1,
        'installmentOriginalAmount': 35.53,
      };
      final transactions = [
        {
          'id': 1,
          'installmentPlanId': 'cc-interest',
          'type': 'EXPENSE',
          'amount': 200.0,
          'installmentTotal': 7,
        },
        {
          'id': 2,
          'installmentPlanId': 'cc-interest',
          'type': 'EXPENSE',
          'amount': 10.0,
        },
        {
          'id': 3,
          'installmentPlanId': 'cc-interest',
          'type': 'INCOME',
          'amount': 35.53,
          'description': 'Abono histórico cuota 1/7',
        },
      ];

      expect(
        CardDebtSettlementService.planNetRecordedDebt(plan, transactions),
        174.47,
      );
    });

    test(
      'increases total debt for interest and zeroes debt on total payoff',
      () {
        final result = CardDebtSettlementService.computeTotalPayoff(
          currentDebt: 1000,
          targetTotalDebt: 1085.50,
        );

        expect(result.hasAdjustment, isTrue);
        expect(result.isInterestOrCharge, isTrue);
        expect(result.adjustmentAmount, 85.50);
        expect(result.paymentAmount, 1085.50);
        expect(result.debtAfterPayment, 0);

        final simulatedDebtAfter =
            FinancialSummaryService.calculateCreditCardDebt(
              accounts: [
                {'id': 1, 'type': 'Tarjeta de Crédito', 'currency': 'PEN'},
              ],
              transactions: [
                {'accountId': 1, 'type': 'EXPENSE', 'amount': 1000.0},
                {
                  'accountId': 1,
                  'type': 'EXPENSE',
                  'amount': result.adjustmentAmount,
                },
                {
                  'accountId': 1,
                  'type': 'INCOME',
                  'amount': result.paymentAmount,
                },
              ],
            );
        expect(simulatedDebtAfter, 0);
      },
    );

    test('decreases total debt on discount/rebate and zeroes debt cleanly', () {
      final result = CardDebtSettlementService.computeTotalPayoff(
        currentDebt: 1000,
        targetTotalDebt: 940,
      );

      expect(result.hasAdjustment, isTrue);
      expect(result.isDiscountOrCredit, isTrue);
      expect(result.adjustmentAmount, -60);
      expect(result.paymentAmount, 940);
      expect(result.debtAfterPayment, 0);

      final simulatedDebtAfter =
          FinancialSummaryService.calculateCreditCardDebt(
            accounts: [
              {'id': 1, 'type': 'Tarjeta de Crédito', 'currency': 'PEN'},
            ],
            transactions: [
              {'accountId': 1, 'type': 'EXPENSE', 'amount': 1000.0},
              {
                'accountId': 1,
                'type': 'REIMBURSEMENT',
                'amount': result.adjustmentAmount.abs(),
              },
              {
                'accountId': 1,
                'type': 'INCOME',
                'amount': result.paymentAmount,
              },
            ],
          );
      expect(simulatedDebtAfter, 0);
    });

    test(
      'liquidates installment plan while preserving unrelated card debt',
      () {
        final txs = [
          {'installmentPlanId': 'cc-1', 'type': 'EXPENSE', 'amount': 1000.0},
          {'accountId': 1, 'type': 'EXPENSE', 'amount': 300.0},
        ];
        final plan = {'installmentPlanId': 'cc-1', 'amount': 1000.0};
        final planRemaining = CardDebtSettlementService.planRemainingLedgerDebt(
          currentCardDebt: 1300,
          plan: plan,
          transactions: txs,
        );
        final otherDebt = CardDebtSettlementService.otherCardDebtForPlan(
          currentCardDebt: 1300,
          plan: plan,
          transactions: txs,
        );
        expect(planRemaining, 1000);
        expect(otherDebt, 300);

        final result = CardDebtSettlementService.computePlanOnlyLiquidation(
          planRemainingDebt: planRemaining,
          paymentAmount: 960,
        );

        expect(result.adjustmentAmount, -40);
        expect(result.paymentAmount, 960);
        expect(result.debtAfterPayment, 0);

        final cardDebtAfter = FinancialSummaryService.calculateCreditCardDebt(
          accounts: [
            {'id': 1, 'type': 'Tarjeta de Crédito', 'currency': 'PEN'},
          ],
          transactions: [
            {'accountId': 1, 'type': 'EXPENSE', 'amount': 1000.0},
            {'accountId': 1, 'type': 'EXPENSE', 'amount': 300.0},
            {
              'accountId': 1,
              'type': 'REIMBURSEMENT',
              'amount': result.adjustmentAmount.abs(),
            },
            {'accountId': 1, 'type': 'INCOME', 'amount': result.paymentAmount},
          ],
        );
        expect(cardDebtAfter, 300);
      },
    );

    test(
      'zeroes plan debt when paying less or more than recorded plan debt',
      () {
        final txs = [
          {'installmentPlanId': 'cc-2', 'type': 'EXPENSE', 'amount': 107.25},
        ];
        final plan = {'installmentPlanId': 'cc-2', 'amount': 107.25};
        final planRemaining = CardDebtSettlementService.planRemainingLedgerDebt(
          currentCardDebt: 107.25,
          plan: plan,
          transactions: txs,
        );
        expect(planRemaining, 107.25);

        final lowerPayoff =
            CardDebtSettlementService.computePlanOnlyLiquidation(
              planRemainingDebt: planRemaining,
              paymentAmount: 18.61,
            );
        expect(lowerPayoff.adjustmentAmount, -88.64);
        expect(lowerPayoff.paymentAmount, 18.61);
        expect(lowerPayoff.debtAfterPayment, 0);

        final simulatedLower = FinancialSummaryService.calculateCreditCardDebt(
          accounts: [
            {'id': 1, 'type': 'Tarjeta de Crédito', 'currency': 'PEN'},
          ],
          transactions: [
            {'accountId': 1, 'type': 'EXPENSE', 'amount': 107.25},
            {
              'accountId': 1,
              'type': 'REIMBURSEMENT',
              'amount': lowerPayoff.adjustmentAmount.abs(),
            },
            {
              'accountId': 1,
              'type': 'INCOME',
              'amount': lowerPayoff.paymentAmount,
            },
          ],
        );
        expect(simulatedLower, 0);

        final higherPayoff =
            CardDebtSettlementService.computePlanOnlyLiquidation(
              planRemainingDebt: 26.0,
              paymentAmount: 30.0,
            );
        expect(higherPayoff.adjustmentAmount, 4.0);
        expect(higherPayoff.paymentAmount, 30.0);
        expect(higherPayoff.debtAfterPayment, 0);
      },
    );

    test('uses base paid count when there are no historical abonos', () {
      final plan = {
        'installmentPlanId': 'cc-base',
        'amount': 208.0,
        'installmentPaid': 7,
        'installmentOriginalAmount': 26.0,
      };
      final txs = [
        {'installmentPlanId': 'cc-base', 'type': 'EXPENSE', 'amount': 208.0},
      ];

      expect(CardDebtSettlementService.planNetRecordedDebt(plan, txs), 26.0);
    });

    test(
      'real final installment payment and adjustment zero the plan ledger',
      () {
        final plan = {'installmentPlanId': 'cc-final', 'amount': 208.0};
        final txs = [
          {'installmentPlanId': 'cc-final', 'type': 'EXPENSE', 'amount': 208.0},
          ...List.generate(
            7,
            (index) => {
              'installmentPlanId': 'cc-final',
              'type': 'INCOME',
              'amount': 26.0,
            },
          ),
          {'installmentPlanId': 'cc-final', 'type': 'INCOME', 'amount': 18.61},
          {
            'installmentPlanId': 'cc-final',
            'type': 'REIMBURSEMENT',
            'amount': 7.39,
          },
        ];

        final remaining = CardDebtSettlementService.planNetRecordedDebt(
          plan,
          txs,
        );

        expect(remaining, 0);
        expect(
          CardDebtSettlementService.pendingInstallmentsCount({
            'installmentPlanId': 'cc-final',
            'installmentTotal': 8,
            'installmentPaid': 8,
          }, txs),
          0,
        );
      },
    );

    test('supports pure debt adjustment without payment', () {
      final result = CardDebtSettlementService.computeTotalPayoff(
        currentDebt: 500,
        targetTotalDebt: 545,
        customPaymentAmount: 0,
      );

      expect(result.hasAdjustment, isTrue);
      expect(result.adjustmentAmount, 45);
      expect(result.paymentAmount, 0);
      expect(result.debtAfterPayment, 545);
    });
  });
}
