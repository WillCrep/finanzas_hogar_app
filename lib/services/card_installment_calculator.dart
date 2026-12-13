import 'dart:math' as math;

class CardInstallmentCalculator {
  static double monthlyEffectiveRate(double annualTeaPercent) {
    if (!annualTeaPercent.isFinite || annualTeaPercent < 0) {
      throw ArgumentError.value(annualTeaPercent, 'annualTeaPercent');
    }
    if (annualTeaPercent == 0) return 0;

    final monthlyRate =
        math.pow(1 + annualTeaPercent / 100, 1 / 12).toDouble() - 1;
    if (!monthlyRate.isFinite || monthlyRate < 0) {
      throw ArgumentError.value(annualTeaPercent, 'annualTeaPercent');
    }
    return monthlyRate < 1e-12 ? 0 : monthlyRate;
  }

  static double estimateFixedInstallment({
    required double principal,
    required int installments,
    required double annualTeaPercent,
  }) {
    if (!principal.isFinite || principal <= 0) {
      throw ArgumentError.value(principal, 'principal');
    }
    if (installments <= 0) {
      throw ArgumentError.value(installments, 'installments');
    }
    if (!annualTeaPercent.isFinite || annualTeaPercent < 0) {
      throw ArgumentError.value(annualTeaPercent, 'annualTeaPercent');
    }
    final monthlyRate = monthlyEffectiveRate(annualTeaPercent);
    if (monthlyRate == 0) return principal / installments;

    final payment =
        principal *
        monthlyRate /
        (1 - math.pow(1 + monthlyRate, -installments).toDouble());
    if (!payment.isFinite || payment <= 0) {
      throw ArgumentError.value(annualTeaPercent, 'annualTeaPercent');
    }
    return payment;
  }

  static double installmentInterest({
    required double principal,
    required double annualTeaPercent,
  }) {
    if (!principal.isFinite || principal < 0) {
      throw ArgumentError.value(principal, 'principal');
    }
    return _roundMoney(principal * monthlyEffectiveRate(annualTeaPercent));
  }

  static double remainingPrincipalAfterPayments({
    required double principal,
    required int installments,
    required int paidInstallments,
    required double annualTeaPercent,
    double? installmentAmount,
  }) {
    if (!principal.isFinite || principal <= 0) {
      throw ArgumentError.value(principal, 'principal');
    }
    if (installments <= 0) {
      throw ArgumentError.value(installments, 'installments');
    }
    if (paidInstallments < 0) {
      throw ArgumentError.value(paidInstallments, 'paidInstallments');
    }
    final payment =
        installmentAmount ??
        estimateFixedInstallment(
          principal: principal,
          installments: installments,
          annualTeaPercent: annualTeaPercent,
        );
    if (!payment.isFinite || payment <= 0) {
      throw ArgumentError.value(installmentAmount, 'installmentAmount');
    }

    var balance = _roundMoney(principal);
    final rate = monthlyEffectiveRate(annualTeaPercent);
    final periods = paidInstallments.clamp(0, installments).toInt();
    for (var period = 0; period < periods && balance > 0; period++) {
      final interest = _roundMoney(balance * rate);
      balance = _roundMoney(balance + interest - payment);
      if (balance < 0) balance = 0;
    }
    return balance;
  }

  static double _roundMoney(double value) =>
      (value * 100).roundToDouble() / 100;
}
