import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api_service.dart';
import '../services/local_db_service.dart';
import '../theme/app_theme.dart';

class AuthScreen extends StatefulWidget {
  final VoidCallback onLoginSuccess;
  const AuthScreen({super.key, required this.onLoginSuccess});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool isLogin = true;
  bool isLoading = false;

  final emailCtrl = TextEditingController();
  final passCtrl = TextEditingController();
  final nameCtrl = TextEditingController();
  final homeCtrl = TextEditingController();
  final codeCtrl = TextEditingController();

  @override
  void dispose() {
    emailCtrl.dispose();
    passCtrl.dispose();
    nameCtrl.dispose();
    homeCtrl.dispose();
    codeCtrl.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (emailCtrl.text.trim().isEmpty || passCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Por favor completa el correo y la contraseña.'),
        ),
      );
      return;
    }

    if (!isLogin && nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Por favor ingresa tu nombre completo.')),
      );
      return;
    }

    setState(() => isLoading = true);
    bool ok = false;

    try {
      if (isLogin) {
        ok = await ApiService.login(
          emailCtrl.text.trim(),
          passCtrl.text.trim(),
        );
      } else {
        ok = await ApiService.register(
          fullName: nameCtrl.text.trim(),
          email: emailCtrl.text.trim(),
          password: passCtrl.text.trim(),
          householdName: homeCtrl.text.trim(),
          inviteCode: codeCtrl.text.trim(),
        );
      }

      if (ok) {
        // ApiService guarda el token de acceso y el token de renovación.
        // Los datos financieros permanecen exclusivamente en SQLite local.
        await _offerLocalAccountLink(emailCtrl.text.trim());
        widget.onLoginSuccess();
      } else {
        if (!mounted) return;
        _showErrorSnackBar();
      }
    } catch (e) {
      if (!mounted) return;
      _showErrorSnackBar();
    } finally {
      if (mounted) {
        setState(() => isLoading = false);
      }
    }
  }

  Future<void> _offerLocalAccountLink(String email) async {
    final hasLocalData = await LocalDbService.hasLocalFinancialData();
    if (!hasLocalData || !mounted) return;

    final normalizedEmail = email.trim().toLowerCase();
    final linkedEmail = await ApiService.getLocalAccountLink();
    if (linkedEmail != null && linkedEmail != normalizedEmail) {
      await _showLocalLinkInfo(linkedEmail);
      return;
    }
    if (linkedEmail != null) return;

    final shouldLink = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Datos locales encontrados'),
        content: Text(
          'Tienes datos guardados en este dispositivo. ¿Quieres asociarlos localmente con $email?\n\n'
          'Esto solo guardará la relación en tu dispositivo. No se subirán cuentas, movimientos ni ningún otro dato a la nube.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Ahora no'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Asociar localmente'),
          ),
        ],
      ),
    );

    if (shouldLink == true) {
      await ApiService.saveLocalAccountLink(normalizedEmail);
    }
  }

  Future<void> _showLocalLinkInfo(String linkedEmail) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Datos locales ya asociados'),
        content: Text(
          'Los datos de este dispositivo están asociados localmente con $linkedEmail. '
          'No se modificaron ni se enviaron al backend.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
  }

  void _showErrorSnackBar() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppColors.pastelCoral,
        duration: const Duration(seconds: 8),
        content: const Text('Error de conexión con Azure o credenciales.'),
        action: SnackBarAction(
          label: 'VER ERROR',
          textColor: Colors.white,
          onPressed: _showLogDialog,
        ),
      ),
    );
  }

  void _showLogDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.bug_report_outlined, color: AppColors.pastelCoral),
            SizedBox(width: 8),
            Text('Registro de Diagnóstico', style: TextStyle(fontSize: 16)),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.withOpacity(0.3)),
                ),
                child: SelectableText(
                  ApiService.lastLog,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Copiar Log'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: ApiService.lastLog));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Log copiado al portapapeles.')),
              );
            },
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.pastelSage.withOpacity(0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.account_balance_wallet_outlined,
                        size: 40,
                        color: AppColors.pastelSage,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      isLogin ? 'Bienvenido' : 'Crear Cuenta',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 20),

                    if (!isLogin) ...[
                      TextField(
                        controller: nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nombre Completo',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    TextField(
                      controller: emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Correo Electrónico',
                        prefixIcon: Icon(Icons.email_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),

                    TextField(
                      controller: passCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Contraseña',
                        prefixIcon: Icon(Icons.lock_outline),
                      ),
                    ),
                    const SizedBox(height: 12),

                    if (!isLogin) ...[
                      TextField(
                        controller: homeCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nombre del Hogar (Ej: Depa 402)',
                          prefixIcon: Icon(Icons.home_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: codeCtrl,
                        decoration: const InputDecoration(
                          labelText: 'O Código Invitación (CASA-XXXX)',
                          prefixIcon: Icon(Icons.tag),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    const SizedBox(height: 16),

                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.pastelSage,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: isLoading ? null : submit,
                        child: isLoading
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2.5,
                                ),
                              )
                            : Text(
                                isLogin ? 'Ingresar' : 'Registrarme',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    TextButton(
                      onPressed: () => setState(() => isLogin = !isLogin),
                      child: Text(
                        isLogin
                            ? '¿No tienes cuenta? Regístrate'
                            : '¿Ya tienes cuenta? Inicia sesión',
                        style: const TextStyle(
                          color: AppColors.pastelSage,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),

                    const SizedBox(height: 4),
                    OutlinedButton.icon(
                      onPressed: isLoading ? null : widget.onLoginSuccess,
                      icon: const Icon(Icons.phone_android_outlined),
                      label: const Text('Continuar sin iniciar sesión'),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Tus datos se guardarán únicamente en este dispositivo.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),

                    const SizedBox(height: 12),
                    // Botón para ver diagnóstico en cualquier momento
                    TextButton.icon(
                      icon: const Icon(
                        Icons.info_outline,
                        size: 14,
                        color: Colors.grey,
                      ),
                      label: const Text(
                        'Ver diagnóstico de conexión',
                        style: TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                      onPressed: _showLogDialog,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
