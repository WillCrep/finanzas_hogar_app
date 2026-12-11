import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../theme/app_theme.dart';

class AnimatedBankCard extends StatefulWidget {
  final Map<String, dynamic> account;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onTap;
  final int index;

  const AnimatedBankCard({
    super.key,
    required this.account,
    required this.onEdit,
    required this.onDelete,
    this.onTap,
    this.index = 0,
  });

  @override
  State<AnimatedBankCard> createState() => _AnimatedBankCardState();
}

class _AnimatedBankCardState extends State<AnimatedBankCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
    );
    _scaleAnimation = Tween<double>(
      begin: 1.0,
      end: 0.97,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _formatMoney(num val, String curr) {
    final symbol = curr.toUpperCase() == 'PEN'
        ? 'S/'
        : (curr.toUpperCase() == 'EUR' ? '€' : '\$');
    return '$symbol ${NumberFormat("#,##0.00", "es_PE").format(val)}';
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.account;
    final accountType = a['type'] as String? ?? 'Banco';
    final isTC = accountType.toLowerCase().contains('crédito');
    final isShared = a['isShared'] == true || a['isShared'] == 1;
    final normalizedType = accountType.toLowerCase();
    final IconData? accountIcon = normalizedType.contains('efectivo')
        ? Icons.payments_outlined
        : normalizedType.contains('ahorro') ||
              normalizedType.contains('alcanc')
        ? Icons.savings_outlined
        : normalizedType.contains('billetera')
        ? Icons.account_balance_wallet_outlined
        : null;
    final availableForUse =
        a['availableForUse'] == null ||
        a['availableForUse'] == true ||
        a['availableForUse'] == 1;

    final gradient = isTC
        ? const LinearGradient(
            colors: [Color(0xFFE89858), Color(0xFFF6BD60)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          )
        : isShared
        ? const LinearGradient(
            colors: [Color(0xFF8B8DF4), Color(0xFFA5A6F6)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          )
        : const LinearGradient(
            colors: [Color(0xFF4E8E7E), Color(0xFF74C69D)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          );

    return TweenAnimationBuilder<double>(
      duration: Duration(milliseconds: 400 + (widget.index * 100)),
      tween: Tween(begin: 0.0, end: 1.0),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        return Transform.translate(
          offset: Offset(0, 30 * (1 - value)),
          child: Opacity(opacity: value, child: child),
        );
      },
      child: GestureDetector(
        onTap: widget.onTap,
        onTapDown: (_) => _controller.forward(),
        onTapUp: (_) => _controller.reverse(),
        onTapCancel: () => _controller.reverse(),
        child: ScaleTransition(
          scale: _scaleAnimation,
          child: Container(
            margin: const EdgeInsets.only(bottom: 16),
            height: 205,
            decoration: BoxDecoration(
              gradient: gradient,
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: (isTC ? AppColors.pastelHoney : AppColors.pastelSage)
                      .withOpacity(0.35),
                  blurRadius: 16,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Stack(
              children: [
                Positioned(
                  right: -30,
                  top: -30,
                  child: Container(
                    width: 140,
                    height: 140,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withOpacity(0.12),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Header con Título, Badge y Menú de Opciones
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              a['name'] ?? '',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black26,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              isShared ? '👥 Hogar' : accountType,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          PopupMenuButton<String>(
                            icon: const Icon(
                              Icons.more_vert,
                              color: Colors.white,
                            ),
                            color: Theme.of(context).cardColor,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            onSelected: (val) {
                              if (val == 'edit') widget.onEdit();
                              if (val == 'delete') widget.onDelete();
                            },
                            itemBuilder: (ctx) => [
                              const PopupMenuItem(
                                value: 'edit',
                                child: Row(
                                  children: [
                                    Icon(Icons.edit_outlined, size: 18),
                                    SizedBox(width: 8),
                                    Text('Editar'),
                                  ],
                                ),
                              ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                      color: Colors.red,
                                    ),
                                    SizedBox(width: 8),
                                    Text(
                                      'Eliminar',
                                      style: TextStyle(color: Colors.red),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),

                      if (accountIcon != null)
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 21,
                              backgroundColor: Colors.white.withValues(
                                alpha: 0.18,
                              ),
                              child: Icon(
                                accountIcon,
                                color: Colors.white,
                                size: 23,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              accountType.toUpperCase(),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.6,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        )
                      else
                        Row(
                          children: [
                            Container(
                              width: 36,
                              height: 26,
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFD166),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: Colors.white38),
                              ),
                              child: Center(
                                child: Container(
                                  width: 24,
                                  height: 15,
                                  decoration: BoxDecoration(
                                    border: Border.all(color: Colors.black26),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            const Icon(
                              Icons.wifi,
                              color: Colors.white70,
                              size: 20,
                            ),
                          ],
                        ),

                      // Saldo
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isTC
                                ? 'LÍNEA DISPONIBLE'
                                : availableForUse
                                ? 'SALDO DISPONIBLE'
                                : 'AHORRO RESERVADO',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _formatMoney(
                              a['balance'] ?? 0,
                              a['currency'] ?? 'PEN',
                            ),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
