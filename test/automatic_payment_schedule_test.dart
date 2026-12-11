import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/services/automatic_payment_schedule.dart';

void main() {
  test('uses the upcoming monthly due date and clamps short months', () {
    expect(
      AutomaticPaymentSchedule.firstDueDateOnOrAfter(DateTime(2026, 2, 20), 31),
      DateTime(2026, 2, 28),
    );
    expect(
      AutomaticPaymentSchedule.nextDueDate(DateTime(2026, 2, 28), 31),
      DateTime(2026, 3, 31),
    );
  });

  test('does not backdate the first automatic occurrence', () {
    expect(
      AutomaticPaymentSchedule.firstDueDateOnOrAfter(DateTime(2026, 6, 12), 5),
      DateTime(2026, 7, 5),
    );
  });

  test(
    'a payment before the due day is associated with the upcoming cycle',
    () {
      expect(
        AutomaticPaymentSchedule.firstDueDateOnOrAfter(
          DateTime(2026, 11, 27),
          1,
        ),
        DateTime(2026, 12, 1),
      );
    },
  );
}
