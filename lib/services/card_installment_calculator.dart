import 'dart:math' as math;

class CardInstallmentCalculator {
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
    if (annualTeaPercent == 0) return principal / installments;

    final monthlyRate =
        math.pow(1 + annualTeaPercent / 100, 1 / 12).toDouble() - 1;
    if (!monthlyRate.isFinite || monthlyRate <= 0) {
      throw ArgumentError.value(annualTeaPercent, 'annualTeaPercent');
    }
    if (monthlyRate < 1e-12) return principal / installments;

    final payment =
        principal *
        monthlyRate /
        (1 - math.pow(1 + monthlyRate, -installments).toDouble());
    if (!payment.isFinite || payment <= 0) {
      throw ArgumentError.value(annualTeaPercent, 'annualTeaPercent');
    }
    return payment;
  }
}
