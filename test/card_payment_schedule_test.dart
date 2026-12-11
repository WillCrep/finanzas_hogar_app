import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/card_payment_schedule.dart';

void main() {
  test('calculates default statement and following payment dates', () {
    final statement = CardPaymentSchedule.statementDate(
      billingMonth: DateTime(2026, 12, 1),
      statementDay: 10,
    );
    final payment = CardPaymentSchedule.paymentDate(
      statement: statement,
      paymentDueDay: 7,
    );

    expect(statement, DateTime(2026, 12, 10));
    expect(payment, DateTime(2027, 1, 7));
  });

  test('includes the period from the day after the previous statement', () {
    final statement = DateTime(2026, 12, 10);

    expect(CardPaymentSchedule.periodStart(statement), DateTime(2026, 11, 11));
  });

  test('clamps statement days in short months', () {
    expect(
      CardPaymentSchedule.statementDate(
        billingMonth: DateTime(2026, 2, 1),
        statementDay: 31,
      ),
      DateTime(2026, 2, 28),
    );
  });

  test('estimates minimum payment from debt and percentage', () {
    expect(
      CardPaymentSchedule.estimateMinimumPayment(debt: 1000, percentage: 10),
      100,
    );
    expect(
      CardPaymentSchedule.estimateMinimumPayment(debt: 100, percentage: 150),
      100,
    );
  });
}
