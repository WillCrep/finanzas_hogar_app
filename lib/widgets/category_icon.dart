import 'package:flutter/material.dart';

final _legacyCategoryIconsByCodePoint = {
  for (final icon in [
    Icons.category_outlined,
    Icons.restaurant_outlined,
    Icons.shopping_bag_outlined,
    Icons.directions_car_outlined,
    Icons.home_outlined,
    Icons.medical_services_outlined,
    Icons.lightbulb_outline,
    Icons.school_outlined,
    Icons.movie_outlined,
    Icons.payments_outlined,
    Icons.work_outline,
    Icons.savings_outlined,
    Icons.flight_outlined,
    Icons.pets_outlined,
  ])
    icon.codePoint: icon,
};

Widget buildCategoryIcon(
  Map<String, dynamic>? category, {
  double size = 18,
  Color? color,
}) {
  final emoji = category?['iconEmoji'] as String?;
  if (emoji != null && emoji.trim().isNotEmpty) {
    return Text(emoji.trim(), style: TextStyle(fontSize: size + 2));
  }

  final iconCodePoint = category?['iconCodePoint'];
  if (iconCodePoint is num) {
    final icon = _legacyCategoryIconsByCodePoint[iconCodePoint.toInt()];
    if (icon != null) return Icon(icon, size: size, color: color);
  }

  final name = (category?['name'] as String? ?? '').toLowerCase();
  final icon = switch (name) {
    final value when value.contains('reembolso') =>
      Icons.call_received_outlined,
    final value when value.contains('pago de deuda personal') =>
      Icons.call_made_outlined,
    final value when value.contains('reposici') =>
      Icons.account_balance_wallet_outlined,
    final value
        when value.contains('pago de tarjeta') ||
            value.contains('abono de tarjeta') =>
      Icons.credit_card_outlined,
    final value when value.contains('transferencia') =>
      Icons.swap_horiz_rounded,
    final value when value.contains('aliment') || value.contains('comida') =>
      Icons.restaurant_outlined,
    final value when value.contains('transport') =>
      Icons.directions_car_outlined,
    final value when value.contains('hogar') || value.contains('vivienda') =>
      Icons.home_outlined,
    final value when value.contains('salud') => Icons.medical_services_outlined,
    final value when value.contains('servicio') => Icons.lightbulb_outline,
    final value
        when value.contains('educación') || value.contains('educacion') =>
      Icons.school_outlined,
    final value when value.contains('entretenimiento') => Icons.movie_outlined,
    final value when value.contains('sueldo') || value.contains('ingreso') =>
      Icons.payments_outlined,
    final value when value.contains('compra') => Icons.shopping_bag_outlined,
    _ =>
      category?['type'] == 'INCOME'
          ? Icons.trending_up
          : Icons.category_outlined,
  };
  return Icon(icon, size: size, color: color);
}
