import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:finanzas_hogar_app/screens/auth_screen.dart';

void main() {
  testWidgets('continues to the app without signing in', (tester) async {
    var continuedOffline = false;

    await tester.pumpWidget(
      MaterialApp(
        home: AuthScreen(onLoginSuccess: () => continuedOffline = true),
      ),
    );

    await tester.tap(find.text('Continuar sin iniciar sesión'));
    expect(continuedOffline, isTrue);
  });
}
