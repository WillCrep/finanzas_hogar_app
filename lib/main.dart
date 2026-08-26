import 'package:flutter/material.dart';
import 'screens/auth_screen.dart';
import 'screens/main_screen.dart';
import 'services/api_service.dart';
import 'theme/app_theme.dart';

void main() {
  runApp(const FinanceApp());
}

class FinanceApp extends StatefulWidget {
  const FinanceApp({super.key});

  @override
  State<FinanceApp> createState() => _FinanceAppState();
}

class _FinanceAppState extends State<FinanceApp> {
  bool isDarkMode = true;
  bool isAuthenticated = false;
  bool isCheckingAuth = true;

  @override
  void initState() {
    super.initState();
    checkAuth();
  }

  Future<void> checkAuth() async {
    final token = await ApiService.getToken();
    setState(() {
      isAuthenticated = token != null && token.isNotEmpty;
      isCheckingAuth = false;
    });
  }

  void toggleTheme() {
    setState(() => isDarkMode = !isDarkMode);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Finanzas Hogar',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: isDarkMode ? ThemeMode.dark : ThemeMode.light,
      home: isCheckingAuth
          ? const Scaffold(body: Center(child: CircularProgressIndicator(color: AppColors.pastelSage)))
          : isAuthenticated
              ? MainScreen(
                  isDarkMode: isDarkMode,
                  onToggleTheme: toggleTheme,
                  onLogout: () async {
                    await ApiService.logout();
                    setState(() => isAuthenticated = false);
                  },
                )
              : AuthScreen(
                  onLoginSuccess: () => setState(() => isAuthenticated = true),
                ),
    );
  }
}