import 'card_installment_calculator.dart';

class CardDebtAdjustmentResult {
  final double currentDebt;
  final double targetDebt;
  final double adjustmentAmount;
  final double paymentAmount;
  final double debtAfterPayment;

  const CardDebtAdjustmentResult({
    required this.currentDebt,
    required this.targetDebt,
    required this.adjustmentAmount,
    required this.paymentAmount,
    required this.debtAfterPayment,
  });

  bool get hasAdjustment => adjustmentAmount.abs() > 0.005;
  bool get isInterestOrCharge => adjustmentAmount > 0.005;
  bool get isDiscountOrCredit => adjustmentAmount < -0.005;
}

class CardDebtSettlementService {
  static Map<String, dynamic>? latestFullPaymentTransaction({
    required int accountId,
    required String currency,
    required DateTime throughDate,
    required Iterable<Map<String, dynamic>> transactions,
  }) {
    final cutoffDay = DateTime(
      throughDate.year,
      throughDate.month,
      throughDate.day,
    );
    final cardTransactions =
        transactions.where((tx) {
          final transactionDate = DateTime.tryParse(
            tx['date'] as String? ?? '',
          );
          if (transactionDate == null) return false;
          final transactionDay = DateTime(
            transactionDate.year,
            transactionDate.month,
            transactionDate.day,
          );
          return tx['accountId'] == accountId &&
              (tx['currency'] as String? ?? 'PEN').toUpperCase() ==
                  currency.toUpperCase() &&
              !transactionDay.isAfter(cutoffDay);
        }).toList()..sort((first, second) {
          final dateComparison = (first['date'] as String? ?? '').compareTo(
            second['date'] as String? ?? '',
          );
          if (dateComparison != 0) return dateComparison;
          return ((first['id'] as num?)?.toInt() ?? 0).compareTo(
            (second['id'] as num?)?.toInt() ?? 0,
          );
        });

    var balance = 0.0;
    Map<String, dynamic>? latestFullPayment;
    for (final tx in cardTransactions) {
      final amount = (tx['amount'] as num? ?? 0).toDouble();
      if (tx['type'] == 'EXPENSE') {
        balance += amount;
      } else if (tx['type'] == 'INCOME' || tx['type'] == 'REIMBURSEMENT') {
        final hadDebt = balance > 0.005;
        balance -= amount;
        if (hadDebt && balance <= 0.005) latestFullPayment = tx;
        if (balance < 0) balance = 0;
      }
    }
    return latestFullPayment;
  }

  static bool _isHistoricalInstallmentPayment(
    Map<String, dynamic> transaction,
  ) {
    return transaction['description']?.toString().startsWith(
          'Abono histórico',
        ) ??
        false;
  }

  static int nonHistoricalInstallmentPaymentCount(
    Iterable<Map<String, dynamic>> transactions,
    String planId,
  ) {
    return transactions
        .where(
          (transaction) =>
              transaction['installmentPlanId'] == planId &&
              transaction['type'] == 'INCOME' &&
              !_isHistoricalInstallmentPayment(transaction),
        )
        .length;
  }

  static int paidInstallmentsCount(
    Map<String, dynamic> plan,
    Iterable<Map<String, dynamic>> transactions,
  ) {
    final planId = plan['installmentPlanId'] as String?;
    if (planId == null) return 0;
    final basePaid = (plan['installmentPaid'] as num? ?? 0).toInt();
    return basePaid +
        nonHistoricalInstallmentPaymentCount(transactions, planId);
  }

  static DateTime? installmentCompletionDate(
    Map<String, dynamic> plan,
    Iterable<Map<String, dynamic>> transactions,
  ) {
    final planId = plan['installmentPlanId'] as String?;
    if (planId == null) return null;

    final total = (plan['installmentTotal'] as num? ?? 0).toInt();
    final basePaid = (plan['installmentPaid'] as num? ?? 0).toInt();
    final paymentCountNeeded = (total - basePaid).clamp(0, total).toInt();
    if (total <= 0 || paymentCountNeeded == 0) return null;

    final paymentDates = <DateTime>[];
    for (final transaction in transactions) {
      if (transaction['installmentPlanId'] != planId ||
          transaction['type'] != 'INCOME' ||
          _isHistoricalInstallmentPayment(transaction)) {
        continue;
      }
      final date = DateTime.tryParse(transaction['date'] as String? ?? '');
      if (date != null) paymentDates.add(date);
    }
    paymentDates.sort();
    if (paymentDates.length < paymentCountNeeded) return null;
    return paymentDates[paymentCountNeeded - 1];
  }

  static bool shouldArchiveSettledInstallmentPlan({
    required Map<String, dynamic> plan,
    required Iterable<Map<String, dynamic>> transactions,
    required DateTime now,
  }) {
    final transactionList = transactions.toList();
    final total = (plan['installmentTotal'] as num? ?? 0).toInt();
    if (total <= 0 || paidInstallmentsCount(plan, transactionList) < total) {
      return false;
    }

    final completedDate = installmentCompletionDate(plan, transactionList);
    if (completedDate == null) return false;

    final cutoffDate = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(days: 7));
    final paymentDay = DateTime(
      completedDate.year,
      completedDate.month,
      completedDate.day,
    );
    return !paymentDay.isAfter(cutoffDate);
  }

  static int pendingInstallmentsCount(
    Map<String, dynamic> plan,
    Iterable<Map<String, dynamic>> transactions,
  ) {
    final total = (plan['installmentTotal'] as num? ?? 0).toInt();
    final paid = paidInstallmentsCount(plan, transactions);
    return (total - paid).clamp(0, total).toInt();
  }

  static double unitInstallmentAmount(Map<String, dynamic> plan) {
    return ((plan['installmentOriginalAmount'] as num?) ??
            (plan['installmentAmount'] as num? ?? 0))
        .toDouble();
  }

  static double estimatedRemainingPrincipal({
    required Map<String, dynamic> plan,
    required Iterable<Map<String, dynamic>> transactions,
    double fallbackAnnualTeaPercent = 0,
  }) {
    final recorded = plan['installmentPrincipalRemaining'];
    if (recorded is num && recorded.isFinite && recorded >= 0) {
      return _roundMoney(recorded.toDouble());
    }

    final principal = (plan['amount'] as num? ?? 0).toDouble();
    final total = (plan['installmentTotal'] as num? ?? 0).toInt();
    if (principal <= 0 || total <= 0) return 0;
    final paid = paidInstallmentsCount(plan, transactions);
    final tea =
        (plan['installmentTea'] as num?)?.toDouble() ??
        fallbackAnnualTeaPercent;
    final installmentAmount = unitInstallmentAmount(plan);
    return CardInstallmentCalculator.remainingPrincipalAfterPayments(
      principal: principal,
      installments: total,
      paidInstallments: paid,
      annualTeaPercent: tea,
      installmentAmount: installmentAmount > 0 ? installmentAmount : null,
    );
  }

  static String installmentCurrency(
    Map<String, dynamic> plan,
    String accountCurrency,
  ) {
    return plan['installmentCurrency'] as String? ?? accountCurrency;
  }

  static double estimatedPendingInstallmentTotal(
    Map<String, dynamic> plan,
    Iterable<Map<String, dynamic>> transactions,
  ) {
    final pending = pendingInstallmentsCount(plan, transactions);
    if (pending <= 0) return 0;
    return _roundMoney(unitInstallmentAmount(plan) * pending);
  }

  static int settledBasePaidValue({
    required Map<String, dynamic> plan,
    required Iterable<Map<String, dynamic>> transactions,
  }) {
    final planId = plan['installmentPlanId'] as String?;
    final total = (plan['installmentTotal'] as num? ?? 0).toInt();
    if (planId == null || total <= 0) return 0;
    final nonHistorical = nonHistoricalInstallmentPaymentCount(
      transactions,
      planId,
    );
    return (total - nonHistorical).clamp(0, total).toInt();
  }

  static CardDebtAdjustmentResult computeTotalPayoff({
    required double currentDebt,
    required double targetTotalDebt,
    double? customPaymentAmount,
  }) {
    final safeCurrent = _clampNonNegative(currentDebt);
    final safeTarget = _clampNonNegative(targetTotalDebt);
    final payment = _clampNonNegative(customPaymentAmount ?? safeTarget);
    final adjustment = _roundMoney(safeTarget - safeCurrent);
    final after = _clampNonNegative(safeTarget - payment);
    return CardDebtAdjustmentResult(
      currentDebt: safeCurrent,
      targetDebt: safeTarget,
      adjustmentAmount: adjustment,
      paymentAmount: payment,
      debtAfterPayment: after,
    );
  }

  static double planNetRecordedDebt(
    Map<String, dynamic> plan,
    Iterable<Map<String, dynamic>> transactions,
  ) {
    final planId = plan['installmentPlanId'] as String?;
    if (planId == null) return 0;
    final originalExpense = (plan['amount'] as num? ?? 0).toDouble();
    final planTransactions = transactions.where(
      (tx) => tx['installmentPlanId'] == planId,
    );
    final historicalPaymentTransactions = planTransactions.where(
      (tx) =>
          tx['type'] == 'INCOME' &&
          (tx['description']?.toString().startsWith('Abono histórico') ??
              false),
    );
    final historicalPayments = historicalPaymentTransactions.fold<double>(
      0,
      (sum, tx) => sum + (tx['amount'] as num? ?? 0).toDouble(),
    );
    final basePaid = (plan['installmentPaid'] as num? ?? 0).toDouble();
    final basePaidAmount = historicalPayments > 0.005
        ? historicalPayments
        : basePaid * unitInstallmentAmount(plan);
    final otherPayments = planTransactions
        .where((tx) => tx['type'] == 'INCOME' || tx['type'] == 'REIMBURSEMENT')
        .where(
          (tx) =>
              !(tx['type'] == 'INCOME' &&
                  (tx['description']?.toString().startsWith(
                        'Abono histórico',
                      ) ??
                      false)),
        )
        .fold<double>(0, (sum, tx) {
          return sum + (tx['amount'] as num? ?? 0).toDouble();
        });
    var skippedOriginalExpense = false;
    final recordedInterest = planTransactions
        .where((tx) => tx['type'] == 'EXPENSE')
        .fold<double>(0, (sum, tx) {
          final isOriginal =
              (plan['id'] != null && tx['id'] == plan['id']) ||
              (!skippedOriginalExpense &&
                  ((tx['amount'] as num? ?? 0).toDouble() - originalExpense)
                          .abs() <
                      0.005);
          if (isOriginal) {
            skippedOriginalExpense = true;
            return sum;
          }
          return sum + (tx['amount'] as num? ?? 0).toDouble();
        });
    final totalPayments = _roundMoney(basePaidAmount + otherPayments);
    return _clampNonNegative(
      originalExpense + recordedInterest - totalPayments,
    );
  }

  static double planRemainingLedgerDebt({
    required double currentCardDebt,
    required Map<String, dynamic> plan,
    required Iterable<Map<String, dynamic>> transactions,
  }) {
    final planNet = planNetRecordedDebt(plan, transactions);
    final safeCardDebt = _clampNonNegative(currentCardDebt);
    return planNet < safeCardDebt ? planNet : safeCardDebt;
  }

  static double otherCardDebtForPlan({
    required double currentCardDebt,
    required Map<String, dynamic> plan,
    required Iterable<Map<String, dynamic>> transactions,
  }) {
    final planRecorded = planRemainingLedgerDebt(
      currentCardDebt: currentCardDebt,
      plan: plan,
      transactions: transactions,
    );
    return _clampNonNegative(currentCardDebt - planRecorded);
  }

  static CardDebtAdjustmentResult computePlanOnlyLiquidation({
    required double planRemainingDebt,
    required double paymentAmount,
    double? recordedPlanDebt,
  }) {
    final safePlanDebt = _clampNonNegative(planRemainingDebt);
    final safePayment = _clampNonNegative(paymentAmount);
    final safeRecordedDebt = _clampNonNegative(
      recordedPlanDebt ?? safePlanDebt,
    );
    final adjustment = _roundMoney(safePayment - safeRecordedDebt);
    return CardDebtAdjustmentResult(
      currentDebt: safePlanDebt,
      targetDebt: safePayment,
      adjustmentAmount: adjustment,
      paymentAmount: safePayment,
      debtAfterPayment: 0,
    );
  }

  static double _clampNonNegative(double value) {
    if (!value.isFinite || value <= 0) return 0;
    return _roundMoney(value);
  }

  static double _roundMoney(double value) =>
      (value * 100).roundToDouble() / 100;
}
