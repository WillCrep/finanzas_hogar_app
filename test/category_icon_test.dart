import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finanzas_hogar_app/widgets/category_icon.dart';

void main() {
  test('uses an incoming-money icon for reimbursements', () {
    final icon = buildCategoryIcon({'name': 'Reembolso'});

    expect(
      icon,
      isA<Icon>().having(
        (widget) => widget.icon,
        'icon',
        Icons.call_received_outlined,
      ),
    );
  });

  test('uses an outgoing-money icon for personal debt payments', () {
    final icon = buildCategoryIcon({'name': 'Pago de deuda personal'});

    expect(
      icon,
      isA<Icon>().having(
        (widget) => widget.icon,
        'icon',
        Icons.call_made_outlined,
      ),
    );
  });

  test('uses a wallet icon for account replenishments', () {
    final icon = buildCategoryIcon({'name': 'Reposición de cuenta'});

    expect(
      icon,
      isA<Icon>().having(
        (widget) => widget.icon,
        'icon',
        Icons.account_balance_wallet_outlined,
      ),
    );
  });
}
