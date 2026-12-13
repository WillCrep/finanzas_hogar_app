import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'screens/auth_screen.dart';
import 'screens/main_screen.dart';
import 'services/api_service.dart';
import 'services/payment_notification_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('es_PE');
  runApp(const FinanceApp());

  // La inicialización de notificaciones no debe bloquear el primer frame.
  // En algunos dispositivos/versiones de Android el plugin de zona horaria
  // puede fallar o tardar durante el arranque de una build release.
  try {
    await PaymentNotificationService.initialize();
  } catch (error, stackTrace) {
    debugPrint('No se pudieron inicializar las notificaciones: $error');
    debugPrintStack(stackTrace: stackTrace);
  }
}

class FinanceApp extends StatefulWidget {
  const FinanceApp({super.key});

  @override
  State<FinanceApp> createState() => _FinanceAppState();
}

class _FinanceAppState extends State<FinanceApp> {
  static const _quickActions = MethodChannel(
    'com.mifinanza.finanzas_hogar_app/quick_actions',
  );
  bool isDarkMode = true;
  bool isAuthenticated = false;
  bool isCheckingAuth = true;
  String? pendingQuickAction;

  @override
  void initState() {
    super.initState();
    ApiService.onSessionExpired = _handleSessionExpired;
    _quickActions.setMethodCallHandler((call) async {
      if (call.method == 'quickAction' && call.arguments is String) {
        setState(() => pendingQuickAction = call.arguments as String);
      }
    });
    _loadInitialQuickAction();
    checkAuth();
  }

  void _handleSessionExpired() {
    if (!mounted) return;
    setState(() => isAuthenticated = false);
  }

  @override
  void dispose() {
    ApiService.onSessionExpired = null;
    super.dispose();
  }

  Future<void> _loadInitialQuickAction() async {
    try {
      final action = await _quickActions.invokeMethod<String>(
        'getInitialQuickAction',
      );
      if (action != null && mounted)
        setState(() => pendingQuickAction = action);
    } on PlatformException {
      // El canal solo existe en Android; las demás plataformas continúan normal.
    }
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
      locale: const Locale('es', 'PE'),
      supportedLocales: const [Locale('es', 'PE')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: isCheckingAuth
          ? const Scaffold(
              body: Center(
                child: CircularProgressIndicator(color: AppColors.pastelSage),
              ),
            )
          : isAuthenticated
          ? MainScreen(
              quickAction: pendingQuickAction,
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
