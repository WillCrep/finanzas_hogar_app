import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/card_installment_calculator.dart';

void main() {
  test('splits a zero-interest purchase evenly', () {
    expect(
      CardInstallmentCalculator.estimateFixedInstallment(
        principal: 1200,
        installments: 12,
        annualTeaPercent: 0,
      ),
      100,
    );
  });

  test('estimates equal monthly payments from an annual effective rate', () {
    expect(
      CardInstallmentCalculator.estimateFixedInstallment(
        principal: 1000,
        installments: 12,
        annualTeaPercent: 30,
      ),
      closeTo(95.78, 0.01),
    );
  });

  test('rejects invalid principal, installment count, and TEA', () {
    expect(
      () => CardInstallmentCalculator.estimateFixedInstallment(
        principal: 0,
        installments: 12,
        annualTeaPercent: 30,
      ),
      throwsArgumentError,
    );
    expect(
      () => CardInstallmentCalculator.estimateFixedInstallment(
        principal: 1000,
        installments: 0,
        annualTeaPercent: 30,
      ),
      throwsArgumentError,
    );
    expect(
      () => CardInstallmentCalculator.estimateFixedInstallment(
        principal: 1000,
        installments: 12,
        annualTeaPercent: -1,
      ),
      throwsArgumentError,
    );
  });
}
