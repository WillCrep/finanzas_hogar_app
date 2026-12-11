import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/screens/ai_assistant_screen.dart';

void main() {
  testWidgets('shows privacy notice and suggested finance questions', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AiAssistantScreen(
          transactions: const [],
          accounts: const [],
          assets: const [],
          subscriptions: const [],
          savingsGoals: const [],
          debts: const [],
          scope: 'ALL',
          onRevokeConsent: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Asistente financiero'), findsOneWidget);
    expect(find.textContaining('se envían a Groq'), findsOneWidget);
    expect(
      find.text(
        'Compara mis ingresos y gastos de los últimos 3 meses en un gráfico.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Muestra en una tabla mis ingresos y gastos por mes de los últimos 6 meses.',
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Privacidad y consentimiento'), findsOneWidget);
  });

  testWidgets('keeps the composer directly above the keyboard', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    await tester.pumpWidget(
      MaterialApp(
        home: AiAssistantScreen(
          transactions: const [],
          accounts: const [],
          assets: const [],
          subscriptions: const [],
          savingsGoals: const [],
          debts: const [],
          scope: 'ALL',
          onRevokeConsent: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final keyboardTop =
        tester.view.physicalSize.height / tester.view.devicePixelRatio -
        tester.view.viewInsets.bottom;
    final inputBottom = tester.getRect(find.byType(TextField)).bottom;
    expect(inputBottom, lessThan(keyboardTop));
    expect(keyboardTop - inputBottom, lessThan(40));
  });
}
