import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AppColors {
  // Paleta Pastel
  static const Color pastelSage = Color(0xFF6BA292);      // Menta/Salvia
  static const Color pastelMint = Color(0xFF74C69D);      // Ingresos (+)
  static const Color pastelCoral = Color(0xFFF28482);     // Gastos (-)
  static const Color pastelHoney = Color(0xFFF6BD60);     // Tarjetas de Crédito
  static const Color pastelLavender = Color(0xFFA5A6F6);  // Fondo Hogar / Casa
  static const Color pastelSky = Color(0xFF85BDBF);       // Débito / Ahorros

  // Modo Claro
  static const Color lightBg = Color(0xFFF7F9F8);
  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color lightBorder = Color(0xFFE5E9E7);
  static const Color lightTextPrimary = Color(0xFF2C3E50);
  static const Color lightTextSecondary = Color(0xFF7F8C8D);

  // Modo Oscuro
  static const Color darkBg = Color(0xFF141923);
  static const Color darkCard = Color(0xFF1D2433);
  static const Color darkBorder = Color(0xFF2A3449);
  static const Color darkTextPrimary = Color(0xFFECF0F1);
  static const Color darkTextSecondary = Color(0xFF95A5A6);
}

class AppTheme {
  static ThemeData light() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: AppColors.lightBg,
      colorScheme: const ColorScheme.light(
        primary: AppColors.pastelSage,
        secondary: AppColors.pastelLavender,
        surface: AppColors.lightCard,
        error: AppColors.pastelCoral,
      ),
      textTheme: GoogleFonts.plusJakartaSansTextTheme(ThemeData.light().textTheme),
      // CORRECCIÓN AQUÍ: Usar CardThemeData en lugar de CardTheme
      cardTheme: CardThemeData(
        color: AppColors.lightCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppColors.lightBorder, width: 1),
        ),
      ),
    );
  }

  static ThemeData dark() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppColors.darkBg,
      colorScheme: const ColorScheme.dark(
        primary: AppColors.pastelSage,
        secondary: AppColors.pastelLavender,
        surface: AppColors.darkCard,
        error: AppColors.pastelCoral,
      ),
      textTheme: GoogleFonts.plusJakartaSansTextTheme(ThemeData.dark().textTheme),
      // CORRECCIÓN AQUÍ: Usar CardThemeData en lugar de CardTheme
      cardTheme: CardThemeData(
        color: AppColors.darkCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppColors.darkBorder, width: 1),
        ),
      ),
    );
  }
}